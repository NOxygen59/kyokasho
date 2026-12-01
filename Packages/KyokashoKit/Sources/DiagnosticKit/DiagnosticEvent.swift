// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Niveau d'une ligne du journal (demande du 10/11/2026) : l'ancien format ne disait pas si une ligne était une
/// simple étape ou une erreur, et il fallait lire le message pour le deviner. Déplacé de `ReaderCore` (PLAN-DIAG-001,
/// E1) ; `ReaderCore.DiagnosticLevel` en reste un alias.
public enum DiagnosticLevel: String, Sendable, CaseIterable {
    case info, alerte, erreur
}

/// Zone du journal : liste **fermée** (PLAN-DIAG-001, DEC-01). Les valeurs brutes sont celles des anciennes lignes,
/// pour que les outils de lecture (`docs/DEBOGAGE.md`) continuent de filtrer pareil.
public enum DiagnosticZone: String, Sendable, CaseIterable {
    // `mémoire` garde son accent : c'est le nom lu par le moniteur d'activité (`DiagnosticThreadMonitor.Category`).
    case app, ui, journal, diagnostic, memoire = "mémoire", cpu, cpuPersistant = "cpu-persistant", energie, performances
    case bibliotheque, importation = "import", export, sauvegarde, drive, pages, analyse, scan, verif
    case lecteur, panneau, affichage, gestes, clavier, notes, furigana
    case ocr, ocrScroll = "ocr-scroll", ocrUI = "ocr-ui", ocrPanel = "ocr-panel", relecture, miseEnPage = "miseenpage"
    case ia, mlx, chat, modeles, traduction
    case dictionnaire, lookup, lookupWeb = "lookup-web", mecab, cartes, revision

    /// Ancienne zone écrite en texte libre → zone fermée ; une zone inconnue devient `app` (rien ne se perd :
    /// la ligne reste, seule sa zone est générique).
    public static func legacy(_ area: String) -> DiagnosticZone {
        DiagnosticZone(rawValue: area) ?? legacyAliases[area] ?? .app
    }

    /// Anciennes zones écrites avec des accents (relevé du 25/11 dans `App/`).
    static let legacyAliases: [String: DiagnosticZone] = [
        "bibliothèque": .bibliotheque, "memoire": .memoire, "énergie": .energie, "révision": .revision,
    ]
}

/// Issue d'une étape : une opération a exactement **une** issue terminale (`succes`, `erreur`, `annule`, `refus`,
/// `repli`) ; `debut` et `etape` la précèdent.
public enum DiagnosticOutcome: String, Sendable, CaseIterable {
    case debut, etape, succes, erreur, annule, refus, repli
}

/// Cause d'un échec : codes **fermés** (DEC-01). Une erreur système garde seulement son domaine et son numéro, jamais
/// son message (`localizedDescription` peut contenir un chemin ou un nom de fichier).
public enum DiagnosticCause: Sendable, Equatable {
    case aucune, inconnue, lecture, ecriture, introuvable, permission, annulee, donneesInvalides, memoire, delai, doublon
    /// Erreur d'un autre module : domaine **attesté** (`DiagnosticDomain`, jamais construit depuis un texte) et numéro.
    case systeme(domain: DiagnosticDomain, code: Int)

    /// Cause tirée d'une erreur : annulation reconnue, sinon domaine et numéro seulement.
    ///
    /// Provenance du domaine (PLAN-DIAG-001 E4, revue R2 Codex du contrat v2, point 4) : un domaine n'est gardé que s'il
    /// est **attesté par le type** — erreur Swift du code (`Module.Type`, dérivé du type, jamais d'une donnée) ou domaine
    /// système connu. Un `NSError` construit à la main avec un autre domaine (qui pourrait venir d'une donnée, même s'il a
    /// la forme `Module.Type`) devient `autre` ; seul son numéro reste.
    ///
    /// E4 option A, A1 (AV-DIAG-011) : la réduction est faite par `DiagnosticDomain.reduce(_:)`, **seul** endroit de
    /// production où naît un domaine (l'initialiseur est `private`). Un domaine système n'est gardé que pour une erreur
    /// **attestée** : rangée comme `NSError` (classe, et sur Darwin les types pont Foundation `CocoaError`, `URLError`,
    /// `POSIXError`, `MachError`, mesuré le 01/12) ou type Foundation de la liste fermée (`DecodingError`, `EncodingError`,
    /// qui ne sont pas rangés comme `NSError`) ; un `CustomNSError` qui **déclare** un
    /// domaine système garde l'identité de son type (revue R2 Codex, passage 3, point 2). Sans exception : un tel type qui
    /// déclare le couple Cocoa « annulé par l'utilisateur » reste une panne (`erreur`), pas une annulation (inventaire A1,
    /// condition 3). Domaine et numéro sont lus **une fois** ; la valeur gardée est la **constante** de la liste, jamais
    /// une relecture de l'erreur.
    public static func from(_ error: Error) -> DiagnosticCause { DiagnosticDomain.reduce(error) }

    /// Annulation reconnue (une seule règle pour toutes les entrées d'un parcours, AV-DIAG-011) : Swift (`annulee`),
    /// Cocoa `NSUserCancelledError`, `URLError(.cancelled)`. Les replis E3 gardent leur texte : seule l'issue E4 en dépend.
    public var isCancellation: Bool {
        switch self {
        case .annulee: return true
        case .systeme(let domain, let code):
            return (domain.raw == NSCocoaErrorDomain && code == NSUserCancelledError)
                || (domain.raw == NSURLErrorDomain && code == URLError.cancelled.rawValue)
        default: return false
        }
    }

    /// Texte de la ligne : un mot fixe, ou `domaine#numéro`. Le domaine est nettoyé (lettres, chiffres, `._-`)
    /// et borné : il vient d'un type, pas des données, mais une ligne de journal ne doit jamais pouvoir se couper.
    public var text: String {
        switch self {
        case .aucune: return "aucune"
        case .inconnue: return "inconnue"
        case .lecture: return "lecture"
        case .ecriture: return "ecriture"
        case .introuvable: return "introuvable"
        case .permission: return "permission"
        case .annulee: return "annulee"
        case .donneesInvalides: return "donnees-invalides"
        case .memoire: return "memoire"
        case .delai: return "delai"
        case .doublon: return "doublon"
        case .systeme(let domain, let code):
            return "\(domain.text)#\(code)"
        }
    }
}

/// Domaine d'une cause `systeme` : **non constructible depuis un texte** (E4 option A, A1, AV-DIAG-011). Il naît
/// seulement dans `reduce(_:)`, appelée par `DiagnosticCause.from(_:)` (domaine système attesté par le type de l'erreur,
/// ou identité du type) ;
/// les tests passent par la porte `@_spi(Testing) test(_:)`, interdite hors des cibles de tests
/// (`tests/test_diagnostic_cause_closed.py`). Le rendu reste borné (`safeDomain`), en défense.
public struct DiagnosticDomain: Sendable, Hashable {
    let raw: String
    /// `private` : seules `reduce(_:)` et la porte de test, **dans ce type**, créent un domaine. Aucune extension de
    /// `DiagnosticDomain` n'est permise (contrôle `tests/test_diagnostic_cause_closed.py`).
    private init(attested raw: String) { self.raw = raw }

    /// Réduction d'une erreur en cause (appelée seulement par `DiagnosticCause.from(_:)`) : voir sa documentation.
    static func reduce(_ error: Error) -> DiagnosticCause {
        if error is CancellationError { return .annulee }
        let ns = error as NSError
        let (declared, code) = (ns.domain, ns.code)
        // Attesté : rangé comme `NSError`, ou type Foundation de la liste fermée (`DecodingError`, `EncodingError` : enums
        // Swift non rangés comme `NSError`, dont le pont donne Cocoa 4864/4866 ; lignes E3 inchangées, mesuré le 01/12).
        let attested = Swift.type(of: error) is NSError.Type || error is DecodingError || error is EncodingError
        guard attested else {
            // Erreur Swift : l'identité vient du **type**, jamais du domaine fourni.
            return .systeme(domain: DiagnosticDomain(attested: String(reflecting: Swift.type(of: error))), code: code)
        }
        guard let system = DiagnosticCause.systemDomains.first(where: { $0 == declared }) else {
            return .systeme(domain: DiagnosticDomain(attested: "autre"), code: code)   // `NSError` libre : non attesté
        }
        if system == NSCocoaErrorDomain && code == NSUserCancelledError { return .annulee }
        return .systeme(domain: DiagnosticDomain(attested: system), code: code)
    }

    /// **Tests seulement** : domaine attendu dans une assertion.
    @_spi(Testing) public static func test(_ raw: String) -> DiagnosticDomain { DiagnosticDomain(attested: raw) }

    /// Texte de la ligne : domaine système, nom de type d'un module approuvé, sinon `autre`.
    public var text: String { DiagnosticCause.safeDomain(raw) }
}

extension DiagnosticCause {
    /// Domaines gardés tels quels : ceux du système, et les noms de types Swift qualifiés (`Module.Type`, au moins un
    /// point, identifiants seulement). Un domaine choisi à la main (`NSError(domain: titre)`) devient `autre` :
    /// la cause ne peut pas transporter un texte (revue R2 Codex, B-TYPE).
    static let systemDomains: Set<String> = [NSCocoaErrorDomain, NSPOSIXErrorDomain, NSOSStatusErrorDomain, NSURLErrorDomain,
                                            NSMachErrorDomain, "kCFErrorDomainCFNetwork", "GRDB.DatabaseError"]

    /// Modules dont un nom de type peut apparaître comme domaine (le code de l'app, ses paquets et dépendances, la
    /// bibliothèque Swift, et les cibles de tests nommées). Un domaine d'une autre provenance, même de forme `Module.Type`,
    /// devient `autre` au rendu : un `systeme(domain:)` construit à la main ne peut pas faire passer un texte (E4, revue R2
    /// du contrat v3, point 3).
    static let approvedModules: Set<String> = ["Kyokasho", "ReaderCore", "OCRKit", "ReviewKit", "DictionaryKit", "DiagnosticKit",
                                               "GLMOCRKit", "ONNXOCRKit", "MorphologyKit", "YomitanKit", "GRDB", "ZIPFoundation",
                                               "Swift", "Foundation", "_Concurrency", "MLX", "MLXNN", "MLXLMCommon", "MLXVLM",
                                               "MLXLLM", "Tokenizers", "Hub",
                                               "ReaderCoreTests", "DiagnosticKitTests", "PageShiftTests", "YomitanKitTests",
                                               "DictionaryKitTests", "OCRKitTests", "ReviewKitTests", "ONNXOCRKitTests",
                                               "MorphologyKitTests", "BackupIntegrationTests", "GLMOCRKitTests"]

    static func safeDomain(_ domain: String) -> String {
        if systemDomains.contains(domain) { return domain }
        guard let module = domain.split(separator: ".").first.map(String.init),
              approvedModules.contains(module) else { return "autre" }
        let parts = domain.split(separator: ".", omittingEmptySubsequences: false)
        let identifier = { (part: Substring) -> Bool in
            guard let first = part.unicodeScalars.first, CharacterSet.letters.contains(first) || first == "_" else { return false }
            return part.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "_") }
        }
        guard parts.count >= 2, parts.count <= 6, domain.count <= 80, parts.allSatisfy(identifier) else { return "autre" }
        return domain
    }
}

/// Identifiant d'opération : opaque, court, tiré au hasard (jamais dérivé d'un contenu). Une action de l'utilisateur
/// a un seul parent ; ses sous-opérations le citent dans `parent`. Corrélation **probabiliste** (32 bits, collision non
/// contrôlée, aucune probabilité revendiquée) : « une issue » vaut par objet `DiagnosticJourney` ; au journal, `op`
/// relie les lignes d'un même objet tant que deux `op` ne coïncident pas.
public struct DiagnosticOperation: Sendable, Hashable {
    public let raw: UInt32
    public init(raw: UInt32) { self.raw = raw }
    public static func new() -> DiagnosticOperation { DiagnosticOperation(raw: UInt32.random(in: 1...UInt32.max)) }
    public var text: String { String(format: "%08x", raw) }
}

/// Un nombre nommé (pages, lignes, octets…) : le nom est un littéral du code, la valeur un entier.
public struct DiagnosticCount: Sendable {
    public let name: StaticString
    public let value: Int
    public init(_ name: StaticString, _ value: Int) { self.name = name; self.value = value }
}

/// Événement typé du journal (PLAN-DIAG-001, E1). **Aucune chaîne venue des données** : l'étape est un littéral
/// (`StaticString`), la zone, l'issue et la cause sont fermées, le reste est fait de nombres et d'identifiants opaques.
public struct DiagnosticEvent: Sendable {
    public var level: DiagnosticLevel
    public var zone: DiagnosticZone
    public var step: StaticString
    public var outcome: DiagnosticOutcome
    public var cause: DiagnosticCause
    public var op: DiagnosticOperation?
    public var parent: DiagnosticOperation?
    /// Durée sur horloge monotone, en millisecondes.
    public var durationMs: Int?
    /// Empreinte mémoire de l'app, en Mo.
    public var memoryMB: Int?
    public var counts: [DiagnosticCount]
    /// Référence courte et salée d'un document, jamais son titre ni son empreinte.
    public var ref: DiagnosticDocumentRef?

    public init(_ level: DiagnosticLevel, _ zone: DiagnosticZone, _ step: StaticString, outcome: DiagnosticOutcome = .etape,
                cause: DiagnosticCause = .aucune, op: DiagnosticOperation? = nil, parent: DiagnosticOperation? = nil,
                durationMs: Int? = nil, memoryMB: Int? = nil, counts: [DiagnosticCount] = [], ref: DiagnosticDocumentRef? = nil) {
        self.level = level
        self.zone = zone
        self.step = step
        self.outcome = outcome
        self.cause = cause
        self.op = op
        self.parent = parent
        self.durationMs = durationMs
        self.memoryMB = memoryMB
        self.counts = counts
        self.ref = ref
    }
}

/// Référence de document pour un événement : ne se construit que par `DiagnosticCenter.ref(_:)` (ou les tests), jamais
/// depuis une chaîne quelconque (revue R2 Codex, B-TYPE).
public struct DiagnosticDocumentRef: Sendable, Equatable {
    public let text: String
    init(text: String) { self.text = text }
}

/// Référence d'un document dans le journal : six caractères tirés de son identifiant **et d'un sel propre à
/// l'installation**. Les identifiants de documents sont des empreintes du fichier (`DocumentImporter`) : un préfixe
/// brut permettrait de reconnaître un livre d'un journal à l'autre ; avec le sel, la référence ne sert qu'à relier
/// les lignes d'un même journal.
public enum DiagnosticRef {
    public static func short(_ id: String, salt: UInt64) -> String {
        // FNV-1a 64 bits : stable d'une version à l'autre (contrairement à `hashValue`), sans dépendance.
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325 ^ salt
        for byte in id.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(String(hash, radix: 36).suffix(6))
    }
}
