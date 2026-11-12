import AppKit
import Foundation
import ServiceManagement

struct BatterySnapshot: Equatable {
    var percent: Int = 0
    var currentMah: Int?
    var currentMaxMah: Int?
    var originalMaxMah: Int?
    var healthPercent: Int?
    var healthStatus: String = "…"
    var isCharging: Bool = false
    var isPluggedIn: Bool = false
    var isFullyCharged: Bool = false
    var timeRemaining: TimeInterval?
    var timeOnBattery: TimeInterval?
    var cycleCount: Int?
    var manufactureDate: String = "…"
    var age: String = "…"
    var temperatureC: Double?
    var watts: Double?
    var milliamps: Int?
    var millivolts: Int?
    var lowPowerMode: Bool = false

    var timeRemainingText: String {
        if isFullyCharged, !isCharging { return "Charged" }
        return Format.duration(timeRemaining)
    }
}

final class BatteryModel: ObservableObject {
    @Published var snapshot = BatterySnapshot()
    @Published var energyMode: EnergyMode = .automatic
    @Published var energyModeReady = false
    @Published var isChangingMode = false
    @Published var modeError: String?
    @Published var launchAtLogin = false

    private var hardware = HardwareReading()
    private var profile = BatteryProfile.placeholder
    private var sessionStart: Date?
    private var lastPluggedIn: Bool?
    private var hardwareTimer: Timer?
    private var energyTimer: Timer?
    private var logTimer: Timer?
    private var modeRefreshInFlight = false
    private let sessionKey = "BatteryBar.sessionStart"

    var energyCaption: String {
        if isChangingMode { return "Waiting for approval…" }
        if let modeError, !modeError.isEmpty { return modeError }
        return snapshot.isPluggedIn ? "On power adapter" : "On battery"
    }

    func start() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
        hardware = BatteryReader.readHardware()
        lastPluggedIn = hardware.isPluggedIn
        if !hardware.isPluggedIn {
            sessionStart = savedSession() ?? Date()
        }
        publish()
        refreshProfile()
        refreshEnergyMode()
        refreshSession()

        HistoryStore.shared.prepare(currentSerial: hardware.serial ?? "unknown")
        hardwareTimer = makeTimer(interval: 1) { [weak self] in self?.tickHardware() }
        energyTimer = makeTimer(interval: 8) { [weak self] in self?.refreshEnergyMode() }
        logTimer = makeTimer(interval: 120) { [weak self] in self?.refreshSession() }
    }

    func setEnergyMode(_ mode: EnergyMode) {
        guard energyModeReady, !isChangingMode, mode != energyMode else { return }
        let previous = energyMode
        let pluggedIn = hardware.isPluggedIn
        energyMode = mode
        isChangingMode = true
        modeError = nil
        publish()

        DispatchQueue.main.async { [weak self] in
            let result = EnergyModeController.set(pluggedIn: pluggedIn, mode: mode)
            guard let self else { return }
            self.isChangingMode = false
            switch result {
            case .success:
                self.modeError = nil
                self.refreshEnergyMode()
            case .canceled:
                self.energyMode = previous
                self.modeError = nil
            case .failed(let message):
                self.energyMode = previous
                self.modeError = message
            }
            self.publish()
        }
    }

    var onShowHistory: (() -> Void)?

    func showHistory() {
        onShowHistory?()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSApp.activate()
            let alert = NSAlert()
            alert.messageText = "Couldn't update Launch at Login"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func tickHardware() {
        hardware = BatteryReader.readHardware()
        if lastPluggedIn != hardware.isPluggedIn {
            let wasPlugged = lastPluggedIn
            lastPluggedIn = hardware.isPluggedIn
            if hardware.isPluggedIn {
                sessionStart = nil
                UserDefaults.standard.removeObject(forKey: sessionKey)
            } else if wasPlugged != nil {
                sessionStart = Date()
                saveSession()
            }
            refreshEnergyMode()
            refreshSession()
        }
        publish()
        HistoryStore.shared.record(hardware, healthStatus: profile.healthStatus)
    }

    var snapshotSerial: String {
        hardware.serial ?? "unknown"
    }

    private func publish() {
        var snap = BatterySnapshot()
        snap.percent = min(100, max(0, hardware.percent))
        snap.currentMah = hardware.currentMah
        snap.currentMaxMah = hardware.currentMaxMah
        snap.originalMaxMah = hardware.originalMaxMah
        snap.healthPercent = BatteryMath.healthPercent(currentMax: hardware.currentMaxMah, design: hardware.originalMaxMah)
        snap.healthStatus = profile.healthStatus
        snap.isCharging = hardware.isCharging
        snap.isPluggedIn = hardware.isPluggedIn
        snap.isFullyCharged = hardware.isFullyCharged
        snap.cycleCount = hardware.cycleCount
        snap.manufactureDate = profile.manufactureDate
        snap.age = profile.age
        snap.temperatureC = hardware.temperatureC
        snap.watts = hardware.watts
        snap.milliamps = hardware.milliamps
        snap.millivolts = hardware.millivolts
        snap.lowPowerMode = energyMode == .lowPower
        if hardware.isCharging {
            snap.timeRemaining = hardware.timeToFull
        } else if !hardware.isPluggedIn {
            snap.timeRemaining = hardware.timeToEmpty
        }
        if let sessionStart, !hardware.isPluggedIn {
            snap.timeOnBattery = Date().timeIntervalSince(sessionStart)
        }
        snapshot = snap
    }

    private func refreshProfile() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let profile = BatteryProfile.load()
            DispatchQueue.main.async {
                self?.profile = profile
                self?.publish()
            }
        }
    }

    private func refreshEnergyMode() {
        guard !isChangingMode, !modeRefreshInFlight else { return }
        modeRefreshInFlight = true
        let pluggedIn = hardware.isPluggedIn
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let text = Shell.run("/usr/bin/pmset", ["-g", "custom"])
            let mode = EnergyModeParser.parse(text).mode(pluggedIn: pluggedIn)
            DispatchQueue.main.async {
                guard let self else { return }
                self.modeRefreshInFlight = false
                guard !self.isChangingMode else { return }
                if let mode {
                    self.energyMode = mode
                    self.energyModeReady = true
                    self.publish()
                }
            }
        }
    }

    private func refreshSession() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let log = Shell.run("/usr/bin/pmset", ["-g", "log"])
            let start = PowerLog.batterySessionStart(in: log)
            DispatchQueue.main.async {
                self?.applySession(logStart: start)
            }
        }
    }

    private func applySession(logStart: Date?) {
        guard !hardware.isPluggedIn else {
            sessionStart = nil
            UserDefaults.standard.removeObject(forKey: sessionKey)
            publish()
            return
        }
        if let logStart {
            sessionStart = logStart
            saveSession()
        } else if sessionStart == nil {
            sessionStart = savedSession() ?? Date()
            saveSession()
        }
        publish()
    }

    private func savedSession() -> Date? {
        let interval = UserDefaults.standard.double(forKey: sessionKey)
        guard interval > 0 else { return nil }
        return Date(timeIntervalSince1970: interval)
    }

    private func saveSession() {
        guard let sessionStart else { return }
        UserDefaults.standard.set(sessionStart.timeIntervalSince1970, forKey: sessionKey)
    }

    private func makeTimer(interval: TimeInterval, block: @escaping () -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: true) { _ in block() }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}

enum EnergyModeController {
    static func set(pluggedIn: Bool, mode: EnergyMode) -> ModeChangeResult {
        let flag = pluggedIn ? "-c" : "-b"
        let source = "do shell script \"/usr/bin/pmset \(flag) powermode \(mode.rawValue)\" with administrator privileges"
        var error: NSDictionary?
        let script = NSAppleScript(source: source)
        _ = script?.executeAndReturnError(&error)
        guard let error else { return .success }
        let number = (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue
        if number == -128 { return .canceled }
        let message = (error[NSAppleScript.errorMessage] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if message?.localizedCaseInsensitiveContains("user cancel") == true { return .canceled }
        let trimmed = message.map { line in
            String(line.split(separator: "\n").first ?? "")
        } ?? "Couldn't change the energy mode."
        return .failed(trimmed.isEmpty ? "Couldn't change the energy mode." : trimmed)
    }
}
