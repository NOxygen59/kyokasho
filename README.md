> [!WARNING]
> **Projet personnel « vibecodé ».** Le code a été écrit par des IA, à la demande de [@NOxygen59](https://github.com/NOxygen59), qui ne code pas : décide, teste sur son iPad et valide chaque version. **Claude** (Anthropic, via Claude Code) a écrit le code initial et reste l'auteur principal ; **ChatGPT Codex** relit les étapes sensibles et a codé des parties de l'app ; **DeepSeek** et **GLM** ont analysé et relu. Le tout pour **un appareil précis** :
>
> **iPad Pro 12,9" 5ᵉ génération (puce M1) — 512 Go de stockage, 8 Go de RAM — iOS 16.6.1, jailbreak Dopamine (rootless) + TrollStore.**
>
> Rien n'est testé ni prévu pour un autre appareil. Dépôt de travail personnel : pas de distribution, pas de support pour d'autres appareils.

# Kyōkasho

Lecteur **personnel** de manuels japonais scannés, pour un francophone : lire, comprendre chaque mot, étudier et réviser,
le plus possible hors ligne, sur l'iPad.
Parcours du développement : [histoire du projet et sources](docs/HISTOIRE-DU-DEVELOPPEMENT.md).

**Pilotage et état réel :** [plan directeur](docs/PLAN-DIRECTEUR.md) (chantiers, preuves, point de reprise) ·
[index des guides](docs/INDEX.md) · [guide utilisateur](docs/GUIDE-UTILISATEUR.md) ·
[architecture](docs/GUIDE-DEVELOPPEUR.md) · [tests et recette iPad](docs/TESTS.md) · [contribution](CONTRIBUTING.md) ·
[règles des agents](AGENTS.md).

**Usage strictement personnel, jamais distribué.** Aucun PDF, dictionnaire, modèle d'IA ni donnée tierce dans
ce dépôt (`*.pdf` est ignoré par Git) : dictionnaires et modèles sont téléchargés à la demande, sur l'iPad.

**Licence :** code original sous **MIT** ([LICENSE](LICENSE), en-tête `SPDX-License-Identifier: MIT` dans chaque
fichier). Exceptions, chacune avec sa licence d'origine et son en-tête SPDX :
- **GPL-3.0-or-later** : le module `Packages/KyokashoKit/Sources/YomitanKit` (portage de Yomitan) ; l'app compilée
  qui l'inclut est donc soumise à la GPL-3.0 ([LICENSES/GPL-3.0-only.txt](LICENSES/GPL-3.0-only.txt)) ;
- **BSD** : MeCab, copié sans changement dans `Packages/KyokashoKit/Sources/MeCabC` ;
- **MIT** de tiers : code adapté de mlx-swift-lm (ml-explore) et de DuoBar (Mike Li).

Textes des licences : [LICENSES/](LICENSES/) ; attributions complètes : [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Versions

Dernière version essayée sur l'iPad : **[1.8.6](https://github.com/NOxygen59/kyokasho/releases/tag/v1.8.6)**. En essai : 1.9.2.
Toutes les versions : [docs/releases](docs/releases/README.md).

## Fonctions

- **Lire** : PDF et CBZ, page simple ou double, sens japonais, page qui se tourne comme du papier, marges rognées, teintes
  de papier, espace Manga.
- **Annoter** : surlignages, dessin à l'Apple Pencil, notes avec étiquettes et rappels, signets, export en PDF ou en images. Le PDF
  d'origine n'est jamais annoté directement.
- **Rendre un scan lisible** : un kit de base lit le japonais et rend chaque mot touchable ; un kit IA au choix, Rapide ou
  Complet, relit les pages. Les corrections faites à la main passent toujours devant.
- **Comprendre** : furigana, dictionnaires Yomitan au toucher ou au survol, fiche à onglets avec kanji, tracés, exemples et
  phrases de ses propres livres, grammaire de N5 à N1, traducteur.
- **Étudier** : les manuels de l'utilisateur deviennent des leçons, des listes de mots et des examens blancs ; cartes de
  révision FSRS et export Anki. Les phrases japonaises des examens viennent de ses livres ou des fiches de grammaire
  du NINJAL, jamais d'une IA.
- **Discuter** : IA locale, hors ligne, sur la page, le livre entier ou sans livre ; voix hors ligne.
- **Garder** : sauvegarde complète et restauration, Google Drive en lecture seule, corbeille.
- **Suivre** : temps de lecture, moniteur de performances, journal de diagnostic sans aucun contenu personnel.

Les textes tirés des manuels et les images de certains thèmes ne sont pas dans ce dépôt : ils restent chez l'utilisateur.

## Compiler et installer sur l'iPad

Prérequis sur le Mac : Xcode (testé avec Xcode 27.3), [XcodeGen](https://github.com/yonaskolb/XcodeGen)
et [ldid](https://github.com/ProcursusTeam/ldid) : `brew install xcodegen ldid`.

```bash
./build_ipa.sh
```

Le script :
1. génère le projet Xcode depuis `project.yml` (XcodeGen) ;
2. compile une archive **Release** pour iOS, **sans signature** ;
3. copie `Kyokasho.app` dans un dossier `Payload/` ;
4. pseudo-signe l'app avec `ldid` et les entitlements de `packaging/entitlements-trollstore.plist` ;
5. zippe le tout en `dist/Kyokasho-<version>-privee.tipa`, avec la base d'étude de l'utilisateur ; `KYOKASHO_PUBLIC=1` la laisse
   de côté et donne `dist/Kyokasho-<version>.tipa`.

Sur l'iPad : ouvrir le `.tipa` avec **TrollStore** → Installer.

### Développement

```bash
xcodegen generate                       # crée Kyokasho.xcodeproj
open Kyokasho.xcodeproj                 # puis lancer sur un simulateur iPad
cd Packages/KyokashoKit && swift test   # tests unitaires du cœur (sur le Mac)
./scripts/verifier_tout.sh              # tout d'un coup : Xcode, Swift, Python, compilation iOS, docs
./scripts/essai_ios16.sh                # rejoue le cœur comme sous iOS 16, avant chaque candidate
swift scripts/make_sample_pdf.swift build/samples/test.pdf   # PDF de test (texte original)
```

## Google Drive : configuration (une seule fois)

L'import via l'app **Fichiers** marche sans rien configurer (si l'app Google Drive est installée).
**En cours de remplacement** (plan PLAN-DRIVE-002, approuvé le 11/11/2026) : un explorateur propre à Kyōkasho lira le
Drive de l'app Fichiers, plusieurs comptes compris, sans projet Google Cloud ; l'accès direct ci-dessous sera retiré
après la transition. Pour l'accès **direct** actuel, il faut un identifiant client OAuth (gratuit) :

1. Ouvrir <https://console.cloud.google.com/> avec ton compte Google → **Nouveau projet**
   (ex. « Kyokasho »).
2. **API et services → Bibliothèque** → chercher **Google Drive API** → **Activer**.
3. **Écran de consentement OAuth** : type **Externe**, nom « Kyokasho », ton e-mail. Champs
   d'application : ajouter `.../auth/drive.readonly`. Utilisateurs test : ton adresse.
   Puis **Publier l'application** (état « En production ») : sinon Google déconnecte l'app tous
   les 7 jours. L'app n'étant pas vérifiée, Google affichera un avertissement à la connexion :
   « Paramètres avancés → Accéder à Kyokasho ».
4. **Identifiants → Créer des identifiants → ID client OAuth** → type **iOS**, ID de bundle
   `fr.noxygen59.kyokasho` → **Créer**. Copier l'**ID client** (`xxxx.apps.googleusercontent.com`).
5. Dans l'app : *Google Drive* → assistant → coller l'identifiant. Pas besoin de recompiler.
   (Option développeur : `App/Config/Local.xcconfig` avec `GOOGLE_CLIENT_ID = …`.)

Accès en **lecture seule** ; le jeton est stocké dans le Trousseau de l'iPad ; seules les requêtes
que tu déclenches partent vers Google.

## Organisation du code

```
App/                       écrans SwiftUI, lecteur PDFKit, dessin PencilKit, Google Drive, notes, révisions (MIT)
Packages/KyokashoKit/      cœur testable sur Mac :
  Sources/ReaderCore       modèles, base GRDB et migrations, import, sauvegarde, logique pure (MIT)
  Sources/DictionaryKit    dictionnaires, Lexique, fiches (MIT)
  Sources/ReviewKit        cartes FSRS, export Anki (MIT)
  Sources/GrammarKit       points de grammaire (MIT)
  Sources/StudyKit         leçons, mots, questions et examens tirés des manuels (MIT)
  Sources/DiagnosticKit    journal de diagnostic (MIT)
  Sources/OCRKit, ONNXOCRKit, MorphologyKit   OCR et analyse japonaise (MIT)
  Sources/YomitanKit       portage de Yomitan (GPL-3.0-or-later)
  Sources/MeCabC           MeCab, sans changement (BSD)
Packages/GLMOCRKit/        IA locale MLX : lecture, traduction et chat (MIT, code adapté de ml-explore)
tests/                     contrôles Python (sources, scripts, catalogue de traductions)
tools/, scripts/           paquet .tipa, lexique, icônes, vérification complète
packaging/                 entitlements TrollStore
```

## État réel (honnête)

Trois preuves, jamais confondues : tests sur le Mac, compilation iOS générique, et **recette sur l'iPad** par
NOxygen59 — seule cette dernière vaut pour les gestes, PDFKit, la mémoire, MLX et TrollStore. Chaque chantier, ses
preuves et ce qui n'est pas vérifié sont tenus à jour dans le [plan directeur](docs/PLAN-DIRECTEUR.md).
Ce qui fut écrit pour la V1 reste dans les notes de la release v0.1.0.
