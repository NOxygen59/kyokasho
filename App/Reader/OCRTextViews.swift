// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import OCRKit
import ReaderCore
import SwiftUI

/// « Comparer » : texte de deux moteurs côte à côte pour la page lue.
struct CompareEnginesView: View {
    @ObservedObject var reader: ReaderController
    @Environment(\.dismiss) private var dismiss
    @State private var results: [String: Result<OCRPage, Error>] = [:]
    private let engines = [OCREngineID.pdfText, OCREngineID.vision] + OCREngineMenu.extra

    var body: some View {
        NavigationStack {
            HStack(alignment: .top, spacing: 0) {
                ForEach(engines, id: \.self) { engine in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(OCREngineID.displayName(engine)).font(.headline)
                        switch results[engine] {
                        case nil:
                            ProgressView()
                        case .failure(let error)?:
                            Text(error.localizedDescription).foregroundStyle(.secondary)
                        case .success(let page)?:
                            Text("\(page.durationMs) ms · \(page.lines.count) lignes").font(.caption).foregroundStyle(.secondary)
                            if let other = otherText(than: engine) {
                                Text("Écart avec l'autre moteur : \(Int((CharacterErrorRate.cer(reference: other, hypothesis: page.text) * 100).rounded())) %")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            ScrollView {
                                Text(page.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    if engine != engines.last { Divider() }
                }
            }
            .navigationTitle("Comparer — page \(reader.document.pageLabel(reader.currentSourcePage))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
            .task {
                for engine in engines {
                    do { results[engine] = .success(try await reader.ocr(engine: engine)) }
                    catch { results[engine] = .failure(error) }
                }
            }
        }
    }

    private func otherText(than engine: String) -> String? {
        for e in engines where e != engine {
            if case .success(let page)? = results[e] { return page.text }
        }
        return nil
    }
}
