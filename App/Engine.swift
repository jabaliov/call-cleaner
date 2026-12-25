import AppKit
import ApplicationServices

enum EngineError: LocalizedError, Equatable {
    case noAccess, phoneStarting, otherDesktop, noRecents, listChanged, noDelete, notRemoved, yielded
    var errorDescription: String? {
        switch self {
        case .noAccess: "Call Cleaner needs Accessibility access."
        case .phoneStarting: "Phone is opening. Try again in a moment."
        case .otherDesktop: "The Phone window is on another desktop or in full screen. Switch to it once so Call Cleaner can find it."
        case .noRecents: "Open the Calls list in the Phone app, then try again."
        case .listChanged: "The call list changed while deleting, so Call Cleaner stopped. Try again."
        case .noDelete: "Phone didn’t offer a way to delete this call. Nothing was deleted."
        case .notRemoved: "The call is still in the list. Phone may be asking for confirmation."
        case .yielded: nil
        }
    }
}

struct ScanResult: Sendable { var deleted = 0; var listChanged = false; var sharedNames: [String] = [] }
struct Preview: Sendable, Equatable { let calls: Int, people: Int }
struct PhoneCheck: Sendable { let rows: Int, deletable: Int, shapes: [String] }

/// Deletes calls through the Phone app's own controls.
/// It only deletes with controls whose label is on the delete list. It selects a call to read its details,
/// and only when Phone offers calling as a separate action, so selecting can't call anyone.
final class Engine: @unchecked Sendable {
    static let phoneID = "com.apple.mobilephone"
    static let logURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/CallCleaner/log.txt")

    private let queue = DispatchQueue(label: "CallCleaner.engine", qos: .userInitiated)
    private let lock = NSLock()
    private var waiting = 0            // requests from the person; background scans step aside for them
    private var window: AXUIElement?   // stays usable after the window moves to another desktop
    private var windowPID: pid_t = 0
    private var lastWake = Date.distantPast
    private var firstSeen: [String: Date] = [:]
    private var lastList: [String] = []
    private var sweptList: [String] = []
    private var lastSweep = Date.distantPast
    private var sweptBook: RuleBook.Fingerprint?
    private var sharedNames: [String] = []   // from the last whole check; never saved or logged
    private var answered: [String: Bool] = [:]   // calls you made, by row; only valid for one day because rows say "Yesterday"
    private var answeredDay = Date.distantPast

    // MARK: Scheduling

    private var mustYield: Bool { lock.withLock { waiting > 0 } }
    /// Scrolling and selecting would be in the way while the person is using Phone.
    private var mustStepAside: Bool { mustYield || NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.phoneID }

    func request<T: Sendable>(_ work: @escaping @Sendable (Engine) throws -> T) async throws -> T {
        lock.withLock { waiting += 1 }
        return try await withCheckedThrowingContinuation { c in
            queue.async {
                self.lock.withLock { self.waiting -= 1 }
                c.resume(with: Result { try work(self) })
            }
        }
    }
    func background<T: Sendable>(_ work: @escaping @Sendable (Engine) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in queue.async { c.resume(with: Result { try work(self) }) } }
    }

    // MARK: Log (labels only, never names or numbers)

    private func log(_ s: String) {
        let fm = FileManager.default, url = Self.logURL
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = try? fm.attributesOfItem(atPath: url.path)[.size] as? Int, size > 200_000 { try? fm.removeItem(at: url) }
        let line = Data("\(Date().formatted(.iso8601)) \(s)\n".utf8)
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line); try? h.close() } else { try? line.write(to: url) }
    }

    // MARK: Accessibility helpers

    private func attr(_ e: AXUIElement, _ k: String) -> AnyObject? {
        var v: AnyObject?; AXUIElementCopyAttributeValue(e, k as CFString, &v); return v
    }
    private func element(_ e: AXUIElement, _ k: String) -> AXUIElement? {
        guard let v = attr(e, k), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }
    private func kids(_ e: AXUIElement) -> [AXUIElement] { attr(e, "AXChildren") as? [AXUIElement] ?? [] }
    private func role(_ e: AXUIElement) -> String { attr(e, "AXRole") as? String ?? "" }
    private func desc(_ e: AXUIElement) -> String { attr(e, "AXDescription") as? String ?? "" }
    private func actions(_ e: AXUIElement) -> [String] {
        var a: CFArray?; AXUIElementCopyActionNames(e, &a); return a as? [String] ?? []
    }
    @discardableResult private func perform(_ e: AXUIElement, _ a: String) -> AXError { AXUIElementPerformAction(e, a as CFString) }
    private func find(_ e: AXUIElement, depth: Int = 0, _ test: (AXUIElement) -> Bool) -> AXUIElement? {
        if test(e) { return e }
        if depth > 30 { return nil }
        for k in kids(e) { if let r = find(k, depth: depth + 1, test) { return r } }
        return nil
    }

    // MARK: Finding the call list

    private struct Row { let button: AXUIElement; let group: AXUIElement; let desc: String }

    private func wake() {
        guard Date().timeIntervalSince(lastWake) > 60, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.phoneID) else { return }
        lastWake = .now
        let c = NSWorkspace.OpenConfiguration()
        c.activates = false
        c.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: c)
        log("phone opened in background")
    }
    private func hasWindowElsewhere(_ pid: pid_t) -> Bool {
        let all = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return all.contains { w in
            guard w[kCGWindowOwnerPID as String] as? pid_t == pid, w[kCGWindowLayer as String] as? Int == 0,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { return false }
            return (b["Width"] ?? 0) > 300 && (b["Height"] ?? 0) > 300
        }
    }
    private func callList() throws -> (app: AXUIElement, list: AXUIElement) {
        guard AXIsProcessTrusted() else { throw EngineError.noAccess }
        guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: Self.phoneID).first else { wake(); throw EngineError.phoneStarting }
        let pid = running.processIdentifier
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 2)
        if pid != windowPID { window = nil; windowPID = pid }

        var candidates = attr(app, "AXWindows") as? [AXUIElement] ?? []
        candidates += [element(app, "AXMainWindow"), element(app, "AXFocusedWindow"), window].compactMap { $0 }
        for w in candidates {
            if let l = find(w, { self.role($0) == "AXGroup" && ["recents", "الحديثة", "المكالمات الحديثة"].contains(self.desc($0).lowercased()) }) {
                window = w
                return (app, l)
            }
        }
        if !candidates.isEmpty, candidates.contains(where: { !kids($0).isEmpty }) { throw EngineError.noRecents }
        if hasWindowElsewhere(pid) { throw EngineError.otherDesktop }
        wake()
        throw EngineError.phoneStarting
    }
    private func rows(_ list: AXUIElement) -> [Row] {
        let children = kids(list).map { ($0, role($0)) }
        let start = children.firstIndex { $0.1 == "AXHeading" }
        return children.enumerated().compactMap { i, c in
            guard c.1 == "AXGroup", start.map({ i > $0 }) ?? true, let b = kids(c.0).first(where: { role($0) == "AXButton" }) else { return nil }
            // Scrolled past the heading: tell call rows from favorites by their own Call action.
            if start == nil, !actions(b).contains(where: { ["call", "اتصال"].contains(Match.actionName($0).lowercased()) }) { return nil }
            let d = desc(b)
            return d.isEmpty ? nil : Row(button: b, group: c.0, desc: d)
        }
    }
    private func scrollToTop(_ list: AXUIElement) {
        for _ in 0..<320 {
            if kids(list).contains(where: { role($0) == "AXHeading" }) || perform(list, "AXScrollUpByPage") != .success { return }
            usleep(120_000)
        }
    }
    private func pageDown(_ list: AXUIElement) -> Bool {
        let before = rows(list).map(\.desc)
        guard perform(list, "AXScrollDownByPage") == .success else { return false }
        for _ in 0..<5 { usleep(120_000); if rows(list).map(\.desc) != before { return true } }
        return false
    }

    // MARK: Deleting

    private func menuItems(_ app: AXUIElement) -> [(AXUIElement, String)] {
        var out: [(AXUIElement, String)] = []
        func walk(_ e: AXUIElement, _ d: Int) {
            let r = role(e)
            if r == "AXMenuBar" || d > 30 { return }
            if r == "AXMenuItem" { let t = attr(e, "AXTitle") as? String ?? ""; out.append((e, t.isEmpty ? desc(e) : t)) }
            for k in kids(e) { walk(k, d + 1) }
        }
        walk(app, 0)
        return out
    }
    private func waitGone(_ i: Int, _ before: [String], _ list: AXUIElement) -> Bool {
        for _ in 0..<15 { usleep(150_000); if Match.isGone(i, from: before, now: rows(list).map(\.desc)) { return true } }
        return false
    }
    private func delete(_ row: Row, _ book: RuleBook, _ app: AXUIElement, _ list: AXUIElement) throws {
        let now = desc(row.button)
        guard now == row.desc, book.rule(for: now)?.covers(now) == true else { throw EngineError.listChanged }
        let visible = rows(list), before = visible.map(\.desc)
        guard let i = visible.firstIndex(where: { CFEqual($0.button, row.button) }), before[i] == row.desc else { throw EngineError.listChanged }

        // The row's own delete action needs no visible menu, so it works quietly in the background.
        if let a = actions(row.button).first(where: { !$0.hasPrefix("AX") && Match.isDeleteAction(Match.actionName($0)) }) {
            let r = perform(row.button, a)
            if waitGone(i, before, list) { log("deleted via=action"); return }
            log("action result=\(r.rawValue), row still present; trying menu")
        }
        guard desc(row.button) == row.desc else { throw EngineError.listChanged }
        guard menuItems(app).isEmpty else { throw EngineError.noDelete }
        perform(row.button, "AXShowMenu")
        var items: [(AXUIElement, String)] = []
        for _ in 0..<10 { usleep(150_000); items = menuItems(app); if !items.isEmpty { break } }
        guard let item = items.first(where: { Match.isDelete($0.1) }) else {
            if let i = items.first { perform(i.0, "AXCancel") }
            log("menu had no delete item, items=\(items.count)")
            throw EngineError.noDelete
        }
        perform(item.0, "AXPress")
        guard waitGone(i, before, list) else { log("menu delete left row"); throw EngineError.notRemoved }
        log("deleted via=menu")
    }

    /// Quick look at the newest calls. Gives way as soon as the person asks for something.
    func scan(_ book: RuleBook) throws -> ScanResult {
        let (app, list) = try callList()
        var result = ScanResult()
        let shown = rows(list).map(\.desc), now = Date()
        result.listChanged = !lastList.isEmpty && shown != lastList
        lastList = shown
        firstSeen = Dictionary(shown.map { ($0, firstSeen[$0] ?? now) }, uniquingKeysWith: { a, _ in a })
        while result.deleted < 30, !mustYield {
            guard let r = rows(list).first(where: { r in book.rule(for: r.desc)?.isDue(r.desc, firstSeen: firstSeen[r.desc] ?? now, now: now) == true }) else { break }
            try delete(r, book, app, list)
            result.deleted += 1
        }
        if book.needsWholeList, !mustStepAside {
            // The older calls may be further down, so this scrolls.
            let known = shown.map { d in answered[d].map { $0 ? Outcome.answered : .outgoing } ?? Match.outcome(d) }
            let plan = CleanupPlan(shown, book, outcomes: known, now: now) { firstSeen[$0] ?? now }
            let unread = shown.contains { answered[$0] == nil && needsDetails($0, book.rule(for: $0), ignoringDelay: false, now: now) }
            if sweptBook != book.fingerprint || ((!plan.isEmpty || unread) && shown != sweptList) || now.timeIntervalSince(lastSweep) > 3600 {
                do {
                    result.deleted += try sweep(book, app, list, background: true, ignoringDelay: false)
                    sweptList = rows(list).map(\.desc); lastSweep = .now; sweptBook = book.fingerprint
                } catch EngineError.yielded {}
            }
        }
        if result.deleted > 0 { lastList = rows(list).map(\.desc) }
        result.sharedNames = sharedNames
        return result
    }
    /// Goes through the whole list because the person asked for it now.
    func clean(_ book: RuleBook, ignoringDelay: Bool) throws -> Int {
        let (app, list) = try callList()
        return try sweep(book, app, list, background: false, ignoringDelay: ignoringDelay)
    }
    /// Counts what a setting would delete. Changes nothing. Calls the person made may add to it, because only their details tell.
    func preview(_ book: RuleBook) throws -> Preview {
        let all = try readAll(), now = Date()
        let plan = CleanupPlan(all, book, now: now) { firstSeen[$0] ?? now }, picked = (plan.first + plan.last).filter { book.rule(for: all[$0])?.group != nil }
        return Preview(calls: picked.reduce(0) { $0 + Match.callCount(all[$1]) }, people: Set(picked.compactMap { book.rule(for: all[$0])?.key }).count)
    }
    private func sweep(_ book: RuleBook, _ app: AXUIElement, _ list: AXUIElement, background: Bool, ignoringDelay: Bool) throws -> Int {
        var outcomes: [Outcome] = []
        let all = try read(list, background: background, book: book, ignoringDelay: ignoringDelay, outcomes: &outcomes), now = Date()
        if !ignoringDelay { sharedNames = book.sharedNames(in: all, now: now) }   // otherwise this is about one person only
        let plan = CleanupPlan(all, book, outcomes: outcomes, ignoringDelay: ignoringDelay, now: now) { firstSeen[$0] ?? now }
        var done = 0, skipped = 0, moved = 0, incomplete = Set<String>()
        for picked in [plan.first, plan.last] {
            // If an older call couldn't be deleted, the newer one that settles it stays too, so the next check finds both.
            var targets = plan.certain(picked, in: all).filter { book.rule(for: $0.key).map { !incomplete.contains($0.key) } ?? false }
            guard !targets.isEmpty else { continue }
            scrollToTop(list)
            defer { scrollToTop(list) }
            for _ in 0..<300 {
                while let r = rows(list).first(where: { targets[$0.desc, default: 0] > 0 }) {
                    if background, mustStepAside { throw EngineError.yielded }
                    do {
                        try delete(r, book, app, list)
                        targets[r.desc, default: 0] -= 1
                        done += 1
                    } catch EngineError.listChanged where moved < 20 {
                        moved += 1   // a call arrived; look again
                    } catch let e as EngineError where (e == .notRemoved || e == .noDelete) && skipped < 5 {
                        // One stubborn row shouldn't hold up the rest.
                        skipped += 1
                        targets[r.desc] = 0
                        if let k = book.rule(for: r.desc)?.key { incomplete.insert(k) }
                    }
                }
                if targets.values.allSatisfy({ $0 <= 0 }) || !pageDown(list) { break }
            }
        }
        log("whole list checked, rows=\(all.count) deleted=\(done) skipped=\(skipped)")
        return done
    }
    /// The call list doesn't say whether someone answered a call the person made. Asks only when the answer matters now.
    private func needsDetails(_ desc: String, _ rule: Rule?, ignoringDelay: Bool, now: Date) -> Bool {
        guard let rule, rule.calls.keepsAttempts, Match.outcome(desc) == .outgoing, rule.isRecentEnough(desc, now: now) else { return false }
        return ignoringDelay || (CallAge.atLeast(desc, now: now) ?? now.timeIntervalSince(firstSeen[desc] ?? now)) >= Double(rule.delay.rawValue)
    }
    /// Checks that this version of Phone still offers what Call Cleaner relies on. Changes nothing.
    func checkPhone() throws -> PhoneCheck {
        let (_, list) = try callList()
        let r = rows(list)
        let deletable = r.filter { actions($0.button).contains { !$0.hasPrefix("AX") && Match.isDeleteAction(Match.actionName($0)) } }.count
        return PhoneCheck(rows: r.count, deletable: deletable, shapes: r.prefix(12).map { Match.masked($0.desc) })
    }
    /// Reads the call list from the top without changing it. Rows that stay visible between pages count once.
    func readAll() throws -> [String] {
        let (_, list) = try callList()
        var outcomes: [Outcome] = []
        return try read(list, background: false, book: RuleBook(custom: []), ignoringDelay: false, outcomes: &outcomes)
    }
    /// Reads the details of an outgoing call. Nil when they can't be trusted.
    private func wasAnswered(_ row: Row, _ list: AXUIElement) -> Bool? {
        func canSelect(_ r: Row) -> Bool { actions(r.button).contains { ["call", "اتصال"].contains(Match.actionName($0).lowercased()) } }
        guard let window, canSelect(row), desc(row.button) == row.desc, let name = Match.title(row.desc) else { return nil }
        func texts() -> [String] {
            var texts: [String] = []
            func walk(_ e: AXUIElement, _ d: Int) {
                if d > 30 || CFEqual(e, list) { return }
                if role(e) == "AXStaticText" { texts.append(desc(e)) }
                for k in kids(e) { walk(k, d + 1) }
            }
            walk(window, 0)
            return texts
        }
        func shows(_ t: [String]) -> Bool { t.contains { Match.clean($0) == name } }
        // Phone may keep showing an earlier call with the same person, so someone else has to be selected first.
        // Never a missed call, because that could mark it as seen.
        if shows(texts()) {
            guard let other = rows(list).first(where: { Match.title($0.desc) != name && Match.outcome($0.desc) != .missed && canSelect($0) }) else { return nil }
            perform(other.button, "AXPress")
            for _ in 0..<8 { usleep(100_000); if !shows(texts()) { break } }
            if shows(texts()) { return nil }
        }
        guard desc(row.button) == row.desc else { return nil }
        perform(row.button, "AXPress")
        for _ in 0..<10 {
            usleep(100_000)
            let t = texts()
            if shows(t), let a = t.lazy.compactMap({ Match.wasAnswered(details: $0, row: row.desc) }).first { log("outgoing call: \(a ? "answered" : "not answered")"); return a }
        }
        log("outgoing call: details unclear, kept")
        return nil
    }
    private func read(_ list: AXUIElement, background: Bool, book: RuleBook, ignoringDelay: Bool, outcomes: inout [Outcome]) throws -> [String] {
        scrollToTop(list)
        defer { scrollToTop(list) }
        let now = Date(), today = Calendar.current.startOfDay(for: now), floor = book.isEmpty ? nil : book.floor
        // "Yesterday" means another day tomorrow. Rows with a full date stay true.
        if today != answeredDay { answered = answered.filter { CallAge.hasDate($0.key) }; answeredDay = today }
        var talked = Set<String>(), out: [String] = [], seen = Set<String>()
        func add(_ row: Row) throws {
            let again = !seen.insert(row.desc).inserted
            out.append(row.desc)
            var o = Match.outcome(row.desc)
            defer { outcomes.append(o) }
            guard let rule = book.rule(for: row.desc), rule.calls.keepsAttempts else { return }
            // Once they talked, older calls go anyway.
            if needsDetails(row.desc, rule, ignoringDelay: ignoringDelay, now: now), !talked.contains(rule.key) {
                if background, mustStepAside { throw EngineError.yielded }
                // Rows that read alike may have gone differently, so only a first one is remembered.
                if let a = (again ? nil : answered[row.desc]) ?? wasAnswered(row, list) {
                    if !again { answered[row.desc] = a }
                    if a { o = .answered }
                }
            }
            let age = CallAge.atLeast(row.desc, now: now) ?? now.timeIntervalSince(firstSeen[row.desc] ?? now)
            if o == .answered, rule.isRecentEnough(row.desc, now: now), ignoringDelay || age >= Double(rule.delay.rawValue) { talked.insert(rule.key) }
        }
        let top = rows(list)
        var last = top.map(\.desc)
        for r in top { try add(r) }
        for _ in 0..<(background ? 60 : 300) where out.count < 5000 {
            if background, mustStepAside { throw EngineError.yielded }
            if let floor, let end = last.last, let day = CallAge.earliest(end, now: now), day < floor { break }
            guard pageDown(list) else { break }
            let page = rows(list), shown = page.map(\.desc)
            for r in page.dropFirst(Match.overlap(last, shown)) { try add(r) }
            last = shown
        }
        return out
    }
    /// The newest calls, offered when choosing a setting for someone.
    func newest() throws -> [String] { rows(try callList().list).map(\.desc) }
}
