// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// Texte d'une note. Au-dessus de tout, et fermée seulement une fois le texte écrit puis la liste relue : ouvert entre-temps, le
/// livre (ou ce même texte) repartirait de l'ancien et l'écrirait par-dessus.
struct NoteTextSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let note: PageComment
    let onSaved: () async -> Void
    @State private var text: String
    @State private var saving = false
    @State private var error: String?

    init(note: PageComment, onSaved: @escaping () async -> Void) {
        self.note = note
        self.onSaved = onSaved
        _text = State(initialValue: note.body)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                if let error { Text(verbatim: error).foregroundStyle(.red) }
                TextEditor(text: $text)
                    .scrollContentBackground(.hidden)
                    .foregroundStyle(Atelier.textPrimary)
                    .padding(8)
                    .background(Atelier.surfaceHigh, in: RoundedRectangle(cornerRadius: Atelier.smallRadius, style: .continuous))
            }
            .padding(16)
            .background(Atelier.surface)
            .disabled(saving)
            .navigationTitle("Modifier le texte").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    // Vide : une note sans dessin ne servirait à rien, et la liste ne sait pas s'il y en a un.
                    Button("Enregistrer") { save() }
                        .disabled(saving || text == note.body || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .appDismissDisabled(saving || text != note.body)
        }
    }

    /// Même file d'écriture que les notes du lecteur.
    private func save() {
        saving = true
        error = nil
        model.persist(conclusion: { failure in
            Task { @MainActor in
                if let failure {
                    error = failure.localizedDescription
                    saving = false
                } else {
                    await onSaved()
                    dismiss()
                }
            }
        }) { [id = note.id, text] in try $0.editNote(id: id, body: text) }
    }
}
