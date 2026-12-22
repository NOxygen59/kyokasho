// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59
const fs=require('fs'), assert=require('node:assert/strict')
const source=fs.readFileSync('Packages/KyokashoKit/Sources/DictionaryKit/GlossaryRenderer.swift','utf8').split('static let script = """')[1].split('"""')[0].replaceAll('\\\\','\\')
let handler, text, offset, posted, start
const window={webkit:{messageHandlers:{kyokasho:{postMessage:m=>posted=m.text}}}}
const target={closest:()=>null}
const NodeFilter={SHOW_ELEMENT:1,SHOW_TEXT:4};const document={createTreeWalker:()=>({nextNode:()=>null}),
  addEventListener:(name,cb)=>handler=cb,querySelectorAll:()=>[],
  caretRangeFromPoint:()=>({startOffset:offset,startContainer:{nodeType:3,textContent:text,length:text.length,parentElement:null}}),
  createRange:()=>({setStart:(node,x)=>start=x,setEnd(){},getBoundingClientRect:()=>({left:start,right:start+1,top:0,bottom:1}),surroundContents(){}}),
  createElement:()=>({})
}
eval(source)
let n=0
for (const line of ['prix plafond', 'emploi ; occupation ; travail', 'fenêtre, porte-fenêtre', 'l’enduit / éclairage', "œuvre, aujourd’hui"]) {
 text=line
 for(const word of line.split(/[ ,;/]+/)){
  for(let x=line.indexOf(word);x<line.indexOf(word)+word.length;x++){
   for(const delta of [0,1]){
    offset=x+delta;posted=null;handler({target,clientX:x+.5,clientY:.5})
    assert.equal(posted,word);n++
   }
  }
 }
}
console.log(n,'touchers OK')
for(const line of ['USB端子','Tシャツ','A型','AIの活用','A4','A4判','B５','H-2','ABー','ABC123']){
 text=line; offset=0;posted=null;handler({target,clientX:.5,clientY:.5});assert.equal(posted,line)
}
console.log('10 composés OK')
