import Foundation
import SQLite3

struct StoredBattery: Identifiable, Equatable {
    var serial: String
    var isCurrent: Bool
    var firstSeen: Date
    var lastSeen: Date

    var id: String { serial }

    var title: String { isCurrent ? "This Mac" : "Older Mac" }

    var dateSpan: String {
        let start = firstSeen.formatted(.dateTime.month(.abbreviated).year())
        let end = lastSeen.formatted(.dateTime.month(.abbreviated).year())
        return start == end ? start : "\(start) – \(end)"
    }
}

enum HistoryMetric: String, CaseIterable, Identifiable {
    case charge
    case power
    case health

    var id: String { rawValue }

    var title: String {
        switch self {
        case .charge: "Charge"
        case .power: "Power"
        case .health: "Health"
        }
    }
}

enum HistoryRange: String, CaseIterable, Identifiable {
    case day
    case week
    case month
    case year

    var id: String { rawValue }

    var title: String {
        switch self {
        case .day: "Day"
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        }
    }

    var duration: TimeInterval {
        switch self {
        case .day: 86_400
        case .week: 7 * 86_400
        case .month: 30 * 86_400
        case .year: 365 * 86_400
        }
    }

    var bucket: TimeInterval {
        switch self {
        case .day: 600
        case .week: 3_600
        case .month: 6 * 3_600
        case .year: 86_400
        }
    }
}

struct HistoryPoint: Identifiable, Equatable {
    var date: Date
    var value: Double
    var id: Date { date }
}

struct HistoryTotals: Equatable {
    var onBattery: TimeInterval = 0
    var charging: TimeInterval = 0
    var fullyCharged: TimeInterval = 0
}

struct ChargeSession: Identifiable, Equatable {
    var start: Date
    var end: Date
    var startPercent: Int
    var endPercent: Int
    var milliampChange: Int?
    var wattHours: Double?
    var pluggedIn: Bool

    var id: Date { start }

    var title: String { pluggedIn ? "Charging" : "On battery" }

    var duration: TimeInterval { end.timeIntervalSince(start) }
}

enum HistoryMath {
    /// Ignore gaps longer than this. A night of sleep still counts; a week with the app closed does not.
    static let maximumGap: TimeInterval = 6 * 3_600

    static func totals(from samples: [RawSample]) -> HistoryTotals {
        var totals = HistoryTotals()
        for index in samples.indices.dropFirst() {
            let previous = samples[index - 1]
            let gap = samples[index].date.timeIntervalSince(previous.date)
            guard gap > 0, gap <= maximumGap else { continue }
            if !previous.pluggedIn {
                totals.onBattery += gap
            } else if previous.charging {
                totals.charging += gap
            } else if previous.full {
                totals.fullyCharged += gap
            }
        }
        return totals
    }

    static func sessions(from samples: [RawSample]) -> [ChargeSession] {
        guard let first = samples.first else { return [] }
        var results: [ChargeSession] = []
        var run = [first]
        for sample in samples.dropFirst() {
            let gap = sample.date.timeIntervalSince(run[run.count - 1].date)
            let broken = gap > maximumGap || sample.pluggedIn != run[0].pluggedIn
            if broken {
                results.append(session(from: run))
                run = [sample]
            } else {
                run.append(sample)
            }
        }
        results.append(session(from: run))
        return results.filter { $0.duration >= 60 }
    }

    static func wattHours(from samples: [(date: Date, watts: Double?)]) -> Double? {
        var total = 0.0
        var counted = false
        for index in samples.indices.dropFirst() {
            let gap = samples[index].date.timeIntervalSince(samples[index - 1].date)
            guard gap > 0, gap <= maximumGap, let watts = samples[index - 1].watts else { continue }
            total += abs(watts) * gap / 3600
            counted = true
        }
        return counted ? total : nil
    }

    static func detail(from samples: [SessionSample]) -> SessionDetail {
        var weightedWatts = 0.0
        var weight = 0.0
        var peak: Double?
        for sample in samples {
            if let watts = sample.watts {
                peak = max(peak ?? 0, abs(watts))
            }
        }
        for index in samples.indices.dropFirst() {
            let previous = samples[index - 1]
            let gap = samples[index].date.timeIntervalSince(previous.date)
            guard gap > 0, gap <= maximumGap, let watts = previous.watts else { continue }
            weightedWatts += abs(watts) * gap
            weight += gap
        }
        let temperatures = samples.compactMap(\.temperatureC)
        return SessionDetail(
            charge: samples.map { HistoryPoint(date: $0.date, value: Double($0.percent)) },
            averageWatts: weight > 0 ? weightedWatts / weight : nil,
            peakWatts: peak,
            wattHours: wattHours(from: samples.map { ($0.date, $0.watts) }),
            lowTemperature: temperatures.min(),
            highTemperature: temperatures.max(),
            sampleCount: samples.count
        )
    }

    private static func session(from run: [RawSample]) -> ChargeSession {
        let start = run[0]
        let end = run[run.count - 1]
        let change: Int?
        if let startMah = start.milliampHours, let endMah = end.milliampHours {
            change = endMah - startMah
        } else {
            change = nil
        }
        return ChargeSession(
            start: start.date,
            end: end.date,
            startPercent: start.percent,
            endPercent: end.percent,
            milliampChange: change,
            wattHours: wattHours(from: run.map { ($0.date, $0.watts) }),
            pluggedIn: start.pluggedIn
        )
    }
}

struct RawSample {
    var date: Date
    var percent: Int
    var milliampHours: Int?
    var watts: Double?
    var pluggedIn: Bool
    var charging: Bool
    var full: Bool
}

struct SessionSample {
    var date: Date
    var percent: Int
    var milliampHours: Int?
    var watts: Double?
    var temperatureC: Double?
}

struct SessionDetail: Equatable {
    var charge: [HistoryPoint]
    var averageWatts: Double?
    var peakWatts: Double?
    var wattHours: Double?
    var lowTemperature: Double?
    var highTemperature: Double?
    var sampleCount: Int
}

extension Notification.Name {
    static let historyStoreDidUpdate = Notification.Name("BatteryBar.historyStoreDidUpdate")
}

final class HistoryStore {
    static let shared = HistoryStore()

    private(set) var importing = false
    private var currentSerial = "unknown"
    private var database: OpaquePointer?
    private let queue = DispatchQueue(label: "com.bilalsattar.BatteryBar.history")
    private var lastWrittenAt: Date?
    private var lastPluggedIn: Bool?
    private var lastCharging: Bool?
    private let minimumInterval: TimeInterval = 5 * 60
    private let coreDataEpoch: TimeInterval = 978_307_200

    func prepare(currentSerial: String) {
        queue.async {
            self.currentSerial = currentSerial
            self.openIfNeeded()
            DispatchQueue.main.async {
                self.importing = true
                NotificationCenter.default.post(name: .historyStoreDidUpdate, object: nil)
            }
            self.importBatteryHealth()
            DispatchQueue.main.async {
                self.importing = false
                NotificationCenter.default.post(name: .historyStoreDidUpdate, object: nil)
            }
        }
    }

    func record(_ reading: HardwareReading, healthStatus: String) {
        let serial = reading.serial ?? currentSerial
        queue.async {
            self.currentSerial = serial
            self.openIfNeeded()
            let now = Date()
            let stateChanged = reading.isPluggedIn != self.lastPluggedIn || reading.isCharging != self.lastCharging
            let stale = self.lastWrittenAt.map { now.timeIntervalSince($0) >= self.minimumInterval } ?? true
            guard stateChanged || stale else { return }
            self.insert(
                date: now,
                serial: serial,
                source: "batterybar",
                percent: reading.percent,
                currentMah: reading.currentMah,
                currentMaxMah: reading.currentMaxMah,
                designMah: reading.originalMaxMah,
                cycles: reading.cycleCount,
                charging: reading.isCharging,
                pluggedIn: reading.isPluggedIn,
                full: reading.isFullyCharged,
                watts: reading.watts,
                temperature: reading.temperatureC,
                healthStatus: healthStatus == "…" ? nil : healthStatus
            )
            self.lastWrittenAt = now
            self.lastPluggedIn = reading.isPluggedIn
            self.lastCharging = reading.isCharging
        }
    }

    func load(
        serial: String?,
        metric: HistoryMetric,
        range: HistoryRange,
        end: Date,
        currentSerial: String,
        completion: @escaping (HistoryPage) -> Void
    ) {
        queue.async {
            self.openIfNeeded()
            let batteries = self.fetchBatteries(currentSerial: currentSerial)
            let selected = serial.flatMap { id in batteries.first { $0.serial == id } } ?? batteries.first
            guard let selected else {
                DispatchQueue.main.async {
                    completion(HistoryPage(batteries: [], selected: nil, points: [], totals: HistoryTotals(), sessions: []))
                }
                return
            }
            let points = self.fetchChart(serial: selected.serial, metric: metric, range: range, end: end)
            let samples = self.fetchSamples(serial: selected.serial, from: end.addingTimeInterval(-range.duration), to: end)
            let sessions = Array(HistoryMath.sessions(from: samples).sorted { $0.start > $1.start }.prefix(8))
            let page = HistoryPage(
                batteries: batteries,
                selected: selected,
                points: points,
                totals: HistoryMath.totals(from: samples),
                sessions: sessions
            )
            DispatchQueue.main.async { completion(page) }
        }
    }

    func loadSession(
        serial: String,
        from start: Date,
        to end: Date,
        completion: @escaping (SessionDetail) -> Void
    ) {
        queue.async {
            self.openIfNeeded()
            let detail = HistoryMath.detail(from: self.fetchSessionSamples(serial: serial, from: start, to: end))
            DispatchQueue.main.async { completion(detail) }
        }
    }

    private func fetchBatteries(currentSerial: String) -> [StoredBattery] {
        var results: [StoredBattery] = []
        let sql = """
        SELECT battery_serial, MIN(recorded_at), MAX(recorded_at)
        FROM samples
        GROUP BY battery_serial
        ORDER BY MAX(recorded_at) DESC
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let text = sqlite3_column_text(statement, 0) else { continue }
            let serial = String(cString: text)
            results.append(StoredBattery(
                serial: serial,
                isCurrent: serial == currentSerial,
                firstSeen: Date(timeIntervalSince1970: sqlite3_column_double(statement, 1)),
                lastSeen: Date(timeIntervalSince1970: sqlite3_column_double(statement, 2))
            ))
        }
        return results.sorted { lhs, rhs in
            if lhs.isCurrent != rhs.isCurrent { return lhs.isCurrent }
            return lhs.lastSeen > rhs.lastSeen
        }
    }

    private func fetchChart(serial: String, metric: HistoryMetric, range: HistoryRange, end: Date) -> [HistoryPoint] {
        let start = end.addingTimeInterval(-range.duration)
        let bucket = range.bucket
        let valueSQL: String
        switch metric {
        case .charge:
            valueSQL = "AVG(charge_percent)"
        case .power:
            valueSQL = "AVG(ABS(watts))"
        case .health:
            valueSQL = "AVG(CASE WHEN design_mah > 0 AND current_max_mah > 0 THEN current_max_mah * 100.0 / design_mah END)"
        }
        let sql = """
        SELECT CAST(recorded_at / ? AS INTEGER) * ?, \(valueSQL)
        FROM samples
        WHERE battery_serial = ? AND recorded_at >= ? AND recorded_at <= ?
        GROUP BY 1
        HAVING \(valueSQL) IS NOT NULL
        ORDER BY 1
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_double(statement, 1, bucket)
        sqlite3_bind_double(statement, 2, bucket)
        bindText(statement, 3, serial)
        sqlite3_bind_double(statement, 4, start.timeIntervalSince1970)
        sqlite3_bind_double(statement, 5, end.timeIntervalSince1970)
        var points: [HistoryPoint] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            points.append(HistoryPoint(
                date: Date(timeIntervalSince1970: sqlite3_column_double(statement, 0)),
                value: sqlite3_column_double(statement, 1)
            ))
        }
        return points
    }

    private func fetchSessionSamples(serial: String, from start: Date, to end: Date) -> [SessionSample] {
        let sql = """
        SELECT recorded_at, charge_percent, current_mah, watts, temperature_c
        FROM samples
        WHERE battery_serial = ? AND recorded_at >= ? AND recorded_at <= ?
        ORDER BY recorded_at
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, serial)
        sqlite3_bind_double(statement, 2, start.timeIntervalSince1970)
        sqlite3_bind_double(statement, 3, end.timeIntervalSince1970)
        var samples: [SessionSample] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            samples.append(SessionSample(
                date: Date(timeIntervalSince1970: sqlite3_column_double(statement, 0)),
                percent: Int(sqlite3_column_int(statement, 1)),
                milliampHours: sqlite3_column_type(statement, 2) == SQLITE_NULL ? nil : Int(sqlite3_column_int(statement, 2)),
                watts: sqlite3_column_type(statement, 3) == SQLITE_NULL ? nil : sqlite3_column_double(statement, 3),
                temperatureC: sqlite3_column_type(statement, 4) == SQLITE_NULL ? nil : sqlite3_column_double(statement, 4)
            ))
        }
        return samples
    }

    private func fetchSamples(serial: String, from start: Date, to end: Date) -> [RawSample] {
        let sql = """
        SELECT recorded_at, charge_percent, current_mah, is_plugged_in, is_charging, is_full, watts
        FROM samples
        WHERE battery_serial = ? AND recorded_at >= ? AND recorded_at <= ?
        ORDER BY recorded_at
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, serial)
        sqlite3_bind_double(statement, 2, start.timeIntervalSince1970)
        sqlite3_bind_double(statement, 3, end.timeIntervalSince1970)
        var samples: [RawSample] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let mah = sqlite3_column_type(statement, 2) == SQLITE_NULL ? nil : Int(sqlite3_column_int(statement, 2))
            samples.append(RawSample(
                date: Date(timeIntervalSince1970: sqlite3_column_double(statement, 0)),
                percent: Int(sqlite3_column_int(statement, 1)),
                milliampHours: mah,
                watts: sqlite3_column_type(statement, 6) == SQLITE_NULL ? nil : sqlite3_column_double(statement, 6),
                pluggedIn: sqlite3_column_int(statement, 3) != 0,
                charging: sqlite3_column_int(statement, 4) != 0,
                full: sqlite3_column_int(statement, 5) != 0
            ))
        }
        return samples
    }

    private func openIfNeeded() {
        if database != nil { return }
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/BatteryBar", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("history.sqlite").path
        guard sqlite3_open(path, &database) == SQLITE_OK else {
            database = nil
            return
        }
        exec("""
        PRAGMA journal_mode=WAL;
        CREATE TABLE IF NOT EXISTS samples (
            recorded_at REAL NOT NULL,
            battery_serial TEXT NOT NULL,
            source TEXT NOT NULL,
            charge_percent INTEGER,
            current_mah INTEGER,
            current_max_mah INTEGER,
            design_mah INTEGER,
            cycles INTEGER,
            is_charging INTEGER NOT NULL,
            is_plugged_in INTEGER NOT NULL,
            is_full INTEGER NOT NULL,
            watts REAL,
            temperature_c REAL,
            health_status TEXT
        );
        CREATE UNIQUE INDEX IF NOT EXISTS samples_identity
            ON samples(battery_serial, recorded_at, source);
        CREATE INDEX IF NOT EXISTS samples_lookup
            ON samples(battery_serial, recorded_at);
        CREATE TABLE IF NOT EXISTS meta (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );
        """)
    }

    private func importBatteryHealth() {
        openIfNeeded()
        guard database != nil else { return }
        let sourceURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Battery Health 3/BatteryHealth.sqlite")
        guard FileManager.default.fileExists(atPath: sourceURL.path) else { return }
        var source: OpaquePointer?
        guard sqlite3_open_v2(sourceURL.path, &source, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return }
        defer { sqlite3_close(source) }

        let lastImported = meta("batteryHealthImportedThrough").flatMap(Double.init) ?? 0
        let sql = """
        SELECT ZDATE, ZCHARGELEVEL, ZCURRENTCHARGE, ZMAXCHARGE, ZMAXCAPACITY, ZCYCLES,
               ZISCHARGING, ZISCONNECTEDTOPOWERSOURCE, ZISFULLYCHARGED,
               ZPOWERUSAGEWATTS, ZTEMPERATURE, IFNULL(ZBATTERYSERIAL, 'unknown'), IFNULL(ZOSXHEALTH, '')
        FROM ZBHSNAPSHOT
        WHERE ZDATE > ?
        ORDER BY ZDATE
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(source, sql, -1, &statement, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_double(statement, 1, lastImported)

        exec("BEGIN")
        var imported = 0
        var newest = lastImported
        while sqlite3_step(statement) == SQLITE_ROW {
            let coreDataDate = sqlite3_column_double(statement, 0)
            let recordedAt = Date(timeIntervalSince1970: coreDataDate + coreDataEpoch)
            let serial = String(cString: sqlite3_column_text(statement, 11))
            let health = String(cString: sqlite3_column_text(statement, 12))
            insert(
                date: recordedAt,
                serial: serial.isEmpty ? "unknown" : serial,
                source: "battery-health",
                percent: Int(sqlite3_column_int(statement, 1)),
                currentMah: optionalInt(statement, 2),
                currentMaxMah: optionalInt(statement, 3),
                designMah: optionalInt(statement, 4),
                cycles: optionalInt(statement, 5),
                charging: sqlite3_column_int(statement, 6) != 0,
                pluggedIn: sqlite3_column_int(statement, 7) != 0,
                full: sqlite3_column_int(statement, 8) != 0,
                watts: sqlite3_column_type(statement, 9) == SQLITE_NULL ? nil : sqlite3_column_double(statement, 9),
                temperature: sqlite3_column_type(statement, 10) == SQLITE_NULL ? nil : sqlite3_column_double(statement, 10),
                healthStatus: health.isEmpty ? nil : health
            )
            newest = max(newest, coreDataDate)
            imported += 1
            if imported % 20_000 == 0 {
                exec("COMMIT")
                exec("BEGIN")
            }
        }
        exec("COMMIT")
        if imported > 0 {
            setMeta("batteryHealthImportedThrough", value: String(newest))
        }
    }

    private func insert(
        date: Date,
        serial: String,
        source: String,
        percent: Int,
        currentMah: Int?,
        currentMaxMah: Int?,
        designMah: Int?,
        cycles: Int?,
        charging: Bool,
        pluggedIn: Bool,
        full: Bool,
        watts: Double?,
        temperature: Double?,
        healthStatus: String?
    ) {
        let sql = """
        INSERT OR IGNORE INTO samples (
            recorded_at, battery_serial, source, charge_percent, current_mah, current_max_mah,
            design_mah, cycles, is_charging, is_plugged_in, is_full, watts, temperature_c, health_status
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_double(statement, 1, date.timeIntervalSince1970)
        bindText(statement, 2, serial)
        bindText(statement, 3, source)
        sqlite3_bind_int(statement, 4, Int32(percent))
        bindOptionalInt(statement, 5, currentMah)
        bindOptionalInt(statement, 6, currentMaxMah)
        bindOptionalInt(statement, 7, designMah)
        bindOptionalInt(statement, 8, cycles)
        sqlite3_bind_int(statement, 9, charging ? 1 : 0)
        sqlite3_bind_int(statement, 10, pluggedIn ? 1 : 0)
        sqlite3_bind_int(statement, 11, full ? 1 : 0)
        if let watts {
            sqlite3_bind_double(statement, 12, watts)
        } else {
            sqlite3_bind_null(statement, 12)
        }
        if let temperature {
            sqlite3_bind_double(statement, 13, temperature)
        } else {
            sqlite3_bind_null(statement, 13)
        }
        if let healthStatus {
            bindText(statement, 14, healthStatus)
        } else {
            sqlite3_bind_null(statement, 14)
        }
        sqlite3_step(statement)
    }

    private func meta(_ key: String) -> String? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, "SELECT value FROM meta WHERE key = ?", -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, key)
        guard sqlite3_step(statement) == SQLITE_ROW, let text = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: text)
    }

    private func setMeta(_ key: String, value: String) {
        var statement: OpaquePointer?
        let sql = "INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value"
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, key)
        bindText(statement, 2, value)
        sqlite3_step(statement)
    }

    private func exec(_ sql: String) {
        sqlite3_exec(database, sql, nil, nil, nil)
    }

    private func bindText(_ statement: OpaquePointer?, _ index: Int32, _ value: String) {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        _ = value.withCString { sqlite3_bind_text(statement, index, $0, -1, transient) }
    }

    private func bindOptionalInt(_ statement: OpaquePointer?, _ index: Int32, _ value: Int?) {
        if let value {
            sqlite3_bind_int(statement, index, Int32(value))
        } else {
            sqlite3_bind_null(statement, index)
        }
    }

    private func optionalInt(_ statement: OpaquePointer?, _ index: Int32) -> Int? {
        sqlite3_column_type(statement, index) == SQLITE_NULL ? nil : Int(sqlite3_column_int(statement, index))
    }
}
