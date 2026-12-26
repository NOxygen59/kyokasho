// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import MLXVLM
import OCRKit

/// Traduit une page hors ligne avec le modèle choisi (PLAN-FIN-KITS-001). La mise en page reste entre les mains de
/// `PageTranslation` ; ce type charge le modèle, pose la question et refuse une réponse coupée.
public struct PageTranslator: Sendable {
    /// Du plus fiable au plus léger. Hy-MT3 7B : 39 fautes graves contre 72 pour Qwen3.5 4B au même essai (17/12/2026).
    public static let models: [ModelSpec] = [.hymt3, .qwen35chat4b]

    public static let key = "ai.translator"

    /// Traducteur choisi s'il est installé, sinon le premier qui l'est ; `nil` : aucun.
    public static var current: PageTranslator? {
        pick(UserDefaults.standard.string(forKey: key)) { ModelStore.shared.isInstalled($0) }.map { PageTranslator(model: $0) }
    }

    /// Traducteur de la fiche d'un mot, choisi dans la fiche elle-même.
    public static let wordKey = "ai.wordTranslator"

    /// Traduction d'un mot : celui choisi dans la fiche ; au départ Qwen3.5 4B (NOxygen59, 22/12/2026) ; sinon celui qui est
    /// installé. Le réglage « Traducteur » ne concerne que les pages.
    public static var forWord: PageTranslator? {
        pick(UserDefaults.standard.string(forKey: wordKey) ?? ModelSpec.qwen35chat4b.id) { ModelStore.shared.isInstalled($0) }.map { PageTranslator(model: $0) }
    }

    static func pick(_ choice: String?, installed: (ModelSpec) -> Bool) -> ModelSpec? {
        models.first { $0.id == choice && installed($0) } ?? models.first(where: installed)
    }

    let store: ModelStore
    public let model: ModelSpec

    public init(store: ModelStore = .shared, model: ModelSpec) {
        self.store = store
        self.model = model
    }

    public var isAvailable: Bool { store.isInstalled(model) }
    private var official: Bool { model.id == ModelSpec.hymt3.id }
    /// Poids plus de quoi écrire ; mesuré sur Mac, à confirmer sur l'iPad.
    private var minimumFreeMemory: UInt64 { (official ? 4_700 : 3_800) * 1_048_576 }

    /// Glossaire de départ du domaine (manuel japonais de design d'intérieur) : termes traduits toujours pareil.
    /// Sert à préremplir le lexique modifiable de l'app (`DomainLexicon`), qui le remplace ensuite.
    public static let defaultGlossary: [(String, String)] = [
        ("天井", "plafond"), ("天井裏", "plénum (espace au-dessus du plafond)"), ("小屋裏", "comble"),
        ("小屋組", "charpente de toit"), ("野縁", "tasseau de plafond"), ("野縁受け", "lambourde porteuse de tasseaux"),
        ("吊り木", "suspente en bois"), ("吊りボルト", "tige filetée de suspension"), ("天井板", "panneau de plafond"),
        ("下地材", "matériau d'ossature"), ("軽鉄", "ossature métallique légère"), ("点検口", "trappe de visite"),
        ("照明器具", "luminaire"), ("空調機器", "équipement de climatisation"), ("配管", "tuyauterie"), ("配線", "câblage"),
        ("建具", "menuiserie (portes et fenêtres)"), ("障子", "shōji"), ("襖", "fusuma"), ("和室", "pièce de style japonais"),
        ("引き戸", "porte coulissante"), ("格子戸", "porte à claire-voie"), ("框戸", "porte à cadre et panneaux"),
        ("鏡板戸", "porte à panneau plein"), ("フラッシュ戸", "porte isoplane"), ("外部建具", "menuiserie extérieure"),
        ("舞良戸", "porte mairado (à lattes horizontales)"), ("ガラリ戸", "porte à persiennes"), ("ガラリ", "persiennes"),
        ("ルーバードア", "porte à persiennes (louvre)"), ("フランス戸", "porte-fenêtre"), ("板戸", "porte en planches"),
        ("雨戸", "volet (amado)"), ("鏡板", "panneau plein"), ("連子格子", "claire-voie à lattes (renji)"),
        ("木連格子", "claire-voie en treillis (kitsure)"), ("桟", "traverse"), ("組子", "baguettes du treillis (kumiko)"),
        ("框", "cadre (montants et traverses)"), ("腰板", "soubassement"), ("欄間", "imposte ajourée (ranma)"),
        ("鴨居", "linteau rainuré (kamoi)"), ("敷居", "seuil rainuré (shikii)"), ("床の間", "alcôve (tokonoma)"),
        ("畳", "tatami"), ("押入れ", "placard japonais (oshiire)"), ("縁側", "véranda (engawa)"),
        // Recette 1.8.6 (140) : étiquettes des figures (charpente, assemblages, escalier). Sans contexte, Hy-MT3 rendait
        // 小屋梁 par « poutre de la cabane » et スカーフジョイント par « joint à écharpe ».
        ("小屋梁", "entrait (poutre de toit)"), ("軒桁", "sablière"), ("垂木", "chevron"), ("母屋桁", "panne"), ("棟木", "panne faîtière"),
        ("窓台", "appui de fenêtre"), ("胴差し", "sablière d'étage (dōzashi)"), ("通し柱", "poteau continu"),
        ("大引", "lambourde principale (ōbiki)"), ("大引出し", "grand tiroir"), ("根太", "solive"), ("土台", "lisse basse"),
        ("火打ち土台", "aisselier horizontal de lisse basse"), ("火打土台", "aisselier horizontal de lisse basse"),
        ("火打梁", "aisselier horizontal"), ("筋かい", "contreventement en diagonale"), ("アンカーボルト", "boulon d'ancrage"),
        ("羽子板ボルト", "boulon à platine (hagoita)"), ("コーチボルト", "tire-fond"),
        ("スカーフジョイント", "joint à sifflet"), ("フィンガージョイント", "joint à entures multiples"),
        ("集成材", "bois lamellé-collé"), ("単板積層材", "lamibois (LVL)"), ("合板", "contreplaqué"), ("複合板", "panneau composite"), ("接合板", "plaque d'assemblage"),
        ("石膏ボード", "plaque de plâtre"), ("石こうボード", "plaque de plâtre"), ("プラスターボード", "plaque de plâtre"),
        ("デッキプレート", "bac acier"), ("合成スラブ", "dalle mixte"), ("巾木", "plinthe"), ("幅木", "plinthe"),
        ("踏面", "giron"), ("踏み面", "giron"), ("蹴上げ", "hauteur de marche"), ("蹴上", "hauteur de marche"),
        ("蹴込み板", "contremarche"), ("段鼻", "nez de marche"), ("踊り場", "palier"),
    ]

    /// Structure gardée ; les lignes que l'IA n'a pas su traduire restent en japonais. Annulée, la traduction lève
    /// `CancellationError` : jamais de texte partiel. `antiLoop` : relance d'une page en boucle.
    /// `replacing` : la page a déjà une traduction. Les deux sont refusées si une ligne manque.
    public func translate(markdown: String, into language: TranslationLanguage = .french,
                          glossary: [(String, String)] = defaultGlossary, antiLoop: Bool = false, replacing: Bool = false) async throws -> String {
        let directory = try await prepareTranslator()
        let parameters = { (budget: Int) in
            GenerateParameters(maxTokens: budget, temperature: 0, repetitionPenalty: antiLoop ? 1.1 : official ? 1.05 : nil,
                               repetitionContextSize: antiLoop ? 64 : 20)
        }
        let out = try await GLMModel.using(directory: directory, extraEOSTokens: []) { container in
            try await PageTranslation.translate(markdown) { text, numbered in
                let question = PageTranslation.prompt(text, numbered: numbered, into: language.englishName, glossary: glossary, official: official)
                return try await Self.answer(question, parameters: parameters(min(3000, text.count * 4 + 128)), container: container)
            }
        }
        if out.untranslated > 0, antiLoop || replacing || out.text == markdown { throw TruncatedOutput() }
        return out.text
    }

    private func prepareTranslator() async throws -> URL {
        guard isAvailable else { throw OCRError.modelMissing(model.title) }
        let directory = store.directory(model)
        let status = await GLMModel.shared.status()
        // Déjà en chargement pour une autre demande : la mémoire qu'il prend n'est pas à compter une seconde fois.
        if status.loaded != directory, status.loading != directory {
            // Un modèle de lecture resté chargé sans travail rend d'abord sa mémoire, sinon elle compterait comme occupée.
            await GLMModel.shared.unloadIfIdle()
            if let free = PageVLMReader.availableMemory(), free < minimumFreeMemory {
                throw LocalAINotReady(errorDescription: String(localized: "Pas assez de mémoire libre pour \(model.title) (\(free / 1_048_576) Mo libres). Ferme les autres apps et réessaie.", bundle: .main))
            }
        }
        if official { await HunyuanText.register() }
        return directory
    }

    #if !targetEnvironment(macCatalyst)
    /// Un mot français d'après le sens anglais, un autre d'après le mot japonais seul : NOxygen59 choisit (AV-UX-C-17).
    /// Les deux dans le même chargement. `nil` : pas de sens anglais, ou réponse inutilisable.
    public func frenchWords(_ word: JapaneseHeadword, english sense: String?) async throws -> (english: String?, japanese: String?) {
        try await whileFree { container in
            let parameters = GenerateParameters(maxTokens: 32, temperature: 0)
            var english: String?
            if let sense { english = try await Self.answer(JapaneseHeadword.question(english: sense), parameters: parameters, container: container) }
            try Task.checkCancellation()
            let japanese = try await Self.answer(word.question, parameters: parameters, container: container)
            return (english.flatMap(JapaneseHeadword.phrase), japanese.flatMap(JapaneseHeadword.phrase))
        }
    }

    /// Texte court de la fiche (explication japonaise, phrase d'exemple) en français. `nil` : réponse coupée ou vide.
    public func french(of text: String) async throws -> String? {
        try await whileFree { container in
            let question = PageTranslation.prompt(text, numbered: false, into: TranslationLanguage.french.englishName, glossary: [], official: official)
            let parameters = GenerateParameters(maxTokens: min(1500, text.count * 4 + 128), temperature: 0, repetitionPenalty: official ? 1.05 : nil)
            let answer = try await Self.answer(question, parameters: parameters, container: container)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return answer?.isEmpty == false ? answer : nil
        }
    }

    /// Texte tapé dans le traducteur ; `progress` reçoit ce qui est déjà traduit. `nil` : réponse coupée ou vide.
    public func translate(_ text: String, from source: SpokenLanguage, into target: SpokenLanguage,
                          progress: (String) async -> Void) async throws -> String? {
        try await whileFree { container in
            try await TextTranslation.translate(text, ask: { piece in
                let question = TextTranslation.prompt(piece, from: source, into: target, official: official)
                let parameters = GenerateParameters(maxTokens: min(2_500, piece.count * 4 + 128), temperature: 0, repetitionPenalty: official ? 1.05 : nil)
                return try await Self.answer(question, parameters: parameters, container: container)
            }, progress: progress)
        }
    }

    /// Charge le modèle s'il est libre, puis le rend : une question de la fiche ne coupe jamais une analyse.
    private func whileFree<Answer>(_ ask: (ModelContainer) async throws -> Answer) async throws -> Answer {
        try Task.checkCancellation()
        // Vérifié avant la mémoire : pendant une analyse, « Ferme les autres apps » serait un mauvais conseil.
        try await GLMModel.shared.requireFree(for: store.directory(model))
        let directory = try await prepareTranslator()
        try Task.checkCancellation()
        let container = try await GLMModel.shared.acquireIfFree(directory: directory)
        do {
            try Task.checkCancellation()
            let answer = try await ask(container)
            await GLMModel.shared.release()
            return answer
        } catch {
            await GLMModel.shared.release()
            throw error
        }
    }
    #endif

    public func unload() async { await GLMModel.shared.unload(directory: store.directory(model)) }

    /// `nil` : réponse coupée par la limite de longueur.
    private static func answer(_ question: String, parameters: GenerateParameters, container: ModelContainer) async throws -> String? {
        let user = UserInput(chat: [.user(question)], additionalContext: ["enable_thinking": false])
        return try await withError {
            try await container.perform { context in
                let prepared = try await OCRThreadInstrumentation.measureAsync(.aiPrepare) {
                    try await context.processor.prepare(input: user)
                }
                let result = try OCRThreadInstrumentation.measure(.aiGenerate) {
                    try MLXLMCommon.generate(input: prepared, parameters: parameters, context: context) { (_: [Int]) in Task.isCancelled ? .stop : .more }
                }
                try Task.checkCancellation()
                return result.generationTokenCount >= (parameters.maxTokens ?? .max) ? nil : result.output
            }
        }
    }
}

/// Hy-MT3 (texte seul) rendu lisible par le chargeur commun, qui est celui des modèles à image : architecture déjà portée
/// par `MLXLLM`, et un préparateur sans image, puisque le modèle n'en livre pas.
enum HunyuanText {
    private static let modelType = "hunyuan_v1_dense", processor = "KyokashoTextProcessor"

    /// À appeler avant de charger le modèle ; rappeler ne change rien.
    static func register() async {
        await VLMTypeRegistry.shared.registerModelType(modelType) { data in
            HunyuanModel(try JSONDecoder().decode(HunyuanConfiguration.self, from: data))
        }
        await VLMProcessorTypeRegistry.shared.registerProcessorType(processor) { _, tokenizer in Processor(tokenizer: tokenizer) }
        _ = resolver
    }

    private static let resolver: Void = VLMProcessorLoadingRegistry.shared.register(Resolver())

    private struct Resolver: VLMProcessorLoadingResolver {
        func fallbackProcessorConfiguration(for context: VLMProcessorLoadingContext) throws -> VLMProcessorConfiguration? {
            context.modelType == HunyuanText.modelType ? VLMProcessorConfiguration(data: Data("{}".utf8), processorType: HunyuanText.processor) : nil
        }
    }

    private struct Processor: UserInputProcessor {
        let tokenizer: any Tokenizer
        func prepare(input: UserInput) async throws -> LMInput {
            LMInput(tokens: MLXArray(try tokenizer.applyChatTemplate(messages: DefaultMessageGenerator().generate(from: input),
                                                                     tools: nil, additionalContext: input.additionalContext)))
        }
    }
}

#if !targetEnvironment(macCatalyst)
/// Mot à traduire. Sa question ne contient que lui : ni texte de page, ni définition (celle-ci a sa propre question).
/// Sans lecture : le modèle n'en tient pas compte (40 mots essayés), et une traduction reste ainsi attachée au mot quand
/// un dictionnaire ajouté lui donne sa lecture.
public struct JapaneseHeadword: Hashable, Sendable {
    public let expression: String

    public init?(_ text: String) {
        let word = text.precomposedStringWithCanonicalMapping
        guard (1...48).contains(word.count), word.unicodeScalars.contains(where: {
            (0x3041...0x30ff).contains($0.value) || (0x3400...0x9fff).contains($0.value) ||
            (0xf900...0xfaff).contains($0.value) || (0x20000...0x323af).contains($0.value)
        }), word.allSatisfy({ $0.isLetter || $0.isNumber || "・々ヶー".contains($0) }) else { return nil }
        expression = word
    }

    var question: String {
        return "Translate the following Japanese word into French. Return only the French dictionary headword, without an article or explanation.\n\n" + expression
    }

    /// Question sur le sens anglais du dictionnaire, borné et sur une ligne. La réponse est filtrée par `phrase`.
    static func question(english sense: String) -> String {
        "Translate the following English dictionary definition into French. Return only the French dictionary headword, without an article or explanation.\n\n"
            + sense.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(200)
    }

    /// Première proposition de la réponse : un mot ou une expression courte (« isolation thermique »), sans article.
    static func phrase(_ raw: String) -> String? {
        let first = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: { ";,/(\n".contains($0) }).first ?? ""
        let result = String(first).precomposedStringWithCanonicalMapping.lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "«»“”\". ").union(.whitespaces))
            .replacingOccurrences(of: "^(un|une|le|la|les|des) ", with: "", options: .regularExpression)
        guard (1...64).contains(result.count), result.split(separator: " ").count <= 5,
              result.range(of: #"^[a-zàâäæçéèêëîïôöœùûüÿ]+(?:[-’' ][a-zàâäæçéèêëîïôöœùûüÿ]+)*$"#, options: .regularExpression) != nil else { return nil }
        return result
    }
}
#endif
