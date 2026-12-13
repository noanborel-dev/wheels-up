import Foundation

/// Reads the events out of a calendar feed (the .ics text Google Calendar serves at a calendar's secret address).
public enum ICS {
    struct Raw {
        var uid = "", title = "Untitled"
        var start: Date?, end: Date?
        var allDay = false, attendees = 0, cancelled = false
        var rule: [String: String] = [:]
        var excluded: [Date] = []
        var replaces: Date?
    }

    public static func blocks(from text: String, in window: DateInterval) -> [CalendarBlock] {
        let events = parse(text)
        var moved: [String: [Date]] = [:]
        for e in events { if let r = e.replaces { moved[e.uid, default: []].append(r) } }

        var out: [CalendarBlock] = []
        for e in events where !e.cancelled {
            guard let start = e.start else { continue }
            let length = (e.end ?? start.addingTimeInterval(e.allDay ? 86400 : 3600)).timeIntervalSince(start)
            let starts = e.rule.isEmpty ? [start] : occurrences(of: e, first: start, until: window.end, skipping: e.excluded + (moved[e.uid] ?? []))
            for s in starts where s < window.end && s.addingTimeInterval(length) > window.start {
                out.append(CalendarBlock(title: e.title, start: s, end: s.addingTimeInterval(length), allDay: e.allDay, guests: max(0, e.attendees - 1)))
            }
        }
        return out.sorted { $0.start < $1.start }
    }

    static func parse(_ text: String) -> [Raw] {
        // long lines are folded: a line starting with a space continues the one before
        var lines: [String] = []
        for line in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: true) {
            if (line.hasPrefix(" ") || line.hasPrefix("\t")), !lines.isEmpty { lines[lines.count - 1] += line.dropFirst() }
            else { lines.append(String(line)) }
        }
        var events: [Raw] = [], cur: Raw?
        for line in lines {
            if line == "BEGIN:VEVENT" { cur = Raw(); continue }
            if line == "END:VEVENT" { if let c = cur { events.append(c) }; cur = nil; continue }
            guard cur != nil, let colon = splitPoint(line) else { continue }
            let head = line[..<colon], value = String(line[line.index(after: colon)...])
            let parts = head.split(separator: ";").map(String.init)
            let params = Dictionary(parts.dropFirst().compactMap { p -> (String, String)? in
                let kv = p.split(separator: "=", maxSplits: 1).map(String.init)
                return kv.count == 2 ? (kv[0], kv[1]) : nil
            }, uniquingKeysWith: { a, _ in a })
            switch parts.first ?? "" {
            case "UID": cur!.uid = value
            case "SUMMARY": cur!.title = value.replacingOccurrences(of: "\\,", with: ",").replacingOccurrences(of: "\\;", with: ";").replacingOccurrences(of: "\\n", with: " ")
            case "DTSTART":
                cur!.allDay = params["VALUE"] == "DATE"
                cur!.start = date(value, tz: params["TZID"])
            case "DTEND": cur!.end = date(value, tz: params["TZID"])
            case "ATTENDEE": cur!.attendees += 1
            case "STATUS": cur!.cancelled = value == "CANCELLED"
            case "RRULE":
                for pair in value.split(separator: ";") {
                    let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
                    if kv.count == 2 { cur!.rule[kv[0]] = kv[1] }
                }
            case "EXDATE": cur!.excluded += value.split(separator: ",").compactMap { date(String($0), tz: params["TZID"]) }
            case "RECURRENCE-ID": cur!.replaces = date(value, tz: params["TZID"])
            default: break
            }
        }
        return events
    }

    /// The colon that ends the property name, ignoring colons inside quoted parameter values.
    static func splitPoint(_ line: String) -> String.Index? {
        var quoted = false
        for i in line.indices {
            if line[i] == "\"" { quoted.toggle() }
            if line[i] == ":" && !quoted { return i }
        }
        return nil
    }

    static func date(_ value: String, tz: String?) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        if value.count == 8 {
            f.dateFormat = "yyyyMMdd"; f.timeZone = .current
        } else if value.hasSuffix("Z") {
            f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"; f.timeZone = TimeZone(identifier: "UTC")
        } else {
            f.dateFormat = "yyyyMMdd'T'HHmmss"; f.timeZone = tz.flatMap(TimeZone.init(identifier:)) ?? .current
        }
        return f.date(from: value)
    }

    static func occurrences(of e: Raw, first: Date, until end: Date, skipping: [Date]) -> [Date] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let interval = Int(e.rule["INTERVAL"] ?? "1") ?? 1
        let limit = e.rule["UNTIL"].flatMap { date($0, tz: nil) } ?? end
        let maxCount = Int(e.rule["COUNT"] ?? "") ?? Int.max
        let names = ["SU": 1, "MO": 2, "TU": 3, "WE": 4, "TH": 5, "FR": 6, "SA": 7]
        let days = Set((e.rule["BYDAY"] ?? "").split(separator: ",").compactMap { names[String($0.suffix(2))] })
        let firstDay = cal.startOfDay(for: first)
        var out: [Date] = [], n = 0, d = first, count = 0
        while d <= min(limit, end), count < maxCount, n < 4000 {
            let c = cal.dateComponents([.weekday, .day, .month], from: d), f = cal.dateComponents([.day, .month], from: first)
            let gap = cal.dateComponents([.day], from: firstDay, to: cal.startOfDay(for: d)).day ?? 0
            let hit: Bool
            switch e.rule["FREQ"] ?? "" {
            case "DAILY": hit = gap % interval == 0
            case "WEEKLY": hit = (gap / 7) % interval == 0 && (days.isEmpty ? gap % 7 == 0 : days.contains(c.weekday ?? 0))
            case "MONTHLY": hit = c.day == f.day
            case "YEARLY": hit = c.day == f.day && c.month == f.month
            default: hit = n == 0
            }
            if hit {
                count += 1
                if !skipping.contains(d) { out.append(d) }
            }
            n += 1
            d = first.addingTimeInterval(Double(n) * 86400)
        }
        return out
    }
}
