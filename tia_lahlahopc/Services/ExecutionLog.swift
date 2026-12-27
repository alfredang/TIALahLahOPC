import AppKit

/// The lasting log of all work on this Mac: one text file a day in Application Support/Planner/Execution log.
/// The Execution screen shows the last 500 runs; these files keep everything. They stay on this Mac.
@MainActor
enum ExecutionLog {
    static var folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Planner/Execution log", isDirectory: true)

    /// A finished task with everything its agent handed to others.
    static func keep(_ run: WFRun, in runs: [WFRun]) {
        var ids: Set<String> = [run.id], grew = true
        while grew {
            let more = runs.filter { !ids.contains($0.id) && $0.parentRunId.map(ids.contains) == true }.map(\.id)
            grew = !more.isEmpty
            ids.formUnion(more)
        }
        // `runs` has the newest first, and so do the lines. A file reads from the top.
        keep(WFLive.log(runs.filter { ids.contains($0.id) }).reversed(), title: "Task \(run.id)  \(run.memberName)  \(WFExecutionView.times(run))")
    }

    static func keep(_ lines: [WFLogLine], title: String, now: Date = Date()) {
        guard !Workforce.isDemo || folder.path.hasPrefix(FileManager.default.temporaryDirectory.path), !lines.isEmpty else { return }
        let day = DateFormatter()
        (day.locale, day.dateFormat) = (Locale(identifier: "en_US_POSIX"), "yyyy-MM-dd")
        let file = folder.appendingPathComponent("\(day.string(from: now)).txt")
        let text = Data("=== \(title)\n\(WFLive.text(lines))\n\n".utf8), manager = FileManager.default
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !manager.fileExists(atPath: file.path) { manager.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        guard let handle = try? FileHandle(forWritingTo: file) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: text)
    }

    static func show() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        NSWorkspace.shared.open(folder)
    }
}
