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

// MARK: Rules for the memory (spec section 56)

/// Keep on an entry: it is then never deleted by age, and no agent can change it.
struct WFKeepButton: View {
    var note: WFMemoryNote
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            // Not a Label: a form on the iPhone gives its icon a column and hides the word.
            HStack(spacing: 5) {
                Image(systemName: note.keep ? "bookmark.fill" : "bookmark")
                Text(note.keep ? "Kept" : "Keep")
            }
                .font(.ll(size: 12, weight: .medium))
                .foregroundStyle(note.keep ? Theme.accent : Theme.secondaryText)
                .padding(.horizontal, 9).frame(minHeight: 27)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(note.keep ? Theme.accent : Theme.faintText.opacity(0.4)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).fixedSize()
        .accessibilityLabel(note.keep ? "Kept" : "Keep this entry")
        .accessibilityAddTraits(note.keep ? .isSelected : [])
        .help(note.keep ? "Kept: not deleted by age, and no agent can change it. Press to let it go by age again." : "Keep this entry for good")
    }
}

/// Under an entry: who saved it and when, and when it goes if that is soon.
struct WFMemoryFrom: View {
    var note: WFMemoryNote
    /// The time that holds for this memory.
    var months: Int

    private func day(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .omitted) }

    var body: some View {
        let from = note.by.isEmpty ? "You" : "Saved by \(note.by)"
        let saved = note.isUndated ? from : "\(from) · \(day(note.at))"
        Group {
            if let end = WFMemoryRules.goesSoon(note, months: months) {
                Text("\(saved) · ") + Text("Goes on \(day(end))").foregroundStyle(Theme.accent).fontWeight(.semibold)
            } else {
                Text(saved)
            }
        }
        .font(.ll(.caption)).foregroundStyle(Theme.faintText)
    }
}

/// How long entries are kept, and the CEO's own rules: for the company, or for one agent (`memberId`).
struct WFMemoryRulesFields: View {
    @Environment(Workforce.self) private var workforce
    var memberId: String?
    @State private var text = ""
    /// A shorter time that deletes entries at once is asked first.
    @State private var asking: Shorter?

    private struct Shorter: Equatable {
        var months: Int?
        var gone: Int
    }

    /// The company's rule in an agent's menu.
    private static let company = -1

    static func entries(_ count: Int) -> String { count == 1 ? "1 entry" : "\(count) entries" }

    private var doc: WorkforceDoc { workforce.store.doc }
    private var rules: WFMemoryRules { memberId == nil ? doc.memoryRules : doc.member(memberId)?.memoryRules ?? WFMemoryRules() }

    var body: some View {
        let chosen = memberId == nil ? doc.memoryMonths : rules.months ?? Self.company
        let choices = Set(WFMemoryRules.choices + (chosen == Self.company ? [] : [chosen])).sorted()
        Picker("Delete old entries after", selection: Binding(get: { asking.map { $0.months ?? Self.company } ?? chosen }, set: pick)) {
            if memberId != nil { Text("The company's rule (\(doc.memoryMonths == 0 ? "never" : WFMemoryRules.words(doc.memoryMonths)))").tag(Self.company) }
            ForEach(choices, id: \.self) { Text(WFMemoryRules.words($0)).tag($0) }
        }
        .accessibilityIdentifier("workforce.memory.months")
        if let asking {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(Self.entries(asking.gone)) \(asking.gone == 1 ? "is" : "are") older than \(WFMemoryRules.words(asking.months ?? doc.memoryMonths)). \(asking.gone == 1 ? "It is" : "They are") deleted now, and this cannot be undone.")
                    .foregroundStyle(Theme.calendarMissed).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Delete \(Self.entries(asking.gone))") { set(asking.months); self.asking = nil }.llButton(prominent: true)
                    Button("Cancel") { self.asking = nil }.llButton()
                }
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("workforce.memory.warning")
        }
        VStack(alignment: .leading, spacing: 6) {
            Text(memberId == nil ? "Your own rules for the memory" : "Rules for this agent's memory")
            TextField("Rules", text: $text, prompt: Text(memberId == nil ? "e.g. Save decisions with their reason. Never save a customer's phone number."
                                                        : "e.g. Keep what customers told you about prices. Do not note small talk."), axis: .vertical)
                .labelsHidden().lineLimit(2...6)
                .accessibilityIdentifier("workforce.memory.rules")
            if WFMemoryRules.clean(text) != rules.text {
                Button("Save rules") { workforce.store.setMemoryRules(for: memberId) { $0.text = WFMemoryRules.clean(text) } }.llButton(prominent: true)
            }
        }
        .onAppear { text = rules.text }
        .onChange(of: rules.text) { _, now in text = now }
    }

    private func pick(_ choice: Int) {
        let months = choice == Self.company ? nil : choice
        let gone = doc.memoryGone(withMonths: months, for: memberId)
        if gone > 0 { asking = Shorter(months: months, gone: gone) } else { asking = nil; set(months) }
    }

    private func set(_ months: Int?) { workforce.store.setMemoryRules(for: memberId) { $0.months = months } }
}

/// An agent's rules, folded: most agents follow the company's.
struct WFAgentMemoryRules: View {
    @Environment(Workforce.self) private var workforce
    var memberId: String
    @State private var open = false

    var body: some View {
        if let member = workforce.store.doc.member(memberId), member.isAgent {
            DisclosureGroup(isExpanded: $open) {
                WFMemoryRulesFields(memberId: memberId)
            } label: {
                let months = workforce.store.doc.memoryMonths(of: member)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Rules for this memory")
                    Text((member.memoryRules.months == nil ? "The company's rule: " : "") + (months == 0 ? "never deleted by age" : "deleted after \(WFMemoryRules.words(months))")
                         + (member.memoryRules.text.isEmpty ? "" : ", and your own rules"))
                        .font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
                }
            }
            .accessibilityIdentifier("workforce.memory.agentRules")
        }
    }
}
