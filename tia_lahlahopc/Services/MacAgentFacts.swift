import Foundation

/// What this Mac adds to an agent's page (spec section 61): its channels, the scheduled jobs it does and the subscriptions.
@MainActor
final class MacAgentFacts: WFLocalFacts {
    static let shared = MacAgentFacts()

    func channels(of member: WFMember) -> [WFFactLine] {
        let channels = AgentChannels.shared, settings = channels.settings
        func line(_ id: String, _ title: String, on: Bool, detail: String) -> WFFactLine {
            WFFactLine(id: id, title: title, detail: on ? detail : "", state: on ? "Connected" : "Not connected", isOn: on)
        }
        let telegram = settings.telegram[member.id]
        var lines = [line("telegram", "Telegram", on: telegram?.chatId != nil, detail: telegram.map { $0.bot.isEmpty ? "Its own bot" : "@\($0.bot)" } ?? "")]
        let whatsApp = settings.whatsApp
        lines.append(line("whatsapp", "WhatsApp", on: whatsApp.isOn && whatsApp.memberIds.contains(member.id), detail: "Called by name in the shared account"))
        for kind in SharedChannelKind.allCases {
            let own = channels.shared(kind)
            lines.append(line(kind.rawValue, kind.title, on: own?.owner != nil && own?.memberIds.contains(member.id) == true, detail: "Called by name through the shared bot"))
        }
        return lines
    }

    func jobs(of member: WFMember) -> [WFFactLine] {
        let jobs = MacJobs.shared
        return jobs.jobs.filter { $0.memberId == member.id }.map { job in
            let next = jobs.next(job).map { "Next: \($0.formatted(date: .abbreviated, time: .shortened))" }
            return WFFactLine(id: job.id, title: job.name, detail: ([WFWorkflow.words(cron: job.cron)] + (next.map { [$0] } ?? [])).joined(separator: " · "),
                              state: job.enabled ? "" : "Off", isOn: job.enabled)
        }
    }

    func subscriptions() async -> [WFFactLine] {
        async let claude = SubscriptionStatus.read(.claudeCode), codex = SubscriptionStatus.read(.codex)
        let states = [(WFRunnerKind.claudeCode, await claude), (.codex, await codex)]
        return states.map { kind, state in
            WFFactLine(id: kind.rawValue, title: kind.title, detail: "Through \(kind.app) on this Mac", state: state.text, isOn: state.signedIn)
        }
    }
}
