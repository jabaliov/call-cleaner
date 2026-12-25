import Foundation

enum CallFilter: String, Codable, CaseIterable, Sendable {
    case none, missed, exceptMissed, exceptMissedDay, all

    /// Calls nobody answered stay as a record until the two of you talk.
    var keepsAttempts: Bool { self == .exceptMissed || self == .exceptMissedDay }
    /// Changing to this deletes calls that would have stayed, so it needs a clear yes first.
    func deletesMore(than other: CallFilter) -> Bool { Self.allCases.firstIndex(of: self)! > Self.allCases.firstIndex(of: other)! }
}

enum Delay: Int, Codable, CaseIterable, Sendable {
    case none = 0, hour = 3600, day = 86400
}

/// Hours in which Automatic Cleanup may work. Minutes since midnight; the range may cross midnight.
struct Schedule: Codable, Equatable, Sendable {
    var enabled = false
    var from = 9 * 60
    var to = 17 * 60

    func allows(_ date: Date, calendar: Calendar = .current) -> Bool {
        guard enabled, from != to else { return true }
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        return from < to ? (from..<to).contains(m) : m >= from || m < to
    }
}

extension Rule {
    /// The row belongs to this person and is a kind of call that may be deleted.
    /// Where unanswered calls are kept, CleanupPlan decides which ones.
    func covers(_ desc: String) -> Bool {
        guard Match.row(desc, matches: self) else { return false }
        return switch calls {
        case .none: false
        case .all: true
        case .missed: Match.isMissed(desc)
        case .exceptMissed, .exceptMissedDay: true
        }
    }
    /// Automatic Cleanup may delete the row now.
    func isDue(_ desc: String, firstSeen: Date, now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard !calls.keepsAttempts, covers(desc), isWhollyRecent(desc, next: nil, now: now, calendar: calendar) else { return false }
        if delay == .none { return true }
        let age = CallAge.atLeast(desc, now: now, calendar: calendar) ?? now.timeIntervalSince(firstSeen)
        return age >= Double(delay.rawValue)
    }
}

extension Rule {
    /// False for calls before the day the person chose to start from, and when the day isn't clear.
    func isRecentEnough(_ desc: String, now: Date, calendar: Calendar = .current) -> Bool {
        guard let since else { return true }
        return CallAge.earliest(desc, now: now, calendar: calendar).map { $0 >= since } ?? false
    }
    /// "3 calls" shows only when the newest was. All three are recent if the row below them is.
    func isWhollyRecent(_ desc: String, next: String?, now: Date, calendar: Calendar = .current) -> Bool {
        guard since != nil, isRecentEnough(desc, now: now, calendar: calendar) else { return since == nil }
        return Match.callCount(desc) == 1 || next.map { isRecentEnough($0, now: now, calendar: calendar) } ?? false
    }
}

/// How old a call is at the very least, judging by the time its row shows.
/// Always rounds down, so a delay is never cut short.
enum CallAge {
    static func atLeast(_ desc: String, now: Date, calendar: Calendar = .current) -> TimeInterval? {
        let today = calendar.startOfDay(for: now)
        for field in Match.clean(desc).components(separatedBy: ", ").reversed() {
            let f = Match.latinDigits(field).lowercased()
            if let m = f.wholeMatch(of: /(\d{1,2}):(\d{2})(?:\s?(am|pm|ص|م))?/), var h = Int(m.1), let min = Int(m.2) {
                if let half = m.3 { h = h % 12 + (half == "pm" || half == "م" ? 12 : 0) }
                guard let t = calendar.date(bySettingHour: h, minute: min, second: 59, of: now) else { return nil }
                return max(0, now.timeIntervalSince(t))
            }
            if f == "yesterday" || f == "أمس" { return now.timeIntervalSince(today) }
            let isWeekday = weekdays.contains(f)
            if isWeekday || f.wholeMatch(of: /\d{1,4}[\/.\-]\d{1,2}[\/.\-]\d{1,4}/) != nil {
                return calendar.date(byAdding: .day, value: -1, to: today).map { now.timeIntervalSince($0) }
            }
        }
        return nil
    }
    /// The earliest moment the call can have been. Nil when the row doesn't say.
    static func earliest(_ desc: String, now: Date, calendar: Calendar = .current, dayFirst: Bool = CallAge.dayFirst) -> Date? {
        let today = calendar.startOfDay(for: now)
        func back(_ days: Int) -> Date? { calendar.date(byAdding: .day, value: -days, to: today) }
        for field in Match.clean(desc).components(separatedBy: ", ").reversed() {
            let f = Match.latinDigits(field).lowercased()
            if f.wholeMatch(of: /\d{1,2}:\d{2}(?:\s?(am|pm|ص|م))?/) != nil { return today }
            if f == "yesterday" || f == "أمس" { return back(1) }
            if weekdays.contains(f) {
                return (2...7).lazy.compactMap(back).first { d in
                    ["en_US", "ar"].contains { id in
                        var c = Calendar(identifier: .gregorian); c.locale = Locale(identifier: id)
                        return c.weekdaySymbols[calendar.component(.weekday, from: d) - 1].lowercased() == f
                    }
                }
            }
            if let day = date(f, calendar, dayFirst) { return day <= today ? day : nil }
        }
        return nil
    }
    static func hasDate(_ desc: String) -> Bool {
        Match.clean(desc).components(separatedBy: ", ").last.map { date(Match.latinDigits($0), .current, dayFirst) != nil } ?? false
    }
    private static func date(_ f: String, _ calendar: Calendar, _ dayFirst: Bool) -> Date? {
        guard let m = f.wholeMatch(of: /(\d{1,4})[\/.\-](\d{1,2})[\/.\-](\d{1,4})/), let a = Int(m.1), let b = Int(m.2), let c = Int(m.3) else { return nil }
        let (year, mo, d) = m.1.count == 4 ? (a, b, c) : dayFirst ? (c, b, a) : (c, a, b)
        let y = year < 100 ? year + 2000 : year
        guard (1...12).contains(mo), (1...31).contains(d) else { return nil }
        return calendar.date(from: DateComponents(year: y, month: mo, day: d))
    }
    static let dayFirst: Bool = {
        let f = DateFormatter.dateFormat(fromTemplate: "ddMMyyyy", options: 0, locale: .current) ?? "dd/MM/yyyy"
        guard let d = f.firstIndex(of: "d"), let m = f.firstIndex(of: "M") else { return true }
        return d < m
    }()
    private static let weekdays: Set<String> = {
        var s = Set<String>()
        for id in ["en_US", "ar"] {
            var c = Calendar(identifier: .gregorian); c.locale = Locale(identifier: id)
            s.formUnion(c.weekdaySymbols.map { $0.lowercased() })
        }
        return s
    }()
}

extension Match {
    static func latinDigits(_ s: String) -> String {
        String(s.map { c in c.isNumber ? c.wholeNumberValue.flatMap { (0...9).contains($0) ? Character(String($0)) : nil } ?? c : c })
    }
    static func isMissed(_ desc: String) -> Bool {
        clean(desc).lowercased().components(separatedBy: ", ").contains { $0 == "missed" || $0.hasPrefix("missed ") || $0.contains("فائتة") }
    }
    /// Only the words Phone uses for how a call went, such as "missed" or "outgoing". Never a name or number.
    static func statusWords(_ desc: String) -> [String] {
        let known: Set<String> = ["missed", "incoming", "outgoing", "canceled", "cancelled", "answered", "unanswered", "declined",
                                  "فائتة", "واردة", "الواردة", "صادرة", "ملغاة"]
        return clean(desc).components(separatedBy: ", ").dropFirst().flatMap { $0.lowercased().split { !$0.isLetter }.map(String.init) }.filter(known.contains)
    }
    /// The layout of a row with every name and number hidden, safe to share in a bug report.
    static func masked(_ desc: String) -> String {
        let known: Set<String> = ["missed", "missed call", "incoming", "outgoing", "mobile", "home", "work", "phone", "yesterday", "facetime audio", "facetime video"]
        return clean(desc).components(separatedBy: ", ").map { f in
            if known.contains(f.lowercased()) { return f }
            return String(f.map { $0.isNumber ? "0" : $0.isLetter ? "x" : $0 })
        }.joined(separator: ", ")
    }
}

/// Hides a name, keeping only its first letter.
func veiled(_ name: String) -> String {
    if PhoneNumber.looksLikeNumber(name) { return "•••• " + String(PhoneNumber.digits(name).suffix(2)) }
    return (name.first { $0.isLetter }.map(String.init) ?? "") + "••••"
}

struct Version: Comparable, Sendable {
    let parts: [Int]
    init?(_ s: String) {
        let p = (s.hasPrefix("v") ? String(s.dropFirst()) : s).split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !p.isEmpty, p.allSatisfy({ $0 != nil }) else { return nil }
        parts = p.compactMap { $0 }
    }
    static func == (a: Version, b: Version) -> Bool { !(a < b) && !(b < a) }
    static func < (a: Version, b: Version) -> Bool {
        for i in 0..<max(a.parts.count, b.parts.count) {
            let x = i < a.parts.count ? a.parts[i] : 0, y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y }
        }
        return false
    }
}
