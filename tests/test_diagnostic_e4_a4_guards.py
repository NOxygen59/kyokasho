# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DIAG-001 E4 option A, A4 (`E4-CONTRAT-v5.md` § 6 c-d et raccord du § 6 a) : gardes statiques de l'export.

d. Effets fichiers : les régions de `App/Library/DocumentExport.swift` qui fabriquent le fichier sont comparées à une
   **référence figée de la base E3 `63b80b7`**, indépendante de l'empreinte du gel (`test_diagnostic_export_frozen.py`),
   qui, elle, change à chaque revue. Seul delta autorisé : dans `displayedPDF`, la ligne legacy « pages égalisées
   indisponibles » remplacée par un commentaire E4 (normalisé ci-dessous). `App/Reader/ReaderController.swift` est
   identique à la base.
a. Raccord au filtre de production : les lecteurs E3 gardent leurs défauts (`.shared`, `center`) ; les appels de l'app
   n'injectent aucun filtre ; seul l'appel d'`annotations` passe `report: capture` (choix A3).
c. Remarque GLM n° 4 : le module de l'app est `Kyokasho` et figure réellement dans `approvedModules`.

Ces gardes lisent le texte : elles ne prouvent ni le rendu PDFKit ni l'exécution sur l'iPad."""

import hashlib
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
EXPORT = ROOT / "App/Library/DocumentExport.swift"
READS = ROOT / "Packages/KyokashoKit/Sources/OCRKit/ExportDiagnosedReads.swift"
EVENT = ROOT / "Packages/KyokashoKit/Sources/DiagnosticKit/DiagnosticEvent.swift"

# Empreintes des régions à la base `63b80b7` (calculées le 01/12/2026 sur `git show 63b80b7:<fichier>`).
BASE = {
    "aides": "2bf71d9004392388367360195060aa0b53306db7ad86523eb532e93fb7774678",
    "effets": "d01523f8a60a7f954770cb3d5c1fc76d1d3a4b4107d28efefcdac5c8f303a0b4",
    "apres": "a44da2634f5ab3b6059096ba6afcef252cc94487ee3cf412d4c835b61c4a82b6",
}
BASE_READER = "c6262ac80b86f3143797af86c375ac66210d8404e8b2be5c8c07ac8efb386764"

LEGACY = '            Diagnostics.error("export : pages égalisées indisponibles pour doc \\(Diagnostics.ref(documentId))", "export")\n'
E4LINE = ("            // E4 lot L2 : cet échec devient l'issue du parcours d'export (étape `export_egalisation`), "
          "réservée une seule fois.\n")


def cut(text, start, end=None):
    i = text.index(start)
    return text[i:] if end is None else text[i:text.index(end, i)]


def regions(text):
    """Aides avant la feuille (fabrication, rendu, égalisation, zip, Anki…), valeurs passées à la tâche et bloc des
    effets, puis traitement de l'écran après la conclusion."""
    return {
        "aides": cut(text, "enum DocumentExport {\n", "\nstruct DocumentExportSheet: View {").replace(E4LINE, LEGACY, 1),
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


class E4A4ExportGuards(unittest.TestCase):
    def test_file_effects_identical_to_base(self):
        text = EXPORT.read_text(encoding="utf-8")
        self.assertEqual(text.count(E4LINE), 1, "seul delta autorisé dans displayedPDF : une fois")
        self.assertNotIn("pages égalisées indisponibles", text, "ligne legacy retirée")
        for name, region in regions(text).items():
            got = hashlib.sha256(region.encode()).hexdigest()
            self.assertEqual(got, BASE[name], f"région « {name} » différente de la base 63b80b7")
        reader = hashlib.sha256((ROOT / "App/Reader/ReaderController.swift").read_bytes()).hexdigest()
        self.assertEqual(reader, BASE_READER, "ReaderController.swift modifié depuis 63b80b7")

    def test_closing_marks_and_marker_on_the_same_root(self):
        text = EXPORT.read_text(encoding="utf-8")
        self.assertIn('Button("Fermer") { closedRun = run; dismiss() }', text)
        self.assertIn(".onDisappear { closedRun = run; task?.cancel() }", text)
        self.assertIn("preparationFailed: failure is DocumentExport.ExportPreparationFailed).close(journey)", text)
        self.assertIn("throw ExportPreparationFailed()", text)

    def test_reader_defaults_and_production_calls(self):
        reads = READS.read_text(encoding="utf-8")
        for name in ("annotations", "drawing", "equalizationReference", "text", "pageTransforms"):
            signature = call(reads, f"public static func {name}(")
            self.assertIn("filter: DiagnosticOnceFilter = .shared", signature, f"{name} : filtre par défaut")
            self.assertIn("report: Report = center", signature, f"{name} : rapport par défaut")
        self.assertIn("public static let center: Report = { DiagnosticCenter.shared.emit(.erreur, $0) }", reads)
        text = EXPORT.read_text(encoding="utf-8")
        calls = [call(text[m.start():], f"ExportReads.{m.group(1)}(")
                 for m in re.finditer(r"ExportReads\.(annotations|drawing|equalizationReference|text|pageTransforms)\(", text)]
        names = [c.split("(")[0] for c in calls]
        self.assertEqual(sorted(names), sorted(["ExportReads.annotations", "ExportReads.drawing",
                                                "ExportReads.equalizationReference", "ExportReads.text",
                                                "ExportReads.text", "ExportReads.text", "ExportReads.pageTransforms"]))
        for c in calls:
            self.assertNotIn("filter:", c, f"aucun filtre injecté en production : {c}")
            if c.startswith("ExportReads.annotations("):
                self.assertIn("report: capture", c, "annotations : tampon d'ExportPreflight (A3)")
            else:
                self.assertNotIn("report:", c, f"rapport par défaut en production : {c}")

    def test_app_module_is_approved(self):
        project = (ROOT / "project.yml").read_text(encoding="utf-8")
        target = cut(project, "\n  Kyokasho:\n", "\n  KyokashoTests:" if "\n  KyokashoTests:" in project else None)
        self.assertIn("type: application", target)
        self.assertIn("PRODUCT_NAME: Kyokasho\n", target)
        self.assertNotIn("PRODUCT_MODULE_NAME", project, "nom de module = nom de la cible")
        event = EVENT.read_text(encoding="utf-8")
        literal = cut(event, "static let approvedModules: Set<String> = [", "]")
        modules = re.findall(r'"([^"]+)"', literal)
        self.assertIn("Kyokasho", modules, "module de l'app approuvé au rendu")


if __name__ == "__main__":
    unittest.main()
