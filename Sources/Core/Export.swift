import AppKit
import ImageIO
import PDFKit

/// Załącznik gotowy do wysłania: plik źródłowy, numer i nazwa.
struct ExportItem {
    let url: URL
    let number: Int
    /// Opis z datą, bez dopisku, np. „Faktura VAT nr FV/112/2024 z dnia 14.05.2024".
    let label: String

    var stamp: String { "Załącznik nr \(number)" }
    var fileName: String { FileNames.clean("\(stamp) – \(label)") }
}

enum FileNames {
    /// Nazwa dozwolona na macOS i Windows, przycięta z zapasem na rozszerzenie.
    static func clean(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|„”«»").union(.controlCharacters).union(.newlines)
        var out = s.precomposedStringWithCanonicalMapping.replacingOccurrences(of: "/", with: "-")
            .components(separatedBy: bad).joined(separator: " ").replacingOccurrences(of: "\u{00A0}", with: " ").collapsedSpaces
        if out.count > 120 { out = String(out.prefix(119)).trimmed + "…" }
        return out.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
    }

    /// Pierwsza wolna nazwa: „Załączniki", „Załączniki 2"… Niczego nie nadpisujemy.
    static func free(_ url: URL) -> URL {
        var n = 2, candidate = url
        let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = url.deletingLastPathComponent().appendingPathComponent("\(base) \(n)" + (ext.isEmpty ? "" : ".\(ext)"))
            n += 1
        }
        return candidate
    }
}

enum StampPlace: String, CaseIterable, Identifiable {
    case topRight, bottomRight, none
    var id: String { rawValue }
    var label: String {
        switch self {
        case .topRight: return "Prawy górny róg"
        case .bottomRight: return "Prawy dolny róg"
        case .none: return "Bez oznaczenia"
        }
    }
}

struct ExportProblem: LocalizedError {
    let lines: [String]
    var errorDescription: String? { lines.joined(separator: "\n") }
}

enum Exporter {
    typealias Progress = (Int) -> Void

    // MARK: - Kontrola przed zapisem

    /// Brak choćby jednego załącznika zaburzyłby numerację, więc sprawdzamy wszystko, zanim cokolwiek powstanie.
    static func check(_ items: [ExportItem], merging: Bool) throws {
        var problems: [String] = []
        for i in items {
            if !FileManager.default.isReadableFile(atPath: i.url.path) {
                problems.append("\(i.stamp): nie ma pliku „\(i.url.lastPathComponent)”.")
            } else if merging, isPDF(i.url) {
                guard let doc = PDFDocument(url: i.url), doc.isLocked || doc.pageCount > 0 else {
                    problems.append("\(i.stamp): plik „\(i.url.lastPathComponent)” jest uszkodzony."); continue
                }
                if doc.isLocked { problems.append("\(i.stamp): plik „\(i.url.lastPathComponent)” jest zabezpieczony hasłem.") }
            }
        }
        if !problems.isEmpty { throw ExportProblem(lines: problems) }
    }

    static func isPDF(_ url: URL) -> Bool { url.pathExtension.lowercased() == "pdf" }

    /// PDF z podpisem elektronicznym — po scaleniu podpisu nie da się już zweryfikować.
    static func isSigned(_ url: URL) -> Bool {
        guard isPDF(url), let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return false }
        return data.range(of: Data("/ByteRange".utf8)) != nil
    }

    // MARK: - Kopie z numerami

    /// Tworzy nowy folder z kopiami. PDF-y kopiujemy bajt w bajt, żeby nie naruszyć podpisów elektronicznych.
    static func copies(_ items: [ExportItem], into folder: URL, imagesAsPDF: Bool, list: Data?, progress: Progress) throws {
        try check(items, merging: false)
        let fm = FileManager.default
        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder.deletingLastPathComponent(), create: true)
        defer { try? fm.removeItem(at: work) }
        let stage = work.appendingPathComponent("gotowe")
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        for (n, i) in items.enumerated() {
            try Task.checkCancellation()
            progress(n)
            if imagesAsPDF && !isPDF(i.url) {
                try writePDF([i], to: stage.appendingPathComponent(i.fileName + ".pdf"), stamp: .none, title: i.label, progress: { _ in })
            } else {
                try fm.copyItem(at: i.url, to: stage.appendingPathComponent(i.fileName + "." + i.url.pathExtension.lowercased()))
            }
        }
        if let list { try list.write(to: stage.appendingPathComponent("Lista załączników.docx")) }
        try Task.checkCancellation()
        // Folder pojawia się dopiero w całości — przerwany zapis nie zostawia połowy załączników.
        try fm.moveItem(at: stage, to: folder)
    }

    // MARK: - Jeden PDF

    static func merge(_ items: [ExportItem], to url: URL, stamp: StampPlace, title: String, progress: Progress) throws {
        try check(items, merging: true)
        let fm = FileManager.default
        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? fm.removeItem(at: work) }
        let stage = work.appendingPathComponent("zbiorczy.pdf")
        try writePDF(items, to: stage, stamp: stamp, title: title, progress: progress)
        if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: stage) }
        else { try fm.moveItem(at: stage, to: url) }
    }

    private static let a4 = CGSize(width: 595.28, height: 841.89)

    private static func writePDF(_ items: [ExportItem], to url: URL, stamp: StampPlace, title: String, progress: Progress) throws {
        let info = [kCGPDFContextTitle: title, kCGPDFContextCreator: "Załączniki"] as CFDictionary
        guard let ctx = CGContext(url as CFURL, mediaBox: nil, info) else { throw ExportProblem(lines: ["Nie udało się utworzyć pliku PDF."]) }
        var outline: [[CFString: Any]] = []
        var page = 1
        for (n, i) in items.enumerated() {
            try Task.checkCancellation()
            progress(n)
            outline.append([kCGPDFOutlineTitle: "\(i.stamp) – \(i.label)", kCGPDFOutlineDestination: page])
            page += try autoreleasepool { try draw(i, in: ctx, stamp: stamp) }
        }
        if items.count > 1 { CGPDFContextSetOutline(ctx, [kCGPDFOutlineChildren: outline] as CFDictionary) }
        ctx.closePDF()
        guard let check = PDFDocument(url: url), check.pageCount == page - 1 else {
            throw ExportProblem(lines: ["Zapisany plik PDF jest niekompletny. Sprawdź, czy na dysku jest wolne miejsce."])
        }
    }

    /// Rysuje cały załącznik i zwraca liczbę stron.
    private static func draw(_ item: ExportItem, in ctx: CGContext, stamp: StampPlace) throws -> Int {
        func newPage(_ size: CGSize, first: Bool, _ content: () -> Void) {
            var box = CGRect(origin: .zero, size: size)
            ctx.beginPage(mediaBox: &box)
            ctx.saveGState(); content(); ctx.restoreGState()
            if first && stamp != .none { drawStamp(item.stamp, in: ctx, size: size, place: stamp) }
            ctx.endPage()
        }
        if isPDF(item.url) {
            guard let doc = PDFDocument(url: item.url), !doc.isLocked else { throw ExportProblem(lines: ["\(item.stamp): nie udało się otworzyć pliku."]) }
            for n in 0..<doc.pageCount {
                guard let p = doc.page(at: n) else { throw ExportProblem(lines: ["\(item.stamp): nie udało się odczytać strony \(n + 1)."]) }
                let box = p.bounds(for: .cropBox)
                let size = p.rotation % 180 != 0 ? CGSize(width: box.height, height: box.width) : box.size
                newPage(size, first: n == 0) {
                    ctx.clip(to: CGRect(origin: .zero, size: size))
                    p.draw(with: .cropBox, to: ctx)
                }
            }
            return doc.pageCount
        }
        guard let src = CGImageSourceCreateWithURL(item.url as CFURL, nil), CGImageSourceGetCount(src) > 0 else {
            throw ExportProblem(lines: ["\(item.stamp): nie udało się otworzyć zdjęcia."])
        }
        let count = CGImageSourceGetCount(src)
        for n in 0..<count {
            let image = try scan(src, n, item)
            let landscape = image.width > image.height
            let sheet = landscape ? CGSize(width: a4.height, height: a4.width) : a4
            let scale = min(sheet.width / CGFloat(image.width), sheet.height / CGFloat(image.height))
            let w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
            newPage(sheet, first: n == 0) {
                ctx.draw(image, in: CGRect(x: (sheet.width - w) / 2, y: (sheet.height - h) / 2, width: w, height: h))
            }
        }
        return count
    }

    /// Zdjęcie w jakości do druku (A4, 300 dpi) jako JPEG — PDF nie puchnie do dziesiątek megabajtów.
    private static func scan(_ src: CGImageSource, _ index: Int, _ item: ExportItem) throws -> CGImage {
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 3508]
        guard let raw = CGImageSourceCreateThumbnailAtIndex(src, index, opts as CFDictionary) else {
            throw ExportProblem(lines: ["\(item.stamp): nie udało się odczytać zdjęcia."])
        }
        // Przezroczystość wypełniamy bielą, inaczej w JPEG byłaby czarna.
        guard let ctx = CGContext(data: nil, width: raw.width, height: raw.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return raw }
        let full = CGRect(x: 0, y: 0, width: raw.width, height: raw.height)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(full); ctx.draw(raw, in: full)
        guard let flat = ctx.makeImage(),
              let jpeg = NSBitmapImageRep(cgImage: flat).representation(using: .jpeg, properties: [.compressionFactor: 0.8]),
              let provider = CGDataProvider(data: jpeg as CFData),
              let image = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return raw }
        return image
    }

    private static func drawStamp(_ text: String, in ctx: CGContext, size: CGSize, place: StampPlace) {
        let font = NSFont(name: "Helvetica-Bold", size: 11) ?? .boldSystemFont(ofSize: 11)
        let s = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.black])
        let t = s.size()
        let box = CGRect(x: size.width - t.width - 12 - 18, y: place == .topRight ? size.height - t.height - 8 - 18 : 18,
                         width: t.width + 12, height: t.height + 8)
        ctx.saveGState()
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(box)
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 1)); ctx.setLineWidth(0.8); ctx.stroke(box)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        s.draw(at: CGPoint(x: box.minX + 6, y: box.minY + 4))
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }
}
