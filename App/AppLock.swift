import AppKit
import LocalAuthentication
import Observation

/// Asks for Touch ID or the Mac password before showing the list of people.
@MainActor @Observable final class AppLock {
    private(set) var locked: Bool
    private var asking = false

    init(locked: Bool) { self.locked = locked }

    func lock() { locked = true }
    func unlock(reason: String = "show your people") async {
        guard locked else { return }
        if await authenticate(reason) { locked = false }
    }
    func authenticate(_ reason: String) async -> Bool {
        guard !asking else { return false }
        asking = true
        defer { asking = false }
        return (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}
