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
   `App/Reader/ReaderController.swift` : depuis E4 L9 (`E4-L9-CONTRAT.md` r4 § 2 bis, accord de NOxygen59 du 06/12/2026),
   la comparaison intégrale devient une garde de ce que l'export utilise réellement : la région continue du verrou
   `equalizationLock` à la fin de `commonHeight` (assistant d'égalisation partagé et ses aides), code actif seulement,
   comparée à la même région de `63b80b7` après inversion des seuls deltas L9 (rappel de faits facultatif), chacun
   exactement une fois.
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

from test_diagnostic_appmodel_frozen import strip_swift_comments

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
# Empreinte du fichier entier à `63b80b7` : provenance de la référence ci-dessous (revérifiée si Git est disponible).
BASE_READER = "c6262ac80b86f3143797af86c375ac66210d8404e8b2be5c8c07ac8efb386764"
READER = ROOT / "App/Reader/ReaderController.swift"
READER_REGION_START = "    nonisolated private static let equalizationLock = NSLock()\n"
READER_REGION_LAST = "    nonisolated static func commonHeight("
# Région de l'égalisation partagée à `63b80b7` (code actif, `reader_region`), calculée le 07/12/2026 sur
# `git show 63b80b7:App/Reader/ReaderController.swift`.
BASE_READER_EQUALIZATION = "11afff776fe1e6f4c1cbd02d85650b04fd081d6261c23ca3f0989270a5480691"
# Deltas E4 L9 (inventaire Codex `R-CODEX-E4-L9-INVENTAIRE.md` § 5, A à H) : (code actif actuel, code de la base).
READER_ALLOWED = [
    ("A signature", "                                            reportEqualization: ((ReaderEqualizationFact) -> Void)? = nil,\n", ""),
    ("B failed", "            if let reportEqualization { reportEqualization(.preparationFailed) } else { onPreparationFailure() }\n",
     "            onPreparationFailure()\n"),
    ("C marqueur vide", "                if stored == nil { remember(PDFDocument(url: url).flatMap(commonHeight)) }\n"
     "                reportEqualization?(.emptyMarker)\n",
     "                if stored == nil { remember(PDFDocument(url: url).flatMap(commonHeight)) }\n"),
    ("D cache accepté", "                if stored == nil { remember(PDFDocument(url: pdfFile).flatMap { preparedHeight($0, boxes) }) }\n"
     "                reportEqualization?(.cacheAccepted)\n",
     "                if stored == nil { remember(PDFDocument(url: pdfFile).flatMap { preparedHeight($0, boxes) }) }\n"),
    ("E rejet", "            if let reportEqualization { reportEqualization(.cacheRejected) } else {\n"
     '                Diagnostics.error("paire d’égalisation incohérente rejetée : doc \\(Diagnostics.ref(documentId))", "lecteur")\n'
     "            }\n",
     '            Diagnostics.error("paire d’égalisation incohérente rejetée : doc \\(Diagnostics.ref(documentId))", "lecteur")\n'),
    ("F mise à l'échelle", "            let factor = PageEqualization.factor(height: height, common: common)\n"
     "            if let factor, let (scaled, doc) = scaledPage(page, factor: factor) {\n"
     "                pages.append(scaled)\n"
     "                helpers.append(doc)\n"
     "                rescaled = true\n"
     "            } else {\n"
     "                pages.append(page)\n"
     "                if factor != nil { reportEqualization?(.scalingFailed) }\n"
     "            }\n",
     "            if let factor = PageEqualization.factor(height: height, common: common), let (scaled, doc) = scaledPage(page, factor: factor) {\n"
     "                pages.append(scaled)\n"
     "                helpers.append(doc)\n"
     "                rescaled = true\n"
     "            } else {\n"
     "                pages.append(page)\n"
     "            }\n"),
    ("G aucune page", "            try? JSONEncoder().encode([[CGFloat]]()).write(to: boxesFile, options: .atomic)\n"
     "            reportEqualization?(.noPageScaled)\n",
     "            try? JSONEncoder().encode([[CGFloat]]()).write(to: boxesFile, options: .atomic)\n"),
    ("H préparation acceptée", "        guard let pdf = PDFDocument(url: pdfFile), pdf.pageCount == boxes.count else { return failed() }\n"
     "        reportEqualization?(.preparedAccepted)\n",
     "        guard let pdf = PDFDocument(url: pdfFile), pdf.pageCount == boxes.count else { return failed() }\n"),
]

# Lectures préalables (après les rotations, déjà dans « feuille ») : écrites par A3, donc absentes de la base E3. Référence
# figée = la zone **approuvée par Codex** au SHA A3 `3064cf6` (`R2-CODEX-E4-A3-passage3-3064cf6.md`), elle-même revue
# contre E3 ; seul delta A4 autorisé : un commentaire (réservation au lieu de « reçoit »).
A3_PREFLIGHT = "6c2180cce623c6df9283fcfad534acfe646a7fb88d5be476e5a94a005c6ecb6e"
A4_PREFLIGHT_DELTA = (
    "        // garde ses messages ; une seule issue est réservée, et les replis captés gardent leur niveau.\n",
    "        // garde ses messages ; le journal reçoit une seule issue, et les replis captés gardent leur niveau.\n",
)
# Amendement LENT (accord de NOxygen59 du 13/12/2026) : OCR lu pour le Markdown seulement. Seul delta de code.
LENT_PREFLIGHT_DELTA = (
    "pages: pages, includingOCR: format == .markdown,\n                                            report: capture)\n",
    "pages: pages, report: capture)\n",
)
PREFLIGHT_START = "        // Une lecture de la base qui échoue arrête l'export ici"

# Deltas E4 autorisés : (texte actuel, texte de la base). Chacun présent exactement une fois.
ALLOWED = [
    # Fenêtres dessinées par l'app (demande de NOxygen59 du 29/12/2026, maquette acceptée) : habillage de la liste.
    ('            .groupLook()\n            .navigationTitle(', '            .navigationTitle('),
    ('ExportButton(files: [result]) {', 'ShareLink(item: result) {'),
    # E6 (AV-UX-C-15, maquette acceptée par NOxygen59 le 22/12/2026) : formats rangés par usage, libellés d'un CBZ.
    ('                ForEach(DocumentExport.Format.Group.allCases) { group in\n                Section(group.title) {\n                    ForEach(group.formats) { f in\n',
     '                Section("Format") {\n                    ForEach(DocumentExport.Format.allCases) { f in\n'),
    ('                                    Text(f.title(for: document)).foregroundStyle(.primary)\n                                    Text(f.detail(for: document)).font(.caption).foregroundStyle(.secondary)\n',
     '                                    Text(f.title).foregroundStyle(.primary)\n                                    Text(f.detail).font(.caption).foregroundStyle(.secondary)\n'),
    ('                .disabled(working != nil)\n                }\n                if format.usesPages {\n',
     '                .disabled(working != nil)\n                if format.usesPages {\n'),
    # Amendement R-1 (demande de NOxygen59 du 14/12/2026) : numéro de page à taper.
    ('                        PageRangeFields(first: $first, last: $last, count: document.pageCount)\n',
     '                        Stepper("De la page \\(first)", value: $first, in: 1...max(1, last))\n                        Stepper("À la page \\(last)", value: $last, in: first...max(first, document.pageCount))\n'),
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
    # Amendement D-6 (accord de NOxygen59 du 10/12/2026) : un run fermé, remplacé ou en échec efface son `tmp/Export/<uuid>`.
    ("            // D-6 (amendement du 10/12/2026) : dossier de ce run, effacé plus bas s'il ne peut plus être partagé.\n"
     "            var made: URL?\n", ""),
    ("                let folder = try DocumentExport.folder()\n                made = folder\n",
     "                let folder = try DocumentExport.folder()\n"),
    ("            let madeFolder = made\n", ""),
]

# Conclusion figée telle que revue en A4 : premier geste du retour principal, inconditionnel, avant la garde du run.
# Amendement D-6 (accord de NOxygen59 du 10/12/2026) : nettoyage du dossier du run entre la conclusion et la garde.
CONCLUSION = """            await MainActor.run {
                // E4 lot L2 : l'ancien parcours finit toujours (remplacé, fermé, panne, adopté) ; jamais le nouveau.
                var failure: Error?
                if case .failure(let e) = outcome { failure = e }
                ExportJourneyConclusion.decide(replaced: run != runId, closed: closedRun == runId, error: failure,
                                               preparationFailed: failure is DocumentExport.ExportPreparationFailed).close(journey)
                // D-6 : remplacé, fermé ou en échec, ce dossier ne sera jamais partagé ; effacé hors du fil principal.
                if let madeFolder, run != runId || closedRun == runId || failure != nil {
                    Task.detached { try? FileManager.default.removeItem(at: madeFolder) }
                }
                if closedRun == runId { return }  // D-6 : fenêtre fermée, son fichier n'est jamais proposé.
                guard run == runId else { return }
"""

# Liaison directe du paramètre `capture` (A3) : le tampon d'ExportPreflight reçoit les replis du lecteur E3.
BINDINGS = [
    """switch ExportPreflight.annotations(journey: journey, forward: forward, read: { capture in
                try ExportReads.annotations(model.database, documentId: doc.id, pages: pages, includingOCR: format == .markdown,
                                            report: capture)
            }) {""",
    """switch ExportPreflight.cards(journey: journey, hasTemplate: picked != nil, forward: forward, read: { capture in
                guard let picked else { preconditionFailure("ExportPreflight.cards ne lit pas sans modèle") }
                return try ReviewStoreReads.exportCards(review.store, documentId: doc.id, templateId: picked.1,
                                                        report: capture)
            }) {""",
]


def strip_comments(text):
    """Code actif : commentaires `//` (hors chaînes) retirés ; les chaînes littérales restent. Tout commentaire de bloc
    `/*` est **refusé** (R2 L9 passage 4, décision de NOxygen59 du 07/12/2026) : Swift imbrique ces commentaires et une
    imitation en Python peut garder dans l'empreinte une ligne que Swift ne compile plus. Les fichiers lus ici n'en ont
    aucun ; en ajouter un fait échouer la garde."""
    out, i, n = [], 0, len(text)
    while i < n:
        if text.startswith("//", i):
            while i < n and text[i] != "\n":
                i += 1
        elif text.startswith("/*", i) or text.startswith("*/", i):
            raise AssertionError("commentaire de bloc refusé dans un fichier gardé (empreinte du code actif)")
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


def reader_region(text):
    """Région continue du verrou à l'accolade fermante de `commonHeight`, code actif : commentaires retirés, espaces de
    fin et lignes vides ôtés, rien d'autre réécrit. Échoue si une ancre manque ou est double (jamais de région vide)."""
    active = "\n".join(line.rstrip() for line in strip_comments(text).split("\n") if line.strip()) + "\n"
    assert active.count(READER_REGION_START) == 1, "ancre du verrou absente ou double"
    assert active.count(READER_REGION_LAST) == 1, "ancre de commonHeight absente ou double"
    start = active.index(READER_REGION_START)
    i = active.index("{", active.index(READER_REGION_LAST)) + 1
    depth = 1
    while depth:
        depth += {"{": 1, "}": -1}.get(active[i], 0)
        i += 1
    region = active[start:i] + "\n"
    for anchor in ("static func equalizedDocument(", "static func scaledPage(", "equalizationLock.lock()",
                   "defer { equalizationLock.unlock() }"):
        assert region.count(anchor) == 1, f"région incomplète : {anchor}"
    return region


def reader_normalized(region):
    """Région actuelle ramenée à la base : chaque delta L9 inversé, présent exactement une fois."""
    for name, now, then in READER_ALLOWED:
        assert region.count(now) == 1, f"delta L9 « {name} » attendu une seule fois"
        region = region.replace(now, then)
    assert "reportEqualization" not in region, "rappel L9 hors des deltas admis"
    return region


class E4A4ExportGuards(unittest.TestCase):
    def test_file_effects_and_transmitted_values_identical_to_base(self):
        text = EXPORT.read_text(encoding="utf-8")
        self.assertNotIn("pages égalisées indisponibles", text, "ligne legacy retirée")
        for name, region in regions(normalized(text)).items():
            self.assertEqual(digest(region), BASE[name], f"région « {name} » différente de la base 63b80b7")

    def test_reader_shared_equalization_identical_to_base_except_l9(self):
        region = reader_normalized(reader_region(READER.read_text(encoding="utf-8")))
        self.assertEqual(digest(region), BASE_READER_EQUALIZATION,
                         "égalisation partagée lecteur/export différente de 63b80b7 hors deltas L9")

    def test_reader_reference_comes_from_base_blob(self):
        import subprocess
        try:
            blob = subprocess.run(["git", "-C", str(ROOT), "show", "63b80b7:App/Reader/ReaderController.swift"],
                                  capture_output=True, check=True).stdout
        except (OSError, subprocess.CalledProcessError):
            self.skipTest("Git ou l'objet 63b80b7 indisponible : provenance non revérifiée")
        self.assertEqual(hashlib.sha256(blob).hexdigest(), BASE_READER)
        self.assertEqual(digest(reader_region(blob.decode("utf-8"))), BASE_READER_EQUALIZATION)

    def test_export_calls_shared_helper_without_callback(self):
        text = strip_comments(EXPORT.read_text(encoding="utf-8"))
        self.assertEqual(text.count("ReaderController.equalizedDocument("), 1)
        self.assertNotIn("reportEqualization", text)
        self.assertNotIn("onPreparationFailure", text)

    def test_export_binds_to_the_guarded_declaration(self):
        """R2 L9 constat 1 (passages 1 et 2) : l'export ne passe que trois arguments ; une surcharge exacte ajoutée hors de
        la région (même fichier, extension, autre module) capterait son appel sans toucher la région hachée. Contrôle sur
        le texte **brut** de tout le code compilé (`App/`, `Packages/*/Sources`), sans effaceur de commentaires : aucune
        écriture (commentaire intercalé `func/**/nom`, accents graves, attribut) ne peut déclarer ou appeler ce nom sans
        contenir la sous-chaîne `equalizedDocument`. Toute occurrence, y compris en commentaire, est donc inventoriée :
        déclaration (dans la région gardée), appel du lecteur (dans `build`), appel de l'export, deux mentions en
        commentaire des sources ReaderCore. Le lecteur n'a aucun jeton `#if`/`#else`/`#elseif`/`#endif` avant la fin de la région, où qu'il soit (règle
        conservatrice : un commentaire devant `#if` ne le masque pas à Swift ; un commentaire citant ces mots échouerait) : pas de condition de
        compilation qui l'écarte. Un commentaire nouveau qui cite le nom fait échouer la garde : à inventorier ici."""
        swift = list((ROOT / "App").rglob("*.swift")) + list((ROOT / "Packages").glob("*/Sources/**/*.swift"))
        uses = {}
        for path in swift:
            n = path.read_text(encoding="utf-8").count("equalizedDocument")
            if n:
                uses[path.relative_to(ROOT).as_posix()] = n
        self.assertEqual(uses, {"App/Reader/ReaderController.swift": 2, "App/Library/DocumentExport.swift": 1,
                                "Packages/KyokashoKit/Sources/ReaderCore/EqualizedBoxes.swift": 1,
                                "Packages/KyokashoKit/Sources/ReaderCore/ReaderOpeningJourney.swift": 1},
                         "occurrence brute de equalizedDocument non inventoriée")
        for path in ("Packages/KyokashoKit/Sources/ReaderCore/EqualizedBoxes.swift",
                     "Packages/KyokashoKit/Sources/ReaderCore/ReaderOpeningJourney.swift"):
            self.assertNotIn("equalizedDocument", strip_swift_comments((ROOT / path).read_text(encoding="utf-8")),
                             f"{path} : mention en commentaire seulement")
        raw = READER.read_text(encoding="utf-8")
        start = raw.index(READER_REGION_START)
        end = raw.index("\n    }\n", raw.index(READER_REGION_LAST))
        self.assertEqual(raw[start:end].count("equalizedDocument"), 1, "déclaration dans la région brute")
        self.assertEqual(raw[start:end].count("    nonisolated static func equalizedDocument("), 1)
        build = raw[raw.index("    nonisolated static func build("):]
        build = build[:build.index("\n    }\n")]
        self.assertEqual(build.count("equalizedDocument("), 1, "l'autre occurrence est l'appel de build")
        self.assertEqual(re.findall(r"#\s*(?:if|else|elseif|endif)\b", raw[:end]), [],
                         "aucun jeton de directive avant la fin de la région, même après un commentaire")
        self.assertNotIn("static func equalizedDocument(", strip_comments(EXPORT.read_text(encoding="utf-8")))

    def test_preflight_zone_identical_to_reviewed_a3(self):
        text = EXPORT.read_text(encoding="utf-8")
        zone = cut(text, PREFLIGHT_START, "        // Paquet complet")
        for now, then in (A4_PREFLIGHT_DELTA, LENT_PREFLIGHT_DELTA):
            self.assertEqual(zone.count(now), 1, "delta A4 ou LENT attendu une seule fois")
            zone = zone.replace(now, then)
        self.assertEqual(digest(zone), A3_PREFLIGHT,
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
