# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DIAG-001 E4 lot L11 (`E4-L11-CONTRAT.md` r3 § 6) : forme du code autour du **vrai** `ModelSlot` et de la façade
`GLMModel`, sur les instructions effectives (commentaires retirés). La décision (issues, motifs, § 5) est éprouvée en
Swift (`ModelSlotTests`) ; ce contrôle garde ce que les tests ne voient pas : la production passe par le même slot, la
façade n'a ni état ni décision ni porte de reprise, l'ordre des effets est celui de la base `cd4d082` aux seuls
raccords nommés près, rien n'est suspendu entre la création de la tâche et la pose de `loading`, `status` et le
minuteur restent d'un seul tenant dans le slot, aucune lecture `MLX.GPU` ajoutée, appelants inchangés."""

import re
import subprocess
import unittest
from pathlib import Path

from test_diagnostic_appmodel_frozen import strip_swift_comments

ROOT = Path(__file__).resolve().parents[1]
BASE = "cd4d082"
KIT = "Packages/GLMOCRKit/Sources/GLMOCRKit"
ENGINE = f"{KIT}/GLMOCREngine.swift"
SLOT = f"{KIT}/ModelSlot.swift"
CALLERS = [f"{KIT}/QwenChat.swift", f"{KIT}/OvisOCR2.swift", f"{KIT}/TermExtractor.swift"]

# Effets et points de contrôle, dans l'ordre (MLX normalisé : `cacheLimit` → `prepare`, `MLX.GPU.clearCache` →
# `clearCache`).
EFFECT = re.compile(r"\.cancel\(\)|clearCache|prepare|loading = |loaded = |users \+= 1|users = max|"
                    r"lastUse\[directory\] = |idleTask = |\breturn\b|\bthrow\b|Task \{|\bawait\b|"
                    r"unloadIfIdle\(|unload\(|\brelease\(\)|\bguard\b")

# Raccords admis dans le slot (journal, génération, motif interne, porte de reprise, § 5), chacun compté exactement.
RACCORDS = {
    "container": [
        "loading.journal.joined()",
        "loading?.journal.abandon(.remplace)",
        "ModelLoadJourney.released(.changement, sink: effects.sink)",
        "generation += 1",
        "let generation = generation",
        "let journal = ModelLoadJourney(effects.sink)",
        "if let gate = effects.resumeGate { await gate() }",
        "journal.discarded()",
        "journal.succeeded()",
        "journal.failed(error)",
        "if loading?.generation == generation { loading = nil }",
        "throw error",
    ],
    "unload": [
        "loading?.journal.abandon(.libere)",
        "ModelLoadJourney.released(motif, sink: effects.sink)",
    ],
}

# Fonction : (début dans la base, début dans le slot).
FUNCTIONS = {
    "container": ("    func container(directory: URL", "    func container(directory: URL"),
    "acquire": ("    func acquire(directory:", "    func acquire(directory:"),
    "release": ("    func release() {", "    func release() {"),
    "unloadIfIdle": ("    func unloadIfIdle() {", "    func unloadIfIdle(motif:"),
    "unload": ("    func unload(directory: URL? = nil) {", "    func unload(directory: URL? = nil, motif:"),
}


def raw(path):
    return (ROOT / path).read_text(encoding="utf-8")


def code(path):
    return strip_swift_comments(raw(path))


def body(text, start):
    i = text.index(start)
    return text[i:text.index("\n    }\n", i)]


def lines(text):
    return [l.strip() for l in text.splitlines() if l.strip()]


def normalize(text):
    return (text.replace("MLX.GPU.set(cacheLimit: 256 * 1024 * 1024)", "prepare()")
            .replace("MLX.GPU.clearCache()", "clearCache()")
            .replace("effects.prepare()", "prepare()").replace("effects.clearCache()", "clearCache()"))


def effects(text):
    return EFFECT.findall(normalize(text))


def git_text(path):
    try:
        out = subprocess.run(["git", "-C", str(ROOT), "show", f"{BASE}:{path}"], capture_output=True, check=True).stdout
    except (OSError, subprocess.CalledProcessError):
        return None
    return out.decode("utf-8")


def facade(text):
    i = text.index("final class GLMModel: Sendable {")
    return text[i:text.index("\n}\n", i)]


class DiagnosticE4L11WiringTests(unittest.TestCase):
    def test_glmmodel_is_a_stateless_facade_forwarding_to_the_slot(self):
        text = code(ENGINE)
        self.assertNotIn("actor GLMModel", text)
        f = facade(text)
        for name in ("loaded", "loading", "users", "idleTask", "lastUse", "generation", "resumeGate", "journal"):
            self.assertIsNone(re.search(rf"\b{name}\b", f), f"pas de {name} dans la façade")
        self.assertEqual(re.findall(r"\bvar\b", f), [], "aucun état mutable")
        self.assertEqual(f.count("ModelSlot<ModelContainer>(effects:"), 1)
        self.assertIn("sink: .app))", f)
        forwards = {
            "func container(": "try await slot.container(directory: directory, extraEOSTokens: extraEOSTokens)",
            "func acquire(": "try await slot.acquire(directory: directory, extraEOSTokens: extraEOSTokens)",
            "func release() async": "await slot.release()",
            "func unloadIfIdle() async": "await slot.unloadIfIdle()",
            "func status() async": "await slot.status()",
            "func unload(directory: URL? = nil) async": "await slot.unload(directory: directory)",
        }
        for start, call in forwards.items():
            nxt = f[f.index(start):].split("\n\n")[0]
            self.assertIn(call, nxt, start)
            self.assertEqual(len([l for l in lines(nxt) if "slot." in l]), 1, f"{start} : un seul appel au slot")
            self.assertNotIn("if ", nxt, f"{start} : aucune décision")

    def test_slot_effect_order_matches_base_modulo_named_raccords(self):
        base = git_text(ENGINE)
        if base is None:
            self.skipTest("Git ou la base indisponible")
        base = strip_swift_comments(base)
        slot = code(SLOT)
        for name, (base_start, slot_start) in FUNCTIONS.items():
            mine = lines(body(slot, slot_start))
            for raccord in RACCORDS.get(name, []):
                self.assertEqual(mine.count(raccord), 1, f"{name} : raccord {raccord!r}, ligne entière, une fois")
                mine.remove(raccord)
            mine = "\n".join(mine)
            self.assertEqual(effects(mine), effects(body(base, base_start)), name)

    def test_nothing_between_task_creation_and_loading(self):
        mine = lines(body(code(SLOT), "    func container(directory: URL"))
        i = next(k for k, l in enumerate(mine) if l.startswith("let task = Task {"))
        self.assertEqual(mine[i], "let task = Task { try await load(directory, extraEOSTokens) }")
        self.assertTrue(mine[i + 1].startswith("loading = (directory, task, journal, generation)"))
        self.assertEqual(mine[i - 1], "let load = effects.load")
        self.assertEqual(mine[i - 2], "let journal = ModelLoadJourney(effects.sink)")

    def test_status_acquire_release_and_timer_stay_in_one_slot_body(self):
        slot = code(SLOT)
        status = lines(body(slot, "    func status() -> AIModelStatus {"))
        self.assertEqual(status[1], "let gpu = effects.gpu()")
        self.assertNotIn("await", " ".join(status))
        release = lines(body(slot, "    func release() {"))
        k = release.index("guard !Task.isCancelled else { return }")
        self.assertEqual(release[k + 1], "self.unloadIfIdle(motif: .inactivite)")
        self.assertNotIn("GLMModel", " ".join(release))
        acquire = lines(body(slot, "    func acquire(directory:"))
        self.assertIn("release()", acquire)
        self.assertNotIn("await release()", " ".join(acquire))
        self.assertTrue(slot.lstrip().startswith("import Foundation"))
        self.assertIn("actor ModelSlot<Container: Sendable> {", slot)
        self.assertNotIn("MLX", slot.replace("MLX ", "").replace("sans MLX", ""))

    def test_no_new_gpu_read_and_probe_keeps_simulator_guard(self):
        text = code(ENGINE)
        self.assertEqual(text.count("MLX.GPU.activeMemory"), 1)
        self.assertEqual(text.count("MLX.GPU.cacheMemory"), 1)
        gpu = text[text.index("gpu: {"):text.index("sink: .app")]
        self.assertIn("#if targetEnvironment(simulator)", gpu)
        self.assertLess(gpu.index("(0, 0)"), gpu.index("#else"))
        self.assertGreater(gpu.index("MLX.GPU.activeMemory"), gpu.index("#else"))
        base = git_text(ENGINE)
        if base is not None:
            self.assertLessEqual(text.count("MLX.GPU."), strip_swift_comments(base).count("MLX.GPU."))

    def test_callers_unchanged(self):
        for path in CALLERS:
            base = git_text(path)
            if base is None:
                self.skipTest("Git ou la base indisponible")
            self.assertEqual(raw(path), base, path)
        out = subprocess.run(["git", "-C", str(ROOT), "diff", "--name-only", BASE, "--", "App"],
                             capture_output=True, text=True)
        if out.returncode == 0:
            self.assertEqual(out.stdout.strip(), "", "aucun fichier de l'app modifié")


if __name__ == "__main__":
    unittest.main()
