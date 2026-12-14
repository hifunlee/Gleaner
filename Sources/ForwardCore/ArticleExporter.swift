import Foundation

public enum ArticleExporter {
    private static let maxExcelCellLength = 32_000

    // MARK: - Combined Markdown

    public static func buildCombinedMarkdown(items: [ArticleItem]) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"

        var out: [String] = []
        out.append("# 微信合并转发文章合集")
        out.append("")
        out.append("- 导出时间：\(formatter.string(from: Date()))")
        out.append("- 文章总数：\(items.count) 篇（已读取正文 \(items.filter { !$0.plainTextContent.isEmpty }.count) 篇）")
        out.append("")
        out.append("## 目录")
        out.append("")
        for (idx, item) in items.enumerated() {
            let title = item.title.isEmpty ? "未命名文章 \(idx + 1)" : item.title
            let pub = "（\(item.displayPublisher)）"
            out.append("\(idx + 1). \(title)\(pub)")
        }
        out.append("")
        out.append("---")
        out.append("")

        for (idx, item) in items.enumerated() {
            out.append(buildSingleArticleMarkdown(item: item, index: idx + 1))
            out.append("")
            out.append("---")
            out.append("")
        }

        return out.joined(separator: "\n")
    }

    public static func buildSingleArticleMarkdown(item: ArticleItem, index: Int? = nil) -> String {
        let prefix = index.map { "\($0). " } ?? ""
        let headingTitle = item.title.isEmpty ? "未获取标题" : item.title
        var lines: [String] = []
        lines.append("## \(prefix)\(headingTitle)")
        lines.append("")
        lines.append("- **类型**：\(item.kind.label)")
        if !item.publisher.isEmpty {
            lines.append("- **公众号**：\(item.publisher)")
        }
        if !item.sender.isEmpty || !item.sharedAt.isEmpty {
            lines.append("- **分享**：\([item.sender, item.sharedAt].filter { !$0.isEmpty }.joined(separator: " · "))")
        }
        if !item.author.isEmpty && item.author != item.publisher {
            lines.append("- **作者**：\(item.author)")
        }
        if !item.publishTime.isEmpty {
            lines.append("- **发布时间**：\(item.publishTime)")
        }
        lines.append("- **原文链接**：\(item.url)")
        lines.append("")
        if !item.markdownContent.isEmpty {
            lines.append(item.markdownContent)
        } else {
            lines.append("*（\(item.fetchState.label)）*")
        }
        return lines.joined(separator: "\n")
    }

    public static func writeMarkdownFolder(items: [ArticleItem], to directoryURL: URL) throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let indexContent = buildCombinedMarkdown(items: items)
        try indexContent.write(
            to: directoryURL.appendingPathComponent("00-全部文章合集.md"),
            atomically: true,
            encoding: .utf8
        )

        let digits = max(2, String(items.count).count)
        for (offset, item) in items.enumerated() {
            let number = String(format: "%0\(digits)d", offset + 1)
            let safeTitle = sanitizeFilename(item.title.isEmpty ? "文章-\(number)" : item.title)
            let fileURL = directoryURL.appendingPathComponent("\(number)-\(safeTitle).md")
            let content = buildSingleArticleMarkdown(item: item)
            try content.write(to: fileURL, atomically: true, encoding: .utf8)
        }
    }

    private static func sanitizeFilename(_ raw: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|\r\n\t")
        let joined = raw.components(separatedBy: invalid).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let clipped = String(joined.prefix(80))
        return clipped.isEmpty ? "未命名文章" : clipped
    }

    // MARK: - Native Formula-Safe OpenXML (.xlsx)

    public static func buildXLSXData(items: [ArticleItem]) -> Data {
        let mainNS = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let relNS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let pkgRelNS = "http://schemas.openxmlformats.org/package/2006/relationships"
        let xmlHeader = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#

        func relation(id: Int, type: String, target: String, external: Bool = false) -> String {
            let extAttr = external ? #" TargetMode="External""# : ""
            return #"<Relationship Id="rId\#(id)" Type="\#(relNS)/\#(type)" Target="\#(escapeXML(target))"\#(extAttr)/>"#
        }

        func relsDoc(_ body: String) -> String {
            xmlHeader + #"<Relationships xmlns="\#(pkgRelNS)">"# + body + "</Relationships>"
        }

        let columns = ["A", "B", "C", "D", "E", "F", "G", "H", "I", "J"]
        func cellRow(rowNumber: Int, values: [String], styleIndex: Int) -> String {
            let cells = values.enumerated().map { idx, val -> String in
                let col = columns[idx]
                let capped: String
                if val.count > maxExcelCellLength {
                    capped = String(val.prefix(maxExcelCellLength)) + "\n\n[正文超出 Excel 单格 32767 字上限，完整内容请使用 Markdown 导出]"
                } else {
                    capped = val
                }
                let escapedToken = fixOOXMLUnderscoreHex(capped)
                return #"<c r="\#(col)\#(rowNumber)" s="\#(styleIndex)" t="inlineStr"><is><t xml:space="preserve">"#
                    + escapeXML(escapedToken)
                    + "</t></is></c>"
            }.joined()
            return #"<row r="\#(rowNumber)">"# + cells + "</row>"
        }

        let headerRow = cellRow(
            rowNumber: 1,
            values: ["序号", "类型", "文章标题", "公众号 / 来源", "分享人", "分享时间", "发布时间", "正文字数", "原始 URL", "正文全文"],
            styleIndex: 1
        )

        var dataRows: [String] = []
        var hyperlinkTags: [String] = []
        var hyperlinkRels: [String] = []

        for (i, item) in items.enumerated() {
            let r = i + 2
            let bodyOrStatus = item.plainTextContent.isEmpty ? "[\(item.fetchState.label)]" : item.plainTextContent
            let values = [
                String(i + 1),
                item.kind.label,
                item.title.isEmpty ? "（未获取标题）" : item.title,
                item.displayPublisher,
                item.sender,
                item.sharedAt,
                item.publishTime,
                item.characterCount > 0 ? String(item.characterCount) : "",
                item.url,
                bodyOrStatus
            ]
            dataRows.append(cellRow(rowNumber: r, values: values, styleIndex: 2))
            if item.url.lowercased().hasPrefix("http"), item.url.count < 2000 {
                let relId = hyperlinkRels.count + 1
                hyperlinkTags.append(#"<hyperlink ref="I\#(r)" r:id="rId\#(relId)"/>"#)
                hyperlinkRels.append(relation(id: relId, type: "hyperlink", target: item.url, external: true))
            }
        }

        let stylesXML = xmlHeader + """
        <styleSheet xmlns="\(mainNS)">
          <fonts count="2">
            <font><sz val="11"/><name val="Microsoft YaHei"/></font>
            <font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Microsoft YaHei"/></font>
          </fonts>
          <fills count="3">
            <fill><patternFill patternType="none"/></fill>
            <fill><patternFill patternType="gray125"/></fill>
            <fill><patternFill patternType="solid"><fgColor rgb="FF1A6448"/></patternFill></fill>
          </fills>
          <borders count="1">
            <border><left/><right/><top/><bottom/><diagonal/></border>
          </borders>
          <cellStyleXfs count="1">
            <xf numFmtId="0" fontId="0" fillId="0" borderId="0"/>
          </cellStyleXfs>
          <cellXfs count="3">
            <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>
            <xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1" applyAlignment="1">
              <alignment vertical="center"/>
            </xf>
            <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" applyAlignment="1">
              <alignment vertical="top" wrapText="1"/>
            </xf>
          </cellXfs>
        </styleSheet>
        """

        let lastRow = max(1, items.count + 1)
        let hyperlinksSection = hyperlinkTags.isEmpty ? "" : "<hyperlinks>\(hyperlinkTags.joined())</hyperlinks>"
        let sheetXML = xmlHeader
            + #"<worksheet xmlns="\#(mainNS)" xmlns:r="\#(relNS)">"#
            + #"<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>"#
            + #"<cols>"#
            + #"<col min="1" max="1" width="7" customWidth="1"/>"#
            + #"<col min="2" max="2" width="10" customWidth="1"/>"#
            + #"<col min="3" max="3" width="42" customWidth="1"/>"#
            + #"<col min="4" max="4" width="20" customWidth="1"/>"#
            + #"<col min="5" max="5" width="12" customWidth="1"/>"#
            + #"<col min="6" max="6" width="17" customWidth="1"/>"#
            + #"<col min="7" max="7" width="18" customWidth="1"/>"#
            + #"<col min="8" max="8" width="10" customWidth="1"/>"#
            + #"<col min="9" max="9" width="40" customWidth="1"/>"#
            + #"<col min="10" max="10" width="90" customWidth="1"/>"#
            + #"</cols>"#
            + "<sheetData>" + headerRow + dataRows.joined() + "</sheetData>"
            + #"<autoFilter ref="A1:J\#(lastRow)"/>"#
            + hyperlinksSection
            + "</worksheet>"

        var archiveEntries: [(String, String)] = [
            (
                "[Content_Types].xml",
                xmlHeader
                + #"<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">"#
                + #"<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>"#
                + #"<Default Extension="xml" ContentType="application/xml"/>"#
                + #"<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>"#
                + #"<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>"#
                + #"<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>"#
                + "</Types>"
            ),
            ("_rels/.rels", relsDoc(relation(id: 1, type: "officeDocument", target: "xl/workbook.xml"))),
            (
                "xl/workbook.xml",
                xmlHeader + #"<workbook xmlns="\#(mainNS)" xmlns:r="\#(relNS)"><sheets><sheet name="合并转发文章" sheetId="1" r:id="rId1"/></sheets></workbook>"#
            ),
            (
                "xl/_rels/workbook.xml.rels",
                relsDoc(
                    relation(id: 1, type: "worksheet", target: "worksheets/sheet1.xml")
                    + relation(id: 2, type: "styles", target: "styles.xml")
                )
            ),
            ("xl/styles.xml", stylesXML),
            ("xl/worksheets/sheet1.xml", sheetXML)
        ]

        if !hyperlinkRels.isEmpty {
            archiveEntries.append(("xl/worksheets/_rels/sheet1.xml.rels", relsDoc(hyperlinkRels.joined())))
        }

        return buildZipStore(entries: archiveEntries)
    }

    private static func fixOOXMLUnderscoreHex(_ input: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"_x[0-9a-fA-F]{4}_"#) else { return input }
        var current = input
        let ns = current as NSString
        for match in regex.matches(in: current, range: NSRange(location: 0, length: ns.length)).reversed() {
            let token = (current as NSString).substring(with: match.range)
            current = (current as NSString).replacingCharacters(in: match.range, with: "_x005F_" + token.dropFirst())
        }
        return current
    }

    private static func escapeXML(_ value: String) -> String {
        var out = ""
        out.reserveCapacity(value.count)
        for scalar in value.unicodeScalars {
            let v = scalar.value
            // Strip illegal XML 1.0 control characters
            if v < 0x20 && v != 0x09 && v != 0x0A && v != 0x0D { continue }
            if v == 0xFFFE || v == 0xFFFF { continue }
            switch scalar {
            case "<": out.append("&lt;")
            case ">": out.append("&gt;")
            case "&": out.append("&amp;")
            case "\"": out.append("&quot;")
            case "'": out.append("&apos;")
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    // MARK: - Pure Swift ZIP Store Writer

    private static let crcTable: [UInt32] = (0..<256).map { index -> UInt32 in
        var crc = UInt32(index)
        for _ in 0..<8 {
            crc = (crc >> 1) ^ ((crc & 1) != 0 ? 0xEDB88320 : 0)
        }
        return crc
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            let idx = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = (crc >> 8) ^ crcTable[idx]
        }
        return crc ^ 0xFFFFFFFF
    }

    public static func buildZipStore(entries: [(String, String)]) -> Data {
        var bodyData = Data()
        var centralDirectory = Data()
        var localOffset: UInt32 = 0

        func appendU16(_ buffer: inout Data, _ value: UInt16) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { buffer.append(contentsOf: $0) }
        }
        func appendU32(_ buffer: inout Data, _ value: UInt32) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { buffer.append(contentsOf: $0) }
        }

        for (name, content) in entries {
            let nameBytes = Data(name.utf8)
            let payload = Data(content.utf8)
            let checksum = crc32(payload)
            let payloadLen = UInt32(payload.count)
            let nameLen = UInt16(nameBytes.count)

            var localHeader = Data()
            appendU32(&localHeader, 0x04034B50)
            appendU16(&localHeader, 20)
            appendU16(&localHeader, 0x0800) // UTF-8 flag
            appendU16(&localHeader, 0)      // Store method
            appendU16(&localHeader, 0)
            appendU16(&localHeader, 0x0021)
            appendU32(&localHeader, checksum)
            appendU32(&localHeader, payloadLen)
            appendU32(&localHeader, payloadLen)
            appendU16(&localHeader, nameLen)
            appendU16(&localHeader, 0)
            localHeader.append(nameBytes)

            var centralRecord = Data()
            appendU32(&centralRecord, 0x02014B50)
            appendU16(&centralRecord, 20)
            appendU16(&centralRecord, 20)
            appendU16(&centralRecord, 0x0800)
            appendU16(&centralRecord, 0)
            appendU16(&centralRecord, 0)
            appendU16(&centralRecord, 0x0021)
            appendU32(&centralRecord, checksum)
            appendU32(&centralRecord, payloadLen)
            appendU32(&centralRecord, payloadLen)
            appendU16(&centralRecord, nameLen)
            appendU16(&centralRecord, 0)
            appendU16(&centralRecord, 0)
            appendU16(&centralRecord, 0)
            appendU16(&centralRecord, 0)
            appendU32(&centralRecord, 0)
            appendU32(&centralRecord, localOffset)
            centralRecord.append(nameBytes)

            bodyData.append(localHeader)
            bodyData.append(payload)
            centralDirectory.append(centralRecord)

            localOffset += UInt32(localHeader.count) + payloadLen
        }

        let count = UInt16(entries.count)
        let centralSize = UInt32(centralDirectory.count)
        var footer = Data()
        appendU32(&footer, 0x06054B50)
        appendU16(&footer, 0)
        appendU16(&footer, 0)
        appendU16(&footer, count)
        appendU16(&footer, count)
        appendU32(&footer, centralSize)
        appendU32(&footer, localOffset)
        appendU16(&footer, 0)

        var archive = Data()
        archive.reserveCapacity(bodyData.count + centralDirectory.count + footer.count)
        archive.append(bodyData)
        archive.append(centralDirectory)
        archive.append(footer)
        return archive
    }
}
