import AppKit
import ForwardCore
import SwiftUI
import UniformTypeIdentifiers

private let accent = Color(red: 0.10, green: 0.42, blue: 0.29)

struct MainView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            statusBanner
            Divider()
            HSplitView {
                sidebar
                    .frame(minWidth: 320, idealWidth: 380, maxWidth: 520)
                readerPane
                    .frame(minWidth: 480, maxWidth: .infinity)
            }
        }
        .frame(minWidth: 900, minHeight: 600)
        .overlay(dropOverlay)
        .onDrop(of: [.fileURL], isTargeted: $vm.isDropTargeted) { providers in
            handleDrop(providers)
        }
        .sheet(isPresented: $vm.showPasteSheet) { pasteSheet }
    }

    // MARK: - Toolbar

    private var toolbar: some View {
        HStack(spacing: 10) {
            Button(action: vm.presentOpenPanel) {
                Label("打开导出文件…", systemImage: "folder")
                    .fontWeight(.semibold)
            }
            .buttonStyle(.borderedProminent)
            .tint(accent)
            .help("打开微信导出的 Chat History.txt / 聊天记录.txt 或 .zip（也可以直接拖进窗口）")

            Button(action: { vm.showPasteSheet = true }) {
                Label("粘贴文本", systemImage: "doc.on.clipboard")
            }
            .help("粘贴聊天记录文本或任意含链接的文字")

            Picker("", selection: $vm.kindFilter) {
                ForEach(KindFilter.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 220)

            Picker("批次", selection: $vm.batchFilter) {
                Text("全部批次（\(vm.articles.count)）").tag(String?.none)
                if !vm.batchChoices.isEmpty { Divider() }
                ForEach(vm.batchChoices, id: \.label) { choice in
                    Text("\(choice.label)（\(choice.count)）").tag(String?.some(choice.label))
                }
            }
            .labelsHidden()
            .frame(maxWidth: 280)
            .help("按每次转发过来的批次查看；新转发进来会自动切到该批次，复制和导出都只针对当前看到的内容")

            Spacer()

            Button(action: vm.copyAllAsFile) {
                Label("复制为文件", systemImage: "doc.badge.arrow.up")
            }
            .help("把当前列表生成一个 Markdown 文件放进剪贴板，在微信等聊天窗口按 ⌘V 即可作为附件发送，不受文字长度限制（⇧⌘F）")
            .disabled(vm.filteredArticles.isEmpty)

            Button(action: vm.copyAllMarkdown) {
                Label("复制文本", systemImage: "doc.on.doc")
            }
            .help("把当前列表的 Markdown 文本复制到剪贴板（⇧⌘C）。内容很长时聊天软件可能拒绝粘贴，请改用「复制为文件」")
            .disabled(vm.filteredArticles.isEmpty)

            Menu {
                Button("导出为一个合集文件 (.md)", action: vm.exportCombinedMarkdown)
                Button("按篇导出到文件夹", action: vm.exportMarkdownFolder)
            } label: {
                Label("导出 Markdown", systemImage: "arrow.down.doc")
            }
            .fixedSize()
            .disabled(vm.filteredArticles.isEmpty)

            Button(action: vm.exportExcel) {
                Label("导出 Excel", systemImage: "tablecells")
            }
            .disabled(vm.filteredArticles.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private var statusBanner: some View {
        HStack(spacing: 8) {
            if vm.fetchingCount > 0 {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: vm.isStatusWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(vm.isStatusWarning ? Color.orange : accent)
                    .font(.caption)
            }
            Text(vm.statusMessage)
                .font(.callout)
                .foregroundStyle(vm.isStatusWarning ? Color.orange : Color.primary.opacity(0.85))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
            Text("共 \(vm.articles.count) 条 · 正文就绪 \(vm.completedCount) 篇 · \(formattedCount(vm.totalCharacters))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索标题、公众号、分享人或正文…", text: $vm.searchQuery)
                    .textFieldStyle(.plain)
                if !vm.searchQuery.isEmpty {
                    Button(action: { vm.searchQuery = "" }) {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(9)
            .background(Color(nsColor: .textBackgroundColor))

            Divider()

            if vm.filteredArticles.isEmpty {
                emptyState
            } else {
                List(selection: $vm.selectedArticleID) {
                    ForEach(vm.filteredArticles) { item in
                        row(item)
                            .tag(item.id)
                            .contextMenu {
                                Button("复制本文 (Markdown)") { vm.copyMarkdown(item) }
                                Button("复制原文链接") { vm.copyURL(item) }
                                Button("在浏览器打开") { open(item.url) }
                                if item.isFetchable {
                                    Divider()
                                    Button("重新读取正文") { vm.refetch(item.id) }
                                }
                                Divider()
                                Button("移除", role: .destructive) { vm.remove(item.id) }
                            }
                    }
                }
                .listStyle(.inset)
            }

            Divider()

            HStack {
                if vm.failedCount > 0 {
                    Button("重试失败 (\(vm.failedCount))", action: vm.retryFailed)
                        .controlSize(.small)
                }
                if let last = vm.imports.first {
                    Text("最近导入：\(last.label)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button("清空", action: vm.clearAll)
                    .controlSize(.small)
                    .disabled(vm.articles.isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            Text(vm.articles.isEmpty ? "还没有文章" : "没有匹配的条目")
                .font(.headline)
            if vm.articles.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    step(1, "在微信里打开那条合并转发的聊天记录所在会话")
                    step(2, "右键它 →「多选」，勾选后点底部「合并转发」")
                    step(3, "在转发窗口点「其他应用」，选「拾文」")
                    step(4, "文章列表自动出现，公众号正文在后台读取")
                }
                Text("也可以把导出的 .txt / .zip 拖进窗口。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(n)")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Circle().fill(accent))
            Text(text).font(.callout)
        }
    }

    private func row(_ item: ArticleItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(item.displayTitle)
                .font(.system(size: 13.5, weight: .semibold))
                .lineLimit(2)
            HStack(spacing: 6) {
                Text(item.displayPublisher)
                    .lineLimit(1)
                if !item.sender.isEmpty {
                    Text("· \(item.sender) \(shortTime(item.sharedAt))")
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                pill(for: item)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func pill(for item: ArticleItem) -> some View {
        switch item.fetchState {
        case .completed:
            capsule("\(item.characterCount) 字", fg: accent, bg: Color.green.opacity(0.14))
        case .fetching, .queued:
            capsule("读取中…", fg: .blue, bg: Color.blue.opacity(0.12))
        case .linkOnly:
            capsule(item.kind.label, fg: .secondary, bg: Color.secondary.opacity(0.12))
        case .unavailable, .rateLimited, .failed:
            capsule("需处理", fg: .orange, bg: Color.orange.opacity(0.16))
        }
    }

    private func capsule(_ text: String, fg: Color, bg: Color) -> some View {
        Text(text)
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(bg)
            .foregroundStyle(fg)
            .clipShape(Capsule())
    }

    // MARK: - Reader

    private var readerPane: some View {
        Group {
            if let article = vm.selectedArticle {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(article.displayTitle)
                            .font(.title3.weight(.bold))
                            .textSelection(.enabled)
                        HStack(spacing: 12) {
                            Label(article.displayPublisher, systemImage: article.kind == .wechatArticle ? "building.2" : "link")
                            if !article.sender.isEmpty {
                                Label("\(article.sender) 分享于 \(article.sharedAt)", systemImage: "person")
                            }
                            if !article.publishTime.isEmpty {
                                Label(article.publishTime, systemImage: "clock")
                            }
                            if article.characterCount > 0 {
                                Label("\(article.characterCount) 字", systemImage: "character.book.closed")
                            }
                            Spacer()
                            Button("复制本文") { vm.copyMarkdown(article) }.controlSize(.small)
                            Button("打开原文") { open(article.url) }.controlSize(.small)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .padding(16)
                    .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))

                    Divider()

                    if !article.markdownContent.isEmpty {
                        ScrollView {
                            Text(article.markdownContent)
                                .font(.system(size: 14.5))
                                .lineSpacing(6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(20)
                                .textSelection(.enabled)
                        }
                        .background(Color(nsColor: .textBackgroundColor))
                    } else {
                        VStack(spacing: 12) {
                            Spacer()
                            if article.fetchState == .fetching || article.fetchState == .queued {
                                ProgressView()
                                Text("正在读取公众号正文…").foregroundStyle(.secondary)
                            } else {
                                Image(systemName: article.fetchState == .linkOnly ? "link" : "info.circle")
                                    .font(.title)
                                    .foregroundStyle(article.fetchState == .linkOnly ? Color.secondary : Color.orange)
                                Text(article.fetchState.label).foregroundStyle(.secondary)
                                Text(article.url)
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(2)
                                    .truncationMode(.middle)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: 520)
                                HStack {
                                    Button("在浏览器打开") { open(article.url) }
                                    if article.isFetchable {
                                        Button("重新读取") { vm.refetch(article.id) }
                                    }
                                }
                            }
                            Spacer()
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(nsColor: .textBackgroundColor))
                    }
                }
            } else {
                Text("选择左侧条目阅读正文")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor))
            }
        }
    }

    // MARK: - Drop & paste

    @ViewBuilder
    private var dropOverlay: some View {
        if vm.isDropTargeted {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(accent, style: StrokeStyle(lineWidth: 3, dash: [8]))
                .background(accent.opacity(0.06))
                .overlay(Text("松开即可导入聊天记录").font(.title3.weight(.semibold)).foregroundStyle(accent))
                .padding(8)
                .allowsHitTesting(false)
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in vm.importFiles([url]) }
            }
        }
        return accepted
    }

    private var pasteSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("粘贴聊天记录或含链接的文字").font(.headline)
            Text("支持微信导出的聊天记录全文，也支持随手粘贴的一段文字，会自动找出所有链接并去重。")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextEditor(text: $vm.pasteInputText)
                .font(.system(size: 12.5, design: .monospaced))
                .frame(minHeight: 200)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
            HStack {
                Spacer()
                Button("取消") { vm.showPasteSheet = false }
                Button("导入", action: vm.importPastedText)
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
                    .disabled(vm.pasteInputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 560, height: 340)
    }

    // MARK: - Helpers

    private func open(_ s: String) {
        if let u = URL(string: s) { NSWorkspace.shared.open(u) }
    }

    /// "2025-04-01 10:17" → "11-28 10:17"
    private func shortTime(_ s: String) -> String {
        guard s.count > 5, let dash = s.firstIndex(of: "-") else { return s }
        return String(s[s.index(after: dash)...])
    }

    private func formattedCount(_ n: Int) -> String {
        n >= 10_000 ? String(format: "%.1f 万字", Double(n) / 10_000) : "\(n) 字"
    }
}
