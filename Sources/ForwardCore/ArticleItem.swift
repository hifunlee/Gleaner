import Foundation

public enum ArticleFetchState: Codable, Equatable, Sendable {
    case queued
    case fetching
    case completed
    case unavailable(String)
    case rateLimited
    case failed(String)
    /// 外部文章 / 视频号 / 文本链接: kept as a link, full text not fetched
    case linkOnly

    public var label: String {
        switch self {
        case .queued:
            return "等待抓取正文"
        case .fetching:
            return "正在读取正文…"
        case .completed:
            return "正文已就绪"
        case .unavailable(let reason):
            return reason.isEmpty ? "原文已不可查看" : reason
        case .rateLimited:
            return "触发网页验证，请稍后重试或点链接查看"
        case .failed(let message):
            return message.isEmpty ? "正文读取失败" : "读取失败：\(message)"
        case .linkOnly:
            return "已保存链接（非公众号文章，不抓取正文）"
        }
    }

    public var isTerminalSuccess: Bool {
        if case .completed = self { return true }
        return false
    }

    public var isErrorOrWarning: Bool {
        switch self {
        case .unavailable, .rateLimited, .failed:
            return true
        case .queued, .fetching, .completed, .linkOnly:
            return false
        }
    }
}

public struct ArticleItem: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var dedupKey: String
    public var url: String
    public var title: String
    public var publisher: String
    public var author: String
    public var publishTime: String
    public var summary: String
    public var markdownContent: String
    public var plainTextContent: String
    public var collectedAt: Date
    public var fetchState: ArticleFetchState
    /// Where the link came from in the chat export
    public var kind: SharedLink.Kind
    public var sender: String
    public var sharedAt: String
    /// Nested 聊天记录 labels + the import it came from
    public var context: [String]
    public var importLabel: String
    /// Every import (batch) this link arrived in, oldest first. Optional so drafts saved by
    /// earlier versions still decode; use `batchLabels` to read it.
    public var batches: [String]? = nil

    public var batchLabels: [String] {
        if let batches, !batches.isEmpty { return batches }
        return importLabel.isEmpty ? [] : [importLabel]
    }

    public mutating func addBatch(_ label: String) {
        guard !label.isEmpty else { return }
        var list = batchLabels
        if !list.contains(label) { list.append(label) }
        batches = list
    }

    public init(
        id: UUID = UUID(),
        dedupKey: String,
        url: String,
        title: String = "",
        publisher: String = "",
        author: String = "",
        publishTime: String = "",
        summary: String = "",
        markdownContent: String = "",
        plainTextContent: String = "",
        collectedAt: Date = Date(),
        fetchState: ArticleFetchState = .queued,
        kind: SharedLink.Kind = .wechatArticle,
        sender: String = "",
        sharedAt: String = "",
        context: [String] = [],
        importLabel: String = ""
    ) {
        self.id = id
        self.dedupKey = dedupKey
        self.url = url
        self.title = title
        self.publisher = publisher
        self.author = author
        self.publishTime = publishTime
        self.summary = summary
        self.markdownContent = markdownContent
        self.plainTextContent = plainTextContent
        self.collectedAt = collectedAt
        self.fetchState = fetchState
        self.kind = kind
        self.sender = sender
        self.sharedAt = sharedAt
        self.context = context
        self.importLabel = importLabel
    }

    /// Only 公众号 articles have their full text fetched
    public var isFetchable: Bool { kind == .wechatArticle }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "（正在获取文章标题…）" : trimmed
    }

    public var displayPublisher: String {
        let trimmed = publisher.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if kind != .wechatArticle { return URL(string: url)?.host ?? kind.label }
        return "未知公众号"
    }

    public var characterCount: Int {
        plainTextContent.filter { !$0.isWhitespace }.count
    }
}

public enum ArticleDraftStore {
    private static var storeURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let folder = appSupport.appendingPathComponent("Gleaner", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: folder,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        return folder.appendingPathComponent("articles-draft.json")
    }

    public static func load() -> [ArticleItem] {
        let url = storeURL
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([ArticleItem].self, from: data) else {
            return []
        }
        return decoded.map { item in
            var copy = item
            if copy.fetchState == .fetching {
                copy.fetchState = copy.plainTextContent.isEmpty ? .queued : .completed
            }
            return copy
        }
    }

    public static func save(_ items: [ArticleItem]) {
        let url = storeURL
        let tempURL = url.appendingPathExtension("tmp")
        guard let data = try? JSONEncoder().encode(items) else { return }
        do {
            try data.write(to: tempURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempURL.path)
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: tempURL)
            } else {
                try FileManager.default.moveItem(at: tempURL, to: url)
            }
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
        }
    }
}
