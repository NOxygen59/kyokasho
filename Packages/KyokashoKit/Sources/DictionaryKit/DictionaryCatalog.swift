// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import ZIPFoundation

/// Dictionnaires téléchargeables dans l'app (Issue #50, plan validé par NOxygen59 le 29/10/2026).
///
/// Aucun dictionnaire n'est dans le dépôt : le catalogue ne garde que l'adresse de l'**index de mise à jour**
/// publié par chaque projet (format Yomitan : `title`, `revision`, `downloadUrl`, `indexUrl`). L'app lit cet index,
/// télécharge le .zip à l'adresse qu'il donne, puis l'importe avec `DictionaryImporter`. Les fichiers changent chaque
/// jour ou chaque mois : une empreinte figée serait toujours fausse ; l'intégrité repose sur HTTPS, la taille
/// attendue et la lecture complète du zip par l'importeur.
public struct CatalogEntry: Equatable, Sendable, Identifiable {
    public enum Role: String, Sendable { case general, names, kanji }
    public enum Language: String, Sendable { case english = "en", french = "fr", japanese = "ja" }

    public let id: String
    public let name: String
    public let summary: String
    public let role: Role
    public let language: Language
    public let indexURL: URL
    /// Taille approximative du .zip (affichage), en octets.
    public let approxBytes: Int64
    public let license: String
    /// Début du titre des versions publiées (« JMdict (French) [2026-10-28] » → « JMdict (French) »).
    public let titlePrefix: String
    public let recommended: Bool
}

public enum DictionaryCatalog {
    public static let entries: [CatalogEntry] = [
        CatalogEntry(id: "jitendex", name: String(localized: "Jitendex", bundle: .main), summary: String(localized: "Dictionnaire japonais → anglais le plus complet, avec exemples (successeur de JMdict).", bundle: .main),
                     role: .general, language: .english, indexURL: URL(string: "https://jitendex.org/static/yomitan.json")!,
                     approxBytes: 39_000_000, license: String(localized: "CC BY-SA 4.0 (JMdict, EDRDG ; Tatoeba)", bundle: .main),
                     titlePrefix: "Jitendex.org", recommended: true),
        CatalogEntry(id: "jmdict-fr", name: String(localized: "JMdict (français)", bundle: .main), summary: String(localized: "Sens en français de JMdict : moins de mots que l'anglais, mais dans ta langue.", bundle: .main),
                     role: .general, language: .french,
                     indexURL: URL(string: "https://github.com/yomidevs/jmdict-yomitan/releases/latest/download/JMdict_french.json")!,
                     approxBytes: 600_000, license: String(localized: "Licence EDRDG (CC BY-SA 4.0) ; traductions françaises : droits de leurs auteurs, usage personnel", bundle: .main),
                     titlePrefix: "JMdict (French)", recommended: true),
        CatalogEntry(id: "jmnedict", name: String(localized: "JMnedict (noms propres)", bundle: .main), summary: String(localized: "Noms de personnes, de lieux et d'entreprises, avec leur lecture.", bundle: .main),
                     role: .names, language: .english,
                     indexURL: URL(string: "https://github.com/yomidevs/jmdict-yomitan/releases/latest/download/JMnedict.json")!,
                     approxBytes: 11_500_000, license: String(localized: "CC BY-SA 4.0 (EDRDG)", bundle: .main), titlePrefix: "JMnedict", recommended: false),
        // PLAN-DICO-FR-001 (NOxygen59, 10/12/2026) : définitions des mots français touchés dans une traduction.
        CatalogEntry(id: "wiktionnaire-fr", name: String(localized: "Wiktionnaire (français → français)", bundle: .main),
                     summary: String(localized: "Définitions des mots français : touche un mot de la traduction pour savoir ce qu'il veut dire. Gros fichier (1,2 Go une fois installé).", bundle: .main),
                     role: .general, language: .french,
                     indexURL: URL(string: "https://huggingface.co/datasets/daxida/wty-release/resolve/main/latest/index/wty-fr-fr-index.json")!,
                     approxBytes: 77_000_000, license: String(localized: "CC BY-SA (contributeurs du Wiktionnaire, via kaikki.org)", bundle: .main),
                     titlePrefix: "wty-fr-fr", recommended: false),
        // Fenêtre Yomitan à onglets (NOxygen59, 25/12/2026) : l'explication du mot en japonais, que l'IA peut traduire.
        CatalogEntry(id: "wiktionnaire-ja", name: String(localized: "Wiktionnaire (japonais → japonais)", bundle: .main),
                     summary: String(localized: "Explications des mots en japonais. La fiche d'un mot propose de les traduire avec l'IA de l'iPad.", bundle: .main),
                     role: .general, language: .japanese,
                     indexURL: URL(string: "https://huggingface.co/datasets/daxida/wty-release/resolve/main/latest/index/wty-ja-ja-index.json")!,
                     approxBytes: 14_500_000, license: String(localized: "CC BY-SA (contributeurs du Wiktionnaire, via kaikki.org)", bundle: .main),
                     titlePrefix: "wty-ja-ja", recommended: false),
        CatalogEntry(id: "kanjidic-fr", name: String(localized: "KANJIDIC (français)", bundle: .main), summary: String(localized: "Fiche de chaque kanji : lectures on et kun, sens en français, traits.", bundle: .main),
                     role: .kanji, language: .french,
                     indexURL: URL(string: "https://github.com/yomidevs/jmdict-yomitan/releases/latest/download/KANJIDIC_french.json")!,
                     approxBytes: 300_000, license: "CC BY-SA 4.0 (EDRDG)", titlePrefix: "KANJIDIC (French)", recommended: true),
        CatalogEntry(id: "kanjidic-en", name: String(localized: "KANJIDIC (anglais)", bundle: .main), summary: String(localized: "Fiche de chaque kanji, sens en anglais (plus complet que le français).", bundle: .main),
                     role: .kanji, language: .english,
                     indexURL: URL(string: "https://github.com/yomidevs/jmdict-yomitan/releases/latest/download/KANJIDIC_english.json")!,
                     approxBytes: 720_000, license: String(localized: "CC BY-SA 4.0 (EDRDG)", bundle: .main), titlePrefix: "KANJIDIC", recommended: false),
    ]

    /// « Jitendex.org [2026-10-03] » → « Jitendex.org » : le titre sans la date de version.
    public static func baseTitle(_ title: String) -> String {
        guard title.hasSuffix("]"), let open = title.lastIndex(of: "[") else { return title.trimmingCharacters(in: .whitespaces) }
        return String(title[..<open]).trimmingCharacters(in: .whitespaces)
    }

    /// Nom court d'un dictionnaire installé, pour sa pastille : « JMdict français », « Jitendex », « Japonais ».
    public static func shortName(_ title: String) -> String {
        if let entry = entry(forInstalledTitle: title) {
            return entry.language == .japanese ? String(localized: "Japonais", bundle: .main) : entry.name.filter { !"()".contains($0) }
        }
        let name = baseTitle(title).replacingOccurrences(of: #"\s*[(（].*$"#, with: "", options: .regularExpression)
        return name.isEmpty ? title : name
    }

    /// Ordre de priorité quand NOxygen59 choisit la langue qui passe en premier (#50, D2) : parmi les places occupées
    /// par des dictionnaires du catalogue, ceux de `first` passent devant les autres langues, chacun gardant son rang
    /// relatif ; les dictionnaires importés à la main (lexique, autres) ne bougent pas.
    public static func ordered(titles: [String], first: CatalogEntry.Language) -> [Int] {
        let language = titles.map { entry(forInstalledTitle: $0)?.language }
        let slots = language.indices.filter { language[$0] != nil }
        let refill = slots.filter { language[$0] == first } + slots.filter { language[$0] != first }
        var order = Array(titles.indices)
        for (slot, index) in zip(slots, refill) { order[slot] = index }
        return order
    }

    /// Entrée du catalogue d'un dictionnaire installé (par son titre), s'il en vient.
    public static func entry(forInstalledTitle title: String) -> CatalogEntry? {
        let base = baseTitle(title)
        return entries.first { $0.titlePrefix == base }
    }
}

/// Index de mise à jour publié avec chaque dictionnaire Yomitan (même contenu que `index.json` dans le zip).
public struct YomitanIndex: Decodable, Equatable, Sendable {
    public let title: String
    public let revision: String?
    public let downloadUrl: URL?
    public let indexUrl: URL?
    public let isUpdatable: Bool?
    public let attribution: String?

    /// Version comparable : `revision` si présente, sinon le titre (qui porte la date chez Jitendex).
    public var version: String { revision ?? title }

    public static func decode(_ data: Data) throws -> YomitanIndex { try JSONDecoder().decode(YomitanIndex.self, from: data) }

    /// Mise à jour disponible : la version publiée diffère de celle installée (titre et révision gardés en base).
    public func isNewer(thanInstalledTitle title: String, revision: String) -> Bool {
        (self.revision.map { $0 != revision } ?? false) || (self.revision == nil && self.title != title)
    }
}

/// Rythme de la vérification automatique des mises à jour. Demande de NOxygen59 (recette iPad 1.5.0, point 1.7) :
/// vérifier **à chaque lancement** s'il y a une connexion. Seuls les petits index publiés sont lus ; une heure au moins
/// sépare deux lectures (lancements répétés), et un retour dans l'app sans relancer revérifie après un jour.
public enum DictionaryUpdateSchedule {
    /// Écart minimal entre deux vérifications au lancement.
    public static let launchInterval: TimeInterval = 3600
    /// Écart pour un simple retour dans l'app (sans relancement).
    public static let interval: TimeInterval = 24 * 3600

    public static func isDue(lastCheck: Date?, atLaunch: Bool = false, now: Date = Date()) -> Bool {
        guard let lastCheck else { return true }
        // Horloge de l'iPad reculée : mieux vaut vérifier une fois de trop que ne plus jamais vérifier.
        return lastCheck > now || now.timeIntervalSince(lastCheck) >= (atLaunch ? launchInterval : interval)
    }
}

/// Mises à jour refusées (« Ignorer ») : une version déjà refusée n'est plus reproposée ; une plus récente, si.
public enum DictionaryUpdateOffers {
    public static func toOffer(found: [String: String], dismissed: [String: String]) -> [String] {
        found.keys.sorted().filter { dismissed[$0] != found[$0] }
    }
}

/// Avancement d'une suite de mises à jour, faites l'une après l'autre : une seule barre, qui ne revient jamais en arrière.
public struct DictionaryUpdateProgress: Equatable, Sendable {
    /// Rang du dictionnaire en cours, à partir de 1.
    public let position: Int
    public let count: Int
    /// 0 à 1 pour toute la suite.
    public let fraction: Double

    /// `ids` : la suite lancée par l'utilisateur. Un dictionnaire hors de cette suite (lancé du catalogue) compte seul.
    public init(id: String, in ids: [String], fraction: Double) {
        let index = ids.firstIndex(of: id)
        position = (index ?? 0) + 1
        count = index == nil ? 1 : ids.count
        self.fraction = (Double(position - 1) + min(max(fraction, 0), 1)) / Double(count)
    }
}

/// Dictionnaire **fourni avec l'app** (#50, D4 piste B ; décision de NOxygen59 du 29/10/2026) : le lexique du design
/// d'intérieur, construit sur le Mac par `tools/build_domain_lexicon.py` et ajouté au paquet par `build_ipa.sh`. Il
/// n'est jamais dans le dépôt ; une app construite sans lui le signale. L'installer l'importe depuis le paquet, sans
/// réseau ; le titre ne porte pas de date, donc une nouvelle version remplace l'ancienne à la même place.
public enum BundledLexicon {
    public enum Language: String, CaseIterable, Sendable {
        case french = "fr", english = "en", chinese = "zh-Hans"

        public var resource: String { self == .french ? "lexique-interieur" : "lexique-interieur-" + rawValue }
        public var title: String {
            switch self {
            case .french: return "Lexique du design d'intérieur (Wikipédia, Wiktionnaire)"
            case .english: return "Interior design lexicon (Wikipedia, Wiktionary) [en]"
            case .chinese: return "室内设计词典（维基百科、维基词典）[zh-Hans]"
            }
        }
    }

    /// Utiliser la localisation appliquée par Bundle, pas AppleLanguages modifié en attendant le relancement.
    public static func language(preferredLocalizations: [String], supportsChinese: Bool) -> Language {
        let code = preferredLocalizations.first ?? "fr"
        if code.hasPrefix("en") { return .english }
        if supportsChinese && code.hasPrefix("zh") { return .chinese }
        return .french
    }

    public static var selectedLanguage: Language {
        #if os(macOS) || targetEnvironment(macCatalyst)
        let supportsChinese = true
        #else
        let supportsChinese = false
        #endif
        return language(preferredLocalizations: Bundle.main.preferredLocalizations, supportsChinese: supportsChinese)
    }
    public static var resource: String { selectedLanguage.resource }
    public static var title: String { selectedLanguage.title }
    public static func language(forTitle title: String) -> Language? { Language.allCases.first { $0.title == title } }

    /// Filtrage de recherche uniquement : ne change ni activation globale, ni ordre, ni profils enregistrés.
    public static func excludedDictionaryIds(in dictionaries: [DictionaryInfo], language: Language) -> Set<Int64> {
        Set(dictionaries.filter { info in
            guard let variant = self.language(forTitle: info.title) else { return false }
            return variant != language
        }.compactMap(\.id))
    }
    public static let name = String(localized: "Lexique du design d'intérieur", bundle: .main)
    public static let summary = String(localized: "Termes de l'architecture, de l'intérieur, du mobilier et des matériaux, dans la langue de l'app. Sources conservées ; traductions automatiques à vérifier.", bundle: .main)
    public static let license = String(localized: "CC BY-SA 4.0 (contributeurs du Wiktionnaire et de Wikipédia)", bundle: .main)

    /// Le fichier dans le paquet de l'app, s'il y a été ajouté au build.
    public static func url(in bundle: Bundle = .main, language: Language = selectedLanguage) -> URL? {
        bundle.url(forResource: language.resource, withExtension: "zip")
    }

    /// Version du fichier (`revision` de son `index.json`), lue sans importer.
    public static func revision(of zip: URL) throws -> String {
        let archive = try Archive(url: zip, accessMode: .read)
        guard let entry = archive["index.json"] else { throw DictionaryImporter.ImportError.notADictionary }
        var data = Data()
        _ = try archive.extract(entry) { data.append($0) }
        return try YomitanIndex.decode(data).version
    }

    /// Une mise à jour existe si la version fournie diffère de celle installée.
    public static func needsUpdate(installedRevision: String, bundledRevision: String) -> Bool {
        installedRevision != bundledRevision
    }
}
