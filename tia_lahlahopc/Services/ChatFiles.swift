import AppKit
import Observation
import PDFKit

/// The files and folders attached to the assistant's chat (spec section 57). This is the only place that opens them: an
/// agent reaches nothing that is not in the list. The paths stay on this Mac.
@MainActor
@Observable
final class ChatFiles: WFFileSpace {
    static let shared = ChatFiles()

    private(set) var attached: [WFFiles.Attached] = []
    /// Why the last one could not be attached.
    var problem: String?

    @ObservationIgnored private let defaults: UserDefaults?
    /// The files agents wrote in this chat, as they left them.
    @ObservationIgnored private var written: [String: String] = [:]
    /// Draws a page and puts pictures together as a video (spec section 58). Without it there is a deck only.
    @ObservationIgnored var render: ChatRendering? = PageRenderer.shared
    /// Says a scene's words with this Mac's own voice. Without it, or when it fails, a video has music only.
    @ObservationIgnored var speak: ((String) async throws -> WFSound.Wav)? = { try await Speaker.say($0) }
    /// A run that must stay out of sight opens nothing: it only notes the file here.
    @ObservationIgnored private(set) var noted: [String] = []
    private static let key = "assistant.files"

    /// The app's own data: no folder that holds it, or is in it, can be attached.
    nonisolated private static let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    nonisolated private static let own = [support.appendingPathComponent("Planner").path, support.appendingPathComponent("Workforce").path]

    /// `defaults` nil: nothing is kept, for a picture on sample data and for tests.
    init(defaults: UserDefaults? = HermesBridge.isSampleRun ? nil : .standard) {
        self.defaults = defaults
        if let data = defaults?.data(forKey: Self.key), let list = try? JSONDecoder().decode([WFFiles.Attached].self, from: data) { attached = list }
    }

    private func save(_ list: [WFFiles.Attached]) {
        attached = list
        defaults?.set(try? JSONEncoder().encode(list), forKey: Self.key)
    }

    // MARK: What the owner attaches

    func choose(folder: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = !folder
        panel.canChooseDirectories = folder
        panel.allowsMultipleSelection = !folder
        panel.canCreateDirectories = folder
        panel.message = folder ? "Choose a folder for the chat" : "Choose files for the chat"
        panel.prompt = "Attach"
        if panel.runModal() == .OK { add(panel.urls) }
    }

    /// Adds what the owner chose. Either all of it, or nothing and the reason.
    func add(_ urls: [URL]) {
        problem = nil
        do {
            var next = attached
            for url in urls {
                let path = url.standardizedFileURL.path, name = url.lastPathComponent
                if next.contains(where: { $0.path == path }) { continue }
                let real = try Self.real(path, name), info = try Self.info(real, name)
                if !info.folder, !info.file { throw WFFileProblem("\"\(name)\" is not a file.") }
                if info.file, info.size > WFFiles.fileMax { throw WFFileProblem("\(name) is larger than \(WFFiles.sizeText(WFFiles.fileMax)).") }
                for data in Self.own.map({ (try? Self.real($0, "")) ?? $0 }) where Self.inside(data, real) || info.folder && Self.inside(real, data) { throw WFFileProblem(WFFiles.tooWide) }
                guard next.count < WFFiles.most else { throw WFFileProblem(WFFiles.tooMany) }
                next.append(WFFiles.Attached(name: WFFiles.uniqueName(name.isEmpty ? path : name, taken: next.map(\.name)), kind: info.folder ? .folder : .file, path: path))
            }
            if next != attached { save(next) }
        } catch { problem = WorkforceEngine.text(of: error) }
    }

    /// Copied files or a copied picture. False for plain text, which pastes as usual.
    func paste() -> Bool {
        guard let urls = AgentTerminalView.pastedFiles(from: .general) else { return false }
        add(urls)
        return true
    }

    /// Takes one off the chat. The owner's files are never touched.
    func remove(_ id: String) {
        problem = nil
        save(attached.filter { $0.id != id })
    }

    /// A new chat.
    func clear() {
        (written, problem) = ([:], nil)
        if !attached.isEmpty { save([]) }
    }

    /// Opens a file an agent saved, or shows it in its folder when it is of another kind.
    func open(_ name: String) {
        do {
            let found = try Self.find(WFFiles.places(attached, name), name), url = URL(fileURLWithPath: found.file)
            if !WFFiles.opens(found.file) || !NSWorkspace.shared.open(url) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        } catch { problem = WorkforceEngine.text(of: error) }
    }

    // MARK: What the agents do

    func list(_ path: String) async throws -> String {
        let attached = attached
        return try await Task.detached { try Self.listing(attached, path) }.value
    }

    func read(_ path: String, from: Int) async throws -> (text: String, picture: WFPicture?) {
        let attached = attached
        return try await Task.detached { try Self.reading(attached, path, from: from) }.value
    }

    func write(_ path: String, text: String, replace: @MainActor (String) async -> WFReplaceAnswer) async throws -> WFWritten {
        guard text.utf8.count <= WFFiles.writeMax else { throw WFFileProblem("The text is too long: at most \(WFFiles.sizeText(WFFiles.writeMax)).") }
        return try await put(path, replace: replace) { Made(data: Data(text.utf8)) }
    }

    /// The bytes of a new file, a note to say before "Saved", and what to say of the file in place of what was worked out before it was made.
    private struct Made { var data: Data; var note = ""; var about: String? }

    /// Saves a file in an attached folder. A file that is there, and that no agent of this chat left as it is, is only
    /// replaced after the CEO's yes; `bytes` is asked for after that, so nothing is made for a no.
    private func put(_ path: String, about: String = "", replace: @MainActor (String) async -> WFReplaceAnswer, bytes: () async throws -> Made) async throws -> WFWritten {
        let places = try WFFiles.places(attached, path, writing: true)
        let old = try Self.look(places.filter { $0.at.kind == .folder && !$0.parts.isEmpty }, path)
        let place = try old?.place ?? WFFiles.newPlace(places, path)
        if let old {
            let info = try Self.info(old.file, place.name)
            guard info.file else { throw WFFileProblem("\(place.name) is a folder. Give the file another name.") }
            if written[old.file] != info.mark {
                let answer = await replace(place.name)
                guard answer == .yes else { return .refused(answer) }
            }
        }
        let made = try await bytes()
        // Taken off the chat while the question waited or the file was made: nothing is written there any more.
        guard attached.contains(where: { $0.id == place.at.id }) else { throw WFFileProblem("That is not attached to this chat any more.") }
        let file = try Self.save(made.data, at: place, over: old?.file, name: path)
        let about = made.about ?? about
        let info = try Self.info(file, place.name)
        written[file] = info.mark
        return .saved(name: place.name, text: "\(made.note.isEmpty ? "" : made.note + " ")\(old == nil ? "Saved" : "Replaced") \(place.name) (\(about.isEmpty ? "" : "\(about), ")\(WFFiles.sizeText(info.size))).")
    }

    // MARK: Slides, pictures and videos (spec section 58)

    var makes: [WFOutputs.Kind] { [.slides] + (render == nil ? [] : [.picture, .video]) }

    func make(_ path: String, _ what: WFOutputs.Output, replace: @MainActor (String) async -> WFReplaceAnswer) async throws -> WFWritten {
        try WFOutputs.checkName(what.kind, path)
        if what.kind != .slides, render == nil { throw WFFileProblem("This computer cannot make a \(what.kind.what).") }
        // What can be refused is refused before the CEO is asked anything, and before anything is drawn.
        switch what {
        case .picture(let page): _ = try WFOutputs.picturesIn(page.html)
        case .video(let film): for scene in film.scenes { _ = try WFOutputs.picturesIn(scene.html) }
        case .slides: break
        }
        let attached = attached, render = render, speak = speak
        return try await put(path, about: WFOutputs.about(what).said, replace: replace) {
            switch what {
            case .slides(let deck):
                var pictures: [Int: WFSlides.Picture] = [:]
                for (i, slide) in deck.slides.enumerated() where !slide.picture.isEmpty {
                    let found = try Self.bytes(attached, slide.picture, most: WFOutputs.inlineMax)
                    guard let size = WFOutputs.pictureSize(found.data), size.width > 0, size.height > 0 else { throw WFFileProblem("Slide \(i + 1): \(found.shown) is not a PNG or JPEG picture.") }
                    pictures[i] = WFSlides.Picture(data: found.data, type: size.type, width: size.width, height: size.height)
                }
                return Made(data: WFSlides.make(deck, pictures: pictures))
            case .picture(let page):
                guard let render else { throw WFFileProblem(WFOutputs.notDrawn) }
                return Made(data: try await render.picture(try Self.whole(attached, page), width: page.width, height: page.height))
            case .video(let film):
                guard let render else { throw WFFileProblem(WFOutputs.noVideo) }
                var stills: [Data] = []
                for scene in film.scenes {
                    stills.append(try await render.picture(try Self.whole(attached, WFOutputs.Page(html: scene.html, width: film.width, height: film.height)), width: film.width, height: film.height))
                }
                let seconds = film.scenes.map(\.seconds)
                var notes: [String] = [], voices: [WFSound.Voice] = []
                // The words of each scene, said by this Mac. One that cannot be said leaves the film its music.
                do {
                    for (i, scene) in film.scenes.enumerated() where !scene.voice.isEmpty {
                        guard let speak else { throw WFFileProblem("no voice") }
                        let wav = try await speak(scene.voice)
                        let samples = await Task.detached { WFSound.trimmed(WFSound.toRate(wav.samples, from: wav.rate)) }.value
                        guard !samples.isEmpty else { throw WFFileProblem("no voice") }
                        voices.append(WFSound.Voice(scene: i, samples: samples))
                    }
                } catch {
                    voices = []
                    notes.append(film.music == .none ? WFSound.notSaidSilent : WFSound.notSaid)
                }
                var sound: VideoSound?
                if !voices.isEmpty || film.music != .none {
                    let said = voices, music = film.music
                    sound = await Task.detached { VideoSound(mono: WFSound.mix(seconds, music, said)) }.value
                }
                let made = try await render.video(stills, seconds: seconds, width: film.width, height: film.height, sound: sound)
                if sound != nil, !made.sound { notes.append(WFSound.noSound) }
                return Made(data: made.data, note: notes.joined(separator: " "),
                            about: "\(WFOutputs.about(what).said), \(made.sound ? (voices.isEmpty ? "with music" : "with a voice") : "without sound")")
            }
        }
    }

    /// The bytes of an attached file, or of one in an attached folder, that is at most `most` long.
    nonisolated private static func bytes(_ attached: [WFFiles.Attached], _ name: String, most: Int) throws -> (data: Data, shown: String) {
        let places = try WFFiles.places(attached, name)
        guard !places.isEmpty else { throw WFFileProblem("Say which file.") }
        let (place, file) = try find(places, name), info = try info(file, place.name)
        guard info.file else { throw WFFileProblem("\(place.name) is a folder. Name a picture in it.") }
        guard info.size <= most else { throw WFFileProblem("\(place.name) is larger than \(WFFiles.sizeText(most)).") }
        guard let data = FileManager.default.contents(atPath: file) else { throw WFFileProblem("This Mac does not let the app open \"\(place.name)\".") }
        return (data, place.name)
    }

    /// The page with every picture it names from what is attached put into it.
    nonisolated private static func whole(_ attached: [WFFiles.Attached], _ page: WFOutputs.Page) throws -> String {
        var data: [String: String] = [:]
        for src in try WFOutputs.picturesIn(page.html) {
            let found = try bytes(attached, src, most: WFOutputs.inlineMax)
            guard let type = WFOutputs.pictureTypes[WFFiles.extensionOf(found.shown)] else { throw WFFileProblem("\(found.shown) is not a picture a page can show. Use PNG, JPEG, GIF, WebP or SVG.") }
            data[src] = "data:\(type);base64,\(found.data.base64EncodedString())"
        }
        return WFOutputs.pageOf(WFOutputs.withPictures(page.html, data), width: page.width, height: page.height)
    }

    var opens: Bool { true }

    /// Opens a file with its own app: a page in the browser, a deck in PowerPoint. The value is its name in the chat.
    func open(_ path: String) async throws -> String {
        let places = try WFFiles.places(attached, path)
        guard !places.isEmpty else { throw WFFileProblem("Say which file.") }
        let (place, file) = try Self.find(places, path)
        if try Self.info(file, place.name).folder { throw WFFileProblem("\(place.name) is a folder. Name a file in it.") }
        guard WFFiles.opens(file) else { throw WFFileProblem(WFOutputs.notOpened) }
        // A run on sample data or in a test stays out of sight.
        if HermesBridge.isSampleRun { noted.append(file) } else if !NSWorkspace.shared.open(URL(fileURLWithPath: file)) { throw WFFileProblem("\"\(place.name)\" could not be opened.") }
        return place.name
    }

    /// Where a saved file is, for the picture under an answer; nil when it is gone.
    func location(_ name: String) -> URL? {
        guard let places = try? WFFiles.places(attached, name), let found = try? Self.look(places, name) else { return nil }
        return URL(fileURLWithPath: found.file)
    }

    func ask(agent: String, name: String, making about: String, run: String) async -> WFReplaceAnswer {
        await put(OwnerAsk(agent: agent, connector: "Your files", message: "\(agent) wants to replace \(name) with the new file below. The file as it is now is lost.",
                           details: [.init(name: name, value: about)], canRemember: false), run: run)
    }

    func ask(agent: String, name: String, text: String, run: String) async -> WFReplaceAnswer {
        await put(OwnerAsk(agent: agent, connector: "Your files", message: "\(agent) wants to replace \(name) with the text below. The file as it is now is lost.",
                           details: [.init(name: name, value: String(text.prefix(8_000)))], canRemember: false), run: run)
    }

    private func put(_ ask: OwnerAsk, run: String) async -> WFReplaceAnswer {
        OwnerAsks.shared.begin(run)
        let answer = await withTaskCancellationHandler { await OwnerAsks.shared.put(ask, from: run) } onCancel: { Task { @MainActor in OwnerAsks.shared.end(run) } }
        return switch answer {
        case .once, .always: .yes
        case .no: .no
        case .late: .late
        case .stopped: .stopped
        }
    }

    func ended(run: String) { OwnerAsks.shared.end(run) }

    // MARK: The disk

    private enum Trouble: Error { case gone }

    nonisolated private static func trouble(_ code: Int32, _ name: String) -> Error {
        switch code {
        case ENOENT, ENOTDIR: Trouble.gone
        case EPERM, EACCES: WFFileProblem("This Mac does not let the app open \"\(name)\".")
        case ENOSPC: WFFileProblem("The disk is full.")
        default: WFFileProblem("\"\(name)\" could not be opened.")
        }
    }
    nonisolated private static func noSuch(_ name: String) -> WFFileProblem { WFFileProblem("There is no \"\(name)\". Use files_list to see what is there.") }
    nonisolated static func inside(_ root: String, _ file: String) -> Bool { file == root || file.hasPrefix(root.hasSuffix("/") ? root : root + "/") }

    /// The path with every link followed.
    nonisolated private static func real(_ path: String, _ name: String) throws -> String {
        guard let found = realpath(path, nil) else { throw trouble(errno, name) }
        defer { free(found) }
        return String(cString: found)
    }

    private struct Info { var folder: Bool, file: Bool, size: Int, mode: mode_t, mark: String }
    nonisolated private static func info(_ path: String, _ name: String) throws -> Info {
        var s = stat()
        guard stat(path, &s) == 0 else { throw trouble(errno, name) }
        return Info(folder: s.st_mode & S_IFMT == S_IFDIR, file: s.st_mode & S_IFMT == S_IFREG, size: Int(s.st_size), mode: s.st_mode & 0o777,
                    mark: "\(s.st_mtimespec.tv_sec).\(s.st_mtimespec.tv_nsec) \(s.st_size) \(s.st_ino)")
    }

    /// The real file of a place, checked: it is still in what is attached, whatever links are on the way.
    nonisolated private static func real(_ place: WFFiles.Place) throws -> String {
        let root = try real(place.at.path, place.at.name)
        guard !place.parts.isEmpty else { return root }
        let file = try real(root + "/" + place.parts.joined(separator: "/"), place.name)
        guard inside(root, file) else { throw WFFileProblem("\"\(place.name)\" is a link to something that is not attached.") }
        guard !file.dropFirst(root.count).split(separator: "/").contains(where: { $0.hasPrefix(".") }) else { throw WFFileProblem(WFFiles.dotted) }
        return file
    }

    /// The first place that is there, or nil.
    nonisolated private static func look(_ places: [WFFiles.Place], _ name: String) throws -> (place: WFFiles.Place, file: String)? {
        for place in places {
            do { return (place, try real(place)) } catch Trouble.gone { continue }
        }
        return nil
    }
    nonisolated private static func find(_ places: [WFFiles.Place], _ name: String) throws -> (place: WFFiles.Place, file: String) {
        guard let found = try look(places, name) else { throw noSuch(name) }
        return found
    }

    nonisolated private static func listing(_ attached: [WFFiles.Attached], _ name: String) throws -> String {
        let places = try WFFiles.places(attached, name)
        var lines: [String] = [], queue: [(root: String, folder: String, shown: String)] = [], more = false
        if places.isEmpty {
            for at in attached {
                guard let file = try? real(at.path, at.name), let info = try? info(file, at.name) else { lines.append("\(at.name) (it is no longer there)"); continue }
                if at.kind == .file { lines.append("\(at.name) (\(WFFiles.sizeText(info.size)))") } else {
                    lines.append("\(at.name)/")
                    queue.append((file, file, "\(at.name)/"))
                }
            }
        } else {
            let (place, file) = try find(places, name)
            guard try info(file, place.name).folder else { return "\(place.name) is a file. Open it with file_read." }
            queue.append((try real(place.at.path, place.at.name), file, "\(place.name)/"))
        }
        let empty = queue.count == 1 && lines.isEmpty ? "\(queue[0].shown) is empty." : "Nothing is there."
        var next = 0
        while next < queue.count, !more {
            let (root, folder, shown) = queue[next]
            next += 1
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else {
                if next == 1, !places.isEmpty { throw WFFileProblem("This Mac does not let the app open \"\(name)\".") }
                continue
            }
            for entry in names.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) where !entry.hasPrefix(".") && entry != "node_modules" {
                let full = "\(folder)/\(entry)"
                guard let file = try? real(full, entry), inside(root, file), let info = try? info(file, entry), info.folder || info.file else { continue }
                if lines.count >= WFFiles.listMax { more = true; break }
                lines.append("\(shown)\(entry)\(info.folder ? "/" : " (\(WFFiles.sizeText(info.size)))")")
                // A link to a folder is shown but not followed, so a circle ends.
                if info.folder, file == full { queue.append((root, full, "\(shown)\(entry)/")) }
            }
        }
        return lines.isEmpty ? empty : lines.joined(separator: "\n") + (more ? "\n(Only the first \(WFFiles.listMax). Give the path of a folder to see more of it.)" : "")
    }

    nonisolated private static func reading(_ attached: [WFFiles.Attached], _ name: String, from: Int) throws -> (text: String, picture: WFPicture?) {
        let places = try WFFiles.places(attached, name)
        guard !places.isEmpty else { throw WFFileProblem("Say which file.") }
        let (place, file) = try find(places, name), info = try info(file, place.name)
        if info.folder { throw WFFileProblem("\(place.name) is a folder. See what is in it with files_list.") }
        guard info.file else { throw WFFileProblem("\"\(place.name)\" is not a file.") }
        guard info.size <= WFFiles.fileMax else { throw WFFileProblem("\(place.name) is larger than \(WFFiles.sizeText(WFFiles.fileMax)).") }
        guard let data = FileManager.default.contents(atPath: file) else { throw WFFileProblem("This Mac does not let the app open \"\(place.name)\".") }
        let kind = (file as NSString).pathExtension.lowercased()
        let text: String
        switch kind {
        case "png", "jpg", "jpeg", "gif", "webp":
            let (picture, about) = try picture(data, kind)
            return ("The picture \(place.name) (\(about)).", picture)
        case "doc", "xls", "ppt": throw WFFileProblem(WFFiles.oldOffice)
        case "docx": text = try WFReadable.docx(data)
        case "pptx": text = try WFReadable.pptx(data)
        case "xlsx": text = try WFReadable.xlsx(data)
        case "pdf": text = try pdf(data)
        default: text = try WFReadable.plainText(data)
        }
        return (text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "\(place.name) is empty." : try WFFiles.partOf(text, from: from), nil)
    }

    // MARK: A scan for the Company Ontology (spec section 74)

    /// What is in the places the CEO picked for a scan.
    nonisolated static func scanList(_ picked: [WFFiles.Attached], _ name: String) throws -> String { try listing(picked, name) }

    /// The text of one file in the places the CEO picked. The same reading as in a chat, held once more to those places:
    /// the real file, with every link followed, must be in one of them.
    nonisolated static func scanRead(_ picked: [WFFiles.Attached], _ name: String) throws -> String {
        let file = try find(try WFFiles.places(picked, name), name).file
        guard WFOntologyScan.inside(file, roots: picked.compactMap { try? real($0.path, $0.name) }) else {
            throw WFFileProblem("\"\(name)\" is not in what the CEO chose for this scan.")
        }
        let read = try reading(picked, name, from: 1)
        guard read.picture == nil else { throw WFFileProblem(WFOntologyScan.notGiven) }
        return read.text
    }

    nonisolated private static func pdf(_ data: Data) throws -> String {
        guard let document = PDFDocument(data: data), !document.isLocked else { throw WFFileProblem(WFReadable.damaged) }
        let pages = (0..<document.pageCount).map { (document.page(at: $0)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        guard pages.contains(where: { !$0.isEmpty }) else { throw WFFileProblem("This PDF has no text in it: it is a scan. Attach a picture of the page instead.") }
        return pages.enumerated().map { "## Page \($0 + 1)\n\($1)" }.joined(separator: "\n\n")
    }

    /// PNG and JPEG are made to fit; GIF and WebP go as they are.
    nonisolated private static func picture(_ data: Data, _ kind: String) throws -> (WFPicture, String) {
        let most = 3_670_016
        if kind == "gif" || kind == "webp" {
            guard data.count <= most else { throw WFFileProblem("This picture is too large. Save it as PNG or JPEG and attach that.") }
            return (WFPicture(mime: "image/\(kind)", data: data.base64EncodedString()), kind.uppercased())
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                          kCGImageSourceThumbnailMaxPixelSize: WFFiles.pictureSide] as CFDictionary) else { throw WFFileProblem(WFReadable.damaged) }
        let bitmap = NSBitmapImageRep(cgImage: image)
        let png = kind == "png" ? bitmap.representation(using: .png, properties: [:]).flatMap { $0.count <= most ? $0 : nil } : nil
        guard let made = png ?? bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else { throw WFFileProblem(WFReadable.damaged) }
        return (WFPicture(mime: png == nil ? "image/jpeg" : "image/png", data: made.base64EncodedString()), "\(image.width) × \(image.height)")
    }

    /// Writes beside the file first, so a half-written one never takes its place. Returns the real path.
    nonisolated private static func save(_ data: Data, at place: WFFiles.Place, over old: String?, name: String) throws -> String {
        var file = old ?? "", mode = mode_t(0o644)
        if let old {
            // The question can have waited for minutes: the file must still be where it was.
            guard try real(place) == old else { throw WFFileProblem("\(place.name) has moved. Look again with files_list.") }
            mode = try info(old, place.name).mode
        } else {
            // The folders that are there already must be in the attached folder, whatever links are on the way.
            var there = try real(place.at.path, place.at.name), below = place.parts, passed: [String] = []
            while below.count > 1 {
                passed.append(below[0])
                do { there = try real(WFFiles.Place(at: place.at, parts: passed)) } catch Trouble.gone { break }
                below.removeFirst()
            }
            guard try info(there, place.name).folder else { throw WFFileProblem("A part of \"\(name)\" is a file, not a folder.") }
            file = there + "/" + below.joined(separator: "/")
            do { try FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true) }
            catch { throw WFFileProblem("The folder for \"\(name)\" could not be made.") }
        }
        let draft = (file as NSString).deletingLastPathComponent + "/.\(UUID().uuidString).tmp"
        guard FileManager.default.createFile(atPath: draft, contents: data, attributes: [.posixPermissions: Int(mode)]) else {
            throw WFFileProblem("This Mac does not let the app save \"\(place.name)\".")
        }
        guard rename(draft, file) == 0 else {
            let code = errno
            unlink(draft)
            throw code == EISDIR ? WFFileProblem("\(place.name) is a folder. Give the file another name.") : trouble(code, place.name)
        }
        return try real(file, place.name)
    }
}
