// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

#if os(iOS) && !targetEnvironment(macCatalyst)
import DictionaryKit
import SwiftUI

/// Fiche d'un mot touché sans dictionnaire (maquette E4.2, validée le 22/12/2026) : les dictionnaires adaptés avec leur
/// taille, puis le ZIP et le catalogue. Le catalogue et le sélecteur sont présentés par `LookupPopup` : cette vue
/// disparaît dès qu'un dictionnaire répond, et les fermerait avec elle.
struct MissingDictionaryView: View {
    let word: String
    let openCatalog: () -> Void
    let openImporter: () -> Void
    @EnvironmentObject private var model: DictionaryModel
    @ObservedObject private var service = DictionaryCatalogService.shared
    @State private var cancelled = false

    private var entries: [CatalogEntry] {
        let ids = FrenchLookup.isFrenchQuery(word) ? ["wiktionnaire-fr"] : ["jmdict-fr", "jitendex"]
        return ids.compactMap { id in DictionaryCatalog.entries.first { $0.id == id } }
    }
    private var busy: Bool { service.working != nil || model.importState != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if model.database == nil {
                    Text("Les dictionnaires n'ont pas pu être ouverts. Relance l'app.")
                } else {
                    Text("Choisis un dictionnaire pour lire ce mot.")
                    ForEach(entries) { entry in
                        Divider().overlay(Atelier.hairline)
                        row(entry)
                    }
                    Divider().overlay(Atelier.hairline)
                    if let working = service.working, !entries.contains(where: { $0.id == working.id }) {
                        progress(working.phase)
                    }
                    if let state = model.importState {
                        ProgressView(value: state.fraction) { Text(state.fileName).font(.caption).lineLimit(1) }
                        Button("Annuler", role: .destructive) { cancelled = model.lastError == nil; model.cancelImport() }.font(.caption).buttonStyle(.bordered)
                    }
                    if let error = model.lastError {
                        Text("Échec : \(error)").font(.caption).foregroundStyle(.red)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { otherWays }
                        VStack(alignment: .leading, spacing: 10) { otherWays }
                    }
                }
            }
            .foregroundStyle(Atelier.textPrimary)
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
        // Un import annulé finit avec une erreur : ce n'est pas un échec à montrer. Une erreur déjà là reste.
        .onChange(of: model.importState == nil) { finished in
            if finished, cancelled { model.lastError = nil; cancelled = false }
        }
    }

    @ViewBuilder private var otherWays: some View {
        Button("Importer mon ZIP") { model.lastError = nil; openImporter() }.buttonStyle(.bordered).disabled(busy)
        Button("Tout le catalogue", action: openCatalog).buttonStyle(.bordered)
    }

    private func row(_ entry: CatalogEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { label(entry); Spacer(minLength: 0); action(entry) }
                VStack(alignment: .leading, spacing: 8) { label(entry); action(entry) }
            }
            if let working = service.working, working.id == entry.id { progress(working.phase) }
            if let error = service.errors[entry.id] {
                Text("Échec : \(error)").font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func progress(_ phase: DictionaryCatalogService.Phase) -> some View {
        HStack {
            switch phase {
            case .index: ProgressView(); Text("Recherche de la dernière version…").font(.caption)
            case .download(let fraction): ProgressView(value: fraction); Text("Téléchargement").font(.caption)
            case .importing(let fraction): ProgressView(value: fraction); Text("Import").font(.caption)
            }
            Button("Annuler", role: .destructive) { service.cancel() }.font(.caption).buttonStyle(.bordered)
        }
    }

    private func label(_ entry: CatalogEntry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: entry.name).font(.body.weight(.semibold))
            Group {
                switch entry.id {
                case "jmdict-fr": Text("Sens en français")
                case "jitendex": Text("Plus complet, en anglais")
                default: Text("1,2 Go une fois installé")
                }
            }
            .font(.footnote).foregroundStyle(Atelier.textSecondary)
        }
    }

    @ViewBuilder private func action(_ entry: CatalogEntry) -> some View {
        let installed = service.installed(entry, in: model)
        if let installed, !installed.enabled {
            Button("Activer") { model.setEnabled(installed, true) }.buttonStyle(.borderedProminent).disabled(busy)
        } else if installed != nil {
            // Déjà actif, sans ce mot : le retélécharger n'y changerait rien.
            Text("Installé").font(.footnote).foregroundStyle(Atelier.textSecondary)
        } else {
            Button { service.install(entry, model: model) } label: {
                Text("Installer · \(ByteCountFormatter.string(fromByteCount: entry.approxBytes, countStyle: .file))")
            }
            .buttonStyle(.borderedProminent).disabled(busy)
        }
    }
}
#endif
