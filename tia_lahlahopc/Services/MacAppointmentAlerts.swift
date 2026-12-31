import Foundation
import SwiftData

/// Keeps the alerts before appointments (Providers ▸ Alerts on this Mac) in step with the planner: at
/// start and every ten minutes, which also catches changes from the iPhone and the agents. Edits made
/// in the app's own form are picked up at once.
@MainActor
enum MacAppointmentAlerts {
    private static var loop: Task<Void, Never>?

    static func start(container: ModelContainer) {
        guard loop == nil, !Workforce.isDemo else { return }
        loop = Task { @MainActor in
            while !Task.isCancelled {
                if TodayAlerts.lead != .off { await ReminderScheduler.rescheduleAll(context: container.mainContext) }
                try? await Task.sleep(for: .seconds(600))
            }
        }
    }
}
