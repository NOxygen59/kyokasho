# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DIAG-001 E3 tranche 2 (AV-DIAG-004) : câblage de la sauvegarde vers `LibraryBackupHousekeeping`.

Le comportement de chaque opération est éprouvé dans `ReaderCoreTests/LibraryBackupHousekeepingTests` ; ici, ce que le
banc ne voit pas : chaque appel de l'app est dans sa branche d'origine, dans le bon ordre, avec la bonne étape et la
bonne cible ; les journaux du fichier et de l'assistant sont une liste **fermée** d'appels autorisés (aucun nom ni chemin,
y compris par un alias ou une concaténation)."""

from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
APP = "App/Library/LibraryBackupService.swift"
HOUSEKEEPING = "Packages/KyokashoKit/Sources/ReaderCore/LibraryBackupHousekeeping.swift"


def source(path):
    return (ROOT / path).read_text(encoding="utf-8")


def between(text, start, end):
    assert text.count(start) == 1, start
    return text.split(start, 1)[1].split(end, 1)[0]


def code(text):
    """Lignes de code sans commentaires de fin ni lignes vides (pour comparer des corps exacts)."""
    out = []
    for line in text.splitlines():
        line = re.sub(r"\s+//.*$", "", line).strip()
        if line and not line.startswith("//"):
            out.append(line)
    return out


def calls(text, pattern):
    """Appels complets dont le début correspond à `pattern` (se terminant par « ( »), parenthèses équilibrées, sur
    plusieurs lignes au besoin."""
    found = []
    for match in re.finditer(pattern, text):
        depth, j = 0, match.end() - 1
        while True:
            depth += {"(": 1, ")": -1}.get(text[j], 0)
            j += 1
            if depth == 0:
                break
        found.append(re.sub(r"\s+", " ", text[match.start():j]))
    return found


class DiagnosticBackupWiringTests(unittest.TestCase):
    def setUp(self):
        self.app = source(APP)
        self.kit = source(HOUSEKEEPING)

    def test_no_silent_try_left_in_the_app_file(self):
        self.assertNotRegex(self.app, r"\btry\s*\?")

    def test_folder_getter_returns_before_any_resolution_without_bookmark(self):
        self.assertEqual(code(between(self.app, "static var folder: URL? {", "\n    }\n")), [
            "guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }",
            "return LibraryBackupHousekeeping.resolveFolder(bookmark: data, store: { UserDefaults.standard.set($0, forKey: bookmarkKey) })",
        ])

    def test_manifest_reads_keep_their_tables_and_order(self):
        src = between(self.app, "static func source(", "\n    }\n")
        self.assertIn("func count(_ writer: any DatabaseWriter, _ table: String) -> Int { LibraryBackupHousekeeping.count(writer, table: table) }", src)
        models = src.index('let models = LibraryBackupHousekeeping.modelNames(in: kyokasho.appendingPathComponent("Models"))')
        counts = [src.index(s) for s in ('count(model.database.writer, "document")', 'count(model.database.writer, "pageComment")',
                                         'count(model.review.store.writer, "card")')]
        self.assertLess(models, counts[0])
        self.assertEqual(counts, sorted(counts))

    def test_backup_branches_targets_and_unconditional_rotation(self):
        backup = between(self.app, "static func backup(", "\n    // MARK: Restaurer")
        self.assertIn('let work = fm.temporaryDirectory.appendingPathComponent("BackupApp-\\(UUID().uuidString)", isDirectory: true)', backup)
        self.assertIn("let zip = work.appendingPathComponent(name)", backup)
        self.assertLess(backup.index("let source = try source(model, work: work)"), backup.index("        do {\n            try await Task.detached"))
        # Site 5 : catch de l'écriture = retrait de `work` puis erreur initiale, rien d'autre.
        self.assertEqual(code(between(backup, "}.value\n        } catch {", "        }\n")), [
            'LibraryBackupHousekeeping.removeTemporary(work, step: "sauvegarde_temporaire_non_efface_echec")',
            "throw error",
        ])
        # Sans dossier : une ligne de succès, le zip partagé, aucun nettoyage, aucune rotation, aucun repli.
        self.assertEqual(code(between(backup, "guard let folder else {", "        }\n")), [
            'Diagnostics.log("sauvegarde : prête à partager", "sauvegarde")',
            "return Result(url: zip, inChosenFolder: false, removed: 0)",
        ])
        # Sites 6 et 7 : la copie vise le dossier choisi (hors de `work`), puis retrait de `work`, puis rotation
        # **inconditionnelle**, puis la ligne de succès et le retour.
        tail = code(backup.split('let target = folder.appendingPathComponent(name)', 1)[1])
        self.assertEqual(tail[:6], [
            'step(nil, String(localized: "Copie dans « \\(folder.lastPathComponent) »…"))',
            "try fm.copyItem(at: zip, to: target)",
            'LibraryBackupHousekeeping.removeTemporary(work, step: "sauvegarde_temporaire_non_efface")',
            "let removed = LibraryBackupHousekeeping.rotate(in: folder, keep: keep)",
            'Diagnostics.log("sauvegarde : écrite, \\(removed) ancienne(s) effacée(s)", "sauvegarde")',
            "return Result(url: target, inChosenFolder: true, removed: removed)",
        ])

    def test_restore_cleanups_keep_their_targets_and_branches(self):
        verify = between(self.app, "static func verifyRestore(", "\n    }\n")
        self.assertIn("let staging = LibraryRestore.stagingURL(support: support, id: id)", verify)
        self.assertEqual(code(between(verify, "}.value\n        } catch {", "        }\n")), [
            'LibraryBackupHousekeeping.removeTemporary(staging, step: "restauration_preparation_non_effacee_ouverture")',
            "throw error",
        ])
        confirm = between(self.app, "static func confirmRestore(", "\n    }\n")
        self.assertIn("let staging = LibraryRestore.stagingURL(support: support, id: prepared.id)", confirm)
        self.assertLess(confirm.index("let safety = try await backup(model)"),
                        confirm.index("_ = try LibraryRestore.writeMarker(support: support, id: prepared.id, backupName: prepared.name)"))
        self.assertEqual(code(confirm.split("} catch {", 1)[1]), [
            'LibraryBackupHousekeeping.removeTemporary(staging, step: "restauration_preparation_non_effacee_confirmation")',
            "throw error",
            "}",
        ])
        self.assertEqual(code(between(self.app, "static func discardRestore(_ prepared: Prepared) {", "\n    }\n")), [
            "LibraryBackupHousekeeping.removeTemporary(LibraryRestore.stagingURL(support: support, id: prepared.id),",
            'step: "restauration_preparation_non_effacee_abandon")',
        ])
        self.assertNotIn("LibraryRestore.cancel", self.app)
        # Le marqueur n'est jamais dans un dossier de préparation retiré (ReaderCore).
        restore = source("Packages/KyokashoKit/Sources/ReaderCore/LibraryRestore.swift")
        self.assertRegex(restore, r'markerURL\(support: URL\) -> URL \{ support\.appendingPathComponent\("[^"/]+"\) \}')

    def test_app_log_calls_are_a_closed_list(self):
        allowed = [
            'Diagnostics.error("restauration : \\(Diagnostics.describe(error))", "sauvegarde")',
            'Diagnostics.write("restauration d\'une sauvegarde…", level: .info, area: "sauvegarde", sync: true)',
            'Diagnostics.error("restauration : copies mises de côté non effacées, nouvel essai au prochain lancement", "sauvegarde")',
            'Diagnostics.write("restauration terminée", level: .info, area: "sauvegarde", sync: true)',
            'Diagnostics.error("restauration : \\(Diagnostics.describe(error))", "sauvegarde")',
            'Diagnostics.log("sauvegarde : prête à partager", "sauvegarde")',
            'Diagnostics.log("sauvegarde : écrite, \\(removed) ancienne(s) effacée(s)", "sauvegarde")',
            'Diagnostics.log("sauvegarde : restauration prête, copie de sécurité faite", "sauvegarde")',
        ]
        found = [c for c in calls(self.app, r"(?<![\w.(])Diagnostics\.\w+\(") if not c.startswith("Diagnostics.describe(")]
        self.assertEqual(sorted(found), sorted(allowed))
        self.assertNotIn("DiagnosticCenter", self.app)

    def test_housekeeping_emits_only_through_the_factory_and_the_filter(self):
        self.assertEqual(code(between(self.kit, "static func fallback(_ step: StaticString, _ error: Error, filter: DiagnosticOnceFilter?, report: Report) {", "\n    }\n")), [
            "let event = DiagnosticEvent.fallback(step, zone: .sauvegarde, error: error, ref: nil)",
            "if let filter, !filter.admit(step, event.cause) { return }",
            "report(event)",
        ])
        self.assertEqual(self.kit.count("DiagnosticEvent"), 2)  # le type de `Report` et la fabrique
        self.assertEqual(self.kit.count("DiagnosticCenter.shared.emit(.erreur, $0)"), 1)
        self.assertEqual(self.kit.count("DiagnosticCenter"), 1)
        fallbacks = [c for c in calls(self.kit, r"(?<![\w.])fallback\(") if not c.startswith("fallback(_ step")]
        pattern = re.compile(r'^fallback\(("[a-z_]+"|step), error, filter: (nil|filter), report: report\)$')
        self.assertEqual(len(fallbacks), 6)
        for c in fallbacks:
            self.assertRegex(c, pattern)

    def test_each_step_once_rotation_unfiltered_signet_capped(self):
        steps = re.findall(r'step: "([a-z_]+)"', self.app) + re.findall(r'fallback\("([a-z_]+)"', self.kit)
        self.assertEqual(len(steps), 10)
        self.assertEqual(len(set(steps)), 10)
        rotate = between(self.kit, "public static func rotate(", "\n    }\n")
        self.assertNotIn("isMissing", rotate)
        signet = between(self.kit, "public static func resolveFolder(", "\n    }\n")
        self.assertEqual(signet.count("filter: filter"), 2)
        for name in ("count", "modelNames", "removeTemporary", "rotate"):
            body = between(self.kit, f"public static func {name}(", "\n    }\n")
            self.assertNotIn("filter: filter", body, name)


if __name__ == "__main__":
    unittest.main()
