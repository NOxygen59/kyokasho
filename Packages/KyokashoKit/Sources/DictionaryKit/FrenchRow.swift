// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// État d'un sens dans le menu « Traduire » : un geste à la fois, demander puis toucher le bon mot (AV-UX-C-17).
/// Le mot gardé n'en fait pas partie : il s'affiche avec chacun de ces états.
public enum FrenchRow: Equatable, Sendable {
    /// `old` : mots déjà choisis pour un sens qui n'est plus dans la fiche, reproposés.
    case ask(old: [String])
    case busy
    /// `note` : pourquoi il manque une réponse, ou pourquoi rien n'est enregistré.
    case choices([KeptWord.Choice], note: String?)

    /// Traductions du mot affiché, sous le dictionnaire : ce qu'il a écrit lui-même (`mine`), puis, dans le cadre de l'IA, les mots
    /// gardés et ses explications japonaises en français, un point par sens. Leurs mots se touchent comme ceux d'une définition ; le
    /// bouton d'un cadre ouvre le menu. `nil` : rien à montrer. Le texte (réponse de l'IA, saisie) est échappé.
    public static func box(mine: [String], words: [String], texts: [String]) -> String? {
        let renderer = GlossaryRenderer()
        func list(_ title: String, _ name: String, _ items: [String]) -> String {
            items.isEmpty ? "" : "<h4>\(title)</h4><ul class=\"\(name)\">\(items.map { "<li>\(renderer.escape($0))</li>" }.joined())</ul>"
        }
        func frame(_ name: String, _ title: String, _ action: String, _ content: String) -> String {
            content.isEmpty ? "" : "<div class=\"\(name)\"><div class=\"bar\"><span>\(title)</span><button class=\"from\">\(action)</button></div>\(content)</div>"
        }
        // Un sens par ligne ; l'IA met parfois déjà un tiret ou un point devant.
        let senses = texts.flatMap { $0.components(separatedBy: .newlines) }
            .map { $0.replacingOccurrences(of: "^\\s*([-*]\\s+|[•・]\\s*)", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let word = String(localized: "Le mot", bundle: .main)
        let frames = frame("mine", String(localized: "Ta traduction", bundle: .main), String(localized: "Modifier", bundle: .main), list(word, "words", mine))
            + frame("ai", "✦ " + String(localized: "Traduction de l'IA de l'iPad", bundle: .main), String(localized: "Refaire", bundle: .main),
                    list(word, "words", words) + list(String(localized: "Les définitions japonaises", bundle: .main), "senses", senses))
        return frames.isEmpty ? nil : "<div class=\"end\">\(String(localized: "Fin du dictionnaire", bundle: .main))</div>" + frames
    }

    /// Traduction d'une phrase d'exemple, ou de quoi la demander. Le texte de l'IA est échappé.
    public static func example(_ state: FrenchText?) -> String {
        func button(_ title: String) -> String { "<button class=\"go\">\(title)</button>" }
        switch state {
        case nil: return button(String(localized: "Traduire", bundle: .main))
        case .busy: return "<i>\(String(localized: "Traduction…", bundle: .main))</i>" + button(String(localized: "Annuler", bundle: .main))
        case .done(let text, let note): return "<p>\(GlossaryRenderer().escape(text))</p>" + (note.map { "<i>\(GlossaryRenderer().escape($0))</i>" } ?? "") + button(String(localized: "Refaire", bundle: .main))
        case .failed(let note): return "<i>\(GlossaryRenderer().escape(note))</i>" + button(String(localized: "Réessayer", bundle: .main))
        }
    }

    /// La question qui a donné cette proposition.
    public static func source(_ choice: KeptWord.Choice) -> String {
        if choice.english, choice.japanese { return String(localized: "d’après les deux", bundle: .main) }
        return choice.english ? String(localized: "d’après l’anglais", bundle: .main) : String(localized: "d’après le japonais", bundle: .main)
    }

    /// Un seul mot français : la fiche peut l'ouvrir dans le dictionnaire français.
    public static func isSingleWord(_ text: String) -> Bool {
        let words = FrenchLookup.words(in: text)
        return words.count == 1 && String(text[words[0]]) == text
    }

    /// Pose les traductions (`kyoFR({"version.place-rang": html})`) et retire celles qui n'existent plus, sans recharger la
    /// page : la position reste. Un bouton est pris avant le toucher de la page, qui chercherait sinon son texte ; un mot
    /// français lui est laissé.
    public static let script = """
        (function(){
        const style=document.createElement('style');
        style.textContent=`
        .w-fr button{display:inline-flex;align-items:center;gap:6px;min-height:44px;margin:-4px 0;padding:0;border:none;background:none;color:inherit;font:600 17px -apple-system,sans-serif;text-align:left}
        .w-fr .end{display:flex;align-items:center;gap:12px;margin:14px 0 10px;font:12px -apple-system,sans-serif;color:var(--fg2)} .w-fr .end:before,.w-fr .end:after{content:'';flex:1;height:1px;background:var(--line)}
        .w-fr .ai,.w-fr .mine{overflow:hidden;margin:0 0 14px;border:1.5px solid var(--ai);border-radius:12px} .w-fr .bar{display:flex;align-items:center;justify-content:space-between;padding:0 0 0 12px;font:700 13px -apple-system,sans-serif;color:var(--ai);background:color-mix(in srgb,var(--ai) 14%,transparent)}
        .w-fr .mine{border-color:var(--line)} .w-fr .mine .bar{color:var(--fg);background:var(--bg2)}
        .w-fr button.from{margin:0;padding:0 12px;font-size:13px;color:var(--fg2)} .w-fr h4{margin:10px 12px 2px;font:600 12px -apple-system,sans-serif;color:var(--fg2)}
        .w-fr ul{margin:0 0 10px;padding:0 12px 0 30px;list-style:disc} .w-fr li{margin:3px 0} .w-fr li::marker{color:var(--ai)} .w-fr .words{font-weight:600}
        .w-fr button.go{font-size:13px;color:var(--ai)} .w-fr i{font-style:normal;font-size:13px;color:var(--fg2);margin-right:12px} .w-fr p{margin:2px 0}
        .example:has(.w-fr p) .none{display:none}`;
        document.head.appendChild(style);
        window.kyoFR=function(rows){
          for(const id in rows){
            const at=id.split('.')[1].split('-'), def=document.querySelector('[data-def="'+at[0]+'-'+at[1]+'"]');
            if(!def)continue;
            let el=document.getElementById('w-'+at.join('-'));
            if(!el){el=document.createElement('div');el.className='w-fr';el.id='w-'+at.join('-');el.lang='fr';def.appendChild(el)}
            el.dataset.row=id;
            if(el.kyo!==rows[id]){el.kyo=rows[id];el.innerHTML=rows[id]}
          }
          document.querySelectorAll('.w-fr').forEach(function(el){if(!(el.dataset.row in rows))el.remove()});
        };
        document.addEventListener('click',function(e){
          const row=e.target.closest('.w-fr');
          if(!row||!e.target.closest('button'))return;
          e.stopPropagation();
          window.webkit.messageHandlers.kyokasho.postMessage({type:'translate',row:row.dataset.row});
        },true);
        })();
        """
}

/// Traduction par l'IA d'un texte japonais de la fiche : explication d'un dictionnaire ou phrase d'exemple.
public enum FrenchText: Equatable, Sendable {
    case busy
    /// `note` : pourquoi la refaire a échoué.
    case done(String, note: String?)
    /// Pourquoi il n'y a pas de traduction.
    case failed(String)
}
