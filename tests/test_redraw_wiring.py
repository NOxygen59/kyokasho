# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59

"""Ce qui rendait l'app lente (mesures du 29/12/2026) : tout l'accueil redessiné, même caché, à chaque réglage écrit et à chaque mesure
du moniteur. Ces gardes empêchent le retour des deux causes ; la règle du réglage est éprouvée dans `StoredSettingTests`."""

from pathlib import Path
import re
import unittest

APP = Path(__file__).resolve().parents[1] / "App"


def code(path):
    return (APP / path).read_text(encoding="utf-8")


class RedrawWiringTests(unittest.TestCase):
    def test_settings_use_the_app_wrapper(self):
        # Le type de l'app porte le nom de celui de SwiftUI : dans ce module, c'est lui que Swift prend.
        self.assertRegex(code("Design/AppStorage.swift"), r"@propertyWrapper\nstruct AppStorage<Value>: DynamicProperty")
        for path in APP.rglob("*.swift"):
            self.assertIsNone(re.search(r"SwiftUI(\.|::)AppStorage", path.read_text(encoding="utf-8")), path.name)

    def test_only_the_numbers_follow_the_monitor(self):
        text = code("Reader/ResourceMonitor.swift")
        panel = text[text.index("struct ResourceMonitorPanel"):]
        panel = panel[:panel.index("\n}\n")]
        self.assertNotRegex(panel, r"@ObservedObject[^\n]*ResourceMonitor")

    def test_window_closes_even_when_swiftui_forgets_to_say_so(self):
        text = code("Design/AppLayers.swift")
        self.assertIn("if !closer.isShown { closed() }", text)
        self.assertIn("guard closer.isOwed else { return }", text)

    def test_home_windows_stay_off_the_page(self):
        # Une fenêtre enchaînée sur la page fait recalculer toute sa mise en page, même fermée.
        text = code("Library/LibraryView.swift")
        screen = text[text.index("private var screen: some View"):text.index("private var homeWindows: some View")]
        self.assertIn(".background { homeWindows }", screen)
        self.assertIn(".background { bookWindows }", screen)
        self.assertNotRegex(screen, r"\.app(Sheet|Alert|Screen|Confirmation|Popover)\(")


if __name__ == "__main__":
    unittest.main()
