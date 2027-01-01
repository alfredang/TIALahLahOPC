import SwiftUI

/// The icons LahLah OPC uses, so both apps look the same: Lucide (lucide.dev, ISC licence), kept as
/// SVGs in Assets.xcassets/Icons.
struct LLIcon: View {
    var name: String
    var size: CGFloat = 16

    init(_ name: String, size: CGFloat = 16) {
        self.name = name
        self.size = size
    }

    var body: some View {
        Image("ll-\(name)")
            .resizable()
            .renderingMode(.template)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A sidebar row's look in LahLah OPC (`.nav`): 32 pt high; the open one is a white card with a hairline.
struct LLNavRow<Label: View>: View {
    var selected: Bool
    var dropTarget = false
    /// How many levels the row is under its heading's rows.
    var level = 0
    @ViewBuilder var label: Label
    @State private var hovered = false

    var body: some View {
        label
            .font(.ll(size: level == 0 ? 14 : 13, weight: .medium))
            .foregroundStyle(level == 0 || selected ? LL.ink : LL.muted)
            .lineLimit(1)
            .padding(.leading, 9 + CGFloat(max(0, level - 1)) * 14)
            .padding(.trailing, 9)
            .frame(maxWidth: .infinity, minHeight: level == 0 ? 32 : 27, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 8)
                    .fill(dropTarget ? LL.emberSoft : selected ? LL.card : hovered ? LL.select : .clear)
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? LL.hairline : .clear))
            }
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .padding(.bottom, level == 0 ? 2 : 0)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// An icon, a title and a count, as in LahLah OPC's sidebar.
struct LLNavLabel: View {
    var title: String
    var icon: String
    var count = 0
    var selected = false

    var body: some View {
        HStack(spacing: 9) {
            LLIcon(icon).foregroundStyle(selected ? LL.emberInk : LL.ink)
            Text(title)
            Spacer(minLength: 0)
            LLNavCount(count)
        }
    }
}

struct LLNavCount: View {
    var count: Int
    init(_ count: Int) { self.count = count }

    var body: some View {
        if count > 0 {
            Text(String(count)).font(.ll(size: 12).monospacedDigit()).foregroundStyle(LL.muted)
        }
    }
}

/// Turns off the system's blue selection in the list this sits behind: the rows draw their own.
struct PlainListSelection: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Finder() }
    func updateNSView(_ view: NSView, context: Context) { (view as? Finder)?.apply() }

    private final class Finder: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        func apply() {
            DispatchQueue.main.async { [weak self] in
                var parent = self?.superview
                while let view = parent {
                    if let table = Finder.table(in: view) {
                        table.selectionHighlightStyle = .none
                        #if DEBUG
                        // `-debugSidebarEnd YES`: scrolled to the last row (pictures).
                        if UserDefaults.standard.bool(forKey: "debugSidebarEnd") {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { table.scrollRowToVisible(table.numberOfRows - 1) }
                        }
                        #endif
                        return
                    }
                    parent = view.superview
                }
            }
        }

        private static func table(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            for child in view.subviews { if let found = table(in: child) { return found } }
            return nil
        }
    }
}

// MARK: Pages

/// A quiet round icon button at the end of a row.
struct LLIconButton: View {
    var icon: String
    var label: String
    var action: () -> Void

    init(_ icon: String, _ label: String, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            LLIcon(icon, size: 15).foregroundStyle(LL.ink).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// LahLah OPC's red Delete button.
struct LLDeleteButton: View {
    var title = "Delete"
    var label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.ll(size: 12, weight: .medium))
                .foregroundStyle(LL.danger)
                .lineLimit(1).fixedSize()
                .padding(.horizontal, 9)
                .frame(minHeight: 27)
                .background(LL.card, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(LL.hairlineStrong))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

struct LLTag: View {
    var text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.ll(size: 11, weight: .semibold)).foregroundStyle(LL.muted)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(LL.select, in: Capsule())
    }
}

/// The round grey disc at the start of a member's or a job's row.
struct LLDisc: View {
    var icon: String
    var body: some View {
        LLIcon(icon).foregroundStyle(LL.ink).frame(width: 30, height: 30).background(LL.select, in: Circle())
    }
}

extension View {
    /// A white card of rows with a hairline, as LahLah OPC's lists.
    func llRows() -> some View {
        background(LL.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
    }
}
