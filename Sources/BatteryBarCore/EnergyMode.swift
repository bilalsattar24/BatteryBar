import Foundation

enum EnergyMode: Int, Equatable {
    case automatic = 0
    case lowPower = 1
    case highPower = 2

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .lowPower: "Low Power"
        case .highPower: "High Power"
        }
    }

    /// Less power on the left, more power on the right.
    static let displayOrder: [EnergyMode] = [.lowPower, .automatic, .highPower]
}

struct PowerModeSettings: Equatable {
    var battery: Int?
    var ac: Int?

    func mode(pluggedIn: Bool) -> EnergyMode? {
        let raw = pluggedIn ? ac : battery
        guard let raw else { return nil }
        return EnergyMode(rawValue: raw)
    }
}

enum EnergyModeParser {
    static func parse(_ text: String) -> PowerModeSettings {
        var settings = PowerModeSettings()
        var section = ""
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Battery Power") {
                section = "battery"
                continue
            }
            if line.hasPrefix("AC Power") {
                section = "ac"
                continue
            }
            guard line.hasPrefix("powermode") else { continue }
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let last = parts.last, let value = Int(last) else { continue }
            if section == "battery" { settings.battery = value }
            if section == "ac" { settings.ac = value }
        }
        return settings
    }
}

enum ModeChangeResult: Equatable {
    case success
    case canceled
    case failed(String)
}
