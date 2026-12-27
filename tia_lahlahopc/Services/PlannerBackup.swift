import Foundation
import SwiftData

/// A copy of the planner in one JSON file: the lists and every item, archived ones included.
///
/// Restoring only ever adds what is missing. The planner is live in iCloud on all the owner's devices, so
/// a restore never changes, moves or deletes anything that is there now.
struct PlannerBackup: Codable {
    static let currentKind = "lahlah.planner-backup/1"

    struct List: Codable {
        var id: UUID
        var name: String
        var createdAt: Date
        var sortOrder: Int
        var isPinned: Bool
        var parent: UUID?
    }

    struct Item: Codable {
        var id: UUID
        var title: String
        var notes: String
        var kind: String
        var date: Date?
        var isDone: Bool
        var isArchived: Bool
        var list: UUID?
        var createdAt: Date
        var completedAt: Date?
        var sortOrder: Int
        var isPinned: Bool
        var assignedTo: String
        var priority: Int
    }

    struct Restored: Equatable {
        var lists = 0, items = 0, alreadyThere = 0
    }

    enum Problem: LocalizedError {
        case notABackup
        var errorDescription: String? { "That file is not a LahLah OPC planner backup." }
    }

    var kind = PlannerBackup.currentKind
    var savedAt: Date
    var lists: [List]
    var items: [Item]

    /// The planner as it is now. The link to a calendar event is left out: it only means something on the
    /// Mac and account that made it, and calendar sync finds the event again by its title and time.
    @MainActor
    init(context: ModelContext, now: Date = Date()) throws {
        savedAt = now
        lists = try context.fetch(FetchDescriptor<PlannerList>(sortBy: [SortDescriptor(\.createdAt)])).map {
            List(id: $0.id, name: $0.name, createdAt: $0.createdAt, sortOrder: $0.sortOrder, isPinned: $0.isPinned, parent: $0.parent?.id)
        }
        items = try context.fetch(FetchDescriptor<PlannerItem>(sortBy: [SortDescriptor(\.createdAt)])).map {
            Item(id: $0.id, title: $0.title, notes: $0.notes, kind: $0.kindRaw, date: $0.date, isDone: $0.isDone, isArchived: $0.isArchived,
                 list: $0.list?.id, createdAt: $0.createdAt, completedAt: $0.completedAt, sortOrder: $0.sortOrder, isPinned: $0.isPinned,
                 assignedTo: $0.assignedTo, priority: $0.priorityRaw)
        }
    }

    init(data: Data) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let backup = try? decoder.decode(PlannerBackup.self, from: data), backup.kind == Self.currentKind else { throw Problem.notABackup }
        self = backup
    }

    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// What `restore` would add, without adding it.
    @MainActor
    func missing(in context: ModelContext) throws -> Restored {
        let plan = try plan(in: context)
        return Restored(lists: plan.lists.count, items: plan.items.count, alreadyThere: items.count - plan.items.count)
    }

    /// Adds the lists and items that are not in the planner. One save, so a failure adds nothing.
    @MainActor
    @discardableResult
    func restore(into context: ModelContext) throws -> Restored {
        let plan = try plan(in: context)
        var home = plan.home
        for saved in plan.lists {
            let list = PlannerList(name: saved.name)
            list.id = saved.id
            list.createdAt = saved.createdAt
            list.sortOrder = saved.sortOrder
            list.isPinned = saved.isPinned
            context.insert(list)
            home[saved.id] = list
        }
        // Only the lists added here get a parent; a list that is there now stays where it is.
        for saved in plan.lists {
            guard let list = home[saved.id], let parent = saved.parent.flatMap({ home[$0] }), !isInside(parent, list) else { continue }
            list.parent = parent
        }
        for saved in plan.items {
            let item = PlannerItem(title: saved.title, notes: saved.notes, date: saved.date)
            item.id = saved.id
            item.kindRaw = saved.kind
            item.isDone = saved.isDone
            item.isArchived = saved.isArchived
            item.createdAt = saved.createdAt
            item.completedAt = saved.completedAt
            item.sortOrder = saved.sortOrder
            item.isPinned = saved.isPinned
            item.assignedTo = saved.assignedTo
            item.priorityRaw = saved.priority
            context.insert(item)
            item.list = saved.list.flatMap { home[$0] }
        }
        do { try context.save() } catch { context.rollback(); throw error }
        return Restored(lists: plan.lists.count, items: plan.items.count, alreadyThere: items.count - plan.items.count)
    }

    /// The saved lists and items the planner does not have, and where each saved list's items go now.
    @MainActor
    private func plan(in context: ModelContext) throws -> (lists: [List], items: [Item], home: [UUID: PlannerList]) {
        let nowLists = try context.fetch(FetchDescriptor<PlannerList>()), nowItems = try context.fetch(FetchDescriptor<PlannerItem>())
        var home = Dictionary(nowLists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // A list that was made again has another id. Its full path says it is the same one.
        let paths = Dictionary(nowLists.map { (Self.path($0), $0) }, uniquingKeysWith: { first, _ in first })
        let saved = Dictionary(lists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var newLists: [List] = [], seen = Set<UUID>()
        for list in lists where home[list.id] == nil && seen.insert(list.id).inserted {
            if let same = paths[Self.path(list, in: saved)] { home[list.id] = same } else { newLists.append(list) }
        }
        var ids = Set(nowItems.map(\.id))
        // The same entry added again by hand or by calendar sync: same kind, title and time.
        let same = Set(nowItems.map { Self.key($0.kindRaw, $0.title, $0.date) })
        let newItems = items.filter { ids.insert($0.id).inserted && !($0.date != nil && same.contains(Self.key($0.kind, $0.title, $0.date))) }
        return (newLists, newItems, home)
    }

    @MainActor
    private func isInside(_ list: PlannerList, _ other: PlannerList) -> Bool {
        var node: PlannerList? = list
        for _ in 0..<50 {
            guard let current = node else { return false }
            if current === other { return true }
            node = current.parent
        }
        return true
    }

    private static func key(_ kind: String, _ title: String, _ date: Date?) -> String {
        "\(kind)|\(tidy(title))|\(date.map { String(Int($0.timeIntervalSince1970 / 60)) } ?? "")"
    }

    private static func tidy(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    @MainActor
    private static func path(_ list: PlannerList) -> [String] {
        var names: [String] = [], node: PlannerList? = list
        while let current = node, names.count < 50 { names.append(tidy(current.name)); node = current.parent }
        return names
    }

    private static func path(_ list: List, in saved: [UUID: List]) -> [String] {
        var names: [String] = [], node: List? = list
        while let current = node, names.count < 50 { names.append(tidy(current.name)); node = current.parent.flatMap { saved[$0] } }
        return names
    }
}
