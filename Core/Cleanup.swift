import Foundation

/// How a call went. For calls you made, the call list only says "outgoing"; Phone's details tell whether someone answered.
enum Outcome: Sendable { case answered, missed, outgoing, unknown }

extension Match {
    static func outcome(_ desc: String) -> Outcome {
        let words = Set(statusWords(desc))
        if isMissed(desc) { return .missed }
        if !words.isDisjoint(with: ["outgoing", "صادرة", "canceled", "cancelled", "ملغاة"]) { return .outgoing }
        if !words.isDisjoint(with: ["incoming", "واردة", "الواردة"]) { return .answered }
        return .unknown
    }
    /// Whether someone answered a call you made, from Phone's details for that call: "Outgoing Call, Yesterday, 7:11 PM, 2 minutes".
    /// Nil when the details belong to another call or say something unfamiliar, so the call is kept.
    static func wasAnswered(details: String, row: String) -> Bool? {
        let d = latinDigits(clean(details)).lowercased(), fields = d.components(separatedBy: ", ")
        guard let when = clean(row).components(separatedBy: ", ").last.map({ latinDigits($0).lowercased() }), fields.contains(when),
              ["outgoing", "صادر"].contains(where: d.contains) else { return nil }
        if ["canceled", "cancelled", "ملغاة", "إلغاء"].contains(where: d.contains) { return false }
        let length = fields.contains { f in
            f.firstMatch(of: /([1-9]\d*) ?(?:hours?|hrs?|minutes?|mins?|seconds?|secs?|ساعة|ساعات|دقيقة|دقائق|ثانية|ثوان|ثوانٍ)(?:\s|$)/) != nil
        }
        return length ? true : nil
    }
}

/// What to delete, decided from the whole list because what happened later decides what an earlier call means.
/// Where unanswered calls are kept: once the two of you talked, that call and everything before it goes. Attempts made after it stay.
struct CleanupPlan: Equatable, Sendable {
    var first: [Int] = []
    /// The newest call where they talked is the proof that the older ones are settled, so it is deleted last.
    /// If the work is interrupted, the next pass still finds it.
    var last: [Int] = []
    var isEmpty: Bool { first.isEmpty && last.isEmpty }

    init(_ rows: [String], _ book: RuleBook, outcomes: [Outcome]? = nil, ignoringDelay: Bool = false, now: Date = .now, calendar: Calendar = .current, firstSeen: (String) -> Date) {
        var talked = Set<String>()
        for (i, row) in rows.enumerated() {
            guard let rule = book.rule(for: row), rule.calls != .none, rule.isWhollyRecent(row, next: i + 1 < rows.count ? rows[i + 1] : nil, now: now, calendar: calendar) else { continue }
            let outcome = outcomes?[i] ?? Match.outcome(row)
            let age = CallAge.atLeast(row, now: now, calendar: calendar) ?? now.timeIntervalSince(firstSeen(row))
            let due = ignoringDelay || age >= Double(rule.delay.rawValue)
            switch rule.calls {
            case .none: break
            case .all: if due { first.append(i) }
            case .missed: if due, outcome == .missed { first.append(i) }
            case .exceptMissed, .exceptMissedDay:
                if talked.contains(rule.key) { first.append(i) }
                else if outcome == .answered { if due { talked.insert(rule.key); last.append(i) } }
                else if rule.calls == .exceptMissedDay, age >= Double(Delay.day.rawValue) { first.append(i) }
            }
        }
    }
    /// Rows can read exactly alike. Those that also match a call to keep are left alone, unless every copy goes.
    func certain(_ picked: [Int], in rows: [String]) -> [String: Int] {
        let gone = Set(first + last), stays = Set(rows.indices.filter { !gone.contains($0) }.map { rows[$0] })
        return picked.map { rows[$0] }.filter { !stays.contains($0) }.reduce(into: [:]) { $0[$1, default: 0] += 1 }
    }
}
