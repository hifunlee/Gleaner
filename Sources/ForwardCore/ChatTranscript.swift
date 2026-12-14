import Foundation

/// One link found in a WeChat chat-history export.
public struct SharedLink: Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// mp.weixin.qq.com article — full text is fetched
        case wechatArticle
        /// Article on another site (今日头条, 新闻网站…) — link only
        case externalArticle
        /// 视频号 — link only
        case channel
        /// A bare URL typed inside an ordinary text message
        case textLink

        public var label: String {
            switch self {
            case .wechatArticle: return "公众号"
            case .externalArticle: return "外部文章"
            case .channel: return "视频号"
            case .textLink: return "文本链接"
            }
        }
    }

    public var kind: Kind
    public var title: String
    public var url: String
    public var sender: String
    /// Time exactly as WeChat printed it ("2025-04-01 10:17" / "2026年9月8日 09:00")
    public var sentAt: String
    /// Labels of the nested 聊天记录 this link sits in, outermost first
    public var context: [String]

    public init(kind: Kind, title: String, url: String, sender: String, sentAt: String, context: [String] = []) {
        self.kind = kind
        self.title = title
        self.url = url
        self.sender = sender
        self.sentAt = sentAt
        self.context = context
    }
}

/// Parser for the `聊天记录.txt` / `Chat History.txt` WeChat (macOS 4.1.13+) writes when
/// chats are merge-forwarded to another app.
///
/// Observed format (WeChat 4.2.0, English UI, 2026-12-01):
///
///     ·示例分享人
///     2025-04-01 10:17
///     [Link] 手绘地图入门 https://mp.weixin.qq.com/s?__biz=…
///
///     ·示例分享人
///     2025-04-01 22:15
///     [Channel] 海边的清晨 https://weixin.qq.com/sph/DemoVideo01
///
/// A nested merged forward prints `[聊天记录]` / `[Chat History]` followed by its own
/// messages indented with spaces. The Chinese UI uses `[链接]` / `[视频号]`.
public enum ChatTranscript {
    public struct Summary: Equatable, Sendable {
        public var messageCount: Int
        public var senders: [String]
        public var firstTime: String
        public var lastTime: String

        public var label: String {
            let who: String
            switch senders.count {
            case 0: who = "聊天记录"
            case 1: who = senders[0]
            default: who = "\(senders.prefix(3).joined(separator: "、"))\(senders.count > 3 ? " 等 \(senders.count) 人" : "")"
            }
            guard !firstTime.isEmpty else { return who }
            let first = firstTime.split(separator: " ").first.map(String.init) ?? firstTime
            let last = lastTime.split(separator: " ").first.map(String.init) ?? lastTime
            return first == last ? "\(who) · \(first)" : "\(who) · \(first) ~ \(last)"
        }
    }

    static let linkTags: Set<String> = ["link", "链接", "文章", "article", "music", "音乐"]
    static let channelTags: Set<String> = ["channel", "channels", "视频号", "channel·collection", "channels·collection"]
    static let chatHistoryTags: Set<String> = ["chat history", "聊天记录"]

    private static let timeRegex = try! NSRegularExpression(
        pattern: #"^\d{4}[-/年]\d{1,2}[-/月]\d{1,2}日?\s+\d{1,2}:\d{2}(:\d{2})?$"#
    )
    private static let tagRegex = try! NSRegularExpression(pattern: #"^\[([^\]\n]{1,40})\]\s*(.*)$"#)
    private static let trailingURLRegex = try! NSRegularExpression(pattern: #"(https?://\S+)\s*$"#, options: [.caseInsensitive])
    private static let anyURLRegex = try! NSRegularExpression(pattern: #"https?://[^\s<>"'，。；、！）》【】]+"#, options: [.caseInsensitive])

    public static func isTimeLine(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        return timeRegex.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil
    }

    /// Does this text look like a WeChat chat-history export at all?
    public static func looksLikeTranscript(_ text: String) -> Bool {
        summarize(text).messageCount > 0
    }

    public static func summarize(_ text: String) -> Summary {
        var count = 0
        var senders: [String] = []
        var first = "", last = ""
        forEachHeader(in: lines(of: text)) { _, sender, time in
            count += 1
            if !sender.isEmpty, !senders.contains(sender) { senders.append(sender) }
            if first.isEmpty { first = time }
            last = time
        }
        return Summary(messageCount: count, senders: senders, firstTime: first, lastTime: last)
    }

    public static func extractLinks(from text: String) -> [SharedLink] {
        let rows = lines(of: text)
        var links: [SharedLink] = []
        // Innermost message header and 聊天记录 label for each indentation depth
        var headers: [(indent: Int, sender: String, time: String)] = []
        var contexts: [(indent: Int, label: String)] = []

        var i = 0
        while i < rows.count {
            let raw = rows[i]
            let indent = raw.prefix(while: { $0 == " " || $0 == "\t" }).count
            let line = raw.trimmingCharacters(in: .whitespaces)
            defer { i += 1 }
            guard !line.isEmpty else { continue }

            if line.hasPrefix("·"), i + 1 < rows.count, isTimeLine(rows[i + 1]) {
                headers.removeAll { $0.indent >= indent }
                contexts.removeAll { $0.indent >= indent }
                headers.append((indent, String(line.dropFirst()).trimmingCharacters(in: .whitespaces),
                                rows[i + 1].trimmingCharacters(in: .whitespaces)))
                i += 1
                continue
            }

            let owner = headers.last(where: { $0.indent <= indent })
            let sender = owner?.sender ?? ""
            let time = owner?.time ?? ""
            let context = contexts.filter { $0.indent < indent }.map(\.label)

            if let m = tagRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let tagRange = Range(m.range(at: 1), in: line),
               let restRange = Range(m.range(at: 2), in: line) {
                let tag = line[tagRange].trimmingCharacters(in: .whitespaces).lowercased()
                let rest = String(line[restRange])

                if chatHistoryTags.contains(tag) || tag.hasPrefix("chat history") {
                    let label = rest.isEmpty ? (sender.isEmpty ? "聊天记录" : "\(sender) 转发的聊天记录") : rest
                    contexts.removeAll { $0.indent >= indent }
                    contexts.append((indent, label))
                    continue
                }

                let isLink = linkTags.contains(tag)
                let isChannel = channelTags.contains(tag)
                if isLink || isChannel,
                   let um = trailingURLRegex.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)),
                   let urlRange = Range(um.range(at: 1), in: rest) {
                    let url = String(rest[urlRange])
                    let title = rest[..<urlRange.lowerBound].trimmingCharacters(in: .whitespaces)
                    let kind: SharedLink.Kind
                    if isChannel {
                        kind = .channel
                    } else if WeChatURLValidator.validate(url) != nil {
                        kind = .wechatArticle
                    } else {
                        kind = .externalArticle
                    }
                    links.append(SharedLink(kind: kind, title: title, url: url, sender: sender, sentAt: time, context: context))
                    continue
                }
                // [Image] / [File] / [Unsupported message] … carry no link
                if !line.contains("http") { continue }
            }

            // Ordinary text: keep every URL typed into it
            let ns = line as NSString
            for m in anyURLRegex.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                let url = ns.substring(with: m.range)
                let remainder = ns.replacingCharacters(in: m.range, with: " ")
                    .split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
                let kind: SharedLink.Kind = WeChatURLValidator.validate(url) != nil ? .wechatArticle : .textLink
                links.append(SharedLink(kind: kind, title: String(remainder.prefix(60)), url: url,
                                        sender: sender, sentAt: time, context: context))
            }
        }
        return links
    }

    // MARK: - Helpers

    private static func lines(of text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
    }

    private static func forEachHeader(in rows: [String], _ body: (Int, String, String) -> Void) {
        var i = 0
        while i < rows.count {
            let line = rows[i].trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("·"), i + 1 < rows.count, isTimeLine(rows[i + 1]) {
                let indent = rows[i].prefix(while: { $0 == " " || $0 == "\t" }).count
                body(indent, String(line.dropFirst()).trimmingCharacters(in: .whitespaces),
                     rows[i + 1].trimmingCharacters(in: .whitespaces))
                i += 2
            } else {
                i += 1
            }
        }
    }
}
