import AppKit
import SwiftUI

/// What the menu bar, the menus and links between pages ask of the main window.
@MainActor
@Observable
final class MacCommands {
    static let shared = MacCommands()

    enum PlannerRequest { case newEntry, search }
    /// A page to open. The main window takes it and clears it.
    var page: SidebarItem?
    /// One of the owner's own lists to open.
    var list: UUID?
    /// For the planner page, which takes it and clears it.
    var planner: PlannerRequest?
    /// A run whose log the Tasks page is to show. It takes it and clears it.
    var taskLog: String?

    nonisolated static let keepRunningKey = "keepRunningInBackground"
    /// Whether the app stays on (in the menu bar) after its window is closed. On unless switched off.
    nonisolated static var keepsRunning: Bool { UserDefaults.standard.object(forKey: keepRunningKey) as? Bool ?? true }

    /// The planner window, when one is open. Page and chat windows of their own are not it.
    static let windowID = "main"
    static func mainWindow() -> NSWindow? { mainWindows().first }
    static func mainWindows() -> [NSWindow] {
        NSApp.windows.filter { $0.identifier?.rawValue.hasPrefix(windowID) == true && ($0.isVisible || $0.isMiniaturized) }
    }
}

/// The menu bar item: the app is still there when its window is closed.
struct MacMenuBarItems: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Open LahLah OPC") { show() }
        Button("New Entry") { show(); MacCommands.shared.planner = .newEntry }
        Button("Tasks") { show(); MacCommands.shared.page = .work }
        Divider()
        Button("Quit LahLah OPC") { NSApp.terminate(nil) }
    }

    private func show() {
        NSApp.activate()
        if let window = MacCommands.mainWindow() { window.makeKeyAndOrderFront(nil) } else { openWindow(id: MacCommands.windowID) }
    }
}
