// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReviewKit
import SwiftUI

/// Réglages → Révisions : rythme, paquets, modèle, contenu, AnkiMobile, export, médias.
struct ReviewSettingsView: View {
    @EnvironmentObject private var review: ReviewModel
    @State private var newDeckName = ""
    @State private var askingDeck = false
    @State private var exportURL: URL?
    @State private var message: String?

    var body: some View {
        ThemedForm {
            Section {
                Stepper("Nouvelles cartes par jour : \(review.settings.newCardsPerDay)",
                        value: $review.settings.newCardsPerDay, in: 0...200, step: 5)
                Stepper("Nouveaux points de grammaire par jour : \(review.settings.newGrammarPerDay)",
                        value: $review.settings.newGrammarPerDay, in: 0...20)
                Stepper("Révisions max par jour : \(review.settings.maximumReviewsPerDay)",
                        value: $review.settings.maximumReviewsPerDay, in: 10...2000, step: 10)
                VStack(alignment: .leading) {
                    Text("Rétention visée : \(Int((review.settings.retention * 100).rounded())) %")
                    Slider(value: $review.settings.retention, in: 0.80...0.97, step: 0.01)
                }
                Picker("La journée commence à", selection: $review.settings.dayStartHour) {
                    ForEach(0..<13) { h in Text("\(h) h").tag(h) }
                }
                Toggle("Écrire les mots bien retenus", isOn: $review.settings.asksWriting)
            } header: {
                Text("Rythme")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Rétention : chance de te souvenir d'une carte le jour où elle revient. Plus haut = plus de révisions. 90 % est un bon choix.")
                    Text("La question d'une carte change quand tu la retiens mieux : le sens, puis la lecture après une semaine, puis l'écriture après un mois. Une carte oubliée revient au sens.")
                }
            }

            Section("Paquets") {
                Picker("Paquet des nouvelles cartes", selection: Binding(
                    get: { review.defaultDeckId }, set: { review.settings.defaultDeckId = $0 })) {
                    ForEach(review.decks) { deck in Text(deck.name).tag(deck.id) }
                }
                Button { newDeckName = ""; askingDeck = true } label: { Label("Nouveau paquet", systemImage: "plus") }
            }

            Section {
                if let template = review.defaultTemplate {
                    NavigationLink("Modèle « \(template.name) »") { TemplateEditorView(template: template) }
                }
                Toggle("Image de la ligne du manuel", isOn: $review.settings.includeImage)
                Toggle("Prononciation (audio)", isOn: $review.settings.includeAudio)
            } header: {
                Text("Cartes créées")
            } footer: {
                Text("Le modèle sert à « Plus » et à Anki. Si tu le modifies, tes cartes s'affichent telles que tu les as dessinées. L'audio vient des sources réglées dans Dictionnaires.")
            }

            Section {
                Toggle("Envoyer aussi vers AnkiMobile", isOn: $review.settings.sendToAnkiMobile)
                if review.settings.sendToAnkiMobile {
                    TextField("Paquet dans Anki", text: $review.settings.ankiMobileDeck)
                    TextField("Type de note dans Anki", text: $review.settings.ankiMobileNoteType)
                }
            } header: {
                Text("AnkiMobile")
            } footer: {
                Text("Le type de note doit exister dans Anki avec les mêmes noms de champs (Mot, Lecture, Sens…). Texte seulement : AnkiMobile ne reçoit pas les images ni les sons par ce chemin.")
            }

            Section {
                Button { export(apkg: true) } label: { Label("Créer un paquet Anki (.apkg)", systemImage: "shippingbox") }
                if let grammarTemplate { Button { export(apkg: true, grammarTemplate) } label: { Label("Créer un paquet Anki de la grammaire", systemImage: "puzzlepiece") } }
                Button { export(apkg: false) } label: { Label("Créer un fichier CSV", systemImage: "tablecells") }
                if let exportURL {
                    Label("Fichier prêt : \(exportURL.lastPathComponent)", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    ExportButton(files: [exportURL]) {
                        Label("Enregistrer ou envoyer le fichier", systemImage: "square.and.arrow.up").font(.headline)
                    }
                }
            } header: {
                Text("Exporter vers Anki")
            } footer: {
                Text("Les cartes arrivent comme neuves dans Anki : l'historique de révision ne suit pas.")
            }

            Section {
                Button("Nettoyer les médias inutilisés") {
                    let n: Int
                    do { n = try review.store.removeUnusedMedia() } catch {
                        Diagnostics.failure("cartes_medias_nettoyage", zone: .cartes, error: error, documentId: nil)
                        message = String(localized: "Nettoyage impossible : \(error.localizedDescription)")
                        return
                    }
                    message = n == 0 ? String(localized: "Aucun fichier inutile.") : String(localized: "\(n) fichier\(n > 1 ? "s" : "") supprimé\(n > 1 ? "s" : "").")
                }
            } footer: {
                Text("Supprime les images et sons que plus aucune carte n'utilise.")
            }
        }
        .navigationTitle("Cartes de révision")
        .appAlert("Nouveau paquet", isPresented: $askingDeck) {
            TextField("Nom", text: $newDeckName)
            Button("Annuler", role: .cancel) {}
            Button("Créer") {
                let name = newDeckName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                do {
                    // Demandé à la base : la liste affichée peut dater.
                    guard try !review.store.decks().contains(where: { $0.name == name }) else {
                        message = String(localized: "Un paquet porte déjà ce nom.")
                        return
                    }
                    review.settings.defaultDeckId = try review.store.addDeck(named: name).id
                    review.refresh()
                } catch {
                    Diagnostics.failure("cartes_paquet_creation", zone: .cartes, error: error, documentId: nil)
                    message = String(localized: "Paquet non créé : \(error.localizedDescription)")
                }
            }
        }
        .appAlert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    /// Présent dès la première carte de grammaire.
    private var grammarTemplate: NoteTemplate? { review.templates.first { $0.fieldNames == NoteTemplate.japaneseGrammar.fieldNames } }

    private func export(apkg: Bool, _ chosen: NoteTemplate? = nil) {
        guard let template = chosen ?? review.defaultTemplate, let templateId = template.id else { return }
        let deckName = review.decks.first { $0.id == review.defaultDeckId }?.name ?? "Kyōkasho"
        let cards: [StudyCard]
        do { cards = try review.store.cards(limit: 1_000_000).filter { $0.templateId == templateId } } catch {
            Diagnostics.failure("cartes_export_lecture", zone: .cartes, error: error, documentId: nil)
            message = String(localized: "Cartes illisibles pour le moment : \(error.localizedDescription)")
            return
        }
        guard !cards.isEmpty else { message = String(localized: "Aucune carte à exporter."); return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Export", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("Kyokasho.\(apkg ? "apkg" : "csv")")
        do {
            if apkg {
                try AnkiExport.apkg(cards: cards, template: template, deckName: deckName,
                                    mediaRoot: review.store.mediaRoot, to: url)
            } else {
                try? FileManager.default.removeItem(at: url)
                try AnkiExport.csv(cards: cards, template: template, deckName: deckName)
                    .write(to: url, atomically: true, encoding: .utf8)
            }
            exportURL = url
        } catch {
            message = String(localized: "Export impossible : \(error.localizedDescription)")
        }
    }
}

/// Éditeur du modèle : recto, verso, CSS, aperçu en direct sur une vraie carte (ou un exemple).
struct TemplateEditorView: View {
    @EnvironmentObject private var review: ReviewModel
    @EnvironmentObject private var dictionary: DictionaryModel
    @Environment(\.dismiss) private var dismiss
    @State var template: NoteTemplate
    @State private var side = 0
    @State private var showBack = false
    @State private var saveError: String?

    private var sample: [String: String] {
        if let id = template.id, let card = (try? review.store.cards(limit: 50))?.first(where: { $0.templateId == id }) {
            return card.fields
        }
        return ["Mot": "食べる", "Lecture": "たべる", "Furigana": "食[た]べる", "Sens": "<ol><li>manger</li></ol>",
                "Phrase": "パンを<b>食べた</b>。", "Accent": "[2]", "Source": String(localized: "Exemple · p. 1")]
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 8) {
                Picker("", selection: $side) {
                    Text("Recto").tag(0); Text("Verso").tag(1); Text("CSS").tag(2)
                }
                .pickerStyle(.segmented)
                TextEditor(text: side == 0 ? $template.front : side == 1 ? $template.back : $template.css)
                    .font(Atelier.font(14, design: .monospaced))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: Atelier.corner(10)))
                if let error = template.validationError ?? saveError {
                    Label(error, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text(String(localized: "Champs : ") + template.fieldNames.map { "{{\($0)}}" }.joined(separator: " "))
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding()
            VStack(spacing: 8) {
                Toggle("Aperçu du verso", isOn: $showBack)
                let sides = template.render(sample, voiced: showBack ? dictionary.voicedWord(sample) : nil)
                CardWebView(html: CardHTML.page(css: template.css, body: showBack ? sides.back : sides.front),
                            mediaRoot: review.store.mediaRoot)
                    .clipShape(RoundedRectangle(cornerRadius: Atelier.corner(10)))
            }
            .padding()
        }
        .navigationTitle(template.name)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Enregistrer") {
                    do {
                        _ = try review.store.save(template)
                        review.refresh()
                        dismiss()
                    } catch {
                        Diagnostics.failure("carte_modele_ecriture", zone: .cartes, error: error, documentId: nil)
                        saveError = String(localized: "Modèle non enregistré : \(error.localizedDescription)")
                    }
                }
                .disabled(template.validationError != nil)
            }
        }
    }
}
