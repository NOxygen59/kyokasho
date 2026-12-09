# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DIAG-001 E5 A : raccords que les tests DiagnosticKit ne peuvent pas exercer dans SwiftUI."""

import json
from pathlib import Path
import re
import subprocess
import unittest

from test_diagnostic_appmodel_frozen import strip_swift_comments
from test_localization import LANGUAGES

ROOT = Path(__file__).resolve().parents[1]
BASE = "febe9d266ec3bf43c6ae51907bb35ad44755b359"
APP = "App/Settings"
KIT = "Packages/KyokashoKit/Sources/DiagnosticKit"
TEST = "tests/test_diagnostic_e5_wiring.py"
SCOPE = {
    "App/Resources/Localizable.xcstrings",
    f"{APP}/DiagnosticLogView.swift", f"{APP}/DiagnosticSizeBanner.swift", f"{APP}/Diagnostics.swift", f"{APP}/EnergyMeter.swift",
    f"{KIT}/DiagnosticJournalAnalysis.swift", f"{KIT}/DiagnosticJournalCapture.swift",
    f"{KIT}/DiagnosticReadState.swift", f"{KIT}/DiagnosticStore.swift",
    "Packages/KyokashoKit/Tests/DiagnosticKitTests/DiagnosticE5JournalTests.swift",
    "docs/PLAN-DIRECTEUR.md", "tests/test_diagnostics_privacy.py", "tests/test_diagnostic_e4_l11_wiring.py", TEST,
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
        self.assertFalse(git("diff", "--name-only", BASE, "--", *sorted(FROZEN)))
        # Le comparateur du périmètre historique L11 change, pas ses empreintes ni ses contrôles des appelants.
        l11 = "tests/test_diagnostic_e4_l11_wiring.py"
        old = git("show", f"{BASE}:{l11}").decode()
        new = (ROOT / l11).read_text(encoding="utf-8")
        caller_check = "    def test_callers_unchanged(self):"
        self.assertEqual(re.sub(r"^DELIVERED = .*\n", "", new.split(caller_check)[0], flags=re.M), old.split(caller_check)[0])
        self.assertEqual(new.split(caller_check)[1].split("        # La promesse", 1)[0],
                         old.split(caller_check)[1].split("        out = subprocess.run", 1)[0])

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
        self.assertIn(".task { await loadReport() }", rendered[2])
        self.assertIn(".task(id: refreshID) { await loadWarning() }", rendered[3])
        load = block(log, "private func load() async {")
        self.assertIn("await Diagnostics.store.readJournal()", load)
        self.assertIn("read.publish(journal, for: ticket, sourceIsCurrent: journal.revision == Diagnostics.store.journalRevision)", load)
        self.assertIn(".publisher(for: .diagnosticJournalErased)) { _ in refresh() }", rendered[0])
        self.assertIn("DiagnosticSessionController.shared.launchReport", rendered[0])
        self.assertNotIn("session.json", log)
        self.assertNotIn("DiagnosticSessionFile", log + core)
        self.assertIn("await Diagnostics.store.readJournal()?.latestSession", block(core, "private func loadOverview()"))
        self.assertIn("await Diagnostics.shareableEnergy()", block(energy, "private func loadReport()"))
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
        self.assertIn("queue.sync", block(core, "static func eraseJournal()"))
        self.assertIn("queue.sync", block(core, "static func tail()"))
        self.assertIn("await store.readOnDisk { store.sizes() }", core)
        self.assertIn("queue.async", block(energy, "static func append(_ line:"))
        self.assertIn("Diagnostics.store.appendEnergy", block(energy, "static func append(_ line:"))
        self.assertIn("await Diagnostics.store.readOnDisk { Diagnostics.store.captureEnergyForSummary(byteLimit: limit) }",
                      block(energy, "static func samples()"))
        self.assertIn("queue.sync", block(energy, "static func erase()"))
        self.assertIn("diskQueue.async { continuation.resume(returning: read()) }", read)
        load = block(read, "public func readJournal()")
        self.assertLess(load.index("await readOnDisk { self.captureJournal() }"), load.index("Task.detached("))
        self.assertNotRegex(capture, r"Diagnostics\.write|\.emit\(|\.isolated\(")
        self.assertIn("dispatchPrecondition(condition: .onQueue(diskQueue))", capture)
        self.assertIn("guard isReady else { return unavailable(.blocked) }", capture)
        self.assertIn("readSection(DiagnosticJournalPolicy.previousName, in: directory", capture)
        self.assertIn("readSection(DiagnosticJournalPolicy.currentName, in: directory", capture)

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
