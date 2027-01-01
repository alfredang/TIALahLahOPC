import SwiftUI
import SwiftData

/// The two tabs of CEO Appointments, Today and Upcoming (spec section 72): what the CEO has to follow, exactly as
/// CEO Calendar shows it on those days. Both read `MacDiary`, with the calendar's own list and Show completed.
struct MacDiaryList<Row: View>: View {
    @Binding var tab: WFCEODiary.Tab
    /// The page's own row for an item: tick, open, edit, delete.
    @ViewBuilder var row: (PlannerItem) -> Row

    @Query(
        filter: #Predicate<PlannerItem> { ($0.kindRaw == "appointment" || $0.kindRaw == "task") && $0.date != nil },
        sort: \PlannerItem.date
    )
    private var allDated: [PlannerItem]
    @Query(sort: \PlannerList.createdAt) private var allLists: [PlannerList]
    @AppStorage(MacDiary.listKey) private var listID = ""
    @AppStorage(MacDiary.completedKey) private var showCompleted = true
    @AppStorage("ownerName") private var ownerName = "Alfred"

    var body: some View {
        let list = MacDiary.shownList(allLists, id: listID)
        let days = MacDiary.days(allDated, ownerName: ownerName, showCompleted: showCompleted, list: list)
        let today = MacDiary.today(days), upcoming = MacDiary.upcoming(days)
        let shown = tab == .today ? (today.isEmpty ? [] : [MacDiary.Day(day: Calendar.current.startOfDay(for: Date()), items: today)]) : upcoming
        VStack(alignment: .leading, spacing: 0) {
            tabs([.today: today.count, .upcoming: upcoming.reduce(0) { $0 + $1.items.count }])
            Divider()
            if let list {
                Text("Only the list “\(list.name)”, as CEO Calendar is set.")
                    .font(.ll(size: 12)).foregroundStyle(LL.muted).padding(.horizontal, 20).padding(.top, 8)
            }
            if shown.isEmpty {
                Text(tab.empty).foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("appointments.empty")
            } else {
                List {
                    ForEach(shown) { day in
                        Section {
                            ForEach(day.items) { line($0) }
                        } header: {
                            HStack {
                                Text(DaySections.title(for: day.day))
                                if let holiday = SingaporeHolidays.name(on: day.day) { Text(holiday).foregroundStyle(Theme.holidayText) }
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .accessibilityIdentifier("appointments.list.\(tab.rawValue)")
            }
        }
    }

    /// Drawn as the tabs of Company Setting, each with its count.
    private func tabs(_ counts: [WFCEODiary.Tab: Int]) -> some View {
        HStack(spacing: 4) {
            ForEach(WFCEODiary.Tab.allCases, id: \.self) { item in
                let on = item == tab
                Button { tab = item } label: {
                    Text(WFCEODiary.label(item, count: counts[item] ?? 0)).font(.ll(size: 13.5, weight: .semibold)).foregroundStyle(on ? LL.ink : LL.muted)
                        .monospacedDigit()
                        .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 9)
                        .overlay(alignment: .bottom) { if on { Capsule().fill(LL.ember).frame(height: 2.5).padding(.horizontal, 10) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("appointments.tab.\(item.rawValue)")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
    }

    /// A task is marked as a task; an appointment keeps the same place empty, so the rows line up.
    private func line(_ item: PlannerItem) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Group {
                if item.kind == .task {
                    Text("Task").font(.ll(size: 11, weight: .semibold)).foregroundStyle(LL.muted)
                        .padding(.horizontal, 7).frame(height: 20)
                        .overlay(Capsule().strokeBorder(LL.hairlineStrong))
                } else {
                    Color.clear.frame(height: 20).accessibilityHidden(true)
                }
            }
            .frame(width: 42, alignment: .leading)
            .padding(.top, 3)
            row(item)
        }
    }
}
