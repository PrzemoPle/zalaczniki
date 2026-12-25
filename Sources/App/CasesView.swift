import SwiftUI

/// Nazwa bieżącej sprawy i szybkie przełączanie — nad listą załączników.
struct CaseHeader: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            Menu {
                Button("Nowa sprawa", action: model.newCase)
                Button(model.caseName.isEmpty ? "Nazwij sprawę…" : "Zmień nazwę…", action: model.askCaseName)
                let others = model.cases.filter { $0.id != model.caseID }.prefix(8)
                if !others.isEmpty {
                    Divider()
                    ForEach(Array(others)) { c in
                        Button(c.title) { model.openCase(c.id) }
                    }
                }
                Divider()
                Button("Wszystkie sprawy…") { model.refreshCases(); model.showCases = true }
            } label: {
                Label(model.caseTitle, systemImage: "folder")
                    .font(.headline)
                    .lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .help("Bieżąca sprawa — zapisuje się sama")
            .accessibilityLabel("Sprawa: \(model.caseTitle)")
            Divider()
        }
        .background(.bar)
    }
}

/// Ostatnie sprawy na pustym ekranie.
struct RecentCases: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let recent = model.cases.filter { $0.id != model.caseID }.prefix(4)
        if !recent.isEmpty {
            VStack(spacing: 6) {
                Text("Ostatnie sprawy").font(.callout).foregroundColor(.quietText)
                ForEach(Array(recent)) { c in
                    Button { model.openCase(c.id) } label: { Label("\(c.title) · \(c.summary)", systemImage: "folder").lineLimit(1) }
                        .buttonStyle(.link)
                }
                if model.cases.count > 5 {
                    Button("Wszystkie sprawy…") { model.showCases = true }.buttonStyle(.link)
                }
            }
            .frame(maxWidth: 440)
        }
    }
}

struct CasesView: View {
    @EnvironmentObject var model: AppModel
    // @State to w SDK macOS 27 makro dostępne tylko z Xcode — używamy typu State wprost.
    private let query = State(initialValue: "")
    private let picked = State<UUID?>(initialValue: nil)

    private var visible: [CaseInfo] {
        let q = Fold.fold(Fold.sanitize(query.wrappedValue.trimmed))
        return q.isEmpty ? model.cases : model.cases.filter { Fold.fold(Fold.sanitize($0.title)).contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Sprawy").font(.title3.weight(.semibold))
                Spacer()
                TextField("Szukaj po nazwie", text: query.projectedValue)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
            }
            List(selection: picked.projectedValue) {
                ForEach(visible) { c in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.title).fontWeight(c.id == model.caseID ? .semibold : .regular)
                            Text(c.summary + (c.id == model.caseID ? " · otwarta" : "")).font(.caption).foregroundColor(.quietText)
                        }
                        Spacer()
                        Text(c.modified, style: .date).font(.callout).foregroundColor(.quietText)
                    }
                    .padding(.vertical, 3)
                    .tag(c.id)
                    .accessibilityElement(children: .combine)
                }
            }
            .overlay {
                if visible.isEmpty { Text("Nie ma sprawy o takiej nazwie.").foregroundColor(.quietText) }
            }
            HStack {
                Button("Usuń sprawę…") { if let id = picked.wrappedValue { model.askDeleteCase(id) } }
                    .disabled(picked.wrappedValue == nil)
                Spacer()
                Button("Zamknij") { model.showCases = false }.keyboardShortcut(.cancelAction)
                Button("Otwórz") { if let id = picked.wrappedValue { model.openCase(id) } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(picked.wrappedValue == nil)
            }
        }
        .padding(20)
        .frame(width: 540, height: 420)
    }
}
