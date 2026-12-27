import Foundation

/// macOS can end a web page's process (memory pressure, a long sleep, a crash), and WebKit then
/// shows an empty view until something loads the page again. Each web view's delegate reloads its
/// page through this, which stops a page that keeps crashing from reloading for ever.
@MainActor
final class WebContentRecovery {
    private var last = Date.distantPast

    func recover(_ reload: () -> Void) {
        guard Date().timeIntervalSince(last) > 5 else { return }
        last = Date()
        reload()
    }
}
