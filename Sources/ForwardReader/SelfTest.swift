import ForwardCore
import Foundation

enum SelfTest {
    static func runAndExit() -> Never {
        func expect(_ ok: @autoclosure () -> Bool, _ message: String) {
            if !ok() {
                fputs("SELF-TEST FAILED: \(message)\n", stderr)
                exit(1)
            }
        }

        // 1. English-UI export as written by WeChat 4.2 (format observed 2026-12-01)
        let english = """
        ·示例分享人
        2025-04-01 10:17
        [Link] 周末读书会的选书清单 https://mp.weixin.qq.com/s?__biz=DemoAccount&mid=100001&idx=1&sn=demo#rd

        ·示例分享人
        2025-04-01 22:13
        [Link] 读书会活动日历 https://example.org/calendar

        ·示例分享人
        2025-04-01 22:15
        [Channel] 海边的清晨 https://weixin.qq.com/sph/DemoVideo01

        ·示例分享人
        2025-04-01 22:49
        [Unsupported message]

        ·示例分享人
        2025-4-2 08:24
        [Link] 城市漫步指南 https://example.org/walks/

        """
        let links = ChatTranscript.extractLinks(from: english)
        expect(links.count == 4, "English export should yield 4 links, got \(links.count)")
        expect(links[0].kind == .wechatArticle, "mp.weixin link should be a 公众号 article")
        expect(links[0].title == "周末读书会的选书清单", "Title should be exact: \(links[0].title)")
        expect(links[0].sender == "示例分享人" && links[0].sentAt == "2025-04-01 10:17", "Sender/time should come from the header")
        expect(links[1].kind == .externalArticle, "Non-WeChat article should be external")
        expect(links[2].kind == .channel, "[Channel] should be 视频号")
        expect(links[3].sentAt == "2025-4-2 08:24", "Unpadded dates should be accepted")
        let summary = ChatTranscript.summarize(english)
        expect(summary.messageCount == 5 && summary.senders == ["示例分享人"], "Summary should count 5 messages from 示例分享人")
        expect(summary.label == "示例分享人 · 2025-04-01 ~ 2025-4-2", "Summary label: \(summary.label)")

        // 2. Chinese UI + nested 聊天记录 (indented) + URL inside plain text
        let chinese = """
        ·甲
        2026年9月8日 09:00
        看看这个 https://mp.weixin.qq.com/s/TokenOne001 很有意思

        ·乙
        2026年9月8日 09:05
        [聊天记录] 群聊的聊天记录

            ·丙
            2026年9月7日 08:00
            [链接] 嵌套文章 https://mp.weixin.qq.com/s/NestedToken01

            ·丁
            2026年9月7日 08:10
            [视频号] 某个视频 https://weixin.qq.com/sph/abc

        ·甲
        2026年9月8日 09:10
        [图片] 图片_1.jpg

        """
        let zh = ChatTranscript.extractLinks(from: chinese)
        expect(zh.count == 3, "Chinese export should yield 3 links, got \(zh.count)")
        expect(zh[0].kind == .wechatArticle && zh[0].title == "看看这个 很有意思", "URL in text should be kept: \(zh[0].title)")
        expect(zh[1].title == "嵌套文章" && zh[1].sender == "丙" && zh[1].context == ["群聊的聊天记录"],
               "Nested link should carry inner sender and context: \(zh[1])")
        expect(zh[2].kind == .channel && zh[2].sender == "丁", "Nested 视频号 should keep its sender")

        // 3. ZIP container (stored entries; the deflate path is covered by `--parse` on a ditto zip)
        let zip = ArticleExporter.buildZipStore(entries: [("images/readme.txt", "not a transcript"), ("聊天记录.txt", chinese)])
        let loaded = try? TranscriptLoader.load(data: zip, sourceName: "export.zip")
        expect(loaded?.links.count == 3, "ZIP should be read through to 聊天记录.txt")
        expect((try? TranscriptLoader.load(text: "随便一段话", sourceName: "x")) == nil, "Text without messages or links is rejected")

        // 4. Link classification and dedup
        let tt1 = WeChatURLValidator.validateExternal("https://example.org/books/?ref=a")
        let tt2 = WeChatURLValidator.validateExternal("https://example.org/books/?ref=b")
        expect(tt1 != nil && tt1?.dedupKey == tt2?.dedupKey, "External links dedupe on host + path")
        expect(WeChatURLValidator.validate("https://mp.weixin.qq.com/s/TokenOne001")?.dedupKey == "short/TokenOne001", "Short WeChat link key")

        // 5. Exporters
        let item = ArticleItem(dedupKey: "short/TokenOne001", url: "https://mp.weixin.qq.com/s/TokenOne001",
                               title: "=SUM(1,2) 防公式", plainTextContent: "正文", fetchState: .completed,
                               kind: .wechatArticle, sender: "示例分享人", sharedAt: "2025-04-01 10:17")
        let md = ArticleExporter.buildCombinedMarkdown(items: [item])
        expect(md.contains("示例分享人 · 2025-04-01 10:17"), "Markdown should include who shared it and when")
        let xlsx = ArticleExporter.buildXLSXData(items: [item])
        expect(xlsx.prefix(4) == Data([0x50, 0x4B, 0x03, 0x04]), "XLSX must be a ZIP")
        expect(String(decoding: xlsx, as: UTF8.self).contains("分享人"), "XLSX should have the 分享人 column")

        let page = HTMLArticleParser.parse(html: #"<div id="js_content"><p>一张地图</p><div>一次散步</div></div>"#)
        expect(page.plainTextContent.contains("一张地图") && page.plainTextContent.contains("一次散步"), "HTML article with nested content")
        let gated = HTMLArticleParser.parse(html: "<title>验证</title>")
        if case .rateLimited = gated.outcome {} else { expect(false, "Verification page must not appear as article text") }
        let deleted = HTMLArticleParser.parse(html: "<p>该内容已被发布者删除</p>")
        if case .unavailable = deleted.outcome {} else { expect(false, "Deleted page must be marked unavailable") }

        // Copy as file: naming and the outbox
        func shared(_ who: String, _ at: String) -> ArticleItem {
            ArticleItem(dedupKey: UUID().uuidString, url: "https://example.com/a", sender: who, sharedAt: at)
        }
        let span = [shared("示例分享人", "2025-11-28 10:17"), shared("示例分享人", "2025-12-1 08:24"), shared("", "")]
        expect(ExportFile.suggestedName(for: span) == "示例分享人分享_11-28至12-01_3篇.md",
               "File name should carry sharer, date span and count: \(ExportFile.suggestedName(for: span))")
        let crossYear = [shared("甲", "2025-12-31 09:00"), shared("乙", "2026年1月2日 10:00")]
        expect(ExportFile.suggestedName(for: crossYear) == "甲等2人分享_2025-12-31至2026-01-02_2篇.md",
               "Cross-year span: \(ExportFile.suggestedName(for: crossYear))")
        expect(!ExportFile.suggestedName(for: [shared("a/b:c", "")]).contains("/"), "File name must not contain path separators")

        let outbox = FileManager.default.temporaryDirectory.appendingPathComponent("gleaner-selftest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: outbox) }
        for n in 0..<(ExportFile.outboxLimit + 3) {
            _ = try? ExportFile.write(markdown: "# \(n)", name: "f\(n).md", outbox: outbox)
        }
        let kept = (try? FileManager.default.contentsOfDirectory(atPath: outbox.path)) ?? []
        expect(kept.count == ExportFile.outboxLimit, "Outbox should keep the newest \(ExportFile.outboxLimit) files, has \(kept.count)")
        let again = try? ExportFile.write(markdown: "# 新内容", name: "f0.md", outbox: outbox)
        expect(again.flatMap { try? String(contentsOf: $0, encoding: .utf8) } == "# 新内容", "Same name should be replaced")

        // Batch membership: a link shared again joins the new batch too; old drafts still decode
        var member = ArticleItem(dedupKey: "k", url: "https://example.com/a", importLabel: "第一批")
        expect(member.batchLabels == ["第一批"], "Draft without batches falls back to importLabel")
        member.addBatch("第二批"); member.addBatch("第二批")
        expect(member.batchLabels == ["第一批", "第二批"], "Re-shared link should list both batches once")
        let oldJSON = try? JSONEncoder().encode([ArticleItem(dedupKey: "k", url: "https://example.com/a")])
        var legacy = oldJSON.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        legacy = legacy.replacingOccurrences(of: #","batches":null"#, with: "")
        expect((try? JSONDecoder().decode([ArticleItem].self, from: Data(legacy.utf8)))?.count == 1, "Drafts saved before batches existed must still load")

        print("ALL SELF-TESTS PASSED (transcript EN/ZH + nested, ZIP, link classification, exporters, article HTML, copy as file)")
        exit(0)
    }
}
