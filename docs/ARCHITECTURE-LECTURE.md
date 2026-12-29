<!-- SPDX-License-Identifier: MIT -->
<!-- Copyright (c) 2026 NOxygen59 -->

# Lecture d'un document : qui produit quoi ?

Le PDF importé reste la source visuelle. Les textes calculés et les corrections sont des données dérivées ; aucune lecture IA ne remplace les pixels de la page.

| Donnée | Responsable | Stockage | Consommateurs |
|---|---|---|---|
| Pages du PDF | `DocumentImporter`, `DocumentStorage` | PDF de la bibliothèque | lecteur, moteurs OCR, OvisOCR2 |
| OCR avec positions | `OCRService` | SQLite `ocrResult`, par document/page/moteur | sélection sur la page, texte brut, recherche, vote, furigana |
| Lecture IA d'une page | `DocumentScan`, mise en page ou analyse, via `DocumentAITextStore` | `Analysis/<id>/<lecteur>-<page>.md` | mise en page, vérification, furigana, chat, vote |
| Rapport de comparaison | `DocumentAnalysisService` | `Analysis/<id>.json` | propositions de correction et fiabilité |
| Corrections acceptées | `OCRService.store` | SQLite `ocrResult` | mêmes vues que l'OCR ; les lignes retouchées à la main sont marquées `edited` |

## Règles de circulation

1. `OCRTargetLanguage` garde le choix par document. Japonais est le défaut ; Automatique laisse les écritures reconnues telles quelles. Le choix est fait avant l'import depuis Fichiers et reste accessible avant l'analyse complète.
2. OvisOCR2 reçoit une consigne adaptée à cette langue. Même en japonais, il doit conserver chiffres, lettres latines, unités et formules. Cette consigne améliore la lecture, sans la garantir.
3. `JapaneseOCRText` corrige la confusion constatée `图` → `図` lorsque le document est réglé sur Japonais. `OCRService` l'applique aux résultats nouveaux et aux caches existants à la lecture. Les lignes `edited` restent intactes.
4. `DocumentAITextStore.read` donne la même forme corrigée aux consommateurs des lectures IA. Le Markdown brut reste enregistré sans modification, pour permettre de comparer la sortie du modèle à la page.
5. Relire une page peut changer ses textes dérivés : le rapport de comparaison de cette page doit alors être invalidé, puis refait avant de servir de preuve de fiabilité.
   `DocumentAITextStore.write` retire aussi l'ancienne traduction française de cette page quand OvisOCR2 la relit.
6. **OCR retenu d'une page** (décisions D1, D2 et D7 de NOxygen59, 07/11/2026 ; `PLAN-KITS-OCR-001`, 23/12/2026). L'utilisateur ne choisit plus de moteur. Une seule règle, `OCRSelectionPolicy` : la page que « Relire avec le kit » vient de lire, sinon une lecture **déjà faite** avant une nouvelle, dans l'ordre texte PDF, NDLOCR, PP-OCRv5, GLM-OCR, Apple Vision. Une version corrigée à la main passe **toujours** d'abord, texte du PDF corrigé compris (décision F4) ; plusieurs corrigées : la page relue d'abord, puis l'ordre ci-dessus. Une nouvelle lecture prend le kit de base (`ModelSpec.baseKit` : NDLOCR et PP-OCRv5 ensemble), celui des deux qui est là s'il est incomplet, sinon Apple Vision, et l'app propose alors d'installer le kit. GLM-OCR n'est plus pris pour une nouvelle lecture ; installé, il relit encore les lignes douteuses.
   « Relire et effacer mes corrections » (page corrigée, confirmée) : après une lecture réussie seulement, `OCRService.releaseCorrections` retire la marque de correction des autres lectures de la page ; leur texte reste. Un livre peut refuser le texte du PDF (`ReaderSettingsOverride.usesPDFText`, écrit dans l'ancien champ `ocrEngine`) ; un ancien moteur de scan choisi pour un livre garde ce refus, l'ancien moteur général est ignoré.
7. **Adoption unique** (revue Codex de `d87e048`). `OCRPageSelection` date chaque intention par page (« Relire avec le kit », rotation, nouveau réglage). Lire le cache ne change rien ; `adoptOCR` change ensemble moteur retenu, zones, furigana, panneau et pastille, et refuse une lecture demandée avant une intention plus récente. `showOCR` ne rafraîchit que le moteur déjà retenu ; un appelant refusé ne touche pas au panneau. Un résultat refusé reste en cache. Le moteur **dessiné** est suivi à part du moteur demandé : passer d'un moteur à un autre (texte du PDF compris) retire les furigana de l'ancien. Si le moteur demandé échoue, la lecture **affichée** redevient explicitement l'OCR retenu (jamais une intention annulée ni non dessinée). Corriger ou annuler n'est possible que sur l'OCR retenu, pour que panneau et zones changent ensemble. Les corrections restent attachées à leur moteur ; une correction acceptée sur un autre moteur devient l'OCR retenu tout de suite. Sur une page corrigée, relire sans confirmation ne remplace pas la version corrigée.
   Si le moteur demandé échoue, le choix du panneau rétabli est le dernier qui a été affiché pour la page, même après une rotation ; une intention restée sans affichage n'est jamais rétablie.
8. **Tâches en fond** (étape 2). Une lecture prise dans le cache est refusée si une lecture a été dessinée pour la page depuis sa demande : elle pourrait être plus ancienne que l'affichage, même pour le même moteur ; une lecture calculée à l'instant (« Relire avec le kit ») ne l'est pas. Les relectures (dictionnaire, GLM-OCR) et les suggestions acceptées capturent la génération des pages au début de leur travail : si des pages sont ajoutées ou retirées entre-temps, `OCRService.store` refuse l'écriture au lieu de la poser sur une autre page. La génération change au début **et** à la fin de chaque changement, y compris une rotation de page ou un changement de pages abandonné : une relecture en cours est alors jetée même si les index n'ont pas bougé (voulu pour la rotation, dont l'ancienne orientation ne vaut plus ; sans gravité sinon, la page sera relue). Une seule file `ensureOCR` et une seule tâche de page posée à la fois. En double page, un cache écrit pour l'autre page affichée la rafraîchit.
   Limites connues : deux lectures neuves du même moteur ne sont pas ordonnées entre elles ; les écritures de l'analyse du document entier (`DocumentAnalysisService`) ne portent pas encore la génération (étape 4). Les furigana du texte du PDF sont calculés sur la couche texte du fichier, pas sur sa version corrigée. Un texte PDF corrigé sur un scan (couche OCR invisible ajoutée par le scanner) est retenu, mais sa page n'a pas de furigana.
   Pas encore couvert : cartes, recherche dans le document, OCR du document entier, analyse et export gardent leur propre ordre (étapes 3 à 5) ; les versions de contenu d'un même moteur et l'écriture après PageShift relèvent de l'étape 2.

## Limites connues

- Une langue ciblée ne peut pas garantir une transcription exacte. Les formules et les numéros de figures demandent encore une vérification visuelle ; aucune correction automatique de chiffres n'est appliquée.
- La lecture déjà enregistrée n'est pas relancée quand la langue change. « Relire cette page » dans le lecteur permet une nouvelle lecture avec le réglage courant.
- La correction `图` → `図` est volontairement limitée à la confusion confirmée par la page fournie ; les autres caractères suspects ne sont pas remplacés par conjecture.

## Corrections et lecteur déjà ouvert (QA02)

Après un `OCRService.store` réussi, `cacheUpdated` annonce document, page source et moteur,
sans texte. Le lecteur ne recharge que son document, sa page de travail et son moteur ; il vérifie
à nouveau page et état après l'attente. Une écriture échouée ne déclenche pas de faux succès.
Cela inclut les corrections depuis l'analyse, qui ne passent pas par `AITaskCenter.finished`.
Le cache des débuts de mots est invalidé quand le résultat affiché change. Le stockage et le
marquage `edited` restent inchangés. [Preuves et limites](QA02-CORRECTIONS-OCR-DICTIONNAIRE.md).

« Garder tel quel » dans l'analyse accepte désormais explicitement le texte de base dans le cache OCR
avant de clôturer le désaccord, selon les mêmes contrôles que choisir une autre variante.

## Fiches reliées du dictionnaire

Fenêtre d'un mot ou d'un kanji (`LookupPopup`), depuis le lecteur, le Dictionnaire (`LexiconView`), Mes mots (`DictionarySearchView`), le Traducteur et Étudier.

- **Contenu.** `CardLinks` (DictionaryKit) lit la base : kanjis du mot et leur lecture (`KanjiReadings`, rien si le partage n'est pas unique), mots proches de
  Jitendex, mots d'un kanji. `KanjiDrawings` lit `kanjivg.tsv`, produit par `tools/build_kanji_strokes.py` et exigé par
  `tools/check_ipad_package.py`. `GlossaryRendererLinks` en fait du HTML, sans jamais de `<button>` : `FrenchRow.script` le prendrait pour une traduction.
- **Intonation.** `PitchAccents` (DictionaryKit) cherche par moitiés dans `accents.tsv`, projeté en mémoire : 283 794 mots d'UniDic et de Kanjium,
  réunis par `tools/build_pitch_accents.py`, hors du dépôt, d'empreinte versionnée (`packaging/accents-attendus.txt`), rangés par `build_ipa.sh` et
  exigés par `tools/check_ipad_package.py`. `PitchLine` donne un seul trait, posé sur les furigana, à l'app (`FuriganaWord`), à la fiche et au dos
  des cartes (SVG, à l'affichage : la carte enregistrée ne change pas). Le trait est effacé exprès : il ne doit pas distraire. Un accent inconnu, qui dépend de l'emploi (多分) ou d'un mot dit en deux groupes (内閣総理大臣) ne montre rien ; un dictionnaire d'accents installé garde la main dans la fiche. Une
  compilation de Xcode n'a pas le fichier : au simulateur, le copier dans le `.app` avant de l'installer.
- **Affichage.** `LookupSession.loadLinks` s'exécute par page (`linksKey`) et s'arrête avec elle. Le résultat est posé dans la page (`kyoFR`) sans la
  recharger : d'abord la base, puis les livres, une fois la page regardée un instant.
- **Livres.** `BookTexts` garde deux minutes les textes lus par l'IA ou corrigés, hors corbeille et hors mangas, le livre ouvert d'abord. Un livre n'est gardé que lu en
  entier, tant que la date de son dossier ne change pas et dans la limite de 24 Mo ; tout est rendu si la mémoire manque. `WordExamples.place`
  reconnaît un mot conjugué et refuse un mot très court pris dans un plus long.
- **Aller à la page.** `BookShelf.open` passe par `CardTrip`, comme une carte ; origine `.home` depuis l'accueil.
- **Erreurs.** `fiche_liens_lecture`, `kanji_traces_lecture` et `lectures_ia_liste`, sans titre, mot ni chemin.
