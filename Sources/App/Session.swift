import Foundation

/// Zapis sprawy na dysku: opisy, kolejność i odnośniki do plików.
/// Treści dokumentów (OCR, obrazy) nie zapisujemy — podgląd wczytuje się z oryginału.
struct SavedSession: Codable {
    struct Item: Codable {
        var path: String
        var bookmark: Data?
        var pageIndex: Int
        var pageCount: Int
        var orientation: UInt32
        var title: String
        var dateText: String
        var detail: String
        var reasons: [String]
        var reviewed: Bool
        var fromAI: Bool
        var edited: [String]
        /// false = plik nie był jeszcze odczytany albo odczyt się nie udał — czytamy od nowa.
        var analyzed: Bool
        var marks: [SourceMark]?   // od 1.3
    }
    var version = 1
    var name: String?      // od 2.0
    var modified: Date?    // od 2.0
    var startAt: Int
    var items: [Item]
}

/// Pozycja na liście spraw.
struct CaseInfo: Identifiable, Equatable {
    let id: UUID
    let name: String
    let count: Int
    let reviewed: Int
    let modified: Date

    var title: String { name.isEmpty ? "Sprawa bez nazwy" : name }
    var summary: String {
        count == 0 ? "pusta" : "\(plural(count, "załącznik", "załączniki", "załączników")), \(reviewed == count ? "wszystkie sprawdzone" : "sprawdzono \(reviewed)")"
    }
}

/// Folder ze sprawami: jeden plik JSON na sprawę, czytelny tylko dla właściciela konta.
final class CaseStore {
    let directory: URL
    private var cases: URL { directory.appendingPathComponent("sprawy") }
    private var pointer: URL { directory.appendingPathComponent("ostatnia") }

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Zalaczniki")
    }

    init(_ directory: URL) {
        self.directory = directory
        migrate()
    }

    /// Lista z wersji 1.2–1.3 (`sesja.json`) staje się pierwszą sprawą.
    private func migrate() {
        let old = directory.appendingPathComponent("sesja.json")
        guard FileManager.default.fileExists(atPath: old.path) else { return }
        try? FileManager.default.createDirectory(at: cases, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let id = UUID()
        if (try? FileManager.default.moveItem(at: old, to: url(id))) != nil { lastID = id }
    }

    func url(_ id: UUID) -> URL { cases.appendingPathComponent("\(id.uuidString).json") }

    var lastID: UUID? {
        get { (try? String(contentsOf: pointer, encoding: .utf8)).flatMap { UUID(uuidString: $0.trimmed) } }
        set {
            if let newValue { try? newValue.uuidString.write(to: pointer, atomically: true, encoding: .utf8) }
            else { try? FileManager.default.removeItem(at: pointer) }
        }
    }

    /// Od ostatnio zmienianej.
    func list() -> [CaseInfo] {
        let files = (try? FileManager.default.contentsOfDirectory(at: cases, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.compactMap { f -> CaseInfo? in
            guard f.pathExtension == "json", let id = UUID(uuidString: f.deletingPathExtension().lastPathComponent),
                  let data = try? Data(contentsOf: f), let s = try? JSONDecoder().decode(SavedSession.self, from: data) else { return nil }
            let fileDate = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return CaseInfo(id: id, name: s.name ?? "", count: s.items.count, reviewed: s.items.filter(\.reviewed).count,
                            modified: s.modified ?? fileDate ?? .distantPast)
        }.sorted { $0.modified > $1.modified }
    }

    func load(_ id: UUID) -> SavedSession? {
        guard let data = try? Data(contentsOf: url(id)) else { return nil }
        if let s = try? JSONDecoder().decode(SavedSession.self, from: data) { return s }
        // Nieczytelny plik odkładamy na bok, zamiast go nadpisać.
        try? FileManager.default.moveItem(at: url(id), to: cases.appendingPathComponent("uszkodzona-\(id.uuidString).txt"))
        return nil
    }

    func save(_ session: SavedSession, _ id: UUID) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: cases, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        try encoder.encode(session).write(to: url(id), options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url(id).path)
        lastID = id
    }

    /// Do Kosza, żeby pomyłkę dało się odkręcić.
    func trash(_ id: UUID) throws {
        try FileManager.default.trashItem(at: url(id), resultingItemURL: nil)
        if lastID == id { lastID = nil }
    }

    /// Pusta sprawa bez nazwy nie zaśmieca listy.
    func discard(_ id: UUID) {
        try? FileManager.default.removeItem(at: url(id))
        if lastID == id { lastID = nil }
    }

    /// Zakładka systemowa odnajduje plik także po przeniesieniu albo zmianie nazwy.
    static func resolve(_ item: SavedSession.Item) -> URL {
        var stale = false
        if let b = item.bookmark,
           let u = try? URL(resolvingBookmarkData: b, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale) {
            return u
        }
        return URL(fileURLWithPath: item.path)
    }
}
