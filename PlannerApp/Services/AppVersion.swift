import Foundation

/// Spec section 45: the app's version and which version is newer. Spec section 46: the lock's rules.
/// Pure, so `scripts/test-app-version.swift` checks it without a simulator.
enum AppVersion {
    /// The parts of a version as numbers, or nil when a part is not a number.
    private static func parts(_ version: String) -> [Int]? {
        var core = version.trimmingCharacters(in: .whitespaces)
        if core.lowercased().hasPrefix("v") { core.removeFirst() }
        core = String(core.prefix { $0 != "-" && $0 != "+" })
        guard !core.isEmpty else { return nil }
        var out: [Int] = []
        for part in core.split(separator: ".", omittingEmptySubsequences: false) {
            guard !part.isEmpty, part.allSatisfy({ ("0"..."9").contains($0) }), let n = Int(part) else { return nil }
            out.append(n)
        }
        return out
    }

    /// True when `a` is newer than `b`. A version that cannot be read is never newer, and nothing is newer than it.
    static func isNewer(_ a: String, than b: String) -> Bool {
        guard let x = parts(a), let y = parts(b) else { return false }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    /// "4.4" from the bundle.
    static var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }
    /// "4.4 (59)".
    static var withBuild: String { "\(current) (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""))" }
}

/// Spec section 46: what the lock is called on this device, and when the app is locked.
enum AppLockRule {
    enum Biometry { case face, touch, optic, none }

    static func title(_ biometry: Biometry) -> String {
        switch biometry {
        case .face: "Lock with Face ID"
        case .touch: "Lock with Touch ID"
        case .optic: "Lock with Optic ID"
        case .none: "Lock with passcode"
        }
    }

    enum Event { case started, wentToBackground, becameInactive, unlocked }

    /// Whether the app is locked after `event`, given the switch and what it was before.
    static func locked(after event: Event, enabled: Bool, was: Bool) -> Bool {
        guard enabled else { return false }
        switch event {
        case .started, .wentToBackground: return true
        case .becameInactive: return was   // a system sheet or the app switcher alone does not lock
        case .unlocked: return false
        }
    }
}
