import Charts
import SwiftUI

// The parts of an agent's editor that only show (spec section 61): the shared memories, usage, providers,
// channels and scheduled jobs. The rules are in `WorkforceLive.swift`.

/// The tabs of an agent's editor.
struct WFAgentGroupTabs: View {
    @Binding var group: WFAgentGroup

    var body: some View {
        #if os(iOS)
        // Five names do not fit a phone's width as segments: a row that scrolls.
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(WFAgentGroup.allCases) { item in
                    Button { group = item } label: {
                        Text(item.title).font(.ll(.subheadline, .semibold))
                            .foregroundStyle(group == item ? Color.white : Color.primary)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(group == item ? Theme.accent : Theme.card, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(group == item ? .isSelected : [])
                    .accessibilityIdentifier("workforce.member.group.\(item.rawValue)")
                }
            }
        }
        .accessibilityIdentifier("workforce.member.groups")
        #else
        Picker("Group", selection: $group) {
            ForEach(WFAgentGroup.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityIdentifier("workforce.member.groups")
        #endif
    }
}

/// The count of each part of a memory, and its newest entries.
struct WFMemorySummary: View {
    var memory: [WFMemoryNote]
    var shown: Int

    var body: some View {
        if memory.isEmpty {
            Text("Nothing yet.").foregroundStyle(Theme.secondaryText)
        } else {
            Text(WFMemoryNote.Part.allCases.map { part in "\(part.title) \(memory.filter { $0.part == part }.count)" }.joined(separator: " · "))
                .font(.ll(.footnote)).foregroundStyle(Theme.secondaryText)
            ForEach(Array(memory.suffix(shown).reversed().enumerated()), id: \.offset) { _, note in
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.text).fixedSize(horizontal: false, vertical: true)
                    Text("\(note.part.title) · \(note.at.formatted(date: .abbreviated, time: .omitted))").font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
                }
            }
        }
    }
}

/// Company memory and Project memory, read only.
struct WFSharedMemorySections: View {
    @Environment(Workforce.self) private var workforce
    var member: WFMember

    var body: some View {
        let doc = workforce.store.doc
        Section {
            WFMemorySummary(memory: doc.ceo?.memory ?? [], shown: 5)
        } header: { Text("Company memory") } footer: {
            Text("Shared by every agent of the company. Change it in Company ▸ Memory.")
        }
        .accessibilityIdentifier("workforce.member.companyMemory")
        Section {
            let projects = doc.projects(of: member).filter { !$0.archived }
            if projects.isEmpty { Text("Not in a project yet.").foregroundStyle(Theme.secondaryText) }
            ForEach(projects) { project in
                DisclosureGroup {
                    WFMemorySummary(memory: project.memory, shown: 3)
                } label: {
                    HStack {
                        Text(project.name)
                        Spacer()
                        Text("\(project.memory.count) entr\(project.memory.count == 1 ? "y" : "ies")").font(.ll(.caption)).foregroundStyle(Theme.secondaryText)
                    }
                }
            }
        } header: { Text("Project memory") } footer: {
            Text("Shared by the members of each project this agent is in.")
        }
        .accessibilityIdentifier("workforce.member.projectMemory")
    }
}

/// Tokens by day and by agent.
struct WFUsageSection: View {
    @Environment(Workforce.self) private var workforce
    var member: WFMember
    @State private var all = false

    private static let colors: [Color] = [Theme.accent, .blue, .green, .purple, .orange, .gray]

    var body: some View {
        let runs = workforce.store.runs
        let days = WFUsage.byDay(runs, member: all ? nil : member.id)
        let slices = WFUsage.byAgent(runs) { run in workforce.store.doc.member(run.memberId)?.displayName ?? run.memberName }
        Section {
            Picker("Show", selection: $all) {
                Text("This agent").tag(false)
                Text("All agents").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("workforce.member.usage.who")
            Chart(days, id: \.day) { day in
                BarMark(x: .value("Day", day.day, unit: .day), y: .value("Tokens", day.tokens))
                    .foregroundStyle(Theme.accent)
            }
            .chartYAxis { AxisMarks { value in
                AxisGridLine()
                AxisValueLabel { if let tokens = value.as(Int.self) { Text(WFUsage.short(tokens)) } }
            } }
            .chartXAxis { AxisMarks(values: .stride(by: .day, count: 2)) { _ in
                AxisValueLabel(format: .dateTime.day().month(.abbreviated))
            } }
            .frame(height: 150)
            .accessibilityLabel("Tokens for each of the last \(WFUsage.days) days")
            .accessibilityIdentifier("workforce.member.usage.days")
            Text(WFUsage.total(days)).font(.ll(.callout, .medium)).accessibilityIdentifier("workforce.member.usage.total")
            if !slices.isEmpty {
                HStack(alignment: .center, spacing: 18) {
                    Chart(Array(slices.enumerated()), id: \.offset) { index, slice in
                        SectorMark(angle: .value("Tokens", slice.tokens), innerRadius: .ratio(0.55), angularInset: 1)
                            .foregroundStyle(Self.colors[index % Self.colors.count])
                    }
                    .frame(width: 120, height: 120)
                    .accessibilityLabel("Tokens by agent")
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(slices.enumerated()), id: \.offset) { index, slice in
                            HStack(spacing: 6) {
                                Circle().fill(Self.colors[index % Self.colors.count]).frame(width: 8, height: 8)
                                Text(slice.name).font(.ll(.footnote, slice.id == member.id ? .semibold : .regular))
                                Spacer(minLength: 8)
                                Text(WFUsage.short(slice.tokens)).font(.ll(.footnote)).foregroundStyle(Theme.secondaryText)
                            }
                        }
                    }
                }
                .accessibilityIdentifier("workforce.member.usage.agents")
            }
        } header: { Text("Usage") } footer: {
            Text("On this device: tokens in and out, as the model reported them, for the last \(WFUsage.days) days. Work on a subscription counts towards the plan's limits.")
        }
    }
}

/// Every subscription and every API provider, read only.
struct WFProvidersSection: View {
    @Environment(Workforce.self) private var workforce
    @State private var subscriptions: [WFFactLine] = []

    var body: some View {
        Section {
            ForEach(subscriptions) { WFFactLineRow(line: $0) }
            ForEach(WFProvider.allCases) { provider in
                let saved = !workforce.store.secrets.secret(WFSecretKey.provider(provider)).isEmpty
                WFFactLineRow(line: WFFactLine(id: provider.rawValue, title: provider.title, detail: "API key", state: saved ? "Key saved" : "No key", isOn: saved))
            }
        } header: { Text("Providers") } footer: {
            Text("Change them in \(WFPlace.settings) ▸ AI models\(subscriptions.isEmpty ? "" : " and \(WFPlace.settings) ▸ AI subscriptions").")
        }
        .accessibilityIdentifier("workforce.member.providers")
        .task { subscriptions = await workforce.localFacts?.subscriptions() ?? [] }
    }
}

/// A read-only row: a title over its detail, and its state at the end.
struct WFFactLineRow: View {
    var line: WFFactLine

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(line.title)
                if !line.detail.isEmpty { Text(line.detail).font(.ll(.caption)).foregroundStyle(Theme.secondaryText) }
            }
            Spacer(minLength: 8)
            if !line.state.isEmpty {
                Text(line.state).font(.ll(.caption)).foregroundStyle(line.isOn ? Theme.accent : Theme.secondaryText).multilineTextAlignment(.trailing)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
