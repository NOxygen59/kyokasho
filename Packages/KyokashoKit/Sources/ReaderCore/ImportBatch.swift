// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// Import d'un lot de fichiers choisi par l'utilisateur (PLAN-DIAG-001 E4 option A, étape A2, avenant AV-DIAG-012).
///
/// La boucle vivait dans `AppModel.importFiles` (app, non exécutable sur Mac) ; elle est **déplacée telle quelle** ici
/// (option D) pour éprouver sur Mac le parcours E4 d'import réel : admission et gardes, une décision par fichier pour
/// l'enfant et le bilan, effets dans le même ordre. Les effets propres à l'app (fil principal, accès sécurisé, activité,
/// langue, textes localisés, nettoyage) arrivent par `Hooks` ; le paquet ne construit aucune chaîne localisée.
/// `AppModel` garde l'appel, la fermeture du parcours puis la lecture IA au retour principal (ordre inchangé).
public enum ImportBatch {
    // MARK: Admission

    /// Garde qui refuse un lot non vide.
    public enum Refusal: Equatable, Sendable { case storage, backup }

    public enum Admission {
        /// Liste vide, gardes passées : rien à faire, aucun parcours.
        case empty
        /// Garde refusée. Pour une liste non vide, le parcours a été créé puis fermé en refus (un `debut` mis en file, une
        /// issue `refus` réservée ; la remise et l'écriture peuvent manquer) ; pour une liste vide, aucun parcours (hors périmètre E4), mais l'app garde son message.
        case refused(Refusal)
        /// Lot admis : le parcours est ouvert ; le fermer avec le bilan de `run`.
        case admitted(DiagnosticJourney)
    }

    /// Gardes d'`importFiles`, dans leur ordre d'origine et lues **chacune au plus une fois, au moment de leur test**
    /// (fermetures) : stockage en récupération, puis sauvegarde en cours, **avant** le test de liste vide (l'app affichait
    /// « Sauvegarde en cours » même pour une liste vide). La racine est créée avant les gardes, et seulement pour une
    /// liste non vide (`E4-CONTRAT-v5.md` § 2). Synchrone : appelée sur le fil principal par l'app.
    public static func admit(count: Int, storageBlocked: () -> Bool, backupInProgress: () -> Bool,
                             makeJourney: () -> DiagnosticJourney = { DiagnosticJourney(.importation, "import") }) -> Admission {
        let journey = count > 0 ? makeJourney() : nil
        if storageBlocked() { journey?.refuse("import_refus_stockage"); return .refused(.storage) }
        if backupInProgress() { journey?.refuse("import_refus_sauvegarde"); return .refused(.backup) }
        guard let journey else { return .empty }
        return .admitted(journey)
    }

    // MARK: Boucle

    /// Effets de l'app, appelés dans l'ordre de l'ancienne boucle (voir `run`).
    public struct Hooks: Sendable {
        /// Progression au début de chaque fichier (`index`, nom affiché) ; l'app la publie sur le fil principal.
        public var progress: @Sendable (Int, String) async -> Void
        /// Accès sécurisé au fichier choisi (`startAccessingSecurityScopedResource`) ; rendu par `release` si `true`.
        public var access: @Sendable (URL) -> Bool
        public var release: @Sendable (URL) -> Void
        /// Activité visible (comics ou non, nom) ; la fermeture rendue la termine en fin de tour.
        public var activity: @Sendable (Bool, String) -> @Sendable () -> Void
        /// Import d'un fichier (comics ou non).
        public var importOne: @Sendable (URL, Bool) throws -> ImportResult
        /// Document nouvellement importé (l'app y fixe la langue d'OCR choisie).
        public var markNew: @Sendable (String) -> Void
        /// Texte localisé « pages ignorées » (nom, nombre).
        public var skippedMessage: @Sendable (String, Int) -> String
        /// Document déjà connu : est-il à la corbeille ? Demandé une fois par fichier réutilisé, jamais pour un nouveau.
        public var isTrashed: @Sendable (String) async -> Bool
        /// Texte localisé « était dans la corbeille » (titre).
        public var trashedMessage: @Sendable (String) -> String
        /// Comics déjà présent (titre) : l'app affiche son message.
        public var duplicateNotice: @Sendable (String) async -> Void
        /// Nettoyage de la copie reçue, si demandé (`nil` sinon).
        public var cleanUp: (@Sendable (URL) -> Void)?
        /// **Tests seulement** (interne, `nil` dans l'app) : chaque enfant réservé, pour observer ses fermetures tentées.
        var onChild: (@Sendable (DiagnosticJourney) -> Void)?

        public init(progress: @escaping @Sendable (Int, String) async -> Void,
                    access: @escaping @Sendable (URL) -> Bool = { $0.startAccessingSecurityScopedResource() },
                    release: @escaping @Sendable (URL) -> Void = { $0.stopAccessingSecurityScopedResource() },
                    activity: @escaping @Sendable (Bool, String) -> @Sendable () -> Void,
                    importOne: @escaping @Sendable (URL, Bool) throws -> ImportResult,
                    markNew: @escaping @Sendable (String) -> Void,
                    skippedMessage: @escaping @Sendable (String, Int) -> String,
                    isTrashed: @escaping @Sendable (String) async -> Bool,
                    trashedMessage: @escaping @Sendable (String) -> String,
                    duplicateNotice: @escaping @Sendable (String) async -> Void,
                    cleanUp: (@Sendable (URL) -> Void)?) {
            self.progress = progress
            self.access = access
            self.release = release
            self.activity = activity
            self.importOne = importOne
            self.markNew = markNew
            self.skippedMessage = skippedMessage
            self.isTrashed = isTrashed
            self.trashedMessage = trashedMessage
            self.duplicateNotice = duplicateNotice
            self.cleanUp = cleanUp
        }
    }

    /// Ce que l'app traite au retour principal.
    public struct Result: Sendable {
        public var lastImported: String?
        public var imported: [LibraryDocument] = []
        /// PDF nouveaux (questions de catégorie) ; un comics a déjà sa place.
        public var newDocuments: [LibraryDocument] = []
        public var errors: [String] = []
        /// Bilan du parcours : à fermer par l'app (`tally.close(journey)`) avant la lecture IA.
        public var tally = ImportJourneyTally()
    }

    /// La boucle d'`AppModel.importFiles`, effets dans le même ordre pour chaque fichier : progression, accès sécurisé,
    /// activité, enfant `import_fichier`, import ; si nouveau : langue, liste des nouveaux PDF, texte des pages ignorées ;
    /// document à la corbeille (PDF ou comics, AV-DIAG-015) : refus `doublon` avec `corbeille=1` et texte, sans ajout à
    /// `imported` ni `lastImported` (donc ni lecture IA ni ouverture d'un livre caché) ; comics déjà présent : refus `doublon` puis message ; sinon `imported`/`reused` (compteurs) ; ajout à `imported`.
    /// En panne : une seule décision pour l'enfant et le bilan (`ImportJourneyTally.file(for:)`), texte d'erreur. Puis fin
    /// d'accès, nettoyage si demandé, fin d'activité.
    /// Précondition : lot non vide (celui admis par `admit`) ; le bilan d'un lot vide n'existe pas (`ImportJourneyTally.close`).
    public static func run(urls: [URL], journey: DiagnosticJourney, hooks: Hooks) async -> Result {
        precondition(!urls.isEmpty, "lot d'import vide : rien n'a été admis")
        var result = Result()
        for (index, url) in urls.enumerated() {
            await hooks.progress(index, url.lastPathComponent)
            let scoped = hooks.access(url)
            let isComic = url.pathExtension.lowercased() == ComicBookArchive.fileExtension
            let endActivity = hooks.activity(isComic, url.lastPathComponent)
            defer { endActivity() }
            let file = journey.child("import_fichier")
            hooks.onChild?(file)
            do {
                let imported = try hooks.importOne(url, isComic)
                if imported.isNew {
                    hooks.markNew(imported.document.id)
                    if !isComic { result.newDocuments.append(imported.document) } // Un comics a déjà sa place.
                    if imported.skippedPages > 0 {
                        result.errors.append(hooks.skippedMessage(url.lastPathComponent, imported.skippedPages))
                    }
                }
                var trashed = false
                if !imported.isNew { trashed = await hooks.isTrashed(imported.document.id) }
                if trashed {
                    result.tally.record(.duplicate, child: file, counts: [DiagnosticCount("corbeille", 1)])
                    result.errors.append(hooks.trashedMessage(imported.document.title))
                } else if isComic, !imported.isNew {
                    result.tally.record(.duplicate, child: file)
                    // Déjà là : import annulé, sans ouvrir le document par surprise.
                    await hooks.duplicateNotice(imported.document.title)
                } else {
                    result.tally.record(imported.isNew ? .imported : .reused, child: file, counts: imported.isNew
                        ? (imported.skippedPages > 0 ? [DiagnosticCount("pages_ignorees", imported.skippedPages)] : [])
                        : [DiagnosticCount("reutilise", 1)])
                    result.lastImported = imported.document.id
                }
                if !trashed { result.imported.append(imported.document) }
            } catch {
                result.tally.record(ImportJourneyTally.file(for: error), child: file)   // une seule décision, enfant et bilan
                result.errors.append("\(url.lastPathComponent) : \(error.localizedDescription)")
            }
            if scoped { hooks.release(url) }
            hooks.cleanUp?(url)
        }
        return result
    }
}
