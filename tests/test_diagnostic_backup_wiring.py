# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DIAG-001 E3 tranche 2 (AV-DIAG-004) : câblage de la sauvegarde vers `LibraryBackupHousekeeping`.

Le comportement de chaque opération est éprouvé dans `ReaderCoreTests/LibraryBackupHousekeepingTests` ; ici, ce que le
banc ne voit pas : chaque appel de l'app est dans sa branche d'origine, dans le bon ordre, avec la bonne étape et la
bonne cible, et aucun texte de journal du fichier ne porte de nom ni de chemin."""

from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
APP = "App/Library/LibraryBackupService.swift"
HOUSEKEEPING = "Packages/KyokashoKit/Sources/ReaderCore/LibraryBackupHousekeeping.swift"


def source(path):
    return (ROOT / path).read_text(encoding="utf-8")


def between(text, start, end):
    return text.split(start, 1)[1].split(end, 1)[0]


class DiagnosticBackupWiringTests(unittest.TestCase):
    def setUp(self):
        self.app = source(APP)
        self.kit = source(HOUSEKEEPING)

    def test_no_silent_try_left_in_the_app_file(self):
        self.assertNotRegex(self.app, r"\btry\s*\?")

    def test_bookmark_and_manifest_sites_call_the_helpers(self):
        folder = between(self.app, "static var folder: URL? {", "\n    }\n")
        self.assertIn("guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }", folder)
        self.assertIn("LibraryBackupHousekeeping.resolveFolder(bookmark: data, store: { UserDefaults.standard.set($0, forKey: bookmarkKey) })", folder)
        src = between(self.app, "static func source(", "\n    }\n")
        self.assertIn("LibraryBackupHousekeeping.count(writer, table: table)", src)
        self.assertIn('LibraryBackupHousekeeping.modelNames(in: kyokasho.appendingPathComponent("Models"))', src)

    def test_backup_cleanups_and_rotation_keep_their_branches_and_order(self):
        backup = between(self.app, "static func backup(", "\n    // MARK: Restaurer")
        # Site 5 : seulement dans le catch de l'écriture, avant de relancer l'erreur initiale.
        write_catch = between(backup, "}.value\n        } catch {", "        }\n")
        self.assertIn('LibraryBackupHousekeeping.removeTemporary(work, step: "sauvegarde_temporaire_non_efface_echec")', write_catch)
        self.assertLess(write_catch.index("removeTemporary"), write_catch.index("throw error"))
        # La préparation (`source`) est avant le do : son échec ne nettoie rien de nouveau.
        self.assertLess(backup.index("let source = try source(model, work: work)"), backup.index("        do {\n            try await Task.detached"))
        # Sans dossier : zip gardé pour le partage, ni nettoyage ni rotation.
        no_folder = between(backup, "guard let folder else {", "}\n")
        self.assertIn("inChosenFolder: false, removed: 0", no_folder)
        self.assertNotIn("removeTemporary", no_folder)
        self.assertNotIn("rotate", no_folder)
        # Sites 6 et 7 : copie → retrait de `work` → rotation (la rotation suit même si le retrait échoue).
        copy = backup.index("try fm.copyItem(at: zip, to: target)")
        cleanup = backup.index('LibraryBackupHousekeeping.removeTemporary(work, step: "sauvegarde_temporaire_non_efface")')
        rotation = backup.index("let removed = LibraryBackupHousekeeping.rotate(in: folder, keep: keep)")
        self.assertLess(copy, cleanup)
        self.assertLess(cleanup, rotation)
        self.assertNotIn("target", backup[cleanup:rotation].replace("removeTemporary(work", ""), "l'archive copiée n'est jamais visée")

    def test_restore_cleanups_keep_their_targets_and_branches(self):
        verify = between(self.app, "static func verifyRestore(", "\n    }\n")
        open_catch = between(verify, "} catch {", "}\n        return Prepared")
        self.assertIn('LibraryBackupHousekeeping.removeTemporary(staging, step: "restauration_preparation_non_effacee_ouverture")', open_catch)
        self.assertLess(open_catch.index("removeTemporary"), open_catch.index("throw error"))
        confirm = between(self.app, "static func confirmRestore(", "\n    }\n")
        self.assertLess(confirm.index("let safety = try await backup(model)"), confirm.index("LibraryRestore.writeMarker"))
        confirm_catch = confirm.split("} catch {", 1)[1]
        self.assertIn('LibraryBackupHousekeeping.removeTemporary(staging, step: "restauration_preparation_non_effacee_confirmation")', confirm_catch)
        self.assertLess(confirm_catch.index("removeTemporary"), confirm_catch.index("throw error"))
        discard = between(self.app, "static func discardRestore(", "\n    }\n")
        self.assertIn("LibraryBackupHousekeeping.removeTemporary(LibraryRestore.stagingURL(support: support, id: prepared.id),", discard)
        self.assertIn('step: "restauration_preparation_non_effacee_abandon"', discard)
        # Jamais le parent ni `cancel` (qui peut retirer le marqueur).
        self.assertNotIn("LibraryRestore.cancel", self.app)

    def test_each_step_once_and_rotation_has_no_absence_filter(self):
        steps = re.findall(r'step: "([a-z_]+)"', self.app) + re.findall(r'fallback\("([a-z_]+)"', self.kit)
        self.assertEqual(len(steps), 10)
        self.assertEqual(len(set(steps)), 10)
        rotate = between(self.kit, "public static func rotate(", "\n    }\n")
        self.assertNotIn("isMissing", rotate)
        self.assertIn('fallback("sauvegarde_rotation", error, filter: nil, report: report)', rotate)
        signet = between(self.kit, "public static func resolveFolder(", "\n    }\n")
        self.assertEqual(signet.count("filter: filter"), 2, "les deux replis du signet sont plafonnés")
        self.assertIn("if let filter, !filter.admit(step, event.cause) { return }", self.kit)

    def test_no_name_or_path_in_any_log_text(self):
        for line in self.app.splitlines():
            if "Diagnostics." in line:
                for leak in (r"\(name)", "lastPathComponent", "localizedDescription", ".path", "backupName", "fileName"):
                    self.assertNotIn(leak, line, line)
        for line in self.kit.splitlines():
            if "fallback(" in line:
                for leak in ("lastPathComponent", "localizedDescription", ".path", "url"):
                    self.assertNotIn(leak, line, line)


if __name__ == "__main__":
    unittest.main()
