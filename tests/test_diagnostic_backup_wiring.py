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

# Lignes de code exactes de `LibraryBackupHousekeeping.swift` (commentaires exclus) : toute dérive — erreur fabriquée,
# nouvelle émission, branche ajoutée à la rotation — fait échouer la garde ; une évolution voulue met cette liste à jour.
HOUSEKEEPING_CODE = [
    "import DiagnosticKit",
    "import Foundation",
    "import GRDB",
    "public enum LibraryBackupHousekeeping {",
    "public typealias Report = (DiagnosticEvent) -> Void",
    "public static let emitToCenter: Report = { DiagnosticCenter.shared.emit(.erreur, $0) }",
    "static func fallback(_ step: StaticString, _ error: Error, filter: DiagnosticOnceFilter?, report: Report) {",
    "let event = DiagnosticEvent.fallback(step, zone: .sauvegarde, error: error, ref: nil)",
    "if let filter, !filter.admit(step, event.cause) { return }",
    "report(event)",
    "}",
    "public static func resolveFolder(bookmark data: Data,",
    "resolve: (Data, inout Bool) throws -> URL = { data, stale in",
    "try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)",
    "},",
    "makeBookmark: (URL) throws -> Data = { try $0.bookmarkData() },",
    "store: (Data) -> Void,",
    "filter: DiagnosticOnceFilter = .shared,",
    "report: Report = emitToCenter) -> URL? {",
    "var stale = false",
    "let url: URL",
    "do { url = try resolve(data, &stale) } catch {",
    "fallback(\"sauvegarde_signet_illisible\", error, filter: filter, report: report)",
    "return nil",
    "}",
    "if stale {",
    "do { store(try makeBookmark(url)) } catch {",
    "fallback(\"sauvegarde_signet_non_rafraichi\", error, filter: filter, report: report)",
    "}",
    "}",
    "return url",
    "}",
    "public static func count(_ writer: any DatabaseWriter, table: String, report: Report = emitToCenter) -> Int {",
    "do { return try writer.read { try Int.fetchOne($0, sql: \"SELECT COUNT(*) FROM \\(table)\") } ?? 0 } catch {",
    "fallback(\"sauvegarde_comptage\", error, filter: nil, report: report)",
    "return 0",
    "}",
    "}",
    "public static func modelNames(in folder: URL,",
    "list: (String) throws -> [String] = { try FileManager.default.contentsOfDirectory(atPath: $0) },",
    "report: Report = emitToCenter) -> [String] {",
    "let names: [String]",
    "do { names = try list(folder.path) } catch {",
    "if !DiagnosticFileError.isMissing(error) { fallback(\"sauvegarde_liste_modeles\", error, filter: nil, report: report) }",
    "names = []",
    "}",
    "return names.filter { !$0.hasPrefix(\".\") }.sorted()",
    "}",
    "public static func removeTemporary(_ url: URL, step: StaticString,",
    "remove: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) },",
    "report: Report = emitToCenter) {",
    "do { try remove(url) } catch {",
    "if !DiagnosticFileError.isMissing(error) { fallback(step, error, filter: nil, report: report) }",
    "}",
    "}",
    "public static func rotate(in folder: URL, keep: Int, report: Report = emitToCenter) -> Int {",
    "do { return try LibraryBackup.rotate(in: folder, keep: keep).count } catch {",
    "fallback(\"sauvegarde_rotation\", error, filter: nil, report: report)",
    "return 0",
    "}",
    "}",
    "}"
]

CONFIRM_CODE = [
    "_ model: AppModel, _ prepared: Prepared) async throws -> Result {",
    "let staging = LibraryRestore.stagingURL(support: support, id: prepared.id)",
    "do {",
    "guard folder != nil else { throw fail(String(localized: \"Choisis d'abord un dossier de sauvegarde : la copie de sécurité y sera écrite.\")) }",
    "let safety = try await backup(model)",
    "_ = try LibraryRestore.writeMarker(support: support, id: prepared.id, backupName: prepared.name)",
    "Diagnostics.log(\"sauvegarde : restauration prête, copie de sécurité faite\", \"sauvegarde\")",
    "return safety",
    "} catch {",
    "LibraryBackupHousekeeping.removeTemporary(staging, step: \"restauration_preparation_non_effacee_confirmation\")",
    "throw error",
    "}"
]

SOURCE_CODE = [
    "_ model: AppModel, work: URL) throws -> LibraryBackup.Source {",
    "var databases: [(path: String, writer: any DatabaseWriter)] = [(\"kyokasho/kyokasho.sqlite\", model.database.writer),",
    "(\"kyokasho/Review/review.sqlite\", model.review.store.writer)]",
    "if let dictionaries = model.dictionary.database {",
    "databases.append((\"kyokasho/Dictionaries/dictionaries.sqlite\", dictionaries.writer))",
    "}",
    "func count(_ writer: any DatabaseWriter, _ table: String) -> Int { LibraryBackupHousekeeping.count(writer, table: table) }",
    "let models = LibraryBackupHousekeeping.modelNames(in: kyokasho.appendingPathComponent(\"Models\"))",
    "return LibraryBackup.Source(",
    "databases: databases,",
    "folders: [(\"kyokasho\", kyokasho), (\"analysis\", DocumentAnalysisService.folder)],",
    "files: [(\"support/definition-translations.json\", support.appendingPathComponent(\"definition-translations.json\")),",
    "(\"preferences.plist\", try preferencesFile(in: work))],",
    "counts: [\"documents\": count(model.database.writer, \"document\"), \"notes\": count(model.database.writer, \"pageComment\"),",
    "\"cartes\": count(model.review.store.writer, \"card\")],",
    "models: models,",
    "excluded: [\"kyokasho/Models\", \"kyokasho/page-shift.json\"])"
]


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


def strip_comments_and_strings(text):
    """Source sans commentaires ni contenu de chaînes littérales (les interpolations `\\( … )` sont gardées)."""
    out, i, n = [], 0, len(text)
    while i < n:
        if text.startswith("//", i):
            i = text.find("\n", i) if text.find("\n", i) != -1 else n
        elif text.startswith("/*", i):
            i = text.find("*/", i) + 2
            out.append(" ")
        elif text[i] == '"':
            i += 1
            while i < n and text[i] != '"':
                if text.startswith("\\(", i):  # interpolation : gardée, parenthèses équilibrées
                    depth, j = 0, i + 1
                    while True:
                        depth += {"(": 1, ")": -1}.get(text[j], 0)
                        j += 1
                        if depth == 0:
                            break
                    out.append(" " + text[i + 1:j] + " ")
                    i = j
                elif text[i] == "\\":
                    i += 2
                else:
                    i += 1
            i += 1
            out.append('""')
        else:
            out.append(text[i])
            i += 1
    return "".join(out)


ALLOWED_DIAGNOSTICS = re.compile(r"\bDiagnostics\.(log|error|write|describe)\(")


def indirect_diagnostics_uses(text):
    """Emplois du symbole `Diagnostics` qui ne sont pas un appel direct à un membre autorisé (alias de type,
    référence de membre, `Diagnostics.self`…), hors commentaires et chaînes."""
    code_only = strip_comments_and_strings(text)
    bad = []
    for match in re.finditer(r"\bDiagnostics\b", code_only):
        if not ALLOWED_DIAGNOSTICS.match(code_only, match.start()):
            bad.append(code_only[max(0, match.start() - 30):match.end() + 30].replace("\n", " "))
    return bad


def unsupported_forms(text):
    """Formes que l'analyse ci-dessus ne sait pas lire exactement : refusées dans le fichier contrôlé (commentaires de
    bloc, chaînes brutes `#"…"#` et leurs interpolations `\\#(…)`, espace entre un membre de `Diagnostics` et `(`)."""
    bad = []
    if "/*" in text:
        bad.append("commentaire de bloc")
    if '#"' in text or "\\#(" in text:
        bad.append("chaîne brute")
    if re.search(r"\bDiagnostics\s*\.\s*\w+\s+\(|\bDiagnostics\s+\.", text):
        bad.append("espace dans un appel au journal")
    if '"""' in text:
        bad.append("chaîne multiligne")
    # Liste blanche des interpolations : une expression simple sur une ligne, sans commentaire ni chaîne imbriquée
    # autre qu'un littéral court (ex. `\(removed)`, `\(Diagnostics.describe(error))`, `\(folder.lastPathComponent)`).
    for inner in interpolations(text):
        # Aucune chaîne dans une interpolation, sauf `""` et un indice `["mot"]` : une parenthèse entre guillemets ne peut
        # donc pas fausser les bornes lues.
        bare = re.sub(r'\["[a-z]+"\]', "[]", inner).replace('""', "")
        if "\n" in inner or "//" in inner or "/*" in inner or not re.fullmatch(r"[\w.(), :\-\[\]?]*", bare):
            bad.append("interpolation non simple : " + inner[:40])
    return bad


def interpolations(text):
    """Contenu de chaque interpolation `\\( … )` du source (parenthèses équilibrées)."""
    found, i = [], 0
    while (i := text.find("\\(", i)) != -1:
        depth, j = 0, i + 1
        while j < len(text):
            depth += {"(": 1, ")": -1}.get(text[j], 0)
            j += 1
            if depth == 0:
                break
        found.append(text[i + 2:j - 1])
        i = j
    return found


def log_guard_failures(text):
    """Résultat combiné des gardes de journal sur un source : formes refusées, puis emplois indirects."""
    return unsupported_forms(text) + indirect_diagnostics_uses(text)


def strip_comments(text):
    """Source sans commentaires `//` ni `/* */`, chaînes intactes (les formes non lisibles sont refusées à part)."""
    out, i, n, in_string = [], 0, len(text), False
    while i < n:
        ch = text[i]
        if in_string:
            out.append(ch)
            if ch == "\\" and i + 1 < n:
                out.append(text[i + 1])
                i += 2
                continue
            if ch == '"':
                in_string = False
            i += 1
        elif text.startswith("//", i):
            end = text.find("\n", i)
            i = n if end == -1 else end
        elif text.startswith("/*", i):
            end = text.find("*/", i)
            i = n if end == -1 else end + 2
            out.append(" ")
        else:
            if ch == '"':
                in_string = True
            out.append(ch)
            i += 1
    return "".join(out)


def log_inventory(text):
    """Une seule lecture du code : appels au journal hors commentaires (y compris entre parenthèses), sans les
    `describe` imbriqués ; plus le nombre total de mentions du symbole `Diagnostics` dans le code."""
    code_text = strip_comments(text)
    every = calls(code_text, r"\bDiagnostics\.\w+\(")
    mentions = len(re.findall(r"\bDiagnostics\b", strip_comments_and_strings(text)))
    return [c for c in every if not c.startswith("Diagnostics.describe(")], len(every), mentions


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
        found, every, mentions = log_inventory(self.app)
        self.assertEqual(sorted(found), sorted(allowed))
        self.assertEqual(every, mentions, "chaque mention de Diagnostics dans le code est un appel inventorié")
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

    def test_housekeeping_file_is_frozen_line_by_line(self):
        self.assertEqual(code(self.kit), HOUSEKEEPING_CODE)

    def test_confirm_block_and_manifest_reads_are_exact(self):
        self.assertEqual(code(between(self.app, "static func confirmRestore(", "\n    }\n")), CONFIRM_CODE)
        self.assertEqual(code(between(self.app, "static func source(", "\n    }\n")), SOURCE_CODE)

    def test_staging_and_marker_urls_are_distinct_children_of_support(self):
        restore = source("Packages/KyokashoKit/Sources/ReaderCore/LibraryRestore.swift")
        self.assertIn('public static func markerURL(support: URL) -> URL { support.appendingPathComponent("restore-pending.json") }', restore)
        self.assertIn('public static func stagingURL(support: URL, id: String) -> URL {\n'
                      '        support.appendingPathComponent("RestoreStaging", isDirectory: true).appendingPathComponent(id, isDirectory: true)\n'
                      '    }', restore)

    def test_no_indirect_reference_to_the_log(self):
        self.assertEqual(log_guard_failures(self.app), [], "toute mention de Diagnostics est un appel direct autorisé")
        self.assertNotIn("DiagnosticCenter", strip_comments_and_strings(self.app))

    def test_indirect_use_detector_catches_aliases(self):
        """Témoins négatifs synthétiques : alias de type, référence de membre, `.self`, interpolation."""
        for snippet in ("typealias Journal = Diagnostics\nJournal.error(url.path)",
                        "let write = Diagnostics.error\nwrite(url.path)",
                        "let kind = Diagnostics.self",
                        'Diagnostics.log("\\(Diagnostics.self)")'):
            self.assertNotEqual(log_guard_failures(snippet), [], snippet)
        for snippet in ('Diagnostics.log("ok", "sauvegarde")', '// Diagnostics est cité ici\nlet a = 1',
                        'let s = "Diagnostics.error ici"', 'Diagnostics.error("x : \\(Diagnostics.describe(error))", "sauvegarde")'):
            self.assertEqual(log_guard_failures(snippet), [], snippet)

    def test_combined_guards_reject_forms_the_inventory_cannot_see(self):
        """Appel hors liste caché par un commentaire de bloc, référence dans une chaîne brute, espace avant `(`."""
        for snippet in ("Diagnostics.error/**/(url.path)",
                        'let s = #"\\#(Diagnostics.self)"#',
                        "Diagnostics.error (url.path)",
                        "Diagnostics .error(url.path)"):
            self.assertNotEqual(log_guard_failures(snippet), [], snippet)
            # Et la liste fermée ne l'aurait pas vu : c'est bien le refus explicite qui le bloque.


    def test_comment_inside_an_interpolation_cannot_stand_for_a_required_call(self):
        target = 'Diagnostics.write("restauration terminée", level: .info, area: "sauvegarde", sync: true)'
        hidden = self.app.replace(target, 'let _ = """\n\\(// ' + target + '\n0)\n"""', 1)
        self.assertNotEqual(log_guard_failures(hidden), [], "forme refusée")
        one_line = self.app.replace(target, 'let _ = "\\(/* ' + target + ' */ 0)"', 1)
        self.assertNotEqual(log_guard_failures(one_line), [])
        self.assertEqual(log_guard_failures(self.app), [], "les interpolations actuelles restent acceptées")
        quoted = self.app.replace(target, 'Diagnostics.log("Exemple : \\(String(")"))", "sauvegarde")', 1)
        self.assertNotEqual(log_guard_failures(quoted), [], "chaîne avec parenthèse dans une interpolation : refusée")

    def test_inventory_sees_parenthesised_calls_and_ignores_commented_ones(self):
        """Témoins synthétiques sur une copie du fichier : appel supplémentaire entre parenthèses, appel obligatoire mis
        en commentaire ; les deux changent l'inventaire, donc la comparaison à la liste fermée échoue."""
        reference, _, _ = log_inventory(self.app)
        extra = self.app.replace("    static func setFolder(_ url: URL) throws {\n",
                                 '    static func setFolder(_ url: URL) throws {\n        (Diagnostics.error("hors liste"))\n', 1)
        found, every, mentions = log_inventory(extra)
        self.assertIn('Diagnostics.error("hors liste")', found)
        self.assertNotEqual(sorted(found), sorted(reference))
        self.assertEqual(every, mentions)
        target = 'Diagnostics.write("restauration terminée", level: .info, area: "sauvegarde", sync: true)'
        self.assertIn(target, self.app)
        commented = self.app.replace(target, "// " + target, 1)
        found, every, mentions = log_inventory(commented)
        self.assertNotIn(target, found, "un appel mis en commentaire ne compte pas")
        self.assertNotEqual(sorted(found), sorted(reference))


if __name__ == "__main__":
    unittest.main()
