# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""P-2 (PLAN-TEXTE-AGRANDI-001) : le texte de l'interface suit la taille de texte d'iOS, plafonnée au premier cran
« Accessibilité », et l'interface se reconstruit quand cette taille change (après la fermeture du lecteur)."""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ATELIER = (ROOT / "App/Design/Atelier.swift").read_text(encoding="utf-8")
THEMES = (ROOT / "App/Design/Themes.swift").read_text(encoding="utf-8")
LIBRARY = (ROOT / "App/Library/LibraryView.swift").read_text(encoding="utf-8")


class DynamicTypeWiringTests(unittest.TestCase):
    def test_interface_font_is_scaled_and_capped(self):
        font = re.search(r"static func font\(.*?\n    \}", ATELIER, re.S).group(0)
        self.assertIn("scaled(size)", font)
        self.assertIn("UIFontMetrics.default.scaledValue", ATELIER)
        self.assertIn("current > .accessibilityMedium ? .accessibilityMedium : current", ATELIER)
        self.assertIn("static var mono: Font { font(13, weight: .medium, design: .monospaced) }", ATELIER)

    def test_same_cap_for_native_text_styles(self):
        design = re.search(r"func atelierFontDesign\(\).*?\n    \}", ATELIER, re.S).group(0)
        self.assertEqual(design.count("dynamicTypeSize(...DynamicTypeSize.accessibility1)"), 1)

    def test_size_change_waits_for_reader_and_sheets(self):
        self.assertIn("UIContentSizeCategory.didChangeNotification", THEMES)
        self.assertIn('"|" + Atelier.textSizeCategory.rawValue', THEMES)
        idle = re.search(r"private func applyTextSizeIfIdle\(\) \{.*?\n    \}", THEMES, re.S).group(0)
        self.assertIn("guard textSizePending || night != self.night, documentSpace == nil else { return }", idle)
        self.assertIn("guard !Self.sheetPresented, chat.documentId == nil, !chat.general, !chat.listing else {", idle)
        self.assertIn("textSizeRetry = Timer.scheduledTimer(withTimeInterval: 1, repeats: false)", idle)
        self.assertLess(idle.index("textSizeRetry?.invalidate()"), idle.index("guard textSizePending"))
        self.assertIn("rootViewController?.presentedViewController != nil", THEMES)
        self.assertIn("UIApplication.didBecomeActiveNotification", THEMES)
        show = re.search(r"func showDocument\(in space: LibrarySpace\?\) \{.*?\n    \}", THEMES, re.S).group(0)
        self.assertIn("if space == nil { applyTextSizeIfIdle() }", show)

    def test_library_header_never_truncates_buttons(self):
        header = re.search(r"private var libraryTools: some View \{.*?// MARK: Accueil illustré", LIBRARY, re.S).group(0)
        self.assertIn("ViewThatFits(in: .horizontal)", header)
        self.assertIn("NewLayoutIconButton(icon: icon, label: title", header)
        self.assertIn(".fixedSize() // jamais « Impo… »", header)


if __name__ == "__main__":
    unittest.main()
