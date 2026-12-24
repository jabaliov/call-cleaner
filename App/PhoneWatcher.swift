import AppKit
import ApplicationServices

/// Listens for changes in the Phone app, so new calls are noticed at once instead of on the next check.
@MainActor final class PhoneWatcher {
    private var observer: AXObserver?
    private var pid: pid_t = 0
    private var pending: Task<Void, Never>?
    var onChange: (() -> Void)?

    func attach() {
        let p = NSRunningApplication.runningApplications(withBundleIdentifier: Engine.phoneID).first?.processIdentifier ?? 0
        guard p != pid else { return }
        detach()
        guard p != 0, AXIsProcessTrusted() else { return }
        var o: AXObserver?
        let me = Unmanaged.passUnretained(self).toOpaque()
        let created = AXObserverCreate(p, { _, _, _, ref in
            guard let ref else { return }
            let watcher = Unmanaged<PhoneWatcher>.fromOpaque(ref).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.changed() }
        }, &o)
        guard created == .success, let o else { return }
        let app = AXUIElementCreateApplication(p)
        var added = false
        for n in [kAXCreatedNotification, kAXUIElementDestroyedNotification, kAXLayoutChangedNotification, kAXRowCountChangedNotification, kAXValueChangedNotification] {
            if AXObserverAddNotification(o, app, n as CFString, me) == .success { added = true }
        }
        guard added else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes)
        observer = o; pid = p
    }
    func detach() {
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        observer = nil; pid = 0
    }
    private func changed() {
        guard pending == nil else { return }
        pending = Task { try? await Task.sleep(for: .milliseconds(300)); pending = nil; onChange?() }
    }
}
