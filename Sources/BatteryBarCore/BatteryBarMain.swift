import AppKit
import Darwin
import Foundation

public enum BatteryBarMain {
    private static let delegate = AppDelegate()
    private static var lockFD: Int32 = -1

    public static func start() {
        if CommandLine.arguments.contains("--self-test") {
            exit(SelfTest.run() ? 0 : 1)
        }
        if CommandLine.arguments.contains("--dump") {
            dump()
            return
        }
        guard acquireLock() else {
            fputs("Battery Bar is already running.\n", stderr)
            return
        }
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    private static func dump() {
        let hardware = BatteryReader.readHardware()
        let profile = BatteryProfile.load()
        let log = Shell.run("/usr/bin/pmset", ["-g", "log"])
        let session = PowerLog.batterySessionStart(in: log)
        let modes = EnergyModeParser.parse(Shell.run("/usr/bin/pmset", ["-g", "custom"]))
        let mode = modes.mode(pluggedIn: hardware.isPluggedIn)
        let health = BatteryMath.healthPercent(currentMax: hardware.currentMaxMah, design: hardware.originalMaxMah)
        let onBattery = session.map { Date().timeIntervalSince($0) }
        let remaining = hardware.isCharging ? hardware.timeToFull : hardware.timeToEmpty

        let lines = [
            "Charge: \(hardware.percent)%  \(Format.mah(hardware.currentMah))",
            "Current Max: \(Format.mah(hardware.currentMaxMah))",
            "Original Max: \(Format.mah(hardware.originalMaxMah))",
            "Health: \(health.map { "\($0)%" } ?? "—")",
            "Health Status: \(profile.healthStatus)",
            "Time on Battery: \(Format.duration(hardware.isPluggedIn ? nil : onBattery))",
            "Time Remaining: \(Format.duration(remaining))",
            "Cycles: \(Format.cycles(hardware.cycleCount))",
            "Age: \(profile.age)",
            "Manufacture Date: \(profile.manufactureDate)",
            "Temperature: \(Format.temperature(hardware.temperatureC))",
            "Power Usage: \(Format.watts(hardware.watts))",
            "Amperage: \(Format.milliamps(hardware.milliamps))",
            "Voltage: \(Format.volts(fromMillivolts: hardware.millivolts))",
            "Energy Mode: \(mode?.title ?? "Unknown") (\(hardware.isPluggedIn ? "power adapter" : "battery"))",
            "Charging: \(hardware.isCharging)",
            "Plugged in: \(hardware.isPluggedIn)",
        ]
        print(lines.joined(separator: "\n"))
    }

    private static func acquireLock() -> Bool {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/BatteryBar", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return true
        }
        let url = directory.appendingPathComponent("instance.lock")
        let fd = open(url.path, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else { return true }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            return false
        }
        lockFD = fd
        return true
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = BatteryModel()
    var status: StatusBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.start()
        status = StatusBarController(model: model)
        if CommandLine.arguments.contains("--show") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.status?.showPanel()
            }
        }
    }
}
