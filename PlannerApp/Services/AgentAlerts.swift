#if os(iOS)
import Foundation
import SwiftUI
import SwiftData
import CloudKit
import CoreData
import UIKit
import UserNotifications

/// Alerts and reminders from the agents, as notifications of this app (spec section 73). The rules are `WFPhoneAlerts`.
///
/// The Mac that runs the agents makes one small record for each new Alerts or Reminders line of CEO Update. There are
/// two ways the line becomes a notification here, and only one is in use at a time, so no line shows twice:
///  * **iCloud shows it** (`Route.cloud`). The phone keeps two CloudKit subscriptions, one for alerts and one for
///    reminders. Apple then sends the banner with the badge itself, also while the app is closed or was swiped away.
///  * **The app shows it** (`Route.device`), when the subscriptions cannot be kept (no iCloud, or iCloud said no). The
///    app posts a local notification for each record it has not shown, whenever iOS lets it run: when it is opened and
///    when iCloud wakes it in the background. iOS decides how often that is, and never after the app was swiped away.
///
/// Nothing is written to a log here: the lines are the company's.
@MainActor
@Observable
final class AgentAlerts {
    static let shared = AgentAlerts()

    static let enabledKey = "agentAlerts.enabled"
    private static let seenKey = "agentAlerts.seen"
    private static let toldKey = "agentAlerts.told"
    private static let routeKey = "agentAlerts.route"
    private static let routeAtKey = "agentAlerts.routeAt"
    /// The subscriptions are looked at again once a day: iCloud keeps them, but a reset of the account's data removes them.
    private static let checkEvery: TimeInterval = 86_400
    /// After iCloud said no, it is asked again at the earliest after this.
    private static let retryAfter: TimeInterval = 600

    /// True when the store is mirrored to iCloud. Set by the app as it makes the store.
    static var usesCloud = false

    /// On by default.
    private(set) var enabled: Bool
    private(set) var route: WFPhoneAlerts.Route
    /// Notifications are allowed for this app in iOS Settings.
    private(set) var allowed = false

    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var watching = false
    @ObservationIgnored private var working = false
    @ObservationIgnored private var again = false
    @ObservationIgnored private var triedAt: Date?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var settle: Task<Void, Never>?

    private var defaults: UserDefaults { .standard }

    private init() {
        let defaults = UserDefaults.standard
        // The sample alerts have the same ids in every run: one shown in an earlier run would rightly not show again.
        if Self.isDemo { [Self.seenKey, Self.toldKey].forEach(defaults.removeObject(forKey:)) }
        enabled = defaults.object(forKey: Self.enabledKey) == nil ? true : defaults.bool(forKey: Self.enabledKey)
        route = WFPhoneAlerts.Route(rawValue: defaults.string(forKey: Self.routeKey) ?? "") ?? .device
    }

    /// A sample run shows no notification and asks iCloud nothing, unless it is the check of this page (`-agentAlertsDemo YES`).
    private static let isSample: Bool = {
        #if DEBUG
        return CommandLine.arguments.contains("-seedSampleData")
        #else
        return false
        #endif
    }()
    static let isDemo: Bool = {
        #if DEBUG
        return isSample && CommandLine.arguments.contains("-agentAlertsDemo")
        #else
        return false
        #endif
    }()
    private var quiet: Bool { Self.isSample && !Self.isDemo }

    // MARK: Start

    func start(container: ModelContainer) {
        guard self.container == nil else { return }
        self.container = container
        guard !quiet else { return }
        let center = NotificationCenter.default
        // iCloud brought something in: the Mac may have made a record.
        observers.append(center.addObserver(forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main) { [weak self] note in
            let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event
            guard let event, event.type == .import, event.endDate != nil else { return }
            MainActor.assumeIsolated { self?.soon() }
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.soon() }
        })
        soon()
    }

    /// One look after a burst of changes.
    func soon() {
        guard !quiet else { return }
        settle?.cancel()
        settle = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    // MARK: The switch

    func setEnabled(_ on: Bool) async {
        enabled = on
        defaults.set(on, forKey: Self.enabledKey)
        if on {
            // Asked the way the app's other alerts ask.
            if Self.isDemo {
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            } else {
                await ReminderScheduler.requestAuthorization()
            }
        }
        triedAt = nil
        await refresh()
    }

    // MARK: CEO Update is open

    /// True while the CEO looks at CEO Update. What is there is seen, and the number on the icon goes.
    func watch(_ on: Bool) {
        guard watching != on else { return }
        watching = on
        if on { Task { await refresh() } }
    }

    // MARK: One look

    private func notes() -> [WFPhoneAlerts.Note] {
        guard let container else { return [] }
        let page = WFPhoneAlerts.page
        let rows = (try? container.mainContext.fetch(FetchDescriptor<ReportReply>(predicate: #Predicate { $0.page == page }))) ?? []
        return rows.compactMap { WFPhoneAlerts.note(id: $0.id.uuidString, page: $0.page, source: $0.source, item: $0.item, text: $0.text, at: $0.createdAt) }
    }

    private func ids(_ key: String) -> Set<String> { Set(defaults.stringArray(forKey: key) ?? []) }

    func refresh() async {
        guard container != nil, !quiet else { return }
        guard !working else { again = true; return }
        working = true
        defer {
            working = false
            if again { again = false; soon() }
        }
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        allowed = [.authorized, .provisional, .ephemeral].contains(status)
        await keepRoute()

        let now = Date()
        let notes = notes()
        var seen = ids(Self.seenKey), told = ids(Self.toldKey)
        let all = Set(notes.map { $0.id.lowercased() })
        let sees = watching && UIApplication.shared.applicationState == .active
        if sees { seen.formUnion(all) }

        if enabled, allowed, route != .cloud {
            for note in WFPhoneAlerts.toPost(notes, told: told, seen: seen, now: now) {
                let content = UNMutableNotificationContent()
                content.title = note.title
                content.subtitle = note.workflow
                content.body = note.text
                content.sound = .default
                content.categoryIdentifier = WFPhoneAlerts.category
                content.threadIdentifier = WFPhoneAlerts.category
                // The same identifier for the same line: iOS keeps one.
                if (try? await center.add(UNNotificationRequest(identifier: note.identifier, content: content, trigger: nil))) != nil {
                    told.insert(note.id.lowercased())
                }
            }
        } else if route == .cloud || !enabled {
            // Apple showed these, or the CEO wants none: they are not shown later by the app.
            told.formUnion(all)
        }
        defaults.set(Array(WFPhoneAlerts.kept(seen, notes: notes)).sorted(), forKey: Self.seenKey)
        defaults.set(Array(WFPhoneAlerts.kept(told, notes: notes)).sorted(), forKey: Self.toldKey)

        guard allowed else { return }
        let count = enabled ? WFPhoneAlerts.badge(notes, seen: seen, now: now) : 0
        try? await center.setBadgeCount(count)
        if sees || !enabled {
            let shown = await center.deliveredNotifications().filter { $0.request.content.categoryIdentifier == WFPhoneAlerts.category }
            center.removeDeliveredNotifications(withIdentifiers: shown.map(\.request.identifier))
        }
    }

    // MARK: iCloud shows them

    private var database: CKDatabase { CKContainer(identifier: WFPhoneAlerts.container).privateCloudDatabase }

    private func subscription(_ kind: WFPhoneAlerts.Kind) -> CKQuerySubscription {
        let one = CKQuerySubscription(recordType: WFPhoneAlerts.recordType,
                                      predicate: NSPredicate(format: "%K == %@", WFPhoneAlerts.kindField, kind.rawValue),
                                      subscriptionID: kind.subscription, options: [.firesOnRecordCreation])
        one.zoneID = CKRecordZone.ID(zoneName: WFPhoneAlerts.zone, ownerName: CKCurrentUserDefaultName)
        let info = CKSubscription.NotificationInfo()
        info.title = kind.title
        info.subtitleLocalizationKey = WFPhoneAlerts.format
        info.subtitleLocalizationArgs = [WFPhoneAlerts.workflowField]
        info.alertLocalizationKey = WFPhoneAlerts.format
        info.alertLocalizationArgs = [WFPhoneAlerts.textField]
        info.soundName = "default"
        // iOS adds one to the number on the icon for each one it receives; the app sets the exact number when it runs.
        info.shouldBadge = true
        info.category = WFPhoneAlerts.category
        one.notificationInfo = info
        return one
    }

    /// An error that says nothing about whether iCloud keeps the subscriptions: what was true stays true.
    private static func passes(_ error: Error) -> Bool {
        guard let error = error as? CKError else { return true }
        return [.networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy, .serverResponseLost, .operationCancelled].contains(error.code)
    }

    private func set(_ new: WFPhoneAlerts.Route, checked: Bool = true) {
        route = new
        defaults.set(new.rawValue, forKey: Self.routeKey)
        if checked { defaults.set(Date(), forKey: Self.routeAtKey) }
    }

    /// Makes the subscriptions when the switch is on and removes them when it is off.
    private func keepRoute() async {
        guard Self.usesCloud else { if route != .device { set(.device) }; return }
        let now = Date()
        let checkedAt = defaults.object(forKey: Self.routeAtKey) as? Date
        let wanted: WFPhoneAlerts.Route = enabled ? .cloud : .off
        if route == wanted, let checkedAt, now.timeIntervalSince(checkedAt) < Self.checkEvery { return }
        if let triedAt, now.timeIntervalSince(triedAt) < Self.retryAfter { return }
        triedAt = now
        let kinds = WFPhoneAlerts.Kind.allCases
        do {
            if enabled {
                guard try await CKContainer(identifier: WFPhoneAlerts.container).accountStatus() == .available else { set(.device, checked: false); return }
                // Apple sends nothing to an app that has not asked for its address.
                UIApplication.shared.registerForRemoteNotifications()
                let result = try await database.modifySubscriptions(saving: kinds.map(subscription), deleting: [])
                for (_, saved) in result.saveResults { _ = try saved.get() }
                set(.cloud)
            } else {
                let result = try await database.modifySubscriptions(saving: [], deleting: kinds.map(\.subscription))
                for (_, deleted) in result.deleteResults {
                    do { try deleted.get() } catch let error as CKError where error.code == .unknownItem { continue }
                }
                set(.off)
            }
            triedAt = nil
        } catch {
            // No connection: iCloud still has what it had. Anything else: the app shows them itself.
            if !Self.passes(error), enabled { set(.device, checked: false) }
        }
    }
}

extension Notification.Name {
    /// The CEO pressed a notification of an alert or a reminder: CEO Update opens.
    static let agentAlertOpened = Notification.Name("agentAlertOpened")
}

/// Settings ▸ This app: the switch, with one line of help.
struct AgentAlertsRow: View {
    private var alerts: AgentAlerts { AgentAlerts.shared }
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(get: { alerts.enabled }, set: { on in
                guard !busy else { return }
                busy = true
                Task {
                    await alerts.setEnabled(on)
                    busy = false
                }
            })) {
                Label("Alerts and reminders from your agents", systemImage: "bell.badge")
            }
            .disabled(busy)
            .accessibilityIdentifier("settings.agentAlerts")
            Text(WFPhoneAlerts.Route.help(enabled: alerts.enabled, allowed: alerts.allowed || AgentAlerts.isQuietSample, route: AgentAlerts.isQuietSample ? .cloud : alerts.route))
                .font(.ll(.caption))
                .foregroundStyle(Theme.secondaryText)
        }
        .task { await alerts.refresh() }
    }
}

extension AgentAlerts {
    /// In a sample run nothing is asked of iOS, so the help says what the switch does.
    static var isQuietSample: Bool { isSample && !isDemo }
}
#endif
