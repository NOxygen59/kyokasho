// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import GLMOCRKit
import DiagnosticKit
import OCRKit
import ONNXOCRKit
import SwiftUI

/// Téléchargements des modèles OCR (à la demande, jamais dans l'app).
@MainActor
final class ModelDownloads: ObservableObject {
    static let shared = ModelDownloads()

    @Published private(set) var progress: [String: Double] = [:]
    @Published private(set) var errors: [String: String] = [:]
    @Published private(set) var installed: Set<String> = []
    private var tasks: [String: Task<Void, Never>] = [:]
    let store = ModelStore.shared

    private init() { refresh() }

    func refresh() {
        installed = Set((ModelSpec.all + [.supertonic] + ModelSpec.layoutModels).filter { store.isInstalled($0) }.map(\.id))
            .union(LocalModels.installed(in: store.root).map(\.id))   // modèles importés (PLAN-MODLOC-001, E3)
    }

    func start(_ spec: ModelSpec) {
        guard tasks[spec.id] == nil else { return }
        errors[spec.id] = nil
        progress[spec.id] = 0
        let store = store
        let percent = PercentGate()
        // La taille distingue les modèles dans le journal ; jamais de nom, d'adresse ni de chemin.
        let journey = DiagnosticJourney(.modeles, "modele_telechargement")
        let size = [DiagnosticCount("mo", Int(spec.totalSize / 1_000_000))]
        tasks[spec.id] = Task {
            do {
                try await store.download(spec) { done, total in
                    let fraction = total > 0 ? Double(done) / Double(total) : 0
                    // Écran mis à jour à chaque % gagné, pas à chaque paquet reçu.
                    guard percent.advance(to: Int(fraction * 100)) else { return }
                    Task { @MainActor in
                        // Valeur arrivée après la fin : ignorée (pas de barre fantôme).
                        guard ModelDownloads.shared.tasks[spec.id] != nil else { return }
                        ModelDownloads.shared.progress[spec.id] = fraction
                    }
                }
                journey.succeed("modele_telechargement", counts: size)
            } catch is CancellationError {
                journey.cancel("modele_telechargement", counts: size)
            } catch let error as URLError where error.code == .cancelled {
                journey.cancel("modele_telechargement", counts: size)
            } catch {
                journey.fail("modele_telechargement", error, counts: size)
                errors[spec.id] = error.localizedDescription
            }
            tasks[spec.id] = nil
            progress[spec.id] = nil
            refresh()
        }
    }

    func cancel(_ spec: ModelSpec) { tasks[spec.id]?.cancel() }

    // Un kit : plusieurs modèles, un seul état.
    func has(_ kit: [ModelSpec]) -> Bool { kit.allSatisfy { installed.contains($0.id) } }

    /// Part reçue des téléchargements en cours du kit ; `nil` : aucun.
    func progress(of kit: [ModelSpec]) -> Double? {
        let active = kit.filter { progress[$0.id] != nil }
        let total = active.reduce(0.0) { $0 + Double($1.totalSize) }
        return total > 0 ? active.reduce(0.0) { $0 + Double($1.totalSize) * (progress[$1.id] ?? 0) } / total : nil
    }

    /// Ce qui manque au kit, sans relancer ce qui est déjà en route.
    func install(_ kit: [ModelSpec]) { kit.filter { !installed.contains($0.id) }.forEach(start) }

    func delete(_ spec: ModelSpec) {
        ONNXEngines.unload()
        Task { await GLMOCREngine.unload() }
        errors[spec.id] = nil
        let journey = DiagnosticJourney(.modeles, "modele_suppression")
        do {
            try store.delete(spec)
            journey.succeed("modele_suppression")
        } catch {
            journey.fail("modele_suppression", error)
            errors[spec.id] = error.localizedDescription
        }
        refresh()
    }
}

/// Réglages → OCR → Modèles.
/// Réglages → IA et texte des pages → IA et outils hors ligne : un groupe par usage (à quoi ça sert, où ça se règle), « Recommandé » ou « Optionnel ».
struct OCRModelsSection: View {
    enum Group { case ocr, ai, translate, layout, voice }

    let group: Group
    @ObservedObject private var downloads = ModelDownloads.shared
    @State private var deleting: ModelSpec?

    var body: some View {
        Section {
            switch group {
            case .ocr:
                ForEach(ModelSpec.baseKit) { row($0, inKit: true) }
                BaseKitActions()
            case .ai:
                // Plus proposé (PLAN-KITS-OCR-001, D3) ; installé, il relit encore les lignes douteuses.
                if downloads.installed.contains(ModelSpec.glmocr.id) { row(.glmocr, badge: String(localized: "Optionnel")) }
                if downloads.installed.contains(ModelSpec.ovisocr2.id) { row(.ovisocr2, badge: String(localized: "Optionnel")) }
            case .translate:
                if PageTranslator.models.filter({ downloads.installed.contains($0.id) }).count > 1 { TranslatorPicker() }
                row(.hymt3, badge: String(localized: "Optionnel · lourd"))
                row(.qwen35chat4b, badge: String(localized: "Optionnel"))
            case .layout:
                ForEach(ModelSpec.layoutModels) { spec in row(spec, badge: String(localized: "Optionnel")) }
            case .voice:
                row(.supertonic, badge: String(localized: "Optionnel"))
            }
        } header: {
            Text(ui: header)
        } footer: {
            Text(ui: footer)
        }
        .confirmationDialog("Supprimer ce modèle ?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Supprimer", role: .destructive) { if let deleting { downloads.delete(deleting) } }
        } message: {
            Text("Tu pourras le retélécharger. Les pages déjà lues restent en cache.")
        }
    }

    private var header: String {
        switch group {
        case .ocr: return String(localized: "Kit de base : lire le japonais")
        case .ai: return String(localized: "Relire et vérifier avec l'IA")
        case .translate: return String(localized: "Traduire les pages")
        case .layout: return String(localized: "Mise en forme du texte extrait")
        case .voice: return String(localized: "Lire les réponses du chat à voix haute")
        }
    }

    private var footer: String {
        switch group {
        case .ocr:
            return String(localized: "Les deux modèles s'installent ensemble : NDLOCR-Lite lit le texte, colonnes verticales comprises, et PP-OCRv5 place chaque caractère pour le dictionnaire. Sans ce kit, Apple Vision lit les pages, moins bien.")
        case .ai:
            return String(localized: "GLM-OCR relit les lignes douteuses. Un seul modèle IA est chargé à la fois ; tout reste sur l'iPad.")
        case .translate:
            return String(localized: "Hors ligne, une page à la fois. Hy-MT3 se trompe moins ; Qwen3.5 est plus léger et sert aussi au chat du livre.")
        case .layout:
            return String(localized: "Sans modèle, la mise en forme se fait par la géométrie des lignes. Avec un modèle : titres, colonnes, tableaux, légendes repérés sur l'image ; en-têtes et pieds de page écartés. Choix : panneau Texte, mode « Mis en forme » (bouton Géo / PP / YOLO).")
        case .voice:
            return String(localized: "Sans modèle, le chat lit avec les voix de l'iPad. Avec Supertonic 3 : voix plus naturelle, choisie dans IA et outils hors ligne → Consignes et paramètres du chat → Lecture à voix haute. Pour garder assez de mémoire, le modèle du chat est libéré pendant la lecture, puis rechargé à la question suivante.")
        }
    }

    /// `inKit` : le modèle s'installe et se supprime avec son kit, jamais seul.
    private func row(_ spec: ModelSpec, badge: String? = nil, inKit: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(spec.title).font(.body.bold())
                if let badge {
                    Text(badge).font(.caption2.bold())
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .foregroundStyle(badge == String(localized: "Recommandé") ? Atelier.onAccentInk : Color.secondary)
                        .background(badge == String(localized: "Recommandé") ? Color.green : Color.secondary.opacity(0.2), in: Capsule())
                }
                Spacer()
                if downloads.installed.contains(spec.id) {
                    Label("Installé", systemImage: "checkmark.circle.fill").labelStyle(.titleAndIcon)
                        .font(.caption.bold()).foregroundStyle(.green)
                }
            }
            Text(spec.summary).font(.footnote).foregroundStyle(.secondary)
            Text("Licence : \(spec.license)").font(.caption2).foregroundStyle(.tertiary)
            // Liens sous chaque modèle : projet d'origine et fichier téléchargé.
            if let home = spec.homepage {
                Link(destination: home) { Label(Self.short(home), systemImage: "link").font(.caption2) }
            }
            if let file = spec.mainDownload {
                Link(destination: file) { Label(Self.short(file), systemImage: "arrow.down.circle").font(.caption2).lineLimit(1) }
            }
            if spec.id == ModelSpec.ndlocr.id, downloads.store.hasNDLOCRv1 {
                Text("L'ancienne version est installée et marche toujours. La nouvelle fait moins de fautes.").font(.caption).foregroundStyle(.secondary)
            }
            if inKit {
                EmptyView()
            } else if let p = downloads.progress[spec.id] {
                HStack {
                    ProgressView(value: p)
                    Text("\(Int(p * 100)) %").font(.caption.monospacedDigit())
                    Button("Annuler") { downloads.cancel(spec) }.buttonStyle(.borderless)
                }
            } else if downloads.installed.contains(spec.id) {
                Button("Supprimer (\(size(downloads.store.installedSize(spec))))", role: .destructive) { deleting = spec }
                    .buttonStyle(.borderless)
            } else {
                Button { downloads.start(spec) } label: {
                    Label("Télécharger (\(size(spec.totalSize)))", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.borderless)
            }
            if !inKit, let error = downloads.errors[spec.id] {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(.vertical, 4)
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }

    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    private static func short(_ url: URL) -> String { (url.host ?? "") + url.path }
}

/// Icônes des lectures, et moteurs du banc d'essai : ceux qui marchent tout de suite + modèles installés.
enum OCREngineMenu {
    /// Icône du moteur (sélecteur du panneau d'étude).
    static func icon(_ id: String?) -> String {
        switch id {
        case OCREngineID.pdfText: return "doc.plaintext"
        case OCREngineID.vision: return "apple.logo"
        case OCREngineID.ndlocr: return "building.columns"
        case OCREngineID.ppocr5: return "text.viewfinder"
        // Pas « sparkles » (mise en page IA, relecture de 6cc15fc, P3-b) ni « wand.and.stars » (autres actions IA, revue
        // DeepSeek de 39d31d3). Choix de NOxygen59 du 08/11/2026 parmi trois symboles iOS 14+ inutilisés ailleurs.
        case OCREngineID.glmocr: return "character.textbox"
        default: return "cpu"
        }
    }

    static var extra: [String] {
        [OCREngineID.ndlocr, OCREngineID.ppocr5, OCREngineID.glmocr].filter { OCRService.engine($0)?.isAvailable == true }
    }
}

/// Installe ou complète un kit : un bouton avec la taille qui reste, puis la progression et « Annuler ».
struct KitInstallButton: View {
    let models: [ModelSpec]
    @ObservedObject private var downloads = ModelDownloads.shared

    var body: some View {
        if let progress = downloads.progress(of: models) {
            HStack {
                ProgressView(value: progress)
                Text(verbatim: "\(Int(progress * 100)) %").font(.caption.monospacedDigit())
                Button("Annuler", role: .destructive) { models.forEach(downloads.cancel) }.font(.caption).buttonStyle(.borderless)
            }
        } else if !downloads.has(models) {
            let size = StorageUsage.format(downloads.store.remainingSize(models))
            Button { downloads.install(models) } label: {
                if models.contains(where: { downloads.installed.contains($0.id) }) { Text("Compléter · \(size)") } else { Text("Installer · \(size)") }
            }
            .buttonStyle(.bordered)
        }
        ForEach(Set(models.compactMap { downloads.errors[$0.id] }).sorted(), id: \.self) { Text("Échec : \($0)").font(.caption).foregroundStyle(.red) }
    }
}

/// Kit de base : installer, compléter ou supprimer les deux modèles d'un bloc.
private struct BaseKitActions: View {
    @ObservedObject private var downloads = ModelDownloads.shared
    @State private var confirming = false

    var body: some View {
        KitInstallButton(models: ModelSpec.baseKit)
        // Aussi après une installation interrompue, ou l'ancienne version de NDLOCR : ce qui prend de la place se retire.
        let used = ModelSpec.baseKit.reduce(Int64(0)) { $0 + downloads.store.installedSize($1) }
        if used > 0, downloads.progress(of: ModelSpec.baseKit) == nil {
            Button("Supprimer (\(StorageUsage.format(used)))", role: .destructive) { confirming = true }
                .confirmationDialog("Supprimer ce kit ?", isPresented: $confirming, titleVisibility: .visible) {
                    Button("Supprimer", role: .destructive) { ModelSpec.baseKit.forEach(downloads.delete) }
                } message: {
                    Text("Tu pourras le retélécharger. Les pages déjà lues restent en cache.")
                }
        }
    }
}

/// Laisse passer une valeur seulement quand le pourcentage change (appelé depuis le fil du téléchargement).
private final class PercentGate: @unchecked Sendable {
    private let lock = NSLock()
    private var last = -1

    func advance(to value: Int) -> Bool {
        lock.withLock {
            guard value != last else { return false }
            last = value
            return true
        }
    }
}
