import Foundation

public struct ValidatedWeChatURL: Equatable, Sendable {
    public let originalURL: String
    public let httpsURL: String
    public let dedupKey: String
}

public enum WeChatURLValidator {
    private static let trailingPunctuation = CharacterSet(charactersIn: "，。；、！）》【】),.;!?]>'\"")
    private static let linkRegex: NSRegularExpression = {
        // Matches http(s)://mp.weixin.qq.com/s/... or /s?...
        try! NSRegularExpression(
            pattern: #"https?://mp\.weixin\.qq\.com/s(?:[/?#][^\s<>"'`\[\]，。；、！）》【】]*)"#,
            options: [.caseInsensitive]
        )
    }()

    public static func validate(_ rawValue: String) -> ValidatedWeChatURL? {
        var cleaned = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.range(of: "&amp;", options: .caseInsensitive) != nil {
            cleaned = cleaned.replacingOccurrences(of: "&amp;", with: "&", options: .caseInsensitive)
        }
        cleaned = cleaned.trimmingCharacters(in: trailingPunctuation)

        guard !cleaned.isEmpty,
              cleaned.range(of: #"^https?://mp\.weixin\.qq\.com/s(?:/|\?)"#, options: [.regularExpression, .caseInsensitive]) != nil,
              cleaned.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              !cleaned.contains("\\"),
              cleaned.range(of: #"(?:/|%2f)(?:\.|%2e){1,2}(?:/|[?#]|$)"#, options: [.regularExpression, .caseInsensitive]) == nil,
              var components = URLComponents(string: cleaned),
              let host = components.host?.lowercased(),
              host == "mp.weixin.qq.com",
              components.port == nil,
              components.user == nil,
              components.password == nil else {
            return nil
        }

        let path = components.path
        var httpsComponents = components
        httpsComponents.scheme = "https"
        httpsComponents.fragment = nil
        let httpsString = httpsComponents.url?.absoluteString ?? cleaned

        // 1. Short link: /s/<token>
        if let shortMatch = path.range(of: #"^/s/([A-Za-z0-9_-]+)/?$"#, options: .regularExpression) {
            let suffix = String(path[shortMatch])
                .replacingOccurrences(of: "/s/", with: "")
                .replacingOccurrences(of: "/", with: "")
            return ValidatedWeChatURL(
                originalURL: cleaned,
                httpsURL: httpsString,
                dedupKey: "short/\(suffix)"
            )
        }

        // 2. Long query link: /s?__biz=...&mid=...&idx=... or mid+sn
        guard path == "/s", let items = components.queryItems else {
            return nil
        }
        func param(_ name: String) -> String? {
            items.first(where: { $0.name == name })?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let biz = param("__biz")
        let mid = param("mid")
        let idx = param("idx")
        let sn = param("sn")

        if let biz, !biz.isEmpty,
           let mid, mid.allSatisfy(\.isNumber), !mid.isEmpty,
           let idx, idx.allSatisfy(\.isNumber), !idx.isEmpty {
            return ValidatedWeChatURL(
                originalURL: cleaned,
                httpsURL: httpsString,
                dedupKey: "biz/\(biz)/\(mid)/\(idx)"
            )
        }

        if let mid, !mid.isEmpty, let sn, !sn.isEmpty {
            components.fragment = nil
            return ValidatedWeChatURL(
                originalURL: cleaned,
                httpsURL: httpsString,
                dedupKey: "sn/\(mid)/\(sn)"
            )
        }

        return nil
    }

    /// Any other http(s) web link (今日头条, 知乎, news sites…) copied from WeChat's article viewer.
    /// Such links are kept as link-only entries; their full text is not fetched.
    public static func validateExternal(_ rawValue: String) -> ValidatedWeChatURL? {
        let cleaned = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard validate(cleaned) == nil,
              cleaned.count <= 4096,
              cleaned.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              let components = URLComponents(string: cleaned),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host?.lowercased(), host.contains("."),
              components.user == nil, components.password == nil else {
            return nil
        }
        // Tracking parameters differ per share, so identify the page by host + path; fall back to the
        // query only for sites whose path alone is not specific ("/", "/index.php" …).
        let path = components.path.isEmpty ? "/" : components.path
        var key = "ext/\(host)\(path)"
        if path.count <= 1 || path.hasSuffix(".php") || path.hasSuffix(".aspx") {
            key += "?" + (components.percentEncodedQuery ?? "")
        }
        var https = components
        https.fragment = nil
        return ValidatedWeChatURL(originalURL: cleaned, httpsURL: https.url?.absoluteString ?? cleaned, dedupKey: key)
    }

    public static func isExternalKey(_ dedupKey: String) -> Bool {
        dedupKey.hasPrefix("ext/")
    }

    public static func extractAll(from text: String) -> [ValidatedWeChatURL] {
        let nsText = text as NSString
        let matches = linkRegex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        var results: [ValidatedWeChatURL] = []
        var seen = Set<String>()
        for match in matches {
            let candidate = nsText.substring(with: match.range)
            if let valid = validate(candidate), seen.insert(valid.dedupKey).inserted {
                results.append(valid)
            }
        }
        return results
    }
}
