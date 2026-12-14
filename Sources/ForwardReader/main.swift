import ForwardCore
import Foundation

let arguments = CommandLine.arguments

if arguments.contains("--self-test") {
    SelfTest.runAndExit()
}

// `WeChatZipReader --parse <file>`: print what an export contains, without the UI
if let i = arguments.firstIndex(of: "--parse"), i + 1 < arguments.count {
    do {
        let loaded = try TranscriptLoader.load(fileURL: URL(fileURLWithPath: arguments[i + 1]))
        print("来源：\(loaded.summary.label)（\(loaded.summary.messageCount) 条消息，\(loaded.links.count) 个链接）")
        for (n, link) in loaded.links.enumerated() {
            let ctx = link.context.isEmpty ? "" : " [\(link.context.joined(separator: " > "))]"
            print("\(n + 1). [\(link.kind.label)] \(link.title) — \(link.sender) \(link.sentAt)\(ctx)")
            print("   \(link.url.prefix(110))")
        }
        exit(0)
    } catch {
        fputs("\(error.localizedDescription)\n", stderr)
        exit(1)
    }
}

WeChatZipReaderApp.main()
