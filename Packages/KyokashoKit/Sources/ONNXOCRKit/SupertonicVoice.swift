// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59
// Adapté de l'exemple Swift de supertone-inc/supertonic (MIT, Copyright (c) 2025 Supertone Inc.) :
// préparation du texte et enchaînement des quatre réseaux repris ; tableaux à plat, erreurs au lieu de `fatalError`.

import Foundation

/// Voix Supertonic 3 (Supertone, OpenRAIL-M) : texte → son, sur le CPU avec ONNX Runtime (PLAN-VOIX-001, option B).
///
/// Mémoire : les quatre réseaux (≈ 400 Mo) restent chargés tant que l'objet vit. L'appelant le garde le temps d'une
/// lecture puis le relâche ; rien n'est mis en cache ici (le chat MLX prend déjà 3,4 à 3,9 Go).
/// Une instance n'est utilisée que par un fil à la fois (`ONNXModel` verrouille chaque appel).
public final class SupertonicVoice: @unchecked Sendable {
    /// Styles de voix fournis : F = femme, M = homme.
    public static let styles = ["F1", "F2", "F3", "F4", "F5", "M1", "M2", "M3", "M4", "M5"]
    /// Langues comprises par le modèle (liste du code d'origine, `na` exclu).
    static let languages: Set<String> = ["en", "ko", "ja", "ar", "bg", "cs", "da", "de", "el", "es", "et", "fi", "fr", "hi",
                                         "hr", "hu", "id", "it", "lt", "lv", "nl", "pl", "pt", "ro", "ru", "sk", "sl", "sv",
                                         "tr", "uk", "vi"]

    public enum Failure: Error { case unknownStyle, unknownLanguage, badFile }

    public let sampleRate: Int
    private let chunk: Int, latentDim: Int
    private let indexer: [Int64]
    private let ttl: [Float], ttlShape: [Int], dp: [Float], dpShape: [Int]
    private let duration, encoder, estimator, vocoder: ONNXModel

    /// Charge les réseaux et le style `style` depuis le dossier du modèle (fichiers de `ModelSpec.supertonic`).
    public init(directory: URL, style: String, threads: Int = 2) throws {
        guard Self.styles.contains(style) else { throw Failure.unknownStyle }
        struct Config: Decodable {
            struct AE: Decodable { let sample_rate: Int; let base_chunk_size: Int }
            struct TTL: Decodable { let chunk_compress_factor: Int; let latent_dim: Int }
            let ae: AE; let ttl: TTL
        }
        struct Style: Decodable {
            struct Part: Decodable { let data: [[[Float]]]; let dims: [Int] }
            let style_ttl: Part; let style_dp: Part
        }
        let file = { (name: String) in directory.appendingPathComponent(name) }
        let config = try JSONDecoder().decode(Config.self, from: Data(contentsOf: file("tts.json")))
        sampleRate = config.ae.sample_rate
        chunk = config.ae.base_chunk_size * config.ttl.chunk_compress_factor
        latentDim = config.ttl.latent_dim * config.ttl.chunk_compress_factor
        indexer = try JSONDecoder().decode([Int64].self, from: Data(contentsOf: file("unicode_indexer.json")))
        let s = try JSONDecoder().decode(Style.self, from: Data(contentsOf: file("voice-\(style).json")))
        ttl = s.style_ttl.data.flatMap { $0.flatMap { $0 } }; ttlShape = s.style_ttl.dims
        dp = s.style_dp.data.flatMap { $0.flatMap { $0 } }; dpShape = s.style_dp.dims
        guard ttl.count == ttlShape.reduce(1, *), dp.count == dpShape.reduce(1, *) else { throw Failure.badFile }
        duration = try ONNXModel(path: file("duration_predictor.onnx"), threads: threads)
        encoder = try ONNXModel(path: file("text_encoder.onnx"), threads: threads)
        estimator = try ONNXModel(path: file("vector_estimator.onnx"), threads: threads)
        vocoder = try ONNXModel(path: file("vocoder.onnx"), threads: threads)
    }

    /// Son d'un morceau de texte (une ou quelques phrases), échantillons Float32 mono à `sampleRate`.
    /// `steps` : passes de débruitage (8 = réglage du code d'origine) ; `speed` > 1 parle plus vite.
    public func speak(_ text: String, language: String = "fr", steps: Int = 8, speed: Float = 1.05) throws -> [Float] {
        guard Self.languages.contains(language) else { throw Failure.unknownLanguage }
        try Task.checkCancellation()
        let ids = Self.prepare(text, language: language).unicodeScalars.map { s -> Int64 in
            Int(s.value) < indexer.count ? indexer[Int(s.value)] : -1
        }
        guard !ids.isEmpty else { return [] }
        let textMask = (Array(repeating: Float(1), count: ids.count), [1, 1, ids.count])
        let idsInput = ["text_ids": (ids, [1, ids.count])]
        let seconds = try duration.run(floats: ["style_dp": (dp, dpShape), "text_mask": textMask], ints: idsInput)["duration"]?
            .floats.first
        guard let seconds, seconds > 0 else { return [] }
        let samples = Int(seconds / speed * Float(sampleRate))
        guard let embedding = try encoder.run(floats: ["style_ttl": (ttl, ttlShape), "text_mask": textMask], ints: idsInput)["text_emb"]
        else { throw Failure.badFile }
        // Un seul morceau à la fois : le masque latent est plein (la longueur est la longueur maximale).
        let frames = max(1, (samples + chunk - 1) / chunk)
        var latent = (0..<(latentDim * frames)).map { _ in Self.gaussian() }
        let shape = [1, latentDim, frames]
        for step in 0..<steps {
            try Task.checkCancellation()
            let out = try estimator.run(floats: [
                "noisy_latent": (latent, shape), "text_emb": (embedding.floats, embedding.shape), "style_ttl": (ttl, ttlShape),
                "latent_mask": (Array(repeating: 1, count: frames), [1, 1, frames]), "text_mask": textMask,
                "current_step": ([Float(step)], [1]), "total_step": ([Float(steps)], [1]),
            ])
            guard let next = out["denoised_latent"]?.floats, next.count == latent.count else { throw Failure.badFile }
            latent = next
        }
        try Task.checkCancellation()
        guard let wav = try vocoder.run(floats: ["latent": (latent, shape)])["wav_tts"]?.floats else { throw Failure.badFile }
        return Array(wav.prefix(samples))
    }

    /// Bruit gaussien (Box-Muller), comme le code d'origine.
    private static func gaussian() -> Float {
        let u1 = Float.random(in: 0.0001...1), u2 = Float.random(in: 0...1)
        return (-2 * log(u1)).squareRoot() * cos(2 * .pi * u2)
    }

    /// Texte préparé comme le code d'origine : décomposition NFKD, émojis et symboles retirés, ponctuation finale,
    /// balises de langue. Ajout : les marques Markdown du chat (`*`, `#`, `` ` ``, `_`) ne sont pas lues.
    static func prepare(_ text: String, language: String) -> String {
        var t = String(String.UnicodeScalarView(text.decomposedStringWithCompatibilityMapping.unicodeScalars.filter { s in
            !(0x1F300...0x1FAFF ~= s.value || 0x2600...0x27BF ~= s.value || 0x1F1E6...0x1F1FF ~= s.value)
        }))
        let replacements: [(String, String)] = [
            ("–", "-"), ("‑", "-"), ("—", "-"), ("_", " "), ("\u{201C}", "\""), ("\u{201D}", "\""), ("\u{2018}", "'"),
            ("\u{2019}", "'"), ("´", "'"), ("`", "'"), ("[", " "), ("]", " "), ("|", " "), ("/", " "), ("#", " "), ("→", " "),
            ("←", " "), ("*", ""), ("♥", ""), ("☆", ""), ("♡", ""), ("©", ""), ("\\", ""), ("@", " at "),
            (" ,", ","), (" .", "."), (" !", "!"), (" ?", "?"), (" ;", ";"), (" :", ":"), (" '", "'"),
        ]
        for (old, new) in replacements { t = t.replacingOccurrences(of: old, with: new) }
        while t.contains("\"\"") { t = t.replacingOccurrences(of: "\"\"", with: "\"") }
        while t.contains("''") { t = t.replacingOccurrences(of: "''", with: "'") }
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty, t.range(of: #"[.!?;:,'"\u201C\u201D\u2018\u2019)\]}…。」』】〉》›»]$"#, options: .regularExpression) == nil {
            t += "."
        }
        return "<\(language)>\(t)</\(language)>"
    }

    /// Morceaux à dire un par un : une phrase par morceau (premier son plus tôt), une phrase trop longue coupée aux
    /// virgules puis aux espaces. Les lignes vides séparent aussi.
    public static func pieces(_ text: String, maxLength: Int = 300) -> [String] {
        var result: [String] = []
        for sentence in text.components(separatedBy: .newlines).flatMap(sentences) {
            let s = sentence.trimmingCharacters(in: .whitespaces)
            guard s.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
            if s.count <= maxLength { result.append(s); continue }
            var current = ""
            // Mot plus long que la limite (japonais sans espace) : coupé net, aucun morceau ne dépasse `maxLength`.
            let words = s.split(separator: " ").flatMap { w in stride(from: 0, to: w.count, by: maxLength).map {
                String(w.dropFirst($0).prefix(maxLength)) } }
            for word in words {
                if !current.isEmpty, current.count + word.count + 1 > maxLength { result.append(current); current = "" }
                current += current.isEmpty ? String(word) : " " + word
            }
            if !current.isEmpty { result.append(current) }
        }
        return result
    }

    /// Coupe après . ! ? … 。！？ suivis d'un espace ou de la fin (ou directement pour la ponctuation japonaise).
    private static func sentences(_ line: String) -> [String] {
        var out: [String] = [], current = ""
        let chars = Array(line)
        for (i, c) in chars.enumerated() {
            current.append(c)
            let next = i + 1 < chars.count ? chars[i + 1] : " "
            if "。！？".contains(c) || (".!?…".contains(c) && next == " ") { out.append(current); current = "" }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}
