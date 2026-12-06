// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

@testable import DiagnosticKit
import Foundation
@testable import ReaderCore
import XCTest

/// E4 lot L8 (`E4-L8-CONTRAT.md` r4 § 6) : le **même** `NoteJourney`, la **même** écriture en file `SerialWrite` (appelée
/// par `AppModel.persist` et `refreshNotesAfterPendingWrites`) et le **même** `NoteReminderReconciler` que l'app, sur une
/// vraie base jetable (`AppDatabase.inMemory`) et un vrai `DiagnosticJourney`. Les observations sont **par racine**
/// (`op`) : aucun ordre n'est supposé entre deux racines (une file de remise par racine). Les lignes contrôlées pour la
/// confidentialité sont celles du vrai formateur (`DiagnosticLine.event`). Non exécutés ici (vues SwiftUI) : `NoteWindow`
/// et ses `flush`, la suppression d'une note ouverte — gardés statiquement par `tests/test_diagnostic_e4_l8_wiring.py`.
final class NoteJourneyTests: XCTestCase {
    final class Sink: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [DiagnosticEvent] = []
        func add(_ e: DiagnosticEvent) { lock.withLock { stored.append(e) } }
        var events: [DiagnosticEvent] { lock.withLock { stored } }
    }

    final class Box<T>: @unchecked Sendable {
        private let lock = NSLock(); private var items: [T] = []
        func add(_ v: T) { lock.withLock { items.append(v) } }
        var all: [T] { lock.withLock { items } }
    }

    let sink = Sink()
    var built: [DiagnosticJourney] = []

    var make: NoteJourney.Make {
        let sink = self.sink
        return { [unowned self] step in
            let j = DiagnosticJourney(.notes, step, report: { e, _ in sink.add(e) }, wants: { _ in true },
                                      now: { 0 }, memory: { nil })
            built.append(j)
            return j
        }
    }

    /// Événements d'une racine, dans son ordre propre, après avoir vidé sa file.
    func events(_ j: DiagnosticJourney) -> [DiagnosticEvent] {
        j.flush()
        return sink.events.filter { $0.op == j.op }
    }

    /// Issue unique d'une racine fermée : `debut` puis exactement une fin, aucune fin en trop.
    func end(_ j: DiagnosticJourney, file: StaticString = #filePath, line: UInt = #line) -> DiagnosticEvent? {
        let e = events(j)
        XCTAssertTrue(j.isClosed, file: file, line: line)
        XCTAssertEqual(j.extraFinishes, 0, file: file, line: line)
        XCTAssertEqual(e.map(\.outcome).first, .debut, file: file, line: line)
        XCTAssertEqual(e.count, 2, "debut puis une seule fin", file: file, line: line)
        XCTAssertNil(j.parent, file: file, line: line)
        XCTAssertTrue(e.allSatisfy { $0.zone == .notes && $0.ref == nil }, file: file, line: line)
        return e.count == 2 ? e[1] : nil
    }

    func counts(_ e: DiagnosticEvent?) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: (e?.counts ?? []).map { ($0.name.description, $0.value) })
    }

    /// Lignes réellement formatées de tout ce qui a été remis ; leur présence est vérifiée avant toute absence.
    func formattedLines() -> [String] {
        built.forEach { $0.flush() }
        return sink.events.map { DiagnosticLine.event($0, at: Date(timeIntervalSince1970: 0)) }
    }

    struct Secret: LocalizedError { var errorDescription: String? { "SECRET-ERREUR" } }

    // MARK: Notes sur vraie base

    static let doc = "SECRET-DOCID", noteId = "SECRET-NOTEID"

    func database() throws -> AppDatabase {
        let db = try AppDatabase.inMemory()
        try db.save(LibraryDocument(id: Self.doc, title: "SECRET-TITRE", originalFileName: "d.pdf", pageCount: 5, fileSize: 1))
        return db
    }

    func write(_ db: AppDatabase, _ queue: DispatchQueue, _ kind: NoteJourney.Kind?, errors: Box<String>,
               _ work: @escaping @Sendable (AppDatabase) throws -> Void) {
        SerialWrite.run(on: queue, database: db, conclusion: kind.map { NoteJourney.begin($0, make: make, budget: .init()) },
                        work: work, onError: { errors.add("\($0)") })
    }

    func testCreateSaveDeleteOnRealDatabaseEachWithItsRoot() throws {
        let db = try database(), queue = DispatchQueue(label: "test.io"), errors = Box<String>()
        var note = PageComment(id: Self.noteId, documentId: Self.doc, pageIndex: 1, body: "SECRET-NOTE")
        note.drawing = Data("SECRET-DESSIN".utf8)
        let created = note
        write(db, queue, .creation, errors: errors) { try $0.save(created) }
        queue.sync {}
        XCTAssertEqual(try db.comments(documentId: Self.doc).map(\.body), ["SECRET-NOTE"])
        note.body = "SECRET-NOTE-2"; note.anchorText = "SECRET-ANCRE"
        let edited = note
        write(db, queue, .enregistrement, errors: errors) { try $0.save(edited) }
        queue.sync {}
        XCTAssertEqual(try db.comments(documentId: Self.doc).map(\.body), ["SECRET-NOTE-2"])
        write(db, queue, .suppression, errors: errors) { try $0.deleteComment(id: Self.noteId) }
        queue.sync {}
        XCTAssertTrue(try db.comments(documentId: Self.doc).isEmpty)
        // Suppression d'une note déjà absente : la base rend sans erreur → `succes` (pas un nombre de lignes).
        write(db, queue, .suppression, errors: errors) { try $0.deleteComment(id: Self.noteId) }
        queue.sync {}
        XCTAssertEqual(built.count, 4)
        XCTAssertEqual(built.compactMap { end($0)?.step.description },
                       ["note_creation", "note_enregistrement", "note_suppression", "note_suppression"])
        XCTAssertEqual(built.compactMap { end($0)?.outcome }, [.succes, .succes, .succes, .succes])
        XCTAssertTrue(errors.all.isEmpty)
        let lines = formattedLines()
        XCTAssertEqual(lines.count, 8)
        XCTAssertFalse(lines.joined().contains("SECRET"))
    }

    /// Le vrai `work` est retenu : rendez-vous « entrée de `work` » avant de lire `isClosed` (aucune réservation pendant) ;
    /// la remise est retenue à son tour : réservation constatée après la sortie, issue seulement après déblocage.
    func testHeldWriteReservesNothingUntilItReturns() throws {
        let db = try database(), queue = DispatchQueue(label: "test.io")
        let entered = DispatchSemaphore(value: 0), gate = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let sink = self.sink, debutSeen = DispatchSemaphore(value: 0)
        let j = DiagnosticJourney(.notes, "note_creation", report: { e, _ in
            if e.outcome == .debut { sink.add(e); debutSeen.signal() } else { release.wait(); sink.add(e) }
        }, wants: { _ in true }, now: { 0 }, memory: { nil })
        let note = PageComment(id: Self.noteId, documentId: Self.doc, pageIndex: 0, body: "x")
        SerialWrite.run(on: queue, database: db, conclusion: NoteJourney.begin(.creation, make: { _ in j }),
                        work: { db in entered.signal(); gate.wait(); try db.save(note) }, onError: { _ in })
        XCTAssertEqual(entered.wait(timeout: .now() + 2), .success, "work est entré")
        XCTAssertFalse(j.isClosed, "réservée avant la sortie de l'écriture")
        XCTAssertEqual(debutSeen.wait(timeout: .now() + 2), .success)
        gate.signal()
        queue.sync {}
        XCTAssertTrue(j.isClosed, "réservée dès la sortie, remise encore retenue")
        XCTAssertEqual(sink.events.filter { $0.op == j.op }.map(\.outcome), [.debut], "issue pas encore remise")
        release.signal()
        j.flush()
        XCTAssertEqual(sink.events.filter { $0.op == j.op }.map(\.outcome), [.debut, .succes])
        XCTAssertEqual(j.extraFinishes, 0)
        XCTAssertEqual(try db.comments(documentId: Self.doc).count, 1)
    }

    /// Panne : `onError` (donc `lastError`) d'abord, puis l'issue `erreur` avec la cause ; annulation : `annule` sans cause,
    /// `onError` appelé quand même comme avant L8.
    func testFailureAndCancellationKeepOnErrorThenConclude() throws {
        let db = try database(), queue = DispatchQueue(label: "test.io"), order = Box<String>()
        let failing = NoteJourney.begin(.enregistrement, make: make, budget: .init())
        SerialWrite.run(on: queue, database: db, conclusion: { order.add("conclusion"); failing($0) },
                        work: { _ in throw Secret() }, onError: { order.add("onError:\($0.localizedDescription)") })
        let cancelled = NoteJourney.begin(.creation, make: make)
        SerialWrite.run(on: queue, database: db, conclusion: cancelled, work: { _ in throw CancellationError() },
                        onError: { _ in order.add("onError:annulation") })
        queue.sync {}
        XCTAssertEqual(order.all, ["onError:SECRET-ERREUR", "conclusion", "onError:annulation"])
        let failure = end(built[0]), cancel = end(built[1])
        XCTAssertEqual(failure?.outcome, .erreur)
        XCTAssertEqual(failure?.cause, DiagnosticCause.from(Secret()))
        XCTAssertEqual(cancel?.outcome, .annule)
        XCTAssertEqual(cancel?.cause, .aucune)
        let lines = formattedLines()
        XCTAssertEqual(lines.count, 4)
        XCTAssertFalse(lines.joined().contains("SECRET"))
    }

    /// Sans conclusion : une écriture, même file, même erreur, aucun diagnostic L8.
    func testWithoutConclusionNothingIsReported() throws {
        let db = try database(), queue = DispatchQueue(label: "test.io"), runs = Box<Int>(), errors = Box<String>()
        SerialWrite.run(on: queue, database: db, conclusion: nil, work: { _ in runs.add(1); throw Secret() },
                        onError: { errors.add($0.localizedDescription) })
        queue.sync {}
        XCTAssertEqual(runs.all.count, 1)
        XCTAssertEqual(errors.all, ["SECRET-ERREUR"])
        XCTAssertTrue(built.isEmpty)
        XCTAssertTrue(sink.events.isEmpty)
    }

    /// Récepteur retenu (entrée acquittée) : l'écriture suivante **et** le relais des rappels avancent quand même.
    func testHeldReceiverDelaysNeitherNextWriteNorRelay() throws {
        let db = try database(), queue = DispatchQueue(label: "test.io")
        let held = DispatchSemaphore(value: 0), inReport = DispatchSemaphore(value: 0)
        let j = DiagnosticJourney(.notes, "note_suppression", report: { _, _ in inReport.signal(); held.wait() },
                                  wants: { _ in true }, now: { 0 }, memory: { nil })
        SerialWrite.run(on: queue, database: db, conclusion: NoteJourney.begin(.suppression, make: { _ in j }),
                        work: { try $0.deleteComment(id: "absente") }, onError: { _ in })
        XCTAssertEqual(inReport.wait(timeout: .now() + 2), .success, "récepteur entré et retenu")
        let next = expectation(description: "écriture suivante"), relay = expectation(description: "relais")
        let note = PageComment(id: "n2", documentId: Self.doc, pageIndex: 0, body: "x")
        SerialWrite.run(on: queue, database: db, conclusion: nil, work: { try $0.save(note); next.fulfill() },
                        onError: { _ in })
        SerialWrite.relay(on: queue) { relay.fulfill() }
        wait(for: [next, relay], timeout: 2, enforceOrder: true)
        XCTAssertTrue(j.isClosed)
        held.signal(); held.signal()
    }

    /// Repli hors budget avec la remise **de production** (`NoteJourney.background`) et un `report` retenu : la conclusion
    /// rend la main sur la file d'écriture, l'écriture suivante avance, le repli arrive après déblocage.
    func testFallbackWithProductionDeliveryNeverBlocksTheQueue() throws {
        let db = try database(), queue = DispatchQueue(label: "test.io"), budget = NoteJourney.Budget()
        for _ in 0..<NoteJourney.saveBudget { _ = budget.take(limit: NoteJourney.saveBudget) }
        let held = DispatchSemaphore(value: 0), inReport = DispatchSemaphore(value: 0), got = Sink()
        let conclusion = NoteJourney.begin(.enregistrement, make: make, budget: budget, filter: DiagnosticOnceFilter(),
                                           report: { inReport.signal(); held.wait(); got.add($0) })
        XCTAssertTrue(built.isEmpty)
        SerialWrite.run(on: queue, database: db, conclusion: conclusion, work: { _ in throw Secret() }, onError: { _ in })
        XCTAssertEqual(inReport.wait(timeout: .now() + 2), .success, "récepteur entré et retenu")
        let next = expectation(description: "écriture suivante")
        SerialWrite.run(on: queue, database: db, conclusion: nil, work: { _ in next.fulfill() }, onError: { _ in })
        wait(for: [next], timeout: 2)
        XCTAssertTrue(got.events.isEmpty)
        held.signal()
        let deadline = Date().addingTimeInterval(2)
        while got.events.isEmpty && Date() < deadline { Thread.sleep(forTimeInterval: 0.005) }
        XCTAssertEqual(got.events.map(\.outcome), [.repli])
    }

    /// Budget : créations et suppressions ne le consomment pas ; 40 enregistrements suivis ; au-delà ni objet ni `debut`,
    /// seule une vraie panne donne un repli filtré, remis par `deliver` (hors file d'écriture) ; annulation muette.
    func testSaveBudgetThenFilteredFallback() {
        let budget = NoteJourney.Budget(), filter = DiagnosticOnceFilter()
        let delivered = Sink(), deferred = Box<@Sendable () -> Void>()
        func begin() -> NoteJourney.Conclusion {
            NoteJourney.begin(.enregistrement, make: make, budget: budget, filter: filter,
                              report: { delivered.add($0) }, deliver: { deferred.add($0) })
        }
        _ = NoteJourney.begin(.creation, make: make, budget: budget)
        _ = NoteJourney.begin(.suppression, make: make, budget: budget)
        for _ in 0..<NoteJourney.saveBudget { begin()(nil) }
        XCTAssertEqual(built.count, 42)
        begin()(nil)
        begin()(CancellationError())
        begin()(Secret())
        begin()(Secret())   // même clé : filtrée
        XCTAssertEqual(built.count, 42, "hors budget : aucun objet")
        XCTAssertTrue(delivered.events.isEmpty, "rien n'est remis sur le fil de la conclusion")
        XCTAssertEqual(deferred.all.count, 1)
        deferred.all.forEach { $0() }
        XCTAssertEqual(delivered.events.map(\.outcome), [.repli])
        XCTAssertEqual(delivered.events.first?.step.description, "note_enregistrement_echec")
        XCTAssertEqual(delivered.events.first?.zone, .notes)
        XCTAssertNil(delivered.events.first?.ref)
        XCTAssertNil(delivered.events.first?.op)
        let line = delivered.events.map { DiagnosticLine.event($0, at: Date(timeIntervalSince1970: 0)) }
        XCTAssertEqual(line.count, 1)
        XCTAssertFalse(line[0].contains("SECRET"))
    }

    // MARK: Rappels

    /// Double du centre : séquence complète des appels (verrou ; retrait synchrone comme le vrai).
    final class FakeCenter: NoteReminderCenter, @unchecked Sendable {
        private let lock = NSLock()
        private var log: [String] = []
        private var statusReads = 0
        var status: NoteReminderAuthorization
        var statusAfterRequest: NoteReminderAuthorization?
        var requestError: Error?
        var addErrors: [String: Error] = [:]
        var pending: [NoteReminderPlan.PendingReminder] = []
        var onAdd: (@Sendable (String) -> Void)?
        var onPending: (@Sendable () -> Void)?
        /// Appelé à chaque lecture du statut, avec son rang (1, 2…).
        var onStatus: (@Sendable (Int) -> Void)?

        init(status: NoteReminderAuthorization) { self.status = status }
        func set(_ f: (FakeCenter) -> Void) { f(self) }
        var calls: [String] { lock.withLock { log } }
        private func record(_ s: String) { lock.withLock { log.append(s) } }

        func pendingReminders() async -> [NoteReminderPlan.PendingReminder] { record("pending"); onPending?(); return pending }
        func authorization() async -> NoteReminderAuthorization {
            record("status")
            let rank: Int = lock.withLock { statusReads += 1; return statusReads }
            onStatus?(rank)
            return status
        }
        func requestAuthorization() async throws {
            record("request")
            if let next = statusAfterRequest { status = next }
            if let requestError { throw requestError }
        }
        func remove(_ identifiers: [String]) { record("remove:\(identifiers.joined(separator: ","))") }
        func add(_ reminder: NoteReminderPlan.Reminder) async throws {
            record("add:\(reminder.id)")
            onAdd?(reminder.id)
            if let e = addErrors[reminder.id] { throw e }
        }
    }

    final class Flag: @unchecked Sendable {
        private let lock = NSLock(); private var value = true
        var current: Bool { lock.withLock { value } }
        func expire() { lock.withLock { value = false } }
    }

    static func reminder(_ id: String) -> NoteReminderPlan.Reminder {
        .init(id: id, content: .init(title: "SECRET-TITRE", body: "SECRET-CORPS", noteId: "n", documentId: "SECRET-DOC"),
              trigger: .init(components: DateComponents(hour: 9), repeats: false))
    }

    func plan(add: [String] = [], replace: [String] = [], remove: [String] = []) -> NoteReminderPlan {
        NoteReminderPlan(updates: add.map { .add(Self.reminder($0)) } + replace.map { .replace(Self.reminder($0)) },
                         removals: remove)
    }

    func reconcile(_ center: FakeCenter, plan: NoteReminderPlan, flag: Flag = Flag(),
                   read: @escaping @Sendable () throws -> [OrganizedNote] = { [] }) async {
        let p = plan
        await NoteReminderReconciler.run(isCurrent: { flag.current }, readNotes: read, center: center,
                                         makePlan: { _, _ in p }, make: make)
    }

    func testStablePlanOpensNothingAndOnlyReadsTheCenter() async {
        let center = FakeCenter(status: .allowed)
        await reconcile(center, plan: plan())
        XCTAssertTrue(built.isEmpty)
        XCTAssertTrue(sink.events.isEmpty)
        XCTAssertEqual(center.calls, ["pending", "status", "remove:"], "mêmes appels qu'avant L8, aucun ajout")
    }

    func testReadFailureAndCancellationAreOneRootEachWithoutCounts() async {
        let center = FakeCenter(status: .allowed)
        await reconcile(center, plan: plan(add: ["a"]), read: { throw Secret() })
        await reconcile(center, plan: plan(add: ["a"]), read: { throw CancellationError() })
        XCTAssertEqual(center.calls, [], "rien n'est demandé à iOS après une lecture levée")
        XCTAssertEqual(built.count, 2)
        let failure = end(built[0]), cancel = end(built[1])
        XCTAssertEqual(failure?.step.description, "rappels_lecture_base")
        XCTAssertEqual(failure?.outcome, .erreur)
        XCTAssertEqual(failure?.cause, DiagnosticCause.from(Secret()))
        XCTAssertEqual(counts(failure), [:])
        XCTAssertEqual(cancel?.outcome, .annule)
        XCTAssertEqual(cancel?.cause, .aucune)
        XCTAssertEqual(counts(cancel), [:])
        let lines = formattedLines()
        XCTAssertEqual(lines.count, 4)
        XCTAssertFalse(lines.joined().contains("SECRET"))
    }

    func testStaleAtFirstGuardDoesNothing() async {
        let center = FakeCenter(status: .allowed), flag = Flag()
        flag.expire()
        await reconcile(center, plan: plan(add: ["a"]), flag: flag)
        XCTAssertTrue(built.isEmpty)
        XCTAssertEqual(center.calls, [])
    }

    func testSuccessFullSequenceRemovalBeforeAdds() async {
        let center = FakeCenter(status: .allowed)
        await reconcile(center, plan: plan(add: ["a"], replace: ["b"], remove: ["x", "y"]))
        XCTAssertEqual(center.calls, ["pending", "status", "remove:x,y", "add:a", "add:b"])
        let e = end(built[0])
        XCTAssertEqual(e?.step.description, "rappels_programmation")
        XCTAssertEqual(e?.outcome, .succes)
        XCTAssertEqual(counts(e), ["programmes": 2, "retires": 2])
        let lines = formattedLines()
        XCTAssertEqual(lines.count, 2)
        XCTAssertFalse(lines.joined().contains("SECRET"))
    }

    /// Intégration avec le **vrai** plan : bibliothèque chargée mais vide et une demande pendante → retrait seul, `succes`
    /// même bloqué ; une note à échéance et rien de pendant → un ajout réel.
    func testRealPlanRemovalOnlyAndAddition() async {
        let pendingCenter = FakeCenter(status: .blocked)
        pendingCenter.set { $0.pending = [.init(id: "note-ancienne", content: nil, trigger: nil)] }
        await NoteReminderReconciler.run(isCurrent: { true }, readNotes: { [] }, center: pendingCenter,
                                         makePlan: Self.realPlan, make: make)
        XCTAssertEqual(pendingCenter.calls, ["pending", "status", "remove:note-ancienne"])
        let removal = end(built[0])
        XCTAssertEqual(removal?.outcome, .succes)
        XCTAssertEqual(counts(removal), ["retires": 1])

        let center = FakeCenter(status: .allowed)
        let note = OrganizedNote(note: PageComment(id: "n1", documentId: "livre", pageIndex: 0, body: "SECRET-NOTE",
                                                   createdAt: Self.now, updatedAt: Self.now),
                                 organization: NoteOrganization(dueDay: "2026-11-21", priority: .normal, archived: false,
                                                                folderId: nil, tagIds: [], dueMinute: nil, reminders: nil))
        await NoteReminderReconciler.run(isCurrent: { true }, readNotes: { [note] }, center: center,
                                         makePlan: Self.realPlan, make: make)
        XCTAssertEqual(center.calls.prefix(3), ["pending", "status", "remove:"])
        XCTAssertEqual(center.calls.filter { $0.hasPrefix("add:") }.count, 1)
        let added = end(built[1])
        XCTAssertEqual(added?.outcome, .succes)
        XCTAssertEqual(counts(added), ["programmes": 1])
        XCTAssertFalse(formattedLines().joined().contains("SECRET"))
    }

    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Tokyo")!; return c
    }()
    static let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 9))!
    static let realPlan: @Sendable ([OrganizedNote], [NoteReminderPlan.PendingReminder]) -> NoteReminderPlan = { notes, pending in
        NoteReminderPlan.make(notes, titles: ["livre": "SECRET-LIVRE"], pageLabel: { _, _ in nil }, now: now,
                              pending: pending, defaultMinute: 9 * 60, defaultReminders: [0], calendar: calendar,
                              makeTitle: { "\($0) · p. \($1)" }, emptyBody: "Note sans texte")
    }

    func testBlockedWithUpdatesIsRefusal() async {
        let center = FakeCenter(status: .blocked)
        await reconcile(center, plan: plan(add: ["a", "b"], remove: ["x"]))
        XCTAssertEqual(center.calls, ["pending", "status", "remove:x"])
        let e = end(built[0])
        XCTAssertEqual(e?.outcome, .refus)
        XCTAssertEqual(e?.cause, .aucune)
        XCTAssertEqual(counts(e), ["retires": 1, "non_tentes": 2])
    }

    /// La demande qui lève est captée, le statut est relu quand même et le traitement continue comme avant.
    func testRequestFailureIsReportedAndStatusReread() async {
        let center = FakeCenter(status: .notDetermined)
        center.set { $0.statusAfterRequest = .allowed; $0.requestError = Secret() }
        await reconcile(center, plan: plan(add: ["a"]))
        XCTAssertEqual(center.calls, ["pending", "status", "request", "status", "remove:", "add:a"])
        let e = end(built[0])
        XCTAssertEqual(e?.step.description, "rappels_autorisation")
        XCTAssertEqual(e?.outcome, .erreur)
        XCTAssertEqual(e?.cause, DiagnosticCause.from(Secret()))
        XCTAssertEqual(counts(e), ["programmes": 1])
    }

    /// La demande puis un ajout lèvent deux causes distinctes : la demande (première exécutée) gagne.
    func testRequestThenAddFailureFirstCauseWins() async {
        let center = FakeCenter(status: .notDetermined)
        center.set {
            $0.statusAfterRequest = .allowed; $0.requestError = Secret()
            $0.addErrors = ["a": NSError(domain: "UNErrorDomain", code: 7)]
        }
        await reconcile(center, plan: plan(add: ["a", "b"]))
        XCTAssertEqual(center.calls, ["pending", "status", "request", "status", "remove:", "add:a", "add:b"])
        let e = end(built[0])
        XCTAssertEqual(e?.step.description, "rappels_autorisation")
        XCTAssertEqual(e?.cause, DiagnosticCause.from(Secret()))
        XCTAssertEqual(counts(e), ["programmes": 1, "echecs": 1])
    }

    /// Deux ajouts lèvent : la première cause gagne ; un ajout échoué ne coupe pas la boucle.
    func testFirstRealAddFailureWinsAndLoopContinues() async {
        let center = FakeCenter(status: .allowed)
        center.set { $0.addErrors = ["a": NSError(domain: "UNErrorDomain", code: 7),
                                     "b": NSError(domain: NSCocoaErrorDomain, code: 4)] }
        await reconcile(center, plan: plan(add: ["a", "b", "c"]))
        XCTAssertEqual(center.calls, ["pending", "status", "remove:", "add:a", "add:b", "add:c"])
        let e = end(built[0])
        XCTAssertEqual(e?.step.description, "rappels_ajouts")
        XCTAssertEqual(e?.cause, DiagnosticCause.from(NSError(domain: "UNErrorDomain", code: 7)))
        XCTAssertEqual(counts(e), ["programmes": 1, "echecs": 2])
    }

    /// Une annulation n'est pas une panne : la vraie panne qui suit reste la première cause ; seule, elle donne `annule`.
    func testCancelledAddIsNotAFailure() async {
        let center = FakeCenter(status: .allowed)
        center.set { $0.addErrors = ["a": CancellationError(), "b": NSError(domain: "UNErrorDomain", code: 7)] }
        await reconcile(center, plan: plan(add: ["a", "b", "c"]))
        let first = end(built[0])
        XCTAssertEqual(first?.step.description, "rappels_ajouts")
        XCTAssertEqual(first?.cause, DiagnosticCause.from(NSError(domain: "UNErrorDomain", code: 7)))

        let alone = FakeCenter(status: .allowed)
        alone.set { $0.addErrors = ["a": CancellationError()] }
        await reconcile(alone, plan: plan(add: ["a", "b"]))
        let e = end(built[1])
        XCTAssertEqual(e?.step.description, "rappels_programmation")
        XCTAssertEqual(e?.outcome, .annule)
        XCTAssertEqual(e?.cause, .aucune)
        XCTAssertEqual(counts(e), ["programmes": 1, "echecs": 1])
    }

    /// Génération changée pendant `pendingNotificationRequests` : plan admis, arrêté après les réglages.
    func testReplacedDuringPendingIsCancelWithReplaceCount() async {
        let center = FakeCenter(status: .allowed), flag = Flag()
        center.set { $0.onPending = { flag.expire() } }
        await reconcile(center, plan: plan(add: ["a"], remove: ["x"]), flag: flag)
        XCTAssertEqual(center.calls, ["pending", "status"], "arrêté avant tout retrait ou ajout")
        let e = end(built[0])
        XCTAssertEqual(e?.outcome, .annule)
        XCTAssertEqual(counts(e), ["non_tentes": 1, "remplace": 1])
    }

    /// Génération changée pendant la **relecture** des réglages après la demande : même arrêt, avant tout retrait.
    func testReplacedDuringStatusRereadIsCancel() async {
        let center = FakeCenter(status: .notDetermined), flag = Flag()
        center.set { $0.statusAfterRequest = .allowed; $0.onStatus = { rank in if rank == 2 { flag.expire() } } }
        await reconcile(center, plan: plan(add: ["a"], remove: ["x"]), flag: flag)
        XCTAssertEqual(center.calls, ["pending", "status", "request", "status"])
        let e = end(built[0])
        XCTAssertEqual(e?.outcome, .annule)
        XCTAssertEqual(counts(e), ["non_tentes": 1, "remplace": 1])
    }

    /// Arrêt entre deux ajouts sans panne : le bilan déjà réussi est compté.
    func testReplacedBetweenAddsWithoutFailure() async {
        let center = FakeCenter(status: .allowed), flag = Flag()
        center.set { $0.onAdd = { id in if id == "a" { flag.expire() } } }
        await reconcile(center, plan: plan(add: ["a", "b", "c"]), flag: flag)
        XCTAssertEqual(center.calls, ["pending", "status", "remove:", "add:a"])
        let e = end(built[0])
        XCTAssertEqual(e?.outcome, .annule)
        XCTAssertEqual(counts(e), ["programmes": 1, "non_tentes": 2, "remplace": 1])
    }

    /// Panne puis remplacement : la panne prime, `remplace=1` reste compté.
    func testFailureThenReplacementKeepsFailure() async {
        let center = FakeCenter(status: .allowed), flag = Flag()
        center.set {
            $0.addErrors = ["a": NSError(domain: "UNErrorDomain", code: 7)]
            $0.onAdd = { _ in flag.expire() }
        }
        await reconcile(center, plan: plan(add: ["a", "b"]), flag: flag)
        let e = end(built[0])
        XCTAssertEqual(e?.outcome, .erreur)
        XCTAssertEqual(counts(e), ["echecs": 1, "non_tentes": 1, "remplace": 1])
    }

    /// Remplacement pendant le dernier ajout : il a rendu la main, pas d'annulation rétroactive.
    func testReplacementDuringLastAddIsStillSuccess() async {
        let center = FakeCenter(status: .allowed), flag = Flag()
        center.set { $0.onAdd = { id in if id == "b" { flag.expire() } } }
        await reconcile(center, plan: plan(add: ["a", "b"]), flag: flag)
        let e = end(built[0])
        XCTAssertEqual(e?.outcome, .succes)
        XCTAssertEqual(counts(e), ["programmes": 2])
    }
}
