// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Échange réversible jusqu'au commit SQL. Chaque renommage reste sur le volume de sa cible.
public enum PackageExchange {
    public static func install(pdf: URL, analysis: URL, report: URL, drafts: URL,
                               source: URL, readings: [String: URL], newReport: URL?, texts: [Int: String],
                               failure: (Error) -> Void, commit: () throws -> Void) throws {
        let fm = FileManager.default
        var staged: [(target: URL, file: URL?)] = []
        var originals: [(target: URL, file: URL)] = []
        var installed: [URL] = []
        func prepare(_ target: URL, present: Bool = true, write: (URL) throws -> Void) throws {
            let parent = target.deletingLastPathComponent()
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            let file = present ? parent.appendingPathComponent(".package-\(UUID())") : nil
            staged.append((target, file))
            if let file { try write(file) }
        }
        func discard(_ url: URL) {
            do { try fm.removeItem(at: url) }
            catch CocoaError.fileNoSuchFile { return }
            catch { failure(error) }
        }
        defer { for item in staged { if let file = item.file { discard(file) } } }
        try prepare(pdf) { try fm.copyItem(at: source, to: $0) }
        try prepare(analysis) { directory in
            try fm.createDirectory(at: directory, withIntermediateDirectories: false)
            for (name, file) in readings { try fm.copyItem(at: file, to: directory.appendingPathComponent(name)) }
        }
        try prepare(report, present: newReport != nil) { if let newReport { try fm.copyItem(at: newReport, to: $0) } }
        try prepare(drafts, present: !texts.isEmpty) { try NoteDraftStore.encode(texts).write(to: $0) }
        do {
            for (target, file) in staged {
                let old = target.deletingLastPathComponent().appendingPathComponent(".previous-\(UUID())")
                if fm.fileExists(atPath: target.path) {
                    try fm.moveItem(at: target, to: old)
                    originals.append((target, old))
                }
                if let file {
                    try fm.moveItem(at: file, to: target)
                    installed.append(target)
                }
            }
            try commit()
        } catch {
            for target in installed.reversed() { discard(target) }
            // Continuer même si une restauration échoue ; ne jamais purger les originaux restants.
            for (target, old) in originals.reversed() {
                do { try fm.moveItem(at: old, to: target) } catch { failure(error) }
            }
            throw error
        }
        for item in originals { discard(item.file) }
    }
}
