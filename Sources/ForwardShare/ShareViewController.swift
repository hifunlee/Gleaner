import AppKit
import SharedInbox
import UniformTypeIdentifiers

/// The entry WeChat lists under 合并转发 → 其他应用.
///
/// It only copies what WeChat hands over (`Chat History.txt`, or a ZIP when the chats
/// carry media) into the shared inbox, marks it ready, and opens the reader app,
/// which does all parsing and fetching. `com.apple.share-services` insists on a view
/// controller, so the view is a transparent 1×1 point and the request is completed as
/// soon as the files are on disk.
///
/// The Objective-C name is pinned because `NSExtensionPrincipalClass` is resolved
/// through the Objective-C runtime.
@objc(WFRShareViewController)
final class ShareViewController: NSViewController {
    private var started = false

    override func loadView() {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        view.alphaValue = 0
        self.view = view
        preferredContentSize = .zero
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        guard !started, let context = extensionContext else { return }
        started = true
        Task { @MainActor in
            await Self.handOver(context: context)
        }
    }

    @MainActor
    private static func handOver(context: NSExtensionContext) async {
        let providers = context.inputItems
            .compactMap { $0 as? NSExtensionItem }
            .flatMap { $0.attachments ?? [] }

        do {
            let folder = try SharedInbox.makeDropFolder()
            var handedOver = false
            defer { if !handedOver { try? FileManager.default.removeItem(at: folder) } }
            var saved = 0
            for (index, provider) in providers.enumerated() {
                if try await save(provider, index: index, into: folder) { saved += 1 }
            }
            guard saved > 0 else {
                context.cancelRequest(withError: CocoaError(.fileReadNoPermission))
                return
            }
            try SharedInbox.markReady(folder)
            handedOver = true
        } catch {
            context.cancelRequest(withError: error)
            return
        }

        openContainingApp()
        context.completeRequest(returningItems: nil, completionHandler: nil)
    }

    /// Copies one attachment into `folder`. Prefers a file representation (WeChat
    /// offers the .txt / .zip as a file); falls back to plain text.
    private static func save(_ provider: NSItemProvider, index: Int, into folder: URL) async throws -> Bool {
        let registered = provider.registeredTypeIdentifiers
        let fileType = registered.first { id in
            guard let type = UTType(id) else { return false }
            return type.conforms(to: .data) && !type.conforms(to: .url)
        }
        let baseName = "\(index + 1)-" + (sanitize(provider.suggestedName) ?? "shared")

        if let fileType {
            let ext = UTType(fileType)?.preferredFilenameExtension ?? "dat"
            let name = (baseName as NSString).pathExtension.isEmpty ? "\(baseName).\(ext)" : baseName
            let target = folder.appendingPathComponent(name)
            let ok: Bool = await withCheckedContinuation { continuation in
                // The temporary file only lives until this handler returns, so copy inside it
                _ = provider.loadFileRepresentation(forTypeIdentifier: fileType) { url, _ in
                    guard let url else { continuation.resume(returning: false); return }
                    do {
                        try FileManager.default.copyItem(at: url, to: target)
                        continuation.resume(returning: true)
                    } catch {
                        continuation.resume(returning: false)
                    }
                }
            }
            if ok { return true }
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            let text: String? = await withCheckedContinuation { continuation in
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                    if let s = item as? String { continuation.resume(returning: s) }
                    else if let d = item as? Data { continuation.resume(returning: String(data: d, encoding: .utf8)) }
                    else { continuation.resume(returning: nil) }
                }
            }
            if let text, !text.isEmpty {
                try Data(text.utf8).write(to: folder.appendingPathComponent("\(baseName).txt"))
                return true
            }
        }
        return false
    }

    private static func sanitize(_ name: String?) -> String? {
        guard let name, !name.isEmpty else { return nil }
        let cleaned = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return cleaned.hasPrefix(".") ? "shared" + cleaned : cleaned
    }

    /// …/拾文.app/Contents/PlugIns/Share.appex → the .app
    private static func openContainingApp() {
        let appURL = Bundle.main.bundleURL
            .deletingLastPathComponent() // PlugIns
            .deletingLastPathComponent() // Contents
            .deletingLastPathComponent() // .app
        guard appURL.pathExtension == "app" else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: appURL, configuration: configuration, completionHandler: nil)
    }
}
