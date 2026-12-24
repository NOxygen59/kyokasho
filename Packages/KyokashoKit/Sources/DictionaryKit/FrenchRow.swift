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

    /// Mot gardé, posé sous son sens dans la page ; le toucher ouvre le menu. Le texte (réponse de l'IA, saisie) est échappé.
    public static func kept(_ text: String) -> String {
        let renderer = GlossaryRenderer()
        return "<button aria-label=\"\(renderer.attr(String(localized: "\(text), changer", bundle: .main)))\"><b>FR</b>\(renderer.escape(text))<u>✓</u></button>"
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

    /// Pose les mots gardés (`kyoFR({"version.mot-définition-rang": html}, rangsAvecCarte)`) et retire ceux qui ne le sont
    /// plus, sans recharger la page : la position reste.
    /// Le toucher est pris avant celui de la page, qui chercherait sinon le mot touché.
    public static let script = """
        (function(){
        const style=document.createElement('style');
        style.textContent=`
        .w-fr{list-style:none}
        .w-fr button{display:inline-flex;align-items:center;gap:6px;min-height:44px;margin:-4px 0;padding:0;border:none;background:none;color:inherit;font:600 17px -apple-system,sans-serif;text-align:left}
        .w-fr b{font:700 11px -apple-system,sans-serif;color:var(--ai);background:color-mix(in srgb,var(--ai) 16%,transparent);border-radius:6px;padding:3px 7px}
        .w-fr u{text-decoration:none;color:var(--read)}`;
        document.head.appendChild(style);
        window.kyoFR=function(rows,carded){
          if(carded)document.querySelectorAll('.btn.card,.btn.done').forEach(function(b){
            const done=carded.includes(+b.dataset.index);
            if(done!==b.classList.contains('done')&&b.dataset.other){const t=b.title;b.title=b.dataset.other;b.dataset.other=t}
            b.classList.toggle('done',done);b.classList.toggle('card',!done);b.textContent=done?'✓':'＋';
          });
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
            if(el.kyo!==rows[id]){el.kyo=rows[id];el.innerHTML=rows[id]}
          }
          document.querySelectorAll('.w-fr').forEach(function(el){if(!(el.dataset.row in rows))el.remove()});
        };
        document.addEventListener('click',function(e){
          if(!e.target.closest('.w-fr'))return;
          e.stopPropagation();
          if(e.target.closest('button'))window.webkit.messageHandlers.kyokasho.postMessage({type:'translate'});
        },true);
        })();
        """
}
