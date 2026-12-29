import Foundation

/// The AI assistant panel's chat with one of the company's own agents (spec section 38).
/// Pure: the view only draws, sends and keeps the turns on the device.
enum WFAssistant {
    static let origin = "chat"
    /// The turns kept on the device, and how many of them go with a new message.
    static let kept = 50, sent = 24

    struct Turn: Codable, Equatable, Sendable {
        var owner: Bool
        var text: String
        /// A run that failed or was stopped: shown in red and left out of the next input.
        var failed = false
    }

    static let title = "What should the team work on?"
    static func intro(_ name: String) -> String {
        "Ask for advice on the business, or about your plan. \(name) answers with its tools and can ask its team."
    }
    static let noAgent = "Add an AI agent first (Workforce ▸ Agent)."

    static let starters: [(group: String, lines: [String])] = [
        ("RUN THE COMPANY", ["Propose this quarter's strategy", "Research my market and competitors", "Plan a new product", "Draft replies to customer questions"]),
        ("MANAGE THE TEAM", ["Which AI agent should I add for marketing, and what should its role be?",
                             "Suggest the roles a one person company needs, and who reports to whom",
                             "Summarise what got done this week from my tasks"]),
        ("PLAN MY DAY", ["What needs me today?", "What is overdue, and what should I chase first?"]),
    ]

    static func keep(_ turns: [Turn]) -> [Turn] { Array(turns.suffix(kept)) }

    /// The message, then what was said before in the form a chat app's messages have.
    static func input(_ text: String, earlier: [Turn]) -> String {
        let lines = earlier.filter { !$0.failed }.suffix(sent).map { "\($0.owner ? "Owner" : "You"): \($0.text)" }
        return lines.isEmpty ? text : text + WorkforceEngine.earlierMark + lines.joined(separator: "\n\n")
    }
}

extension WorkforceDoc {
    /// Who can answer in the panel: the active agents, the coordinator first.
    var assistants: [WFMember] {
        let lead = coordinator?.id
        return members.filter { $0.isAgent && $0.enabled }.sorted { ($0.id == lead ? 0 : 1) < ($1.id == lead ? 0 : 1) }
    }
}
