import Compression
import Foundation

/// A transcript read from whatever WeChat handed over: the bare `.txt`, or the `.zip`
/// it builds when the forwarded chats contain images / videos.
public struct LoadedTranscript: Sendable {
    public var sourceName: String
    public var text: String
    public var summary: ChatTranscript.Summary
    public var links: [SharedLink]
}

public enum TranscriptLoadError: LocalizedError {
    case unreadable(String)
    case notATranscript(String)
    case zip(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let name): return "无法读取「\(name)」"
        case .notATranscript(let name): return "「\(name)」不是微信导出的聊天记录（没有找到「·发送人 + 时间」格式的消息）"
        case .zip(let reason): return "压缩包读取失败：\(reason)"
        }
    }
}

public enum TranscriptLoader {
    public static func load(fileURL: URL) throws -> LoadedTranscript {
        let name = fileURL.lastPathComponent
        guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe) else {
            throw TranscriptLoadError.unreadable(name)
        }
        return try load(data: data, sourceName: name)
    }

    public static func load(data: Data, sourceName: String) throws -> LoadedTranscript {
        let text: String
        if data.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
            let entries = try ZipTextReader.textEntries(in: data)
            // WeChat names it 聊天记录.txt (Chinese UI) / Chat History.txt (English UI);
            // otherwise take the .txt that holds the most messages.
            let preferred = entries.first {
                let base = ($0.name as NSString).lastPathComponent
                return base == "聊天记录.txt" || base.lowercased() == "chat history.txt"
            }
            guard let chosen = preferred ?? entries.max(by: {
                ChatTranscript.summarize($0.text).messageCount < ChatTranscript.summarize($1.text).messageCount
            }) else {
                throw TranscriptLoadError.notATranscript(sourceName)
            }
            text = chosen.text
        } else {
            text = decodeText(data)
        }
        return try load(text: text, sourceName: sourceName)
    }

    public static func load(text: String, sourceName: String) throws -> LoadedTranscript {
        let summary = ChatTranscript.summarize(text)
        let links = ChatTranscript.extractLinks(from: text)
        // Pasted text that is not an export is still fine as long as it holds links
        guard summary.messageCount > 0 || !links.isEmpty else {
            throw TranscriptLoadError.notATranscript(sourceName)
        }
        return LoadedTranscript(sourceName: sourceName, text: text, summary: summary, links: links)
    }

    static func decodeText(_ data: Data) -> String {
        if let s = String(data: data, encoding: .utf8) { return s }
        if let s = String(data: data, encoding: .utf16) { return s }
        let gb = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let s = String(data: data, encoding: String.Encoding(rawValue: gb)) { return s }
        return String(decoding: data, as: UTF8.self)
    }
}

/// Reads only the `.txt` entries of a ZIP, in memory. Nothing is extracted to disk,
/// so a hostile entry name ("../../x") can do no harm. Stored and deflated entries are
/// supported; ZIP64 and encrypted entries are rejected.
public enum ZipTextReader {
    public struct Entry: Sendable {
        public var name: String
        public var text: String
    }

    static let maxEntrySize = 32 * 1024 * 1024

    public static func textEntries(in data: Data) throws -> [Entry] {
        let bytes = [UInt8](data)
        func u16(_ o: Int) -> Int { Int(bytes[o]) | Int(bytes[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }

        // End of central directory: last 22 bytes + up to 64K comment
        guard bytes.count >= 22 else { throw TranscriptLoadError.zip("文件过小") }
        var eocd = -1
        var p = bytes.count - 22
        let stop = max(0, bytes.count - 22 - 65_535)
        while p >= stop {
            if u32(p) == 0x0605_4B50 { eocd = p; break }
            p -= 1
        }
        guard eocd >= 0 else { throw TranscriptLoadError.zip("找不到目录区") }
        let entryCount = u16(eocd + 10)
        let cdSize = u32(eocd + 12)
        let cdOffset = u32(eocd + 16)
        guard cdOffset != 0xFFFF_FFFF, entryCount != 0xFFFF else { throw TranscriptLoadError.zip("不支持 ZIP64") }
        guard cdOffset + cdSize <= bytes.count else { throw TranscriptLoadError.zip("目录区越界") }

        var results: [Entry] = []
        var o = cdOffset
        for _ in 0..<entryCount {
            guard o + 46 <= bytes.count, u32(o) == 0x0201_4B50 else { throw TranscriptLoadError.zip("目录项损坏") }
            let flags = u16(o + 8)
            let method = u16(o + 10)
            let compSize = u32(o + 20)
            let size = u32(o + 24)
            let nameLen = u16(o + 28)
            let extraLen = u16(o + 30)
            let commentLen = u16(o + 32)
            let localOffset = u32(o + 42)
            guard o + 46 + nameLen <= bytes.count else { throw TranscriptLoadError.zip("文件名越界") }
            let nameBytes = Array(bytes[(o + 46)..<(o + 46 + nameLen)])
            let name = String(decoding: nameBytes, as: UTF8.self)
            o += 46 + nameLen + extraLen + commentLen

            guard name.lowercased().hasSuffix(".txt"), !name.hasPrefix("__MACOSX/") else { continue }
            guard flags & 0x1 == 0 else { continue } // encrypted
            guard size <= maxEntrySize, compSize != 0xFFFF_FFFF, size != 0xFFFF_FFFF else { continue }
            guard localOffset + 30 <= bytes.count, u32(localOffset) == 0x0403_4B50 else { continue }
            let dataStart = localOffset + 30 + u16(localOffset + 26) + u16(localOffset + 28)
            guard dataStart + compSize <= bytes.count else { continue }
            let payload = Array(bytes[dataStart..<(dataStart + compSize)])

            let raw: [UInt8]
            switch method {
            case 0:
                raw = payload
            case 8:
                guard let inflated = inflate(payload, expectedSize: size) else { continue }
                raw = inflated
            default:
                continue
            }
            results.append(Entry(name: name, text: TranscriptLoader.decodeText(Data(raw))))
        }
        return results
    }

    /// Raw DEFLATE (ZIP method 8) — Apple's COMPRESSION_ZLIB is exactly RFC 1951 without a header.
    static func inflate(_ input: [UInt8], expectedSize: Int) -> [UInt8]? {
        guard expectedSize > 0 else { return [] }
        var output = [UInt8](repeating: 0, count: expectedSize)
        let written = input.withUnsafeBufferPointer { src in
            output.withUnsafeMutableBufferPointer { dst in
                compression_decode_buffer(dst.baseAddress!, expectedSize, src.baseAddress!, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expectedSize else { return nil }
        return output
    }
}
