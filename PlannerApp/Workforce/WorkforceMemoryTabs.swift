import SwiftUI

/// The four parts of a memory as tabs, each with its count, and what the open one is for (spec section 48).
struct WFMemoryTabs: View {
    @Binding var part: WFMemoryNote.Part
    var memory: [WFMemoryNote]

    private func count(_ each: WFMemoryNote.Part) -> Int { memory.filter { $0.part == each }.count }

    var body: some View {
        tabs
        Text(about).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    #if os(macOS)
    private var about: String { part.about }

    private var tabs: some View {
        Picker("Part of the memory", selection: $part) {
            ForEach(WFMemoryNote.Part.allCases, id: \.self) { each in
                Text(count(each) == 0 ? each.title : "\(each.title) \(count(each))").tag(each)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityIdentifier("workforce.memory.parts")
    }
    #else
    // Only the names fit a phone's width, so there the count is in the line under the tabs.
    private var about: String { count(part) == 0 ? part.about : "\(count(part)) saved. \(part.about)" }

    /// Each tab is as wide as its name. A segmented control gives all four the same width, which cuts "Commitments".
    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(WFMemoryNote.Part.allCases, id: \.self) { each in
                Button { part = each } label: {
                    Text(each.title).font(.system(size: 13, weight: each == part ? .semibold : .regular))
                        .lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(Color.primary)
                        .padding(.horizontal, 7).padding(.vertical, 8)
                        .background { if each == part { Capsule().fill(Color(.systemBackground)) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(each == part ? .isSelected : [])
                .accessibilityIdentifier("workforce.memory.part.\(each.rawValue)")
                if each != WFMemoryNote.Part.allCases.last { Spacer(minLength: 0) }
            }
        }
        .padding(2)
        .background(Color(.tertiarySystemFill), in: Capsule())
    }
    #endif
}
