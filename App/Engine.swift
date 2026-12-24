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

struct ScanResult: Sendable { var deleted = 0; var listChanged = false; var rows: [String] = [] }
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
    private var answered: [String: Bool] = [:]   // calls you made, by row; only valid for one day because rows say "Yesterday"
    private var answeredDay = Date.distantPast

    // MARK: Scheduling

    private var mustYield: Bool { lock.withLock { waiting > 0 } }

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
        for _ in 0..<80 {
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
    private func waitGone(_ row: Row, _ list: AXUIElement, count: Int) -> Bool {
        for _ in 0..<15 { usleep(150_000); if rows(list).filter({ $0.desc == row.desc }).count < count { return true } }
        return false
    }
    private func delete(_ row: Row, _ rules: [Rule], _ app: AXUIElement, _ list: AXUIElement) throws {
        let now = desc(row.button)
        guard now == row.desc, rules.contains(where: { $0.covers(now) }) else { throw EngineError.listChanged }
        let count = rows(list).filter { $0.desc == row.desc }.count

        // The row's own delete action needs no visible menu, so it works quietly in the background.
        if let a = actions(row.button).first(where: { !$0.hasPrefix("AX") && Match.isDeleteAction(Match.actionName($0)) }) {
            let r = perform(row.button, a)
            if waitGone(row, list, count: count) { log("deleted via=action"); return }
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
        guard waitGone(row, list, count: count) else { log("menu delete left row"); throw EngineError.notRemoved }
        log("deleted via=menu")
    }

    /// Quick look at the newest calls. Gives way as soon as the person asks for something.
    func scan(_ rules: [Rule]) throws -> ScanResult {
        let (app, list) = try callList()
        var result = ScanResult()
        let shown = rows(list).map(\.desc), now = Date()
        result.listChanged = !lastList.isEmpty && shown != lastList
        lastList = shown
        firstSeen = Dictionary(shown.map { ($0, firstSeen[$0] ?? now) }, uniquingKeysWith: { a, _ in a })
        while result.deleted < 30, !mustYield {
            guard let r = rows(list).first(where: { r in rules.contains { $0.isDue(r.desc, firstSeen: firstSeen[r.desc] ?? now, now: now) } }) else { break }
            try delete(r, rules, app, list)
            result.deleted += 1
        }
        let keeping = rules.filter(\.calls.keepsAttempts)
        if !keeping.isEmpty, !mustYield, NSWorkspace.shared.frontmostApplication?.bundleIdentifier != Self.phoneID {
            // The older calls may be further down, so this scrolls. It waits while the person is using Phone.
            let plan = AttemptPlan(shown, keeping, now: now) { firstSeen[$0] ?? now }
            let unread = shown.contains { d in Match.outcome(d) == .outgoing && answered[d] == nil && keeping.contains { Match.row(d, matches: $0) } }
            if ((!plan.isEmpty || unread) && shown != sweptList) || now.timeIntervalSince(lastSweep) > 3600 {
                do {
                    result.deleted += try sweep(keeping, app, list, background: true)
                    sweptList = rows(list).map(\.desc); lastSweep = .now
                } catch EngineError.yielded {}
            }
        }
        if result.deleted > 0 { lastList = rows(list).map(\.desc) }
        result.rows = lastList
        return result
    }
    /// Goes through the whole list. Ignores delays, because the person asked for it now.
    func deleteAll(_ rules: [Rule]) throws -> Int {
        let (app, list) = try callList()
        let keeping = rules.filter(\.calls.keepsAttempts), rules = rules.filter { !$0.calls.keepsAttempts }
        var done = keeping.isEmpty ? 0 : try sweep(keeping, app, list, background: false)
        if rules.isEmpty { return done }
        scrollToTop(list)
        defer { scrollToTop(list) }
        for _ in 0..<300 {
            while let r = rows(list).first(where: { r in rules.contains { $0.covers(r.desc) } }) {
                try delete(r, rules, app, list)
                done += 1
                if done >= 1000 { return done }
            }
            if !pageDown(list) { break }
        }
        return done
    }
    /// Deletes settled calls of people whose unanswered calls are kept.
    /// Reads the whole list first, because what happened later decides what an earlier call means.
    private func sweep(_ rules: [Rule], _ app: AXUIElement, _ list: AXUIElement, background: Bool) throws -> Int {
        var outcomes: [Outcome] = []
        let all = try read(list, background: background, rules: rules, outcomes: &outcomes), now = Date()
        let plan = AttemptPlan(all, rules, outcomes: outcomes, ignoringDelay: !background, now: now) { firstSeen[$0] ?? now }
        var done = 0
        for picked in [plan.first, plan.last] {
            var targets = AttemptPlan.certain(picked, in: all, plan: plan)
            guard !targets.isEmpty else { continue }
            scrollToTop(list)
            defer { scrollToTop(list) }
            for _ in 0..<300 {
                while let r = rows(list).first(where: { targets[$0.desc, default: 0] > 0 }) {
                    if background, mustYield { throw EngineError.yielded }
                    try delete(r, rules, app, list)
                    targets[r.desc, default: 0] -= 1
                    done += 1
                }
                if targets.values.allSatisfy({ $0 <= 0 }) || !pageDown(list) { break }
            }
        }
        return done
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
        return try read(list, background: false, rules: [], outcomes: &outcomes)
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
    private func read(_ list: AXUIElement, background: Bool, rules: [Rule], outcomes: inout [Outcome]) throws -> [String] {
        scrollToTop(list)
        defer { scrollToTop(list) }
        let today = Calendar.current.startOfDay(for: .now)
        if today != answeredDay { answered = [:]; answeredDay = today }
        var talked = Set<UUID>()
        func outcome(_ row: Row, again: Bool) throws -> Outcome {
            let o = Match.outcome(row.desc)
            guard let rule = rules.first(where: { Match.row(row.desc, matches: $0) }) else { return o }
            if o == .answered, rule.delay == .none { talked.insert(rule.id) }
            // Once they talked, older calls go anyway.
            guard o == .outgoing, !talked.contains(rule.id) else { return o }
            if background, mustYield { throw EngineError.yielded }
            // Rows that read alike may have gone differently, so only a first one is remembered.
            let known = again ? nil : answered[row.desc]
            guard let a = known ?? wasAnswered(row, list) else { return o }
            if !again { answered[row.desc] = a }
            if a, rule.delay == .none { talked.insert(rule.id) }
            return a ? .answered : .outgoing
        }
        let top = rows(list)
        var out: [String] = [], last = top.map(\.desc)
        for r in top { outcomes.append(try outcome(r, again: out.contains(r.desc))); out.append(r.desc) }
        for _ in 0..<60 where out.count < 1000 {
            if background, mustYield { throw EngineError.yielded }
            guard pageDown(list) else { break }
            let page = rows(list), now = page.map(\.desc)
            for r in page.dropFirst(Match.overlap(last, now)) { outcomes.append(try outcome(r, again: out.contains(r.desc))); out.append(r.desc) }
            last = now
        }
        return out
    }
    /// Unsaved numbers in the visible part of the list, offered when adding someone.
    func recentNumbers() throws -> [String] {
        let (_, list) = try callList()
        var seen = Set<String>()
        return rows(list).compactMap { Match.title($0.desc) }.filter { PhoneNumber.looksLikeNumber($0) && seen.insert($0).inserted }
    }
}
