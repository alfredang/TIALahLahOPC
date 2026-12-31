import Foundation
import Security

/// The file work and the words of the app's own update, without the app: `scripts/test-self-update.swift` checks it on copies.
enum SelfUpdateFiles {
    enum State: Equatable { case none, unsupported, current, available(String), ready(String), failed(String) }

    /// Where `build-dmg.sh` puts a finished build.
    static let waiting = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appending(path: "TIA LahLah OPC Updates/TIA LahLah OPC.app")

    enum Failure: Error { case notOurs, swap(Int32) }

    /// A copy run from Xcode's build folder or from the disk image does not replace itself.
    static func canUpdate(_ app: URL) -> Bool {
        let path = app.path
        return !path.contains("/Build/Products/") && !path.hasPrefix("/Volumes/") && !path.contains("/AppTranslocation/")
    }

    private static func versions(_ app: URL) -> (version: String, build: String)? {
        // Read from disk each time: Bundle keeps what it read first.
        guard let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist")),
              let version = info["CFBundleShortVersionString"] as? String else { return nil }
        return (version, info["CFBundleVersion"] as? String ?? "0")
    }

    /// The version waiting at `update` when it is newer than `app`: a later version, or the same one with a later build.
    static func newer(at update: URL, than app: URL) -> String? {
        guard let new = versions(update), let old = versions(app) else { return nil }
        if AppVersion.isNewer(new.version, than: old.version) { return new.version }
        guard new.version == old.version, AppVersion.isNewer(new.build, than: old.build) else { return nil }
        return "\(new.version) (\(new.build))"
    }

    /// What this running app is signed as: the same identifier, by the same developer.
    static func ownRequirement() -> SecRequirement? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var still: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &still) == errSecSuccess, let still else { return nil }
        return requirement(of: still)
    }

    static func requirement(of code: SecStaticCode) -> SecRequirement? {
        var requirement: SecRequirement?
        return SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess ? requirement : nil
    }

    static func code(at app: URL) -> SecStaticCode? {
        var still: SecStaticCode?
        return SecStaticCodeCreateWithPath(app as CFURL, [], &still) == errSecSuccess ? still : nil
    }

    /// Whole and unchanged, and signed the way `requirement` says.
    static func isOurs(_ app: URL, requirement: SecRequirement? = ownRequirement()) -> Bool {
        guard let requirement, let code = code(at: app) else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    /// Copies `update` beside `app`, checks the copy, and swaps the two in one step, so there is always a whole app in place.
    static func install(_ update: URL, over app: URL, requirement: SecRequirement? = ownRequirement()) throws {
        let name = app.deletingPathExtension().lastPathComponent
        let fresh = app.deletingLastPathComponent().appending(path: ".\(name)-\(UUID().uuidString).app")
        defer { try? FileManager.default.removeItem(at: fresh) }   // after the swap this is the old version
        try FileManager.default.copyItem(at: update, to: fresh)
        guard isOurs(fresh, requirement: requirement) else { throw Failure.notOurs }
        guard renamex_np(fresh.path, app.path, UInt32(RENAME_SWAP)) == 0 else { throw Failure.swap(errno) }
    }

    static func open(_ app: URL, afterExitOf process: Int32) {
        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/sh")
        shell.arguments = ["-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$1\"", "\(process)", app.path]
        try? shell.run()
    }

    /// Spec section 45: where the update stands, in words.
    static func words(_ state: State) -> String {
        switch state {
        case .none: ""
        case .unsupported: "Updates come with the installed app."
        case .current: "TIA LahLah OPC is up to date."
        case .available(let version): "New version \(version) is available."
        case .ready(let version): "New version \(version) is available. Restart to update."
        case .failed(let reason): "The update could not be used: \(reason)"
        }
    }
}
