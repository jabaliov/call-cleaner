import SwiftUI

/// Short answers, each with a button that does the thing it describes.
enum HelpTopic: String, CaseIterable, Identifiable {
    case start, timing, rules, menuBar, siri, privacy, problems
    var id: Self { self }
    var title: LocalizedStringKey {
        switch self {
        case .start: "Get Started"
        case .timing: "When Calls Disappear"
        case .rules: "Rules and Hours"
        case .menuBar: "In the Background"
        case .siri: "Siri and Shortcuts"
        case .privacy: "Privacy"
        case .problems: "Fix a Problem"
        }
    }
    var symbol: String {
        switch self {
        case .start: "flag"
        case .timing: "clock"
        case .rules: "slider.horizontal.3"
        case .menuBar: "menubar.rectangle"
        case .siri: "sparkles"
        case .privacy: "hand.raised"
        case .problems: "wrench.and.screwdriver"
        }
    }
}

struct HelpView: View {
    @Environment(Model.self) private var model
    @Environment(\.openSettings) private var openSettings
    @State private var topic: HelpTopic? = .start

    var body: some View {
        NavigationSplitView {
            List(HelpTopic.allCases, selection: $topic) { t in Label(t.title, systemImage: t.symbol) }
                .navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text((topic ?? .start).title).font(.title.bold()).accessibilityAddTraits(.isHeader)
                    page(topic ?? .start)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 440, alignment: .leading).padding(24).frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Call Cleaner Help")
        }
        .frame(minWidth: 620, minHeight: 400)
        .transformEnvironment(\.controlActiveState) { if model.demo != nil { $0 = .key } }
    }

    @ViewBuilder private func page(_ t: HelpTopic) -> some View {
        switch t {
        case .start:
            Steps(steps: ["Click **Review…** and choose **Keep** or **Delete** for each caller, or click the add button (+) to pick someone.",
                          "Turn on **Automatic Cleanup**. Their calls are deleted from now on.",
                          "To clear old calls with someone, click **Delete Calls** next to their name."])
            note("Deleted calls also disappear from your iPhone. You can’t undo this.")
            Button("Open Call Cleaner") { model.showWindow() }
        case .timing:
            Text("**Calls that ring on this Mac** are usually deleted within seconds.")
            Text("**Calls made on your iPhone** are deleted once iCloud brings them to this Mac. That can take an hour or so.")
            Text("**Calls in other apps**, such as WhatsApp, don’t reach this Mac, so Call Cleaner can’t delete them. To hide those, touch and hold the app’s icon on your iPhone and choose **Require Face ID**.")
            note("Your Mac needs to be on and awake.")
        case .rules:
            Text("Click the options button (•••) next to someone to choose:")
            Text("**All Calls** deletes everything with them.")
            Text("**Keep Missed Calls** keeps a record of missed calls and calls you made. When you answer a call from them, that call and everything before it are deleted.")
            Text("**Keep Missed Calls for a Day** does the same, and also clears the record once it’s more than a day old.")
            Text("**Missed Calls Only** deletes just the calls you missed.")
            Text("To choose what new people start with, open General settings.")
            Text("**When:** right away, after 1 hour, or after 1 day.")
            Text("To clean only at certain times, such as working hours, set a schedule.")
            settings("Set a Schedule…", "schedule")
        case .menuBar:
            Text("Call Cleaner keeps working when its window is closed. The menu bar icon shows how it’s doing:")
            symbol("phone.badge.checkmark", "Automatic Cleanup is on")
            symbol("phone", "Automatic Cleanup is off")
            symbol("exclamationmark.triangle", "Something needs your attention")
            Text("Click the icon to clean now or turn cleanup off. If you hide it, open Call Cleaner from Applications to see the window again.")
            settings("Choose How It Runs…", "general")
        case .siri:
            Text("Say **“Clean now with Call Cleaner”**, or add these actions in the Shortcuts app:")
            symbol("sparkles", "Clean Now")
            symbol("switch.2", "Set Automatic Cleanup")
            symbol("checkmark.circle", "Get Cleanup Status")
            Button("Open Shortcuts") { if model.demo == nil { NSWorkspace.shared.open(URL(string: "shortcuts://")!) } }
        case .privacy:
            Text("Names, numbers, and calls never leave your Mac. The app connects only to GitHub, to look for updates.")
            Text("**Hide names:** click the eye button in the window.")
            Text("**Lock the window:** use Touch ID or your password, so only you can see your list.")
            note("Your phone company still keeps its own records.")
            settings("Privacy Settings…", "privacy")
        case .problems:
            Text("**Calls aren’t deleted.** Check that both permissions are on, then click **Check** next to Phone app.")
            Text("**Accessibility is on but doesn’t work.** Remove Call Cleaner from the list with the remove button (−), then add it again with the add button (+).")
            Text("**One person is skipped.** Another contact has the same name. Make the names different.")
            settings("Check Permissions…", "permissions")
            Link("Report a Problem on GitHub", destination: About.issues)
        }
    }
    private func note(_ t: LocalizedStringKey) -> some View { Label(t, systemImage: "info.circle").foregroundStyle(.secondary) }
    private func symbol(_ s: String, _ t: LocalizedStringKey) -> some View {
        Label { Text(t) } icon: { Image(systemName: s).foregroundStyle(.tint).frame(width: 24) }
    }
    private func settings(_ t: LocalizedStringKey, _ tab: String) -> some View { Button(t) { model.settingsTab = tab; openSettings() } }
}
