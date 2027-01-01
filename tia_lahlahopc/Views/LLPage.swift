import SwiftUI

// The frame every page of LahLah OPC has: a bold title in the page itself with the page's tools at the
// right, then the contents on the grey ground, 20 points from the edges.

struct LLPageHeader<Trailing: View>: View {
    var title: String
    var subtitle = ""
    @ViewBuilder var trailing: Trailing

    var body: some View {
        // The tools go under the title when the page is narrow.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                name
                Spacer(minLength: 12)
                HStack(spacing: 10) { trailing }
            }
            VStack(alignment: .leading, spacing: 8) {
                name
                WFFlow(spacing: 10) { trailing }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 32)
        .padding(.init(top: 12, leading: 20, bottom: 10, trailing: 20))
    }

    private var name: some View {
        HStack(spacing: 10) {
            Text(title).font(.ll(.title)).foregroundStyle(LL.ink).lineLimit(1).accessibilityAddTraits(.isHeader)
            if !subtitle.isEmpty { Text(subtitle).font(.ll(size: 13)).foregroundStyle(LL.muted).lineLimit(1).padding(.top, 4) }
        }
    }
}

/// The name of a field above its box, as in LahLah OPC's forms.
struct LLField<Control: View>: View {
    var title: String
    @ViewBuilder var control: Control

    init(_ title: String, @ViewBuilder control: () -> Control) {
        self.title = title
        self.control = control()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.ll(size: 13, weight: .medium)).foregroundStyle(LL.ink).accessibilityHidden(true)
            control
        }
    }
}

extension View {
    /// This view as a page of its own, under its title.
    func llPage<Trailing: View>(_ title: String, subtitle: String = "", @ViewBuilder trailing: () -> Trailing = { EmptyView() }) -> some View {
        VStack(spacing: 0) {
            LLPageHeader(title: title, subtitle: subtitle, trailing: trailing)
            frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.bg)
    }
}

/// LahLah OPC's `.search`.
struct LLSearchField: View {
    var prompt: String
    @Binding var text: String
    /// Counted up to put the cursor in the field (⌘F).
    var focusRequest = 0
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            LLIcon("search", size: 14).foregroundStyle(LL.muted)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(.ll(size: 13)).focused($focused).onExitCommand { text = "" }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(LL.muted) }
                    .buttonStyle(.plain).help("Clear search").accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 9)
        .frame(width: 220, height: 32)
        .onChange(of: focusRequest) { focused = true }
        .background(LL.panel, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(focused ? LL.ember : LL.hairlineStrong, lineWidth: focused ? 2 : 1))
    }
}

/// LahLah OPC's `.field`: a white box with a hairline, ember while it is typed in.
struct LLFieldStyle: TextFieldStyle {
    @FocusState private var focused: Bool

    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .textFieldStyle(.plain)
            .font(.ll(size: 13))
            .focused($focused)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(LL.panel, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(focused ? LL.ember : LL.hairlineStrong, lineWidth: focused ? 2 : 1))
    }
}

/// A setting on one line: what it is at the left, its control at the right.
struct LLRow<Control: View>: View {
    var title: String
    @ViewBuilder var control: Control

    init(_ title: String, @ViewBuilder control: () -> Control) {
        self.title = title
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(title).foregroundStyle(LL.ink).accessibilityHidden(true)
            Spacer(minLength: 0)
            control.labelsHidden().fixedSize()
        }
    }
}

struct LLToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.label.foregroundStyle(LL.ink).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch).controlSize(.small).tint(LL.ember).labelsHidden()
        }
    }
}

/// A form as LahLah OPC draws it: each part's name above a white card, as wide as the page. `columns` puts the
/// parts two beside each other when there is room (Settings).
struct LLFormStyle: FormStyle {
    var columns = false

    func makeBody(configuration: Configuration) -> some View { FormBody(configuration: configuration, columns: columns) }

    private struct FormBody: View {
        let configuration: Configuration
        let columns: Bool
        @State private var width: CGFloat = 0

        var body: some View {
            ScrollView {
                Group(sections: configuration.content) { sections in
                    if columns, width > 980 {
                        HStack(alignment: .top, spacing: 18) {
                            column(sections.enumerated().filter { $0.offset % 2 == 0 }.map(\.element))
                            column(sections.enumerated().filter { $0.offset % 2 == 1 }.map(\.element))
                        }
                    } else {
                        column(Array(sections))
                    }
                }
                .buttonStyle(LLButtonStyle())
                .toggleStyle(LLToggleStyle())
                .textFieldStyle(LLFieldStyle())
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            }
            .font(.ll(.body))
        }

        private func column(_ sections: [SectionConfiguration]) -> some View {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(sections) { section in
                    VStack(alignment: .leading, spacing: 6) {
                        if !section.header.isEmpty { section.header.font(.ll(size: 13, weight: .semibold)).foregroundStyle(LL.ink).accessibilityAddTraits(.isHeader) }
                        VStack(alignment: .leading, spacing: 12) { section.content }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
                        if !section.footer.isEmpty { section.footer.font(.ll(size: 12.5)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

extension FormStyle where Self == LLFormStyle {
    static var ll: LLFormStyle { LLFormStyle() }
    static var llWide: LLFormStyle { LLFormStyle(columns: true) }
}
