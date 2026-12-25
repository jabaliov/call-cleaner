import Foundation

/// Someone in the call list, however many rows they fill.
struct Caller: Identifiable, Hashable, Sendable {
    let title: String
    /// Nil when several contacts share the name, because the row can't prove which one called.
    let person: Person?
    var calls = 1
    var id: String { title }
}

extension Person {
    /// The same contact, the same line, or, when neither has a number, the same name.
    func isSame(as other: Person) -> Bool {
        if let a = contactID, a == other.contactID { return true }
        if numbers.contains(where: { n in other.numbers.contains { PhoneNumber.same($0, n) } }) { return true }
        return numbers.isEmpty && other.numbers.isEmpty && Match.clean(name) == Match.clean(other.name)
    }
}

extension ContactIndex {
    func person(titled title: String) -> Person? {
        func saved(_ e: ContactEntry) -> Person { Person(name: e.name, numbers: e.numbers, contactID: e.id) }
        if PhoneNumber.looksLikeNumber(title) {
            return owners(ofNumber: title).first.map(saved) ?? Person(name: title, numbers: [title])
        }
        let owners = owners(ofName: title)
        if owners.count > 1 { return nil }
        return owners.first.flatMap(entry).map(saved) ?? Person(name: title, numbers: [])
    }
    /// Everyone in the rows, newest first, each listed once.
    func callers(in rows: [String]) -> [Caller] {
        var out: [Caller] = [], byTitle: [String: Int] = [:]
        for row in rows {
            guard let t = Match.title(row) else { continue }
            let n = Match.callCount(row)
            if let i = byTitle[t] { out[i].calls += n; continue }
            let p = person(titled: t)
            if let p, let i = out.firstIndex(where: { $0.person?.isSame(as: p) == true }) { out[i].calls += n; byTitle[t] = i; continue }
            byTitle[t] = out.count
            out.append(Caller(title: t, person: p, calls: n))
        }
        return out
    }
}

extension Match {
    /// Phone puts calls in a row together as "4 calls".
    static func callCount(_ desc: String) -> Int {
        clean(desc).components(separatedBy: ", ").lazy.compactMap { f in
            latinDigits(f).lowercased().wholeMatch(of: /(\d+) (?:calls|مكالمات|مكالمة)/).flatMap { Int($0.1) }
        }.first ?? 1
    }
    /// The row at `i` left the list. When an identical row moves up into view, only the order shows it.
    static func isGone(_ i: Int, from before: [String], now: [String]) -> Bool {
        let copies = { (l: [String]) in l.count { $0 == before[i] } }
        if copies(now) < copies(before) { return true }
        var expected = before; expected.remove(at: i)
        return expected != Array(before.dropLast()) && now.starts(with: expected)
    }
    /// How many rows at the start of the next page were already at the end of the last one.
    static func overlap(_ last: [String], _ next: [String]) -> Int {
        stride(from: min(last.count, next.count), to: 0, by: -1).first { last.suffix($0).elementsEqual(next.prefix($0)) } ?? 0
    }
}
