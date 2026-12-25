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
    /// People and numbers with a setting of their own.
    private(set) var custom: [Person] = []
    /// Nothing is deleted for a group until the person chooses.
    private(set) var contacts = GroupSetting()
    private(set) var unsaved = GroupSetting()
    var delay = Delay.day { didSet { store("everyoneDelay", delay.rawValue) } }
    /// People from an earlier version who may simply follow the setting for everyone now.
    private(set) var cameFromOldList = false
    var autoEnabled = false { didSet { store("auto", autoEnabled); retryAfter = .distantPast; updateState(); if autoEnabled { Task { await scan() } } } }
    var onboarded = false { didSet { store("onboarded2", onboarded) } }
    var runInBackground = true { didSet { store("background", runInBackground) } }
    var showMenuBarIcon = true { didSet { store("menuBar", showMenuBarIcon) } }
    var schedule = Schedule() { didSet { if let d = try? JSONEncoder().encode(schedule) { store("schedule", d) }; updateState() } }
    var discreet = false { didSet { store("discreet", discreet) } }
    var checksForUpdates = true { didSet { store("checkUpdates", checksForUpdates) } }
    private(set) var requiresUnlock = false
    private(set) var decided: Set<String> = []
    var settingsTab = "general"   // not saved
    private(set) var lastCleaned: Date?
    private(set) var listChanged: Date?   // not saved

    // Live
    private(set) var accessibility = false
    private(set) var contactsStatus = CNContactStore.authorizationStatus(for: .contacts)
    private(set) var index = ContactIndex()
    private var contactsLoaded = false
    private var contactsRead = false
    private(set) var state = CleanupState.off
    private(set) var working: Set<UUID> = []
    private(set) var cleaningAll = false
    private(set) var lastResult: String?   // not saved
    private var foundShared: [String] = []   // not saved
    private var hiddenShared: Set<String> = []
    private(set) var results: [UUID: String] = [:]
    struct Once { let person: Person; var result: String? }
    private(set) var once: [Once] = []   // never saved
    /// A stronger setting that waits for a yes.
    var proposal: Proposal?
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
        func saved<T: Decodable>(_ key: String) -> T? { d.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
        if let c: [Person] = saved("custom") { custom = c; cameFromOldList = d.bool(forKey: "cameFromOldList") }
        else {
            // Before version 4 there were two lists. They stay in the settings file, so nothing is lost.
            custom = (saved("people") ?? []) + (saved("kept") ?? []).map { (p: Person) in var p = p; p.calls = .none; return p }
            cameFromOldList = !custom.isEmpty
            store("cameFromOldList", cameFromOldList); saveCustom()
        }
        contacts = saved("contacts") ?? GroupSetting()
        unsaved = saved("unsaved") ?? GroupSetting()
        delay = d.object(forKey: "everyoneDelay").flatMap { $0 as? Int }.flatMap(Delay.init) ?? .day
        schedule = saved("schedule") ?? Schedule()
        hiddenShared = Set(d.stringArray(forKey: "hiddenShared") ?? [])
        requiresUnlock = lock.locked
        discreet = d.bool(forKey: "discreet")
        checksForUpdates = d.object(forKey: "checkUpdates") as? Bool ?? true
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
    private func save(_ key: String, _ value: some Encodable) { if let d = try? JSONEncoder().encode(value) { store(key, d) } }
    private func saveCustom() { save("custom", custom); updateState() }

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
        guard demo == nil, autoEnabled, onboarded, accessibility, !scanning, contactsRead || !contactsAllowed, Date() >= retryAfter else { return }
        let book = self.book
        guard schedule.allows(.now), !book.isEmpty else { return }
        scanning = true
        defer { scanning = false }
        do {
            let r = try await engine.background { try $0.scan(book) }
            if r.deleted > 0 { cleaned() }
            if r.sharedNames != foundShared { foundShared = r.sharedNames }
            if r.listChanged || r.deleted > 0 { listChanged = .now }
            setState(.watching)
        } catch {
            // Don't hammer Phone when it can't delete right now.
            let e = error as? EngineError
            if e == .noDelete || e == .notRemoved { retryAfter = .now + 60 }
            if autoEnabled { setState(e == .noAccess ? .needsAccess : .waiting(error.localizedDescription)) }
        }
    }
    private func book(contacts: GroupSetting, unsaved: GroupSetting) -> RuleBook {
        // Without Contacts, nobody can tell a saved number from an unsaved one, so the settings for everyone wait.
        let ready = contactsAllowed && contactsLoaded
        return RuleBook(custom: custom.map { index.rule(for: $0).rule }.filter { !$0.names.isEmpty || !$0.numbers.isEmpty },
                        index: index, contacts: ready ? contacts : GroupSetting(), unsaved: ready ? unsaved : GroupSetting(), delay: delay)
    }
    private var book: RuleBook { book(contacts: contacts, unsaved: unsaved) }
    /// Someone's calls may be deleted, now or later.
    var hasRules: Bool { contacts.calls != .none || unsaved.calls != .none || custom.contains { $0.calls != .none } }

    /// Goes through the whole list now, whatever the schedule. Calls that are still too new stay.
    func cleanNow() async throws -> Int {
        guard demo == nil else { return 0 }
        guard accessibility else { throw EngineError.noAccess }
        let book = self.book
        guard !book.isEmpty else { return 0 }
        let n = try await engine.request { try $0.clean(book, ignoringDelay: false) }
        if n > 0 { cleaned() }
        return n
    }
    func cleanNowFromMenu() {
        guard !cleaningAll else { return }
        cleaningAll = true; lastResult = nil
        Task {
            defer { cleaningAll = false }
            do {
                let n = try await cleanNow()
                lastResult = n == 0 ? "Nothing to delete" : n == 1 ? "Deleted 1 entry" : "Deleted \(n) entries"
            } catch { alert = error.localizedDescription; showWindow() }
        }
    }
    var statusText: String {
        switch state {
        case .off: "Automatic Cleanup is off."
        case .nobody: "Every call is kept."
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
            guard await lock.authenticate(on ? "lock your settings and names" : "stop locking your settings and names") else { return }
            requiresUnlock = on; store("lock", on); decide(.lock)
        }
    }
    func lockIfNeeded() { if requiresUnlock { lock.lock() } }

    private func setState(_ s: CleanupState) { if autoEnabled, state != s { state = s } }
    private func updateState() {
        if !autoEnabled { state = .off }
        else if !hasRules { state = .nobody }
        else if !accessibility { state = .needsAccess }
        else if !schedule.allows(.now) { state = .paused }
        else if [.off, .nobody, .needsAccess, .paused].contains(state) { state = .watching }
    }
    private func cleaned() { lastCleaned = .now; store("lastCleaned", Date.now) }

    // MARK: Custom

    func sharesName(_ p: Person) -> Bool { index.rule(for: p).sharedName }
    func displayName(_ p: Person) -> String {
        p.numbers.lazy.compactMap { self.index.owners(ofNumber: $0).first?.name }.first ?? p.name
    }
    func custom(for p: Person) -> Person? { custom.first { $0.isSame(as: p) } }
    /// Gives someone their own setting, or changes it. Deletes right away when that is what they chose.
    func set(_ p: Person, calls: CallFilter, cleaning: Bool = false) {
        if let i = custom.firstIndex(where: { $0.isSame(as: p) }) { custom[i].calls = calls; results[custom[i].id] = nil }
        else { var n = p; n.calls = calls; custom.append(n) }
        saveCustom()
        if cleaning, let saved = custom(for: p) { deleteCalls(saved) }
    }
    func set(_ id: UUID, delay: Delay) {
        guard let i = custom.firstIndex(where: { $0.id == id }) else { return }
        custom[i].delay = delay; saveCustom()
    }
    func remove(_ id: UUID) { custom.removeAll { $0.id == id }; results[id] = nil; saveCustom() }

    func deleteCalls(_ p: Person) {
        guard p.calls != .none, !working.contains(p.id) else { return }
        guard demo == nil else { results[p.id] = "Deleted 3 entries"; return }
        let book = RuleBook(custom: [index.rule(for: p).rule])
        working.insert(p.id); results[p.id] = nil
        Task {
            defer { working.remove(p.id) }
            do {
                let n = try await engine.request { try $0.clean(book, ignoringDelay: true) }
                if n > 0 { cleaned() }
                results[p.id] = n == 0 ? "No calls found" : n == 1 ? "Deleted 1 entry" : "Deleted \(n) entries"
            } catch { alert = error.localizedDescription }
        }
    }
    /// Deletes every call with someone now and saves nothing about them. Their next calls follow the usual settings.
    func deleteOnce(_ p: Person) {
        guard !once.contains(where: { $0.result == nil }) else { return }
        once.removeAll { $0.person.isSame(as: p) }
        once.append(Once(person: p))
        func finish(_ s: String?) {
            guard let i = once.firstIndex(where: { $0.person.isSame(as: p) }) else { return }
            if let s { once[i].result = s } else { once.remove(at: i) }
        }
        guard demo == nil else { finish("Deleted 3 entries"); return }
        var all = p; all.calls = .all; all.delay = .none
        let found = index.rule(for: all), book = RuleBook(custom: [found.rule])
        Task {
            do {
                let n = try await engine.request { try $0.clean(book, ignoringDelay: true) }
                if n > 0 { cleaned() }
                finish(n == 1 ? "Deleted 1 entry" : n > 1 ? "Deleted \(n) entries" : found.sharedName ? "Kept, because another contact has this name" : "No calls found")
            } catch { finish(nil); alert = error.localizedDescription }
        }
    }
    func once(for p: Person) -> Once? { once.first { $0.person.isSame(as: p) } }
    var deletingOnce: Bool { once.contains { $0.result == nil } }

    /// Who called lately. People the row can't identify are left out.
    func recentCallers() async -> [Caller] {
        let rows = demo != nil ? Self.demoRows : (try? await engine.request { try $0.newest() }) ?? []
        return index.callers(in: rows).filter { $0.person != nil }
    }

    // MARK: Shared names

    /// Names that keep calls in the list because Phone doesn’t say which contact it was. Gone as soon as Contacts settles it.
    var sharedNames: [String] {
        guard contacts.calls != .none else { return [] }
        return foundShared.filter { !hiddenShared.contains($0) && index.owners(ofName: $0).count > 1 }
    }
    func hideSharedNames() { hiddenShared.formUnion(sharedNames); store("hiddenShared", hiddenShared.sorted()) }
    func openContacts() {
        guard demo == nil, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.AddressBook") else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }

    // MARK: Everyone

    enum Group: String, Identifiable { case contacts, unsaved; var id: Self { self } }
    struct Proposal: Identifiable { let group: Group, calls: CallFilter; var id: String { group.rawValue + calls.rawValue } }

    func setting(_ g: Group) -> GroupSetting { g == .contacts ? contacts : unsaved }
    /// Keeping more takes effect at once. Deleting more asks what to do with the calls already in the list.
    func choose(_ calls: CallFilter, for g: Group) {
        guard calls != setting(g).calls else { return }
        if calls.deletesMore(than: setting(g).calls) { proposal = Proposal(group: g, calls: calls) }
        else { save(GroupSetting(calls: calls, since: calls == .none ? nil : setting(g).since), for: g) }
    }
    /// Phone shows only the day of older calls, so "new" starts with tomorrow's.
    func accept(_ p: Proposal, includingOld: Bool) {
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: .now))
        save(GroupSetting(calls: p.calls, since: includingOld ? nil : tomorrow ?? .now.addingTimeInterval(86400)), for: p.group)
        proposal = nil
        if !onboarded { finishSetup() }
        if includingOld { cleanNowFromMenu() }   // they asked for it now, so it doesn’t wait for the next check
    }
    func finishSetup() { onboarded = true; autoEnabled = true }
    private func save(_ s: GroupSetting, for g: Group) {
        if g == .contacts { contacts = s } else { unsaved = s }
        save(g.rawValue, s)
        updateState()
        if s.calls != .none { Task { await scan() } }
    }
    /// How many calls in the list the setting would delete now. Changes nothing.
    func preview(_ p: Proposal) async throws -> Preview {
        if demo != nil { try? await Task.sleep(for: .milliseconds(300)); return Preview(calls: 86, people: 31) }
        guard accessibility else { throw EngineError.noAccess }
        guard contactsAllowed, contactsLoaded else { return Preview(calls: 0, people: 0) }
        let s = GroupSetting(calls: p.calls)
        let all = book(contacts: p.group == .contacts ? s : GroupSetting(), unsaved: p.group == .unsaved ? s : GroupSetting())
        // People with their own setting aren't part of this count.
        return try await engine.request { try $0.preview(all) }
    }

    /// Contacts whose own setting is the one everyone has now.
    var sameAsEveryone: [Person] { contacts.calls == .none ? [] : custom.filter { $0.contactID != nil && $0.calls == contacts.calls } }
    func followEveryone() { let ids = Set(sameAsEveryone.map(\.id)); custom.removeAll { ids.contains($0.id) }; saveCustom(); keepSeparate() }
    func keepSeparate() { cameFromOldList = false; store("cameFromOldList", false) }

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
            contactsLoaded = !entries.isEmpty
            contactsRead = true
            linkNumbers()
        }
    }
    /// Gives entries saved by name alone their phone numbers, if exactly one contact has that name.
    private func linkNumbers() {
        var changed = false
        for i in custom.indices where custom[i].numbers.isEmpty {
            let owners = index.owners(ofName: custom[i].name)
            if owners.count == 1, let e = index.entry(owners.first!), !e.numbers.isEmpty {
                custom[i].numbers = e.numbers; custom[i].contactID = e.id; changed = true
            }
        }
        if changed { saveCustom() }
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
        "+1 303 555 0142, yesterday", "Missed call, +1 202 555 0171, yesterday", "Priya Nair, mobile, yesterday", "+44 20 7946 0052, yesterday"]
    private func loadDemo(_ d: String) {
        index = ContactIndex([
            ContactEntry(id: "1", name: "Alex Morgan", aliases: [], numbers: ["+1 202 555 0114"]),
            ContactEntry(id: "2", name: "Jamie Chen", aliases: [], numbers: ["+1 202 555 0127", "+1 202 555 0128"]),
            ContactEntry(id: "3", name: "Priya Nair", aliases: [], numbers: ["+44 20 7946 0018"]),
            ContactEntry(id: "4", name: "Robin Clarke", aliases: [], numbers: ["+44 20 7946 0036"]),
            ContactEntry(id: "5", name: "Sam Rivera", aliases: [], numbers: ["+1 303 555 0165"])]
            + (d == "shared" ? [ContactEntry(id: "6", name: "Taylor Reed", aliases: [], numbers: ["+1 303 555 0171"]), ContactEntry(id: "7", name: "Taylor Reed", aliases: [], numbers: ["+1 303 555 0172"])] : []))
        if d == "shared" { foundShared = ["Taylor Reed"] }
        contactsStatus = d == "nocontacts" || d == "welcome" ? .denied : .authorized
        accessibility = !["access", "welcome", "step-access"].contains(d)
        onboarded = !(d == "welcome" || d.hasPrefix("step"))
        requiresUnlock = d == "locked"
        if d != "choices" && d != "new" { decided = Set(Choice.allCases.map(\.rawValue)) }
        discreet = d == "discreet"
        if d == "count" { proposal = Proposal(group: .contacts, calls: .exceptMissed) }
        if ["main", "nocontacts", "locked", "discreet", "settings", "choices", "add", "once", "moved", "confirm", "shared"].contains(d) {
            contacts.calls = .exceptMissed
            let e = index.entries
            func person(_ i: Int, _ calls: CallFilter) -> Person { Person(name: e[i].name, numbers: e[i].numbers, contactID: e[i].id, calls: calls) }
            custom = d == "moved" ? [person(0, .exceptMissed), person(2, .exceptMissed), person(4, .exceptMissed), person(3, .none)]
                : [person(3, .none), person(1, .exceptMissedDay), Person(name: "+1 303 555 0199", numbers: ["+1 303 555 0199"], calls: .all)]
            cameFromOldList = d == "moved"
            autoEnabled = true; state = .watching; lastCleaned = .now.addingTimeInterval(-120); listChanged = lastCleaned
        }
    }
}
