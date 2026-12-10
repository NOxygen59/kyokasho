// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DiagnosticKit
import Foundation

/// Opérations des cartes à repli silencieux, **déplacées telles quelles** depuis `ReviewModel` (app) pour être testées
/// (PLAN-DIAG-001 E3 tranche 4, avenant AV-DIAG-005, inventaire `E3-T4-INVENTAIRE-CARTES-v2.md`). Chaque fonction garde
/// l'appel d'origine et le même repli ; seule une vraie erreur émet un événement `repli` (zone `cartes`, sans référence,
/// jamais un mot, une lecture, un nom de média, de paquet ni de modèle). `report` reçoit l'événement après le filtre de
/// plafond (par défaut : le centre de diagnostic).
public enum ReviewStoreReads {
    public typealias Report = (DiagnosticEvent) -> Void
    public static let center: Report = { DiagnosticCenter.shared.emit(.erreur, $0) }

    /// Construit l'événement avec l'erreur du `catch`, l'admet par le filtre (clé : étape et cause de **cet** événement),
    /// puis le transmet.
    static func fallback(_ step: StaticString, _ error: Error, filter: DiagnosticOnceFilter?, report: Report,
                         zone: DiagnosticZone = .cartes, ref: DiagnosticDocumentRef? = nil) {
        let event = DiagnosticEvent.fallback(step, zone: zone, error: error, ref: ref)
        if let filter, !filter.admit(step, event.cause) { return }
        report(event)
    }

    // Sites 3 à 6 : lues à chaque rafraîchissement ou affichage de liste, donc plafonnées.

    // `read` vaut l'appel réel du magasin ; un test le remplace par une fermeture qui compte puis appelle ce même appel.

    public static func decks(_ store: ReviewStore, filter: DiagnosticOnceFilter = .shared, report: Report = center,
                             read: (ReviewStore) throws -> [Deck] = { try $0.decks() }) -> [Deck] {
        do { return try read(store) } catch { fallback("cartes_paquets_lecture", error, filter: filter, report: report); return [] }
    }

    public static func templates(_ store: ReviewStore, filter: DiagnosticOnceFilter = .shared, report: Report = center,
                                 read: (ReviewStore) throws -> [NoteTemplate] = { try $0.templates() }) -> [NoteTemplate] {
        do { return try read(store) } catch { fallback("cartes_modeles_lecture", error, filter: filter, report: report); return [] }
    }

    public static func counts(_ store: ReviewStore, settings: ReviewSettings, filter: DiagnosticOnceFilter = .shared,
                              report: Report = center,
                              read: (ReviewStore, ReviewSettings) throws -> ReviewStore.Counts = { try $0.counts(settings: $1) })
        -> ReviewStore.Counts {
        do { return try read(store, settings) } catch {
            fallback("cartes_compteurs_lecture", error, filter: filter, report: report)
            return ReviewStore.Counts()
        }
    }

    public static func existingKeys(_ store: ReviewStore, _ candidates: [String], filter: DiagnosticOnceFilter = .shared,
                                    report: Report = center,
                                    read: (ReviewStore, [String]) throws -> Set<String> = { try $0.existingKeys($1) }) -> Set<String> {
        do { return try read(store, candidates) } catch {
            fallback("cartes_cles_lecture", error, filter: filter, report: report)
            return []
        }
    }

    /// Export des cartes d'un document (PLAN-DIAG-001 E3 tranche 6, AV-DIAG-007 site 12, classe c) : même lecture
    /// qu'avant (`cards(limit: 1_000_000)`, la plus récente d'abord) et même sélection, déplacée telle quelle depuis
    /// l'app (modèle par défaut **et** document source). Lecture qui lève → `nil` et un événement non plafonné (zone
    /// `export`, référence du document) ; l'app affiche alors son message au lieu de « Aucune carte créée depuis ce
    /// document », qui était faux ; une liste vide garde ce dernier message. Seule une annulation est relancée (ni
    /// événement, ni message).
    public static func exportCards(_ store: ReviewStore, documentId: String, templateId: Int64, report: Report = center,
                                   read: (ReviewStore) throws -> [StudyCard] = { try $0.cards(limit: 1_000_000) }) throws -> [StudyCard]? {
        do {
            return try read(store)
                .filter { $0.templateId == templateId && $0.sourceDocumentId == documentId }
        } catch {
            if error is CancellationError { throw error }
            fallback("export_cartes_lecture", error, filter: nil, report: report, zone: .export,
                     ref: DiagnosticCenter.shared.ref(documentId))
            return nil
        }
    }

    /// Sites 7 et 8 : une carte de cette clé existe-t-elle ? Lecture qui lève → `false` (l'ajout continue, comme avant).
    public static func cardExists(_ store: ReviewStore, key: String, step: StaticString, report: Report = center) -> Bool {
        do { return try store.card(key: key) != nil } catch { fallback(step, error, filter: nil, report: report); return false }
    }

    /// Sites 9 et 10 : nom du média rangé, ou `nil` (le champ de la carte est alors omis, comme avant).
    public static func addMedia(_ store: ReviewStore, data: Data, extension ext: String, step: StaticString,
                                report: Report = center) -> String? {
        do { return try store.addMedia(data, extension: ext) } catch { fallback(step, error, filter: nil, report: report); return nil }
    }
}

/// Décision d'écriture d'une carte, **déplacée telle quelle** depuis `ReviewModel.addCard` (même ordre) : recherche de
/// doublon, garde paquet/modèle, image, audio, carte. Le cache de clés de l'app est consulté avant l'appel ; l'app garde
/// aussi l'ouverture d'AnkiMobile et le rafraîchissement.
///
/// E4 L5 (`E4-L5-CONTRAT.md`) : une racine `carte_ajout` par appel, ouverte avant la recherche de doublon, fermée une fois
/// par branche. Les replis indépendants (doublon illisible, média) restent des lignes E3 ; l'échec d'écriture n'a
/// qu'une ligne, l'issue à l'étape `cartes_ajout_echec` (`erreur`, ou `annule` sans cause si l'annulation est attestée).
public enum ReviewCardWriter {
    public enum Outcome: Equatable {
        /// Une carte de cette clé est en base (avant la garde paquet/modèle, comme avant).
        case duplicate
        /// Pas de paquet ou de modèle : `.failed` dans l'app, sans message ni écriture.
        case noDeckOrTemplate
        case added(StudyCard)
        /// `store.add` a refusé : classe (c), l'app l'affiche (AV-DIAG-005 AV5-03).
        case writeFailed
    }

    /// `image` et `audio` ne sont passés que si le réglage correspondant est actif (sinon `nil`, aucun appel).
    /// `makeFields` n'est appelé qu'après la recherche de doublon et la garde paquet/modèle (comme avant : aucun calcul de
    /// champs pour une carte qui ne sera pas créée).
    public static func write(store: ReviewStore, key: String, makeFields: () -> [String: String], deckId: Int64?,
                             templateId: Int64?, image: Data?, audio: (Data, String)?, tags: [String],
                             documentId: String?, page: Int?, report: ReviewStoreReads.Report = ReviewStoreReads.center,
                             insert: ((StudyCard) throws -> StudyCard)? = nil,
                             make: ReviewJourney.Make = ReviewJourney.app) -> Outcome {
        let journey = make(.cartes, "carte_ajout", documentId)
        // `insert` : nil dans l'app (écriture réelle `store.add`) ; un test passe une fermeture qui compte puis l'appelle.
        let insert = insert ?? { try store.add($0) }
        if ReviewStoreReads.cardExists(store, key: key, step: "cartes_doublon_lecture_ajout", report: report) {
            journey.refuse("carte_ajout", cause: .doublon)
            return .duplicate
        }
        guard let deckId, let templateId else {
            journey.refuse("carte_ajout_sans_paquet")
            return .noDeckOrTemplate
        }
        var fields = makeFields()
        if let image, let name = ReviewStoreReads.addMedia(store, data: image, extension: "jpg",
                                                           step: "cartes_media_image_non_enregistre", report: report) {
            fields["Image"] = "<img src=\"\(name)\">"
        }
        if let (data, ext) = audio, let name = ReviewStoreReads.addMedia(store, data: data, extension: ext,
                                                                       step: "cartes_media_audio_non_enregistre", report: report) {
            fields["Audio"] = "[sound:\(name)]"
        }
        let card = StudyCard(deckId: deckId, templateId: templateId, key: key, fields: fields,
                             tags: tags, sourceDocumentId: documentId, sourcePage: page)
        do {
            let added = try insert(card)
            journey.succeed("carte_ajout", counts: [DiagnosticCount("image", added.fields["Image"] == nil ? 0 : 1),
                                                    DiagnosticCount("audio", added.fields["Audio"] == nil ? 0 : 1)])
            return .added(added)
        } catch {
            journey.fail("cartes_ajout_echec", error)
            return .writeFailed
        }
    }
}
