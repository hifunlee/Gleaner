import ForwardCore
import Foundation
import WebKit

public enum ArticleFetchResult: Sendable {
    case success(ParsedWeChatArticle)
    case unavailable(reason: String, title: String, publisher: String)
    case rateLimited
    case failure(String)
}

public actor ArticleContentFetcher {
    private let session: URLSession
    private var activeCount = 0
    private let maxConcurrent = 2
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var lastRequestStart: Date = .distantPast

    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.timeoutIntervalForRequest = 16
        config.timeoutIntervalForResource = 25
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Safari/605.1.15",
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            "Accept-Language": "zh-CN,zh-Hans;q=0.9,en;q=0.8"
        ]
        self.session = URLSession(configuration: config)
    }

    private func acquireSlot() async {
        if activeCount >= maxConcurrent {
            await withCheckedContinuation { continuation in
                waiters.append(continuation)
            }
        } else {
            // A resumed waiter inherits the previous request’s slot.
            activeCount += 1
        }

        // Gentle jitter between requests (400ms ~ 820ms) to avoid burst rate-limiting
        let now = Date()
        let minGap = Double.random(in: 0.40...0.82)
        let elapsed = now.timeIntervalSince(lastRequestStart)
        if elapsed < minGap {
            let waitNs = UInt64((minGap - elapsed) * 1_000_000_000)
            lastRequestStart = now.addingTimeInterval(minGap - elapsed)
            try? await Task.sleep(nanoseconds: waitNs)
        } else {
            lastRequestStart = now
        }
    }

    private func releaseSlot() {
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.resume()
        } else {
            activeCount = max(0, activeCount - 1)
        }
    }

    public func fetch(urlString: String) async -> ArticleFetchResult {
        guard let validated = WeChatURLValidator.validate(urlString),
              let url = URL(string: validated.httpsURL) else {
            return .failure("非有效的微信公众号文章链接")
        }

        await acquireSlot()
        defer { releaseSlot() }

        do {
            var request = URLRequest(url: url)
            request.httpShouldHandleCookies = false

            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return .failure("HTTP \(http.statusCode)")
            }

            let html = decodeHTMLData(data)
            let parsed = HTMLArticleParser.parse(html: html)

            switch parsed.outcome {
            case .ok:
                return .success(parsed)
            case .rateLimited:
                return .rateLimited
            case .unavailable(let reason):
                return .unavailable(reason: reason, title: parsed.title, publisher: parsed.publisher)
            case .emptyContent:
                // Fallback for dynamically hydrated / image-note articles using non-persistent WKWebView
                if let renderedHTML = await OffscreenWebRenderer.shared.renderHTML(url: url) {
                    let reparsed = HTMLArticleParser.parse(html: renderedHTML)
                    switch reparsed.outcome {
                    case .ok:
                        return .success(reparsed)
                    case .rateLimited:
                        return .rateLimited
                    case .unavailable(let reason):
                        return .unavailable(reason: reason, title: reparsed.title, publisher: reparsed.publisher)
                    case .emptyContent:
                        break
                    }
                }
                if !parsed.title.isEmpty && !parsed.summary.isEmpty {
                    var fallback = parsed
                    fallback.markdownContent = parsed.summary
                    fallback.plainTextContent = parsed.summary
                    fallback.outcome = .ok
                    return .success(fallback)
                }
                return .failure("未能解析出正文（可能是纯图片/视频或特殊卡片）")
            }
        } catch is CancellationError {
            return .failure("已取消")
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    private func decodeHTMLData(_ data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        let gb18030 = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let gb = String(data: data, encoding: String.Encoding(rawValue: gb18030)) {
            return gb
        }
        return String(decoding: data, as: UTF8.self)
    }
}

@MainActor
private final class OffscreenWebRenderer: NSObject, WKNavigationDelegate {
    static let shared = OffscreenWebRenderer()
    private var busy = false

    func renderHTML(url: URL) async -> String? {
        while busy {
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        busy = true
        defer { busy = false }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.suppressesIncrementalRendering = true

        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 800), configuration: config)
        webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Safari/605.1.15"

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 12)
        request.httpShouldHandleCookies = false
        webView.load(request)

        // Poll up to 4.5s for #js_content or #js_image_desc or verification notice
        for _ in 0..<18 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            let ready = (try? await webView.evaluateJavaScript(
                "Boolean(document.querySelector('#js_content, #js_image_desc') && document.querySelector('#js_content, #js_image_desc').innerText.trim().length > 0)"
            ) as? Bool) ?? false
            if ready { break }
        }

        let html = try? await webView.evaluateJavaScript("document.documentElement ? document.documentElement.outerHTML : ''") as? String
        webView.stopLoading()
        return html
    }
}
