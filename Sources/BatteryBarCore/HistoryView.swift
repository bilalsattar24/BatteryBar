import AppKit
import SwiftUI

struct HistoryPage {
    var batteries: [StoredBattery]
    var selected: StoredBattery?
    var points: [HistoryPoint]
    var totals: HistoryTotals
    var sessions: [ChargeSession]
}

final class HistoryScreenModel: ObservableObject {
    @Published var batteries: [StoredBattery] = []
    @Published var selectedSerial: String?
    @Published var metric: HistoryMetric = .charge
    @Published var range: HistoryRange = .week
    @Published var periodEnd = Date()
    @Published var points: [HistoryPoint] = []
    @Published var totals = HistoryTotals()
    @Published var sessions: [ChargeSession] = []
    @Published var importing = HistoryStore.shared.importing
    @Published var loading = false
    @Published var hovered: HistoryPoint?
    @Published var selectedSession: ChargeSession?
    @Published var sessionDetail: SessionDetail?
    @Published var sessionHover: HistoryPoint?

    var currentSerial = "unknown"

    var selectedBattery: StoredBattery? {
        batteries.first { $0.serial == selectedSerial } ?? batteries.first
    }

    func reload() {
        importing = HistoryStore.shared.importing
        loading = true
        HistoryStore.shared.load(
            serial: selectedSerial,
            metric: metric,
            range: range,
            end: periodEnd,
            currentSerial: currentSerial
        ) { [weak self] page in
            guard let self else { return }
            self.batteries = page.batteries
            self.selectedSerial = page.selected?.serial
            self.points = page.points
            self.totals = page.totals
            self.sessions = page.sessions
            self.importing = HistoryStore.shared.importing
            self.loading = false
        }
    }

    func showLatest() {
        if let battery = selectedBattery, !battery.isCurrent {
            periodEnd = battery.lastSeen
        } else {
            periodEnd = Date()
        }
        reload()
    }

    func chooseBattery(_ serial: String?) {
        guard serial != selectedSerial else { return }
        selectedSerial = serial
        if let battery = batteries.first(where: { $0.serial == serial }) {
            periodEnd = battery.isCurrent ? Date() : battery.lastSeen
        }
        reload()
    }

    var latestEnd: Date {
        if let battery = selectedBattery, !battery.isCurrent {
            return battery.lastSeen
        }
        return Date()
    }

    func canStep(_ direction: Int) -> Bool {
        guard let battery = selectedBattery else { return false }
        if direction > 0 {
            return periodEnd < latestEnd.addingTimeInterval(-60)
        }
        return periodEnd.addingTimeInterval(-range.duration) > battery.firstSeen.addingTimeInterval(60)
    }

    func step(_ direction: Int) {
        guard canStep(direction) else { return }
        var proposed = periodEnd.addingTimeInterval(range.duration * Double(direction))
        let earliest = (selectedBattery?.firstSeen ?? proposed).addingTimeInterval(range.duration)
        proposed = min(max(proposed, earliest), latestEnd)
        periodEnd = proposed
        reload()
    }

    func open(_ session: ChargeSession) {
        selectedSession = session
        sessionDetail = nil
        sessionHover = nil
        guard let serial = selectedSerial ?? selectedBattery?.serial else { return }
        HistoryStore.shared.loadSession(serial: serial, from: session.start, to: session.end) { [weak self] detail in
            guard let self, self.selectedSession?.start == session.start else { return }
            self.sessionDetail = detail
        }
    }

    func closeSession() {
        selectedSession = nil
        sessionDetail = nil
        sessionHover = nil
    }
}

struct HistoryView: View {
    @ObservedObject var model: HistoryScreenModel

    var body: some View {
        Group {
            if let session = model.selectedSession {
                sessionScreen(session)
            } else {
                historyScreen
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { model.reload() }
        .onReceive(NotificationCenter.default.publisher(for: .historyStoreDidUpdate)) { _ in
            model.reload()
        }
        .onChange(of: model.metric) { _, _ in model.hovered = nil; model.reload() }
        .onChange(of: model.range) { _, _ in model.hovered = nil; model.reload() }
    }

    private var historyScreen: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            if model.importing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Bringing in your Battery Health history. The first time takes a moment.")
                        .foregroundStyle(.secondary)
                }
                .font(.system(size: 12))
            }
            HistoryChart(points: model.points, metric: model.metric, range: model.range, empty: emptyChartMessage, hover: $model.hovered)
            totals
            sessions
        }
    }

    private func sessionScreen(_ session: ChargeSession) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Button(action: model.closeSession) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                    Text("History")
                }
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Color(nsColor: .systemBlue))

            VStack(alignment: .leading, spacing: 4) {
                Text(session.title)
                    .font(.system(size: 22, weight: .semibold))
                Text(sessionSpan(session))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Text("\(session.startPercent)% → \(session.endPercent)%")
                    .font(.system(size: 28, weight: .medium))
                    .monospacedDigit()
                    .padding(.top, 4)
            }

            HistoryChart(
                points: model.sessionDetail?.charge ?? [],
                metric: .charge,
                range: session.duration < 36 * 3600 ? .day : .week,
                empty: model.sessionDetail == nil ? "Loading this session…" : "Not enough samples to draw this session.",
                hover: $model.sessionHover
            )

            HStack(spacing: 10) {
                summaryCard("Duration", Format.duration(session.duration), systemImage: "clock")
                summaryCard("Charge", session.milliampChange.map(signedMah) ?? "—", systemImage: "battery.100percent")
                summaryCard("Energy", wattHoursText(session.wattHours), systemImage: "bolt.fill")
            }

            VStack(spacing: 0) {
                detailRow("Average power", wattsText(model.sessionDetail?.averageWatts))
                Divider()
                detailRow("Peak power", wattsText(model.sessionDetail?.peakWatts))
                Divider()
                detailRow("Temperature", temperatureText)
                Divider()
                detailRow("Samples", model.sessionDetail.map { "\($0.sampleCount)" } ?? "—")
            }
            .padding(.horizontal, 12)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
        }
    }

    private func wattHoursText(_ wattHours: Double?) -> String {
        guard let wattHours else { return "—" }
        return String(format: "%.1f Wh", wattHours)
    }

    private var temperatureText: String {
        guard let low = model.sessionDetail?.lowTemperature, let high = model.sessionDetail?.highTemperature else { return "—" }
        if abs(high - low) < 0.5 { return String(format: "%.1f°C", low) }
        return String(format: "%.1f–%.1f°C", low, high)
    }

    private func wattsText(_ watts: Double?) -> String {
        guard let watts else { return "—" }
        return String(format: "%.1f W", watts)
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .font(.system(size: 13))
        .padding(.vertical, 9)
    }

    private func sessionSpan(_ session: ChargeSession) -> String {
        let start = sessionWhen(session.start)
        let end = session.end.formatted(.dateTime.hour().minute())
        if Calendar.current.isDate(session.start, inSameDayAs: session.end) {
            return "\(start) – \(end)"
        }
        return "\(start) – \(sessionWhen(session.end))"
    }

    private var emptyChartMessage: String? {
        guard model.points.isEmpty, !model.importing, !model.loading else { return nil }
        return "Nothing recorded in this period."
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 16) {
                batteryMenu
                Spacer(minLength: 12)
                Picker("Chart", selection: $model.metric) {
                    ForEach(HistoryMetric.allCases) { metric in
                        Text(metric.title).tag(metric)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 240)
                .accessibilityLabel("Chart")
            }
            HStack(spacing: 10) {
                Picker("Range", selection: $model.range) {
                    ForEach(HistoryRange.allCases) { range in
                        Text(range.title).tag(range)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 280)
                .accessibilityLabel("Time range")
                Spacer(minLength: 8)
                periodStepper
            }
        }
    }

    private var batteryMenu: some View {
        VStack(alignment: .leading, spacing: 2) {
            if model.batteries.count > 1 {
                Picker("Battery", selection: serialBinding) {
                    ForEach(model.batteries) { battery in
                        Text(batteryMenuTitle(battery)).tag(Optional(battery.serial))
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            } else {
                Text(model.selectedBattery?.title ?? "History")
                    .font(.system(size: 15, weight: .semibold))
            }
            if let battery = model.selectedBattery, !battery.isCurrent {
                Text("Another battery · \(battery.dateSpan)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var periodStepper: some View {
        HStack(spacing: 2) {
            stepButton(direction: -1)
            Text(periodLabel)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(minWidth: 168)
                .multilineTextAlignment(.center)
            stepButton(direction: 1)
        }
    }

    private func stepButton(direction: Int) -> some View {
        Button {
            model.step(direction)
        } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.borderless)
        .disabled(!model.canStep(direction))
        .accessibilityLabel(direction < 0 ? "Previous period" : "Next period")
    }

    private var totals: some View {
        HStack(spacing: 10) {
            summaryCard("On battery", Format.duration(model.totals.onBattery), systemImage: "battery.50percent")
            summaryCard("Charging", Format.duration(model.totals.charging), systemImage: "bolt.fill")
            summaryCard("Fully charged", Format.duration(model.totals.fullyCharged), systemImage: "battery.100percent")
        }
    }

    private func summaryCard(_ title: String, _ value: String, systemImage: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.system(size: 18, weight: .medium))
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private var sessions: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Sessions")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            if model.sessions.isEmpty {
                Text(model.importing ? "Sessions appear when the import finishes." : "No charge or discharge in this period.")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(model.sessions.enumerated()), id: \.element.id) { index, session in
                        sessionRow(session)
                        if index < model.sessions.count - 1 {
                            Divider().padding(.leading, 28)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
            }
        }
    }

    private func sessionRow(_ session: ChargeSession) -> some View {
        Button {
            model.open(session)
        } label: {
            sessionRowLabel(session)
        }
        .buttonStyle(.plain)
    }

    private func sessionRowLabel(_ session: ChargeSession) -> some View {
        HStack(spacing: 10) {
            Image(systemName: session.pluggedIn ? "bolt.fill" : "battery.100percent")
                .font(.system(size: 12))
                .foregroundStyle(session.pluggedIn ? Color(nsColor: .systemGreen) : Color.orange)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.title)
                    .font(.system(size: 13))
                Text(sessionWhen(session.start))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text("\(session.startPercent)% → \(session.endPercent)%")
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            VStack(alignment: .trailing, spacing: 1) {
                if let change = session.milliampChange {
                    Text(signedMah(change))
                }
                if let wattHours = session.wattHours {
                    Text(wattHoursText(wattHours))
                }
            }
            .font(.system(size: 12))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .frame(width: 96, alignment: .trailing)
            Text(Format.duration(session.duration))
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .frame(width: 64, alignment: .trailing)
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
    }

    private var serialBinding: Binding<String?> {
        Binding(
            get: { model.selectedSerial },
            set: { model.chooseBattery($0) }
        )
    }

    private var periodLabel: String {
        let start = model.periodEnd.addingTimeInterval(-model.range.duration)
        let format = Date.FormatStyle(date: .abbreviated, time: .omitted)
        return "\(start.formatted(format)) – \(model.periodEnd.formatted(format))"
    }

    private func batteryMenuTitle(_ battery: StoredBattery) -> String {
        "\(battery.title) · \(battery.dateSpan)"
    }

    private func sessionWhen(_ date: Date) -> String {
        let time = date.formatted(.dateTime.hour().minute())
        if Calendar.current.isDateInToday(date) { return "Today, \(time)" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday, \(time)" }
        return date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    private func signedMah(_ value: Int) -> String {
        let sign = value > 0 ? "+" : ""
        return "\(sign)\(value) mAh"
    }
}

struct HistoryChart: View {
    var points: [HistoryPoint]
    var metric: HistoryMetric
    var range: HistoryRange
    var empty: String?
    @Binding var hover: HistoryPoint?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            readout
            HStack(alignment: .center, spacing: 8) {
                yAxis
                    .frame(width: 32)
                plot
            }
            .frame(height: 196)
            HStack {
                Text(dateLabel(points.first?.date))
                Spacer()
                Text(dateLabel(points.last?.date))
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.leading, 40)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private var readout: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(readoutValue)
                .font(.system(size: 22, weight: .medium))
                .monospacedDigit()
            Text(readoutCaption)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(height: 28)
    }

    private var readoutValue: String {
        if let hover { return formatted(hover.value) }
        if let last = points.last { return formatted(last.value) }
        return "—"
    }

    private var readoutCaption: String {
        if let hover { return dateLabel(hover.date, withTime: true) }
        if points.isEmpty { return empty ?? "" }
        switch metric {
        case .charge, .health:
            let low = points.map(\.value).min() ?? 0
            let high = points.map(\.value).max() ?? 0
            return "Low \(formatted(low))  ·  High \(formatted(high))"
        case .power:
            let average = points.map(\.value).reduce(0, +) / Double(points.count)
            let peak = points.map(\.value).max() ?? 0
            return "Average \(formatted(average))  ·  Peak \(formatted(peak))"
        }
    }

    private var yAxis: some View {
        VStack {
            Text(axisText(domain.upper))
            Spacer()
            Text(axisText((domain.upper + domain.lower) / 2))
            Spacer()
            Text(axisText(domain.lower))
        }
        .font(.system(size: 10))
        .foregroundStyle(.tertiary)
        .monospacedDigit()
    }

    private var plot: some View {
        GeometryReader { geo in
            Canvas { context, size in
                drawChart(context: context, size: size)
            }
            .overlay {
                Color.clear
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            hover = point(at: location.x, width: geo.size.width)
                        case .ended:
                            hover = nil
                        }
                    }
            }
            .overlay {
                if empty != nil {
                    Text(empty ?? "")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private var domain: (lower: Double, upper: Double) {
        let values = points.map(\.value)
        switch metric {
        case .charge:
            return (0, 100)
        case .health:
            let lower = max(0, (values.min() ?? 80) - 2)
            return (lower, max(lower + 1, (values.max() ?? 100) + 2))
        case .power:
            return (0, max(1, values.max() ?? 1))
        }
    }

    private func drawChart(context: GraphicsContext, size: CGSize) {
        var grid = Path()
        for fraction in [0.0, 0.5, 1.0] {
            let y = size.height * (1 - fraction)
            grid.move(to: CGPoint(x: 0, y: y))
            grid.addLine(to: CGPoint(x: size.width, y: y))
        }
        context.stroke(grid, with: .color(.primary.opacity(0.08)), lineWidth: 1)

        guard points.count > 1 else { return }
        let span = max(domain.upper - domain.lower, 0.001)
        func yPosition(_ value: Double) -> CGFloat {
            let clamped = min(domain.upper, max(domain.lower, value))
            return size.height - CGFloat((clamped - domain.lower) / span) * size.height
        }
        var line = Path()
        for (index, point) in points.enumerated() {
            let x = size.width * CGFloat(index) / CGFloat(points.count - 1)
            let y = yPosition(point.value)
            if index == 0 { line.move(to: CGPoint(x: x, y: y)) }
            else { line.addLine(to: CGPoint(x: x, y: y)) }
        }
        var fill = line
        fill.addLine(to: CGPoint(x: size.width, y: size.height))
        fill.addLine(to: CGPoint(x: 0, y: size.height))
        fill.closeSubpath()
        context.fill(fill, with: .color(chartColor.opacity(0.18)))
        context.stroke(line, with: .color(chartColor), style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))

        if let hover, let index = points.firstIndex(where: { $0.date == hover.date }) {
            let x = size.width * CGFloat(index) / CGFloat(points.count - 1)
            let y = yPosition(hover.value)
            var marker = Path()
            marker.move(to: CGPoint(x: x, y: 0))
            marker.addLine(to: CGPoint(x: x, y: size.height))
            context.stroke(marker, with: .color(.primary.opacity(0.28)), lineWidth: 1)
            let dot = Path(ellipseIn: CGRect(x: x - 3.5, y: y - 3.5, width: 7, height: 7))
            context.fill(dot, with: .color(chartColor))
        }
    }

    private func point(at x: CGFloat, width: CGFloat) -> HistoryPoint? {
        guard points.count > 1, width > 0 else { return points.first }
        let fraction = min(1, max(0, x / width))
        let index = Int((fraction * CGFloat(points.count - 1)).rounded())
        return points[index]
    }

    private func axisText(_ value: Double) -> String {
        switch metric {
        case .charge, .health:
            return "\(Int(value.rounded()))"
        case .power:
            return value >= 10 ? "\(Int(value.rounded()))" : String(format: "%.0f", value)
        }
    }

    private func formatted(_ value: Double) -> String {
        switch metric {
        case .charge, .health:
            return "\(Int(value.rounded()))%"
        case .power:
            return String(format: "%.1f W", value)
        }
    }

    private func dateLabel(_ date: Date?, withTime: Bool = false) -> String {
        guard let date else { return "" }
        if range == .day || withTime {
            return date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    private var chartColor: Color {
        switch metric {
        case .charge: Color(nsColor: .systemBlue)
        case .power: Color.orange
        case .health: Color(nsColor: .systemGreen)
        }
    }
}

final class HistoryWindowController {
    private var window: NSWindow?
    private let model = HistoryScreenModel()

    func show(currentSerial: String) {
        model.currentSerial = currentSerial
        if window == nil {
            let host = NSHostingController(rootView: HistoryView(model: model))
            let window = NSWindow(contentViewController: host)
            window.title = "History"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.backgroundColor = .windowBackgroundColor
            window.minSize = NSSize(width: 760, height: 640)
            self.window = window
            window.setContentSize(Self.contentSize(fitting: NSSize(width: 840, height: 980)))
        }
        NSApp.activate()
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        model.reload()
    }

    /// Tall enough for the chart, the three totals, and the full session list.
    private static func contentSize(fitting desired: NSSize) -> NSSize {
        guard let visible = (NSScreen.main?.visibleFrame.size) else { return desired }
        let titleBar: CGFloat = 28
        return NSSize(
            width: min(desired.width, visible.width - 40),
            height: min(desired.height, visible.height - titleBar - 16)
        )
    }
}
