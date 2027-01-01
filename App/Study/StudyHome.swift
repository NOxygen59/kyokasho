// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import GrammarKit
import StudyKit
import SwiftUI

/// L'accueil d'Étudier (maquette choisie par NOxygen59 le 01/01/2027) : ce qui est en cours, puis trois portes avec chacune sa liste, sa
/// progression et un bouton pour commencer.
struct StudyHome: View {
    @Binding var level: String
    let onReview: (_ grammarOnly: Bool) -> Void, onClose: () -> Void, onSearch: () -> Void
    let onLearn: (StudyCourse) -> Void
    /// Une autre liste se choisit : la séance qui se préparait pour l'ancienne est abandonnée.
    let onChoose: () -> Void

    @EnvironmentObject private var review: ReviewModel
    @ObservedObject private var library = StudyLibrary.shared
    @ObservedObject private var grammar = GrammarModel.shared
    @ObservedObject private var courses = StudyCourses.shared
    @State private var changing: StudyDoor?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { back; title.fixedSize(); Spacer(minLength: 0); tools }
                    VStack(alignment: .leading, spacing: 10) { HStack(spacing: 10) { back; title }; HStack(spacing: 10) { tools } }
                }
                HStack(alignment: .top, spacing: 14) { lesson; cards }.fixedSize(horizontal: false, vertical: true)
                let doors = StudyDoor.allCases.compactMap { door in courses.current(door, level: level) }
                HStack(alignment: .top, spacing: 14) { ForEach(doors, id: \.door) { door($0) } }.fixedSize(horizontal: false, vertical: true)
                BundledBaseRow(isFull: false)
                // Sans les listes du paquet privé, les mots ne viennent que de ses manuels.
                if StudyCourses.bundled == nil, !library.isReading, !doors.contains(where: { $0.door == .words }) {
                    Text("Les mots et les kanjis viennent de tes manuels : importe un manuel déjà analysé, ou lance sa lecture.").font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary)
                }
                if let error = courses.error { Text(verbatim: error).font(Atelier.font(14)).foregroundStyle(.red) }
            }
            .padding(.bottom, 20)
        }
        .appSheet(item: $changing, size: .wide) { door in StudyCoursePicker(door: door, level: level).preferredColorScheme(Theme.current.colorScheme) }
    }

    // MARK: - En haut

    private var back: some View { NewLayoutRoundButton(icon: "books.vertical", label: String(localized: "Bibliothèque"), action: onClose) }
    private var title: some View { Text("Que veux-tu apprendre ?").font(Atelier.display(28)).foregroundStyle(Atelier.textPrimary) }

    @ViewBuilder private var tools: some View {
        NewLayoutPillButton(icon: "magnifyingglass", title: String(localized: "Chercher"), selectable: false, action: onSearch)
        NewLayoutPillButton(icon: "checkmark.seal", title: library.draft == nil ? String(localized: "Passer un examen") : String(localized: "Reprendre l'examen"), selectable: false) { library.screen = .exam }
        NewLayoutPillButton(icon: "tray.full", title: String(localized: "Ma base"), selectable: false) { library.screen = .base }
    }

    // MARK: - En cours

    private var lesson: some View {
        let item = library.resumed(level, grammar)
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: library.shelf.books.first { $0.id == item?.book }?.title ?? String(localized: "Mes leçons")).font(Atelier.font(14)).foregroundStyle(Atelier.textSecondary).lineLimit(1)
                Text(verbatim: item?.title ?? String(localized: "Tout est fait")).font(.custom("HiraMinProN-W6", size: 21)).foregroundStyle(Atelier.textPrimary).lineLimit(1)
                if let item, !item.meaning.isEmpty { Text(verbatim: item.meaning).font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
            FlowLayout {
                if let item { Button(library.status(item, grammar) == .started ? String(localized: "Reprendre la leçon") : String(localized: "Commencer la leçon")) { level = item.level; library.go(to: .item(item.id), fresh: true) }.buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese)) }
                NewLayoutPillButton(icon: "list.bullet", title: String(localized: "Toutes les leçons"), selectable: false) { library.path = []; library.room = .lessons }
            }
        }
        .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).atelierPanel()
    }

    private var cards: some View {
        let due = review.counts.total
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Aujourd'hui").font(Atelier.font(14)).foregroundStyle(Atelier.textSecondary)
                Text(verbatim: due == 0 ? String(localized: "Rien à revoir") : due == 1 ? String(localized: "1 carte à revoir") : String(localized: "\(due) cartes à revoir"))
                    .font(Atelier.font(21, weight: .semibold).monospacedDigit()).foregroundStyle(Atelier.textPrimary)
            }
            Spacer(minLength: 0)
            Button("Réviser") { onReview(false) }.buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese)).disabled(due == 0).opacity(due == 0 ? 0.5 : 1)
                .appContextMenu {
                    Button("Réviser tout") { onReview(false) }.disabled(due == 0)
                    Button("Réviser la grammaire seulement") { onReview(true) }
                }
        }
        .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).atelierPanel()
    }

    // MARK: - Une porte

    private func door(_ course: StudyCourse) -> some View {
        let tally = courses.tally(course), left = max(0, course.count - tally.learned - tally.started)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text(verbatim: course.door.sign).font(.custom("HiraMinProN-W6", size: 58)).foregroundStyle(Atelier.Tint.japanese).accessibilityHidden(true)
                Text(verbatim: course.door.title).font(Atelier.display(28)).foregroundStyle(Atelier.textPrimary).lineLimit(1).minimumScaleFactor(0.7)
            }
            Button { onChoose(); changing = course.door } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: course.name).font(Atelier.font(18, weight: .semibold)).foregroundStyle(Atelier.textPrimary).lineLimit(2).multilineTextAlignment(.leading)
                    Label("Changer de liste", systemImage: "chevron.down").font(Atelier.font(15, weight: .semibold)).foregroundStyle(Atelier.Tint.japanese)
                }
                .padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                .background(Atelier.surfaceHigh, in: RoundedRectangle(cornerRadius: Atelier.corner(14), style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Atelier.corner(14), style: .continuous).strokeBorder(Atelier.Tint.japanese, lineWidth: Atelier.border(1)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            StudyProgressLine(course: course, tally: tally)
            Spacer(minLength: 0)
            Button { courses.choose(course); onLearn(course) } label: { Text(verbatim: course.door.learn(min(StudyCourses.batch, left))).frame(maxWidth: .infinity, minHeight: 32) }
                .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.japanese))
            Button { courses.choose(course); library.path = []; library.room = .course(course.door) } label: {
                Text("Voir toute la liste").font(Atelier.font(15, weight: .semibold)).foregroundStyle(Atelier.Tint.japanese).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).atelierPanel()
    }
}

/// « 312 mots appris sur 1 500 », et ceux qui attendent d'être confirmés en révision.
struct StudyProgressLine: View {
    let course: StudyCourse, tally: StudyTally

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            StudyBar(share: Double(tally.learned) / Double(max(1, course.count)), started: Double(tally.started) / Double(max(1, course.count)))
            if tally.isEmpty { Text("\(course.door.counted(course.count)) à découvrir").foregroundStyle(Atelier.textSecondary) } else {
                let total = course.count.formatted()
                switch course.door {
                case .grammar where tally.learned < 2: Text("**\(tally.learned)** apprise sur \(total)").foregroundStyle(Atelier.textPrimary)
                case .grammar: Text("**\(tally.learned)** apprises sur \(total)").foregroundStyle(Atelier.textPrimary)
                default: Text("**\(tally.learned)** appris sur \(total)").foregroundStyle(Atelier.textPrimary)
                }
                if tally.started > 0 { Text("et \(tally.started) en cours").foregroundStyle(Atelier.textSecondary) }
            }
        }
        .font(Atelier.font(15).monospacedDigit())
    }
}

/// « Changer de liste » : toutes les listes d'une porte, rangées par famille.
private struct StudyCoursePicker: View {
    let door: StudyDoor, level: String

    @ObservedObject private var courses = StudyCourses.shared
    @Environment(\.dismiss) private var dismiss
    @State private var family: String?
    @State private var query = ""

    var body: some View {
        let families = courses.families(door), current = courses.current(door, level: level)
        let open = families.first { $0.id == family } ?? families.first { $0.courses.contains { $0.id == current?.id } } ?? families.first
        let search = query.trimmingCharacters(in: .whitespaces)
        let shown = search.isEmpty ? open?.courses ?? [] : families.flatMap(\.courses).filter { $0.name.range(of: search, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                title.font(Atelier.display(24)).foregroundStyle(Atelier.textPrimary)
                Spacer(minLength: 8)
                NewLayoutRoundButton(icon: "xmark", label: String(localized: "Fermer")) { dismiss() }
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Atelier.textSecondary)
                TextField("Chercher une liste", text: $query).autocorrectionDisabled()
            }
            .font(Atelier.font(16)).padding(.horizontal, 14).frame(height: 48).atelierPanel(radius: 24)
            HStack(alignment: .top, spacing: 12) {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(families) { item in
                            let isOn = search.isEmpty && item.id == open?.id
                            Button { family = item.id; clearSearchField { query = "" } } label: {
                                HStack { Text(verbatim: item.name).multilineTextAlignment(.leading); Spacer(minLength: 6); Text(verbatim: "\(item.courses.count)").monospacedDigit().opacity(0.75) }
                                    .font(Atelier.font(16, weight: .semibold)).padding(.horizontal, 12).frame(minHeight: 50)
                                    .foregroundStyle(isOn ? Atelier.onAccentInk.opacity(0.85) : Atelier.textPrimary)
                                    .background(isOn ? Atelier.Tint.japanese : .clear, in: RoundedRectangle(cornerRadius: Atelier.corner(12), style: .continuous)).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
                        }
                    }
                    .padding(8)
                }
                .frame(width: 270).atelierPanel()
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if shown.isEmpty { Text("Aucune liste de ce nom.").font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary).padding(16) }
                        ForEach(shown) { course in row(course, isOn: course.id == current?.id) }
                    }
                    .padding(8)
                }
                .id(search.isEmpty ? open?.id : nil).atelierPanel()
            }
        }
        .padding(20)
    }

    private var title: Text {
        switch door {
        case .words: return Text("Quels mots veux-tu apprendre ?")
        case .kanji: return Text("Quels kanji veux-tu apprendre ?")
        case .grammar: return Text("Quelle grammaire veux-tu apprendre ?")
        }
    }

    private func row(_ course: StudyCourse, isOn: Bool) -> some View {
        let tally = courses.tally(course)
        return Button { courses.choose(course); dismiss() } label: {
            HStack(spacing: 10) {
                Image(systemName: "checkmark").foregroundStyle(Atelier.Tint.japanese).opacity(isOn ? 1 : 0).accessibilityHidden(true)
                Text(verbatim: course.name).font(Atelier.font(17, weight: .semibold)).foregroundStyle(Atelier.textPrimary).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                VStack(alignment: .leading, spacing: 4) {
                    if !tally.isEmpty { StudyBar(share: Double(tally.learned) / Double(max(1, course.count)), started: Double(tally.started) / Double(max(1, course.count))) }
                    Text(tally.isEmpty ? door.counted(course.count) : String(localized: "\(tally.learned) sur \(course.count.formatted())")).font(Atelier.font(13).monospacedDigit()).foregroundStyle(Atelier.textSecondary)
                }
                .frame(width: 150, alignment: .leading)
            }
            .padding(.horizontal, 10).frame(minHeight: 56)
            .background(isOn ? Atelier.Tint.japanese.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: Atelier.corner(12), style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
