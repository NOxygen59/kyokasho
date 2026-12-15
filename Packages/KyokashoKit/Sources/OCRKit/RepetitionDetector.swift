// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import CryptoKit
import Foundation

/// Repère une lecture IA « partie en boucle » (PLAN-OVIS-BOUCLES-001, DEC-01 A) : le même bloc de caractères répété à la
/// suite jusqu'à la limite de longueur, ou la même ligne répétée. Fonction pure, sans IA : même texte, même réponse.
/// Travaille en caractères (le japonais n'a pas d'espaces). Les seuils sont réglés sur des exemples inventés tant que
/// DEC-06 (exemples réels) n'est pas fourni ; une fausse alerte reste possible, d'où le choix laissé à l'utilisateur.
public enum RepetitionDetector {
    public enum Signal: String, Codable, Sendable, Equatable {
        /// Un bloc de 1 à 60 caractères répété d'affilée.
        case motif
        /// Une même ligne présente plusieurs fois.
        case ligne
    }

    public struct Finding: Codable, Sendable, Equatable {
        public let signal: Signal
        /// Court extrait de la répétition (40 caractères au plus), pour juger d'un coup d'œil.
        public let excerpt: String
    }

    static let maxBlock = 60
    /// Couverture minimale d'un motif répété : en dessous, c'est une répétition ordinaire (« ははは », « ……… »).
    static let minCoverage = 40
    static let minLineLength = 4
    static let minLineRepeats = 4

    /// Copies d'affilée exigées : plus il est court, plus un bloc se répète naturellement (« ーー », « 々 »).
    static func minRepeats(blockLength: Int) -> Int { blockLength <= 3 ? 8 : 5 }

    /// Premier signal trouvé (motif d'abord), ou nil si le texte ne boucle pas.
    public static func find(in text: String) -> Finding? {
        motif(in: Array(text)) ?? line(in: text)
    }

    /// Un bloc ne compte que s'il porte du texte : une suite de tirets, de barres de tableau, de points ou de « ー »
    /// est de la mise en forme, jamais une boucle.
    static func carriesText(_ block: ArraySlice<Character>) -> Bool {
        block.contains { $0.isLetter && $0 != "ー" && $0 != "ｰ" }
    }

    static func motif(in chars: [Character]) -> Finding? {
        guard chars.count >= minCoverage else { return nil }
        for length in 1...min(maxBlock, chars.count / 2) {
            // `run` = nombre de positions consécutives où chars[i] == chars[i + length] : une suite de `run` égalités
            // couvre `run + length` caractères, soit `run / length + 1` copies du bloc.
            var run = 0
            for i in 0..<(chars.count - length) {
                if chars[i] == chars[i + length] {
                    run += 1
                    let copies = run / length + 1, start = i + 1 - run
                    if copies >= minRepeats(blockLength: length), run + length >= minCoverage,
                       carriesText(chars[start..<start + length]) {
                        let block = String(chars[start..<start + length])
                        return Finding(signal: .motif, excerpt: String(String(repeating: block, count: 3).prefix(40)))
                    }
                } else {
                    run = 0
                }
            }
        }
        return nil
    }

    static func line(in text: String) -> Finding? {
        var counts: [String: Int] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.count >= minLineLength, carriesText(ArraySlice(Array(line))) else { continue }
            counts[line, default: 0] += 1
            if counts[line] == minLineRepeats { return Finding(signal: .ligne, excerpt: String(line.prefix(40))) }
        }
        return nil
    }

    /// Page en boucle : numéro (index), puis ce qui boucle, dans l'ordre lecture, traductions.
    public struct PageLoop: Codable, Sendable, Equatable {
        /// Lecteur en boucle (`ovisocr2`, `fr`, `en`), son signal et l'empreinte du texte examiné.
        public struct Source: Codable, Sendable, Equatable {
            public let reader: String
            public let finding: Finding
            public let digest: String
            /// Lecture cachée par une correction à la main : gardée, mais ni montrée ni comptée (voir `LoopCheck`).
            public var hidden: Bool?
        }

        public var page: Int
        public var sources: [Source]
    }

    /// Empreinte d'un texte : dit s'il a changé, sans le garder.
    static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Résultat d'un parcours : pages suspectes, textes examinés (0 : rien à examiner, ce qui n'est pas « aucune
    /// boucle », revue Codex B1 passage 2), et textes présents mais illisibles (recherche alors incomplète).
    public struct Scan: Sendable {
        public let loops: [PageLoop]
        public let examined: Int
        /// Textes présents mais illisibles : page, puis lecteurs.
        public let unread: [Int: Set<String>]
        /// Pages dont la lecture n'a pas été examinée, parce que corrigée à la main.
        public let corrected: Set<Int>
        let ocrReader: String
        public var unreadable: Int { unread.values.reduce(0) { $0 + $1.count } }

        /// Résultat publié : sans les lectures Ovis des pages corrigées à la main depuis leur examen (revue Codex B2,
        /// passage 2) ; les traductions trouvées restent.
        public func dropping(reader: String, where corrected: (Int) -> Bool) -> Scan {
            var skipped = self.corrected
            let kept: [PageLoop] = loops.compactMap { loop in
                guard corrected(loop.page) else { return loop }
                skipped.insert(loop.page)
                let sources = loop.sources.filter { $0.reader != reader }
                return sources.isEmpty ? nil : PageLoop(page: loop.page, sources: sources)
            }
            return Scan(loops: kept, examined: examined, unread: unread, corrected: skipped, ocrReader: ocrReader)
        }
    }

    /// Parcourt toutes les pages d'un document (lecture seule). `read(page, lecteur)` rend le texte brut enregistré par
    /// ce lecteur, nil s'il n'existe pas (absence normale), ou lève s'il est illisible (compté, jamais pris pour une page
    /// saine : revue Codex B1). La lecture d'une page corrigée à la main (`corrected`) n'est pas examinée (DEC-04 : jamais
    /// relue par Ovis), ses traductions le sont ; `corrected` est revu après la lecture, pour une correction écrite
    /// entre-temps (revue Codex B2). `cancelled` arrête le parcours entre deux pages.
    public static func scan(pageCount: Int, readers: [String], ocrReader: String,
                            read: (Int, String) throws -> String?, corrected: (Int) -> Bool,
                            cancelled: () -> Bool = { false }) -> Scan {
        scan(pages: Array(0..<max(0, pageCount)), readers: readers, ocrReader: ocrReader, read: read, corrected: corrected, cancelled: cancelled)
    }

    /// Même examen, pour ces pages seulement (textes changés depuis la dernière recherche).
    public static func scan(pages: [Int], readers: [String], ocrReader: String,
                            read: (Int, String) throws -> String?, corrected: (Int) -> Bool,
                            cancelled: () -> Bool = { false }) -> Scan {
        var loops: [PageLoop] = []
        var unread: [Int: Set<String>] = [:]
        var skipped: Set<Int> = []
        var examined = 0
        for page in pages {
            if cancelled() { break }
            var sources: [PageLoop.Source] = []
            for reader in readers {
                if reader == ocrReader, corrected(page) { skipped.insert(page); continue }
                let text: String?
                do { text = try read(page, reader) } catch { unread[page, default: []].insert(reader); continue }
                guard let text else { continue }
                examined += 1
                guard let finding = find(in: text) else { continue }
                if reader == ocrReader, corrected(page) { skipped.insert(page); continue }
                sources.append(.init(reader: reader, finding: finding, digest: digest(text)))
            }
            if !sources.isEmpty { loops.append(PageLoop(page: page, sources: sources)) }
        }
        return Scan(loops: loops, examined: examined, unread: unread, corrected: skipped, ocrReader: ocrReader)
    }
}
