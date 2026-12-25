import Foundation
import Testing

private let index = ContactIndex([
    ContactEntry(id: "a", name: "Alex Morgan", aliases: ["Dr. Alex Morgan"], numbers: ["+442079460101"]),
    ContactEntry(id: "b", name: "Robin", aliases: [], numbers: ["+442079460102"]),
    ContactEntry(id: "c", name: "Robin", aliases: [], numbers: ["+442079460103"])])
private let alex = index.rule(for: Person(name: "Old Name", numbers: ["020 7946 0101"]))

@Suite struct PhoneNumbers {
    @Test(arguments: [("020 7946 0101", "+44 20 7946 0101"), ("0044 20 7946 0101", "+442079460101"), ("٠٢٠٧٩٤٦٠١٠١", "02079460101"), ("(202) 555-0114", "+1 202 555 0114")])
    func sameLine(_ a: String, _ b: String) { #expect(PhoneNumber.same(a, b)) }

    @Test(arguments: [("020 7946 0101", "020 7946 0102"), ("101", "020 7946 0101"), ("", ""), ("abc", "020 7946 0101")])
    func differentLine(_ a: String, _ b: String) { #expect(!PhoneNumber.same(a, b)) }

    @Test func detection() {
        #expect(PhoneNumber.looksLikeNumber("+1 202 555 0114"))
        #expect(!PhoneNumber.looksLikeNumber("7:11 PM"))
    }
}

@Suite struct Matching {
    @Test func findsCurrentNameThroughNumber() { #expect(alex.rule.covers("Missed call, Alex Morgan, mobile, 7:11 PM")) }
    @Test func findsNameWithPrefix() { #expect(alex.rule.covers("Dr. Alex Morgan, mobile")) }
    @Test func ignoresStaleName() { #expect(!alex.rule.covers("Old Name, mobile")) }
    @Test func ignoresLongerName() { #expect(!alex.rule.covers("Alex Morgan Smith, mobile")) }
    @Test func findsNumberRow() { #expect(alex.rule.covers("020 7946 0101, United Kingdom, 4 calls, incoming")) }
    @Test func sharedNameNeedsNumber() {
        let r = index.rule(for: Person(name: "Robin", numbers: ["020 7946 0102"]))
        #expect(r.sharedName)
        #expect(!r.rule.covers("Robin, mobile"))
        #expect(r.rule.covers("+44 20 7946 0102, incoming"))
        #expect(!r.rule.covers("+44 20 7946 0103, incoming"))
    }
    @Test func unsavedNumber() {
        let r = index.rule(for: Person(name: "202 555 0199", numbers: ["202 555 0199"])).rule
        #expect(r.covers("(202) 555-0199, Washington"))
        #expect(!r.covers("(202) 555-0198, Washington"))
    }
    @Test func nameOnly() {
        #expect(ContactIndex().rule(for: Person(name: "سارة", numbers: [])).rule.covers("سارة، mobile"))
        #expect(!index.rule(for: Person(name: "Robin", numbers: [])).rule.covers("Robin, mobile"))
    }
    @Test func emptyPersonMatchesNothing() {
        let r = index.rule(for: Person(name: "", numbers: [])).rule
        #expect(!r.covers("Alex Morgan, mobile"))
        #expect(!r.covers(", ,"))
    }
    @Test func onlyDeleteControlsArePressed() {
        #expect(Match.isDelete("Delete"))
        #expect(!Match.isDelete("Delete Contact"))
        #expect(!Match.isDelete("trash"))
        #expect(Match.isDeleteAction("trash"))
        #expect(!Match.isDeleteAction("Call"))
        #expect(!Match.isDeleteAction("Block"))
    }
    @Test func reportHidesNamesAndNumbers() {
        let m = Match.masked("Missed call, Alex Morgan, +44 20 7946 0101, 7:11 PM")
        #expect(m == "Missed call, xxxx xxxxxx, +00 00 0000 0000, 0:00 xx")
    }
    @Test func veil() {
        #expect(veiled("Alex Morgan") == "A••••")
        #expect(veiled("+1 202 555 0114") == "•••• 14")
    }
}

@Suite struct Reviewing {
    let index = ContactIndex([
        ContactEntry(id: "a", name: "Alex Morgan", aliases: ["Lex"], numbers: ["+44 20 7946 0101"]),
        ContactEntry(id: "b", name: "Robin", aliases: [], numbers: ["+44 20 7946 0102"]),
        ContactEntry(id: "c", name: "Robin", aliases: [], numbers: ["+44 20 7946 0103"])])

    @Test func eachCallerOnce() {
        let c = index.callers(in: ["Missed call, 020 7946 0101, 9:00 AM", "Alex Morgan, mobile", "Lex, mobile", "+1 202 555 0171, 2 calls", "Missed call, +1 (202) 555-0171"])
        #expect(c.map(\.calls) == [3, 3])
        #expect(c[0].person?.contactID == "a")
        #expect(c[1].person?.contactID == nil)
    }
    @Test func sharedNameCantBeChosen() { #expect(index.callers(in: ["Robin, mobile"]).first?.person == nil) }
    @Test func arabicMissedCall() { #expect(index.callers(in: ["مكالمة فائتة، سارة، ٩:٠٠ ص"]).first?.title == "سارة") }
    @Test func unsavedNameIsFoundAgain() throws {
        let p = try #require(index.callers(in: ["Example Bank, incoming"]).first?.person)
        #expect(p.numbers.isEmpty)
        #expect(index.rule(for: p).rule.covers("Example Bank, incoming"))
        #expect(!index.rule(for: p).rule.covers("Alex Morgan, mobile"))
    }
    @Test func samePerson() {
        let a = Person(name: "A", numbers: ["+44 20 7946 0101"])
        #expect(a.isSame(as: Person(name: "B", numbers: ["020 7946 0101"])))
        #expect(!a.isSame(as: Person(name: "A", numbers: [])))
        #expect(!a.isSame(as: Person(name: "A", numbers: ["+44 20 7946 0109"])))
    }
    @Test func identicalRowMovingUpStillCountsAsGone() {
        #expect(Match.isGone(0, from: ["A", "B", "C"], now: ["B", "C", "A"]))
        #expect(Match.isGone(1, from: ["A", "B", "C"], now: ["A", "C"]))
        #expect(!Match.isGone(0, from: ["A", "B", "C"], now: ["A", "B", "C"]))
        #expect(!Match.isGone(2, from: ["A", "B", "C"], now: ["A", "B", "C"]))
        #expect(!Match.isGone(1, from: ["A", "B", "B"], now: ["A", "B", "B"]))   // can't tell, so it isn't assumed
    }
    @Test func pagesDontCountRowsTwice() {
        #expect(Match.overlap(["1", "2", "3"], ["2", "3", "4"]) == 2)
        #expect(Match.overlap(["1", "2"], ["3", "4"]) == 0)
        #expect(Match.overlap([], ["1"]) == 0)
    }
}

@Suite struct Everyone {
    let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    /// Tuesday, 10 March 2026, 8 PM.
    var now: Date { calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 20))! }
    func day(_ d: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 3, day: d))! }
    let index = ContactIndex([
        ContactEntry(id: "a", name: "Alex Morgan", aliases: ["Lex"], numbers: ["+44 20 7946 0101"]),
        ContactEntry(id: "b", name: "Robin", aliases: [], numbers: ["+44 20 7946 0102"]),
        ContactEntry(id: "c", name: "Robin", aliases: [], numbers: ["+44 20 7946 0103"]),
        ContactEntry(id: "d", name: "Jamie Chen", aliases: [], numbers: ["+1 202 555 0127"])])
    func book(_ contacts: CallFilter = .all, unsaved: CallFilter = .none, since: Date? = nil, custom: [Person] = [], delay: Delay = .none) -> RuleBook {
        RuleBook(custom: custom.map { index.rule(for: $0).rule }, index: index, contacts: GroupSetting(calls: contacts, since: since),
                 unsaved: GroupSetting(calls: unsaved, since: since), delay: delay)
    }
    func plan(_ rows: [String], _ b: RuleBook) -> CleanupPlan { CleanupPlan(rows, b, now: now, calendar: calendar) { _ in now } }

    @Test func nothingHappensUntilChosen() {
        let b = book(.none)
        #expect(b.isEmpty)
        #expect(plan(["Alex Morgan, Incoming mobile, Sunday", "+1 303 555 0142, Incoming, Sunday"], b).isEmpty)
    }
    @Test func appliesToEveryContact() {
        #expect(plan(["Alex Morgan, Incoming mobile, Sunday", "Lex, Outgoing mobile, Sunday", "020 7946 0101, Incoming, Sunday", "Jamie Chen, Outgoing mobile, Sunday"], book()).first == [0, 1, 2, 3])
    }
    @Test func unsavedNumbersHaveTheirOwnSetting() {
        let rows = ["+1 303 555 0142, Incoming United States, Sunday", "Alex Morgan, Incoming mobile, Sunday"]
        #expect(plan(rows, book(.all)).first == [1])
        #expect(plan(rows, book(.none, unsaved: .all)).first == [0])
    }
    @Test func doubtMeansKeep() {
        // Two contacts share a name, a name that isn't saved, no caller ID.
        #expect(plan(["Robin, Incoming mobile, Sunday", "Example Bank, Incoming, Sunday", "No Caller ID, Incoming, Sunday"], book(.all, unsaved: .all)).isEmpty)
    }
    @Test func sharedNamesAreReportedOnlyWhenTheyMatter() {
        let answered = "Robin, Incoming mobile, Sunday", missed = "Robin, Missed call, Incoming mobile, Sunday"
        func names(_ rows: [String], _ b: RuleBook) -> [String] { b.sharedNames(in: rows, now: now, calendar: calendar) }
        #expect(names([answered, answered, "Alex Morgan, Incoming mobile, Sunday", "Example Bank, Incoming, Sunday"], book(.exceptMissed)) == ["Robin"])
        #expect(names([missed], book(.exceptMissed)).isEmpty)
        #expect(names([missed], book(.all)) == ["Robin"])
        #expect(names([answered], book(.none)).isEmpty)
        #expect(names([answered], book(.exceptMissed, since: day(9))).isEmpty)
    }
    @Test func deletingOnceTakesEverythingWithOnePerson() {
        let b = RuleBook(custom: [index.rule(for: Person(name: "Alex Morgan", numbers: ["+44 20 7946 0101"], contactID: "a", calls: .all)).rule])
        let rows = ["Alex Morgan, Missed call, Incoming mobile, 7:00 PM", "Jamie Chen, Incoming mobile, Sunday", "Lex, Outgoing mobile, Yesterday", "+1 303 555 0142, Incoming, Sunday"]
        let p = CleanupPlan(rows, b, ignoringDelay: true, now: now, calendar: calendar) { _ in now }
        #expect(p.first == [0, 2] && p.last.isEmpty)
    }
    @Test func customWins() {
        let rows = ["Alex Morgan, Incoming mobile, Sunday", "Jamie Chen, Incoming mobile, Sunday"]
        let alex = Person(name: "Alex Morgan", numbers: ["+44 20 7946 0101"], contactID: "a", calls: .none), jamie = Person(name: "Jamie Chen", numbers: ["+1 202 555 0127"], calls: .all)
        #expect(plan(rows, book(.all, custom: [alex])).first == [1])
        #expect(plan(rows, book(.none, custom: [jamie])).first == [1])
    }
    @Test func eachPersonIsSettledAlone() {
        let p = plan(["Alex Morgan, Incoming mobile, Sunday", "Jamie Chen, Missed call, Incoming mobile, Sunday", "Alex Morgan, Missed call, Incoming mobile, Sunday"], book(.exceptMissed))
        #expect(p.first == [2] && p.last == [0])
    }
    @Test func onlyFromTheChosenDay() {
        let b = book(.all, since: day(9))
        #expect(plan(["Alex Morgan, Incoming mobile, 7:00 PM", "Alex Morgan, Incoming mobile, Yesterday", "Alex Morgan, Incoming mobile, Sunday", "Alex Morgan, Incoming mobile, 01/03/2026", "Alex Morgan, Incoming mobile"], b).first == [0, 1])
        #expect(b.floor == day(9))
        #expect(book(.all).floor == nil)
        #expect(book(.all, since: day(9), custom: [Person(name: "Jamie Chen", numbers: [], calls: .all)]).floor == nil)
    }
    @Test func changedSettingsCheckTheListAgain() {
        let person = Person(name: "Jamie Chen", numbers: ["+1 202 555 0127"], calls: .all)
        let b = book(.exceptMissed, custom: [person])
        #expect(b.fingerprint == book(.exceptMissed, custom: [person]).fingerprint)
        for other in [book(.all, custom: [person]), book(.exceptMissed), book(.exceptMissed, since: day(9), custom: [person]), book(.exceptMissed, unsaved: .all, custom: [person]), book(.exceptMissed, custom: [person], delay: .day)] {
            #expect(b.fingerprint != other.fingerprint)
        }
    }
    @Test func groupedCallsMayReachBack() {
        let b = book(.all, since: day(9))
        #expect(plan(["Alex Morgan, Incoming mobile, 3 calls, 7:00 PM", "Jamie Chen, Incoming mobile, Yesterday"], b).first == [0, 1])
        #expect(plan(["Alex Morgan, Incoming mobile, 3 calls, Yesterday", "Jamie Chen, Incoming mobile, Sunday"], b).isEmpty)
        #expect(plan(["Alex Morgan, Incoming mobile, 3 calls, Yesterday"], b).isEmpty)
    }
    @Test func staysForADayFirst() {
        #expect(plan(["Alex Morgan, Incoming mobile, 7:00 PM", "Alex Morgan, Incoming mobile, Yesterday", "Alex Morgan, Incoming mobile, Sunday"], book(.all, delay: .day)).first == [2])
    }
    @Test func earliestDay() {
        func e(_ s: String, dayFirst: Bool = true) -> Date? { CallAge.earliest("Alex, " + s, now: now, calendar: calendar, dayFirst: dayFirst) }
        #expect(e("7:11\u{202F}PM") == day(10))
        #expect(e("Yesterday ") == day(9))
        #expect(e("Sunday") == day(8))
        #expect(e("Tuesday") == day(3))
        #expect(e("05/03/2026") == day(5))
        #expect(e("03/05/2026", dayFirst: false) == day(5))
        #expect(e("11/12/2026") == nil)   // in the future, so the order is unclear
        #expect(e("mobile") == nil)
    }
    @Test func strongerSettingsNeedAYes() {
        #expect(CallFilter.exceptMissed.deletesMore(than: .none) && CallFilter.all.deletesMore(than: .exceptMissedDay))
        #expect(!CallFilter.none.deletesMore(than: .all) && !CallFilter.all.deletesMore(than: .all))
    }
}

@Suite struct Rules {
    let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    func date(_ h: Int, _ m: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: h, minute: m))! }

    @Test func missedOnly() {
        let r = Rule(id: UUID(), names: ["Alex Morgan"], numbers: [], calls: .missed)
        #expect(r.covers("Missed call, Alex Morgan, mobile, 7:11 PM"))
        #expect(!r.covers("Alex Morgan, mobile, 7:11 PM"))
        #expect(!Rule(id: UUID(), names: ["Missed Connections"], numbers: [], calls: .all).covers("Missed call, Alex Morgan"))
    }
    func plan(_ rows: [String], _ calls: CallFilter = .exceptMissed, delay: Delay = .none, now: Date? = nil, manual: Bool = false) -> CleanupPlan {
        let r = Rule(id: UUID(), names: ["Alex", "سارة"], numbers: [], calls: calls, delay: delay)
        return CleanupPlan(rows, RuleBook(custom: [r]), ignoringDelay: manual, now: now ?? date(20, 0), calendar: calendar) { _ in now ?? date(20, 0) }
    }
    @Test func outcomes() {
        #expect(Match.outcome("Alex, Missed call, Incoming\u{2009}\u{2009}mobile, 2 calls, Yesterday") == .missed)
        #expect(Match.outcome("Alex, Incoming\u{2009}\u{2009}mobile, 7:11 PM") == .answered)
        #expect(Match.outcome("Alex, Outgoing\u{2009}\u{2009}mobile, 7:11 PM") == .outgoing)
        #expect(Match.outcome("سارة، صادرة mobile") == .outgoing)
        #expect(Match.outcome("Incoming, mobile, 7:11 PM") == .unknown)   // a contact with that name
    }
    @Test func attemptsStayUntilAnswered() {
        #expect(plan(["Alex, Missed call, Incoming mobile, 7:00 PM", "Alex, Outgoing mobile, 6:00 PM", "Alex, mobile, Sunday"]).isEmpty)
    }
    @Test func answeringClearsWhatCameBefore() {
        let p = plan(["Alex, Missed call, Incoming mobile, 7:00 PM", "Robin, Incoming mobile, 6:30 PM", "Alex, Incoming mobile, 6:00 PM",
                      "Alex, Outgoing mobile, 5:00 PM", "Robin, Missed call, Incoming mobile, 4:30 PM", "Alex, Missed call, Incoming mobile, Sunday", "Alex, Incoming mobile, Sunday"])
        #expect(p.first == [3, 5, 6])
        #expect(p.last == [2])
    }
    @Test func answeredCallWaitsForDelay() {
        let rows = ["Alex, Incoming mobile, 7:30 PM", "Alex, Missed call, Incoming mobile, 7:00 PM"]
        #expect(plan(rows, delay: .hour).isEmpty)
        #expect(plan(rows, delay: .hour, manual: true).last == [0])
        #expect(plan(rows, delay: .hour, now: date(21, 0)).first == [1])
    }
    @Test func detailsTellWhetherTheyAnswered() {
        let row = "Alex, Outgoing\u{2009}\u{2009}mobile, Yesterday "
        #expect(Match.wasAnswered(details: "Outgoing Call, Yesterday, 7:11\u{202F}PM, 2 minutes", row: row) == true)
        #expect(Match.wasAnswered(details: "Outgoing Call, Yesterday, 7:11\u{202F}PM, 45 seconds", row: row) == true)
        #expect(Match.wasAnswered(details: "Outgoing Call, Yesterday, 7:11\u{202F}PM, Canceled", row: row) == false)
        #expect(Match.wasAnswered(details: "Outgoing Call, Wednesday, 7:11 PM, 2 minutes", row: row) == nil)   // another call
        #expect(Match.wasAnswered(details: "Outgoing Call, Yesterday, 7:11 PM", row: row) == nil)
        #expect(Match.wasAnswered(details: "Outgoing Call, Yesterday, 7:11 PM, 0 seconds", row: row) == nil)
        #expect(Match.wasAnswered(details: "Incoming Call, Yesterday, 7:11 PM, 2 minutes", row: row) == nil)
    }
    @Test func answeredOutgoingCallSettlesOlderOnes() {
        let rows = ["Alex, Outgoing mobile, 7:00 PM", "Alex, Outgoing mobile, 6:00 PM", "Alex, Missed call, Incoming mobile, 5:00 PM"]
        let r = Rule(id: UUID(), names: ["Alex"], numbers: [], calls: .exceptMissed)
        let p = CleanupPlan(rows, RuleBook(custom: [r]), outcomes: [.outgoing, .answered, .missed], now: date(20, 0), calendar: calendar) { _ in date(20, 0) }
        #expect(p.first == [2] && p.last == [1])
    }
    @Test func recordClearsAfterADay() {
        let rows = ["Alex, Missed call, Incoming mobile, 7:00 PM", "Alex, Missed call, Incoming mobile, Yesterday", "Alex, Outgoing mobile, Sunday"]
        #expect(plan(rows, .exceptMissedDay).first == [2])
        #expect(plan(rows, .exceptMissed).isEmpty)
    }
    @Test func identicalRowsAreLeftAlone() {
        let missed = "Alex, Missed call, Incoming mobile, Yesterday", rows = [missed, "Alex, Incoming mobile, Yesterday", missed, "Alex, Outgoing mobile, Yesterday"]
        let p = plan(rows)
        #expect(p.first == [2, 3])
        #expect(p.certain(p.first, in: rows) == ["Alex, Outgoing mobile, Yesterday": 1])
    }
    @Test func keepingNeverDeletesByRuleAlone() {
        let r = Rule(id: UUID(), names: ["Alex"], numbers: [], calls: .exceptMissedDay)
        #expect(!r.isDue("Alex, Incoming mobile, Sunday", firstSeen: .distantPast))
    }
    @Test func filterIsSaved() throws {
        let p = Person(name: "A", numbers: [], calls: .exceptMissed, delay: .day)
        #expect(try JSONDecoder().decode(Person.self, from: JSONEncoder().encode(p)) == p)
    }
    @Test func hourDelay() {
        let r = Rule(id: UUID(), names: ["Alex"], numbers: [], delay: .hour)
        let now = date(20, 0)
        #expect(!r.isDue("Alex, mobile, 7:30 PM", firstSeen: .distantPast, now: now, calendar: calendar))
        #expect(r.isDue("Alex, mobile, 6:30 PM", firstSeen: now, now: now, calendar: calendar))
        #expect(r.isDue("Alex, mobile, 18:30", firstSeen: now, now: now, calendar: calendar))
    }
    @Test func delayNeverCutShortAtMidnight() {
        let r = Rule(id: UUID(), names: ["Alex"], numbers: [], delay: .hour)
        #expect(!r.isDue("Alex, mobile, Yesterday", firstSeen: .distantPast, now: date(0, 10), calendar: calendar))
        #expect(r.isDue("Alex, mobile, Yesterday", firstSeen: date(1, 30), now: date(1, 30), calendar: calendar))
    }
    @Test func dayDelay() {
        let r = Rule(id: UUID(), names: ["Alex"], numbers: [], delay: .day)
        #expect(!r.isDue("Alex, mobile, Yesterday", firstSeen: .distantPast, now: date(23, 0), calendar: calendar))
        #expect(r.isDue("Alex, mobile, Sunday", firstSeen: date(9, 0), now: date(9, 0), calendar: calendar))
        #expect(r.isDue("Alex, mobile, 01/03/2026", firstSeen: date(9, 0), now: date(9, 0), calendar: calendar))
    }
    @Test func rowWithoutTimeCountsFromFirstSeen() {
        let r = Rule(id: UUID(), names: ["Alex"], numbers: [], delay: .hour)
        #expect(!r.isDue("Alex, mobile", firstSeen: date(9, 30), now: date(10, 0), calendar: calendar))
        #expect(r.isDue("Alex, mobile", firstSeen: date(8, 30), now: date(10, 0), calendar: calendar))
    }
    @Test func schedule() {
        let day = Schedule(enabled: true, from: 9 * 60, to: 17 * 60), night = Schedule(enabled: true, from: 22 * 60, to: 6 * 60)
        #expect(day.allows(date(9, 0), calendar: calendar) && !day.allows(date(17, 0), calendar: calendar))
        #expect(night.allows(date(23, 0), calendar: calendar) && night.allows(date(5, 59), calendar: calendar) && !night.allows(date(12, 0), calendar: calendar))
        #expect(Schedule().allows(date(3, 0), calendar: calendar))
    }
    @Test func olderSavedPeopleStillLoad() throws {
        let old = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Alex","numbers":["+12025550114"]}]"#
        let p = try JSONDecoder().decode([Person].self, from: Data(old.utf8))
        #expect(p.first?.calls == .all && p.first?.delay == Delay.none)
    }
    @Test func versions() throws {
        #expect(try #require(Version("3.0.0")) < #require(Version("v3.0.1")))
        #expect(try #require(Version("3.9")) < #require(Version("3.10")))
        #expect(try #require(Version("3.0")) == #require(Version("3.0.0")))
        #expect(Version("nightly") == nil)
    }
}
