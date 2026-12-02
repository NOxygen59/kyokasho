<!-- SPDX-License-Identifier: MIT -->
<!-- Copyright (c) 2026 NOxygen59 -->

# Débogage et incidents

## Recueillir un signal utile

Le mode diagnostic de l'app est utilisable quel que soit l'assistant qui aide à analyser le problème. Il n'est pas réservé à Claude. `App/Settings/Diagnostics.swift` définit le journal ; le chemin est **Réglages → Aide et informations → Aide au diagnostic → Mode diagnostic**. La recherche « diagnostic » dans les réglages mène aussi à cet écran. L’activation enrichit le journal sans ajouter d’indicateur au lecteur : elle ne produit pas forcément de changement visuel. Les erreurs sont toujours notées, même si le mode est désactivé.

Activer le diagnostic, reproduire le problème une fois, puis « Voir le journal » sur le même écran. « Partager le journal » transmet le fichier complet et ne le nettoie pas : pour GitHub, recopier manuellement seulement un extrait relu et expurgé ; le fichier est aussi dans `Documents/Diagnostics/journal.txt` du conteneur. Relever version/build, iOS, livre/page, moteur/modèle, langue, orientation et périphérique. Vérifier le contenu avant de le publier : un journal ou une capture peut révéler des chemins, textes ou titres personnels.

Un bon rapport contient : étapes exactes, attendu, observé, fréquence, dernière version où cela fonctionnait, opération en cours et premier message d'erreur. Une capture aide au rendu ; le journal aide aux tâches et à Metal ; le `.ips` aide au crash. N'envoyer ni clé ni mot de passe. Utiliser un exemple synthétique dès que possible.

## Format des fichiers de diagnostic (10/11/2026)

- `journal.txt` : une ligne par événement, `heure ISO · [info|alerte|erreur] · [zone] · message`, et un en-tête `=== Lancement Kyōkasho …` à chaque lancement (version, appareil, iOS, mémoire, batterie, luminosité, lecture IA auto `scan.auto`, relecture GLM-OCR `ocr.aiReread`, furigana).
- **Depuis PLAN-DIAG-001 E1 (25/11/2026)** : les zones forment une liste fermée (`DiagnosticZone`, mêmes noms qu'avant ; une zone inconnue devient `app`). Les paquets émettent des **événements typés** : `heure ISO [niveau] [zone] op=… parent=… étape=… issue=debut|etape|succes|erreur|annule|refus|repli cause=… t=…ms mem=…Mo doc=… nom=valeur`. **Aucune donnée personnelle** : jamais de titre (un document est cité `doc xxxxxx`, référence salée propre à l'installation), de chemin, de nom de fichier, de texte, de nom de modèle importé, ni de message d'erreur système (`domaine#numéro` à la place) ; garde `tests/test_diagnostics_privacy.py`. Au-delà de 5 Mo, le journal devient `journal.1.txt` (partagé et effacé avec lui) et un nouveau commence par une ligne `Rotation du journal`. Au premier lancement, `journal.txt`, `journal.1.txt` et `energie.csv` de l'ancien format sont **déplacés** vers un nom libre (`journal-avant-diagnostics[-N].txt`, `energie-avant-diagnostics[-N].csv`), jamais effacés ni écrasés ; jamais partagés ; effacés seulement par « Effacer le journal » / « Effacer le relevé ». **Tant que ce déplacement n'a pas réussi, l'app n'écrit, ne lit ni ne partage aucun fichier de diagnostic** (message dans Réglages › Diagnostic) et réessaie au lancement suivant (révision `diagnostics.migrationRevision` = 3). Ne jamais publier ces anciens fichiers ni une copie brute du conteneur. Les noms de fils et de files du moniteur CPU sont des étiquettes fermées (`kyo.<travail>`, noms connus, `apple.*`, sinon `autre`). Les relevés du moniteur CPU portent `op=` (une par relevé) et `étape=releve_cpu` ou `fil_persistant`. Une erreur fatale MLX n'écrit que la longueur de son message natif. Lignes perdues (file pleine) : une ligne `Lignes perdues : …` le dit.
- **Session non clôturée (PLAN-DIAG-001 E2a)** : l'app note dans `Library/Application Support/KyokashoDiagnosticState/session.json` (hors Fichiers, hors sauvegardes) si elle est au premier plan (« armée ») ou passée au vrai arrière-plan (« close »). Retrouvée armée au lancement suivant, elle écrit **une** ligne `[alerte] [diagnostic] étape=session_precedente_non_cloturee … generation=N age_s=S` (âge depuis le dernier état écrit, absent si l'horloge n'est pas crédible) et l'affiche dans Réglages › Diagnostic. Cela veut dire « aucune clôture n'a été enregistrée avant l'arrêt » (arrêt forcé au premier plan, mémoire, plantage, débogueur, ou écriture de clôture impossible) : **jamais** une cause. Fichier illisible ou invalide : `étape=etat_session_precedente_inconnu`, sans alerte d'interruption. Centre de contrôle, Split View et sélecteur ne changent rien. **Détail automatique (E2b, DEC-02 B)** : après ce constat, le journal passe en détail (lignes `[info]`) pendant **24 h** exactement (ligne `étape=detail_automatique_24h`, échéance affichée dans Réglages › Diagnostic), même si « Mode diagnostic » est éteint ; le réglage ne change pas, et ni le moniteur CPU, ni le relevé de batterie ne s'allument. Une simple relance ne prolonge pas la fenêtre ; une horloge reculée ne l'ouvre pas. **Travaux suivis et mémoire (E2c)** : l'état de session garde les travaux longs en cours (sauvegarde, import PDF/CBZ, conversion CBZ : type et `op`, au plus 8). Après une session non clôturée, une ligne `étape=travail_en_cours_avant_arret op=…` par travail, ou `aucun_travail_suivi_connu` (connaissance limitée : l'IA et l'OCR ne sont pas suivis en E2). Une alerte mémoire d'iOS écrit `[alerte] [mémoire] étape=alerte_memoire mem=…Mo operations_suivies=N` (empreinte relevée avant les libérations ; absente si inconnue), sans en déduire de cause. **Chaleur (E2d)** : un changement de l'état thermique **du système** écrit `[energie] étape=etat_thermique avant=N apres=M` (0 nominal, 1 assez chaud, 2 sérieux, 3 critique, -1 inconnu) ; en alerte vers ou depuis sérieux/critique, en détail sinon ; jamais une température ni une cause, sans le relevé de batterie. **MetricKit (E2f, essai)** : Réglages › Diagnostic › « Rapports d'iOS (MetricKit, essai) », éteint par défaut, iPad seulement. Lignes `metrickit_abonnement` (avec la version d'iOS), puis à la livraison éventuelle `metrickit_mesures lots=… sorties_limite_memoire=… sorties_chien_de_garde=…` et `metrickit_diagnostics lots=… plantages=… gels=…` (un compte absent n'est pas écrit). Le silence d'iOS ne prouve rien.
- `energie.csv` : une ligne par minute, 17 colonnes `date,batterie,en_charge,chaleur,economie,luminosite,cpu_s,memoire_mo,activite,cpu_pct,ecran,etat_thermique,teinte,ia_chargees,taches_ia,document,version_app`. Les 9 premières sont celles du départ : un fichier de 9 colonnes reste lisible. Une batterie inconnue s'écrit **vide**, jamais `-1`. `document` est une référence salée propre à l'installation (jamais l'identifiant du fichier), et `ia_chargees` / `taches_ia` ne reprennent jamais un titre de livre ni le nom d'un modèle importé (« modèle importé »).
- « Partager le relevé et le journal » envoie les deux fichiers ensemble. Au-delà de 1,5 Mo (journal) ou 1 Mo (relevé), une bannière **permanente**, dans la bibliothèque comme dans le lecteur, propose de les partager puis de les effacer ; elle disparaît d'elle-même une fois les deux fichiers sous les seuils (décision testée : `DiagnosticFiles.warning`). Si d'anciens fichiers n'ont pas pu être mis à l'écart, la bannière dit au contraire de **ne pas** les partager (ni depuis l'app Fichiers), seulement de les effacer.

## Orienter l'enquête

| Symptôme | Premiers éléments à vérifier |
|---|---|
| Mot faux ou absent | PDF texte/image, moteur OCR, texte brut, langue, dictionnaire et MeCab |
| Furigana panneau présents mais absents sur page | OCR géométrique, boîtes/caractères, alignement, orientation et réglage page |
| Chat sur de mauvaises pages | Étiquettes des pages, question exacte, lectures Ovis disponibles et passages sélectionnés |
| App lente | Phase : chargement, lecture image, génération, rendu ; modèle et froid/chaud |
| Fermeture pendant IA | Première erreur MLX/Metal, mémoire disponible, rapport `.ips` ou jetsam |
| Notes/repères décalés | Taille/rotation/égalisation, ajout de pages, versions avant/après |
| Travail bloqué | Tâche active, chargement partagé, annulation, état après changement de vue |
| Bibliothèque qui ne persiste plus | Erreur d'ouverture de base : AppModel prévoit un repli en mémoire, à distinguer d'une base persistante réparée |

Le repli en mémoire après échec d'ouverture de base maintient une interface utilisable, mais ne prouve pas la conservation des nouvelles écritures. Préserver la base sur disque avant une réparation.

## Symboliser un crash

Conserver le `.ips`, le binaire exact et son dSYM **avant** de reconstruire avec `build_ipa.sh`, qui remplace l'archive. Une archive d'une autre compilation peut porter le même numéro de version et être inutilisable pour cette symbolisation.

```sh
dwarfdump --uuid build/ipa/Kyokasho.xcarchive/dSYMs/Kyokasho.app.dSYM
```

Comparer l'UUID arm64 au `slice_uuid` de l'image Kyokasho du rapport. Puis adapter la base de chargement et les adresses du même rapport :

```sh
atos -arch arm64 \
  -o build/ipa/Kyokasho.xcarchive/dSYMs/Kyokasho.app.dSYM/Contents/Resources/DWARF/Kyokasho \
  -l <base-de-chargement> <adresse-du-rapport>
```

Les marqueurs entre chevrons sont à remplacer, pas à coller tels quels dans le terminal. Consigner la pile et la fonction responsable ; ne pas inventer de symbole en l'absence du bon UUID. Un arrêt jetsam se traite par analyse de pression mémoire et contexte d'utilisation, pas seulement avec `atos`.

## Enquête MLX et Metal

Lire [IA locale](IA-LOCALE.md). Les deux compilations des kernels — précompilation Mac et compilation à la volée sur iPad — doivent rester compatibles. Un essai Mac forcé Metal 3.0 ne reproduit pas toutes les absences du compilateur iOS 16 ; cela a déjà masqué `remove_addrspace_t` et `simdgroup_matrix<bool>`.

Garder la première erreur, identifier le kernel et les motifs similaires, comparer les API disponibles puis appliquer un équivalent dans le fork. Ne pas couper les contrôles libc++ ni transformer une erreur de chargement en succès silencieux. Une modification du fork doit être poussée et épinglée avant la compilation du paquet qui la revendique.

## Ajouter de l'observabilité

Sur un nouveau chemin lourd, employer `Diagnostics.log`, `measure` et `error` aux frontières : début/fin/échec/annulation, identifiant de tâche, document/page, modèle, durée et catégorie d'erreur. Éviter le contenu intégral d'un manuel et les identifiants de compte. Ne pas enregistrer chaque token ou chaque image en production sans nécessité.

**Replis silencieux (PLAN-DIAG-001 E3, depuis le 30/11/2026, `PageShift` d'abord)** : un `try?` qui avale une vraie erreur devient un `do`/`catch` au **même repli et aux mêmes effets**, plus `Diagnostics.failure("<étape>", error:, documentId:)` (ligne `[erreur] [pages] étape=… issue=repli cause=domaine#numéro doc=…`, issue locale, pas l'issue terminale). Seulement pour une vraie erreur : une absence normale de fichier (erreur de **premier niveau** Cocoa 4/260 ou POSIX `ENOENT`, `PageShift.isMissingFile`) ou un `nil` de la base restent silencieux. Les replis lus souvent passent `once: true` : une ligne par lancement et par (étape, cause), `DiagnosticOnceFilter`, 64 clés au plus. Chaque site a un point d'injection réservé aux tests (`PageShift.fault`, ou `offActorFault` hors du fil principal), nil dans l'app. Inventaire et règles : `REVUES/DIAG/E3-T1-INVENTAIRE-PAGESHIFT-v3.md` (pont local), garde `tests/test_diagnostic_pageshift_wiring.py`. **Sauvegarde (tranche 2)** : les opérations annexes (signet du dossier, comptages, liste des modèles, dossiers temporaires, rotation) sont dans `ReaderCore/LibraryBackupHousekeeping` (zone `sauvegarde`, `DiagnosticFileError.isMissing` ; la rotation n'a **aucun** filtre d'absence : un dossier choisi disparu est un repli). Les lignes de succès de la sauvegarde ne portent plus le nom du fichier. `LibraryBackupService.swift` (service et écran) et `LibraryBackupHousekeeping.swift` sont **figées octet pour octet** par `tests/test_diagnostic_backup_wiring.py` (décision du 30/11 : toute modification exige une relecture puis la mise à jour des empreintes dans le même commit). **Import (tranche 3)** : replis de `DocumentImporter` / `DocumentStorage` (retrait d'un PDF, temporaires abandonnés, taille d'un fichier, titres pris, taille du PDF copié) émis par `ImportDiagnostics` (zones `import` et `bibliotheque`), testés directement dans `ReaderCoreTests/DocumentImporterDiagnosticsTests`. **Cartes (tranche 4)** : lectures et écritures des cartes déplacées telles quelles dans `ReviewKit/ReviewStoreReads` et `ReviewCardWriter` (zone `cartes`, lectures fréquentes plafonnées), réglages par `AppDatabase.loadSetting`/`saveSetting` ; l'échec d'écriture d'une carte est aussi affiché (« La carte n'a pas pu être enregistrée. »). `ReviewModel.swift` est figé octet pour octet (`tests/test_diagnostic_review_frozen.py`). **Dictionnaires (tranche 5)** : opérations de la base, de la recherche, de l'audio et du catalogue déplacées telles quelles dans `DictionaryKit/DictionaryOperations` (zone `dictionnaire`, recherches plafonnées, annulation jamais journalisée) ; `AVAudioSession` reste dans l'app via `DiagnosticAttempt`. Base qui ne s'ouvre pas et suppression qui échoue : aussi affichées. **Export d'un document (tranche 6)** : lectures de l'export déplacées telles quelles dans `OCRKit/ExportReads` (zone `export`, référence courte du document) et `ReviewStoreReads.exportCards` ; texte IA ou traduction absent : silencieux. Surlignages, notes, encre ou OCR illisibles dans la base : export arrêté avec un message ; cartes illisibles : message (au lieu de « aucune carte »). **Cœur de l'app (tranche 7)** : opérations d'`AppModel` déplacées telles quelles dans `ReaderCore/AppModelOperations` (dossier `Bench`, dossiers, copie importée, relecture des documents, numéros imprimés, brouillons). Réglages de l'app ou du lecteur illisibles au lancement : mêmes défauts, journal et message (sans écraser une alerte déjà posée). `App/AppModel.swift` est figé octet pour octet par `tests/test_diagnostic_appmodel_frozen.py` ; `DocumentExport.swift` par `tests/test_diagnostic_export_frozen.py`. **Modèles importés (tranche 8)** : `OCRKit/LocalModels` instrumenté sur place (zone `modeles`, ni nom ni chemin ; absences normales silencieuses). Dossier ou fiche d'un modèle illisible, et dossier d'un import interrompu qui ne peut pas être rendu : message dans Réglages › Modèles importés (`installedReport`, `removeLeftoversReport`). **Parcours E4 (depuis le 01/12/2026, lots L0-L2)** : `DiagnosticJourney` remet `debut`, puis **une seule** issue par `op` (`succes`, `erreur`, `annule`, `refus`) avec la durée (`t=`) et, pour l'issue, la mémoire (`mem=`) si le centre admet ce niveau à la remise ; une ligne de tout niveau peut manquer (journal à l'écart, file pleine, écriture en échec) ; ordre garanti par `op` seulement ; sous-opérations avec `parent=` (20 au plus écrites, bilan `enfants_tus`). Import : une racine par appel, un enfant par fichier ; export : une racine par « Préparer », issue `export_remplace` ou `export_ferme` si la préparation n'est pas adoptée. Une cause dont le domaine n'est pas attesté par un type devient `autre#numéro`. Contrat : `E4-CONTRAT-v4.md` (pont). Fichiers figés (`tests/test_diagnostic_dictionary_frozen.py`).

**Parcours critiques (PLAN-DIAG-001 E4, contrat `E4-CONTRAT-v5.md`)** : import et export ouvrent une racine `DiagnosticJourney` (`op` tiré au hasard, corrélation probabiliste) qui **réserve** au plus une issue (`succes`, `erreur`, `annule`, `refus`) ; l'événement est ensuite **remis** au centre puis **écrit** par l'app — une ligne peut manquer (journal à l'écart, file pleine, mode qui filtre les `info`). Un import de plusieurs fichiers a un enfant par fichier (`parent` = racine) ; au-delà de 20 enfants **admis**, les suivants créés avant la fermeture sont tus et comptés (`enfants_tus`) ; un enfant créé après la fermeture n'entre jamais dans ce bilan. À l'export, une panne réelle reste `erreur` même si la fenêtre a été fermée ; sinon une fermeture avant adoption donne `annule export_ferme`. **Sauvegarde et restauration (L3, `E4-L3-CONTRAT.md`)** : racines `sauvegarde` (jalons `archive` puis `copie` ; succès avec `dossier=` et `effacees=`), `restauration_verification`, `restauration_confirmation` (succès = restauration **programmée**, marqueur écrit ; la copie de sécurité est son enfant `sauvegarde_securite`) et `restauration_abandon` (`annule`). Un refus d'une garde ou du contrôle R-3 est `refus` sans cause ; seule une `erreur` porte une cause. L'application de la restauration au lancement n'a pas de parcours (lignes existantes seulement). **OCR d'une page (L4, `E4-L4-CONTRAT.md`)** : un parcours `ocr` par **appel** à `OCRService.page` qui dépasse le cache (un cache réutilisé n'écrit rien) ; jalons `attente_abandon` (au plus une fois), puis `attente` (lecture rejointe) ou `lecture` (tâche lancée) ; issue de **l'appel** : `succes` avec `lignes=` et `force=`, `annule` sans cause, ou `erreur` avec la cause de l'erreur réellement levée. Deux appels qui partagent une lecture sont deux parcours sans lien. **Cartes et révision (L5, `E4-L5-CONTRAT.md`)** : une racine par opération qui écrit — `carte_ajout` (＋ du dictionnaire, ouverte à l'écriture, donc après la recherche audio ; `image=` et `audio=` de la carte enregistrée ; `refus` pour un doublon en base ou sans paquet ou modèle), `cartes_page` (`demandees=`, `ajoutees=`), `revision_reponse` et `revision_retour` (le bouton « Annuler » est un `succes`). L'échec d'écriture d'une carte n'a plus de repli E3 : c'est l'issue `erreur` à l'étape `cartes_ajout_echec`. Une carte suivante illisible reste un repli, `revision_carte_suivante`. Les anciennes lignes `Cartes p. N` sont gardées. Les replis E3 (rotations, encre, OCR, textes) restent des lignes `repli` sans `op`. Un parcours interrompu par l'arrêt de l'app n'a pas de fin : E2 signale la session non clôturée si l'écriture de consommation de son état réussit (sinon état inconnu) ; aucune fin E4 n'est recréée.

Pour un incident de données, arrêter les opérations qui modifient la ressource, garder une copie cohérente, reproduire sur une copie et distinguer cause démontrée de piste. Le marqueur `page-shift.json` est une preuve de l'état de reprise ; ne pas l'effacer arbitrairement.

## Clôturer

Une correction est terminée lorsque le cas réduit échoue avant, réussit après, que les comportements proches sont préservés et que le statut iPad est explicitement renseigné. Conserver dans la PR le symptôme, la cause prouvée, la correction, les tests et les limites ; l'historique de chat seul ne suffit pas à la prochaine reprise.

## Relevé CPU en mode diagnostic

Mode diagnostic activé (Réglages › Aide), l'app échantillonne ses fils une fois par seconde et écrit deux familles de lignes. Elles servent à mesurer un gel, pas à le corriger.

`[cpu]` est écrite quand le total de l'app dépasse 60 %, monte de 25 points, toutes les 30 s de mesure, ou à la fin d'un travail long. Chaque fil retenu est décrit par :

- `fils` : les fils à **5 % ou plus**, **12 au maximum**, du plus chargé au moins chargé ; `fils_omis` compte ceux qui dépassent ce plafond.
- `nom` (et `file`) : **étiquette fermée** (PLAN-DIAG-001 E1) : nom connu exact (fils et files de l'app, fil principal), `kyo.<travail>` pour un fil nommé par l'app, `apple.cooperative` / `apple.root` / `apple.autre` pour le système, sinon `autre` ; `sans-nom` / `?` s'il n'y en a pas. Le filtre d'alphabet et la coupe à 40 caractères s'appliquent avant.
- `âge_s` : temps écoulé depuis la **première fois que ce fil a été vu** dans la session de mesure. Il repart de zéro seulement si le fil disparaît d'un relevé réussi ; un relevé manqué ne le remet pas à zéro (il coupe seulement la mesure de persistance). Ce n'est pas l'âge réel du fil.
- `moy10s` : moyenne sur les 10 dernières secondes, calculée sur les compteurs cumulés du fil, pas sur l'estimation instantanée de Mach.
- `fonction` : type du travail mesuré en cours sur ce fil (par exemple `aiGenerate`), sinon `inconnue`. Pendant une mesure synchrone, l'app renomme aussi le fil en `kyo.` suivi de ce type, puis restaure le nom précédent : on peut donc voir `kyo.<type>` dans `nom`.
- `doc` : alias tiré au hasard (12 caractères hexadécimaux) du document ; jamais son titre ni son chemin. `page` : page de la mesure quand elle est connue.

`[cpu-persistant]` n'apparaît que si un fil reste à **80 % ou plus pendant plus de 10 s**. Une même ligne ne revient pas plus d'une fois par minute et par fil. Elle ajoute `âge_s` et `événements` : les **3 dernières catégories** du journal (hors `cpu`) écrites juste avant la détection. Un relevé manqué ou un trou de plus de 2,5 s remet le compteur à zéro : la preuve de chauffe doit être continue.

Ce qu'on ne peut pas conclure :

- **Un nom ne prouve pas l'origine.** `kyo.<type>` dit seulement qu'un travail mesuré tournait sur ce fil ; les autres noms ne disent pas quel appelant a lancé le travail.
- `fonction:inconnue` est normal pour les fils internes de PDFKit, ONNX Runtime, Vision et MLX : ces bibliothèques créent leurs propres fils et ne passent pas par nos mesures. Le fil inconnu peut être la cause du gel.
- `fil#…` avec `sans-nom` signifie « aucun nom exploitable », pas « fil inactif ».
- L'absence de `[cpu-persistant]` ne disculpe pas le CPU : il faut le seuil de 80 %, plus de 10 s, et des relevés continus.

Avant de partager un extrait, le relire : `événements` donne du contexte, pas une cause, et, dans un journal écrit avant PLAN-DIAG-001 E1 (mis à l'écart sous `journal-avant-diagnostics*.txt`), d'autres zones écrivaient des titres de documents. Ne transmettre que les lignes utiles, jamais le journal brut ni une capture non recadrée.

Vérifié dans `Packages/KyokashoKit/Sources/ReaderCore/DiagnosticThreadMonitor.swift`, `DiagnosticCPULog.swift`, `DiagnosticMachCPU.swift`, `DiagnosticThreadHook.swift`, `App/Settings/DiagnosticCPU.swift` et `App/Reader/ActivityCenter.swift` (22/11/2026).

## Mesurer le retard de défilement OCR (QA02)

Mode diagnostic : `ocr-scroll` distingue événements HTML passifs (wheel/touch/scroll), délai du
pont JavaScript→Swift, offset natif WebKit et position du conteneur web dans la fenêtre SwiftUI.
Traces limitées à deux événements par seconde et par catégorie. Le délai du pont n'est pas la
latence visuelle ; la vidéo/observation iPad reste nécessaire. Aucun geste n'est intercepté ou
réacheminé par cette instrumentation. `ocr-panel` décrit le rectangle au relâchement du panneau.
Voir les [preuves et limites du panneau](QA02-CORRECTIONS-PANNEAU.md).

## Consultation après correction QA02 (non validée sur iPad)

« Voir le journal » lit un instantané après ouverture. « Actualiser » relit les écritures déjà
en file ; il n'y a pas de suivi continu. Journal absent, vide et erreur de lecture sont distincts.
Une rotation coupant un caractère UTF-8 laisse le reste lisible ; l'export brut reste inchangé.
Les pastilles IA proposent aussi ce journal. Leur « Voir le détail » reste réservé aux tâches
actives : absence de tâche ne signifie pas absence de journal. Voir les [preuves](QA02-CORRECTIONS-DIAGNOSTICS.md).
