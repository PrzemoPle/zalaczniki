import Foundation

/// Zapis bieżącej listy na dysku: opisy, kolejność i odnośniki do plików.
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
    var startAt: Int
    var items: [Item]
}

enum SessionStore {
    static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Zalaczniki/sesja.json")
    }

    static func load(_ url: URL) -> SavedSession? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let s = try? JSONDecoder().decode(SavedSession.self, from: data) { return s }
        // Nieczytelny plik odkładamy na bok, zamiast go nadpisać.
        let backup = url.deletingLastPathComponent().appendingPathComponent("sesja-uszkodzona-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: url, to: backup)
        return nil
    }

    static func save(_ session: SavedSession, to url: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(session).write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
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
