#if os(iOS)
import SwiftUI
import UIKit
import LocalAuthentication

/// Spec section 46: the owner's face, finger or passcode before the app opens. The rules are `AppLockRule`.
@MainActor
@Observable
final class AppLock {
    static let shared = AppLock()
    static let key = "app.lock"

    private(set) var enabled: Bool
    private(set) var locked: Bool
    /// The system's sheet is up.
    private(set) var asking = false
    /// Why the last try did not open the app, in words.
    private(set) var problem = ""

    /// One cover window for each of the app's windows: it also hides a sheet that was open.
    @ObservationIgnored private var covers: [String: UIWindow] = [:]
    /// The app asks by itself once each time it comes back; after a cancel the owner presses Unlock.
    @ObservationIgnored private var askedThisTime = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private init() {
        let on = UserDefaults.standard.bool(forKey: Self.key) && Self.deviceCanLock
        enabled = on
        locked = AppLockRule.locked(after: .started, enabled: on, was: false)
        let center = NotificationCenter.default
        let watch = { (name: Notification.Name, event: @escaping @MainActor (AppLock) -> Void) in
            self.observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { event(self) } }
            })
        }
        watch(UIApplication.didEnterBackgroundNotification) { $0.left(.wentToBackground) }
        watch(UIApplication.willResignActiveNotification) { $0.left(.becameInactive) }
        watch(UIApplication.didBecomeActiveNotification) { $0.cameBack() }
        watch(UIScene.didActivateNotification) { $0.cameBack() }
    }

    // MARK: The device

    private static func biometryType() -> LABiometryType {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return context.biometryType
    }

    /// Face ID, Touch ID or Optic ID when one is set up on this device.
    static var biometry: AppLockRule.Biometry {
        guard LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return .none }
        switch biometryType() {
        case .faceID: return .face
        case .touchID: return .touch
        case .opticID: return .optic
        default: return .none
        }
    }

    /// A device without a passcode has nothing to lock with.
    static var deviceCanLock: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) }

    static var symbol: String {
        switch biometry {
        case .face: "faceid"
        case .touch: "touchid"
        case .optic: "opticid"
        case .none: "lock.fill"
        }
    }

    /// Asks for the face or finger, then the device's passcode.
    private func ask(_ reason: String) async -> Bool {
        guard !asking else { return false }
        asking = true
        defer { asking = false }
        let context = LAContext()
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            let code = (error as? LAError)?.code
            problem = code == .userCancel || code == .systemCancel || code == .appCancel ? "" : "That did not work. Try again."
            return false
        }
    }

    // MARK: The switch

    /// Turning the lock on or off asks first, so only the owner changes it. Returns the switch's new state.
    @discardableResult
    func setEnabled(_ on: Bool) async -> Bool {
        guard on != enabled else { return enabled }
        guard Self.deviceCanLock else { return false }
        guard await ask(on ? "Turn on the lock for LahLah OPC" : "Turn off the lock for LahLah OPC") else { return enabled }
        enabled = on
        UserDefaults.standard.set(on, forKey: Self.key)
        locked = false
        problem = ""
        hideCovers()
        return enabled
    }

    // MARK: Locking and unlocking

    private func left(_ event: AppLockRule.Event) {
        guard enabled else { return }
        // The system's own sheet makes the app inactive: that is not leaving it.
        if asking { return }
        let next = AppLockRule.locked(after: event, enabled: enabled, was: locked)
        if next && !locked { askedThisTime = false }
        locked = next
        // Nothing of the pages shows in the app switcher, locked or not.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        showCovers()
    }

    private func cameBack() {
        guard enabled, !asking else { return }
        guard locked else { return hideCovers() }
        showCovers()
        guard !askedThisTime, UIApplication.shared.applicationState == .active else { return }
        askedThisTime = true
        Task { await unlock() }
    }

    /// The button **Unlock**, and what the app does by itself when it comes back.
    func unlock() async {
        guard enabled, locked else { return }
        problem = ""
        guard await ask("Unlock LahLah OPC") else { return }
        locked = AppLockRule.locked(after: .unlocked, enabled: enabled, was: true)
        hideCovers()
    }

    private func showCovers() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes where covers[scene.session.persistentIdentifier] == nil {
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            let host = UIHostingController(rootView: AppLockScreen())
            host.view.backgroundColor = UIColor(Theme.bg)
            window.rootViewController = host
            window.isHidden = false
            covers[scene.session.persistentIdentifier] = window
        }
    }

    private func hideCovers() {
        for window in covers.values { window.isHidden = true }
        covers = [:]
    }
}

/// What a locked app shows: its name, its icon and Unlock. Nothing of the company.
struct AppLockScreen: View {
    private var lock: AppLock { AppLock.shared }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "rectangle.connected.to.line.below")
                    .font(.system(size: 54, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                Text("LahLah OPC")
                    .font(.ll(.title2, .bold))
                if lock.locked {
                    Button {
                        Task { await lock.unlock() }
                    } label: {
                        Label("Unlock", systemImage: AppLock.symbol)
                            .font(.ll(.headline, .semibold))
                            .padding(.horizontal, 22)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .disabled(lock.asking)
                    .accessibilityIdentifier("lock.unlock")
                    if !lock.problem.isEmpty {
                        Text(lock.problem)
                            .font(.ll(.footnote))
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
            .padding(30)
        }
        .preferredColorScheme((AppearanceChoice(rawValue: UserDefaults.standard.string(forKey: AppearanceChoice.storageKey) ?? "") ?? .light).colorScheme)
        .accessibilityIdentifier("lock.screen")
    }
}

/// Settings ▸ This app: the switch.
struct AppLockRow: View {
    private var lock: AppLock { AppLock.shared }
    @State private var busy = false

    var body: some View {
        let canLock = AppLock.deviceCanLock
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(get: { lock.enabled }, set: { on in
                guard !busy else { return }
                busy = true
                Task {
                    await lock.setEnabled(on)
                    busy = false
                }
            })) {
                Label(AppLockRule.title(AppLock.biometry), systemImage: AppLock.symbol)
            }
            .disabled(!canLock || busy)
            .accessibilityIdentifier("settings.lock")
            Text(canLock
                 ? "LahLah OPC asks before it opens and each time you come back to it. Your passcode works when your face or finger is not recognised."
                 : "Set a passcode on this device first.")
                .font(.ll(.footnote))
                .foregroundStyle(Theme.secondaryText)
        }
    }
}

/// Spec section 45: the store installs updates; the app says when the store serves a newer version.
@MainActor
@Observable
final class StoreUpdate {
    static let shared = StoreUpdate()
    static let appID = "6785397240"
    static let storePage = URL(string: "https://apps.apple.com/app/id\(appID)")!
    private static let versionKey = "update.storeVersion", checkedKey = "update.checkedAt"

    /// The version the store serves, as last read.
    private(set) var storeVersion = UserDefaults.standard.string(forKey: versionKey) ?? ""

    /// The newer version, or nil when this one is the newest the store has.
    var available: String? { AppVersion.isNewer(storeVersion, than: AppVersion.current) ? storeVersion : nil }

    /// Asks the store once a day. Only the app's id is sent.
    func checkIfDue(now: Date = Date()) async {
        #if DEBUG
        // Demo and test runs never call out.
        if CommandLine.arguments.contains("-seedSampleData") { return }
        #endif
        let defaults = UserDefaults.standard
        if let last = defaults.object(forKey: Self.checkedKey) as? Date, now.timeIntervalSince(last) < 86_400 { return }
        guard let url = URL(string: "https://itunes.apple.com/lookup?id=\(Self.appID)") else { return }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpShouldHandleCookies = false
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let first = (json["results"] as? [[String: Any]])?.first,
              let version = first["version"] as? String else { return }
        defaults.set(now, forKey: Self.checkedKey)
        defaults.set(version, forKey: Self.versionKey)
        storeVersion = version
    }
}

/// The version, and the store's newer one when there is one. In Settings and in About.
struct AppVersionRows: View {
    private var update: StoreUpdate { StoreUpdate.shared }

    var body: some View {
        HStack {
            Text("Version")
            Spacer()
            Text(AppVersion.withBuild).foregroundStyle(Theme.secondaryText)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("app.version")
        if let newer = update.available {
            HStack {
                Text("New version \(newer) is available.")
                Spacer()
                Link("Update", destination: StoreUpdate.storePage)
                    .font(.ll(.body, .semibold))
                    .accessibilityIdentifier("app.update")
            }
        }
    }
}
#endif
