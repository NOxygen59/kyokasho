// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Dictionnaire de sortie, indépendant du format d'émission. Un `StaticString` à l'émission ne rend pas fiable
/// un texte relu sur disque. Ce catalogue n'accepte ni préfixes ni noms de types Swift issus du journal.
struct DiagnosticExportJournal {
    static let steps: Set<String> = [
        // E4 L1–L2 : import, export et replis effectivement transférables à l'issue de l'export.
        "import", "import_fichier", "import_refus_stockage", "import_refus_sauvegarde",
        "export", "export_remplace", "export_ferme", "export_egalisation", "export_annotations_lecture",
        "export_refus_modele", "export_refus_aucune_carte", "export_cartes_lecture", "export_notes_lecture",
        "export_surlignages_lecture", "export_encre_lecture", "export_ocr_lecture", "export_ocr_illisible",
        // E4 L3–L6 : sauvegarde, OCR, cartes et dictionnaires.
        "sauvegarde", "sauvegarde_securite", "archive", "copie", "restauration_verification",
        "restauration_confirmation", "restauration_abandon", "ocr", "attente_abandon", "attente", "lecture",
        "carte_ajout", "carte_ajout_sans_paquet", "cartes_ajout_echec", "cartes_page", "cartes_page_sans_paquet",
        "dictionnaire_catalogue", "dictionnaire_import", "dictionnaire_fourni", "catalogue_index",
        "catalogue_telechargement", "catalogue_import",
        // E4 L7–L9 : lancement, notes, rappels, lecteur.
        "lancement", "lancement_base", "lancement_restauration_bloquee", "note_creation", "note_enregistrement",
        "note_enregistrement_echec", "note_suppression", "rappels_lecture_base", "rappels_programmation",
        "rappels_autorisation", "rappels_ajouts", "lecteur_ouverture", "lecteur_construction", "egalisation_cache",
        "egalisation_aucune", "egalisation_repli", "egalisation_regeneree", "egalisation_preparee",
        // E4 L10 : un littéral par étape; aucune ouverture à un préfixe de famille.
        "pages_ajout", "pages_ajout_document_ouvert", "pages_ajout_sauvegarde_en_cours", "pages_ajout_operation_en_cours",
        "pages_ajout_lecture_ia", "pages_ajout_reprise_en_attente", "pages_ajout_occupe_apres_preparation",
        "pages_ajout_bases_indisponibles", "pages_ajout_copie_absente", "pages_ajout_copie_invalide",
        "pages_ajout_document_change", "pages_ajout_brouillons_illisibles", "pages_ajout_preparation", "pages_ajout_apres_journal",
        "pages_retrait", "pages_retrait_document_ouvert", "pages_retrait_sauvegarde_en_cours", "pages_retrait_operation_en_cours",
        "pages_retrait_lecture_ia", "pages_retrait_reprise_en_attente", "pages_retrait_occupe_apres_preparation",
        "pages_retrait_bases_indisponibles", "pages_retrait_copie_absente", "pages_retrait_copie_invalide",
        "pages_retrait_document_change", "pages_retrait_brouillons_illisibles", "pages_retrait_preparation", "pages_retrait_apres_journal",
        "pages_restauration", "pages_restauration_document_ouvert", "pages_restauration_sauvegarde_en_cours",
        "pages_restauration_operation_en_cours", "pages_restauration_lecture_ia", "pages_restauration_reprise_en_attente",
        "pages_restauration_occupe_apres_preparation", "pages_restauration_bases_indisponibles", "pages_restauration_copie_absente",
        "pages_restauration_copie_invalide", "pages_restauration_document_change", "pages_restauration_brouillons_illisibles",
        "pages_restauration_preparation", "pages_restauration_apres_journal", "drive_import", "drive_import_document_ouvert",
        "drive_import_sauvegarde_en_cours", "drive_import_operation_en_cours", "drive_import_lecture_ia",
        "drive_import_preparation", "drive_import_apres_journal", "drive_import_apres_import", "drive_import_finalisation_non_confirmee",
        "pages_reprise", "pages_reprise_echec", "pages_reprise_bases_indisponibles", "pages_reprise_journal_ambigu",
        "pages_reprise_journal_illisible", "pages_reprise_pdf_absent", "pages_reprise_synchronisation",
        // E4 L11 et constats E2 utiles dans l'instantané.
        "mlx_chargement", "mlx_liberation", "changement", "inactivite", "demande",
        "session_precedente_non_cloturee", "etat_session_precedente_inconnu", "detail_automatique_24h",
        "travail_en_cours_avant_arret", "aucun_travail_suivi_connu", "travaux_suivis_tronques", "alerte_memoire",
        "etat_thermique", "fil_principal_lent", "metrickit_mesures", "metrickit_diagnostics",
        "metrickit_abonnement", "metrickit_desabonnement",
        "releve_cpu", "fil_persistant",
        // UX-C : cartes, aller-retour vers le livre, traduction d'un mot, téléchargement des modèles.
        "carte_modification", "carte_modification_doublon", "carte_suppression", "carte_page", "carte_page_retour",
        "carte_page_gardee", "carte_du_mot_lecture", "carte_relecture", "carte_notes_lecture", "carte_brouillon_lecture",
        "carte_brouillon_ecriture", "revision_reponse", "revision_retour", "revision_carte_suivante", "revision_reprise",
        "revision_reprise_carte", "mot_fr", "mot_fr_modele", "mot_fr_non_unique", "mot_fr_obsolete", "mot_fr_simulateur",
        "modele_telechargement", "modele_suppression",
    ]

    static let counters: Set<String> = [
        "enfants_tus", "fichiers", "utiles", "erreurs", "annules", "refus", "corbeille", "pages_ignorees", "reutilise",
        "dossier", "effacees", "lignes", "force", "image", "audio", "demandees", "ajoutees", "remplace",
        "cartes_hs", "dictionnaires_hs", "reglages_hs", "programmes", "retires", "echecs", "non_tentes", "cache_rejete",
        "pages_non_egalisees", "pages", "reprise_requise", "avertissements", "nouveau", "deja_present", "identique",
        "remplacement", "v2", "v3", "ancien_annule", "ancien_rien", "attentes", "libere", "generation", "age_s", "duree_s",
        "operations_suivies", "tronquee", "memoire_inconnue", "limite", "avant", "apres", "seuil_ms", "omis", "omis_max_ms",
        "lots", "sorties_pp_limite_memoire", "sorties_pp_chien_de_garde", "sorties_fond_limite_memoire",
        "sorties_fond_chien_de_garde", "plantages", "gels", "ios_majeur", "ios_mineur", "mo",
    ]

    private static let causes: Set<String> = ["aucune", "inconnue", "lecture", "ecriture", "introuvable", "permission",
                                              "annulee", "donnees-invalides", "memoire", "delai", "doublon"]
    private let dates = JournalDateParser()
    private let utc: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)!
        return formatter
    }()

    func project(_ line: String) -> DiagnosticExportRow {
        var rest = line[...]
        let stamp = rest.prefix { !Self.space($0) }
        guard let date = dates.parse(stamp) else { return .omitted }
        rest = rest.dropFirst(stamp.count).drop(while: Self.space)
        guard let token = Self.bracket(&rest), let level = DiagnosticLevel(rawValue: token) else { return .omitted }
        let zoneToken = Self.bracket(&rest)
        let zone = zoneToken.flatMap { DiagnosticZone(rawValue: $0) ?? DiagnosticZone.legacyAliases[$0] }
        let head = "\(utc.string(from: date)) [\(level.rawValue)] [\(zone?.rawValue ?? "sans_zone")]"
        guard let zone else { return .line(head, partial: zoneToken != nil || !rest.isEmpty) }
        if zone == .journal, level == .alerte, let note = Self.controlNote(rest) { return .line(head + note) }
        guard !rest.isEmpty else { return .line(head) }

        var words = rest.split(whereSeparator: Self.space)[...]
        func take(_ key: String) -> Substring? {
            let prefix = key + "="
            guard let word = words.first, word.hasPrefix(prefix) else { return nil }
            words = words.dropFirst()
            return word.dropFirst(prefix.count)
        }
        let op = take("op"), parent = take("parent")
        guard let step = take("étape"), Self.steps.contains(String(step)),
              let rawOutcome = take("issue"), let outcome = DiagnosticOutcome(rawValue: String(rawOutcome)) else {
            return .line(head, partial: true)
        }
        var fields = [head]
        var partial = false
        for (name, token) in [("op", op), ("parent", parent)] {
            if let token {
                if let value = Self.operation(token) { fields.append("\(name)=\(value.text)") }
                else { partial = true }
            }
        }
        // L'appartenance à la liste ci-dessus est attestée avant de reconstruire la ligne.
        fields += ["étape=\(step)", "issue=\(outcome.rawValue)"]
        if let cause = take("cause") {
            let code = Self.cause(cause)
            fields.append("cause=\(code)")
            if code == "autre" { partial = true }
        }
        for (key, unit) in [("t", "ms"), ("mem", "Mo")] {
            guard let value = take(key) else { continue }
            if value.hasSuffix(unit), let number = Self.number(value.dropLast(unit.count)) {
                fields.append("\(key)=\(number)\(unit)")
            } else { partial = true }
        }
        if take("doc") != nil { partial = true }
        var seen = Set<String>()
        for word in words {
            let pair = word.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2 else { partial = true; break } // ne pas chercher des champs au milieu d'un message
            let key = String(pair[0])
            guard Self.counters.contains(key), let value = Self.number(pair[1]) else { partial = true; continue }
            guard seen.insert(key).inserted else { return .line(head, partial: true) }
            fields.append("\(key)=\(value)")
        }
        return .line(fields.joined(separator: " "), partial: partial)
    }

    private static func space(_ char: Character) -> Bool { char == " " || char == "\t" }

    private static func bracket(_ rest: inout Substring) -> String? {
        guard rest.first == "[", let end = rest.prefix(64).firstIndex(of: "]") else { return nil }
        let suffix = rest[rest.index(after: end)...]
        guard suffix.isEmpty || suffix.first.map(space) == true else { return nil }
        let token = String(rest[rest.index(after: rest.startIndex)..<end])
        rest = suffix.drop(while: space)
        return token
    }

    private static func operation(_ token: Substring) -> DiagnosticOperation? {
        guard token.utf8.count == 8, token.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let value = UInt32(token, radix: 16), value != 0 else { return nil }
        return DiagnosticOperation(raw: value)
    }

    private static func number(_ token: Substring, signed: Bool = false) -> Int? {
        let digits = signed && token.first == "-" ? token.dropFirst() : token
        guard !digits.isEmpty, digits.utf8.count <= 19, digits.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int(token)
    }

    private static func cause(_ token: Substring) -> String {
        if causes.contains(String(token)) { return String(token) }
        let pair = token.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        guard pair.count == 2, let code = number(pair[1], signed: true) else { return "autre" }
        let domain = String(pair[0])
        // Un préfixe de module n'atteste rien pour un journal relu. Seuls ces domaines exacts sortent.
        return (DiagnosticCause.systemDomains.contains(domain) ? domain : "autre") + "#\(code)"
    }

    private static func controlNote(_ text: Substring) -> String? {
        let rotation = "Rotation du journal : l'ancien (", end = " octets) est dans journal.1.txt"
        if text.hasPrefix(rotation), text.hasSuffix(end),
           let count = number(text.dropFirst(rotation.count).dropLast(end.count)) {
            return " étape=rotation octets=\(count)"
        }
        let loss = "Lignes perdues : ", middle = " (file pleine), ", suffix = " (émises par le journal)"
        if text.hasPrefix(loss), text.hasSuffix(suffix) {
            let content = text.dropFirst(loss.count).dropLast(suffix.count)
            if let split = content.range(of: middle), let full = number(content[..<split.lowerBound]),
               let reentrant = number(content[split.upperBound...]) {
                return " étape=lignes_perdues file_pleine=\(full) reentrantes=\(reentrant)"
            }
        }
        return nil
    }
}
