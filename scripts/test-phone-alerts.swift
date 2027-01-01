// Spec section 73: alerts and reminders from the agents on the CEO's phone. Which lines are sent, what a notification
// says, the number on the icon and the names the Mac and the phone share. No simulator.
// Run: xcrun swiftc -parse-as-library PlannerApp/Workforce/WorkforcePhoneAlerts.swift scripts/test-phone-alerts.swift -o /tmp/lahlah-phone-alerts-tests && /tmp/lahlah-phone-alerts-tests
import Foundation

@main
struct PhoneAlertsTests {
    static var failed = 0, passed = 0
    static func check(_ ok: Bool, _ what: String) {
        if ok { passed += 1 } else { failed += 1; print("FAIL: \(what)") }
    }

    static func main() {
        typealias A = WFPhoneAlerts
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3_600) }
        let start = ago(100)
        func said(_ id: String, _ hours: Double, _ section: String?, _ title: String, source: String = "Email and calendar", failed: Bool = false) -> A.Said {
            A.Said(id: id, at: ago(hours), section: section, title: title, source: source, failed: failed)
        }

        // What a line says.
        let hall = said("r1", 2, "risk", "The hall is not confirmed; call the venue today.")
        let tasting = said("r2", 1, "schedule", "The tasting is on Saturday and is not in the calendar; add it.")
        let lead = said("r3", 1, "opportunity", "An office wants a weekly delivery for 40 people; send a price by Friday.")
        check(A.note(hall)?.title == "Alert" && A.note(hall)?.workflow == "Email and calendar" && A.note(hall)?.text == "The hall is not confirmed; call the venue today.", "a risk is an Alert with the workflow and the sentence")
        check(A.note(tasting)?.title == "Reminder" && A.note(tasting)?.kind == .reminder, "a schedule line is a Reminder")
        check(A.note(lead) == nil, "an opportunity is not sent")
        check(A.note(said("r4", 1, nil, "An answer to a task")) == nil, "a line without a topic is not sent")
        check(A.note(said("r5", 1, "risk", "  \n ")) == nil, "a line without words is not sent")
        let broke = A.note(said("r6", 1, "risk", "Morning brief", source: "Atlas", failed: true))
        check(broke?.title == "Alert" && broke?.workflow == "Morning brief" && broke?.text == "It did not finish.", "a run that failed: the workflow's name and 'It did not finish.', never its error")
        let long = A.note(said("r7", 1, "risk", String(repeating: "word ", count: 80)))
        check(long?.text.count == 240 && long?.text.hasSuffix("…") == true, "a long sentence is cut at 240 characters")
        check(A.note(said("r8", 1, "risk", "One\nline\t here"))?.text == "One line here", "line breaks become spaces")

        // The record's id.
        check(A.id(forLine: "run-1") == "656CA0DE-1FB0-BF6F-BEBE-89724CD0774C" && UUID(uuidString: A.id(forLine: "run-1")) != nil, "the id of a record is a UUID made of SHA-256")
        check(A.id(forLine: "run-1") == A.id(forLine: "run-1") && A.id(forLine: "run-1") != A.id(forLine: "run-1#2"), "the same line has the same id, another line another")
        check(A.note(hall)?.identifier == "agent-alert-" + A.id(forLine: "r1").lowercased(), "the identifier of a notification is made of the record's id")

        // The Mac: what is sent now.
        let first = A.fresh([lead, tasting, hall], sent: [], since: start, now: now)
        check(first.map(\.kind) == [.alert, .reminder] && first.map(\.at) == [ago(2), ago(1)], "two of three lines are sent, the oldest first")
        check(A.fresh([lead, tasting, hall], sent: first, since: start, now: now).isEmpty, "each line once: nothing is sent again")
        check(A.fresh([hall], sent: [], since: start, now: now) == A.fresh([hall], sent: [], since: start, now: now.addingTimeInterval(1)), "after a restart the same line gives the same record")
        let again = said("r9", 0.5, "risk", "THE HALL IS NOT CONFIRMED; call the venue today.")
        check(A.fresh([again, hall], sent: [], since: start, now: now).count == 1, "the same sentence from two runs is sent once")
        check(A.fresh([again], sent: first, since: start, now: now).isEmpty, "the same sentence is not sent again while its record is kept")
        check(A.fresh([said("r10", 0.5, "schedule", "The hall is not confirmed; call the venue today.")], sent: first, since: start, now: now).count == 1, "the same words as a reminder are another notification")
        check(A.fresh([said("old", 73, "risk", "An old alert.")], sent: [], since: start, now: now).isEmpty, "nothing older than three days is sent")
        check(A.fresh([said("edge", 71.9, "risk", "Almost old.")], sent: [], since: start, now: now).count == 1, "a line of 71.9 hours is still sent")
        check(A.fresh([hall, tasting], sent: [], since: ago(1.5), now: now).map(\.kind) == [.reminder], "a line from before this Mac began to send is left alone")
        let two = A.fresh([said("f1", 1, "risk", "Morning brief", source: "Atlas", failed: true), said("f2", 1, "risk", "Opportunity scan", source: "Nova", failed: true)], sent: [], since: start, now: now)
        check(two.count == 2, "two workflows that failed are two alerts")
        check(A.fresh([said("f3", 0.5, "risk", "Morning brief", source: "Atlas", failed: true)], sent: two, since: start, now: now).isEmpty, "the same workflow failing again is not sent again while its record is kept")

        // The Mac: the records that go.
        let stale = A.Note(id: A.id(forLine: "x"), kind: .alert, workflow: "W", text: "T", at: ago(97))
        let kept = A.Note(id: A.id(forLine: "y"), kind: .alert, workflow: "W", text: "T2", at: ago(95))
        check(A.expired([stale, kept], now: now) == [stale], "a record goes four days after its line")

        // A record read back.
        let row = A.note(id: "AAAAAAAA-0000-0000-0000-000000000001", page: "ceo-alerts", source: "ceo-reminder", item: "Email and calendar", text: "Add the tasting.", at: ago(1))
        check(row?.kind == .reminder && row?.workflow == "Email and calendar", "a record is read back as a reminder")
        check(A.note(id: "AAAAAAAA-0000-0000-0000-000000000002", page: "2027-01-01-oracle-updates.html", source: "iphone", item: "Card", text: "Yes, go ahead.", at: ago(1)) == nil, "a reply of the owner is no alert")
        check(A.isAlert(source: "ceo-alert") && A.isAlert(source: "ceo-reminder") && !A.isAlert(source: "mac") && !A.isAlert(source: "iphone"), "a record of this kind is no reply")

        // The phone: the number on the icon.
        let notes = first + [A.Note(id: A.id(forLine: "z"), kind: .alert, workflow: "W", text: "Old", at: ago(80))]
        check(A.badge(notes, seen: [], now: now) == 2, "the badge counts what is not seen, and nothing older than three days")
        check(A.badge(notes, seen: [first[0].id.lowercased()], now: now) == 1, "one seen: the badge is one less")
        check(A.badge(notes, seen: Set(notes.map { $0.id.lowercased() }), now: now) == 0, "CEO Update was opened: no badge")
        check(A.badge([], seen: ["gone"], now: now) == 0, "no records: no badge")

        // The phone shows them itself.
        check(A.toPost(notes, told: [], seen: [], now: now).map(\.id) == first.map(\.id), "the app shows the two that count, the oldest first")
        check(A.toPost(notes, told: Set(first.map { $0.id.lowercased() }), seen: [], now: now).isEmpty, "each once: what was shown is not shown again")
        check(A.toPost(notes, told: [], seen: [first[1].id.lowercased()], now: now).map(\.id) == [first[0].id], "what the CEO saw on the page is not shown after that")
        check(A.kept(["gone", first[0].id.lowercased()], notes: first) == [first[0].id.lowercased()], "only the ids of records that are still there are remembered")

        // Names the Mac and the phone share.
        check(A.Kind.alert.rawValue == "ceo-alert" && A.Kind.reminder.rawValue == "ceo-reminder" && A.page == "ceo-alerts", "the values in the record")
        check(A.Kind.alert.subscription == "agent-alerts-risk" && A.Kind.reminder.subscription == "agent-alerts-schedule", "the two subscriptions")
        check(A.recordType == "CD_ReportReply" && A.kindField == "CD_source" && A.workflowField == "CD_item" && A.textField == "CD_text" && A.zone == "com.apple.coredata.cloudkit.zone", "the names in iCloud")
        check(A.keep == 3 * 86_400 && A.recordKeep == 4 * 86_400, "three days for a line, four for its record")

        // The help under the switch.
        check(A.Route.help(enabled: true, allowed: true, route: .cloud).contains("also while the app is closed"), "iCloud shows them: also while the app is closed")
        check(A.Route.help(enabled: true, allowed: true, route: .device).contains("iCloud is not ready"), "the app shows them: it says when")
        check(A.Route.help(enabled: true, allowed: false, route: .cloud).contains("turned off"), "notifications not allowed: it says where to turn them on")
        check(A.Route.help(enabled: false, allowed: true, route: .off).hasPrefix("Off."), "the switch is off")

        print(failed == 0 ? "OK: \(passed) checks passed" : "\(failed) FAILED, \(passed) passed")
        exit(failed == 0 ? 0 : 1)
    }
}
