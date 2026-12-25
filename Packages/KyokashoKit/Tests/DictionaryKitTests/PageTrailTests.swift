// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import XCTest
@testable import DictionaryKit

/// Retour à l'endroit quitté dans une fiche.
final class PageTrailTests: XCTestCase {
    func testBackFindsTheSamePageAndANewWordIsAnotherOne() {
        var trail = PageTrail()
        trail.follow(depth: 1)
        let first = trail.current
        trail.follow(depth: 2)
        let second = trail.current
        trail.follow(depth: 2)   // résultats arrivés à la place du chargement
        XCTAssertEqual(trail.current, second)
        trail.follow(depth: 1)
        XCTAssertEqual(trail.current, first)
        trail.follow(depth: 2)
        XCTAssertNotEqual(trail.current, second, "autre mot, même profondeur")
        trail.follow(depth: 4)
        trail.follow(depth: 1)   // retour direct au premier mot
        XCTAssertEqual(trail.current, first)
        trail.follow(depth: 0)   // mot suivant survolé : la pile est vidée puis remplie
        trail.follow(depth: 1)
        XCTAssertFalse([first, second].contains(trail.current))
    }

    func testPositionIsGivenBackOnceAndSurvivesAQuickReturn() {
        var scroll = PageScroll()
        scroll.show(1, leavingAt: 0)
        XCTAssertNil(scroll.loaded(), "un nouveau mot s'ouvre en haut")
        scroll.show(1, leavingAt: 50)
        scroll.show(2, leavingAt: 300)
        XCTAssertNil(scroll.loaded())
        scroll.show(1, leavingAt: 40)
        // Repartie avant la fin du chargement : la vue est encore en haut, 300 reste la bonne position.
        scroll.show(3, leavingAt: 0)
        XCTAssertNil(scroll.loaded())
        XCTAssertTrue(scroll.show(1, leavingAt: 0), "page déjà vue")
        XCTAssertFalse(scroll.show(1, leavingAt: 0))
        XCTAssertEqual(scroll.loaded(), "window.scrollTo(0,300.0)")
        XCTAssertNil(scroll.loaded(), "un rechargement de la même page ne la déplace plus")
    }

    func testOpenedSectionsComeBackBeforeThePosition() {
        var scroll = PageScroll()
        scroll.show(1, leavingAt: 0)
        scroll.note(opened: [0, 2])
        scroll.show(2, leavingAt: 300)
        scroll.note(opened: [])
        scroll.show(1, leavingAt: 0)
        scroll.note(opened: [])   // la page rechargée annonce son état de départ
        let restore = scroll.loaded() ?? ""
        XCTAssertTrue(restore.contains("d.open=[0, 2].includes(i)"), restore)
        XCTAssertTrue(restore.hasSuffix("window.scrollTo(0,300.0)"), restore)
    }

    /// Phrases du livre arrivées pendant la lecture des exemples : la page rechargée reste où elle était.
    func testAReloadedPageKeepsItsPlace() {
        var scroll = PageScroll()
        scroll.show(1, leavingAt: 0)
        scroll.reload(2, at: 90)
        XCTAssertNil(scroll.loaded(), "une autre page n'est pas concernée")
        scroll.reload(1, at: 120)
        XCTAssertEqual(scroll.loaded(), "window.scrollTo(0,120.0)")
        XCTAssertNil(scroll.loaded())
    }
}
