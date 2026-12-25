import SwiftUI

/// Arkusz „Przygotuj załączniki": numerowane kopie albo jeden PDF.
struct ExportView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Przygotuj załączniki do wysłania").font(.title3.weight(.semibold))

            Picker("", selection: $model.exportMerged) {
                Text("Osobne pliki z numerami w nazwach").tag(false)
                Text("Jeden PDF ze wszystkimi załącznikami").tag(true)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()

            Group {
                if model.exportMerged {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("Oznaczenie „Załącznik nr…”:", selection: $model.exportStamp) {
                            ForEach(StampPlace.allCases) { Text($0.label).tag($0) }
                        }
                        .frame(maxWidth: 360)
                        Text("Trafia na pierwszą stronę każdego załącznika. PDF ma też spis zakładek, więc łatwo przejść do wybranego.")
                            .foregroundColor(.quietText)
                        if model.signedCount > 0 {
                            Label("\(plural(model.signedCount, "plik ma", "pliki mają", "plików ma")) podpis elektroniczny, którego po połączeniu nie da się zweryfikować. Dołącz je także osobno.",
                                  systemImage: "exclamationmark.triangle.fill")
                                .foregroundColor(.warningText)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("Zamień zdjęcia i skany JPG, PNG, HEIC na PDF", isOn: $model.exportImagesAsPDF)
                        Toggle("Dołącz listę załączników (.docx)", isOn: $model.exportIncludeList)
                        if let first = model.exportItems.first {
                            Text("Przykład: \(first.fileName).pdf")
                                .foregroundColor(.quietText)
                                .lineLimit(2)
                        }
                        Text("Powstanie nowy folder z kopiami. Pliki PDF kopiowane są bez zmian, więc podpisy elektroniczne zostają ważne.")
                            .foregroundColor(.quietText)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 20)

            Spacer(minLength: 0)
            HStack {
                Text("Oryginały zostają nietknięte.").font(.callout).foregroundColor(.quietText)
                Spacer()
                Button("Anuluj") { model.showExport = false }.keyboardShortcut(.cancelAction)
                Button(model.exportMerged ? "Zapisz PDF…" : "Wybierz miejsce…", action: model.startExport)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 520, height: 330)
        .onAppear(perform: model.countSigned)
    }
}

/// Postęp przygotowywania plików; zasłania okno, bo lista nie może się w tym czasie zmieniać.
struct ExportProgressView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let done = model.exportDone {
            ZStack {
                Color.black.opacity(0.25)
                VStack(spacing: 14) {
                    ProgressView(value: Double(done), total: Double(max(model.items.count, 1)))
                        .frame(width: 260)
                    Text("Przygotowuję załącznik \(min(done + 1, model.items.count)) z \(model.items.count)…").monospacedDigit()
                    Button("Przerwij", action: model.cancelExport).keyboardShortcut(.cancelAction)
                }
                .padding(24)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor)))
            }
            .transition(.opacity)
        }
    }
}
