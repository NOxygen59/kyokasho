// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

#if os(iOS) && !targetEnvironment(macCatalyst)
import OCRKit
import SwiftUI

/// Fenêtre OCR (maquette E4.2, validée le 22/12/2026) : ce qui manque, et l'action qui le règle.
struct OCRStateCard<Action: View>: View {
    let icon: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    @ViewBuilder let action: Action

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon).font(.headline).foregroundStyle(Atelier.textPrimary)
            Text(detail).font(.footnote).foregroundStyle(Atelier.textSecondary)
            action
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Atelier.surfaceHigh.opacity(0.6), in: RoundedRectangle(cornerRadius: Atelier.smallRadius, style: .continuous))
    }
}

/// Page lue, mais aucun dictionnaire ne peut répondre. La feuille est hors de la condition : elle reste ouverte quand le
/// premier dictionnaire s'installe.
struct OCRDictionaryCard: View {
    @ObservedObject var dictionary: DictionaryModel
    @State private var catalog = false

    var body: some View {
        VStack(spacing: 0) {
            if dictionary.database == nil {
                Text("Les dictionnaires n'ont pas pu être ouverts. Relance l'app.")
                    .font(.footnote).foregroundStyle(Atelier.textSecondary).frame(maxWidth: .infinity, alignment: .leading)
            } else if !dictionary.hasLookupDictionaries {
                OCRStateCard(icon: "book", title: "Aucun dictionnaire", detail: "Le texte est lu, mais les mots n'ont pas de fiche.") {
                    Button("Choisir un dictionnaire") { catalog = true }
                        .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese))
                }
            }
        }
        .appSheet(isPresented: $catalog) {
            NavigationStack {
                DictionaryCatalogView()
                    .disabled(dictionary.importState != nil)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Terminé") { catalog = false } } }
            }.environmentObject(dictionary)
        }
    }
}

/// Mise en page IA sans traducteur : Qwen3.5-4B, qui sert aussi à traduire un mot et au chat.
struct OCRTranslatorCard: View {
    @ObservedObject private var downloads = ModelDownloads.shared
    private let spec = ModelSpec.qwen35chat4b

    var body: some View {
        OCRStateCard(icon: "character.bubble", title: "Traduction locale absente", detail: "Qwen3.5-4B n'est pas installé.") {
            if let progress = downloads.progress[spec.id] {
                HStack {
                    ProgressView(value: progress)
                    Text(verbatim: "\(Int(progress * 100)) %").font(.caption.monospacedDigit())
                    Button("Annuler", role: .destructive) { downloads.cancel(spec) }.font(.caption)
                }
            } else {
                Button { downloads.start(spec) } label: {
                    Text("Installer · \(ByteCountFormatter.string(fromByteCount: spec.totalSize, countStyle: .file))")
                }
                .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.ai))
            }
            if let error = downloads.errors[spec.id] {
                Text("Échec : \(error)").font(.caption).foregroundStyle(.red)
            }
        }
    }
}
#endif
