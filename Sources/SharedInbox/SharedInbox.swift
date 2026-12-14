import Foundation

/// The hand-over folder between the share extension and the app.
///
/// The extension runs sandboxed inside WeChat's share sheet, so the only place both
/// processes can reach is the app-group container. Each share becomes one folder
/// `Inbox/<timestamp>-<uuid>/` holding the received files; the extension writes a
/// `READY` marker last, and the app only imports folders that have it.
public enum SharedInbox {
    public static let infoDictionaryKey = "WFRAppGroupIdentifier"
    /// Team-prefixed because macOS provisions app groups per team; the same literal
    /// works for an ad-hoc local build.
    public static let fallbackGroup = "GLNRLOCAL1.io.github.gleaner.shared"
    public static let readyMarker = "READY"

    public static var groupIdentifier: String {
        let declared = Bundle.main.object(forInfoDictionaryKey: infoDictionaryKey) as? String
        guard let declared, !declared.isEmpty else { return fallbackGroup }
        return declared
    }

    public static func inboxDirectory() -> URL? {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupIdentifier) else {
            return nil
        }
        let inbox = container.appendingPathComponent("Inbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return inbox
    }

    /// A fresh, private folder for one share.
    public static func makeDropFolder() throws -> URL {
        guard let inbox = inboxDirectory() else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "无法访问共享容器 \(groupIdentifier)"])
        }
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        let folder = inbox.appendingPathComponent("\(stamp)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return folder
    }

    public static func markReady(_ folder: URL) throws {
        try Data().write(to: folder.appendingPathComponent(readyMarker), options: .atomic)
    }

    /// Completed drop folders, oldest first.
    public static func readyFolders() -> [URL] {
        guard let inbox = inboxDirectory(),
              let entries = try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil) else {
            return []
        }
        return entries
            .filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent(readyMarker).path) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
