# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DIAG-001 E5 : raccords que les tests du paquet ne peuvent pas exercer dans SwiftUI et UIKit."""

import hashlib
import json
from pathlib import Path
import re
import subprocess
import unittest

from test_diagnostic_appmodel_frozen import strip_swift_comments
from test_localization import LANGUAGES

ROOT = Path(__file__).resolve().parents[1]
BASE = "febe9d266ec3bf43c6ae51907bb35ad44755b359"
# Dernier commit d'E5 (lot C, poussé le 10/12/2026).
E5_END = "1a1006d1d61c1eda4c83bed744fdd62142e39fb4"
APP = "App/Settings"
KIT = "Packages/KyokashoKit/Sources/DiagnosticKit"
PACKAGE = "Packages/KyokashoKit"
TEST = "tests/test_diagnostic_e5_wiring.py"
SCOPE = {
    "App/Resources/Localizable.xcstrings",
    f"{APP}/DiagnosticLogView.swift", f"{APP}/DiagnosticSizeBanner.swift", f"{APP}/Diagnostics.swift", f"{APP}/EnergyMeter.swift",
    f"{KIT}/DiagnosticJournalAnalysis.swift", f"{KIT}/DiagnosticJournalCapture.swift",
    f"{KIT}/DiagnosticReadState.swift", f"{KIT}/DiagnosticStore.swift",
    "Packages/KyokashoKit/Tests/DiagnosticKitTests/DiagnosticE5JournalTests.swift",
    "docs/PLAN-DIRECTEUR.md", "tests/test_diagnostics_privacy.py", "tests/test_diagnostic_e4_l11_wiring.py", TEST,
}
B_BASE = "00dd676"
B_SCOPE = {
    "App/Resources/Localizable.xcstrings", f"{APP}/DiagnosticExportButton.swift", f"{APP}/DiagnosticSizeBanner.swift",
    f"{APP}/Diagnostics.swift", f"{APP}/EnergyMeter.swift", f"{KIT}/DiagnosticJournalAnalysis.swift",
    f"{KIT}/DiagnosticJournalCapture.swift", f"{KIT}/DiagnosticStore.swift",
    f"{KIT}/DiagnosticExport.swift", f"{KIT}/DiagnosticExportFiles.swift", f"{KIT}/DiagnosticExportJournal.swift",
    f"{PACKAGE}/Sources/ReaderCore/DiagnosticExportBattery.swift", f"{PACKAGE}/Sources/ReaderCore/DiagnosticLibraryCounts.swift",
    f"{PACKAGE}/Sources/ReaderCore/EnergyLog.swift", f"{PACKAGE}/Sources/OCRKit/DiagnosticModelCounts.swift",
    f"{PACKAGE}/Sources/ReviewKit/DiagnosticReviewCounts.swift",
    "docs/PLAN-DIRECTEUR.md", "docs/DEBOGAGE.md", "tests/test_diagnostics_privacy.py", "tests/test_energy_log_rotation_wired.py", TEST,
} | {f"{PACKAGE}/Tests/{target}/{name}.swift" for target, names in {
    "DiagnosticKitTests": ("DiagnosticJourneyTests", "DiagnosticStoreTests"),
    "DictionaryKitTests": ("DictionaryInstallJourneyTests",), "OCRKitTests": ("OCRPageJourneyTests",),
    "ReaderCoreTests": ("BackupJourneyTests", "DiagnosticE5ExportTests", "DiagnosticE5StateTests", "ExportPreflightTests",
                        "ImportBatchTests", "PageMutationJourneyTests", "ReaderOpeningJourneyTests"),
    "ReviewKitTests": ("ReviewJourneyTests",),
}.items() for name in names}
C_BASE = "65b4bf5"
C_SCOPE = {
    "App/Resources/Localizable.xcstrings", f"{APP}/DiagnosticExportButton.swift", f"{APP}/DiagnosticSizeBanner.swift",
    f"{APP}/Diagnostics.swift", f"{APP}/EnergyMeter.swift", f"{KIT}/DiagnosticJournalCapture.swift",
    f"{KIT}/DiagnosticStore.swift", f"{KIT}/DiagnosticExport.swift", f"{KIT}/DiagnosticExportFiles.swift",
    f"{PACKAGE}/Tests/DiagnosticKitTests/DiagnosticE5JournalTests.swift", f"{PACKAGE}/Tests/DiagnosticKitTests/DiagnosticStoreTests.swift",
    f"{PACKAGE}/Tests/ReaderCoreTests/DiagnosticE5ExportTests.swift", "docs/PLAN-DIRECTEUR.md", "docs/DEBOGAGE.md",
    "tests/test_diagnostics_privacy.py", "tests/test_energy_log_rotation_wired.py", TEST,
}
# Les gardes E4 continuent de vérifier leurs empreintes ; comparer aussi les fichiers entiers à la base E5 A.
FROZEN = {
    "App/AppModel.swift", "App/KyokashoApp.swift", "App/Library/AddPagesView.swift", "App/Library/RemovePagesView.swift",
    "App/Library/PageShift.swift", "App/Drive/DriveViews.swift", "App/Review/ReviewModel.swift",
    "App/Library/DocumentExport.swift", "App/Reader/ReaderController.swift", "App/Library/LibraryBackupService.swift",
    "App/Dictionary/DictionaryModel.swift", "App/Dictionary/DictionaryCatalogService.swift",
    "App/Settings/DiagnosticSessionController.swift", f"{KIT}/DiagnosticCenter.swift", f"{KIT}/DiagnosticEvent.swift",
    f"{KIT}/DiagnosticDomain.swift", f"{KIT}/DiagnosticFileMigration.swift", f"{KIT}/DiagnosticSession.swift",
    "Packages/KyokashoKit/Sources/ReaderCore/LibraryBackupHousekeeping.swift",
    "Packages/KyokashoKit/Sources/ReaderCore/LibraryRestore.swift",
    "Packages/GLMOCRKit/Sources/GLMOCRKit/GLMOCREngine.swift", "Packages/GLMOCRKit/Sources/GLMOCRKit/ModelSlot.swift",
    "Packages/GLMOCRKit/Sources/GLMOCRKit/QwenChat.swift", "Packages/GLMOCRKit/Sources/GLMOCRKit/OvisOCR2.swift",
    "Packages/GLMOCRKit/Sources/GLMOCRKit/TermExtractor.swift",
    "tests/test_diagnostic_backup_wiring.py", "tests/test_diagnostic_e4_a4_guards.py", "tests/test_diagnostic_e4_l10_wiring.py",
} | {str(path.relative_to(ROOT)) for path in (ROOT / "tests").glob("test_diagnostic_*_frozen.py")}


def git(*args):
    return subprocess.check_output(["git", "-C", str(ROOT), *args])


def code(path):
    return strip_swift_comments((ROOT / path).read_text(encoding="utf-8"))


def block(text, signature):
    """Extrait une déclaration indentée d'un niveau, dans les sources au format du dépôt."""
    start = text.index(signature)
    end = re.search(r"\n    }(?:\n|$)", text[start:])
    if end is None:
        raise AssertionError(signature)
    return text[start:start + end.end()]


class DiagnosticE5WiringTests(unittest.TestCase):
    def test_paths_of_this_lot_and_old_frozen_bytes(self):
        # E5 A est livré en un commit. Les lots suivants ne sont pas inclus dans sa liste blanche.
        intro = git("log", "--format=%H", "--diff-filter=A", "-1", "--", TEST).decode().strip()
        head = git("rev-parse", "HEAD").decode().strip()
        if not intro or intro == head:
            diff = git("diff", "--name-only", "--no-renames", "-z", BASE, "--")
            diff += git("ls-files", "--others", "--exclude-standard", "-z")
        else:
            diff = git("diff", "--name-only", "--no-renames", "-z", intro + "^", intro, "--")
        paths = set(diff.decode().split("\0")) - {""}
        self.assertFalse(paths - SCOPE, sorted(paths - SCOPE))
        self.assertIn(f"{APP}/DiagnosticLogView.swift", paths)
        # Amendement D-6 (accord de NOxygen59 du 10/12/2026) : un fichier figé peut changer après E5 sous ses propres
        # gardes ; E5 lui-même (base → dernier commit du lot C) ne les a pas touchés.
        self.assertFalse(git("diff", "--name-only", BASE, E5_END, "--", *sorted(FROZEN)))
        # Le comparateur du périmètre historique L11 change, pas ses empreintes ni ses contrôles des appelants.
        l11 = "tests/test_diagnostic_e4_l11_wiring.py"
        old = git("show", f"{BASE}:{l11}").decode()
        new = (ROOT / l11).read_text(encoding="utf-8")
        # Essai MLX (accord de NOxygen59 du 01/01/2027) : chat et traduction chargés par `TextModel`. Amendement fermé : ces lignes, une seule
        # fois, à la place des trois de la base.
        text_model = '''    # Chat et traduction : chargés par `TextModel`, sans la partie image (essai MLX du 01/01/2027).
    "let configuration = ModelConfiguration(directory: directory, extraEOSTokens: extraEOSTokens)",
    "if TextModel.reads(directory) { return try await TextModel.load(configuration) }",
    "return try await VLMModelFactory.shared.loadContainer(from: LocalOnly(), using: TransformersTokenizerLoader(), configuration: configuration)",
'''
        self.assertEqual(new.count(text_model), 1)
        new = new.replace(text_model, '''    "try await VLMModelFactory.shared.loadContainer(",
    "from: LocalOnly(), using: TransformersTokenizerLoader(),",
    "configuration: ModelConfiguration(directory: directory, extraEOSTokens: extraEOSTokens))",
''')
        # PLAN-VOIX-001 (19/12/2026, revue Codex) : le chargement MLX passe sous la réservation commune avec la voix de
        # l'app ; seules ces trois lignes s'ajoutent à la façade attendue. Amendement fermé (revue Codex) : chaque bloc
        # doit être présent une seule fois, dans `FACADE_HEAD`, avant d'être retiré.
        voice_blocks = [('''    # PLAN-VOIX-001 (19/12/2026, revue Codex) : tout chargement MLX sous la réservation commune avec la voix de l'app.
    "try await HeavyModelGate.shared.whileLoadingModel {",
''', ""), ('''    "#endif",
    "}",
    "},",
    "prepare: {",''', '''    "#endif",
    "},",
    "prepare: {",''')]
        facade = re.search(r"^FACADE_HEAD = \[\n.*?^\]\n", new, flags=re.S | re.M).group(0)
        for block, replacement in voice_blocks:
            self.assertEqual(new.count(block), 1, block)
            self.assertEqual(facade.count(block), 1, block)
            facade_new = facade.replace(block, replacement, 1)
            new = new.replace(facade, facade_new, 1)
            facade = facade_new
        # Amendement du 13/12/2026 (session au simulateur) : MLX y arrêtait l'app. Seules des lignes de garde s'ajoutent
        # à la façade attendue ; sans elles, le texte est celui de la base.
        new = new.replace('''    # Simulateur : pas de Metal, MLX y arrête l'app (13/12/2026) ; l'iPad garde les mêmes appels.
    "#if targetEnvironment(simulator)",
    'throw OCRError.engineFailed("L\\'IA locale ne fonctionne pas au simulateur.")',
    "#else",
''', "").replace('''extraEOSTokens))",
    "#endif",
''', '''extraEOSTokens))",
''')
        for effect in ("MLX.GPU.set(cacheLimit: 256 * 1024 * 1024)", "MLX.GPU.clearCache()"):
            new = new.replace(f'''{{",
    "#if !targetEnvironment(simulator)",
    "{effect}",
    "#endif",
    "}},",''', f'''{{ {effect} }},",''')
        # Revue des dangers (17/12/2026, A2) : même liste fermée pour « une lecture coupée ne remplace rien », retirée d'abord.
        new = re.sub(r"# Revue des dangers du 17/12/2026 \(A2\).*?\n\]\n\n", "", new, count=1, flags=re.S)
        new = new.replace('''    text = undone(raw(path), REPLACING if path.endswith("OvisOCR2.swift") else [])
    text = undone(text, KITS[''', "    text = undone(raw(path), KITS[")
        # Amendement du 13/12/2026 (P-29 E2, B1) : l'ajout permis dans `QwenChat.swift` est une liste fermée, contrôlée par
        # L11 ; on la retire ici, le reste du comparateur est celui de la base.
        new = re.sub(r"# Amendement du 13/12/2026 \(revue Codex P-29 E2.*?\n\]\n\n", "", new, count=1, flags=re.S)
        # P-27 (AV-BOUCLES-02, 13/12/2026) : même liste fermée pour `OvisOCR2.swift`.
        new = re.sub(r"# P-27 \(AV-BOUCLES-02.*?\n\]\n\n", "", new, count=1, flags=re.S)
        # Recette 1.7.0 (14/12/2026, R-2 à R-4) : même liste fermée pour la réflexion dans `QwenChat.swift`.
        # Le bloc retiré est figé par son empreinte : l'élargir demande une nouvelle revue (Codex, passage 2).
        thinking = re.search(r"# Recette 1\.7\.0 \(14/12/2026.*?\n\]\n\n", new, flags=re.S).group(0)
        self.assertEqual(hashlib.sha256(thinking.encode("utf-8")).hexdigest(),
                         "a6dbce06e814c09faadd53a1f00b0373b84fb141199f1bcb201894a4279ec96c")
        new = new.replace(thinking, "", 1)
        # PLAN-FIN-KITS-001 (17/12/2026) : retrait de Qwen3-VL, même liste fermée et même empreinte.
        kits = [re.search(pattern, new, flags=re.S).group(0) for pattern in
                (r"# PLAN-FIN-KITS-001 \(17/12/2026.*?\n\}\n\n", r"def before_kits\(path\):\n.*?    return text\n\n\n")]
        self.assertEqual(hashlib.sha256("".join(kits).encode("utf-8")).hexdigest(),
                         "31b8f7a4b7584e479abe142025835e2025c72667a16d849b9947e26b1c54b551")
        for block in kits:
            new = new.replace(block, "", 1)
        new = new.replace("def git_text(path, revision=BASE):", "def git_text(path):").replace('f"{revision}:{path}"', 'f"{BASE}:{path}"')
        new = re.sub(r"def undone\(text, changes\):\n.*?    return undone\(text, CHAT_STOP\)\n\n\n", "", new, count=1, flags=re.S)
        new = new.replace('            changes = {"QwenChat.swift": CHAT_THINKING + CHAT_STOP, "OvisOCR2.swift": ANTI_LOOP}.get(path.rsplit("/", 1)[1], [])\n', "")
        new = new.replace("undone(before_kits(path), changes)", "raw(path)")
        # UX-C (22/12/2026) : les deux passages de la façade pour la traduction d'un mot, retirés mot pour mot.
        word = '''    # UX-C (22/12/2026) : traduction d'un mot, refusée plutôt que de remplacer un modèle en service.
    "func acquireIfFree(directory: URL) async throws -> ModelContainer { try await slot.acquireIfFree(directory: directory) }",
    "func requireFree(for directory: URL) async throws { try await slot.requireFree(for: directory) }",
'''
        self.assertEqual(new.count(word), 1)
        new = new.replace(word, "")
        caller_check = "    def test_callers_unchanged(self):"
        self.assertEqual(re.sub(r"^DELIVERED = .*\n", "", new.split(caller_check)[0], flags=re.M), old.split(caller_check)[0])
        self.assertEqual(new.split(caller_check)[1].split("        # La promesse", 1)[0],
                         old.split(caller_check)[1].split("        out = subprocess.run", 1)[0])

    def test_b_paths_and_gels(self):
        # Avant le commit, contrôler la copie et l'index ; après, contrôler le diff livré, pas les lots suivants.
        intro = git("log", "--format=%H", "-1", "-Sdef test_b_paths_and_gels(", "--", TEST).decode().strip()
        revisions = (intro + "^", intro) if intro else (B_BASE,)
        diff = git("diff", "--name-only", "--no-renames", "-z", *revisions, "--")
        if not intro:
            diff += git("ls-files", "--others", "--exclude-standard", "-z")
        paths = set(diff.decode().split("\0")) - {""}
        self.assertFalse(paths - B_SCOPE, sorted(paths - B_SCOPE))
        self.assertIn(f"{APP}/DiagnosticExportButton.swift", paths)

    def test_c_paths_and_gels(self):
        # Première apparition du témoin du correctif : une modification ultérieure ne déplace pas la borne.
        corrections = git("log", "--format=%H", "--reverse", "-Sdef test_c_correctif_publishes_erase_result_by_family(",
                          "--", TEST).decode().splitlines()
        revisions = (C_BASE, corrections[0]) if corrections else (C_BASE,)
        diff = git("diff", "--name-only", "--no-renames", "-z", *revisions, "--")
        if not corrections:
            diff += git("ls-files", "--others", "--exclude-standard", "-z")
        paths = set(diff.decode().split("\0")) - {""}
        self.assertFalse(paths - C_SCOPE, sorted(paths - C_SCOPE))
        self.assertIn(f"{KIT}/DiagnosticStore.swift", paths)
        self.assertIn(f"{APP}/DiagnosticExportButton.swift", paths)

    def test_redraw_only_reads_memory_and_tasks_use_the_real_reader(self):
        log = code(f"{APP}/DiagnosticLogView.swift")
        core = code(f"{APP}/Diagnostics.swift")
        energy = code(f"{APP}/EnergyMeter.swift")
        banner = code(f"{APP}/DiagnosticSizeBanner.swift")
        rendered = [block(text, "var body: some View {") for text in (log, core, energy, banner)]
        rendered += [block(log, selector) for selector in ("private func errors(", "private var filters:", "private func lines(")]
        rendered += [block(core, "var sessionReport: some View {")]
        forbidden = re.compile(r"FileManager|FileHandle|Data\(contentsOf:|\.sync\s*\{|\bEnergyFile\.\w+\(|"
                               r"\b(?:readJournal|captureJournal|tail|diagnosticSizes|filesForSharing|shareableEnergy)\(")
        for rendering in rendered:
            self.assertIsNone(forbidden.search(rendering))
        self.assertIn("List {", rendered[0])
        self.assertIn("ForEach(page.rows)", rendered[-2])
        self.assertIn("lines(journal.page(filter: filter, index: pageIndex))", rendered[0])
        self.assertIn(".task(id: refreshID) { await load() }", rendered[0])
        self.assertIn(".task(id: refreshID) { await loadOverview() }", rendered[1])
        self.assertIn(".task(id: refreshID) { await loadReport() }", rendered[2])
        self.assertIn(".task(id: refreshID) { await loadWarning() }", rendered[3])
        load = block(log, "private func load() async {")
        self.assertIn("await Diagnostics.store.readJournal()", load)
        self.assertIn("read.publish(journal, for: ticket, sourceIsCurrent: journal.revision == Diagnostics.store.journalRevision)", load)
        self.assertIn(".publisher(for: .diagnosticJournalErased)) { _ in refresh() }", rendered[0])
        self.assertIn("DiagnosticSessionController.shared.launchReport", rendered[0])
        self.assertNotIn("session.json", log)
        self.assertNotIn("DiagnosticSessionFile", log + core)
        self.assertIn("await Diagnostics.store.readJournal()?.latestSession", block(core, "private func loadOverview()"))
        self.assertIn("await EnergyFile.samples()", block(energy, "private func loadReport()"))
        self.assertIn("await Diagnostics.diagnosticSizes()", block(banner, "private func loadWarning()"))

    def test_same_disk_queue_for_both_writers_and_capture(self):
        core = code(f"{APP}/Diagnostics.swift")
        energy = code(f"{APP}/EnergyMeter.swift")
        read = code(f"{KIT}/DiagnosticReadState.swift")
        capture = code(f"{KIT}/DiagnosticJournalCapture.swift")
        self.assertIn("private static var queue: DispatchQueue { store.diskQueue }", core)
        self.assertIn("private static var queue: DispatchQueue { Diagnostics.store.diskQueue }", energy)
        self.assertNotIn("DispatchQueue(label:", core + energy)
        enqueue = block(core, "private static func enqueue(")
        self.assertIn("append(text)", enqueue)
        self.assertRegex(enqueue, r"(?s)let accepted: Bool = pendingLock.withLock \{[^}]+\}[^}]*queue.async\(execute: work\)")
        self.assertIn("if accepted && sync {", enqueue)
        self.assertIn("work.wait()", enqueue)
        self.assertIn("queue.sync", block(core, "private static func migrateOldFiles()"))
        files = code(f"{KIT}/DiagnosticExportFiles.swift")
        self.assertIn("await store.readOnDisk { store.erase(family) }", block(files, "public func eraseUnshared("))
        self.assertIn("queue.sync", block(core, "static func tail()"))
        self.assertIn("await store.readOnDisk { store.sizes() }", core)
        self.assertIn("queue.async", block(energy, "static func append(_ line:"))
        self.assertIn("Diagnostics.store.appendEnergy", block(energy, "static func append(_ line:"))
        self.assertIn("await Diagnostics.store.readOnDisk { Diagnostics.store.captureEnergyForSummary(byteLimit: limit) }",
                      block(energy, "static func samples()"))
        self.assertNotIn("static func erase()", energy)
        self.assertIn("diskQueue.async { continuation.resume(returning: read()) }", read)
        load = block(read, "public func readJournal()")
        self.assertLess(load.index("await readOnDisk { self.captureJournal() }"), load.index("Task.detached("))
        self.assertNotRegex(capture, r"Diagnostics\.write|\.emit\(|\.isolated\(")
        self.assertIn("dispatchPrecondition(condition: .onQueue(diskQueue))", capture)
        self.assertIn("guard isReady else { return unavailable(.blocked) }", capture)
        self.assertIn("readSection(DiagnosticJournalPolicy.previousName, in: directory", capture)
        self.assertIn("readSection(DiagnosticJournalPolicy.currentName, in: directory", capture)

    def test_b_prepare_and_release_follow_the_system_share_sheet(self):
        core = code(f"{APP}/Diagnostics.swift")
        self.assertIn("await DiagnosticExportFiles.shared.purgeOrphans()", block(core, "static func start()"))
        button = code(f"{APP}/DiagnosticExportButton.swift")
        start = block(button, "func start(from anchor:")
        self.assertIn("guard !busy, !eraseUnavailable, !activityIsVisible, Diagnostics.filesReady else { return }", start)
        self.assertLess(start.index("await store.readOnDisk({ store.captureExport("), start.index("Task.detached("))
        self.assertLess(start.index("Task.detached("), start.index("sources.read()"))
        self.assertRegex(start, r"guard !Task.isCancelled, !eraseUnavailable, lease.isCurrent,\s*let anchor, present\(lease, from: anchor, onRefusal: reportFailure\) else \{\s*await DiagnosticExportFiles.shared.finish\(lease\)")
        self.assertIn("Self.presentationContext(from: anchor) != nil", start)
        present = block(button, "private func present(")
        self.assertIn("guard let (view, presenter) = Self.presentationContext(from: anchor) else { return false }", present)
        self.assertIn("presenter.transitionCoordinator == nil", block(button, "private static func presentationContext("))
        self.assertRegex(present, r"activity = controller\s*delivery = Delivery\(lease: lease, onRefusal: onRefusal\)\s*eraseUnavailable = true\s*presenter\.present\(controller, animated: true\) \{")
        self.assertNotRegex(present, r"presentingViewController|DiagnosticExportFiles\.shared\.finish\(")
        # Revue R2 passage 2 (G1) : la branche qui confie l'URL à UIKit rend `true`, sinon l'appelant retire le fichier.
        self.assertEqual(re.findall(r"\breturn (true|false)\b", present), ["false", "true"])
        self.assertRegex(present, r"(?s)presenter\.present\(controller, animated: true\) \{(?:(?!\n        \}).)*\n        \}\n        return true\n    \}\n?$")
        self.assertRegex(present, r"guard let self, let controller, self.delivery\?\.lease\.id == id else \{ return \}\s*self.delivery\?\.onRefusal = nil")
        # Revue R2 passage 3 (G1) : le rappel UIKit retient le témoin ; aucun retrait avant un signal de fin.
        self.assertIn("controller.completionWithItemsHandler = { [weak self, lifetime] _, _, _, _ in", present)
        self.assertNotRegex(present, r"\bdefer\b|weak lifetime")
        self.assertEqual(present.count("finishDelivery("), 1)
        self.assertEqual(present.count("presentationReleased("), 1)
        self.assertIn("self?.finishDelivery(id: id)", present)
        self.assertIn("objc_setAssociatedObject(controller, &Self.lifetimeKey, lifetime", present)
        self.assertIn("withExtendedLifetime(lifetime)", present)
        self.assertIn("self?.presentationReleased(id: id)", present)
        # D-4 (dette du passage 4 Codex E5C, amendement NOxygen59 du 10/12/2026) : chaque appel est ancré à son rappel.
        # Le retrait suit la fin d'activité ou la libération du témoin, jamais l'ouverture de la feuille.
        self.assertRegex(present, r"let lifetime = DiagnosticShareLifetime \{ \[weak self\] in\s*"
                                  r"Task \{ @MainActor in self\?\.presentationReleased\(id: id\) \}\s*\}")
        self.assertRegex(present, r"controller\.completionWithItemsHandler = \{ \[weak self, lifetime\] _, _, _, _ in\s*"
                                  r"withExtendedLifetime\(lifetime\) \{\s*_ = Task \{ @MainActor in self\?\.finishDelivery\(id: id\) \}\s*\}\s*\}")
        opened = present.split("presenter.present(controller, animated: true) {", 1)[1]
        self.assertNotRegex(opened, r"finishDelivery\(|presentationReleased\(|\.finish\(")
        # Revue R2 lot 1 passage 1 : un helper appelé à l'ouverture passerait ; corps exact du rappel de présentation,
        # et dans tout le fichier, seulement les appels connus (déclaration + 3 appels ; déclaration + 1 appel).
        self.assertRegex(present, r"presenter\.present\(controller, animated: true\) \{ \[weak self, weak controller\] in\s*"
                                  r"guard let self, let controller, self\.delivery\?\.lease\.id == id else \{ return \}\s*"
                                  r"self\.delivery\?\.onRefusal = nil\s*controller\.presentationController\?\.delegate = self\s*\}\s*return true")
        self.assertEqual(len(re.findall(r"finishDelivery\(", button)), 4)
        self.assertEqual(len(re.findall(r"presentationReleased\(", button)), 2)
        self.assertIn("deinit { onRelease() }", button)
        released = block(button, "private func presentationReleased(")
        self.assertIn("guard let delivery, delivery.lease.id == id else { return }", released)
        self.assertIn("finishDelivery(id: id, onRefusal: delivery.onRefusal)", released)
        self.assertIn("dismissed(presentationController)", block(button, "func presentationControllerDidDismiss("))
        self.assertIn("dismissed(popoverPresentationController)", block(button, "func popoverPresentationControllerDidDismissPopover("))
        finish = block(button, "private func finishDelivery(")
        self.assertRegex(finish, r"guard let delivery, delivery.lease.id == id else \{ return \}\s*self.delivery = nil")
        self.assertRegex(finish, r"await DiagnosticExportFiles.shared.finish\(delivery.lease\)\s*busy = false\s*eraseUnavailable = false\s*onRefusal\?\(\)")
        self.assertIn(".onDisappear { share.cancelPreparation(from: anchor) }", button)
        self.assertNotIn("finish", block(button, "func cancelPreparation("))
        self.assertNotRegex(button, r"\b(?:Timer|sleep|asyncAfter)\b")

    def test_c_only_confirmed_erase_passes_the_share_gate_and_reloads(self):
        core = code(f"{APP}/Diagnostics.swift")
        settings, confirmation = core.split("private struct DiagnosticEraseButton: View {", 1)
        for family in ("journal", "energy"):
            self.assertIn(f"DiagnosticEraseButton(family: .{family})", settings)
        actions = block(confirmation, "var body: some View {")
        self.assertIn("Button(title, role: .destructive) { refused = false; confirm = true }", actions)
        self.assertIn(".disabled(share.eraseUnavailable)", actions)
        # D-1 (amendement NOxygen59 du 10/12/2026) : un refus d'effacement s'affiche au lieu de rester sans réponse.
        self.assertRegex(actions, r"\.appConfirmation\(title, isPresented: \$confirm[^\n]+\{\s*Button\(title, role: \.destructive\) \{ Task \{ refused = !\(await share\.erase\(family\)\) \} \}")
        self.assertIn("if refused { refusedNotice }", actions)
        self.assertIn('Label("Effacement non lancé",', block(confirmation, "private var refusedNotice:"))
        self.assertIn('Button("Annuler", role: .cancel) {}', actions)
        share = code(f"{APP}/DiagnosticExportButton.swift")
        erase = block(share, "func erase(_ family:")
        self.assertRegex(erase, r"guard !eraseUnavailable, !activityIsVisible else \{ return false \}\s*eraseUnavailable = true\s*defer \{ eraseUnavailable = false \}\s*preparation\?\.cancel\(\)\s*guard let result = await Diagnostics.eraseUnshared\(family\) else \{ return false \}")
        self.assertIn("activity?.presentingViewController != nil || activity?.viewIfLoaded?.window != nil",
                      block(share, "private var activityIsVisible:"))
        self.assertNotIn("activity = nil", block(share, "private func finishDelivery("))
        self.assertEqual(share.count("Diagnostics.eraseUnshared("), 1)
        refresh = block(core, "static func eraseUnshared(")
        self.assertIn("await DiagnosticExportFiles.shared.eraseUnshared(family, in: store)", refresh)
        self.assertNotRegex(refresh, r"familyComplete|privateCopyComplete|queue\.sync")
        for notification in ("diagnosticJournalErased", "diagnosticEnergyErased", "postSizeChange()"):
            self.assertLess(refresh.index(notification), refresh.index("return result"))
        energy = code(f"{APP}/EnergyMeter.swift")
        self.assertIn(".publisher(for: .diagnosticEnergyErased)", energy)
        self.assertIn("ticket == refreshID, generation == Diagnostics.store.energyRevision", block(energy, "private func loadReport("))
        banner = code(f"{APP}/DiagnosticSizeBanner.swift")
        self.assertIn(".publisher(for: .diagnosticFilesChanged)) { _ in refresh() }", banner)

    def test_c_correctif_publishes_erase_result_by_family(self):
        button = code(f"{APP}/Diagnostics.swift").split("private struct DiagnosticEraseButton: View {", 1)[1]
        self.assertIn("@ObservedObject private var share = DiagnosticShareCoordinator.shared", button)
        self.assertNotRegex(button.split("private struct OvisReadingExportView:", 1)[0], r"@State[^\n]*incomplete")
        self.assertIn("if share.incompleteErases.contains(family) { incompleteNotice }", block(button, "var body: some View {"))
        self.assertIn('Label("Effacement incomplet",', block(button, "private var incompleteNotice:"))
        share = code(f"{APP}/DiagnosticExportButton.swift")
        self.assertIn("@Published private(set) var incompleteErases: Set<DiagnosticFileMigration.Family> = []", share)
        erase = block(share, "func erase(_ family:")
        self.assertRegex(erase, r"guard let result = await Diagnostics.eraseUnshared\(family\) else \{ return false \}\s*if result.familyComplete, result.privateCopyComplete \{\s*incompleteErases.remove\(family\)\s*\} else \{\s*incompleteErases.insert\(family\)")
        # Revue R2 passage 2 (G2) : un refus ne touche pas l'avis ; seule la famille demandée change. Corps exact.
        # D-1 (10/12/2026) : `false` sur les deux refus, `true` seulement après un effacement tenté.
        expected = (
            "func erase(_ family: DiagnosticFileMigration.Family) async -> Bool { "
            "guard !eraseUnavailable, !activityIsVisible else { return false } "
            "eraseUnavailable = true defer { eraseUnavailable = false } preparation?.cancel() "
            "guard let result = await Diagnostics.eraseUnshared(family) else { return false } "
            "if result.familyComplete, result.privateCopyComplete { incompleteErases.remove(family) } "
            "else { incompleteErases.insert(family) } return true }"
        )
        self.assertEqual(" ".join(erase.split()), expected)
        self.assertEqual(re.findall(r"incompleteErases[.\s]*\w*", share),
                         ["incompleteErases", "incompleteErases.remove", "incompleteErases.insert"])
        self.assertNotRegex(code(f"{APP}/Diagnostics.swift"), r"incompleteErases\.(?!contains\()")

    def test_c_confirmation_and_partial_failure_keys_are_localized(self):
        core = code(f"{APP}/Diagnostics.swift").split("private struct DiagnosticEraseButton: View {", 1)[1]
        core = core.split("private struct OvisReadingExportView:", 1)[0]
        banner = code(f"{APP}/DiagnosticSizeBanner.swift")
        catalog = json.loads((ROOT / "App/Resources/Localizable.xcstrings").read_text(encoding="utf-8"))["strings"]
        keys = re.findall(r'(?:Text|Button|Label)\("([^"\\]+)"', core)
        keys += re.findall(r'"(Effacer le (?:journal|relevé))"', block(core, "private var title:"))
        keys += re.findall(r'String\(localized: "(D\'anciens fichiers[^"\\]+)"', banner)
        self.assertIn("Effacer le journal", keys)
        self.assertIn("Effacer le relevé", keys)
        self.assertIn("Effacement incomplet", keys)
        self.assertNotIn("Partager le relevé et le journal", catalog)
        for key in sorted(set(keys)):
            with self.subTest(key=key):
                self.assertEqual(set(catalog[key]["localizations"]), set(LANGUAGES))
                for lang in LANGUAGES:
                    self.assertTrue(catalog[key]["localizations"][lang]["stringUnit"]["value"])

    def test_b_catalogue_keys_are_used_in_the_three_languages(self):
        button = code(f"{APP}/DiagnosticExportButton.swift")
        core = code(f"{APP}/Diagnostics.swift")
        banner = code(f"{APP}/DiagnosticSizeBanner.swift")
        catalog = json.loads((ROOT / "App/Resources/Localizable.xcstrings").read_text(encoding="utf-8"))["strings"]
        keys = re.findall(r'(?:\b(?:Label|Text|Button)|\.appAlert)\("([^"\\]+)"', button)
        keys += re.findall(r'Text\("([^"\\]+diagnostic filtré[^"\\]+)"\)', core)
        keys += [key.replace(r"\(sizeText(warning))", "%@") for key in re.findall(r'\? String\(localized: "([^"]+)"\)', banner)]
        self.assertIn("Partager le diagnostic", keys)
        self.assertIn("Diagnostic non partagé", keys)
        self.assertIn("Fichiers de diagnostic volumineux (%@ Mo).", keys)
        for key in sorted(set(keys)):
            with self.subTest(key=key):
                self.assertEqual(set(catalog[key]["localizations"]), set(LANGUAGES))
                for lang in LANGUAGES:
                    self.assertTrue(catalog[key]["localizations"][lang]["stringUnit"]["value"])

    def test_catalogue_keys_are_used_and_localized(self):
        log = code(f"{APP}/DiagnosticLogView.swift")
        catalog = json.loads((ROOT / "App/Resources/Localizable.xcstrings").read_text(encoding="utf-8"))["strings"]
        # Libellés littéraux visibles ; codes de zones et portions de log sont délibérément verbatim.
        keys = re.findall(r'\b(?:Text|Label|Button|LabeledContent|Picker|ProgressView)\("([^"\\]*)"', log)
        keys += re.findall(r'^\s*case \.[^:]+: "([^"]+)"$', log, re.M)
        keys += re.findall(r'\.navigationTitle\("([^"]+)"\)', log)
        interpolated = {
            r"Constat du \(date.formatted(date: .abbreviated, time: .shortened))": "Constat du %@",
            r"Page \(page.index + 1) sur \(page.pageCount)": "Page %lld sur %lld",
            r"Âge du dernier état à la détection (s) : \(age)": "Âge du dernier état à la détection (s) : %lld",
            r"Mémoire du dernier état (Mo) : \(memory)": "Mémoire du dernier état (Mo) : %lld",
        }
        for source, key in interpolated.items():
            self.assertIn(f'Text("{source}")', log)
            keys.append(key)
        self.assertIn("Couverture incomplète", keys)
        self.assertIn("Dernière session non clôturée conservée", keys)
        for key in sorted(set(keys)):
            with self.subTest(key=key):
                self.assertEqual(set(catalog[key]["localizations"]), set(LANGUAGES))
                for lang in LANGUAGES:
                    self.assertTrue(catalog[key]["localizations"][lang]["stringUnit"]["value"])


if __name__ == "__main__":
    unittest.main()
