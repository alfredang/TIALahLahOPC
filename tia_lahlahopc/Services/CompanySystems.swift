import SwiftUI

/// One of the company's own systems that answers over HTTPS with a key (this edition only): the LMS/TMS,
/// the storefront and the HRMS. The address and the allowed paths stay on this Mac (UserDefaults); the key
/// is in the Keychain and is never shown to an agent, written to a log or put in the team file.
struct CompanySystem: Identifiable, Hashable {
    let id: String, title: String, about: String
    let defaultAddress: String
    /// The header that carries the key, and whether the value is `Bearer <key>`.
    let header: String, bearer: Bool
    /// What an agent may read unless the owner changes the list: a path, or a folder of paths.
    let defaultPaths: [String]
    /// A read that tells whether the key is accepted.
    let checkPath: String
    let keyHint: String

    var keyName: String { "system.\(id).key" }
    private var addressKey: String { "system.\(id).address" }
    private var pathsKey: String { "system.\(id).paths" }

    var address: String {
        get { UserDefaults.standard.string(forKey: addressKey).flatMap { $0.isEmpty ? nil : $0 } ?? defaultAddress }
        nonmutating set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: addressKey) }
    }

    var paths: [String] {
        get { UserDefaults.standard.stringArray(forKey: pathsKey) ?? defaultPaths }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: pathsKey) }
    }

    @MainActor var key: String {
        get { Workforce.shared.store.secrets.secret(keyName) }
        nonmutating set { Workforce.shared.store.secrets.setSecret(newValue.trimmingCharacters(in: .whitespacesAndNewlines), for: keyName) }
    }
}

enum CompanySystems {
    /// The connector's name after `local://`, as for Google Workspace and GitHub.
    static let connector = "company_systems", title = "Company systems"
    static let answerLimit = 30_000

    static let all: [CompanySystem] = [
        CompanySystem(id: "lms", title: "LMS / TMS", about: "Courses, course runs, classes and the approved trainers of each course.",
                      defaultAddress: "https://lms-tms.tertiaryinfotech.com", header: "x-api-key", bearer: false,
                      defaultPaths: ["/api/courses/list", "/api/course/approved-trainer-ranking", "/api/admin/trainers"],
                      checkPath: "/api/courses/list", keyHint: "The key for machine callers (x-api-key)."),
        CompanySystem(id: "storefront", title: "Storefront (AI-MMS)", about: "The public course catalogue: a course's record and its courseware links, by course code.",
                      defaultAddress: "https://www.tertiarycourses.com.sg", header: "X-API-Key", bearer: false,
                      defaultPaths: ["/courses/api_courseware"],
                      checkPath: "/courses/api_courseware?sku=check", keyHint: "The storefront's API key (X-API-Key)."),
        CompanySystem(id: "hrms", title: "HRMS", about: "People: the monthly leave and MC summary of every active staff member and intern.",
                      defaultAddress: "https://hrms.tertiaryinfo.tech", header: "Authorization", bearer: true,
                      defaultPaths: ["/api/agent/leave-summary"],
                      checkPath: "/api/agent/leave-summary?format=json", keyHint: "HRMS ▸ Settings ▸ Credentials ▸ AI Agent API Key."),
    ]

    /// Words that mark a path as doing something, whatever the list says: such a path is never read.
    static let doing: Set<String> = ["run", "cron", "send", "sync", "delete", "remove", "update", "reset", "import", "upload", "rename", "create", "approve", "respond",
                                     "webhook", "webhooks", "set", "save", "add", "edit", "pay", "submit", "enrol", "enroll", "invite", "cancel"]

    /// Why this path may not be read, or nil when it may. Only a plain path on the system's own address, on the list.
    static func refusal(of path: String, allowed: [String]) -> String? {
        let route = String(path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        guard route.hasPrefix("/"), !route.hasPrefix("//"), !path.contains(where: \.isWhitespace), !path.contains("#"), !route.contains(".."), !route.contains("\\"), !route.contains("%") else {
            return "Give a path on the system's own address, such as /api/courses/list."
        }
        let low = route.lowercased()
        // Whole words of the path: "approved-trainer-ranking" reads, "approve" does.
        let words = low.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
        if let word = words.first(where: doing.contains) { return "A path with “\(word)” does something. Only reading is allowed." }
        let listed = allowed.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { $0.hasPrefix("/") && $0.count > 1 }
        let fits = listed.contains { low == $0 || low.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }
        return fits ? nil : "That path is not on the list of what may be read: \(listed.joined(separator: ", ")). The owner changes the list in Company Setting ▸ Credentials ▸ Company systems."
    }

    static func system(_ wanted: String) -> CompanySystem? {
        let wanted = wanted.trimmingCharacters(in: .whitespaces).lowercased()
        return all.first { $0.id == wanted } ?? all.first { $0.title.lowercased().contains(wanted) && !wanted.isEmpty }
    }

    /// A read. Never anything but GET, never another host than the system's own, never a redirect's body from elsewhere.
    @MainActor
    static func get(_ system: CompanySystem, path: String, checked: Bool = true) async throws -> (status: Int, text: String) {
        if checked, let refusal = refusal(of: path, allowed: system.paths) { throw WFRunError.message(refusal) }
        let key = system.key
        guard !key.isEmpty else { throw WFRunError.message("\(system.title) has no key on this Mac. The owner gives one in Company Setting ▸ Credentials ▸ Company systems.") }
        guard let base = URL(string: system.address), base.scheme == "https" || base.host == "127.0.0.1" || base.host == "localhost", let host = base.host,
              let url = URL(string: system.address.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path), url.host == host else {
            throw WFRunError.message("\(system.title) needs an https address in Company Setting ▸ Credentials ▸ Company systems.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 60
        request.setValue(system.bearer ? "Bearer \(key)" : key, forHTTPHeaderField: system.header)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await WFURLSessionHTTP().send(request)
        guard response.url?.host == host else { throw WFRunError.message("\(system.title) sent the request elsewhere. Nothing was read.") }
        let text = String(decoding: data, as: UTF8.self).replacingOccurrences(of: key, with: "•••")
        return (response.statusCode, text.count > answerLimit ? String(text.prefix(answerLimit)) + "\n… cut at \(answerLimit) characters. Ask for less (a narrower query)." : text)
    }

    @MainActor
    static func check(_ system: CompanySystem) async -> (works: Bool, text: String) {
        guard !system.key.isEmpty else { return (false, "No key yet.") }
        do {
            let status = try await get(system, path: system.checkPath, checked: false).status
            switch status {
            case 401, 403: return (false, "The key is not accepted (\(status)).")
            case ..<500: return (true, "Connected: the key is accepted.")
            default: return (false, "\(system.title) answered \(status).")
            }
        } catch { return (false, WorkforceEngine.text(of: error)) }
    }

    @MainActor static var ready: [CompanySystem] { all.filter { !$0.key.isEmpty } }

    /// What the agents are told about the systems.
    @MainActor static var listing: String {
        all.map { system in
            let state = system.key.isEmpty ? "not set up" : "ready"
            return "\(system.id) — \(system.title) (\(state)): \(system.about) Readable paths: \(system.paths.joined(separator: ", "))"
        }.joined(separator: "\n")
    }
}

/// The agents' side: two tools, both of which only read.
@MainActor
final class CompanySystemTools: MacToolSource {
    private var busy = 0

    func tools() async throws -> [MacTool] {
        let none: JSONValue = .object(["type": .string("object"), "properties": .object([:])])
        let get: JSONValue = .object([
            "type": .string("object"),
            "properties": .object([
                "system": .object(["type": .string("string"), "description": .string("Which system: " + CompanySystems.all.map(\.id).joined(separator: ", ") + ".")]),
                "path": .object(["type": .string("string"), "description": .string("The path to read with its query, such as /api/courses/list. Only paths that company_systems_list names.")]),
            ]),
            "required": .array([.string("system"), .string("path")]),
        ])
        return [
            MacTool(name: "company_systems_list", description: "The company's own systems you can read live (LMS/TMS, storefront, HRMS): which are set up and which paths each allows. Call it before company_system_get.", schema: none, readOnly: true),
            MacTool(name: "company_system_get", description: "Read live data from one of the company's own systems (a GET request; it changes nothing). Use it for facts that must be current, such as the approved trainers of a course, in place of a search through mail or files.", schema: get, readOnly: true),
        ]
    }

    func call(_ tool: MacTool, _ arguments: JSONValue, approved: Bool) async throws -> MacToolAnswer {
        busy += 1
        defer { busy -= 1 }
        if tool.name == "company_systems_list" { return .done(CompanySystems.listing, isError: false) }
        guard let system = CompanySystems.system(arguments["system"].stringValue ?? "") else {
            return .done("Unknown system. They are: " + CompanySystems.all.map(\.id).joined(separator: ", ") + ".", isError: true)
        }
        do {
            let answer = try await CompanySystems.get(system, path: arguments["path"].stringValue ?? "")
            return .done(answer.status == 200 ? answer.text : "\(system.title) answered \(answer.status).\n\(answer.text.prefix(600))", isError: answer.status != 200)
        } catch { return .done(WorkforceEngine.text(of: error), isError: true) }
    }

    var isIdle: Bool { busy == 0 }
    func stop() {}
}

/// Company Setting ▸ Credentials ▸ Company systems, and the same form behind the connector's card.
struct CompanySystemsSection: View {
    @State private var results: [String: (works: Bool, text: String)] = [:]
    @State private var saved = 0

    var body: some View {
        Section {
            ForEach(CompanySystems.all) { system in CompanySystemRow(system: system, result: results[system.id]) { await test(system) } }
        } header: {
            Text("Company systems")
        } footer: {
            Text("Your agents read live facts from these systems with the Company systems connector: they can only read, and only the paths listed. Keys stay in this Mac's Keychain and are never shown to an agent or put in the team file.")
                .font(.ll(.footnote)).foregroundStyle(LL.muted)
        }
    }

    private func test(_ system: CompanySystem) async {
        results[system.id] = (true, "Checking…")
        results[system.id] = await CompanySystems.check(system)
        MacConnectors.shared.link()
    }
}

private struct CompanySystemRow: View {
    let system: CompanySystem
    let result: (works: Bool, text: String)?
    let test: () async -> Void
    @State private var address = ""
    @State private var key = ""
    @State private var paths = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(system.title).font(.ll(.headline))
            Text(system.about).font(.ll(.footnote)).foregroundStyle(LL.muted).fixedSize(horizontal: false, vertical: true)
            TextField("Address", text: $address, prompt: Text(system.defaultAddress))
            SecureField("API key", text: $key, prompt: Text(system.keyHint))
            TextField("Paths agents may read, separated by commas", text: $paths, prompt: Text(system.defaultPaths.joined(separator: ", ")))
            HStack {
                Button("Save and test") {
                    system.address = address
                    system.key = key
                    let list = paths.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("/") }
                    system.paths = list.isEmpty ? system.defaultPaths : list
                    Task { await test() }
                }
                .llButton()
                .accessibilityIdentifier("system.\(system.id).test")
                if let result { Text(result.text).font(.ll(.footnote)).foregroundStyle(result.works ? .green : LL.danger).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .padding(.vertical, 4)
        .onAppear {
            address = system.address
            key = system.key
            paths = system.paths.joined(separator: ", ")
        }
    }
}

/// The form on its own, opened from the connector's card.
struct CompanySystemsEditor: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        WFSheet(title: "Company systems", saveTitle: "Done", canSave: true, height: 620, save: { dismiss() }) { CompanySystemsSection() }
    }
}
