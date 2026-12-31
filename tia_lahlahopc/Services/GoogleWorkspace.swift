import AppKit
import CryptoKit
import Foundation
import Observation

/// The owner's Google sign-in, for the agents' Google Workspace tools. The refresh token and the OAuth
/// client are in this Mac's Keychain; the tools themselves never see a token (see GoogleTools).
@MainActor
@Observable
final class GoogleAccount {
    static let shared = GoogleAccount()

    static let scopes = ["gmail.modify", "gmail.send", "gmail.compose", "calendar.events", "drive", "documents", "spreadsheets", "contacts"]
        .map { "https://www.googleapis.com/auth/" + $0 }
    static let clientKey = "google.client", clientSecretKey = "google.clientSecret", refreshKey = "google.refresh"
    /// The only places a tool can reach with the sign-in.
    nonisolated static let hosts: Set<String> = ["www.googleapis.com", "gmail.googleapis.com", "docs.googleapis.com", "sheets.googleapis.com", "people.googleapis.com"]

    private(set) var signingIn = false
    private(set) var problem: String?
    /// Changes with every sign-in and sign-out, so a screen that shows `isSignedIn` follows it.
    private var version = 0

    @ObservationIgnored private var access: (token: String, until: Date)?
    @ObservationIgnored private var refreshing: Task<String, Error>?
    @ObservationIgnored private var server: WFLoopbackServer?
    @ObservationIgnored private var giveUp: Task<Void, Never>?
    @ObservationIgnored private let session = URLSession(configuration: .ephemeral)
    private var secrets: WFSecretStore { Workforce.shared.store.secrets }

    /// Where this sign-in is kept: the company's, or one agent's own (spec section 54). The Google client is the company's for all.
    @ObservationIgnored private let grantKey: String
    /// For an agent's own: where the address it was made for is kept, and that address. Google is opened on it.
    @ObservationIgnored private let madeForKey: String?
    private(set) var hint = ""

    init(grantKey: String = GoogleAccount.refreshKey, madeForKey: String? = nil, hint: String = "") {
        (self.grantKey, self.madeForKey, self.hint) = (grantKey, madeForKey, hint)
    }

    private static var owned: [String: GoogleAccount] = [:]

    /// One agent's own Google sign-in for a connector. The company's sign-in (`shared`) is not touched by it.
    static func own(_ use: WFOwnAccounts.Use, connector: String) -> GoogleAccount {
        let key = WFSecretKey.account(use.memberId, connector)
        if let known = owned[key] {
            if known.hint != use.name { known.hint = use.name }
            return known
        }
        let made = GoogleAccount(grantKey: key, madeForKey: WFSecretKey.accountName(use.memberId, connector), hint: use.name)
        owned[key] = made
        return made
    }

    static func forgetOwn(memberId: String, connector: String) {
        owned.removeValue(forKey: WFSecretKey.account(memberId, connector))?.finishSignIn()
    }

    var hasClient: Bool { _ = version; return !secrets.secret(Self.clientKey).isEmpty && !secrets.secret(Self.clientSecretKey).isEmpty }
    var isSignedIn: Bool {
        _ = version
        guard hasClient, !secrets.secret(grantKey).isEmpty else { return false }
        // An agent's own sign-in holds for the address it was made for: a changed name asks for a new one.
        if let madeForKey { return secrets.secret(madeForKey).lowercased() == hint.lowercased() }
        return true
    }

    func setClient(id: String, secret: String) {
        secrets.setSecret(id, for: Self.clientKey)
        secrets.setSecret(secret, for: Self.clientSecretKey)
        version += 1
    }

    func setGrant(_ refresh: String) {
        secrets.setSecret(refresh, for: grantKey)
        if let madeForKey { secrets.setSecret(refresh.isEmpty ? "" : hint, for: madeForKey) }
        access = nil
        problem = nil
        version += 1
    }

    func signOut() { setGrant("") }

    // MARK: Signing in

    /// Opens Google's page in the browser; the answer comes back to this Mac only.
    func signIn() async {
        guard hasClient, !signingIn else { return }
        signingIn = true
        problem = nil
        func random() -> String { Data((0..<32).map { _ in UInt8.random(in: 0...255) }).urlSafe }
        let verifier = random(), state = random()
        var redirect = ""
        let server = WFLoopbackServer { [weak self] request in
            let items = URLComponents(string: request.path)?.queryItems ?? []
            func value(_ name: String) -> String { items.first { $0.name == name }?.value ?? "" }
            guard let self, self.signingIn, value("state") == state else { return .notFound }
            var text = "You are signed in. You can close this page and go back to TIA LahLah OPC."
            do {
                guard value("error").isEmpty, !value("code").isEmpty else { throw WFRunError.message("Google did not allow the sign-in.") }
                let answer = try await self.token(["grant_type": "authorization_code", "code": value("code"), "redirect_uri": redirect, "code_verifier": verifier])
                guard let refresh = answer["refresh_token"].stringValue else { throw WFRunError.message("Google gave no lasting sign-in. Try again.") }
                self.setGrant(refresh)
            } catch {
                self.problem = WorkforceEngine.text(of: error)
                text = "The sign-in did not work. Go back to TIA LahLah OPC and try again."
            }
            Task { self.finishSignIn() }
            return WFLocalResponse(body: Data("<!doctype html><meta charset=utf-8><title>TIA LahLah OPC</title><p style='font:17px -apple-system;margin:80px auto;max-width:420px'>\(text)</p>".utf8), contentType: "text/html; charset=utf-8")
        }
        do {
            let port = try await server.start(port: 0)
            self.server = server
            redirect = "http://127.0.0.1:\(port)"
            var page = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
            page.queryItems = ["client_id": secrets.secret(Self.clientKey), "redirect_uri": redirect, "response_type": "code", "scope": Self.scopes.joined(separator: " "),
                               "access_type": "offline", "prompt": "consent", "state": state, "code_challenge_method": "S256",
                               "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).urlSafe].map { URLQueryItem(name: $0.key, value: $0.value) }
            if !hint.isEmpty { page.queryItems?.append(URLQueryItem(name: "login_hint", value: hint)) }
            NSWorkspace.shared.open(page.url!)
            giveUp = Task { [weak self] in
                try? await Task.sleep(for: .seconds(300))
                if !Task.isCancelled { self?.finishSignIn() }
            }
        } catch {
            problem = WorkforceEngine.text(of: error)
            finishSignIn()
        }
    }

    func finishSignIn() {
        giveUp?.cancel()
        signingIn = false
        // After the page in the browser has had its answer.
        let done = server
        server = nil
        Task { try? await Task.sleep(for: .seconds(2)); done?.stop() }
    }

    private func token(_ fields: [String: String]) async throws -> JSONValue {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = fields.merging(["client_id": secrets.secret(Self.clientKey), "client_secret": secrets.secret(Self.clientSecretKey)]) { $1 }
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = Data((form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
        let (data, _) = try await session.data(for: request)
        let answer = (try? JSONValue.parse(data)) ?? .null
        if let error = answer["error"].stringValue {
            if error == "invalid_grant" { throw SignInNeeded() }
            throw WFRunError.message("Google: \(answer["error_description"].stringValue ?? error)")
        }
        guard let token = answer["access_token"].stringValue else { throw WFRunError.message("Google gave no answer to the sign-in.") }
        access = (token, Date().addingTimeInterval(Double(answer["expires_in"].intValue ?? 3_600) - 60))
        return answer
    }

    private struct SignInNeeded: LocalizedError {
        var errorDescription: String? { "The Google sign-in has ended. Sign in again on the Connectors page." }
    }

    private func accessToken() async throws -> String {
        if let access, access.until > Date() { return access.token }
        if let refreshing { return try await refreshing.value }
        guard isSignedIn else { throw SignInNeeded() }
        let task = Task { try await token(["grant_type": "refresh_token", "refresh_token": secrets.secret(grantKey)])["access_token"].stringValue ?? "" }
        refreshing = task
        defer { refreshing = nil }
        do { return try await task.value } catch let error as SignInNeeded {
            problem = error.errorDescription
            throw error
        }
    }

    /// For a job of the owner's own on this Mac, such as the calendar sync. Google ends it after an hour.
    func tokenForProgram() async throws -> String { try await accessToken() }

    /// Makes one call to Google for a tool and returns what google-helper.py expects.
    func perform(_ call: JSONValue) async -> [String: JSONValue] {
        guard let url = call["url"].stringValue.flatMap(URL.init(string:)), url.scheme == "https", Self.hosts.contains(url.host ?? "") else {
            return ["problem": "This address is not one of Google Workspace's."]
        }
        #if DEBUG
        // The live self test may only read, whatever an agent or a click decides.
        if OwnerAsks.shared.testLog != nil, (call["method"].stringValue ?? "GET") != "GET" { return ["problem": "The self test only reads."] }
        #endif
        do {
            for attempt in 0..<2 {
                var request = URLRequest(url: url)
                request.httpMethod = call["method"].stringValue ?? "GET"
                request.timeoutInterval = Double(call["timeout"].intValue ?? 30)
                request.setValue("Bearer \(try await accessToken())", forHTTPHeaderField: "Authorization")
                if !call["body"].isNull {
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.httpBody = call["body"].data()
                }
                let (data, response) = try await session.data(for: request, delegate: StayHere())
                guard let response = response as? HTTPURLResponse else { break }
                if response.statusCode == 401, attempt == 0 { access = nil; continue }
                var headers: [String: JSONValue] = [:]
                for (name, value) in response.allHeaderFields { headers["\(name)".lowercased()] = .string("\(value)") }
                return ["status": .number(Double(response.statusCode)), "headers": .object(headers), "base64": .string(data.base64EncodedString())]
            }
            return ["problem": "Google did not answer."]
        } catch let error as SignInNeeded {
            return ["problem": .string(error.errorDescription ?? ""), "signIn": true]
        } catch { return ["problem": .string(WorkforceEngine.text(of: error))] }
    }

    /// The sign-in goes to the address that was checked, never to one it points on to.
    private final class StayHere: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
            GoogleAccount.hosts.contains(request.url?.host ?? "") && request.url?.scheme == "https" ? request : nil
        }
    }
}

private extension Data {
    var urlSafe: String { base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
}

/// The Gmail, Calendar, Drive, Docs, Sheets and Contacts tools: Resources/google-workspace, on the Mac's
/// own Python. The helper has no network code and no sign-in; every call it wants goes through GoogleAccount.
@MainActor
final class GoogleTools: MacToolSource {
    private var helper: LineProcess?
    private let requests = LineRequests()
    /// The company's sign-in, or one agent's own.
    private let account: GoogleAccount

    init(account: GoogleAccount = .shared) { self.account = account }

    private func running() throws -> LineProcess {
        if let helper, helper.isRunning { return helper }
        guard let script = Bundle.main.url(forResource: "google-helper", withExtension: "py", subdirectory: "google-workspace") else {
            throw WFRunError.message("The Google Workspace tools are missing from this app.")
        }
        guard let python = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"].first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw WFRunError.message("Python is not installed on this Mac. Install Apple's command line tools: xcode-select --install.")
        }
        let started = LineProcess(onLine: { [weak self] in self?.take($0) }, onEnd: { [weak self] in
            self?.requests.fail("The Google Workspace tools stopped. Try again.")
        })
        // -I: only its own code and Python's; -B: nothing is written into the app.
        try started.start([python, "-I", "-B", script.path])
        helper = started
        return started
    }

    private func take(_ message: JSONValue) {
        if let number = message["http"].intValue {
            Task { [weak self] in
                var answer = await self?.account.perform(message) ?? ["problem": "The Google Workspace tools stopped. Try again."]
                answer["http"] = .number(Double(number))
                self?.helper?.send(.object(answer))
            }
        } else if let id = message["id"].intValue { requests.answer(id, message) }
    }

    private func ask(_ request: [String: JSONValue], seconds: Int) async throws -> JSONValue {
        let helper = try running()
        return try await requests.ask(name: "Google Workspace", seconds: seconds) { id in
            helper.send(.object(request.merging(["id": .number(Double(id))]) { $1 }))
        }
    }

    func tools() async throws -> [MacTool] {
        guard account.isSignedIn else { throw WFRunError.message("Sign in with Google on the Connectors page first.") }
        return (try await ask(["op": "list"], seconds: 30)["tools"].arrayValue ?? []).map {
            MacTool(name: $0["name"].stringValue ?? "", description: $0["description"].stringValue ?? "", schema: $0["schema"], readOnly: $0["readOnly"].boolValue == true)
        }
    }

    func call(_ tool: MacTool, _ arguments: JSONValue, approved: Bool) async throws -> MacToolAnswer {
        let answer = try await ask(["op": "call", "tool": .string(tool.name), "args": arguments, "approved": .bool(approved)], seconds: 300)
        if let question = answer["ask"].stringValue { return .ask(question, canRemember: false) }
        return .done(answer["text"].stringValue ?? "", isError: answer["isError"].boolValue ?? false)
    }

    var isIdle: Bool { requests.isIdle }
    func stop() { helper?.stop(); helper = nil }
}
