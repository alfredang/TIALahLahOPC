import Foundation
import CoreGraphics

// What the Live team view shows, worked out from the run records, and what dropping something on the
// org chart does. No views here, so scripts/test-workforce.swift covers it. The same rules as the
// Windows app (shared/workforce/live.ts and src/workforce/OrgChart.tsx).

/// What a member is doing. There is no percentage: no one knows how far a model has got.
struct WFLiveStatus: Equatable {
    enum State: String { case idle, thinking, waiting, done, failed }
    var state = State.idle
    var runId: String?
    /// While waiting: the member it waits for.
    var waitingFor: String?
}

/// One line of the "Live activity" list.
struct WFActivity: Identifiable, Equatable {
    enum Kind { case start, step, done, failed }
    var id: String
    var at: Date
    var kind: Kind
    var memberId: String
    /// Who gave the work, and gets the answer; nil for the task itself.
    var fromId: String?
    var text = ""
    var detail = ""
}

/// One line of the Execution log: something that happened in any of the work on this device.
struct WFLogLine: Identifiable, Equatable {
    enum Kind: String { case started = "Started", tool = "Tool", handoff = "Hand-off", note = "Note", finished = "Finished", failed = "Failed" }
    var id: String
    var at: Date
    var kind: Kind
    var memberId = ""
    /// Who did it: an agent, or this Mac for a program.
    var name: String
    /// The task it belongs to: its first run, or the job.
    var work: String
    var title = ""
    var detail = ""
    /// The one line that shows before it is opened.
    var line: String {
        let text = [title, detail.split(whereSeparator: \.isNewline).joined(separator: " ")].filter { !$0.isEmpty }.joined(separator: ": ")
        return text.count > 300 ? text.prefix(300) + "…" : text
    }
    var full: String { [title, detail].filter { !$0.isEmpty }.joined(separator: "\n") }
}

struct WFLogFilter: Equatable {
    enum State: String { case all, running, failed }
    var work: String?
    /// The name shown on the line, so a program's lines can be picked too.
    var name: String?
    var state = State.all
}

/// One entry of CEO Update (spec section 23): what an agent reports to the CEO at the end of a task or a scheduled run.
struct WFUpdate: Identifiable, Equatable {
    enum Kind: String { case report, task }
    var id: String
    /// Its run. A report with several things for the CEO has one entry for each.
    var runId = ""
    var at: Date
    var memberId = ""
    var name: String
    /// The thing itself for a report (spec section 39), the task for a task.
    var title: String
    /// The job the report comes from, when the title is what it found.
    var source = ""
    /// The title is a `CEO:` line of the report.
    var isPoint = false
    /// How many more findings a report without `CEO:` lines has.
    var more = 0
    var text: String
    var failed = false
    var kind = Kind.task
    /// What it is about (spec section 39). A run that failed is a risk.
    var topics: [WFTopic] = []

    /// The first two lines of the answer. Empty when the title says it already.
    var summary: String {
        guard source.isEmpty else { return "" }
        // A link shows its words only: cut in the middle of its address it would show as code.
        let lines = text.split(whereSeparator: \.isNewline).map { WFHeadline.linkless(WFLinks.linked(WFLinks.withoutLast(String($0)))).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let two = lines.prefix(2).joined(separator: " ")
        return two.count > 240 ? two.prefix(240) + "…" : two
    }

    /// The ends of the top-level runs, the newest first. A chat, a look back and a report with nothing to tell are left out.
    static func all(_ runs: [WFRun]) -> [WFUpdate] {
        // The same sentence again within two days is told once, whichever job says it: the first time.
        var shown: [String: Date] = [:]
        let told = runs.flatMap(entries).enumerated().sorted { $0.element.at != $1.element.at ? $0.element.at < $1.element.at : $0.offset < $1.offset }.map(\.element).filter { entry in
            guard entry.isPoint else { return true }
            let key = entry.title.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
            if let before = shown[key], entry.at.timeIntervalSince(before) < repeatAfter { return false }
            shown[key] = entry.at
            return true
        }
        return newestFirst(told)
    }
    static let repeatAfter: TimeInterval = 2 * 86_400

    /// Of one time, in the order of the report.
    static func newestFirst(_ updates: [WFUpdate]) -> [WFUpdate] {
        updates.enumerated().sorted { $0.element.at != $1.element.at ? $0.element.at > $1.element.at : $0.offset < $1.offset }.map(\.element)
    }

    private static func entries(_ run: WFRun) -> [WFUpdate] {
        guard run.parentRunId == nil, run.status != .running, !["chat", "review", WFMemoryTidy.origin, WFOnboarding.origin, WFTraining.origin, WFOntologyScan.origin].contains(run.origin) else { return [] }
        let failed = run.status == .failed
        let isReport = ["job", "jobnow", "schedule"].contains(run.origin)
        let (points, said) = isReport ? WFTopic.read(run.output, at: run.startedAt) : (nil, run.output.trimmingCharacters(in: .whitespacesAndNewlines))
        // `CEO: none`: nothing in it is for the CEO. It stays with the job's executions.
        if !failed, points == [] { return [] }
        if !failed, said.isEmpty || said.hasPrefix("[SILENT]") || said.hasSuffix("[SILENT]") { return [] }
        let first = run.input.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let job = "Scheduled job: "
        let goal = run.origin == WFGoalLoop.origin ? WFGoalLoop.name(inTask: run.input).map { "Goal: " + WFUpdate.short($0, 74) } : nil
        let name = goal ?? (run.origin.hasPrefix("job") && first.hasPrefix(job) ? String(first.dropFirst(job.count)) : WFUpdate.short(run.input, 80))
        var entry = WFUpdate(id: run.id, runId: run.id, at: run.endedAt ?? run.startedAt, memberId: run.memberId, name: run.memberName, title: name,
                             text: failed ? (run.error.isEmpty ? "It did not finish." : run.error) : said, failed: failed,
                             kind: isReport ? .report : .task, topics: failed ? [.risk] : [])
        guard isReport, !failed else { return [entry] }
        let told = (points ?? []).filter { !$0.text.isEmpty }
        guard told.isEmpty else {
            return told.enumerated().map { index, point in
                var one = entry
                one.isPoint = true
                (one.id, one.title, one.source, one.topics) = (index == 0 ? run.id : "\(run.id)#\(index + 1)", point.text, name, point.topics)
                return one
            }
        }
        entry.topics = points.map { all in WFTopic.allCases.filter { topic in all.contains { $0.topics.contains(topic) } } } ?? WFTopic.named(name)
        if let headline = WFHeadline.of(said) { (entry.title, entry.more, entry.source) = (headline.text, headline.more, name) }
        return [entry]
    }

    /// What the jobs told the CEO in the last two days, for the next run of any of them: the agent gives a line again only when
    /// something changed (spec section 39). `updates` is what CEO Update shows.
    static func toldBefore(_ updates: [WFUpdate], now: Date = Date()) -> String {
        let told = updates.filter { !$0.failed && !$0.source.isEmpty && now.timeIntervalSince($0.at) < repeatAfter }.prefix(40)
        guard !told.isEmpty else { return "" }
        return "## What the CEO already has, from this job and the others\nGive none of these a `CEO:` line again, also not in other words, unless something about it changed since or its deadline is today.\n"
            + told.map { "- \($0.title)" }.joined(separator: "\n")
    }

    static func short(_ text: String, _ limit: Int) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > limit ? "\(line.prefix(limit - 1))…" : line
    }

    /// Which entries the owner has opened, on this device.
    static let openedKey = "ceoUpdate.opened"
    static func unopened(_ updates: [WFUpdate], on day: Date = Date(), calendar: Calendar = .current, defaults: UserDefaults = .standard) -> Int {
        let opened = Set(defaults.stringArray(forKey: openedKey) ?? [])
        return updates.filter { calendar.isDate($0.at, inSameDayAs: day) && !opened.contains($0.id) }.count
    }
    static func markOpened(_ id: String, defaults: UserDefaults = .standard) {
        var opened = defaults.stringArray(forKey: openedKey) ?? []
        guard !opened.contains(id) else { return }
        opened.append(id)
        defaults.set(Array(opened.suffix(1_000)), forKey: openedKey)
    }
}

/// What a report is about (spec section 39): the three things CEO Update is for.
enum WFTopic: String, CaseIterable {
    case opportunity, risk, schedule

    var name: String { switch self { case .opportunity: "Opportunity"; case .risk: "Risk"; case .schedule: "Schedule" } }

    /// One thing a report has for the CEO.
    struct Point: Equatable {
        var topics: [WFTopic]
        /// One plain sentence. Empty when the line names the topics only.
        var text = ""
    }

    /// Goes with a job's instructions when its reports show in CEO Update.
    static let rule = "Begin the report with what in it is for the CEO: one line for each thing, the most important first, five lines at most. A line is `CEO:`, one word, a colon and one plain sentence of at most 18 words that says who or what it is and what the CEO has to do. The word is opportunity (a chance to grow revenue that can still be won: a new client, a bigger or repeat order, a group or in-house class, a tender, a partnership, or a new product that buyers ask for; and every quotation to send, re-send or follow up, also for a sale already agreed), risk (a deadline, a complaint, money, security, a client or a sizeable sale that could be lost, or something serious that went wrong) or schedule (an important or clashing appointment). Routine work is not an opportunity: one person asking about a product or a course, a registration, a payment, support, or the other paperwork of a sale already agreed, such as an invoice. It gets no line. Neither does a small thing that staff can settle, such as one learner who cannot register, upload a file or log in, or a change of laptop or room. Do not call it a risk to give it a line. For example: `CEO: risk: The hall is not confirmed for Friday; call the venue today.` Give a line only to what is new in this report or has become urgent since the last one, and that the CEO can act on now. So no line for what is still open from before, for what is settled, or for what waits for somebody else; those stay in the full report. When nothing is left, write the one line `CEO: none`. After these lines comes the full report. The app shows the lines in CEO Update and takes them off the report."

    /// The `CEO:` lines at the start of a report, and the report without them. Nil when there are none; empty for `CEO: none`.
    /// With the time of the run, its weekdays are put right.
    static func read(_ report: String, at: Date? = nil) -> (points: [Point]?, text: String) {
        var rest = (at.map { WFWeekday.corrected(report, at: $0) } ?? report).trimmingCharacters(in: .whitespacesAndNewlines)
        var points: [Point]?
        while true {
            let end = rest.firstIndex(where: \.isNewline) ?? rest.endIndex
            guard let point = point(String(rest[..<end])) else { break }
            points = (points ?? []) + (point.topics.isEmpty ? [] : [point])
            rest = rest[end...].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Only the lines: they are the report.
        if rest.isEmpty, let points { rest = points.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n") }
        return (points, rest)
    }

    /// One line; nil when it is part of the report, such as a sentence that happens to start so.
    private static func point(_ line: String) -> Point? {
        let plain = WFHeadline.plain(line)
        guard plain.lowercased().hasPrefix("ceo:") else { return nil }
        let said = plain.dropFirst(4).trimmingCharacters(in: .whitespaces)
        let label = said.prefix { $0.isLetter || $0 == "," || $0 == "&" || $0 == " " }
        let words = label.lowercased().split { !$0.isLetter }.map(String.init).filter { $0 != "and" }
        let after = said[label.endIndex...].drop { ":.–—- ".contains($0) }
        if words == ["none"] { return after.isEmpty ? Point(topics: []) : nil }
        let topics = words.compactMap(WFTopic.init(rawValue:))
        guard !words.isEmpty, topics.count == words.count else { return nil }
        return Point(topics: allCases.filter(topics.contains), text: String(after))
    }

    /// The topics of a report without the line, by its job's or page's name.
    static func named(_ name: String) -> [WFTopic] {
        let name = name.lowercased()
        func has(_ words: String...) -> Bool { words.contains { name.contains($0) } }
        var topics: [WFTopic] = []
        if has("opportunit", "business brief", "business strategy") { topics.append(.opportunity) }
        if has("risk", "project update") { topics.append(.risk) }
        if has("morning brief", "daily brief") { topics.append(.schedule) }
        return topics
    }
}

/// CEO Update on the phone (spec section 61). The agents run on the Mac, and its runs stay there; so the Mac keeps one page in
/// iCloud with what they told the CEO, and the phone reads the lines out of it.
enum WFCEOPage {
    /// The page's name in iCloud. There is one, and it is written over.
    static let file = "ceo-update.html"
    static let title = "CEO Update"
    /// After this a line is old news: an agent says it again when it still matters.
    static let keep: TimeInterval = 3 * 86_400
    /// A section holds the key things only.
    static let most = 5

    struct Line: Codable, Equatable, Identifiable {
        var id: String
        /// Its run, for a line of this device. Empty for one from the Mac, whose runs are not here.
        var runId = ""
        var at: Date
        var topics: [String]
        var title: String
        var source: String
        var text: String
        var failed = false
    }

    /// The entries that have a topic, the newest first. The answer to a task has none.
    static func lines(_ updates: [WFUpdate], now: Date = Date()) -> [Line] {
        WFUpdate.newestFirst(updates).filter { !$0.topics.isEmpty && isNews($0.at, now: now) }.prefix(20).map { one in
            Line(id: one.id, runId: one.runId, at: one.at, topics: one.topics.map(\.rawValue), title: one.title,
                 source: one.source.isEmpty ? one.name : one.source, text: String(one.text.prefix(8_000)), failed: one.failed)
        }
    }

    /// What one section shows. A line with several topics is in one section only: a risk is an alert before anything else.
    static func section(_ topic: WFTopic, of lines: [Line], now: Date = Date()) -> [Line] {
        var seen = Set<String>()
        return Array(lines.enumerated().sorted { $0.element.at != $1.element.at ? $0.element.at > $1.element.at : $0.offset < $1.offset }.map(\.element)
            .filter { isNews($0.at, now: now) && home($0) == topic && seen.insert($0.title.lowercased()).inserted }.prefix(most))
    }

    /// The one section a line is in. Also decides what goes to the phone as a notification (`WFPhoneAlerts`, spec section 73).
    static func home(_ line: Line) -> WFTopic? {
        let topics = line.topics.compactMap(WFTopic.init(rawValue:))
        return [.risk, .opportunity, .schedule].first(where: topics.contains)
    }
    private static func isNews(_ at: Date, now: Date) -> Bool { now.timeIntervalSince(at) < keep }

    private static let open = "<script type=\"application/json\" id=\"ceo-update\">"

    /// The page: a plain list to read, and the same lines as data.
    static func html(_ lines: [Line]) -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        let shared = lines.map { line in var line = line; line.runId = ""; return line }
        // `<` as an escape, so that no text can end the script.
        let data = ((try? encoder.encode(shared)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]").replacingOccurrences(of: "<", with: "\\u003c")
        func safe(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        let list = lines.map { "<li>\(safe($0.title)) <small>\(safe($0.source))</small></li>" }.joined()
        return "<!doctype html><html><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width\"><title>\(title)</title></head>"
            + "<body style=\"font-family:-apple-system;padding:20px\"><h1>\(title)</h1><ul>\(list)</ul>\(open)\(data)</script></body></html>"
    }

    /// The lines of a page. None when it is not such a page.
    static func read(_ html: String) -> [Line] {
        guard let start = html.range(of: open), let end = html.range(of: "</script>", range: start.upperBound..<html.endIndex) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([Line].self, from: Data(html[start.upperBound..<end.lowerBound].utf8))) ?? []
    }
}

/// The weekdays of a report (spec section 39). A model knows the date from the mail and works out the weekday itself, at times for the wrong year.
enum WFWeekday {
    private static let days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    private static let utc: Calendar = { var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!; return calendar }()
    /// `Mon 5 Jan 2027`, `Mon, Jan 5` and `5 Jan (Mon)`.
    private static let pattern: NSRegularExpression = {
        func day(_ n: Int) -> String { "(?<w\(n)>Mon(?:day)?|Tue(?:s(?:day)?)?|Wed(?:nesday)?|Thu(?:r(?:s(?:day)?)?)?|Fri(?:day)?|Sat(?:urday)?|Sun(?:day)?)" }
        func month(_ n: Int) -> String { "(?<m\(n)>Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|June?|July?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)" }
        func date(_ n: Int) -> String { "(?<d\(n)>[0-9]{1,2})(?:st|nd|rd|th)?" }
        func year(_ n: Int) -> String { "(?:,? (?<y\(n)>20[0-9]{2}))?" }
        return try! NSRegularExpression(pattern: "\\b\(day(1))[.,]? \\(?\(date(1)) \(month(1))\(year(1))\\b|\\b\(day(2))[.,]? \\(?\(month(2)) \(date(2))\(year(2))\\b|\\b\(date(3)) \(month(3))\(year(3)) \\(\(day(3))\\)")
    }()

    static func corrected(_ text: String, at: Date) -> String {
        let whole = text as NSString, result = NSMutableString(string: text)
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: whole.length)).reversed() {
            func part(_ name: String) -> (text: String, range: NSRange)? {
                for n in 1...3 { let range = match.range(withName: "\(name)\(n)"); if range.location != NSNotFound { return (whole.substring(with: range), range) } }
                return nil
            }
            guard let word = part("w"), let day = part("d").flatMap({ Int($0.text) }), let named = part("m"), let month = months.firstIndex(of: String(named.text.prefix(3))),
                  let right = weekday(day: day, month: month + 1, year: part("y").flatMap { Int($0.text) }, at: at), !word.text.hasPrefix(right.prefix(3)),
                  !isQuoted(whole, before: match.range.location) else { continue }
            result.replaceCharacters(in: word.range, with: word.text.hasSuffix("day") ? right : String(right.prefix(3)))
        }
        return result as String
    }

    private static func weekday(day: Int, month: Int, year: Int?, at: Date) -> String? {
        let now = utc.component(.year, from: at)
        if let year, abs(year - now) > 2 { return nil }
        let dates = (year.map { [$0] } ?? [now - 1, now, now + 1]).compactMap { year -> Date? in
            let parts = DateComponents(year: year, month: month, day: day)
            return utc.date(from: parts).flatMap { utc.component(.day, from: $0) == day && utc.component(.month, from: $0) == month ? $0 : nil }
        }
        guard let date = dates.min(by: { abs($0.timeIntervalSince(at)) < abs($1.timeIntervalSince(at)) }), year != nil || abs(date.timeIntervalSince(at)) <= 100 * 86_400 else { return nil }
        return days[utc.component(.weekday, from: date) - 1]
    }

    /// Inside double quotes on its line: somebody else's words.
    private static func isQuoted(_ text: NSString, before end: Int) -> Bool {
        let line = text.substring(to: end).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).last ?? ""
        if let open = line.lastIndex(of: "\u{201C}"), !line[open...].contains("\u{201D}") { return true }
        return line.filter { $0 == "\"" }.count % 2 == 1
    }

    /// What goes with a job's instructions.
    static func rule(_ now: Date = Date(), calendar: Calendar = .current) -> String {
        func said(_ date: Date) -> String { "\(calendar.component(.day, from: date)) \(months[calendar.component(.month, from: date) - 1])" }
        let today = calendar.startOfDay(for: now), weekday = calendar.component(.weekday, from: today)
        let mondays = (0..<10).compactMap { calendar.date(byAdding: .day, value: (15 - weekday) % 7 + 1 + $0 * 7, to: today) }.map(said)
        return "Today is \(days[weekday - 1]) \(said(today)) \(calendar.component(.year, from: today)). The next Mondays are \(mondays.joined(separator: ", ")). Check the weekday of every date you write against them. When a mail or a page gives a weekday and a date that do not fit, say so and cite it in double quotes."
    }
}

/// The shape of a report and the links in it (spec section 53).
enum WFLinks {
    /// Goes with a job's instructions when its reports show in CEO Update, after the rule for the `CEO:` lines.
    static let rule = "Write the full report so that the CEO can act from it, without headings, in this shape. First one point for each thing that needs somebody to act, the most urgent first. A point starts with `• `, then the thing in bold with a colon (who or what, in a few words), then when it is due in bold when it has a time (`**Today.**`, `**As soon as possible.**`, `**By Mon 4 Jan.**`), then in one or two sentences what happened and who does what next. Then one short paragraph for what is settled or only to know. Then one last paragraph on the CEO's own day: what is on, and what to check before it. A point or a sentence that comes from an email ends with `Email`, a space and the email's address in round brackets. The address is the one the tool gave for that email. When the tool gave none it is `https://mail.google.com/mail/u/?authuser=<the mailbox the email is in, with %40 for @>#all/<the id of the email or of its thread>`. Use only an id and a mailbox that a tool gave you; without them leave the link out. Never write `/mail/u/0/`. For example: `• **Hall booking:** **Today.** The venue holds Friday only with the deposit; Finance pays it and sends the slip. Email (https://mail.google.com/mail/u/?authuser=office%40example.com#all/18c2f0a1b2c3d4e5)`. This goes before what the job's instructions say about the shape of the answer. What they say about content, sources and files still holds."

    private static let address = #"[\x21\x23-\x27\x2A-\x3B\x3D\x3F-\x7E]"#
    private static let word = #"[^\s()\[\]{}（）.,;:!?。，；：！？、]+"#
    /// 1: what stays as it is. 2 and 3: a word and its address in brackets. 4: any other address.
    private static let found = try! NSRegularExpression(pattern:
        #"(`[^`\n]*`|\[[^\]\n]+\]\([^)\s]*\)|<https?://[^>\s]+>)"#
        + "|(\(word)) ?[(（](https://\(address)+(?:\\(\(address)*\\)\(address)*)*)[)）]"
        + #"|(https://[\x21\x23-\x3B\x3D\x3F-\x7E]+)"#)
    private static let last = try! NSRegularExpression(pattern: "\\s*\(word) ?[(（]https://[^\\s（）]*[)）]\\s*$")

    /// The report as Markdown in which every address is a link.
    static func linked(_ text: String) -> String {
        let whole = text as NSString
        var out = "", at = 0
        for match in found.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            func part(_ index: Int) -> String? { match.range(at: index).location == NSNotFound ? nil : whole.substring(with: match.range(at: index)) }
            out += whole.substring(with: NSRange(location: at, length: match.range.location - at))
            at = match.range.location + match.range.length
            if let word = part(2), let address = part(3) {
                out += "[\(word)](\(safe(address)))"
            } else if let all = part(4) {
                var address = all
                while let end = address.last, ".,;:!?'\"".contains(end) || (end == ")" && address.filter { $0 == ")" }.count > address.filter { $0 == "(" }.count) { address.removeLast() }
                let site = URLComponents(string: address)?.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? ""
                out += site.isEmpty ? all : "[\(site)](\(safe(address)))" + all.dropFirst(address.count)
            } else {
                out += whole.substring(with: match.range)
            }
        }
        return out + whole.substring(from: at)
    }
    private static func safe(_ address: String) -> String { address.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29") }

    /// A line without the `Word (address)` at its end: in a title that is a source, not part of the sentence.
    static func withoutLast(_ line: String) -> String {
        last.stringByReplacingMatches(in: line, range: NSRange(location: 0, length: (line as NSString).length), withTemplate: "")
    }

    /// Only `https` links open. An agent's report is material: it cannot start another program or open a file.
    static func opens(_ link: URL) -> Bool { link.scheme?.lowercased() == "https" }

    /// The report to show: bold and links, line breaks kept. A link that does not open shows its words only.
    static func rich(_ text: String) -> AttributedString {
        guard var shown = try? AttributedString(markdown: linked(text), options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return AttributedString(text) }
        for range in shown.runs.filter({ $0.link.map { !opens($0) } == true }).map(\.range) { shown[range].link = nil }
        return shown
    }

    /// An answer in the chat: bold, code and links as the agent wrote them, line breaks kept. An https address opens in
    /// the browser; a link of any other kind (`planner://`, `file://`) shows its words only, so an answer cannot start
    /// another program or open a file (spec sections 53 and 71).
    static func answer(_ text: String) -> AttributedString {
        guard var shown = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return AttributedString(text) }
        for range in shown.runs.filter({ $0.link.map { !opens($0) } == true }).map(\.range) { shown[range].link = nil }
        return shown
    }
}

/// The title of a report that has no `CEO:` lines (spec section 39): its first finding.
enum WFHeadline {
    static let limit = 140

    /// A link's words without its address; one that stands in brackets at the end of a sentence, a source, goes.
    static func linkless(_ text: String) -> String {
        text.replacingOccurrences(of: #"\[([^\]\n]+)\]\([^)\s]*\)"#, with: "$1", options: .regularExpression)
    }

    /// A line without its Markdown marks, list mark and sources.
    static func plain(_ line: String) -> String {
        let bare = WFLinks.withoutLast(line).replacingOccurrences(of: #"\s*\(\[[^\]\n]+\]\([^)\s]*\)\)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^\s*(?:[-*•]|\d+[.)])\s+"#, with: "", options: .regularExpression)
        return linkless(WFLinks.linked(bare)).filter { $0 != "*" && $0 != "`" }.trimmingCharacters(in: CharacterSet(charactersIn: "_ \t"))
    }

    private static func mark(_ line: Substring) -> String? {
        guard let found = line.range(of: #"^(?:[-*•]|\d+[.)])\s+"#, options: .regularExpression) else { return nil }
        return line[found].first!.isNumber ? "1" : String(line[found].first!)
    }

    /// The first point of the first list and how many more points the list has; without a list the first line that is not a heading.
    static func of(_ report: String) -> (text: String, more: Int)? {
        let lines = report.split(whereSeparator: \.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }
        guard let first = lines.firstIndex(where: { mark($0) != nil }), !plain(String(lines[first])).isEmpty else {
            let prose = lines.filter { line in
                let bare = line.trimmingCharacters(in: .whitespaces)
                return !(bare.hasPrefix("#") || bare.hasSuffix(":") || (bare.hasPrefix("**") && bare.hasSuffix("**"))) && !plain(bare).isEmpty
            }
            // A line without a sentence, such as the report's own name and date, only when there is no other.
            let line = prose.first { $0.range(of: #"[.!?](\W|$)"#, options: .regularExpression) != nil } ?? prose.first
            return line.map { (WFUpdate.short(plain(String($0)), limit), 0) }
        }
        // Indented lines belong to the point above them; the next heading ends the list.
        let more = lines[(first + 1)...].filter { $0.first?.isWhitespace != true }.prefix { mark($0) == mark(lines[first]) }.count
        return (WFUpdate.short(plain(String(lines[first])), limit), more)
    }
}

/// What a scheduled job tells the CEO, in CEO Update and on the phone (spec section 23).
enum WFTelling: String, CaseIterable {
    /// `execution`: nothing, not even a failure; its runs are on Agentic workflows ▸ Execution.
    case everything, act, phone, problems, execution

    /// The job's setting; without one an agent tells everything and a program only its problems.
    static func of(_ setting: String?, agent: Bool) -> WFTelling {
        let chosen = setting.flatMap(WFTelling.init(rawValue:))
        return agent ? chosen ?? .everything : chosen == .everything || chosen == .execution ? chosen! : .problems
    }
    /// Whether a report shows in CEO Update. One that does not is on the job's Execution tab only.
    func shows(failed: Bool) -> Bool { self != .execution && (failed || self == .everything || self == .act) }
    /// Whether a report goes to the phone, for a job that tells the phone.
    var phones: Bool { self != .problems && self != .execution }

    var name: String {
        switch self { case .everything: "Everything it reports"; case .act: "Only what I must act on"; case .phone: "On my phone only, when I must act"; case .problems: "Only problems"; case .execution: "Nothing: Execution only" }
    }
    /// The first point of the box Report to the CEO (spec section 27).
    var point: String {
        switch self {
        case .everything: "The answer appears in CEO Update"
        case .act: "Only what the CEO must act on or decide appears in CEO Update"
        case .phone, .problems: "Only a run that failed appears in CEO Update"
        case .execution: "Nothing appears in CEO Update"
        }
    }
    /// Goes with the job's instructions.
    var rule: String? {
        guard self == .act || self == .phone else { return nil }
        return "The CEO wants to hear from this job only what matters to a CEO: a client, a sale, a quote, an order or a payment; a deadline or an officer's request; an important or clashing appointment; a decision, or a step only the CEO can take. Leave out routine status, work that went as planned, problems that clear by themselves, and small things that staff can settle, also when a client wrote them: one person asking about a product or a course, one learner who cannot register, upload a file or log in, a change of laptop or room. This goes before what the instructions above say about reporting. When nothing of that kind is new, answer exactly [SILENT]."
    }
}

/// A run of a program by the scheduler. An agent's run is a `WFRun`.
struct WFProgramRun: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var job: String
    var at: Date
    var seconds = 0
    var failed = false
    var text = ""
    /// Started with Run now.
    var byHand: Bool?

    var quiet: Bool { !failed && text.isEmpty }
    var ended: Date { at.addingTimeInterval(Double(seconds)) }

    /// The runs that are kept, the newest first: for each job its newest quiet ones, and the newest that said something.
    static func kept(_ runs: [WFProgramRun], quiet: Int = 100, telling: Int = 200) -> [WFProgramRun] {
        var quietOnes: [String: Int] = [:], tellingOnes = 0
        return runs.filter { run in
            if run.quiet { quietOnes[run.job, default: 0] += 1; return quietOnes[run.job]! <= quiet }
            tellingOnes += 1
            return tellingOnes <= telling
        }
    }

    /// The runs, newest first, that CEO Update shows: a failure that goes on is told once, by its first run.
    static func told(_ runs: [WFProgramRun], telling: (String) -> WFTelling) -> [WFProgramRun] {
        var failing: Set<String> = [], shown: [WFProgramRun] = []
        for run in runs.reversed() {
            let goesOn = run.failed && failing.contains(run.job)
            if run.failed { failing.insert(run.job) } else { failing.remove(run.job) }
            if !goesOn, !run.text.isEmpty, telling(run.job).shows(failed: run.failed) { shown.append(run) }
        }
        return shown.reversed()
    }
}

/// One hand-over of a task (spec section 14): the task comes in, each piece of work goes out (`ask`) and its
/// answer comes back to whoever asked (`back`), and the first agent gives the final answer.
/// `from` and `to` are member ids; nil is the person or the trigger outside the team.
struct WFFlowStep: Identifiable, Equatable {
    enum Kind: String { case task, ask, back, answer }
    enum State: String { case done, running, failed }
    var kind: Kind
    var run: WFRun
    var from: String?
    var to: String?
    var state = State.done
    var id: String { "\(run.id):\(kind.rawValue)" }
}

/// One box of a task's steps in the Executions table (spec section 22).
struct WFExecStep: Identifiable, Equatable {
    enum State: String { case completed, failed, running, stopped, skipped, notReported, notReached }
    var id: String
    var title: String
    /// Who did it.
    var memberId: String?
    var state = State.completed
    var at: Date?
    /// The tools used, or the error.
    var detail = ""
    var asked = ""
    var answered = ""
}

/// A scheduled job read as a workflow (spec section 27): what it does in one line, and its steps as boxes.
struct WFWorkflowStep: Equatable {
    var title: String
    var points: [String] = []
    /// The `If …, …` sentences of its text (spec section 40).
    var decisions: [WFWorkflowDecision] = []
}

/// "If nothing waits, stop there." as a question and what is done on a yes.
struct WFWorkflowDecision: Equatable {
    var question: String
    var action: String
}

enum WFWorkflow {
    /// The number and the text of a line that starts a step: `1. Read` or `2) Pick`.
    private static func numbered(_ line: Substring) -> String? {
        let text = line.drop { $0 == " " || $0 == "\t" }
        let digits = text.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 2, let mark = text.dropFirst(digits.count).first, mark == "." || mark == ")" else { return nil }
        let rest = text.dropFirst(digits.count + 1)
        guard rest.first == " " else { return nil }
        return rest.trimmingCharacters(in: .whitespaces)
    }

    private static func bare(_ text: String) -> String {
        var text = text.trimmingCharacters(in: .whitespaces)
        while let first = text.first, "-*•".contains(first) { text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces) }
        return text
    }
    private static func point(_ text: String) -> String { String(bare(text).prefix(140)) }

    /// Five cron fields in words, for the usual shapes; the fields themselves otherwise.
    static func words(cron: String) -> String {
        let f = cron.split(separator: " ").map(String.init)
        guard f.count == 5 else { return cron }
        func step(_ field: String) -> Int? { field.hasPrefix("*/") ? Int(field.dropFirst(2)) : nil }
        if let n = step(f[0]), f[1...] == ["*", "*", "*", "*"] { return n == 1 ? "Every minute" : "Every \(n) minutes" }
        guard let minute = Int(f[0]) else { return "At \(cron)" }
        if let n = step(f[1]), f[2...] == ["*", "*", "*"] { return (n == 1 ? "Every hour" : "Every \(n) hours") + (minute == 0 ? "" : ", \(minute) minutes past") }
        if f[1] == "*", f[2...] == ["*", "*", "*"] { return minute == 0 ? "Every hour" : "Every hour, \(minute) minutes past" }
        // One hour, or a list of them: 9:00, 12:00 and 15:00.
        let hours = f[1].split(separator: ",").map { Int($0) }
        guard !hours.isEmpty, hours.allSatisfy({ $0.map { (0...23).contains($0) } ?? false }) else { return "At \(cron)" }
        let times = hours.compactMap { $0 }.map { String(format: "%d:%02d", $0, minute) }
        let time = times.count == 1 ? times[0] : "\(times.dropLast().joined(separator: ", ")) and \(times.last!)"
        let days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
        switch (f[2], f[3], f[4]) {
        case ("*", "*", "*"): return "Every day at \(time)"
        case ("*", "*", "1-5"): return "Monday to Friday at \(time)"
        case ("*", "*", let day):
            let names = day.split(separator: ",").compactMap { Int($0) }.filter { (0...7).contains($0) }.map { days[$0] }
            return names.isEmpty || names.count != day.split(separator: ",").count ? "At \(cron)" : "Every \(names.joined(separator: ", ")) at \(time)"
        case (let date, "*", "*"): return Int(date) == nil ? "At \(cron)" : "On day \(date) of every month at \(time)"
        default: return "At \(cron)"
        }
    }

    /// The first sentence of the instructions.
    static func summary(_ instructions: String) -> String {
        let line = instructions.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty && !$0.hasPrefix("#") } ?? ""
        guard let stop = line.range(of: ". ") else { return String(line.prefix(200)) }
        return String(line[..<stop.upperBound].trimmingCharacters(in: .whitespaces).prefix(200))
    }

    private static func capital(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    /// Where a title ends: the first full stop or colon with a space after it, or at the end of the line.
    private static func titleEnd(_ text: String) -> String.Index? {
        text.indices.first { index in
            guard text[index] == "." || text[index] == ":" else { return false }
            let next = text.index(after: index)
            return next == text.endIndex || text[next] == " "
        }
    }

    private static func sentences(_ text: String) -> [String] {
        var all: [String] = [], now = ""
        for character in text {
            if character == " ", let last = now.last, ".!?".contains(last) { all.append(now); now = "" } else { now.append(character) }
        }
        return (all + [now]).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Adds a line of text to a step: its `If …, …` sentences as decisions, the rest as one point.
    private static func add(_ line: String, to step: inout WFWorkflowStep, points limit: Int) {
        var rest: [String] = []
        for sentence in sentences(line) {
            guard step.decisions.count < 2, sentence.lowercased().hasPrefix("if "), let comma = sentence.firstIndex(of: ",") else { rest.append(sentence); continue }
            let question = sentence[..<comma].dropFirst(3).trimmingCharacters(in: .whitespaces)
            let action = sentence[sentence.index(after: comma)...].trimmingCharacters(in: .whitespaces)
            guard !question.isEmpty, !action.isEmpty else { rest.append(sentence); continue }
            step.decisions.append(WFWorkflowDecision(question: capital(String(question.prefix(60))) + "?", action: capital(String(action.prefix(140)))))
        }
        let text = point(rest.joined(separator: " "))
        if !text.isEmpty, step.points.count < limit { step.points.append(text) }
    }

    /// The numbered lines as steps. Nil when the instructions have none.
    static func steps(_ instructions: String) -> [WFWorkflowStep]? {
        var steps: [WFWorkflowStep] = []
        for line in instructions.split(whereSeparator: \.isNewline) {
            if let text = numbered(line) {
                let cut = titleEnd(text)
                let title = text[..<(cut ?? text.endIndex)].replacingOccurrences(of: "`", with: "").replacingOccurrences(of: "**", with: "")
                steps.append(WFWorkflowStep(title: String(title.trimmingCharacters(in: .whitespaces).prefix(60))))
                if let cut { add(text[text.index(after: cut)...].trimmingCharacters(in: .whitespaces), to: &steps[steps.count - 1], points: 4) }
            } else if !steps.isEmpty {
                let text = bare(String(line))
                // A heading or an unindented line after the steps ends them.
                if text.isEmpty { continue }
                if line.first != " " && line.first != "\t" { break }
                add(text, to: &steps[steps.count - 1], points: 4)
            }
        }
        return steps.isEmpty ? nil : steps
    }

    /// The boxes of the agent's part: the steps, or one box with the first three lines.
    static func boxes(_ instructions: String, agent: String) -> [WFWorkflowStep] {
        if let steps = steps(instructions) { return steps }
        var step = WFWorkflowStep(title: "\(agent) does the work")
        for line in instructions.split(whereSeparator: \.isNewline).map({ bare(String($0)) }) where !line.isEmpty && !line.hasPrefix("#") { add(line, to: &step, points: 3) }
        return [step]
    }
}

/// Agent onboarding (spec section 29): what a new agent is given to read, and what counts as its confirmation.
enum WFOnboarding {
    static let origin = "onboarding"
    static let noteLimit = 600
    /// Pages are given whole. Only when all of them together are longer than this, each is cut to an equal share.
    static let pagesLimit = 400_000
    static let word = "CONFIRMED"

    enum State: String, Equatable { case none, running, confirmed, stale }

    /// The four things an agent goes through, then its confirmation. The same boxes for every agent.
    static func steps(_ doc: WorkforceDoc) -> [WFWorkflowStep] {
        let pages = doc.ontology.map(\.title)
        let told = doc.ceo.map { $0.instructions.count + $0.notes.count } ?? 0
        return [
            WFWorkflowStep(title: "Company Profile", points: ["The name, mission, vision and goals, and what the business does"]),
            WFWorkflowStep(title: "Company Ontology", points: pages.isEmpty ? ["No pages yet"] : ["\(pages.count) page\(pages.count == 1 ? "" : "s"): \(pages.prefix(8).joined(separator: ", "))\(pages.count > 8 ? "…" : "")"]),
            WFWorkflowStep(title: "What the CEO told all agents", points: [told == 0 ? "Nothing yet" : "\(told) instruction\(told == 1 ? "" : "s") and note\(told == 1 ? "" : "s")"]),
            WFWorkflowStep(title: "Role and team", points: ["Its role, what it answers for, its manager and its teams"]),
            WFWorkflowStep(title: "Confirmation", points: ["The agent answers \(word) and says what it will do because of what it read", "It is then shown as Onboarded"]),
        ]
    }

    /// The task an agent is given. The company, the CEO's instructions and its role are already in its prompt.
    static func input(for member: WFMember, doc: WorkforceDoc) -> String {
        withPages("""
            This is your onboarding at \(doc.companyName.isEmpty ? "the company" : doc.companyName). Read all of it before you answer.
            1. Read the company profile and the goals above.
            2. Read every page of the Company Ontology below.
            3. Read what \(doc.ceoName) told all agents, above.
            4. Read your role, what you answer for, who you report to and your teams.
            Then answer with the word \(word) alone on the first line, followed by at most five short points: what you will do, and what you will never do, because of what you read. If something you need for your role is missing, end with one line that starts with "Question:". Use no tools.
            """, doc.ontology)
    }

    /// A task with the pages of the ontology under it, each whole unless they are too long together.
    static func withPages(_ task: String, _ pages: [WFKnowledge]) -> String {
        var parts = [task]
        let long = pages.reduce(0) { $0 + $1.text.count } > pagesLimit, share = pagesLimit / max(1, pages.count)
        for page in pages {
            parts.append("## \(page.title)\n\(long ? String(page.text.prefix(share)) : page.text)")
        }
        return parts.joined(separator: "\n\n")
    }

    /// What the agent said after the word, or nil when its answer does not start with it.
    static func confirmation(_ answer: String) -> String? {
        let lines = answer.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let first = lines.first else { return nil }
        let bare = first.filter { $0.isLetter }.uppercased()
        guard bare.hasPrefix(word) else { return nil }
        var rest = Array(lines.dropFirst())
        // "CONFIRMED: I will…" on one line keeps what follows the word.
        if bare != word, let range = first.range(of: word, options: .caseInsensitive) {
            let tail = String(first[range.upperBound...].drop { " :.-*".contains($0) })
            if !tail.isEmpty { rest.insert(tail, at: 0) }
        }
        return String(rest.joined(separator: "\n").prefix(noteLimit))
    }

    /// Where an agent stands. A page of the ontology changed after its confirmation makes it stale,
    /// until it is onboarded again or goes through its re-training (section 79).
    static func state(_ member: WFMember, doc: WorkforceDoc, running: Bool = false) -> State {
        if running { return .running }
        guard member.onboardedAt != nil, let at = WFTraining.learned(member) else { return .none }
        return doc.ontology.contains { $0.updatedAt > at } ? .stale : .confirmed
    }

    /// `1 of 4 active agents onboarded`.
    static func line(_ doc: WorkforceDoc) -> String {
        let active = doc.members.filter { $0.isAgent && $0.enabled && !$0.isOutside }, through = active.filter { state($0, doc: doc) == .confirmed }.count
        return active.isEmpty ? "No active agent yet" : "\(through) of \(active.count) active agent\(active.count == 1 ? "" : "s") onboarded"
    }

    static func label(_ state: State) -> String {
        switch state {
        case .none: "Not onboarded"
        case .running: "Onboarding…"
        case .confirmed: "Onboarded"
        case .stale: "Pages changed"
        }
    }
}

/// Where a member stands on the floor: the org chart as rows, each manager above the middle of its reports.
struct WFFloorSpot: Equatable {
    var memberId: String
    var layer: Int
    /// The middle of the member, in slots of equal width.
    var x: Double
    var managerId: String?
}

struct WFFloorPlan: Equatable {
    var spots: [WFFloorSpot] = []
    var slots = 0
    var layers = 0
}

enum WFLive {
    /// Started earlier first. Runs made at the same moment keep the order they were made in (`runs` is newest first).
    static func children(of id: String, in runs: [WFRun]) -> [WFRun] {
        // An agent's review of its own work is not part of how the task went through the team.
        runs.filter { $0.parentRunId == id && !WorkforceEngine.isQuiet($0.origin) }.reversed().enumerated()
            .sorted { ($0.element.startedAt, $0.offset) < ($1.element.startedAt, $1.offset) }.map(\.element)
    }

    /// A top-level run and everything under it, in the order the runs started.
    static func tree(_ top: WFRun, in runs: [WFRun]) -> [WFRun] {
        var seen = Set<String>()
        func walk(_ run: WFRun) -> [WFRun] {
            seen.insert(run.id).inserted ? [run] + children(of: run.id, in: runs).flatMap(walk) : []
        }
        return walk(top)
    }

    private static func status(_ run: WFRun, _ runs: [WFRun]) -> WFLiveStatus {
        guard run.status == .running else { return WFLiveStatus(state: run.status == .failed ? .failed : .done, runId: run.id) }
        if let child = runs.first(where: { $0.parentRunId == run.id && $0.status == .running }) {
            return WFLiveStatus(state: .waiting, runId: run.id, waitingFor: child.memberId)
        }
        return WFLiveStatus(state: .thinking, runId: run.id)
    }

    /// What a member is doing: its part in this task, else whatever else it is running, else nothing.
    static func status(of memberId: String, tree: [WFRun], runs: [WFRun]) -> WFLiveStatus {
        let mine = tree.filter { $0.memberId == memberId }.map { status($0, runs) }
        if let busy = mine.last(where: { $0.state == .thinking }) ?? mine.last(where: { $0.state == .waiting }) ?? mine.last { return busy }
        if let other = runs.first(where: { $0.memberId == memberId && $0.status == .running }) { return status(other, runs) }
        return WFLiveStatus()
    }

    /// How a task moved through the team, one line per hand-over.
    static func flow(_ top: WFRun, in runs: [WFRun], boss: String?) -> [WFFlowStep] {
        func ended(_ run: WFRun) -> WFFlowStep.State { run.status == .running ? .running : run.status == .failed ? .failed : .done }
        var seen: Set<String> = [top.id]
        func under(_ run: WFRun) -> [WFFlowStep] {
            children(of: run.id, in: runs).filter { seen.insert($0.id).inserted }.flatMap { child in
                [WFFlowStep(kind: .ask, run: child, from: run.memberId, to: child.memberId)] + under(child)
                    + [WFFlowStep(kind: .back, run: child, from: child.memberId, to: run.memberId, state: ended(child))]
            }
        }
        return [WFFlowStep(kind: .task, run: top, from: boss, to: top.memberId)] + under(top)
            + [WFFlowStep(kind: .answer, run: top, from: top.memberId, to: boss, state: ended(top))]
    }

    /// "3 tools: search, read, planner".
    static func tools(_ run: WFRun) -> String {
        let names = run.steps.filter { $0.kind == .tool }.map(\.title)
        guard !names.isEmpty else { return "" }
        var seen = Set<String>()
        let unique = names.filter { seen.insert($0).inserted }
        return "\(names.count) tool\(names.count == 1 ? "" : "s"): " + unique.prefix(4).joined(separator: ", ") + (unique.count > 4 ? " and more" : "")
    }

    /// The steps of a task as boxes: it comes in, each hand-over, each answer coming back, the final answer.
    static func steps(_ top: WFRun, in runs: [WFRun]) -> [WFExecStep] {
        let flow = flow(top, in: runs, boss: nil)
        let waiting = flow.contains { $0.kind == .back && $0.state == .running }
        func state(_ run: WFRun) -> WFExecStep.State { run.status == .running ? .running : run.status == .failed ? .failed : .completed }
        return flow.map { step in
            let run = step.run
            switch step.kind {
            case .task:
                return WFExecStep(id: step.id, title: "Task comes in", memberId: run.memberId, at: run.startedAt, asked: run.input)
            case .ask:
                return WFExecStep(id: step.id, title: "Asked \(run.memberName)", memberId: step.from, at: run.startedAt, asked: run.input)
            case .back:
                return WFExecStep(id: step.id, title: "\(run.memberName) answered", memberId: run.memberId, state: state(run), at: run.endedAt,
                                  detail: run.status == .failed ? run.error : tools(run), asked: run.input, answered: run.output)
            case .answer:
                return WFExecStep(id: step.id, title: "Final answer", memberId: run.memberId, state: run.status == .running && waiting ? .notReached : state(run),
                                  at: run.endedAt, detail: run.status == .failed ? run.error : tools(run), asked: run.input, answered: run.output)
            }
        }
    }

    /// The line under the marks: where the task is, where it went wrong, or that it is done.
    /// `workflow`: of a job's own steps, which can fail one by one, every failed one is named (section 40); of a task the first.
    static func standing(_ steps: [WFExecStep], workflow: Bool = false) -> String {
        if let stopped = steps.first(where: { $0.state == .stopped }) { return "Stopped at: \(stopped.title)" }
        let failed = steps.filter { $0.state == .failed }.map(\.title)
        if !failed.isEmpty { return "Issue at: \(workflow ? failed.joined(separator: ", ") : failed[0])" }
        if let running = steps.first(where: { $0.state == .running }) { return "Now at: \(running.title)" }
        let silent = steps.filter { $0.state == .notReported }.count
        return silent == 0 ? "All steps done" : "Done, \(silent) step\(silent == 1 ? "" : "s") not reported"
    }

    /// How the Live view draws the team of a task (spec section 22): a named team by the way it works, everyone as the org chart.
    enum Shape: Equatable { case chart, ring(lead: String), circle, board }

    static func shape(of top: WFRun?, in doc: WorkforceDoc) -> (shape: Shape, team: WFTeam) {
        let team = doc.team(top?.teamId)
        guard let top, !team.isEveryone else { return (.chart, team) }
        switch WFMode(rawValue: top.mode ?? "") ?? team.mode {
        case .kanban: return (.board, team)
        case .a2a: return (.circle, team)
        case .hub: return (.ring(lead: top.memberId), team)
        }
    }

    /// Where each member stands on a ring: the lead in the middle and the others around it, or everyone on the circle.
    /// Points are in units of the radius, with the middle at (0, 0); the first member stands at the top.
    static func ring(_ members: [String], lead: String?) -> [String: CGPoint] {
        let around = members.filter { $0 != lead }
        var at: [String: CGPoint] = [:]
        if let lead, members.contains(lead) { at[lead] = .zero }
        for (index, id) in around.enumerated() {
            let angle = -Double.pi / 2 + 2 * Double.pi * Double(index) / Double(max(1, around.count))
            at[id] = CGPoint(x: cos(angle), y: sin(angle))
        }
        return at
    }

    /// The person the first agent reports to, who gave the task and gets the answer.
    static func boss(of top: WFRun, in doc: WorkforceDoc) -> String? {
        doc.member(doc.member(top.memberId)?.managerId).flatMap { $0.isAgent ? nil : $0.id }
    }

    /// Everything that happened in a task, in order. A hand-off is told by the run it started, not twice.
    static func activity(_ top: WFRun, in runs: [WFRun]) -> [WFActivity] {
        var out: [WFActivity] = []
        func walk(_ run: WFRun, from: String?) {
            out.append(WFActivity(id: "\(run.id):start", at: run.startedAt, kind: .start, memberId: run.memberId, fromId: from, detail: run.input))
            var waiting = children(of: run.id, in: runs)
            for (index, step) in run.steps.enumerated() {
                if step.kind == .handoff, let next = waiting.first, step.title == "Asked \(next.memberName)" {
                    waiting.removeFirst()
                    walk(next, from: run.memberId)
                    continue
                }
                out.append(WFActivity(id: "\(run.id):\(index)", at: step.at, kind: .step, memberId: run.memberId, text: step.title, detail: step.detail))
            }
            for child in waiting { walk(child, from: run.memberId) }
            if run.status != .running {
                out.append(WFActivity(id: "\(run.id):end", at: run.endedAt ?? run.startedAt, kind: run.status == .failed ? .failed : .done,
                                      memberId: run.memberId, fromId: from, detail: run.error))
            }
        }
        walk(top, from: nil)
        return out
    }

    /// Everything that happened in all work on this device, the newest first. `extra` has the lines of work
    /// that is not an agent's, such as a program on the timetable.
    static func log(_ runs: [WFRun], extra: [WFLogLine] = [], filter: WFLogFilter = WFLogFilter()) -> [WFLogLine] {
        let byId = Dictionary(runs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func top(_ run: WFRun) -> String {
            var run = run, seen: Set<String> = [run.id]
            while let up = run.parentRunId, seen.insert(up).inserted, let above = byId[up] { run = above }
            return run.id
        }
        var lines = extra
        // An agent's review of its own work is not part of the work. What it learned is a note there.
        for run in runs.reversed() where !WorkforceEngine.isQuiet(run.origin) {
            let work = top(run)
            func add(_ part: String, _ at: Date, _ kind: WFLogLine.Kind, _ title: String = "", _ detail: String) {
                lines.append(WFLogLine(id: "\(run.id):\(part)", at: at, kind: kind, memberId: run.memberId, name: run.memberName, work: work, title: title, detail: detail))
            }
            add("start", run.startedAt, .started, "", run.input)
            for (index, step) in run.steps.enumerated() {
                add("\(index)", step.at, step.kind == .tool ? .tool : step.kind == .handoff ? .handoff : .note, step.title, step.detail)
            }
            if run.status != .running, let end = run.endedAt ?? run.steps.last?.at ?? Optional(run.startedAt) {
                let took = "After \(duration(end.timeIntervalSince(run.startedAt)))"
                add("end", end, run.status == .failed ? .failed : .finished, took, run.status == .failed ? run.error : run.output)
            }
        }
        let wanted: Set<String>? = switch filter.state {
        case .all: nil
        case .running: Set(runs.filter { $0.status == .running }.map(top)).union(extra.filter { line in line.kind == .started && !extra.contains { $0.work == line.work && $0.kind != .started && $0.at >= line.at } }.map(\.work))
        case .failed: Set(lines.filter { $0.kind == .failed }.map(\.work))
        }
        // Lines of the same moment keep the order they happened in.
        return lines.enumerated().filter { _, line in
            (filter.work == nil || line.work == filter.work) && (filter.name == nil || line.name == filter.name) && wanted?.contains(line.work) != false
        }
        .sorted { ($0.element.at, $0.offset) > ($1.element.at, $1.offset) }.map(\.element)
    }

    /// The log as text, for the clipboard.
    static func text(_ lines: [WFLogLine], timeZone: TimeZone = .current) -> String {
        let format = DateFormatter()
        (format.locale, format.timeZone, format.dateFormat) = (Locale(identifier: "en_US_POSIX"), timeZone, "yyyy-MM-dd HH:mm:ss")
        return lines.map { "\(format.string(from: $0.at))  \($0.name)  \($0.kind.rawValue)  \($0.full)" }.joined(separator: "\n")
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        return s < 60 ? "\(s) s" : s < 3_600 ? "\(s / 60) min \(s % 60) s" : "\(s / 3_600) h \(s % 3_600 / 60) min"
    }

    /// Who stands on the floor. A small team is shown whole; a large one (a roster of staff) shows its
    /// agents, whoever is part of this task, and the people an agent reports to.
    static func onFloor(_ doc: WorkforceDoc, involved: Set<String>, wholeTeamUpTo limit: Int = 14) -> Set<String> {
        let enabled = doc.members.filter(\.enabled)
        guard enabled.count > limit else { return Set(enabled.map(\.id)).union(involved) }
        let agents = enabled.filter(\.isAgent)
        return Set(agents.map(\.id)).union(involved).union(agents.compactMap { doc.member($0.managerId)?.id })
    }

    /// A member that is not shown is skipped, and its reports hang from the next one up.
    static func floorPlan(_ members: [WFMember], shown: Set<String>) -> WFFloorPlan {
        let byId = Dictionary(members.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let visible = members.filter { shown.contains($0.id) }
        func manager(_ member: WFMember) -> String? {
            var seen: Set<String> = [member.id]
            var up = member.managerId
            while let id = up, seen.insert(id).inserted, let next = byId[id] {
                if shown.contains(id) { return id }
                up = next.managerId
            }
            return nil
        }
        let above = Dictionary(uniqueKeysWithValues: visible.map { ($0.id, manager($0)) })
        var plan = WFFloorPlan()
        func place(_ member: WFMember, _ layer: Int) -> Double {
            plan.layers = max(plan.layers, layer + 1)
            let xs = visible.filter { above[$0.id] == .some(member.id) }.map { place($0, layer + 1) }
            var x = 0.0
            if let first = xs.first, let last = xs.last { x = (first + last) / 2 } else {
                x = Double(plan.slots) + 0.5
                plan.slots += 1
            }
            plan.spots.append(WFFloorSpot(memberId: member.id, layer: layer, x: x, managerId: above[member.id] ?? nil))
            return x
        }
        for root in visible where (above[root.id] ?? nil) == nil { _ = place(root, 0) }
        return plan
    }
}

/// What is being dragged on the org chart.
enum WFChartDrag: Equatable {
    /// A member's box: it will report to where it is dropped.
    case member(String)
    /// The + under a box: whoever it is dropped on will report to this member.
    case line(String)
    case newMember(WFMemberKind)
    case template(String)
    case connector(String)
}

enum WFChartDrop: Equatable {
    /// Saved, or nothing to change.
    case done
    /// A new member to fill in; not saved yet.
    case edit(WFMember)
    case problem(String)
}

extension WorkforceStore {
    /// A card dropped on another column takes its status, as the card editor's Status picker does.
    @discardableResult
    func moveCard(_ id: String, to status: WFCardStatus) -> Bool {
        guard var card = doc.cards.first(where: { $0.id == id }), card.status != status else { return false }
        card.status = status
        if status != .running { card.runningOn = "" }
        save(card)
        return true
    }

    func newMember(_ kind: WFMemberKind, under managerId: String?) -> WFMember {
        var member = WFMember()
        member.kind = kind
        member.managerId = managerId ?? (kind == .agent ? doc.ceo?.id : nil)
        if kind == .agent { member.model = settings.newAgentModel } else { member.builtinTools = [] }
        return member
    }

    func setManager(_ id: String, _ managerId: String?) -> WFChartDrop {
        guard var member = doc.member(id), id != managerId, member.managerId != managerId else { return .done }
        if let problem = doc.chartProblem(memberId: id, managerId: managerId) { return .problem(problem) }
        member.managerId = managerId
        do { try save(member) } catch { return .problem((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) }
        return .done
    }

    /// Drops something on a member's box, or on the strip at the top (`targetId` nil).
    func drop(_ what: WFChartDrag, on targetId: String?) -> WFChartDrop {
        switch what {
        case .member(let id):
            return setManager(id, targetId)
        case .line(let manager):
            guard let targetId else { return .problem("Drop the line on the box of the person or agent who should report here.") }
            return setManager(targetId, manager)
        case .newMember(let kind):
            return .edit(newMember(kind, under: targetId))
        case .template(let id):
            guard let template = WFRoleTemplate.all.first(where: { $0.id == id }) else { return .done }
            return setManager(add(template).id, targetId ?? doc.ceo?.id)
        case .connector(let id):
            guard var agent = doc.member(targetId), agent.isAgent else {
                return .problem("A connector gives tools to an AI agent. Drop it on an agent's box.")
            }
            guard agent.place(of: id, in: .connectors) != .on else { return .done }
            agent.put(id, in: .connectors, .on)
            try? save(agent)
            return .done
        }
    }
}

// MARK: A task's status and assignee (spec section 33)

/// Where a task is: decided from its tick, its executions and its board card.
enum WFTaskStatus: String, CaseIterable, Sendable {
    case todo, working, failed, review, done
    var title: String {
        switch self {
        case .todo: "To do"
        case .working: "In progress"
        case .failed: "Failed"
        case .review: "To review"
        case .done: "Done"
        }
    }
}

extension WFLive {
    /// `runs` are the task's top-level executions, in any order; `card` is its board card, if it has one.
    static func taskStatus(done: Bool, runs: [WFRun], card: WFCard?) -> WFTaskStatus {
        if done { return .done }
        let newest = runs.max { $0.startedAt < $1.startedAt }
        if newest?.status == .running { return .working }
        // A card that is still open counts unless an execution finished after the card was made.
        if let card, card.status != .done, newest.map({ $0.startedAt < card.createdAt }) ?? true { return .working }
        if newest?.status == .failed { return .failed }
        if newest?.status == .succeeded || card?.status == .done { return .review }
        return .todo
    }

    /// Who the task was last given to; `named` is the person written on the task itself.
    static func taskAssignee(runs: [WFRun], card: WFCard?, named: String, in doc: WorkforceDoc) -> String {
        if let newest = runs.max(by: { $0.startedAt < $1.startedAt }) {
            let team = doc.team(newest.teamId)
            return team.isEveryone ? newest.memberName : team.name
        }
        if let card {
            let team = doc.team(card.teamId)
            if !team.isEveryone { return team.name }
            if let member = card.assigneeId.flatMap({ doc.member($0) }) { return member.displayName }
        }
        let name = named.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Not assigned" : name
    }

    /// The Tasks list: newest first by the time each was created. Pins and priorities do not move a task.
    static func tasksInOrder<Task>(_ tasks: [Task], created: (Task) -> Date) -> [Task] {
        tasks.enumerated().sorted { created($0.element) != created($1.element) ? created($0.element) > created($1.element) : $0.offset < $1.offset }.map(\.element)
    }
}

// MARK: A project's assignee and members (spec section 34)

/// Who a project is assigned to.
enum WFProjectAssignee: Equatable {
    case none, team(WFTeam), member(WFMember)
    var name: String {
        switch self {
        case .none: "Not assigned"
        case .team(let team): team.name
        case .member(let member): member.displayName
        }
    }
}

extension WorkforceDoc {
    /// The project's assignee; one that is gone reads as none.
    func assignee(of project: WFProject?) -> WFProjectAssignee {
        guard let project else { return .none }
        if let id = project.teamId, let team = allTeams.first(where: { $0.id == id && !$0.isEveryone }) { return .team(team) }
        if project.teamId == nil, let member = project.memberId.flatMap({ member($0) }) { return .member(member) }
        return .none
    }

    /// The members of the project: its team's, or the one agent or human, or everyone when it has no assignee.
    func members(of project: WFProject?) -> [WFMember] {
        switch assignee(of: project) {
        case .none: members
        case .team(let team): members(of: team)
        case .member(let member): [member]
        }
    }

    /// Whether a task of this project may be given to this team as a whole.
    func project(_ project: WFProject?, takes team: WFTeam) -> Bool {
        switch assignee(of: project) {
        case .none: true
        case .team(let own): own.id == team.id
        case .member: false
        }
    }

    /// Whether a task of this project may be given to this member.
    func project(_ project: WFProject?, takes member: WFMember) -> Bool {
        members(of: project).contains { $0.id == member.id }
    }

    /// What an app says when a task is given to someone outside its project.
    static func outsideProject(_ project: WFProject) -> String {
        "This task belongs to the project \(project.name). Give it to one of the project's members."
    }
}

// MARK: An agent's page in five groups (spec section 61)

/// The five groups of an agent's editor, in order.
enum WFAgentGroup: String, CaseIterable, Identifiable, Sendable {
    case who, think, memory, capabilities, channels, routines

    var id: String { rawValue }
    /// The six groups of spec section 66.
    var title: String {
        switch self {
        case .who: "Profile"
        case .think: "AI Model"
        case .memory: "Memory"
        case .capabilities: "Tools & Skills"
        case .channels: "Channels"
        case .routines: "Routines"
        }
    }
}

/// One line of something only this device knows about an agent: a channel, a scheduled job, a subscription.
struct WFFactLine: Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var detail = ""
    /// Shown at the end of the row, such as `Connected` or `Off`.
    var state = ""
    var isOn = false
}

/// What the device the app runs on adds to an agent's page. The Mac supplies it.
@MainActor
protocol WFLocalFacts: AnyObject {
    /// Every chat service, with whether this agent can be reached on it.
    func channels(of member: WFMember) -> [WFFactLine]
    /// The scheduled jobs this agent does.
    func jobs(of member: WFMember) -> [WFFactLine]
    /// The subscriptions agents can run on, with whether each is signed in.
    func subscriptions() async -> [WFFactLine]
}

/// Tokens by day and by agent, from the runs kept on this device.
enum WFUsage {
    static let days = 14, slices = 5
    static let others = "Others"

    struct Day: Hashable, Sendable { var day: Date; var tokens: Int }
    struct Slice: Hashable, Sendable, Identifiable { var id: String; var name: String; var tokens: Int }

    static func tokens(_ run: WFRun) -> Int { (run.tokensIn ?? 0) + (run.tokensOut ?? 0) }

    /// The tokens of each of the last `days` days, today last. `member` nil counts every agent.
    static func byDay(_ runs: [WFRun], member: String? = nil, now: Date = Date(), calendar: Calendar = .current) -> [Day] {
        let today = calendar.startOfDay(for: now)
        var sums: [Date: Int] = [:]
        for run in runs where member == nil || run.memberId == member { sums[calendar.startOfDay(for: run.startedAt), default: 0] += tokens(run) }
        return (0..<days).reversed().compactMap { back in
            calendar.date(byAdding: .day, value: -back, to: today).map { Day(day: $0, tokens: sums[$0] ?? 0) }
        }
    }

    /// The tokens of the last `days` days by agent, the largest first: the first five, and the rest as `Others`.
    static func byAgent(_ runs: [WFRun], now: Date = Date(), calendar: Calendar = .current, name: (WFRun) -> String = { $0.memberName }) -> [Slice] {
        guard let first = calendar.date(byAdding: .day, value: -(days - 1), to: calendar.startOfDay(for: now)) else { return [] }
        var sums: [String: Int] = [:], names: [String: String] = [:]
        for run in runs where run.startedAt >= first && tokens(run) > 0 {
            sums[run.memberId, default: 0] += tokens(run)
            names[run.memberId] = name(run)
        }
        let sorted = sums.sorted { $0.value != $1.value ? $0.value > $1.value : (names[$0.key] ?? "") < (names[$1.key] ?? "") }
            .map { Slice(id: $0.key, name: names[$0.key] ?? "", tokens: $0.value) }
        guard sorted.count > slices else { return sorted }
        return Array(sorted.prefix(slices)) + [Slice(id: "", name: others, tokens: sorted.dropFirst(slices).reduce(0) { $0 + $1.tokens })]
    }

    /// `999`, `1.2k`, `15k`, `1.2M`.
    static func short(_ tokens: Int) -> String {
        func cut(_ value: Double, _ unit: String) -> String {
            value < 10 ? String(format: "%.1f", (value * 10).rounded(.down) / 10) + unit : "\(Int(value))\(unit)"
        }
        if tokens < 1_000 { return "\(max(0, tokens))" }
        return tokens < 1_000_000 ? cut(Double(tokens) / 1_000, "k") : cut(Double(tokens) / 1_000_000, "M")
    }

    /// The line under the charts.
    static func total(_ days: [Day]) -> String {
        let sum = days.reduce(0) { $0 + $1.tokens }
        return sum == 0 ? "No tokens counted yet." : "\(short(sum)) tokens in \(WFUsage.days) days"
    }
}

extension WorkforceDoc {
    /// The projects this member is a member of (spec section 34).
    func projects(of member: WFMember) -> [WFProject] {
        projects.filter { project in members(of: project).contains { $0.id == member.id } }
    }
}

// MARK: The CEO's diary: CEO Appointments and CEO Calendar (spec section 72)

/// One thing with a date, as CEO Calendar and CEO Appointments read it.
struct WFCEODiaryEntry: Equatable {
    var id: String
    var title = ""
    /// A task, or else an appointment.
    var isTask = false
    var date: Date?
    var isDone = false
    var isArchived = false
    /// Nobody has it, or the CEO has it. Read for a task only.
    var isMine = true
    /// The planner list it is in.
    var list: String?
}

/// What a day holds. CEO Calendar draws it in the day's cell and CEO Appointments lists it, so the two never disagree.
enum WFCEODiary {
    /// The tabs of CEO Appointments.
    enum Tab: String, CaseIterable {
        case today, upcoming
        var title: String { self == .today ? "Today" : "Upcoming" }
        /// What the tab says when it lists nothing.
        var empty: String { self == .today ? "Nothing to follow today." : "Nothing after today yet." }
    }

    struct Day: Equatable {
        /// The start of the day.
        var day: Date
        /// Appointments by time, then tasks by time.
        var ids: [String]
    }

    /// Whether the calendar shows it. `lists` is the list the calendar is narrowed to with the lists inside it, or nil for all.
    static func shows(_ entry: WFCEODiaryEntry, showCompleted: Bool = true, lists: Set<String>? = nil) -> Bool {
        guard entry.date != nil else { return false }
        if let lists { guard let list = entry.list, lists.contains(list) else { return false } }
        // A task: the CEO's own, and still open. One that is ticked is in the Archive.
        if entry.isTask { return entry.isMine && !entry.isDone && !entry.isArchived }
        // An appointment: everyone's. One that is archived shows only when it was done, and the switch is on.
        return !entry.isArchived || (showCompleted && entry.isDone)
    }

    /// Every day that holds something, the earliest first.
    static func days(_ entries: [WFCEODiaryEntry], showCompleted: Bool = true, lists: Set<String>? = nil, calendar: Calendar = .current) -> [Day] {
        let shown = entries.filter { shows($0, showCompleted: showCompleted, lists: lists) }
        let grouped = Dictionary(grouping: shown) { calendar.startOfDay(for: $0.date ?? .distantPast) }
        return grouped.keys.sorted().map { day in
            let inOrder = (grouped[day] ?? []).sorted { a, b in
                if a.isTask != b.isTask { return !a.isTask }
                if a.date != b.date { return (a.date ?? .distantPast) < (b.date ?? .distantPast) }
                return a.title != b.title ? a.title < b.title : a.id < b.id
            }
            return Day(day: day, ids: inOrder.map(\.id))
        }
    }

    /// The Today tab: what the day of `now` holds.
    static func today(_ days: [Day], now: Date = Date(), calendar: Calendar = .current) -> [String] {
        let start = calendar.startOfDay(for: now)
        return days.first { $0.day == start }?.ids ?? []
    }

    /// The Upcoming tab: the days after the day of `now`, the soonest first.
    static func upcoming(_ days: [Day], now: Date = Date(), calendar: Calendar = .current) -> [Day] {
        let start = calendar.startOfDay(for: now)
        return days.filter { $0.day > start }
    }

    /// The name of a tab with its count: "Today 3", and "Today" alone when it lists nothing.
    static func label(_ tab: Tab, count: Int) -> String { count == 0 ? tab.title : "\(tab.title) \(count)" }
}
