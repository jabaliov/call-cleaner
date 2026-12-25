import SwiftUI

struct RootView: View {
    @Environment(Model.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var model = model
        Group {
            if !model.onboarded { OnboardingView() }
            else if model.lock.locked { LockedView() }
            else if !model.accessibility { AccessLostView() }
            else { PeopleView() }
        }
        .frame(minWidth: 480, idealWidth: 540, minHeight: 520, idealHeight: 710)
        .transformEnvironment(\.controlActiveState) { if model.demo != nil { $0 = .key } }   // sample screens always look active
        .onAppear { model.openWindow = { openWindow(id: "main") } }
        .alert("Couldn’t Finish", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
            Button("OK") {}
        } message: { Text(model.alert ?? "") }
        .sheet(item: $model.proposal) { FirstCleanupView(proposal: $0) }
    }
}

// MARK: - Main window

struct PeopleView: View {
    @Environment(Model.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @State private var adding = ["add", "once"].contains(Model.shared.demo)
    @State private var change = Model.shared.demo == "confirm" ? Model.shared.custom.last.map { CustomChange(person: $0, calls: .all) } : nil

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle(isOn: $model.autoEnabled) {
                    Text("Automatic Cleanup")
                    Text("Keeps your call list the way you choose below, on your Mac and iPhone.")
                }
                if model.autoEnabled { StatusRow() }
                else if model.hasRules { Text("While this is off, calls stay in the list.").foregroundStyle(.secondary) }
            }
            UpdateSection()
            if !model.contactsAllowed {
                Section {
                    LabeledContent {
                        Button(model.contactsStatus == .notDetermined ? "Allow Access" : "Open System Settings") { model.requestContacts() }
                    } label: {
                        Label("Contacts Access Is Off", systemImage: "person.crop.circle.badge.exclamationmark")
                        Text("The settings for everyone are paused until Call Cleaner can tell who is in your contacts.")
                    }
                }
            }
            Section("Everyone") {
                everyone("People in Contacts", .contacts)
                everyone("Numbers Not in Contacts", .unsaved)
                if model.contacts.calls != .none || model.unsaved.calls != .none {
                    Picker(selection: $model.delay) { DelayOptions() } label: {
                        Text("When to Delete")
                        if model.delay != .none { Text("Calls stay in the list at least this long.") }
                    }
                }
            }
            if !model.sharedNames.isEmpty { SharedNamesSection() }
            if model.cameFromOldList, !model.sameAsEveryone.isEmpty { SameSettingSection() }
            Section {
                ForEach(model.custom) { p in PersonRow(person: p) { change = $0 } }
                if model.custom.isEmpty {
                    Text("Nobody yet. Add someone to give them their own setting.").foregroundStyle(.secondary)
                }
            } header: {
                HStack {
                    Text("Custom")
                    Spacer()
                    Button("Add", systemImage: "plus") { adding = true }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                        .help("Give someone their own setting")
                        .keyboardShortcut("n")
                }
            } footer: {
                if !model.custom.isEmpty { Text("These settings replace the ones for everyone.") }
            }
            ChoicesSection()
        }
        .formStyle(.grouped)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                HStack {
                    Button("Settings…", systemImage: "gearshape") { model.settingsTab = "general"; openSettings() }
                    Spacer()
                    HelpLink { openWindow(id: "help") }
                }
                .padding(.horizontal, 20).padding(.vertical, 10)
            }
            .background(.bar)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Toggle("Hide Names", systemImage: model.discreet ? "eye.slash" : "eye", isOn: $model.discreet)
                    .help(model.discreet ? "Show names and numbers" : "Hide names and numbers")
            }
        }
        .sheet(isPresented: $adding) { AddPersonView() }
        .confirms($change)
    }
    private func everyone(_ title: LocalizedStringKey, _ g: Model.Group) -> some View {
        let s = model.setting(g)
        return Picker(selection: Binding(get: { s.calls }, set: { model.choose($0, for: g) })) { CallFilterOptions(current: s.calls) } label: {
            Text(title)
            Text(s.calls.explanation)
            if let since = s.since { Text("Calls before \(since.formatted(date: .abbreviated, time: .omitted)) stay.") }
        }
    }
}

extension CallFilter {
    var title: LocalizedStringKey {
        switch self {
        case .none: "Keep All Calls"
        case .exceptMissed: "Keep Missed Calls"
        case .exceptMissedDay: "Keep Missed Calls for a Day"
        case .missed: "Delete Missed Calls Only"
        case .all: "Delete All Calls"
        }
    }
    var explanation: LocalizedStringKey {
        switch self {
        case .none: "Nothing is deleted."
        case .exceptMissed: "Missed calls stay until you talk."
        case .exceptMissedDay: "Missed calls stay until you talk, or for a day."
        case .missed: "Only missed calls are deleted."
        case .all: "Missed calls are deleted too."
        }
    }
    static let offered: [CallFilter] = [.none, .exceptMissed, .exceptMissedDay, .all]
}

/// Says why some calls stay, and how to settle it.
struct SharedNamesSection: View {
    @Environment(Model.self) private var model
    var body: some View {
        let all = model.sharedNames, shown = all.prefix(3).map { "“\(directionless(model.discreet ? veiled($0) : $0))”" }
        let names = (shown + (all.count > 3 ? ["\(all.count - 3) more"] : [])).formatted(.list(type: .and))
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Label { Text("Some Contacts Share a Name") } icon: { Image(systemName: "person.2.fill").foregroundStyle(.orange) }
                Text("Calls with \(names) stay, because Phone doesn’t show which contact it was. If the cards are for the same person, combine them in Contacts. If not, change one of the names.")
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Don’t Show Again") { withAnimation { model.hideSharedNames() } }
                    Button("Open Contacts") { model.openContacts() }
                }
            }
        }
    }
}

/// Offered once to people who come from a version where everyone had to be added.
struct SameSettingSection: View {
    @Environment(Model.self) private var model
    var body: some View {
        let n = model.sameAsEveryone.count
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(n == 1 ? "1 person in Custom has the same setting as everyone" : "\(n) people in Custom have the same setting as everyone")
                Text("You can take them off the Custom list. From then on, the settings for everyone decide what stays and when it’s deleted.")
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Keep Separate") { withAnimation { model.keepSeparate() } }
                    Button("Take Off the List") { withAnimation { model.followEveryone() } }
                }
            }
        }
    }
}

/// Asks what to do with calls that are already there before a setting for everyone first deletes anything.
struct FirstCleanupView: View {
    @Environment(Model.self) private var model
    let proposal: Model.Proposal
    @State private var count: Preview?
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "clock.arrow.circlepath").font(.system(size: 36)).foregroundStyle(.tint).accessibilityHidden(true)
            Text("Clean calls already in your list?").font(.title2.bold()).multilineTextAlignment(.center)
            Group {
                if let c = count {
                    if c.calls == 0 { Text("No calls to delete were found yet.") }
                    else {
                        Text("\(c.calls == 1 ? "1 call" : "\(c.calls) calls") with \(c.people == 1 ? "1 person" : "\(c.people) people") can be deleted now. They’re removed from all your devices, and you can’t undo this.")
                        if proposal.calls.keepsAttempts {
                            Text("The final number may be higher, because calls you made are checked one by one first.").foregroundStyle(.secondary)
                        }
                    }
                } else if let problem { Text("Your calls couldn’t be counted. \(problem)") }
                else { ProgressView("Counting your calls…").controlSize(.small) }
                if count != nil || problem != nil { Text("With Only New Calls, cleanup starts with tomorrow’s calls.").foregroundStyle(.secondary) }
            }
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Cancel", role: .cancel) { model.proposal = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                if let c = count, c.calls > 0 {
                    Button(c.calls == 1 ? "Delete 1 Call" : "Delete \(c.calls) Calls", role: .destructive) { model.accept(proposal, includingOld: true) }
                }
                Button("Only New Calls") { model.accept(proposal, includingOld: false) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(count == nil && problem == nil)
            }
            .controlSize(.large).padding(.top, 8)
        }
        .padding(24).frame(width: 440)
        .task { do { count = try await model.preview(proposal) } catch { problem = error.localizedDescription } }
    }
}

/// Something that deletes one person’s calls, waiting for a yes.
struct CustomChange: Identifiable { let person: Person, calls: CallFilter; var once = false; var id: UUID { person.id } }

private struct ConfirmChange: ViewModifier {
    @Environment(Model.self) private var model
    @Binding var change: CustomChange?
    private var title: String {
        guard let c = change else { return "" }
        let what = c.calls == .missed ? "missed calls" : c.calls.keepsAttempts ? "answered calls" : "all calls"
        let name = model.displayName(c.person)
        return "Delete \(what) with “\(directionless(model.discreet ? veiled(name) : name))”?"
    }
    func body(content: Content) -> some View {
        content.confirmationDialog(title, isPresented: Binding(get: { change != nil }, set: { if !$0 { change = nil } }), presenting: change) { c in
            Button("Delete Calls", role: .destructive) { if c.once { model.deleteOnce(c.person) } else { model.set(c.person, calls: c.calls, cleaning: true) } }
            Button("Cancel", role: .cancel) {}
        } message: { c in
            Text((c.calls.keepsAttempts ? "This deletes the last call where you talked and everything before it. " : "")
                 + "Calls already in the list are removed from all your devices. You can’t undo this."
                 + (c.once ? " Nothing is added to Custom, and new calls follow your usual settings." : model.autoEnabled ? " New calls are deleted automatically." : ""))
        }
    }
}
extension View {
    func confirms(_ change: Binding<CustomChange?>) -> some View { modifier(ConfirmChange(change: change)) }
}

/// Explains each optional feature in place, with the choice right beside it. A row leaves once the person decides.
struct ChoicesSection: View {
    @Environment(Model.self) private var model
    var body: some View {
        if !model.openChoices.isEmpty {
            Section {
                ForEach(model.openChoices, id: \.self) { c in
                    switch c {
                    case .login:
                        row("power", "Open When You Log In", "Calls are cleaned even after a restart, without you having to open the app.",
                            yes: "Turn On", { model.setOpensAtLogin(true) }, no: "Not Now") { model.decide(.login) }
                    case .menuBar:
                        row(model.menuBarSymbol, "Keep the Menu Bar Icon", "See at a glance that cleanup is working, pause it, or clean now. Without the icon, it still works in the background.",
                            yes: "Keep", { model.setShowsMenuBarIcon(true) }, no: "Hide") { model.setShowsMenuBarIcon(false) }
                    case .lock:
                        row("touchid", "Lock with Touch ID", "Only you can see who’s on your list. Cleanup keeps working while it’s locked.",
                            yes: "Turn On", { model.setRequiresUnlock(true) }, no: "Not Now") { model.decide(.lock) }
                    }
                }
            } header: {
                Text("Choose What Suits You")
            } footer: {
                Text("You can change these at any time in Settings.")
            }
        }
    }
    private func row(_ symbol: String, _ title: LocalizedStringKey, _ why: LocalizedStringKey,
                     yes: LocalizedStringKey, _ accept: @escaping () -> Void, no: LocalizedStringKey, _ decline: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.tint).frame(width: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(why).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            Button(no) { withAnimation { decline() } }.accessibilityHint(Text(title))
            Button(yes) { withAnimation { accept() } }.accessibilityHint(Text(title))
        }
    }
}

struct StatusRow: View {
    @Environment(Model.self) private var model
    @State private var info = false
    var body: some View {
        if model.cleaningAll {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Cleaning your call list… This can take a few minutes.") }
        } else { status }
    }
    @ViewBuilder private var status: some View {
        switch model.state {
        case .off: EmptyView()
        case .nobody: Label("Every call is kept. Choose a setting below.", systemImage: "info.circle").foregroundStyle(.secondary)
        case .needsAccess: Label("Accessibility access is off.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .watching:
            HStack {
                Label { Text("Watching for new calls") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                Spacer()
                if let r = model.lastResult { Text(r).foregroundStyle(.secondary) }
                else if let d = model.lastCleaned { Text("Last cleaned \(d.formatted(.relative(presentation: .named)))").foregroundStyle(.secondary) }
                Button("About Timing", systemImage: "info.circle") { info = true }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .popover(isPresented: $info, arrowEdge: .bottom) { TimingInfo() }
            }
        case .paused:
            Label("Paused until the scheduled hours.", systemImage: "moon.zzz").foregroundStyle(.secondary)
        case .waiting(let why):
            Label { Text(why) } icon: { Image(systemName: "clock.badge.exclamationmark").foregroundStyle(.orange) }
        }
    }
}

/// Says plainly what decides how fast a call disappears.
struct TimingInfo: View {
    @Environment(Model.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("When Calls Disappear").font(.headline)
            Text("**When to Delete** sets how long calls stay for everyone. People in Custom have their own time.")
            Text("**Calls made on your iPhone** can be deleted once iCloud brings them to this Mac. That can take an hour or so.")
            Text("**Calls in other apps**, such as WhatsApp, don’t reach this Mac, so Call Cleaner can’t delete them.")
            if let d = model.listChanged { Divider(); LabeledContent("Call list last changed", value: d.formatted(.relative(presentation: .named))).foregroundStyle(.secondary) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 300).padding(16)
    }
}

struct UpdateSection: View {
    @Environment(Model.self) private var model
    var body: some View {
        switch model.updater.state {
        case .available(let v):
            Section {
                LabeledContent {
                    Button("Install and Relaunch") { Task { await model.updater.install() } }
                } label: {
                    Label("Version \(v) Is Available", systemImage: "arrow.down.circle")
                    Link("See what’s new", destination: Updater.page).font(.subheadline)
                }
            }
        case .installing: Section { LabeledContent("Installing update…") { ProgressView().controlSize(.small) } }
        default: EmptyView()
        }
    }
}

struct LockedView: View {
    @Environment(Model.self) private var model
    var body: some View {
        SetupPage(symbol: "lock.fill", title: "Call Cleaner Is Locked", message: "Automatic Cleanup keeps working while it’s locked.") {
            EmptyView()
        } buttons: {
            Spacer()
            Button("Unlock") { Task { await model.lock.unlock() } }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            Spacer()
        }
        .task { if model.demo == nil { await model.lock.unlock() } }
    }
}

struct CallFilterOptions: View {
    let current: CallFilter?
    var body: some View {
        ForEach(CallFilter.offered, id: \.self) { Text($0.title).tag($0) }
        // No longer offered, but still respected for people who chose it earlier.
        if current == .missed { Text(CallFilter.missed.title).tag(CallFilter.missed) }
    }
}
struct DelayOptions: View {
    var body: some View {
        Text("Right Away").tag(Delay.none)
        Text("After 1 Hour").tag(Delay.hour)
        Text("After 1 Day").tag(Delay.day)
    }
}

struct PersonRow: View {
    @Environment(Model.self) private var model
    let person: Person
    let confirm: (CustomChange) -> Void

    private var subtitle: String {
        if model.discreet { return "Name hidden" }
        guard let first = person.numbers.first else { return "No phone number linked" }
        if model.displayName(person) == first { return "Not in Contacts" }
        return person.numbers.count > 1 ? "\(isolated(first)) and \(person.numbers.count - 1) more" : isolated(first)
    }
    private func choose(_ calls: CallFilter) {
        if calls.deletesMore(than: person.calls) { confirm(CustomChange(person: person, calls: calls)) } else { model.set(person, calls: calls) }
    }
    @ViewBuilder private var options: some View {
        Picker("Calls", selection: Binding(get: { person.calls }, set: { choose($0) })) { CallFilterOptions(current: person.calls) }.pickerStyle(.inline)
        if person.calls != .none {
            Picker("When to Delete", selection: Binding(get: { person.delay }, set: { model.set(person.id, delay: $0) })) { DelayOptions() }.pickerStyle(.inline)
            Divider()
            Button("Delete Calls Now…") { confirm(CustomChange(person: person, calls: person.calls)) }
        }
        Divider()
        Button("Remove from Custom") { model.remove(person.id) }
    }
    var body: some View {
        let real = model.displayName(person)
        let name = model.discreet ? veiled(real) : real
        HStack(spacing: 12) {
            Avatar(name: name)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(1)
                Text(model.results[person.id] ?? subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                if person.calls != .none, person.delay != .none { Text(person.delay == .hour ? "After 1 hour" : "After 1 day").font(.subheadline).foregroundStyle(.secondary) }
                if model.sharesName(person) {
                    Label("Someone else in Contacts has the same name, so these calls are skipped.", systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline).foregroundStyle(.orange)
                }
            }
            Spacer()
            if model.working.contains(person.id) { ProgressView().controlSize(.small).accessibilityLabel("Deleting calls") }
            Menu { options } label: { Text(person.calls.title) }
                .menuStyle(.borderlessButton).fixedSize()
                .accessibilityLabel("Setting for \(name)").accessibilityValue(Text(person.calls.title))
        }
        .contextMenu { options }
    }
}

/// Keeps a name of either direction, such as “Dr. Sara” in Arabic, from rearranging the sentence around it.
func directionless(_ s: String) -> String { "\u{2068}\(s)\u{2069}" }

/// Keeps a phone number reading left to right beside right-to-left names.
func isolated(_ s: String) -> String { "\u{2066}\(s)\u{2069}" }

struct Avatar: View {
    let name: String
    var body: some View {
        ZStack {
            Circle().fill(.quaternary)
            if let c = name.first(where: \.isLetter), !PhoneNumber.looksLikeNumber(name) { Text(String(c).uppercased()).font(.headline).foregroundStyle(.secondary) }
            else { Image(systemName: "phone.fill").foregroundStyle(.secondary) }
        }
        .frame(width: 32, height: 32)
        .accessibilityHidden(true)
    }
}

// MARK: - Add

struct AddPersonView: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var recent: [Caller] = []
    @State private var change = Model.shared.demo == "once" ? Model.shared.index.entries.first.map { CustomChange(person: Person(name: $0.name, numbers: $0.numbers, contactID: $0.id), calls: .all, once: true) } : nil
    @FocusState private var searching: Bool

    private var typedNumber: String? {
        let q = query.trimmingCharacters(in: .whitespaces)
        return PhoneNumber.looksLikeNumber(q) ? q : nil
    }
    private var contacts: [ContactEntry] {
        let q = query.trimmingCharacters(in: .whitespaces), d = PhoneNumber.digits(q)
        return model.index.entries.filter { e in
            guard !e.numbers.isEmpty else { return false }
            return q.isEmpty || e.name.localizedStandardContains(q) || (typedNumber != nil && e.numbers.contains { PhoneNumber.digits($0).contains(d) })
        }
    }
    var body: some View {
        NavigationStack {
            List {
                if let n = typedNumber, model.index.owners(ofNumber: n).isEmpty {
                    Section { row(Person(name: Match.clean(n), numbers: [Match.clean(n)]), subtitle: "Not in Contacts") }
                }
                if query.isEmpty, !recent.isEmpty {
                    Section("Recent Callers") {
                        ForEach(recent) { c in if let p = c.person { row(p, subtitle: c.calls == 1 ? "1 call" : "\(c.calls) calls") } }
                    }
                }
                Section("Contacts") {
                    ForEach(contacts) { e in
                        row(Person(name: e.name, numbers: e.numbers, contactID: e.id), subtitle: e.numbers.map(isolated).joined(separator: ", "))
                    }
                    if contacts.isEmpty {
                        Text(!model.contactsAllowed ? "Allow Contacts access to choose from your contacts, or type a phone number."
                             : query.isEmpty ? "No contacts with phone numbers." : "No matching contacts. Type a full phone number to add it.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .safeAreaInset(edge: .top) {
                TextField("Search", text: $query, prompt: Text("Name or phone number"))
                    .textFieldStyle(.roundedBorder).controlSize(.large).focused($searching)
                    .padding(.horizontal, 16).padding(.vertical, 8)
            }
            .navigationTitle("Add to Custom")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .frame(width: 440, height: 480)
        .onAppear { searching = true }
        .task { recent = await model.recentCallers() }
        .confirms($change)
    }
    private func row(_ p: Person, subtitle: String) -> some View {
        let name = PhoneNumber.looksLikeNumber(p.name) ? isolated(p.name) : p.name, once = model.once(for: p)
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(1)
                Text(once?.result ?? subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let once, once.result == nil { ProgressView().controlSize(.small).accessibilityLabel("Deleting calls") }
            else if let saved = model.custom(for: p) { Label(saved.calls.title, systemImage: "checkmark").foregroundStyle(.secondary) }
            else {
                Menu("Add") {
                    ForEach(CallFilter.offered, id: \.self) { c in
                        Button(c.title) { if c == .none { model.set(p, calls: c) } else { change = CustomChange(person: p, calls: c) } }
                    }
                    Divider()
                    Button("Delete Calls Once…") { change = CustomChange(person: p, calls: .all, once: true) }.disabled(model.deletingOnce)
                }
                .fixedSize().accessibilityLabel("Add \(name)")
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Permissions

struct Steps: View {
    let steps: [LocalizedStringKey]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(steps.indices, id: \.self) { i in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "\(i + 1).circle.fill").font(.title2).symbolRenderingMode(.palette).foregroundStyle(.white, .tint).accessibilityHidden(true)
                    Text(steps[i]).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AccessibilitySteps: View {
    @State private var help = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Promise(text: "Used only with the Phone app, and only to find and delete calls. It never makes a call. You can turn it off at any time.")
            Steps(steps: ["Click **Open System Settings**. If macOS shows a message about Call Cleaner, you can close it.",
                          "In the **Accessibility** list, turn on **Call Cleaner**.",
                          "Enter your Mac password or use Touch ID if asked, then come back here."])
            DisclosureGroup("Already on, but not working?", isExpanded: $help) {
                Text("Select Call Cleaner in the list and click the remove button (−). Then click the add button (+) and choose Call Cleaner from your Applications folder.")
                    .foregroundStyle(.secondary).padding(.top, 4).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// What a permission is and isn’t used for, shown before asking for it.
struct Promise: View {
    let text: LocalizedStringKey
    var body: some View {
        Label { Text(text).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "checkmark.shield.fill").foregroundStyle(.green) }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
    }
}

/// One layout for every setup page: symbol, title, explanation, content, buttons at the bottom.
struct SetupPage<Content: View, Buttons: View>: View {
    let symbol: String?, title: LocalizedStringKey, message: LocalizedStringKey
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons
    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 16) {
                    if let symbol {
                        Image(systemName: symbol).font(.system(size: 52)).symbolRenderingMode(.hierarchical).foregroundStyle(.tint).frame(height: 72).accessibilityHidden(true)
                    } else {
                        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).accessibilityHidden(true)
                    }
                    Text(title).font(.largeTitle.bold()).multilineTextAlignment(.center)
                    Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    content.padding(.top, 12)
                }
                .frame(maxWidth: 400).padding(.horizontal, 32).padding(.vertical, 28).frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            HStack { buttons }.controlSize(.large).padding(20)
        }
    }
}

struct AccessLostView: View {
    @Environment(Model.self) private var model
    var body: some View {
        SetupPage(symbol: "accessibility", title: "Turn On Accessibility",
                  message: "Call Cleaner can’t delete calls because its Accessibility access is off. This page closes by itself once it’s on.") {
            AccessibilitySteps()
        } buttons: {
            Spacer()
            Button("Open System Settings") { model.requestAccessibility() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        }
    }
}

struct OnboardingView: View {
    @Environment(Model.self) private var model
    @State private var step: Int
    @State private var choice: CallFilter?   // nothing is preselected, because this decides what gets deleted

    init() {
        let d = Model.shared.demo ?? ""
        _step = State(initialValue: d == "step-access" ? 1 : d == "step-contacts" ? 2 : d == "step-choice" ? 3 : 0)
    }
    var body: some View {
        switch step {
        case 0:
            SetupPage(symbol: nil, title: "Welcome to Call Cleaner", message: "Know who to call next. Call Cleaner keeps the call list on your Mac and iPhone clean.") {
                VStack(alignment: .leading, spacing: 16) {
                    feature("phone.arrow.down.left", "See who’s waiting", "Missed calls can stay until you talk.")
                    feature("sparkles", "The rest clears itself", "Calls you’re done with are deleted for you.")
                    feature("slider.horizontal.3", "One setting for everyone", "Give anyone their own setting when you need to.")
                    feature("lock", "Private", "Names, numbers, and calls never leave your Mac.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } buttons: { Spacer(); next("Continue") }
        case 1:
            SetupPage(symbol: "accessibility", title: "Let Call Cleaner Delete for You", message: "Phone can’t delete calls automatically, so Call Cleaner does it for you in the background. macOS asks you to allow this once.") {
                if model.accessibility { granted("Accessibility access is on") } else { AccessibilitySteps() }
            } buttons: {
                back(); Spacer()
                if model.accessibility { next("Continue") }
                else { Button("Open System Settings") { model.requestAccessibility() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
            }
        case 2:
            SetupPage(symbol: "person.crop.circle", title: "Allow Contacts", message: "Phone shows a name, not a number, for people you’ve saved. With Contacts, Call Cleaner knows exactly whose call it is.") {
                Promise(text: "Contacts stay on this Mac. Without access, only numbers you add yourself can be cleaned.")
                if model.contactsAllowed { granted("Contacts access is on") }
                else if model.contactsStatus == .notDetermined { Steps(steps: ["Click **Allow Access**.", "When macOS asks, click **Allow**."]) }
                else { Steps(steps: ["Click **Open System Settings**.", "In the **Contacts** list, turn on **Call Cleaner**, then come back here."]) }
            } buttons: {
                back(); Spacer()
                if model.contactsAllowed { next("Continue") }
                else {
                    Button("Not Now") { step += 1 }
                    Button(model.contactsStatus == .notDetermined ? "Allow Access" : "Open System Settings") { model.requestContacts() }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            }
        default:
            SetupPage(symbol: "phone.badge.checkmark", title: "What Should Stay?", message: "Choose what stays in your call list. It applies to everyone in your contacts, and you can change it for anyone later.") {
                VStack(spacing: 8) { ForEach(CallFilter.setup, id: \.self) { option($0) } }
            } buttons: {
                back(); Spacer()
                Button("Continue") {
                    guard let choice else { return }
                    if choice == .none { model.finishSetup() } else { model.choose(choice, for: .contacts) }
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(choice == nil)
            }
        }
    }
    private func option(_ c: CallFilter) -> some View {
        let on = choice == c
        return Button { choice = c } label: {
            HStack(spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.title).font(.headline)
                    Text(c.setupText).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(12).contentShape(.rect)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.tint, lineWidth: on ? 2 : 0) }
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func next(_ t: LocalizedStringKey) -> some View { Button(t) { step += 1 }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
    private func back() -> some View { Button("Back") { step -= 1 } }
    private func granted(_ t: LocalizedStringKey) -> some View {
        Label { Text(t) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }.font(.headline).padding(.top, 8)
    }
    private func feature(_ symbol: String, _ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.tint).frame(width: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) { Text(title).font(.headline); Text(text).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
    }
}

extension CallFilter {
    static let setup: [CallFilter] = [.exceptMissed, .exceptMissedDay, .none, .all]
    var setupText: LocalizedStringKey {
        switch self {
        case .exceptMissed: "See who you still need to talk to. Their calls are cleared a day after you talk."
        case .exceptMissedDay: "The same, but old missed calls are cleared too."
        case .none: "Nothing is deleted, except for people you choose."
        case .all, .missed: "Missed calls are deleted too."
        }
    }
}

// MARK: - Settings

struct BackgroundOptions: View {
    @Environment(Model.self) private var model
    var body: some View {
        @Bindable var model = model
        Toggle(isOn: Binding(get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) })) {
            Text("Open at login")
            Text("Keeps cleaning calls after you restart your Mac.")
        }
        if model.loginStatus == .requiresApproval {
            LabeledContent("Allow Call Cleaner in Login Items to finish.") { Button("Open System Settings") { model.openSettings(.loginItems) } }
        }
        Toggle(isOn: $model.runInBackground) {
            Text("Keep running when the window is closed")
            Text(model.runInBackground ? "Calls are cleaned without a window on your screen." : "Automatic Cleanup stops when you close the window.")
        }
        Toggle(isOn: Binding(get: { model.showMenuBarIcon }, set: { model.setShowsMenuBarIcon($0) })) {
            Text("Show in menu bar")
            if model.showMenuBarIcon { Text("Shows whether cleanup is working, with quick controls.") }
            else { Text("To see the window again, open Call Cleaner from Applications.") }
        }
    }
}

struct SettingsView: View {
    @Environment(Model.self) private var model
    var body: some View {
        @Bindable var model = model
        if model.lock.locked { LockedView().frame(width: 480, height: 440) }
        else {
            TabView(selection: $model.settingsTab) {
                Tab("General", systemImage: "gearshape", value: "general") { GeneralSettings() }
                Tab("Schedule", systemImage: "clock", value: "schedule") { ScheduleSettings() }
                Tab("Privacy", systemImage: "hand.raised", value: "privacy") { PrivacySettings() }
                Tab("Permissions", systemImage: "checkmark.shield", value: "permissions") { PermissionSettings() }
            }
            .frame(width: 480, height: 440)
        }
    }
}

struct GeneralSettings: View {
    @Environment(Model.self) private var model
    var body: some View {
        @Bindable var model = model
        Form {
            Section { BackgroundOptions() }
            Section {
                Toggle(isOn: $model.checksForUpdates) {
                    Text("Check for updates automatically")
                    Text("Asks GitHub once a day. Nothing about you or your calls is sent.")
                }
                LabeledContent {
                    switch model.updater.state {
                    case .checking, .installing: ProgressView().controlSize(.small)
                    case .available: Button("Install and Relaunch") { Task { await model.updater.install() } }
                    default: Button("Check Now") { Task { await model.updater.check() } }
                    }
                } label: {
                    Text("Version \(Updater.current)")
                    switch model.updater.state {
                    case .upToDate: Text("You have the latest version.")
                    case .available(let v): Text("Version \(v) is available.")
                    case .failed(let why): Text(why); Link("Open GitHub", destination: Updater.page)
                    default: EmptyView()
                    }
                }
            }
        }.formStyle(.grouped)
    }
}

struct ScheduleSettings: View {
    @Environment(Model.self) private var model
    var body: some View {
        @Bindable var model = model
        Form {
            Toggle(isOn: $model.schedule.enabled) {
                Text("Clean only during certain hours")
                Text("Outside these hours, calls wait in the list. Delete Calls and Clean Now always work.")
            }
            if model.schedule.enabled {
                DatePicker("From", selection: time($model.schedule.from), displayedComponents: .hourAndMinute)
                DatePicker("To", selection: time($model.schedule.to), displayedComponents: .hourAndMinute)
            }
        }.formStyle(.grouped)
    }
    private func time(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(get: { Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: .now) ?? .now },
                set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); minutes.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0) })
    }
}

struct PrivacySettings: View {
    @Environment(Model.self) private var model
    var body: some View {
        @Bindable var model = model
        Form {
            Toggle(isOn: Binding(get: { model.requiresUnlock }, set: { model.setRequiresUnlock($0) })) {
                Text("Require Touch ID or password")
                Text("Locks the window when you close it or lock your Mac. Cleanup keeps working.")
            }
            Toggle(isOn: $model.discreet) {
                Text("Discreet mode")
                Text("Hides names and numbers in the list, and uses a plain menu bar icon.")
            }
        }.formStyle(.grouped)
    }
}

struct PermissionSettings: View {
    @Environment(Model.self) private var model
    @State private var check: Result<PhoneCheck, EngineError>?
    @State private var checking = false
    var body: some View {
        Form {
            Section {
                permission("Accessibility", "Required to delete calls in Phone.", model.accessibility) { model.requestAccessibility() }
                permission("Contacts", "Matches names with phone numbers.", model.contactsAllowed) { model.requestContacts() }
            }
            Section {
                LabeledContent {
                    if checking { ProgressView().controlSize(.small) }
                    else { Button("Check") { checking = true; Task { check = await model.checkPhone(); checking = false } } }
                } label: {
                    Text("Phone app")
                    switch check {
                    case nil: Text("Checks that Call Cleaner works with your version of Phone. Nothing is deleted.")
                    case .failure(let e): Text(e.localizedDescription)
                    case .success(let c): Text(c.rows == 0 ? "The call list is empty." : c.deletable == c.rows ? "Everything works." : "Phone doesn’t offer Delete for some calls.")
                    }
                }
                if case .success(let c) = check, !c.shapes.isEmpty {
                    Button("Copy Report") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(report(c), forType: .string) }
                        .help("Copies technical details for a bug report. Names and numbers are replaced.")
                }
            }
        }.formStyle(.grouped)
    }
    private func report(_ c: PhoneCheck) -> String {
        "Call Cleaner \(Updater.current), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)\nRows: \(c.rows), deletable: \(c.deletable)\n" + c.shapes.joined(separator: "\n")
    }
    private func permission(_ name: LocalizedStringKey, _ why: LocalizedStringKey, _ on: Bool, _ fix: @escaping () -> Void) -> some View {
        LabeledContent {
            if on { Label { Text("On") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) } }
            else { Button("Turn On…", action: fix) }
        } label: { Text(name); Text(why) }
    }
}
