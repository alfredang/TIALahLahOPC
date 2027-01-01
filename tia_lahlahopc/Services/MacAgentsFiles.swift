import AppKit
import Foundation
import Observation

/// Each agent's own AGENTS.md (spec section 68): its memory as a file in `agents/<agent id>/`, kept the same as the
/// team file in both directions. The rules are `WFAgentsFile`; this reads and writes the files.
@MainActor
final class MacAgentsFiles {
    static let shared = MacAgentsFiles()
    private var store: WorkforceStore?
    private var started = false
    /// What this Mac wrote or took in last, by agent.
    private var last: [String: String] = [:]

    private var folder: URL? { store?.agentsFolder }
    private var lastURL: URL? { folder?.appendingPathComponent("written.json") }
    private func file(_ id: String) -> URL? { folder?.appendingPathComponent(id).appendingPathComponent(WFAgentsFile.name) }

    func start(_ store: WorkforceStore) {
        guard !started else { return }
        started = true
        self.store = store
        if let url = lastURL, let data = try? Data(contentsOf: url), let read = try? JSONDecoder().decode([String: String].self, from: data) { last = read }
        WFAgentsFile.show = { [weak self] id in
            self?.sync()
            if let url = self?.file(id) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.sync() }
        }
        watch()
        sync()
    }

    /// Compares again after each change of the team file.
    private func watch() {
        guard let store else { return }
        withObservationTracking { _ = store.doc } onChange: { [weak self] in
            Task { @MainActor in
                self?.sync()
                self?.watch()
            }
        }
    }

    func sync() {
        guard let store, let folder else { return }
        let manager = FileManager.default
        let before = last
        for agent in store.doc.members where agent.isAgent {
            guard let url = file(agent.id) else { continue }
            let onDisk = (try? Data(contentsOf: url)).flatMap { String(data: $0, encoding: .utf8) }
            var text = WFMemoryFile.text(name: agent.name, notes: agent.memory)
            switch WFAgentsFile.step(file: onDisk, memory: text, last: last[agent.id]) {
            case .nothing: break
            case .take:
                if let onDisk, let taken = WFAgentsFile.take(onDisk, memory: agent.memory, now: Date(), last: last[agent.id]) {
                    store.update { doc in
                        guard let index = doc.members.firstIndex(where: { $0.id == agent.id }) else { return }
                        doc.members[index].memory = taken
                        doc.members[index].updatedAt = Date()
                    }
                    text = WFMemoryFile.text(name: agent.name, notes: taken)
                }
                write(text, to: url)
            case .write: write(text, to: url)
            }
            last[agent.id] = text
        }
        // The folder of an agent that is no longer in the team file goes.
        let ids = Set(store.doc.members.filter(\.isAgent).map(\.id))
        for name in (try? manager.contentsOfDirectory(atPath: folder.path)) ?? [] where !ids.contains(name) {
            let url = folder.appendingPathComponent(name)
            var isFolder: ObjCBool = false
            guard manager.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue else { continue }
            try? manager.removeItem(at: url.appendingPathComponent(WFAgentsFile.name))
            if ((try? manager.contentsOfDirectory(atPath: url.path)) ?? ["?"]).isEmpty { try? manager.removeItem(at: url) }
        }
        last = last.filter { ids.contains($0.key) }
        if last != before, let url = lastURL, let data = try? JSONEncoder().encode(last) {
            try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    private func write(_ text: String, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url, options: .atomic)
    }
}
