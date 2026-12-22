// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import GLMOCRKit
import OCRKit
import ReaderCore
import SwiftUI

extension ReadingKit {
    var title: String {
        switch self {
        case .auto: return String(localized: "Auto (le plus fiable)")
        case .fast: return String(localized: "Rapide")
        case .ovis2: return String(localized: "Ancien lecteur (OvisOCR2)")
        }
    }
}

/// Kit utilisé pour les prochaines lectures IA, parmi ceux qui sont installés.
struct ReadingKitPicker: View {
    @AppStorage(ReadingKit.key) private var choice = ReadingKit.auto.rawValue
    @ObservedObject private var downloads = ModelDownloads.shared

    var body: some View {
        Picker("Lecture des pages", selection: Binding(get: { _ = choice; return (ReadingKit.current ?? .auto).rawValue }, set: { choice = $0 })) {
            ForEach(ReadingKit.allCases.filter { $0.isInstalled(in: downloads.store) }, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
        }
    }
}

/// Modèle qui traduit, choisi par l'utilisateur (décision de NOxygen59 du 17/12/2026).
struct TranslatorPicker: View {
    @AppStorage(PageTranslator.key) private var choice = ""
    @ObservedObject private var downloads = ModelDownloads.shared

    var body: some View {
        Picker("Traducteur", selection: Binding(get: { _ = choice; return PageTranslator.current?.model.id ?? "" }, set: { choice = $0 })) {
            ForEach(PageTranslator.models.filter { downloads.installed.contains($0.id) }, id: \.id) { Text($0.title).tag($0.id) }
        }
    }
}

/// Un bouton installe tout ce dont la lecture a besoin.
struct ReadingKitSection: View {
    @ObservedObject private var downloads = ModelDownloads.shared
    @State private var confirmingDelete = false

    private var missing: [ModelSpec] { ModelSpec.duoModels.filter { !downloads.installed.contains($0.id) } }

    var body: some View {
        Section {
            if ReadingKit.allCases.filter({ $0.isInstalled(in: downloads.store) }).count > 1 { ReadingKitPicker() }
            let active = ModelSpec.duoModels.filter { downloads.progress[$0.id] != nil }
            if !active.isEmpty {
                let total = active.reduce(Int64(0)) { $0 + $1.totalSize }
                let done = active.reduce(0.0) { $0 + Double($1.totalSize) * (downloads.progress[$1.id] ?? 0) }
                HStack {
                    ProgressView(value: done, total: Double(total))
                    Text("\(Int(done / Double(total) * 100)) %").font(.caption.monospacedDigit())
                    Button("Annuler") { active.forEach(downloads.cancel) }.buttonStyle(.borderless)
                }
            } else if missing.isEmpty {
                Label("Installé", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                install(String(localized: "Installer le kit Auto"), missing)
                if missing.contains(where: { $0.id == ModelSpec.ovisocr3.id }) {
                    install(String(localized: "Installer le kit Rapide seulement"), [.ovisocr3])
                }
            }
            if active.isEmpty, missing.count < ModelSpec.duoModels.count {
                let size = ModelSpec.duoModels.reduce(Int64(0)) { $0 + downloads.store.installedSize($1) }
                Button("Supprimer (\(Self.size(size)))", role: .destructive) { confirmingDelete = true }
            }
            ForEach(ModelSpec.duoModels.compactMap { downloads.errors[$0.id] }, id: \.self) { Text($0).font(.caption).foregroundStyle(.red) }
        } header: {
            Text("3 · Lire les pages avec l'IA (kit)")
        } footer: {
            Text("Auto : une IA lit la page, une deuxième relit les tableaux, les furigana et le texte vertical. Rapide : la première seulement, deux fois moins lourd. Licences : Apache-2.0.")
        }
        .confirmationDialog("Supprimer ce kit ?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Supprimer", role: .destructive) { ModelSpec.duoModels.forEach(downloads.delete) }
        } message: {
            Text("Tu pourras le retélécharger. Les pages déjà lues restent en cache.")
        }
    }

    private func install(_ title: String, _ specs: [ModelSpec]) -> some View {
        Button { specs.forEach(downloads.start) } label: {
            Label("\(title) (\(Self.size(specs.reduce(0) { $0 + $1.totalSize })))", systemImage: "arrow.down.circle")
        }
    }

    private static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}

/// Efface au lancement les fichiers des modèles retirés (`RetiredModel`), une fois la restauration éventuelle finie. Raté : noté,
/// et refait au lancement suivant ; aucun drapeau, une sauvegarde ou une copie qui le ramènerait serait nettoyée aussi.
@MainActor
enum RetiredModelCleanup {
    private static var started = false

    static func run() {
        guard !started, !LibraryBackupService.restoreBlocked else { return }
        started = true
        Task.detached(priority: .utility) {
            do {
                try ScanSharpening.removeRetiredCache()
                guard try RetiredModel.remove() else { return }
                _ = DiagnosticJourney(.modeles, "modele_retire").succeed("modele_retire")
            } catch {
                _ = DiagnosticJourney(.modeles, "modele_retire").fail("modele_retire", error)
            }
        }
    }
}
