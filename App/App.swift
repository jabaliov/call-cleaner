import SwiftUI

@main struct CallCleanerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = Model.shared

    var body: some Scene {
        Window("Call Cleaner", id: "main") { RootView().environment(model) }
            .defaultSize(width: 540, height: 600)
            .restorationBehavior(.disabled)
            .defaultLaunchBehavior(.presented)
        Settings { SettingsView().environment(model) }
        MenuBarExtra("Call Cleaner", systemImage: model.discreet ? "circle.dotted" : "phone.badge.checkmark", isInserted: $model.showMenuBarIcon) {
            MenuContent().environment(model)
        }
    }
}

struct MenuContent: View {
    @Environment(Model.self) private var model
    @Environment(\.openSettings) private var openSettings
    var body: some View {
        @Bindable var model = model
        if !model.accessibility { Button("Turn On Accessibility…") { model.showWindow(); model.requestAccessibility() }; Divider() }
        Toggle("Automatic Cleanup", isOn: $model.autoEnabled)
        Button(model.cleaningAll ? "Cleaning…" : "Clean Now") { model.cleanNowFromMenu() }.disabled(model.people.isEmpty || !model.accessibility)
        Divider()
        Button("Open Call Cleaner") { model.showWindow() }
        Button("Settings…") { NSApp.setActivationPolicy(.regular); NSApp.activate(); openSettings() }.keyboardShortcut(",")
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
