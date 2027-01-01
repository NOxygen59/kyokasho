// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import DictionaryKit
import OCRKit
import ReaderCore
import StudyKit
import SwiftUI
import WebKit

/// Lectures d'un texte : mots reconnus par le dictionnaire Yomitan installé (lecture du dictionnaire,
/// posée sur les kanji du mot), sinon l'analyseur japonais du système.
enum TextFurigana {
    // FDR-N : comparer la lecture MeCab et celle du dictionnaire Yomitan ; désaccord → lecture du dictionnaire + marque « doute ». Voir § 6 Fiabilité N.
    static func rubies(_ text: String, segments: [Translator.Segment]) -> [(range: Range<Int>, reading: String)] {
        // MeCab installé : lectures selon le contexte (plus justes que la forme de base du dictionnaire).
        if Furigana.analyzer != nil { return Furigana.rubies(for: text).map { ($0.range, $0.reading) } }
        // Les segments doivent recouvrir le texte tel quel ; sinon, analyseur du système pour tout.
        guard !segments.isEmpty, segments.map(\.text).joined() == text else {
            return Furigana.rubies(for: text).map { ($0.range, $0.reading) }
        }
        var out: [(Range<Int>, String)] = []
        var offset = 0
        for segment in segments {
            let length = segment.text.count
            defer { offset += length }
            guard segment.text.contains(where: Furigana.isKanji) else { continue }
            if let term = segment.term, let mapped = dictionaryRubies(surface: segment.text, term: term) {
                out += mapped.map { ($0.0.lowerBound + offset ..< $0.0.upperBound + offset, $0.1) }
            } else {
                out += Furigana.rubies(for: segment.text).map { ($0.range.lowerBound + offset ..< $0.range.upperBound + offset, $0.reading) }
            }
        }
        return out
    }

    /// Lecture du dictionnaire (forme de base : 読む【よむ】) reportée sur le mot du texte (読んだ) :
    /// mêmes groupes de kanji dans le même ordre, sinon `nil`.
    static func dictionaryRubies(surface: String, term: TermResult) -> [(Range<Int>, String)]? {
        let reading = term.reading.applyingTransform(.hiraganaToKatakana, reverse: true) ?? term.reading
        guard !reading.isEmpty else { return nil }
        let base = Furigana.align(term.expression, reading)
        let baseChars = Array(term.expression)
        let groups = kanjiGroups(Array(surface))
        guard base.count == groups.count, !groups.isEmpty, base.allSatisfy({ $0.0.upperBound <= baseChars.count }),
              zip(base, groups).allSatisfy({ String(baseChars[$0.0]) == String(Array(surface)[$1]) }) else { return nil }
        return zip(base, groups).map { ($1, $0.1) }
    }

    static func kanjiGroups(_ chars: [Character]) -> [Range<Int>] {
        var groups: [Range<Int>] = []
        var start: Int?
        for (i, c) in chars.enumerated() {
            if Furigana.isKanji(c) { if start == nil { start = i } } else if let s = start { groups.append(s..<i); start = nil }
        }
        if let s = start { groups.append(s..<chars.count) }
        return groups
    }
}

/// Événement de la vue web du texte OCR vers la bulle du dictionnaire (Issue #13).
enum PanelLookupEvent {
    /// Mot touché/cliqué (`hover == false`) ou survolé avec Maj (`hover == true`). `wordRect` en coordonnées
    /// de la fenêtre (comme `.global` en SwiftUI).
    case open(text: String, wordRect: CGRect, hover: Bool)
    /// Le pointeur a quitté le mot survolé avec Maj (ou Maj n'est plus tenue pendant le mouvement).
    case hoverEnd
    /// Toucher ou clic hors d'un mot dans le texte.
    case tapOutside
}

/// Texte extrait avec furigana ; un appui sur un caractère ouvre le dictionnaire à partir de là.
struct FuriganaTextView: View {
    let page: OCRPage
    let formatted: Bool
    var regions: [OCRLayout.Region] = []
    var hoverReset = 0
    var fontSize = 17
    /// Caractères surlignés de chaque ligne (texte brut seulement) : la tournure d'une phrase de grammaire.
    var marked: Range<Int>? = nil
    /// Lectures données de chaque ligne (texte brut seulement) au lieu de celles que l'app déduit.
    var readings: [[ReadingCheck.Ruby]]? = nil
    var onLookup: (PanelLookupEvent) -> Void
    @EnvironmentObject private var dictionary: DictionaryModel
    @State private var html = ""
    @AppStorage(FuriganaLayer.Tint.storageKey) private var tint = FuriganaLayer.Tint.red
    @ObservedObject private var morphology = MorphologyService.shared
    @State private var height: CGFloat = 200

    /// Unités de texte : titres, paragraphes, cellules (mis en forme) ou lignes (brut).
    private var units: [(tag: String, text: String, row: Int?)] {
        guard formatted else { return page.lines.map { ("p", $0.text, nil) } }
        if Self.isVertical(page) {
            // Une colonne par ligne OCR ; le mode mis en forme suit l'ordre japonais, de droite à gauche, partie par partie.
            return OCRLayout.verticalReadingOrder(page).map { ("p", $0.text, nil) }
        }
        return formattedUnits
    }

    private var formattedUnits: [(tag: String, text: String, row: Int?)] {
        var out: [(String, String, Int?)] = []
        let blocks = regions.isEmpty ? OCRLayout.blocks(page) : OCRLayout.blocks(page, regions: regions)
        for (b, block) in blocks.enumerated() {
            switch block {
            case .heading(let level, let text): out.append(("h\(level + 1)", text, nil))
            case .paragraph(let text): out.append(("p", text, nil))
            case .table(let rows):
                for (r, row) in rows.enumerated() { for cell in row { out.append(("td", cell, b * 1000 + r)) } }
            }
        }
        return out
    }

    var body: some View {
        RubyWebView(html: html, height: $height, hoverReset: hoverReset, onLookup: onLookup)
            .frame(height: height)
            .modifier(OCRScrollDiagnostics())
            .task(id: "\(page.hashValue)|\(formatted)|\(regions.hashValue)|\(tint.rawValue)|\(morphology.state == .ready)|\(marked.map { "\($0)" } ?? "")|\(readings.hashValue)") { await build() }
    }

    private func build() async {
        var body = ""
        var openRow: Int?
        for (u, unit) in units.enumerated() {
            guard !Task.isCancelled else { return }
            // Brut : une unité = une ligne OCR, ses caractères douteux sont soulignés.
            let doubt = formatted ? [] : Set(page.lines[u].doubt ?? [])
            let segments = await dictionary.segment(unit.text, cancellable: true)
            let rubies = readings.map { $0[u].filter { Array(unit.text)[$0.range].contains(where: Furigana.isKanji) }.map { ($0.range, $0.reading) } } ?? TextFurigana.rubies(unit.text, segments: segments)
            let inner = Self.markup(unit.text, rubies: rubies, wordStarts: Self.wordStarts(unit.text, segments: segments), doubt: doubt, marked: formatted ? nil : marked)
            if unit.tag == "td" {
                if openRow != unit.row { body += (openRow == nil ? "<table>" : "</tr>") + "<tr>"; openRow = unit.row }
                body += "<td>\(inner)</td>"
            } else {
                if openRow != nil { body += "</tr></table>"; openRow = nil }
                body += "<\(unit.tag)>\(inner)</\(unit.tag)>"
            }
        }
        if openRow != nil { body += "</tr></table>" }
        // Construction remplacée entre-temps (autre page, autre affichage) : on n'écrase pas la nouvelle.
        guard !Task.isCancelled else { return }
        html = Self.page(body, vertical: Self.isVertical(page), fontSize: fontSize)
    }

    /// Pour chaque caractère, début du mot du dictionnaire qui le contient (segments de `Translator.segment`) :
    /// toucher 井 dans 天井 cherche 天井, pas 井. Sans mot trouvé : le caractère lui-même.
    static func wordStarts(_ text: String, segments: [Translator.Segment]) -> [Int]? {
        guard !segments.isEmpty, segments.map(\.text).joined() == text else { return nil }
        var starts: [Int] = []
        for segment in segments {
            let first = starts.count
            for k in 0..<segment.text.count { starts.append(segment.term == nil ? first + k : first) }
        }
        return starts
    }

    /// Chaque caractère dans un `<span data-q>` (texte à chercher à partir du début de son mot, calculé ici :
    /// pas de calcul d'index en JavaScript, qui compte autrement les caractères composés) ; kanji avec lecture
    /// dans `<ruby>`.
    static func markup(_ text: String, rubies: [(range: Range<Int>, reading: String)], wordStarts: [Int]? = nil,
                       doubt: Set<Int> = [], marked: Range<Int>? = nil) -> String {
        let chars = Array(text)
        func span(_ i: Int) -> String {
            let from = wordStarts.flatMap { $0.count == chars.count ? $0[i] : nil } ?? i
            let look = doubt.contains(i) ? " class=\"doubt\"" : marked?.contains(i) == true ? " class=\"marked\"" : ""
            return "<span\(look) data-s=\"\(from)\" data-q=\"\(escape(String(chars[from..<min(chars.count, from + 24)])))\">\(escape(String(chars[i])))</span>"
        }
        var starts: [Int: (Range<Int>, String)] = [:]
        for r in rubies where r.range.upperBound <= chars.count && !r.range.isEmpty { starts[r.range.lowerBound] = (r.range, r.reading) }
        var out = ""
        var i = 0
        while i < chars.count {
            if let (range, reading) = starts[i] {
                out += "<ruby>" + range.map(span).joined()
                    + "<rt>\(escape(reading))</rt></ruby>"
                i = range.upperBound
            } else {
                out += span(i)
                i += 1
            }
        }
        return out
    }

    /// Texte français échappé dont chaque mot est touchable (`span[data-q]`, mêmes événements que le japonais) :
    /// le toucher ouvre sa définition dans le dictionnaire français → français (PLAN-DICO-FR-001).
    static func frenchMarkup(_ s: String) -> String {
        var out = "", last = s.startIndex
        for range in FrenchLookup.words(in: s) {
            let word = escape(String(s[range]))
            out += escape(String(s[last..<range.lowerBound])) + "<span data-q=\"\(word)\">\(word)</span>"
            last = range.upperBound
        }
        return out + escape(String(s[last...]))
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func isVertical(_ page: OCRPage) -> Bool {
        let vertical = page.lines.filter(\.vertical).reduce(0) { $0 + $1.text.count }
        let horizontal = page.lines.filter { !$0.vertical }.reduce(0) { $0 + $1.text.count }
        return vertical > horizontal && vertical > 0
    }

    static func page(_ body: String, vertical: Bool = false, fontSize: Int = 17) -> String {
        let text = UIColor(Atelier.textPrimary).hexString, accent = UIColor(Atelier.Tint.japanese).hexString
        let line = UIColor(Atelier.hairline).hexString
        return """
        <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1,minimum-scale=1,maximum-scale=5,user-scalable=yes">
        <style>
        html,body{margin:0;background:transparent;color:\(text);font:\(fontSize)px/2.1 "Hiragino Mincho ProN",serif;-webkit-user-select:none}
        /* Les marges du premier et du dernier bloc comptent dans la hauteur du corps : sorties de lui, elles manquaient à la
           mesure, et la dernière ligne de la page était coupée (recette 1.8.4 (137)). */
        body{display:flow-root}
        body.vertical{writing-mode:vertical-rl;text-orientation:mixed;height:460px;max-width:100%;overflow-x:auto;overflow-y:hidden}
        body.vertical ruby{ruby-position:over}
        p,h2,h3,td{margin:0 0 .6em} h2{font-size:1.35em} h3{font-size:1.15em}
        table{border-collapse:collapse;margin:.4em 0 .8em} td,th{border:1px solid \(line);padding:2px 8px}
        rt{font-size:.5em;color:\(FuriganaLayer.Tint.current.panelHex)} span[data-q]{cursor:pointer} span.hit{background:\(accent)55;border-radius:3px}
        span.marked{background:\(accent)40}
        span.doubt{text-decoration:underline solid #ff9f0a;background:#ff9f0a2e}
        div.deepl{font:15px/1.45 -apple-system,system-ui,sans-serif;white-space:pre-wrap}
        </style></head><body\(vertical ? " class=\"vertical\"" : "")>\(body)
        <script>
        function size(){window.webkit.messageHandlers.kyokasho.postMessage({type:'height',value:document.body.scrollHeight})}
        window.onload=size; new ResizeObserver(size).observe(document.body);
        \(RubyWebView.lookupEventsScript)
        </script></body></html>
        """
    }
}

/// Vue web du texte à furigana : hauteur suivie (pour s'insérer dans le panneau), appuis → dictionnaire.
struct RubyWebView: UIViewRepresentable {
    let html: String
    @Binding var height: CGFloat
    /// Change quand la bulle se ferme : l'état de survol JavaScript est alors remis à zéro.
    var hoverReset = 0
    /// Page à deux langues (mise en page IA traduite) : `true` = français. `nil` : page d'une seule langue.
    /// Un changement bascule sans recharger et garde la position de lecture (`Coordinator.switchLanguage`).
    var language: Bool? = nil
    var onLookup: (PanelLookupEvent) -> Void
    @AppStorage(Diagnostics.enabledKey) private var diagnosticsEnabled = false

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator, name: "kyokasho")
        context.coordinator.controller = config.userContentController
        let view = WKWebView(frame: .zero, configuration: config)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.navigationDelegate = context.coordinator
        Diagnostics.log("Création du texte web OCR", "ocr-scroll")
        // Un seul défilement vertical, celui du panneau (#34, #17) : la vue web prend toute la hauteur de son
        // contenu, zoom compris (`Coordinator.fitHeight`), et ne se déplace qu'à l'horizontale (tableau large,
        // texte vertical, texte zoomé). Sans rien à faire défiler, son geste est coupé (`applyScrollPolicy`) :
        // le panneau reçoit le doigt, la molette et le trackpad sans arbitrage. Le pincement (1× à 5×) reste actif.
        let scroll = view.scrollView
        scroll.isScrollEnabled = false
        scroll.isDirectionalLockEnabled = true
        scroll.alwaysBounceVertical = false
        scroll.alwaysBounceHorizontal = false
        scroll.bounces = true
        scroll.bouncesZoom = true
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 5
        scroll.contentInsetAdjustmentBehavior = .never
        context.coordinator.setDiagnostics(view, enabled: diagnosticsEnabled)
        context.coordinator.attachScrollPolicy(view)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.diagnosticsEnabled != diagnosticsEnabled {
            context.coordinator.setDiagnostics(view, enabled: diagnosticsEnabled)
        }
        if context.coordinator.lastHoverReset != hoverReset {
            context.coordinator.lastHoverReset = hoverReset
            view.evaluateJavaScript("window.__kyokashoResetHover&&window.__kyokashoResetHover()", completionHandler: nil)
        }
        if context.coordinator.lastHTML == html {
            if let language, context.coordinator.loaded, context.coordinator.shownLanguage != language {
                context.coordinator.switchLanguage(view, french: language, keepPosition: true)
            }
            return
        }
        context.coordinator.lastHTML = html
        context.coordinator.reloads = 0
        context.coordinator.switchGeneration.advance()
        context.coordinator.zoomAnchor = nil
        context.coordinator.loaded = false
        context.coordinator.shownLanguage = nil
        Diagnostics.log("Chargement HTML OCR : \(html.utf8.count) octets", "ocr-scroll")
        view.loadHTMLString(html, baseURL: nil)
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        // Le contrôleur gardé à la création (pas une copie) : le gestionnaire est bien retiré.
        coordinator.controller?.removeScriptMessageHandler(forName: "kyokasho")
        coordinator.setDiagnostics(view, enabled: false)
        coordinator.detachScrollPolicy(view)
        view.navigationDelegate = nil
    }

    /// Événements du dictionnaire dans le texte OCR (Issue #13), testés par `scripts/test_ocr_lookup_events.cjs`.
    /// Clic ou toucher explicite (un défilement ne produit pas de « click ») ; hors d'un mot, `tapOutside`.
    /// Souris seulement : survol avec Maj tenue, sans bouton appuyé. `window.__kyokashoResetHover()` est appelé
    /// par Swift quand la bulle se ferme (Maj relâchée, pointeur sorti) : sans cela, `hovered` restait sur le mot
    /// et le même mot ne rouvrait plus la bulle (revue de Codex sur #57).
    static let lookupEventsScript = """
    function post(m){window.webkit.messageHandlers.kyokasho.postMessage(m)}
    function hit(s){document.querySelectorAll('span.hit').forEach(function(x){x.classList.remove('hit')});
      if(s){(s.dataset.s?Array.from((block(s)||document).querySelectorAll('span[data-s]')).filter(function(x){return sameWord(x,s)}):[s]).forEach(function(x){x.classList.add('hit')})}}
    function open(s,hover){var r=s.getBoundingClientRect(); hit(s);
      post({type:'lookup',text:s.dataset.q,hover:hover,rect:{x:r.left,y:r.top,w:r.width,h:r.height}})}
    document.addEventListener('click',function(e){
      var s=e.target.closest('span[data-q]'); if(!s){hit(null); post({type:'tapOutside'}); return}
      open(s,false);
    });
    var hovered=null;
    function block(s){return s.closest('p,div,li,td,th,blockquote,h1,h2,h3,h4,h5,h6')}
    /* Autre caractère du même mot (même début, même bloc) : la fiche reste. Deux fois le même mot : deux débuts. */
    function sameWord(a,b){return a&&a.dataset.s===b.dataset.s&&a.dataset.q===b.dataset.q&&block(a)===block(b)}
    function endHover(){if(hovered){hovered=null; hit(null); post({type:'hoverEnd'})}}
    window.__kyokashoResetHover=function(){hovered=null; hit(null)};
    document.addEventListener('mousemove',function(e){
      if(e.buttons){return}
      var s=e.target.closest?e.target.closest('span[data-q]'):null;
      if(e.shiftKey&&s){if(s!==hovered){var same=sameWord(hovered,s); hovered=s; if(!same){open(s,true)}}} else {endHover()}
    },{passive:true});
    document.addEventListener('mouseleave',endHover);
    """

    /// Événements horodatés et bornés, sans contenu du document. L'écart JS→natif mesure aussi le pont.
    private static let scrollDiagnosticScript = """
    (function() {
      if (window.__kyokashoRemoveScrollDiagnostic) return;
      var last = {}, listeners = {};
      ['wheel','touchstart','touchmove','scroll'].forEach(function(kind) {
        listeners[kind] = function() {
          var now = Date.now();
          if (now - (last[kind] || 0) < 500) return;
          last[kind] = now;
          window.webkit.messageHandlers.kyokasho.postMessage({type:'scrollDiagnostic',kind:kind,time:now});
        };
        document.addEventListener(kind, listeners[kind], {capture:true,passive:true});
      });
      window.__kyokashoRemoveScrollDiagnostic = function() {
        Object.keys(listeners).forEach(function(kind) {
          document.removeEventListener(kind, listeners[kind], true);
        });
        delete window.__kyokashoRemoveScrollDiagnostic;
      };
    })();
    """

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: RubyWebView
        var lastHTML = ""
        var reloads = 0
        var lastHoverReset = 0
        weak var controller: WKUserContentController?
        var offsetObservation: NSKeyValueObservation?
        /// Hauteur du contenu en pixels CSS (`document.body.scrollHeight`), avant zoom.
        var cssHeight: CGFloat = 0
        /// Page chargée (`didFinish`) et langue affichée d'une page à deux langues.
        var loaded = false
        var shownLanguage: Bool?
        /// Avancée à chaque nouvelle page HTML (donc à chaque changement de page) et à chaque bascule : un rappel
        /// JavaScript ou un décalage différé d'une bascule plus ancienne est ignoré (revue de Codex, #78).
        var switchGeneration = LatestGeneration()
        private var contentSizeObservation: NSKeyValueObservation?
        private var overflowCheck: DispatchWorkItem?
        var diagnosticsEnabled = false
        private var lastNativeScroll = Date.distantPast
        /// Point du texte à garder sous les doigts pendant un pincement : ordonnée CSS, et place dans la partie visible du panneau.
        var zoomAnchor: (css: CGFloat, viewport: CGFloat, placedAt: CGFloat?)?
        /// Numéro du pincement : les rappels différés d'un pincement précédent ne touchent pas le point visé du suivant.
        private var pinch = 0

        func setDiagnostics(_ view: WKWebView, enabled: Bool) {
            guard diagnosticsEnabled != enabled else { return }
            diagnosticsEnabled = enabled
            if enabled {
                controller?.addUserScript(WKUserScript(source: RubyWebView.scrollDiagnosticScript,
                                                       injectionTime: .atDocumentEnd, forMainFrameOnly: true))
                offsetObservation = view.scrollView.observe(\.contentOffset, options: [.new]) { [weak self] scroll, _ in
                    self?.traceNativeScroll(scroll)
                }
                lastNativeScroll = .distantPast
                view.evaluateJavaScript(RubyWebView.scrollDiagnosticScript, completionHandler: nil)
            } else {
                // Ce contrôleur ne possède que le script de diagnostic ; le pont lookup reste installé.
                controller?.removeAllUserScripts()
                offsetObservation?.invalidate()
                offsetObservation = nil
                removeScrollListeners(view)
            }
        }

        /// Suit la fin des pincements et la taille du contenu pour garder un seul défilement vertical.
        func attachScrollPolicy(_ view: WKWebView) {
            view.scrollView.pinchGestureRecognizer?.addTarget(self, action: #selector(pinchChanged(_:)))
            contentSizeObservation = view.scrollView.observe(\.contentSize, options: [.old, .new]) { [weak self, weak view] scroll, change in
                // WebKit repose souvent la même taille, même après une simple question de `checkOverflow` : sans ce test, les
                // deux se relanceraient sans fin.
                let changed = change.oldValue != change.newValue
                DispatchQueue.main.async {
                    guard let self, let view else { return }
                    // La taille change aussi quand le zoom revient à 1 (page rechargée, ouverture animée) : sans nouvelle
                    // mesure, le cadre gardait la hauteur de l'ancien zoom. Pendant un pincement, `pinchChanged` s'en charge.
                    if !changed || scroll.isZooming || scroll.isZoomBouncing { self.applyScrollPolicy(scroll) } else { self.fitHeight(view) }
                }
            }
        }

        func detachScrollPolicy(_ view: WKWebView) {
            overflowCheck?.cancel()
            view.scrollView.pinchGestureRecognizer?.removeTarget(self, action: #selector(pinchChanged(_:)))
            contentSizeObservation?.invalidate()
            contentSizeObservation = nil
        }

        /// Pincement : retient le point sous les doigts. À la fin, la hauteur suit le nouveau zoom, puis le panneau est
        /// défilé pour remettre ce point à sa place. Seconde mesure après le rebond éventuel vers 1×.
        @objc func pinchChanged(_ gesture: UIPinchGestureRecognizer) {
            guard let web = gesture.view?.superview as? WKWebView else { return } // vue du geste : le scrollView de la vue web
            switch gesture.state {
            case .began, .changed:
                // Un doigt levé avant l'autre : le centre saute sur le doigt restant, on garde le dernier à deux doigts.
                // Trackpad : aucun doigt compté (`UIApplicationSupportsIndirectInputEvents`), le centre est le pointeur.
                guard gesture.numberOfTouches != 1, let outer = Self.enclosingScrollView(of: web) else { return }
                if gesture.state == .began {
                    pinch += 1
                    zoomAnchor = (gesture.location(in: web.scrollView).y / max(web.scrollView.zoomScale, 0.01), 0, nil)
                }
                zoomAnchor?.viewport = gesture.location(in: outer).y - outer.contentOffset.y
                followZoomOut(web, outer)
            case .ended, .cancelled:
                fitHeight(web)
                restoreZoomAnchor(web)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self, weak web, pinch] in
                    // Nouveau pincement commencé, même déjà fini : sa propre fin remesurera.
                    guard let self, let web, self.pinch == pinch, !web.scrollView.isZooming else { return }
                    self.fitHeight(web)
                    // WebKit a pu revenir à 1× en recevant le nouveau cadre : même point, nouveau zoom.
                    if self.zoomAnchor?.placedAt == web.scrollView.zoomScale { self.zoomAnchor = nil } else { self.restoreZoomAnchor(web, last: true) }
                }
            default: break
            }
        }

        /// En dézoomant, le texte devient plus court que son cadre, gardé pendant le geste : WebKit le colle alors en haut, et
        /// tout remontait jusqu'à la fin du pincement (recette 1.8.6 (141)). Le panneau suit le point visé, image par image.
        private func followZoomOut(_ web: WKWebView, _ outer: UIScrollView) {
            let scroll = web.scrollView
            guard let anchor = zoomAnchor, scroll.contentSize.height <= scroll.bounds.height + 1 else { return }
            let top = outer.convert(CGPoint.zero, from: web).y - scroll.contentOffset.y
            Self.scroll(outer, to: PanelScroll.anchored(top: top, css: anchor.css, zoom: scroll.zoomScale, viewport: anchor.viewport))
        }

        /// Attend la fin du rebond et la pose du nouveau cadre par SwiftUI (`tries` images au plus), puis défile le panneau.
        /// Le décalage propre de la vue web, perdu quand son cadre grandit, passe ainsi au panneau.
        private func restoreZoomAnchor(_ web: WKWebView, tries: Int = 40, last: Bool = false) {
            DispatchQueue.main.asyncAfter(deadline: .now() + (tries == 40 ? 0 : 0.016)) { [weak self, weak web, pinch] in
                guard let self, let web, self.pinch == pinch, let anchor = self.zoomAnchor, !web.scrollView.isZooming else { return }
                guard tries > 0, let outer = Self.enclosingScrollView(of: web) else {
                    self.zoomAnchor = nil
                    return self.applyScrollPolicy(web.scrollView)
                }
                let scroll = web.scrollView
                if !scroll.isZoomBouncing { self.fitHeight(web); outer.superview?.layoutIfNeeded() }
                guard !scroll.isZoomBouncing, !outer.isDragging,
                      abs(web.bounds.height - (self.cssHeight * scroll.zoomScale).rounded(.up)) <= 1 else {
                    return self.restoreZoomAnchor(web, tries: tries - 1, last: last)
                }
                if last { self.zoomAnchor = nil } else { self.zoomAnchor?.placedAt = scroll.zoomScale }
                scroll.contentOffset.y = 0
                let top = outer.convert(CGPoint.zero, from: web).y
                Self.scroll(outer, to: PanelScroll.anchored(top: top, css: anchor.css, zoom: scroll.zoomScale, viewport: anchor.viewport))
            }
        }

        /// Défilement du panneau à `y`, borné à son contenu.
        static func scroll(_ outer: UIScrollView, to y: CGFloat) {
            let y = PanelScroll.clamped(y, content: outer.contentSize.height, viewport: outer.bounds.height,
                                        top: outer.adjustedContentInset.top, bottom: outer.adjustedContentInset.bottom)
            outer.setContentOffset(CGPoint(x: outer.contentOffset.x, y: y), animated: false)
        }

        /// Hauteur du cadre = hauteur CSS × zoom : le contenu ne dépasse jamais verticalement, donc la vue web
        /// n'a jamais de défilement vertical propre (pas de « fenêtre dans la fenêtre »).
        func fitHeight(_ web: WKWebView) {
            let target = (cssHeight * web.scrollView.zoomScale).rounded(.up)
            if target > 0, abs(target - parent.height) > 1 { parent.height = target }
            applyScrollPolicy(web.scrollView)
            checkOverflow(web)
        }

        /// Filet : une fois la hauteur posée, demande à la page si elle déborde encore de son cadre, et l'agrandit alors.
        /// Les deux valeurs viennent de la même mise en page : jamais une ancienne taille comparée à une nouvelle.
        private func checkOverflow(_ web: WKWebView) {
            overflowCheck?.cancel()
            guard loaded else { return }
            let work = DispatchWorkItem { [weak self, weak web] in
                guard let self, let web else { return }
                let token = self.switchGeneration.value
                web.evaluateJavaScript("[document.documentElement.scrollHeight,document.documentElement.clientHeight]") { [weak self, weak web] result, _ in
                    // Pincement commencé entre-temps : la vue ne change pas de taille sous les doigts, `pinchChanged` reprend après.
                    guard let self, let web, !web.scrollView.isZooming, !web.scrollView.isZoomBouncing,
                          self.switchGeneration.isCurrent(token), let sizes = result as? [Double], sizes.count == 2,
                          sizes[0] > sizes[1] + 1 else { return }
                    let taller = CGFloat(sizes[0]) > self.cssHeight + 1
                    // Hauteur juste mais cadre posé avec un ancien zoom : à reposer aussi. Déjà demandé : rien, sinon sans fin.
                    guard taller || abs((self.cssHeight * web.scrollView.zoomScale).rounded(.up) - self.parent.height) > 1 else { return }
                    Diagnostics.log("Texte OCR plus haut que son cadre : \(Int(sizes[0])), mesuré \(Int(self.cssHeight))", "ocr-scroll")
                    if taller { self.cssHeight = CGFloat(sizes[0]) }
                    self.fitHeight(web)
                }
            }
            overflowCheck = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        }

        /// Geste de la vue web actif seulement s'il y a un déplacement horizontal possible (zoom ou contenu large).
        /// Contenu entièrement visible en hauteur : décalage vertical ramené à 0.
        func applyScrollPolicy(_ scroll: UIScrollView) {
            let horizontal = scroll.zoomScale > 1.01 || scroll.contentSize.width > scroll.bounds.width + 1
            if scroll.isScrollEnabled != horizontal { scroll.isScrollEnabled = horizontal }
            if zoomAnchor == nil, scroll.contentOffset.y != 0, scroll.contentSize.height <= scroll.bounds.height + 1 {
                scroll.contentOffset.y = 0
            }
        }

        /// Bascule 日本語 / Français dans la page (`AILayoutView.languageSwitchScript`), sans recharger. Avec
        /// `keepPosition`, le haut de la zone visible du panneau est converti en pixels CSS de la page, le script
        /// renvoie la position équivalente dans l'autre langue, et le défilement du panneau est décalé d'autant
        /// une fois la nouvelle hauteur appliquée (iOS 16 : pas d'API SwiftUI de position, d'où le `UIScrollView`).
        func switchLanguage(_ web: WKWebView, french: Bool, keepPosition: Bool) {
            shownLanguage = french
            let token = switchGeneration.advance()
            let outer = keepPosition ? Self.enclosingScrollView(of: web) : nil
            let zoom = web.scrollView.zoomScale
            var cssTop: CGFloat = 0
            if let outer {
                let visibleTop = CGPoint(x: 0, y: outer.contentOffset.y + outer.adjustedContentInset.top)
                cssTop = outer.convert(visibleTop, to: web).y / max(zoom, 0.01)
            }
            let js = "window.__kyokashoSwitchLanguage&&window.__kyokashoSwitchLanguage(\(french),\(Double(max(cssTop, 0))))"
            web.evaluateJavaScript(js) { [weak self, weak web, weak outer] result, _ in
                guard let self, self.switchGeneration.isCurrent(token), let web, let values = result as? [String: Any],
                      let newY = values["y"] as? Double, let newHeight = values["h"] as? Double else { return }
                if newHeight > 0 { self.cssHeight = CGFloat(newHeight) }
                self.fitHeight(web)
                guard let outer, cssTop > 0 else { return }
                let delta = (CGFloat(newY) - cssTop) * zoom
                // Laisser SwiftUI appliquer la nouvelle hauteur avant de borner le décalage.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self, weak outer] in
                    guard let self, self.switchGeneration.isCurrent(token), let outer else { return }
                    outer.superview?.layoutIfNeeded()
                    Self.scroll(outer, to: outer.contentOffset.y + delta)
                }
            }
        }

        /// Défilement du panneau qui contient la vue web (premier `UIScrollView` parent).
        static func enclosingScrollView(of inner: UIView) -> UIScrollView? {
            var view = inner.superview
            while let current = view {
                if let scroll = current as? UIScrollView { return scroll }
                view = current.superview
            }
            return nil
        }

        private func removeScrollListeners(_ view: WKWebView) {
            view.evaluateJavaScript("window.__kyokashoRemoveScrollDiagnostic?.();", completionHandler: nil)
        }

        func traceNativeScroll(_ scroll: UIScrollView) {
            guard diagnosticsEnabled, Date().timeIntervalSince(lastNativeScroll) >= 0.5 else { return }
            lastNativeScroll = Date()
            Diagnostics.log("Défilement natif web : x=\(Int(scroll.contentOffset.x)), y=\(Int(scroll.contentOffset.y)), zoom=\(scroll.zoomScale)", "ocr-scroll")
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            loaded = true
            // Page à deux langues : afficher la langue demandée entre-temps, sans chercher à garder une position.
            if let language = parent.language { switchLanguage(webView, french: language, keepPosition: false) }
            fitHeight(webView) // Page finie : le filet de `checkOverflow` peut enfin passer.
            setDiagnostics(webView, enabled: parent.diagnosticsEnabled)
            if diagnosticsEnabled {
                webView.evaluateJavaScript(RubyWebView.scrollDiagnosticScript, completionHandler: nil)
            } else {
                // Retire aussi une injection déjà programmée avant une désactivation pendant le chargement.
                removeScrollListeners(webView)
            }
            Diagnostics.log("HTML OCR prêt", "ocr-scroll")
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            Diagnostics.log("Processus HTML OCR terminé", "ocr-scroll")
            // iOS a repris la mémoire de la page : elle resterait blanche. Deux essais au plus pour un même texte.
            guard !lastHTML.isEmpty, reloads < 2 else { return }
            reloads += 1
            switchGeneration.advance()
            loaded = false
            shownLanguage = nil
            webView.loadHTMLString(lastHTML, baseURL: nil)
        }

        init(_ parent: RubyWebView) { self.parent = parent }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            switch type {
            case "scrollDiagnostic":
                guard Diagnostics.enabled, let kind = body["kind"] as? String,
                      ["wheel", "touchstart", "touchmove", "scroll"].contains(kind),
                      let time = body["time"] as? Double, time.isFinite else { return }
                let delay = Date().timeIntervalSince1970 * 1000 - time
                Diagnostics.log("Événement HTML \(kind), délai pont=\(Int(delay)) ms", "ocr-scroll")
            case "height":
                guard let value = body["value"] as? Double, value.isFinite, value > 0 else { return }
                cssHeight = CGFloat(value)
                if let web = message.webView { fitHeight(web) }
            case "lookup":
                guard let text = body["text"] as? String, !text.isEmpty else { return }
                // Rectangle CSS du mot → points de la vue web (zoom du pincement) → coordonnées de la fenêtre.
                var wordRect = CGRect.zero
                if let r = body["rect"] as? [String: Double], let web = message.webView {
                    let z = web.scrollView.zoomScale
                    let local = CGRect(x: (r["x"] ?? 0) * z, y: (r["y"] ?? 0) * z, width: (r["w"] ?? 0) * z, height: (r["h"] ?? 0) * z)
                    wordRect = web.convert(local, to: nil)
                }
                parent.onLookup(.open(text: text, wordRect: wordRect, hover: body["hover"] as? Bool ?? false))
            case "hoverEnd":
                parent.onLookup(.hoverEnd)
            case "tapOutside":
                parent.onLookup(.tapOutside)
            default: break
            }
        }
    }
}

/// Position du contenu web dans la fenêtre : distingue le déplacement du conteneur SwiftUI du scroll HTML.
private struct OCRScrollPositionKey: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct OCRScrollDiagnostics: ViewModifier {
    @AppStorage(Diagnostics.enabledKey) private var enabled = false
    @State private var lastEvent = Date.distantPast

    func body(content: Content) -> some View {
        content.background {
            if enabled {
                GeometryReader { proxy in
                    Color.clear.preference(key: OCRScrollPositionKey.self, value: proxy.frame(in: .global).minY)
                }
            }
        }
        .onPreferenceChange(OCRScrollPositionKey.self) { y in
            guard enabled, Date().timeIntervalSince(lastEvent) >= 0.5 else { return }
            lastEvent = Date()
            Diagnostics.log("Position conteneur OCR : y=\(Int(y))", "ocr-scroll")
        }
    }
}

extension UIColor {
    /// `#rrggbb` (couleur du thème, pour le CSS).
    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02x%02x%02x", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}
