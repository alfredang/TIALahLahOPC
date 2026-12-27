import SwiftUI

/// The app's type: the system font. On the Mac its sizes are those of LahLah OPC's styles.css, so both
/// apps look the same.
extension Font {
    static func ll(_ style: Font.TextStyle, _ weight: Font.Weight? = nil) -> Font {
        #if os(macOS)
        let (size, standard): (CGFloat, Font.Weight) = switch style {
        case .largeTitle: (24, .bold)
        case .title: (20, .bold)
        case .title2: (17, .semibold)
        case .title3: (15, .semibold)
        case .headline: (14, .semibold)
        case .subheadline, .footnote: (13, .regular)
        case .caption, .caption2: (12, .regular)
        default: (14, .regular)
        }
        return .system(size: size, weight: weight ?? standard)
        #else
        let font = Font.system(style)
        return weight.map { font.weight($0) } ?? font
        #endif
    }

    static func ll(size: CGFloat, weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
}

extension View {
    /// A row or composer button: LahLah Video's `.btn` (or `.btn.primary`) on the Mac, the
    /// system's bordered styles on the iPhone.
    @ViewBuilder
    func llButton(prominent: Bool = false) -> some View {
        #if os(macOS)
        buttonStyle(LLButtonStyle(kind: prominent ? .primary : .standard))
        #else
        if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        #endif
    }
}
