# Composants tiers

## Dépendances (Swift Package Manager)

| Composant | Auteur | Licence | Source |
|---|---|---|---|
| GRDB.swift 7.x | Gwendal Roué | MIT | https://github.com/groue/GRDB.swift |

## Code porté

Aucun pour l'instant (V1–V2 = code original uniquement). Chaque portage futur sera listé ici avec
l'URL du dépôt, le commit source et la licence, et gardera l'en-tête de copyright d'origine.

## Inspirations (comportement seulement, aucun code repris en V1)

- Aidoku (GPL-3.0) — https://github.com/Aidoku/Aidoku : réglages du lecteur.
- Yomitan (GPL-3.0) — https://github.com/yomidevs/yomitan : prévu pour la V3.

## Code porté (V3)

| Fichier(s) | Source | Commit | Licence |
|---|---|---|---|
| `Packages/KyokashoKit/Sources/YomitanKit/JapaneseText.swift` | yomidevs/yomitan `ext/js/language/ja/japanese.js` | `876253ca12e38aa6b0be3617e84827db5d9782b3` | GPL-3.0-or-later |
| `Packages/KyokashoKit/Sources/YomitanKit/LanguageTransformer.swift` | yomidevs/yomitan `ext/js/language/language-transformer.js` | idem | GPL-3.0-or-later |
| `Packages/KyokashoKit/Sources/YomitanKit/Resources/japanese-transforms.json` | données exportées de yomidevs/yomitan `ext/js/language/ja/japanese-transforms.js` (script `scripts/export_yomitan_transforms.mjs`) | idem | GPL-3.0-or-later |

Copyright (C) 2024-2026 Yomitan Authors, (C) 2020-2022 Yomichan Authors. https://github.com/yomidevs/yomitan

## Dépendances ajoutées (V3)

| Composant | Auteur | Licence | Source |
|---|---|---|---|
| ZIPFoundation 0.9.x | Thomas Zoechling | MIT | https://github.com/weichsel/ZIPFoundation |

## Dépendances ajoutées (V4)

| Composant | Auteur | Licence | Source |
|---|---|---|---|
| swift-fsrs (main, commit 4fbaf20) | Ben Smiley | MIT | https://github.com/open-spaced-repetition/swift-fsrs |

## Format seulement (V4)

| Composant | Auteur | Licence | Usage |
|---|---|---|---|
| genanki (commit 73f1debf) | Kerrick Staley | MIT | Description du format `.apkg` d'Anki. **Format seulement, aucun code copié** : l'export est réécrit en Swift. |

## OCR (V5)

| Composant | Auteur | Licence | Usage |
|---|---|---|---|
| ONNX Runtime (onnxruntime-swift-package-manager 1.24.2, via le miroir `NOxygen59/onnxruntime-swift-package-manager` depuis le retrait du dépôt de Microsoft en 11/2026 ; binaires originaux, mêmes empreintes) | Microsoft | MIT | Exécution des modèles OCR sur l'iPad |
| Modèles PP-OCRv5 mobile (det + rec, ONNX) | PaddlePaddle ; conversion RapidAI/RapidOCR | Apache-2.0 | **Téléchargés à la demande**, jamais dans le dépôt |
| Modèles de mise en page PP-DocLayout v3 (Apache-2.0, PaddlePaddle) et DocLayout-YOLO DocStructBench (AGPL-3.0, OpenDataLab), versions ONNX de RapidAI/RapidLayout (Apache-2.0) ; pré/post-traitement repris de RapidLayout | PaddlePaddle ; OpenDataLab ; RapidAI | Apache-2.0 / AGPL-3.0 | **Téléchargés à la demande**, jamais dans le dépôt ; texte mis en forme |
| Dictionnaire `ppocrv5_dict.txt` | PaddlePaddle | Apache-2.0 | Téléchargé avec le modèle |
| NDLOCR-Lite (modèles DEIM + PARSeq, `NDLmoji.yaml`) | National Diet Library (Japon) | CC-BY-4.0 | **Téléchargés à la demande** ; crédit dans « À propos » |
| PaddleOCR, RapidOCR, NDLOCR-Lite (code Python) | idem | Apache-2.0 / CC-BY-4.0 | **Comportement seulement** : prétraitement et décodage réécrits en Swift, aucun code copié |
| MLX Swift 0.29.1, mlx-swift-lm 2.29.3 | ml-explore (Apple) | MIT | Exécution du modèle IA GLM-OCR |
| `Packages/GLMOCRKit/Sources/GLMOCRKit/GlmOcr.swift`, `QwenVLHelpers.swift` | ml-explore (mlx-swift-lm 2.31.3 / 2.29.3), d'après mlx-vlm (Prince Canuma) | MIT | **Code copié et adapté** (iOS 16) ; Copyright (c) 2024 ml-explore, licence MIT conservée |
| swift-transformers 1.1.9 | Hugging Face | Apache-2.0 | Tokenizer de GLM-OCR (dépendance de mlx-swift-lm) |
| Modèle GLM-OCR 4 bits (mlx-community/GLM-OCR-4bit) | Zhipu AI ; conversion mlx-community | MIT | **Téléchargé à la demande**, jamais dans le dépôt |
| `Packages/GLMOCRKit/Sources/GLMOCRKit/PaddleOCRVL.swift` | mlx-vlm `models/paddleocr_vl` (Prince Canuma), structure reprise de `GlmOcr.swift` de mlx-swift-lm (ml-explore) | MIT | **Code porté** de Python vers Swift ; Copyright © 2025 Prince Canuma, (c) 2024 ml-explore, textes plus bas |
| `Packages/GLMOCRKit/Sources/GLMOCRKit/PaddleImage.swift` | Pillow 13, `src/libImaging/Resample.c` (redimensionnement bicubique) ; `smart_resize` de mlx-vlm | MIT-CMU ; MIT | **Méthode réécrite** en Swift pour donner les mêmes octets ; textes plus bas |

## Analyseur japonais (0.8.4)

- **MeCab 0.996** — Taku Kudo, Nippon Telegraph and Telephone Corporation. Licence triple GPL / LGPL / **BSD** :
  BSD choisie. Code source copié sans changement dans `Packages/KyokashoKit/Sources/MeCabC` (sauf `config.h`,
  écrit pour iOS) ; texte de la licence dans `Sources/MeCabC/LICENSE-BSD`. https://github.com/taku910/mecab
- **UniDic 2.1.2** (via **unidic-lite 1.0.8**, Paul McCann, MIT) — UniDic Consortium, licence triple GPL / LGPL /
  **BSD** : BSD choisie. **Pas dans le dépôt** : téléchargé à la demande depuis PyPI
  (`unidic-lite-1.0.8.tar.gz`, SHA-256 vérifié). https://github.com/polm/unidic-lite Depuis la 1.9.1, l'app contient les accents
  de ses mots, réunis à ceux de Kanjium (voir « Accents des mots »).

## MLX récent sur iOS 16 + OvisOCR2 (0.8.4)

- **mlx-swift 0.32.3** et **mlx-swift-lm 3.32.3** (Apple, MIT) — utilisés via les forks
  `NOxygen59/mlx-swift` et `NOxygen59/mlx-swift-lm`, branche `ipad-ios16` (rétroportage iOS 16 : bfloat logiciel
  dans les noyaux Metal, voir leur `IPAD-IOS16.md`). GLM-OCR vient désormais de mlx-swift-lm (notre copie retirée).
- **swift-transformers 1.3.5** (Hugging Face, Apache-2.0) — tokenizers (et ses dépendances swift-jinja,
  swift-huggingface, swift-collections, swift-crypto, yyjson : Apache-2.0 / MIT).
- **OvisOCR2** (ATH-MaaS, Apache-2.0), conversion MLX 8 bits par tokimoa (Apache-2.0). **Pas dans le dépôt ni
  dans l'app** : téléchargé à la demande depuis Hugging Face (`tokimoa/ovisocr2-mlx-8bit`, SHA-256 vérifié).
- **Gemma 4 E4B Heretic** (Google, Apache-2.0, modifié par coder3101 avec Heretic), conversion MLX 4 bits par McG-221. **Pas dans le
  dépôt ni dans l'app** : téléchargé à la demande depuis Hugging Face (`McG-221/gemma-4-E4B-it-heretic-mlx-4Bit`, commit
  `b0caa71ef36eabebafb01e23904195e751c5f8c4`).
- **Qwen3.5-4B** (Alibaba Qwen, Apache-2.0), conversion MLX 4 bits par mlx-community. **Pas dans le dépôt ni
  dans l'app** : téléchargé à la demande depuis Hugging Face (`mlx-community/Qwen3.5-4B-4bit`, commit
  `0e7ffd5c629ef7719d4cbc04069232580bfa9d9c` ; poids et tokenizer vérifiés par SHA-256).

## Batterie du lecteur (05/11/2026)

- **DuoBar** (Mike Li, MIT, https://github.com/Mikeli7666/DuoBar) — géométrie de l'anneau de l'iPhone Duo, proportions
  (trait, ouverture, éclair) et règle de couleur reprises et réécrites pour iPadOS dans `DuoBatteryRing.swift` et
  `ReaderStatusBadge.swift`. Licence : `LICENSES/MIT.txt`, Copyright (c) 2026 Mike Li.

## Autres dépendances transitives (11/11/2026)

Tirées par mlx-swift-lm et swift-transformers, épinglées dans les `Package.resolved` : **swift-numerics** (Apple,
Apache-2.0), **swift-asn1** (Apple, Apache-2.0), **swift-syntax** (Apple, Apache-2.0, à la compilation seulement),
**eventsource** (mattt, MIT). Aucun code copié.

## Textes de licence du portage PaddleOCR-VL

mlx-vlm :

```
MIT License

Copyright © 2025 Prince Canuma

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

Pillow :

```
The Python Imaging Library (PIL) is

    Copyright © 1997-2011 by Secret Labs AB
    Copyright © 1995-2011 by Fredrik Lundh and contributors

Pillow is the friendly PIL fork. It is

    Copyright © 2010 by Jeffrey 'Alex' Clark and contributors

Like PIL, Pillow is licensed under the open source MIT-CMU License:

By obtaining, using, and/or copying this software and/or its associated
documentation, you agree that you have read, understood, and will comply
with the following terms and conditions:

Permission to use, copy, modify and distribute this software and its
documentation for any purpose and without fee is hereby granted,
provided that the above copyright notice appears in all copies, and that
both that copyright notice and this permission notice appear in supporting
documentation, and that the name of Secret Labs AB or the author not be
used in advertising or publicity pertaining to distribution of the software
without specific, written prior permission.

SECRET LABS AB AND THE AUTHOR DISCLAIMS ALL WARRANTIES WITH REGARD TO THIS
SOFTWARE, INCLUDING ALL IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS.
IN NO EVENT SHALL SECRET LABS AB OR THE AUTHOR BE LIABLE FOR ANY SPECIAL,
INDIRECT OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES WHATSOEVER RESULTING FROM
LOSS OF USE, DATA OR PROFITS, WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE
OR OTHER TORTIOUS ACTION, ARISING OUT OF OR IN CONNECTION WITH THE USE OR
PERFORMANCE OF THIS SOFTWARE.
```

## 日本語文型データベース (Nihongo Bunkei Database)

- Prashant Pardeshi et Yuriko Sunakawa, NINJAL, version 2026.01 : <https://doi.org/10.15084/0002000610>
- Licence : [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)
- Modifications : 586 fiches de l'app sont des sens de cette base **traduits et adaptés en français** par une IA (exemples compris).
- Usage : ces fiches, le contrôle des autres, dont les remarques ont été reformulées en français, et « Explication officielle »
  de 826 fiches. L'app contient des extraits : sens, remarques, constructions et trois exemples au plus par construction, sans les
  lectures ni la mise en forme d'origine. La base n'est pas dans le dépôt : `tools/build_official_grammar.py` la lit au moment de construire l'app.

## KanjiVG

- © 2009-2026 Ulrich Apel, version 20260714 : <https://kanjivg.tagaini.net>, <https://github.com/KanjiVG/kanjivg>
- Licence : [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/)
- Usage : ordre des traits et « Fait de » dans la fiche d'un kanji. Le crédit est écrit sous « Fait de », toujours visible.
- Modifications : l'app contient un extrait (`kanjivg.tsv`) : tracés et premiers composants de 6 431 kanji, sans les variantes
  d'écriture ni les numéros. **Cet extrait reste sous CC BY-SA 3.0**, comme sa première ligne le dit ; le code qui le lit n'en dépend pas.
  L'archive n'est pas dans le dépôt : `tools/build_kanji_strokes.py` la lit au moment de construire l'app.

## Accents des mots (1.9.1)

- **Kanjium** : © Uros O., `accents.txt` du dépôt au 03/10/2026 (commit `9ebca458`), <https://github.com/mifunetoshiro/kanjium>. Mention demandée par
  l'auteur : « The pitch accent notation, verb particle data, phonetics, homonyms and other additions or modifications to EDICT, KANJIDIC or
  KRADFILE were provided by Uros O. through his free database. »
- **UniDic 2.1.2** : © The UniDic Consortium, licence BSD choisie (voir « Analyseur japonais »).
- Licence du fichier de l'app, `accents.tsv` : [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/), comme sa première ligne le dit ; le code
  qui le lit n'en dépend pas.
- Usage : trait d'intonation dans les fiches, les listes et les cartes.
- Modifications : les deux listes sont réunies (283 794 mots) ; lectures en hiragana, sans les noms de personnes, ni les mots où les deux
  sources se contredisent, dont l'accent dépend de l'emploi ou qui se disent en deux groupes. Le fichier n'est pas dans le dépôt : `tools/build_pitch_accents.py` le fabrique.

Texte de la licence BSD d'UniDic :

```text
Copyright (c) 2011-2013, The UniDic Consortium
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are
met:

 * Redistributions of source code must retain the above copyright
   notice, this list of conditions and the following disclaimer.

 * Redistributions in binary form must reproduce the above copyright
   notice, this list of conditions and the following disclaimer in the
   documentation and/or other materials provided with the
   distribution.

 * Neither the name of the UniDic Consortium nor the names of its
   contributors may be used to endorse or promote products derived
   from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```
