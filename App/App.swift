import SwiftUI

@main struct CallCleanerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = Model.shared

    var body: some Scene {
        Window("Call Cleaner", id: "main") { RootView().environment(model) }
            .defaultSize(width: 540, height: 600)
            .restorationBehavior(.disabled)
            .defaultLaunchBehavior(.presented)
            .commands { AppCommands(model: model) }
        Window("Call Cleaner Help", id: "help") { HelpView().environment(model) }
            .defaultSize(width: 720, height: 500)
            .restorationBehavior(.disabled)
            .defaultLaunchBehavior(.suppressed)
        Settings { SettingsView().environment(model) }
        MenuBarExtra("Call Cleaner", systemImage: model.menuBarSymbol, isInserted: $model.showMenuBarIcon) {
            MenuContent().environment(model)
        }
    }
}

extension Model {
    /// The icon alone tells whether cleanup is on, off, or needs attention.
    var menuBarSymbol: String {
        if onboarded, !accessibility { return "exclamationmark.triangle" }
        if discreet { return "circle.dotted" }
        return autoEnabled ? "phone.badge.checkmark" : "phone"
    }
}

struct AppCommands: Commands {
    @Bindable var model: Model
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(replacing: .appInfo) { Button("About Call Cleaner") { About.show() } }
        CommandMenu("Cleanup") {
            Toggle("Automatic Cleanup", isOn: $model.autoEnabled)
            Button("Clean Now") { model.cleanNowFromMenu() }.keyboardShortcut("k").disabled(model.people.isEmpty || !model.accessibility)
        }
        CommandGroup(replacing: .help) {
            Button("Call Cleaner Help") { openWindow(id: "help") }.keyboardShortcut("?")
            Divider()
            Link("Report a Problem", destination: About.issues)
            Link("Call Cleaner on GitHub", destination: About.project)
        }
    }
}

@MainActor enum About {
    static let project = URL(string: "https://github.com/jabaliov/call-cleaner")!
    static let issues = URL(string: "https://github.com/jabaliov/call-cleaner/issues/new/choose")!
    static let developer = URL(string: "https://github.com/jabaliov")!
    static func show() {
        let center = NSMutableParagraphStyle(); center.alignment = .center
        let base: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.labelColor, .paragraphStyle: center]
        let s = NSMutableAttributedString(string: "Made by ", attributes: base)
        s.append(NSAttributedString(string: "Mohammed Jabali", attributes: base.merging([.link: developer]) { $1 }))
        s.append(NSAttributedString(string: "\nFree and open source on ", attributes: base))
        s.append(NSAttributedString(string: "GitHub", attributes: base.merging([.link: project]) { $1 }))
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [.credits: s])
    }
}

struct MenuContent: View {
    @Environment(Model.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        @Bindable var model = model
        if !model.accessibility { Button("Turn On Accessibility…") { model.showWindow(); model.requestAccessibility() }; Divider() }
        Section {
            Text(model.statusText)
            if let d = model.lastCleaned { Text("Last cleaned \(d.formatted(.relative(presentation: .named)))") }
        }
        Toggle("Automatic Cleanup", isOn: $model.autoEnabled)
        Button(model.cleaningAll ? "Cleaning…" : "Clean Now") { model.cleanNowFromMenu() }.disabled(model.people.isEmpty || !model.accessibility)
        Divider()
        Button("Open Call Cleaner") { model.showWindow() }
        Button("Settings…") { NSApp.setActivationPolicy(.regular); NSApp.activate(); openSettings() }.keyboardShortcut(",")
        Button("Help") { NSApp.setActivationPolicy(.regular); NSApp.activate(); openWindow(id: "help") }
        Divider()
        Button("Quit Call Cleaner") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private var startedAtLogin = false

    func applicationWillFinishLaunching(_ n: Notification) {
        let e = NSAppleEventManager.shared().currentAppleEvent
        startedAtLogin = e?.eventID == AEEventID(kAEOpenApplication)
            && e?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        if startedAtLogin { NSApp.setActivationPolicy(.accessory) }
    }
    func applicationDidFinishLaunching(_ n: Notification) {
        NotificationCenter.default.addObserver(self, selector: #selector(windowClosed), name: NSWindow.willCloseNotification, object: nil)
        let model = Model.shared
        DispatchQueue.main.async {
            if self.startedAtLogin, model.onboarded, model.runInBackground { NSApp.windows.filter(\.canBecomeMain).forEach { $0.close() } }
            model.start()
        }
    }
    @objc private func windowClosed(_ n: Notification) {
        DispatchQueue.main.async {
            if !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) && $0.canBecomeKey }) {
                NSApp.setActivationPolicy(.accessory)
                Model.shared.lockIfNeeded()
            }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { !Model.shared.runInBackground || !Model.shared.onboarded }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { Model.shared.showWindow() }
        return !hasVisibleWindows ? false : true
    }
}
