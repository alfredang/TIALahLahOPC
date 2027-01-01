import Foundation
import CryptoKit

/// Alerts and reminders from the agents on the CEO's phone (spec section 73). The rules only: which lines of CEO Update
/// are sent, what a notification says, the number on the app's icon and the names that must be the same on the Mac and
/// on the phone. No view, no store and no app object, so `scripts/test-phone-alerts.swift` compiles this file alone.
///
/// The Mac that runs the agents writes one small record for each line. It is a `ReportReply` row, a record type that
/// iCloud has already, so nothing is added to the CloudKit schema:
/// `page` = `WFPhoneAlerts.page`, `source` = the kind, `item` = the workflow, `text` = the sentence, `id` = `id(forLine:)`,
/// `createdAt` = the time of the line. The phone asks iCloud to show a notification when such a record is made.
enum WFPhoneAlerts {
    /// `ReportReply.page` of every such record. No report page has this name, so an older app shows none of them as a reply.
    static let page = "ceo-alerts"
    /// The same three days as the page (`WFCEOPage.keep`).
    static let keep: TimeInterval = 3 * 86_400
    /// A record stays one day longer than its line, so a line that is still on the page is never sent again.
    static let recordKeep: TimeInterval = 4 * 86_400
    static let mostText = 240
    static let mostWorkflow = 80
    /// The words for a run that did not finish. Its error stays on the Mac.
    static let failedText = "It did not finish."

    // MARK: iCloud names (the phone's subscriptions)

    static let container = "iCloud.com.tertiaryinfotech.plannerapp"
    /// The zone and the names SwiftData gives its records in CloudKit.
    static let zone = "com.apple.coredata.cloudkit.zone"
    static let recordType = "CD_ReportReply"
    static let kindField = "CD_source"
    static let workflowField = "CD_item"
    static let textField = "CD_text"
    /// A format with one value and nothing else: the notification shows the record's own words.
    static let format = "%1$@"
    /// On the phone's own notifications, so a press on one opens CEO Update.
    static let category = "agent-alert"
    static let identifierPrefix = "agent-alert-"

    enum Kind: String, CaseIterable {
        case alert = "ceo-alert"
        case reminder = "ceo-reminder"

        var title: String { self == .alert ? "Alert" : "Reminder" }
        var subscription: String { "agent-alerts-" + (self == .alert ? "risk" : "schedule") }

        /// The section a line is in on the phone (`WFCEOPage.home`): `risk` is Alerts, `schedule` is Reminders.
        /// An opportunity is not sent.
        init?(section: String?) {
            switch section {
            case "risk": self = .alert
            case "schedule": self = .reminder
            default: return nil
            }
        }
    }

    /// One line of CEO Update, as far as this rule needs it.
    struct Said: Equatable {
        var id: String
        var at: Date
        /// The one section it is in: `risk`, `opportunity` or `schedule`. Nil without a topic.
        var section: String?
        /// The sentence. For a run that failed, the name of its workflow.
        var title: String
        /// The workflow. For a run that failed, the agent.
        var source: String
        var failed = false
    }

    /// One notification, and the record that carries it.
    struct Note: Equatable, Identifiable {
        /// A UUID as text: the record's `id`.
        var id: String
        var kind: Kind
        var workflow: String
        var text: String
        var at: Date

        var title: String { kind.title }
        var identifier: String { identifierPrefix + id.lowercased() }
    }

    /// The record's id for a line: the first 16 bytes of SHA-256 of `ceo-alert:` and the line's id, as a UUID.
    /// The same line has the same record on every start of the Mac.
    static func id(forLine line: String) -> String {
        let bytes = Array(SHA256.hash(data: Data(("ceo-alert:" + line).utf8)).prefix(16))
        let hex = bytes.map { String(format: "%02X", $0) }.joined()
        let cut = [0, 8, 12, 16, 20, 32]
        return zip(cut, cut.dropFirst()).map { from, to in
            String(hex[hex.index(hex.startIndex, offsetBy: from)..<hex.index(hex.startIndex, offsetBy: to)])
        }.joined(separator: "-")
    }

    /// One line of text without line breaks, cut at a length with "…".
    static func short(_ text: String, _ most: Int) -> String {
        let one = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        return one.count > most ? String(one.prefix(most - 1)) + "…" : one
    }

    /// What a line says on the phone. Nil for an opportunity, a line without a topic and a line without words.
    static func note(_ said: Said) -> Note? {
        guard let kind = Kind(section: said.section) else { return nil }
        let workflow = short(said.failed ? said.title : said.source, mostWorkflow)
        let text = said.failed ? failedText : short(said.title, mostText)
        guard !text.isEmpty else { return nil }
        return Note(id: id(forLine: said.id), kind: kind, workflow: workflow, text: text, at: said.at)
    }

    /// The Mac: the notifications to send now, the oldest first. `sent` is what the records say was sent before;
    /// `since` is when this Mac began to send, so the lines that were on the page before that are left alone.
    static func fresh(_ lines: [Said], sent: [Note], since: Date, now: Date) -> [Note] {
        var ids = Set(sent.map { $0.id.uppercased() })
        var said = Set(sent.map(key))
        var out: [Note] = []
        for (_, line) in lines.enumerated().sorted(by: { $0.element.at != $1.element.at ? $0.element.at < $1.element.at : $0.offset < $1.offset }) {
            guard line.at >= since, line.at <= now, now.timeIntervalSince(line.at) < keep, let one = note(line) else { continue }
            // Each line once, and each sentence once while its record is kept.
            guard ids.insert(one.id.uppercased()).inserted, said.insert(key(one)).inserted else { continue }
            out.append(one)
        }
        return out
    }

    /// The sentence of a kind, whatever its capitals. For a run that failed, its workflow.
    private static func key(_ note: Note) -> String {
        note.kind.rawValue + "|" + (note.text == failedText ? note.workflow + " " : "") + note.text.lowercased()
    }

    /// The Mac: the records to remove. Their lines left the page a day ago.
    static func expired(_ sent: [Note], now: Date) -> [Note] {
        sent.filter { now.timeIntervalSince($0.at) >= recordKeep }
    }

    /// A record read back. Nil for a reply of the owner, which is the same kind of record.
    static func note(id: String, page: String, source: String, item: String, text: String, at: Date) -> Note? {
        guard page == WFPhoneAlerts.page, let kind = Kind(rawValue: source), !text.isEmpty else { return nil }
        return Note(id: id, kind: kind, workflow: item, text: text, at: at)
    }

    /// True for a record of this kind: it is no reply, so it never goes to the agents' replies.
    static func isAlert(source: String) -> Bool { Kind(rawValue: source) != nil }

    /// The phone: the ones that still count, the oldest first. Nothing older than the three days the page shows.
    static func current(_ notes: [Note], now: Date) -> [Note] {
        notes.filter { now.timeIntervalSince($0.at) < keep }.sorted { $0.at != $1.at ? $0.at < $1.at : $0.id < $1.id }
    }

    /// The phone: the number on the app's icon. Opening CEO Update puts every id in `seen`.
    static func badge(_ notes: [Note], seen: Set<String>, now: Date) -> Int {
        current(notes, now: now).filter { !seen.contains($0.id.lowercased()) }.count
    }

    /// The phone, when iCloud does not show the notifications for it: the ones to show itself. `told` is what it has
    /// shown; what the CEO has seen on the page is not shown after that.
    static func toPost(_ notes: [Note], told: Set<String>, seen: Set<String>, now: Date) -> [Note] {
        current(notes, now: now).filter { !told.contains($0.id.lowercased()) && !seen.contains($0.id.lowercased()) }
    }

    /// The ids to remember: only those whose record is still there, so the lists do not grow.
    static func kept(_ ids: Set<String>, notes: [Note]) -> Set<String> {
        ids.intersection(Set(notes.map { $0.id.lowercased() }))
    }

    /// Which of the two ways is in use, in words for Settings.
    enum Route: String {
        /// iCloud shows them, also while the app is closed.
        case cloud = "on"
        /// The app shows them when iOS lets it run.
        case device = ""
        case off

        static func help(enabled: Bool, allowed: Bool, route: Route) -> String {
            if !enabled { return "Off. CEO Update still shows them when you open the app." }
            if !allowed { return "Notifications are turned off for LahLah OPC. Turn them on in iOS Settings ▸ Notifications." }
            return route == .cloud
                ? "Each alert and reminder from your agents comes as a notification, also while the app is closed."
                : "Each alert and reminder from your agents comes as a notification. iCloud is not ready on this phone, so they come when the app is open or running in the background."
        }
    }
}
