import Foundation

/// What happens to calls with a whole group: people in Contacts, or numbers that aren't saved.
struct GroupSetting: Codable, Equatable, Sendable {
    var calls = CallFilter.none
    /// Calls before this day stay, unless the person chose to include older ones.
    var since: Date?
}

/// Decides which setting applies to a call. A custom setting always wins over the one for everyone.
struct RuleBook: Sendable {
    var custom: [Rule]
    var index = ContactIndex()
    var contacts = GroupSetting()
    var unsaved = GroupSetting()
    var delay = Delay.day

    private var active: [GroupSetting] { [contacts, unsaved].filter { $0.calls != .none } }
    var isEmpty: Bool { active.isEmpty && !custom.contains { $0.calls != .none } }
    /// The older calls that matter may be further down than the part of the list Phone shows.
    var needsWholeList: Bool {
        custom.contains { $0.calls.keepsAttempts || ($0.calls != .none && $0.delay != .none) } || active.contains { $0.calls.keepsAttempts || delay != .none || $0.since != nil }
    }
    /// Nothing before this day can be deleted, so there is no need to read further. Nil when all of the list counts.
    var floor: Date? {
        if custom.contains(where: { $0.calls != .none }) || active.contains(where: { $0.since == nil }) { return nil }
        return active.compactMap(\.since).min()
    }

    /// Changes whenever the settings do, so a list that was already checked is checked again.
    struct Fingerprint: Equatable, Sendable {
        let custom: [String], contacts: GroupSetting, unsaved: GroupSetting, delay: Delay, known: Int
    }
    var fingerprint: Fingerprint {
        Fingerprint(custom: custom.map { "\($0.key) \($0.calls.rawValue) \($0.delay.rawValue)" }, contacts: contacts, unsaved: unsaved, delay: delay, known: index.entries.count)
    }

    /// Nil when it isn't certain who the call was with. Such calls are never deleted.
    func rule(for row: String) -> Rule? {
        if let r = custom.first(where: { Match.row(row, matches: $0) }) { return r }
        guard !active.isEmpty, let title = Match.title(row) else { return nil }
        if PhoneNumber.looksLikeNumber(title) {
            if let e = index.owners(ofNumber: title).first { return rule(contacts, "contact " + e.id, [], e.numbers) }
            return rule(unsaved, "number " + PhoneNumber.digits(title), [], [title])
        }
        // Two contacts with one name, or a name that isn't in Contacts, prove nothing.
        let owners = index.owners(ofName: title)
        guard owners.count == 1, let id = owners.first else { return nil }
        return rule(contacts, "contact " + id, [title], [])
    }
    private func rule(_ g: GroupSetting, _ key: String, _ names: [String], _ numbers: [String]) -> Rule {
        Rule(id: Self.everyone, names: names, numbers: numbers, calls: g.calls, delay: delay, group: key, since: g.since)
    }
    private static let everyone = UUID()
}
