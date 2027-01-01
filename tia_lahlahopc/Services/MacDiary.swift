import Foundation

/// The CEO's diary on this Mac (spec section 72): what each day holds, for CEO Calendar and for CEO Appointments.
/// Both pages ask here, and here asks `WFCEODiary`, so the two always show the same.
enum MacDiary {
    /// The settings of CEO Calendar, which CEO Appointments follows.
    static let listKey = "calendar.list", completedKey = "calendar.showCompleted"

    struct Day: Identifiable {
        var day: Date
        var items: [PlannerItem]
        var id: Date { day }
    }

    /// The owner's own lists: every top-level list without a place of its own in the sidebar. The two empty ones that
    /// older versions made ("Ideas" and "Updates", now pages) are left out.
    @MainActor static func ownLists(_ all: [PlannerList]) -> [PlannerList] {
        let elsewhere = ([MacRootView.projectsRoot] + MacRootView.workforceRoots).map { $0.lowercased() }
        return all.filter { list in
            guard list.parent == nil, !elsewhere.contains(list.name.lowercased()) else { return false }
            let isLeftOver = ["ideas", "updates"].contains(list.name.lowercased()) && (list.items ?? []).isEmpty && (list.children ?? []).isEmpty
            return !isLeftOver
        }
    }

    /// The one list the calendar is narrowed to, or nil for all.
    @MainActor static func shownList(_ all: [PlannerList], id: String) -> PlannerList? { ownLists(all).first { $0.id.uuidString == id } }

    static func entry(_ item: PlannerItem, ownerName: String) -> WFCEODiaryEntry {
        WFCEODiaryEntry(id: item.id.uuidString, title: item.title, isTask: item.kind == .task, date: item.date, isDone: item.isDone,
                     isArchived: item.isArchived, isMine: item.isMine(ownerName: ownerName), list: item.list?.id.uuidString)
    }

    /// Every day that holds something, the earliest first. `items` are tasks and appointments only.
    static func days(_ items: [PlannerItem], ownerName: String, showCompleted: Bool, list: PlannerList?, calendar: Calendar = .current) -> [Day] {
        let work = items.filter(\.isWork)
        let byID = Dictionary(work.map { ($0.id.uuidString, $0) }, uniquingKeysWith: { first, _ in first })
        let lists = list.map { Set($0.subtreeIDs.map(\.uuidString)) }
        return WFCEODiary.days(work.map { entry($0, ownerName: ownerName) }, showCompleted: showCompleted, lists: lists, calendar: calendar)
            .map { Day(day: $0.day, items: $0.ids.compactMap { byID[$0] }) }
    }

    static func today(_ days: [Day], now: Date = Date(), calendar: Calendar = .current) -> [PlannerItem] {
        let start = calendar.startOfDay(for: now)
        return days.first { $0.day == start }?.items ?? []
    }

    static func upcoming(_ days: [Day], now: Date = Date(), calendar: Calendar = .current) -> [Day] {
        let start = calendar.startOfDay(for: now)
        return days.filter { $0.day > start }
    }
}
