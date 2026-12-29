// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import StudyKit
import SwiftUI

/// « Ma base » : les manuels lus, les phrases à vérifier, et le kit à garder ou à reprendre d'un autre appareil.
struct StudyBaseView: StudyPage {
    let onOpenPage: (_ book: String, _ page: Int) -> Void

    @EnvironmentObject private var app: AppModel
    @ObservedObject private var library = StudyLibrary.shared
    @State private var position = 0
    /// Phrase en cours de correction : le japonais et sa lecture.
    @State private var edited: (id: String, ja: String, reading: String)?
    @State private var busy = false
    @State private var importing = false
    @State private var shared: SharedFile?
    @State private var removed: StudyBook?
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                NewLayoutRoundButton(icon: "chevron.left", label: String(localized: "Revenir à Étudier")) { library.screen = .study }
                Text("Ma base").font(Atelier.display(24)).foregroundStyle(Atelier.textPrimary)
                Spacer()
                if busy || library.isReading { ProgressView().controlSize(.small) }
                NewLayoutPillButton(icon: "square.and.arrow.down", title: String(localized: "Importer"), selectable: false) { importing = true }.disabled(busy)
                Button("Exporter ma base", action: export).buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese)).disabled(busy || library.shelf.books.isEmpty)
            }
            if let message { Text(verbatim: message).font(Atelier.font(15)).foregroundStyle(Atelier.textPrimary) }
            HStack(alignment: .top, spacing: Atelier.gap) {
                ScrollView { books.padding(22) }.atelierPanel()
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        check
                        kit
                    }
                    .padding(22)
                }
                .atelierPanel()
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zip]) { result in
            // Une feuille fermée sans choix n'est pas une erreur.
            if case .success(let url) = result { add(url) } else if case .failure(let error) = result { message = String(localized: "Import impossible : \(error.localizedDescription)") }
        }
        .appSheet(item: $shared, size: .framed, onDismiss: { shared = nil }) { ExportWindow(files: [$0.url]) }
        .onChange(of: shared?.url) { [shared] url in
            // La feuille a fini de copier le fichier : son dossier temporaire part.
            if url == nil, let old = shared?.url { StudyLibrary.erase(old.deletingLastPathComponent()) }
        }
        .appAlert("Retirer ce manuel de ta base ?", isPresented: Binding(get: { removed != nil }, set: { if !$0 { removed = nil } }), presenting: removed) { book in
            Button("Annuler", role: .cancel) {}
            Button("Retirer", role: .destructive) { remove(book) }
        } message: { book in Text("« \(book.title) » n'est plus dans ta bibliothèque. Ses leçons, ses phrases et tes corrections partent aussi. Tes cartes de révision restent.") }
    }

    // MARK: - Manuels

    private var books: some View {
        let known = library.shelf.books.filter { $0.layout != nil }, unknown = library.unknownLayouts
        return VStack(alignment: .leading, spacing: 0) {
            BundledBaseRow(isFull: true).padding(.bottom, library.bundledState == nil ? 0 : 18)
            Text("Mes manuels").font(Atelier.display(20)).foregroundStyle(Atelier.textPrimary)
            if known.isEmpty { note(String(localized: "Aucun manuel reconnu pour l'instant. Importe un manuel de japonais déjà analysé sur ton Mac, ou lance sa lecture ici.")) }
            ForEach(known) { row($0) }
            if !unknown.isEmpty {
                section(String(localized: "Mise en page inconnue")) {
                    note(String(localized: "Ces livres sont lus, mais leurs leçons ne sont pas reconnues : rien n'est deviné."))
                    ForEach(unknown) { row($0) }
                }
            }
            if library.setAside > 0 || !library.damaged.isEmpty {
                section(String(localized: "Fichiers abîmés")) {
                    if library.setAside > 0 { note(String(localized: "\(library.setAside) fichier(s) abîmé(s) mis de côté, sans rien effacer. Importe ta dernière base exportée pour retrouver tes choix et ton suivi.")) }
                    if !library.damaged.isEmpty { note(String(localized: "\(library.damaged.count) fichier(s) de ta base ne se lisent pas. Ils n'ont pas été effacés. Un manuel encore dans ta bibliothèque est relu tout seul ; sinon, importe ta dernière base exportée.")) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ book: StudyBook) -> some View {
        let isHere = app.documents.contains { $0.id == book.id }, (usable, waiting) = library.shelf.counts[book.id] ?? (0, 0)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: book.title).font(Atelier.font(17, weight: .semibold)).foregroundStyle(Atelier.textPrimary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if !book.level.isEmpty { Text(verbatim: book.level).font(Atelier.font(15, weight: .bold)).foregroundStyle(Atelier.Tint.japanese) }
            }
            if book.layout != nil {
                Text(verbatim: [book.isWordList ? String(localized: "\(book.entries.count) mots") : String(localized: "\(book.lessons.count) leçons"), usable > 0 ? String(localized: "\(usable) phrases sûres") : "", waiting > 0 ? String(localized: "\(waiting) à vérifier") : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Atelier.font(14).monospacedDigit()).foregroundStyle(Atelier.textSecondary)
            } else { Text("\(book.pages.count) pages lues").font(Atelier.font(14).monospacedDigit()).foregroundStyle(Atelier.textSecondary) }
            if !isHere {
                HStack(spacing: 14) {
                    // Un livre fabriqué avec la base (les mots des phrases de grammaire) n'a pas de PDF à chercher.
                    if !book.pages.isEmpty { Text("Pas dans ta bibliothèque").font(Atelier.font(14)).foregroundStyle(Atelier.textSecondary) }
                    link(String(localized: "Retirer")) { removed = book }
                }
            }
        }
        .padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(Atelier.hairline).frame(height: 1) }
    }

    // MARK: - À vérifier

    @ViewBuilder private var check: some View {
        let all = library.shelf.toCheck
        if all.isEmpty {
            Text("À vérifier").font(Atelier.display(20)).foregroundStyle(Atelier.textPrimary)
            note(library.shelf.books.isEmpty ? String(localized: "Rien pour l'instant.") : String(localized: "Tout est vérifié."))
        } else {
            let place = min(position, all.count - 1), entry = all[place], sentence = entry.sentence
            Text("À vérifier · \(place + 1) sur \(all.count)").font(Atelier.display(20).monospacedDigit()).foregroundStyle(Atelier.textPrimary)
            if let edited, edited.id == sentence.id {
                VStack(alignment: .leading, spacing: 8) {
                    field(String(localized: "Phrase"), Binding(get: { edited.ja }, set: { self.edited?.ja = $0 }))
                    field(String(localized: "Lecture"), Binding(get: { edited.reading }, set: { self.edited?.reading = $0 }))
                }
                .padding(.top, 12)
            } else {
                Text(verbatim: sentence.ja).font(.custom("HiraMinProN-W6", size: 23)).lineSpacing(8).foregroundStyle(Atelier.textPrimary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.top, 12)
                if !sentence.reading.isEmpty { Text(verbatim: sentence.reading).font(Atelier.font(16)).foregroundStyle(Atelier.textSecondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.top, 6) }
                if !sentence.translation.isEmpty { Text(verbatim: entry.book.inFrench(sentence.translation)).font(Atelier.font(16)).foregroundStyle(Atelier.textSecondary).fixedSize(horizontal: false, vertical: true).padding(.top, 4) }
            }
            note((sentence.state == .doubtful ? String(localized: "La phrase et sa lecture ne disent pas la même chose.") : String(localized: "Il manque la lecture ou la traduction.")) + " \(app.source(entry.book, page: sentence.page))")
            HStack(spacing: 10) {
                if let edited, edited.id == sentence.id {
                    Button("Enregistrer") { settle(entry, .corrected(ja: edited.ja.trimmingCharacters(in: .whitespacesAndNewlines), reading: edited.reading.trimmingCharacters(in: .whitespacesAndNewlines))) }
                        .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese)).disabled(edited.ja.allSatisfy(\.isWhitespace))
                    NewLayoutPillButton(icon: "xmark", title: String(localized: "Annuler"), selectable: false) { self.edited = nil }
                } else {
                    Button("La phrase est bonne") { settle(entry, .good) }.buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese))
                    NewLayoutPillButton(icon: "pencil", title: String(localized: "Corriger"), selectable: false) { edited = (sentence.id, sentence.ja, sentence.reading) }
                    NewLayoutPillButton(icon: "minus.circle", title: String(localized: "Écarter"), selectable: false) { settle(entry, .rejected) }
                }
            }
            .disabled(busy).padding(.top, 14)
            HStack(spacing: 18) {
                if app.documents.contains(where: { $0.id == entry.book.id }) { link(String(localized: "Ouvrir la p. \(app.pageLabel(sentence.page, of: entry.book.id))")) { onOpenPage(entry.book.id, sentence.page) } }
                if all.count > 1 { link(String(localized: "Plus tard")) { edited = nil; position = (place + 1) % all.count } }
            }
        }
    }

    private func field(_ label: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: label).font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary)
            TextField(label, text: value, axis: .vertical).font(.custom("HiraMinProN-W3", size: 20)).autocorrectionDisabled().textInputAutocapitalization(.never)
                .padding(12).background(Atelier.surfaceHigh, in: RoundedRectangle(cornerRadius: Atelier.corner(12), style: .continuous))
        }
    }

    private var kit: some View {
        section(String(localized: "Le kit")) {
            note(String(localized: "Un dossier par livre, lisible sans l'app : titre et niveau, leçons, phrases avec leur page, tes choix, tes examens. Les PDF n'y sont pas. Il part aussi avec la sauvegarde de ta bibliothèque."))
        }
    }

    // MARK: - Actions

    private func settle(_ entry: (book: StudyBook, sentence: StudySentence), _ verdict: StudyLibrary.Verdict) {
        busy = true
        Task {
            let isSaved = await library.settle(entry.sentence, of: entry.book.id, verdict)
            if isSaved { edited = nil }
            message = isSaved ? nil : String(localized: "Ce choix n'a pas pu être enregistré. Libère un peu de place, puis réessaie.")
            busy = false
        }
    }

    private func remove(_ book: StudyBook) {
        busy = true
        Task {
            message = await library.remove(book.id) ? nil : String(localized: "Ce manuel n'a pas pu être retiré. Réessaie.")
            busy = false
        }
    }

    private func export() {
        busy = true
        message = nil
        Task {
            do { shared = SharedFile(url: try await library.export()) } catch { message = String(localized: "Export impossible : \(error.localizedDescription)") }
            busy = false
        }
    }

    private func add(_ url: URL) {
        busy = true
        message = nil
        Task {
            do {
                let added = try await library.add(url)
                message = String(localized: "\(added.added) manuel(s) ajouté(s), \(added.merged) complété(s), \(added.exams) examen(s) repris.")
                    + (added.unread > 0 ? " " + String(localized: "\(added.unread) examen(s) illisible(s) laissé(s) de côté.") : "")
            } catch { message = String(localized: "Import impossible : \(error.localizedDescription)") }
            busy = false
        }
    }
}
