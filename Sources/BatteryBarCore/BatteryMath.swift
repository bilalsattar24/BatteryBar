import Foundation

enum BatteryMath {
    /// Nominal capacity over design capacity, matching the figure Battery Health calls Health.
    static func healthPercent(currentMax: Int?, design: Int?) -> Int? {
        guard let currentMax, let design, design > 0, currentMax > 0 else { return nil }
        return Int((Double(currentMax) / Double(design) * 100).rounded())
    }

    /// Pack power from battery amperage (mA) and voltage (mV). Sign of current is ignored.
    static func watts(milliamps: Int, millivolts: Int) -> Double {
        Double(abs(milliamps)) * Double(millivolts) / 1_000_000
    }

    /// Gas-gauge `AlgoTemperature` is Celsius in 16.16 fixed point.
    /// Older packs report deci-celsius or centi-celsius instead.
    static func celsius(fromGasGauge raw: Int) -> Double? {
        let celsius: Double
        if raw > 10_000 {
            celsius = Double(raw) / 65536
        } else if raw >= 1_000 {
            celsius = Double(raw) / 100
        } else if raw >= 150 {
            celsius = Double(raw) / 10
        } else {
            celsius = Double(raw)
        }
        guard (0...90).contains(celsius) else { return nil }
        return celsius
    }

    static func parseMonthYear(_ string: String, calendar: Calendar = .current) -> Date? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.caseInsensitiveCompare("unknown") != .orderedSame else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "MMM yyyy"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        var parsed = formatter.date(from: trimmed)
        if parsed == nil {
            formatter.locale = .current
            parsed = formatter.date(from: trimmed)
        }
        guard let parsed else { return nil }
        let parts = calendar.dateComponents([.year, .month], from: parsed)
        return calendar.date(from: parts)
    }

    static func age(from manufactured: Date, now: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month], from: manufactured, to: now)
        let years = max(0, parts.year ?? 0)
        let months = max(0, parts.month ?? 0)
        switch (years, months) {
        case (0, 0):
            return "Less than a month"
        case (0, 1):
            return "1 month"
        case (0, _):
            return "\(months) months"
        case (1, 0):
            return "1 year"
        case (1, 1):
            return "1 year, 1 month"
        case (1, _):
            return "1 year, \(months) months"
        case (_, 0):
            return "\(years) years"
        case (_, 1):
            return "\(years) years, 1 month"
        default:
            return "\(years) years, \(months) months"
        }
    }

    static func healthStatus(from raw: String?) -> String {
        let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch value.lowercased() {
        case "", "unknown":
            return "Unknown"
        case "good", "normal":
            return "Normal"
        default:
            return value
        }
    }
}

enum Format {
    static func percent(_ value: Int) -> String { "\(value)%" }

    static func mah(_ value: Int?) -> String {
        guard let value else { return "—" }
        return "\(value) mAh"
    }

    static func watts(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.1f Watts", value)
    }

    static func milliamps(_ value: Int?) -> String {
        guard let value else { return "—" }
        return "\(value) mA"
    }

    static func volts(fromMillivolts value: Int?) -> String {
        guard let value else { return "—" }
        return String(format: "%.2f V", Double(value) / 1000)
    }

    static func temperature(_ celsius: Double?) -> String {
        guard let celsius else { return "—" }
        let fahrenheit = celsius * 9 / 5 + 32
        return String(format: "%.1f°C / %.1f°F", celsius, fahrenheit)
    }

    static func duration(_ interval: TimeInterval?) -> String {
        guard let interval, interval.isFinite, interval >= 0 else { return "—" }
        let minutes = Int((interval / 60).rounded())
        guard minutes < 48 * 60 else { return "—" }
        if minutes <= 0 { return "< 1m" }
        let hours = minutes / 60
        let remainder = minutes % 60
        if hours > 0, remainder > 0 { return "\(hours)h \(remainder)m" }
        if hours > 0 { return "\(hours)h" }
        return "\(remainder)m"
    }

    static func cycles(_ value: Int?) -> String {
        guard let value else { return "—" }
        return "\(value)"
    }
}
