# IA locale sur iOS 16 — comment ça marche (à lire avant de toucher à MLX ou aux modèles)

> Écrit le 22/10/2026, état v0.8.6. Tout ce qui suit a été **vérifié sur l'iPad de l'utilisateur** (OvisOCR2 lit,
> l'analyse et la vérification de double page marchent : « BORDEL ÇA FONCTIONNE DE FOU ») sauf mention contraire.

## 1. Les pièces

| Pièce | Où | Rôle |
|---|---|---|
| **MLX** (Apple, C++ + Metal) | fork `NOxygen59/mlx-swift`, branche **`ipad-ios16`** (défaut), clone `~/Projets-iPad/mlx-swift` | moteur de calcul GPU |
| **mlx-swift-lm** (modèles LLM/VLM en Swift) | fork `NOxygen59/mlx-swift-lm`, branche **`ipad-ios16`**, clone `~/Projets-iPad/mlx-swift-lm` | Qwen3.5 (OvisOCR2, OvisOCR3), Hunyuan (Hy-MT3), GLM-OCR… |
| **swift-transformers 1.3.5** (Hugging Face) | dépendance de `Packages/GLMOCRKit` | tokenizers (mlx-swift-lm 3.x ne les charge plus lui-même) |
| **`Packages/GLMOCRKit`** | dépôt kyokasho | nos lecteurs : `GLMOCREngine`, `ReadingKit` (choix du lecteur) → `DuoReader` / `OvisOCR2Reader`, `PageTranslator`, `GLMModel` (cache), `Tokenizers+MLX.swift` |
| **ONNX Runtime** (Microsoft) | `ONNXOCRKit` | NDLOCR-Lite, PP-OCRv5, PP-DocLayout, DocLayout-YOLO (pas MLX) |
| **MeCab + UniDic-lite** | `MeCabC` + `MorphologyKit` | analyseur japonais (furigana), C++ CPU, dictionnaire `mmap` |

Versions de base : mlx-swift **0.32.3**, mlx-swift-lm **3.32.3**. `Package.resolved` de l'app épingle une
**révision** des forks : après chaque `git push` dans un fork, **mettre à jour l'épingle** (sinon Xcode garde l'ancienne) :

```
cd ~/Projets-iPad/kyokasho && f=$(find Kyokasho.xcodeproj -name Package.resolved | head -1)
A=$(git -C ~/Projets-iPad/mlx-swift rev-parse HEAD) B=$(git -C ~/Projets-iPad/mlx-swift-lm rev-parse HEAD) F=$f python3 - <<'EOF'
import json,os
d=json.load(open(os.environ['F']))
for p in d['pins']:
    if p['identity']=='mlx-swift': p['state']['revision']=os.environ['A']
    if p['identity']=='mlx-swift-lm': p['state']['revision']=os.environ['B']
json.dump(d,open(os.environ['F'],'w'),indent=2)
EOF
trash build/ipa/DerivedData/SourcePackages/checkouts/mlx-swift*   # après accord pour la mise à jour
```
Contrôle dans le binaire : `unzip` du `.tipa` puis `strings Payload/Kyokasho.app/Kyokasho | grep -c '<texte du correctif>'`.

## 2. Pourquoi des forks : ce qui bloquait iOS 16, et comment c'est comblé

**Règle de l'utilisateur** : combler par du code qui fait **exactement la même chose**, jamais retirer ou couper un
contrôle (mémoire `ios16-backport-rules`). Chaque correctif est listé dans `IPAD-IOS16.md` de chaque fork.

### mlx-swift (`~/Projets-iPad/mlx-swift`)
1. `Package.swift` : `.iOS(.v16)` (déclarait 17). Dossier **`Source/Cmlx/ios16-overrides`** ajouté **en premier** dans
   `cSettings` **et** `cxxSettings` (`headerSearchPath`) : un en-tête de même chemin y remplace celui d'un sous-module
   (les réglages C passent avant les C++ : il faut les deux).
2. **`bfloat` natif = Metal 3.1 (iOS 17)** : MLX ≥ 0.30 l'utilise partout. Remplacé par le **bfloat logiciel**
   `_MLX_BFloat16` de mlx-swift 0.29.1 (`tools/ipad-ios16-bf16-software.h`). Sites adaptés : `utils.h`
   (`val.bits_` au lieu de `as_type<uint16_t>`), `fp8.h` (constructeur `bits_to_bfloat`), `complex.h` (complexe
   bfloat = tests de compilation seulement, retirés), `dot.h` (lecture `vec<T,4>` → élément par élément pour le bfloat).
3. Ces noyaux existent **deux fois** : `Source/Cmlx/mlx-generated/metal/*.h` (compilés par Xcode dans
   `default.metallib`) **et** `Source/Cmlx/mlx-generated/*.cpp` (texte embarqué, compilé **sur l'iPad** à la volée =
   JIT). Le dossier `mlx/mlx/backend/metal/kernels` du sous-module est **exclu** du build : ne pas y toucher.
   → **`python3 tools/ipad-ios16-patch.py`** applique tout aux deux, rejouable, échoue s'il reste du Metal 3.1.
4. **Langage Metal du JIT** : `device.cpp` choisissait ≥ 3.1. Remplacé par `ios16-overrides/src/metal_device.cpp`
   (l'original est **exclu** dans `Package.swift`) : branche « iOS 17 → 3.1, sinon **3.0** ».
   Variable d'essai **`MLX_METAL_LANGUAGE_VERSION=30`** : force Metal 3.0 sur Mac.
5. **`metal::remove_addrspace_t`** (Metal 3.1, absent du compilateur d'iOS 16, **présent sur Mac même en 3.0** : le test
   Mac ne le voyait pas) → `mlx_remove_addrspace_t`, copie exacte de la définition d'Apple (`metal_type_traits`),
   insérée avant `#define integral_const_binop` (script).
6. **`#pragma clang fp reassociate(off)`** (noyau GatedDelta de mlx-swift-lm, somme de Kahan) inconnu du clang
   d'iOS 16 → dans `metal_device.cpp::build_library_`, si Metal < 3.1 : directive retirée **et**
   `setFastMathEnabled(false)` pour cette bibliothèque (même garantie : aucune réassociation).
7. `std::format` (mlx-c `private/io.h`) exige libc++ d'iOS 16.3+ → `ios16-overrides/mlx/c/private/io.h` = copie avec
   les **mêmes messages** construits par concaténation. **Interdit** : `_LIBCPP_DISABLE_AVAILABILITY` (a fait
   planter la 0.8.4 au lancement : `exception_ptr::__from_native_exception_pointer` absent d'iOS 16).
8. **`simdgroup_matrix<bool>`** (masque booléen de l'attention « steel », Qwen3-VL en traduction) : le compilateur
   d'iOS 16 refuse même sa **déclaration** dans `BaseMMAFrag<bool>` (le Mac l'accepte : pas reproductible) →
   `mlx_simdgroup_matrix_or_none` (script) : type vide pour `bool` seulement, jamais utilisé. Journal 0.8.7 :
   « Unable to build metal library … is_simdgroup_matrix_element<bool> ». Test Mac Metal 3.0 : traduction OK.

### mlx-swift-lm (`~/Projets-iPad/mlx-swift-lm`)
1. `Package.swift` : `.iOS(.v16)`, trait `FoundationModelsIntegration` coupé par défaut, dépend du fork mlx-swift
   (`branch: "ipad-ios16"`). Pour compiler contre le clone local : remplacer temporairement par
   `.package(path: "../mlx-swift")`, puis `git checkout Package.swift` avant de committer.
2. `GenerationWorker.swift` : `DispatchSerialQueue` (iOS 17) → `QueueSerialExecutor` maison sur `DispatchQueue`.
3. `Load.swift` : chargement des poids sur une file Dispatch (qui perd le gestionnaire d'erreurs MLX de la tâche) →
   enveloppé dans `withError { }` : une erreur MLX devient un `throw` au lieu d'arrêter l'app.

### Méthode qui a marché (à refaire pour tout nouvel obstacle)
- L'iPad dit **le premier** obstacle seulement (le compilateur Metal s'arrête au premier fichier en erreur). Boucle :
  journal de diagnostic → corriger → **chercher tout de suite les semblables** dans tous les noyaux
  (`grep -rhoE '#pragma …'`, `grep -ohE 'metal::[a-zA-Z_]+'`, comparer à ce que Metal 3.0 connaît) → test Mac
  `MLX_METAL_LANGUAGE_VERSION=30` → épingle → `.tipa`.
- Le Mac ne reproduit pas tout (son compilateur Metal est plus récent) : le **journal de diagnostic de l'iPad** fait
  foi (Réglages → Aide et informations → Aide au diagnostic → Mode diagnostic ; l’activation n’ajoute pas d’indicateur au lecteur).
  « Voir le journal » et « Partager le journal » sont sur le même écran ; le partage transmet le fichier entier, sans filtrage.
  Ne publier qu’un extrait relu et expurgé. Les erreurs MLX sont notées même sans mode diagnostic et en cas d’arrêt.
- Erreurs MLX dans l'app : jamais d'arrêt. `Diagnostics.start()` pose un gestionnaire global qui **note puis**
  `fatalError` (dernier recours) ; les lectures sont dans `withError { }` (`PageVLMReader.read`, `GLMModel.read`,
  `PageTranslator`) → erreur de page affichée.

## 2 bis. Vitesse (mesures du 22/10, Mac Metal 3.0, vraie page du manuel)

- OvisOCR2 (8 bits) : **lecture de l'image 1,6 s** (1358 jetons à ≈ 830 /s), **écriture du texte 19 s** (849 jetons
  à ≈ 44 /s) = 92 % du temps. L'écriture est limitée par la bande passante mémoire (poids relus à chaque jeton).
- Essayé et **écarté** : passer les paramètres `bfloat16` en `float16` au chargement (texte identique, **aucun gain** :
  21,0 s contre 21,0 s). Le `bfloat16` logiciel n'est pas le goulot.
- Gains sans perte faits : ne jamais relire une page déjà lue (scan à l'ouverture → vérification, mise en page,
  analyse réutilisent `ovisocr2-<page>.md`). Pistes restantes, **avec** risque de qualité : Ovis en 4 bits (≈ ×1,6
  attendu), cache clé-valeur quantifié, GLM-OCR par groupes de lignes (B7). Mesure : `testProfileRealPage`.

**Essai du 01/01/2027** (Mac M2 Pro, `MLX_METAL_LANGUAGE_VERSION=30`, Qwen3.5-4B et Hy-MT3 7B, 4 bits) :

- Notre fork (0.32.3 / 3.32.3) écrit aussi vite que l'officiel 0.33.1 / 3.33.0 : ≈ 60 jetons/s des deux côtés. Pas de montée de version.
- **`TextModel`** charge le chat et la traduction sans la partie image (Qwen3.5 : −0,65 Go) et en `float16` : question de 1 900 jetons lue en
  3,5 s au lieu de 4,8 s (Hy-MT3, 2 800 jetons : 10 à 12 s au lieu de 14 s). Écriture inchangée. L'écart au calcul en 32 bits est 20 à 60 fois
  plus petit qu'en `bfloat16`. Les lecteurs d'images gardent leur format.
- Les noyaux Metal se compilent au premier calcul après une installation (22 s ici) : `TextModel` le fait pendant le chargement.
- **Écarté** : MTP (`Qwen3.5-4B-MTP-4bit`, décodage spéculatif). 66 à 79 % des jetons devinés sont justes, mais aucun gain de vitesse, et le
  pic monte de 1,3 Go sur une longue question. Blocs de lecture de 128 à 1 024 jetons : même vitesse, pic de 2,9 à 3,9 Go.
- iPad : rien de mesuré.

## 3. Nos lecteurs (Packages/GLMOCRKit)

- **`GLMModel`** (actor) : **un seul modèle MLX en mémoire**. `container(directory:extraEOSTokens:)` garde le chargé,
  partage un chargement en cours (`loading`), libère l'autre modèle avant d'en charger un nouveau ;
  `unload(directory:)` ne libère que celui-là. `MLX.GPU.set(cacheLimit: 256 Mo)`.
  Toute lecture passe par `GLMModel.using` : cache GPU vidé après, modèle libéré après 45 s d'inactivité,
  au retour à la bibliothèque et en arrière-plan (`GLMOCREngine.unloadIfIdle`).
- **Chargement** : `VLMModelFactory.shared.loadContainer(from: LocalOnly(), using: TransformersTokenizerLoader(),
  configuration: ModelConfiguration(directory:extraEOSTokens:))` — modèles déjà sur l'iPad (`ModelStore`), aucun
  téléchargement ici ; `TransformersTokenizerLoader` = pont écrit à la main (même code que la macro
  `#huggingFaceTokenizerLoader`).
- **Génération** : `UserInput(chat: [.user(prompt, images: [.ciImage(…)])], additionalContext:)` (jamais
  `UserInput(prompt:images:)` : perd les images), `MLXLMCommon.generate(… temperature: 0)`, rappel
  `Task.isCancelled ? .stop : .more` (sinon une annulation laisse tourner jusqu'à `maxTokens`).
- **Longueur bornée** : `DocumentAnalysisService.tokenBudget(page)` = ≈ 2 × texte trouvé par l'OCR + 256 (≤ 4096) :
  un modèle qui boucle ne remplit plus la mémoire.
- **Lectures en boucle repérées après coup** (PLAN-OVIS-BOUCLES-001, étape 1) : `OCRKit/RepetitionDetector`, sans IA,
  signale une lecture Ovis ou une traduction où un bloc de 1 à 60 caractères se répète d'affilée (8 copies jusqu'à 3
  caractères, 5 au-delà, 40 caractères couverts au moins, mise en forme exclue) ou une ligne revient 4 fois. Fenêtre
  « Pages en boucle » (menu du livre, ou « … › Ce livre » dans le lecteur) ; les lectures corrigées à la main ne sont pas
  examinées. Seuils réglés sur des exemples inventés tant qu'aucun export réel n'est fourni.
- **Relance d'une page en boucle** (AV-BOUCLES-02) : `DocumentAnalysisService.retryLoops`, Ovis puis vote puis
  traductions. Seule cette relance passe `antiLoop: true` : pénalité de répétition 1,1 sur 64 jetons, et texte arrêté par
  la limite de longueur refusé (`TruncatedOutput`). Le nouveau texte ne remplace l'ancien que par
  `DocumentAITextStore.replaceLoop` (ni vide, ni en boucle) ; sinon l'ancien et ses traductions restent.
- **Mémoire libre vérifiée** avant chargement (`os_proc_available_memory`, `PageVLMReader.minimumFreeMemory`) → erreur
  claire plutôt qu'un arrêt par iOS. Droits TrollStore : `increased-memory-limit` + `extended-virtual-addressing`.

| Modèle | Fichier / spec | Taille | Rôle | Mesures (Mac, Metal 3.0, vraie page) |
|---|---|---|---|---|
| **OvisOCR2** (Qwen3.5, 0,9 B, 8 bits) | `ModelSpec.ovisocr2`, `OvisOCR2Reader` (consigne officielle de la carte HF, `enable_thinking: false`, 1600 px) | 1 Go | ancien lecteur, gardé jusqu'à la validation du kit sur l'iPad : page → Markdown | ≈ 22 s/page, pic GPU 2,1 Go, texte excellent |
| **GLM-OCR** (0,9 B, 4 bits) | `ModelSpec.glmocr`, `GLMOCREngine` (ligne par ligne, détection PP-OCRv5) | 1,2 Go | relecture des lignes douteuses, 2e voix de l'analyse | ≈ 1 s/ligne |
| **Kit de lecture** (OvisOCR3 + PaddleOCR-VL 1.8, 8 bits) | `ReadingKit`, `DuoReader`, `ModelSpec.duoModels` | 2,1 Go | **lecteur conseillé** ; Complet (`auto` dans le code) : les deux, Rapide : OvisOCR3 seul | 55 à 59 s/page (Mac) ; iPad non mesuré |
| **Gemma 4 E4B Heretic** (4 bits, texte seul) | `ModelSpec.gemma4e4bheretic`, `QwenChat`, `GemmaModel` (table « par couche » lue dans le fichier) | 2,6 Go sur Mac, pas mesuré sur l'iPad | **chat**, en plus de Qwen3.5 |
| **Hy-MT3 7B** (4 bits, texte seul) | `ModelSpec.hymt3`, `PageTranslator`, `TextModel` | 4,2 Go | **traduction** la plus fiable : 39 fautes graves sur 8 pages contre 72 pour Qwen3.5 | 41 s/page, pic 4,7 Go ; iPad non mesuré |
| **Qwen3.5-4B** (4 bits) | `ModelSpec.qwen35chat4b`, `QwenChat` (MLX `qwen3_5`) | 3,06 Go | chat sur les pages lues par l'IA, et **traduction** légère (`PageTranslator`) ; chargement exclusif avec les autres IA | traduction 33 s/page, 4 Go ; iPad non mesuré |

### Traduire une page (PLAN-FIN-KITS-001)

`PageTranslation` (OCRKit, sans modèle, testé) découpe le Markdown : titres, tableaux, images et retours sont recopiés, l'IA
ne reçoit que le japonais, en lignes numérotées de 500 signes au plus par envoi. Une ligne suspecte (vide, nombre perdu,
japonais laissé, trop courte) est refaite seule une fois ; sans réponse, elle reste en japonais. La consigne ne suppose
aucun sujet ; le lexique n'est imposé qu'au français, et jamais à un manga. Un mot touché (`PageTranslator.forWord`, 22/12/2026) passe par le traducteur choisi dans sa fiche (`ai.wordTranslator`, 25/12/2026 ; Qwen3.5-4B au départ, sinon celui qui est installé), quel que soit le réglage des pages ; il traduit aussi l'explication japonaise et les phrases d'exemple (`french(of:)`), et `ModelSlot.acquireIfFree` refuse au lieu de remplacer un modèle en service ; donner la lecture en kana ne change pas les réponses (40 mots, Mac). `HunyuanText` enregistre Hy-MT3 auprès du
chargeur commun (modèles à image), sans toucher à la façade `GLMModel`.

**Traducteur libre (26/12/2026).** `TextTranslation` (OCRKit) découpe un texte de 10 000 signes au plus en morceaux et écrit la consigne ; `PageTranslator.translate(_:from:into:)` la lance. La consigne de Hy-MT3 ne nomme jamais la langue de départ : quand elle la nommait, jusqu'à 9 phrases sur 10 revenaient dans leur langue d'origine. `SpokenLanguage.all` donne les langues et le niveau par modèle : dix phrases par langue, traduites sur Mac avec les mêmes modèles 4 bits, notées de 0 à 2 par une IA et non par un locuteur. Une langue sous 40 n'est pas proposée (neuf langues retirées à Qwen, breton retiré aux deux). Le japonais montre toujours ses furigana, par `FuriganaTextView`.

**Qwen3-VL 4B est retiré** (17/12/2026) : plus aucun code ne le charge, `RetiredModelCleanup` efface son seul dossier au
lancement, après une éventuelle restauration ; ses conversations continuent avec Qwen3.5 sans être réécrites.

**NDLOCR-Lite v2** : fichiers `-v2` ; la version 1 déjà installée sert jusqu'à ce que la v2 soit entière.

### PaddleOCR-VL (PADDLE-APP-001)

`PaddleOCRVL.swift` et `PaddleImage.swift` lisent **une zone** d'image (texte, furigana en `<ruby>`, tableau) avec
PaddleOCR-VL 1.8 8 bits (1,1 Go). Seule la lecture à deux IA (ci-dessous) les appelle. `PaddleOCRVL.register()` ajoute le modèle aux
registres publics de mlx-swift-lm : aucun fork modifié, seuls les produits `MLX` et `MLXNN` sont déclarés en plus.

- **Image** : redimensionnement réécrit d'après Pillow 13, mêmes octets. L'ordre des deux passes compte. Ne pas le
  remplacer par Core Image sans refaire la comparaison.
- **Vue** : GELU approchée dans les couches, exacte dans le projecteur. **Texte** : positions à trois axes, décalage gardé
  dans `LMOutput.State` ; un cache déjà rempli est refusé.
- **Tables apprises décompressées en 32 bits** (`rows`) : le `dequantize` 16 bits de nos forks perd 1,2 % contre 0,09 % en
  Python. Les autres modèles (OvisOCR2, Qwen) passent encore par lui ; effet sur leurs textes non mesuré.
- **Comparaison à Python** (Mac, 12 zones) : mêmes pixels (à 0,00001 près), mêmes signes à chaque pas. En calcul 32 bits, écart
  observé de 0,0013 % au plus (limite du test : 0,01 %), premier signe et suite compris, y compris quand le remplissage
  coupe l'image. En 16 bits, l'app s'éloigne du calcul large autant que Python : 9,3 % pour les deux à la dernière couche de la
  vue, 2,0 % sur les scores. Couches comparées : 0, 13, 26 (vue), 0, 8, 17 (texte).
- **Refus avant toute copie** : image de plus de 32 millions de pixels, vide ou plus de 200 fois plus longue que large ;
  réglages autres que ceux de PaddleOCR-VL 1.8 ; consigne autre que les deux du modèle.
- **Mesures Mac** : 0,4 à 10 s par zone, pic GPU 2,2 Go au plus. **iPad : non mesuré.**
- **Fin de réponse** : Paddle écrit les kanji rares en octets (`<0xE6>`), et le décodeur de la bibliothèque jette ceux qui
  terminent le texte (« 19歳 » devenait « 19 »). Toujours passer par `DuoReader.wholeText`.

### Lecture à deux IA (LECTURE-DUO-001, en option, éteinte par défaut)

OvisOCR3 (8 bits, 1 Go) repère et lit les zones d'une page, puis PaddleOCR-VL relit celles qui le demandent. Le kit choisit
seul : page avec du texte vertical, toutes les zones ; sinon les tableaux et les zones où `RubyDetector` (géométrie de
l'image, sans IA) voit des furigana. Aucun autre moteur ne le guide.

- **Tableaux** : la grille de Paddle ne remplace celle d'OvisOCR3 que si aucune case ne manque (`losesCell`, strict exprès). Sur
  4 tableaux du manuel comparés au scan : 2 meilleurs ainsi, 1 équivalent, 1 un peu moins bon.
- **`DeepChain`** : par lots de 20 pages (5 pour la lecture automatique du livre, `DocumentScan`), OvisOCR3, libération, Paddle (chaque page est écrite dès qu'elle est complète), libération. Un seul gros modèle en mémoire.
  Une page en panne, ou dont OvisOCR3 n'a pas tout lu, n'arrête pas le livre ; une lecture incomplète ne remplace jamais une page déjà lue ; rien de partiel n'est écrit ; un arrêt n'est pas une panne.
- **Pages « refusées »** (27/12/2026) : OvisOCR3 lit sans hasard, donc la même image redonne la même réponse, ratée comprise. Deux
  parades : `soundEscapes` répare le « n » de retour à la ligne qu'il oublie devant une ligne en lettres latines (`\joou` : JSON
  invalide, page entière jetée) ; `structure(sides:)` relit à 1408 points une page coupée, en boucle, illisible ou à trous.
- **`DeepReading`** : règles de fusion sans IA. Une relecture coupée, en boucle ou trop différente ne remplace jamais le texte
  d'OvisOCR3 et compte un **doute**. Tableau : la grille de Paddle remplace l'autre, chaque case en désaccord est un doute.
- **`DuoReader`** : fichiers contrôlés avant chargement (un `tokenizer.json` abîmé arrêterait l'app), mémoire libre, limites de
  longueur, arrêt des boucles tous les 16 jetons.
- **Fichiers** : `Analysis/<id>/duo-<page>.md` (JSON) garde ce que les deux IA se transmettent : une reprise repart à la bonne
  IA, même pendant une relecture forcée. Il porte l'empreinte de la page finale de départ : si elle a changé, il est ignoré. La page finie est écrite comme lecteur `ovisocr2`, donc toute l'app s'en sert ; les corrections à la main restent devant.
- **Taille d'image** : mlx-swift-lm réduit par défaut toute image de plus de 1 280 jetons. Sans `processing.maxPixels`, une page
  perd un tiers de ses points : 19 fautes au lieu de 3 sur 20 pages. OvisOCR2 passe par le même plafond (non corrigé ici).
- **Diagnostic** : parcours `lecture_duo` (demandées, lues, doutes, erreurs) ; `lecture_duo_page`, `lecture_duo_reprise`.
- **Mesures Mac** (Metal 3.0, 20 pages du manuel) : 3 fautes sur 12 460 signes (OvisOCR2 sur le banc : 38), 18,5 s par page, pointe GPU 2,3 Go, mémoire GPU revenue à 0 après chaque IA. **iPad : non essayé.**
- **Pas encore là** : téléchargement des deux modèles dans les Réglages, affichage des furigana imprimés, repérage des textes
  oubliés par OvisOCR3.

## 4. Où l'IA sert dans l'app

- **Vérifier la double page** (`ReaderController.verifyShownPages`, `VerifySheet`) : OvisOCR2 → `OCRReferenceDiff`
  (alignement caractère par caractère) → propositions à accepter.
- **Analyser le document entier** (`DocumentAnalysisService`, `DocumentAnalysisSheet`) : OCR habituel → chaque
  lecteur sur **toutes** les pages (un modèle à la fois) → `DocumentAnalysis.vote` (≥ 2 lectures identiques =
  confirmée) → fiabilité, choix conseillés. Lectures brutes `Application Support/Analysis/<id>/<lecteur>-<page>.md`.
- **Mise en page IA** (`AILayoutView`) : Markdown d'OvisOCR2 → `AILayout.blocks` (blocs sûrs) → HTML du thème,
  figures découpées. **Traduction** : `Analysis/<id>/fr-<page>.md`.
- **Relecture OCR** : `OCRProofreader` (dictionnaire) puis GLM-OCR sur les lignes douteuses (`rereadDoubtful`).
- **Chat** (`QwenChat`, `QwenChatView`) : consigne générale et paramètres propres à chaque modèle (`AIChatSettings`,
  préférences `ai.chat.<modèle>`, écran « Consignes et paramètres du chat ») : température (automatique : 0 sur un livre,
  0,3 sinon), top-p, top-k, longueur (128 à 4 096 jetons), pénalité de répétition, réflexion de Qwen3.5. Valeurs bornées
  au décodage. Préréglages `AIChatPreset` ; tâches rapides dans le chat (résumer, formules, vocabulaire, traduction).
- **Chats généraux** (sans livre, fenêtre « Conversations » de l'accueil) : consigne `GeneralChatPrompt`, réglages à part
  (`ai.chat.general.<modèle>`), ni lexique ni extraits. À chaque question, la session est vidée (`QwenChat.reset`) puis
  reçoit les derniers échanges **affichés**, 14 000 caractères au plus, dans le contexte (`GeneralChatPrompt.context`) :
  l'historique gardé par `ChatSession` ne sert jamais. `QwenChat.swift` n'a pas changé (son contenu est tenu par
  `tests/test_diagnostic_e4_l11_wiring.py`).

## 4 bis. Voix de l'app : Supertonic 3 (ONNX, PLAN-VOIX-001 option B, 19/12/2026)

Voix optionnelle qui lit les réponses du chat : Supertonic 3 (Supertone, OpenRAIL-M), 4 réseaux ONNX + 10 styles de voix,
401 276 744 octets téléchargés depuis la révision Hugging Face épinglée `3cadd1ee` (SHA-256 vérifiés, `ModelSpec.supertonic`).
Moteur `ONNXOCRKit/SupertonicVoice` (repris de l'exemple Swift MIT de Supertone), CPU, 2 fils ; lecture phrase par phrase
par `App/Settings/SupertonicSpeaker` (deux morceaux au plus en file). **Mémoire** : ≈ 600 Mo sur Mac ; jamais en même temps
qu'un modèle MLX grâce à `OCRKit/HeavyModelGate` (la voix réserve avant de lire l'état MLX ; tout chargement MLX passe par
`whileLoadingModel`, qui arrête la voix et bloque toute nouvelle voix jusqu'à sa vraie fin). Le modèle du chat inactif est
donc libéré pendant la lecture, puis rechargé à la question suivante. Non mesuré sur l'iPad : pic mémoire et vitesse.

## 5. Tester sur le Mac (autorisé par l'utilisateur le 22/10)

Pour reproduire un test, garder les révisions de `Package.resolved`. Une mise à jour des forks est une
intervention distincte, justifiée et validée ; elle ne fait pas partie de cette commande de test.

Modèles et PDF d'essai **hors dépôt** (dossier temporaire de travail ; PDF d'essai de 24 p., gardé hors du
dépôt). Remplacer chaque valeur entre guillemets par un chemin réel :
```
cd Packages/GLMOCRKit && swift build --build-tests --disable-automatic-resolution
MLX_METAL_LANGUAGE_VERSION=30 KYOKASHO_MODELS="/chemin/vers/modeles" \
  KYOKASHO_SAMPLE_PDF="/chemin/vers/essai.pdf" KYOKASHO_SAMPLE_PAGES=1,2 \
  swift test --skip-build --filter testRealSample          # + KYOKASHO_DUMP="/chemin/sortie"
MLX_METAL_LANGUAGE_VERSION=30 KYOKASHO_MODELS="/chemin/vers/modeles" KYOKASHO_TRANSLATE="/chemin/vers/page.md" \
  swift test --skip-build --filter testTranslatesPage   # KYOKASHO_TRANSLATOR=hymt3|qwen35chat4b, KYOKASHO_DUMP="/chemin/sortie"
```
`KYOKASHO_MODELS` est le dossier qui contient `ovisocr2/`, `hymt3/` et `qwen35chat4b/`.
Téléchargement d'un modèle pour test : fichiers listés dans `ModelStore.swift` (URL figée sur une révision HF),
`curl -sSLo` dans `<dossier>/<id>/`, **tous** les fichiers du spec (sinon `isInstalled` = faux, ex. `LICENSE`).

PaddleOCR-VL contre ses témoins Python (hors dépôt : `temoins/` et, à côté, `temoins32/`) :
```
KYOKASHO_PADDLE="/chemin/PaddleOCR-VL-1.8-8bit" KYOKASHO_PADDLE_TEMOINS="/chemin/temoins" \
  MLX_METAL_LANGUAGE_VERSION=30 swift test --skip-build --filter Paddle
# Lecture à deux IA sur de vraies pages : variables décrites en tête de DuoReaderTests.swift
MLX_METAL_LANGUAGE_VERSION=30 swift test --skip-build --filter DuoReaderTests
```

## 6. Mettre MLX à jour plus tard
1. Dans le fork mlx-swift : `tools/update-mlx.sh` (régénère `mlx-generated`), puis `python3 tools/ipad-ios16-patch.py`,
   re-vérifier `Package.swift` (iOS 16, `ios16-overrides`, exclusion de `device.cpp`) et refaire le correctif
   `metal_device.cpp` à partir du nouveau `device.cpp` (branches Metal 3.0 + `reassociate`).
2. mlx-swift-lm : rebaser `ipad-ios16`, refaire les 3 changements ci-dessus.
3. Test Mac Metal 3.0 sur une vraie page, épingle, `.tipa`, essai iPad avec le journal de diagnostic.

## Fiches du dictionnaire dans le chat libre (01/01/2027)

Une question du chat libre qui nomme un mot ou une tournure part avec la fiche de l'app : au plus deux lectures courantes et le sens de chaque mot, ou la
fiche de grammaire (`App/Settings/ChatCards.swift`). Essai sur Mac avec Qwen3.5-4B 4 bits, température 0, une réponse par question : sur sept lectures
demandées, une juste sans fiches, six avec ; 一日 donne いちにち et ついたち au lieu de la première seule. Les mots d'une phrase entière n'ont pas de
fiche : la réponse à « trouve la faute » y devenait fausse. Le chat d'un livre n'en reçoit pas non plus : au jugement à l'aveugle, il n'y gagnait rien.
