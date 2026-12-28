# Grammaire (27/12/2026)

Section « Grammaire » de l'accueil et « Grammaire de la page » dans le menu du lecteur. Tout est hors ligne. Cette page
remplace la proposition du 22/10/2026, qui n'avait jamais été codée.

## Le recueil (`GrammarKit`)

`Resources/points.json` : 327 fiches, de N5 à N1 (39, 72, 89, 78 et 49). **Un point = un sens** : 〜から (cause) et 〜てから sont deux fiches.

- **Origine.** Fiches et exemples écrits pour l'app par une IA, relus par une autre IA, jamais par un professeur ni par un
  locuteur. Rien n'est copié d'un livre, d'un site ou d'un dictionnaire. L'app le compense par « Signaler une erreur ».
- **Contrôle du 26/12/2026.** 261 fiches comparées par une IA à la base officielle 日本語文型データベース (Pardeshi et Sunakawa, NINJAL,
  version 2026.01, [DOI 10.15084/0002000610](https://doi.org/10.15084/0002000610), CC BY 4.0) : 185 champs corrigés ou précisés. Les
  liens entre fiche et entrée officielle sont en partie approximatifs ; 66 fiches n'ont pas d'équivalent. La base n'est pas dans le dépôt.
- **Niveau.** Indicatif : il n'existe plus de liste officielle par niveau depuis 2010.
- **Identifiant.** Il sert de clé aux cartes (`grammar:<point>:sens`) : ne jamais le changer ni le réutiliser. Un test les fige.
- **Motifs.** `GrammarPattern` décrit des mots de MeCab, pas des lettres. **Un cas douteux n'est pas montré** : les phrases du
  champ `avoided` sont celles qui ressemblent au point sans en être, et un test vérifie qu'elles restent ignorées. Une fiche sans motif
  (les deux 〜ている, le passif et « pouvoir », 〜ことはない…) se lit, mais n'est pas cherchée dans les livres.

## Les fiches traduites du NINJAL

913 fiches en tout : les 327 ci-dessus et **586 fiches traduites** de la même base officielle (demande de NOxygen59 du 27/12/2026 : « autant de
fiches que bunpro », depuis une source fiable). Bunpro est protégé et はごろも refuse la redistribution : rien n'en vient.

- **Contenu.** Sens, constructions, remarques et exemples japonais du NINJAL ; le français est traduit par une IA et comparé fiche par fiche au
  japonais par une autre (138 corrections). Pas de relecture par un professeur. Les 54 autres sens de la base disaient déjà la même chose qu'une de nos
  fiches : ils s'ajoutent à son explication officielle.
- **Où.** `fiches-ninjal.json`, au format de `points.json`, reste hors du dépôt, dans `dictionnaires-construits/grammaire-ninjal`, avec les scripts
  qui le fabriquent (`fusion.py`, puis `assembler.py <copie de l'app>`). `build_ipa.sh` n'accepte que l'empreinte notée dans
  `packaging/grammaire-fiches-attendues.txt`. Sans ce fichier, l'app garde ses 327 fiches ; illisible, elle signale `grammaire_fiches_lecture`.
- **Identifiants.** `nj-` et la lecture, numérotée si besoin ; liés à leur sens officiel dans `packaging/grammaire-officielle-liens.json`. Même règle que
  les autres : jamais changés, un test les fige.
- **Repérage.** 231 fiches ont un motif, tiré des phrases où le NINJAL marque la tournure, refusé s'il touche la tournure d'un autre sens parmi 9 537
  phrases, puis jugé par une IA sur ces phrases et sur un manuel de 285 pages. Les 355 autres se lisent sans être cherchées. Une première mesure sur ce
  manuel donnait 113 phrases trouvées, dont une fausse à la relecture (motif corrigé depuis).
- **Licence.** CC BY 4.0 : chaque fiche nomme ses auteurs, dit qu'elle est traduite et adaptée, et mène à la source et à la licence.

Pour ajouter une fiche écrite pour l'app : l'écrire dans `points.json` avec deux exemples trouvés par ses motifs et au moins une phrase à ignorer
s'il existe une tournure voisine, puis lancer `GrammarBookTests` avec `KYOKASHO_UNIDIC` (voir [TESTS.md](TESTS.md)).

## L'explication officielle

Ligne repliable en bas de 826 fiches (maquette acceptée le 26/12/2026) : sens, remarques, constructions et exemples de la base du
NINJAL, en japonais. `packaging/grammaire-officielle-liens.json` dit quel sens de quel fichier va avec quelle fiche (association faite
par une IA parmi des candidats, un à cinq sens ; 87 fiches n'en ont pas et ne montrent rien). `build_ipa.sh` appelle
`tools/build_official_grammar.py`, qui range `grammaire-ninjal.json` dans l'app ; l'archive, au contenu vérifié par son empreinte, reste dans
`dictionnaires-construits/grammaire-ninjal`. Une compilation sans ce fichier marche : la ligne n'apparaît pas. Dans les constructions, `~~ます~~` note la partie qui tombe, barrée à l'écran. Les furigana sont ceux de
l'app ; la traduction passe par l'IA de l'iPad.

## Dans l'app (`App/Grammar`)

- `GrammarModel.readBooks` cherche les points dans le texte **déjà lu** des livres : lecture IA d'abord, sinon OCR préféré. Il ne
  lance jamais de lecture, travaille hors du fil principal et garde en mémoire les pages dont le texte n'a pas changé. L'écran dit
  combien de pages ont été lues, car « pas trouvé » ne veut pas dire « absent du livre ».
- Depuis la 1.9, les fiches se lisent dans « Étudier » (`App/Study/StudyView.swift`), mêlées aux leçons des manuels. `StudyFilter` (dans
  `StudyKit`, testé) choisit ce que la liste montre : un niveau, un état (tout, à apprendre, en révision, je connais), un ordre (manuel,
  fréquence, あいうえお) et, si on veut, seulement ce qui est dans les livres. La recherche regarde tous les niveaux.
- Avant de lire une phrase mot à mot, `GrammarPattern.canMatch` écarte les motifs dont un mot obligatoire manque.
- « Je connais déjà » et « Signaler une erreur » sont dans UserDefaults (`grammar.known`, `grammar.flagged`), pris par la
  sauvegarde complète. Une fiche signalée n'est plus cherchée ni proposée en carte.

## Les cartes (`ReviewKit/GrammarCard.swift`)

- Une carte par point, dans le paquet habituel, avec son propre modèle « Japonais — grammaire ». Elle contient tout : elle reste
  lisible sans livre ni recueil. Sa phrase change à chaque passage (trois au plus).
- Une phrase de livre n'entre dans une carte qu'après un coup d'œil à la page, car l'OCR peut se tromper.
  `ReviewStore.putBookSentence` ne change que les phrases et la source, **jamais** la planification.
- Limite à part : 3 nouveaux points par jour, réglable. Dans une séance complète, un nouveau point de grammaire est suivi de quatre mots.
- La séance ouverte depuis la grammaire ne montre que ses cartes et y revient. `ReviewSession.grammarOnly` empêche de
  reprendre une séance d'un autre choix de cartes.

## Non mesuré

Le repérage a été lu à la main sur des échantillons d'un seul manuel d'aménagement intérieur (285 pages). Les tournures rares y sont trop
peu présentes pour juger leurs motifs, et la grammaire parlée n'y figure pas.
