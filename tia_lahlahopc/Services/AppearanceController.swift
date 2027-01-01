import AppKit
import SwiftUI

/// The desktop app's appearance choice (the iPhone app is light-themed by design).
/// Stored as a raw string in `appearanceMode` AppStorage; the switch in the top bar sets the same value.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case dark, light, system

    static let storageKey = "appearanceMode"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .light:  return "Light"
        case .dark:   return "Dark"
        }
    }

    /// `nil` means "follow the system appearance".
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light:  return NSAppearance(named: .aqua)
        case .dark:   return NSAppearance(named: .darkAqua)
        }
    }

    /// The setting (Company Setting ▸ General ▸ Theme).
    static var savedDefault: AppearanceMode {
        UserDefaults.standard.string(forKey: storageKey).flatMap(AppearanceMode.init) ?? .light
    }
}

/// Applies the appearance app-wide through `NSApp.appearance`, so every window — the main
/// window, the Settings window, sheets and the sidebar material — switches together.
/// (`.preferredColorScheme(nil)` does not reliably hand a window back to the system
/// appearance on macOS once it has been forced, which is why this goes through AppKit.)
@MainActor
final class AppearanceController: ObservableObject {
    static let shared = AppearanceController()

    /// Whether the app is drawing dark now, with "System" resolved against the Mac.
    @Published private(set) var isDark = false
    private var watching: NSKeyValueObservation?

    private init() {}

    /// Draws the saved setting. Called at launch and whenever the setting changes.
    func apply() {
        NSApp?.appearance = AppearanceMode.savedDefault.nsAppearance
        read()
        if watching == nil {
            // With System the Mac can change it at any time.
            watching = NSApp?.observe(\.effectiveAppearance) { _, _ in Task { @MainActor in AppearanceController.shared.read() } }
        }
    }

    private func read() {
        let dark = NSApp?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if dark != isDark { isDark = dark }
    }

    /// The switch in the top bar and in the View menu (spec section 55): it sets the setting to the other one of light and
    /// dark, so Settings always shows what the window shows.
    func toggle() {
        UserDefaults.standard.set((isDark ? AppearanceMode.light : .dark).rawValue, forKey: AppearanceMode.storageKey)
        apply()
    }
}
