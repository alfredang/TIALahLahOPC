import AppKit
import SwiftUI

/// Skill folders kept on this Mac: `Application Support/Planner/Skills/<group>/<skill>/SKILL.md`, in the
/// layout Hermes Agent and Claude Code use. One that is added becomes a skill of the company; its other
/// files stay in the folder, and the skill says where that is.
enum SkillLibrary {
    struct Entry: Identifiable, Hashable {
        var id: String { file.path }
        var name: String
        var description: String
        var group: String
        var file: URL
    }

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Planner/Skills", isDirectory: true)
    }

    static let textLimit = 40_000
    private static var cache: (at: Date, entries: [Entry])?

    /// The skills that come with the app, the same twenty as LahLah OPC's library.
    static var builtInFolder: URL? { Bundle.main.resourceURL?.appendingPathComponent("skill-library", isDirectory: true) }
    static let builtInGroup = "Built in"

    /// The built-in skills first, then the ones in this Mac's own folder.
    static func entries() -> [Entry] {
        if let cache, Date().timeIntervalSince(cache.at) < 30 { return cache.entries }
        let builtIn = builtInFolder.map { entries(in: $0).map { Entry(name: $0.name, description: $0.description, group: builtInGroup, file: $0.file) } } ?? []
        let all = builtIn + entries(in: folder)
        cache = (Date(), all)
        return all
    }

    static func entries(in root: URL) -> [Entry] {
        var found: [Entry] = []
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        while let url = files?.nextObject() as? URL {
            guard url.lastPathComponent == "SKILL.md", let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let parsed = parse(text), place = url.deletingLastPathComponent()
            let parts = place.path.dropFirst(root.path.count).split(separator: "/")
            found.append(Entry(name: parsed.name.isEmpty ? place.lastPathComponent : parsed.name, description: parsed.description,
                               group: parts.count > 1 ? String(parts[0]) : "", file: url))
        }
        found.sort { ($0.group, $0.name.lowercased()) < ($1.group, $1.name.lowercased()) }
        return found
    }

    /// The name and description of the front matter, and the text below it.
    static func parse(_ text: String) -> (name: String, description: String, body: String) {
        guard text.hasPrefix("---"), let end = text.range(of: "\n---", range: text.index(text.startIndex, offsetBy: 3)..<text.endIndex) else { return ("", "", text) }
        var name = "", description = ""
        for line in text[text.startIndex..<end.lowerBound].split(separator: "\n") {
            func value(_ key: String) -> String? {
                guard line.hasPrefix(key + ":") else { return nil }
                return line.dropFirst(key.count + 1).trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            }
            if let found = value("name") { name = found }
            if let found = value("description") { description = found }
        }
        let rest = text[end.upperBound...]
        return (name, description, String(rest.drop { $0 != "\n" }).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func skill(_ entry: Entry, source: String = "library") -> WFSkill? {
        guard let text = try? String(contentsOf: entry.file, encoding: .utf8) else { return nil }
        var skill = WFSkill()
        skill.name = entry.name
        skill.description = String(entry.description.prefix(300))
        let place = entry.file.deletingLastPathComponent(), body = parse(text).body
        let others = ((try? FileManager.default.contentsOfDirectory(atPath: place.path)) ?? []).filter { $0 != "SKILL.md" && !$0.hasPrefix(".") }
        skill.instructions = (others.isEmpty ? "" : "The files this skill names are in \(place.path)\n\n") + String(body.prefix(textLimit))
        skill.source = source
        return skill
    }

    /// Adds it once; a skill of the same name is kept as it is.
    @MainActor @discardableResult
    static func add(_ entry: Entry, to store: WorkforceStore, source: String = "library") -> WFSkill? {
        if let have = store.doc.skills.first(where: { $0.name.lowercased() == entry.name.lowercased() }) { return have }
        guard let skill = skill(entry, source: source) else { return nil }
        store.save(skill)
        return store.doc.skills.first { $0.id == skill.id }
    }

    @MainActor static func importFolder(into store: WorkforceStore) {
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.allowsMultipleSelection) = (true, false, true)
        panel.message = "Choose a folder with a SKILL.md, or a folder of such folders."
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { for entry in entries(in: url) { add(entry, to: store, source: "imported") } }
    }
}

/// The library, to search and add from.
struct SkillLibraryView: View {
    @Environment(Workforce.self) private var workforce
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var all = SkillLibrary.entries()

    var body: some View {
        let have = Set(workforce.store.doc.skills.map { $0.name.lowercased() }), words = search.lowercased()
        let shown = all.filter { words.isEmpty || "\($0.name) \($0.description) \($0.group)".lowercased().contains(words) }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Skill library").font(.ll(.title3, .bold))
                Spacer()
                Button("Open folder") { try? FileManager.default.createDirectory(at: SkillLibrary.folder, withIntermediateDirectories: true); NSWorkspace.shared.open(SkillLibrary.folder) }.llButton()
                Button("Done") { dismiss() }.llButton(prominent: true).keyboardShortcut(.defaultAction)
            }
            TextField("Search \(all.count) skills", text: $search).textFieldStyle(.roundedBorder)
            if all.isEmpty {
                Text("The library is empty. Put skill folders, each with a SKILL.md, into the folder.").foregroundStyle(LL.muted)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { entry in
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) { Text(entry.name).font(.ll(.body, .semibold)); if !entry.group.isEmpty { WFTag(entry.group) } }
                                if !entry.description.isEmpty { Text(entry.description).font(.ll(.footnote)).foregroundStyle(LL.muted).lineLimit(2) }
                            }
                            Spacer(minLength: 0)
                            if have.contains(entry.name.lowercased()) { Text("Added").font(.ll(.footnote)).foregroundStyle(LL.ok) }
                            else { Button("Add") { SkillLibrary.add(entry, to: workforce.store) }.llButton() }
                        }
                        .padding(.vertical, 8)
                        Divider()
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 620, height: 560)
    }
}
