# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DIAG-001 E4 lot L10 (`E4-L10-CONTRAT.md` r7 § 6) : câblage des racines `pages_*`, `drive_import` et
`pages_reprise` sur les instructions **effectives** (commentaires `//` retirés). La décision est éprouvée en Swift
(`PageMutationJourneyTests`, et le vrai `PageShift` dans `PageShiftTests/PageMutationL10Tests.swift`) ; `DriveViews`
n'a pas de cible XCTest, donc ce contrôle garde ce que le harnais n'exécute pas, plus l'ordre des effets existants contre
une référence **épinglée** (base `e1e5e62`, identique à `ea5c8fe` pour ces fichiers). `test_diagnostic_pageshift_wiring.py`
(sites E3) reste intact et complémentaire."""

import hashlib
import re
import subprocess
import unittest
from pathlib import Path

from test_diagnostic_appmodel_frozen import strip_swift_comments

ROOT = Path(__file__).resolve().parents[1]
PAGESHIFT = ROOT / "App/Library/PageShift.swift"
DRIVE = ROOT / "App/Drive/DriveViews.swift"
BASE = "e1e5e627700c62ce500c584829f90e5196a4a63e"

# Appelants gelés (§ 2) : octets identiques à la base.
FROZEN_CALLERS = {
    "App/Library/AddPagesView.swift": "453f3aed49678e28bd47d9e80ecfcacce1fe091b740baf9d7eb10ca9ea28df37",
    "App/Library/RemovePagesView.swift": "2ffe1296caa76c13d658e4c6be1cd285aabcd22b378d67b21e24ec186aaa8e50",
    "App/KyokashoApp.swift": "e5864c26a9c03d7c1ab41918de685480c4de49e9b303f959f957c771e72b36a2",
    "App/AppModel.swift": "60d9b614161e1194f2941c7537ee9e2ebfa8eb45072f8c06b65e4fa4bb6330c2",
}
# Message au singulier pour une seule page (accord de NOxygen59 du 31/12/2026) : le reste du fichier ne change pas.
ONE_PAGE_MESSAGE = ((
    '                if selected.count == 1 {\n                    Text("Page \\(labels(selected.sorted())). Elle sera retirée du document. '
    'Pendant 30 jours, tu pourras la restaurer avec ses notes, dessins et analyses ; ensuite elle sera effacée. '
    'Les cartes de révision sont gardées.")\n                } else {\n                    Text("Pages \\(labels(selected.sorted())). '
    'Elles seront retirées du document. Pendant 30 jours, tu pourras les restaurer avec leurs notes, dessins et analyses ; '
    'ensuite elles seront effacées. Les cartes de révision sont gardées.")\n                }\n',
    '                Text("Pages \\(labels(selected.sorted())). Elles seront retirées du document. Pendant 30 jours, tu pourras les '
    'restaurer avec leurs notes, dessins et analyses ; ensuite elles seront effacées. Les cartes de révision sont gardées.")\n'),)
# Fenêtres dessinées par l'app (demande de NOxygen59 du 29/12/2026, maquette acceptée le même jour) : seuls ces mots ont
# changé. Remis à l'ancien nom, chaque fichier doit retrouver l'empreinte de la base.
WINDOW_NAMES = (
    ("                .appScreenRoot()\n", ""), ("            .groupLook(margin: 20)\n", ""), (".groupLook(margin: 20)", ""),
    ('.appConfirmation("Mettre ce journal de côté ?", isPresented: $confirmingAside) {',
     '.confirmationDialog("Mettre ce journal de côté ?", isPresented: $confirmingAside,\n'
     '                                            titleVisibility: .visible) {'),
    (".appAlert(", ".alert("), (".systemSheet(", ".sheet("), (".appDismissDisabled(", ".interactiveDismissDisabled("),
)
# Vitesse (accord de NOxygen59 du 29/12/2026, « et oui tu peux modifier ») : `AppModel` n'annonce que ce qui change. Même principe.
QUIET_ANNOUNCES = (
    ("                // Cette liste arrive à chaque page tournée (position enregistrée) : n'annoncer que ce qui change, sinon l'accueil, caché\n"
     "                // derrière le livre, se redessine en entier (mesuré le 29/12/2026).\n"
     "                let trashed = all.filter { self.trash.contains($0.id) }\n"
     "                if trashed != self.trashedDocuments { self.trashedDocuments = trashed }\n",
     "                self.trashedDocuments = all.filter { self.trash.contains($0.id) }\n"),
    ("                var tabs = self.tabs\n                tabs.keep(only: Set(list.map(\\.id)))\n"
     "                if tabs != self.tabs { self.tabs = tabs }\n",
     "                self.tabs.keep(only: Set(list.map(\\.id)))\n"),
)
BASE_PAGESHIFT = "5e0d6d20494c2b0e46bc6ed62a57c66803f6efb39d5dde2cfc83473c9c570219"
BASE_PENDING = "9458526ebb0234b48262b6658bfa6a8805b402f1b9f015ba0c77ec48cef0bc0b"

# Effets existants, dans l'ordre, par fonction (relevés sur la base ; `run` y portait le corps devenu `shift`).
EFFECT = re.compile(r'(?:offActorFault\.hit|fault\?|hit)\("[^"]+"\)|Task\.checkCancellation\(\)|checkCancellation\(context\)'
                    r'|\.write\(to: marker|removeItem\(at: marker\)|endPageMutation|beginPageMutation|drainWrites')
BASE_EFFECTS = {
    "    private static func save(": ['hit("journal.before")', '.write(to: marker', 'hit("journal.after")'],
    "    static func withDriveReplacement<T>(": [
        "drainWrites", "beginPageMutation", "checkCancellation", "endPageMutation", 'fault?("remplacement.lecture_base")',
        'fault?("remplacement.retrait_journal")', "removeItem(at: marker)", "endPageMutation"],
    "    private static func shift(": [
        "drainWrites", "beginPageMutation", 'fault?("pdf_temporaire.retrait")', "checkCancellation", "checkCancellation",
        'hit("build.after")', "checkCancellation", "endPageMutation", "endPageMutation"],
    "    private static func prepareAndComplete(": ['fault?("brouillons.lecture")'],
    "    private static func completeReplacement(": [
        'hit("database.before")', 'fault?("reprise.retrait_journal")', "removeItem(at: marker)", 'hit("database.after")',
        'hit("cards.before")', 'hit("cards.after")', 'hit("complete.before")', "removeItem(at: marker)"],
    "    static func reconcile(": ["removeItem(at: marker)"],
}
BASE_FUNCTION = {"    private static func shift(": "    private static func run("}

# Constat R2 n° 3 : chaque région touchée est figée telle que livrée (lignes effectives, commentaires retirés) — sans
# Git, donc aussi sur l'archive des mutants de test. Un retour anticipé, un appel ajouté ou déplacé change l'empreinte.
REGIONS = {
    PAGESHIFT: {
        # Données fragiles 17/12, 3239aab : cible Drive, empreinte à la reprise, cartes hors pagination (écarts ci-dessous).
        "    static func withDriveReplacement<T>(": "66514d715119e5ea228455df2b3a0f25068b640daa1a3416a453d8114f163011",
        "    private static func complete(": "8f0f83735b00f01c345cf3598f9ce0c99a6c87e892d713512deb56ce76f32f02",
        "    private static func installFiles(": "18dcf111b00e80ae0283b1c2ceac94c320fbce574e89a07652f4fdada198f7ae",
        "    private static func completeReplacement(": "a6b0c2f92d6235840f6b7975a84236d65904742e48fef0b765176f07d678006d",
        "    static func reconcile(": "887082029e5073ccfc9c26241de400499cce2a8f707b6d279103011aa75e3bac",
        # Amendement R-8 (recette 1.7.0, 14/12/2026) : les pages en boucle suivent leur page, pages restaurées comprises, et leurs numéros sont vérifiés avant. Le texte des illustrations suit aussi. Revue Codex du lot.
        # Accord de NOxygen59 du 25/12/2026 (« Oui, les quatre ») : copies retirées si aucun journal n'a été écrit.
        "    private static func prepareAndComplete(": "b752f669af7b3a22ca0a1117d2584ca9193937a6ac85ccf2277dec0fa85b8ae1",
        "    private static func save(": "40f841219e3e7fa243297246fbb541439df35df2aa4787d261a153510d6a3ca8",
        "    private static func shift(": "29f6c1c538c048d9895c4f1d6b3f6670fe33fee6ac7611a2c25d76a3530c2986",
        "    private static func run(": "e07547d56943a4caacd6f7831d625e6a66bd14c478eeca76f3b36a4b86b5afdd",
    },
    DRIVE: {
        "    func importFromDrive(url: URL": "6a7e80631c729955fdd887c890132eff27aa357ea7b23644030a0568adbc17ef",
        "    private func importFromDrive(url: URL": "ad31a0a75d5b14dfa76cbf31efb82f3bc92a373bb0c832820e41a68d07bcec3c",
    },
}
# Et l'écart à la base est exactement celui relu en revue (empreinte du diff unifié sans contexte), `installFiles`
# compris (écart vide). Vérifié seulement avec Git.
BASE_DELTAS = {
    "    static func withDriveReplacement<T>(": "a731f531529da2c2f1fcbe6cbb9da3a7125f386f3a443d55a42ec449f8b3490f",
    "    private static func complete(": "8fe57bc6e12049ede5e3f350519403897d099960f0e3f69d162917e552bfb4ce",
    "    private static func installFiles(": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    "    private static func completeReplacement(": "09908535d9a35d6670bddee9b63fa3822b885ef3be3cb89df1a999041d612702",
    "    static func reconcile(": "338b8f44b6301d760a0592e076ce6ca56a9e070187ad4c6ac438200f85d2ed44",
    "    private static func prepareAndComplete(": "b0401635412cddf5792ef62fb2d0ccda5c7d264c3b89f7eea01648d704ecb713",
    "    private static func save(": "09c829efd530069596bf4b185005ae49d37d2d89ab1fd8c37aa47e8f129adbbd",
    "    private static func shift(": "7021afad8c451291280fc56266a7445bf8522f1baa13d123f6c6f6dd912f249e",
}
DRIVE_DELTA = [
    "-func importFromDrive(url: URL, file: GoogleDrive.File, language: OCRTargetLanguage? = nil) async throws {",
    "-defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }",
    "+private func importFromDrive(url: URL, file: GoogleDrive.File, language: OCRTargetLanguage?,",
    "+context: PageMutationContext) async throws -> DriveImportForm {",
    "+do {",
    "+} catch {",
    "+context.markCancellationSite()",
    "+throw error",
    "+}",
    "-replacement: plan, operation: perform)",
    "+replacement: plan, context: context, operation: perform)",
    "+context.markWrites(.importStarted)",
    "+return DriveImportForm.classify(hadExisting: existing != nil, isNew: result.isNew, planned: plan != nil,",
    "+completeReturned: context.completeReturned)",
]


def digest(text):
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def delta(base_lines, current_lines):
    import difflib
    return [x for x in difflib.unified_diff(base_lines, current_lines, lineterm="", n=0)
            if not x.startswith(("---", "+++", "@@"))]


def raw(path):
    return path.read_text(encoding="utf-8")


def code(path):
    return strip_swift_comments(raw(path))


def body(text, start):
    i = text.index(start)
    return text[i:text.index("\n    }\n", i)]


def lines(text):
    return [l.strip() for l in text.splitlines() if l.strip()]


def effects(text):
    return [e if "checkCancellation" not in e else "checkCancellation" for e in EFFECT.findall(text)]


def git_blob(path):
    try:
        return subprocess.run(["git", "-C", str(ROOT), "show", f"{BASE}:{path}"], capture_output=True, check=True).stdout
    except (OSError, subprocess.CalledProcessError):
        return None


class DiagnosticE4L10WiringTests(unittest.TestCase):
    # Prudence lexicale (inventaire Codex § 5.2) : aucune construction que l'effaceur de commentaires ne comprend pas.
    def test_files_have_no_block_comment_directive_or_multiline_string(self):
        for path in (PAGESHIFT, DRIVE):
            text = raw(path)
            self.assertNotIn("/*", text, path.name)
            self.assertNotIn("*/", text, path.name)
            self.assertNotIn('"""', text, path.name)
            self.assertEqual(re.findall(r"#\s*(?:if|elseif|else|endif)\b", text), [], path.name)

    def test_frozen_callers_and_pending_unchanged(self):
        for name, digest in FROZEN_CALLERS.items():
            content = raw(ROOT / name)
            for now, then in WINDOW_NAMES + QUIET_ANNOUNCES + ONE_PAGE_MESSAGE:
                content = content.replace(now, then)
            self.assertEqual(hashlib.sha256(content.encode()).hexdigest(), digest, name)
        text = raw(PAGESHIFT)
        start = text.index("    struct Pending: Codable {")
        pending = text[start:text.index("\n    }\n", start) + 7]
        self.assertEqual(hashlib.sha256(pending.encode("utf-8")).hexdigest(), BASE_PENDING, "Pending inchangé")

    def test_pinned_reference_matches_base_commit(self):
        blob = git_blob("App/Library/PageShift.swift")
        if blob is None:
            self.skipTest("Git ou la base indisponible : provenance non revérifiée")
        self.assertEqual(hashlib.sha256(blob).hexdigest(), BASE_PAGESHIFT)
        base = strip_swift_comments(blob.decode("utf-8"))
        for start, expected in BASE_EFFECTS.items():
            self.assertEqual(effects(body(base, BASE_FUNCTION.get(start, start))), expected, start)
        for name, digest in FROZEN_CALLERS.items():
            self.assertEqual(hashlib.sha256(git_blob(name) or b"").hexdigest(), digest, name)

    def test_existing_effects_keep_their_order(self):
        text = code(PAGESHIFT)
        for start, expected in BASE_EFFECTS.items():
            self.assertEqual(effects(body(text, start)), expected, start)
        self.assertEqual(text.count("Task.checkCancellation()"), 1, "seul l'aide L10 appelle le contrôle existant")
        self.assertEqual(text.count("checkCancellation(context)"), 4)

    def test_save_deposits_proof_between_atomic_write_and_journal_after(self):
        self.assertEqual(lines(body(code(PAGESHIFT), "    private static func save(")), [
            "private static func save(_ p: Pending, context: PageMutationContext? = nil) throws {",
            'try hit("journal.before")',
            "try JSONEncoder().encode(p).write(to: marker, options: .atomic)",
            "context?.noteJournalProof(journalProof())",
            'try hit("journal.after")',
        ])

    def test_roots_are_opened_and_closed_only_by_their_owners(self):
        app = {p: strip_swift_comments(p.read_text(encoding="utf-8")) for p in (ROOT / "App").rglob("*.swift")}
        made = {p.name: t.count("PageMutationJourney(") for p, t in app.items() if "PageMutationJourney(" in t}
        self.assertEqual(made, {"PageShift.swift": 2, "DriveViews.swift": 1})
        for path, expected in ((PAGESHIFT, 4), (DRIVE, 1)):
            text = code(path)
            self.assertEqual(text.count(".finish("), expected, path.name)
            self.assertEqual(text.count("journey.finish("), expected, path.name)
        text = code(PAGESHIFT)
        run = lines(body(text, "    private static func run("))
        self.assertEqual(run[-11:], [
            "let journey = PageMutationJourney(family, make: makeJourney)",
            "let context = PageMutationContext()",
            "do {",
            "let result = try await shift(model, document: document, operation, context: context)",
            "context.noteWarningCount(result.count)",
            "journey.finish(.returnedPages, context: context)",
            "return result",
            "} catch {",
            "journey.finish(.thrown(error), context: context)",
            "throw error",
            "}",
        ])
        for start in ("    private static func shift(", "    static func withDriveReplacement<T>(",
                      "    private static func prepareAndComplete(", "    private static func save(",
                      "    private static func complete(", "    private static func completeReplacement(",
                      "    private static func block("):
            region = body(text, start)
            for token in ("journey", "finish(", "PageMutationJourney"):
                self.assertNotIn(token, region, f"{start.strip()} : {token}")
        self.assertIn("context: PageMutationContext) throws -> [String] {", body(text, "    private static func prepareAndComplete("))
        self.assertEqual(text.count("static var makeJourney: PageMutationJourney.Make = PageMutationJourney.center"), 1)

    def test_reconcile_opens_root_after_presence_and_closes_each_arm_once(self):
        rec = lines(body(code(PAGESHIFT), "    static func reconcile("))
        i = rec.index("let journey = PageMutationJourney(.reprise, make: makeJourney)")
        self.assertEqual(rec[1:i][0], "guard fm.fileExists(atPath: marker.path) else {")
        self.assertIn("} catch { block(model, error) }", rec[1:i], "branche sans journal : `block` hérité, sans racine")
        self.assertEqual(rec[i:i + 5], [
            "let journey = PageMutationJourney(.reprise, make: makeJourney)",
            "let context = PageMutationContext()",
            "context.noteJournalProof(journalProof())",
            "context.markWrites(.reconcile)",
            "do {",
        ])
        self.assertEqual(rec[-8:], [
            "model.storageRecoveryError = nil",
            "journey.finish(.returnedReprise(form), context: context)",
            "} catch {",
            "context.adoptRemoval()",
            "collectJournal(context)",
            "block(model, error, context: context)",
            "journey.finish(.thrown(error), context: context)",
            "}",
        ])
        self.assertIn("context.noteDataGuardFalse(.journalAmbigu)", rec)
        self.assertIn("context.noteDataGuardFalse(.basesIndisponibles)", rec)
        j = rec.index("try complete(p, model: model, context: context)")
        self.assertEqual(rec[j + 1], "context.adoptRemoval()")

    def test_writes_marked_only_after_save_returns_never_from_ownership(self):
        text = code(PAGESHIFT)
        for start, save in (("    private static func prepareAndComplete(", "try save(p, context: context)"),
                            ("    static func withDriveReplacement<T>(", "try save(journal, context: context)")):
            region = lines(body(text, start))
            k = region.index(save)
            self.assertEqual(region[k + 1], "context.markWrites(.journal)" if "prepare" in start else "context?.markWrites(.journal)")
            self.assertEqual(region.count(region[k + 1]), 1)
        for line in lines(text):
            if "context" in line and "noteGuard" not in line:
                self.assertNotIn("owns", line, "D n'entre dans aucun fait L10")
        drive = lines(body(text, "    static func withDriveReplacement<T>("))
        k = drive.index("context?.markWrites(.importStarted)")
        self.assertEqual(drive[k - 1:k + 3], ["} else {", "context?.markWrites(.importStarted)", "}",
                                              "let result = try await operation()"])

    def test_drive_confirmation_compares_our_transaction_at_the_real_return(self):
        drive = lines(body(code(PAGESHIFT), "    static func withDriveReplacement<T>("))
        k = drive.index("let journal = try replacementPending(documentId: documentId, replacement: replacement, model: model)")
        self.assertEqual(drive[k + 1], "ownTransaction = journal.transaction")
        c = drive.index("try complete(p, model: model, context: context)")
        self.assertEqual(drive[c - 1], "if let p = pending, ownsReplacementJournal {")
        self.assertEqual(drive[c + 1], "if p.transaction == ownTransaction { context?.noteCompleteReturned() }")
        u = drive.index("if replacement != nil, context?.completeReturned == false { collectJournal(context) }")
        self.assertEqual(drive[u + 1], "await model.ocr.endPageMutation(documentId: documentId)")
        tail = drive[drive.index("} else if fm.fileExists(atPath: marker.path), ownsReplacementJournal {"):]
        self.assertEqual(tail[:6], [
            "} else if fm.fileExists(atPath: marker.path), ownsReplacementJournal {",
            "block(model, error, context: context)",
            "}",
            "collectJournal(context)",
            "await model.ocr.endPageMutation(documentId: documentId)",
            "throw error",
        ])

    def test_drive_composite_guard_evaluates_each_test_once_open_first(self):
        drive = lines(body(code(PAGESHIFT), "    static func withDriveReplacement<T>("))
        k = drive.index("let stillOpen = model.openDocumentId == documentId")
        self.assertEqual(drive[k - 1], "try checkCancellation(context)")
        self.assertEqual(drive[k + 1:k + 5], [
            "guard !stillOpen,",
            "!AITaskCenter.shared.jobs.contains(where: { $0.key.contains(documentId) }),",
            "DocumentAnalysisService.shared.progress?.documentId != documentId else {",
            "context?.noteGuard(stillOpen ? .documentOuvert : .lectureIA)",
        ])
        self.assertEqual(sum("model.openDocumentId" in l for l in drive), 2, "entrée puis garde composée, rien de plus")

    def test_inherited_lines_only_outside_a_root(self):
        text = code(PAGESHIFT)
        block = lines(body(text, "    private static func block("))
        self.assertEqual(block[-1], 'if context == nil { Diagnostics.error("modification des pages à reprendre : \\(Diagnostics.describe(error))", "pages") }')
        self.assertIn("model.openDocumentId = nil", block)
        rep = lines(body(text, "    private static func completeReplacement("))
        k = next(i for i, l in enumerate(rep) if "Remplacement suspendu : nouvelle version" in l)
        self.assertEqual(rep[k - 3:k], ["if let context {", "context.noteDataSite(.pdfAbsent, error: nil)", "} else {"])
        self.assertEqual(sum("Remplacement suspendu : nouvelle version" in l for l in lines(text)), 1)
        prep = lines(body(text, "    private static func prepareAndComplete("))
        for step in ('Diagnostics.failure("brouillons_lecture"', 'Diagnostics.failure("brouillons_illisibles"'):
            k = next(i for i, l in enumerate(prep) if l.startswith(step))
            self.assertEqual(prep[k - 1], "if kind == .insertion {", step)
            self.assertEqual(prep[k + 1:k + 4], ["} else {", "context.noteDataSite(.brouillonsIllisibles, error: error)", "}"])

    def test_detached_work_and_perform_never_see_l10(self):
        for path in (PAGESHIFT, DRIVE):
            text = code(path)
            for m in re.finditer(r"Task\.detached", text):
                depth, i = 0, text.index("{", m.end())
                start = i
                while True:
                    depth += {"{": 1, "}": -1}.get(text[i], 0)
                    i += 1
                    if depth == 0:
                        break
                closure = text[start:i]
                for token in ("context", "journey", "PageMutation"):
                    self.assertNotIn(token, closure, f"{path.name} : détaché avec {token}")
        drive = code(DRIVE)
        perform = drive[drive.index("let perform = {"):drive.index("let result: (document: LibraryDocument, isNew: Bool)")]
        self.assertNotIn("context", perform)

    def test_import_from_drive_owns_the_only_drive_root(self):
        drive = code(DRIVE)
        outer = lines(body(drive, "    func importFromDrive(url: URL, file: GoogleDrive.File, language: OCRTargetLanguage? = nil)"))
        self.assertEqual(outer, [
            "func importFromDrive(url: URL, file: GoogleDrive.File, language: OCRTargetLanguage? = nil) async throws {",
            "defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }",
            "let journey = PageMutationJourney(.drive)",
            "let context = PageMutationContext()",
            "let outcome: PageMutationOutcome",
            "do {",
            "outcome = .returnedDrive(try await importFromDrive(url: url, file: file, language: language, context: context))",
            "} catch {",
            "outcome = .thrown(error)",
            "}",
            "journey.finish(outcome, context: context)",
            "if case .thrown(let error) = outcome { throw error }",
        ])
        inner = lines(body(drive, "    private func importFromDrive(url: URL"))
        self.assertNotIn("journey", "\n".join(inner))
        p = inner.index("} catch {")
        self.assertEqual(inner[p - 1:p + 3], ["}.value", "} catch {", "context.markCancellationSite()", "throw error"])
        self.assertIn("replacement: plan, context: context, operation: perform)", inner)
        n = inner.index("result = try await perform()")
        self.assertEqual(inner[n - 1], "context.markWrites(.importStarted)")
        self.assertNotIn("noteCompleteReturned", drive, "seule withDriveReplacement confirme la finalisation")
        self.assertEqual(inner[-4:], [
            "thumbnails.removeAll(for: existing?.id ?? document.id)",
            "DocumentScan.start(document, url: storage.url(for: document.id), ocr: ocr)",
            "return DriveImportForm.classify(hadExisting: existing != nil, isNew: result.isNew, planned: plan != nil,",
            "completeReturned: context.completeReturned)",
        ])
        self.assertEqual(drive.count("importFromDrive(url:"), 5, "deux déclarations, l'appel interne et les deux appelants existants")
        self.assertEqual(drive.count("language: language, context: context)"), 1, "corps appelé seulement par la racine")


    def test_touched_regions_are_frozen_as_delivered(self):
        for path, regions in REGIONS.items():
            text = code(path)
            for start, expected in regions.items():
                self.assertEqual(digest("\n".join(lines(body(text, start)))), expected, f"{path.name} {start.strip()}")

    def test_touched_regions_differ_from_base_only_by_the_reviewed_delta(self):
        blob, drive_blob = git_blob("App/Library/PageShift.swift"), git_blob("App/Drive/DriveViews.swift")
        if blob is None or drive_blob is None:
            self.skipTest("Git ou la base indisponible : écart à la base non revérifié (empreintes des régions vérifiées)")
        base, text = strip_swift_comments(blob.decode("utf-8")), code(PAGESHIFT)
        for start, expected in BASE_DELTAS.items():
            d = delta(lines(body(base, BASE_FUNCTION.get(start, start))), lines(body(text, start)))
            self.assertEqual(digest("\n".join(d)), expected, start)
        drive_base = strip_swift_comments(drive_blob.decode("utf-8"))
        self.assertEqual(delta(lines(body(drive_base, "    func importFromDrive(url: URL")),
                               lines(body(code(DRIVE), "    private func importFromDrive(url: URL"))), DRIVE_DELTA)

    def test_journal_facts_have_a_single_owner(self):
        text = code(PAGESHIFT)
        # Constat R2 n° 2 : une seule confirmation, au retour réel de `complete`, sur notre transaction.
        self.assertEqual(text.count("noteCompleteReturned"), 1)
        self.assertEqual(text.count("if p.transaction == ownTransaction { context?.noteCompleteReturned() }"), 1)
        # Constat R2 n° 1 : `complete` note un résultat de retrait, jamais un constat J ; seule la reprise l'adopte.
        for start in ("    private static func complete(", "    private static func completeReplacement("):
            self.assertNotIn("noteJournalObservation", body(text, start), start)
        self.assertEqual(text.count("adoptRemoval()"), 2)
        self.assertEqual(body(text, "    static func reconcile(").count("adoptRemoval()"), 2)
        self.assertNotIn("adoptRemoval", body(text, "    static func withDriveReplacement<T>("))
        self.assertNotIn("noteRemoval", code(DRIVE))

    def test_archive_validation_precedes_save_without_a_data_site(self):
        """L1 (contrat r8 P4) : `validateArchive(work, …)` est appelé avant `save`, sans site de données ni checkpoint
        entre les deux ; son erreur reste une erreur de préparation (`testPreparationSiteIsNotCopyInvalid`)."""
        prepare = body(code(PAGESHIFT), "    private static func prepareAndComplete(")
        segment = prepare.split("try validateArchive(work, editId: p.transaction!, documentId: document.id)\n", 1)
        self.assertEqual(len(segment), 2)
        entre = segment[1].split("try save(p, context: context)", 1)[0]
        self.assertEqual(entre.strip(), "p.sealedArchive = true")
        self.assertNotIn("copieInvalide", segment[0].rsplit("let manifest", 1)[-1])

    def test_capture_observer_is_set_only_by_tests_and_called_only_in_finish(self):
        """Contrat r8 § 6 bis, P2.1 : l'observateur d'essai est `nil` en production, affecté seulement sous `Tests/`,
        appelé une seule fois, **dans** `finish`, avant toute décision ; aucune relecture, attente ni checkpoint."""
        journey = code(ROOT / "Packages/KyokashoKit/Sources/ReaderCore/PageMutationJourney.swift")
        self.assertEqual(journey.count("testObserver"), 2, "déclaration + un appel")
        self.assertIn("public static var testObserver: (@MainActor (PageMutationCapture) -> Void)?\n", journey)
        finish = body(journey, "    public func finish(").split("{\n", 1)[1]
        self.assertTrue(finish.lstrip().startswith("Self.testObserver?(PageMutationCapture("), finish[:120])
        for interdit in ("await", "hit(", "fault", "attributesOfItem", "Data(contentsOf"):
            self.assertNotIn(interdit, finish)
        sources = [p for p in (ROOT / "App").rglob("*.swift")] + [
            p for p in (ROOT / "Packages").rglob("*.swift") if "/Tests/" not in str(p) and "/.build/" not in str(p)]
        for f in sources:
            if f.name != "PageMutationJourney.swift":
                self.assertNotIn("testObserver", code(f), str(f.relative_to(ROOT)))


# r8.1 point 9 (P2.2) : seules routes d'émission admises dans les deux fichiers de production L10.
FABRIQUE = {"PageShift.swift": 2, "DriveViews.swift": 1}  # `PageMutationJourney(` : run, reconcile ; importFromDrive
INTERDITS = ("DiagnosticJourney", "DiagnosticCenter", "DiagnosticEvent", ".emit(", "makeJourney(")
FAILURE = re.compile(r"Diagnostics\.failure\(\s*(\S)")
FAILURE_ETAPE = re.compile(r'Diagnostics\.failure\(\s*"([^"]+)"')


def ecarts_hors_fabrique(nom, texte):
    """Câblage d'émission hors fabrique dans `PageShift.swift` / `DriveViews.swift` (texte sans commentaires) : toute
    construction de parcours ou émission par le centre, toute fabrique en trop, toute étape E3 passée par variable ou
    portant un préfixe L10 (`pages_`, `drive_import`)."""
    out = [f"{nom} : {x}" for x in INTERDITS if x in texte]
    if texte.count("PageMutationJourney(") != FABRIQUE[nom]:
        out.append(f"{nom} : {texte.count('PageMutationJourney(')} fabriques, attendu {FABRIQUE[nom]}")
    out += [f"{nom} : étape par variable" for m in FAILURE.finditer(texte) if m.group(1) != '"']
    out += [f"{nom} : étape L10 en E3 {e}" for e in FAILURE_ETAPE.findall(texte) if e.startswith(("pages_", "drive_import"))]
    autres = set(re.findall(r"\bDiagnostics\.(\w+)", texte)) - {"failure", "error", "log", "describe"}
    out += [f"{nom} : Diagnostics.{x}" for x in sorted(autres)]
    return out


COLLECT_JOURNAL = """    private static func collectJournal(_ context: PageMutationContext?) {
        guard let context, !context.journalObserved else { return }
        do {
            let attributes = try fm.attributesOfItem(atPath: marker.path)
            let number = (attributes[.systemFileNumber] as? NSNumber).map { PageJournalProof($0.uint64Value) }
            context.noteJournalObservation(number.map { .lu(numero: $0) } ?? .illisible)
        } catch {
            context.noteJournalObservation(isMissingFile(error) ? .dejaAbsent : .illisible)
        }"""


def ecarts_collect_journal(texte):
    """r8.1 point 10 : corps exact de `collectJournal` (lecture unique, garde `!context.journalObserved`, `.illisible`
    pour l'attribut absent ou illisible et pour toute erreur autre que fichier absent)."""
    try:
        corps = body(texte, "    private static func collectJournal(")
    except ValueError:
        return ["collectJournal absent"]
    out = [] if corps == COLLECT_JOURNAL else ["corps de collectJournal changé"]
    if texte.count("attributesOfItem(atPath: marker.path)") != 2:  # journalProof (W) + collectJournal (J)
        out.append("lecture d'attribut du marqueur en plus")
    return out


class GardesR81(unittest.TestCase):
    """r8.1 points 9 et 10 : gardes statiques avec preuve d'échec sur altérations ajoutées."""

    def test_aucune_emission_l10_hors_fabrique(self):
        for f in (PAGESHIFT, DRIVE):
            self.assertEqual(ecarts_hors_fabrique(f.name, code(f)), [])

    def test_la_garde_hors_fabrique_echoue_sur_chaque_voie(self):
        p = code(PAGESHIFT)
        for ajout in ('let j = DiagnosticJourney(.pages, "pages_ajout")\n',
                      "DiagnosticCenter.shared.emit(event)\n",
                      "let j2 = PageMutationJourney(.ajout)\n",
                      'let etape: StaticString = "x"; Diagnostics.failure(etape, error: e, documentId: nil)\n',
                      'Diagnostics.failure("pages_retrait_preparation", error: e, documentId: nil)\n',
                      "Diagnostics.journey(.pages)\n"):
            self.assertTrue(ecarts_hors_fabrique("PageShift.swift", p + ajout), ajout)

    def test_collect_journal_fige(self):
        self.assertEqual(ecarts_collect_journal(code(PAGESHIFT)), [])

    def test_la_garde_de_collect_journal_echoue_sur_chaque_alteration(self):
        p = code(PAGESHIFT)
        alterations = {
            "seconde lecture": ("        do {\n            let attributes",
                                "        _ = try? fm.attributesOfItem(atPath: marker.path)\n        do {\n            let attributes"),
            "garde inversée": ("!context.journalObserved", "context.journalObserved"),
            "illisible converti": ("?? .illisible)", "?? .dejaAbsent)"),
            "erreur convertie": ("? .dejaAbsent : .illisible", "? .dejaAbsent : .dejaAbsent"),
        }
        for nom, (avant, apres) in alterations.items():
            self.assertEqual(p.count(avant), 1, nom)
            self.assertTrue(ecarts_collect_journal(p.replace(avant, apres)), nom)


if __name__ == "__main__":
    unittest.main()
