import Foundation

/// The ontology intake (spec section 26): another app of the same owner hands a page to the Company Ontology with
/// `lahlahopc://ontology/add?title=…&text=…&from=…&key=…`. With the key that only the owner's apps on this device can
/// read, the page is saved without a yes from the CEO; without it the CEO is asked first, because any app or web
/// page can open the address. Only the rules are here, so the tests compile this file without a view.
enum WFOntologyIntake {
    static let scheme = "lahlahopc", host = "ontology", path = "/add"
    static let fromLimit = 60, keyLimit = 100
    /// Where the key is kept on iPhone and iPad: a generic password in a Keychain access group that the owner's apps
    /// share (the team's prefix goes before the group). The sender reads it and sends it as `key`, in base64url.
    static let keychainGroup = "com.tertiaryinfotech.lahlah.shared", keychainService = "com.tertiaryinfotech.lahlah.intake", keychainAccount = "ontology"
    static let tokenBytes = 32
    static let question = "Add this page to the Company Ontology?"
    static let replaces = "A page with this title is there. Its text is replaced."
    /// How many characters of the text the question shows.
    static let previewLimit = 2_000

    /// What the address asks for, cleaned and cut to the limits of a page.
    struct Request: Equatable {
        var title = ""
        var text = ""
        /// The app that sent it, as it names itself. Shown to the CEO; it proves nothing.
        var from = ""
        /// The key it sent, as sent. Never shown and never saved.
        var key = ""
    }

    /// What became of a request.
    enum Outcome: Equatable {
        case added(String), updated(String), full, noTitle, noText

        var saved: Bool {
            switch self {
            case .added, .updated: return true
            default: return false
            }
        }

        /// What the CEO is told.
        var message: String {
            switch self {
            case .added(let title): return "Added to Company Ontology: \(title)"
            case .updated(let title): return "Updated in Company Ontology: \(title)"
            case .full: return "Nothing was added. The ontology has \(WFOntology.limit) pages, the most there can be. Delete a page first."
            case .noTitle: return "Nothing was added. The page has no title."
            case .noText: return "Nothing was added. The page has no text."
            }
        }
    }

    /// The request in an address, or nil when the address is not the intake: another scheme, host or path is ignored.
    /// The first `title`, `text` and `from` count. The text is data: nothing in it is carried out.
    static func request(_ url: URL) -> Request? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == scheme, parts.host?.lowercased() == host,
              parts.path == path || parts.path == path + "/" else { return nil }
        func value(_ name: String) -> String { parts.queryItems?.first { $0.name == name }?.value ?? "" }
        return Request(title: title(value("title")), text: text(value("text")), from: String(WFGroup.clean(value("from")).prefix(fromLimit)),
                       key: String(value("key").trimmingCharacters(in: .whitespacesAndNewlines).prefix(keyLimit)))
    }

    /// A token as the sender writes it: base64url without padding.
    static func key(for token: Data) -> String {
        token.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    /// The bytes of a key, or nil when it is not base64url. Padding may be there or not.
    static func bytes(ofKey key: String) -> Data? {
        var text = key.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/").replacingOccurrences(of: "=", with: "")
        guard !text.isEmpty, text.count % 4 != 1 else { return nil }
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        return Data(base64Encoded: text)
    }

    /// Whether the request comes from an app that could read this device's token: the key is the token, all 32 bytes.
    /// A device without a token (a Mac, or a Keychain that refused) verifies nothing, so every request is asked about.
    static func verified(_ request: Request, token: Data?) -> Bool {
        guard let token, token.count == tokenBytes, let sent = bytes(ofKey: request.key), sent.count == token.count else { return false }
        // Every byte is compared, so the time taken says nothing about where the first difference is.
        return zip(sent, token).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    /// How the question names the sender, which is not proven.
    static func sender(_ request: Request) -> String {
        request.from.isEmpty ? "Sender not verified" : "From \(request.from) (not verified)"
    }

    /// What of the text the question shows.
    static func preview(_ request: Request) -> String {
        request.text.count > previewLimit ? String(request.text.prefix(previewLimit)) + "…" : request.text
    }

    /// What placing the request would do, with nothing changed: the CEO is asked only about one that can be saved.
    static func check(_ request: Request, in pages: [WFKnowledge]) -> Outcome { place(request, in: pages).outcome }

    /// A title as a page keeps it: one line, single spaces, at most 80 characters.
    static func title(_ raw: String) -> String {
        String(WFGroup.clean(raw).prefix(WFOntology.titleLimit)).trimmingCharacters(in: .whitespaces)
    }

    /// A text as a page keeps it: line ends are `\n`, no empty lines at either end, at most 20 000 characters.
    static func text(_ raw: String) -> String {
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return String(lines.trimmingCharacters(in: .whitespacesAndNewlines).prefix(WFKnowledge.textLimit))
    }

    /// Puts a request into the pages: a page with that title (without regard to case) gets the new text and keeps
    /// its id and its title; otherwise a new page goes to the end, unless there are 40 already. Nothing changes on a failure.
    static func place(_ request: Request, in pages: [WFKnowledge], now: Date = Date()) -> (pages: [WFKnowledge], outcome: Outcome) {
        guard !request.title.isEmpty else { return (pages, .noTitle) }
        guard !request.text.isEmpty else { return (pages, .noText) }
        var pages = pages
        if let index = pages.firstIndex(where: { $0.title.lowercased() == request.title.lowercased() }) {
            pages[index].text = request.text
            pages[index].updatedAt = now
            return (pages, .updated(pages[index].title))
        }
        guard pages.count < WFOntology.limit else { return (pages, .full) }
        var page = WFKnowledge(title: request.title, text: request.text)
        page.updatedAt = now
        pages.append(page)
        return (pages, .added(page.title))
    }
}
