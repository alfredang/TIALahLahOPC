// Tests for the planner backup: an in-memory store, so nothing real is touched or synced.
// Run: xcrun swiftc -D DEBUG -parse-as-library PlannerApp/Models/{PlannerItem,PlannerList,FollowUpActions,PageLink,AppointmentComments}.swift PlannerApp/Services/SmartParser.swift tia_lahlahopc/Services/{ATOStatus,PlannerBackup}.swift scripts/test-planner-backup.swift -o /tmp/planner-backup-tests && /tmp/planner-backup-tests
import Foundation
import SwiftData

@main
@MainActor
struct PlannerBackupTests {
    static var failures = 0

    static func check(_ condition: Bool, _ label: String) {
        print("\(condition ? "PASS" : "FAIL"): \(label)")
        if !condition { failures += 1 }
    }

    static func store() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return ModelContext(try ModelContainer(for: PlannerItem.self, PlannerList.self, configurations: config))
    }

    static func main() throws {
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        let old = try store()
        let work = PlannerList(name: "Work"), client = PlannerList(name: "Client A", parent: work)
        client.isPinned = true
        old.insert(work); old.insert(client)
        let call = PlannerItem(title: "Call", notes: "Bring the plan", kind: .appointment, date: day)
        call.calendarEventID = "secret-link"; call.assignedTo = "Sam"; call.priority = .high
        let idea = PlannerItem(title: "Idea", kind: .idea), done = PlannerItem(title: "Done")
        done.isDone = true; done.isArchived = true; done.completedAt = day
        for item in [call, idea, done] { old.insert(item) }
        call.list = client
        try old.save()

        let data = try PlannerBackup(context: old).data()
        check(!String(decoding: data, as: UTF8.self).contains("secret-link"), "calendar links stay out of the file")
        let backup = try PlannerBackup(data: data)

        // Into an empty planner: everything comes back.
        let empty = try store()
        check(try backup.missing(in: empty) == .init(lists: 2, items: 3, alreadyThere: 0), "says what would be added")
        check(try empty.fetch(FetchDescriptor<PlannerItem>()).isEmpty, "and adds nothing yet")
        check(try backup.restore(into: empty) == .init(lists: 2, items: 3, alreadyThere: 0), "restores all of it")
        let items = try empty.fetch(FetchDescriptor<PlannerItem>())
        let back = items.first { $0.title == "Call" }
        check(back?.id == call.id && back?.notes == "Bring the plan" && back?.date == day && back?.assignedTo == "Sam" && back?.priority == .high && back?.kind == .appointment, "an appointment keeps its details")
        check(back?.list?.name == "Client A" && back?.list?.parent?.name == "Work" && back?.list?.isPinned == true, "in its sub-list")
        check(items.contains { $0.kind == .idea } && items.contains { $0.isArchived && $0.isDone && $0.completedAt == day }, "ideas and archived items too")
        check(try backup.restore(into: empty) == .init(lists: 0, items: 0, alreadyThere: 3), "a second restore adds nothing")

        // Into a planner that has moved on: what is there now is left alone.
        let live = try store()
        let otherWork = PlannerList(name: "work"), changed = PlannerItem(title: "Call Sam instead", kind: .task)
        changed.id = call.id
        let newer = PlannerItem(title: "Newer")
        live.insert(otherWork); live.insert(changed); live.insert(newer)
        try live.save()
        check(try backup.restore(into: live) == .init(lists: 1, items: 2, alreadyThere: 1), "adds only what is missing")
        check(changed.title == "Call Sam instead" && changed.date == nil && changed.kind == .task, "a changed item keeps its changes")
        let lists = try live.fetch(FetchDescriptor<PlannerList>())
        check(lists.count == 2 && lists.first { $0.name == "Client A" }?.parent === otherWork, "a list made again is used, not doubled")
        check(try live.fetch(FetchDescriptor<PlannerItem>()).contains { $0.title == "Newer" }, "newer items stay")

        // The same appointment, brought in again by calendar sync under another id.
        let synced = try store()
        synced.insert(PlannerItem(title: "call ", kind: .appointment, date: day))
        try synced.save()
        check(try backup.restore(into: synced).items == 2, "an appointment that is there under another id is not doubled")

        // Lists that point at each other must not hang or nest in a circle.
        var loop = backup
        loop.items = []
        let a = UUID(), b = UUID()
        loop.lists = [.init(id: a, name: "A", createdAt: day, sortOrder: 0, isPinned: false, parent: b), .init(id: b, name: "B", createdAt: day, sortOrder: 0, isPinned: false, parent: a)]
        let looped = try store()
        check(try loop.restore(into: looped).lists == 2, "a circle of lists is still read")
        check(try looped.fetch(FetchDescriptor<PlannerList>()).contains { $0.parent == nil }, "and is broken open")

        for text in ["", "[]", "{\"version\":1,\"items\":[],\"lists\":[]}", "{\"kind\":\"lahlah.workforce/1\"}"] {
            check((try? PlannerBackup(data: Data(text.utf8))) == nil, "refuses \(text.isEmpty ? "an empty file" : text)")
        }

        print(failures == 0 ? "All tests passed." : "\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
