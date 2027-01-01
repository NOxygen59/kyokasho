<!-- SPDX-License-Identifier: MIT -->
<!-- Copyright (c) 2026 NOxygen59 -->

# Guide utilisateur — Kyōkasho

Kyōkasho sert à lire des manuels PDF japonais, les annoter, les comprendre et réviser. L'app est faite pour l'iPad Pro 12,9 pouces M1, iOS 16.6.1, installée avec TrollStore.

## 1. Installer et commencer

1. Ouvrir le fichier `.tipa` d'une [release](https://github.com/NOxygen59/kyokasho/releases) choisie par NOxygen59 avec TrollStore, puis installer.
2. Avant une grosse mise à jour, faire une sauvegarde (section 10). Voir aussi [sauvegardes](DONNEES-ET-SAUVEGARDES.md).
3. Importer un petit PDF d'essai. Choisir la langue : Japonais pour un manuel japonais, Automatique pour un document mélangé.
4. Installer les kits dans Réglages → IA et texte des pages. Le **kit de base** lit le japonais et rend chaque mot touchable. Un **kit IA** relit les pages et propose des corrections : **Rapide** (texte, tableaux, images) ou **Complet** (en plus : tableaux, furigana et texte vertical relus). Complet contient Rapide. Aucun kit IA n'est obligatoire.

Le téléchargement demande Internet et de la place. Ensuite, les kits lisent sans Internet.

La visite guidée se revoit dans Réglages → Général → Visite guidée et nouveautés → Revoir la visite guidée.

## 2. Bibliothèque et import

La barre en haut de l'accueil ouvre : **Révisions**, **Dictionnaire**, **Mes mots**, **Traducteur**, **Étudier**, **Notes**, le tableau de bord (icône graphique), la corbeille et les Réglages. On y passe aussi de « Livres & Manuels » à « Manga » (où seules les Notes restent). Le tableau de bord a trois onglets : Lecture, Révision, Bibliothèque. « Reprendre » rouvre un livre commencé.

« Importer » ajoute des PDF depuis Fichiers ou Google Drive. L'app copie le PDF ; garder quand même l'original dans Fichiers. Google Drive ne sauvegarde pas tes notes ni tes cartes.

Le menu du livre (appui long) regroupe « Organiser » (renommer, déplacer, catégorie), « Pages » (page 1, ajouter, supprimer) et « Exporter ». Exporter → « Exporter… » → « Paquet Kyōkasho (tout le document) » crée un fichier `.kyokasho` à ouvrir dans Kyōkasho sur un autre appareil (Importer → Fichiers → « Importer un paquet Kyōkasho (.kyokasho) », ou toucher le fichier dans Fichiers : il porte l'icône de Kyōkasho et s'ouvre dans l'app) : le document revient avec ses notes, surlignages, dessins, OCR corrigé, lectures IA, traductions, analyse et brouillons, sans rien relancer. Les cartes et les réglages de l'app ne sont pas inclus ; les dictionnaires manquants sont signalés. Si le document existe déjà, Kyōkasho demande avant de le remplacer et garde l'ancienne version dans Fichiers → Kyōkasho → Paquets de sécurité. « Supprimer des pages… » (aussi : corbeille au-dessus de la bande des pages du lecteur, qui ferme le livre) : choisir des pages une à une ou « de … à … », puis confirmer. Les pages supprimées restent restaurables 30 jours depuis la même fenêtre, avec leurs notes, dessins, OCR, analyses et brouillons ; ce qui a été fait entre-temps est gardé. « Effacer » (sur une suppression) ou « Effacer toutes les copies » libère la place tout de suite ; ces pages ne sont alors plus restaurables. Une restauration efface d'elle-même les copies devenues inutiles. Les cartes de révision liées restent, sans page, et retrouvent leur page à la restauration. Les numéros imprimés des autres pages ne bougent pas. Après un remplacement du PDF depuis Drive, les anciennes suppressions ne sont plus restaurables. Essayer d'abord sur un document de test. Pour réunir plusieurs PDF, utiliser l'outil de fusion et vérifier l'ordre avant l'enregistrement. L'ajout à un livre existant déplace aussi des données liées aux pages : commencer sur une copie de travail et contrôler le nombre de pages, les repères, notes et cartes après l'opération. Vérifier le résultat avant de recommencer un ajout.

## 3. Lire et annoter

Dans le lecteur, « … » → « Ce livre » → « Pagination et réglages de ce document » (directement dans « … » pour un CBZ) règle ce livre : page simple, double page ou automatique, sens de lecture, transition. La transition « Papier » plie la page sous ton doigt, page par page. Les réglages pour tous les livres sont dans Réglages → Lecture → Pages et gestes.

Le bouton « Aa » change le fond de page, la couleur des furigana et le nettoyage des scans. Le style de l'app se choisit dans Réglages → Général → Thèmes et couleurs. « … » → « Aide : gestes de lecture » rappelle les gestes.

« Annoter » permet de dessiner au Pencil ou de surligner le texte. « … » → « Nouvelle note flottante » ajoute une note. Pour renommer ou supprimer un classeur ou une étiquette : accueil → Notes → bouton de filtre → « Modifier les classeurs et étiquettes… » ; les notes restent.

## 4. Le panneau « Étudier » (fenêtre texte OCR)

Onglets : **Texte**, **Dico**, **Notes**, **Repères** (signets et recherche). Il peut être fixe sur le côté, déplaçable ou en plein écran : Réglages → Lecture → Fenêtre texte OCR.

En double page, vérifier quelle page est choisie dans le panneau avant de lire, corriger ou créer des cartes.

## 5. Lire le texte et afficher les furigana

Deux lectures se complètent :

- le kit de base (ou le texte déjà présent dans le PDF) place les mots sur la page : toucher un mot, sélectionner, furigana ;
- le kit IA (Rapide ou Complet) lit la page entière avec sa mise en forme : texte, tableaux, propositions de correction.

Les furigana s'activent avec « ふりがな » en bas du lecteur. MeCab les rend plus justes : Réglages → IA et texte des pages → Comprendre le japonais. Une lecture peut quand même être fausse.

La lecture automatique à l'import se règle avec « Lire tout le livre dès l'import », dans Réglages → IA et texte des pages (visible quand un kit IA est installé). Changer la langue du livre ne relit pas les anciennes pages.

## 6. Corriger et vérifier

Dans « Étudier » → « Texte », le menu de lecture propose « Relire avec le kit » et « Vérifier la page avec l'IA » ; « Corriger le texte » est dans les outils du texte. Toujours comparer avec la page avant d'accepter. Effacer les résultats OCR peut effacer tes retouches.

« Texte du livre » (appui long sur le livre, ou « … » → « Ce livre ») lit tout le document et donne une note de fiabilité. Ce n'est pas une garantie : vérifier les chiffres, les kanji, les tableaux et le texte vertical.

## 7. Dictionnaire, Mes mots, grammaire et cartes

**Dictionnaires** : les ajouter dans Réglages → Japonais et révision → Dictionnaires. Toucher « 辞 » puis un mot ouvre sa fenêtre, à onglets : « Mot », un par kanji, « Formes » et « Exemples ». « Traduire », replié au départ, propose une version française des sens anglais.

L'onglet « Mot » montre aussi les kanjis du mot (toucher pour ouvrir leur onglet), les mots proches et « Dans tes livres » : une phrase où le mot apparaît, « Suivante » pour une autre, « Ouvrir la p. X » pour y aller, puis un bouton pour revenir. Seules les pages lues par l'IA sont cherchées. L'onglet d'un kanji montre l'ordre des traits, les parties du kanji, un mot pour chaque lecture et d'autres mots, ceux de tes livres d'abord.

**Dictionnaire** (accueil, « Lexique » avant la 1.9) : tous les mots, présentés comme un cahier. Filtres « Tous », « Courants », « Mes livres » (les mots de tes livres et ceux que tu gardes) ; flèches pour tourner les pages ; recherche en kana ou en kanji.

**Mes mots** (accueil, « Dictionnaire » avant la 1.9) : les mots et les kanji gardés avec l'étoile, et les dernières recherches. À ne pas confondre avec Réglages → Japonais et révision → Lexique personnel, pour les termes de métier.

**Étudier** (accueil) : en haut, la leçon en cours et les cartes à revoir. Dessous, trois portes : « Mots », « Kanji » et « Grammaire ». « Changer de liste » choisit ce que tu apprends : un niveau du JLPT, tes manuels, un thème… Dans la version publique, qui n'a pas les listes toutes faites, les mots et les kanji viennent de tes manuels et la grammaire reste dans « Toutes les leçons ». Le JLPT ne publie pas de liste officielle : celles-ci sont des repères. « Apprendre 5 mots » lance une séance : découvrir, retrouver le sens, retrouver le japonais. À la fin, « Ajouter à mes révisions » crée les cartes. « Appris » compte les mots retenus en révision, « en cours » ceux qui attendent encore.

« Toutes les leçons » ouvre le cours fait avec tes manuels, de N5 à N1. Une leçon a trois onglets : « Comprendre » (sens, construction, phrases du manuel), « Mots et kanjis » et « S'entraîner » (quelques questions). « Je connais déjà » la met de côté, « À réviser » en fait une carte. Les fiches de grammaire de l'app (913) complètent les leçons ; 826 ont en bas « Explication officielle · en japonais », repliée, tirée de la base du NINJAL. Dans le lecteur : « … » → « Cette page » → « Grammaire de la page ». Le crayon, en haut à gauche d'un mot ou d'un kanji, ouvre une case pour écrire à la main ; le bouton fenêtre en donne deux, à déplacer où tu veux. Rien n'est gardé.

**Examen** : dans « Étudier », « Passer un examen ». Choisir un niveau, puis « Examen blanc » (corrigé à la fin), « Entraînement » (10 questions, corrigées tout de suite) ou « Mes erreurs ». Les questions viennent seulement des manuels. Une ou deux phrases par leçon, quand il y en a assez, sont gardées pour l'examen et n'apparaissent nulle part dans le cours. Le résultat n'est pas une note officielle du JLPT. Il manque l'écoute, la lecture de textes et l'emploi des mots.

**Ma base** : dans « Étudier ». Une base du N5 au N1 est fournie avec l'app : « Installer la base », puis « Mettre la base à jour » quand une version mieux vérifiée arrive. Elle contient les manuels déjà lus, leurs mots et leurs phrases. « Importer » ajoute une base ou un manuel analysé sur le Mac, « Exporter ma base » en garde une copie. « À vérifier » montre une phrase douteuse à côté de sa page : la corriger, la valider ou l'écarter.

**Cartes** : créer une carte depuis un mot ou avec « … » → « Cette page » → « Créer des cartes de cette page », vérifier lecture et sens, puis réviser dans « Révisions » (calcul FSRS). La question change quand tu retiens mieux : 見 reconnaître le mot, 読 le lire dans sa phrase après une semaine, 書 l'écrire à la main après un mois ; une carte oubliée revient au début. Touche la carte pour la retourner, sauf quand il faut écrire : « Montrer la réponse ». Après la réponse, « Plus » montre toute la carte. Pour ne jamais écrire : Réglages → Japonais et révision → Cartes de révision → « Écrire les mots bien retenus ». Rythme : Réglages → Japonais et révision → Cartes de révision, avec une limite à part pour la grammaire. L'export `.apkg` envoie les cartes vers Anki, sans synchronisation retour ; essayer avec quelques cartes d'abord.

## 8. Traduction

**Traducteur** (accueil) : écrire ou coller un texte de 10 000 caractères au plus, choisir les langues, toucher « Traduire ». Tout reste sur l'iPad. Il faut Qwen ou Hy-MT3, à installer dans Réglages → IA et texte des pages, sous « Traduire ». Les langues proposées changent avec le modèle. L'étoile garde une traduction (« Gardées »). En japonais, toucher un mot ouvre sa fiche.

**Page d'un livre** : « Étudier » → « Texte » → ✨, puis « Traduire en français (hors ligne) » (ou en anglais). « Texte du livre » peut traduire tout le document, ou supprimer une traduction. Relire une page efface ses anciennes traductions.

**DeepL** (facultatif) envoie le texte sur Internet. Clé : Réglages → IA et texte des pages → Options avancées → Traduction en ligne.

Une traduction peut se tromper : vérifier les termes, les nombres et les unités.

## 9. Activité IA, stockage et effacement

Les pastilles en bas à gauche montrent ce que fait l'IA ; les toucher pour voir la progression ou arrêter. iOS peut interrompre une longue tâche quand l'app est en arrière-plan.

Réglages → Données → Espace de stockage montre ce qui prend de la place. Effacer un cache est sans danger ; effacer les résultats OCR efface aussi tes corrections. Lire l'avertissement. Ne pas supprimer l'app sans sauvegarde vérifiée.

Si l'app se ferme toute seule, noter le modèle, la page et ce que tu faisais ; voir [débogage](DEBOGAGE.md).

## 10. Exporter, sauvegarder et demander de l'aide

Pour plusieurs livres à la fois : « Sélectionner », les toucher, puis « Exporter » (un fichier par livre). Pour un seul : appui long sur le livre → Exporter → « Exporter… » : « PDF d'origine », « PDF annoté », « Texte (Markdown) », « Images PNG (zip) » ou « Cartes Anki (.apkg) ». Quand le fichier est prêt, choisir « Garder dans le dossier Kyōkasho » (il va dans l'app Fichiers : Sur mon iPad › Kyōkasho › Exports, sans jamais en remplacer un autre) ou « AirDrop, Messages, autre app… ». La place prise se voit dans Réglages → Données → « Fichiers exportés ». Ouvrir le fichier créé pour le vérifier. Un export ne remplace pas une sauvegarde.

**Sauvegarde** : Réglages → Données → Sauvegarde. Choisir une fois un dossier dans Fichiers, puis « Sauvegarder maintenant ». Le fichier contient les documents, notes, textes lus, cartes, lexique, dictionnaires et réglages, mais pas les modèles d'IA. Les 10 dernières sont gardées. « Restaurer une sauvegarde… » vérifie d'abord, demande confirmation, fait une sauvegarde de sécurité, puis restaure quand tu fermes et rouvres l'app.

**Problème** : Réglages → Aide → Aide au diagnostic → « Mode diagnostic », refaire l'action une fois, puis « Voir le journal ». Donner la version, les étapes, la page et le modèle. Retirer les données personnelles avant de partager ; ne jamais donner de mot de passe ni de jeton. « Relevé de batterie », au même endroit, mesure la batterie utilisée.

## Glossaire

OCR : lire le texte d'une image. Furigana : lecture en kana au-dessus des kanji. Modèle : fichiers d'une IA. Kit : modèles installés ensemble. Cache : données que l'app peut recalculer. `.tipa` : fichier installé avec TrollStore.
