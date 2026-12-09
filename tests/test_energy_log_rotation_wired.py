# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Relevé de batterie : rotation bornée, parseur du résumé distinct de la projection de partage (E5 B).
Ce contrôle lit la source de l'app, que `swift test` ne compile pas."""

import re
import unittest
from pathlib import Path

METER = Path(__file__).resolve().parents[1] / "App/Settings/EnergyMeter.swift"


class EnergyLogRotationWiredTests(unittest.TestCase):
    def test_append_trims_through_rotated(self):
        source = METER.read_text(encoding="utf-8")
        # PLAN-DIAG-001 E1 : l'écriture passe par `DiagnosticStore.appendEnergy`, qui coupe à `limit / 2` avec la
        # fonction fournie ; l'app y passe toujours `EnergyLog.rotated`.
        self.assertIn("{ EnergyLog.rotated($0, keeping: $1) }", source)
        store = (METER.parents[2] / "Packages/KyokashoKit/Sources/DiagnosticKit/DiagnosticStore.swift").read_text(encoding="utf-8")
        # E5 lot A (revue Codex) : seul le suffixe utile de `limit / 2` octets est lu, puis passé à la coupe
        # fournie et réécrit sur le descripteur contrôlé ; jamais de lecture entière du relevé.
        self.assertIn("let keep = max(0, limit / 2)", store)
        self.assertIn("Self.readSuffix(fd, stat: opened, limit: keep, readAt: readAt)", store)
        self.assertIn("let rotated = rotate(tail, keep)", store)
        self.assertIn("try handle.write(contentsOf: rotated)", store)
        self.assertNotIn("Data(contentsOf: energy)", store)
        self.assertIsNone(re.search(r"data\.suffix\(limit / 2\)", source), "ancienne coupe au milieu d'une ligne")

    def test_samples_are_read_as_bytes(self):
        source = METER.read_text(encoding="utf-8")
        # E5 lot A : lecture en octets, bornée, sur la file disque commune (plus de `Data(contentsOf:)` direct).
        self.assertIn("Diagnostics.store.captureEnergyForSummary(byteLimit: limit)", source)
        self.assertIn("return EnergyLog.parse(data)", source)

    def test_battery_measurement_keeps_its_generation_across_the_status_await(self):
        source = METER.read_text(encoding="utf-8")
        record = source.split("private func record() async {", 1)[1].split("\n    }", 1)[0]
        self.assertLess(record.index("let generation = Diagnostics.store.energyRevision"), record.index("await GLMOCREngine.status()"))
        self.assertRegex(record, r"(?s)await GLMOCREngine.status\(\)\s*guard Diagnostics.store.energyRevision == generation else \{ return \}.*previous = \(generation, sample\).*EnergyFile.append\(EnergyLog.line\(sample\), generation: generation\)")
        self.assertIn("previous?.generation == generation ? previous?.sample : nil", record)
        store = (METER.parents[2] / "Packages/KyokashoKit/Sources/DiagnosticKit/DiagnosticStore.swift").read_text(encoding="utf-8")
        self.assertRegex(store, r"dispatchPrecondition\(condition: \.onQueue\(diskQueue\)\)\s*guard isReady, generation == energyRevision else \{ return false \}")

    def test_export_uses_the_same_bound_without_the_summary_parser(self):
        root = METER.parents[2]
        button = (METER.parent / "DiagnosticExportButton.swift").read_text(encoding="utf-8")
        projection = (root / "Packages/KyokashoKit/Sources/ReaderCore/DiagnosticExportBattery.swift").read_text(encoding="utf-8")
        self.assertIn("store.captureExport(energyByteLimit: DiagnosticFiles.energyRotationBytes)", button)
        self.assertIn("energyBudget: DiagnosticFiles.energyRotationBytes", projection)
        self.assertNotIn("EnergyLog.parse(", projection)
        self.assertNotIn("EnergyFile.samples()", button)


if __name__ == "__main__":
    unittest.main()
