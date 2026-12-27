# SPDX-License-Identifier: MIT
# Copyright (c) 2026 NOxygen59
"""Page « papier » du lecteur : ce qui, retiré, rendrait un geste ou une page faux sans casser la compilation."""

import unittest
from pathlib import Path

READER = Path(__file__).resolve().parents[1] / "App" / "Reader"


def source(name: str) -> str:
    return (READER / name).read_text(encoding="utf-8")


class PaperTurnWiringTests(unittest.TestCase):
    def test_finger_keeps_its_other_jobs(self):
        paper = source("PaperTurn.swift")
        active = paper.split("var isActive: Bool {")[1].split("\n    }")[0]
        for guard in ("turnsLikePaper", "!reader.ocrHighlightMode", "isReduceMotionEnabled", "reader.isDrawing", "drawWithFinger"):
            self.assertIn(guard, active)
        grab = paper.split("var canGrab: Bool {")[1].split("\n    }")[0]
        for guard in ("isAtFit", "selectionAnchor", "currentSelection"):
            self.assertIn(guard, grab)

    def test_only_one_gesture_turns_the_page(self):
        self.assertIn("!paper.isActive", source("ReaderController+Display.swift"))

    def test_wider_spread_is_fitted_after_a_turn(self):
        # Sans ce recalage, PDFKit fait défiler une planche 1 % trop large et la feuille ne se tourne plus.
        land = source("PaperTurn.swift").split("private func land(")[1].split("\n    }")[0]
        self.assertLess(land.index("refit()"), land.index("follow()"))

    def test_double_tap_and_highlight_give_back_the_real_page(self):
        self.assertIn("paper.cancel()", source("ReaderController+Navigation.swift"))
        self.assertIn("paper.remove()", source("ReaderController+OCRHighlight.swift"))

    def test_bar_buttons_do_not_hide_the_bar(self):
        screen = source("ReaderScreen.swift")
        arrow = screen.split("case .pageArrow(let left):")[1].split("case .openSearch")[0]
        self.assertLess(arrow.index("keepBarsForPageChange()"), arrow.index("reader.next()"))
        typed = screen.split("func goToTypedPage() {")[1].split("\n    }")[0]
        self.assertLess(typed.index("keepBarsForPageChange()"), typed.index("reader.go("))

    def test_near_miss_around_the_bar_never_reaches_the_page(self):
        screen = source("ReaderScreen.swift")
        bar = screen.split("bottomBar(width: barWidth")[1].split(".transition(")[0]
        self.assertIn("reader.bottomBarFrame = frame", bar)
        self.assertIn(".onChange(of: frame) { reader.bottomBarFrame = $0 }", bar)
        receive = source("ReaderController.swift").split("shouldReceive touch: UITouch")[1].split("\n    }")[0]
        self.assertIn("bottomBarFrame.insetBy(dx: -10, dy: -10).contains(point) { return false }", receive)
        self.assertIn("topBarFrames.values.contains(where: { $0.insetBy(dx: -10, dy: -10).contains(point) }) { return false }", receive)
        self.assertIn("tap.delegate = self", source("ReaderController+OCRHighlight.swift"))
        self.assertIn("reach: 16", screen.split("func newPageArrow(left: Bool)")[1].split("\n    }")[0])

    def test_pixel_is_read_while_its_context_is_alive(self):
        average = source("PaperTurn.swift").split("func average(")[1].split("\n    }")[0]
        self.assertLess(average.index("withExtendedLifetime(context)"), average.index("pixel[0]"))


if __name__ == "__main__":
    unittest.main()
