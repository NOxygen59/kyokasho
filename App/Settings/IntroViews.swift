// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// Préférences de la visite et des nouveautés (dans la sauvegarde, comme toutes les préférences).
enum IntroStore {
    static let tourSeenKey = "intro.tourSeen"
    static let lastSeenKey = "intro.lastSeenVersion"

    /// « 1.3.2 (65) » : les nouveautés reviennent à chaque nouvelle installation, candidate comprise.
    static var currentVersion: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    static var marketingVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    /// Une fois vue (visite ou nouveautés), la version installée ne se remontre plus.
    static func markSeen(tour: Bool) {
        if tour { UserDefaults.standard.set(true, forKey: tourSeenKey) }
        UserDefaults.standard.set(currentVersion, forKey: lastSeenKey)
    }
}

/// Visite guidée : une page par étape (comment faire, pourquoi), points de pagination, « Suivant » puis « Commencer ».
struct IntroTourView: View {
    var onFinish: () -> Void
    @State private var page = 0
    private let steps = AppTour.steps

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Spacer()
                Button("Passer") { onFinish() }.font(.subheadline)
            }
            TabView(selection: $page) {
                // Première page : la langue, avant de lire le reste. Quitter ici ne marque pas la visite comme vue :
                // elle reprend dans la bonne langue au lancement suivant.
                VStack(spacing: 18) {
                    // Première page : le nom de l'app, dans le titre du thème.
                    Text(verbatim: "Kyōkasho").font(Atelier.display(60)).foregroundStyle(Atelier.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.5)
                    if let scene = Theme.current.scene {
                        Text(verbatim: scene.motto).font(.custom("HiraMinProN-W6", size: 16)).tracking(1.6).foregroundStyle(Atelier.Tint.read)
                            .accessibilityHidden(true)
                    }
                    Text("Langue de l'app").font(Atelier.display(24)).foregroundStyle(Atelier.textPrimary)
                    AppLanguagePicker().frame(maxWidth: 520)
                    Text("Tu pourras la changer plus tard dans Réglages → Général → Thèmes et couleurs.")
                        .font(.footnote).foregroundStyle(Atelier.textSecondary).multilineTextAlignment(.center)
                }
                .padding(.horizontal, 24)
                .tag(0)
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    VStack(spacing: 18) {
                        Image(systemName: step.icon)
                            .font(Atelier.font(54, weight: .light))
                            .foregroundStyle(Atelier.Tint.read)
                            .frame(height: 70)
                        Text(step.title).font(Atelier.display(28)).foregroundStyle(Atelier.textPrimary)
                        VStack(alignment: .leading, spacing: 12) {
                            Label { Text(step.how) } icon: { Image(systemName: "hand.point.up.left") }
                            Label { Text(step.why) } icon: { Image(systemName: "lightbulb") }
                                .foregroundStyle(Atelier.textSecondary)
                        }
                        .font(.body)
                        .frame(maxWidth: 520, alignment: .leading)
                    }
                    .padding(.horizontal, 24)
                    .tag(index + 1)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            Button {
                if page < steps.count { withAnimation { page += 1 } } else { onFinish() }
            } label: {
                Text(page < steps.count ? String(localized: "Suivant") : String(localized: "Commencer")).frame(maxWidth: 280)
            }
            .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.read))
            .keyboardShortcut(.defaultAction)
        }
        .padding(24)
        .background(IntroDecor())
    }
}

/// Décor de la présentation : fond et images du thème choisi (Koï à la première ouverture), en retrait des textes.
private struct IntroDecor: View {
    var body: some View {
        GeometryReader { geo in
            let theme = Theme.current
            ZStack {
                ThemeBackdrop(theme: theme)
                // Images seulement si les marges sont assez larges pour ne pas toucher le texte (520 points).
                if let scene = theme.scene, geo.size.width >= 960 {
                    let margin = (geo.size.width - 560) / 2
                    let tall = geo.size.height > geo.size.width
                    HStack(alignment: .top) {
                        column([scene.banner, scene.reviewArt, scene.resumeArt], width: margin * 0.8)
                        Spacer(minLength: 0)
                        // Sous « Passer ».
                        column(scene.side.prefix(tall ? 4 : 3).map(\.file), width: margin * (tall ? 0.7 : 0.5)).padding(.top, 110)
                    }
                    .padding(.horizontal, margin * 0.1).padding(.bottom, 150)
                }
            }
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }

    private func column(_ files: [String], width: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(files.enumerated()), id: \.offset) { index, file in
                if index > 0 { Spacer(minLength: 16) }
                ThemeSticker(file: file, width: index == 0 ? width : width * 0.8).rotationEffect(.degrees(index == 0 ? 0 : index.isMultiple(of: 2) ? 3 : -3))
            }
        }
    }
}

/// Nouveautés d'une version : ajouté, corrigé, retiré.
struct WhatsNewView: View {
    let notes: ReleaseNotes
    var onClose: () -> Void

    var body: some View {
        NavigationStack {
            List {
                section(String(localized: "Ajouté"), icon: "plus.circle.fill", tint: .green, items: notes.added)
                section(String(localized: "Corrigé"), icon: "wrench.and.screwdriver.fill", tint: .orange, items: notes.fixed)
                section(String(localized: "Retiré"), icon: "minus.circle.fill", tint: .red, items: notes.removed)
                Section {
                    NavigationLink { VersionHistoryView() } label: {
                        Label("Toutes les versions depuis la 0.1.0", systemImage: "clock.arrow.circlepath")
                    }
                }
            }
            .navigationTitle("Nouveautés de la \(notes.version)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { onClose() } } }
        }
    }

    @ViewBuilder
    private func section(_ title: String, icon: String, tint: Color, items: [String]) -> some View {
        if !items.isEmpty {
            Section {
                ForEach(items, id: \.self) { item in
                    Label { Text(ui: item) } icon: { Image(systemName: icon).foregroundStyle(tint) }
                }
            } header: { Text(ui: title) }
        }
    }
}

/// Au lancement : visite pour un nouvel utilisateur, nouveautés après une mise à jour (`IntroGate`).
struct IntroPresenter: ViewModifier {
    /// Lu après le délai (pas à la création de la vue, où la bibliothèque est encore vide).
    let hasLibrary: () -> Bool
    @State private var showing: IntroGate = .none

    func body(content: Content) -> some View {
        content
            .task {
                // Laisser la bibliothèque se charger : un utilisateur existant voit les nouveautés, pas la visite.
                try? await Task.sleep(nanoseconds: 900_000_000)
                let defaults = UserDefaults.standard
                showing = IntroGate.decide(tourSeen: defaults.bool(forKey: IntroStore.tourSeenKey),
                                           lastSeen: defaults.string(forKey: IntroStore.lastSeenKey),
                                           current: IntroStore.currentVersion,
                                           hasNotes: ReleaseNotes.notes(for: IntroStore.marketingVersion) != nil,
                                           hasLibrary: hasLibrary())
                if showing == .none { IntroStore.markSeen(tour: false) }
            }
            .fullScreenCover(isPresented: Binding(get: { showing == .tour }, set: { if !$0 { showing = .none } })) {
                IntroTourView { IntroStore.markSeen(tour: true); showing = .none }
                    .preferredColorScheme(Theme.current.colorScheme)
            }
            .sheet(isPresented: Binding(get: { showing == .whatsNew }, set: { if !$0 { IntroStore.markSeen(tour: false); showing = .none } })) {
                if let notes = ReleaseNotes.notes(for: IntroStore.marketingVersion) {
                    WhatsNewView(notes: notes) { IntroStore.markSeen(tour: false); showing = .none }
                        .preferredColorScheme(Theme.current.colorScheme)
                }
            }
    }
}

/// Réglages → Général : revoir la visite, les nouveautés ou l'historique.
struct IntroSettingsView: View {
    var body: some View {
        Form { IntroSettingsSection() }
            .navigationTitle("Visite guidée et nouveautés")
    }
}

struct IntroSettingsSection: View {
    @State private var tour = false
    @State private var news = false

    var body: some View {
        Section {
            Button { tour = true } label: { Label("Revoir la visite guidée", systemImage: "figure.walk") }
            if ReleaseNotes.notes(for: IntroStore.marketingVersion) != nil {
                Button { news = true } label: { Label("Nouveautés de cette version", systemImage: "sparkles") }
            }
            NavigationLink { VersionHistoryView() } label: {
                Label("Historique des versions", systemImage: "clock.arrow.circlepath")
            }
        } header: {
            Text("Découvrir l'app")
        } footer: {
            Text("Version \(IntroStore.currentVersion).")
        }
        .fullScreenCover(isPresented: $tour) {
            IntroTourView { IntroStore.markSeen(tour: true); tour = false }.preferredColorScheme(Theme.current.colorScheme)
        }
        .sheet(isPresented: $news) {
            if let notes = ReleaseNotes.notes(for: IntroStore.marketingVersion) {
                WhatsNewView(notes: notes) { news = false }.preferredColorScheme(Theme.current.colorScheme)
            }
        }
    }
}

/// Historique de toutes les versions, de la plus récente à la 0.1.0, builds de test non publiées comprises
/// (`ReleaseNotes.all`). Chaque version se déplie.
struct VersionHistoryView: View {
    var body: some View {
        List {
            ForEach(ReleaseNotes.all) { notes in
                DisclosureGroup {
                    lines(notes.added, icon: "plus.circle.fill", tint: .green)
                    lines(notes.fixed, icon: "wrench.and.screwdriver.fill", tint: .orange)
                    lines(notes.removed, icon: "minus.circle.fill", tint: .red)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(notes.version).font(.headline)
                            if !notes.published {
                                Text("non publiée").font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                    .background(Color.secondary.opacity(0.2), in: Capsule())
                            }
                            Spacer()
                            Text(Self.date(notes.date)).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(notes.title).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Historique des versions")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func lines(_ items: [String], icon: String, tint: Color) -> some View {
        ForEach(items, id: \.self) { item in
            Label { Text(item).font(.subheadline) } icon: { Image(systemName: icon).foregroundStyle(tint) }
        }
    }

    /// « 2026-10-20 » → « 20 oct. 2026 ».
    static func date(_ iso: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: iso) else { return iso }
        return d.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "fr_FR")))
    }
}
