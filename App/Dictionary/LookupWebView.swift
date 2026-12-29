// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Message envoyé par la page de définitions (script de `GlossaryRenderer`).
enum LookupMessage {
    case lookup(String)
    case kanji(String)
    case audio(term: String, reading: String)
    case card(index: Int)
    /// Autre mot trouvé, touché sous la définition.
    case open(term: String, reading: String)
    /// Page d'un livre, par rang parmi les phrases posées ; `row` dit de quelle fiche vient le toucher.
    case page(row: String, rank: Int)
    /// Bouton posé par `FrenchRow.script` : étiquette des traductions du mot, ou phrase d'exemple.
    case translate(row: String?)
}

/// Vue web des définitions. Pas de JavaScript venant des dictionnaires (seulement notre script),
/// pas de chargement réseau sauf les liens que tu touches (ouverts dans Safari).
struct LookupWebView: UIViewRepresentable {
    /// Tant qu'elle ne change pas, rien n'est rechargé : la position reste.
    let html: String
    /// Traductions du mot et des exemples (identifiant → contenu), posés sans recharger la page.
    var rows: [String: String] = [:]
    /// Page de la pile (`LookupSession.pageID`) : revenir à une page la rouvre à l'endroit quitté.
    var page = 0
    /// Même page au contenu complété (phrases du livre qui arrivent) : elle ne remonte pas en haut.
    var keepsPlace = false
    let mediaRoot: URL?
    var onMessage: (LookupMessage) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onMessage: onMessage) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator, name: "kyokasho")
        config.userContentController.addUserScript(WKUserScript(source: FrenchRow.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        config.userContentController.addUserScript(WKUserScript(source: PageScroll.script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if let mediaRoot {
            config.setURLSchemeHandler(MediaSchemeHandler(root: mediaRoot), forURLScheme: GlossaryRenderer.mediaScheme)
        }
        let view = WKWebView(frame: .zero, configuration: config)
        Diagnostics.log("Création web dictionnaire", "lookup-web")
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.navigationDelegate = context.coordinator
        context.coordinator.scroll.show(page, leavingAt: 0)
        load(in: view, context.coordinator)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.onMessage = onMessage
        let coordinator = context.coordinator
        // Avant le chargement : la vue montre encore la page quittée.
        let offset = view.scrollView.contentOffset.y + view.scrollView.adjustedContentInset.top
        if keepsPlace, !coordinator.isLoading, coordinator.lastHTML != html { coordinator.scroll.reload(page, at: offset) }
        let returning = coordinator.scroll.show(page, leavingAt: offset)
        // Retour depuis le même mot, touché dans son propre exemple : même HTML, mais une position à rendre.
        if returning || coordinator.lastHTML != html {
            load(in: view, coordinator)
        } else if coordinator.rows != rows {
            coordinator.rows = rows
            coordinator.showRows(in: view)
        }
    }

    private func load(in view: WKWebView, _ coordinator: Coordinator) {
        coordinator.lastHTML = html
        coordinator.rows = rows
        coordinator.reloads = 0
        coordinator.load(in: view)
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        Diagnostics.log("Destruction web dictionnaire", "lookup-web")
        view.configuration.userContentController.removeScriptMessageHandler(forName: "kyokasho")
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var onMessage: (LookupMessage) -> Void
        var lastHTML = ""
        var rows: [String: String] = [:]
        var reloads = 0
        var scroll = PageScroll()
        /// Dernier chargement demandé : la fin d'un chargement remplacé ne consomme pas la position attendue.
        private var navigation: WKNavigation?
        /// La vue montre encore la page d'avant : sa position n'est pas celle de la page demandée.
        var isLoading: Bool { navigation != nil }
        private var lastMessageDiagnostic = Date.distantPast

        init(onMessage: @escaping (LookupMessage) -> Void) {
            self.onMessage = onMessage
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            if Date().timeIntervalSince(lastMessageDiagnostic) >= 1 {
                lastMessageDiagnostic = Date()
                Diagnostics.log("Message web reçu", "lookup-web")
            }
            switch type {
            case "lookup": if let text = body["text"] as? String { onMessage(.lookup(text)) }
            case "kanji": if let c = body["character"] as? String { onMessage(.kanji(c)) }
            case "audio": onMessage(.audio(term: body["term"] as? String ?? "", reading: body["reading"] as? String ?? ""))
            case "card": if let i = body["index"] as? Int { onMessage(.card(index: i)) }
            case "open": onMessage(.open(term: body["term"] as? String ?? "", reading: body["reading"] as? String ?? ""))
            case "page": if let row = body["row"] as? String, let rank = body["rank"] as? Int { onMessage(.page(row: row, rank: rank)) }
            case "translate": onMessage(.translate(row: body["row"] as? String))
            case "opened": scroll.note(opened: body["ranks"] as? [Int] ?? [])
            default: break
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Diagnostics.log("Navigation terminée", "lookup-web")
            showRows(in: webView)
            // Après `showRows` : les mots gardés changent la hauteur de la page.
            guard navigation === self.navigation else { return }
            self.navigation = nil
            if let restore = scroll.loaded() { webView.evaluateJavaScript(restore) }
        }

        func load(in view: WKWebView) {
            navigation = view.loadHTMLString(lastHTML, baseURL: nil)
        }

        /// À la fin de chaque chargement, puis à chaque changement.
        /// Page pas encore prête : `kyoFR` manque, et la fin du chargement s'en charge.
        func showRows(in view: WKWebView) {
            guard let json = try? JSONEncoder().encode(rows) else { return }
            view.evaluateJavaScript("window.kyoFR&&kyoFR(\(String(decoding: json, as: UTF8.self)))")
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            Diagnostics.log("Échec navigation code=\((error as NSError).code)", "lookup-web")
            if navigation === self.navigation { self.navigation = nil }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            Diagnostics.log("Échec navigation provisoire code=\((error as NSError).code)", "lookup-web")
            if navigation === self.navigation { self.navigation = nil }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            Diagnostics.log("Processus web terminé", "lookup-web")
            // iOS a repris la mémoire de la page : elle resterait blanche. Deux essais au plus pour une même fiche.
            guard reloads < 2 else { return }
            reloads += 1
            load(in: webView)
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let url = action.request.url, ["http", "https"].contains(url.scheme ?? ""), action.navigationType == .linkActivated {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}

/// Sert les images des dictionnaires (`kyomedia://<id>/<chemin>`) depuis le disque.
final class MediaSchemeHandler: NSObject, WKURLSchemeHandler {
    let root: URL

    init(root: URL) {
        self.root = root
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, let host = url.host, Int64(host) != nil else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        let path = url.path.removingPercentEncoding ?? url.path
        let folder = root.appendingPathComponent(host, isDirectory: true)
        let file = folder.appendingPathComponent(path)
        guard file.standardizedFileURL.path.hasPrefix(folder.standardizedFileURL.path),
              let data = try? Data(contentsOf: file) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        task.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: nil))
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
