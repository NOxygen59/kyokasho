# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Fenêtres dessinées par l'app (`PLAN-FENETRES-MAISON-001`, maquette acceptée par NOxygen59 le 29/12/2026) : aucune
question, feuille, bulle ni menu d'iPadOS hors des deux fichiers qui les remplacent."""

import re
from pathlib import Path
import unittest

APP = Path(__file__).resolve().parents[1] / "App"
DRAWN = {"Design/AppLayers.swift", "Design/AppMenu.swift"}
SYSTEM = re.compile(r"(?<!parent)\.(?:alert|confirmationDialog|actionSheet|sheet|popover|contextMenu|fullScreenCover|"
                    r"interactiveDismissDisabled|presentationDetents|menuStyle)\b\s*[({]"
                    r"|UIAlertController|UIContextMenu|SwiftUI\.(?:Menu|Picker|DatePicker)\b")
# Ce qui reste à iPadOS : choix de fichiers et partage. Chaque `systemSheet` montre l'un des deux.
FILES_AND_SHARING = re.compile(r"DocumentPicker|ActivityShareSheet|FolderPicker")


def code(path):
    return re.sub(r"(?m)^\s*//.*$", "", path.read_text(encoding="utf-8"))


def sources():
    return {str(path.relative_to(APP)): code(path) for path in sorted(APP.rglob("*.swift"))}


class AppWindowsWiringTests(unittest.TestCase):
    def test_no_window_of_the_system_outside_the_two_files(self):
        found = {name: SYSTEM.findall(text) for name, text in sources().items() if name not in DRAWN}
        self.assertEqual({name: hits for name, hits in found.items() if hits}, {})

    def test_system_sheets_only_pick_files_or_share(self):
        seen = 0
        for name, text in sources().items():
            if name in DRAWN:
                continue
            for part in text.split(".systemSheet(")[1:]:
                seen += 1
                self.assertRegex(part[:500], FILES_AND_SHARING, name)
        self.assertGreater(seen, 0)

    def test_a_ready_file_goes_through_the_export_window(self):
        # Le fichier de mise à jour va droit à TrollStore : c'est la seule autre porte vers le partage d'iPadOS.
        direct = re.compile(r"ShareLink|ActivityShareSheet\(|UIDocumentPickerViewController\(forExporting")
        found = {name for name, text in sources().items() if direct.search(text)}
        self.assertEqual(found, {"Library/ExportWindow.swift", "Settings/AppUpdate.swift"})

    def test_a_window_hangs_on_the_view_not_in_its_background(self):
        # Dans le fond d'une ligne de liste, la fenêtre était recréée à chaque mise à jour de la page et perdait sa saisie.
        presenter = code(APP / "Design/AppLayers.swift").split("struct LayerPresenter<", 1)[1].split("\n}\n", 1)[0]
        self.assertEqual(presenter.count("fullScreenCover("), 1)
        background = presenter.split("            .background {\n", 1)[1].split("\n            }\n", 1)[0]
        self.assertNotIn("fullScreenCover(", background)

    def test_the_due_date_button_sits_below_the_calendar(self):
        # Dans une fenêtre posée en `overlay`, une page qui défile sans pile dessine ses vues l'une sur l'autre.
        pane = code(APP / "Notes/NotesView.swift").split("var duePane: some View {", 1)[1]
        self.assertRegex(pane, r"^\s*ScrollView \{\s*VStack \{\s*DatePicker\(")

    def test_screens_below_a_window_ignore_its_keyboard(self):
        self.assertIn(".appScreenRoot()", code(APP / "KyokashoApp.swift"))

    def test_only_a_pointer_opens_a_menu_by_right_click(self):
        """Essai iPad 1.9.2 : un doigt dans le lecteur ouvrait le menu du livre survolé sur l'accueil, resté dessous."""
        menu = (APP / "Design/AppMenu.swift").read_text(encoding="utf-8")
        self.assertEqual(menu.count("event.buttonMask.contains(.secondary)"), 1)
        self.assertIn("click.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]", menu)
        host = (APP / "Reader/DocumentTabsBar.swift").read_text(encoding="utf-8")
        self.assertIn("SecondaryClick.shared.cover()", host[host.index(".onAppear {"):host.index(".onDisappear {")])
        self.assertIn(".onDisappear { hideTask?.cancel(); SecondaryClick.shared.uncover() }", host)
        # Recette 1.9.3 (151) : le clic droit ouvrait aussi le livre, sous son menu.
        clicked = menu.split("@objc private func clicked() {", 1)[1].split("\n    }\n", 1)[0]
        self.assertRegex(clicked, r"guard let hovered, hovered.id != covered else \{ return \}\s+TouchCanceller.cancel\(\)\s+hovered.open\(\)")

    def test_the_lookup_page_keeps_its_own_touches(self):
        """Recette 1.9.3 (151) : le bas des pastilles de source, au-dessus de la page web, ne répondait pas."""
        popup = code(APP / "Dictionary/LookupPopup.swift")
        self.assertRegex(popup, r"handle\(message\)\s+\}\s+\.contentShape\(Rectangle\(\)\)")

    def test_theme_settings_do_not_rely_on_the_environment(self):
        """Plantage iPad 1.9.2 (iOS 16.6.1) : `ThemeManager` absent de l'environnement dans `ThemeAppearancePicker`."""
        for name in ("Design/ThemeNight.swift", "Design/Themes.swift"):
            text = (APP / name).read_text(encoding="utf-8")
            self.assertNotIn("@EnvironmentObject private var themes", text, name)
            self.assertIn("@ObservedObject private var themes: ThemeManager = ThemeManager.shared", text, name)

    def test_late_actions_do_not_land_on_another_book(self):
        """Relecture Codex du 31/12/2026 : une demande faite juste avant d'ouvrir un livre arrivait quand même."""
        library = (APP / "Library/LibraryView.swift").read_text(encoding="utf-8")
        after = library.split("private func afterMenu(", 1)[1].split("\n    }\n", 1)[0]
        self.assertIn("if model.openDocumentId == nil, model.openRequestSerial == serial { action() }", after)
        self.assertNotIn("asyncAfter", library.split("private func menu(for document: LibraryDocument)", 1)[1].split("private func shelfPicker", 1)[0])
        reader = (APP / "Reader/ReaderController.swift").read_text(encoding="utf-8")
        self.assertIn("if let placing = placingAnchorFor, openNote?.id != placing.id { placingAnchorFor = nil }", reader)

    def test_a_note_open_twice_keeps_every_word(self):
        """Une note se modifie dans sa fenêtre et dans le panneau : la frappe de l'une ne remet pas l'ancien texte de l'autre."""
        panel, window = (APP / "Study/StudyPanel.swift").read_text(encoding="utf-8"), (APP / "Reader/NoteWindow.swift").read_text(encoding="utf-8")
        self.assertIn("{ [editedBody] body in if let body, editText == editedBody { editText = body } }", panel)
        self.assertIn("if let id, id == editingID, let note = reader.notes.first(where: { $0.id == id }) { saveEdit(note) }", panel)
        start = panel.split("private func startEdit(", 1)[1].split("\n    }\n", 1)[0]
        self.assertLess(start.index("{ saveEdit(other) }"), start.index("editText = comment.body"))
        self.assertIn("if reader.openNote?.id == comment.id { reader.openNote = nil }", start)
        self.assertIn("context.coordinator.show(note.body)", window)
        self.assertIn("guard pendingText == nil, let textView, textView.markedTextRange == nil, textView.text != body else { return }", window)

    def test_closing_the_settings_does_not_cut_a_chat_for_a_text_size(self):
        themes, library = (APP / "Design/Themes.swift").read_text(encoding="utf-8"), (APP / "Library/LibraryView.swift").read_text(encoding="utf-8")
        self.assertIn("onDismiss: { themes.settingsClosed() }", library)
        self.assertIn("if appliedChoice == choice { applyTextSizeIfIdle() } else { applyAppearance() }", themes)
        self.assertNotIn("textSizeCategory", themes.split("private var choice: String {", 1)[1].split("\n    }\n", 1)[0])


if __name__ == "__main__":
    unittest.main()
