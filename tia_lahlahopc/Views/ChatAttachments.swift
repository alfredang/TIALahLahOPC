import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The images and files that go with one message to an agent. Each is copied into the agents' workspace,
/// so it is still there when the chat is opened again, and its path goes at the end of the message.
@MainActor
final class ChatAttachments: ObservableObject {
    @Published private(set) var files: [URL] = []
    @Published var problem: String?

    static let limit = 10
    static let sizeLimit = 50 << 20
    nonisolated static let mark = "\n\nAttached files (open each one before you answer):\n"
    nonisolated static let images: Set<String> = ["png", "jpg", "jpeg", "gif", "webp"]

    static var folder: URL { HermesBridge.workspaceURL.appendingPathComponent("attachments", isDirectory: true) }

    func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Choose images or files for the agent to read"
        panel.prompt = "Attach"
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func add(_ urls: [URL]) {
        problem = nil
        for url in urls {
            guard files.count < Self.limit else { problem = "You can attach \(Self.limit) files at a time."; return }
            do { files.append(try Self.keep(url)) } catch { problem = WorkforceEngine.text(of: error) }
        }
    }

    /// Copied files or a copied picture. False for plain text, which pastes as usual.
    func paste(_ pasteboard: NSPasteboard = .general) -> Bool {
        guard let urls = AgentTerminalView.pastedFiles(from: pasteboard) else { return false }
        add(urls)
        return true
    }

    func remove(_ url: URL) {
        files.removeAll { $0 == url }
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    /// The message with its attachments; the box is empty afterwards.
    func attach(to text: String) -> String {
        defer { files = []; problem = nil }
        return Self.join(text, files)
    }

    nonisolated static func join(_ text: String, _ files: [URL]) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !files.isEmpty else { return text }
        return (text.isEmpty ? "Look at what I attached." : text) + mark + files.map { "- \($0.path)" }.joined(separator: "\n")
    }

    /// What was typed, and what was attached, from a sent message.
    nonisolated static func split(_ message: String) -> (text: String, files: [URL]) {
        guard let range = message.range(of: mark) else { return (message, []) }
        return (String(message[..<range.lowerBound]), message[range.upperBound...].split(separator: "\n").compactMap {
            $0.hasPrefix("- /") ? URL(fileURLWithPath: String($0.dropFirst(2))) : nil
        })
    }

    /// Copies a file into the workspace, in a form the agents can open: an iPhone photo becomes a JPEG,
    /// and a Word document gets its plain text beside it.
    static func keep(_ url: URL) throws -> URL {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        let name = url.lastPathComponent
        guard values.isDirectory != true else { throw WFRunError.message("\(name) is a folder. Attach the files in it.") }
        guard (values.fileSize ?? 0) <= sizeLimit else { throw WFRunError.message("\(name) is larger than 50 MB.") }
        let place = folder.appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let kind = url.pathExtension.lowercased()
        if ["heic", "heif", "tif", "tiff", "bmp"].contains(kind) {
            guard let image = NSImage(contentsOf: url), let tiff = image.tiffRepresentation,
                  let jpeg = NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) else {
                throw WFRunError.message("\(name) could not be read as a picture.")
            }
            let copy = place.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".jpg")
            try jpeg.write(to: copy)
            return copy
        }
        let copy = place.appendingPathComponent(name)
        try FileManager.default.copyItem(at: url, to: copy)
        if ["doc", "docx", "rtf", "odt"].contains(kind) {
            let text = Process()
            text.executableURL = URL(fileURLWithPath: "/usr/bin/textutil")
            text.arguments = ["-convert", "txt", "-output", copy.path + ".txt", copy.path]
            text.standardError = FileHandle.nullDevice
            if (try? text.run()) != nil {
                text.waitUntilExit()
                let plain = URL(fileURLWithPath: copy.path + ".txt")
                if text.terminationStatus == 0, FileManager.default.fileExists(atPath: plain.path) { return plain }
            }
        }
        return copy
    }

    static func isImage(_ url: URL) -> Bool { images.contains(url.pathExtension.lowercased()) }
    /// "Offer.docx" for the plain text made of it.
    static func title(_ url: URL) -> String {
        let name = url.lastPathComponent
        return name.hasSuffix(".txt") && [".doc", ".docx", ".rtf", ".odt"].contains(where: name.dropLast(4).lowercased().hasSuffix) ? String(name.dropLast(4)) : name
    }
}

/// A row of attached files: small pictures, and names for the rest.
struct AttachmentChips: View {
    var files: [URL]
    var remove: ((URL) -> Void)?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(files, id: \.self) { file in
                    HStack(spacing: 6) {
                        Button { NSWorkspace.shared.open(file) } label: {
                            HStack(spacing: 6) {
                                if ChatAttachments.isImage(file), let image = NSImage(contentsOf: file) {
                                    Image(nsImage: image).resizable().scaledToFill().frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 5))
                                } else {
                                    Image(systemName: "doc").font(.system(size: 13)).foregroundStyle(LL.muted).frame(width: 20, height: 28)
                                }
                                Text(ChatAttachments.title(file)).font(.ll(size: 12)).foregroundStyle(LL.ink).lineLimit(1).truncationMode(.middle).frame(maxWidth: 150)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Open \(ChatAttachments.title(file))")
                        if let remove {
                            Button { remove(file) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(LL.muted).frame(width: 18, height: 28).contentShape(Rectangle()) }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Remove \(ChatAttachments.title(file))")
                        }
                    }
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(LL.card, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(LL.hairlineStrong))
                }
            }
        }
    }
}

struct AttachButton: View {
    @ObservedObject var attachments: ChatAttachments
    var body: some View {
        Button { attachments.choose() } label: {
            Image(systemName: "paperclip").font(.system(size: 14, weight: .semibold)).foregroundStyle(LL.ink)
                .frame(width: 32, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Attach images or files. You can also drop them here, or paste a screenshot.")
        .accessibilityLabel("Attach images or files")
        .accessibilityIdentifier("chat.attach")
    }
}

/// ⌘V with a picture or files on the clipboard, while a SwiftUI text box has the keyboard. Such a
/// box takes only text, so AppKit switches Paste off and `onPasteCommand` is never called.
struct PicturePaste: NSViewRepresentable {
    var active: Bool
    var paste: () -> Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let coordinator = context.coordinator
        coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak view] event in
            guard coordinator.active, event.window === view?.window,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "v",
                  coordinator.paste?() == true else { return event }
            return nil
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.active = active
        context.coordinator.paste = paste
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
        coordinator.monitor = nil
    }

    final class Coordinator {
        var active = false
        var paste: (() -> Bool)?
        var monitor: Any?
    }
}
