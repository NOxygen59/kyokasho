// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import GLMOCRKit
import OCRKit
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

/// La visite et sa relecture utilisent les mêmes étapes.
struct IntroTourView: View {
    var onFinish: () -> Void
    #if !targetEnvironment(macCatalyst)
    var onSkip: () -> Void
    @State private var page = 1
    #else
    @State private var page = 0
    #endif
    private let steps = AppTour.steps

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                #if !targetEnvironment(macCatalyst)
                Button("Retour à l’accueil de la visite", action: onSkip).buttonStyle(.bordered)
                Spacer()
                Menu {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        Button(step.title) { page = index + 1 }
                    }
                } label: {
                    Label("Étape \(page) sur \(steps.count)", systemImage: "list.bullet")
                }
                .accessibilityHint("Choisir une étape de la visite")
                #else
                Spacer()
                Button("Passer") { onFinish() }.font(.subheadline)
                #endif
            }
            TabView(selection: $page) {
                #if targetEnvironment(macCatalyst)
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
                #endif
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
                #if !targetEnvironment(macCatalyst)
                Text(page < steps.count ? "Suivant" : "Terminer").frame(maxWidth: 280)
                #else
                Text(page < steps.count ? String(localized: "Suivant") : String(localized: "Commencer")).frame(maxWidth: 280)
                #endif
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
            ThemedList {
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

#if !targetEnvironment(macCatalyst)
extension Notification.Name {
    static let introImportRequested = Notification.Name("introImportRequested")
}

private struct FirstReading: View {
    enum Stage { case welcome, sentence, definition, card, tour, kits }
    @State private var stage = Stage.welcome
    /// Sortie demandée (importer ou non), reprise après le choix des kits.
    @State private var wantsImport = false
    @State private var wantedKit = ReadingKit.fast.rawValue
    @State private var confirmingNoKit = false
    @ObservedObject private var downloads = ModelDownloads.shared
    var replay = false
    let finish: (Bool) -> Void

    /// Dernier écran avant la bibliothèque : les kits, proposés une fois (PLAN-KITS-OCR-001). Rien si le kit de base est là.
    private func leave(importing: Bool) {
        guard !replay, !downloads.has(ModelSpec.baseKit) else { finish(importing); return }
        wantsImport = importing
        stage = .kits
    }

    /// Modèles du choix affiché : le kit de base, et le kit IA s'il est voulu.
    private var wantedModels: [ModelSpec] {
        ModelSpec.baseKit + (ReadingKit(rawValue: wantedKit)?.models ?? [])
    }

    var body: some View {
        if stage == .tour {
            IntroTourView(onFinish: { leave(importing: false) }, onSkip: { stage = .welcome })
        } else {
            GeometryReader { geo in
                ScrollView {
                    VStack(spacing: 24) {
                        content
                        if stage == .kits {
                            Button("Plus tard") { confirmingNoKit = true }.buttonStyle(.bordered)
                        } else if stage == .welcome {
                            Button(replay ? "Retour aux réglages" : "Aller à la bibliothèque") { leave(importing: false) }.buttonStyle(.bordered)
                        } else {
                            Button("Retour à l’accueil de la visite") { stage = .welcome }.buttonStyle(.bordered)
                        }
                    }
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Atelier.textPrimary)
                    .tint(Atelier.textPrimary)
                    .padding(28)
                    .frame(maxWidth: 530)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
                }
            }
            .background(IntroDecor())
            .alert("Continuer sans kit ?", isPresented: $confirmingNoKit) {
                Button("Choisir un kit", role: .cancel) {}
                Button("Continuer sans kit") { finish(wantsImport) }
            } message: {
                Text("Apple Vision lira tes pages. Il se trompe plus sur le japonais vertical. Tu pourras installer les kits dans Réglages → IA et texte des pages.")
            }
        }
    }

    @ViewBuilder private var kits: some View {
        Image(systemName: "square.and.arrow.down").font(Atelier.font(44)).accessibilityHidden(true)
        Text("Prépare la lecture").font(Atelier.display(32))
        Text("Une fois installés, les kits lisent sans internet.").foregroundStyle(Atelier.textSecondary)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Kit de base").font(.headline)
                Spacer()
                Text(verbatim: size(ModelSpec.baseKit)).foregroundStyle(Atelier.textSecondary)
            }
            Text("Lit le japonais et rend chaque mot touchable.").font(.footnote).foregroundStyle(Atelier.textSecondary)
        }
        .multilineTextAlignment(.leading).padding(16).frame(maxWidth: 440)
        .background(Atelier.textPrimary.opacity(0.1), in: RoundedRectangle(cornerRadius: Atelier.corner(16)))
        VStack(alignment: .leading, spacing: 10) {
            Text("Kit IA").font(.headline)
            Text("Relit les pages et propose des corrections.").font(.footnote).foregroundStyle(Atelier.textSecondary)
            kitChoice("", String(localized: "Sans IA pour l'instant"), nil)
            kitChoice(ReadingKit.fast.rawValue, String(localized: "Rapide · \(size(ReadingKit.fast.models))"), "Texte, tableaux et images.")
            kitChoice(ReadingKit.auto.rawValue, String(localized: "Complet · \(size(ReadingKit.auto.models))"),
                      "Relit aussi les tableaux, les furigana et le texte vertical.")
        }
        .multilineTextAlignment(.leading).padding(16).frame(maxWidth: 440, alignment: .leading)
        .background(Atelier.textPrimary.opacity(0.1), in: RoundedRectangle(cornerRadius: Atelier.corner(16)))
        primary(String(localized: "Installer · \(size(wantedModels))")) {
            // Le téléchargement continue dans la bibliothèque ; suivi, erreur et reprise dans les réglages.
            downloads.install(wantedModels)
            if !wantedKit.isEmpty { UserDefaults.standard.set(wantedKit, forKey: ReadingKit.key) }
            finish(wantsImport)
        }
    }

    private func kitChoice(_ id: String, _ title: String, _ detail: LocalizedStringKey?) -> some View {
        Button { wantedKit = id } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: wantedKit == id ? "largecircle.fill.circle" : "circle")
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                    if let detail { Text(detail).font(.footnote).foregroundStyle(Atelier.textSecondary) }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(wantedKit == id ? .isSelected : [])
    }

    private func size(_ models: [ModelSpec]) -> String { StorageUsage.format(downloads.store.remainingSize(models)) }

    @ViewBuilder private var content: some View {
        switch stage {
        case .welcome:
            Image(systemName: "book").font(Atelier.font(48)).accessibilityHidden(true)
            Text("Bienvenue dans Kyōkasho").font(Atelier.display(38))
            if replay {
                Text("Refais l’exercice ou retrouve les conseils sur la lecture et les kits.")
                primary("Essayer sans fichier") { stage = .sentence }
            } else {
                Text("Commence avec ton manuel ou essaie le dictionnaire sur une phrase.")
                primary("Importer mon premier livre") { leave(importing: true) }
                Button("Essayer sans fichier") { stage = .sentence }.font(.headline).buttonStyle(.bordered)
            }
            Button("Visite guidée") { stage = .tour }.buttonStyle(.bordered)
        case .sentence:
            Text("Sélectionne le mot en jaune").font(Atelier.display(30))
            HStack(spacing: 3) {
                Text(verbatim: "今日は")
                Button { stage = .definition } label: {
                    Text(verbatim: "本").foregroundStyle(Atelier.shadow).padding(8)
                        .background(.yellow, in: RoundedRectangle(cornerRadius: Atelier.corner(10)))
                }
                .accessibilityLabel("Mot en jaune, hon")
                Text(verbatim: "を読みます。")
            }.font(Atelier.font(34)).lineLimit(1).minimumScaleFactor(0.55)
            Text("En lecture, active 辞 pour chercher un mot.")
        case .definition:
            Text(verbatim: "今日は本を読みます。").font(.title)
            Text(verbatim: "本　ほん").font(.largeTitle.bold())
            Text("Livre").font(.title2.bold())
            Text("Aujourd’hui, je lis un livre.")
            primary("Essayer de créer une carte") { stage = .card }
        case .card:
            Text("Ta première carte").font(Atelier.display(32))
            VStack(spacing: 12) {
                Text(verbatim: "本").font(Atelier.font(64))
                Text("ほん · Livre").font(.title2)
            }.padding(28).frame(maxWidth: 310)
                .background(Atelier.textPrimary.opacity(0.1), in: RoundedRectangle(cornerRadius: Atelier.corner(20)))
            Text("Cet exemple ne sera pas enregistré. Retrouve tes propres cartes dans Révisions.")
            primary("Continuer avec la visite guidée") { stage = .tour }
            Button(replay ? "Retour aux réglages" : "Aller à la bibliothèque") { leave(importing: false) }.buttonStyle(.bordered)
        case .kits: kits
        case .tour: EmptyView()
        }
    }

    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(verbatim: title).frame(maxWidth: 320) }
            .buttonStyle(AtelierButtonStyle(tint: Atelier.Tint.read))
    }
}
#endif

/// Au lancement : visite pour un nouvel utilisateur, nouveautés après une mise à jour (`IntroGate`).
struct IntroPresenter: ViewModifier {
    /// Lu après le délai (pas à la création de la vue, où la bibliothèque est encore vide).
    let hasLibrary: () -> Bool
    @State private var showing: IntroGate = .none

    #if !targetEnvironment(macCatalyst)
    @State private var pendingImport = false
    private var previewIntro: Bool {
        #if targetEnvironment(simulator)
        return ProcessInfo.processInfo.arguments.contains("-demoIntro")
        #else
        return false
        #endif
    }
    #endif
    func body(content: Content) -> some View {
        content
            .task {
                // Laisser la bibliothèque se charger : un utilisateur existant voit les nouveautés, pas la visite.
                try? await Task.sleep(nanoseconds: 900_000_000)
                #if !targetEnvironment(macCatalyst)
                while LaunchFilm.isShowing, !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
                #endif
                #if !targetEnvironment(macCatalyst)
                if previewIntro { showing = .tour; return }
                #endif
                let defaults = UserDefaults.standard
                showing = IntroGate.decide(tourSeen: defaults.bool(forKey: IntroStore.tourSeenKey),
                                           lastSeen: defaults.string(forKey: IntroStore.lastSeenKey),
                                           current: IntroStore.currentVersion,
                                           hasNotes: ReleaseNotes.notes(for: IntroStore.marketingVersion) != nil,
                                           hasLibrary: hasLibrary())
                if showing == .none { IntroStore.markSeen(tour: false) }
            }
            #if !targetEnvironment(macCatalyst)
            .fullScreenCover(isPresented: Binding(get: { showing == .tour }, set: { if !$0 { showing = .none } }), onDismiss: {
                if pendingImport {
                    pendingImport = false
                    NotificationCenter.default.post(name: .introImportRequested, object: nil)
                }
            }) {
                FirstReading { wantsImport in
                    pendingImport = wantsImport
                    if !previewIntro { IntroStore.markSeen(tour: true) }
                    showing = .none
                }
                .preferredColorScheme(Theme.current.colorScheme)
                .environment(\.locale, Locale(identifier: "fr"))
            }
            #else
            .fullScreenCover(isPresented: Binding(get: { showing == .tour }, set: { if !$0 { showing = .none } })) {
                IntroTourView { IntroStore.markSeen(tour: true); showing = .none }
                    .preferredColorScheme(Theme.current.colorScheme)
            }
            #endif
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
        ThemedForm { IntroSettingsSection() }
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
            #if !targetEnvironment(macCatalyst)
            FirstReading(replay: true) { _ in tour = false }
                .preferredColorScheme(Theme.current.colorScheme)
                .environment(\.locale, Locale(identifier: "fr"))
            #else
            IntroTourView { IntroStore.markSeen(tour: true); tour = false }.preferredColorScheme(Theme.current.colorScheme)
            #endif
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
        ThemedList {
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
