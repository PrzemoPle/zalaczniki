// Testy automatyczne: rozpoznawanie, daty, format listy i ochrona pracy użytkownika.
// Uruchom: ./scripts/testuj.sh   (dane zmyślone; sesja testowa w katalogu tymczasowym)
import AppKit
import PDFKit

private var failures = 0, passed = 0

private func check(_ ok: Bool, _ name: String, _ info: @autoclosure () -> String = "") {
    if ok { passed += 1 } else { failures += 1; print("✗ \(name)  \(info())") }
}

private func classify(_ text: String) -> Suggestion {
    Classifier.classify(PageText(lines: text.components(separatedBy: "\n").map { TextLine(text: $0, box: nil, confidence: 1) },
                                 fromPDFLayer: true, meanConfidence: 1))
}

private struct Case {
    let name: String, text: String
    var title: String? = nil      // oczekiwany początek opisu
    var date: String? = nil       // dd.mm.rrrr albo „" = brak daty
    var flagged: Bool? = nil
    var detail: String? = nil
}

private let cases: [Case] = [
    // Błędy znalezione w przeglądzie 1.1.0: pewny, a fałszywy opis.
    Case(name: "odpowiedź na wezwanie", text: "Meblex sp. z o.o.\nPoznań, 20.04.2024 r.\nSzanowny Panie,\nw odpowiedzi na ostateczne wezwanie do zapłaty kwoty 4 920,00 zł z dnia 3 kwietnia 2024 r. informujemy, że odmawiamy zapłaty.",
         title: "Pismo", date: "20.04.2024"),
    Case(name: "tytuł: odpowiedź na wezwanie", text: "Poznań, 20.04.2024 r.\nODPOWIEDŹ NA WEZWANIE DO ZAPŁATY\nInformujemy, że odmawiamy zapłaty żądanej kwoty.",
         title: "Odpowiedź na wezwanie do zapłaty", date: "20.04.2024", flagged: false),
    Case(name: "KRS w stopce pisma", text: "PZU SA\nWarszawa, 10.10.2023\nSzanowny Panie,\ninformujemy o przyznaniu odszkodowania w wysokości 2 100,00 zł.\nZ poważaniem\nPZU SA, Sąd Rejonowy dla m.st. Warszawy, Krajowy Rejestr Sądowy KRS 0000009831",
         title: "Pismo PZU SA", date: "10.10.2023"),
    Case(name: "KRS w stopce, bez zwrotu grzecznościowego", text: "OFERTA HANDLOWA MEBLI BIUROWYCH NA ROK 2024\nPoznań, 10.10.2023\nCena obejmuje dostawę i montaż mebli w siedzibie klienta.\nMeblex sp. z o.o., Krajowy Rejestr Sądowy KRS 0000009831",
         title: "Oferta", date: "10.10.2023"),
    Case(name: "pismo powołujące akt notarialny", text: "Jan Kowalski\nPoznań, 02.02.2024\nSzanowna Pani,\nzgodnie z umową zawartą w formie akt notarialny Repertorium A nr 4521/2019 proszę o wydanie lokalu w terminie 14 dni.",
         title: "Pismo", date: "02.02.2024", flagged: true),
    Case(name: "tylko data urodzenia", text: "OŚWIADCZENIE\nJa, Jan Kowalski, urodzony 01.02.1970 r. w Poznaniu, oświadczam, że byłem świadkiem zdarzenia opisanego poniżej.",
         title: "Oświadczenie", date: "", flagged: true),
    Case(name: "tylko termin płatności", text: "WEZWANIE DO ZAPŁATY\nWzywam do zapłaty kwoty 500,00 zł. Termin płatności: 15.06.2024. Po bezskutecznym upływie sprawa trafi do sądu.",
         title: "Wezwanie do zapłaty", date: "", flagged: true),
    Case(name: "tylko data ustawy", text: "UMOWA O ŚWIADCZENIE USŁUG\nzawarta pomiędzy:\nABC sp. z o.o. z siedzibą w Poznaniu\na Janem Kowalskim\nna podstawie ustawy z dnia 23 kwietnia 1964 r. Kodeks cywilny",
         title: "Umowa o świadczenie usług", date: "", flagged: true),
    Case(name: "rok dwucyfrowy", text: "RACHUNEK NR 15/23\nPoznań, 12.03.23\nWystawca: Jan Nowak\nza usługi remontowe\nTermin zapłaty 26.03.2023",
         title: "Rachunek", date: "12.03.2023", flagged: false),
    Case(name: "pozew z wykazem faktur", text: "Poznań, dnia 5 maja 2024 r.\nSąd Rejonowy Poznań-Stare Miasto w Poznaniu\nI Wydział Cywilny\nPowód: Jan Kowalski\nPozwany: Meblex sp. z o.o.\nPOZEW O ZAPŁATĘ\nW imieniu powoda wnoszę o zasądzenie kwoty 4 920,00 zł.\nFaktura VAT nr FV/112/2024 z dnia 14 maja 2023 r.",
         title: "Pozew o zapłatę", date: "05.05.2024", flagged: false),
    Case(name: "faktura tylko wspomniana w treści", text: "Notatka służbowa ze spotkania z klientem w biurze\nPoznań, 05.05.2024\nustalono, że klient ureguluje należność do końca miesiąca, a podstawą jest\nfaktura nr 5/2024 wystawiona wcześniej przez dostawcę mebli",
         flagged: nil, detail: nil),
    Case(name: "decyzja pod datą i znakiem sprawy", text: "PREZYDENT MIASTA POZNANIA\nPoznań, dnia 12.06.2023 r.\nUA-V.6740.123.2023\nDECYZJA NR 456/2023\nNa podstawie art. 28 ustawy z dnia 7 lipca 1994 r. Prawo budowlane\nzatwierdzam projekt",
         title: "Decyzja", date: "12.06.2023", flagged: false),
    Case(name: "wypowiedzenie pod adresem", text: "Jan Kowalski\nul. Dębowa 7\nPoznań, 30.11.2023 r.\nAnna Wiśniewska\nWYPOWIEDZENIE UMOWY NAJMU\nWypowiadam umowę najmu z dnia 1 września 2022 r.",
         title: "Wypowiedzenie umowy najmu", date: "30.11.2023", flagged: false),
    Case(name: "polisa: okres a zawarcie", text: "POLISA NR 1234567\nUbezpieczenie OC\nOkres ubezpieczenia: od 01.01.2024 do 31.12.2024\nData zawarcia umowy 20.12.2023\nUbezpieczający Jan Kowalski ur. 01.02.1970",
         title: "Polisa", date: "20.12.2023"),
    Case(name: "numer wydziału poza nazwą sądu", text: "Sygn. akt II Ns 45/22\nPOSTANOWIENIE\nDnia 10 stycznia 2023 r.\nSąd Rejonowy w Gnieźnie II Wydział Cywilny\npo rozpoznaniu w dniu 3 stycznia 2023 r. w Gnieźnie",
         title: "Postanowienie Sądu Rejonowego w Gnieźnie", date: "10.01.2023", flagged: false, detail: "sygn. akt II Ns 45/22"),
    Case(name: "sprzedawca i nabywca w jednej linii", text: "Meblex sp. z o.o.\nFaktura nr 7/2024\nData wystawienia 02.01.2024\nData dostawy 28.12.2023\nSprzedawca Nabywca\nMeblex sp. z o.o. Jan Kowalski",
         title: "Faktura nr 7/2024", date: "02.01.2024", detail: "wystawiona przez Meblex sp. z o.o."),
    // To, co działało, ma działać dalej — bez zbędnych flag.
    Case(name: "KRS właściwy", text: "CENTRALNA INFORMACJA KRAJOWEGO REJESTRU SĄDOWEGO\nKRAJOWY REJESTR SĄDOWY\nStan na dzień 14.03.2024 godz. 10:22:11\nNumer KRS: 0000123456\nInformacja odpowiadająca odpisowi aktualnemu z rejestru przedsiębiorców\nData dokonania ostatniego wpisu 11.12.2023",
         title: "Informacja odpowiadająca odpisowi", date: "14.03.2024", flagged: false, detail: "KRS 0000123456"),
    Case(name: "akt notarialny", text: "Repertorium A nr 4521/2019\nAKT NOTARIALNY\nDnia dwunastego marca (12.03.2019 r.) przed notariuszem Anną Nowak stawili się:\n1. Jan Kowalski, urodzony 01.02.1970 r.\nUMOWA SPRZEDAŻY",
         title: "Akt notarialny – umowa sprzedaży", date: "12.03.2019", flagged: false, detail: "Rep. A nr 4521/2019"),
    Case(name: "odpis aktu małżeństwa", text: "RZECZPOSPOLITA POLSKA\nUrząd Stanu Cywilnego w Poznaniu\nODPIS SKRÓCONY AKTU MAŁŻEŃSTWA\nData zawarcia małżeństwa 15.08.1995\nPoznań, dnia 20.02.2024",
         title: "Odpis skrócony aktu małżeństwa", date: "20.02.2024", flagged: false),
    Case(name: "wyrok", text: "Sygn. akt I C 1234/23\nWYROK\nW IMIENIU RZECZYPOSPOLITEJ POLSKIEJ\nDnia 15 lutego 2024 r.\nSąd Rejonowy Poznań-Stare Miasto w Poznaniu, I Wydział Cywilny\npo rozpoznaniu w dniu 1 lutego 2024 r. w Poznaniu",
         title: "Wyrok Sądu Rejonowego Poznań-Stare Miasto w Poznaniu", date: "15.02.2024", flagged: false),
]

private func coreTests() {
    for c in cases {
        let s = classify(c.text)
        let d = s.date.map(PLDate.shortNumeric) ?? ""
        let got = "→ \(s.title) | \(d) | \(s.detail) | \(s.reasons)"
        if let t = c.title { check(s.title.hasPrefix(t), "\(c.name): opis", got) }
        if let t = c.date { check(d == t, "\(c.name): data", got) }
        if let t = c.flagged { check(s.reasons.isEmpty != t, "\(c.name): flaga=\(t)", got) }
        if let t = c.detail { check(s.detail.contains(t), "\(c.name): dopisek", got) }
    }
    let mention = classify(cases.first { $0.name.hasPrefix("faktura tylko") }!.text)
    check(!mention.title.hasPrefix("Faktura") || !mention.reasons.isEmpty, "faktura w treści nie może być pewna", mention.title)

    check(PLDate.parseUser("12.03.24") == DMY(d: 12, m: 3, y: 2024), "data ręczna z rokiem dwucyfrowym")
    check(PLDate.parseUser("12 marca 2019 r.") == DMY(d: 12, m: 3, y: 2019), "data ręczna słownie")
    check(PLDate.parseUser("31.02.2024") == nil, "nieistniejąca data")
    check(PLDate.findAll(in: "nip 779-10-11-327, tel. 61-852-10-20").isEmpty, "NIP i telefon to nie daty")

    check(OCR.fromEmbedded("UMOWA SPRZEDA?Y zawarta w Pozna?iu pomi?dzy Janem Kowal?kim zamieszka?ym w Poznaniu a Ann? Wi?niewsk? o nast?puj?cej tre?ci") == nil,
          "zepsuta warstwa tekstu idzie na własny OCR")
    check(OCR.fromEmbedded("Czy umowa jest ważna? Tak. Umowa sprzedaży zawarta w Poznaniu pomiędzy Janem Kowalskim a Anną Wiśniewską, o następującej treści") != nil,
          "zwykłe pytajniki nie psują warstwy tekstu")

    let list = ListFormatter.render([ListEntry(title: "Wyrok", dateText: "15.02.2024", detail: "sygn. akt I C 1/24", fallbackName: "a"),
                                     ListEntry(title: "Umowa", dateText: "01.09.2022", detail: "", fallbackName: "b")], options: ListOptions())
    check(list == "Załączniki:\n1. Wyrok z dnia 15 lutego 2024 r., sygn. akt I C 1/24;\n2. Umowa z dnia 1 września 2022 r.\n", "format listy", list)

    let demand = classify("WEZWANIE DO ZAPŁATY\nPoznań, 03.04.2024\nWzywam do zapłaty kwoty 4 920,00 zł w terminie 7 dni.")
    check(ListFormatter.describe(ListEntry(title: demand.title, dateText: "", detail: demand.detail, fallbackName: ""), style: .words).contains("4\u{00A0}920,00 zł"),
          "kwota nie łamie się między wierszami", demand.detail)

    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zal-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let locked = dir.appendingPathComponent("haslo.pdf")
    let doc = PDFDocument(); doc.insert(PDFPage(image: textImage("TAJNE"))!, at: 0)
    doc.write(to: locked, withOptions: [.userPasswordOption: "x", .ownerPasswordOption: "y"])
    do { _ = try PageLoader.load(locked, page: 0); check(false, "PDF z hasłem zgłasza błąd") }
    catch { check(error.localizedDescription.contains("hasł"), "PDF z hasłem: komunikat", error.localizedDescription) }
    try? FileManager.default.removeItem(at: dir)
}

@MainActor private func exportTests(_ dir: URL, _ q: AppModel) async {
    let fm = FileManager.default
    // Zdjęcie JPG i PDF obrócony o 90°.
    let photo = dir.appendingPathComponent("zdjecie.jpg")
    let rep = NSBitmapImageRep(data: textImage("ZDJĘCIE SZKODY").tiffRepresentation!)!
    try! rep.representation(using: .jpeg, properties: [:])!.write(to: photo)
    let turned = dir.appendingPathComponent("obrocony.pdf")
    let td = PDFDocument(); let tp = PDFPage(image: textImage("PROTOKÓŁ ODBIORU ROBÓT\nsporządzony w dniu 09.10.2023 r. w Poznaniu przez obie strony umowy"))!
    tp.rotation = 90; td.insert(tp, at: 0); td.write(to: turned)
    let src = q.items[0].url
    let list = [ExportItem(url: src, number: 7, label: "Faktura VAT nr FV/112/2024: \"meble\" z dnia 14.05.2024"),
                ExportItem(url: photo, number: 8, label: "Fotografia"), ExportItem(url: turned, number: 9, label: "Protokół")]
    check(list[0].fileName == "Załącznik nr 7 – Faktura VAT nr FV-112-2024 meble z dnia 14.05.2024", "bezpieczna nazwa pliku", list[0].fileName)
    check(q.exportItems[0].fileName == "Załącznik nr 1 – Umowa najmu lokalu z dnia 01.09.2022", "nazwa z opisu i daty", q.exportItems[0].fileName)

    let out = dir.appendingPathComponent("Załączniki – test")
    do {
        try Exporter.copies(list, into: out, imagesAsPDF: true, list: Data("x".utf8), progress: { _ in })
        let names = try fm.contentsOfDirectory(atPath: out.path).sorted()
        check(names.count == 4 && names.contains { $0.precomposedStringWithCanonicalMapping == "Załącznik nr 8 – Fotografia.pdf" }, "kopie z numerami, zdjęcie jako PDF", "\(names)")
        let copy = names.first { $0.contains("nr 7") }!
        check(try Data(contentsOf: out.appendingPathComponent(copy)) == Data(contentsOf: src), "kopia PDF identyczna co do bajtu")
        check(FileNames.free(out).lastPathComponent == "Załączniki – test 2", "istniejący folder nie jest nadpisywany")
    } catch { check(false, "kopie z numerami", "\(error)") }

    let merged = dir.appendingPathComponent("zbiorczy.pdf")
    do {
        try Exporter.merge(list, to: merged, stamp: .topRight, title: "Test", progress: { _ in })
        let d = PDFDocument(url: merged)!
        check(d.pageCount == 3, "zbiorczy PDF ma wszystkie strony", "\(d.pageCount)")
        check(d.page(at: 1)!.string?.contains("Załącznik nr 8") == true, "oznaczenie na pierwszej stronie", d.page(at: 1)!.string ?? "")
        check(d.outlineRoot?.numberOfChildren == 3 && d.outlineRoot?.child(at: 2)?.label == "Załącznik nr 9 – Protokół", "zakładki z nazwami")
        check(d.outlineRoot?.child(at: 2)?.destination?.page.flatMap { d.index(for: $0) } == 2, "zakładka prowadzi do właściwej strony")
        let size = d.page(at: 2)!.bounds(for: .mediaBox)
        check(size.width > size.height, "strona obrócona zachowuje układ", "\(size)")
        let sheet = try PageLoader.load(merged, page: 2).image
        let read = [.left, .right].map { OCR.recognize(PageLoader.upright(sheet, $0)).plainText }.joined()
        check(Fold.fold(read).contains("protokol odbioru"), "treść obróconej strony czytelna", read)
    } catch { check(false, "zbiorczy PDF", "\(error)") }

    // Brak jednego pliku zatrzymuje całość i niczego nie zostawia.
    let gone = ExportItem(url: dir.appendingPathComponent("nie-ma.pdf"), number: 10, label: "Brak")
    let bad = dir.appendingPathComponent("niepelne")
    do { try Exporter.copies(list + [gone], into: bad, imagesAsPDF: true, list: nil, progress: { _ in }); check(false, "brakujący plik zatrzymuje eksport") }
    catch { check(error.localizedDescription.contains("Załącznik nr 10") && !fm.fileExists(atPath: bad.path), "brakujący plik zatrzymuje eksport", error.localizedDescription) }

    // Word: numeracja w stylu listy, nie w tekście.
    var o = ListOptions(); o.startAt = 5; o.numbering = .word
    let entries = [ListEntry(title: "Umowa <A & B>", dateText: "01.09.2022", detail: "", fallbackName: ""), ListEntry(title: "Wyrok", dateText: "", detail: "na kwotę 4\u{00A0}920,00 zł", fallbackName: "")]
    let docx = dir.appendingPathComponent("lista.docx"); try! WordList.docx(entries, options: o).write(to: docx)
    let text = (try? NSAttributedString(url: docx, options: [:], documentAttributes: nil))?.string ?? ""
    check(text.contains("Umowa <A & B> z dnia 1 września 2022 r.;") && text.contains("4\u{00A0}920,00 zł."), "docx otwiera się i ma pełną treść", text)
    let rtf = WordList.rtf(entries, options: o)
    let numbering = String(decoding: rtf, as: UTF8.self).components(separatedBy: "\\levelnumbers")[0]
    check(numbering.contains("\\'10Za\\'b3\\'b9cznik nr \\'00 \\'96;") && !numbering.contains("\\u3"), "polskie litery w numerze listy dla Worda", numbering)
    let pasted = NSAttributedString(rtf: rtf, documentAttributes: nil)
    let at = (pasted?.string as NSString?)?.range(of: "Wyrok").location ?? 0
    let style = pasted?.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle
    check(style?.textLists.count == 1 && style?.textLists.first?.startingItemNumber == 5 && pasted!.string.contains("Umowa <A & B>") && pasted!.string.contains("września"),
          "rtf ze schowka: prawdziwa lista od 5, polskie znaki", pasted?.string ?? "")
}

/// Dokument cyfrowy (z warstwą tekstu): źródło daty liczone z PDF, także na stronie obróconej.
private func textPDFMarks() {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("zal-\(UUID().uuidString).pdf")
    var box = CGRect(x: 0, y: 0, width: 595, height: 842)
    let ctx = CGContext(url as CFURL, mediaBox: &box, nil)!
    ctx.beginPDFPage(nil)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    let font: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14)]
    ("UMOWA NAJMU LOKALU" as NSString).draw(at: NSPoint(x: 60, y: 780), withAttributes: font)
    ("zawarta w dniu 01.09.2022 r. w Poznaniu pomiędzy wynajmującym a najemcą lokalu" as NSString).draw(at: NSPoint(x: 60, y: 740), withAttributes: font)
    ("Strony ustalają czynsz w wysokości opisanej w dalszej części niniejszej umowy." as NSString).draw(at: NSPoint(x: 60, y: 700), withAttributes: font)
    ctx.endPDFPage(); ctx.closePDF()
    NSGraphicsContext.current = nil
    defer { try? FileManager.default.removeItem(at: url) }
    let loaded = try! PageLoader.load(url, page: 0)
    guard let text = OCR.fromEmbedded(loaded.embeddedText) else { return check(false, "warstwa tekstu odczytana") }
    let marks = SourceMark.find(Classifier.classify(text), in: text, page: loaded)
    let d = marks.first { $0.kind == .date }
    // Ten sam dokument z obrotem strony ustawionym przez skaner.
    for rotation in [90, 180, 270] {
        let turned = PDFDocument(url: url)!
        turned.page(at: 0)!.rotation = rotation
        let file = url.deletingPathExtension().appendingPathExtension("\(rotation).pdf")
        turned.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let p = try! PageLoader.load(file, page: 0)
        check(OCR.recognize(p.image).plainText.letterCount > 100, "strona obrócona o \(rotation)° nie jest pusta")
        let t = OCR.fromEmbedded(p.embeddedText)!
        let m = SourceMark.find(Classifier.classify(t), in: t, page: p).first { $0.kind == .date }
        // Położenie daty po obrocie wyliczone z położenia na prostej stronie.
        let want: (Double, Double)? = d.map { rotation == 90 ? (1 - $0.y - $0.height, $0.x) : rotation == 180 ? (1 - $0.x - $0.width, 1 - $0.y - $0.height) : ($0.y, 1 - $0.x - $0.width) }
        check(m != nil && want != nil && abs(m!.x - want!.0) < 0.02 && abs(m!.y - want!.1) < 0.02, "źródło daty przy obrocie \(rotation)°", "\(String(describing: m)) chcemy \(String(describing: want))")
    }
    check(d != nil && abs(d!.y - (842 - 755) / 842) < 0.03 && d!.x > 0.2 && d!.width < 0.2, "źródło daty z warstwy tekstu PDF", "\(marks)")
}

private func textImage(_ text: String) -> NSImage {
    let img = NSImage(size: NSSize(width: 1000, height: 1400))
    img.lockFocus()
    NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 1000, height: 1400).fill()
    (text as NSString).draw(in: NSRect(x: 80, y: 80, width: 840, height: 1240),
                            withAttributes: [.font: NSFont.systemFont(ofSize: 34), .foregroundColor: NSColor.black])
    img.unlockFocus()
    return img
}

@MainActor private func idle(_ m: AppModel) async {
    while m.busyCount > 0 { try? await Task.sleep(nanoseconds: 30_000_000) }
}

@MainActor private func modelTests() async {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("zal-\(UUID().uuidString)")
    try! fm.createDirectory(at: dir.appendingPathComponent("pod/folder"), withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    func pdf(_ name: String, _ pages: [String]) -> URL {
        let d = PDFDocument()
        for (i, p) in pages.enumerated() { d.insert(PDFPage(image: textImage(p))!, at: i) }
        let u = dir.appendingPathComponent(name); d.write(to: u); return u
    }
    let a = pdf("1.pdf", ["UMOWA NAJMU LOKALU\nzawarta w dniu 01.09.2022 r. w Poznaniu pomiędzy stronami", "PROTOKÓŁ ODBIORU\nsporządzony w dniu 05.09.2022 r. w Poznaniu przez strony umowy"])
    let b = pdf("2.pdf", ["OŚWIADCZENIE\no wykonaniu umowy najmu lokalu mieszkalnego, bez podania terminu"])
    let c = pdf("pod/folder/3.pdf", ["POKWITOWANIE ODBIORU\nPoznań, 07.07.2023, odebrano klucze do lokalu mieszkalnego"])
    fm.createFile(atPath: dir.appendingPathComponent("umowa.docx").path, contents: Data("x".utf8))
    let state = dir.appendingPathComponent("stan")
    let legacy = state.appendingPathComponent("sesja.json")

    let m = AppModel(store: CaseStore(state))
    let undo = UndoManager(); undo.groupsByEvent = false
    m.undoOverride = undo
    func step(_ body: () -> Void) { undo.beginUndoGrouping(); body(); undo.endUndoGrouping() }

    m.add([dir])
    check(m.items.count == 3, "folder z podfolderami", "\(m.items.count)")
    check(m.skipped.map(\.name) == ["umowa.docx"], "pominięte pliki z nazwą, bez folderów", "\(m.skipped)")
    let idA = m.items[0].id, idB = m.items[1].id, idC = m.items[2].id
    m.binding(idC, \.title).wrappedValue = "Mój opis"
    check(!m.unfinished.isEmpty, "lista w trakcie odczytu nie jest gotowa")
    await idle(m)
    check(m.items[2].title == "Mój opis", "opis wpisany w kolejce przetrwał odczyt", m.items[2].title)
    check(m.items[2].dateText == "07.07.2023", "puste pola uzupełnił odczyt", m.items[2].dateText)
    check(m.items[0].title == "Umowa najmu lokalu", "odczyt strony 1", m.items[0].title)

    // Ostrzeżenie zostaje do świadomego zatwierdzenia.
    check(m.items[1].needsReview, "brak daty = do sprawdzenia")
    m.binding(idB, \.detail).wrappedValue = "x"
    check(m.items[1].needsReview, "jeden znak nie gasi ostrzeżenia")
    m.selection = idB; m.markReviewed()
    check(!m.items[1].needsReview, "zatwierdzenie gasi ostrzeżenie")
    m.binding(idB, \.title).wrappedValue = ""
    check(m.items[1].needsReview, "pusty opis zawsze wymaga uzupełnienia")
    m.selection = idB; m.markReviewed()
    check(m.items[1].needsReview, "pustego opisu nie da się zatwierdzić")
    m.binding(idB, \.title).wrappedValue = "Oświadczenie"

    // Przeglądanie stron nie rusza opisu; ponowny odczyt można cofnąć.
    m.binding(idA, \.title).wrappedValue = "Poprawka"
    m.showPage(idA, 1)
    try? await Task.sleep(nanoseconds: 700_000_000)
    check(m.items[0].title == "Poprawka" && m.items[0].viewedPage == 1, "podgląd innej strony nie zmienia opisu")
    step { m.reanalyze(idA, page: 1) }
    await idle(m)
    check(m.items[0].title.hasPrefix("Protokół odbioru"), "odczyt ze strony 2", m.items[0].title)
    undo.undo()
    check(m.items[0].title == "Poprawka", "cofnięcie ponownego odczytu", m.items[0].title)

    // Cofanie usuwania, sortowania i czyszczenia.
    let order = m.items.map(\.id)
    step { m.remove(idB) }
    check(m.items.count == 2, "usunięcie"); undo.undo()
    check(m.items.map(\.id) == order, "cofnięcie usunięcia w to samo miejsce")
    step { m.sortByDate() }
    undo.undo(); check(m.items.map(\.id) == order, "cofnięcie sortowania")
    m.startAt = 41
    step { m.clearList() }
    check(m.items.isEmpty && m.startAt == 1, "nowa lista zaczyna od 1")
    undo.undo()
    check(m.items.map(\.id) == order && m.startAt == 41, "cofnięcie nowej listy")

    // Autozapis i powrót do pracy.
    await idle(m)
    m.saveSession()
    let session = CaseStore(state).url(m.caseID)
    let raw = (try? String(contentsOf: session, encoding: .utf8)) ?? ""
    check(!raw.contains("pomiędzy stronami"), "treść dokumentów nie trafia do pliku sesji")
    let perms = (try? fm.attributesOfItem(atPath: session.path))?[.posixPermissions] as? Int
    check(perms == 0o600, "sesja czytelna tylko dla właściciela", "\(String(describing: perms))")
    try! fm.moveItem(at: a, to: dir.appendingPathComponent("przeniesiony.pdf"))
    try! fm.removeItem(at: c)
    let m2 = AppModel(store: CaseStore(state))
    check(m2.items.map(\.title) == m.items.map(\.title), "przywrócone opisy i kolejność", "\(m2.items.map(\.title))")
    check(m2.startAt == 41, "przywrócony numer początkowy")
    await idle(m2)
    check(m2.items[0].title == "Poprawka" && m2.items[0].preview != nil, "przeniesiony plik odnaleziony, opis nietknięty", m2.items[0].title)
    check(m2.items[2].title == "Mój opis" && m2.items[2].fileMissing, "brakujący plik: opis zostaje, brak zaznaczony")
    m2.add([b])
    check(m2.items.count == 3 && m2.skipped.first?.reason == .duplicate, "duplikat zgłoszony z nazwą")

    // Trzy stany: do sprawdzenia / niesprawdzone / sprawdzone; ⌘↩ prowadzi po wszystkich pozycjach.
    let p = AppModel(store: nil); p.undoOverride = undo
    let f1 = pdf("n1.pdf", ["UMOWA NAJMU LOKALU\nzawarta w dniu 01.09.2022 r. w Poznaniu pomiędzy stronami umowy"])
    let f2 = pdf("n2.pdf", ["WYPOWIEDZENIE UMOWY NAJMU\nPoznań, dnia 05.10.2023 r., wypowiadam umowę najmu lokalu"])
    let f3 = pdf("n3.pdf", ["ANEKS NR 1 DO UMOWY NAJMU\nzawarty w dniu 07.10.2023 r. w Poznaniu pomiędzy stronami umowy"])
    let f4 = pdf("n4.pdf", ["PROTOKÓŁ ODBIORU\nsporządzony w dniu 09.10.2023 r. w Poznaniu przez strony umowy"])
    p.add([f1, f2, f3, f4]); await idle(p)
    let ids = p.items.map(\.id)
    check(p.reviewCount == 0 && p.reviewedCount == 0, "pewne, ale niesprawdzone", "\(p.items.map(\.reasons))")
    check(p.unfinished.isEmpty && p.uncheckedCount == 4, "niesprawdzone nie blokują kopiowania, ale są policzone")
    p.selection = ids[0]; p.markReviewed()
    check(p.reviewedCount == 1 && p.selection == ids[1], "⌘↩ przechodzi do następnej niesprawdzonej, też bez flagi")
    p.selection = ids[3]; p.markReviewed()
    check(p.selection == ids[1], "po ostatniej wraca do pierwszej pominiętej")
    p.selection = ids[1]; p.markReviewed(); p.markReviewed()
    check(p.reviewedCount == 4 && p.uncheckedCount == 0, "wszystkie sprawdzone")

    // Zaznaczanie wielu i przenoszenie na wskazaną pozycję.
    p.selectedIDs = [ids[0], ids[2]]
    step { p.moveSelected(to: 4) }
    check(p.items.map(\.id) == [ids[1], ids[3], ids[0], ids[2]], "blok na koniec listy")
    undo.undo()
    check(p.items.map(\.id) == ids, "cofnięcie przeniesienia bloku")
    p.startAt = 10; p.selectedIDs = [ids[3]]
    step { p.moveSelected(to: 11) }
    check(p.items.map(\.id) == [ids[0], ids[3], ids[1], ids[2]], "pozycja liczona od pierwszego numeru")
    p.selectedIDs = [ids[0], ids[3]]
    step { p.moveSelected(by: -1) }
    check(p.items.map(\.id) == [ids[0], ids[3], ids[1], ids[2]], "blok przy krawędzi się nie rozsypuje")
    step { p.moveSelected(by: 1) }
    check(p.items.map(\.id) == [ids[1], ids[0], ids[3], ids[2]], "blok o jedno miejsce niżej")
    step { p.removeSelected() }
    check(p.items.map(\.id) == [ids[1], ids[2]] && p.selection != nil, "usunięcie zaznaczonych")
    undo.undo()
    check(p.items.count == 4, "cofnięcie usunięcia kilku")

    // Źródło opisu i daty na podglądzie.
    let marks = p.items.first { $0.id == ids[1] }!.marks
    let t = marks.first { $0.kind == .title }, d = marks.first { $0.kind == .date }
    check(t != nil && d != nil, "zaznaczenie tytułu i daty", "\(marks)")
    if let t, let d { check(t.y < d.y && d.width < 0.4 && d.x > 0.1, "data zaznaczona w swoim wierszu, nie cały wiersz", "\(marks)") }
    p.binding(ids[1], \.dateText).wrappedValue = "06.10.2023"
    check(!p.items.first { $0.id == ids[1] }!.visibleMarks.contains { $0.kind == .date }, "po ręcznej zmianie daty nie wskazujemy starego źródła")

    // Zapis z wersji 1.2 (bez pola marks) musi się otworzyć.
    let old = #"{"version":1,"startAt":3,"items":[{"path":"\#(f1.path)","pageIndex":0,"pageCount":1,"orientation":1,"title":"Stary opis","dateText":"","detail":"","reasons":[],"reviewed":true,"fromAI":false,"edited":["title"],"analyzed":true}]}"#
    try! Data(old.utf8).write(to: legacy)
    let m4 = AppModel(store: CaseStore(state))
    check(!fm.fileExists(atPath: legacy.path) && m4.cases.count == 2, "stara lista staje się sprawą obok istniejącej", "\(m4.cases.count)")
    check(m4.items.first?.title == "Stary opis" && m4.startAt == 3, "zapis z 1.2 otwiera się w 1.3")
    await idle(m4)

    // Uszkodzony plik sesji nie może wywrócić programu ani zostać po cichu nadpisany.
    let broken = CaseStore(state)
    try! Data("{zepsute".utf8).write(to: broken.url(m4.caseID)); broken.lastID = m4.caseID
    let m3 = AppModel(store: broken)
    let backups = (try? fm.contentsOfDirectory(atPath: state.appendingPathComponent("sprawy").path))?.filter { $0.contains("uszkodzona") } ?? []
    check(m3.items.isEmpty && backups.count == 1, "uszkodzona sesja odłożona na bok", "\(backups)")

    // Sprawy: nowa niczego nie kasuje, powrót przywraca, pusta bez nazwy znika.
    let cs = CaseStore(dir.appendingPathComponent("sprawy-test"))
    let q = AppModel(store: cs); q.undoOverride = undo
    q.caseName = "Kowalski p. Meblex"; q.add([f1, f2]); await idle(q)
    let first = q.caseID
    q.newCase()
    check(q.items.isEmpty && q.caseName.isEmpty && q.cases.map(\.name) == ["Kowalski p. Meblex"], "nowa sprawa zostawia poprzednią")
    q.add([f3])
    q.openCase(first)   // w trakcie odczytu
    check(q.items.count == 2 && q.caseName == "Kowalski p. Meblex" && q.cases.count == 2, "powrót do sprawy", "\(q.cases)")
    await idle(q)
    let other = q.cases.first { $0.id != first }!.id
    q.openCase(other); await idle(q)
    check(q.items.count == 1 && q.items[0].title.hasPrefix("Aneks"), "przerwany odczyt rusza po powrocie", q.items.first?.title ?? "")
    q.newCase(); q.saveSession(); q.openCase(first)
    check(q.cases.count == 2, "pusta sprawa bez nazwy nie zostaje na liście")
    await idle(q)
    let before = cs.list().first { $0.id == first }!.modified
    q.saveSession()
    check(cs.list().first { $0.id == first }!.modified == before, "samo otwarcie nie zmienia daty sprawy")

    await exportTests(dir, q)
}

@main
struct Testy {
    static func main() {
        _ = NSApplication.shared
        Task { @MainActor in
            coreTests()
            textPDFMarks()
            await modelTests()
            print(failures == 0 ? "✓ Wszystkie testy przeszły (\(passed))" : "✗ Nie przeszło \(failures) z \(passed + failures)")
            exit(failures == 0 ? 0 : 1)
        }
        NSApplication.shared.run()
    }
}
