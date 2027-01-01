import AppKit

/// The folder of files a sample company brings (spec section 71), on this Mac: `Documents/TIA LahLah OPC/<folder>`.
/// The files and the rule that nothing there is replaced are in the shared `WFSampleFolder`.
@MainActor
enum SampleFolders {
    /// LahLah OPC makes them in `Documents/LahLah OPC`; this app has its own folder beside it.
    static let homeName = "TIA LahLah OPC"

    /// Where the folders are made. A run on sample data never writes among the documents of whoever uses this Mac:
    /// it writes under `-debugSampleFolderHome <folder>`, or in the temporary folder.
    static var home: URL {
        #if DEBUG
        if HermesBridge.isSampleRun {
            if let given = UserDefaults.standard.string(forKey: "debugSampleFolderHome"), given.hasPrefix("/") { return URL(fileURLWithPath: given, isDirectory: true) }
            return FileManager.default.temporaryDirectory.appendingPathComponent("tia-lahlah-opc-sample-run", isDirectory: true).appendingPathComponent(homeName, isDirectory: true)
        }
        #endif
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents", isDirectory: true)
        return documents.appendingPathComponent(homeName, isDirectory: true)
    }

    /// Writes the files of the sample's folder that are missing and gives the folder; nil when the sample brings none.
    @discardableResult
    static func make(for sample: String) throws -> URL? {
        guard let plan = WFSampleFolder.of(sample) else { return nil }
        return try plan.write(in: home)
    }

    /// The row of the chat's + menu: makes the folder when it is not there and attaches it, with no dialog.
    static func attach(_ sample: String, to files: ChatFiles) {
        do {
            guard let folder = try make(for: sample) else { files.problem = WFSampleFolder.noFolder; return }
            files.add([folder])
        } catch { files.problem = "The sample folder could not be made in Documents ▸ \(homeName): \(WorkforceEngine.text(of: error))" }
    }
}
