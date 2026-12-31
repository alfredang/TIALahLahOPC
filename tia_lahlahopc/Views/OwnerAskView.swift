import AppKit
import SwiftUI

/// Floats over everything while an agent waits for the owner's yes, also when the main window is closed.
@MainActor
final class OwnerAskPanel {
    private var window: NSPanel?

    func update() {
        guard !OwnerAsks.shared.asks.isEmpty else {
            window?.orderOut(nil)
            window = nil
            return
        }
        guard window == nil else { return }
        // It does not take the keyboard: a Return typed elsewhere must not allow anything.
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 420), styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView],
                            backing: .buffered, defer: false)
        panel.title = "TIA LahLah OPC"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: OwnerAskView())
        panel.center()
        panel.orderFrontRegardless()
        window = panel
        NSApp.requestUserAttention(.informationalRequest)
    }
}

/// "Atlas wants to send an email", with everything it would send.
struct OwnerAskView: View {
    private var queue: OwnerAsks { .shared }
    /// The question that has been on screen long enough to be allowed. The window opens in the middle of
    /// the screen, so a click meant for something else could land on it.
    @State private var readable: UUID?

    var body: some View {
        if let ask = queue.asks.first {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    LLDisc(icon: "bot")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(ask.title ?? "\(ask.agent) is asking you").font(.ll(size: 16, weight: .bold)).foregroundStyle(LL.ink)
                        Text(ask.connector + (queue.asks.count > 1 ? " · \(queue.asks.count - 1) more waiting" : "")).font(.ll(size: 12)).foregroundStyle(LL.muted)
                    }
                }
                Text(ask.message).font(.ll(size: 13)).foregroundStyle(LL.ink).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(ask.details.enumerated()), id: \.offset) { _, detail in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(detail.name).font(.ll(size: 11, weight: .semibold)).foregroundStyle(LL.muted)
                                Text(detail.value).font(.ll(size: 12)).foregroundStyle(LL.ink).textSelection(.enabled)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                }
                .llRows()
                HStack(spacing: 8) {
                    Button(ask.no) { queue.reply(ask.id, .no) }.llButton()
                    Spacer()
                    if ask.canRemember { Button("Allow until I quit") { queue.reply(ask.id, .always) }.llButton().disabled(readable != ask.id) }
                    Button(ask.yes) { queue.reply(ask.id, .once) }.llButton(prominent: true).disabled(readable != ask.id)
                }
            }
            .padding(20)
            .frame(width: 460, height: 420, alignment: .topLeading)
            .background(LL.sand)
            .id(ask.id)
            .task(id: ask.id) {
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { readable = ask.id }
            }
        }
    }
}
