// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Visite guidée et fenêtre « Nouveautés » (idées de NOxygen59, 29/10/2026) : expliquer très simplement comment faire
/// quoi et pourquoi, au premier lancement ; montrer après chaque mise à jour ce qui est ajouté, corrigé ou retiré.
/// Les deux se relancent depuis les réglages.
public struct IntroStep: Equatable, Sendable, Identifiable {
    public var id: String { title }
    /// Symbole SF Symbols.
    public let icon: String
    public let title: String
    /// Comment faire.
    public let how: String
    /// Pourquoi c'est utile.
    public let why: String
}

public enum AppTour {
    /// Étapes de la visite pour cet appareil : le Mac n'a ni Pencil ni espace Manga (réservé à l'iPad).
    public static var steps: [IntroStep] {
        #if targetEnvironment(macCatalyst)
        return steps(mac: true)
        #else
        return steps(mac: false)
        #endif
    }

    public static func steps(mac: Bool) -> [IntroStep] {
        if !mac { return iPadSteps }
        return [
        IntroStep(icon: "books.vertical", title: String(localized: "Ta bibliothèque", bundle: .main),
                  how: String(localized: "« Importer » ajoute des PDF choisis dans le Finder. Les outils convertissent des photos en PDF, fusionnent plusieurs PDF et importent un paquet .kyokasho venu de l'iPad, avec ses lectures.", bundle: .main),
                  why: String(localized: "Tes livres et manuels au même endroit, rangés par catégorie, chacun avec sa progression et son temps de lecture.", bundle: .main)),
        IntroStep(icon: "book", title: String(localized: "Lire", bundle: .main),
                  how: String(localized: "Clique un livre pour l'ouvrir. ‹ ›, les flèches du clavier ou le trackpad tournent les pages ; pince le trackpad ou double-clique pour zoomer. Les onglets en haut passent d'un livre à l'autre.", bundle: .main),
                  why: String(localized: "Chaque livre rouvre à la page où tu l'avais laissé.", bundle: .main)),
        IntroStep(icon: "character.ja", title: String(localized: "Le texte de la page", bundle: .main),
                  how: String(localized: "Dans la barre d'outils, « Texte de la page » (あ) ouvre le panneau Texte : l'app lit la page scannée (OCR), y compris le japonais vertical, et la met en forme avec furigana et traduction. Le bouton あ de la barre du haut pose les furigana sur la page.", bundle: .main),
                  why: String(localized: "Un scan n'est qu'une image : l'OCR en fait du texte que tu peux chercher, copier et comprendre.", bundle: .main)),
        IntroStep(icon: "character.book.closed.ja", title: String(localized: "Le dictionnaire", bundle: .main),
                  how: String(localized: "Clique un mot de la page ou du panneau Texte, ou tiens Maj et passe la souris dessus. Réglages → Japonais et révision → Dictionnaires installe tout le catalogue en un bouton.", bundle: .main),
                  why: String(localized: "Lecture et sens d'un mot sans quitter la page ; tu peux le garder pour le réviser.", bundle: .main)),
        IntroStep(icon: "highlighter", title: String(localized: "Annoter", bundle: .main),
                  how: String(localized: "Notes, signets et surligneur : glisse sur le texte de la page pour le surligner.", bundle: .main),
                  why: String(localized: "Tes repères restent attachés à la page, et s'exportent.", bundle: .main)),
        IntroStep(icon: "rectangle.stack.badge.play", title: String(localized: "Réviser", bundle: .main),
                  how: String(localized: "« Révisions » propose chaque jour les mots gardés, au bon moment.", bundle: .main),
                  why: String(localized: "Revoir juste avant d'oublier : c'est ce qui fait retenir.", bundle: .main)),
        IntroStep(icon: "sparkles", title: String(localized: "L'IA locale", bundle: .main),
                  how: String(localized: "Dans Réglages → IA et texte des pages → IA et outils hors ligne, installe le kit de base, puis un kit IA : Rapide prend moins de place, Complet relit aussi les pages complexes.", bundle: .main),
                  why: String(localized: "Rien ne part sur Internet. Un seul modèle est chargé à la fois ; sur batterie, préfère les lectures courtes.", bundle: .main)),
        IntroStep(icon: "chart.bar.xaxis", title: String(localized: "Suivre ton travail", bundle: .main),
                  how: String(localized: "L'accueil montre ton temps de lecture et l'avancée des analyses ; le panneau des performances montre ce que fait l'app et ce qu'elle consomme.", bundle: .main),
                  why: String(localized: "Voir où passe ton temps, et savoir quand l'IA travaille.", bundle: .main)),
        IntroStep(icon: "gearshape", title: String(localized: "Réglages et sauvegarde", bundle: .main),
                  how: String(localized: "Les réglages ajustent la lecture, l'OCR, l'IA, la langue de l'app et le thème ; ils sauvegardent aussi la bibliothèque et relancent cette visite.", bundle: .main),
                  why: String(localized: "Une sauvegarde régulière protège tes notes et tes lectures.", bundle: .main)),
        ]
    }

    /// Les chemins suivent les menus de chaque plateforme.
    private static var iPadSteps: [IntroStep] {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        let kitMenu = "Lire un livre scanné"
        let translationMenu = "Traduire et discuter"
        let advancedHint = "Pour régler chaque modèle, ouvre « Options avancées » puis « Tous les modèles et outils »."
        #else
        let kitMenu = "IA et outils hors ligne"
        let translationMenu = kitMenu
        let advancedHint = "Pour les réglages détaillés, consulte la section « Chaque IA »."
        #endif
        return [
        IntroStep(icon: "books.vertical", title: "Ta bibliothèque",
            how: "Touche « Importer » puis « Fichiers » pour ajouter un PDF. Tu peux aussi choisir Google Drive.",
            why: "Ta progression est enregistrée pour chaque livre."),
        IntroStep(icon: "rectangle.split.2x1", title: "Livres et mangas",
            how: "En haut de l’accueil, passe de « Livres & Manuels » à « Manga ». Pour y déplacer un PDF, garde le doigt sur sa couverture.",
            why: "Les fichiers CBZ vont directement dans Manga."),
        IntroStep(icon: "book", title: "Lire à ton rythme",
            how: "Touche une couverture. Glisse pour changer de page et pince pour zoomer.",
            why: "Les onglets du haut permettent de passer d’un livre ouvert à l’autre."),
        IntroStep(icon: "character.ja", title: "Lire une page scannée",
            how: "Ouvre « Étudier » puis « Texte ». Pour afficher la prononciation sur la page, touche « ふりがな » ou « ふ ».",
            why: "Le kit de base lit le japonais. Sans lui, Apple Vision lit la page, moins bien."),
        IntroStep(icon: "sparkles", title: "Kit de base et kit IA",
            how: "Dans Réglages → IA et texte des pages → \(kitMenu), installe le kit de base. Ajoute un kit IA si tu veux : Rapide pour gagner de la place, Complet pour les pages complexes.",
            why: "Le kit de base lit la page. Le kit IA la relit et propose des corrections ; Complet relit aussi les tableaux, les furigana et les colonnes verticales."),
        IntroStep(icon: "arrow.down.circle", title: "Installer ton kit",
            how: "Touche « Installer » à côté du kit voulu. Si Rapide est déjà installé, Complet ajoute seulement ce qui manque.",
            why: "Quand les deux sont disponibles, « Lecture des pages » permet de changer de kit pour les prochaines analyses."),
        IntroStep(icon: "character.book.closed.ja", title: "Comprendre un mot",
            how: "Active « 辞 » et touche un mot pour lire sa définition. Garde les mots utiles pour les réviser.",
            why: "Ajoute des dictionnaires dans Réglages → Japonais et révision → Dictionnaires. MeCab aide à repérer les mots et leur prononciation."),
        IntroStep(icon: "character.bubble", title: "Traduire ou poser une question",
            how: "Dans « IA et texte des pages », ouvre « \(translationMenu) ». Choisis Qwen pour discuter du livre ou Hy-MT3 pour traduire.",
            why: "Ces outils sont facultatifs. \(advancedHint)"),
        IntroStep(icon: "highlighter", title: "Annoter une page",
            how: "Ouvre « Annoter » et choisis le surligneur pour marquer un passage. Tu peux aussi dessiner avec le Pencil.",
            why: "Tes annotations restent liées à la page."),
        IntroStep(icon: "rectangle.stack.badge.play", title: "Réviser tes mots",
            how: "À l’accueil, touche « Révisions » pour retrouver les cartes du jour.",
            why: "Les mots reviennent à intervalles réguliers. La carte de démonstration reste un exemple."),
        IntroStep(icon: "chart.bar.xaxis", title: "Suivre ton travail",
            how: "À l’accueil, touche l’icône en forme de graphique pour ouvrir le tableau de bord.",
            why: "Tu y retrouves ton temps de lecture et la progression des analyses."),
        IntroStep(icon: "gearshape", title: "Retrouver cette visite",
            how: "Ouvre Réglages → Général → Visite guidée et nouveautés → Revoir la visite guidée.",
            why: "Pour protéger tes livres et tes notes, ouvre aussi Réglages → Données → Sauvegarde."),
        ]
    }
}

/// Notes d'une version : ce qui est ajouté, corrigé, retiré. L'historique complet (``all``) va de la 0.1.0 à la
/// version en cours, en intercalant les builds de test non publiées (recettes iPad), demandé par NOxygen59 le 29/10.
public struct ReleaseNotes: Equatable, Sendable, Identifiable {
    public var id: String { version }
    /// « 1.3.2 » pour une version ; « 1.3.2 (50–52) » pour des builds de test non publiées.
    public let version: String
    /// Date de publication (ou de la recette pour une build non publiée), « 2026-10-20 ».
    public let date: String
    /// Release GitHub publiée ; sinon build de test installée seulement par NOxygen59.
    public let published: Bool
    /// Résumé en quelques mots.
    public let title: String
    public let added: [String]
    public let fixed: [String]
    public let removed: [String]

    public init(_ version: String, _ date: String, published: Bool = true, _ title: String,
                added: [String] = [], fixed: [String] = [], removed: [String] = []) {
        self.version = version
        self.date = date
        self.published = published
        self.title = title
        self.added = added
        self.fixed = fixed
        self.removed = removed
    }

    /// Du plus récent au plus ancien.
    public static let all: [ReleaseNotes] = [current] + ReleaseHistory.past

    /// La version en cours de préparation : seulement ce qu'elle change (décision de NOxygen59 du 04/11/2026). C'est
    /// elle que montre la fenêtre « Nouveautés » ; les versions précédentes vont dans `ReleaseHistory`.
    public static let current = ReleaseNotes("1.8.6", "2026-12-26", published: false, String(localized: "Pages papier, dictionnaire en cahier et chats libres", bundle: .main), added: [
            String(localized: "Lecteur : les pages se tournent comme du papier et suivent ton doigt. Pour l'ancien effet : Réglages, Lecture, Transition « Glissement ».", bundle: .main),
            String(localized: "Lexique : un vrai cahier. Deux pages à tourner du doigt, les mots dans l'ordre あいうえお, et la même barre que le lecteur. Choisis Tous, Courants ou Mes mots.", bundle: .main),
            String(localized: "Fenêtre du dictionnaire : le mot en grand, des onglets pour ses kanji, ses formes (affirmatif, négatif, poli) et ses exemples, une pastille par dictionnaire.", bundle: .main),
            String(localized: "Fiche : Retour revient à l'endroit où tu avais touché le mot. Appui long sur Retour : choisis un mot déjà ouvert.", bundle: .main),
            String(localized: "Exemples : petits furigana, mots à toucher, source en petit, et jusqu'à trois phrases de ton livre, même si le mot y est conjugué.", bundle: .main),
            String(localized: "Chat sans livre : plusieurs conversations générales, rangées en dossiers et sous-dossiers. Une recherche retrouve un ancien message.", bundle: .main),
            String(localized: "Accueil : un dossier s'ouvre dans un panneau, sans quitter la page. Le temps lu aujourd'hui est sous l'icône du tableau de bord.", bundle: .main),
            String(localized: "Tableau de bord en trois onglets, mesures de performance et page Contributeurs dans les réglages, nouvelles animations de lancement.", bundle: .main),
            String(localized: "Menu « Traduire » : le texte entier est visible avant, avec Qwen, Hy-MT3 ou DeepL. Il traduit aussi l'explication d'un dictionnaire japonais, à télécharger dans le catalogue.", bundle: .main),
        ], fixed: [
            String(localized: "Lecteur : les flèches de la barre du bas se touchent plus facilement et ne cachent plus la barre.", bundle: .main),
            String(localized: "Texte de la page : le zoom garde l'endroit visé et suit tes doigts, au trackpad aussi. Fiches : un toucher à côté d'une lettre prend la plus proche.", bundle: .main),
            String(localized: "Boutons comme Fermer ou Sélectionner : ils ont un fond et se voient mieux.", bundle: .main),
            String(localized: "Notes : les filtres s'ouvrent dans un volet aux couleurs du thème.", bundle: .main),
            String(localized: "Réglages : espaces réguliers entre les lignes.", bundle: .main),
            String(localized: "Soul Eater : le logo n'a plus de fond blanc.", bundle: .main),
            String(localized: "IA locale : une lecture attend son tour au lieu d'échouer quand une autre est en cours.", bundle: .main),
            String(localized: "Cartes : toucher « Carte » deux fois de suite ne fait plus perdre la carte.", bundle: .main),
            String(localized: "Sauvegarde : elle dit s'il manque les dictionnaires ou des messages de chat, et garde alors tes anciennes sauvegardes.", bundle: .main),
            String(localized: "Ajout ou retrait de pages raté : plus de copies du PDF laissées, et le livre reste utilisable sans redémarrer l'app.", bundle: .main),
            String(localized: "Chat : relancer une question garde l'ancienne réponse tant que la nouvelle n'a rien écrit.", bundle: .main),
            String(localized: "Traduction : les lignes ne sont plus collées, et des termes de charpente et d'escalier rejoignent le lexique de départ.", bundle: .main),
            String(localized: "Chat sans livre : l'IA esquive moins les questions.", bundle: .main),
            String(localized: "Cache nettoyé tout seul, une fois par jour au plus. Un livre à préparer de nouveau le dit à l'ouverture.", bundle: .main),
        ])

    /// Notes de `version` (« 1.3.2 », sans le numéro de build) : la version elle-même, jamais une build de test.
    public static func notes(for version: String) -> ReleaseNotes? { all.first { $0.version == version } }
}

/// Que montrer au lancement.
public enum IntroGate: Equatable, Sendable {
    case none, tour, whatsNew

    /// - `tourSeen` : visite déjà vue ; `lastSeen` : dernière version (« 1.3.2 (65) ») dont les nouveautés ont été vues ;
    /// - `current` : version installée ; `hasNotes` : des notes existent pour elle ;
    /// - `hasLibrary` : la bibliothèque contient déjà des documents (l'app était utilisée avant cette fonction).
    /// Nouvel utilisateur : la visite (les nouveautés ne lui disent rien). Utilisateur d'avant : les nouveautés, la
    /// visite restant accessible dans les réglages.
    public static func decide(tourSeen: Bool, lastSeen: String?, current: String, hasNotes: Bool, hasLibrary: Bool) -> IntroGate {
        if !tourSeen && lastSeen == nil && !hasLibrary { return .tour }
        if lastSeen != current && hasNotes { return .whatsNew }
        return .none
    }
}
