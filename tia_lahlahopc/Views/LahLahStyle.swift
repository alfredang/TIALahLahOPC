import SwiftUI

/// LahLah family tokens, matching LahLah Video's `styles/tokens.css` (light and dark).
/// Ember is for fills and rings; small ember text uses `emberInk`.
enum LL {
    static let sand = Theme.dynamic(0xE8E8EC, 0x0C0C0F)
    static let panel = Theme.dynamic(0xFFFFFF, 0x1F1F23)
    static let card = Theme.dynamic(0xFFFFFF, 0x2C2C33)
    static let ink = Theme.dynamic(0x0E0E11, 0xF7F7F9)
    static let onInk = Theme.dynamic(0xFFFFFF, 0x141417)
    /// Secondary text (8:1 or better on the panel).
    static let muted = Theme.secondaryText
    /// The quietest text: still 5.5:1 or better.
    static let faint = Theme.faintText
    static let hairline = Theme.dynamic(0x14141E, 0xFFFFFF, lightAlpha: 0.16, darkAlpha: 0.16)
    static let hairlineStrong = Theme.dynamic(0x14141E, 0xFFFFFF, lightAlpha: 0.30, darkAlpha: 0.30)
    static let select = Theme.dynamic(0x14141E, 0xFFFFFF, lightAlpha: 0.09, darkAlpha: 0.11)
    /// Text on a solid ember fill, in both themes.
    static let onEmber = Theme.dynamic(0x141417, 0x141417)
    static let ember = Theme.dynamic(0xE8743B, 0xE8743B)
    static let emberInk = Theme.dynamic(0x9A3F10, 0xFFAD85)
    static let emberSoft = Theme.dynamic(0xE8743B, 0xE8743B, lightAlpha: 0.16, darkAlpha: 0.22)
    static let ok = Theme.dynamic(0x1F6B3F, 0x8FDCAE)
    static let danger = Theme.dynamic(0x9C1208, 0xFFB8B0)
    static let dangerSoft = Theme.dynamic(0xFDE6E3, 0x46201D)
}

/// The wordmark at the top of the sidebar: the icon's org chart in a white disc with an ember
/// ring, then the name, as LahLah Video's header does.
struct LahLahWordmark: View {
    var body: some View {
        HStack(spacing: 8) {
            LLIcon("network", size: 15)
                .foregroundStyle(Color(red: 0.1, green: 0.1, blue: 0.12))
                .frame(width: 26, height: 26)
                .background(.white, in: Circle())
                .overlay(Circle().strokeBorder(LL.ember, lineWidth: 2))
            Text("TIA LahLah OPC")
                .font(.ll(size: 15, weight: .bold))
                .foregroundStyle(LL.ink)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// LahLah Video's `.btn`: a card with a hairline border. Primary buttons are ink filled.
struct LLButtonStyle: ButtonStyle {
    enum Kind { case standard, primary }
    var kind = Kind.standard

    func makeBody(configuration: Configuration) -> some View {
        ButtonBody(configuration: configuration, kind: kind)
    }

    private struct ButtonBody: View {
        let configuration: ButtonStyle.Configuration
        let kind: Kind
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let primary = kind == .primary
            configuration.label
                .font(.ll(size: 13, weight: primary ? .semibold : .medium))
                .foregroundStyle(primary ? LL.onInk : LL.ink)
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .background(primary ? LL.ink : LL.card, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(primary ? LL.ink : LL.hairlineStrong, lineWidth: 1))
                .contentShape(Rectangle())
                .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
        }
    }
}

/// LahLah Video's `.seg`: a quiet track with the chosen option raised on a card.
struct LLSegmented<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let on = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.title)
                        .font(.ll(size: 13, weight: .medium))
                        .foregroundStyle(on ? LL.ink : LL.muted)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(on ? LL.card : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(on ? LL.hairlineStrong : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(LL.select, in: RoundedRectangle(cornerRadius: 9))
    }
}

/// The main window's top bar: black in light and dark, with the title in light grey, the same as LahLah OPC's
/// (`.titlebar` in its `styles.css`, #1c1c1e).
///
/// The bar is made see-through and the window behind it black; the page's own background covers the rest. The
/// title and the three buttons belong to the title bar's view, which is told to draw dark, so the title stays
/// light when the app is in its light theme.
struct BlackTopBar: NSViewRepresentable {
    static let colour = NSColor(srgbRed: 28 / 255, green: 28 / 255, blue: 30 / 255, alpha: 1)

    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ view: NSView, context: Context) { (view as? Probe)?.paint() }

    private final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            paint()
        }

        func paint() {
            guard let window else { return }
            window.titlebarAppearsTransparent = true
            window.backgroundColor = BlackTopBar.colour
            // The close button sits in the title bar's own view; its appearance decides the title's colour.
            window.standardWindowButton(.closeButton)?.superview?.appearance = NSAppearance(named: .darkAqua)
            addAssistantButton(to: window)
        }

        /// The theme switch and "AI assistant" at the right of the top bar, as in LahLah OPC.
        private func addAssistantButton(to window: NSWindow) {
            guard !window.titlebarAccessoryViewControllers.contains(where: { $0 is AssistantBarButton }) else { return }
            window.addTitlebarAccessoryViewController(AssistantBarButton())
        }
    }
}

/// The top bar's theme switch and the button for the assistant panel. The strip at the right edge of the window does the same.
final class AssistantBarButton: NSTitlebarAccessoryViewController {
    init() {
        super.init(nibName: nil, bundle: nil)
        layoutAttribute = .trailing
        let host = NSHostingView(rootView: HStack(spacing: 4) { ThemeBarLabel(); AssistantBarLabel() })
        host.frame.size = host.fittingSize
        view = host
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }
}

/// A sun while the app is dark, a moon while it is light (spec section 55).
private struct ThemeBarLabel: View {
    @ObservedObject private var appearance = AppearanceController.shared

    var body: some View {
        let label = appearance.isDark ? "Switch to the light theme" : "Switch to the dark theme"
        Button { appearance.toggle() } label: {
            Image(systemName: appearance.isDark ? "sun.max" : "moon")
                .foregroundStyle(Color(white: 0.86))
                .font(.system(size: 12, weight: .medium))
                .frame(width: 28, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier("topbar.theme")
    }
}

private struct AssistantBarLabel: View {
    @AppStorage("hermesPanelVisible") private var visible = true

    var body: some View {
        Button { visible.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: "sparkles").foregroundStyle(LL.ember)
                Text("AI assistant").foregroundStyle(Color(white: 0.86))
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 9).padding(.vertical, 3)
            .background(visible ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(visible ? "Close the AI assistant" : "Open the AI assistant")
        .accessibilityIdentifier("topbar.assistant")
        .padding(.trailing, 8)
    }
}
