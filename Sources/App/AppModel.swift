import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

enum AIMode: String, CaseIterable, Identifiable {
    case off, flagged, all
    var id: String { rawValue }
    var label: String {
        switch self {
        case .off: return "Wyłączony — skany nie opuszczają komputera"
        case .flagged: return "Tylko dla pozycji oznaczonych do sprawdzenia"
        case .all: return "Dla wszystkich dokumentów"
        }
    }
}

enum Pane: String, CaseIterable, Identifiable {
    case document, list
    var id: String { rawValue }
    var label: String { self == .document ? "Dokument" : "Gotowa lista" }
}

struct Attachment: Identifiable {
    /// `restoring` = pozycja z poprzedniej sesji; opis już jest, wczytujemy tylko podgląd.
    enum Phase: Equatable { case waiting, reading, asking, restoring, done, failed(String) }
    enum Source { case local, ai }
    enum Field: String { case title, dateText, detail }

    let id = UUID()
    var url: URL
    var bookmark: Data?
    var pageIndex = 0          // strona, z której pochodzi opis
    var viewedPage = 0         // strona widoczna w podglądzie
    var pageCount = 1
    var orientation: CGImagePropertyOrientation = .up
    var phase: Phase = .waiting
    var title = ""
    var dateText = ""
    var detail = ""
    var reasons: [String] = []
    var reviewed = false
    var edited: Set<Field> = []   // pola wpisane ręcznie — odczyt ich nie nadpisuje
    var forceAI = false
    var run = 0                   // numer odczytu; wynik przerwanego odczytu jest pomijany
    var fileMissing = false
    var thumbnail: NSImage?
    var preview: Data?
    var source: Source = .local
    var aiNote: String?
    var marks: [SourceMark] = []

    /// Zaznaczenia, które nadal odpowiadają treści pól: tylko strona źródłowa, bez pól zmienionych ręcznie i opisów AI.
    var visibleMarks: [SourceMark] {
        guard source == .local, viewedPage == pageIndex else { return [] }
        return marks.filter { !edited.contains($0.kind == .title ? .title : .dateText) }
    }

    var fileName: String { url.lastPathComponent }
    var isUnread: Bool { phase == .waiting || phase == .reading || phase == .asking }
    var isBusy: Bool { isUnread || phase == .restoring }
    var hasTitle: Bool { !title.trimmed.isEmpty }
    var isFailed: Bool { if case .failed = phase { return true }; return false }
    var needsReview: Bool {
        if isUnread { return false }
        return !hasTitle || (!reviewed && (isFailed || !reasons.isEmpty))
    }
    var entry: ListEntry { ListEntry(title: title, dateText: dateText, detail: detail, fallbackName: fileName) }
}

/// Plik, którego nie dodano do listy.
struct SkippedFile: Equatable {
    enum Reason { case duplicate, unsupported }
    let name: String
    let reason: Reason
}

struct Toast: Equatable {
    enum Kind { case success, info, error }
    let text: String
    let kind: Kind
}

@MainActor
final class AppModel: ObservableObject {
    @Published var items: [Attachment] = []
    @Published var selectedIDs: Set<UUID> = []
    /// Jedyna zaznaczona pozycja; nil przy braku albo wielu zaznaczonych.
    var selection: UUID? {
        get { selectedIDs.count == 1 ? selectedIDs.first : nil }
        set { selectedIDs = newValue.map { [$0] } ?? [] }
    }
    /// Prośba o pokazanie pozycji na liście — po skoku z klawiatury lub przeniesieniu, nie po kliknięciu.
    struct ScrollRequest: Equatable { let id: UUID; let token = UUID() }
    @Published var scrollRequest: ScrollRequest?
    /// Powiększenie podglądu (1 = szerokość okna), wspólne dla wszystkich dokumentów.
    @Published var zoom: CGFloat = 1
    static let zoomRange: ClosedRange<CGFloat> = 1...4
    @Published var showMarks: Bool { didSet { save(showMarks, "showMarks") } }
    @Published var pane: Pane = .document
    @Published var toast: Toast?
    @Published var skipped: [SkippedFile] = []
    /// Numeracja należy do konkretnej listy, więc nowa lista zaczyna od 1.
    @Published var startAt = 1

    // Ustawienia listy i AI — pamiętane między uruchomieniami.
    @Published var numbering: Numbering { didSet { save(numbering.rawValue, "numbering") } }
    @Published var dateStyle: DateStyle { didSet { save(dateStyle.rawValue, "dateStyle") } }
    @Published var ending: LineEnding { didSet { save(ending.rawValue, "ending") } }
    @Published var header: Bool { didSet { save(header, "header") } }
    @Published var lowercaseStart: Bool { didSet { save(lowercaseStart, "lowercaseStart") } }
    @Published var aiMode: AIMode { didSet { save(aiMode.rawValue, "aiMode") } }
    @Published private(set) var hasAPIKey = Keychain.load() != nil

    private var queue: [UUID] = []
    private var running = 0
    // MacBook Air 2015 ma dwa rdzenie — jeden dokument naraz wystarczy, a okno zostaje płynne.
    private let parallel = ProcessInfo.processInfo.activeProcessorCount >= 6 ? 2 : 1
    private var toastTask: Task<Void, Never>?

    // Sprawy
    @Published private(set) var caseID = UUID()
    @Published var caseName = ""
    @Published private(set) var cases: [CaseInfo] = []
    @Published var showCases = false
    var caseTitle: String { caseName.isEmpty ? "Sprawa bez nazwy" : caseName }

    // Załączniki do wysłania
    @Published var showExport = false
    @Published var exportMerged: Bool { didSet { save(exportMerged, "exportMerged") } }
    @Published var exportImagesAsPDF: Bool { didSet { save(exportImagesAsPDF, "exportImagesAsPDF") } }
    @Published var exportIncludeList: Bool { didSet { save(exportIncludeList, "exportIncludeList") } }
    @Published var exportStamp: StampPlace { didSet { save(exportStamp.rawValue, "exportStamp") } }
    /// Liczba gotowych załączników w trakcie eksportu; nil = nic nie trwa.
    @Published private(set) var exportDone: Int?
    @Published private(set) var signedCount = 0
    private var exportTask: Task<Void, Error>?
    /// Kopiowanie jako lista z automatyczną numeracją (Word) zamiast zwykłego tekstu.
    @Published var copyAsWordList: Bool { didSet { save(copyAsWordList, "copyAsWordList") } }

    private let store: CaseStore?
    private var saver: AnyCancellable?
    private var quitObserver: NSObjectProtocol?
    var undoOverride: UndoManager?   // testy
    private var undo: UndoManager? { undoOverride ?? (NSApp?.mainWindow ?? NSApp?.windows.first { $0.isVisible && $0.canBecomeMain })?.undoManager }

    /// `store` = nil wyłącza zapis (podglądy interfejsu w testach).
    init(store: CaseStore? = nil) {
        self.store = store
        let d = UserDefaults.standard
        numbering = Numbering(rawValue: d.string(forKey: "numbering") ?? "") ?? .dot
        dateStyle = DateStyle(rawValue: d.string(forKey: "dateStyle") ?? "") ?? .words
        ending = LineEnding(rawValue: d.string(forKey: "ending") ?? "") ?? .semicolon
        header = d.object(forKey: "header") as? Bool ?? true
        showMarks = d.object(forKey: "showMarks") as? Bool ?? true
        lowercaseStart = d.bool(forKey: "lowercaseStart")
        aiMode = AIMode(rawValue: d.string(forKey: "aiMode") ?? "") ?? .off
        exportMerged = d.bool(forKey: "exportMerged")
        exportImagesAsPDF = d.object(forKey: "exportImagesAsPDF") as? Bool ?? true
        exportIncludeList = d.object(forKey: "exportIncludeList") as? Bool ?? true
        exportStamp = StampPlace(rawValue: d.string(forKey: "exportStamp") ?? "") ?? .topRight
        copyAsWordList = d.object(forKey: "copyAsWordList") as? Bool ?? true
        guard let store else { return }
        refreshCases()
        if let last = store.lastID ?? cases.first?.id { load(last, welcome: true) }
        saver = objectWillChange
            .debounce(for: .seconds(0.8), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.saveSession() }
        quitObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveSession() }
        }
    }

    private func save(_ value: Any, _ key: String) { UserDefaults.standard.set(value, forKey: key) }

    var options: ListOptions {
        ListOptions(numbering: numbering, dateStyle: dateStyle, ending: ending, startAt: startAt,
                    header: header, lowercaseStart: lowercaseStart)
    }
    var renderedList: String { ListFormatter.render(items.map(\.entry), options: options) }
    var reviewCount: Int { items.filter(\.needsReview).count }
    var busyCount: Int { items.filter(\.isBusy).count }
    var reviewedCount: Int { items.filter { $0.reviewed && !$0.needsReview }.count }
    /// Odczytane bez zastrzeżeń, ale jeszcze niepotwierdzone przez człowieka.
    var uncheckedCount: Int { items.filter { !$0.isUnread && !$0.reviewed && !$0.needsReview }.count }
    var unreadCount: Int { items.filter(\.isUnread).count }

    /// Powody, dla których lista nie jest jeszcze gotowa do wklejenia. Puste = gotowa.
    var unfinished: [String] {
        let empty = items.filter { !$0.isUnread && !$0.hasTitle }.count
        let review = reviewCount - empty
        var out: [String] = []
        if unreadCount > 0 { out.append("\(plural(unreadCount, "plik jest", "pliki są", "plików jest")) jeszcze w trakcie odczytu") }
        if empty > 0 { out.append("\(plural(empty, "pozycja nie ma", "pozycje nie mają", "pozycji nie ma")) opisu") }
        if review > 0 { out.append("\(plural(review, "pozycja czeka", "pozycje czekają", "pozycji czeka")) na sprawdzenie") }
        return out
    }
    var selected: Attachment? { items.first { $0.id == selection } }

    func index(_ id: UUID) -> Int? { items.firstIndex { $0.id == id } }
    func number(of id: UUID) -> Int { (index(id) ?? 0) + startAt }

    func line(for item: Attachment) -> String {
        ListFormatter.describe(item.entry, style: dateStyle, lowercaseStart: lowercaseStart)
    }

    /// Edycja nie gasi ostrzeżenia — robi to dopiero „Sprawdzone".
    func binding(_ id: UUID, _ key: WritableKeyPath<Attachment, String>) -> Binding<String> {
        let field: Attachment.Field = key == \Attachment.title ? .title : key == \Attachment.dateText ? .dateText : .detail
        return Binding(get: { [weak self] in
            self?.items.first { $0.id == id }?[keyPath: key] ?? ""
        }, set: { [weak self] value in
            guard let self, let i = self.index(id), self.items[i][keyPath: key] != value else { return }
            self.items[i][keyPath: key] = value
            self.items[i].edited.insert(field)
        })
    }

    // MARK: - Dodawanie plików

    func openPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.pdf, .image]
        panel.prompt = "Dodaj"
        panel.message = "Wybierz skany załączników albo cały folder."
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func handleDrop(_ providers: [NSItemProvider]) {
        let group = DispatchGroup()
        var urls: [URL] = []
        let lock = NSLock()
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { data, _ in
                if let data = data as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    lock.lock(); urls.append(url); lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in self?.add(urls) }
    }

    func add(_ urls: [URL]) {
        var files: [URL] = []
        for url in urls {
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            if isDir.boolValue {
                let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
                while let f = e?.nextObject() as? URL {
                    if (try? f.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != true { files.append(f) }
                }
            } else {
                files.append(url)
            }
        }
        var known = Set(items.map { $0.url.standardizedFileURL })
        var fresh: [URL] = [], left: [SkippedFile] = []
        for f in files.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
            if !PageLoader.supportedExtensions.contains(f.pathExtension.lowercased()) {
                left.append(SkippedFile(name: f.lastPathComponent, reason: .unsupported))
            } else if !known.insert(f.standardizedFileURL).inserted {
                left.append(SkippedFile(name: f.lastPathComponent, reason: .duplicate))
            } else {
                fresh.append(f)
            }
        }
        skipped = left
        guard !fresh.isEmpty else { return }
        let newItems = fresh.map { Attachment(url: $0) }
        items.append(contentsOf: newItems)
        if selectedIDs.isEmpty { selection = newItems.first?.id }
        queue.append(contentsOf: newItems.map(\.id))
        pump()
    }

    // MARK: - Przetwarzanie

    private func pump() {
        while running < parallel, !queue.isEmpty {
            let id = queue.removeFirst()
            guard index(id) != nil else { continue }
            running += 1
            Task {
                await process(id)
                running -= 1
                pump()
            }
        }
    }

    private struct Analysis {
        var pageCount: Int
        var text: PageText
        var suggestion: Suggestion
        var preview: Data?
        var thumbnail: CGImage
        var bookmark: Data?
        var marks: [SourceMark]
    }

    nonisolated private static func analyze(_ url: URL, page: Int) throws -> Analysis {
        let loaded = try PageLoader.load(url, page: page)
        let text = OCR.fromEmbedded(loaded.embeddedText) ?? OCR.recognize(loaded.image)
        // Skan zeskanowany bokiem pokazujemy (i wysyłamy do AI) już obrócony.
        let page = PageLoader.upright(loaded.image, text.orientation)
        let suggestion = Classifier.classify(text)
        return Analysis(pageCount: loaded.pageCount,
                        text: text,
                        suggestion: suggestion,
                        preview: PageLoader.jpeg(page, maxSide: 1568, quality: 0.75),
                        thumbnail: PageLoader.downscale(page, maxSide: 120),
                        bookmark: try? url.bookmarkData(),
                        marks: SourceMark.find(suggestion, in: text, page: loaded))
    }

    /// Sam obraz strony, bez rozpoznawania.
    nonisolated private static func render(_ url: URL, page: Int, orientation: CGImagePropertyOrientation) throws -> (preview: Data?, thumbnail: CGImage, pageCount: Int) {
        let loaded = try PageLoader.load(url, page: page, maxSide: 1568)
        let image = PageLoader.upright(loaded.image, orientation)
        return (PageLoader.jpeg(image, maxSide: 1568, quality: 0.75), PageLoader.downscale(image, maxSide: 120), loaded.pageCount)
    }

    private static func thumbnail(_ image: CGImage) -> NSImage {
        NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    /// Indeks pozycji, o ile nadal trwa ten sam odczyt (nie cofnięto go ani nie zaczęto nowego).
    private func current(_ id: UUID, _ run: Int) -> Int? {
        guard let i = index(id), items[i].run == run else { return nil }
        return i
    }

    private func process(_ id: UUID) async {
        guard let i = index(id) else { return }
        if items[i].phase == .restoring { return await restorePreview(id) }
        guard items[i].phase == .waiting else { return }
        items[i].phase = .reading
        let url = items[i].url, page = items[i].pageIndex, run = items[i].run
        let result = await Task.detached(priority: .userInitiated) { () -> Result<Analysis, Error> in
            Result { try Self.analyze(url, page: page) }
        }.value

        guard let j = current(id, run) else { return }
        switch result {
        case let .failure(error):
            items[j].phase = .failed(error.localizedDescription)
        case let .success(a):
            let s = a.suggestion
            items[j].pageCount = a.pageCount
            items[j].bookmark = a.bookmark
            items[j].orientation = a.text.orientation
            items[j].fileMissing = false
            items[j].thumbnail = Self.thumbnail(a.thumbnail)
            if items[j].viewedPage == page { items[j].preview = a.preview }
            fill(j, title: s.title, date: s.date.map(PLDate.shortNumeric) ?? "", detail: s.detail)
            items[j].reasons = s.reasons
            items[j].marks = a.marks
            items[j].source = .local
            items[j].aiNote = nil

            let wantsAI = items[j].forceAI || aiMode == .all || (aiMode == .flagged && !s.reasons.isEmpty)
            items[j].forceAI = false
            if wantsAI, let jpeg = a.preview {
                await askAI(id, run: run, jpeg: jpeg, text: a.text.plainText)
            }
            if let k = current(id, run) { items[k].phase = .done }
        }
    }

    /// Wpisuje odczytane wartości tylko w pola, których użytkownik nie zmienił.
    private func fill(_ i: Int, title: String, date: String, detail: String) {
        if !items[i].edited.contains(.title) { items[i].title = title }
        if !items[i].edited.contains(.dateText) { items[i].dateText = date }
        if !items[i].edited.contains(.detail) { items[i].detail = detail }
    }

    private func askAI(_ id: UUID, run: Int, jpeg: Data, text: String) async {
        guard let key = Keychain.load() else {
            if let k = current(id, run) { items[k].aiNote = AIError.noKey.localizedDescription }
            return
        }
        if let k = current(id, run) { items[k].phase = .asking }
        do {
            let ai = try await ClaudeClient.describe(jpeg: jpeg, ocrText: text, apiKey: key)
            guard let k = current(id, run) else { return }
            fill(k, title: ai.opis, date: PLDate.parseUser(ai.data).map(PLDate.shortNumeric) ?? ai.data, detail: ai.dopisek)
            items[k].reasons = ai.pewny ? [] : [ai.uwagi.isEmpty ? "AI nie jest pewna tego opisu." : ai.uwagi]
            items[k].source = .ai
        } catch {
            if let k = current(id, run) { items[k].aiNote = error.localizedDescription }
        }
    }

    /// Pokazuje inną stronę pliku. Opisu nie zmienia.
    func showPage(_ id: UUID, _ page: Int) {
        guard let i = index(id), (0..<items[i].pageCount).contains(page), page != items[i].viewedPage else { return }
        items[i].viewedPage = page
        let url = items[i].url, orientation = items[i].orientation
        Task {
            let r = await Task.detached(priority: .userInitiated) { try? Self.render(url, page: page, orientation: orientation) }.value
            guard let k = index(id), items[k].viewedPage == page else { return }
            if let r { items[k].preview = r.preview } else { show("Nie udało się wczytać tej strony.", .error) }
        }
    }

    /// Nowy odczyt zastępuje opis, także poprawiony ręcznie — dlatego można go cofnąć.
    func reanalyze(_ id: UUID, page: Int? = nil, withAI: Bool = false) {
        guard let i = index(id), !items[i].isBusy else { return }
        let hadWork = !items[i].edited.isEmpty || items[i].reviewed
        registerFieldsUndo(id, "ponownego odczytu")
        if let page { items[i].pageIndex = max(0, min(page, items[i].pageCount - 1)) }
        items[i].viewedPage = items[i].pageIndex
        items[i].edited = []
        items[i].reviewed = false
        items[i].forceAI = withAI
        items[i].run += 1
        items[i].phase = .waiting
        queue.append(id)
        if hadWork { show("Odczytuję opis na nowo. ⌘Z przywróci poprzedni.", .info) }
        pump()
    }

    // MARK: - Cofanie

    private struct Fields {
        var title: String, dateText: String, detail: String
        var reasons: [String], reviewed: Bool, edited: Set<Attachment.Field>
        var source: Attachment.Source, marks: [SourceMark], pageIndex: Int, phase: Attachment.Phase
    }

    private func registerFieldsUndo(_ id: UUID, _ name: String) {
        guard let i = index(id) else { return }
        let a = items[i]
        let old = Fields(title: a.title, dateText: a.dateText, detail: a.detail, reasons: a.reasons, reviewed: a.reviewed,
                         edited: a.edited, source: a.source, marks: a.marks, pageIndex: a.pageIndex, phase: a.isBusy ? .done : a.phase)
        undo?.registerUndo(withTarget: self) { m in
            MainActor.assumeIsolated {
                m.registerFieldsUndo(id, name)
                m.setFields(id, old)
            }
        }
        undo?.setActionName(name)
    }

    private func setFields(_ id: UUID, _ f: Fields) {
        guard let i = index(id) else { return }
        items[i].run += 1   // trwający odczyt nie może nadpisać przywróconego opisu
        items[i].title = f.title; items[i].dateText = f.dateText; items[i].detail = f.detail
        items[i].reasons = f.reasons; items[i].reviewed = f.reviewed; items[i].edited = f.edited
        items[i].source = f.source; items[i].marks = f.marks; items[i].pageIndex = f.pageIndex; items[i].phase = f.phase
        showPage(id, f.pageIndex)
    }

    /// Podmienia całą listę (kolejność, usunięcie, nowa lista) z możliwością cofnięcia.
    /// Opisy zmienione po operacji zostają — cofamy tylko skład i kolejność.
    private func setList(_ new: [Attachment], startAt newStart: Int? = nil, _ name: String) {
        let old = items, oldStart = startAt
        undo?.registerUndo(withTarget: self) { m in
            MainActor.assumeIsolated {
                let live = Dictionary(uniqueKeysWithValues: m.items.map { ($0.id, $0) })
                m.setList(old.map { live[$0.id] ?? $0 }, startAt: oldStart, name)
            }
        }
        undo?.setActionName(name)
        let present = Set(items.map(\.id))
        items = new
        if let newStart { startAt = newStart }
        // Pozycja przywrócona w trakcie odczytu musi zostać odczytana od nowa.
        for i in items.indices where !present.contains(items[i].id) && items[i].isBusy {
            items[i].run += 1
            if items[i].isUnread { items[i].phase = .waiting }
            queue.append(items[i].id)
        }
        let ids = Set(items.map(\.id))
        queue.removeAll { !ids.contains($0) }
        selectedIDs.formIntersection(ids)
        if selectedIDs.isEmpty { selection = items.first?.id }
        pump()
    }

    // MARK: - Porządkowanie

    func move(from source: IndexSet, to destination: Int) {
        var new = items
        new.move(fromOffsets: source, toOffset: destination)
        setList(new, "zmiany kolejności")
    }

    /// Przesuwa zaznaczone o jedno miejsce; przy krawędzi listy blok zostaje w całości.
    func moveSelected(by offset: Int) {
        var new = items
        let picked = new.indices.filter { selectedIDs.contains(new[$0].id) }
        for i in offset < 0 ? picked : picked.reversed() {
            let j = i + offset
            guard new.indices.contains(j), !selectedIDs.contains(new[j].id) else { continue }
            new.swapAt(i, j)
        }
        guard new.map(\.id) != items.map(\.id) else { return }
        setList(new, "zmiany kolejności")
    }

    /// Przenosi zaznaczone jako blok, tak by zaczynał się od podanego numeru załącznika.
    func moveSelected(to number: Int) {
        let picked = items.filter { selectedIDs.contains($0.id) }
        guard !picked.isEmpty else { return }
        var new = items.filter { !selectedIDs.contains($0.id) }
        new.insert(contentsOf: picked, at: max(0, min(number - startAt, new.count)))
        guard new.map(\.id) != items.map(\.id) else { return }
        setList(new, "zmiany kolejności")
        scrollRequest = ScrollRequest(id: picked[0].id)
    }

    func askWhereToMove() {
        guard let first = items.firstIndex(where: { selectedIDs.contains($0.id) }) else { return }
        let last = startAt + items.count - 1
        let alert = NSAlert()
        alert.messageText = selectedIDs.count == 1 ? "Przenieś na pozycję" : "Przenieś \(plural(selectedIDs.count, "pozycję", "pozycje", "pozycji")) na miejsce"
        alert.informativeText = "Podaj numer załącznika od \(startAt) do \(last)."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 80, height: 24))
        field.integerValue = first + startAt
        field.setAccessibilityLabel("Numer załącznika")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Przenieś")
        alert.addButton(withTitle: "Anuluj")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let number = Int(field.stringValue.trimmed), (startAt...last).contains(number) else {
            return show("Nie ma pozycji o takim numerze — podaj liczbę od \(startAt) do \(last).", .error)
        }
        moveSelected(to: number)
    }

    func sortByName() {
        setList(items.sorted { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending }, "sortowania")
    }

    /// Chronologicznie; pozycje bez rozpoznanej daty na końcu, w dotychczasowej kolejności.
    func sortByDate() {
        let keyed = items.enumerated().map { ($0.offset, $0.element, PLDate.parseUser($0.element.dateText)) }
        setList(keyed.sorted { a, b in
            switch (a.2, b.2) {
            case let (x?, y?): return x == y ? a.0 < b.0 : x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.0 < b.0
            }
        }.map(\.1), "sortowania")
    }

    func remove(_ id: UUID) { remove([id]) }
    func removeSelected() { remove(selectedIDs) }

    private func remove(_ ids: Set<UUID>) {
        guard let first = items.firstIndex(where: { ids.contains($0.id) }) else { return }
        let new = items.filter { !ids.contains($0.id) }
        if selectedIDs.subtracting(ids).isEmpty {
            selection = new.isEmpty ? nil : new[min(first, new.count - 1)].id
        }
        setList(new, "usunięcia z listy")
    }

    /// Usuwa wszystkie pozycje z bieżącej sprawy (można cofnąć).
    func clearList() {
        guard !items.isEmpty else { return }
        setList([], startAt: 1, "opróżnienia listy")
        skipped = []
        pane = .document
    }

    // MARK: - Sprawy

    func refreshCases() { cases = store?.list() ?? [] }

    /// Zapisuje bieżącą sprawę i zaczyna pustą.
    func newCase() {
        guard !items.isEmpty || !caseName.isEmpty else { return }
        leaveCase()
        refreshCases()
    }

    func openCase(_ id: UUID) {
        showCases = false
        guard id != caseID else { return }
        leaveCase()
        load(id, welcome: false)
        refreshCases()
    }

    /// Zamyka bieżącą sprawę i ustawia pustą. Trwające odczyty przepadną — po powrocie ruszą od nowa.
    private func leaveCase() {
        if items.isEmpty && caseName.isEmpty { store?.discard(caseID) } else { saveSession() }
        undo?.removeAllActions(withTarget: self)
        queue = []
        items = []; selectedIDs = []; skipped = []
        startAt = 1; caseName = ""; caseID = UUID(); lastSaved = nil
        pane = .document; zoom = 1
        store?.lastID = nil
    }

    func askCaseName() {
        guard let name = ask("Nazwa sprawy", "Na przykład „Kowalski p. Meblex”. Pojawi się w nazwach przygotowanych plików.", caseName, "Zapisz") else { return }
        caseName = name.collapsedSpaces
        saveSession()
        refreshCases()
    }

    func askDeleteCase(_ id: UUID) {
        guard let c = cases.first(where: { $0.id == id }) else { return }
        let alert = NSAlert()
        alert.messageText = "Usunąć sprawę „\(c.title)”?"
        alert.informativeText = "Opisy tej sprawy (\(c.summary)) trafią do Kosza. Skany zostaną tam, gdzie są."
        alert.addButton(withTitle: "Przenieś do Kosza")
        alert.addButton(withTitle: "Anuluj")
        if alert.runModal() == .alertFirstButtonReturn { deleteCase(id) }
    }

    func deleteCase(_ id: UUID) {
        if id == caseID { leaveCase() }
        do { try store?.trash(id) } catch { show("Nie udało się usunąć sprawy: \(error.localizedDescription)", .error) }
        refreshCases()
    }

    private func ask(_ title: String, _ info: String, _ value: String, _ button: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = info
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = value
        field.setAccessibilityLabel(title)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Anuluj")
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue.trimmed : nil
    }

    /// Zatwierdza zaznaczone i prowadzi do następnej niesprawdzonej — także tej bez ostrzeżenia.
    func markReviewed() {
        let picked = items.indices.filter { selectedIDs.contains(items[$0].id) && !items[$0].isUnread }
        guard !picked.isEmpty else { return }
        if let empty = picked.first(where: { !items[$0].hasTitle }) {
            selection = items[empty].id
            pane = .document
            return show("Najpierw wpisz opis tej pozycji.", .error)
        }
        for i in picked { items[i].reviewed = true }
        if !selectNext(where: { !$0.isUnread && (!$0.reviewed || $0.needsReview) }), unreadCount == 0 {
            show("Wszystkie pozycje sprawdzone (\(items.count)). Lista jest gotowa do skopiowania.")
        }
    }

    func unmarkReviewed() {
        for i in items.indices where selectedIDs.contains(items[i].id) { items[i].reviewed = false }
    }

    @discardableResult
    private func selectNext(where match: (Attachment) -> Bool) -> Bool {
        let start = items.lastIndex { selectedIDs.contains($0.id) } ?? -1
        let order = Array(items.indices.dropFirst(start + 1)) + Array(items.indices.prefix(start + 1))
        guard let next = order.first(where: { match(items[$0]) }) else { return false }
        selection = items[next].id
        scrollRequest = ScrollRequest(id: items[next].id)
        pane = .document
        return true
    }

    func setZoom(_ value: CGFloat) { zoom = min(max(value, Self.zoomRange.lowerBound), Self.zoomRange.upperBound) }
    func zoom(by step: CGFloat) { setZoom(((zoom + step) * 2).rounded() / 2) }

    func selectNextUnchecked() { selectNext { !$0.isUnread && !$0.reviewed } }

    func selectNextToReview() { selectNext { $0.needsReview } }

    // MARK: - Eksport

    /// Przed oddaniem niegotowej listy pyta wprost. true = można kontynuować.
    private func confirmUnfinished(_ verb: String) -> Bool {
        let problems = unfinished
        guard !problems.isEmpty else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Lista nie jest jeszcze gotowa"
        alert.informativeText = problems.joined(separator: ",\n").capitalizedFirst + "."
        let canShow = reviewCount > 0
        alert.addButton(withTitle: canShow ? "Pokaż pozycje" : "Poczekam")
        alert.addButton(withTitle: "\(verb) mimo to")
        if canShow { alert.addButton(withTitle: "Anuluj") }
        switch alert.runModal() {
        case .alertSecondButtonReturn: return true
        case .alertFirstButtonReturn: if canShow { selectNextToReview() }; return false
        default: return false
        }
    }

    func copyList() {
        guard !items.isEmpty else { return }
        let ready = unfinished.isEmpty
        guard confirmUnfinished("Kopiuj") else { return }
        NSPasteboard.general.clearContents()
        // Zwykły tekst jest zawsze: wkleja go „Wklej i dopasuj styl" oraz programy bez list.
        if copyAsWordList { NSPasteboard.general.setData(WordList.rtf(items.map(\.entry), options: options), forType: .rtf) }
        NSPasteboard.general.setString(renderedList, forType: .string)
        let count = plural(items.count, "pozycja", "pozycje", "pozycji")
        show(ready ? "Skopiowano listę — \(count)." : "Skopiowano niegotową listę — \(count).", ready ? .success : .info)
    }

    func saveList(word: Bool) {
        guard !items.isEmpty, confirmUnfinished("Zapisz") else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [word ? UTType(filenameExtension: "docx") ?? .data : .plainText]
        panel.nameFieldStringValue = exportName + (word ? ".docx" : ".txt")
        panel.prompt = "Zapisz"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if word { try WordList.docx(items.map(\.entry), options: options).write(to: url, options: .atomic) }
            else { try renderedList.write(to: url, atomically: true, encoding: .utf8) }
            show("Zapisano \(url.lastPathComponent).")
        } catch {
            show("Nie udało się zapisać pliku: \(error.localizedDescription)", .error)
        }
    }

    // MARK: - Załączniki do wysłania

    private var exportName: String { FileNames.clean(caseName.isEmpty ? "Załączniki" : "Załączniki – \(caseName)") }

    var exportItems: [ExportItem] {
        items.enumerated().map { i, a in
            var e = a.entry
            e.detail = ""
            return ExportItem(url: a.url, number: startAt + i, label: ListFormatter.describe(e, style: .numeric).trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: " r.$", with: "", options: .regularExpression))
        }
    }

    func beginExport() {
        guard !items.isEmpty, exportDone == nil else { return }
        guard unreadCount == 0, !items.contains(where: { !$0.hasTitle }) else {
            // Nazwy plików biorą się z opisów, więc tu nie ma drogi „mimo to".
            show("Najpierw uzupełnij listę: " + unfinished.joined(separator: ", ") + ".", .error)
            return selectNextToReview()
        }
        guard confirmUnfinished("Przygotuj") else { return }
        signedCount = 0
        showExport = true
    }

    func countSigned() {
        let urls = items.map(\.url)
        Task {
            signedCount = await Task.detached(priority: .utility) { urls.filter(Exporter.isSigned).count }.value
        }
    }

    func startExport() {
        showExport = false
        // Panel zapisu jest modalny; otwarty od razu zatrzymałby chowanie arkusza.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.chooseDestination() }
    }

    private func chooseDestination() {
        if exportMerged {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.pdf]
            panel.nameFieldStringValue = exportName + ".pdf"
            panel.prompt = "Zapisz"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            if items.contains(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) {
                return show("Ten plik jest jednym z załączników. Wybierz inną nazwę, żeby nie nadpisać oryginału.", .error)
            }
            export(to: url)
        } else {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.prompt = "Utwórz tutaj"
            panel.message = "Wybierz miejsce, w którym powstanie folder „\(exportName)”."
            guard panel.runModal() == .OK, let parent = panel.url else { return }
            export(to: FileNames.free(parent.appendingPathComponent(exportName)))
        }
    }

    func export(to url: URL) {
        let list = exportItems, merged = exportMerged, stamp = exportStamp, title = exportName, images = exportImagesAsPDF
        let docx = exportIncludeList ? WordList.docx(items.map(\.entry), options: options) : nil
        exportDone = 0
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            let step: Exporter.Progress = { n in Task { @MainActor in if self?.exportDone != nil { self?.exportDone = n } } }
            if merged { try Exporter.merge(list, to: url, stamp: stamp, title: title, progress: step) }
            else { try Exporter.copies(list, into: url, imagesAsPDF: images, list: docx, progress: step) }
        }
        exportTask = task
        Task {
            let result = await task.result
            exportDone = nil
            switch result {
            case .success:
                NSWorkspace.shared.activateFileViewerSelecting([url])
                show("Gotowe: \(plural(list.count, "załącznik", "załączniki", "załączników")) w „\(url.lastPathComponent)”.")
            case let .failure(error) where error is CancellationError:
                show("Przerwano. Żaden plik nie został zapisany.", .info)
            case let .failure(error):
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "Nie przygotowano załączników"
                alert.informativeText = error.localizedDescription + "\n\nŻaden plik nie został zapisany."
                alert.runModal()
            }
        }
    }

    func cancelExport() { exportTask?.cancel() }

    // MARK: - Autozapis

    private var saveFailed = false
    private var lastSaved: Data?

    func saveSession() {
        guard let store else { return }
        var saved = SavedSession(name: caseName, startAt: startAt, items: items.map { a in
            SavedSession.Item(path: a.url.path, bookmark: a.bookmark, pageIndex: a.pageIndex, pageCount: a.pageCount,
                              orientation: a.orientation.rawValue, title: a.title, dateText: a.dateText, detail: a.detail,
                              reasons: a.reasons, reviewed: a.reviewed, fromAI: a.source == .ai,
                              edited: a.edited.map(\.rawValue).sorted(), analyzed: a.phase == .done || a.phase == .restoring, marks: a.marks)
        })
        // Samo otwarcie sprawy nie zmienia jej daty; pusta i bez nazwy w ogóle nie powstaje.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let content = try? encoder.encode(saved), content != lastSaved else { return }
        if lastSaved == nil && items.isEmpty && caseName.isEmpty { return }
        saved.modified = Date()
        do {
            try store.save(saved, caseID)
            lastSaved = content
            saveFailed = false
        } catch where !saveFailed {
            saveFailed = true   // mówimy raz, nie przy każdej zmianie
            show("Sprawa nie zapisuje się automatycznie: \(error.localizedDescription)", .error)
        } catch {}
    }

    private func load(_ id: UUID, welcome: Bool) {
        guard let store, var saved = store.load(id) else {
            store?.lastID = nil
            return
        }
        store.lastID = id
        caseID = id
        caseName = saved.name ?? ""
        startAt = max(1, saved.startAt)
        items = saved.items.map { s in
            var a = Attachment(url: CaseStore.resolve(s))
            a.bookmark = s.bookmark
            a.pageIndex = s.pageIndex; a.viewedPage = s.pageIndex; a.pageCount = max(1, s.pageCount)
            a.orientation = CGImagePropertyOrientation(rawValue: s.orientation) ?? .up
            a.title = s.title; a.dateText = s.dateText; a.detail = s.detail
            a.reasons = s.reasons; a.reviewed = s.reviewed
            a.source = s.fromAI ? .ai : .local
            a.edited = Set(s.edited.compactMap(Attachment.Field.init(rawValue:)))
            a.marks = s.marks ?? []
            a.phase = s.analyzed ? .restoring : .waiting
            return a
        }
        saved.modified = nil
        saved.name = caseName
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        lastSaved = try? encoder.encode(saved)
        selection = items.first?.id
        queue = items.map(\.id)
        if welcome && !items.isEmpty { show("Otwarto ostatnią sprawę: \(caseTitle).", .info) }
        pump()
    }

    private func restorePreview(_ id: UUID) async {
        guard let i = index(id) else { return }
        let url = items[i].url, page = items[i].viewedPage, orientation = items[i].orientation, run = items[i].run
        let r = await Task.detached(priority: .utility) { try? Self.render(url, page: page, orientation: orientation) }.value
        guard let k = current(id, run) else { return }
        items[k].phase = .done
        items[k].fileMissing = r == nil
        guard let r else { return }
        items[k].thumbnail = Self.thumbnail(r.thumbnail)
        items[k].pageCount = r.pageCount
        if items[k].viewedPage == page { items[k].preview = r.preview }
    }

    // MARK: - Klucz API

    func saveAPIKey(_ key: String) {
        let k = key.trimmed
        guard !k.isEmpty else { return }
        hasAPIKey = Keychain.save(k)
    }

    func deleteAPIKey() {
        Keychain.delete()
        hasAPIKey = false
    }

    // MARK: - Komunikaty

    func show(_ message: String, _ kind: Toast.Kind = .success) {
        toastTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) { toast = Toast(text: message, kind: kind) }
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: kind == .error ? 7_000_000_000 : 3_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.2)) { self?.toast = nil }
        }
    }
}

/// Polska odmiana liczebników: 1 plik, 2 pliki, 5 plików, 22 pliki, 12 plików.
func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
    let word: String
    if n == 1 { word = one }
    else if (2...4).contains(n % 10) && !(12...14).contains(n % 100) { word = few }
    else { word = many }
    return "\(n) \(word)"
}
