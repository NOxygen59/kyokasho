# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""PLAN-DIAG-001 E4 lot L11 (`E4-L11-CONTRAT.md` r3 § 6) : forme du code autour du **vrai** `ModelSlot` et de la façade
`GLMModel`, sur les instructions effectives (commentaires retirés). La décision (issues, motifs, § 5) est éprouvée en
Swift (`ModelSlotTests`) ; ce contrôle garde ce que les tests ne voient pas : la production passe par le même slot, la
façade (épinglée instruction par instruction) n'a ni état ni décision ni porte de reprise, les instructions du
slot sont celles de la base `cd4d082` aux seuls blocs réécrits nommés (journal, génération, motif, porte, § 5, effets
injectés), rien n'est suspendu entre la création de la tâche et la pose de `loading`, `status` et le
minuteur restent d'un seul tenant dans le slot, aucune lecture `MLX.GPU` ajoutée, appelants inchangés."""

import re
import subprocess
import unittest
from pathlib import Path

from test_diagnostic_appmodel_frozen import strip_swift_comments

ROOT = Path(__file__).resolve().parents[1]
BASE = "cd4d082"
DELIVERED = "febe9d266ec3bf43c6ae51907bb35ad44755b359"
KIT = "Packages/GLMOCRKit/Sources/GLMOCRKit"
ENGINE = f"{KIT}/GLMOCREngine.swift"
SLOT = f"{KIT}/ModelSlot.swift"
CALLERS = [f"{KIT}/QwenChat.swift", f"{KIT}/OvisOCR2.swift", f"{KIT}/TermExtractor.swift"]

# P-27 (AV-BOUCLES-02, validé par NOxygen59 le 13/12/2026) : pénalité de répétition et refus d'un texte coupé, pour la relance
# d'une page en boucle seulement ; par défaut, génération inchangée. Chaque ajout est inversé, présent exactement une fois.
ANTI_LOOP = [
    ("/// Relance d'une page en boucle : texte arrêté par la limite de longueur, donc coupé.\npublic struct TruncatedOutput: Error {}\n\n/// Réglages de génération. `antiLoop` (PLAN-OVIS-BOUCLES-001, DEC-03) : pénalité de répétition, sur la relance d'une page\n/// en boucle seulement ; sans hasard ni pénalité, le modèle referait la même boucle. 64 jetons : le plus long bloc que\n/// `RepetitionDetector` cherche (60 caractères).\nprivate func generation(maxTokens: Int, antiLoop: Bool) -> GenerateParameters {\n    antiLoop ? GenerateParameters(maxTokens: maxTokens, temperature: 0, repetitionPenalty: 1.1, repetitionContextSize: 64)\n        : GenerateParameters(maxTokens: maxTokens, temperature: 0)\n}\n\n",
     ''),
    ('maxTokens: Int = 4096, antiLoop: Bool = false) async throws -> String {\n        guard',
     'maxTokens: Int = 4096) async throws -> String {\n        guard'),
    ('generation(maxTokens: maxTokens, antiLoop: antiLoop), context',
     'GenerateParameters(maxTokens: maxTokens, temperature: 0), context'),
    ('generation(maxTokens: budget, antiLoop: antiLoop), context',
     'GenerateParameters(maxTokens: budget, temperature: 0), context'),
    ('                if antiLoop, result.generationTokenCount >= maxTokens { throw TruncatedOutput() }\n',
     ''),
    ('                if antiLoop, result.generationTokenCount >= budget { throw TruncatedOutput() }\n',
     ''),
    ('maxTokens: Int = 4096, antiLoop: Bool = false) async throws -> String {\n        try await base.read(input, maxTokens: maxTokens, antiLoop: antiLoop)\n    }\n',
     'maxTokens: Int = 4096) async throws -> String { try await base.read(input, maxTokens: maxTokens) }\n'),
    ('maxTokens: Int? = nil,\n                          antiLoop: Bool = false) async',
     'maxTokens: Int? = nil) async'),
]

# Revue des dangers du 17/12/2026 (A2) : une lecture vide ou coupée ne remplace pas celle de la page. `replacing` est faux par
# défaut : génération et appels existants inchangés. Chaque ajout est inversé, présent exactement une fois.
REPLACING = [
    ('/// Texte vide, coupé par la limite de longueur ou auquel il manque des lignes : jamais gardé à la place d\'un texte existant.\npublic struct TruncatedOutput: LocalizedError {\n    public init() {}\n    public var errorDescription: String? { String(localized: "Texte incomplet : rien n\'a été remplacé.", bundle: .main) }\n}\n\n',
     "/// Relance d'une page en boucle : texte arrêté par la limite de longueur, donc coupé.\npublic struct TruncatedOutput: Error {}\n\n"),
    ('    /// `replacing` : la page a déjà une lecture, une nouvelle vide ou coupée est refusée.\n',
     ''),
    ('maxTokens: Int = 4096, antiLoop: Bool = false, replacing: Bool = false) async throws -> String {\n        guard',
     'maxTokens: Int = 4096, antiLoop: Bool = false) async throws -> String {\n        guard'),
    ('                return try Self.checked(result.output, cut: result.generationTokenCount >= maxTokens, antiLoop: antiLoop, replacing: replacing)\n',
     '                if antiLoop, result.generationTokenCount >= maxTokens { throw TruncatedOutput() }\n                return result.output\n'),
    ("    static func checked(_ text: String, cut: Bool, antiLoop: Bool, replacing: Bool) throws -> String {\n        if cut, antiLoop || replacing { throw TruncatedOutput() }\n        // Arrêtée par l'utilisateur, la lecture peut être vide aussi : l'appelant la jette, ce n'est pas une panne.\n        if replacing, !Task.isCancelled, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw TruncatedOutput() }\n        return text\n    }\n\n",
     ''),
    ('maxTokens: Int = 4096, antiLoop: Bool = false, replacing: Bool = false) async throws -> String {\n        try await base.read(input, maxTokens: maxTokens, antiLoop: antiLoop, replacing: replacing)',
     'maxTokens: Int = 4096, antiLoop: Bool = false) async throws -> String {\n        try await base.read(input, maxTokens: maxTokens, antiLoop: antiLoop)'),
]

# Amendement du 13/12/2026 (revue Codex P-29 E2, B1) : `QwenChat.stop()` attend la fin du calcul avant de rendre le modèle.
# Seules ces lignes changent ; sans elles, le fichier est celui de la base.
CHAT_STOP = [
    ("import ReaderCore\nimport os\n", "import ReaderCore\n"),
    ("    /// Dernière réponse demandée : elle tient la session, donc le modèle, jusqu'à sa fin, même annulée.\n"
     "    private var producing: (task: Task<Void, Never>, stopped: OSAllocatedUnfairLock<Bool>)?\n", ""),
    ("            let stopped = OSAllocatedUnfairLock(initialState: false)\n            let previous = producing?.task\n", ""),
    ("                // Une réponse à la fois : attendre la dernière suffit alors pour les avoir toutes attendues.\n"
     "                await previous?.value\n", ""),
    ("                do {\n                    if stopped.withLock({ $0 }) { throw CancellationError() }\n", "                do {\n"),
    ("                            // Jamais `task.cancel()` : avant le premier morceau, la tâche de MLX ne tient pas encore la\n"
     "                            // session et survivrait à `synchronize()`, modèle en main. Un morceau reçu prouve qu'elle la tient.\n"
     "                            if stopped.withLock({ $0 }) { throw CancellationError() }\n",
     "                            try Task.checkCancellation()\n"),
    ("            producing = (task, stopped)\n            continuation.onTermination = { _ in stopped.withLock { $0 = true } }",
     "            continuation.onTermination = { _ in task.cancel() }"),
    (", une fois le calcul en cours vraiment fini.", "."),
    ("        producing?.stopped.withLock { $0 = true }\n        await producing?.task.value\n        producing = nil\n"
     "        // MLX calcule dans sa propre tâche, qui finit un peu après l'annulation.\n"
     "        await session?.synchronize()\n", ""),
]

# Recette 1.7.0 (14/12/2026, demandes R-2 à R-4 de NOxygen59) : réflexion changée sans recharger le modèle, place en plus pour
# elle, et fin par longueur maximale signalée. Chaque ajout est inversé, présent exactement une fois, avant `CHAT_STOP`.
CHAT_THINKING = [
    ('    private var holding = false\n    private var settings = AIChatSettings()\n    /// Qwen3.5 : réflexion des prochaines questions ; changée sans recharger le modèle. Lue au départ de chaque question.\n    public var thinking = false\n',
     '    private var holding = false\n'),
    ('        self.settings = settings\n        thinking = settings.thinking\n        let past: [Chat.Message]',
     '        let past: [Chat.Message]'),
    ("    /// Réponse en morceaux, au fil de l'écriture. Une erreur MLX devient une erreur Swift (pas d'arrêt de l'app) ;\n    /// arrêtée par la longueur maximale, elle finit par `TruncatedOutput` après son dernier morceau.\n",
     "    /// Réponse en morceaux, au fil de l'écriture. Une erreur MLX devient une erreur Swift (pas d'arrêt de l'app).\n"),
    ('            let previous = producing?.task\n            let thinks = ModelSpec.isQwen35Family(model.id) ? thinking : nil, tokens = settings.tokens(thinking: thinks == true)\n',
     '            let previous = producing?.task\n'),
    ('                    // Rien ne calcule plus : la session peut changer de réglages.\n                    if let thinks { session.additionalContext = ["enable_thinking": thinks] }\n                    session.generateParameters.maxTokens = tokens\n                    var cut = false\n                    try await withError {\n                        for try await part in session.streamDetails(to: prompt) {\n',
     '                    try await withError {\n                        for try await chunk in session.streamResponse(to: prompt) {\n'),
    ('                            switch part {\n                            case .chunk(let text): continuation.yield(text)\n                            case .info(let info): if case .length = info.stopReason { cut = true }\n                            case .toolCall: break\n                            case .rejectedToolCall:\n                                throw OCRError.engineFailed(String(localized: "Réponse du modèle illisible.", bundle: .main))\n                            }\n                        }\n                    }\n                    if cut { throw TruncatedOutput() }\n',
     '                            continuation.yield(chunk)\n                        }\n                    }\n'),
]

# PLAN-FIN-KITS-001 (17/12/2026, « Oui, lance » de NOxygen59) : Qwen3-VL retiré. Le chat et le relevé de termes passent à
# Qwen3.5 ; dans `OvisOCR2.swift`, son lecteur est enlevé d'un bloc (repris ici du dernier commit qui l'avait).
KITS_BEFORE = "a962fda"
KITS = {
    "QwenChat.swift": [
        ("/// Conversation avec Qwen3.5-4B ou un modèle importé de sa famille (les modèles de lecture ne font que lire).\n",
         "/// Conversation avec Qwen3-VL-4B (le seul de nos modèles fait pour discuter ; OvisOCR2 et GLM-OCR ne font que lire).\n"),
        ("public var glossary: [(String, String)] = PageTranslator.", "public var glossary: [(String, String)] = Qwen3VLReader."),
        ("model: ModelSpec = .qwen35chat4b)", "model: ModelSpec = .qwen3vl4b)"),
        ("guard ModelSpec.isQwen35Family(", "guard model.id == ModelSpec.qwen3vl4b.id || ModelSpec.isQwen35Family("),
        ("prompt: String, glossary: [(String, String)] = PageTranslator.", "prompt: String, glossary: [(String, String)] = Qwen3VLReader."),
    ],
    "TermExtractor.swift": [
        ("/// (Qwen3.5) et la langue", "/// (Qwen3-VL ou Qwen3.5) et la langue"),
        ("[ModelSpec] = [.qwen35chat4b]", "[ModelSpec] = [.qwen3vl4b, .qwen35chat4b]"),
    ],
    "OvisOCR2.swift": [
        ("/// Langue des traductions de pages (`PageTranslator`, hors", "/// Langue des traductions de pages (Qwen3-VL, hors"),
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

# Seuls écarts admis entre les instructions de la base `cd4d082` et celles du slot (déplacement relu) : chaque bloc de la
# base est remplacé, **une fois**, par son bloc du slot. Raccords : journal, génération, motif interne, porte de reprise
# (`nil` en production), § 5 ; renommages : effets injectés (`MLX.GPU` → `effects`), champs nommés de `loading`.
REWRITES = {
    "container": [
        (['func container(directory: URL, extraEOSTokens: Set<String> = ["<|endoftext|>", "<|user|>", "<|observation|>"]) async throws -> ModelContainer {'],
         ["func container(directory: URL, extraEOSTokens: Set<String>) async throws -> Container {"]),
        (["if let loading, loading.0 == directory { return try await loading.1.value }"],
         ["if let loading, loading.dir == directory {", "loading.journal.joined()",
          "return try await loading.task.value", "}"]),
        (["loading?.1.cancel()"], ["loading?.journal.abandon(.remplace)", "loading?.task.cancel()"]),
        (["if loaded != nil { loaded = nil; MLX.GPU.clearCache() }"],
         ["if loaded != nil {", "loaded = nil", "ModelLoadJourney.released(.changement, sink: effects.sink)",
          "effects.clearCache()", "}"]),
        (["MLX.GPU.set(cacheLimit: 256 * 1024 * 1024)"],
         ["effects.prepare()", "generation += 1", "let generation = generation",
          "let journal = ModelLoadJourney(effects.sink)", "let load = effects.load"]),
        (["let task = Task {", "try await VLMModelFactory.shared.loadContainer(",
          "from: LocalOnly(), using: TransformersTokenizerLoader(),",
          "configuration: ModelConfiguration(directory: directory, extraEOSTokens: extraEOSTokens))", "}"],
         ["let task = Task { try await load(directory, extraEOSTokens) }"]),
        (["loading = (directory, task)"], ["loading = (directory, task, journal, generation)"]),
        (["let container = try await task.value",
          "guard loading?.0 == directory, !task.isCancelled else { return container }",
          "loading = nil", "loaded = (directory, container)", "return container"],
         ["let result: Result<Container, Error>",
          "do { result = .success(try await task.value) } catch { result = .failure(error) }",
          "if let gate = effects.resumeGate { await gate() }",
          "switch result {", "case .success(let container):",
          "guard loading?.generation == generation, !task.isCancelled else {", "journal.discarded()",
          "return container", "}", "loading = nil", "loaded = (directory, container)", "journal.succeeded()",
          "return container", "case .failure(let error):", "journal.failed(error)",
          "if loading?.generation == generation { loading = nil }", "throw error", "}"]),
    ],
    "acquire": [
        (["func acquire(directory: URL, extraEOSTokens: Set<String>) async throws -> ModelContainer {"],
         ["func acquire(directory: URL, extraEOSTokens: Set<String>) async throws -> Container {"]),
    ],
    "release": [
        (["MLX.GPU.clearCache()"], ["effects.clearCache()"]),
        (["idleTask = Task {", "try? await Task.sleep(for: Self.idleDelay)"],
         ["let sleep = effects.idleSleep", "idleTask = Task {", "await sleep()"]),
        (["self.unloadIfIdle()"], ["self.unloadIfIdle(motif: .inactivite)"]),
    ],
    "unloadIfIdle": [
        (["func unloadIfIdle() {"], ["func unloadIfIdle(motif: ModelLoadJourney.Release = .demande) {"]),
        (["unload()"], ["unload(motif: motif)"]),
    ],
    "unload": [
        (["func unload(directory: URL? = nil) {"],
         ["func unload(directory: URL? = nil, motif: ModelLoadJourney.Release = .demande) {"]),
        (["if let directory, loaded?.0 != directory, loading?.0 != directory { return }"],
         ["if let directory, loaded?.0 != directory, loading?.dir != directory { return }"]),
        (["loading?.1.cancel()"], ["loading?.journal.abandon(.libere)", "loading?.task.cancel()"]),
        (["loaded = nil", "MLX.GPU.clearCache()"],
         ["if loaded != nil {", "loaded = nil", "ModelLoadJourney.released(motif, sink: effects.sink)", "}",
          "effects.clearCache()"]),
    ],
}

# Façade entière, instruction par instruction (hors `using` et `read`, comparés à la base) : aucun état, aucune
# décision, aucun saut ajouté, aucune porte de reprise ; effets MLX de la base passés tels quels.
FACADE_HEAD = [
    "final class GLMModel: Sendable {",
    "static let shared = GLMModel()",
    "static let idleDelay: Duration = .seconds(45)",
    "private let slot = ModelSlot<ModelContainer>(effects: .init(",
    "load: { directory, extraEOSTokens in",
    # PLAN-VOIX-001 (19/12/2026, revue Codex) : tout chargement MLX sous la réservation commune avec la voix de l'app.
    "try await HeavyModelGate.shared.whileLoadingModel {",
    # Simulateur : pas de Metal, MLX y arrête l'app (13/12/2026) ; l'iPad garde les mêmes appels.
    "#if targetEnvironment(simulator)",
    'throw OCRError.engineFailed("L\'IA locale ne fonctionne pas au simulateur.")',
    "#else",
    # Chat et traduction : chargés par `TextModel`, sans la partie image (essai MLX du 01/01/2027).
    "let configuration = ModelConfiguration(directory: directory, extraEOSTokens: extraEOSTokens)",
    "if TextModel.reads(directory) { return try await TextModel.load(configuration) }",
    "return try await VLMModelFactory.shared.loadContainer(from: LocalOnly(), using: TransformersTokenizerLoader(), configuration: configuration)",
    "#endif",
    "}",
    "},",
    "prepare: {",
    "#if !targetEnvironment(simulator)",
    "MLX.GPU.set(cacheLimit: 256 * 1024 * 1024)",
    "#endif",
    "},",
    "clearCache: {",
    "#if !targetEnvironment(simulator)",
    "MLX.GPU.clearCache()",
    "#endif",
    "},",
    "idleSleep: { try? await Task.sleep(for: GLMModel.idleDelay) },",
    "gpu: {",
    "#if targetEnvironment(simulator)",
    "(0, 0)",
    "#else",
    "(MLX.GPU.activeMemory / 1_048_576, MLX.GPU.cacheMemory / 1_048_576)",
    "#endif",
    "},",
    "sink: .app))",
    'func container(directory: URL, extraEOSTokens: Set<String> = ["<|endoftext|>", "<|user|>", "<|observation|>"]) async throws -> ModelContainer {',
    "try await slot.container(directory: directory, extraEOSTokens: extraEOSTokens)",
    "}",
]
FACADE_TAIL = [
    "func acquire(directory: URL, extraEOSTokens: Set<String>) async throws -> ModelContainer {",
    "try await slot.acquire(directory: directory, extraEOSTokens: extraEOSTokens)",
    "}",
    # UX-C (22/12/2026) : traduction d'un mot, refusée plutôt que de remplacer un modèle en service.
    "func acquireIfFree(directory: URL) async throws -> ModelContainer { try await slot.acquireIfFree(directory: directory) }",
    "func requireFree(for directory: URL) async throws { try await slot.requireFree(for: directory) }",
    "func release() async { await slot.release() }",
    "func unloadIfIdle() async { await slot.unloadIfIdle() }",
    "func status() async -> AIModelStatus { await slot.status() }",
    "func unload(directory: URL? = nil) async { await slot.unload(directory: directory) }",
]


def raw(path):
    return (ROOT / path).read_text(encoding="utf-8")


def code(path):
    return strip_swift_comments(raw(path))


def body(text, start):
    i = text.index(start)
    return text[i:text.index("\n    }\n", i)]


def lines(text):
    return [l.strip() for l in text.splitlines() if l.strip()]


def rewrite(base_lines, pairs, test, name):
    out = list(base_lines)
    for old, new in pairs:
        hits = [i for i in range(len(out) - len(old) + 1) if out[i:i + len(old)] == old]
        test.assertEqual(len(hits), 1, f"{name} : bloc de base {old[0]!r} trouvé une fois")
        if len(hits) == 1:
            out[hits[0]:hits[0] + len(old)] = new
    return out


def git_text(path, revision=BASE):
    try:
        out = subprocess.run(["git", "-C", str(ROOT), "show", f"{revision}:{path}"], capture_output=True, check=True).stdout
    except (OSError, subprocess.CalledProcessError):
        return None
    return out.decode("utf-8")


def facade(text):
    i = text.index("final class GLMModel: Sendable {")
    return text[i:text.index("\n}\n", i)]


def undone(text, changes):
    for added, former in changes:
        assert text.count(added) == 1, added
        text = text.replace(added, former)
    return text


def without_chat_stop(text):
    return undone(text, CHAT_STOP)


def before_kits(path):
    text = undone(raw(path), REPLACING if path.endswith("OvisOCR2.swift") else [])
    text = undone(text, KITS[path.rsplit("/", 1)[1]])
    if path.endswith("OvisOCR2.swift"):
        former = git_text(path, KITS_BEFORE)
        end = "/// Langue des traductions de pages ("
        removed = former[former.index("/// Qwen3-VL-4B-Instruct (Alibaba"):former.index(end)]
        assert text.count(end) == 1
        text = text.replace(end, removed + end)
    return text


class DiagnosticE4L11WiringTests(unittest.TestCase):
    def test_glmmodel_is_a_stateless_facade_forwarding_to_the_slot(self):
        text = code(ENGINE)
        self.assertNotIn("actor GLMModel", text)
        f = lines(facade(text))
        n = len(FACADE_HEAD)
        self.assertEqual(f[:n], FACADE_HEAD)
        i = f.index(FACADE_TAIL[0])
        self.assertEqual(f[i:i + len(FACADE_TAIL)], FACADE_TAIL)
        base = git_text(ENGINE)
        if base is None:
            self.skipTest("Git ou la base indisponible")
        b = lines(strip_swift_comments(base))
        # `using` (entre la tête et la queue) et `read` (après la queue) : identiques à la base.
        u0 = b.index(f[n]); self.assertEqual(f[n:i], b[u0:u0 + (i - n)], "using inchangé")
        r = f[i + len(FACADE_TAIL):]
        r0 = b.index(r[0]); self.assertEqual(r, b[r0:r0 + len(r)], "read inchangé")

    def test_slot_statements_match_base_modulo_named_rewrites(self):
        base = git_text(ENGINE)
        if base is None:
            self.skipTest("Git ou la base indisponible")
        base = strip_swift_comments(base)
        slot = code(SLOT)
        for name, (base_start, slot_start) in FUNCTIONS.items():
            expected = rewrite(lines(body(base, base_start)), REWRITES[name], self, name)
            self.assertEqual(lines(body(slot, slot_start)), expected, name)

    def test_resume_gate_absent_in_production(self):
        slot = code(SLOT)
        effects = lines(slot[slot.index("    struct Effects: Sendable {"):slot.index("\n    }\n", slot.index("    struct Effects"))])
        self.assertEqual([l for l in effects if "resumeGate" in l],
                         ["var resumeGate: (@Sendable () async -> Void)? = nil"], "défaut nil, seule déclaration")
        self.assertEqual(slot.count("resumeGate"), 2, "déclaration et unique lecture")
        self.assertNotIn("resumeGate", code(ENGINE), "la façade n'en passe pas")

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
            changes = {"QwenChat.swift": CHAT_THINKING + CHAT_STOP, "OvisOCR2.swift": ANTI_LOOP}.get(path.rsplit("/", 1)[1], [])
            self.assertEqual(undone(before_kits(path), changes), base, path)
        # La promesse « aucun fichier App » porte sur le lot L11, pas sur les lots qui le suivent.
        out = subprocess.run(["git", "-C", str(ROOT), "diff", "--name-only", BASE, DELIVERED, "--", "App"],
                             capture_output=True, text=True)
        if out.returncode != 0:
            self.skipTest("Git ou la livraison L11 indisponible")
        self.assertEqual(out.stdout.strip(), "", "aucun fichier de l'app modifié par L11")


if __name__ == "__main__":
    unittest.main()
