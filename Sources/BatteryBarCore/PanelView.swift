import AppKit
import SwiftUI

struct PanelView: View {
    @ObservedObject var model: BatteryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            energySection
            sectionRule
            chargeSection
            sectionRule
            batterySection
            sectionRule
            historyButton
            sectionRule
            footer
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .frame(width: 320)
        .fixedSize(horizontal: true, vertical: true)
    }

    private var energySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Energy Mode")
            Picker("Energy Mode", selection: modeBinding) {
                ForEach(EnergyMode.displayOrder, id: \.rawValue) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(!model.energyModeReady || model.isChangingMode)
            Text(model.energyCaption)
                .font(.system(size: 11))
                .foregroundStyle(model.modeError == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.bottom, 10)
    }

    private var chargeSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            sectionTitle("Charge")
            HStack(alignment: .firstTextBaseline) {
                Text(Format.mah(model.snapshot.currentMah))
                Spacer(minLength: 8)
                Text(Format.percent(model.snapshot.percent))
            }
            .font(.system(size: 15, weight: .medium))
            .monospacedDigit()
            chargeBar
                .padding(.bottom, 2)
            row("Current Max", Format.mah(model.snapshot.currentMaxMah))
            row("Original Max", Format.mah(model.snapshot.originalMaxMah))
            row("Health", model.snapshot.healthPercent.map { "\($0)%" } ?? "—")
            row("Health Status", model.snapshot.healthStatus)
            row("Time on Battery", Format.duration(model.snapshot.timeOnBattery))
            row("Time Remaining", model.snapshot.timeRemainingText)
        }
        .padding(.vertical, 10)
    }

    private var batterySection: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionTitle("Battery")
                .padding(.bottom, 7)
            row("Cycles", Format.cycles(model.snapshot.cycleCount))
            row("Age", model.snapshot.age)
            row("Manufacture Date", model.snapshot.manufactureDate)
            row("Temperature", Format.temperature(model.snapshot.temperatureC))
            row("Power Usage", Format.watts(model.snapshot.watts))
            row("Amperage", Format.milliamps(model.snapshot.milliamps))
            row("Voltage", Format.volts(fromMillivolts: model.snapshot.millivolts))
        }
        .padding(.vertical, 10)
    }

    private var historyButton: some View {
        Button("History") { model.showHistory() }
            .buttonStyle(.borderless)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Color(nsColor: .systemBlue))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
    }

    private var footer: some View {
        HStack {
            Toggle("Launch at Login", isOn: Binding(
                get: { model.launchAtLogin },
                set: { model.setLaunchAtLogin($0) }
            ))
            .toggleStyle(.checkbox)
            .font(.system(size: 12))
            Spacer(minLength: 8)
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(.borderless)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(.top, 8)
    }

    private var chargeBar: some View {
        GeometryReader { geo in
            let width = geo.size.width * CGFloat(model.snapshot.percent) / 100
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule()
                    .fill(model.snapshot.isCharging ? Color.green : Color.orange)
                    .frame(width: max(0, width))
            }
        }
        .frame(height: 6)
        .animation(.easeOut(duration: 0.25), value: model.snapshot.percent)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color(nsColor: .systemBlue))
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
            Spacer(minLength: 8)
            Text(value)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
        .font(.system(size: 13))
        .padding(.vertical, 2.5)
    }

    private var sectionRule: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(height: 1)
    }

    private var modeBinding: Binding<EnergyMode> {
        Binding(
            get: { model.energyMode },
            set: { model.setEnergyMode($0) }
        )
    }
}

struct RoundedEffectView: NSViewRepresentable {
    var cornerRadius: CGFloat = 14

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = EffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.cornerRadius = cornerRadius
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}

    final class EffectView: NSVisualEffectView {
        var cornerRadius: CGFloat = 14

        override func updateLayer() {
            super.updateLayer()
            layer?.cornerRadius = cornerRadius
            layer?.masksToBounds = true
            layer?.borderWidth = 1
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
        }
    }
}
