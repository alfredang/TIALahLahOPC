import Foundation

// Skills from skills.sh (spec section 59): what the CEO or an agent names, where the app fetches it, and the skills in
// what came back. Only the text of each SKILL.md is read: nothing in the repository is run or kept.

/// A refusal with words for the CEO or the agent.
struct WFShopProblem: LocalizedError, Equatable {
    var text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

enum WFSkillShop {
    struct Source: Equatable, Sendable {
        var owner: String, repo: String
        /// The one skill that was named.
        var skill = ""

        var name: String { "\(owner)/\(repo)" }
        /// Where it is from, in words.
        var label: String { "github.com/\(name)" }
    }
    struct SkillText: Equatable, Sendable, Identifiable {
        var name: String, description: String, instructions: String
        /// The text files of its folder; none for a skill at the top of a repository.
        var files: [WFSkillFile] = []
        var id: String { name.lowercased() }
    }
    /// What was found: where it is from, in words, and the skills.
    struct Found: Equatable, Sendable { var from: String, skills: [SkillText] }

    static let maxBytes = 30 << 20, seconds = 20, listMax = 300, fileMax = 1_000_000, textMax = 40_000
    static let sourceHelp = "Give a skill as owner/repo, a skills.sh or GitHub link, or the npx skills add line."
    static let offline = "GitHub could not be reached. Check the internet connection and try again."
    static let slow = "GitHub did not answer in \(seconds) seconds. Try again."
    static let note = "Only text is read: each skill's SKILL.md and the text files in its folder. Nothing in the repository is run."
    /// The text files kept with a skill: how many, how long each, and how long together.
    static let filesMax = 40, fileTextMax = 100_000, filesTextMax = 600_000
    private static let textFile = #"\.(md|mdx|txt|json|ya?ml|csv|tsv|html?|css|xml|svg|toml|js|mjs|cjs|ts|tsx|jsx|py|sh|rb|go|sql)$"#
    private static let leftOut = #"(^|/)(SKILL\.md|LICEN[SC]E[^/]*|node_modules/.*|\.[^/]*)$"#
    static func filesHint(_ paths: [String]) -> String {
        "Files of this skill, as text (open one with skill_read and `file`; a script in them is to read, it is never run): \(paths.joined(separator: ", "))"
    }
    static func noSuchFile(_ skill: String, _ file: String, _ paths: [String]) -> String { "\(skill) has no file called \(file). It has: \(paths.joined(separator: ", "))." }
    static func noFiles(_ skill: String) -> String { "\(skill) has no files: its instructions are all of it." }

    /// What skill_read answers: the instructions, with the names of the skill's files; or one file, by its path, without
    /// case, or by its last part alone.
    static func read(_ skill: WFSkill, file: String) -> Result<String, WFShopProblem> {
        let files = skill.files, want = file.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: #"^\.?/"#, with: "", options: .regularExpression)
        if want.isEmpty { return .success(files.isEmpty ? skill.instructions : "\(skill.instructions)\n\n\(filesHint(files.map(\.path)))") }
        let low = want.lowercased()
        if let found = files.first(where: { $0.path == want }) ?? files.first(where: { $0.path.lowercased() == low }) ?? files.first(where: { $0.path.lowercased().hasSuffix("/" + low) }) { return .success(found.text) }
        return .failure(WFShopProblem(files.isEmpty ? noFiles(skill.name) : noSuchFile(skill.name, want, files.map(\.path))))
    }
    static let installHint = "When the CEO asks you to add a skill from skills.sh or GitHub, use skill_install with what they gave you. It asks them first."
    static let button = "Add from skills.sh…", dialogTitle = "Skills from skills.sh", field = "Skill or repository", find = "Find skills"
    static let add = "Add", addAll = "Add all", added = "Added", addSkill = "Add skill", no = "No"

    static let tool = WFToolSpec(
        name: "skill_install",
        description: "Add a skill from skills.sh or a public GitHub repository to the company's skills and switch it on for you. Only text is read: its SKILL.md and the text files in its folder. Nothing in the repository is run. The CEO is asked first.",
        schema: WFToolSpec.object(["source": WFToolSpec.string("What the CEO gave: owner/repo, owner/repo@skill, a skills.sh or GitHub link, or the whole npx skills add line."),
                                   "skill": WFToolSpec.string("The skill's name, when the repository has several.")], required: ["source"]))

    // MARK: What was named

    private static func matches(_ text: String, _ pattern: String, insensitive: Bool = false) -> Bool {
        text.range(of: pattern, options: insensitive ? [.regularExpression, .caseInsensitive] : .regularExpression) != nil
    }
    private static func groups(_ text: String, _ pattern: String, insensitive: Bool = false) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: insensitive ? [.caseInsensitive] : []) else { return nil }
        let whole = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: whole.length)) else { return nil }
        return (0..<match.numberOfRanges).map { match.range(at: $0).location == NSNotFound ? "" : whole.substring(with: match.range(at: $0)) }
    }

    private static func made(_ owner: String, _ repo: String, _ skill: String = "") -> Source? {
        let name = repo.replacingOccurrences(of: #"\.git$"#, with: "", options: [.regularExpression, .caseInsensitive])
        guard matches(owner, "^[A-Za-z0-9][A-Za-z0-9-]{0,38}$"), matches(name, "^[A-Za-z0-9._-]{1,100}$"), !matches(name, #"^\.+$"#),
              skill.isEmpty || matches(skill, #"^[^\s/\\@]{1,100}$"#) else { return nil }
        return Source(owner: owner, repo: name, skill: skill)
    }

    /// What a field or an agent was given: `owner/repo`, `owner/repo@skill`, an `npx skills add` line, or a skills.sh or
    /// GitHub link. Nil when it is none of them.
    static func readSource(_ raw: String) -> Source? {
        let words = raw.split(whereSeparator: \.isWhitespace).map(String.init)
        // A whole line: the words before `add` are the command, and a flag may name the skill.
        let add = words.firstIndex { $0.lowercased() == "add" }
        let command = add.map { $0 > 0 && words[..<$0].allSatisfy { matches($0, #"^(npx|pnpx|bunx|skills(@[\w.-]+)?|-y|--yes)$"#, insensitive: true) } } ?? false
        let rest = command ? Array(words[(add! + 1)...]) : words
        var named = "", given: [String] = [], i = 0
        while i < rest.count {
            let word = rest[i]
            if word == "--skill" || word == "-s" {
                i += 1
                named = i < rest.count ? rest[i] : ""
            } else if word.hasPrefix("--skill=") { named = String(word.dropFirst(8)) } else if !word.hasPrefix("-") { given.append(word) }
            i += 1
        }
        guard given.count == 1 else { return nil }
        let one = given[0].replacingOccurrences(of: #"^["']|["']$"#, with: "", options: .regularExpression)
        let link = groups(one, #"^(?:https?://)?(?:www\.)?(skills\.sh|github\.com)/(.*)$"#, insensitive: true)
        if matches(one, "^[a-z][a-z0-9+.-]*://", insensitive: true), link == nil { return nil }
        if let link {
            let path = link[2].split(omittingEmptySubsequences: false, whereSeparator: { $0 == "?" || $0 == "#" }).first.map(String.init) ?? ""
            let parts = path.split(separator: "/").map(String.init)
            guard parts.count >= 2 else { return nil }
            if link[1].lowercased() == "skills.sh" { return parts.count > 3 ? nil : made(parts[0], parts[1], named.isEmpty ? (parts.count > 2 ? parts[2] : "") : named) }
            // github.com/owner/repo/tree/<branch>/…/<skill folder>
            let tree = parts.count > 2 && (parts[2] == "tree" || parts[2] == "blob")
            if parts.count > 2, !tree { return nil }
            var folder = ""
            if parts.count > 4, tree {
                folder = parts[parts.count - 1].lowercased() == "skill.md" ? parts[parts.count - 2] : parts[parts.count - 1]
            }
            return made(parts[0], parts[1], named.isEmpty ? (parts.count > 3 && folder == parts[3] ? "" : folder) : named)
        }
        guard let m = groups(one, #"^([^/@\s]+)/([^/@\s]+)(?:@(.+))?$"#) else { return nil }
        return made(m[1], m[2], named.isEmpty ? m[3] : named)
    }

    // MARK: A skill from the chat box (spec section 71)

    /// What the message box's grey text ends with.
    static let chatHint = "Paste an npx skills add line to add a skill for this agent."
    /// Shown above the buttons of the message box while what is typed is such a line.
    static func chatSends(_ agent: String) -> String { "Send adds this skill for \(agent). You are asked first, and no model is called." }
    /// A message that is the command: the skill it names, or nil when what follows is no skill (the app answers with `sourceHelp`).
    struct ChatLine: Equatable, Sendable { var source: Source? }

    /// Whether a message in the chat is the CEO adding a skill by hand, and which one. Nil: an ordinary message, for the
    /// agent. It is the command when the message is one line and either starts with `/skill` or `/skills` and a space, or
    /// its first words are `skills add` with nothing before them but `npx`, `pnpx`, `bunx`, `-y` and `--yes`. A `$` or `>`
    /// in front and back-ticks around it are left out first.
    static func chatSkillLine(_ message: String) -> ChatLine? {
        var line = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty, !line.contains(where: \.isNewline) else { return nil }
        line = line.replacingOccurrences(of: "^`+|`+$", with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^[$>]\s+"#, with: "", options: .regularExpression)
        if let slash = groups(line, #"^/skills?(?:\s+(.*))?$"#, insensitive: true) { return ChatLine(source: readSource(slash[1])) }
        let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let add = words.firstIndex(where: { $0.lowercased() == "add" }), add >= 1, matches(words[add - 1], #"^skills(@[\w.-]+)?$"#, insensitive: true),
              words[..<(add - 1)].allSatisfy({ matches($0, "^(npx|pnpx|bunx|-y|--yes)$", insensitive: true) }) else { return nil }
        return ChatLine(source: readSource(line))
    }
    /// The line above the buttons of the message box: nil while what is typed is an ordinary message.
    static func chatBoxLine(_ typed: String, agent: String) -> String? {
        chatSkillLine(typed).map { $0.source == nil ? sourceHelp : chatSends(agent) }
    }

    /// The app's own answers in the chat.
    static func chatAdded(_ skill: String, _ agent: String) -> String { "Added the skill \(skill) for \(agent), switched on. \(agent) reads it when a task needs it." }
    static func chatWhich(_ found: Found) -> String {
        let from = found.from.hasPrefix("github.com/") ? String(found.from.dropFirst(11)) : found.from
        return "\(from) has \(found.skills.count) skills: \(found.skills.map(\.name).joined(separator: ", ")). Send it again with the one you want, for example: /skill \(from)@\(found.skills.first?.name ?? "")"
    }
    static func chatSaidNo(_ skill: String) -> String { "You said no, so the skill \(skill) was not added." }
    static func chatNoAnswer(_ skill: String) -> String { "There was no answer in 10 minutes, so the skill \(skill) was not added. Send the line again when you are ready." }

    /// Where the app fetches it: the repository's newest files as one zip. No sign-in and no API.
    static func zipURL(_ source: Source, base: String = "https://codeload.github.com") -> String { "\(base)/\(source.owner)/\(source.repo)/zip/HEAD" }

    static func notFound(_ source: Source) -> String { "No public repository \(source.name) was found on GitHub. Check the name." }
    static func tooLarge(_ source: Source) -> String { "\(source.name) is larger than 30 MB, too large to look through." }
    static func noSkills(_ source: Source) -> String { "\(source.name) has no SKILL.md in it, so there is no skill to add." }
    static func noSuchSkill(_ source: Source, _ name: String, _ all: [SkillText]) -> String {
        "\(source.name) has no skill called \(name). It has: \(all.map(\.name).joined(separator: ", "))."
    }
    static func already(_ name: String) -> String { "There is already a skill called \(name). The CEO can rename or delete it on the Skills page first." }
    static func installed(_ name: String) -> String { "Added the skill \(name) and switched it on for you. Open it with skill_read when a task needs it." }
    /// What an agent is told when a repository has several skills and none was named.
    static func which(_ found: Found) -> String {
        let from = found.from.hasPrefix("github.com/") ? String(found.from.dropFirst(11)) : found.from
        return "\(from) has \(found.skills.count) skills: \(found.skills.map(\.name).joined(separator: ", ")). Ask the CEO which one, then call skill_install again with `skill`."
    }
    /// The question to the CEO: "<Agent> wants to add the skill <name>".
    static func question(_ agent: String, _ skill: String) -> String { "\(agent) wants to add the skill \(skill)" }
    /// Under the question, in the ask box.
    static func askText(_ agent: String) -> String {
        "Only text is added, to the company's skills and to \(agent): the skill's SKILL.md and the text files in its folder. Nothing in the repository is run. Nothing happens until you say yes; after 10 minutes the answer is no."
    }

    // MARK: A SKILL.md

    /// The name and description of the frontmatter, the folder's name when it has none, and the text below it.
    static func readSkillFile(_ text: String, folder: String) throws -> SkillText {
        var clean = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if clean.hasPrefix("\u{FEFF}") { clean.removeFirst() }
        var fields: [String: String] = [:], key = "", body = clean
        if let front = groups(clean, #"^---[ \t]*\n([\s\S]*?)\n---[ \t]*(?:\n|$)"#) {
            body = String(clean.dropFirst(front[0].count))
            for line in front[1].components(separatedBy: "\n") {
                if let start = groups(line, #"^([A-Za-z_-]+):[ \t]*(.*)$"#) {
                    key = start[1].lowercased()
                    // An indented line goes on with the value above, as after ">-" and "|".
                    fields[key] = matches(start[2].trimmingCharacters(in: .whitespaces), "^[>|][+-]?$") ? "" : start[2]
                } else if !key.isEmpty, line.first?.isWhitespace == true { fields[key, default: ""] += " " + line.trimmingCharacters(in: .whitespaces) }
            }
        }
        func value(_ name: String) -> String {
            var found = (fields[name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if found.count >= 2, let quote = found.first, quote == "\"" || quote == "'", found.last == quote { found = String(found.dropFirst().dropLast()) }
            return found.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        }
        let instructions = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instructions.isEmpty else { throw WFShopProblem("This SKILL.md has no instructions in it.") }
        guard instructions.utf16.count <= textMax else { throw WFShopProblem("This skill is too long: at most \(WFOutputs.count(textMax)) characters fit.") }
        let name = value("name")
        return SkillText(name: String((name.isEmpty ? folder : name).prefix(80)), description: String(value("description").prefix(500)), instructions: instructions)
    }

    /// The skills in a repository's zip: every SKILL.md, by its frontmatter, with its folder's name when it has none. In
    /// the order of their names, at most 300. With a skill named, the one with that name or in that folder. The text
    /// files of a skill's own folder are kept with it; `size` is how long a file says it is, so a large one is not unpacked.
    static func skillsIn(names: [String], text: (String) -> String?, size: (String) -> Int? = { _ in nil }, source: Source) throws -> [SkillText] {
        let sorted = names.sorted()
        var found: [(skill: SkillText, folder: String)] = []
        for name in names.sorted() {
            let parts = name.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard parts.last == "SKILL.md", !parts.contains("..") else { continue }
            // The first folder is the zip's own (repo-main): a SKILL.md right in it is the repository's one skill.
            let folder = parts.count > 2 ? parts[parts.count - 2] : source.repo
            // A SKILL.md that cannot be read is left out.
            guard let main = text(name), main.utf16.count <= fileMax, var skill = try? readSkillFile(main, folder: folder) else { continue }
            if found.contains(where: { $0.skill.name.lowercased() == skill.name.lowercased() }) { continue }
            // The text files beside it: its references and templates. A SKILL.md at the top of the repository has the whole
            // repository beside it, so none are kept.
            let home = parts.dropLast().joined(separator: "/") + "/"
            var room = filesTextMax
            for other in parts.count > 2 ? sorted.filter({ $0.hasPrefix(home) }) : [] {
                let rel = String(other.dropFirst(home.count))
                guard skill.files.count < filesMax, rel.range(of: textFile, options: [.regularExpression, .caseInsensitive]) != nil,
                      rel.range(of: leftOut, options: [.regularExpression, .caseInsensitive]) == nil, !rel.split(separator: "/").contains(".."),
                      (size(other) ?? 0) <= fileTextMax, let body = text(other) else { continue }
                let length = body.utf16.count
                guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, length <= fileTextMax, length <= room, !body.unicodeScalars.contains("\u{0}") else { continue }
                room -= length
                skill.files.append(WFSkillFile(path: rel, text: body))
            }
            found.append((skill, folder))
        }
        guard !found.isEmpty else { throw WFShopProblem(noSkills(source)) }
        let all = found.map(\.skill).sorted { $0.name.compare($1.name, options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en")) == .orderedAscending }
        let only = source.skill.trimmingCharacters(in: .whitespacesAndNewlines)
        if only.isEmpty { return Array(all.prefix(listMax)) }
        let want = only.lowercased()
        guard let one = found.first(where: { $0.skill.name.lowercased() == want }) ?? found.first(where: { $0.folder.lowercased() == want }) else {
            throw WFShopProblem(noSuchSkill(source, only, Array(all.prefix(listMax))))
        }
        return [one.skill]
    }

    static func skillsIn(zip data: Data, source: Source) throws -> [SkillText] {
        // What came is not a zip.
        guard let zip = try? WFReadable.Zip(data) else { throw WFShopProblem(noSkills(source)) }
        return try skillsIn(names: zip.names, text: { name in (try? zip.data(name)).flatMap { $0 }.flatMap { $0.count <= fileMax ? String(data: $0, encoding: .utf8) : nil } }, size: zip.size, source: source)
    }

    // MARK: The company's skills

    /// What stops a found skill from being added: a skill of that name that the CEO wrote, took from the library or that
    /// an agent learned is left alone. An imported one is replaced by the new text.
    static func taken(_ skills: [WFSkill], _ name: String) -> WFSkill? {
        let want = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return skills.first { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == want }
    }
    static func blocks(_ old: WFSkill?) -> Bool { old.map { $0.source != "imported" || $0.isLearned } ?? false }
    /// The page shows Added for a skill that is there already: an imported skill with that name.
    static func isAdded(_ skills: [WFSkill], _ name: String) -> Bool { taken(skills, name).map { $0.source == "imported" && !$0.isLearned } ?? false }

    /// The skill as it joins the company's skills: a new one, or the imported one of that name with the new text.
    static func skill(from found: SkillText, replacing old: WFSkill?, at now: Date = Date()) -> WFSkill {
        var skill = old ?? WFSkill()
        if old == nil { skill.name = found.name }
        skill.description = String(found.description.prefix(500))
        skill.instructions = String(found.instructions.prefix(textMax))
        skill.source = "imported"
        skill.files = found.files
        skill.updatedAt = now
        return skill
    }
}

// MARK: Fetching

/// Downloads a public GitHub repository as one zip: https only, that host only, no redirect to another host followed,
/// at most 30 MB, 20 seconds. No sign-in and no GitHub API.
final class WFSkillFetcher: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var received = Data(), tooLarge = false, strayed = false, limit = WFSkillShop.maxBytes
    private var done: CheckedContinuation<(Data, HTTPURLResponse?, Error?), Never>?

    /// `base` is for tests only: the app that people install asks codeload.github.com.
    static func find(_ source: WFSkillShop.Source, base: String? = nil) async throws -> WFSkillShop.Found {
        guard let url = URL(string: base.map { WFSkillShop.zipURL(source, base: $0) } ?? WFSkillShop.zipURL(source)), base != nil || url.scheme == "https" else { throw WFShopProblem(WFSkillShop.notFound(source)) }
        let fetcher = WFSkillFetcher(), configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = TimeInterval(WFSkillShop.seconds)
        configuration.timeoutIntervalForRequest = TimeInterval(WFSkillShop.seconds)
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration, delegate: fetcher, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("application/zip", forHTTPHeaderField: "Accept")
        let (data, response, error) = await withCheckedContinuation { waiting in
            fetcher.lock.withLock { fetcher.done = waiting }
            session.dataTask(with: request).resume()
        }
        if fetcher.tooLarge { throw WFShopProblem(WFSkillShop.tooLarge(source)) }
        if fetcher.strayed { throw WFShopProblem(WFSkillShop.notFound(source)) }
        if let error { throw WFShopProblem((error as? URLError)?.code == .timedOut ? WFSkillShop.slow : WFSkillShop.offline) }
        guard let response else { throw WFShopProblem(WFSkillShop.offline) }
        if response.statusCode == 404 || (300..<400).contains(response.statusCode) { throw WFShopProblem(WFSkillShop.notFound(source)) }
        guard (200..<300).contains(response.statusCode) else { throw WFShopProblem(WFSkillShop.offline) }
        return WFSkillShop.Found(from: source.label, skills: try WFSkillShop.skillsIn(zip: data, source: source))
    }

    private func finish(_ response: HTTPURLResponse?, _ error: Error?) {
        let waiting = lock.withLock { () -> CheckedContinuation<(Data, HTTPURLResponse?, Error?), Never>? in defer { done = nil }; return done }
        waiting?.resume(returning: (received, response, error))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // Never to another host.
        let same = request.url?.host == task.originalRequest?.url?.host && request.url?.scheme == task.originalRequest?.url?.scheme
        if !same { strayed = true }
        completionHandler(same ? request : nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if response.expectedContentLength > Int64(limit) { tooLarge = true; completionHandler(.cancel); return }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        received.append(data)
        if received.count > limit { tooLarge = true; dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish(task.response as? HTTPURLResponse, tooLarge || strayed ? nil : error)
    }
}
