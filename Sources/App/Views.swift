import SwiftUI
import UniformTypeIdentifiers

// MARK: - Kolory

extension Color {
    /// Systemowy pomarańczowy jest na jasnym tle nieczytelny jako tekst (ok. 2,6:1), stąd ciemniejszy odcień.
    static let warningText = dynamic(light: NSColor(srgbRed: 0.64, green: 0.29, blue: 0, alpha: 1), dark: .systemOrange)
    /// Tekst drugorzędny z kontrastem co najmniej 4,5:1 także w małym rozmiarze.
    static let quietText = dynamic(light: NSColor(white: 0.36, alpha: 1), dark: NSColor(white: 0.70, alpha: 1))
    static let titleMark = Color(nsColor: .systemBlue)
    static let dateMark = Color(nsColor: .systemPurple)

    private static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light })
    }
}

// MARK: - Okno

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    // @State to w SDK macOS 27 makro dostępne tylko z Xcode — używamy typu State wprost.
    private let dropState = State(initialValue: false)
    private var dropTargeted: Bool { dropState.wrappedValue }

    var body: some View {
        Group {
            if model.items.isEmpty {
                EmptyStateView(targeted: dropTargeted)
            } else {
                NavigationView {
                    SidebarView()
                    DetailArea()
                }
            }
        }
        .frame(minWidth: 900, minHeight: 580)
        .onDrop(of: [UTType.fileURL], isTargeted: dropState.projectedValue) { providers in
            model.handleDrop(providers)
            return true
        }
        .overlay(dropOverlay)
        .overlay(alignment: .bottom) { ToastView() }
        .overlay { ExportProgressView() }
        .sheet(isPresented: $model.showExport) { ExportView().environmentObject(model) }
        .background(EmptyView().sheet(isPresented: $model.showCases) { CasesView().environmentObject(model) })
        .toolbar { WindowToolbar() }
        .onAppear {
            // Pliki podane przy uruchomieniu (open -a Załączniki plik.pdf …).
            let paths = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }
            if !paths.isEmpty, !Self.openedArguments {
                Self.openedArguments = true
                model.add(paths.map { URL(fileURLWithPath: $0) })
            }
        }
    }
    private static var openedArguments = false

    @ViewBuilder private var dropOverlay: some View {
        if dropTargeted && !model.items.isEmpty {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.06)))
                .overlay(Label("Upuść, aby dodać do listy", systemImage: "plus.circle.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundColor(.accentColor))
                .padding(10)
                .allowsHitTesting(false)
        }
    }
}

struct WindowToolbar: ToolbarContent {
    @EnvironmentObject var model: AppModel

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button(action: model.openPanel) {
                Label("Dodaj pliki", systemImage: "plus")
            }
            .help("Dodaj skany (⌘O) — możesz też przeciągnąć je na okno")
        }
        ToolbarItem(placement: .principal) {
            Picker("Widok", selection: $model.pane) {
                ForEach(Pane.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 190)
            .disabled(model.items.isEmpty)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Button("Przygotuj załączniki do wysłania…", action: model.beginExport)
                Divider()
                Button("Zapisz listę dla Worda (.docx)…") { model.saveList(word: true) }
                Button("Zapisz listę jako tekst (.txt)…") { model.saveList(word: false) }
                Divider()
                Button("Sortuj według nazw plików", action: model.sortByName)
                Button("Sortuj według dat dokumentów", action: model.sortByDate)
                Divider()
                Button("Opróżnij listę", action: model.clearList)
            } label: {
                Label("Więcej", systemImage: "ellipsis.circle")
            }
            .disabled(model.items.isEmpty)
            .help("Zapis do pliku i porządkowanie listy")

            Button(action: model.copyList) {
                Label("Kopiuj listę", systemImage: "doc.on.clipboard")
                    .labelStyle(.titleAndIcon)
            }
            .disabled(model.items.isEmpty)
            .help("Skopiuj gotową listę załączników do schowka (⇧⌘C)")
        }
    }
}

// MARK: - Pusty stan

struct EmptyStateView: View {
    @EnvironmentObject var model: AppModel
    let targeted: Bool

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: targeted ? "tray.and.arrow.down.fill" : "doc.on.doc")
                .font(.system(size: 46, weight: .light))
                .foregroundColor(targeted ? .accentColor : .secondary)
            VStack(spacing: 8) {
                Text("Przeciągnij tutaj skany załączników")
                    .font(.title2.weight(.semibold))
                Text("PDF, JPG, PNG albo HEIC — pojedyncze pliki lub cały folder. Program odczyta pierwszą stronę każdego dokumentu i zaproponuje opis do listy załączników pozwu.")
                    .multilineTextAlignment(.center)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: 440)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Wybierz pliki…", action: model.openPanel)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
            Label(model.aiMode == .off ? "Skany są odczytywane wyłącznie na tym komputerze."
                                       : "Włączony opis przez AI — pierwsze strony trafią do Claude (Anthropic).",
                  systemImage: model.aiMode == .off ? "lock" : "sparkles")
                .font(.callout)
                .foregroundColor(.secondary)
                .padding(.top, 6)
            RecentCases()
            SkippedNotice().frame(maxWidth: 460)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(targeted ? Color.accentColor : Color.secondary.opacity(0.35),
                              style: StrokeStyle(lineWidth: targeted ? 2 : 1.5, dash: [9, 6]))
                .background(RoundedRectangle(cornerRadius: 16).fill(targeted ? Color.accentColor.opacity(0.05) : .clear))
                .padding(24)
        )
        .animation(.easeOut(duration: 0.15), value: targeted)
    }
}

// MARK: - Lista po lewej

struct SidebarView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollViewReader { proxy in
            List(selection: $model.selectedIDs) {
                ForEach(model.items) { item in
                    AttachmentRow(item: item, number: model.number(of: item.id), line: model.line(for: item))
                        .tag(item.id)
                        .contextMenu { RowMenu(item: item) }
                }
                .onMove(perform: model.move)
            }
            .listStyle(.sidebar)
            .onDeleteCommand(perform: model.removeSelected)
            .onChange(of: model.scrollRequest) { request in
                guard let id = request?.id else { return }
                proxy.scrollTo(id, anchor: .center)
                // Wiersze mają różną wysokość; List zna ją dopiero po ich pokazaniu, więc pierwszy skok bywa niedokładny.
                for delay in [0.1, 0.3] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { CaseHeader() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                SkippedNotice().padding(10)
                SidebarFooter()
            }
        }
        .frame(minWidth: 320, idealWidth: 360)
    }
}

/// Menu kontekstowe: działa na wszystkie zaznaczone, jeśli kliknięto jedną z nich.
struct RowMenu: View {
    @EnvironmentObject var model: AppModel
    let item: Attachment

    var body: some View {
        let many = model.selectedIDs.count > 1 && model.selectedIDs.contains(item.id)
        Button("Oznacz jako sprawdzone") { target(); model.markReviewed() }
        Button("Przenieś na pozycję…") { target(); model.askWhereToMove() }
        if !many {
            Divider()
            Button("Pokaż w Finderze") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Button("Odczytaj ponownie") { model.reanalyze(item.id, page: item.pageIndex) }
        }
        Divider()
        Button(many ? "Usuń z listy (\(model.selectedIDs.count))" : "Usuń z listy") { target(); model.removeSelected() }
    }

    private func target() {
        if !model.selectedIDs.contains(item.id) { model.selection = item.id }
    }
}

struct AttachmentRow: View {
    let item: Attachment
    let number: Int
    let line: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Thumbnail(image: item.thumbnail)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("\(number).")
                        .font(.body.monospacedDigit())
                        .foregroundColor(.quietText)
                    Text(rowText)
                        .foregroundColor(item.title.isEmpty && item.isUnread ? .secondary : .primary)
                        .lineLimit(8)   // pasek boczny domyślnie tnie do jednej linii; sygnatura i kwota muszą być widoczne
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(item.source == .ai ? "\(item.fileName) · opis od AI" : item.fileName)
                    .font(.caption)
                    .foregroundColor(.quietText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)
            StatusMark(item: item)
                .frame(width: 18)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(number). \(rowText)")
        .accessibilityValue(StatusMark.label(item))
        .accessibilityHint("Plik \(item.fileName)")
    }

    private var rowText: String {
        switch item.phase {
        case .waiting where item.title.isEmpty: return "Czeka w kolejce…"
        case .reading where item.title.isEmpty: return "Odczytuję pierwszą stronę…"
        case .failed where !item.hasTitle: return "Nie udało się odczytać pliku"
        default: return line
        }
    }
}

struct Thumbnail: View {
    let image: NSImage?
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3).fill(Color(nsColor: .textBackgroundColor))
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "doc").foregroundColor(.secondary.opacity(0.6))
            }
        }
        .frame(width: 34, height: 46)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
    }
}

struct StatusMark: View {
    let item: Attachment

    static func label(_ item: Attachment) -> String {
        switch item.phase {
        case .waiting: return "Czeka w kolejce"
        case .reading: return "Odczytuję"
        case .asking: return "Pytam AI o opis"
        case .failed where item.needsReview: return "Nie udało się odczytać pliku"
        case .failed, .done, .restoring:
            return item.needsReview ? "Do sprawdzenia" : item.reviewed ? "Sprawdzone" : "Jeszcze niesprawdzone"
        }
    }

    var body: some View {
        Group {
            switch item.phase {
            case .waiting: Image(systemName: "clock").foregroundColor(.quietText)
            case .reading, .asking: ProgressView().controlSize(.small)
            case .failed where item.needsReview: Image(systemName: "xmark.octagon.fill").foregroundColor(.red)
            case .failed, .done, .restoring:
                if item.needsReview {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                } else if item.reviewed {
                    Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                } else {
                    Image(systemName: "circle").foregroundColor(.secondary)
                }
            }
        }
        .font(.system(size: 13))
        .padding(.top, 2)
        .help(Self.label(item))
    }
}

struct SidebarFooter: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                if model.unreadCount > 0 {
                    ProgressView().controlSize(.small)
                    Text("Odczytuję \(model.items.count - model.unreadCount + 1) z \(model.items.count)…")
                        .lineLimit(1)
                } else {
                    Text("\(model.reviewedCount) z \(model.items.count) sprawdzonych")
                        .lineLimit(1)
                        .help("Tyle pozycji potwierdzono przyciskiem „Sprawdzone” (⌘↩)")
                }
                Spacer()
                if model.reviewCount > 0 {
                    Button(action: model.selectNextToReview) {
                        Label("\(model.reviewCount) z ostrzeżeniem", systemImage: "exclamationmark.triangle.fill")
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .buttonStyle(.borderless)
                    .foregroundColor(.warningText)
                    .help("Przejdź do następnej pozycji z ostrzeżeniem (⌘G)")
                }
            }
            .font(.callout)
            .foregroundColor(.quietText)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }
}

// MARK: - Prawa strona

struct DetailArea: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Group {
            if model.pane == .list {
                ListPane()
            } else if let item = model.selected {
                DocumentDetail(item: item)
            } else if model.selectedIDs.count > 1 {
                MultiSelection()
            } else {
                Text("Wybierz załącznik z listy po lewej.")
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 520)
    }
}

struct MultiSelection: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 16) {
            Text("Zaznaczono \(plural(model.selectedIDs.count, "pozycję", "pozycje", "pozycji"))")
                .font(.title3.weight(.semibold))
            HStack(spacing: 10) {
                Button("Oznacz jako sprawdzone", action: model.markReviewed)
                Button("Przenieś na pozycję…", action: model.askWhereToMove)
                Button("Usuń z listy", action: model.removeSelected)
            }
            Text("Pozycje można też przeciągnąć na liście. Zmiany cofa ⌘Z.")
                .font(.callout).foregroundColor(.quietText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DocumentDetail: View {
    @EnvironmentObject var model: AppModel
    let item: Attachment

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                header
                if case let .failed(message) = item.phase {
                    Banner(kind: .error, title: "Nie udało się odczytać pliku", lines: [message]) {
                        VStack(alignment: .trailing, spacing: 6) {
                            Button("Spróbuj ponownie") { model.reanalyze(item.id, page: item.pageIndex) }
                        }
                    }
                } else if item.needsReview {
                    Banner(kind: .warning, title: "Do sprawdzenia", lines: item.hasTitle ? item.reasons : ["Pozycja nie ma opisu."] + item.reasons) { EmptyView() }
                }
                fields
                resultLine
                if let note = item.aiNote {
                    Label(note, systemImage: "exclamationmark.bubble").font(.callout).foregroundColor(.secondary)
                }
            }
            .padding(20)
            Divider()
            PreviewBar(item: item)
            Divider()
            PagePreview(data: item.preview, busy: item.isBusy, marks: model.showMarks ? item.visibleMarks : [],
                        problem: item.fileMissing ? LoadError.missing.localizedDescription + " Opis został zachowany." : nil)
        }
        .id(item.id)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.fileName).font(.headline).lineLimit(1).truncationMode(.middle)
                if item.source == .ai {
                    Label("Opis przygotowała AI — przejrzyj go przed wysłaniem pozwu", systemImage: "sparkles")
                        .font(.caption).foregroundColor(.quietText)
                } else if item.phase == .done {
                    Text(item.pageCount > 1 ? "Opis odczytany ze strony \(item.pageIndex + 1) z \(item.pageCount)" : "Opis odczytany z pierwszej strony")
                        .font(.caption).foregroundColor(.quietText)
                }
            }
            Spacer()
            if item.reviewed && !item.needsReview {
                Label("Sprawdzone", systemImage: "checkmark.circle.fill")
                    .foregroundColor(.green)
                    .fixedSize()
                Button("Następna", action: model.markReviewed)
                    .fixedSize()
                    .help("Przejdź do następnej niesprawdzonej pozycji (⌘↩)")
            } else {
                Button("Sprawdzone", action: model.markReviewed)
                    .buttonStyle(.borderedProminent)
                    .fixedSize()
                    .disabled(item.isUnread)
                    .help("Potwierdź tę pozycję i przejdź do następnej niesprawdzonej (⌘↩)")
            }
            Menu {
                Button("Otwórz plik") { NSWorkspace.shared.open(item.url) }
                Button("Pokaż w Finderze") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                Divider()
                Button("Odczytaj ponownie") { model.reanalyze(item.id, page: item.pageIndex) }
                if model.hasAPIKey {
                    Button("Opisz przez AI") { model.reanalyze(item.id, withAI: true) }
                }
                Divider()
                Button("Przesuń wyżej") { model.moveSelected(by: -1) }
                Button("Przesuń niżej") { model.moveSelected(by: 1) }
                Button("Przenieś na pozycję…", action: model.askWhereToMove)
                if item.reviewed { Button("Oznacz jako niesprawdzone", action: model.unmarkReviewed) }
                Divider()
                Button("Usuń z listy") { model.remove(item.id) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Więcej działań")
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 10) {
            FieldRow(label: "Opis", marker: hasMark(.title) ? .titleMark : nil) {
                TextField("np. Umowa najmu lokalu mieszkalnego", text: model.binding(item.id, \.title))
                    .accessibilityLabel("Opis")
                    .textFieldStyle(.roundedBorder)
            }
            FieldRow(label: "Data", marker: hasMark(.date) ? .dateMark : nil) {
                HStack(spacing: 10) {
                    TextField("dd.mm.rrrr", text: model.binding(item.id, \.dateText))
                        .accessibilityLabel("Data")
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 130)
                    DateHint(text: item.dateText, style: model.dateStyle)
                }
            }
            FieldRow(label: "Dopisek") {
                TextField("np. Rep. A nr 1234/2019 albo sygn. akt I C 12/24", text: model.binding(item.id, \.detail))
                    .accessibilityLabel("Dopisek")
                    .textFieldStyle(.roundedBorder)
            }
        }
    }

    private func hasMark(_ kind: SourceMark.Kind) -> Bool {
        model.showMarks && item.visibleMarks.contains { $0.kind == kind }
    }

    private var resultLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("W pozwie")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)
                .frame(width: 64, alignment: .trailing)
            Text(model.numbering.prefix(model.number(of: item.id)) + model.line(for: item))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.045)))
        }
    }
}

struct FieldRow<Content: View>: View {
    let label: String
    /// Kolor ramki na podglądzie, z której pochodzi wartość pola.
    var marker: Color?
    @ViewBuilder let content: Content
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            HStack(spacing: 5) {
                if let marker {
                    RoundedRectangle(cornerRadius: 2).strokeBorder(marker, lineWidth: 2)
                        .frame(width: 9, height: 9)
                        .help("Miejsce na skanie zaznaczono tym kolorem")
                        .accessibilityHidden(true)
                }
                Text(label).foregroundColor(.quietText)
            }
            .frame(width: 64, alignment: .trailing)
            content
        }
    }
}

struct DateHint: View {
    let text: String
    let style: DateStyle
    var body: some View {
        Group {
            if text.trimmed.isEmpty {
                Text("bez daty — w liście pojawi się sam opis")
            } else if let d = PLDate.parseUser(text) {
                Text("→ z dnia \(PLDate.format(d, style: style))")
            } else {
                Text("nie rozpoznaję daty — trafi do listy dosłownie")
                    .foregroundColor(.warningText)
            }
        }
        .font(.callout)
        .foregroundColor(.quietText)
        .lineLimit(1)
    }
}

struct Banner<Actions: View>: View {
    enum Kind { case warning, error }
    let kind: Kind
    let title: String
    let lines: [String]
    @ViewBuilder let actions: Actions

    var body: some View {
        let tint: Color = kind == .warning ? .orange : .red
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: kind == .warning ? "exclamationmark.triangle.fill" : "xmark.octagon.fill")
                .foregroundColor(tint)
                .font(.system(size: 15))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.semibold)
                ForEach(lines, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            actions
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(tint.opacity(0.25), lineWidth: 1))
    }
}

/// Pasek nad skanem: strony, zaznaczenia źródła i powiększenie.
struct PreviewBar: View {
    @EnvironmentObject var model: AppModel
    let item: Attachment

    var body: some View {
        HStack(spacing: 12) {
            if item.pageCount > 1 {
                HStack(spacing: 6) {
                    Button { model.showPage(item.id, item.viewedPage - 1) } label: { Image(systemName: "chevron.left") }
                        .disabled(item.viewedPage == 0)
                        .accessibilityLabel("Poprzednia strona")
                    Text("Strona \(item.viewedPage + 1) z \(item.pageCount)").monospacedDigit()
                    Button { model.showPage(item.id, item.viewedPage + 1) } label: { Image(systemName: "chevron.right") }
                        .disabled(item.viewedPage + 1 >= item.pageCount)
                        .accessibilityLabel("Następna strona")
                }
                .fixedSize()
                .help("Przeglądanie stron nie zmienia opisu")
                if item.viewedPage != item.pageIndex {
                    Button("Odczytaj tę stronę") { model.reanalyze(item.id, page: item.viewedPage) }
                        .fixedSize()
                        .disabled(item.isBusy)
                        .help("Zastąpi obecny opis odczytanym z tej strony (można cofnąć: ⌘Z)")
                }
            }
            Spacer(minLength: 0)
            if !item.visibleMarks.isEmpty {
                Toggle("Pokaż źródło", isOn: $model.showMarks)
                    .toggleStyle(.checkbox)
                    .fixedSize()
                    .help("Zaznacza na skanie, skąd program wziął opis i datę")
            }
            HStack(spacing: 4) {
                Button { model.zoom(by: -0.5) } label: { Image(systemName: "minus.magnifyingglass") }
                    .disabled(model.zoom <= AppModel.zoomRange.lowerBound)
                    .accessibilityLabel("Pomniejsz")
                Button("\(Int((model.zoom * 100).rounded()))%") { model.zoom = 1 }
                    .monospacedDigit()
                    .frame(width: 58)
                    .help("Dopasuj do szerokości (⌘0)")
                    .accessibilityLabel("Powiększenie \(Int((model.zoom * 100).rounded())) procent, dopasuj")
                Button { model.zoom(by: 0.5) } label: { Image(systemName: "plus.magnifyingglass") }
                    .disabled(model.zoom >= AppModel.zoomRange.upperBound)
                    .accessibilityLabel("Powiększ")
            }
            .fixedSize()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 7)
        .disabled(item.preview == nil)
    }
}

struct PagePreview: View {
    @EnvironmentObject var model: AppModel
    let data: Data?
    let busy: Bool
    var marks: [SourceMark] = []
    var problem: String?
    // @State to w SDK macOS 27 makro dostępne tylko z Xcode — używamy typu State wprost.
    private let imageState = State<NSImage?>(initialValue: nil)
    private var image: NSImage? { imageState.wrappedValue }
    private let pinchBase = State<CGFloat?>(initialValue: nil)

    init(data: Data?, busy: Bool, marks: [SourceMark] = [], problem: String? = nil) {
        self.data = data; self.busy = busy; self.marks = marks; self.problem = problem
    }

    var body: some View {
        ZStack {
            Color(nsColor: .underPageBackgroundColor)
            if let image {
                GeometryReader { geo in
                    ScrollViewReader { proxy in
                        ScrollView(model.zoom > 1 ? [.horizontal, .vertical] : .vertical) {
                            let width = max(200, min(760, geo.size.width - 48)) * model.zoom
                            let height = width * image.size.height / max(image.size.width, 1)
                            Image(nsImage: image)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: width, height: height)
                                .overlay(alignment: .topLeading) { markOverlay(width, height) }
                                .shadow(color: .black.opacity(0.18), radius: 6, x: 0, y: 2)
                                .padding(24)
                                .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .top)
                                .id("strona")
                                .accessibilityElement()
                                .accessibilityLabel("Podgląd strony dokumentu")
                        }
                        // Nowsze macOS wsuwają przewijaną treść pod pasek boczny, jeśli się z nim styka.
                        .padding(.leading, 1)
                        .clipped()
                        // Po powiększeniu zaczynamy od lewego górnego rogu, gdzie zwykle są tytuł i strony.
                        .onAppear { DispatchQueue.main.async { proxy.scrollTo("strona", anchor: .topLeading) } }
                        .onChange(of: model.zoom > 1) { _ in
                            DispatchQueue.main.async { proxy.scrollTo("strona", anchor: .topLeading) }
                        }
                        .gesture(MagnificationGesture()
                            .onChanged { value in
                                let base = pinchBase.wrappedValue ?? model.zoom
                                pinchBase.wrappedValue = base
                                model.setZoom(base * value)
                            }
                            .onEnded { _ in pinchBase.wrappedValue = nil })
                    }
                }
            } else if busy {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Odczytuję dokument…").foregroundColor(.quietText)
                }
            } else {
                Text(problem ?? "Brak podglądu")
                    .foregroundColor(.quietText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }
        }
        .onAppear { imageState.wrappedValue = data.flatMap(NSImage.init(data:)) }
        .onChange(of: data) { imageState.wrappedValue = $0.flatMap(NSImage.init(data:)) }
    }

    @ViewBuilder private func markOverlay(_ width: CGFloat, _ height: CGFloat) -> some View {
        // Bez jawnego ZStack ramki wyśrodkowałyby się względem siebie i data wskazywałaby złe miejsce.
        ZStack(alignment: .topLeading) {
            ForEach(marks, id: \.kind) { m in
                let color: Color = m.kind == .title ? .titleMark : .dateMark
                let pad: CGFloat = 5
                RoundedRectangle(cornerRadius: 4)
                    .fill(color.opacity(0.10))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(color, lineWidth: 2))
                    .frame(width: m.width * width + pad * 2, height: m.height * height + pad * 2)
                    .offset(x: m.x * width - pad, y: m.y * height - pad)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Gotowa lista

struct ListPane: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 20) {
                Form {
                    Picker("Numeracja:", selection: $model.numbering) {
                        ForEach(Numbering.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Daty:", selection: $model.dateStyle) {
                        ForEach(DateStyle.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Końce linii:", selection: $model.ending) {
                        ForEach(LineEnding.allCases) { Text($0.label).tag($0) }
                    }
                }
                .frame(width: 300)
                VStack(alignment: .leading, spacing: 7) {
                    Stepper("Pierwszy numer: \(model.startAt)", value: $model.startAt, in: 1...500)
                    Toggle("Nagłówek „Załączniki:”", isOn: $model.header)
                    Toggle("Opisy małą literą", isOn: $model.lowercaseStart)
                    Toggle("Numeracja Worda", isOn: $model.copyAsWordList)
                        .help("Skopiowana lista przelicza numery sama po dołożeniu pozycji. Wyłącz, jeśli wolisz wklejać zwykły tekst.")
                }
                .fixedSize()
            }

            if !model.unfinished.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                    Text(model.unfinished.joined(separator: ", ") + ".")
                    if model.reviewCount > 0 {
                        Button("Pokaż", action: model.selectNextToReview).buttonStyle(.link)
                    }
                }
                .font(.callout)
            } else if model.uncheckedCount > 0 {
                HStack(spacing: 8) {
                    Image(systemName: "circle").foregroundColor(.secondary)
                    Text("Jeszcze niesprawdzone: \(plural(model.uncheckedCount, "pozycja", "pozycje", "pozycji")). Program nie zgłosił zastrzeżeń, ale warto porównać je ze skanami.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Przejrzyj", action: model.selectNextUnchecked).buttonStyle(.link)
                }
                .font(.callout)
            }

            ScrollView {
                Text(model.renderedList)
                    .font(.system(size: 13))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))

            HStack {
                Button("Załączniki do wysłania…", action: model.beginExport)
                    .controlSize(.large)
                    .help("Numerowane kopie plików albo jeden PDF")
                Spacer()
                Menu("Zapisz listę") {
                    Button("Dla Worda (.docx)…") { model.saveList(word: true) }
                    Button("Jako tekst (.txt)…") { model.saveList(word: false) }
                }
                .fixedSize()
                Button(action: model.copyList) {
                    Label("Kopiuj listę", systemImage: "doc.on.clipboard")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
        .padding(20)
    }
}

// MARK: - Pominięte pliki

/// Zostaje na ekranie, dopóki użytkownik go nie zamknie: brakujący załącznik nie może zniknąć po cichu.
struct SkippedNotice: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if !model.skipped.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nie dodano: \(plural(model.skipped.count, "plik", "pliki", "plików"))").fontWeight(.semibold)
                    group(.unsupported, "Nieobsługiwany format (zapisz jako PDF)")
                    group(.duplicate, "Już są na liście")
                }
                Spacer(minLength: 4)
                Button { model.skipped = [] } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Zamknij")
            }
            .font(.callout)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.orange.opacity(0.35), lineWidth: 1))
        }
    }

    @ViewBuilder private func group(_ reason: SkippedFile.Reason, _ title: String) -> some View {
        let names = model.skipped.filter { $0.reason == reason }.map(\.name)
        if !names.isEmpty {
            let shown = names.prefix(4).joined(separator: ", ")
            Text("\(title): \(shown)\(names.count > 4 ? " i \(names.count - 4) więcej" : "")")
                .fixedSize(horizontal: false, vertical: true)
                .help(names.joined(separator: "\n"))
        }
    }
}

// MARK: - Komunikat

struct ToastView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if let toast = model.toast {
            Label {
                Text(toast.text)
            } icon: {
                switch toast.kind {
                case .success: Image(systemName: "checkmark.circle.fill")
                case .info: Image(systemName: "info.circle.fill")
                case .error: Image(systemName: "xmark.octagon.fill").foregroundColor(.red)
                }
            }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.15), radius: 8, x: 0, y: 3)
                .padding(.bottom, 22)
                .transition(.opacity.combined(with: .offset(y: 8)))
        }
    }
}
