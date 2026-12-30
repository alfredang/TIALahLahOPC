// Spec sections 45 and 46: which version is newer, and the rules of the phone's lock. No simulator.
// Run: xcrun swiftc -parse-as-library PlannerApp/Services/AppVersion.swift scripts/test-app-version.swift -o /tmp/lahlah-app-version-tests && /tmp/lahlah-app-version-tests
import Foundation

@main
struct AppVersionTests {
    static var failed = 0, passed = 0
    static func check(_ ok: Bool, _ what: String) {
        if ok { passed += 1 } else { failed += 1; print("FAIL: \(what)") }
    }

    static func main() {
        for (a, b) in [("4.21.0", "4.20.0"), ("4.10.0", "4.9.9"), ("v4.21.0", "4.20.9"), ("5", "4.99")] {
            check(AppVersion.isNewer(a, than: b), "\(a) is newer than \(b)")
        }
        for (a, b) in [("4.4", "4.4.0"), ("4.21.0-beta", "4.21.0"), ("4.20.0", "4.21.0"), ("abc", "1.0"), ("1.0", "abc"), ("", "1.0"), ("", ""), ("4..1", "4.0")] {
            check(!AppVersion.isNewer(a, than: b), "\(a) is not newer than \(b)")
        }
        check(AppLockRule.title(.face) == "Lock with Face ID" && AppLockRule.title(.touch) == "Lock with Touch ID"
              && AppLockRule.title(.optic) == "Lock with Optic ID" && AppLockRule.title(.none) == "Lock with passcode", "the lock is named after the device")
        for event in [AppLockRule.Event.started, .wentToBackground, .becameInactive, .unlocked] {
            check(!AppLockRule.locked(after: event, enabled: false, was: true), "lock off: never locked (\(event))")
        }
        check(AppLockRule.locked(after: .started, enabled: true, was: false), "lock on: locked at start")
        check(AppLockRule.locked(after: .wentToBackground, enabled: true, was: false), "lock on: locked after the background")
        check(!AppLockRule.locked(after: .becameInactive, enabled: true, was: false), "a system sheet or the app switcher alone does not lock")
        check(AppLockRule.locked(after: .becameInactive, enabled: true, was: true), "a locked app stays locked while inactive")
        check(!AppLockRule.locked(after: .unlocked, enabled: true, was: true), "unlocking opens it")
        print(failed == 0 ? "OK: \(passed) checks passed" : "\(failed) FAILED, \(passed) passed")
        exit(failed == 0 ? 0 : 1)
    }
}
