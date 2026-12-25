import AppIntents

struct CleanNowIntent: AppIntent {
    static let title: LocalizedStringResource = "Clean Now"
    static let description = IntentDescription("Goes through your call list now and deletes what your settings don’t keep. You can’t undo this.")
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let n = try await Model.shared.cleanNow()
        return .result(value: n, dialog: n == 0 ? "No calls to delete." : "Deleted \(n) entries.")
    }
}

struct SetAutomaticCleanupIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Automatic Cleanup"
    static let description = IntentDescription("Turns Automatic Cleanup on or off.")
    @Parameter(title: "On", default: true) var on: Bool
    static var parameterSummary: some ParameterSummary { Summary("Turn Automatic Cleanup \(\.$on)") }
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        Model.shared.autoEnabled = on
        return .result(dialog: on ? "Automatic Cleanup is on." : "Automatic Cleanup is off.")
    }
}

struct GetStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Cleanup Status"
    static let description = IntentDescription("Tells you whether Call Cleaner is working. Never includes names or numbers.")
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let s = Model.shared.statusText
        return .result(value: s, dialog: "\(s)")
    }
}

struct CallCleanerShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CleanNowIntent(), phrases: ["Clean now with \(.applicationName)", "Run \(.applicationName)"], shortTitle: "Clean Now", systemImageName: "sparkles")
        AppShortcut(intent: GetStatusIntent(), phrases: ["Get \(.applicationName) status"], shortTitle: "Status", systemImageName: "checkmark.circle")
    }
}
