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
        installed = Set((ModelSpec.all + [.degan, .supertonic] + ModelSpec.layoutModels).filter { store.isInstalled($0) }.map(\.id))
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
    enum Group { case ocr, ai, translate, layout, sharpen, voice }

    let group: Group
    @ObservedObject private var downloads = ModelDownloads.shared
    @State private var deleting: ModelSpec?

    var body: some View {
        Section {
            switch group {
            case .ocr:
                row(.ndlocr, badge: String(localized: "Recommandé"))
                row(.ppocr5, badge: String(localized: "Optionnel"))
            case .ai:
                row(.glmocr, badge: String(localized: "Optionnel"))
                row(.ovisocr2, badge: String(localized: "Optionnel"))
            case .translate:
                if PageTranslator.models.filter({ downloads.installed.contains($0.id) }).count > 1 { TranslatorPicker() }
                row(.hymt3, badge: String(localized: "Optionnel · lourd"))
                row(.qwen35chat4b, badge: String(localized: "Optionnel"))
            case .layout:
                ForEach(ModelSpec.layoutModels) { spec in row(spec, badge: String(localized: "Optionnel")) }
            case .sharpen:
                row(.degan, badge: String(localized: "Optionnel"))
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
        case .ocr: return String(localized: "1 · Lire le texte des scans (OCR)")
        case .ai: return String(localized: "5 · Relire et vérifier avec l'IA")
        case .translate: return String(localized: "4 · Traduire les pages")
        case .layout: return String(localized: "6 · Mise en forme du texte extrait")
        case .sharpen: return String(localized: "7 · Nettoyer les scans")
        case .voice: return String(localized: "8 · Lire les réponses du chat à voix haute")
        }
    }

    private var footer: String {
        switch group {
        case .ocr:
            return String(localized: "Sans modèle, Apple Vision lit déjà le japonais (moins bien). NDLOCR-Lite est fait pour les livres japonais (colonnes verticales). PP-OCRv5 sert aussi à placer chaque caractère pour le dictionnaire. Choix du moteur : Réglages → IA et texte des pages → Reconnaître le texte des pages → Options OCR avancées, ou le bouton du moteur dans le panneau Texte.")
        case .ai:
            return String(localized: "GLM-OCR relit les lignes douteuses ; OvisOCR2 est l'ancien lecteur, remplacé par le kit de lecture. Un seul modèle IA est chargé à la fois ; tout reste sur l'iPad.")
        case .translate:
            return String(localized: "Hors ligne, une page à la fois. Hy-MT3 se trompe moins ; Qwen3.5 est plus léger et sert aussi au chat du livre.")
        case .layout:
            return String(localized: "Sans modèle, la mise en forme se fait par la géométrie des lignes. Avec un modèle : titres, colonnes, tableaux, légendes repérés sur l'image ; en-têtes et pieds de page écartés. Choix : panneau Texte, mode « Mis en forme » (bouton Géo / PP / YOLO).")
        case .sharpen:
            return String(localized: "Sans modèle, « Papier blanc » et « Noir et blanc net » marchent déjà. DE-GAN rend les caractères noirs et nets sur les vieux scans (moins bon sur les photos). Dans le lecteur : menu « … » → Affichage → Nettoyage des scans.")
        case .voice:
            return String(localized: "Sans modèle, le chat lit avec les voix de l'iPad. Avec Supertonic 3 : voix plus naturelle, choisie dans IA et outils hors ligne → Consignes et paramètres du chat → Lecture à voix haute. Pour garder assez de mémoire, le modèle du chat est libéré pendant la lecture, puis rechargé à la question suivante.")
        }
    }

    private func row(_ spec: ModelSpec, badge: String? = nil) -> some View {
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
            if let p = downloads.progress[spec.id] {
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
            if let error = downloads.errors[spec.id] {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(.vertical, 4)
    }

    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    private static func short(_ url: URL) -> String { (url.host ?? "") + url.path }
}

/// Moteurs à proposer dans les menus « Moteur » : ceux qui marchent tout de suite + modèles installés.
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
