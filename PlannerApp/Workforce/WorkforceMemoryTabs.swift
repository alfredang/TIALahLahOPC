import SwiftUI

/// The four parts of a memory as tabs, each with its count, and what the open one is for (spec section 48).
struct WFMemoryTabs: View {
    @Binding var part: WFMemoryNote.Part
    var memory: [WFMemoryNote]

    var body: some View {
        Picker("Part of the memory", selection: $part) {
            ForEach(WFMemoryNote.Part.allCases, id: \.self) { each in
                let count = memory.filter { $0.part == each }.count
                Text(count == 0 ? each.title : "\(each.title) \(count)").tag(each)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityIdentifier("workforce.memory.parts")
        Text(part.about).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
