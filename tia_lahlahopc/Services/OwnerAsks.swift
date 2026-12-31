import Foundation
import Observation

/// An agent's call that waits for the owner's yes, such as sending an email.
struct OwnerAsk: Identifiable, Equatable {
    let id = UUID()
    var agent: String
    var connector: String
    /// What it wants to do.
    var message: String
    /// Everything the call would pass on, so nothing is allowed unseen.
    var details: [Detail]
    /// Whether "until TIA LahLah OPC quits" may be offered. Never for email, files and calendars.
    var canRemember: Bool
    /// The heading and the two buttons, when the question is not "may this be done once" (adding a skill, spec section 59).
    var title: String?
    var yes = "Allow once"
    var no = "Don’t allow"

    struct Detail: Equatable { var name: String; var value: String }
    enum Answer { case no, once, always, late, stopped }
}

/// The questions that wait for the owner: in a window on this Mac, and in the Telegram or WhatsApp chat
/// the task came from. The first answer counts.
@MainActor
@Observable
final class OwnerAsks {
    static let shared = OwnerAsks()
    static let wait: Duration = .seconds(600)

    private(set) var asks: [OwnerAsk] = []
    @ObservationIgnored private var answers: [UUID: CheckedContinuation<OwnerAsk.Answer, Never>] = [:]
    @ObservationIgnored private var askers: [UUID: String] = [:]
    @ObservationIgnored private var sessions = Set<String>()
    @ObservationIgnored private let panel = OwnerAskPanel()

    var isIdle: Bool { sessions.isEmpty && asks.isEmpty }

    func begin(_ session: String) { sessions.insert(session) }

    /// The run is over, and its open questions with it.
    func end(_ session: String) {
        sessions.remove(session)
        askers.filter { $0.value == session }.keys.forEach { reply($0, .stopped) }
    }

    #if DEBUG
    /// Set by the live self test: what was asked. Nothing is shown then and every question is answered
    /// with no, after 75 seconds (longer than the CLIs' usual limit for a tool).
    @ObservationIgnored var testLog: [String]?
    #endif

    func put(_ ask: OwnerAsk, from session: String) async -> OwnerAsk.Answer {
        guard sessions.contains(session) else { return .stopped }
        #if DEBUG
        if testLog != nil {
            testLog?.append("\(ask.agent) / \(ask.connector): \(ask.message)")
            try? await Task.sleep(for: .seconds(75))
            return .no
        }
        #endif
        let timer = Task { [weak self] in
            try? await Task.sleep(for: OwnerAsks.wait)
            if !Task.isCancelled { self?.reply(ask.id, .late) }
        }
        defer { timer.cancel() }
        if let chat = AgentChannels.chat { AgentChannels.shared.ask(ask, in: chat) }
        return await withCheckedContinuation { continuation in
            answers[ask.id] = continuation
            askers[ask.id] = session
            asks.append(ask)
            panel.update()
        }
    }

    /// False when it was answered before.
    @discardableResult
    func reply(_ id: UUID, _ answer: OwnerAsk.Answer) -> Bool {
        guard let waiting = answers.removeValue(forKey: id) else { return false }
        askers[id] = nil
        asks.removeAll { $0.id == id }
        waiting.resume(returning: answer)
        panel.update()
        AgentChannels.shared.answered(id, answer)
        return true
    }

    #if DEBUG
    /// `-debugOwnerAsk YES`: a made-up question, for pictures and for testing the buttons.
    func showSample() {
        Task {
            begin("sample")
            _ = await put(OwnerAsk(agent: "Atlas", connector: "Google Workspace",
                                   message: "Google Workspace wants to send an email.\n\nTo: sam@example.com (1 recipient)\nSubject: Friday's tasting",
                                   details: [.init(name: "Body", value: "Hi Sam,\n\nWe are ready for the tasting on Friday at 3 pm. Please bring the two new blends.\n\nThank you"),
                                             .init(name: "Subject", value: "Friday's tasting"), .init(name: "To", value: "sam@example.com")], canRemember: false), from: "sample")
        }
    }
    #endif
}
