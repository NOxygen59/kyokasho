# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DIAG-001 E4 option A, A4 (`E4-CONTRAT-v5.md` § 6 c-d et raccord du § 6 a) : gardes statiques de l'export.

d. Effets fichiers : les régions de `App/Library/DocumentExport.swift` qui fabriquent le fichier **et celles qui
   produisent les valeurs transmises** (feuille, début de `start()` : source, pages, nom, libellés, rotations) sont
   comparées à une **référence figée de la base E3 `63b80b7`**, indépendante de l'empreinte du gel
   (`test_diagnostic_export_frozen.py`), qui change à chaque revue. Seuls deltas autorisés, chacun exactement une fois :
   les deux marques de fermeture, l'état `closedRun`, la racine du parcours, et la ligne legacy de `displayedPDF`.
   Le bloc de conclusion (premier geste du retour principal, avant la garde du run) est figé tel que revu en A4.
   Les lectures préalables (écrites par A3) sont figées sur la zone approuvée au SHA A3 `3064cf6`.
   `App/Reader/ReaderController.swift` est identique à la base.
a. Raccord au filtre de production (code actif seulement, commentaires retirés) : les lecteurs E3 gardent leurs défauts
   (`.shared`, `center`) ; l'app n'injecte aucun filtre ; seule la lecture d'annotations passe `report: capture`, et
   `capture` y est **le paramètre** de la fermeture `read` d'`ExportPreflight` (liaison directe figée), de même pour les cartes.
c. Remarque GLM n° 4 : le module de l'app s'appelle `Kyokasho` (configuration versionnée) ; son appartenance à
   `approvedModules` est prouvée à l'exécution par un témoin Swift (analyse de dérive `E4-A4-ANALYSE-DERIVE-GARDES.md`).

Ces gardes lisent le texte : elles ne prouvent ni le rendu PDFKit ni l'exécution sur l'iPad."""

import hashlib
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
EXPORT = ROOT / "App/Library/DocumentExport.swift"
READS = ROOT / "Packages/KyokashoKit/Sources/OCRKit/ExportDiagnosedReads.swift"

# Empreintes des régions à la base `63b80b7` (calculées le 01/12/2026 sur `git show 63b80b7:<fichier>`).
BASE = {
    "aides": "2bf71d9004392388367360195060aa0b53306db7ad86523eb532e93fb7774678",
    "feuille": "2b9f45e643272a23d44f9d98e03a466e61679cdd47d179da566f6a53230d3255",
    "effets": "d01523f8a60a7f954770cb3d5c1fc76d1d3a4b4107d28efefcdac5c8f303a0b4",
    "apres": "a44da2634f5ab3b6059096ba6afcef252cc94487ee3cf412d4c835b61c4a82b6",
}
BASE_READER = "c6262ac80b86f3143797af86c375ac66210d8404e8b2be5c8c07ac8efb386764"

# Lectures préalables (après les rotations, déjà dans « feuille ») : écrites par A3, donc absentes de la base E3. Référence
# figée = la zone **approuvée par Codex** au SHA A3 `3064cf6` (`R2-CODEX-E4-A3-passage3-3064cf6.md`), elle-même revue
# contre E3 ; seul delta A4 autorisé : un commentaire (réservation au lieu de « reçoit »).
A3_PREFLIGHT = "6c2180cce623c6df9283fcfad534acfe646a7fb88d5be476e5a94a005c6ecb6e"
A4_PREFLIGHT_DELTA = (
    "        // garde ses messages ; une seule issue est réservée, et les replis captés gardent leur niveau.\n",
    "        // garde ses messages ; le journal reçoit une seule issue, et les replis captés gardent leur niveau.\n",
)
PREFLIGHT_START = "        // Une lecture de la base qui échoue arrête l'export ici"

# Deltas E4 autorisés : (texte actuel, texte de la base). Chacun présent exactement une fois.
ALLOWED = [
    ("            // E4 lot L2 : cet échec devient l'issue du parcours d'export (étape `export_egalisation`), "
     "réservée une seule fois.\n",
     '            Diagnostics.error("export : pages égalisées indisponibles pour doc \\(Diagnostics.ref(documentId))", "export")\n'),
    ("    /// E4 lot L2 : préparation dont la fenêtre a été fermée (sert seulement au diagnostic : `succes` ou `export_ferme`).\n"
     "    @State private var closedRun: UUID?\n", ""),
    ('            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { closedRun = run; dismiss() } } }\n',
     '            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }\n'),
    ("            .onDisappear { closedRun = run; task?.cancel() }\n", "            .onDisappear { task?.cancel() }\n"),
    ("        // PLAN-DIAG-001 E4 lot L2 (`E4-CONTRAT-v5.md` § 3) : un parcours par « Préparer le fichier », issue réservée "
     "une seule fois.\n"
     '        let journey = DiagnosticJourney(.export, "export", ref: DiagnosticCenter.shared.ref(doc.id))\n', ""),
]

# Conclusion figée telle que revue en A4 : premier geste du retour principal, inconditionnel, avant la garde du run.
CONCLUSION = """            await MainActor.run {
                // E4 lot L2 : l'ancien parcours finit toujours (remplacé, fermé, panne, adopté) ; jamais le nouveau.
                var failure: Error?
                if case .failure(let e) = outcome { failure = e }
                ExportJourneyConclusion.decide(replaced: run != runId, closed: closedRun == runId, error: failure,
                                               preparationFailed: failure is DocumentExport.ExportPreparationFailed).close(journey)
                guard run == runId else { return }
"""

# Liaison directe du paramètre `capture` (A3) : le tampon d'ExportPreflight reçoit les replis du lecteur E3.
BINDINGS = [
    """switch ExportPreflight.annotations(journey: journey, forward: forward, read: { capture in
                try ExportReads.annotations(model.database, documentId: doc.id, pages: pages, report: capture)
            }) {""",
    """switch ExportPreflight.cards(journey: journey, hasTemplate: picked != nil, forward: forward, read: { capture in
                guard let picked else { preconditionFailure("ExportPreflight.cards ne lit pas sans modèle") }
                return try ReviewStoreReads.exportCards(review.store, documentId: doc.id, templateId: picked.1,
                                                        report: capture)
            }) {""",
]


def strip_comments(text):
    """Code actif : commentaires `//` (hors chaînes) et `/* */` retirés ; les chaînes littérales restent."""
    out, i, n = [], 0, len(text)
    while i < n:
        if text.startswith("//", i):
            while i < n and text[i] != "\n":
                i += 1
        elif text.startswith("/*", i):
            i = text.index("*/", i) + 2
        elif text[i] == '"':
            j = i + 1
            while text[j] != '"':
                j += 2 if text[j] == "\\" else 1
            out.append(text[i:j + 1])
            i = j + 1
        else:
            out.append(text[i])
            i += 1
    return "".join(out)


def cut(text, start, end=None):
    i = text.index(start)
    return text[i:] if end is None else text[i:text.index(end, i)]


def normalized(text):
    """Le fichier actuel ramené à la base : chaque delta autorisé remplacé par son texte d'origine (une fois chacun)."""
    for now, then in ALLOWED:
        assert text.count(now) == 1, f"delta E4 attendu une seule fois : {now[:60]!r}"
        text = text.replace(now, then)
    return text


def regions(text):
    """Aides avant la feuille ; feuille et début de `start()` (valeurs transmises) ; bloc des effets ; écran après la
    garde du run."""
    return {
        "aides": cut(text, "enum DocumentExport {\n", "\nstruct DocumentExportSheet: View {"),
        "feuille": cut(text, "struct DocumentExportSheet: View {\n", "        // Une lecture de la base qui échoue arrête l'export ici"),
        "effets": cut(text, "        // Paquet complet", "            await MainActor.run {"),
        "apres": cut(text, "                guard run == runId else { return }\n"),
    }


def call(text, start):
    """Texte d'un appel, de `start` jusqu'à la parenthèse fermante correspondante."""
    i = text.index(start) + len(start)
    depth = 1
    while depth:
        depth += {"(": 1, ")": -1}.get(text[i], 0)
        i += 1
    return text[text.index(start):i]


def digest(text):
    return hashlib.sha256(text.encode()).hexdigest()


class E4A4ExportGuards(unittest.TestCase):
    def test_file_effects_and_transmitted_values_identical_to_base(self):
        text = EXPORT.read_text(encoding="utf-8")
        self.assertNotIn("pages égalisées indisponibles", text, "ligne legacy retirée")
        for name, region in regions(normalized(text)).items():
            self.assertEqual(digest(region), BASE[name], f"région « {name} » différente de la base 63b80b7")
        self.assertEqual(hashlib.sha256((ROOT / "App/Reader/ReaderController.swift").read_bytes()).hexdigest(),
                         BASE_READER, "ReaderController.swift modifié depuis 63b80b7")

    def test_preflight_zone_identical_to_reviewed_a3(self):
        text = EXPORT.read_text(encoding="utf-8")
        zone = cut(text, PREFLIGHT_START, "        // Paquet complet")
        now, then = A4_PREFLIGHT_DELTA
        self.assertEqual(zone.count(now), 1, "delta A4 attendu une seule fois")
        self.assertEqual(digest(zone.replace(now, then)), A3_PREFLIGHT,
                         "lectures préalables différentes de la zone A3 approuvée (valeurs, sorties, appels)")

    def test_conclusion_is_first_and_unconditional_on_the_same_root(self):
        text = EXPORT.read_text(encoding="utf-8")
        self.assertEqual(text.count(CONCLUSION), 1, "bloc de conclusion modifié, déplacé ou dupliqué")
        self.assertEqual(text.count("await MainActor.run {"), 1)
        self.assertEqual(strip_comments(text).count(".close(journey)"), 1, "une seule conclusion de la racine")
        self.assertIn("throw ExportPreparationFailed()", strip_comments(text))

    def test_reader_defaults_and_production_calls(self):
        reads = strip_comments(READS.read_text(encoding="utf-8"))
        for name in ("annotations", "drawing", "equalizationReference", "text", "pageTransforms"):
            signature = call(reads, f"public static func {name}(")
            self.assertIn("filter: DiagnosticOnceFilter = .shared", signature, f"{name} : filtre par défaut")
            self.assertIn("report: Report = center", signature, f"{name} : rapport par défaut")
        self.assertIn("public static let center: Report = { DiagnosticCenter.shared.emit(.erreur, $0) }", reads)
        text = strip_comments(EXPORT.read_text(encoding="utf-8"))
        calls = [call(text[m.start():], f"ExportReads.{m.group(1)}(")
                 for m in re.finditer(r"ExportReads\.(annotations|drawing|equalizationReference|text|pageTransforms)\(", text)]
        self.assertEqual(sorted(c.split("(")[0] for c in calls),
                         sorted(["ExportReads.annotations", "ExportReads.drawing", "ExportReads.equalizationReference",
                                 "ExportReads.pageTransforms"] + ["ExportReads.text"] * 3))
        for c in calls:
            self.assertNotIn("filter:", c, f"aucun filtre injecté en production : {c}")
            if not c.startswith("ExportReads.annotations("):
                self.assertNotIn("report:", c, f"rapport par défaut en production : {c}")
        for binding in BINDINGS:
            self.assertEqual(text.count(binding), 1, f"liaison directe du paramètre capture absente : {binding[:50]!r}")
        self.assertEqual(len(re.findall(r"\bcapture\b", text)), 4, "`capture` : seulement les deux paramètres et leurs deux usages")

    def test_app_module_name_is_the_target_name(self):
        """Nom effectif du module = nom de la cible : aucun `PRODUCT_MODULE_NAME` dans `project.yml` ni dans les
        `.xcconfig` versionnés qu'il applique. L'appartenance à `approvedModules` est prouvée à l'exécution
        (`ExportA4Tests.testAppModuleIsInTheExecutedSetAndTheRealMarkerRendersAsIs`). Garde de texte d'appoint
        seulement : elle ne suit ni les inclusions ni les chemins entre guillemets. La preuve qui fait foi est le nom
        **effectif** demandé à Xcode en Debug et en Release (`scripts/verifier_nom_module.sh`, lancé par
        `verifier_tout.sh` ; câblage gardé par le test suivant)."""
        project = (ROOT / "project.yml").read_text(encoding="utf-8")
        target = cut(project, "\n  Kyokasho:\n")
        self.assertIn("type: application", target)
        self.assertIn("PRODUCT_NAME: Kyokasho\n", target)
        self.assertNotIn("PRODUCT_MODULE_NAME", project, "nom de module = nom de la cible")
        configs = re.findall(r"^\s+(?:Debug|Release): (\S+\.xcconfig)$", target, re.M)
        self.assertEqual(sorted(set(configs)), ["App/Config/App.xcconfig"])
        for config in sorted(set(configs)) + ["App/Config/App.xcconfig"]:
            self.assertNotIn("PRODUCT_MODULE_NAME", (ROOT / config).read_text(encoding="utf-8"), config)

    def test_effective_module_name_check_is_wired(self):
        """`verifier_tout.sh` (profil complet) lance la preuve Xcode et compte son échec ; le script interroge Debug et
        Release et exige exactement `Kyokasho`."""
        script = (ROOT / "scripts" / "verifier_nom_module.sh").read_text(encoding="utf-8")
        self.assertIn('ATTENDU="Kyokasho"', script)
        self.assertIn("for CONFIG in Debug Release; do", script)
        self.assertIn("-target Kyokasho -configuration \"$CONFIG\" -showBuildSettings", script)
        verif = (ROOT / "scripts" / "verifier_tout.sh").read_text(encoding="utf-8")
        self.assertIn('if "$ROOT/scripts/verifier_nom_module.sh" >"$JOURNAUX/module.log" 2>&1; then', verif)
        self.assertIn('ajouter_echec "nom du module"', verif)

if __name__ == "__main__":
    unittest.main()
