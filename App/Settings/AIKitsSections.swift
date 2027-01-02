// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

#if os(iOS) && !targetEnvironment(macCatalyst)
import GLMOCRKit
import OCRKit
import SwiftUI

/// Haut de la page « IA et outils hors ligne » (maquette E4.3, validée le 22/12/2026) : la place prise, puis un groupe par
/// rôle. Les pages de détail gardent licences, mémoire et suppression.
struct AIKitsSections<Reading: View, Translation: View>: View {
    @ViewBuilder let reading: Reading
    @ViewBuilder let translation: Translation
    @AppStorage(ReadingKit.key) private var kitChoice = ReadingKit.auto.rawValue
    @AppStorage(PageTranslator.key) private var translatorChoice = ""
    @AppStorage(DocumentScan.autoKey) private var autoScan = true
    @AppStorage(OwnerMode.unlockedKey) private var ownerUnlocked = false
    @ObservedObject private var downloads = ModelDownloads.shared
    @State private var used: Int64?
    @State private var free: Int64?

    /// Change à l'installation, à la suppression, au début et à la fin d'un téléchargement : la place est alors relue.
    private struct StorageKey: Equatable { let installed: Set<String>, active: Set<String> }

    var body: some View {
        // Lus ici exprès : SwiftUI ne garantit de redessiner que pour une valeur lue, et `current` lit les réglages à part.
        let _ = (kitChoice, translatorChoice)
        let kit = ReadingKit.current
        let translator = PageTranslator.current?.model.id
        Section {
            LabeledContent("Place prise par l'IA") { size(used) }
                .task(id: StorageKey(installed: downloads.installed, active: Set(downloads.progress.keys))) { await measure() }
            LabeledContent("Place libre sur l'iPad") { size(free) }
        } header: { Label("Espace", systemImage: "internaldrive") }
        Section {
            AIKitRow(title: String(localized: "Kit de base"), detail: "Lit le japonais et rend chaque mot touchable.", models: ModelSpec.baseKit,
                     own: ModelSpec.baseKit) { OCRModelsSection(group: .ocr) }
        } header: { Label("Lire les pages", systemImage: "book") } footer: {
            Text("Sans ce kit, Apple Vision lit les pages et se trompe plus sur le japonais vertical.")
        }
        Section {
            // Complet contient Rapide : les deux installés, le choix se voit d'un coup d'œil (recette 1.8.4 (137)).
            if ReadingKit.allCases.filter({ $0.isInstalled(in: downloads.store) }).count > 1 { ReadingKitPicker() }
            AIKitRow(title: String(localized: "Rapide"), detail: "Lit le texte, les tableaux et les images.", models: [.ovisocr3], own: [.ovisocr3],
                     inUse: kit == .fast, use: { kitChoice = ReadingKit.fast.rawValue }) { reading }
            AIKitRow(title: String(localized: "Complet"), detail: "Rapide, plus une relecture des tableaux, des furigana et du texte vertical.",
                     models: ModelSpec.duoModels, own: [.paddleocrvl],
                     inUse: kit == .auto, use: { kitChoice = ReadingKit.auto.rawValue }) { reading }
            // Plus proposé, mais montré tant qu'il est là : il peut être celui qui lit.
            if downloads.installed.contains(ModelSpec.ovisocr2.id) {
                AIKitRow(title: ReadingKit.ovis2.title, detail: "Remplacé par Rapide et Complet.", models: [.ovisocr2], own: [.ovisocr2],
                         inUse: kit == .ovis2, use: { kitChoice = ReadingKit.ovis2.rawValue }) { OCRModelsSection(group: .ai) }
            }
            if kit != nil { Toggle("Lire tout le livre dès l'import", isOn: $autoScan) }
        } header: { Label("Kit IA : relire et proposer des corrections", systemImage: "sparkles") } footer: {
            Text("Complet contient Rapide : inutile d'installer les deux.")
        }
        Section {
            AIKitRow(title: "Qwen3.5-4B", detail: "Pages et mots. Sert aussi à discuter.", models: [.qwen35chat4b], own: [.qwen35chat4b],
                     inUse: translator == ModelSpec.qwen35chat4b.id, use: { translatorChoice = ModelSpec.qwen35chat4b.id }) { translation }
            AIKitRow(title: "Hy-MT3 7B", detail: "Se trompe moins sur les pages, mais plus lourd.", models: [.hymt3], own: [.hymt3],
                     inUse: translator == ModelSpec.hymt3.id, use: { translatorChoice = ModelSpec.hymt3.id }) { translation }
        } header: { Label("Traduire", systemImage: "character.bubble") } footer: {
            Text("« Utilisé » : le modèle qui traduit les pages. Pour un mot, le choix se fait dans sa fiche.")
        }
        if ownerUnlocked {
            Section {
                chatModel(.qwen35chat4b, "Qwen3.5-4B") { Text("Le même que pour traduire : rien de plus à télécharger.") }
                chatModel(.gemma4e4bheretic, "Gemma 4 E4B Heretic") { Text("Meilleur en japonais aux essais, mais plus lourd. Il se télécharge depuis le menu des modèles du chat.") }
            } header: { Label("Discuter", systemImage: "bubble.left.and.bubble.right") }
        }
    }

    private func chatModel(_ spec: ModelSpec, _ name: String, detail: () -> Text) -> some View {
        NavigationLink { AIModelDetailView(spec: spec) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: name).font(.body.weight(.semibold))
                    detail().font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if downloads.installed.contains(spec.id) {
                    HStack(spacing: 5) { Image(systemName: "checkmark"); Text("Prêt") }.font(.footnote).foregroundStyle(.green)
                } else {
                    Text("Pas installé").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private func size(_ bytes: Int64?) -> some View {
        if let bytes { Text(verbatim: StorageUsage.format(bytes)) } else { Text(verbatim: "—") }
    }

    private func measure() async {
        let root = downloads.store.root
        used = await Task.detached(priority: .utility) { StorageUsage.size(of: root) }.value
        let home = URL(fileURLWithPath: NSHomeDirectory())
        free = (try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }
}

/// Un kit ou un modèle : installé et utilisé, ou ce qu'il reste vraiment à télécharger. Progression, « Annuler » et erreur ne
/// concernent que `own` : Complet et Rapide partagent OvisOCR3, dont l'avancement s'affiche sur la ligne de Rapide.
private struct AIKitRow<Detail: View>: View {
    let title: String
    let detail: LocalizedStringKey
    let models: [ModelSpec]
    let own: [ModelSpec]
    var inUse = false
    /// `nil` : rien à choisir, le kit sert dès qu'il est installé.
    var use: (() -> Void)?
    @ViewBuilder let destination: Detail
    @ObservedObject private var downloads = ModelDownloads.shared

    private var missing: [ModelSpec] { models.filter { !downloads.installed.contains($0.id) } }
    /// À lancer : absents, et pas déjà en route.
    private var pending: [ModelSpec] { missing.filter { downloads.progress[$0.id] == nil } }

    var body: some View {
        NavigationLink {
            ThemedForm { destination }.navigationTitle(Text(verbatim: title)).navigationBarTitleDisplayMode(.inline)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { name.fixedSize(horizontal: true, vertical: false); Spacer(minLength: 0); state }
                    VStack(alignment: .leading, spacing: 8) { name; state }
                }
                if let progress = downloads.progress(of: own) {
                    HStack {
                        ProgressView(value: progress)
                        Text(verbatim: "\(Int(progress * 100)) %").font(.caption.monospacedDigit())
                        Button("Annuler", role: .destructive) { own.forEach(downloads.cancel) }.font(.caption).buttonStyle(.borderless)
                    }
                }
                // Une fois chaque message : sans internet, deux modèles échouent avec le même.
                ForEach(Array(Set(own.compactMap { downloads.errors[$0.id] })).sorted(), id: \.self) { Text("Échec : \($0)").font(.caption).foregroundStyle(.red) }
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        }
    }

    private var name: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(verbatim: title).font(.body.weight(.semibold))
                if inUse {
                    Text("Utilisé").font(.caption).padding(.horizontal, 7).padding(.vertical, 2)
                        .foregroundStyle(Atelier.Tint.ai).background(Atelier.Tint.ai.opacity(0.15), in: Capsule())
                }
            }
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var state: some View {
        if missing.isEmpty {
            HStack(spacing: 10) {
                // Pas de `Label` : dans une liste, il élargit son icône et fait partir de là le trait sous la ligne.
                HStack(spacing: 5) {
                    Image(systemName: "checkmark")
                    Text("Installé · \(StorageUsage.format(models.reduce(0) { $0 + downloads.store.installedSize($1) }))")
                }
                    .font(.footnote).foregroundStyle(.green)
                if !inUse, let use { Button("Utiliser", action: use).buttonStyle(.bordered) }
            }
        } else if !pending.isEmpty {
            Button { pending.forEach(downloads.start) } label: {
                let size = StorageUsage.format(downloads.store.remainingSize(pending))
                if missing.count < models.count { Text("Compléter · \(size)") } else { Text("Installer · \(size)") }
            }
            .buttonStyle(.bordered)
        } else if downloads.progress(of: own) == nil {
            Text("Attend la fin de Rapide").font(.footnote).foregroundStyle(.secondary)
        }
    }
}
#endif
