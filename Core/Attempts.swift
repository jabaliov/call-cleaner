import Foundation

/// How a call went, as far as the call list tells. Phone doesn't say there whether someone answered a call you made.
enum Outcome: Sendable { case answered, missed, outgoing, unknown }

extension Match {
    static func outcome(_ desc: String) -> Outcome {
        let words = Set(statusWords(desc))
        if isMissed(desc) { return .missed }
        if !words.isDisjoint(with: ["outgoing", "صادرة", "canceled", "cancelled", "ملغاة"]) { return .outgoing }
        if !words.isDisjoint(with: ["incoming", "واردة", "الواردة"]) { return .answered }
        return .unknown
    }
}

extension CallFilter {
    /// Calls nobody answered stay as a record until the two of you talk.
    var keepsAttempts: Bool { self == .exceptMissed || self == .exceptMissedDay }
}

/// What to delete for people whose unanswered calls are kept.
/// Once a call was answered, it and everything before it goes. Attempts made after it stay.
struct AttemptPlan: Equatable, Sendable {
    var first: [Int] = []
    /// The newest answered call of each person is the proof that the older ones are settled, so it is deleted last.
    /// If the work is interrupted, the next pass still finds it.
    var last: [Int] = []
    var isEmpty: Bool { first.isEmpty && last.isEmpty }

    init(_ rows: [String], _ rules: [Rule], ignoringDelay: Bool = false, now: Date = .now, calendar: Calendar = .current, firstSeen: (String) -> Date) {
        var talked = Set<UUID>()
        for (i, row) in rows.enumerated() {
            for rule in rules where rule.calls.keepsAttempts && Match.row(row, matches: rule) {
                let age = CallAge.atLeast(row, now: now, calendar: calendar) ?? now.timeIntervalSince(firstSeen(row))
                if talked.contains(rule.id) { first.append(i); break }
                if Match.outcome(row) == .answered, ignoringDelay || age >= Double(rule.delay.rawValue) { talked.insert(rule.id); last.append(i); break }
                if rule.calls == .exceptMissedDay, Match.outcome(row) != .answered, age >= Double(Delay.day.rawValue) { first.append(i); break }
            }
        }
    }
    /// Rows can read exactly alike. Those that also match a call to keep are left alone, unless every copy goes.
    static func certain(_ picked: [Int], in rows: [String], plan: AttemptPlan) -> [String: Int] {
        let gone = Set(plan.first + plan.last), stays = Set(rows.indices.filter { !gone.contains($0) }.map { rows[$0] })
        return picked.map { rows[$0] }.filter { !stays.contains($0) }.reduce(into: [:]) { $0[$1, default: 0] += 1 }
    }
}
