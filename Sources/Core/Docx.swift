import Foundation

/// Lista z prawdziwą numeracją: po dołożeniu pozycji w Wordzie numery przeliczają się same.
enum WordList {
    // MARK: - .docx

    static func docx(_ entries: [ListEntry], options o: ListOptions) -> Data {
        let texts = ListFormatter.bodies(entries, options: o)
        var paragraphs = ""
        if o.header { paragraphs += paragraph("Załączniki:", numbered: false) }
        for t in texts { paragraphs += paragraph(t, numbered: true) }
        let w = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\""
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        let level = levelText(o.numbering)
        let indent = o.numbering == .word ? "<w:ind w:left=\"0\" w:firstLine=\"0\"/>" : "<w:ind w:left=\"425\" w:hanging=\"425\"/>"
        return Zip.archive([
            ("[Content_Types].xml", head + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/><Override PartName=\"/word/numbering.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml\"/><Override PartName=\"/word/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml\"/></Types>"),
            ("_rels/.rels", head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/></Relationships>"),
            ("word/_rels/document.xml.rels", head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering\" Target=\"numbering.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>"),
            ("word/styles.xml", head + "<w:styles \(w)><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii=\"Times New Roman\" w:hAnsi=\"Times New Roman\" w:cs=\"Times New Roman\"/><w:sz w:val=\"24\"/><w:lang w:val=\"pl-PL\"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after=\"60\"/></w:pPr></w:pPrDefault></w:docDefaults><w:style w:type=\"paragraph\" w:default=\"1\" w:styleId=\"Normal\"><w:name w:val=\"Normal\"/></w:style></w:styles>"),
            ("word/numbering.xml", head + "<w:numbering \(w)><w:abstractNum w:abstractNumId=\"0\"><w:multiLevelType w:val=\"singleLevel\"/><w:lvl w:ilvl=\"0\"><w:start w:val=\"\(o.startAt)\"/><w:numFmt w:val=\"decimal\"/><w:suff w:val=\"\(o.numbering == .word ? "space" : "tab")\"/><w:lvlText w:val=\"\(level.replacingOccurrences(of: "#", with: "%1"))\"/><w:lvlJc w:val=\"left\"/><w:pPr>\(indent)</w:pPr></w:lvl></w:abstractNum><w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num></w:numbering>"),
            ("word/document.xml", head + "<w:document \(w)><w:body>\(paragraphs)<w:sectPr><w:pgSz w:w=\"11906\" w:h=\"16838\"/><w:pgMar w:top=\"1417\" w:right=\"1417\" w:bottom=\"1417\" w:left=\"1417\" w:header=\"708\" w:footer=\"708\" w:gutter=\"0\"/></w:sectPr></w:body></w:document>"),
        ].map { ($0.0, Data($0.1.utf8)) })
    }

    private static func levelText(_ n: Numbering) -> String {
        switch n {
        case .dot: return "#."
        case .paren: return "#)"
        case .word: return "Załącznik nr # –"
        }
    }

    private static func paragraph(_ text: String, numbered: Bool) -> String {
        let num = numbered ? "<w:pPr><w:numPr><w:ilvl w:val=\"0\"/><w:numId w:val=\"1\"/></w:numPr></w:pPr>" : ""
        return "<w:p>\(num)<w:r><w:t xml:space=\"preserve\">\(xml(text))</w:t></w:r></w:p>"
    }

    private static func xml(_ s: String) -> String {
        // XML 1.0 nie dopuszcza znaków sterujących, a OCR potrafi je przemycić.
        String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value >= 32 || $0.value == 9 }))
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    // MARK: - RTF (schowek)

    static func rtf(_ entries: [ListEntry], options o: ListOptions) -> Data {
        let level = levelText(o.numbering)
        let position = level.distance(from: level.startIndex, to: level.firstIndex(of: "#")!) + 1
        let hex = { (n: Int) in String(format: "\\'%02x", n) }
        let template = level.split(separator: "#", omittingEmptySubsequences: false).map { cp1250(String($0)) }.joined(separator: "\\'00")
        let follow = o.numbering == .word ? "\\levelfollow1" : "\\levelfollow0"
        let indent = o.numbering == .word ? "\\fi0\\li0" : "\\fi-425\\li425"
        var out = "{\\rtf1\\ansi\\ansicpg1250\\uc1\\deff0{\\fonttbl{\\f0\\froman\\fcharset238 Times New Roman;}}"
        out += "{\\*\\listtable{\\list\\listtemplateid1\\listsimple1{\\listlevel\\levelnfc0\\levelnfcn0\\leveljc0\\leveljcn0\(follow)\\levelstartat\(o.startAt)"
        out += "{\\leveltext\(hex(level.count))\(template);}{\\levelnumbers\(hex(position));}\(indent)}{\\listname ;}\\listid1}}"
        out += "{\\*\\listoverridetable{\\listoverride\\listid1\\listoverridecount0\\ls1}}\\f0\\fs24 "
        if o.header { out += "\\pard \(escape("Załączniki:"))\\par\n" }
        for (i, text) in ListFormatter.bodies(entries, options: o).enumerated() {
            let shown = level.replacingOccurrences(of: "#", with: "\(o.startAt + i)")
            out += "\\pard\\ls1\\ilvl0\(indent) {\\listtext \(escape(shown))\(o.numbering == .word ? " " : "\\tab ")}\(escape(text))\\par\n"
        }
        return Data((out + "}").utf8)
    }

    /// Szablon numeru musi być w CP1250: przy zapisie \\uN Word gubi polskie litery albo całą numerację.
    private static func cp1250(_ s: String) -> String {
        (s.data(using: .windowsCP1250, allowLossyConversion: true) ?? Data()).map {
            $0 < 128 ? String(UnicodeScalar($0)) : String(format: "\\'%02x", $0)
        }.joined()
    }

    private static func escape(_ s: String) -> String {
        var out = ""
        for unit in s.utf16 {
            switch unit {
            case 0x5C, 0x7B, 0x7D: out += "\\" + String(UnicodeScalar(UInt8(unit)))
            case 0xA0: out += "\\~"
            case 32..<127: out += String(UnicodeScalar(UInt8(unit)))
            case 0..<32: out += " "
            default:
                let fallback = UnicodeScalar(unit).flatMap { String($0).data(using: .windowsCP1250) }.map { String(format: "\\'%02x", $0[0]) } ?? "?"
                out += "\\u\(Int16(bitPattern: unit))" + fallback
            }
        }
        return out
    }
}

/// Minimalne archiwum ZIP bez kompresji — tyle wymaga .docx.
enum Zip {
    private static let table: [UInt32] = (0..<256).map { i in
        (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
    }

    static func crc32(_ data: Data) -> UInt32 {
        ~data.reduce(~UInt32(0)) { table[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) }
    }

    static func archive(_ files: [(name: String, data: Data)]) -> Data {
        var body = Data(), directory = Data()
        func le16(_ v: Int) -> Data { withUnsafeBytes(of: UInt16(v).littleEndian) { Data($0) } }
        func le32(_ v: UInt32) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
        for f in files {
            let name = Data(f.name.utf8), offset = UInt32(body.count), size = le32(UInt32(f.data.count))
            // wersja, flaga UTF-8, bez kompresji, stała data 1.01.1980
            let common = le16(20) + le16(0x0800) + le16(0) + le16(0) + le16(0x21) + le32(crc32(f.data)) + size + size + le16(name.count) + le16(0)
            body += le32(0x0403_4B50) + common + name + f.data
            directory += le32(0x0201_4B50) + le16(20) + common + le16(0) + le16(0) + le16(0) + le32(0) + le32(offset) + name
        }
        return body + directory + le32(0x0605_4B50) + le16(0) + le16(0) + le16(files.count) + le16(files.count)
            + le32(UInt32(directory.count)) + le32(UInt32(body.count)) + le16(0)
    }
}
