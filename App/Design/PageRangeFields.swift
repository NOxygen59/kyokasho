// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import ReaderCore
import SwiftUI

/// « De la page … à la page … » : numéro à taper, boutons + et − gardés. Une première page tapée au-delà de la dernière
/// pousse la dernière, sinon il faudrait toujours changer la dernière d'abord.
struct PageRangeFields: View {
    @Binding var first: Int
    @Binding var last: Int
    let count: Int

    var body: some View {
        let count = max(1, count)
        PageNumberRow(title: String(localized: "De la page"), value: $first, range: 1...count)
            .onChange(of: first) { if $0 > last { last = $0 } }
        PageNumberRow(title: String(localized: "À la page"), value: $last, range: min(first, count)...count)
    }
}

private struct PageNumberRow: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        Stepper(value: $value, in: range) {
            HStack {
                Text(title)
                TextField("", text: $text)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.center)
                    .font(.body.monospacedDigit())
                    .textFieldStyle(.plain)
                    .padding(.vertical, 6)
                    .frame(width: 84)
                    .background(Atelier.surfaceHigh, in: RoundedRectangle(cornerRadius: Atelier.corner(8), style: .continuous))
                    .focused($focused)
                    .accessibilityLabel(title)
            }
        }
        .onAppear { text = String(value) }
        // Compté pendant la frappe : exporter sans quitter le champ prend bien le numéro tapé.
        .onChange(of: text) { if focused, let typed = PageNumberInput.value($0, in: range) { value = typed } }
        // Pendant la frappe seulement, un début de numéro (« 1 » pour « 12 ») reste affiché tel quel.
        .onChange(of: value) { if !focused || PageNumberInput.value(text, in: range) != $0 { text = String($0) } }
        // Champ quitté : il montre le numéro réellement retenu.
        .onChange(of: focused) { if !$0 { text = String(value) } }
    }
}
