import AppKit
import AppIntents
import ApplicationServices
import Contacts
import Observation
import ServiceManagement

enum Pane {
    case accessibility, contacts, loginItems
    var url: URL {
        switch self {
        case .accessibility: URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")!
        case .contacts: URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Contacts")!
        case .loginItems: URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!
        }
    }
}

enum CleanupState: Equatable {
    case off, nobody, watching, needsAccess, paused, waiting(String)
}

/// Things worth deciding once. Each stays in the main window until the person chooses, then lives in Settings.
enum Choice: String, CaseIterable { case login, menuBar, lock }

@MainActor @Observable final class Model {
    static let shared = Model()

    // Saved
    private(set) var people: [Person] = []
    private(set) var kept: [Person] = []
    var autoEnabled = false { didSet { store("auto", autoEnabled); retryAfter = .distantPast; updateState(); if autoEnabled { Task { await scan() } } } }
    var onboarded = false { didSet { store("onboarded2", onboarded) } }
    var runInBackground = true { didSet { store("background", runInBackground) } }
    var showMenuBarIcon = true { didSet { store("menuBar", showMenuBarIcon) } }
    var schedule = Schedule() { didSet { if let d = try? JSONEncoder().encode(schedule) { store("schedule", d) }; updateState() } }
    var discreet = false { didSet { store("discreet", discreet) } }
    var checksForUpdates = true { didSet { store("checkUpdates", checksForUpdates) } }
    /// What someone gets when they are added. Changing it leaves people already on the list alone.
    var newCalls = CallFilter.all { didSet { store("newCalls", newCalls.rawValue) } }
    var newDelay = Delay.none { didSet { store("newDelay", newDelay.rawValue) } }
    private(set) var requiresUnlock = false
    private(set) var decided: Set<String> = []
    var settingsTab = "general"   // not saved
    private(set) var lastCleaned: Date?
    private(set) var listChanged: Date?   // not saved

    // Live
    private(set) var accessibility = false
    private(set) var contactsStatus = CNContactStore.authorizationStatus(for: .contacts)
    private(set) var index = ContactIndex()
    private(set) var state = CleanupState.off
    private(set) var working: Set<UUID> = []
    private(set) var cleaningAll = false
    private(set) var results: [UUID: String] = [:]
    private var newestRows: [String] = []   // never saved
    private(set) var loginStatus = SMAppService.mainApp.status
    var alert: String?
    var openWindow: (() -> Void)?
    let lock: AppLock
    let updater = Updater()

    let demo: String?
    private let engine = Engine()
    private let watcher = PhoneWatcher()
    private var lastUpdateCheck = Date.distantPast
    private let defaults: UserDefaults?
    private var scanning = false
    private var retryAfter = Date.distantPast
    private var ticks = 0
    private var contactsObserver: NSObjectProtocol?
    private var reload: Task<Void, Never>?

    var contactsAllowed: Bool { contactsStatus == .authorized }

    private init() {
        let a = CommandLine.arguments
        demo = a.firstIndex(of: "--demo").map { a.indices.contains($0 + 1) ? a[$0 + 1] : "main" }
        defaults = demo == nil ? .standard : nil
        lock = AppLock(locked: demo == nil ? UserDefaults.standard.bool(forKey: "lock") : demo == "locked")
        if let demo { loadDemo(demo); return }
        let d = UserDefaults.standard
        if let data = d.data(forKey: "people"), let p = try? JSONDecoder().decode([Person].self, from: data) { people = p }
        if let data = d.data(forKey: "kept"), let p = try? JSONDecoder().decode([Person].self, from: data) { kept = p }
        if let data = d.data(forKey: "schedule"), let s = try? JSONDecoder().decode(Schedule.self, from: data) { schedule = s }
        requiresUnlock = lock.locked
        discreet = d.bool(forKey: "discreet")
        checksForUpdates = d.object(forKey: "checkUpdates") as? Bool ?? true
        newCalls = d.string(forKey: "newCalls").flatMap(CallFilter.init) ?? .all
        newDelay = Delay(rawValue: d.integer(forKey: "newDelay")) ?? .none
        autoEnabled = d.bool(forKey: "auto")
        onboarded = d.bool(forKey: "onboarded2")
        runInBackground = d.object(forKey: "background") as? Bool ?? true
        showMenuBarIcon = d.object(forKey: "menuBar") as? Bool ?? true
        lastCleaned = d.object(forKey: "lastCleaned") as? Date
        decided = Set(d.stringArray(forKey: "decided") ?? [])
        accessibility = AXIsProcessTrusted()
    }

    func start() {
        guard demo == nil else { return }
        loadContacts()
        contactsObserver = NotificationCenter.default.addObserver(forName: .CNContactStoreDidChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Model.shared.scheduleReload() }
        }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Model.shared.lockIfNeeded() }
        }
        watcher.onChange = { [weak self] in Task { await self?.scan() } }
        updateState()
        if onboarded, !accessibility { accessWasLost() }
        Task { while true { try? await Task.sleep(for: .seconds(1)); await tick() } }
    }

    private func store(_ key: String, _ value: Any) { defaults?.set(value, forKey: key) }
    private func savePeople() {
        if let d = try? JSONEncoder().encode(people) { store("people", d) }
        if let d = try? JSONEncoder().encode(kept) { store("kept", d) }
        updateState()
    }

    // MARK: Watching

    private func tick() async {
        ticks += 1
        let trusted = AXIsProcessTrusted()
        if trusted != accessibility {
            accessibility = trusted
            retryAfter = .distantPast
            updateState()
            if !trusted, onboarded { accessWasLost() }
        }
        let c = CNContactStore.authorizationStatus(for: .contacts)
        if c != contactsStatus { contactsStatus = c; loadContacts() }
        if ticks % 3 == 0 { let s = SMAppService.mainApp.status; if s != loginStatus { loginStatus = s } }
        if ticks % 5 == 0 {
            if accessibility { watcher.attach() } else { watcher.detach() }
            updateState()
            await scan()
        }
        if checksForUpdates, onboarded, Date().timeIntervalSince(lastUpdateCheck) > 86400 { lastUpdateCheck = .now; await updater.check(quietly: true) }
    }

    /// Runs beside the interface. Nothing in the window is disabled while it works.
    private func scan() async {
        guard demo == nil, autoEnabled, onboarded, accessibility, !scanning, Date() >= retryAfter else { return }
        guard schedule.allows(.now), !rules.isEmpty else { return }
        let rules = rules
        scanning = true
        defer { scanning = false }
        do {
            let r = try await engine.background { try $0.scan(rules) }
            if r.deleted > 0 { cleaned() }
            if r.rows != newestRows { newestRows = r.rows }
            if r.listChanged || r.deleted > 0 { listChanged = .now }
            setState(.watching)
        } catch {
            // Don't hammer Phone when it can't delete right now.
            let e = error as? EngineError
            if e == .noDelete || e == .notRemoved { retryAfter = .now + 60 }
            if autoEnabled { setState(e == .noAccess ? .needsAccess : .waiting(error.localizedDescription)) }
        }
    }
    private var rules: [Rule] { people.map { index.rule(for: $0).rule }.filter { !$0.names.isEmpty || !$0.numbers.isEmpty } }

    /// Deletes everyone's calls from the whole list, whatever the delay or schedule.
    func cleanNow() async throws -> Int {
        guard demo == nil else { return 0 }
        guard accessibility else { throw EngineError.noAccess }
        let rules = rules
        guard !rules.isEmpty else { return 0 }
        let n = try await engine.request { try $0.deleteAll(rules) }
        if n > 0 { cleaned() }
        return n
    }
    func cleanNowFromMenu() {
        guard !cleaningAll else { return }
        cleaningAll = true
        Task {
            defer { cleaningAll = false }
            do { _ = try await cleanNow() } catch { alert = error.localizedDescription; showWindow() }
        }
    }
    var statusText: String {
        switch state {
        case .off: "Automatic Cleanup is off."
        case .nobody: "Nobody is on the list yet."
        case .needsAccess: "Accessibility access is off."
        case .paused: "Paused until the scheduled hours."
        case .watching: "Watching for new calls."
        case .waiting(let why): why
        }
    }
    func checkPhone() async -> Result<PhoneCheck, EngineError> {
        if demo != nil { return .success(PhoneCheck(rows: 12, deletable: 12, shapes: [])) }
        do { return .success(try await engine.request { try $0.checkPhone() }) }
        catch { return .failure(error as? EngineError ?? .noRecents) }
    }

    // MARK: Choices

    var openChoices: [Choice] {
        Choice.allCases.filter { c in
            guard !decided.contains(c.rawValue) else { return false }
            switch c {
            case .login: return !opensAtLogin
            case .menuBar: return showMenuBarIcon
            case .lock: return !requiresUnlock
            }
        }
    }
    func decide(_ c: Choice) { decided.insert(c.rawValue); store("decided", decided.sorted()) }
    func setShowsMenuBarIcon(_ on: Bool) { showMenuBarIcon = on; decide(.menuBar) }

    // MARK: Privacy

    func setRequiresUnlock(_ on: Bool) {
        guard demo == nil else { requiresUnlock = on; decide(.lock); return }
        Task {
            // Both directions need the owner, so nobody else can lock you out or let themselves in.
            guard await lock.authenticate(on ? "lock your list of people" : "stop locking your list of people") else { return }
            requiresUnlock = on; store("lock", on); decide(.lock)
        }
    }
    func lockIfNeeded() { if requiresUnlock { lock.lock() } }

    private func setState(_ s: CleanupState) { if autoEnabled, state != s { state = s } }
    private func updateState() {
        if !autoEnabled { state = .off }
        else if people.isEmpty { state = .nobody }
        else if !accessibility { state = .needsAccess }
        else if !schedule.allows(.now) { state = .paused }
        else if [.off, .nobody, .needsAccess, .paused].contains(state) { state = .watching }
    }
    private func cleaned() { lastCleaned = .now; store("lastCleaned", Date.now) }

    // MARK: People

    func sharesName(_ p: Person) -> Bool { index.rule(for: p).sharedName }
    func displayName(_ p: Person) -> String {
        p.numbers.lazy.compactMap { self.index.owners(ofNumber: $0).first?.name }.first ?? p.name
    }
    func isAdded(_ e: ContactEntry) -> Bool {
        people.contains { p in p.contactID == e.id || p.numbers.contains { n in e.numbers.contains { PhoneNumber.same($0, n) } } }
    }
    func add(_ e: ContactEntry) {
        guard !isAdded(e) else { return }
        put(Person(name: e.name, numbers: e.numbers, contactID: e.id), .delete); savePeople()
    }
    func add(number raw: String) {
        let n = Match.clean(raw)
        if let e = index.owners(ofNumber: n).first { add(e); return }
        guard !people.contains(where: { $0.numbers.contains { PhoneNumber.same($0, n) } }) else { return }
        put(Person(name: n, numbers: [n]), .delete); savePeople()
    }
    func set(_ id: UUID, calls: CallFilter? = nil, delay: Delay? = nil) {
        guard let i = people.firstIndex(where: { $0.id == id }) else { return }
        if let calls { people[i].calls = calls }
        if let delay { people[i].delay = delay }
        savePeople()
    }
    func remove(_ id: UUID) { people.removeAll { $0.id == id }; results[id] = nil; savePeople() }

    func deleteCalls(_ p: Person) {
        guard !working.contains(p.id) else { return }
        guard demo == nil else { results[p.id] = "Deleted 3 entries"; return }
        let rule = index.rule(for: p).rule
        working.insert(p.id); results[p.id] = nil
        Task {
            defer { working.remove(p.id) }
            do {
                let n = try await engine.request { try $0.deleteAll([rule]) }
                if n > 0 { cleaned() }
                results[p.id] = n == 0 ? "No calls found" : n == 1 ? "Deleted 1 entry" : "Deleted \(n) entries"
            } catch { alert = error.localizedDescription }
        }
    }
    func recentNumbers() async -> [String] {
        if demo != nil { return ["+1 303 555 0142"] }
        let found = (try? await engine.request { try $0.recentNumbers() }) ?? []
        return found.filter { n in !people.contains { $0.numbers.contains { PhoneNumber.same($0, n) } } }
    }

    // MARK: Reviewing callers

    func decision(_ p: Person) -> Decision? {
        people.contains { $0.isSame(as: p) } ? .delete : kept.contains { $0.isSame(as: p) } ? .keep : nil
    }
    /// New callers among the newest calls, for the hint in the main window.
    var undecided: Int { index.callers(in: newestRows).count { $0.person.map { decision($0) == nil } ?? false } }

    /// Everyone is on one list at most. Moving someone who is already on the right list keeps their options.
    private func put(_ p: Person, _ d: Decision) {
        switch d {
        case .delete:
            kept.removeAll { $0.isSame(as: p) }
            if !people.contains(where: { $0.isSame(as: p) }) { var n = p; n.calls = newCalls; n.delay = newDelay; people.append(n) }
        case .keep:
            for gone in people where gone.isSame(as: p) { results[gone.id] = nil }
            people.removeAll { $0.isSame(as: p) }
            if !kept.contains(where: { $0.isSame(as: p) }) { kept.append(p) }
        }
    }
    func callers() async throws -> [Caller] {
        if demo != nil { return index.callers(in: Self.demoRows) }
        guard accessibility else { throw EngineError.noAccess }
        return index.callers(in: try await engine.request { try $0.readAll() })
    }
    /// Saves the choices, then deletes the calls of those newly marked for deletion.
    func apply(_ choices: [(Person, Decision)]) {
        let fresh = choices.filter { $0.1 == .delete && decision($0.0) != .delete }.map(\.0)
        for (p, d) in choices { put(p, d) }
        savePeople()
        for p in fresh { if let saved = people.first(where: { $0.isSame(as: p) }) { deleteCalls(saved) } }
    }

    // MARK: Contacts

    private func scheduleReload() {
        reload?.cancel()
        reload = Task { try? await Task.sleep(for: .seconds(1)); if !Task.isCancelled { loadContacts() } }
    }
    private func loadContacts() {
        guard contactsAllowed else { return }
        Task {
            let entries = await Task.detached(priority: .userInitiated) { Self.fetchContacts() }.value
            index = ContactIndex(entries)
            linkNumbers()
        }
    }
    /// Gives entries saved by name alone their phone numbers, if exactly one contact has that name.
    private func linkNumbers() {
        var changed = false
        for i in people.indices where people[i].numbers.isEmpty {
            let owners = index.owners(ofName: people[i].name)
            if owners.count == 1, let e = index.entry(owners.first!), !e.numbers.isEmpty {
                people[i].numbers = e.numbers; people[i].contactID = e.id; changed = true
            }
        }
        if changed { savePeople() }
    }
    nonisolated private static func fetchContacts() -> [ContactEntry] {
        let full = CNContactFormatter.descriptorForRequiredKeys(for: .fullName)
        let keys: [CNKeyDescriptor] = [full] + [CNContactNamePrefixKey, CNContactGivenNameKey, CNContactMiddleNameKey, CNContactFamilyNameKey,
            CNContactNameSuffixKey, CNContactNicknameKey, CNContactOrganizationNameKey, CNContactPhoneNumbersKey].map { $0 as CNKeyDescriptor }
        let req = CNContactFetchRequest(keysToFetch: keys)
        req.sortOrder = .userDefault
        var out: [ContactEntry] = []
        try? CNContactStore().enumerateContacts(with: req) { c, _ in
            let name = CNContactFormatter.string(from: c, style: .fullName) ?? c.organizationName
            let parts = [c.namePrefix, c.givenName, c.middleName, c.familyName, c.nameSuffix]
            func join(_ r: [Int]) -> String { r.map { parts[$0] }.filter { !$0.isEmpty }.joined(separator: " ") }
            let person = [join([1, 3]), join([1, 2, 3]), join([0, 1, 3]), join([0, 1, 2, 3]), join([0, 1, 2, 3, 4]), c.nickname]
            let aliases = Set(person + (join([1, 3]).isEmpty ? [c.organizationName] : [])).filter { !$0.isEmpty }
            let numbers = c.phoneNumbers.map(\.value.stringValue)
            if !name.isEmpty || !numbers.isEmpty { out.append(ContactEntry(id: c.identifier, name: name.isEmpty ? numbers[0] : name, aliases: aliases, numbers: numbers)) }
        }
        return out
    }

    // MARK: Permissions

    func openSettings(_ p: Pane) { if demo == nil { NSWorkspace.shared.open(p.url) } }
    /// Adds the app to the Accessibility list, then shows that list.
    func requestAccessibility() {
        guard demo == nil else { return }
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        openSettings(.accessibility)
    }
    func requestContacts() {
        guard demo == nil else { return }
        guard contactsStatus == .notDetermined else { openSettings(.contacts); return }
        Task { _ = try? await CNContactStore().requestAccess(for: .contacts); contactsStatus = CNContactStore.authorizationStatus(for: .contacts); loadContacts() }
    }
    private func accessWasLost() {
        showWindow()
        requestAccessibility()
    }
    func showWindow() {
        NSApp.setActivationPolicy(.regular)
        openWindow?()
        NSApp.activate()
    }

    // MARK: Login

    var opensAtLogin: Bool { loginStatus == .enabled || loginStatus == .requiresApproval }
    func setOpensAtLogin(_ on: Bool) {
        guard demo == nil else { decide(.login); return }
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; decide(.login) }
        catch { alert = "Couldn’t change the login setting. \(error.localizedDescription)" }
        loginStatus = SMAppService.mainApp.status
    }

    // MARK: Demo (sample data, never touches Phone, Contacts, or saved settings)

    private static let demoRows = ["Missed call, +1 303 555 0142, 9:41 AM", "Robin Clarke, mobile, 9:12 AM", "Alex Morgan, mobile, 8:30 AM", "Sam Rivera, 3 calls, mobile, yesterday",
        "+1 303 555 0142, yesterday", "Missed call, +1 202 555 0171, yesterday", "Robin Clarke, mobile, yesterday", "Priya Nair, mobile, yesterday", "+44 20 7946 0052, yesterday"]
    private func loadDemo(_ d: String) {
        index = ContactIndex([
            ContactEntry(id: "1", name: "Alex Morgan", aliases: [], numbers: ["+1 202 555 0114"]),
            ContactEntry(id: "2", name: "Jamie Chen", aliases: [], numbers: ["+1 202 555 0127", "+1 202 555 0128"]),
            ContactEntry(id: "3", name: "Priya Nair", aliases: [], numbers: ["+44 20 7946 0018"]),
            ContactEntry(id: "4", name: "Robin Clarke", aliases: [], numbers: ["+44 20 7946 0036"]),
            ContactEntry(id: "5", name: "Sam Rivera", aliases: [], numbers: ["+1 303 555 0165"])])
        contactsStatus = d == "nocontacts" || d == "welcome" ? .denied : .authorized
        accessibility = !["access", "welcome", "step-access"].contains(d)
        onboarded = !(d == "welcome" || d.hasPrefix("step"))
        requiresUnlock = d == "locked"
        if d != "choices" && d != "new" { decided = Set(Choice.allCases.map(\.rawValue)) }
        discreet = d == "discreet"
        if ["main", "nocontacts", "locked", "discreet", "settings", "choices", "review"].contains(d) {
            kept = [Person(name: "Robin Clarke", numbers: ["+44 20 7946 0036"], contactID: "4")]; newestRows = Self.demoRows
            people = index.entries.prefix(3).map { Person(name: $0.name, numbers: $0.numbers, contactID: $0.id) } + [Person(name: "+1 303 555 0199", numbers: ["+1 303 555 0199"])]
            people[1].calls = .exceptMissedDay; people[2].delay = .hour
            autoEnabled = true; state = .watching; lastCleaned = .now.addingTimeInterval(-120); listChanged = lastCleaned
        }
    }
}
