import Foundation

/// GitHub's own MCP server. The sign-in is a token the owner typed in (Keychain), or else that of the
/// GitHub command line app on this Mac, asked for when it is needed and never kept. Reading runs at
/// once; anything else waits for the owner's yes.
@MainActor
final class GitHubTools: MacToolSource {
    static let tokenKey = "github.token"
    private static let address = URL(string: "https://api.githubcopilot.com/mcp/")!

    private var client: (token: String, mcp: WFMCPClient)?
    private var busy = 0

    /// The token to use, and where it comes from.
    static func token() async -> (value: String, typed: Bool)? {
        let typed = Workforce.shared.store.secrets.secret(tokenKey)
        if !typed.isEmpty { return (typed, true) }
        guard let output = try? await WFCommandLine.run("gh", arguments: ["auth", "token"], input: ""), output.code == 0 else { return nil }
        let token = String(decoding: output.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return token.isEmpty || token.contains(where: \.isWhitespace) ? nil : (token, false)
    }

    /// Who the sign-in belongs to, asked of GitHub.
    static func check() async -> (works: Bool, text: String) {
        guard let token = await token() else { return (false, "Run “gh auth login” in Terminal, or use a token.") }
        var request = URLRequest(url: URL(string: "https://api.github.com/user")!)
        request.timeoutInterval = 20
        request.setValue("Bearer \(token.value)", forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await WFURLSessionHTTP().send(request)
            guard response.statusCode == 200, let name = (try? JSONValue.parse(data))?["login"].stringValue else {
                return (false, response.statusCode == 401 ? "GitHub no longer accepts this sign-in." : "GitHub answered \(response.statusCode).")
            }
            return (true, "Signed in as \(name), with \(token.typed ? "your token" : "the GitHub app on this Mac").")
        } catch { return (false, WorkforceEngine.text(of: error)) }
    }

    private func connected() async throws -> WFMCPClient {
        guard let token = await Self.token() else {
            throw WFRunError.message("GitHub is not signed in on this Mac. Run “gh auth login” in Terminal, or give a token on the Connectors page.")
        }
        if let client, client.token == token.value { return client.mcp }
        let made = WFMCPClient(url: Self.address, token: token.value, http: WFURLSessionHTTP())
        client = (token.value, made)
        return made
    }

    private func working<T>(_ work: (WFMCPClient) async throws -> T) async throws -> T {
        busy += 1
        defer { busy -= 1 }
        return try await work(connected())
    }

    func tools() async throws -> [MacTool] {
        try await working { try await $0.listTools() }.map { MacTool(name: $0.name, description: $0.description, schema: $0.schema, readOnly: $0.readOnly) }
    }

    func call(_ tool: MacTool, _ arguments: JSONValue, approved: Bool) async throws -> MacToolAnswer {
        if !tool.readOnly, !approved {
            return .ask("GitHub: \(tool.name.replacingOccurrences(of: "_", with: " ")). This changes something on GitHub, where others may see it.", canRemember: false)
        }
        #if DEBUG
        if OwnerAsks.shared.testLog != nil, !tool.readOnly { return .done("The self test only reads.", isError: true) }
        #endif
        let answer = try await working { try await $0.callTool(tool.name, arguments: arguments) }
        return .done(answer.text, isError: answer.isError)
    }

    var isIdle: Bool { busy == 0 }
    func stop() { client = nil }
}
