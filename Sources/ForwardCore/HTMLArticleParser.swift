import Foundation

public struct ParsedWeChatArticle: Sendable {
    public enum Outcome: Sendable {
        case ok
        case unavailable(String)
        case rateLimited
        case emptyContent
    }

    public var outcome: Outcome
    public var title: String
    public var publisher: String
    public var author: String
    public var publishTime: String
    public var summary: String
    public var markdownContent: String
    public var plainTextContent: String
}

public enum HTMLArticleParser {
    public static func parse(html: String) -> ParsedWeChatArticle {
        // 1. Detect anti-bot / verification gate (never attempt to solve or bypass!)
        if isVerificationGate(html) {
            return ParsedWeChatArticle(
                outcome: .rateLimited,
                title: "",
                publisher: "",
                author: "",
                publishTime: "",
                summary: "",
                markdownContent: "",
                plainTextContent: ""
            )
        }

        // 2. Detect deleted / unavailable articles
        if let reason = detectUnavailableReason(html) {
            let fallbackTitle = extractTitle(from: html)
            return ParsedWeChatArticle(
                outcome: .unavailable(reason),
                title: fallbackTitle,
                publisher: extractPublisher(from: html),
                author: "",
                publishTime: "",
                summary: "",
                markdownContent: "",
                plainTextContent: ""
            )
        }

        // 3. Extract metadata
        let title = extractTitle(from: html)
        let publisher = extractPublisher(from: html)
        let author = extractAuthor(from: html)
        let publishTime = extractPublishTime(from: html)
        let summary = extractMetaContent(in: html, attrName: "property", attrValue: "og:description")

        // 4. Extract main content subtree (#js_content or newspic #js_image_desc)
        var contentHTML = extractBalancedElementInnerHTML(in: html, elementID: "js_content")
        if contentHTML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            contentHTML = extractBalancedElementInnerHTML(in: html, elementID: "js_image_desc")
        }
        if contentHTML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            contentHTML = extractBalancedElementInnerHTML(in: html, elementID: "js_panel_like_title")
        }

        var (markdown, plain) = convertHTMLToMarkdownAndPlainText(contentHTML)
        if plain.isEmpty, !summary.isEmpty, html.contains("item_show_type") {
            let cleanSummary = cleanInlineText(decodeEntities(unescapeJSLiteral(summary)))
            if cleanSummary.count >= 10 {
                markdown = cleanSummary
                plain = cleanSummary
            }
        }

        if plain.isEmpty {
            return ParsedWeChatArticle(
                outcome: .emptyContent,
                title: title,
                publisher: publisher,
                author: author,
                publishTime: publishTime,
                summary: summary,
                markdownContent: "",
                plainTextContent: ""
            )
        }

        return ParsedWeChatArticle(
            outcome: .ok,
            title: title,
            publisher: publisher,
            author: author,
            publishTime: publishTime,
            summary: summary,
            markdownContent: markdown,
            plainTextContent: plain
        )
    }

    // MARK: - Gate & Unavailable Checks

    private static func isVerificationGate(_ html: String) -> Bool {
        if html.contains("id=\"js_content\"") || html.contains("id='js_content'") {
            return false
        }
        let markers = ["环境异常", "完成验证后即可继续访问", "去验证", "secitptpage/verify"]
        var hits = 0
        for marker in markers where html.contains(marker) {
            hits += 1
        }
        return hits >= 2 || html.contains("<title>验证</title>")
    }

    private static func detectUnavailableReason(_ html: String) -> String? {
        if html.contains("id=\"js_content\"") || html.contains("id='js_content'") {
            return nil
        }
        let reasons = [
            "该内容已被发布者删除",
            "此内容因违规无法查看",
            "此账号已被屏蔽",
            "该公众号已迁移",
            "内容已被作者删除",
            "此内容暂时无法查看",
            "链接已过期"
        ]
        for reason in reasons where html.contains(reason) {
            return reason
        }
        return nil
    }

    // MARK: - Metadata Extraction

    private static func extractTitle(from html: String) -> String {
        let candidates: [String?] = [
            firstCapture(#"<h1[^>]*id=["']activity-name["'][^>]*>([\s\S]*?)</h1>"#, in: html).map(stripTags),
            firstCapture(#"<h1[^>]*class=["'][^"']*rich_media_title[^"']*["'][^>]*>([\s\S]*?)</h1>"#, in: html).map(stripTags),
            nonEmpty(extractMetaContent(in: html, attrName: "property", attrValue: "og:title")),
            firstCapture(#"var\s+msg_title\s*=\s*['"]([^'"]+)['"]"#, in: html).map(unescapeJSLiteral)
        ]
        for raw in candidates.compactMap({ $0 }) {
            let cleaned = cleanInlineText(decodeEntities(raw))
            if !cleaned.isEmpty, cleaned != "微信公众平台" {
                return cleaned
            }
        }
        return ""
    }

    private static func extractPublisher(from html: String) -> String {
        let candidates: [String?] = [
            firstCapture(#"<a[^>]*id=["']js_name["'][^>]*>([\s\S]*?)</a>"#, in: html).map(stripTags),
            firstCapture(#"<strong[^>]*class=["'][^"']*profile_nickname[^"']*["'][^>]*>([\s\S]*?)</strong>"#, in: html).map(stripTags),
            firstCapture(#"<span[^>]*class=["'][^"']*wx_follow_nickname[^"']*["'][^>]*>([\s\S]*?)</span>"#, in: html).map(stripTags),
            firstCapture(#"var\s+nickname\s*=\s*(?:htmlDecode\()?['"]([^'"]+)['"]"#, in: html).map(unescapeJSLiteral)
        ]
        for raw in candidates.compactMap({ $0 }) {
            let cleaned = cleanInlineText(decodeEntities(raw))
            if !cleaned.isEmpty {
                return cleaned
            }
        }
        return ""
    }

    private static func extractAuthor(from html: String) -> String {
        let candidates: [String?] = [
            nonEmpty(extractMetaContent(in: html, attrName: "name", attrValue: "author")),
            firstCapture(#"<span[^>]*class=["'][^"']*rich_media_meta_text[^"']*["'][^>]*>([\s\S]*?)</span>"#, in: html).map(stripTags),
            firstCapture(#"var\s+author\s*=\s*['"]([^'"]+)['"]"#, in: html).map(unescapeJSLiteral)
        ]
        for raw in candidates.compactMap({ $0 }) {
            let cleaned = cleanInlineText(decodeEntities(raw))
            if !cleaned.isEmpty {
                return cleaned
            }
        }
        return ""
    }

    private static func extractPublishTime(from html: String) -> String {
        if let explicit = firstCapture(#"var\s+createTime\s*=\s*['"]([0-9]{4}-[0-9]{2}-[0-9]{2}[^'"]*)['"]"#, in: html) {
            let cleaned = cleanInlineText(explicit)
            if !cleaned.isEmpty { return cleaned }
        }
        let timestampPatterns = [
            #"var\s+ori_create_time\s*=\s*['"]?([0-9]{10})['"]?"#,
            #"var\s+ct\s*=\s*['"]([0-9]{10})['"]"#,
            #"create_time\s*:\s*JsDecode\(['"]([0-9]{10})['"]\)"#,
            #"d\.ct\s*=\s*['"]([0-9]{10})['"]"#
        ]
        for pattern in timestampPatterns {
            if let tsStr = firstCapture(pattern, in: html),
               let ts = TimeInterval(tsStr), ts > 1_000_000_000 {
                let date = Date(timeIntervalSince1970: ts)
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "zh_CN")
                formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
                formatter.dateFormat = "yyyy-MM-dd HH:mm"
                return formatter.string(from: date)
            }
        }
        return ""
    }

    private static func extractMetaContent(in html: String, attrName: String, attrValue: String) -> String {
        let p1 = #"<meta[^>]+?"# + attrName + #"\s*=\s*["']"# + NSRegularExpression.escapedPattern(for: attrValue) + #"["'][^>]+?content\s*=\s*["']([^"']*)["']"#
        if let m1 = firstCapture(p1, in: html) {
            return cleanInlineText(decodeEntities(m1))
        }
        let p2 = #"<meta[^>]+?content\s*=\s*["']([^"']*)["'][^>]+?"# + attrName + #"\s*=\s*["']"# + NSRegularExpression.escapedPattern(for: attrValue) + #"["']"#
        if let m2 = firstCapture(p2, in: html) {
            return cleanInlineText(decodeEntities(m2))
        }
        return ""
    }

    // MARK: - Balanced Element Extraction

    public static func extractBalancedElementInnerHTML(in html: String, elementID: String) -> String {
        let pattern = #"<([a-zA-Z0-9]+)\b[^>]*\bid\s*=\s*["']"# + NSRegularExpression.escapedPattern(for: elementID) + #"["'][^>]*>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return ""
        }
        let nsHTML = html as NSString
        guard let startMatch = regex.firstMatch(in: html, range: NSRange(location: 0, length: nsHTML.length)) else {
            return ""
        }
        let tagName = nsHTML.substring(with: startMatch.range(at: 1)).lowercased()
        let contentStart = startMatch.range.location + startMatch.range.length

        let tagPattern = #"<(/?)"# + NSRegularExpression.escapedPattern(for: tagName) + #"\b[^>]*>"#
        guard let tagRegex = try? NSRegularExpression(pattern: tagPattern, options: [.caseInsensitive]) else {
            return ""
        }

        var depth = 1
        var searchLocation = contentStart
        while searchLocation < nsHTML.length {
            let searchRange = NSRange(location: searchLocation, length: nsHTML.length - searchLocation)
            guard let nextTag = tagRegex.firstMatch(in: html, range: searchRange) else {
                break
            }
            let slash = nsHTML.substring(with: nextTag.range(at: 1))
            let fullTag = nsHTML.substring(with: nextTag.range)
            let isSelfClosing = fullTag.hasSuffix("/>")

            if slash == "/" {
                depth -= 1
                if depth == 0 {
                    let innerLength = nextTag.range.location - contentStart
                    return innerLength > 0 ? nsHTML.substring(with: NSRange(location: contentStart, length: innerLength)) : ""
                }
            } else if !isSelfClosing {
                depth += 1
            }
            searchLocation = nextTag.range.location + nextTag.range.length
        }

        return nsHTML.substring(from: contentStart)
    }

    // MARK: - HTML to Clean Markdown & Plain Text

    public static func convertHTMLToMarkdownAndPlainText(_ rawHTML: String) -> (markdown: String, plainText: String) {
        guard !rawHTML.isEmpty else { return ("", "") }
        var work = rawHTML

        // Strip scripts, styles, SVGs, comments, and invisible templates
        let removableBlocks = [
            #"<!--[\s\S]*?-->"#,
            #"<script\b[^>]*>[\s\S]*?</script>"#,
            #"<style\b[^>]*>[\s\S]*?</style>"#,
            #"<svg\b[^>]*>[\s\S]*?</svg>"#,
            #"<noscript\b[^>]*>[\s\S]*?</noscript>"#,
            #"<iframe\b[^>]*>[\s\S]*?</iframe>"#
        ]
        for pattern in removableBlocks {
            work = replaceRegex(pattern, in: work, with: "")
        }

        // Convert headings h1..h6
        for level in 1...6 {
            let hashes = String(repeating: "#", count: min(level + 1, 6))
            let pattern = #"<h\#(level)\b[^>]*>([\s\S]*?)</h\#(level)>"#
            work = replaceRegexCallback(pattern, in: work) { inner in
                let text = cleanInlineText(decodeEntities(stripTags(inner)))
                return text.isEmpty ? "" : "\n\n\(hashes) \(text)\n\n"
            }
        }

        // Convert code blocks <pre>...</pre>
        work = replaceRegexCallback(#"<pre\b[^>]*>([\s\S]*?)</pre>"#, in: work) { inner in
            let withNewlines = replaceRegex(#"<br\s*/?>"#, in: inner, with: "\n")
            let code = decodeEntities(stripTags(withNewlines)).trimmingCharacters(in: .newlines)
            return code.isEmpty ? "" : "\n\n```\n\(code)\n```\n\n"
        }

        // Convert blockquotes
        work = replaceRegexCallback(#"<blockquote\b[^>]*>([\s\S]*?)</blockquote>"#, in: work) { inner in
            let withNewlines = replaceRegex(#"<(?:br\s*/?|/p|/section|/div)>"#, in: inner, with: "\n")
            let lines = decodeEntities(stripTags(withNewlines))
                .components(separatedBy: .newlines)
                .map { cleanInlineText($0) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { return "" }
            return "\n\n" + lines.map { "> \($0)" }.joined(separator: "\n") + "\n\n"
        }

        // Convert list items
        work = replaceRegexCallback(#"<li\b[^>]*>([\s\S]*?)</li>"#, in: work) { inner in
            let text = cleanInlineText(decodeEntities(stripTags(inner)))
            return text.isEmpty ? "" : "\n- \(text)"
        }

        // Convert inline bold (single-line, short enough to be genuine emphasis)
        work = replaceRegexCallback(#"<(?:strong|b)\b[^>]*>([\s\S]*?)</(?:strong|b)>"#, in: work) { inner in
            let text = cleanInlineText(decodeEntities(stripTags(inner)))
            guard !text.isEmpty, text.count <= 120 else { return text }
            return "**\(text)**"
        }

        // Convert table cells & rows sensibly
        work = replaceRegex(#"</t[dh]>\s*<t[dh]\b[^>]*>"#, in: work, with: " | ")
        work = replaceRegex(#"<br\s*/?>"#, in: work, with: "\n")
        work = replaceRegex(#"</(?:p|div|section|article|tr|ul|ol|table|figure|figcaption)>"#, in: work, with: "\n\n")
        work = replaceRegex(#"<(?:p|div|section|article|tr)\b[^>]*>"#, in: work, with: "\n")

        // Strip all remaining HTML tags
        work = stripTags(work)
        work = decodeEntities(work)

        // Normalize lines and paragraphs
        let rawLines = work.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        var normalizedLines: [String] = []
        var inCodeFence = false
        for line in rawLines {
            if line.trimmingCharacters(in: .whitespaces) == "```" {
                inCodeFence.toggle()
                normalizedLines.append("```")
                continue
            }
            if inCodeFence {
                normalizedLines.append(line)
            } else {
                let cleaned = line
                    .replacingOccurrences(of: "\u{00A0}", with: " ")
                    .replacingOccurrences(of: "\u{200B}", with: "")
                    .replacingOccurrences(of: "\u{FEFF}", with: "")
                    .trimmingCharacters(in: .whitespaces)
                // Clean broken adjacent bold markers like ****
                let tidy = cleaned.replacingOccurrences(of: "****", with: "")
                normalizedLines.append(tidy)
            }
        }

        var collapsed: [String] = []
        var blankRun = 0
        for line in normalizedLines {
            if line.isEmpty {
                blankRun += 1
                if blankRun <= 1 {
                    collapsed.append("")
                }
            } else {
                blankRun = 0
                collapsed.append(line)
            }
        }

        let markdown = collapsed.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let plain = markdown
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return (markdown, plain)
    }

    // MARK: - String Helpers

    private static func nonEmpty(_ value: String) -> String? {
        value.isEmpty ? nil : value
    }

    private static func stripTags(_ html: String) -> String {
        replaceRegex(#"<[^>]+>"#, in: html, with: "")
    }

    private static func cleanInlineText(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{200B}", with: "")
            .replacingOccurrences(of: #"[\r\n\t]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #" {2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func unescapeJSLiteral(_ value: String) -> String {
        var result = value
            .replacingOccurrences(of: "\\x26", with: "&")
            .replacingOccurrences(of: "\\x3c", with: "<")
            .replacingOccurrences(of: "\\x3e", with: ">")
            .replacingOccurrences(of: "\\x22", with: "\"")
            .replacingOccurrences(of: "\\x27", with: "'")
            .replacingOccurrences(of: "\\x0a", with: "\n")
            .replacingOccurrences(of: "\\\"", with: "\"")
            .replacingOccurrences(of: "\\'", with: "'")
            .replacingOccurrences(of: "\\/", with: "/")
        if let regex = try? NSRegularExpression(pattern: #"\\u([0-9a-fA-F]{4})"#) {
            let ns = result as NSString
            let matches = regex.matches(in: result, range: NSRange(location: 0, length: ns.length)).reversed()
            for match in matches {
                let hex = ns.substring(with: match.range(at: 1))
                if let scalarVal = UInt32(hex, radix: 16), let scalar = UnicodeScalar(scalarVal) {
                    result = (result as NSString).replacingCharacters(in: match.range, with: String(scalar))
                }
            }
        }
        return result
    }

    public static func decodeEntities(_ text: String) -> String {
        var out = text
        let namedEntities: [(String, String)] = [
            ("&nbsp;", " "),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&apos;", "'"),
            ("&#39;", "'"),
            ("&ldquo;", "“"),
            ("&rdquo;", "”"),
            ("&lsquo;", "‘"),
            ("&rsquo;", "’"),
            ("&mdash;", "—"),
            ("&ndash;", "–"),
            ("&hellip;", "…"),
            ("&middot;", "·"),
            ("&bull;", "•"),
            ("&copy;", "©"),
            ("&amp;", "&")
        ]
        for (entity, replacement) in namedEntities where out.contains(entity) {
            out = out.replacingOccurrences(of: entity, with: replacement)
        }
        if let decRegex = try? NSRegularExpression(pattern: #"&#([0-9]{1,7});"#) {
            let ns = out as NSString
            for match in decRegex.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
                let digits = (out as NSString).substring(with: match.range(at: 1))
                if let code = UInt32(digits), let scalar = UnicodeScalar(code) {
                    out = (out as NSString).replacingCharacters(in: match.range, with: String(scalar))
                }
            }
        }
        if let hexRegex = try? NSRegularExpression(pattern: #"&#x([0-9a-fA-F]{1,6});"#) {
            let ns = out as NSString
            for match in hexRegex.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
                let hex = (out as NSString).substring(with: match.range(at: 1))
                if let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) {
                    out = (out as NSString).replacingCharacters(in: match.range, with: String(scalar))
                }
            }
        }
        return out
    }

    private static func firstCapture(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else {
            return nil
        }
        return ns.substring(with: match.range(at: 1))
    }

    private static func replaceRegex(_ pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return text
        }
        let ns = text as NSString
        return regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: template)
    }

    private static func replaceRegexCallback(_ pattern: String, in text: String, transform: (String) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return text
        }
        var current = text
        let matches = regex.matches(in: current, range: NSRange(location: 0, length: (current as NSString).length)).reversed()
        for match in matches {
            let inner = match.numberOfRanges > 1 ? (current as NSString).substring(with: match.range(at: 1)) : ""
            let replacement = transform(inner)
            current = (current as NSString).replacingCharacters(in: match.range, with: replacement)
        }
        return current
    }
}
