<!-- SPDX-License-Identifier: MIT -->
<!-- Copyright (c) 2026 NOxygen59 -->

# Registre des retours iPad

Ce registre suit chaque retour de NOxygen59 en usage réel, du signalement à la confirmation sur l'iPad. Il ne remplace ni les Issues (discussion, informations manquantes), ni les PR (code, preuves), ni la [recette QA-02](RECETTE-IPAD-QA-02.md) (scénarios). Il relie les trois.

## Règles

- **Source de vérité** : depuis le 27/10/2026, ce registre et les Issues GitHub font foi pour l'état des retours. Les documents de feedback locaux (dont celui du 26/10) restent des sources historiques ; on ne les met plus à jour.
- **Identifiant stable** `RET-NNN`. Il ne change jamais et ne se réutilise pas, même pour un retour abandonné. Les identifiants de la série du 26/10 donnés par Codex (`O01`, `P04`…) sont conservés comme alias.
- **Une ligne par retour.** Le détail (mots de NOxygen59, questions, discussion) vit dans l'Issue.
- **État** : une seule valeur, la plus avancée réellement prouvée :

  | État | Signifie | Preuve exigée |
  |---|---|---|
  | rapporté | NOxygen59 l'a signalé | Issue ou référence au retour |
  | reproduit | reproduit sur un corpus synthétique (Mac, simulateur ou iPad) | scénario écrit dans l'Issue |
  | corrigé sur Mac | correctif dans une PR, tests Mac réussis | PR + fiche de preuve locale |
  | compilé iOS | compilation `generic/platform=iOS`, cible 16.0, réussie au SHA de la PR | fiche de preuve locale (SHA) |
  | à tester iPad | build de test contenant le correctif fournie à NOxygen59 | SHA de la build + SHA-256 du `.tipa` |
  | confirmé iPad | NOxygen59 a vérifié sur l'iPad | commentaire daté de NOxygen59, build et scénario |

  « Compilé iOS » ne veut pas dire « fonctionne sur iPad ». Une PR non fusionnée reste un correctif candidat.
- **Build observée** : la version affichée ne suffit pas, car les builds QA02 affichent « 1.3 (40) » comme v1.3. Noter le SHA source quand il est connu, sinon « à confirmer ».
- **Aucune donnée personnelle** : pas de journal brut, de PDF, de capture d'un livre personnel, de chemin, ni d'identifiant d'appareil. Les preuves sont des liens vers une PR, un commentaire ou une fiche de preuve locale.
- Mettre à jour la ligne dans la même PR que le changement d'état. Un agent ne coche jamais « confirmé iPad » à la place de NOxygen59.

## Appareil de référence

iPad Pro 12,9" M1 (8 Go), iOS 16.6.1, TrollStore. Toute autre configuration (souris, trackpad, clavier, Pencil) se note dans l'Issue.

## Série du 26/10/2026 — feedback QA02 traité par Codex

Source : document de feedback de NOxygen59, non versionné, résumé dans les PR #8 à #10. Build observée : QA02 « 1.3 (40) », source `431f1c6` (d'après les PR).

| ID | Alias | Date | Type | Retour (résumé) | Build | État | Issue | PR | Preuve |
|---|---|---|---|---|---|---|---|---|---|
| RET-001 | O10 | 2026-10-26 | Bug | Journal de diagnostic vide à l'ouverture et non actualisé | QA02 1.3 (40), `431f1c6` | à tester iPad | — | [#8](https://github.com/NOxygen59/kyokasho/pull/8) (fusionnée 27/10) | PR #8 (tests Mac, iOS générique) ; [revue](https://github.com/NOxygen59/kyokasho/pull/8#issuecomment-6432038430) |
| RET-002 | P04 | 2026-10-26 | Ergonomie | Pas d'accès au journal depuis les pastilles IA | QA02 1.3 (40), `431f1c6` | à tester iPad | — | [#8](https://github.com/NOxygen59/kyokasho/pull/8) (fusionnée 27/10) | idem |
| RET-003 | O03 | 2026-10-26 | Bug | Corrections OCR de l'analyse non reflétées dans le lecteur ouvert ; « Garder tel quel » ne conservait pas l'acceptation | QA02 1.3 (40), `431f1c6` | à tester iPad | — | [#9](https://github.com/NOxygen59/kyokasho/pull/9) (fusionnée 27/10) | PR #9 ; [revue](https://github.com/NOxygen59/kyokasho/pull/9#issuecomment-6432038769), réserve levée après correction (`b1ced37`) |
| RET-004 | O07 | 2026-10-26 | Bug | Survol du dictionnaire qui cesse durablement de répondre | QA02 1.3 (40), `431f1c6` | rapporté (instrumenté, cause inconnue) | [#36](https://github.com/NOxygen59/kyokasho/issues/36) | [#9](https://github.com/NOxygen59/kyokasho/pull/9) (fusionnée 27/10) | traces `lookup` seulement |
| RET-005 | O02 | 2026-10-26 | Bug | Miniatures : indice, sans lien démontré | QA02 1.3 (40), `431f1c6` | rapporté | [#35](https://github.com/NOxygen59/kyokasho/issues/35) | — | — |
| RET-006 | O05 | 2026-10-26 | Bug | Gestes du panneau flottant : saut au relâchement, zone morte après rotation | QA02 1.3 (40), `431f1c6` | à tester iPad | — | [#10](https://github.com/NOxygen59/kyokasho/pull/10) (fusionnée 27/10) | PR #10 ; [revue](https://github.com/NOxygen59/kyokasho/pull/10#issuecomment-6432039059) |
| RET-007 | O01 | 2026-10-26 | Bug | Retard de défilement dans la fenêtre OCR ; précisé le 27/10 : « pas une fenêtre dans une fenêtre ». Cause lue dans le code : vue web à défilement propre dans le `ScrollView` du panneau | 1.3.2 (53) locale, `64b914f` | confirmé iPad | [#34](https://github.com/NOxygen59/kyokasho/issues/34) (fermée) | [#10](https://github.com/NOxygen59/kyokasho/pull/10) (fusionnée 27/10, traces `ocr-scroll`) ; [#78](https://github.com/NOxygen59/kyokasho/pull/78) | un seul défilement vertical ; recette NOxygen59 1.3.2 (53) : doigt, molette, trackpad, zoom et déplacement horizontal OK |

RET-001, 002, 003 et 006 sont « à tester iPad » : leurs correctifs sont dans la build de test 1.3.1 (41) remise à NOxygen59 le 27/10 (voir plus bas), mais la recette de ce jour ne les a pas couverts. RET-002 ne couvre que l'accès au journal depuis les pastilles ; le reste de P04 est RET-032.

Les états « compilé iOS » reposaient sur la validation combinée locale de Codex : `ecde650` = #8 + #9 + #10, journal `BUILD SUCCEEDED` du 26/10 20:19, sans SHA inscrit dans le journal. Les autres identifiants `O…` du document source, s'il y en a, restent à reporter ici.

## Série du 27/10/2026 — usage réel en cours

Source : message de NOxygen59 du 27/10/2026. Build observée : QA02 « 1.3 (40) » installée le 26/10, source supposée `431f1c6`, **à confirmer**. Priorité du lot : 1 brouillon de note, 2 premier clic Yomitan, 3 boule flottante et modes persistants, 4 énergie, 5 le reste.

| ID | Prio | Date | Type | Retour (résumé) | Build | État | Issue | PR | Preuve |
|---|---|---|---|---|---|---|---|---|---|
| RET-008 | 1 | 2026-10-27 | Bug | Brouillon de note perdu en quittant la saisie | 1.3.1 (41) locale, `e3232d5` | confirmé iPad | [#11](https://github.com/NOxygen59/kyokasho/issues/11) (fermée) | [#27](https://github.com/NOxygen59/kyokasho/pull/27) | tests Mac (165 réussis) + iOS générique, `cfdfa0e` ; recette NOxygen59 27/10 OK |
| RET-009 | 2 | 2026-10-27 | Bug | Carte Yomitan (fenêtre OCR) vide au premier clic, OK au second | 1.3.1 (41) locale, `e3232d5` | confirmé iPad | [#12](https://github.com/NOxygen59/kyokasho/issues/12) (fermée) | [#28](https://github.com/NOxygen59/kyokasho/pull/28) | iOS générique, `3fa37fc` ; recette NOxygen59 27/10 OK |
| RET-010 | 2 | 2026-10-27 | Ergonomie | Carte Yomitan trop envahissante : NOxygen59 veut une fenêtre de contexte, pas une feuille plein écran (précisé à la recette 1.3.1) | 1.3.2 (42) locale, `bfd4312` | confirmé iPad | [#13](https://github.com/NOxygen59/kyokasho/issues/13) (fermée) | [#57](https://github.com/NOxygen59/kyokasho/pull/57) (fusionnée) | tests Mac/JS + iOS générique, `68274a1` ; non essayé sur iPad ; recette NOxygen59 1.3.2 OK (tous les points) |
| RET-011 | 3 | 2026-10-27 | Bug | La « boule » (palette d'outils PencilKit) disparaît en touchant la page ; gomme et annulation inaccessibles | 1.3.2 (42) locale, `bfd4312` | confirmé iPad | [#14](https://github.com/NOxygen59/kyokasho/issues/14) (fermée) | [#29](https://github.com/NOxygen59/kyokasho/pull/29) (fusionnée), [#31](https://github.com/NOxygen59/kyokasho/pull/31) (fusionnée) | recette 1.3.1 partielle ; complément #31 compilé iOS `010bc8c`, non essayé sur iPad ; recette NOxygen59 1.3.2 OK |
| RET-012 | 3 | 2026-10-27 | Ergonomie | Modes d'un document perdus à chaque fermeture | 1.3.2 (42) locale, `bfd4312` | confirmé iPad | [#15](https://github.com/NOxygen59/kyokasho/issues/15) (fermée) | [#30](https://github.com/NOxygen59/kyokasho/pull/30) (fusionnée), [#32](https://github.com/NOxygen59/kyokasho/pull/32) (fusionnée) | recette 1.3.1 : modes globaux fonctionnels ; stockage par document testé Mac + iOS `b7d79eb`, non essayé sur iPad ; recette NOxygen59 1.3.2 OK |
| RET-013 | 5 | 2026-10-27 | Fonction | Onglets de documents en haut de l'écran | — | rapporté | [#16](https://github.com/NOxygen59/kyokasho/issues/16) | — | — |
| RET-014 | 5 | 2026-10-27 | Ergonomie | Choix de langue inaccessible après défilement (barre 日本語 / Français de la mise en page IA) | 1.3.2 (56) locale, `f0c8df7` | confirmé iPad | [#17](https://github.com/NOxygen59/kyokasho/issues/17) (fermée) | [#78](https://github.com/NOxygen59/kyokasho/pull/78) | barre fixe hors du défilement (régression de chargement corrigée en 1.3.2 (55)) ; bascule sans rechargement à la même position (1.3.2 (56)) ; formes du panneau OK ; test `test_ai_language_switch.cjs` |
| RET-015 | 5 | 2026-10-27 | Fonction | Changer de page avec les flèches du clavier | — | rapporté | [#18](https://github.com/NOxygen59/kyokasho/issues/18) | — | — |
| RET-016 | 5 | 2026-10-27 | Ergonomie | Boutons de page plus discrets | à confirmer | rapporté | [#19](https://github.com/NOxygen59/kyokasho/issues/19) | — | — |
| RET-017 | 4 | 2026-10-27 | Bug (énergie) | 60 % de batterie en 1 h 30 avec l'IA locale | à confirmer | rapporté | [#20](https://github.com/NOxygen59/kyokasho/issues/20) | — | — |
| RET-018 | 4 | 2026-10-27 | Fonction | Avertissement sur la consommation de l'IA locale à l'accueil | — | rapporté | [#21](https://github.com/NOxygen59/kyokasho/issues/21) | — | — |
| RET-019 | 5 | 2026-10-27 | Fonction | Date et heure des notes, groupées par jour | `claude/notes-heure-par-jour` `72c392c`, tests Mac | compilé iOS | [#22](https://github.com/NOxygen59/kyokasho/issues/22) | — (PR à ouvrir à la réouverture de GitHub) | cadrage NOxygen59 du 28/10 : heure de création discrète, notes groupées par jour (`createdAt` existant, aucune migration) ; `NoteDayGroups`, 3 tests ; compilé iOS ; non testé iPad |
| RET-020 | 5 | 2026-10-26 | Fonction | Surligner directement les zones OCR détectées (accès facile, portable sur Mac) | — | rapporté | [#23](https://github.com/NOxygen59/kyokasho/issues/23) | — | — |
| RET-021 | 5 | 2026-10-26 | Fonction | Survol Yomitan seulement pendant l'appui sur Maj | `claude/survol-maj-page` `f4a759f`, tests Mac | compilé iOS | [#24](https://github.com/NOxygen59/kyokasho/issues/24) | — (PR à ouvrir à la réouverture de GitHub) | panneau Texte : fait par #57, confirmé iPad ; page PDF : Maj tenue active le survol même bouton éteint, relâcher Maj ferme la bulle ainsi ouverte, bouton allumé inchangé (`HoverLookupMode`, 4 tests) ; compilé iOS ; non testé iPad |

### Recette du 27/10/2026 — build de test 1.3.1 (41)

Build **non publiée**, construite depuis le commit local `e3232d5` (= `main` `ec51cb8` + passage à 1.3.1 / build 41), `.tipa` SHA-256 `c5b31ced0e89ee30cac80c0ff55cd3f21e4dcef712469b9a61397e6946bf9016`, iPad Pro M1, iOS 16.6.1. Résultats de NOxygen59 : 0 (installation, version, données) OK ; RET-008 OK ; RET-009 OK ; RET-011 partiel ; RET-012 fonctionne mais à rendre propre à chaque document.

## Série du 26/10/2026 — compléments (document source transmis le 27/10)

Le document de feedback complet du 26/10 (13 observations O01–O13, 10 propositions P01–P10, une note sur le Mac) a été transmis par NOxygen59 le 27/10 avec le triage de Codex. Le texte de NOxygen59 fait foi ; les hypothèses du triage ne sont pas des faits. Les éléments absents du registre ont été ajoutés ci-dessous, chacun avec une Issue. La suppression de pages, le cloud et le Mac restent des **chantiers de conception, sans implémentation** (décision de NOxygen59 du 27/10).

| ID | Alias | Date | Type | Retour (résumé) | Build | État | Issue | PR | Preuve |
|---|---|---|---|---|---|---|---|---|---|
| RET-022 | O04 | 2026-10-26 | Fonction (IA) | Le chat ne sait pas résumer une page | QA02 1.3 (40), `431f1c6` | rapporté | [#37](https://github.com/NOxygen59/kyokasho/issues/37) | — | — |
| RET-023 | O06 | 2026-10-26 | Ergonomie | Boutons de la fenêtre OCR redondants (quatre états à clarifier) | QA02 1.3 (40), `431f1c6` ; correctif `d963011` | compilé iOS | [#38](https://github.com/NOxygen59/kyokasho/issues/38) | — (PR à ouvrir à la réouverture de GitHub) | bouton « − » et choix « Réduite en pastille » retirés (× masque) ; panneau resté réduit remis à sa dernière position au lancement (`StudyPanelModeMigration`, 3 tests) ; compilé iOS ; non testé iPad ; suppression de code : revue croisée requise |
| RET-024 | O08 | 2026-10-26 | Ergonomie | Choix du moteur OCR peu clair, Apple Vision d'office | QA02 1.3 (40), `431f1c6` | rapporté | [#39](https://github.com/NOxygen59/kyokasho/issues/39) | — | — |
| RET-025 | O09 | 2026-10-26 | Ergonomie | Moniteur de performances trop long | QA02 1.3 (40), `431f1c6` | rapporté | [#40](https://github.com/NOxygen59/kyokasho/issues/40) | — | — |
| RET-026 | O11 | 2026-10-26 | Ergonomie | Analyse : choix visible, annulation, critères, relance paramétrable | QA02 1.3 (40), `431f1c6` | rapporté | [#41](https://github.com/NOxygen59/kyokasho/issues/41) | — | — |
| RET-027 | O12 | 2026-10-26 | Ergonomie | Rendu expérimental de « couverture » à retirer | QA02 1.3 (40), `431f1c6` ; correctif `4ccc6cd` | compilé iOS | [#42](https://github.com/NOxygen59/kyokasho/issues/42) | — (PR à ouvrir à la réouverture de GitHub) | cadrage NOxygen59 du 28/10 : « Sombre intelligent » retiré (réglage basculé vers « Sombre », `PageToneMigration`, 2 tests), « Sépia nuit » ajouté ; compilé iOS ; non testé iPad ; suppression de code : revue croisée requise |
| RET-028 | O13 | 2026-10-26 | Bug (texte) | Aide des signets : étoile au lieu de marque-page | `claude/aide-signets-marque-page` `910975e`, tests Mac | compilé iOS | [#43](https://github.com/NOxygen59/kyokasho/issues/43) | — (PR à ouvrir à la réouverture de GitHub) | l'aide affiche le symbole `bookmark` du bouton « Signet » ; compilé iOS ; non testé iPad |
| RET-029 | P01 | 2026-10-26 | Conception | Fenêtres natives ou personnalisées | QA02 1.3 (40), `431f1c6` | rapporté | [#44](https://github.com/NOxygen59/kyokasho/issues/44) | — | — |
| RET-030 | P02 | 2026-10-26 | Fonction (IA) | Paramètres IA avancés, consignes, formules | QA02 1.3 (40), `431f1c6` | rapporté | [#45](https://github.com/NOxygen59/kyokasho/issues/45) | — | — |
| RET-031 | P03 | 2026-10-26 | Documentation | Chaîne OCR → zones → furigana → affichage | QA02 1.3 (40), `431f1c6` | rapporté | [#46](https://github.com/NOxygen59/kyokasho/issues/46) | — | — |
| RET-032 | P04 | 2026-10-26 | Fonction | Moniteur intégré partout, pastilles IA animées | QA02 1.3 (40), `431f1c6` | rapporté | [#47](https://github.com/NOxygen59/kyokasho/issues/47) | — | — |
| RET-033 | P05 | 2026-10-26 | Fonction | Historique des ajouts de pages | QA02 1.3 (40), `431f1c6` | rapporté | [#48](https://github.com/NOxygen59/kyokasho/issues/48) | — | — |
| RET-034 | P05 | 2026-10-26 | Conception (données) | Suppression de pages | QA02 1.3 (40), `431f1c6` | rapporté | [#49](https://github.com/NOxygen59/kyokasho/issues/49) | — | — |
| RET-035 | P06 | 2026-10-26 | Fonction | Dictionnaires téléchargeables, lexique design d'intérieur | QA02 1.3 (40), `431f1c6` | rapporté | [#50](https://github.com/NOxygen59/kyokasho/issues/50) | — | — |
| RET-036 | P07 | 2026-10-26 | Conception (données) | Sauvegarde cloud, restauration, import OCR | QA02 1.3 (40), `431f1c6` | rapporté | [#51](https://github.com/NOxygen59/kyokasho/issues/51) | — | — |
| RET-037 | P08 | 2026-10-26 | Fonction | Temps passé à la place de la progression | QA02 1.3 (40), `431f1c6` ; correctif `b2b1cc7` | compilé iOS | [#52](https://github.com/NOxygen59/kyokasho/issues/52) | — (PR à ouvrir à la réouverture de GitHub) | cadrage NOxygen59 du 28/10 : temps de lecture active (lecteur ouvert, app au premier plan), à partir de zéro, total dans `UserDefaults` ; `ReadingClock`, 4 tests ; compilé iOS ; non testé iPad |
| RET-038 | P09 | 2026-10-26 | Design | Nouvelle icône | QA02 1.3 (40), `431f1c6` | rapporté | [#53](https://github.com/NOxygen59/kyokasho/issues/53) | — | — |
| RET-039 | P10 | 2026-10-26 | Fonction | Catégorie livre / manuel | QA02 1.3 (40), `431f1c6` ; correctif `9f1e90f` | compilé iOS | [#54](https://github.com/NOxygen59/kyokasho/issues/54) | — (PR à ouvrir à la réouverture de GitHub) | cadrage NOxygen59 du 28/10 : question à chaque import, pastille sur l'accueil, choix dans « Ce document » ; migration `v5-document-category` (colonne facultative), 3 tests sur bases jetables + test de sauvegarde C1 adapté ; compilé iOS ; non testé iPad ; données : revue croisée requise |
| RET-040 | Pensées | 2026-10-26 | Conception | Version Mac (PORT-01) | QA02 1.3 (40), `431f1c6` | rapporté | [#55](https://github.com/NOxygen59/kyokasho/issues/55) | — | — |

### Correspondance complète O/P → registre

| Origine | RET | Issue | PR | Remarque |
|---|---|---|---|---|
| O01 | RET-007 | [#34](https://github.com/NOxygen59/kyokasho/issues/34) | [#10](https://github.com/NOxygen59/kyokasho/pull/10) (instrumentation) | cause inconnue |
| O02 | RET-005 | [#35](https://github.com/NOxygen59/kyokasho/issues/35) | — | indice, à préciser |
| O03 | RET-003 | — | [#9](https://github.com/NOxygen59/kyokasho/pull/9) | à tester iPad (1.3.1) |
| O04 | RET-022 | [#37](https://github.com/NOxygen59/kyokasho/issues/37) | — |  |
| O05 | RET-006 | — | [#10](https://github.com/NOxygen59/kyokasho/pull/10) | à tester iPad (1.3.1) |
| O06 | RET-023 | [#38](https://github.com/NOxygen59/kyokasho/issues/38) | — |  |
| O07 | RET-004 | [#36](https://github.com/NOxygen59/kyokasho/issues/36) | [#9](https://github.com/NOxygen59/kyokasho/pull/9) (instrumentation) | cause inconnue |
| O08 | RET-024 | [#39](https://github.com/NOxygen59/kyokasho/issues/39) | — |  |
| O09 | RET-025 | [#40](https://github.com/NOxygen59/kyokasho/issues/40) | — |  |
| O10 | RET-001 | — | [#8](https://github.com/NOxygen59/kyokasho/pull/8) | à tester iPad (1.3.1) |
| O11 | RET-026 | [#41](https://github.com/NOxygen59/kyokasho/issues/41) | — |  |
| O12 | RET-027 | [#42](https://github.com/NOxygen59/kyokasho/issues/42) | — |  |
| O13 | RET-028 | [#43](https://github.com/NOxygen59/kyokasho/issues/43) | — | petit correctif de texte |
| P01 | RET-029 | [#44](https://github.com/NOxygen59/kyokasho/issues/44) | — | conception |
| P02 | RET-030 | [#45](https://github.com/NOxygen59/kyokasho/issues/45) | — | lié à RET-022 |
| P03 | RET-031 | [#46](https://github.com/NOxygen59/kyokasho/issues/46) | — | documentation |
| P04 | RET-002 + RET-032 | [#47](https://github.com/NOxygen59/kyokasho/issues/47) | [#8](https://github.com/NOxygen59/kyokasho/pull/8) (accès au journal) | RET-002 à tester iPad ; le reste dans RET-032 |
| P05 | RET-033 + RET-034 | [#48](https://github.com/NOxygen59/kyokasho/issues/48), [#49](https://github.com/NOxygen59/kyokasho/issues/49) | — | suppression : conception seulement |
| P06 | RET-035 | [#50](https://github.com/NOxygen59/kyokasho/issues/50) | — | licences à vérifier |
| P07 | RET-036 | [#51](https://github.com/NOxygen59/kyokasho/issues/51) | — | conception seulement |
| P08 | RET-037 | [#52](https://github.com/NOxygen59/kyokasho/issues/52) | — |  |
| P09 | RET-038 | [#53](https://github.com/NOxygen59/kyokasho/issues/53) | — |  |
| P10 | RET-039 | [#54](https://github.com/NOxygen59/kyokasho/issues/54) | — |  |
| Note Mac | RET-040 | [#55](https://github.com/NOxygen59/kyokasho/issues/55) | — | conception seulement ; chantier PORT-01 |

### Recette du 27/10/2026 — candidate locale 1.3.2 (42)

Build **non publiée**, construite depuis le commit local `bfd4312` (= `main` `242be8f` + passage à 1.3.2 / build 42), `.tipa` SHA-256 `8276afe1fe819acdc423a76241016115eaa111987c96f01c565a0385885f8f6e`, iPad Pro M1, iOS 16.6.1, TrollStore ; doigt, Pencil, souris et clavier. Résultat général de NOxygen59 : **validée avec limites**.

- Installation et données : OK (version 1.3.2, démarrage, documents, notes, annotations, repères et cartes conservés, rien de dupliqué).
- RET-011 (palette Pencil) et RET-012 (modes par document) : **OK**, Issues #14 et #15 fermées.
- RET-010 (bulle Yomitan) : **OK** sur tous les points, y compris « changer de page avec la bulle ouverte » (précisé ensuite par NOxygen59) ; Issue #13 fermée.
- Régressions rapides : OK (RET-008 brouillon, RET-009 premier toucher, défilement, annotations, OCR, aucune anomalie évidente).
- Nouveaux problèmes : RET-041 et RET-042 ci-dessous, **ouverts et non résolus**.
- **Aucune release publiée** : la candidate n'existe que sur le Mac de NOxygen59 ; `main` reste en 1.3 (40).

| ID | Alias | Date | Type | Retour (résumé) | Build | État | Issue | PR | Preuve |
|---|---|---|---|---|---|---|---|---|---|
| RET-041 | — | 2026-10-27 | Bug (affichage) | La pastille « Apple Vision », lorsqu'elle est sélectionnée, semble recharger son libellé à chaque changement de page : elle se redimensionne pendant une fraction de seconde puis reprend sa taille (cause à confirmer) | 1.3.2 (42) locale, `bfd4312` | compilé iOS | [#60](https://github.com/NOxygen59/kyokasho/issues/60) | — (PR à ouvrir à la réouverture de GitHub) | observation iPad de NOxygen59 ; cause établie dans le code : au changement de page, `pageSettled` efface `ocrPage` puis le recharge du cache, la pastille disparaît et revient ; correctif `2483f86` (`OCRPillHold`, 4 tests) : le dernier moteur reste affiché 1 s ; compilé iOS ; non testé iPad |
| RET-042 | — | 2026-10-27 | Ergonomie | Survol avec Maj peu fiable quand le curseur bouge vite ; s'inspirer de Yomitan (GPL-3.0, licence à respecter) | 1.3.2 (42) locale, `bfd4312` ; correctif `969bd6a` | compilé iOS | [#61](https://github.com/NOxygen59/kyokasho/issues/61) | — (PR à ouvrir à la réouverture de GitHub) | cause établie dans le code : la fermeture différée (0,2 s) d'un mot quitté fermait la bulle du mot suivant ; génération par ouverture (`HoverBubbleGate`, 4 tests) et bulle gardée d'un mot à l'autre sans réapparition (couvre aussi la remarque de la recette 53) ; compilé iOS ; non testé iPad |

### Retours du 27/10/2026 — après la recette 1.3.2 (lot clos par les fusions #66, #68, #70, #72)

| ID | Alias | Date | Type | Retour (résumé) | Build | État | Issue | PR | Preuve |
|---|---|---|---|---|---|---|---|---|---|
| RET-043 | — | 2026-10-27 | Bug (navigation) | Pincement difficile et déplacement bloqué sur un axe en double page (mode lecture) ; cause mesurée : verrou de direction et pan à deux doigts du `PDFScrollView` de PDFKit | 1.3.2 (50) locale, `d1480fe` | confirmé iPad | [#63](https://github.com/NOxygen59/kyokasho/issues/63) (fermée) | [#68](https://github.com/NOxygen59/kyokasho/pull/68) (fusionnée) | candidates de diagnostic 2a à 2g (journaux iPad) ; 2d + 2g validées par NOxygen59 ; correctif `c7d20c8` compilé iOS ; recette 1.3.2 (50) : double page OK, page simple et mode écriture inchangés |
| RET-044 | — | 2026-10-27 | Bug (affichage) | La fiabilité de l'analyse du document affiche toujours 0,0 % ; cause démontrée (entier formaté avec %.1f) | 1.3.2 (50) locale, `d1480fe` | confirmé iPad | [#65](https://github.com/NOxygen59/kyokasho/issues/65) (fermée) | [#66](https://github.com/NOxygen59/kyokasho/pull/66) (fusionnée) | 3 tests + suite Swift 191 réussis, iOS générique ; recette NOxygen59 1.3.2 (50) OK |
| RET-045 | — | 2026-10-27 | Bug (performance) | « Voir le journal » met plus de 30 s à s'ouvrir quand le journal est long | `claude/journal-long-rapide` `f669707`, tests Mac | compilé iOS | [#67](https://github.com/NOxygen59/kyokasho/issues/67) | — (PR à ouvrir à la réouverture de GitHub) | seule la fin du journal (200 Ko, 1 000 lignes) est lue hors du fil principal et affichée dans une liste paresseuse ; `DiagnosticLogSnapshot.readTail`, 4 tests dont un journal synthétique de 2 Mo ; compilé iOS ; non testé iPad |
| RET-046 | — | 2026-10-27 | Ergonomie (animation) | Fermeture brusque de la fenêtre OCR intégrée ; cause établie : choix volontaire du 23/10 (`5efd2ca`, `.animation(nil, value: side)`), remplacé par une animation en deux temps sans redimensionner PDFKit à chaque image | 1.3.2 (51) locale, `d751205` | confirmé iPad | [#69](https://github.com/NOxygen59/kyokasho/issues/69) (fermée) | [#70](https://github.com/NOxygen59/kyokasho/pull/70) (fusionnée) | revue croisée Codex favorable ; recette NOxygen59 1.3.2 (51) : 9 tests OK |
| RET-047 | — | 2026-10-27 | Ergonomie | Bulle Yomitan de la fenêtre OCR : sources trop grosses, définitions sous le pli ; mode compact (mot, FR, définitions ; accents, fréquences, IPA, dictionnaires et étiquettes masqués) | 1.3.2 (52) locale, `91d4898` | confirmé iPad | [#71](https://github.com/NOxygen59/kyokasho/issues/71) (fermée) | [#72](https://github.com/NOxygen59/kyokasho/pull/72) (fusionnée) | 3 tests `CompactBubbleTests` ; recette NOxygen59 1.3.2 (52) : « c'est bon nickel » |

`main` après le lot : `6dac083`, identique à la candidate 1.3.2 (52) hors numéro de version (`project.yml`).

### Défaut trouvé par les tests PageShift du 27/10/2026 (cadrage #73, PR #75)

| ID | Alias | Date | Type | Retour (résumé) | Build | État | Issue | PR | Preuve |
|---|---|---|---|---|---|---|---|---|---|
| RET-048 | — | 2026-10-27 | Bug (données, PageShift) | Un rapport d'analyse dont une page est hors du document est décalé sans contrôle ; l'ajout de pages devrait s'arrêter comme pour les brouillons et les lectures IA | `main` `8b89b93`, tests Mac | compilé iOS | [#74](https://github.com/NOxygen59/kyokasho/issues/74) (fermée sur preuve Mac, décision de NOxygen59) | [#77](https://github.com/NOxygen59/kyokasho/pull/77) (fusionnée ; tests : [#75](https://github.com/NOxygen59/kyokasho/pull/75), fusionnée) | corrigé et testé sur Mac, ASan réussi, compilé iOS, non testé iPad ; garde `116431e`, test de régression `testS7…` |

### Proposition du 28/10/2026 — animation du sélecteur de pages

| ID | Alias | Date | Type | Retour (résumé) | Build | État | Issue | PR | Preuve |
|---|---|---|---|---|---|---|---|---|---|
| RET-049 | — | 2026-10-28 | Ergonomie (animation) | Animer l’apparition et la disparition de la vue de sélection des pages, qui apparaît actuellement sans transition ; préserver la page, le défilement des miniatures et la stabilité du PDF, avec Réduire les animations et iOS 16.6.1 | 1.3.2 (59) et (60) locales, `4066b43` | confirmé iPad | [#79](https://github.com/NOxygen59/kyokasho/issues/79) | [#86](https://github.com/NOxygen59/kyokasho/pull/86) | retour direct de NOxygen59 ; correctif `1f2b88e`, revue Codex favorable ; recette NOxygen59 1.3.2 (59) : A1–A10 et A12–A14 OK, A11 KO (portrait, panneau d'étude intégré : la bande passait dessous), amélioration demandée en A2 (surlignage des pages visibles) ; corrections A2 et A11 dans `4066b43` : compilé iOS, suite Swift 230 (7 ignorés), 5 tests `FilmstripLayoutTests` ; recette NOxygen59 1.3.2 (60) : A2.1–A2.5, A11.1–A11.5 et R1–R3 OK |

### Bug du 28/10/2026 — navigation au clavier

| ID | Alias | Date | Type | Retour (résumé) | Build | État | Issue | PR | Preuve |
|---|---|---|---|---|---|---|---|---|---|
| RET-050 | — | 2026-10-28 | Bug (navigation clavier) | Les flèches gauche et droite ciblent désormais les champs de saisie au lieu de changer de page lorsque l’utilisateur ne cherche pas à modifier un champ | 1.3.2 (59) et (60) locales, `5200a3c` | confirmé iPad | [#81](https://github.com/NOxygen59/kyokasho/issues/81) | [#85](https://github.com/NOxygen59/kyokasho/pull/85) | retour direct de NOxygen59 ; cause : `keyboardShortcut` de SwiftUI perdait face au focus clavier d'iPadOS, remplacé par des `UIKeyCommand` prioritaires retirés pendant la saisie et côté Web ; compilé iOS ; recette NOxygen59 1.3.2 (59) B1–B8 et C1–C6 OK, 1.3.2 (60) R2–R3 OK ; lié à la demande de navigation clavier [#18](https://github.com/NOxygen59/kyokasho/issues/18) |

### Demande du 28/10/2026 — recette 1.3.2 (59), point B4

| ID | Alias | Date | Type | Retour (résumé) | Build | État | Issue | PR | Preuve |
|---|---|---|---|---|---|---|---|---|---|
| RET-051 | — | 2026-10-28 | Ergonomie (notes) | Dans les notes, afficher un petit avertissement pour chaque brouillon non ajouté, avec la page concernée, jusqu'à l'appui sur le bouton qui ajoute réellement la note | `claude/notes-brouillons-avertissement` `8f7bcc8`, tests Mac | compilé iOS | [#87](https://github.com/NOxygen59/kyokasho/issues/87) | [#88](https://github.com/NOxygen59/kyokasho/pull/88) (brouillon) | demande de NOxygen59 pendant la recette 1.3.2 (59), point B4 ; compilé iOS, suite Swift 232 (7 ignorés), 2 tests `NoteDraftStoreTests` ; non testé iPad |

### Recette du 03/11/2026 — candidate locale 1.3.2 (72)

Fiche et rapport de plantage hors dépôt : `recettes/RECETTE-IPAD-1.3.2-72.md`, `recettes/CRASH-1.3.2-72-2026-11-02.txt`.

| ID | Alias | Date | Type | Retour (résumé) | Build | État | Issue | PR | Preuve |
|---|---|---|---|---|---|---|---|---|---|
| RET-060 | — | 2026-11-03 | Bug (plantage, orientation) | L'app plante en appliquant une orientation différente de 0°. Cause probable : `PDFPage.rotation` modifié hors du fil principal (`_AssertAutoLayoutOnAllowedThreadsOnly`). Les furigana sont aussi mal placés sur la page tournée | 1.3.2 (72) | confirmé iPad | — | — | candidate locale 1.3.2 (75), recette du 03/11/2026 |
| RET-061 | — | 2026-11-03 | Bug (zones OCR) | À l'envers, les zones OCR restent celles de la page à l'endroit. Mémoires de l'ancienne orientation vidées ; cette cause n'explique pas forcément le cas suivi d'un plantage | 1.3.2 (72) | confirmé iPad | — | — | candidate locale 1.3.2 (75), recette du 03/11/2026 |
| RET-062 | — | 2026-11-03 | Ergonomie (orientation) | Afficher dès l'analyse l'alerte qui empêche de tourner le document, sans attendre l'essai de rotation | 1.3.2 (72) | confirmé iPad | — | — | candidate locale 1.3.2 (75), recette du 03/11/2026 |
| RET-063 | — | 2026-11-03 | Bug à qualifier (gestes) | En double page dézoomée, le balayage du trackpad ne change pas de page. Régression non établie | 1.3.2 (72) | confirmé iPad | — | — | candidate locale 1.3.2 (75), essais 6.1 et 6.2 |
| RET-064 | — | 2026-11-03 | Bug (furigana) | Sur une page orientée à gauche ou à droite, les furigana s'affichent en longueur au lieu de suivre la ligne | 1.3.2 (75) | corrigé localement, à recetter | — | — | `claude/rotation-crash-ocr`, candidate locale 1.3.2 (76) ; aucune preuve iPad |

Les notes locales de `patchs-en-attente` emploient déjà RET-052, 053, 056 et 057 sur des branches non publiées : numérotation reprise à RET-060.

### Recette du 13/12/2026 — 1.7.0 (131)

17 points sur 17 réussis. Remarques codées sur `claude/retours-1.7.0`, à recetter :

| ID | Type | Retour (résumé) |
|---|---|---|
| RET-065 | Ergonomie (export) | Taper le numéro de page au lieu d'appuyer sur + et − |
| RET-066 | Bug (chat) | Défilement saccadé pendant une longue réflexion |
| RET-067 | Bug (chat) | Réponse coupée après une longue réflexion, sans avis |
| RET-068 | Fonction (chat) | Choisir la réflexion avant d'envoyer |
| RET-069 | Bug (chat) | « Relancer la réponse » gris quand il n'y a que la réflexion |
| RET-070 | Ergonomie (conversations) | Couvertures de l'accueil ; liste dans l'app, plus en feuille iOS |
| RET-071 | Bug (boucles) | Pendant une relance, un livre pouvait s'ouvrir et la fenêtre disparaissait |
| RET-072 | Fonction (boucles) | Fiabilité liée aux boucles, historique, date de la dernière vérification |
| RET-073 | Ergonomie (boucles) | Résultat gardé, plus de recherche à chaque ouverture |
| RET-074 | Fonction (boucles) | Écarter une page signalée à tort, et pouvoir la remettre |

Prochain identifiant libre : **RET-075**.
