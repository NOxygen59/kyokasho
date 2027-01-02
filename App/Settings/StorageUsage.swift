// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Charts
import DiagnosticKit
import GLMOCRKit
import OCRKit
import ONNXOCRKit
import ReaderCore
import SwiftUI
import WebKit

/// Place prise par l'app sur l'iPad, par catégorie (Réglages → Stockage). Tailles réelles sur le disque
/// (`totalFileAllocatedSize`), calculées hors du fil principal.
enum StorageUsage {
    struct Item: Identifiable, Equatable, Sendable {
        var id: String { name }
        let name: String
        let detail: String
        let bytes: Int64
        /// P-31 : dossiers mesurés, pour le détail dépliable ; `excluded` = déjà comptés ailleurs (cas de « Autres »).
        var urls: [URL] = []
        var excluded: [URL] = []
    }

    typealias Entry = StorageDetail.Entry
    typealias Detail = StorageDetail.Result

    static func compute() -> [Item] {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let app = support.appendingPathComponent("Kyokasho", isDirectory: true)
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let documents = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let library = fm.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let models = ModelStore.shared.root

        var items: [Item] = []
        // Déjà comptés dans une catégorie précise : retirés des catégories « reste ».
        var counted: [URL] = []
        func add(_ name: String, _ detail: String, _ urls: [URL]) {
            let bytes = urls.reduce(Int64(0)) { $0 + size(of: $1) }
            counted += urls
            if bytes > 0 { items.append(Item(name: name, detail: detail, bytes: bytes, urls: urls)) }
        }

        add(String(localized: "Documents (PDF)"), String(localized: "Tes PDF importés"), [app.appendingPathComponent("Documents", isDirectory: true)])
        // Un élément par modèle d'IA installé (les petits ensemble).
        let titles = Dictionary(uniqueKeysWithValues: ([ModelSpec.ndlocr, .ppocr5, .glmocr, .ovisocr2, .qwen35chat4b, .gemma4e4bheretic, .hymt3] + ModelSpec.duoModels + LocalModels.specs()).map { ($0.id, $0.title) })
        var small: [URL] = []
        for folder in (try? fm.contentsOfDirectory(at: models, includingPropertiesForKeys: nil)) ?? [] {
            if folder.lastPathComponent == "unidic" { continue }
            if size(of: folder) >= 200 * 1_048_576 {
                add(titles[folder.lastPathComponent] ?? folder.lastPathComponent, String(localized: "Modèle d'IA"), [folder])
            } else {
                small.append(folder)
            }
        }
        add(String(localized: "Autres modèles"), String(localized: "Mise en page, nettoyage des scans…"), small)
        add(String(localized: "UniDic (furigana)"), String(localized: "Dictionnaire de MeCab"), [models.appendingPathComponent("unidic", isDirectory: true)])
        add(String(localized: "Dictionnaires"), String(localized: "Yomitan importés"), [app.appendingPathComponent("Dictionaries", isDirectory: true)])
        add(String(localized: "Analyses IA"), String(localized: "Lectures IA, traductions, rapports"), [support.appendingPathComponent("Analysis", isDirectory: true)])
        let base = ((try? fm.contentsOfDirectory(at: app, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("kyokasho.sqlite") }
        add(String(localized: "Base (OCR, notes, cartes)"), String(localized: "Textes lus, corrections, notes, surlignages, révisions"), base)
        add(String(localized: "Caches"), String(localized: "Vignettes, pages nettoyées, téléchargements (régénérables)"), [caches])
        add(String(localized: "Temporaires"), String(localized: "Exports, fichiers en cours"), [fm.temporaryDirectory])
        add(String(localized: "Fichiers exportés"), String(localized: "Gardés dans Fichiers › Kyōkasho › Exports"), [ExportWindow.folder])
        // Tout le reste du conteneur (données WebKit, réglages, journal…).
        // Même règle d'exclusion que le détail dépliable (revue Codex 4).
        let rest = [library, documents].reduce(Int64(0)) { sum, root in
            sum + StorageDetail.measure(root, excluding: StorageDetail.topmost(counted, under: root)).bytes
        }
        if rest > 0 {
            items.append(Item(name: String(localized: "Autres"), detail: String(localized: "Réglages, journal, données web"), bytes: rest,
                              urls: [library, documents], excluded: counted))
        }
        return items.sorted { $0.bytes > $1.bytes }
    }

    /// « Effacer le cache » : seulement ce que l'app sait refaire (vignettes, pages nettoyées, téléchargements de
    /// mise à jour, fichiers temporaires). Jamais : PDF, base (OCR, notes, cartes), analyses IA, modèles, UniDic,
    /// dictionnaires, réglages. Les dossiers restent (les caches les attendent), seul leur contenu part ; ce qui
    /// a bougé ou a été ajouté depuis moins de 5 min (export ou téléchargement en cours) est laissé, comme les pages
    /// préparées d'un livre ouvert ou sans hauteur de référence (`CacheCleanup.manualKeeps`). `nil` : un livre se prépare,
    /// rien n'est effacé. `update` : fichier de la mise à jour prête à partager, gardé (l'app ne le retéléchargerait qu'après
    /// un redémarrage). Rend la place libérée et la date à laquelle le dernier élément gardé pour cette raison devient effaçable, s'il y en a un.
    static func clearCaches(books: [String: CacheCleanup.Book]?, update: String? = nil) -> (bytes: Int64, recentUntil: Date?)? {
        let fm = FileManager.default
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let roots = [caches, fm.temporaryDirectory]
        let before = roots.reduce(Int64(0)) { $0 + size(of: $1) }
        let retention: TimeInterval = 300
        let recent = Date().addingTimeInterval(-retention)
        var latestKept: Date?
        func empty(_ folder: URL, depth: Int) {
            let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey, .addedToDirectoryDateKey]
            for item in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? [] {
                let values = try? item.resourceValues(forKeys: Set(keys))
                if values?.isDirectory == true, depth == 0 {
                    empty(item, depth: 1)
                } else if item.lastPathComponent != update, !CacheCleanup.manualKeeps(item.lastPathComponent, folder: folder.lastPathComponent, books: books) {
                    // Une copie garde son ancienne date de modification : la date d'ajout la dit récente.
                    let modified = max(values?.contentModificationDate ?? .distantPast, values?.addedToDirectoryDate ?? .distantPast)
                    if modified < recent {
                        try? fm.removeItem(at: item)
                    } else {
                        latestKept = max(latestKept ?? modified, modified)
                    }
                }
            }
        }
        guard ReaderController.ifNoPreparation({ roots.forEach { empty($0, depth: 0) } }) != nil else { return nil }
        let after = roots.reduce(Int64(0)) { $0 + size(of: $1) }
        return (max(0, before - after), latestKept.map { $0.addingTimeInterval(retention) })
    }

    /// Taille sur le disque d'un fichier ou d'un dossier (0 s'il n'existe pas).
    static func size(of url: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]
        if let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true {
            return Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
        }
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in e {
            guard let v = try? file.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
        }
        return total
    }

    static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// Réglages → Stockage → « Place prise par l'app » : barre empilée + légende détaillée.
struct StorageUsageView: View {
    @EnvironmentObject private var model: AppModel
    @State private var items: [StorageUsage.Item]?
    /// Numéro du relevé : un détail ouvert est recréé à chaque actualisation (P-31, revue Codex).
    @State private var generation = 0
    @State private var free: Int64?
    @State private var confirmClear = false
    @State private var clearing = false
    @State private var cleared: (bytes: Int64, recentUntil: Date?)?
    /// « Effacer le cache » refusé : un travail en cours s'en sert.
    @State private var busy = false
    @AppStorage(CacheCleaner.enabledKey) private var cleansAlone = true
    @AppStorage(CacheCleaner.lastDateKey) private var lastClean = 0.0
    @AppStorage(CacheCleaner.lastBytesKey) private var lastCleanBytes = 0.0

    private var total: Int64 { items?.reduce(0) { $0 + $1.bytes } ?? 0 }

    var body: some View {
        ThemedList {
            if let items {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(StorageUsage.format(total)).font(.title2.weight(.semibold))
                            Text("utilisés par Kyōkasho").foregroundStyle(.secondary)
                            Spacer()
                            if let free { Text("\(StorageUsage.format(free)) libres").font(.caption).foregroundStyle(.secondary) }
                        }
                        Chart(items) { item in
                            BarMark(x: .value("Taille", item.bytes), y: .value("App", "Kyōkasho"))
                                .foregroundStyle(by: .value("Catégorie", item.name))
                        }
                        .chartForegroundStyleScale(domain: items.map(\.name), range: colors(items.count))
                        .chartXAxis(.hidden)
                        .chartYAxis(.hidden)
                        .chartLegend(.hidden)
                        .frame(height: 28)
                        .clipShape(RoundedRectangle(cornerRadius: Atelier.corner(6)))
                    }
                    .padding(.vertical, 6)
                } header: { Text("Place prise") }
                Section {
                    Button(role: .destructive) {
                        busy = CacheCleaner.isBusy(model)
                        confirmClear = !busy
                    } label: {
                        HStack {
                            Label("Effacer le cache", systemImage: "trash")
                            Spacer()
                            if clearing { ProgressView() }
                        }
                    }
                    .disabled(clearing)
                } header: { Text("Vider le cache") } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if let recentUntil = cleared?.recentUntil {
                            recentCacheNotice(until: recentUntil)
                        }
                        if busy {
                            Text("Un import, une sauvegarde ou une autre tâche est en cours : réessaie après. Restauration prête ? Relance d'abord l'app.")
                        } else if let cleared {
                            Text("\(StorageUsage.format(cleared.bytes)) libérés.")
                        } else {
                            Text("Vignettes, pages nettoyées, fichiers temporaires et cache web : l'app les refait au besoin. Tes PDF, notes, textes lus, analyses et modèles restent.")
                        }
                    }
                }
                Section {
                    Toggle("Nettoyer le cache tout seul", isOn: $cleansAlone)
                    if lastClean > 0 {
                        let day = Date(timeIntervalSince1970: lastClean).formatted(date: .abbreviated, time: .shortened)
                        LabeledContent("Dernier nettoyage", value: day)
                        LabeledContent("Place libérée", value: StorageUsage.format(Int64(lastCleanBytes)))
                    } else {
                        LabeledContent("Dernier nettoyage", value: String(localized: "Pas encore fait"))
                    }
                } header: { Text("Nettoyage automatique") } footer: {
                    Text("Une fois par jour au plus, jamais pendant une lecture ou une tâche. Retire ce qui sert aux livres pas ouverts depuis 30 jours, ou plus tôt au-delà de 2 Go. Tes PDF, notes, textes lus, corrections et modèles restent.")
                }
                Section("Détail") {
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                        // P-31 : la flèche déplie ce qui prend la place, fichier par fichier.
                        DisclosureGroup {
                            // Revue Codex 3 : chaque relevé (même à total égal) recrée le détail au lieu d'en garder un périmé.
                            StorageEntriesList(urls: item.urls, excluded: item.excluded).id(generation)
                        } label: {
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: Atelier.corner(3)).fill(colors(items.count)[i]).frame(width: 14, height: 14)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name)
                                Text(item.detail).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(StorageUsage.format(item.bytes)).monospacedDigit()
                                Text("\(percent(item)) %").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        }
                    }
                }
            } else {
                HStack(spacing: 10) { ProgressView(); Text("Calcul de la place prise…").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Espace de stockage")
        .appConfirmation("Effacer le cache ?", isPresented: $confirmClear) {
            Button("Effacer le cache", role: .destructive) { Task { await clear() } }
        } message: {
            Text("Rien d'important n'est perdu : PDF, notes, textes lus, analyses, modèles et réglages restent.")
        }
        .task { await refresh() }
        .refreshable { await refresh() }
    }

    private func recentCacheNotice(until deadline: Date) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = deadline.timeIntervalSince(context.date)
            if remaining > 0 {
                // Arrondir au-dessus pour ne pas afficher 0:00 avant l'échéance.
                let countdown = Duration.seconds(remaining.rounded(.up)).formatted(.time(pattern: .minuteSecond))
                Text("Fichiers récents gardés : effaçables dans \(countdown)")
            } else {
                Text("Fichiers récents : effaçables maintenant")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func refresh() async {
        let result = await Task.detached(priority: .utility) { StorageUsage.compute() }.value
        let values = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        items = result
        generation += 1
        free = values?.volumeAvailableCapacityForImportantUsage
    }

    private func clear() async {
        // Un travail a pu commencer pendant la question.
        busy = CacheCleaner.isBusy(model)
        guard !busy else { return }
        clearing = true
        defer { clearing = false }
        // Mémoire : caches des pages et modèles inactifs (une lecture en cours garde le sien).
        model.thumbnails.trim()
        ScanSharpening.clearMemory()
        FuriganaLayer.clearMemory()
        LayoutRegionsCache.shared.clear()
        PDFPool.release()
        ONNXEngines.unload()
        await GLMOCREngine.unloadIfIdle()
        // Cache web seulement : les connexions (cookies) du navigateur à côté restent.
        let web: Set<String> = [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache,
                                WKWebsiteDataTypeOfflineWebApplicationCache, WKWebsiteDataTypeFetchCache]
        await WKWebsiteDataStore.default().removeData(ofTypes: web, modifiedSince: .distantPast)
        let database = model.database, persistent = model.persistentStorageAvailable
        let open = Set(model.tabs.ids + [model.openDocumentId].compactMap { $0 })
        busy = CacheCleaner.isBusy(model)
        guard !busy else { return }
        var update: String?
        if case .ready(let file) = UpdateInstaller.shared.state { update = file.lastPathComponent }
        cleared = await Task.detached(priority: .userInitiated) { [update] in
            var books: [String: CacheCleanup.Book]?
            do { books = try CacheCleaner.books(database, persistent: persistent, open: open) }
            catch { Diagnostics.failure("cache_nettoyage_lecture", zone: .app, error: error, documentId: nil) }
            return StorageUsage.clearCaches(books: books, update: update)
        }.value
        busy = cleared == nil
        await refresh()
    }

    private func percent(_ item: StorageUsage.Item) -> String {
        guard total > 0 else { return "0" }
        let p = Double(item.bytes) / Double(total) * 100
        return p < 1 ? "< 1" : String(Int(p.rounded()))
    }

    /// Couleurs du thème, puis variantes plus claires si les catégories sont nombreuses.
    private func colors(_ n: Int) -> [Color] {
        let base = [Atelier.Tint.read, Atelier.Tint.ai, Atelier.Tint.japanese, Atelier.Tint.annotate, Atelier.Tint.cloud]
        return (0..<n).map { i in base[i % base.count].opacity(i < base.count ? 1 : 0.55) }
    }
}

/// Détail dépliable d'une catégorie (P-31, demande de NOxygen59 du 12/12/2026) : chaque dossier se déplie à son tour.
/// Calculé à l'ouverture seulement, hors du fil principal ; refermer le groupe ou quitter l'écran arrête le calcul.
/// Parcours `stockage_detail` (§ 9.11 : une lecture peut échouer sans se voir) ; noms à l'écran, jamais au journal.
private struct StorageEntriesList: View {
    let urls: [URL]
    let excluded: [URL]
    @State private var detail: StorageUsage.Detail?

    var body: some View {
        Group {
            if let detail {
                if !detail.complete { Text("Une partie n'a pas pu être lue : tailles incomplètes.").font(.caption).foregroundStyle(.orange) }
                if detail.entries.isEmpty, detail.complete { Text("Vide").foregroundStyle(.secondary) }
                ForEach(detail.entries) { entry in
                    if entry.isFolder {
                        DisclosureGroup {
                            StorageEntriesList(urls: [entry.url], excluded: excluded)
                        } label: { row(entry) }
                    } else {
                        row(entry)
                    }
                }
            } else {
                HStack(spacing: 8) { ProgressView(); Text("Calcul…").foregroundStyle(.secondary) }
            }
        }
        .font(.callout)
        .task { await load() }
    }

    private func load() async {
        let journey = DiagnosticJourney(.app, "stockage_detail")
        let urls = urls, excluded = excluded
        let work = Task.detached(priority: .utility) { StorageDetail.entries(in: urls, excluding: excluded) }
        let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        guard !Task.isCancelled else {
            _ = journey.cancel("stockage_detail")
            return
        }
        let counts = [DiagnosticCount("lignes", result.entries.count)]
        if result.complete {
            _ = journey.succeed("stockage_detail", counts: counts)
        } else {
            _ = journey.fail("stockage_detail_lecture", cause: .lecture, counts: counts)
        }
        detail = result
    }

    private func row(_ entry: StorageUsage.Entry) -> some View {
        HStack(spacing: 8) {
            Image(systemName: entry.isFolder ? "folder" : "doc").foregroundStyle(.secondary)
            Text(entry.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(StorageUsage.format(entry.bytes)).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}
