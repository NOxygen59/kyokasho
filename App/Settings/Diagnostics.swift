// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation
import OCRKit
import MLX
import DiagnosticKit
import ReaderCore
import SwiftUI
import UIKit

/// Mode diagnostic : un journal local (Documents/Diagnostics/journal.txt) et un export distinct, filtré.
/// Les erreurs sont toujours notées ; le détail (chargement des modèles, durées, étapes de l'OCR) dépend du mode.
enum Diagnostics {
    /// Niveau d'une ligne du journal : `info`, `alerte`, `erreur` (type commun avec le paquet, testé).
    typealias Level = DiagnosticLevel

    static let enabledKey = "diagnostics.enabled"
    /// Réglage **manuel** « Mode diagnostic » : seul à allumer le moniteur CPU, le relevé et les mesures coûteuses.
    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }
    /// Détail du journal : réglage manuel OU fenêtre automatique de 24 h après une session non clôturée
    /// (PLAN-DIAG-001 E2b, DEC-02 B). Ne change jamais le réglage.
    static var detailEnabled: Bool {
        let automatic = DiagnosticCenter.shared.autoDetailActive   // toujours évaluée : échéance oubliée même en manuel
        return enabled || automatic
    }
    /// Version du format du journal déjà en place (DEC-07) et sel des références de documents (`DiagnosticRef`).
    private static let migrationKey = "diagnostics.migrationRevision"
    private static let saltKey = "diagnostics.refSalt"

    static var folder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Diagnostics", isDirectory: true)
    }
    // Noms écrits en clair : la garde de l'inventaire des données (DATA-02) les lit ; un test vérifie qu'ils sont
    // ceux de `DiagnosticJournalPolicy` (`tests/test_diagnostics_privacy.py`).
    static var file: URL { folder.appendingPathComponent("journal.txt") }
    /// Journal précédent, gardé à la rotation (DEC-06 B).
    static var previousFile: URL { folder.appendingPathComponent("journal.1.txt") }
    /// Décisions sur les fichiers (mise à l'écart, rotation, capture, effacement, poids), éprouvées dans DiagnosticKit.
    static let store = DiagnosticStore(folder: folder)


    private static var queue: DispatchQueue { store.diskQueue }
    /// Lignes en attente d'écriture et lignes perdues faute de place (file bornée, PLAN-DIAG-001 E1).
    private static let pendingLock = NSLock()
    nonisolated(unsafe) private static var pending = 0
    nonisolated(unsafe) private static var dropped = 0

    /// Étape détaillée (seulement en mode diagnostic).
    static func log(_ message: @autoclosure () -> String, _ area: String = "app") {
        guard detailEnabled else { return }
        write(message(), level: .info, area: area)
    }

    /// Relevé du moniteur CPU et des fils (AV-DIAG-001, AV-03) : zone fermée, `op` du relevé et étape, comme les
    /// événements ; les mesures viennent de `DiagnosticCPULog` (nombres et noms de fils filtrés).
    static func logCPU(_ measures: String, op: DiagnosticOperation, step: StaticString, zone: DiagnosticZone = .cpu) {
        guard enabled else { return }
        enqueue(DiagnosticLine.monitor(.info, zone: zone, op: op, step: step, measures: measures, at: Date()), sync: false,
                diagnosticOnly: true)
    }

    /// Erreur : toujours notée. Le message est un texte du code : jamais un titre, un chemin ni le message d'une
    /// erreur système (`describe(_:)` à la place) ; garde `tests/test_diagnostics_privacy.py`.
    static func error(_ message: String, _ area: String = "app") {
        write(message, level: .erreur, area: area)
    }

    /// Anomalie qui n'arrête rien (coupe du journal, mémoire haute, fichier trop gros) : toujours notée.
    static func alert(_ message: String, _ area: String = "app") {
        write(message, level: .alerte, area: area)
    }

    /// Cause d'une erreur pour le journal : domaine et numéro seulement (DEC-01), jamais `localizedDescription`,
    /// qui peut contenir un chemin ou un nom de fichier.
    static func describe(_ error: Error) -> String { DiagnosticCause.from(error).text }

    /// Référence courte et salée d'un document pour le journal, à la place de son titre (DEC-01).
    static func ref(_ documentId: String) -> String { DiagnosticCenter.shared.ref(documentId).text }

    /// Une ligne : heure ISO, niveau, zone, message. Écrite tout de suite si `sync`
    /// (utilisé juste avant un arrêt de l'app).
    static func write(_ message: String, level: Level = .info, area: String = "app", sync: Bool = false) {
        write(message, level: level, area: area, sync: sync, diagnosticOnly: false)
    }

    private static func write(_ message: String, level: Level = .info, area: String, sync: Bool = false, diagnosticOnly: Bool) {
        // Zone fermée (contrat commun avec les événements typés) ; une ancienne zone inconnue devient `app`.
        let zone = DiagnosticZone.legacy(area)
        enqueue(DiagnosticLine.legacy(level, area: zone.rawValue, message: message, at: Date()), sync: sync,
                diagnosticOnly: diagnosticOnly)
    }

    /// Repli silencieux devenu visible (PLAN-DIAG-001 E3, AV-DIAG-003) : une vraie erreur rattrapée, l'opération garde
    /// exactement son repli habituel. `documentId` seulement s'il est déjà en main (référence salée, jamais l'identifiant
    /// brut ; aucune relecture pour le diagnostic). `once` : une émission par lancement et par (étape, cause), pour les
    /// replis lus souvent (`DiagnosticOnceFilter`). Émis ne veut pas dire écrit : la file du journal reste bornée.
    /// Appelable hors du fil principal (le site 7 de PageShift tourne dans une écriture de base détachée).
    nonisolated static func failure(_ step: StaticString, zone: DiagnosticZone = .pages, error: Error, documentId: String?,
                                    once: Bool = false) {
        let event = DiagnosticEvent.fallback(step, zone: zone, error: error,
                                             ref: documentId.map { DiagnosticCenter.shared.ref($0) })
        guard !once || DiagnosticOnceFilter.shared.admit(step, event.cause) else { return }
        DiagnosticCenter.shared.emit(.erreur, event)
    }

    /// Événement réservé au mode diagnostic **manuel** (sonde du fil principal, E2e) : même garde que le moniteur CPU,
    /// revérifiée au moment d'écrire ; la fenêtre de détail automatique E2b ne suffit pas.
    static func manualOnly(_ event: DiagnosticEvent) {
        enqueue(DiagnosticLine.event(event, at: Date()), sync: false, diagnosticOnly: true)
    }

    /// Récepteur des événements typés (app et paquets) : même file, même fichier que les anciennes lignes.
    private static func receive(_ event: DiagnosticEvent) {
        enqueue(DiagnosticLine.event(event, at: Date()), sync: false, diagnosticOnly: false)
    }

    /// File d'écriture bornée : au-delà de `maxPendingLines`, la ligne est perdue et comptée ; la ligne suivante
    /// écrite le signale. Rien ici n'appelle le journal : pas de récursion.
    private static func enqueue(_ line: String, sync: Bool, diagnosticOnly: Bool) {
        // Mise à l'écart pas faite ou ratée : la ligne est jetée (aucune écriture dans un ancien fichier).
        guard filesReady else { return }
        let work = DispatchWorkItem {
            let lost: Int = pendingLock.withLock { pending -= 1; defer { dropped = 0 }; return dropped }
            guard !diagnosticOnly || enabled else { return }
            var text = line + "\n"
            let reentrant = DiagnosticCenter.shared.takeReentrantDrops()
            if lost + reentrant > 0 {
                text = DiagnosticLine.legacy(.alerte, area: DiagnosticZone.journal.rawValue,
                                             message: "Lignes perdues : \(lost) (file pleine), \(reentrant) (émises par le journal)",
                                             at: Date()) + "\n" + text
            }
            append(text)
        }
        let accepted: Bool = pendingLock.withLock {
            guard sync || pending < DiagnosticJournalPolicy.maxPendingLines else { dropped += 1; return false }
            pending += 1
            // La soumission est le point d'admission ; elle a lieu avant de libérer le verrou de comptage.
            queue.async(execute: work)
            return true
        }
        if accepted && sync {
            // L'arrêt fatal doit toujours attendre sa ligne, sans garder le verrou de comptage.
            dispatchPrecondition(condition: .notOnQueue(queue))
            work.wait()
        }
    }

    /// Écrit en fin de journal (rotation à 5 Mo, DEC-06 B) ; rien si la mise à l'écart n'a pas réussi. Sur la file.
    private static func append(_ text: String) { store.appendJournal(text) }

    /// DEC-07 A, condition d'accès (réunion DIAG du 25/11, arbitrage D1) : les fichiers écrits avant ce format
    /// (titres, chemins, préfixes d'empreinte, noms de modèles importés) sont déplacés vers un nom libre de leur
    /// famille, sans jamais effacer ni écraser. Tant que ce n'est pas fait, aucune écriture, lecture ni partage
    /// (`filesReady`) ; nouvel essai au lancement suivant.
    private static func migrateOldFiles() -> Bool {
        let defaults = UserDefaults.standard
        return queue.sync {
            store.migrate(storedRevision: defaults.integer(forKey: migrationKey)) { defaults.set($0, forKey: migrationKey) } == .ready
        }
    }

    /// Fichiers de diagnostic utilisables (mise à l'écart réussie). Fixé une fois au lancement.
    static var filesReady: Bool { store.isReady }

    /// Anciens fichiers mis à l'écart d'une famille, qui existent (comptés et effacés, jamais partagés).
    static func isolatedFiles(_ family: DiagnosticFileMigration.Family) -> [URL] { store.isolated(family) }

    /// Sel des références de documents, tiré une fois par installation.
    private static func referenceSalt() -> UInt64 {
        let defaults = UserDefaults.standard
        if let stored = defaults.string(forKey: saltKey), let value = UInt64(stored) { return value }
        let value = UInt64.random(in: 1...UInt64.max)
        defaults.set(String(value), forKey: saltKey)
        return value
    }

    /// Mode diagnostic allumé ou éteint : les événements `info` des paquets suivent.
    static func updateDetail() { DiagnosticCenter.shared.setDetailed(enabled) }


    /// Tailles lues pour la bannière de taille : journal et relevé de batterie.
    static func diagnosticSizes() async -> (journal: Int, energy: Int) {
        await store.readOnDisk { store.sizes() }
    }

    /// Appelé par le coordinateur de partage après confirmation et exclusion de la présentation UIKit.
    @MainActor static func eraseUnshared(_ family: DiagnosticFileMigration.Family) async -> DiagnosticExportFiles.EraseResult? {
        guard let result = await DiagnosticExportFiles.shared.eraseUnshared(family, in: store) else { return nil }
        switch family {
        case .journal: NotificationCenter.default.post(name: .diagnosticJournalErased, object: nil)
        case .energy: NotificationCenter.default.post(name: .diagnosticEnergyErased, object: nil)
        }
        // Les retraits réussis changent les tailles même si d'autres entrées sont restées en place.
        postSizeChange()
        return result
    }

    /// Les fichiers ont changé (effacement, coupe) : la bannière de taille se remet à jour.
    static func postSizeChange() {
        NotificationCenter.default.post(name: .diagnosticFilesChanged, object: nil)
    }

    /// Fin du journal pour l'écran « Journal » (RET-045, #67). Lit sur la file du journal pour ne pas croiser une
    /// écriture ou une rotation ; à appeler hors du fil principal.
    static func tail() -> DiagnosticLogSnapshot.Tail {
        guard filesReady else { return .init(lines: [], omittedBytes: 0) }
        return queue.sync { DiagnosticLogSnapshot.readTail(from: file) }
    }

    /// Au lancement : en-tête (date, version, appareil, iOS, batterie, luminosité, réglages qui consomment) et
    /// gestionnaire d'erreurs MLX global, qui note le **message avant** l'arrêt (sinon le rapport de plantage d'iOS
    /// ne le contient pas). L'en-tête est réécrit à chaque lancement (demande du 10/11/2026) : c'est lui qui dit dans
    /// quelles conditions le journal a été produit.
    static func start() {
        Task { await DiagnosticExportFiles.shared.purgeOrphans() }
        // Avant toute ligne : ancien journal mis à l'écart, puis récepteur des paquets branché (une seule fois, avant
        // la restauration de la bibliothèque appelée juste après par `KyokashoApp`).
        _ = migrateOldFiles()
        DiagnosticCenter.shared.install(sink: { receive($0) }, salt: referenceSalt())
        // PLAN-DIAG-001 E4 (socle) : mémoire de l'issue d'un parcours ; une mesure en échec (0) donne un champ absent.
        DiagnosticJourney.installMemoryProvider { Int(footprintMB()) }
        updateDetail()
        let info = Bundle.main.infoDictionary
        let version = "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
        let memory = ProcessInfo.processInfo.physicalMemory / 1_048_576
        let device = UIDevice.current
        let battery = batteryPercent(device)
        let brightness = Int((UIScreen.main.brightness * 100).rounded())
        write(launchHeader(version: version, model: device.model, system: device.systemVersion, memoryMB: memory,
                           battery: battery, brightness: brightness),
              level: .info, area: "app")
        setErrorHandler({ message, _ in
            let text = message.map { String(cString: $0) } ?? "(sans message)"
            // Le message natif peut contenir un chemin ou un nom de modèle : le journal n'en garde que la longueur
            // (revue R2 Codex, B-MLX). Le rapport de plantage d'iOS garde le message complet via `fatalError`.
            Diagnostics.write("ERREUR FATALE MLX (message natif de \(text.count) caractères) · mémoire de l'app \(Int(Diagnostics.footprintMB())) Mo",
                              level: .erreur, area: "mlx", sync: true)
            fatalError("MLX : \(text)")
        })
    }

    /// Ligne locale d'en-tête d'un lancement, sans titre de document ni texte de page.
    private static func launchHeader(version: String, model: String, system: String, memoryMB: UInt64,
                                     battery: Double, brightness: Int) -> String {
        let defaults = UserDefaults.standard
        // Lecture IA automatique : même valeur par défaut que `DocumentScan` (« oui » tant que rien n'est réglé).
        let autoScan = defaults.object(forKey: "scan.auto") as? Bool ?? true
        // Relecture GLM-OCR : même valeur par défaut que `ReaderController.aiRereadKey`.
        let reread = defaults.object(forKey: "ocr.aiReread") as? Bool ?? true
        let furigana = defaults.bool(forKey: "reader.furigana")
        func yesNo(_ on: Bool) -> String { on ? String(localized: "oui") : String(localized: "non") }
        let level = battery < 0 ? String(localized: "inconnue") : String(format: "%.0f", battery * 100) + " %"
        let state = enabled ? String(localized: "activé") : String(localized: "désactivé")
        return "=== Lancement Kyōkasho \(version) · \(model) iOS \(system) · mémoire \(memoryMB) Mo · batterie \(level)"
            + " · luminosité \(brightness) % · lecture IA auto \(yesNo(autoScan)) · relecture GLM-OCR \(yesNo(reread))"
            + " · furigana \(yesNo(furigana)) · diagnostic \(state)"
    }

    /// Niveau de batterie (0…1), -1 si iOS ne le donne pas. La surveillance n'est allumée que le temps de la mesure
    /// quand le relevé de batterie est éteint : elle coûte des notifications périodiques.
    private static func batteryPercent(_ device: UIDevice) -> Double {
        let wasEnabled = device.isBatteryMonitoringEnabled
        if !wasEnabled { device.isBatteryMonitoringEnabled = true }
        let level = Double(device.batteryLevel)
        if !wasEnabled { device.isBatteryMonitoringEnabled = UserDefaults.standard.bool(forKey: EnergyMeter.enabledKey) }
        return level
    }

    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    /// Mesure une étape (mode diagnostic) : durée et mémoire avant / après.
    static func measure<T>(_ name: String, _ area: String = "app", _ body: () async throws -> T) async rethrows -> T {
        let start = Date()
        // Fenêtre automatique (E2b) : la trace et la durée seulement ; la mémoire (task_info) reste au mode manuel.
        if detailEnabled { log(enabled ? "→ \(name) (mémoire \(Int(footprintMB())) Mo)" : "→ \(name)", area) }
        do {
            let result = try await body()
            let seconds = String(format: "%.1f", Date().timeIntervalSince(start))
            remember(area, "✓ \(name) en \(seconds) s")
            if detailEnabled { log(enabled ? "✓ \(name) en \(seconds) s (mémoire \(Int(footprintMB())) Mo)" : "✓ \(name) en \(seconds) s", area) }
            return result
        } catch {
            remember(area, "✗ \(name) : \(describe(error))")
            Diagnostics.error("\(name) : \(describe(error))", area)
            throw error
        }
    }

    // MARK: Dernières tâches (en mémoire, toujours) : journal de chaque IA dans les Réglages.

    private static let recentLock = NSLock()
    nonisolated(unsafe) private static var recentLines: [(area: String, line: String)] = []

    static func remember(_ area: String, _ line: String) {
        let time = Date().formatted(date: .abbreviated, time: .standard)
        recentLock.withLock {
            recentLines.append((area, "\(time)  \(line)"))
            if recentLines.count > 300 { recentLines.removeFirst(recentLines.count - 300) }
        }
    }

    /// Les plus récentes d'abord.
    static func recent(areas: Set<String>, limit: Int = 30) -> [String] {
        recentLock.withLock { Array(recentLines.filter { areas.contains($0.area) }.map(\.line).reversed().prefix(limit)) }
    }
}

/// L'utilisateur vient d'effacer un fichier de diagnostic : la bannière de taille se remet à jour sans attendre.
extension Notification.Name {
    static let diagnosticFilesChanged = Notification.Name("fr.noxygen59.kyokasho.diagnosticFilesChanged")
    static let diagnosticJournalErased = Notification.Name("fr.noxygen59.kyokasho.diagnosticJournalErased")
    static let diagnosticEnergyErased = Notification.Name("fr.noxygen59.kyokasho.diagnosticEnergyErased")
}

/// Réglages → Aide et informations → Aide au diagnostic.
struct DiagnosticsSection: View {
    private struct Overview {
        let lastSession: DiagnosticJournalAnalysis.SessionEvidence?
    }

    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(Diagnostics.enabledKey) private var enabled = false
    @AppStorage(DiagnosticMetricKit.enabledKey) private var metricKit = false
    @AppStorage(EnergyMeter.enabledKey) private var energy = false
    @State private var showLog = false
    @State private var showEnergy = false
    @State private var showReadingExport = false
    @State private var overview = DiagnosticReadState<Overview>()
    @State private var refreshID = UUID()

    var body: some View {
        Section {
            sessionReport
            Toggle("Mode diagnostic", isOn: $enabled)
                .onChange(of: enabled) { _ in
                    DiagnosticCPU.updateActivation()
                    DiagnosticMainThreadMonitor.updateActivation()
                    Diagnostics.updateDetail()
                }
            #if !targetEnvironment(macCatalyst)
            // E2f (DEC-04 A) : essai facultatif, éteint par défaut.
            Toggle("Rapports d'iOS (MetricKit, essai)", isOn: $metricKit)
                .onChange(of: metricKit) { _ in DiagnosticMetricKit.apply() }
            #endif
            if Diagnostics.filesReady {
                Button { showLog = true } label: {
                    Label("Voir le journal", systemImage: "doc.text.magnifyingglass")
                }
                DiagnosticExportButton()
            } else {
                // Mise à l'écart des anciens fichiers ratée (PLAN-DIAG-001, DEC-07) : ni journal, ni lecture, ni partage.
                Label("Anciens diagnostics non isolés : aucun nouveau journal ni partage. Relance l'app pour réessayer.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            }
            DiagnosticEraseButton(family: .journal)
        } header: {
            Text("Diagnostic")
        } footer: {
            if !Diagnostics.filesReady {
                // Bloqué (DEC-07) : aucune invitation à partager, ni ici ni par l'app Fichiers.
                Text("D'anciens fichiers de diagnostic n'ont pas pu être mis à l'écart : ne les partage pas, même depuis l'app Fichiers.")
            } else {
                Text("Les erreurs sont toujours notées. Pour demander de l’aide, partage le diagnostic filtré, pas les fichiers bruts. Rien ne part tout seul.")
            }
        }
        .sheet(isPresented: $showLog, onDismiss: refreshOverview) { DiagnosticLogView() }
        .task(id: refreshID) { await loadOverview() }
        .onChange(of: scenePhase) { if $0 == .active { refreshOverview() } }
        .onReceive(NotificationCenter.default.publisher(for: .diagnosticFilesChanged)) { _ in refreshOverview() }
        Section {
            Toggle("Relevé de batterie", isOn: $energy)
                .onChange(of: energy) { EnergyMeter.shared.setEnabled($0) }
            if Diagnostics.filesReady {
                Button { showEnergy = true } label: { Label("Voir le résumé", systemImage: "battery.75") }
            }
            DiagnosticEraseButton(family: .energy)
        } header: {
            Text("Batterie")
        } footer: {
            if !Diagnostics.filesReady {
                Text("Relevé suspendu : d'anciens fichiers de diagnostic n'ont pas pu être mis à l'écart. Ne les partage pas, même depuis l'app Fichiers.")
            } else {
            #if targetEnvironment(macCatalyst)
            Text("Note chaque minute le niveau de batterie, la chaleur et ce que fait l'app (lecture, IA, analyse), pour savoir quelle fonction consomme. Pour une mesure utile : luminosité fixe, MacBook débranché, au moins 15 minutes par activité. Le fichier reste sur ce MacBook.")
            #else
            Text("Note chaque minute le niveau de batterie, la chaleur et ce que fait l'app (lecture, IA, analyse), pour savoir quelle fonction consomme. Pour une mesure utile : luminosité fixe, iPad débranché, au moins 15 minutes par activité. Le fichier reste sur l'iPad (Fichiers → Kyōkasho → Diagnostics → energie.csv).")
            #endif
            }
        }
        .sheet(isPresented: $showEnergy, onDismiss: refreshOverview) { EnergySummaryView() }
        Section {
            Button { showReadingExport = true } label: {
                Label("Extraire les lectures OvisOCR2 d'un document", systemImage: "doc.plaintext")
            }
        } header: {
            Text("Lectures IA")
        } footer: {
            Text("Crée un seul fichier texte avec tout ce qu'OvisOCR2 a lu dans le document choisi. Le fichier contient le texte de ton livre : ne le publie pas.")
        }
        .sheet(isPresented: $showReadingExport) { OvisReadingExportView() }
    }
}

extension DiagnosticsSection {
    /// Le constat en mémoire reste prioritaire ; le chargement disque ne relit pas le marqueur E2.
    @ViewBuilder var sessionReport: some View {
        let launch = DiagnosticSessionController.shared.launchReport
        if launch != .none || overview.value != nil || !Diagnostics.filesReady {
            DiagnosticSessionSummary(session: .init(launchReport: launch, retained: overview.value?.lastSession))
        }
        // E2b : détail temporaire du journal (le réglage « Mode diagnostic » ne change pas).
        if let window = DiagnosticSessionController.shared.detailWindow, window.isActive(at: Date()) {
            Label(String(localized: "Journal détaillé automatiquement jusqu'à \(window.until.formatted(date: .abbreviated, time: .shortened))."),
                  systemImage: "doc.text.magnifyingglass")
        }
    }

    private func refreshOverview() {
        overview.invalidate()
        refreshID = UUID()
    }


    private func loadOverview() async {
        guard !Task.isCancelled else { return }
        let ticket = overview.invalidate()
        let revision = Diagnostics.store.journalRevision
        let launch = DiagnosticSessionController.shared.launchReport
        let history = launch == .none && Diagnostics.filesReady ? await Diagnostics.store.readJournal()?.latestSession : nil
        overview.publish(.init(lastSession: history), for: ticket,
                         sourceIsCurrent: revision == Diagnostics.store.journalRevision)
    }
}

/// Les deux actions confirment la famille ; un retrait incomplet ne retire jamais le bouton de réessai.
private struct DiagnosticEraseButton: View {
    let family: DiagnosticFileMigration.Family
    @ObservedObject private var share = DiagnosticShareCoordinator.shared
    @State private var confirm = false
    /// D-1 : la dernière confirmation a été refusée ; effacé dès qu'on touche de nouveau le bouton.
    @State private var refused = false

    private var title: LocalizedStringKey {
        family == .journal ? "Effacer le journal" : "Effacer le relevé"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(title, role: .destructive) { refused = false; confirm = true }
                .disabled(share.eraseUnavailable)
                .confirmationDialog(title, isPresented: $confirm, titleVisibility: .visible) {
                    Button(title, role: .destructive) { Task { refused = !(await share.erase(family)) } }
                    Button("Annuler", role: .cancel) {}
                } message: {
                    switch family {
                    case .journal:
                        Text("Le journal courant, le précédent et les anciens journaux isolés seront effacés. De nouvelles traces peuvent apparaître.")
                    case .energy:
                        Text("Le relevé de batterie et les anciens relevés isolés seront effacés. Si le relevé reste activé, de nouvelles mesures peuvent apparaître.")
                    }
                }
            if share.incompleteErases.contains(family) { incompleteNotice }
            if refused { refusedNotice }
        }
    }

    private var refusedNotice: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Effacement non lancé", systemImage: "hand.raised")
            Text("Un partage du diagnostic est ouvert, peut-être dans une autre fenêtre, ou un effacement est déjà en cours. Ferme la fenêtre de partage, puis réessaie.")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    // L'avis reste visible auprès du bouton, même si le dialogue de confirmation est encore en train de se fermer.
    private var incompleteNotice: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Effacement incomplet", systemImage: "exclamationmark.triangle")
            if family == .journal {
                Text("Le journal ou la copie privée du diagnostic n’a pas pu être entièrement effacé. Réessaie avec « Effacer le journal ».")
            } else {
                Text("Le relevé ou la copie privée du diagnostic n’a pas pu être entièrement effacé. Réessaie avec « Effacer le relevé ».")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}

/// Choix du document, puis fichier texte de ses lectures OvisOCR2, à partager.
private struct OvisReadingExportView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var working: String?
    @State private var message: String?
    @State private var file: SharedFile?
    /// Pages lues par document, comptées à l'ouverture et hors du fil principal.
    @State private var readCounts: [String: Int] = [:]

    var body: some View {
        NavigationStack {
            List {
                if let message {
                    Label(message, systemImage: "info.circle").foregroundStyle(.secondary)
                }
                Section {
                    ForEach(model.documents) { document in
                        let read = readCounts[document.id]
                        Button { export(document) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(document.title).foregroundStyle(read == 0 ? Atelier.textTertiary : Atelier.textPrimary)
                                    if let read {
                                        Text(read == 0 ? String(localized: "Aucune page lue : rien à extraire")
                                                       : String(localized: "\(read) / \(document.pageCount) pages lues : prêt à extraire"))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if working == document.id { ProgressView() }
                            }
                        }
                        .disabled(working != nil || read == 0)
                    }
                } footer: {
                    Text("Touche un document : le fichier se prépare, puis la fenêtre de partage s'ouvre pour l'enregistrer ou l'envoyer.")
                }
            }
            .task {
                let ids = model.documents.map(\.id)
                let reader = ModelSpec.ovisocr2.id
                readCounts = await Task.detached(priority: .userInitiated) {
                    Dictionary(uniqueKeysWithValues: ids.map { ($0, DocumentAITextStore.pageCount(documentId: $0, reader: reader)) })
                }.value
            }
            .navigationTitle("Lectures OvisOCR2")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fermer") { dismiss() } }
            }
        }
        .sheet(item: $file) { ActivityShareSheet(url: $0.url) }
    }

    private func export(_ document: LibraryDocument) {
        working = document.id
        message = nil
        let reader = ModelSpec.ovisocr2.id
        Task {
            // Hors du fil principal : un gros manuel, c'est des centaines de fichiers à lire.
            let result = await Task.detached(priority: .userInitiated) { () -> Result<URL?, Error> in
                let pages = (0..<document.pageCount).compactMap { page -> AIReadingExport.Page? in
                    DocumentAITextStore.read(documentId: document.id, reader: reader, page: page)
                        .map { AIReadingExport.Page(label: document.pageLabel(page), text: $0) }
                }
                guard !pages.isEmpty else { return .success(nil) }
                let text = AIReadingExport.text(title: document.title, reader: reader, totalPages: document.pageCount, pages: pages)
                return Result { try AIReadingExport.write(text, title: document.title, reader: reader) }
            }.value
            working = nil
            switch result {
            case .success(let url?): file = SharedFile(url: url)
            case .success(nil): message = String(localized: "OvisOCR2 n'a encore lu aucune page de « \(document.title) ».")
            case .failure(let error):
                message = String(localized: "Extraction impossible : \(error.localizedDescription)")
                Diagnostics.error("extraction des lectures : \(Diagnostics.describe(error))", "diagnostic")
            }
        }
    }
}
