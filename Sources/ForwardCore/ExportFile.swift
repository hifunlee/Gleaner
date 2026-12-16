import Foundation

/// "Copy as file": the combined Markdown is written to a small outbox folder and the file
/// itself goes on the clipboard, so it can be pasted into a chat as an attachment.
/// WeChat refuses very long pasted text, but accepts a file of any practical size.
public enum ExportFile {
    /// How many generated files the outbox keeps. Chat apps copy the file when it is sent,
    /// so pruning older ones never affects anything already shared.
    public static let outboxLimit = 20

    /// A name that says who shared what and when, e.g. `示例分享人分享_11-28至12-01_15篇.md`.
    public static func suggestedName(for items: [ArticleItem], now: Date = Date()) -> String {
        var senders: [String] = []
        for item in items {
            let s = item.sender.trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty, !senders.contains(s) { senders.append(s) }
        }
        let who: String
        switch senders.count {
        case 0: who = "微信转发"
        case 1: who = "\(senders[0])分享"
        default: who = "\(senders[0])等\(senders.count)人分享"
        }

        let dates = items.compactMap { parseDay($0.sharedAt) }.sorted { ($0.y, $0.m, $0.d) < ($1.y, $1.m, $1.d) }
        let span: String
        if let first = dates.first, let last = dates.last {
            let sameYear = first.y == last.y
            let fmt = { (d: Day) -> String in
                sameYear ? String(format: "%02d-%02d", d.m, d.d) : String(format: "%04d-%02d-%02d", d.y, d.m, d.d)
            }
            span = first == last ? fmt(first) : "\(fmt(first))至\(fmt(last))"
        } else {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            span = f.string(from: now)
        }
        return sanitize("\(who)_\(span)_\(items.count)篇") + ".md"
    }

    /// Writes `markdown` into `outbox` under `name` (replacing a file of the same name)
    /// and prunes the folder to the newest `outboxLimit` files.
    @discardableResult
    public static func write(markdown: String, name: String, outbox: URL) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: outbox, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = outbox.appendingPathComponent(name)
        try Data(markdown.utf8).write(to: url, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        prune(outbox, keep: outboxLimit)
        return url
    }

    static func prune(_ outbox: URL, keep: Int) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: outbox, includingPropertiesForKeys: [.contentModificationDateKey],
                                                      options: [.skipsHiddenFiles]) else { return }
        let dated = files.map { url -> (URL, Date) in
            let d = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return (url, d)
        }.sorted { $0.1 > $1.1 }
        for (url, _) in dated.dropFirst(keep) {
            try? fm.removeItem(at: url)
        }
    }

    // MARK: - Helpers

    struct Day: Equatable {
        var y: Int, m: Int, d: Int
    }

    /// "2026-11-28 10:17", "2026-12-1 08:24", "2026年9月8日 09:00" → day
    static func parseDay(_ s: String) -> Day? {
        let digits = s.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard digits.count >= 3, digits[0] >= 1970, (1...12).contains(digits[1]), (1...31).contains(digits[2]) else {
            return nil
        }
        return Day(y: digits[0], m: digits[1], d: digits[2])
    }

    static func sanitize(_ name: String) -> String {
        let banned = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        let cleaned = String(String.UnicodeScalarView(name.unicodeScalars.map { banned.contains($0) ? "-" : $0 }))
        let trimmed = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespaces))
        return String(trimmed.prefix(80))
    }
}
