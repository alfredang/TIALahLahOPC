import AppKit
import Observation
import Security

/// Spec section 45, native Mac app: `build-dmg.sh` puts each finished build in a folder on this Mac, and the app takes it
/// from there. Nothing is published and nothing is asked of the internet.
///
/// The new version is put in place when the app quits, or at once with "Restart to update". The app never restarts by
/// itself: that would stop a running workflow.
@MainActor @Observable
final class SelfUpdate {
    static let shared = SelfUpdate()
    static let autoKey = "autoUpdate"

    private(set) var state = SelfUpdateFiles.State.none

    /// A new version waits: Company Setting ▸ About has a dot (spec sections 50 and 65).
    var hasNew: Bool {
        switch state {
        case .available, .ready: true
        default: false
        }
    }

    /// The switch "Update TIA LahLah OPC automatically". Off, a new version waits until the button is pressed.
    var auto = UserDefaults.standard.object(forKey: autoKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(auto, forKey: Self.autoKey); check() }
    }

    @ObservationIgnored private var restart = false
    @ObservationIgnored private var finished = false
    @ObservationIgnored private var timer: Timer?

    func start() {
        #if DEBUG
        // Pictures: `-debugUpdate 4.99` shows a version that is waiting.
        if let version = UserDefaults.standard.string(forKey: "debugUpdate") { state = .ready(version); return }
        #endif
        guard SelfUpdateFiles.canUpdate(Bundle.main.bundleURL) else { state = .unsupported; return }
        // Both ways out post this: the ordinary one, and the forced one while a sheet is open.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { SelfUpdate.shared.finish() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { self.check() }
        timer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { _ in MainActor.assumeIsolated { SelfUpdate.shared.check() } }
    }

    func check() {
        guard state != .unsupported else { return }
        guard let version = SelfUpdateFiles.newer(at: SelfUpdateFiles.waiting, than: Bundle.main.bundleURL) else { state = .current; return }
        guard SelfUpdateFiles.isOurs(SelfUpdateFiles.waiting) else { state = .failed("it is not signed like this app"); return }
        state = auto ? .ready(version) : .available(version)
    }

    /// "Restart to update".
    func install() {
        switch state {
        case .ready, .available: break
        default: return
        }
        restart = true
        PlannerMacAppDelegate.leave()
    }

    private func finish() {
        guard !finished else { return }
        switch state {
        case .ready: break
        case .available where restart: break
        default: return
        }
        finished = true
        let app = Bundle.main.bundleURL
        do { try SelfUpdateFiles.install(SelfUpdateFiles.waiting, over: app) } catch { NSLog("The update could not be installed: %@", "\(error)") }
        // Opened again even when it failed: the person asked for a restart, not for a quit.
        if restart { SelfUpdateFiles.open(app, afterExitOf: ProcessInfo.processInfo.processIdentifier) }
    }
}
