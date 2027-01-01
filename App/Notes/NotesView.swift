// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// « Notes » de l'accueil (PLAN-T4-001, étape E2 ; plan approuvé par NOxygen59 le 11/11/2026), dans la fenêtre de l'app
/// depuis PLAN-FENETRES-APP-001 E4.
///
/// Toutes les notes de tous les livres, groupées par échéance (En retard, Aujourd'hui, Cette semaine, Plus tard, Sans
/// échéance), avec filtres (classeur, étiquette, priorité, livre, texte) et la vue « Archivées » (DEC-T4-D). Toucher une
/// note ouvre son livre à sa page et fait clignoter son ancre.
///
/// Étape E3 (DEC-T4-09 A) : appui long sur une note → « Ranger… » (`NoteSettingsView`) ou archiver ; glisser vers la
/// gauche → archiver / désarchiver ; « Modifier le texte » sans ouvrir le livre (demande du 01/01/2027) ; « Choisir » → sélection multiple, puis échéance, priorité, classeur, étiquette ou
/// archive pour toutes les notes choisies d'un coup (`AppDatabase.apply`, tout ou rien).
///
/// Calcul pur testé : `NoteListing`. Lecture en base hors du fil principal, sans les dessins (`organizedNotes`).
struct NotesView: View {
    @EnvironmentObject private var model: AppModel
    /// Note choisie : l'appelant ouvre son livre, ce qui ferme la fenêtre.
    var onOpen: (PageComment) -> Void = { _ in }
    @State private var notes: [OrganizedNote] = []
    @State private var loadError: String?
    @State private var folders: [NoteFolder] = []
    @State private var tags: [NoteTag] = []
    @State private var filter = NoteListing.Filter()
    @State private var loaded = false
    /// Sélection multiple (E3) : actif quand `selecting`.
    @State private var selecting = false
    @State private var selection = Set<String>()
    /// Volet ouvert dans la fenêtre : à droite de la liste, ou par-dessus si la place manque.
    private enum Pane: Equatable { case settings(noteId: String), due, reminders, groups, filters }
    @State private var pane: Pane?
    @State private var editing: OrganizedNote?
    /// Lecture la plus récente : l'accueil change derrière la fenêtre, une lecture plus ancienne ne l'emporte jamais.
    @State private var reloadSerial = 0
    @State private var chosenDue = NoteSettingsView.defaultDue()
    @State private var actionError: String?

    private var sections: [NoteListing.Section] {
        NoteListing.sections(activeNotes, filter: filter, today: Date(),
                             documentTitles: Dictionary(model.documents.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a }))
    }

    /// Notes des livres de la bibliothèque : un livre mis à la corbeille derrière la fenêtre emporte les siennes aussitôt,
    /// sans attendre la relecture.
    private var activeNotes: [OrganizedNote] {
        let ids = Set(model.documents.map(\.id))
        return notes.filter { ids.contains($0.note.documentId) }
    }

    /// Volet et sélection ne gardent que des notes encore là.
    private func dropMissing() {
        // Livre parti ou sans note : son filtre cacherait toutes les notes, avec « ? » pour titre.
        if loadError == nil, loaded, let id = filter.documentId, !documentsWithNotes.contains(where: { $0.id == id }) { filter.documentId = nil }
        selection.formIntersection(visibleIds)
        if case .settings(let noteId) = pane, !activeNotes.contains(where: { $0.id == noteId }) { pane = nil }
    }

    /// Livres qui ont des notes (filtre « Livre »), par titre.
    private var documentsWithNotes: [LibraryDocument] {
        let ids = Set(notes.map(\.note.documentId))
        return model.documents.filter { ids.contains($0.id) }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 720
            ZStack(alignment: .trailing) {
                VStack(spacing: 0) {
                    bar
                    // `ThemedList` n'a pas de sélection : même règle, posée ici.
                    List(selection: $selection) {
                        Group {
                            Section {
                                Picker("", selection: $filter.archived) {
                                    Text("À faire").tag(false)
                                    Text("Archivées").tag(true)
                                }
                                .pickerStyle(.segmented)
                                // Recette 1.5.7 (4.1) : ce qu'on regarde se lit d'un coup d'œil (combien, quels filtres).
                                if loaded, loadError == nil {
                                    Text(summary).font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary)
                                }
                                if !activeFilters.isEmpty {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 6) {
                                            ForEach(activeFilters, id: \.id) { chip in
                                                Button { chip.clear() } label: {
                                                    Label(chip.label, systemImage: "xmark.circle.fill").font(Atelier.font(12, weight: .medium))
                                                        .padding(.horizontal, 10).padding(.vertical, 5)
                                                        .background(Atelier.Tint.read.opacity(0.15), in: Capsule())
                                                }
                                                .buttonStyle(.plain)
                                                .accessibilityLabel(String(localized: "Retirer le filtre \(chip.label)"))
                                            }
                                        }
                                    }
                                }
                            }
                            if let loadError {
                                // Revue DeepSeek F7 : une lecture en échec n'est jamais présentée comme « aucune note ».
                                Text(String(localized: "Notes illisibles : \(loadError)")).foregroundStyle(.red)
                                Button("Réessayer") { Task { await reload() } }
                            } else if loaded && sections.isEmpty {
                                Text(emptyText).foregroundStyle(Atelier.textSecondary)
                            }
                            if let actionError {
                                Text(actionError).foregroundStyle(.red)
                            }
                            ForEach(sections, id: \.group) { section in
                                Section {
                                    ForEach(section.notes) { item in
                                        noteRow(item)
                                    }
                                } header: {
                                    sectionHeader(section)
                                }
                            }
                        }
                        .listRowBackground(Atelier.surface)
                    }
                    .groupLook(margin: 20)
                    .environment(\.editMode, .constant(selecting ? .active : .inactive))
                    // Revue DeepSeek D-07 F1 : jamais de note choisie qui n'est plus affichée (filtre, onglet, recherche).
                    .onChange(of: filter) { _ in selection.formIntersection(visibleIds) }
                    if selecting {
                        Divider().overlay(Atelier.hairline)
                        HStack(spacing: 18) { selectionBar }.labelStyle(.iconOnly).frame(minHeight: 44).padding(.horizontal, 16)
                    }
                }
                .padding(.trailing, wide && pane != nil ? Self.paneWidth : 0)
                if let pane {
                    paneView(pane)
                        .frame(maxWidth: wide ? Self.paneWidth : .infinity)
                        .overlay(alignment: .leading) { if wide { Rectangle().fill(Atelier.hairline).frame(width: 1) } }
                }
            }
        }
        .background(Atelier.surface)
        // Au premier affichage, puis à chaque livre ajouté, mis à la corbeille ou restauré derrière la fenêtre.
        .task(id: model.documents.map(\.id)) { await reload() }
        .onChange(of: model.documents.map(\.id)) { _ in dropMissing() }
        // Volet fermé ou fenêtre fermée : pastille de l'accueil et rappels programmés à jour.
        .onChange(of: pane) { _ in model.refreshNotesToReview() }
        .onDisappear { model.refreshNotesToReview() }
        .appSheet(item: $editing, size: .compact) { item in
            NoteTextSheet(note: item.note) {
                // Les rappels portent le texte de la note.
                model.refreshNotesToReview()
                await reload()
            }
        }
    }

    private static let paneWidth: CGFloat = 360

    @ViewBuilder
    private func paneView(_ pane: Pane) -> some View {
        let close = { self.pane = nil }
        switch pane {
        case .settings(let noteId):
            NotePane(title: String(localized: "Ranger la note"), close: close) {
                NoteSettingsView(database: model.database, noteId: noteId) {
                    model.refreshNotesToReview()
                    Task { await reload() }
                }
                .id(noteId)
            }
        case .due:
            NotePane(title: String(localized: "Échéance"), button: String(localized: "Annuler"), close: close) { duePane }
        case .reminders:
            NotePane(title: String(localized: "Rappels"), close: close) { NoteReminderSettingsView() }
        case .filters:
            NotePane(title: String(localized: "Filtres"), close: close) { filterForm }
        case .groups:
            NotePane(title: String(localized: "Classeurs et étiquettes"), close: close) {
                NoteGroupsView(database: model.database, folders: folders, tags: tags) { await reload() }
            }
        }
    }

    /// Dans le contenu, pas dans une barre de navigation (voir `NotePane`).
    private var bar: some View {
        HStack(spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Atelier.textTertiary)
                TextField("Chercher dans les notes", text: $filter.text)
                if !filter.text.isEmpty {
                    Button { clearSearchField { filter.text = "" } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Atelier.textTertiary) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Effacer")
                }
            }
            .padding(.horizontal, 12).frame(height: 38)
            .background(Atelier.surfaceHigh, in: Capsule())
            Button { pane = pane == .filters ? nil : .filters } label: {
                Image(systemName: filter.isFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Filtrer")
            // PLAN-NOTIF-001 E4 : heure et rappel par défaut, autorisation des notifications.
            Button { pane = .reminders } label: { Image(systemName: "bell").frame(width: 44, height: 44).contentShape(Rectangle()) }
                .accessibilityLabel("Rappels")
            Button(selecting ? String(localized: "Terminé") : String(localized: "Choisir")) {
                selecting.toggle()
                selection = []
                // « Ranger » garderait des réglages dépassés après une action sur plusieurs notes.
                pane = nil
            }
            .buttonStyle(.bordered)
            .frame(minHeight: 44)
            .disabled(!selecting && notes.isEmpty)
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
    }

    private var emptyText: String {
        if filter.isFiltered { return String(localized: "Aucune note ne correspond.") }
        return filter.archived ? String(localized: "Aucune note archivée.")
            : String(localized: "Aucune note pour l'instant. Dans un livre : menu « … » → « Nouvelle note flottante ».")
    }

    /// Volet « Filtres », aux couleurs du thème comme les autres (retour de la recette 1.8.5 (138)). La liste se filtre à côté.
    private var filterForm: some View {
        ThemedForm {
            filterPicker(String(localized: "Classeur"), selection: $filter.folderId) {
                Text("Tous les classeurs").tag(String?.none)
                ForEach(folders) { Text($0.name).tag(String?.some($0.id)) }
            }
            filterPicker(String(localized: "Étiquette"), selection: $filter.tagId) {
                Text("Toutes les étiquettes").tag(String?.none)
                ForEach(tags) { Text($0.name).tag(String?.some($0.id)) }
            }
            filterPicker(String(localized: "Priorité"), selection: $filter.priority) {
                Text("Toutes les priorités").tag(NotePriority?.none)
                ForEach(NotePriority.allCases.reversed(), id: \.self) { Text(Self.title($0)).tag(NotePriority?.some($0)) }
            }
            filterPicker(String(localized: "Livre"), selection: $filter.documentId) {
                Text("Tous les livres").tag(String?.none)
                ForEach(documentsWithNotes) { Text($0.title).tag(String?.some($0.id)) }
            }
            Divider()
            Button { pane = .groups } label: { Label("Modifier les classeurs et étiquettes…", systemImage: "pencil") }
        }
    }

    private func filterPicker<Value: Hashable, Options: View>(_ title: String, selection: Binding<Value>,
                                                              @ViewBuilder options: () -> Options) -> some View {
        Section(title) {
            Picker(title, selection: selection, content: options).pickerStyle(.inline).labelsHidden()
        }
    }

    /// Ligne : toucher ouvre la note (hors sélection) ; appui long et glissement pour la ranger (E3).
    @ViewBuilder
    private func noteRow(_ item: OrganizedNote) -> some View {
        if selecting {
            row(item).tag(item.id)
        } else {
            Button { open(item.note) } label: { row(item) }
                .buttonStyle(.plain)
                .appContextMenu {
                    Button { editing = item } label: { Label("Modifier le texte", systemImage: "square.and.pencil") }
                    Button { pane = .settings(noteId: item.id) } label: { Label("Ranger…", systemImage: "slider.horizontal.3") }
                    archiveButton([item.id], archived: item.organization.archived)
                }
                .swipeActions(edge: .trailing) {
                    archiveButton([item.id], archived: item.organization.archived).tint(Atelier.Tint.read)
                }
        }
    }

    private func archiveButton(_ ids: [String], archived: Bool) -> some View {
        Button { apply(.archived(!archived), to: ids) } label: {
            Label(archived ? String(localized: "Désarchiver") : String(localized: "Archiver"),
                  systemImage: archived ? "tray.and.arrow.up" : "archivebox")
        }
    }

    // MARK: Sélection multiple (E3)

    /// Barre du bas : réglages appliqués à toutes les notes choisies.
    @ViewBuilder
    private var selectionBar: some View {
        let ids = Array(selection)
        let none = selection.isEmpty
        Menu {
            Button("Aujourd'hui") { apply(.due(NoteDay.string(Date())), to: ids) }
            Button("Demain") { apply(.due(NoteDay.string(NoteDay.calendar.date(byAdding: .day, value: 1, to: Date()) ?? Date())), to: ids) }
            Button("Dans 7 jours") { apply(.due(NoteDay.string(NoteSettingsView.defaultDue())), to: ids) }
            Button("Choisir une date…") { pane = .due }
            Button("Sans échéance", role: .destructive) { apply(.due(nil), to: ids) }
        } label: { Label("Échéance", systemImage: "calendar") }
        .disabled(none)
        Menu {
            ForEach(NotePriority.allCases.reversed(), id: \.self) { p in
                Button(Self.title(p)) { apply(.priority(p), to: ids) }
            }
        } label: { Label("Priorité", systemImage: "exclamationmark.circle") }
        .disabled(none)
        Menu {
            ForEach(folders) { f in Button(f.name) { apply(.folder(f.id), to: ids) } }
            Button("Aucun classeur") { apply(.folder(nil), to: ids) }
        } label: { Label("Classeur", systemImage: "folder") }
        .disabled(none)
        Menu {
            Text("Ajouter").menuCaption()
            ForEach(tags) { t in Button("#" + t.name) { apply(.addTag(t.id), to: ids) } }
            Divider()
            Text("Retirer").menuCaption()
            ForEach(tags) { t in Button("#" + t.name, role: .destructive) { apply(.removeTag(t.id), to: ids) } }
        } label: { Label("Étiquette", systemImage: "tag") }
        .disabled(none)
        Spacer()
        Text(String(localized: "\(selection.count) choisie(s)")).font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary)
        Spacer()
        archiveButton(ids, archived: filter.archived).disabled(none)
    }

    private var visibleIds: Set<String> { Set(sections.flatMap(\.notes).map(\.id)) }

    private var duePane: some View {
        ScrollView {
            // Sans cette pile, une fenêtre flottante (posée en `overlay`) dessine le bouton par-dessus le calendrier.
            VStack {
                DatePicker(String(localized: "Avant le"), selection: $chosenDue, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .environment(\.calendar, NoteDay.calendar)
                Button("Appliquer") {
                    apply(.due(NoteDay.string(chosenDue)), to: Array(selection))
                    pane = nil
                }
                .buttonStyle(.borderedProminent)
                .disabled(selection.isEmpty)
            }
        }
        .padding()
    }

    /// Écrit hors du fil principal, puis relit l'écran et la pastille. Tout ou rien (une transaction).
    private func apply(_ change: NoteChange, to ids: [String]) {
        guard !ids.isEmpty else { return }
        guard Set(ids).isSubset(of: Set(activeNotes.map(\.id))) else { return dropMissing() }
        if case .settings(let noteId) = pane, ids.contains(noteId) { pane = nil }
        let database = model.database
        Task {
            let result = await Task.detached(priority: .userInitiated) { Result { try database.apply(change, to: ids) } }.value
            switch result {
            case .failure(let error): actionError = error.localizedDescription
            case .success: actionError = nil
            }
            // Une note archivée ou désarchivée quitte la vue affichée : la sélection ne garde que ce qui reste visible ;
            // plus rien de choisi après un lot → fin du mode sélection (revue D-07 F16).
            await reload()
            if selecting, selection.isEmpty, case .success = result { selecting = false }
            model.refreshNotesToReview()
        }
    }

    /// Ligne d'une note (recette 1.5.7, 4.1) : trait de couleur de la priorité, texte, livre et page, **date et heure**,
    /// échéance en pastille, classeur et étiquettes en pastilles.
    private func row(_ item: OrganizedNote) -> some View {
        let note = item.note, o = item.organization
        let document = model.documents.first { $0.id == note.documentId }
        let group = NoteListing.group(dueDay: o.dueDay, today: Date())
        return HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text(Self.firstLine(note)).font(Atelier.font(16, weight: .semibold)).foregroundStyle(Atelier.textPrimary).lineLimit(2)
                if let document {
                    Label(String(localized: "\(document.title) · p. \(document.pageLabel(note.pageIndex))"), systemImage: "book.closed")
                        .font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary).lineLimit(1)
                }
                Label(Self.dateLabel(note), systemImage: "clock")
                    .font(Atelier.font(12)).foregroundStyle(Atelier.textTertiary)
                let chips = chips(for: o)
                if o.dueDay != nil || o.priority != .normal || !chips.isEmpty {
                    // Revue D-07 (n°12) : les pastilles défilent au lieu d'être coupées.
                    ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if let due = o.dueDay {
                            chip(Self.dueLabel(due), icon: "calendar",
                                 tint: group == .overdue ? .red : group == .today ? Atelier.Tint.annotate : Atelier.textSecondary)
                        }
                        if o.priority != .normal {
                            chip(Self.title(o.priority), icon: o.priority == .high ? "exclamationmark" : "arrow.down",
                                 tint: o.priority == .high ? Atelier.Tint.annotate : Atelier.textSecondary)
                        }
                        ForEach(chips, id: \.id) { chip($0.label, icon: nil, tint: Atelier.Tint.read) }
                    }
                    .lineLimit(1)
                    }
                }
            }
            .padding(.leading, 10)
            // Revue D-07 (n°8) : trait de priorité sur toute la hauteur de la note.
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: Atelier.corner(2))
                    .fill(o.priority == .high ? Atelier.Tint.annotate : o.priority == .low ? Atelier.textTertiary.opacity(0.4) : Color.clear)
                    .frame(width: 4)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func chip(_ text: String, icon: String?, tint: Color) -> some View {
        Group {
            if let icon { Label(text, systemImage: icon) } else { Text(text) }
        }
        .font(Atelier.font(11, weight: .semibold)).foregroundStyle(tint)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(tint.opacity(0.12), in: Capsule())
    }

    /// Classeur puis étiquettes, chacun en pastille, identifiés par leur identifiant (revue D-07 n°9 : deux noms pareils).
    private func chips(for o: NoteOrganization) -> [(id: String, label: String)] {
        var parts: [(id: String, label: String)] = []
        if let folder = folders.first(where: { $0.id == o.folderId }) { parts.append(("f-" + folder.id, "▸ " + folder.name)) }
        return parts + tags.filter { o.tagIds.contains($0.id) }.map { ("t-" + $0.id, "#" + $0.name) }
    }

    /// En-tête de groupe : icône, nom, nombre de notes ; en retard en rouge.
    private func sectionHeader(_ section: NoteListing.Section) -> some View {
        let (icon, tint): (String, Color) = switch section.group {
        case .overdue: ("exclamationmark.triangle.fill", .red)
        case .today: ("sun.max.fill", Atelier.Tint.annotate)
        case .tomorrow: ("sunrise.fill", Atelier.Tint.annotate)
        case .thisWeek: ("calendar", Atelier.Tint.read)
        case .later: ("calendar.badge.clock", Atelier.textSecondary)
        case .noDue: ("tray", Atelier.textSecondary)
        case .archived: ("archivebox", Atelier.textSecondary)
        }
        return Label("\(Self.title(section.group)) (\(section.notes.count))", systemImage: icon)
            .font(Atelier.font(13, weight: .bold)).foregroundStyle(tint)
    }

    /// « 3 notes · 1 à revoir » pour la vue affichée.
    private var summary: String {
        let all = sections   // calculé une fois (revue D-07 n°10)
        let shown = all.reduce(0) { $0 + $1.notes.count }
        let toReview = all.filter { [.overdue, .today, .tomorrow].contains($0.group) }.reduce(0) { $0 + $1.notes.count }
        return toReview > 0 ? String(localized: "\(shown) note(s) · \(toReview) à revoir") : String(localized: "\(shown) note(s)")
    }

    /// Filtres posés, à retirer d'un toucher.
    private var activeFilters: [(id: String, label: String, clear: () -> Void)] {
        var list: [(id: String, label: String, clear: () -> Void)] = []
        if let id = filter.folderId { list.append(("folder", "▸ " + (folders.first { $0.id == id }?.name ?? "?"), { filter.folderId = nil })) }
        if let id = filter.tagId { list.append(("tag", "#" + (tags.first { $0.id == id }?.name ?? "?"), { filter.tagId = nil })) }
        if let priority = filter.priority { list.append(("priority", Self.title(priority), { filter.priority = nil })) }
        if let id = filter.documentId { list.append(("book", model.documents.first { $0.id == id }?.title ?? "?", { filter.documentId = nil })) }
        return list
    }

    /// « Créée le 13 nov. 2026 à 14:05 », plus « · modifiée le … » si elle a changé plus d'une minute après (revue D-07
    /// n°11 : la première saisie suit de près la création, ce n'est pas une modification).
    static func dateLabel(_ note: PageComment) -> String {
        let format = Date.FormatStyle(date: .abbreviated, time: .shortened)
        let created = String(localized: "Créée le \(note.createdAt.formatted(format))")
        guard note.updatedAt.timeIntervalSince(note.createdAt) > 60 else { return created }
        return created + " · " + String(localized: "modifiée le \(note.updatedAt.formatted(format))")
    }

    private func open(_ note: PageComment) {
        onOpen(note)
    }

    private func reload() async {
        reloadSerial += 1
        let serial = reloadSerial
        let database = model.database, excluded = model.trashedDocumentIds
        let result = await Task.detached(priority: .userInitiated) { () -> Result<([OrganizedNote], [NoteFolder], [NoteTag]), Error> in
            Result { (try database.organizedNotes(includeArchived: true, excludingDocuments: excluded),
                      try database.noteFolders(), try database.noteTags()) }
        }.value
        guard serial == reloadSerial else { return }
        switch result {
        case .success(let value):
            (notes, folders, tags) = value
            // Classeur ou étiquette supprimé : son filtre cacherait toutes les notes.
            if let id = filter.folderId, !folders.contains(where: { $0.id == id }) { filter.folderId = nil }
            if let id = filter.tagId, !tags.contains(where: { $0.id == id }) { filter.tagId = nil }
            loadError = nil
        case .failure(let error):
            // Rien de périmé à l'écran : ni liste, ni action possible dessus.
            notes = []
            loadError = error.localizedDescription
        }
        dropMissing()
        loaded = true
    }

    static func title(_ group: NoteListing.Group) -> String {
        switch group {
        case .overdue: return String(localized: "En retard")
        case .today: return String(localized: "Aujourd'hui")
        case .tomorrow: return String(localized: "Demain")
        case .thisWeek: return String(localized: "Dans les 7 jours")
        case .later: return String(localized: "Plus tard")
        case .noDue: return String(localized: "Sans échéance")
        case .archived: return String(localized: "Archivées")
        }
    }

    static func title(_ priority: NotePriority) -> String {
        switch priority {
        case .high: return String(localized: "Priorité haute")
        case .normal: return String(localized: "Priorité normale")
        case .low: return String(localized: "Priorité basse")
        }
    }

    static func firstLine(_ note: PageComment) -> String {
        let line = note.body.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        if !line.isEmpty { return line }
        if let anchor = note.anchorText, !anchor.isEmpty { return "« \(anchor) »" }
        return String(localized: "Note sans texte (dessin)")
    }

    /// « avant le 18 nov. » à partir du jour « AAAA-MM-JJ ».
    static func dueLabel(_ day: String) -> String {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = NoteDay.calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        else { return day }
        return String(localized: "avant le \(date.formatted(.dateTime.day().month(.abbreviated)))")
    }
}

private extension NoteListing.Filter {
    /// Un filtre de contenu (hors vue « Archivées ») est-il posé ?
    var isFiltered: Bool {
        folderId != nil || tagId != nil || priority != nil || documentId != nil
            || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
