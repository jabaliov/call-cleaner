import AppKit
import CryptoKit
import Observation
import Security

/// Looks for new versions on GitHub and installs one only when the person clicks Install.
/// A download must match GitHub's checksum and carry the same signature as the running app.
@MainActor @Observable final class Updater {
    static let page = URL(string: "https://github.com/jabaliov/call-cleaner/releases/latest")!
    private static let api = URL(string: "https://api.github.com/repos/jabaliov/call-cleaner/releases/latest")!

    struct Release: Decodable, Sendable {
        struct Asset: Decodable, Sendable { let name: String, browser_download_url: URL, digest: String? }
        let tag_name: String, assets: [Asset]
        var version: String { tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name }
    }
    enum State: Equatable { case idle, checking, upToDate, available(String), installing, failed(String) }

    private(set) var state = State.idle
    private var release: Release?

    static var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    func check(quietly: Bool = false) async {
        guard state != .checking, state != .installing else { return }
        if !quietly { state = .checking }
        do {
            var request = URLRequest(url: Self.api, timeoutInterval: 20)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("GitHub didn’t answer. Try again later.") }
            let r = try JSONDecoder().decode(Release.self, from: data)
            if let new = Version(r.version), let mine = Version(Self.current), mine < new { release = r; state = .available(r.version) }
            else { state = quietly ? .idle : .upToDate }
        } catch { state = quietly ? .idle : .failed((error as? Failure)?.text ?? "Couldn’t check for updates. Check your internet connection.") }
    }

    func install() async {
        guard let release, state != .installing else { return }
        state = .installing
        do {
            guard let asset = release.assets.first(where: { $0.name == "CallCleaner.zip" }), asset.browser_download_url.scheme == "https",
                  let digest = asset.digest, digest.hasPrefix("sha256:") else { throw Failure("This release can’t be installed automatically.") }
            let (file, response) = try await URLSession(configuration: .ephemeral).download(from: asset.browser_download_url)
            defer { try? FileManager.default.removeItem(at: file) }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("The download didn’t finish.") }
            let version = release.version, app = Bundle.main.bundleURL
            try await Task.detached { try Self.replace(app, withZip: file, digest: String(digest.dropFirst(7)), version: version) }.value
            let c = NSWorkspace.OpenConfiguration()
            c.createsNewApplicationInstance = true
            _ = try await NSWorkspace.shared.openApplication(at: app, configuration: c)
            NSApp.terminate(nil)
        } catch { state = .failed((error as? Failure)?.text ?? "The update couldn’t be installed. Download it from GitHub instead.") }
    }

    private struct Failure: Error { let text: String; init(_ t: String) { text = t } }

    nonisolated private static func replace(_ app: URL, withZip zip: URL, digest: String, version: String) throws {
        let fm = FileManager.default
        let actual = SHA256.hash(data: try Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined()
        guard actual == digest.lowercased() else { throw Failure("The download is damaged, so it wasn’t installed.") }
        let dir = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? fm.removeItem(at: dir) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); p.arguments = ["-x", "-k", zip.path, dir.path]
        try p.run(); p.waitUntilExit()
        let new = dir.appendingPathComponent("Call Cleaner.app")
        guard p.terminationStatus == 0, let b = Bundle(url: new), b.bundleIdentifier == Bundle.main.bundleIdentifier,
              b.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version else { throw Failure("The download isn’t a valid copy of Call Cleaner.") }
        guard isSignedLikeThisApp(new) else { throw Failure("The download has a different signature, so it wasn’t installed.") }
        _ = try fm.replaceItemAt(app, withItemAt: new)
        try? fm.setAttributes([.modificationDate: Date.now], ofItemAtPath: app.path)   // makes macOS refresh the icon
    }
    nonisolated static func isSignedLikeThisApp(_ url: URL) -> Bool {
        var me: SecCode?, mine: SecStaticCode?, requirement: SecRequirement?, other: SecStaticCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &mine) == errSecSuccess, let mine,
              SecCodeCopyDesignatedRequirement(mine, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(url as CFURL, [], &other) == errSecSuccess, let other else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(other, flags, requirement) == errSecSuccess
    }
}
