import Foundation

// The folder of files a sample company brings (spec section 71): the briefs, tables and pictures its labs work with.
// The data is `WFSampleFolder.json` (WorkforceSampleFiles.swift), the same file as LahLah OPC's
// `shared/workforce/sampleFiles.json`: a text file as text, a picture as base64, so it is written byte for byte.

struct WFSampleFolder: Decodable, Sendable {
    /// One file of the folder. `path` is from the folder, with `/`.
    struct File: Decodable, Sendable, Equatable {
        var path: String
        var text: String?
        var base64: String?
        /// What is written; nil when a picture's base64 cannot be read.
        var data: Data? { base64.map { Data(base64Encoded: $0) } ?? Data((text ?? "").utf8) }
    }
    var sample: String
    var folder: String
    var files: [File]

    static let all: [WFSampleFolder] = {
        // Generated and covered by scripts/test-workforce.swift, so this cannot fail in a shipped app.
        // swiftlint:disable:next force_try
        try! JSONDecoder().decode([WFSampleFolder].self, from: Data(json.utf8))
    }()
    static let noFolder = "Load a sample company that has a folder first."
    /// The row in the chat's + menu.
    static func row(_ folder: String) -> String { "Sample folder: \(folder)" }
    /// The folder of the sample that is loaded; nil when none is, or when it brings no folder.
    static func of(_ sample: String) -> WFSampleFolder? { sample.isEmpty ? nil : all.first { $0.sample == sample } }

    /// A path that stays in the folder: no `..`, no name that starts with a dot, no `\`, not from the root.
    static func safe(_ path: String) -> Bool {
        !path.isEmpty && !path.hasPrefix("/") && !path.contains("\\") && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && !$0.hasPrefix(".") }
    }

    /// The files to write: those that are not there yet. A file the learner has, changed or not, is never replaced.
    /// `there` holds the paths in the folder, with `/`, compared without case.
    func toWrite(there: [String]) -> [File] {
        let have = Set(there.map { $0.lowercased() })
        return files.filter { WFSampleFolder.safe($0.path) && !have.contains($0.path.lowercased()) }
    }

    /// Makes `<home>/<folder>` with every file of the plan that is not there yet, and gives the folder. Nothing that
    /// is there is replaced.
    @discardableResult
    func write(in home: URL) throws -> URL {
        let manager = FileManager.default, root = home.appendingPathComponent(folder, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        func place(_ path: String) -> URL { path.split(separator: "/").reduce(root) { $0.appendingPathComponent(String($1)) } }
        for file in toWrite(there: files.map(\.path).filter { manager.fileExists(atPath: place($0).path) }) {
            guard let data = file.data else { continue }
            let to = place(file.path)
            try manager.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            // A file that appeared meanwhile is left alone.
            do { try data.write(to: to, options: .withoutOverwriting) } catch CocoaError.fileWriteFileExists { continue }
        }
        return root
    }
}
