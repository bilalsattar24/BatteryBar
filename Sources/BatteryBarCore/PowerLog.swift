import Foundation

enum PowerSource: Equatable {
    case ac
    case battery
}

enum PowerLog {
    /// Wall-clock start of the current battery session, from `pmset -g log`.
    /// Returns nil when the log's latest source is AC power.
    static func batterySessionStart(in log: String) -> Date? {
        let pattern = #"^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\s+([+-]\d{4}).*\bUsing (AC|Battery|Batt)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]

        var last: PowerSource?
        var sessionStart: Date?
        for line in log.split(separator: "\n", omittingEmptySubsequences: true) {
            let text = String(line)
            let range = NSRange(text.startIndex..., in: text)
            guard let match = regex.firstMatch(in: text, range: range),
                  let day = Range(match.range(at: 1), in: text),
                  let offset = Range(match.range(at: 2), in: text),
                  let sourceRange = Range(match.range(at: 3), in: text),
                  let date = date(String(text[day]), offset: String(text[offset]), formatter: formatter)
            else { continue }

            let token = text[sourceRange].uppercased()
            let source: PowerSource = token.hasPrefix("AC") ? .ac : .battery
            guard source != last else { continue }
            sessionStart = source == .battery ? date : nil
            last = source
        }
        return last == .battery ? sessionStart : nil
    }

    private static func date(_ day: String, offset: String, formatter: ISO8601DateFormatter) -> Date? {
        guard offset.count == 5 else { return nil }
        let hours = offset.dropFirst().prefix(2)
        let minutes = offset.suffix(2)
        let iso = day.replacingOccurrences(of: " ", with: "T") + "\(offset.prefix(1))\(hours):\(minutes)"
        return formatter.date(from: iso)
    }
}
