// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Charts
import Darwin
import DiagnosticKit
import QuartzCore
import GLMOCRKit
import ReaderCore
import SwiftUI

/// Mesures de l'app (pas du système entier) : CPU des fils de l'app, mémoire comptée par iOS (`phys_footprint`,
/// celle qui déclenche les fermetures), images par seconde. API publiques de Mach et `CADisplayLink`.
@MainActor
final class ResourceMonitor: ObservableObject {
    static let shared = ResourceMonitor()
    static let enabledKey = "monitor.enabled"
    static let shownKey = "monitor.shown"

    struct Sample: Identifiable {
        let id: Int
        let cpu: Double
        let ramMB: Double
        let fps: Double
        /// Part du fil de l'interface, pour la liste « qui prend quoi » (PLAN-MONITEUR-LISTE-001).
        var mainCPU: Double = 0
    }

    enum Metric: String, CaseIterable, Identifiable {
        case cpu, ram, fps
        var id: String { rawValue }
        var title: String { self == .cpu ? "CPU" : self == .ram ? "RAM" : "FPS" }
        var unit: String { self == .cpu ? "%" : self == .ram ? String(localized: "Mo") : "i/s" }
        func value(_ s: Sample) -> Double { self == .cpu ? s.cpu : self == .ram ? s.ramMB : s.fps }
        func text(_ s: Sample) -> String {
            switch self {
            case .cpu: return String(format: "%.0f %%", s.cpu)
            case .ram: return String(format: String(localized: "%.0f Mo"), s.ramMB)
            case .fps: return String(format: "%.0f", s.fps)
            }
        }
        /// Gabarit de largeur : le CPU ne dépasse jamais 1000 % (8 cœurs), la RAM 9999 Mo (iPad de 8 Go), le FPS 999.
        var widestValue: String {
            switch self {
            case .cpu: return String(format: "%.0f %%", 1000.0)
            case .ram: return String(format: String(localized: "%.0f Mo"), 9999.0)
            case .fps: return "999"
            }
        }
    }

    @Published private(set) var samples: [Sample] = []
    /// Activités du dernier relevé. Une seule lecture du registre par seconde : un second lecteur fausserait les parts.
    @Published private(set) var activities: [ActivityLedger.Row] = []
    /// Historique du tableau de bord, relevé seulement moniteur affiché.
    private(set) var log = PerformanceLog.decode(UserDefaults.standard.data(forKey: ResourceMonitor.logKey))
    static let logKey = "stats.v2.performance"
    private var timer: Timer?
    private var link: CADisplayLink?
    private var frames = 0
    private var lastTick = CACurrentMediaTime()
    private var counter = 0
    private var users = 0
    /// Blocages depuis le lancement, moniteur affiché. Jamais publié : `samples` redessine déjà la liste une fois par seconde.
    private(set) var stalls = ScreenStalls()

    var last: Sample? { samples.last }

    private init() {
        for (name, isActive) in [(UIApplication.willResignActiveNotification, false), (UIApplication.didBecomeActiveNotification, true)] {
            _ = NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.stalls.isActive = isActive }
            }
        }
    }

    /// Démarre à la première vue qui l'affiche, s'arrête à la dernière (rien ne tourne panneau fermé).
    func start() {
        users += 1
        guard users == 1 else { return }
        // Point de départ : le travail fait moniteur fermé ne doit pas compter dans le premier relevé.
        _ = ActivityCenter.shared.snapshot()
        lastTick = CACurrentMediaTime()
        frames = 0
        stalls.interrupt()
        let link = CADisplayLink(target: FrameCounter { [weak self] in
            self?.frames += 1
            self?.stalls.frame(at: CACurrentMediaTime())
        }, selector: #selector(FrameCounter.tick))
        link.add(to: .main, forMode: .common)
        self.link = link
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
    }

    func stop() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        timer?.invalidate(); timer = nil
        link?.invalidate(); link = nil
        log.finishPeak()
        saveLog()
    }

    private func saveLog() { UserDefaults.standard.set(log.encoded(), forKey: Self.logKey) }

    private func sample() {
        let now = CACurrentMediaTime()
        let fps = Double(frames) / max(now - lastTick, 0.001)
        frames = 0
        lastTick = now
        counter += 1
        // `sample` tourne sur le fil principal : son propre fil est celui de l'interface.
        let cpu = Self.cpuUsage(mainThread: pthread_mach_thread_np(pthread_self()))
        let ram = Diagnostics.footprintMB()
        samples.append(Sample(id: counter, cpu: cpu.total, ramMB: ram, fps: fps, mainCPU: cpu.main))
        if samples.count > 90 { samples.removeFirst(samples.count - 90) }
        activities = ActivityCenter.shared.snapshot()
        record(cpu: cpu, ram: ram, fps: fps)
    }

    private func record(cpu: (total: Double, main: Double), ram: Double, fps: Double) {
        var measured: [String: Double] = [:]
        for row in activities { if let seconds = row.cpuSeconds, seconds > 0 { measured[row.kind] = seconds } }
        let sample = PerformanceSample(date: Date(), cpu: cpu.total, mainThreadCPU: cpu.main, ramMB: ram, fps: fps,
                                       inReader: ReadingTimeTracker.shared.isReading, activitySeconds: measured)
        let peakEnded = log.add(sample)
        if peakEnded, let peak = log.peaks.last {
            let parts = peak.activitySeconds.map { "\($0.key) \(String(format: "%.1f", $0.value)) s" }.sorted().joined(separator: ", ")
            Diagnostics.log("pic CPU \(Int(peak.maxCPU)) % (moyenne \(Int(peak.averageCPU)) %) pendant \(peak.seconds) s, fil principal \(Int(peak.mainThreadCPU)) %, travaux finis : \(parts)", "performances")
        }
        // Une écriture toutes les minutes, ou à la fin d'un pic.
        if peakEnded || counter % 60 == 0 { saveLog() }
    }

    /// Somme de l'usage CPU des fils de l'app (100 % = un cœur plein).
    nonisolated static func cpuPercent() -> Double { cpuUsage().total }

    /// Somme de l'usage CPU des fils de l'app, et part de `mainThread`, le fil de l'interface s'il est donné.
    nonisolated static func cpuUsage(mainThread: mach_port_t? = nil) -> (total: Double, main: Double) {
        var threads: thread_act_array_t?
        var count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &threads, &count) == KERN_SUCCESS, let threads else { return (0, 0) }
        defer {
            // Une référence de port par fil, à rendre, puis le tableau lui-même.
            for i in 0..<Int(count) { mach_port_deallocate(mach_task_self_, threads[i]) }
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: threads)),
                          vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
        }
        var total = 0.0, main = 0.0
        for i in 0..<Int(count) {
            var info = thread_basic_info()
            var size = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
            let result = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                    thread_info(threads[i], thread_flavor_t(THREAD_BASIC_INFO), $0, &size)
                }
            }
            guard result == KERN_SUCCESS, info.flags & TH_FLAGS_IDLE == 0 else { continue }
            let usage = Double(info.cpu_usage) / Double(TH_USAGE_SCALE) * 100
            total += usage
            if threads[i] == mainThread { main = usage }
        }
        return (total, main)
    }

}

/// Cible du `CADisplayLink` (qui retient sa cible) : compte les images.
private final class FrameCounter: NSObject {
    let onFrame: () -> Void
    init(_ onFrame: @escaping () -> Void) { self.onFrame = onFrame }
    @objc func tick() { onFrame() }
}

/// Moniteur de ressources, petit par défaut : CPU, RAM et FPS sur une ligne. La flèche déroule la courbe de la
/// mesure choisie (touchée parmi les trois), avec une animation. Recette 1.3.2 (62), L9 : dans le lecteur, il est
/// rangé dans la barre du haut à droite et se déroule **vers le bas** ; dans la bibliothèque, il reste en bas à
/// gauche (`ActivityDock`) et se déroule vers le haut. La courbe est à 50 % d'opacité, avec un fondu vers son bord
/// extérieur ; les valeurs restent nettes.
struct ResourceMonitorPanel: View {
    /// `true` : sous la barre du lecteur (la courbe s'ouvre en dessous) ; `false` : en bas d'écran (au-dessus).
    var expandsDown = false
    /// Prend toute la largeur proposée (sous la capsule d'actions du lecteur) ; sinon, la taille de son contenu.
    var fillsWidth = false
    /// Dans la capsule d'actions du lecteur : pas de fond ni de bord à lui, la capsule s'allonge.
    var embedded = false
    /// Accueil seulement : la liste des activités, relevée tant que le panneau reste déplié.
    var showsActivities = false
    /// Colonne étroite de l'accueil illustré : une valeur par ligne.
    var stacked = false
    /// Posé sur l'image d'un accueil : replié, une ligne ; déplié, une petite courbe puis une valeur par ligne.
    var onArt = false
    /// Hauteur au-delà de laquelle la liste des activités défile, pour ne pas couvrir les commandes sous le panneau.
    var activitiesHeight: CGFloat?
    /// Lecteur : la liste garde toujours cette hauteur et défile dedans, pour que le panneau déplié ne grandisse pas
    /// quand des lignes apparaissent (NOxygen59, 18/12/2026 : « une liste déroulante dans la liste déroulante »).
    var fixedActivitiesHeight = false
    /// Jamais observé ici : le panneau, donc tout l'accueil autour, se recalculait à chaque relevé (140 ms par seconde, app au
    /// repos, 29/12/2026). Seuls `MonitorValue` et `MonitorChart`, posés dans un cadre qui ne change pas, suivent les mesures.
    private let monitor = ResourceMonitor.shared
    @AppStorage(ResourceMonitor.shownKey) private var shown = false
    @AppStorage("monitor.detailed") private var detailed = false
    /// La liste « qui prend quoi » se replie seule, graphique gardé (NOxygen59, 18/12/2026). Choix gardé.
    @AppStorage("monitor.listShown") private var listShown = true
    @AppStorage("monitor.metric") private var metric = ResourceMonitor.Metric.cpu
    @State private var listHeight: CGFloat = 32
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Lu pour être redessiné quand la palette change (voir `EnvironmentValues.themeRevision`) : sans cela, le texte
    /// gardait l'encre claire d'un thème sombre sur un thème clair (recette iPad 1.5.1, point 1.1).
    @Environment(\.themeRevision) private var themeRevision
    var body: some View {
        let _ = themeRevision
        VStack(alignment: .leading, spacing: 6) {
            if onArt {
                artPanel
            } else {
                if detailed && !expandsDown { chart }
                header
                if detailed && expandsDown { chart }
            }
            if detailed && showsActivities {
                Button { listShown.toggle() } label: {
                    Label { Text("Détail") } icon: { Image(systemName: listShown ? "chevron.down" : "chevron.right") }
                        .font(Atelier.font(11, weight: .semibold)).foregroundStyle(Atelier.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(listShown ? Text("Replier le détail") : Text("Déplier le détail"))
            }
            if detailed && showsActivities && listShown {
                if let activitiesHeight {
                    ScrollView { MonitorActivityList().background(GeometryReader { list in
                        Color.clear.onAppear { listHeight = list.size.height }.onChange(of: list.size.height) { listHeight = $0 }
                    }) }
                    .frame(height: fixedActivitiesHeight ? activitiesHeight : min(listHeight, activitiesHeight)).padding(.trailing, 8).padding(.bottom, 4)
                    .transition(unfoldTransition)
                } else {
                    MonitorActivityList().transition(unfoldTransition)
                }
            }
        }
        .font(.system(size: 11, weight: .semibold, design: .monospaced))
        .foregroundStyle(Atelier.textPrimary)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
        // Pendant que la forme s'élargit et s'allonge, rien ne dépasse de ses bords (ouverture jugée bizarre par NOxygen59,
        // 07/11/2026 : courbe et liste surgissaient pleines, par-dessus le panneau encore étroit). Découpe avant le fond,
        // pour garder son ombre.
        // Même forme que le fond (`MonitorBackground` → `atelierPanel(radius: 14)`), angles droits ou chanfreins compris
        // (relecture 1.5.3, L2).
        .clipShape(StyledPanelShape(radius: embedded ? 0 : 14, kind: AppStyle.current.panelShape))
        .modifier(MonitorBackground(embedded: embedded))
        // Même ressort que la capsule : la courbe se déroule dans le prolongement du même mouvement.
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.9), value: detailed)
        .onAppear { monitor.start() }
        .onDisappear { monitor.stop() }
    }

    /// Déplié dans la colonne de l'accueil (300 pt), les trois valeurs ne tiennent plus à côté des deux boutons : elles
    /// passent sur leur propre ligne, à parts égales, au lieu d'être tassées (recette iPad 1.5.0, point 1.10).
    private var valuesOnOwnRow: Bool { fillsWidth && detailed && showsActivities }

    @ViewBuilder
    private var header: some View {
        if stacked {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 0) {
                    MonitorLogo().font(Atelier.font(16, weight: .semibold))
                    Spacer(minLength: 0)
                    headerButtons
                }
                VStack(spacing: 8) { values(stretched: true) }
                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
                    .padding(.bottom, 6)
            }
            .buttonStyle(.plain)
        } else if valuesOnOwnRow {
            twoRows
        } else if fillsWidth && showsActivities {
            // Accueil en Slide Over : une seule ligne y était plus large que la fenêtre et poussait tout l'accueil.
            ViewThatFits(in: .horizontal) { oneRow; twoRows }
        } else {
            oneRow
        }
    }

    @ViewBuilder
    private var artPanel: some View {
        HStack(spacing: 7) {
            MonitorLogo()
            if detailed { Text("Moniteur").font(Atelier.font(13, weight: .bold)) } else { values(stretched: false) }
            Spacer(minLength: 0)
            headerButtons
        }
        .buttonStyle(.plain)
        if detailed {
            MonitorChart { s in
                AreaMark(x: .value("t", s.id), y: .value(metric.title, metric.value(s))).foregroundStyle(Atelier.Tint.read.opacity(0.3))
                LineMark(x: .value("t", s.id), y: .value(metric.title, metric.value(s))).foregroundStyle(Atelier.Tint.read)
            }
            .chartYAxis { AxisMarks { _ in AxisGridLine() } }
            .frame(height: 48).padding(.trailing, 8)
            .accessibilityLabel("\(metric.title), 90 dernières secondes")
            .transition(unfoldTransition)
            VStack(spacing: 2) { values(stretched: true) }.font(.system(size: 13, weight: .semibold, design: .monospaced))
                .buttonStyle(.plain).padding(.trailing, 8).padding(.bottom, 4)
                .transition(unfoldTransition)
        }
    }

    private var twoRows: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                MonitorLogo()
                Spacer(minLength: 4)
                headerButtons
            }
            .buttonStyle(.plain)
            HStack(spacing: 4) { values(stretched: true) }
        }
    }

    private var oneRow: some View {
        HStack(spacing: 8) {
            MonitorLogo()
            values(stretched: false)
            if fillsWidth { Spacer(minLength: 4) }
            headerButtons
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func values(stretched: Bool) -> some View {
        ForEach(ResourceMonitor.Metric.allCases) { value($0, stretched: stretched) }
    }

    @ViewBuilder
    private var headerButtons: some View {
        // Cibles de 40 pt au doigt, écartées : la croix touchée par erreur fermait le moniteur à côté du panneau OCR.
        Button { detailed.toggle() } label: {
            Image(systemName: "chevron.down")
                .font(Atelier.font(14, weight: .bold))
                .rotationEffect(.degrees((detailed ? 180 : 0) + (expandsDown || onArt ? 0 : 180)))
                .frame(width: 40, height: 32)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(detailed ? String(localized: "Replier le graphique") : String(localized: "Dérouler le graphique"))
        Button { shown = false } label: {
            Image(systemName: "xmark")
                .font(Atelier.font(14, weight: .bold))
                .frame(width: 40, height: 32)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Fermer le moniteur")
        .padding(.trailing, 6)
    }

    private var chart: some View {
        MonitorChart { s in
            LineMark(x: .value("t", s.id), y: .value(metric.title, metric.value(s)))
                .foregroundStyle(Atelier.Tint.read)
                .interpolationMethod(.monotone)
            AreaMark(x: .value("t", s.id), y: .value(metric.title, metric.value(s)))
                .foregroundStyle(Atelier.Tint.read.opacity(0.3))
        }
        .chartYAxis { AxisMarks(position: .leading) { _ in AxisGridLine(); AxisValueLabel() } }
        .padding(.top, 8) // le chiffre du haut dépasse du graphique : le fondu le coupait en deux
        .frame(width: fillsWidth ? nil : 260, height: 110)
        .frame(maxWidth: fillsWidth ? .infinity : nil)
        // Seul le graphique est atténué : 50 %, avec un fondu vers son bord extérieur.
        .opacity(0.5)
        .mask(LinearGradient(colors: [.clear, .black, .black], startPoint: expandsDown ? .bottom : .top,
                             endPoint: expandsDown ? .top : .bottom))
        .overlay(alignment: expandsDown ? .bottomTrailing : .topTrailing) {
            Text("90 s · \(metric.unit)").font(.caption2).foregroundStyle(Atelier.textTertiary)
        }
        .accessibilityLabel("\(metric.title), 90 dernières secondes")
        // Révélée par le haut (la forme qui la porte s'allonge), sans glisser par-dessus les valeurs.
        .transition(unfoldTransition)
    }

    /// Ouverture en deux temps : la forme du panneau s'agrandit d'abord, puis courbe et activités apparaissent en fondu ;
    /// à la fermeture, elles s'effacent vite avant que la forme se replie. L'ancienne transition (échelle 1) ne faisait
    /// qu'un fondu simultané à l'élargissement.
    private var unfoldTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.22).delay(0.2)),
                           removal: .opacity.animation(.easeIn(duration: 0.1)))
    }

    /// Valeur de l'en-tête ; en mode détaillé, la toucher choisit la courbe affichée (mesure choisie mise en avant).
    @ViewBuilder
    private func value(_ m: ResourceMonitor.Metric, stretched: Bool = false) -> some View {
        let label = HStack(spacing: 3) {
            Text(m.title).foregroundStyle(detailed && metric == m ? Atelier.Tint.read : Atelier.textTertiary)
            if stacked || (onArt && detailed) { Spacer(minLength: 4) }
            // Largeur fixe, celle de la plus grande valeur possible (police à chasse fixe) : la barre du lecteur ne
            // bouge plus de gauche à droite quand les chiffres changent (demande de NOxygen59, 08/12/2026).
            Text(m.widestValue).hidden().overlay(alignment: .trailing) { MonitorValue(metric: m) }
        }
        .lineLimit(1)
        .fixedSize(horizontal: !stacked && !(onArt && detailed), vertical: true)
        if detailed {
            Button { metric = m } label: {
                label.padding(.horizontal, 5).padding(.vertical, 2)
                    .frame(maxWidth: stretched ? .infinity : nil)
                    .background(metric == m ? Atelier.Tint.read.opacity(0.15) : .clear, in: Capsule())
            }
            .accessibilityLabel("Courbe \(m.title)")
            .accessibilityAddTraits(metric == m ? .isSelected : [])
        } else {
            label
        }
    }
}

/// Chiffre du moniteur, seul à changer chaque seconde. Avant la première mesure, un tiret.
private struct MonitorValue: View {
    let metric: ResourceMonitor.Metric
    @ObservedObject private var monitor = ResourceMonitor.shared

    var body: some View { Text(monitor.last.map(metric.text) ?? "–") }
}

/// Courbe du moniteur : `Color.clear` donne la place, la courbe se dessine par-dessus sans rien demander à la page.
private struct MonitorChart<Marks: ChartContent>: View {
    @ChartContentBuilder let marks: (ResourceMonitor.Sample) -> Marks

    var body: some View { Color.clear.overlay { Live(marks: marks) } }

    private struct Live: View {
        let marks: (ResourceMonitor.Sample) -> Marks
        @ObservedObject private var monitor = ResourceMonitor.shared

        var body: some View { Chart(monitor.samples, content: marks).chartXAxis(.hidden) }
    }
}

/// Bas gauche de la bibliothèque et du lecteur (#47) : le moniteur (s'il est affiché), puis les pastilles des IA
/// locales, qui sortent de sa droite en glissant (sans mouvement si « Réduire les animations » est activé).
struct ActivityDock: View {
    /// Lecteur : le moniteur est dans la barre du haut (recette 62, L9) ; seules les pastilles restent ici.
    var showsMonitor = true
    @AppStorage(ResourceMonitor.enabledKey) private var monitorEnabled = false
    @AppStorage(ResourceMonitor.shownKey) private var monitorShown = false

    /// Lu pour être redessiné quand la palette change (voir `EnvironmentValues.themeRevision`) : sans cela, le texte
    /// gardait l'encre claire d'un thème sombre sur un thème clair (recette iPad 1.5.1, point 1.1).
    @Environment(\.themeRevision) private var themeRevision
    var body: some View {
        let _ = themeRevision
        HStack(alignment: .bottom, spacing: 6) {
            if showsMonitor && monitorEnabled && monitorShown {
                ResourceMonitorPanel().transition(.opacity)
            }
            AITaskPill()
        }
    }
}

/// Fond du moniteur : le sien quand il est seul (accueil), aucun quand il prolonge la capsule d'actions.
private struct MonitorBackground: ViewModifier {
    let embedded: Bool
    func body(content: Content) -> some View {
        if embedded { content } else { content.atelierPanel(radius: 14) }
    }
}

/// Détail du panneau déplié de l'accueil. Le total CPU et mémoire reste celui de toute l'app, en tête du panneau.
/// iPadOS ne donne ni le CPU ni la mémoire par fonction. Chaque valeur dit donc d'où elle vient : « mesuré » pour le temps
/// processeur du travail instrumenté, compté à la fin de chaque travail et donc jamais retranché du total instantané, « estimé » pour les images d'après leurs dimensions, « compteur MLX » pour le chiffre
/// partagé de MLX. La mémoire reste affichée à part, jamais soustraite : ces compteurs ne mesurent pas la même chose.
private struct MonitorActivityList: View {
    @ObservedObject private var monitor = ResourceMonitor.shared
    @ObservedObject private var tasks = AITaskCenter.shared
    @State private var modelMB: Int?
    @State private var modelName: String?
    @State private var cacheMB = 0

    /// Lu pour être redessiné quand la palette change (voir `EnvironmentValues.themeRevision`) : sans cela, le texte
    /// gardait l'encre claire d'un thème sombre sur un thème clair (recette iPad 1.5.1, point 1.1).
    @Environment(\.themeRevision) private var themeRevision
    var body: some View {
        let _ = themeRevision
        let lines = breakdown
        VStack(alignment: .leading, spacing: 4) {
            ForEach(measures, id: \.title) { line($0.title, detail: nil, value: $0.value) }
            if lines.allSatisfy(\.isRest) {
                Text("Aucune tâche coûteuse en cours").foregroundStyle(Atelier.textSecondary)
            }
            ForEach(lines, id: \.title) { row in
                // Sans chiffre, le détail sert de valeur : pas de doublon sous le titre.
                line(row.title, detail: row.cpu == nil && row.memoryMB == nil ? nil : row.detail, value: value(row))
            }
            if let last = monitor.last {
                // Le compteur MLX est partagé, et compte autrement que l'empreinte : rien n'en est soustrait (contre-revue de ff60a3a).
                line("phys_footprint (total)", detail: nil, value: String(localized: "\(Int(last.ramMB)) Mo"))
            }
        }
        .font(Atelier.font(11))
        .foregroundStyle(Atelier.textPrimary)
        .onAppear(perform: refresh)
        .onChange(of: monitor.last?.id) { _ in refresh() }
    }

    /// Lignes de la maquette 1.9.1, dans son ordre. Un tiret : iPadOS ne donne pas la valeur, ou rien n'est encore mesuré.
    private var measures: [(title: String, value: String)] {
        let stalls = monitor.stalls
        return [
            (String(localized: "Mémoire restante"), SupertonicSpeaker.availableMemory().map { String(localized: "\(Int($0 / 1_048_576)) Mo") } ?? "–"),
            (String(localized: "Chaleur"), EnergyLog.thermalName(ProcessInfo.processInfo.thermalState.rawValue)),
            (String(localized: "Blocages"), stalls.count == 0 ? "0" : "\(stalls.count), \(stalls.worstMs) ms"),
            (String(localized: "Ouverture du livre"), duration("lecteur_ouverture")),
            (String(localized: "Recherche d'un mot"), duration("dictionnaire_recherche")),
        ]
    }

    private func duration(_ journey: String) -> String {
        guard let ms = DiagnosticJourney.lastDurationMs(journey) else { return "–" }
        return ms < 100 ? "\(ms) ms" : "\((Double(ms) / 1_000).formatted(.number.precision(.fractionLength(1)))) s"
    }

    /// Qui prend quoi (PLAN-MONITEUR-LISTE-001), sous les noms techniques (demande de NOxygen59, 18/12/2026).
    /// CPU en % : seulement le fil principal, mesuré au même instant que le total. Les travaux du registre (`kyo.<type>`)
    /// ne donnent leur temps processeur qu'à la fin : affiché en secondes finies, jamais converti en % (revue Codex :
    /// 3 s finies d'un coup faisaient 300 %). Mémoire : compteur MLX (toute l'IA ensemble) et caches d'images estimés.
    /// Le reste est la différence avec le total, jamais négative ; sa mémoire n'est qu'approchée (compteurs différents).
    private var breakdown: [MonitorBreakdown.Line] {
        guard let last = monitor.last else { return [] }
        var usages = monitor.activities.map { row in
            MonitorBreakdown.Usage(
                title: "kyo.\(row.kind)",
                detail: row.cpuSeconds.map { String(format: String(localized: "%.2f s de calcul finies"), $0) }
                    ?? String(localized: "\(Int(row.busyShare * 100)) % du temps"))
        }
        usages.append(.init(title: "main thread (UI)", cpu: last.mainCPU))
        // Numérotées : deux tâches de même titre ne fusionnent pas (relecture finale Codex, 1.8.2).
        for (n, job) in tasks.jobs.enumerated() {
            usages.append(.init(title: "AITaskCenter #\(n + 1) · \(job.title)",
                                detail: job.progress.map { "\($0.done)/\($0.total)" } ?? job.activity))
        }
        if let modelName {
            usages.append(.init(title: "MLX GPU active", detail: modelName, memoryMB: modelMB))
        }
        if cacheMB > 0 {
            usages.append(.init(title: "ToneCache + ScanSharpening", memoryMB: cacheMB, memoryEstimated: true))
        }
        return MonitorBreakdown.lines(usages, totalCPU: last.cpu, footprintMB: Int(last.ramMB),
                                      restTitle: String(localized: "phys_footprint − attribué"))
    }

    private func value(_ row: MonitorBreakdown.Line) -> String {
        var parts: [String] = []
        if let cpu = row.cpu { parts.append(String(format: "%.0f %%", cpu)) }
        if let mb = row.memoryMB { parts.append(row.memoryEstimated ? String(localized: "≈ \(mb) Mo") : String(localized: "\(mb) Mo")) }
        return parts.isEmpty ? (row.detail ?? String(localized: "en cours")) : parts.joined(separator: "  ")
    }

    private func refresh() {
        cacheMB = (ToneCache.estimatedBytes + ScanSharpening.estimatedBytes) / 1_048_576
        Task {
            let status = await GLMOCREngine.status()
            modelName = status.loaded?.lastPathComponent
            modelMB = status.loaded == nil ? nil : status.gpuActiveMB
        }
    }

    private func line(_ title: String, detail: String?, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            VStack(alignment: .leading, spacing: 0) {
                Text(ui: title).lineLimit(1)
                if let detail { Text(ui: detail).foregroundStyle(Atelier.textTertiary).lineLimit(1) }
            }
            Spacer(minLength: 4)
            Text(ui: value).foregroundStyle(Atelier.textSecondary).lineLimit(1)
        }
    }
}

/// Logo du moniteur : un clic ouvre une petite fenêtre qui dit ce que veut dire chaque nom de la liste (NOxygen59,
/// 18/12/2026). Elle se ferme dès que le pointeur (souris, trackpad) en sort, ou d'un toucher ailleurs.
private struct MonitorLogo: View {
    @State private var open = false

    /// Noms techniques du moniteur et leur sens. Nom et sens sont des clés du catalogue, lues telles quelles (sans
    /// format : le « % » du texte n'est pas un paramètre) ; un nom sans traduction reste tel quel.
    static let glossary: [(name: String, meaning: String)] = [
        ("CPU", "Somme des fils de l'app. 100 % = un cœur plein ; 8 cœurs, donc 800 % au plus."),
        ("RAM · phys_footprint", "Mémoire comptée par iPadOS pour l'app. C'est elle qui fait fermer l'app si elle dépasse la limite."),
        ("Mémoire restante", "Ce que l'app peut encore prendre avant que l'iPad la ferme (os_proc_available_memory)."),
        ("Chaleur", "Normale, tiède, chaude ou critique (thermalState). Chaud, l'iPad ralentit de lui-même."),
        ("Blocages", "Fois où l'écran n'a pas répondu pendant plus de 250 ms, et le plus long. Compté depuis le lancement, quand le moniteur est affiché."),
        ("Ouverture, recherche", "Durée de la dernière fois : un livre, du début du chargement aux pages posées ; un mot, jusqu'à la réponse du dictionnaire."),
        ("FPS", "Images affichées par seconde (60 ou 120 au plus). Plus bas : l'écran saccade."),
        ("main thread (UI)", "Fil principal : dessine l'interface et reçoit les gestes. Chargé, l'app répond mal."),
        ("kyo.<travail>", "Travail de fond de Kyōkasho : pageRender (dessin des pages), pageText (texte), tone (teinte), sharpening (nettoyage des scans), furigana, ocr, thumbnails (miniatures), analysis, aiReading (lecture IA), study (Étudier), dictionary (recherche d'un mot), translation (traduction). En secondes de calcul finies, ou en % du temps actif."),
        ("AITaskCenter", "Tâches IA en file (lecture de page, traduction), avec leur avancement."),
        ("MLX GPU active", "Mémoire occupée par l'IA locale (MLX), tous modèles ensemble : iPadOS ne la sépare pas par modèle."),
        ("ToneCache + ScanSharpening", "Images de pages gardées en mémoire (teinte, nettoyage des scans). Estimation, d'où ≈."),
        ("phys_footprint − attribué", "Ce qui reste du total sans propriétaire connu : PDFKit, système, interface… Approché, d'où ≈."),
    ]

    var body: some View {
        Button { open.toggle() } label: {
            Image(systemName: "gauge.medium").foregroundStyle(Atelier.Tint.read).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Ce que veulent dire les noms du moniteur"))
        .appPopover(isPresented: $open) {
            // Texte agrandi ou écran bas : la liste défile au lieu d'être coupée.
            ViewThatFits(in: .vertical) {
                entries
                ScrollView { entries }
            }
            .frame(width: 340)
            // Le pointeur quitte la fenêtre : elle disparaît (rien ne se passe tant qu'il n'y est pas entré).
            .onHover { inside in if !inside { open = false } }
        }
    }

    private var entries: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Self.glossary, id: \.name) { entry in
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: Bundle.main.localizedString(forKey: entry.name, value: nil, table: nil)).font(.system(size: 12, weight: .semibold, design: .monospaced))
                    Text(verbatim: Bundle.main.localizedString(forKey: entry.meaning, value: nil, table: nil))
                        .font(Atelier.font(12)).foregroundStyle(Atelier.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
    }
}
