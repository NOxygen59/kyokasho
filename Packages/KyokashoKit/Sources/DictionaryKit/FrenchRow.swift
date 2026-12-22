// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Foundation

/// Ligne « FR » posée sous un sens : un geste à la fois, « Traduire » puis toucher le bon mot (AV-UX-C-17).
public enum FrenchRow: Equatable, Sendable {
    /// `old` : mots déjà choisis pour un sens qui n'est plus dans la fiche, reproposés.
    case ask(old: [String])
    case busy
    /// `selected` : mot gardé. `note` : pourquoi il manque une réponse, ou pourquoi rien n'est enregistré.
    case choices([KeptWord.Choice], selected: String?, note: String?)
    /// `lookup` : un seul mot, consultable dans le dictionnaire français.
    case kept(String, lookup: Bool)

    /// Contenu de la ligne. Tout texte (réponse de l'IA, saisie) est échappé.
    public var html: String {
        let renderer = GlossaryRenderer()
        func button(_ action: String, _ label: String, style: String = "", value: String? = nil, title: String? = nil) -> String {
            "<button data-w=\"\(action)\" class=\"\(style)\"" + (value.map { " data-v=\"\(renderer.attr($0))\"" } ?? "")
                + (title.map { " aria-label=\"\(renderer.attr($0))\" title=\"\(renderer.attr($0))\"" } ?? "") + ">\(label)</button>"
        }
        func chip(_ text: String, _ source: String, selected: Bool = false) -> String {
            button("pick", renderer.escape(text) + (source.isEmpty ? "" : "<small>\(source)</small>"), style: selected ? "on" : "", value: text)
        }
        let ask = button("go", String(localized: "Traduire", bundle: .main), style: "go")
        let pen = button("pen", "✎", title: String(localized: "Écrire ma traduction", bundle: .main))
        var h = "<b>FR</b><span class=\"w-main\">"
        var note: String?
        switch self {
        case .ask(let old):
            h += old.map { chip($0, "✓") }.joined() + ask
        case .busy:
            h += "<i>\(String(localized: "Traduction…", bundle: .main))</i>" + button("stop", "✕", title: String(localized: "Annuler", bundle: .main))
        case .choices(let choices, let selected, let reason):
            if let selected, !choices.contains(where: { $0.text == selected }) { h += chip(selected, "✎", selected: true) }
            h += choices.map { chip($0.text, Self.source($0), selected: $0.text == selected) }.joined()
            h += (choices.isEmpty ? ask : "") + pen
            note = reason
        case .kept(let text, let lookup):
            h += button("open", renderer.escape(text) + " <u>✓</u>", style: "kept", title: String(localized: "\(text), changer", bundle: .main))
            if lookup { h += button("book", "📖", title: String(localized: "Consulter le dictionnaire français", bundle: .main)) }
        }
        h += "</span><span class=\"w-write\"><input type=\"text\" lang=\"fr\" maxlength=\"80\" autocapitalize=\"none\" autocomplete=\"off\" "
            + "placeholder=\"\(renderer.attr(String(localized: "Ta traduction", bundle: .main)))\">" + button("write", "OK", style: "go") + "</span>"
        return h + (note.map { "<em>\(renderer.escape($0))</em>" } ?? "")
    }

    public static func source(_ choice: KeptWord.Choice) -> String {
        choice.english ? (choice.japanese ? "EN 日" : "EN") : (choice.japanese ? "日" : "")
    }

    /// Un seul mot français : la fiche peut l'ouvrir dans le dictionnaire français.
    public static func isSingleWord(_ text: String) -> Bool {
        let words = FrenchLookup.words(in: text)
        return words.count == 1 && String(text[words[0]]) == text
    }

    /// Pose les lignes (`kyoFR({"version.mot-définition-rang": html}, blocDeepL, rangsAvecCarte)`) sans recharger la page : la position reste.
    /// Les gestes de la ligne sont pris avant ceux de la page, qui chercheraient sinon le mot touché.
    public static let script = """
        (function(){
        const style=document.createElement('style');
        style.textContent=`
        .w-fr{display:flex;flex-wrap:wrap;align-items:center;gap:6px;margin:5px 0 9px;list-style:none;font:500 15px -apple-system,sans-serif}
        .w-fr>b{font:700 11px -apple-system,sans-serif;color:var(--ai);background:color-mix(in srgb,var(--ai) 16%,transparent);border-radius:6px;padding:3px 7px}
        .w-fr .w-main,.w-fr .w-write{display:flex;flex-wrap:wrap;align-items:center;gap:6px}
        .w-fr .w-write,.w-fr.writing .w-main{display:none} .w-fr.writing .w-write{display:flex;flex:1}
        .w-fr button{font:inherit;color:inherit;background:var(--bg2);border:1px solid color-mix(in srgb,var(--ai) 45%,transparent);border-radius:17px;min-height:34px;min-width:34px;padding:4px 13px}
        .w-fr button.go{color:var(--ai);font-weight:600} .w-fr button.on{background:color-mix(in srgb,var(--ai) 28%,transparent);font-weight:600}
        .w-fr button.kept{border:none;background:none;padding:4px 2px;font-size:17px;font-weight:600} .w-fr u{text-decoration:none;color:var(--read)}
        .w-fr small{font-size:10px;opacity:.65;margin-left:5px;vertical-align:3px} .w-fr i{font-style:normal;color:var(--fg2)}
        .w-fr em{flex-basis:100%;font-style:normal;font-size:13px;color:var(--fg2)}
        .w-fr input{flex:1;min-width:120px;font:inherit;font-size:16px;color:inherit;background:var(--bg2);border:1.5px solid var(--ai);border-radius:10px;padding:6px 10px}`;
        document.head.appendChild(style);
        window.kyoFR=function(rows,block,carded){
          if(carded)document.querySelectorAll('.btn.card,.btn.done').forEach(function(b){
            const done=carded.includes(+b.dataset.index);
            if(done!==b.classList.contains('done')&&b.dataset.other){const t=b.title;b.title=b.dataset.other;b.dataset.other=t}
            b.classList.toggle('done',done);b.classList.toggle('card',!done);b.textContent=done?'✓':'＋';
          });
          const deepl=document.querySelector('.fr-tr');
          if(block&&deepl&&window.kyoBlock!==block){window.kyoBlock=block;deepl.outerHTML=block}
          for(const id in rows){
            const at=id.split('.')[1].split('-'), def=document.querySelector('[data-def="'+at[0]+'-'+at[1]+'"]');
            if(!def)continue;
            let el=document.getElementById('w-'+at.join('-'));
            if(!el){
              const senses=def.querySelectorAll('[data-sc-content="glossary"]');
              el=document.createElement('div');el.className='w-fr';el.id='w-'+at.join('-');el.lang='fr';
              if(senses[at[2]])senses[at[2]].after(el);else def.appendChild(el);
            }
            el.dataset.row=id;
            if(el.kyo!==rows[id]){el.kyo=rows[id];el.innerHTML=rows[id];el.classList.remove('writing')}
          }
        };
        function send(row,action,text){window.webkit.messageHandlers.kyokasho.postMessage({type:'word',row:row.dataset.row,action:action,text:text||''})}
        function write(row){const text=row.querySelector('input').value.trim();if(text)send(row,'write',text);else{row.classList.remove('writing');send(row,'unpen')}}
        document.addEventListener('click',function(e){
          const row=e.target.closest('.w-fr');if(!row)return;
          e.stopPropagation();
          const b=e.target.closest('[data-w]');if(!b)return;
          if(b.dataset.w==='pen'){row.classList.add('writing');row.querySelector('input').focus();send(row,'pen');return}
          if(b.dataset.w==='write'){write(row);return}
          send(row,b.dataset.w,b.dataset.v);
        },true);
        document.addEventListener('keydown',function(e){
          const row=e.target.closest&&e.target.closest('.w-fr');
          if(row&&e.target.tagName==='INPUT'&&e.key==='Enter'&&!e.isComposing){e.preventDefault();write(row)}
        },true);
        })();
        """
}
