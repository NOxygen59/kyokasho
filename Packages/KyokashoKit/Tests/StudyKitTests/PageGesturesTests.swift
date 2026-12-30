import XCTest
@testable import StudyKit

/// « Ma base » ne perd rien : toutes les suites courtes de gestes sur un petit livre. Retirer, remettre, tourner (la lecture de la
/// page s'efface), relire, avec ou sans passage par Étudier entre deux.
final class PageGesturesTests: XCTestCase {
    private struct Page {
        let uid: Int, isTitle: Bool, lesson: Int, isBlank: Bool
        var version = 0, isTwin = false
        /// Les pages blanches ont toutes le même texte, les pages jumelles aussi.
        var print: String { isBlank ? "blanche" : isTwin ? "jumelle \(version)" : "page \(uid) \(version)" }
        var texts: [String] { isBlank ? [] : ["\(isTwin ? "?" : "\(uid)") a \(version)", "\(isTwin ? "?" : "\(uid)") b \(version)"] }
    }

    /// Ce que le lecteur de l'app tire du document : une page sans titre suit la leçon lue avant elle.
    private func read(_ document: [Page], unread: Set<Int>) -> StudyBook {
        var lessons: [StudyLesson] = [], sentences: [StudySentence] = [], pages: [Int: String] = [:]
        for (position, page) in document.enumerated() where !unread.contains(page.uid) {
            pages[position] = page.print
            if page.isTitle { lessons.append(StudyLesson(id: "L\(page.uid)", number: 1, title: "L\(page.uid)", reading: "", page: position, meaning: "", forms: [], notes: [])) }
            guard let lesson = lessons.last?.id else { continue }
            for text in page.texts {
                sentences.append(StudySentence(id: "\(lesson)#\(sentences.filter { $0.lesson == lesson }.count + 1)", lesson: lesson, page: position, ja: text, reading: "", translation: "\(page.uid)", state: .sure))
            }
        }
        var book = StudyBook(id: "livre", title: "T", level: "N5", layout: lessons.isEmpty ? nil : "x", version: StudyBook.readerVersion, hasWords: true, pages: pages, lessons: lessons, sentences: sentences)
        book.count = document.count
        return book
    }

    func testNoGestureLosesASentence() {
        check(size: 4, gestures: 3)
        check(size: 3, gestures: 4)
    }

    private func check(size: Int, gestures: Int) {
        var failures: [String: [String]] = [:], states = 0, known: Set<Int> = []

        func check(_ book: StudyBook, _ full: [Page], _ document: [Page], _ unread: Set<Int>, isControlled: Bool, _ trail: String) {
            states += 1
            let texts = book.sentences.map(\.ja), uids = Set(book.sentences.map { Int($0.translation)! })
            func fail(_ message: String) { failures[message, default: []].append(trail) }
            if !uids.isSuperset(of: known) { fail("phrase perdue") }
            if Set(book.sentences.map { "\($0.translation) \($0.ja)" }).count != texts.count { fail("phrase en double") }
            // Relue autrement à côté d'une page retirée, une leçon peut rester en deux versions, sous deux noms.
            let titles = Dictionary(book.lessons.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in fail("leçons au même nom"); return first })
            if Set(titles.values) != Set(full.filter(\.isTitle).map { "L\($0.uid)" }) { fail("leçon perdue ou en trop") }
            // Une page partie, puis revenue avec un autre texte, peut garder l'ancien.
            if !isControlled, document.count == size, unread.isEmpty, !trail.contains("retirer"), Set(texts) != Set(full.flatMap(\.texts)) { fail("livre complet pas à jour") }
            // Sauf un livre qu'on ne reconnaît plus : trop peu de pages.
            let now = read(document, unread: unread)
            if now.layout != nil, !book.isCurrent(pages: now.pages, hasAnalyzer: true) { fail("livre inchangé à relire") }
            for sentence in book.sentences {
                let uid = Int(sentence.translation)!
                if titles[sentence.lesson] != "L\(full[uid].lesson)" { fail("mauvaise leçon") }
                // Une page ajoutée au même texte peut remplacer celle qui est partie.
                if sentence.page >= 0, sentence.page >= document.count || document[sentence.page].uid != uid && !document[sentence.page].texts.contains(sentence.ja) { fail("mauvaise page") }
                if sentence.page < 0, isControlled, document.contains(where: { $0.uid == uid }) { fail("lien perdu") }
            }
        }

        /// `seen` : les pages du document au dernier passage par Étudier. L'app note leurs identifiants.
        func go(_ book: StudyBook, _ seen: [Int], _ full: [Page], _ here: Set<Int>, _ unread: Set<Int>, _ left: Int, _ trail: String) {
            guard left > 0 else { return }
            func then(_ word: String, _ full: [Page], _ here: Set<Int>, _ unread: Set<Int>) {
                let document = full.filter { here.contains($0.uid) }, now = read(document, unread: unread), trail = "\(trail), \(word)"
                var next = book
                let ids = (before: seen.map(String.init), now: document.map { "\($0.uid)" })
                // Mêmes choix que `StudyLibrary.read`.
                if book.control > 0 && !book.matches(now.pages) || ids.before != ids.now && (now.pages.isEmpty || book.isCurrent(pages: now.pages, hasAnalyzer: true)) {
                    next = book.following(pages: now.pages, count: now.count, ids: ids)
                } else if !now.pages.isEmpty, !book.isCurrent(pages: now.pages, hasAnalyzer: true) { next = book.renewed(by: now, ids: ids) }
                check(next, full, document, unread, isControlled: book.control > 0, trail)
                go(next, document.map(\.uid), full, here, unread, left - 1, trail)
                if left > 1 { go(book, seen, full, here, unread, left - 1, trail + " sans ouvrir Étudier") }
            }
            for uid in 0..<size {
                guard here.contains(uid) else { then("remettre \(uid)", full, here.union([uid]), unread); continue }
                if here.count > 1 { then("retirer \(uid)", full, here.subtracting([uid]), unread) }
                guard unread.contains(uid) else { then("tourner \(uid)", full, here, unread.union([uid])); continue }
                then("relire \(uid)", full, here, unread.subtracting([uid]))
                var better = full
                better[uid].version += 1
                then("mieux relire \(uid)", better, here, unread.subtracting([uid]))
            }
        }

        // La première page porte un titre ; chaque autre est un titre, une suite ou une page blanche.
        for shape in 0..<(size == 4 ? 27 : 9) {
            var full = [Page(uid: 0, isTitle: true, lesson: 0, isBlank: false)]
            for (uid, kind) in [shape % 3, shape / 3 % 3, shape / 9].prefix(size - 1).enumerated().map({ ($0 + 1, $1) }) {
                full.append(Page(uid: uid, isTitle: kind == 0, lesson: kind == 0 ? uid : full[uid - 1].lesson, isBlank: kind == 2))
            }
            // Tout le livre, ou une page de plus à venir, sans titre.
            for later in [nil] + full.filter({ size == 4 && !$0.isTitle }).map({ Optional($0.uid) }) {
                let here = Set(0..<size).subtracting([later].compactMap { $0 })
                known = Set(full.filter { !$0.isBlank && here.contains($0.uid) }.map(\.uid))
                // Des pages au même texte ne se distinguent que dans un livre contrôlé : le lecteur de l'app n'en garde qu'une.
                for (control, isTwin) in [(0, false), (1, false), (1, true)] {
                    for index in full.indices where !full[index].isTitle { full[index].isTwin = isTwin }
                    var book = read(full.filter { here.contains($0.uid) }, unread: [])
                    book.control = control
                    let name = full.map { ($0.isTitle ? "titre" : $0.isBlank ? "blanche" : "suite") + (later == $0.uid ? " à venir" : "") }.joined(separator: ", ")
                    go(book, full.map(\.uid).filter(here.contains), full, here, [], gestures, "[\(name)] \(isTwin ? "contrôlé, suites jumelles" : control > 0 ? "contrôlé" : "lu par l'app")")
                }
            }
        }
        XCTAssertGreaterThan(states, 30_000)
        for (message, trails) in failures { XCTFail("\(message), \(trails.count) fois : \(trails.min { $0.count < $1.count }!)") }
    }
}
