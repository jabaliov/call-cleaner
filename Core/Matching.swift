import Foundation

/// Someone whose calls should be removed. The phone number is the identity; the name is only for display
/// and for finding rows, because the Phone app shows a saved contact's name instead of the number.
struct Person: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var numbers: [String]
    var contactID: String?
    var calls = CallFilter.all
    var delay = Delay.none

    init(name: String, numbers: [String], contactID: String? = nil, calls: CallFilter = .all, delay: Delay = .none) {
        self.name = name; self.numbers = numbers; self.contactID = contactID; self.calls = calls; self.delay = delay
    }
    /// Settings added in later versions fall back to their defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        numbers = try c.decode([String].self, forKey: .numbers)
        contactID = try c.decodeIfPresent(String.self, forKey: .contactID)
        calls = (try? c.decodeIfPresent(CallFilter.self, forKey: .calls)) ?? .all
        delay = (try? c.decodeIfPresent(Delay.self, forKey: .delay)) ?? .none
    }
}

/// What the engine looks for, resolved from a Person against the current Contacts database.
struct Rule: Sendable {
    let id: UUID
    let names: [String]
    let numbers: [String]
    var calls = CallFilter.all
    var delay = Delay.none
    /// Set when the rule comes from the setting for everyone.
    var group: String?
    var since: Date?
    /// Tells one person's calls from another's.
    var key: String { group ?? id.uuidString }
}

enum PhoneNumber {
    static func digits(_ s: String) -> String {
        var d = String(s.compactMap { c in c.wholeNumberValue.flatMap { (0...9).contains($0) ? Character(String($0)) : nil } })
        if d.hasPrefix("00") { d.removeFirst(2) }
        while d.hasPrefix("0") { d.removeFirst() }
        return d
    }
    static func looksLikeNumber(_ s: String) -> Bool {
        let allowed = Set("+()-–. \u{00A0}")
        return digits(s).count >= 3 && s.allSatisfy { $0.wholeNumberValue != nil || allowed.contains($0) }
    }
    /// 020 7946…, 0044 20 7946… and +44 20 7946… are the same line. Short numbers must match exactly.
    static func same(_ a: String, _ b: String) -> Bool {
        let x = digits(a), y = digits(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        if x == y { return true }
        let (short, long) = x.count < y.count ? (x, y) : (y, x)
        return short.count >= 8 && long.count - short.count <= 3 && long.hasSuffix(short)
    }
}

enum Match {
    static let deleteLabels: Set<String> = ["delete", "delete call", "delete calls", "delete from recents",
                                            "remove from recents", "حذف", "حذف المكالمة", "حذف المكالمات"]
    /// The Phone app names the swipe-to-delete action after its icon.
    static let deleteActions = deleteLabels.union(["trash"])

    static func clean(_ s: String) -> String {
        let marks: Set<Unicode.Scalar> = ["\u{200E}", "\u{200F}", "\u{202A}", "\u{202B}", "\u{202C}", "\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}"]
        var u = String.UnicodeScalarView()
        for c in s.unicodeScalars where !marks.contains(c) { u.append(c == "\u{00A0}" || c == "\u{202F}" ? " " : c) }
        return String(u).replacingOccurrences(of: "،", with: ",").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// The name must be a complete field of the row's description, never part of a longer name.
    static func row(_ desc: String, hasName name: String) -> Bool {
        let n = clean(name)
        return !n.isEmpty && (", " + clean(desc) + ", ").contains(", " + n + ", ")
    }
    static func row(_ desc: String, hasNumber number: String) -> Bool {
        guard let shown = title(desc), PhoneNumber.looksLikeNumber(shown) else { return false }
        return PhoneNumber.same(shown, number)
    }
    static func row(_ desc: String, matches rule: Rule) -> Bool {
        rule.numbers.contains { row(desc, hasNumber: $0) } || rule.names.contains { row(desc, hasName: $0) }
    }
    static func isDelete(_ label: String) -> Bool { deleteLabels.contains(clean(label).lowercased()) }
    static func isDeleteAction(_ label: String) -> Bool { deleteActions.contains(clean(label).lowercased()) }

    /// The name or number a row shows, skipping "Missed call" and similar fields.
    static func title(_ desc: String) -> String? {
        clean(desc).components(separatedBy: ", ").first { p in
            let l = p.lowercased()
            return !p.isEmpty && !l.contains("missed") && !l.contains("incoming") && !l.contains("outgoing") && !l.hasSuffix(" calls")
                && !["فائتة", "واردة", "صادرة"].contains { l.hasSuffix($0) }
        }
    }
    static func actionName(_ action: String) -> String {
        (action.components(separatedBy: "\n").first ?? action).replacingOccurrences(of: "Name:", with: "")
    }
}

struct ContactEntry: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let aliases: Set<String>
    let numbers: [String]
}

/// Contacts looked up by number and by displayed name.
struct ContactIndex: Sendable {
    var entries: [ContactEntry] = []
    private var byTail: [String: [Int]] = [:]
    private var byName: [String: Set<String>] = [:]

    init(_ entries: [ContactEntry] = []) {
        self.entries = entries
        for (i, e) in entries.enumerated() {
            for n in e.numbers { byTail[Self.tail(n), default: []].append(i) }
            for a in e.aliases.union([e.name]) { byName[Match.clean(a), default: []].insert(e.id) }
        }
    }
    private static func tail(_ n: String) -> String { String(PhoneNumber.digits(n).suffix(8)) }

    func owners(ofNumber n: String) -> [ContactEntry] {
        (byTail[Self.tail(n)] ?? []).map { entries[$0] }.filter { $0.numbers.contains { PhoneNumber.same($0, n) } }
    }
    func owners(ofName n: String) -> Set<String> { byName[Match.clean(n)] ?? [] }
    func entry(_ id: String) -> ContactEntry? { entries.first { $0.id == id } }

    /// Names come from whoever owns the number today, so renaming a contact keeps working.
    /// A name that someone else also uses is dropped: the row can't prove which person called.
    func rule(for p: Person) -> (rule: Rule, sharedName: Bool) {
        var mine = p.numbers.flatMap { owners(ofNumber: $0) }
        if mine.isEmpty, p.numbers.isEmpty, let id = p.contactID, let e = entry(id) { mine = [e] }
        let ids = Set(mine.map(\.id))
        var names = Set(mine.flatMap { $0.aliases.union([$0.name]) }.map(Match.clean))
        if mine.isEmpty, !PhoneNumber.looksLikeNumber(p.name) { names = [Match.clean(p.name)] }
        let safe = names.filter { !$0.isEmpty && owners(ofName: $0).subtracting(ids).isEmpty || (mine.isEmpty && owners(ofName: $0).count <= 1 && p.numbers.isEmpty) }
        let numbers = Set(p.numbers + mine.flatMap(\.numbers))
        return (Rule(id: p.id, names: Array(safe), numbers: Array(numbers), calls: p.calls, delay: p.delay), safe.isEmpty && !names.isEmpty)
    }
}
