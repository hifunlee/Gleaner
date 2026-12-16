import AppKit
import Combine
import ForwardCore
import Foundation
import SharedInbox
import UniformTypeIdentifiers

/// One import (a share from WeChat, a dropped file, or pasted text)
struct ImportRecord: Identifiable {
    let id = UUID()
    let label: String
    let date: Date
    let total: Int
    let added: Int
}

enum KindFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case wechat = "公众号"
    case other = "其他链接"
    var id: String { rawValue }
}

@MainActor
final class AppViewModel: ObservableObject {
    static let shared = AppViewModel()

    @Published var articles: [ArticleItem] = []
    @Published var selectedArticleID: UUID?
    @Published var searchQuery = ""
    @Published var kindFilter: KindFilter = .all
    /// nil = all batches; otherwise one import label (e.g. 「示例分享人 · 2025-11-28 ~ 2025-12-1」)
    @Published var batchFilter: String?
    /// Import labels, most recent first (persisted so the order survives restarts)
    @Published private(set) var batchOrder: [String] = UserDefaults.standard.stringArray(forKey: "Gleaner.BatchOrder") ?? []
    @Published var imports: [ImportRecord] = []
    @Published var statusMessage = "在微信里对聊天记录「多选 → 合并转发 → 其他应用 → 拾文」，或把导出的 .txt / .zip 拖进来。"
    @Published var isStatusWarning = false
    @Published var showPasteSheet = false
    @Published var pasteInputText = ""
    @Published var isDropTargeted = false

    private let fetcher = ArticleContentFetcher()
    private var inboxTimer: Timer?

    private init() {
        articles = ArticleDraftStore.load()
        selectedArticleID = articles.first?.id
        for item in articles where item.fetchState == .queued {
            triggerFetch(for: item.id)
        }
        // The share extension drops files into the app-group inbox and launches us;
        // a light poll also catches shares that arrive while we are already open.
        inboxTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.processInbox() }
        }
        processInbox()
    }

    // MARK: - Derived

    /// Batches that still have items, newest first; labels from older drafts that were never
    /// recorded in `batchOrder` follow in list order.
    var batchChoices: [(label: String, count: Int)] {
        var counts: [String: Int] = [:]
        var firstSeen: [String] = []
        for item in articles {
            for label in item.batchLabels {
                if counts[label] == nil { firstSeen.append(label) }
                counts[label, default: 0] += 1
            }
        }
        let ordered = batchOrder.filter { counts[$0] != nil } + firstSeen.reversed().filter { !batchOrder.contains($0) }
        return ordered.map { ($0, counts[$0] ?? 0) }
    }

    var filteredArticles: [ArticleItem] {
        let inBatch = batchFilter.map { label in articles.filter { $0.batchLabels.contains(label) } } ?? articles
        let byKind: [ArticleItem]
        switch kindFilter {
        case .all: byKind = inBatch
        case .wechat: byKind = inBatch.filter { $0.kind == .wechatArticle }
        case .other: byKind = inBatch.filter { $0.kind != .wechatArticle }
        }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return byKind }
        return byKind.filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || $0.publisher.localizedCaseInsensitiveContains(q)
                || $0.sender.localizedCaseInsensitiveContains(q)
                || $0.plainTextContent.localizedCaseInsensitiveContains(q)
                || $0.url.localizedCaseInsensitiveContains(q)
        }
    }

    var selectedArticle: ArticleItem? {
        guard let id = selectedArticleID else { return nil }
        return articles.first { $0.id == id }
    }

    var completedCount: Int { articles.filter { $0.fetchState.isTerminalSuccess }.count }
    var fetchingCount: Int { articles.filter { $0.fetchState == .fetching || $0.fetchState == .queued }.count }
    var failedCount: Int { articles.filter { $0.fetchState.isErrorOrWarning }.count }
    var totalCharacters: Int { articles.reduce(0) { $0 + $1.characterCount } }

    // MARK: - Import entry points

    /// Files from the share extension, Finder "Open With", Dock, drag & drop, or ⌘O
    func importFiles(_ urls: [URL]) {
        for url in urls {
            do {
                let loaded = try TranscriptLoader.load(fileURL: url)
                ingest(loaded)
            } catch {
                setStatus(error.localizedDescription, warning: true)
            }
        }
    }

    func importPastedText() {
        let text = pasteInputText
        do {
            ingest(try TranscriptLoader.load(text: text, sourceName: "粘贴的文本"))
            pasteInputText = ""
            showPasteSheet = false
        } catch {
            setStatus("粘贴的内容里没有找到聊天记录或链接", warning: true)
        }
    }

    func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.title = "打开微信导出的聊天记录"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.plainText, .zip, UTType(filenameExtension: "txt") ?? .plainText]
        guard panel.runModal() == .OK else { return }
        importFiles(panel.urls)
    }

    func processInbox() {
        for folder in SharedInbox.readyFolders() {
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            let payload = files.filter { $0.lastPathComponent != SharedInbox.readyMarker }
            importFiles(payload)
            try? FileManager.default.removeItem(at: folder)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func ingest(_ loaded: LoadedTranscript) {
        let label = loaded.summary.messageCount > 0 ? loaded.summary.label : loaded.sourceName
        var added = 0
        var firstNew: UUID?
        for link in loaded.links {
            guard let valid = WeChatURLValidator.validate(link.url) ?? WeChatURLValidator.validateExternal(link.url) else {
                continue
            }
            if let idx = articles.firstIndex(where: { $0.dedupKey == valid.dedupKey }) {
                // Already have it: fill in what the export knows, retry if it had failed
                if articles[idx].title.isEmpty { articles[idx].title = link.title }
                if articles[idx].sender.isEmpty { articles[idx].sender = link.sender; articles[idx].sharedAt = link.sentAt }
                if articles[idx].fetchState.isErrorOrWarning && articles[idx].isFetchable { triggerFetch(for: articles[idx].id) }
                // Shared again in this forward: it belongs to this batch too
                articles[idx].addBatch(label)
                continue
            }
            let item = ArticleItem(
                dedupKey: valid.dedupKey,
                url: valid.originalURL,
                title: link.title,
                fetchState: link.kind == .wechatArticle ? .queued : .linkOnly,
                kind: link.kind,
                sender: link.sender,
                sharedAt: link.sentAt,
                context: link.context,
                importLabel: label
            )
            var stamped = item
            stamped.addBatch(label)
            articles.append(stamped)
            firstNew = firstNew ?? item.id
            added += 1
            if item.isFetchable { triggerFetch(for: item.id) }
        }
        imports.insert(ImportRecord(label: label, date: Date(), total: loaded.links.count, added: added), at: 0)
        if !loaded.links.isEmpty {
            // Show just this forward, so 「复制为文件」 hands over exactly what was shared
            batchOrder = [label] + batchOrder.filter { $0 != label }
            UserDefaults.standard.set(Array(batchOrder.prefix(200)), forKey: "Gleaner.BatchOrder")
            batchFilter = label
        }
        if let firstNew { selectedArticleID = firstNew }
        persist()

        let wechat = loaded.links.filter { $0.kind == .wechatArticle }.count
        let others = loaded.links.count - wechat
        if loaded.links.isEmpty {
            setStatus("「\(label)」共 \(loaded.summary.messageCount) 条消息，没有找到链接", warning: true)
        } else {
            setStatus("已导入「\(label)」：公众号 \(wechat) 篇、其他链接 \(others) 条（新增 \(added)），正在后台读取正文…", warning: false)
        }
    }

    // MARK: - Full-text fetching

    private func triggerFetch(for id: UUID) {
        guard let idx = articles.firstIndex(where: { $0.id == id }) else { return }
        guard articles[idx].isFetchable else {
            articles[idx].fetchState = .linkOnly
            return
        }
        let urlString = articles[idx].url
        articles[idx].fetchState = .fetching

        Task {
            let result = await fetcher.fetch(urlString: urlString)
            guard let i = self.articles.firstIndex(where: { $0.id == id }) else { return }
            switch result {
            case .success(let parsed):
                if !parsed.title.isEmpty { self.articles[i].title = parsed.title }
                if !parsed.publisher.isEmpty { self.articles[i].publisher = parsed.publisher }
                self.articles[i].author = parsed.author
                self.articles[i].publishTime = parsed.publishTime
                self.articles[i].summary = parsed.summary
                self.articles[i].markdownContent = parsed.markdownContent
                self.articles[i].plainTextContent = parsed.plainTextContent
                self.articles[i].fetchState = .completed
            case .unavailable(let reason, let title, let publisher):
                if !title.isEmpty { self.articles[i].title = title }
                if !publisher.isEmpty { self.articles[i].publisher = publisher }
                self.articles[i].fetchState = .unavailable(reason)
            case .rateLimited where urlString.contains("image_detail"):
                // 图片帖 long links carry no chksm and are refused to anonymous readers;
                // retrying will not help, the post opens fine in a browser or WeChat
                self.articles[i].fetchState = .unavailable("图片帖链接无法匿名读取正文，请点「在浏览器打开」查看")
            case .rateLimited:
                self.articles[i].fetchState = .rateLimited
                self.setStatus("部分文章触发微信网页验证，稍等片刻点「重试失败」即可。", warning: true)
            case .failure(let message):
                self.articles[i].fetchState = .failed(message)
            }
            self.persist()
            if self.fetchingCount == 0 && !self.isStatusWarning {
                self.setStatus("全部处理完成：正文就绪 \(self.completedCount) 篇，共 \(self.articles.count) 条。", warning: false)
            }
        }
    }

    func retryFailed() {
        let targets = articles.filter { $0.isFetchable && $0.fetchState.isErrorOrWarning }
        guard !targets.isEmpty else { return }
        setStatus("正在重新读取 \(targets.count) 篇…", warning: false)
        for t in targets { triggerFetch(for: t.id) }
    }

    func refetch(_ id: UUID) { triggerFetch(for: id) }

    // MARK: - List management & export

    func remove(_ id: UUID) {
        articles.removeAll { $0.id == id }
        if selectedArticleID == id { selectedArticleID = articles.first?.id }
        persist()
    }

    func clearAll() {
        guard !articles.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "清空全部 \(articles.count) 条？"
        alert.informativeText = "已读取的正文也会一起删除。"
        alert.addButton(withTitle: "清空")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        articles.removeAll()
        imports.removeAll()
        batchFilter = nil
        selectedArticleID = nil
        persist()
        setStatus("已清空。", warning: false)
    }

    /// Exports follow what the list currently shows (filter + search)
    private var exportItems: [ArticleItem] { filteredArticles }

    func copyAllMarkdown() {
        let items = exportItems
        guard !items.isEmpty else { return }
        writeClipboard(ArticleExporter.buildCombinedMarkdown(items: items))
        setStatus("已复制 \(items.count) 篇的标题与正文（Markdown）。", warning: false)
    }

    /// Writes the combined Markdown to a file and puts the file itself on the clipboard.
    /// Pasting it into WeChat sends an attachment, which avoids WeChat's limit on long text.
    func copyAllAsFile() {
        let items = exportItems
        guard !items.isEmpty else { return }
        do {
            let url = try ExportFile.write(
                markdown: ArticleExporter.buildCombinedMarkdown(items: items),
                name: ExportFile.suggestedName(for: items),
                outbox: Self.outboxDirectory
            )
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([url as NSURL])
            setStatus("已复制文件「\(url.lastPathComponent)」（\(items.count) 篇），到微信里按 ⌘V 粘贴为附件。", warning: false)
        } catch {
            setStatus("生成文件失败：\(error.localizedDescription)", warning: true)
        }
    }

    /// Show the outbox in Finder (where copied files live)
    func revealOutbox() {
        let dir = Self.outboxDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    static var outboxDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("Gleaner/Outbox", isDirectory: true)
    }

    func copyMarkdown(_ item: ArticleItem) {
        writeClipboard(ArticleExporter.buildSingleArticleMarkdown(item: item))
        setStatus("已复制《\(item.displayTitle)》。", warning: false)
    }

    func copyURL(_ item: ArticleItem) {
        writeClipboard(item.url)
        setStatus("已复制原文链接。", warning: false)
    }

    func exportCombinedMarkdown() {
        let items = exportItems
        guard !items.isEmpty else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "微信转发文章合集-\(today()).md"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try ArticleExporter.buildCombinedMarkdown(items: items).write(to: url, atomically: true, encoding: .utf8)
            setStatus("已导出 \(url.lastPathComponent)", warning: false)
        } catch {
            setStatus("导出失败：\(error.localizedDescription)", warning: true)
        }
    }

    func exportMarkdownFolder() {
        let items = exportItems
        guard !items.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.prompt = "导出到此位置"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let base = panel.url else { return }
        let dir = base.appendingPathComponent("微信转发文章-\(today())", isDirectory: true)
        do {
            try ArticleExporter.writeMarkdownFolder(items: items, to: dir)
            setStatus("已按篇导出 \(items.count) 个文件到「\(dir.lastPathComponent)」", warning: false)
        } catch {
            setStatus("导出失败：\(error.localizedDescription)", warning: true)
        }
    }

    func exportExcel() {
        let items = exportItems
        guard !items.isEmpty else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "微信转发文章-\(today()).xlsx"
        if let t = UTType(filenameExtension: "xlsx") { panel.allowedContentTypes = [t] }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try ArticleExporter.buildXLSXData(items: items).write(to: url, options: .atomic)
            setStatus("已导出 \(url.lastPathComponent)", warning: false)
        } catch {
            setStatus("导出失败：\(error.localizedDescription)", warning: true)
        }
    }

    // MARK: - Helpers

    private func writeClipboard(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    private func persist() { ArticleDraftStore.save(articles) }

    func setStatus(_ text: String, warning: Bool) {
        statusMessage = text
        isStatusWarning = warning
    }

    private func today() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }
}
