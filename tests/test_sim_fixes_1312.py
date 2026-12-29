# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Défauts trouvés au simulateur le 13/12/2026 : ils ne doivent pas revenir."""
import plistlib
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "App"
SYMBOLS = Path("/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources/name_availability.plist")


def read(path):
    return (APP / path).read_text(encoding="utf-8")


def call(source, start):
    """Texte d'un modificateur, de son point jusqu'à la fin de sa parenthèse ou accolade."""
    depth = 0
    for i in range(start, len(source)):
        if source[i] in "({":
            depth += 1
        elif source[i] in ")}":
            depth -= 1
            if depth == 0:
                return source[start:i + 1]
    return source[start:]


class SimulatorFixes(unittest.TestCase):
    def test_bars_and_windows_edges_let_touches_through(self):
        # « Aa » et « ⋯ » du lecteur ne s'ouvraient pas : le filet de la barre prenait le toucher.
        for path in ["Design/NewLayout.swift", "Design/AppWindow.swift", "Design/Atelier.swift",
                     "Dictionary/LookupPopup.swift", "Reader/SearchCard.swift"]:
            source = read(path)
            edges = [call(source, m.start()) for m in re.finditer(r"\.overlay\b", source)]
            edges = [e for e in edges if "strokeBorder(" in e and ("hairline" in e or "Tint." in e) and "corner(6)" not in e]
            self.assertTrue(edges, path)
            for edge in edges:
                self.assertIn(".allowsHitTesting(false)", edge, path)

    @unittest.skipUnless(SYMBOLS.exists(), "catalogue des symboles d'Apple absent")
    def test_every_system_symbol_exists_on_ios_16(self):
        # `doc.badge.minus` n'existe pas ; trois autres sont d'iOS 17, donc invisibles sur l'iPad (16.6.1).
        data = plistlib.loads(SYMBOLS.read_bytes())
        names, years = data["symbols"], data["year_to_release"]
        bad = []
        for path in APP.rglob("*.swift"):
            for m in re.finditer(r"system(?:Name|Image):([^,)\n]*)", path.read_text(encoding="utf-8")):
                for name in re.findall(r'"([a-z0-9.]+)"', m.group(1)):
                    release = years[names[name]]["iOS"] if name in names else None
                    if release is None or tuple(map(int, release.split("."))) > (16, 0):
                        bad.append(f"{path.name}: {name} ({release})")
        self.assertEqual(bad, [])

    def test_swipe_delete_is_red(self):
        # L'accent de l'app remplaçait le rouge du rôle : « Supprimer » et « Renommer » étaient du même vert.
        for path in APP.rglob("*.swift"):
            source = path.read_text(encoding="utf-8")
            for m in re.finditer(r"\.swipeActions\b", source):
                for line in call(source, m.start()).splitlines():
                    if "role: .destructive" in line:
                        self.assertIn(".tint(.red)", line, path.name)

    def test_drawing_palette_cannot_cover_done(self):
        # La palette d'iOS s'ouvre en bas : la barre d'Annoter (« Terminé ») est sous la barre du haut.
        chrome = read("Reader/ReaderScreen.swift")
        chrome = chrome[chrome.index("private func newChrome("):chrome.index("private func newActionsCapsule(")]
        self.assertLess(chrome.index("annotationBar(width: barWidth)"), chrome.index("PageFilmstrip(reader: reader)"))
        # Moniteur affiché : la barre d'Annoter passe dessous, pas derrière (14/12/2026).
        self.assertIn(".frame(height: annotationToolsShown && capabilities.annotations ? nil : 56, alignment: .top)", chrome)

    def test_highlight_starts_where_the_finger_landed(self):
        highlight = read("Reader/ReaderController+OCRHighlight.swift")
        self.assertIn("let start = ocrHighlightTouchDown", highlight)
        self.assertNotIn("gesture.translation(", highlight)
        self.assertIn("ocrHighlightTouchDown = touch.location(in: pdfView)", read("Reader/ReaderController.swift"))

    def test_search_card_leaves_the_panel_free(self):
        self.assertIn("trailingPanel: panelOnLeft ? 0 : reservesSide ?", read("Reader/ReaderScreen.swift"))
        self.assertIn(".padding(.trailing, right)", read("Reader/SearchCard.swift"))

    def test_chat_errors_stay_out_of_the_scroll(self):
        view = read("Settings/AIModelViews.swift")
        self.assertLess(view.index('.coordinateSpace(name: "chat-scroll")'), view.index("if let error { Text(error) }"))
        self.assertIn("fieldFocused = false\n            showSettings = true", view)

    def test_library_top_is_not_restored_to_first_card(self):
        self.assertIn("if let grid = frames[Self.gridPosition], grid.minY > -1 {\n"
                      "                                    scrollAnchors[displayedSpace] = nil", read("Library/LibraryView.swift"))

    def test_context_menus_follow_the_theme(self):
        themes = read("Design/Themes.swift")
        refresh = themes[themes.index("private func refreshEffectiveTheme()"):themes.index("private func styleWindows()")]
        self.assertIn("        styleWindows()\n", refresh)
        self.assertIn("UIWindow.didBecomeKeyNotification", themes)


if __name__ == "__main__":
    unittest.main()
