import SwiftUI

@main
struct ZalacznikiApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel(store: CaseStore(CaseStore.defaultDirectory))

    init() {
        // Ścieżki z wiersza poleceń obsługujemy sami (ContentView.onAppear). Gdyby AppKit
        // potraktował je jako „otwórz dokument", SwiftUI nie utworzyłby głównego okna.
        UserDefaults.standard.register(defaults: ["NSTreatUnknownArgumentsAsOpen": "NO"])
    }

    var body: some Scene {
        WindowGroup("Załączniki") {
            ContentView().environmentObject(model)
        }
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("O aplikacji \(AppInfo.name)", action: AboutWindow.show)
            }
            CommandGroup(replacing: .newItem) {
                Button("Nowa sprawa", action: model.newCase).keyboardShortcut("n")
                Button("Sprawy…") { model.refreshCases(); model.showCases = true }.keyboardShortcut("o", modifiers: [.command, .shift])
                Button("Nazwij sprawę…", action: model.askCaseName)
                Divider()
                Button("Dodaj pliki…", action: model.openPanel).keyboardShortcut("o")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Zapisz listę dla Worda (.docx)…") { model.saveList(word: true) }.keyboardShortcut("s")
                Button("Zapisz listę jako tekst (.txt)…") { model.saveList(word: false) }
                Divider()
                Button("Przygotuj załączniki do wysłania…", action: model.beginExport).keyboardShortcut("e", modifiers: [.command, .shift])
            }
            CommandMenu("Lista") {
                Button("Kopiuj listę", action: model.copyList).keyboardShortcut("c", modifiers: [.command, .shift])
                Divider()
                Button("Oznacz jako sprawdzone", action: model.markReviewed).keyboardShortcut(.return, modifiers: .command)
                Button("Następna z ostrzeżeniem", action: model.selectNextToReview).keyboardShortcut("g")
                Divider()
                Button("Przesuń wyżej") { model.moveSelected(by: -1) }.keyboardShortcut(.upArrow, modifiers: [.command, .option])
                Button("Przesuń niżej") { model.moveSelected(by: 1) }.keyboardShortcut(.downArrow, modifiers: [.command, .option])
                Button("Przenieś na pozycję…", action: model.askWhereToMove).keyboardShortcut("j")
                Divider()
                Button("Sortuj według nazw plików", action: model.sortByName)
                Button("Sortuj według dat dokumentów", action: model.sortByDate)
                Divider()
                Button("Pokaż dokument") { model.pane = .document }.keyboardShortcut("1")
                Button("Pokaż gotową listę") { model.pane = .list }.keyboardShortcut("2")
                Divider()
                Button("Powiększ podgląd") { model.zoom(by: 0.5) }.keyboardShortcut("+")
                Button("Pomniejsz podgląd") { model.zoom(by: -0.5) }.keyboardShortcut("-")
                Button("Dopasuj podgląd") { model.zoom = 1 }.keyboardShortcut("0")
            }
        }
        Settings {
            SettingsView().environmentObject(model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
