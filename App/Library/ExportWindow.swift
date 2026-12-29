// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import ReaderCore
import SwiftUI
import UIKit

/// Dernière étape d'un export (maquette acceptée le 29/12/2026) : garder le fichier dans le dossier de l'app, ou le donner à une autre app.
/// Seul le second choix ouvre une fenêtre d'iPadOS, que l'app n'a pas le droit de dessiner. À montrer avec `appSheet(size: .framed)`.
struct ExportWindow: View {
    private enum Destination { case folder, otherApp }

    /// Fichiers prêts ; l'appelant les efface, s'il le doit, quand la fenêtre se ferme.
    let files: [URL]
    @Environment(\.dismiss) private var dismiss
    @State private var destination = Destination.folder
    @State private var isCopying = false
    @State private var isKept = false
    @State private var isSending = false
    /// iPadOS dit parfois « envoyé » après avoir fermé son partage : la fenêtre part quand les deux sont vrais.
    @State private var isSent = false
    @State private var isBack = false
    @State private var failure: String?

    static let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Exports", isDirectory: true)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Exporter").font(Atelier.display(22)).foregroundStyle(Atelier.textPrimary).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark").font(Atelier.font(18, weight: .semibold)).frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(Atelier.textPrimary).accessibilityLabel("Fermer").disabled(isCopying)
            }
            .padding(.leading, 26).padding(.trailing, 14).padding(.vertical, 8)
            Rectangle().fill(AppStyle.current.edgeColor).frame(height: Atelier.border(1))
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: name).font(Atelier.font(18, weight: .semibold)).foregroundStyle(Atelier.textPrimary).lineLimit(2)
                Text(verbatim: size).font(Atelier.font(15)).foregroundStyle(Atelier.textSecondary).padding(.top, 4)
                Group { if isKept { done } else { choices } }.padding(.top, 18)
                if let failure { Text(verbatim: failure).font(Atelier.font(15)).foregroundStyle(.red).padding(.top, 12) }
                HStack(spacing: 12) {
                    Spacer(minLength: 0)
                    if isKept { Button("OK") { dismiss() }.buttonStyle(WindowButtonStyle()).fixedSize() } else {
                        Button("Annuler") { dismiss() }.buttonStyle(WindowButtonStyle(isCancel: true)).fixedSize().disabled(isCopying)
                        Button("Exporter", action: export).buttonStyle(WindowButtonStyle()).fixedSize().disabled(isCopying)
                    }
                }
                .padding(.top, 24)
            }
            .padding(26)
        }
        .frame(width: 600).layerPanel()
        // Fermée pendant la copie, la fenêtre laissait l'appelant effacer le fichier à copier, et l'échec ne se voyait pas.
        .appDismissDisabled(isCopying)
        .systemSheet(isPresented: $isSending, onDismiss: { isBack = true }) {
            ActivityShareSheet(files: files, onSent: { isSent = true }, onFailure: { failure = String(localized: "Le fichier n'a pas pu être envoyé : \($0.localizedDescription)") })
        }
        .onChange(of: isSent && isBack) { if $0 { dismiss() } }
    }

    private var name: String { files.count == 1 ? files[0].lastPathComponent : String(localized: "Fichiers prêts : \(files.count)") }

    private var size: String {
        files.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }.formatted(.byteCount(style: .file))
    }

    private var choices: some View {
        VStack(spacing: 0) {
            row(.folder, "folder", String(localized: "Garder dans le dossier Kyōkasho"))
            Rectangle().fill(Atelier.hairline).frame(height: 1)
            row(.otherApp, "square.and.arrow.up", String(localized: "AirDrop, Messages, autre app…"), note: String(localized: "ouvre l'iPad"))
        }
        .overlay { RoundedRectangle(cornerRadius: Atelier.smallRadius, style: .continuous).strokeBorder(AppStyle.current.edgeColor, lineWidth: Atelier.border(1)) }
    }

    private func row(_ value: Destination, _ icon: String, _ title: String, note: String = "") -> some View {
        Button { destination = value } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).font(Atelier.font(18)).frame(width: 26)
                Text(verbatim: title).font(Atelier.font(17))
                Spacer(minLength: 12)
                Text(verbatim: note).font(Atelier.font(14)).foregroundStyle(Atelier.textSecondary)
                Image(systemName: "checkmark").font(Atelier.font(15, weight: .semibold)).opacity(destination == value ? 1 : 0)
            }
            .foregroundStyle(Atelier.textPrimary).padding(.horizontal, 18).frame(minHeight: 60).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(destination == value ? .isSelected : [])
    }

    private var done: some View {
        Label("C'est gardé. Dans l'app Fichiers : Sur mon iPad › Kyōkasho › Exports.", systemImage: "checkmark.circle.fill")
            .font(Atelier.font(16)).foregroundStyle(Atelier.textPrimary).fixedSize(horizontal: false, vertical: true)
    }

    private func export() {
        failure = nil
        isBack = false
        if destination == .otherApp { isSending = true } else { keep() }
    }

    private func keep() {
        isCopying = true
        let files = files, journey = DiagnosticJourney(.export, "garder_fichier")
        Task {
            // Une grosse sauvegarde peut prendre du temps : jamais sur le fil de l'écran.
            let result = await Task.detached(priority: .userInitiated) { Result { try ExportFolder.keep(files, in: Self.folder) } }.value
            isCopying = false
            switch result {
            case .success:
                _ = journey.succeed("garder_fichier")
                isKept = true
            case .failure(let error):
                _ = journey.fail("garder_fichier", error)
                failure = String(localized: "Le fichier n'a pas pu être gardé : \(error.localizedDescription)")
            }
        }
    }
}

/// Bouton qui ouvre la fenêtre « Exporter » pour des fichiers déjà prêts.
struct ExportButton<Label: View>: View {
    let files: [URL]
    @ViewBuilder let label: () -> Label
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: { label() }.appSheet(isPresented: $isOpen, size: .framed) { ExportWindow(files: files) }
    }
}
