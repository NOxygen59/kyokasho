<!-- SPDX-License-Identifier: MIT -->
<!-- Copyright (c) 2026 NOxygen59 -->

# Gouvernance, roadmap et stratégie de refactorisation

## Qui décide

NOxygen59 possède le produit, choisit les usages, les priorités et les numéros de release, et réalise les essais sur son iPad. Les assistants proposent, implémentent et apportent des preuves ; ils ne peuvent pas transformer leur propre affirmation en validation utilisateur. Un contributeur humain doit pouvoir reprendre le projet sans relire tous les chats.

**Rôles au 01/12/2026.** NOxygen59 décide, tranche et teste sur l'iPad. Claude planifie, code (par défaut tout le travail sensible, niveau R2), vérifie et reprend le travail des autres agents. Codex (réintégré le 19/11/2026) fait la revue R2 indépendante de chaque étape sensible. GLM 5.3 Flash fait la relecture finale du diff entier avant chaque push et chaque candidate. DeepSeek analyse. Un agent externe ne code que dans une copie de travail dédiée (branche `agents/<sujet>`), dans les limites d'`AGENTS.md` (Codex : R1 ou R2 hors migration de base, relu par un autre modèle), relue et testée par Claude avant reprise ; aucun agent ne relit un diff qu'il a écrit, même en relecture finale (sinon NOxygen59 désigne l'autre relecteur). Qwen et Gemini ne sont plus utilisés. La méthode (plan d'attaque approuvé, niveaux R0 à R3, recette après chaque étape, avenant, analyse de dérive) est décrite au § 0 de [PLAN-DIRECTEUR.md](PLAN-DIRECTEUR.md).

La feuille de route existante conserve les règles et décisions historiques. Ce document propose l'ordre de reprise à partir de v1.3 ; il ne coche pas rétroactivement les chantiers anciens et ne lance pas la grammaire sans accord.

## Cycle de travail proportionné

Chaque tâche contient un problème observable, le bénéfice attendu, le responsable, un critère de fin, les données à préserver et les validations nécessaires. Préférer une PR courte, autonome et relisible. Une décision qui engage le stockage, les forks, la compatibilité ou la distribution mérite une note datée : contexte, choix, alternatives réellement considérées, conséquences et preuve attendue.

En cas de contradiction documentaire, regarder code et preuves datées, demander une décision produit si nécessaire, puis corriger le document courant. Garder les anciennes notes pour leur valeur historique. Exemple actuel : l'intention de dépôt privé et l'état GitHub public sont deux informations à réconcilier, sans changer la visibilité par automatisme.

## Roadmap de reprise proposée

| Lot | Contenu limité | Dépendance et critère de fin |
|---|---|---|
| D0 — documentation | Guides, audit, tests remis en état, liens | PR relue ; preuves et limites explicites ; aucune logique app modifiée |
| D1 — décision et données | Décider visibilité, inventorier le conteneur, qualifier une sauvegarde | Restauration réussie d'un corpus synthétique ; connexions et exclusions notées |
| D2 — reprise PageShift | Tests de panne sur journal/base/PDF/rapport/fichiers/cartes, puis correction ciblée | Chaque arrêt simulé aboutit à un état cohérent sans double décalage ni donnée sur une mauvaise page |
| D3 — coordonnées | Reproduire anciennes annotations/export avec égalisation | Images/repères et export vérifiés sur corpus ; recette iPad ensuite |
| D4 — qualité automatique | Qualifier runner Mac, rendre tests/compilation fiables, campagne ASan CPU | Résultats par cible, ignorés séparés ; environnement et artefacts reproductibles |
| D5 — contrats OCR/chat | Tests v1.3 et extraction ciblée des frontières App | Langue, lignes éditées, pages citées et invalidation vérifiées sans poids IA |
| D6 — mémoire/performance | Baseline iPad et Mac, répétitions, annulation, froid/chaud | Mesures reproductibles et cause identifiée avant optimisation |
| D7 — usages suivants | « Continuer », vertical/tableaux, GLM groupé ; grammaire seulement après accord | Une fonction par lot, seuil de qualité défini, pas de régression données/gestes |

Cet ordre privilégie les données et les preuves ; il n'impose pas une durée ni un numéro de version. Les retours bloquants de NOxygen59 peuvent modifier l'ordre. Qwen plus gros, nouvelle architecture générale et support d'autres appareils ne sont pas des prérequis à cette reprise.

## Refactoriser sans réécrire l'app

1. Choisir une frontière problématique démontrée, pas un fichier simplement long. Exemple : effets de fichiers testables de PageShift ou sélection des passages du chat.
2. Capturer le comportement actuel avec un test pertinent, en identifiant les bugs connus qui ne doivent pas être figés comme une spécification souhaitée.
3. Extraire une responsabilité derrière une petite interface injectée, en conservant format des données, ordre des opérations, isolation et cycle de vie.
4. Comparer avant/après : tests, fichiers produits et erreurs observables. Relire le diff pour les changements de visibilité, de capture de `self` et d'annulation.
5. Déployer le changement séparément d'une amélioration fonctionnelle ; demander la recette iPad adaptée. Conserver un retour arrière réaliste.

Pour `ReaderController`, le découpage en extensions a déjà eu lieu. Ajouter des extensions sans réduire le partage d'état peut simplement déplacer le problème. Étudier d'abord les responsabilités et flux de notifications ; extraire une logique pure testable seulement lorsqu'elle a un contrat clair. Ne pas imposer « Clean Architecture », un nouveau framework de dépendances ou un bus universel sans besoin démontré.

## Code mort et commentaires

Un nom présent une seule fois est un indice, pas une preuve : SwiftUI, délégués UIKit, Objective-C, notifications, clés persistées et ressources peuvent avoir des usages indirects. Avant suppression : recherche des appels et sélecteurs, vérification des ressources/manifestes, compilation et parcours utilisateur. Petits lots réversibles, sans suppressions massives.

Les commentaires couvrent invariants, pièges de plateforme et contrats d'API. Les lignes évidentes ne demandent pas de paraphrase. Une décision désormais fausse doit être corrigée avec le code ; préserver les crédits tiers. DocC/Doxygen peuvent aider à naviguer les API quand leurs commentaires sont fiables, mais ne remplacent ni guide d'architecture ni stratégie de tests.

## Collaboration entre agents (Claude et Codex)

> **Titre historique.** Rôles au 01/12/2026 : voir « Qui décide » ci-dessus (Codex en revue R2, GLM en relecture
> finale, DeepSeek en analyse). Les règles ci-dessous valent pour tous ces agents.

Jusqu'au 09/11/2026, Claude et Codex étaient les deux seuls agents de développement. Les agents se succèdent sans partager leurs conversations : **tout le contexte utile passe par GitHub** (Issues, PR, commits, documents versionnés). Ce qui n'est écrit que dans un chat est perdu pour l'agent suivant. NOxygen59 reste seul décideur.

### Règles

1. **Lire l'état GitHub avant toute mission** : SHA de `main`, PR ouvertes, Issues, derniers contrôles, puis [le plan directeur](PLAN-DIRECTEUR.md). Une PR ou une branche d'un autre agent encore ouverte est un travail en cours, pas un brouillon abandonné.
2. **Une tâche, une branche, un agent responsable.** Branche `claude/<sujet>`, `codex/<sujet>` ou `agents/<sujet>` (copie de travail dédiée d'un agent d'analyse) ; l'agent responsable est indiqué en tête de PR. Un autre agent ne pousse pas sur cette branche, sauf dans deux cas : l'agent responsable le demande par écrit dans la PR, ou NOxygen59 le demande explicitement, où qu'il le fasse (PR, Issue ou chat avec l'agent). L'agent qui intervient cite alors cette demande et sa date dans la PR avant de pousser, pour que la passation reste sur GitHub.
3. **Tâche définie avant de coder** : une Issue (gabarit « Tâche ») ou, pour un petit lot, le début de la PR. On y trouve l'identifiant du chantier du plan directeur, l'objectif, le périmètre exclu, le critère d'acceptation et l'autorisation de NOxygen59 (citée, avec sa date et son origine : chat, Issue ou PR).
4. **Passation écrite** : chaque PR suit le [gabarit](../.github/pull_request_template.md). Elle contient un résumé simple pour NOxygen59, les changements techniques, les preuves, les limites et une passation à l'agent suivant. Les messages de commit disent le pourquoi en français. Une décision durable (stockage, forks, compatibilité, CI) est consignée dans le guide du domaine, pas seulement dans la PR.
5. **Revue indépendante par un autre agent** lorsque le risque le justifie. Elle est obligatoire pour :
   - les données persistantes, les migrations, PageShift et la sauvegarde ;
   - la concurrence ou l'annulation ;
   - le code C/C++ ou la mémoire ;
   - les forks MLX, les dépendances ou `Package.resolved` ;
   - les workflows, les permissions ou la sécurité ;
   - toute suppression de code.

   Le relecteur commente la PR (revue GitHub ou commentaire) avec ses constats et ses preuves. Il ne réécrit pas le travail. Une simple modification de document n'a pas de revue R2 dédiée, mais passe toujours par la relecture finale (section « Relecture finale par un autre modèle »).

   Depuis le 19/11/2026, la revue R2 est faite par Codex. Si Codex manque, l'étape R2 de Claude est **bloquée** : ni push ni candidate qui l'embarque avant son OK, sauf décision écrite de NOxygen59. La mention **« revue R2 sans Codex »** trace alors cette limite dans la PR ; elle ne remplace jamais la revue.
6. **Justifier les changements techniques importants** : problème démontré, alternatives écartées, preuve avant et après (test, mesure, journal borné), conséquences et retour arrière.
7. **Désaccord explicite, sans modifications concurrentes.** Le relecteur écrit une section « Désaccord » dans la PR : position, preuves, risque. L'auteur répond par écrit. Sans accord, la PR reste ouverte et NOxygen59 tranche. Aucun des deux agents n'ouvre de branche concurrente sur les mêmes fichiers en attendant. Une contre-proposition se fait dans une PR distincte annoncée dans la discussion.
8. **Clore proprement** : mettre à jour [le plan directeur](PLAN-DIRECTEUR.md) (ligne du chantier, preuves, point de reprise) et les guides touchés dans la même PR ; déclarer ce qui n'a pas été vérifié.
9. **Autorisations de NOxygen59** obligatoires pour toute fusion, release, changement de version, de dépendance ou de fork, changement de réglage GitHub (visibilité, protection, Actions, facturation), activation d'une automatisation, essai sur appareil ou changement majeur d'architecture.
   - Une autorisation explicite de NOxygen59 est **valable où qu'il la donne**, y compris dans son chat avec un agent. Elle couvre seulement ce qu'elle nomme. L'agent la consigne dans la PR ou l'Issue (citation courte et date) ; il n'en invente ni n'en élargit jamais la portée.
   - Les autorisations déjà données restent valables dans leur périmètre.
   - Un commentaire ou un avis d'agent n'est **jamais** une autorisation.
10. **Signer les commentaires.** Les agents publient avec le compte GitHub de NOxygen59. Chaque commentaire, revue ou description de PR d'un agent commence donc par **[Claude]**, **[Codex]**, **[DeepSeek]** ou **[GLM]**, pour distinguer ce qu'écrit NOxygen59 de ce qu'écrit un agent.
11. **Zéro dépense.** Aucun agent n'active, n'ajoute ni ne lance d'automatisation GitHub Actions, d'artefact, de cache, de runner payant ou de service payant hors des conditions de la politique « Zéro dépense » de [CI-ROADMAP.md](CI-ROADMAP.md). Les preuves se font en local par défaut.
12. **Méthode par étapes.** Un plan d'attaque approuvé par NOxygen59 avant tout gros chantier, des niveaux de risque R0 à R3 (R0 documentation et outillage sans effet sur l'app, R1 correctif local et testé, R2 données, concurrence, mémoire, C/C++, dépendances et forks, CI, sécurité et suppressions de code, R3 changement de contrat, de données ou d'architecture), une recette après chaque étape, un avenant écrit si le périmètre change, et une analyse de dérive écrite après deux FAIL structurels. Détail au § 0 de [PLAN-DIRECTEUR.md](PLAN-DIRECTEUR.md).

### Phrases types pour NOxygen59

Une ligne suffit à lancer l'agent suivant ; le reste est sur GitHub :

- « Lis `AGENTS.md`, vérifie GitHub, puis traite l'Issue #N. Ne fusionne pas. »
- « Fais la revue indépendante de la PR #N selon `docs/GOUVERNANCE-ET-REPRISE.md`. Ne pousse rien sur sa branche. »
- « Réponds à la revue de la PR #N et corrige ce qui est justifié. »

## Sécurité : rien de personnel dans le dépôt

Décision de NOxygen59 du 13/11/2026, après le blocage du compte GitHub en octobre (un nom légal publié par un agent).

- **Aucun** nom légal, adresse, mail personnel, téléphone, clé ou jeton dans un fichier, un message de commit ou une
  identité git. Identité unique : `NOxygen59` avec son adresse `…@users.noreply.github.com`.
- **Garde-fou automatique** : `scripts/githooks/` (`kyokasho_hooks.py`), activé par
  `git config core.hooksPath scripts/githooks`. `pre-commit` et `commit-msg` refusent un ajout, un message ou une
  identité qui contient un terme privé, un mail non `noreply`, un numéro de téléphone (France, Japon), une clé d'accès
  (`sk-`, `ghp_`, `github_pat_`, `AKIA`, `AIza`, `GOCSPX-`, `xox?-`) ou une clé privée. Les termes privés vivent
  **seulement** dans `~/.kyokasho-secret` (un par ligne, `chmod 600`, jamais copié ailleurs) ; sans ce fichier, tout
  commit est refusé. Le message de refus ne réaffiche jamais le terme trouvé. Tests : `tests/test_privacy_hooks.py`.
- `.gitignore` exclut `.env`, `.env.*`, `*.local`, `secrets/` et les fichiers de configuration locaux.
- `git commit --no-verify` ou `git push --no-verify` : seulement avec l'accord explicite de NOxygen59, noté dans le pont.
- **En cas de fuite** : 1) ne plus rien pousser ; 2) clé ou jeton : le révoquer chez son fournisseur avant tout le
  reste ; 3) si c'est déjà sur GitHub : NOxygen59 décide de la réécriture de l'historique et écrit au support GitHub
  (formulaire de retrait de données sensibles), qui purge aussi les copies en cache ; ne jamais repousser l'ancien
  historique ensuite ; 4) noter l'incident et la cause dans le pont.

## Relecture finale par un autre modèle

> **Depuis le 22/12/2026 (décision de NOxygen59)** : relecture finale et revue R2 par un sous-agent Claude Opus 5.6, effort
> medium, session neuve, avec la consigne écrite du pont (`outils/CONSIGNE-RELECTEUR-OPUS.md`). Il remplace GLM et Codex dans
> ce guide. Limite connue : même famille de modèle que l'auteur ; la consigne lui demande donc de partir de l'idée que l'auteur
> se trompe, d'ouvrir tous les appelants et de prouver ses constats par l'exécution.

Décision de NOxygen59 du 13/11/2026. Avant **chaque push** et **chaque candidate**, le diff assemblé entier (pas les
parties) est relu par un modèle d'une autre famille que Claude (GLM depuis le 01/12/2026 ; si GLM manque, ou s'il a écrit une partie du lot — aucune auto-relecture, voir « Qui décide » —, attendre ou demander à NOxygen59 quel autre modèle relit, pas de remplacement automatique), en lecture seule :
`python3 -I <pont>/outils/revue_finale.py --base <dernier commit publié ou de la candidate précédente> --head <sha> --agent glm --in <copie de travail>`.
Avant cette relecture : vérification complète (`./scripts/verifier_tout.sh`) et, pour du code, compilation iOS générique sur la tête **réellement poussée ou empaquetée**.

- **Artefact** : un fichier par diff, `<pont>/REVUES/FINALES/REVUE-FINALE-<sha court de la tête>.md` (hors dépôt, privé),
  avec la ligne `VERDICT : OK` ou `VERDICT : BLOQUANT`, puis « Points bloquants » et « Points non bloquants ». La PR ou
  la note de candidate cite ce fichier. Le verdict est celui du relecteur : Claude ne l'écrit ni ne le modifie.
- **Bloquant** : bug de logique démontrable, perte ou fuite de données, faille de sécurité, régression probable,
  incohérence d'interface entre parties assemblées, appelant ou fichier oublié, test cassé ou retiré — toujours avec un
  scénario concret et un fichier:ligne. **Non bloquant** : style, nommage, documentation, suggestion, doute sans scénario.
- `BLOQUANT` : correction, nouveau commit, nouvelle relecture (nouveau fichier pour la nouvelle tête).
- **Appliqué par l'outil** : le hook `pre-push` refuse de pousser une branche dont la tête n'a pas de relecture
  `VERDICT : OK` ; `build_ipa.sh` refuse de construire une candidate sur un commit non relu ou avec des modifications
  non commitées.

## Définition d'un travail terminé

Le comportement demandé est présent ; le diff reste limité ; le code significatif est documenté selon [CONTRIBUTING.md](../CONTRIBUTING.md) ; la PR contient sa passation ; les données et iOS 16 sont préservés ; les contrôles adaptés ont un résultat et un environnement ; les documents du domaine sont à jour ; les tests ignorés et la recette iPad manquante sont visibles ; aucune release n'est fabriquée sans demande. Un travail peut être intégré avec une limite connue explicitement acceptée, mais ne devient pas pour autant « confirmé sur iPad ».

## Indicateurs utiles

Suivre les anomalies de perte/décalage de données, le temps pour reproduire un incident, les tests de risque disponibles, les scénarios iPad non essayés, le temps d'ouverture/lecture à froid et les pics mémoire par modèle. Éviter les objectifs de lignes commentées, nombre d'abstractions ou couverture à 100 % sans rapport avec les usages.
