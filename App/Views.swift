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
        .frame(minWidth: 480, idealWidth: 540, minHeight: 520, idealHeight: 600)
        .transformEnvironment(\.controlActiveState) { if model.demo != nil { $0 = .key } }   // sample screens always look active
        .onAppear { model.openWindow = { openWindow(id: "main") } }
        .alert("Couldn’t Finish", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
            Button("OK") {}
        } message: { Text(model.alert ?? "") }
    }
}

// MARK: - People

struct PeopleView: View {
    @Environment(Model.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @State private var adding = Model.shared.demo == "add"
    @State private var reviewing = Model.shared.demo == "review"
    @State private var pending: Person?

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle(isOn: $model.autoEnabled) {
                    Text("Automatic Cleanup")
                    Text("Deletes calls with these people as soon as they reach this Mac, including recent calls already in the list.")
                }
                if model.autoEnabled { StatusRow() }
                else if !model.people.isEmpty { Text("While this is off, calls stay until you click Delete Calls.").foregroundStyle(.secondary) }
            }
            UpdateSection()
            if !model.people.isEmpty { ChoicesSection() }
            if !model.contactsAllowed {
                Section {
                    LabeledContent {
                        Button(model.contactsStatus == .notDetermined ? "Allow Access" : "Open System Settings") { model.requestContacts() }
                    } label: {
                        Label("Contacts Access Is Off", systemImage: "person.crop.circle.badge.exclamationmark")
                        Text("Call Cleaner needs it to match phone numbers with the names Phone shows.")
                    }
                }
            }
            Section {
                LabeledContent {
                    Button("Review…") { reviewing = true }
                } label: {
                    Text("Review Calls")
                    Text(model.undecided > 0 ? "^[\(model.undecided) new caller](inflect: true) to decide on. Keep them or delete their calls."
                         : "Go through your callers and choose who to keep. You only decide once for each.")
                }
            }
            Section("People") {
                if model.people.isEmpty {
                    ContentUnavailableView {
                        Label("No People", systemImage: "person.crop.circle.badge.plus")
                    } description: {
                        Text("Add the people whose calls you don’t want to keep.")
                    } actions: {
                        Button("Add Person…") { adding = true }
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    ForEach(model.people) { p in PersonRow(person: p) { pending = p } }
                }
            }
            if model.people.isEmpty { ChoicesSection() }   // adding someone comes first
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
            ToolbarItem(placement: .primaryAction) {
                Button("Add Person", systemImage: "plus") { adding = true }
                    .help("Add a person")
                    .keyboardShortcut("n")
            }
        }
        .sheet(isPresented: $adding) { AddPersonView() }
        .sheet(isPresented: $reviewing) { ReviewView() }
        .confirmationDialog("Delete \(pending.map { $0.calls == .missed ? "missed calls" : $0.calls.keepsAttempts ? "answered calls" : "all calls" } ?? "calls") with “\(pending.map { directionless(model.displayName($0)) } ?? "")”?",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { p in
            Button("Delete Calls", role: .destructive) { model.deleteCalls(p) }
            Button("Cancel", role: .cancel) {}
        } message: { p in
            Text((p.calls.keepsAttempts ? "This deletes the last call you answered and everything before it. " : "")
                 + "Calls are removed from the list on all your devices. You can’t undo this.")
        }
    }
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
        switch model.state {
        case .off: EmptyView()
        case .nobody: Label("Add someone to get started.", systemImage: "person.badge.plus").foregroundStyle(.secondary)
        case .needsAccess: Label("Accessibility access is off.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .watching:
            HStack {
                Label { Text("Watching for new calls") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                Spacer()
                if let d = model.lastCleaned { Text("Last cleaned \(d.formatted(.relative(presentation: .named)))").foregroundStyle(.secondary) }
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
            Text("**Calls that ring on this Mac** are usually deleted within seconds.")
            Text("**Calls made on your iPhone** are deleted once iCloud brings them to this Mac. That can take an hour or so.")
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
    var body: some View {
        Text("All Calls").tag(CallFilter.all)
        Text("Keep Missed Calls").tag(CallFilter.exceptMissed)
        Text("Keep Missed Calls for a Day").tag(CallFilter.exceptMissedDay)
        Text("Missed Calls Only").tag(CallFilter.missed)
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
    let delete: () -> Void

    private var subtitle: String {
        if model.discreet { return "Name hidden" }
        guard let first = person.numbers.first else { return "No phone number linked" }
        if model.displayName(person) == first { return "Not in Contacts" }
        return person.numbers.count > 1 ? "\(isolated(first)) and \(person.numbers.count - 1) more" : isolated(first)
    }
    /// Only mentions choices that differ from the defaults.
    private var choices: String? {
        var s: [String] = []
        if person.calls == .missed { s.append("Missed calls only") }
        if person.calls == .exceptMissed { s.append("Keeps missed calls") }
        if person.calls == .exceptMissedDay { s.append("Keeps missed calls for a day") }
        if person.delay != .none { s.append(person.delay == .hour ? "After 1 hour" : "After 1 day") }
        return s.isEmpty ? nil : s.joined(separator: " · ")
    }
    @ViewBuilder private var options: some View {
        Picker("Delete", selection: Binding(get: { person.calls }, set: { model.set(person.id, calls: $0) })) {
            CallFilterOptions()
        }.pickerStyle(.inline)
        Picker("When", selection: Binding(get: { person.delay }, set: { model.set(person.id, delay: $0) })) {
            DelayOptions()
        }.pickerStyle(.inline)
        Divider()
        Button("Remove from List") { model.remove(person.id) }
    }
    var body: some View {
        let real = model.displayName(person)
        let name = model.discreet ? veiled(real) : real
        HStack(spacing: 12) {
            Avatar(name: name)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(1)
                Text(model.results[person.id] ?? subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                if let choices { Text(choices).font(.subheadline).foregroundStyle(.secondary) }
                if model.sharesName(person) {
                    Label("Someone else in Contacts has the same name, so these calls are skipped.", systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline).foregroundStyle(.orange)
                }
            }
            Spacer()
            if model.working.contains(person.id) {
                ProgressView().controlSize(.small).accessibilityLabel("Deleting calls")
            } else {
                Button("Delete Calls…", action: delete)
            }
            Menu("Options", systemImage: "ellipsis.circle") { options }
                .labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Choose which calls to delete and when")
                .accessibilityLabel("Options for \(name)")
        }
        .contextMenu {
            Button("Delete Calls…", action: delete)
            Divider()
            options
        }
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
    @State private var recent: [String] = []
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
                    Section { row(title: isolated(n), subtitle: "Add this number", added: false) { model.add(number: n) } }
                }
                if query.isEmpty, !recent.isEmpty {
                    Section("Recent Unsaved Numbers") {
                        ForEach(recent, id: \.self) { n in
                            row(title: isolated(n), subtitle: nil, added: model.people.contains { $0.numbers.contains { PhoneNumber.same($0, n) } }) { model.add(number: n) }
                        }
                    }
                }
                Section("Contacts") {
                    ForEach(contacts) { e in
                        row(title: e.name, subtitle: e.numbers.map(isolated).joined(separator: ", "), added: model.isAdded(e)) { model.add(e) }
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
            .navigationTitle("Add People")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .frame(width: 420, height: 480)
        .onAppear { searching = true }
        .task { recent = await model.recentNumbers() }
    }
    private func row(title: String, subtitle: String?, added: Bool, add: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(1)
                if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
            if added { Label("Added", systemImage: "checkmark").foregroundStyle(.secondary) }
            else { Button("Add", action: add).accessibilityLabel("Add \(title)") }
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

    init() {
        let d = Model.shared.demo ?? ""
        _step = State(initialValue: d == "step-access" ? 1 : d == "step-contacts" ? 2 : 0)
    }
    var body: some View {
        switch step {
        case 0:
            SetupPage(symbol: nil, title: "Welcome to Call Cleaner", message: "Choose people whose calls you don’t want to keep. Call Cleaner removes them from the call list on your Mac and iPhone.") {
                VStack(alignment: .leading, spacing: 16) {
                    feature("person.crop.circle.badge.checkmark", "Matched by phone number", "Renaming a contact doesn’t break anything.")
                    feature("clock.arrow.circlepath", "Automatic", "Calls disappear as soon as they reach this Mac.")
                    feature("slider.horizontal.3", "Your rules", "Delete all calls or keep missed ones, right away or later.")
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
        default:
            SetupPage(symbol: "person.crop.circle", title: "Allow Contacts", message: "Phone shows a name, not a number, for people you’ve saved. With Contacts, Call Cleaner knows exactly whose call it is.") {
                Promise(text: "Contacts stay on this Mac. Without access, only numbers you haven’t saved can be cleaned.")
                if model.contactsAllowed { granted("Contacts access is on") }
                else if model.contactsStatus == .notDetermined { Steps(steps: ["Click **Allow Access**.", "When macOS asks, click **Allow**."]) }
                else { Steps(steps: ["Click **Open System Settings**.", "In the **Contacts** list, turn on **Call Cleaner**, then come back here."]) }
            } buttons: {
                back(); Spacer()
                if model.contactsAllowed { Button("Get Started") { model.onboarded = true }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
                else {
                    Button("Not Now") { model.onboarded = true }
                    Button(model.contactsStatus == .notDetermined ? "Allow Access" : "Open System Settings") { model.requestContacts() }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            }
        }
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
            Section {
                Picker(selection: $model.newCalls) { CallFilterOptions() } label: {
                    Text("Delete")
                    if model.newCalls.keepsAttempts { Text("Calls stay until you answer one from them.") }
                }
                Picker("When", selection: $model.newDelay) { DelayOptions() }
            } header: {
                Text("When You Add Someone")
            } footer: {
                Text("For people already on your list, use the options button (•••) next to their name.")
            }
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
