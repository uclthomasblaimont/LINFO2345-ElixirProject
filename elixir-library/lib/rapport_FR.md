# LINFO2345 – Langages et algorithmes pour applications distribuées
**UCLouvain, 11 décembre 2026**

# Projet : une blockchain à preuve de travail en Elixir

Thomas Blaimont ⋄ 31062100
Théo Cheffert ⋄ 25882000

**Environnement expérimental.** Les expériences ont été réalisées sur deux ordinateurs personnels : celui de Théo (Intel Core i7-8750H @ 2,20 GHz, 16 Go de RAM) pour les extensions Gossip tuning et FIFO, et celui de Thomas (AMD Ryzen 7 5825U, 16 Go de RAM) pour l'évaluation obligatoire et l'extension byzantine. Pour chaque run, tous les nœuds ont été émulés sur une seule machine. Les comparaisons entre FIFO et non-FIFO ont été faites sur la même machine.

---

## 1. Introduction

Dans ce projet, nous avons implémenté une blockchain à preuve de travail (PoW), basée sur des comptes, en Elixir, à l'aide de la librairie d'émulation réseau fournie pendant les séances pratiques.

Notre implémentation suit les algorithmes présentés au cours, avec une attention particulière à la gestion des transactions, à la réconciliation des forks, au minage non bloquant et à la diffusion par gossip.

En plus de l'implémentation obligatoire, nous avons développé trois extensions : réglage et évaluation du gossip (⋆), transactions FIFO (⋆) et émulation de nœuds byzantins (⋆⋆⋆).

Ce rapport présente nos choix d'implémentation, les problèmes rencontrés pendant le développement et l'évaluation expérimentale de notre blockchain dans différentes conditions réseau.

---

## 2. Architecture et choix de conception

Pour l'architecture et la conception de notre projet, nous nous sommes basés sur les différentes slides du cours. Cela vaut à la fois pour la partie « algorithme de gossip » et pour l'implémentation de la « blockchain » en général. Nous les avons implémentées séparément, en particulier pour le composant Core. Voici un schéma de notre architecture.

*Figure 1 : Architecture du Core* (schéma : Master/Config → ExperimentController via `Run/6` ; pour chaque pair node-i et node-j : Driver, Client et Core ; messages Start-Go-Stop et Started-Stopped entre le contrôleur et les Drivers ; `init`, `start_mining`, `get_final` et `Final` entre Driver et Core ; `Start-Stop` entre Driver et Client ; `Submit Transaction` du Client au Core ; Gossip (transactions, blocs…) entre les pairs via `DistributionEmulator.send_m/2` (latence, pertes, crash) ; module Logging qui crée les logs.)

Pour implémenter notre architecture, nous nous sommes appuyés sur le schéma de l'énoncé. Pour lancer les expériences ou la blockchain, le Master appelle une fonction « run », qui est confiée à la librairie Controller. Cet appel contient différents paramètres que nous ajustons selon l'expérience : le nombre de nœuds, le code du core, le code du driver, les options, la durée et la configuration. À partir de là, la librairie s'occupe de tout. Le Controller crée les N nœuds pairs. Comme on le voit sur le schéma, chaque nœud a son propre Driver, son Client et son Core. Une fois que le Controller a envoyé « start » à chaque Driver, il attend une réponse des drivers confirmant qu'ils sont TOUS prêts (started). Si tout le monde est prêt, le Controller envoie l'instruction de travail `{:blockchain_go, core_pids, config}` à chaque Driver.

Le driver transmet à son core toutes les informations dont il a besoin : le bloc genesis, la liste des voisins, la difficulté, le fanout, le HTL, etc. Le driver envoie le message « start_mining » au core. Le core donne le feu vert pour commencer à miner une fois le nœud initialisé à 100 %. Le driver lance le client de son nœud. À partir de ce moment, les transactions commencent à arriver.

Le client envoie régulièrement des messages de soumission de transaction à son core : `{:submit_transaction, tx}`. L'information circule par gossip grâce à la fonction « send_m » ; le gossip se propage entre les différents voisins. Nous l'expliquons en détail dans la section Core.

À la fin du « running_time », la librairie envoie la commande « stop » à chaque driver ; le driver arrête d'abord le client, pour qu'aucune nouvelle transaction n'entre dans l'état final. Le driver demande ensuite au core son état final via la fonction « get_final ». Enfin, le driver termine son core et renvoie le résultat à la librairie. Tous les drivers doivent répondre pour que le master reprenne la main.

### 2.1 Master – Driver

Le master contrôle l'expérience. Chaque nœud est composé de deux processus liés : le Core et le Driver.

#### 2.1.1 Master

Le master ne participe pas lui-même à la blockchain. Sa fonction `start()` prend en paramètres le nombre de nœuds, les options de la librairie et les paramètres de la blockchain (ce sont souvent des valeurs par défaut, mais elles peuvent varier selon l'expérience). C'est dans le master qu'est définie la configuration initiale de la blockchain. Tous les nœuds reçoivent la même configuration : ils partent donc du même bloc genesis et appliquent les mêmes règles. Pour démarrer l'expérience, le master appelle `ExperimentController.run` de la librairie. Celui-ci crée les nœuds et envoie à chaque driver le message `{:blockchain_go, core_pids, config}`. À la fin de l'expérience, le master récupère l'état final de chaque nœud et le nombre de nœuds qui ont crashé.

#### 2.1.2 Driver

Le driver signale au master qu'il est prêt, puis attend le message `{:blockchain_go, core_pids, config}`. Il en extrait les éléments utiles au core : le bloc genesis, la cible de difficulté, la taille maximale des blocs, les paramètres du gossip, le délai de minage et la liste des pairs.

Il envoie le message d'initialisation au core, puis lui demande de commencer à miner.

En même temps, le driver lance le client, qui soumet des transactions au core à intervalles réguliers. C'est ce qui alimente le flux de transactions de l'expérience. Quand le master envoie le message `{:stop, master}`, le driver arrête le client, puis arrête le minage. Il demande ensuite au core son état final.

### 2.2 Client

Chaque nœud a un processus client dédié, lancé par son Driver, qui génère la charge de transactions. Par défaut, chaque client soumet une transaction d'un jeton toutes les 200 ms vers un compte choisi au hasard (sauf sa propre adresse). Le montant et l'intervalle sont tous deux configurables.

Le client garde sa paire de clés et un compteur de nonce qui commence à 1. Il crée des transactions signées avec `Transaction.new/5` et les soumet à son Core local avec le message `{:submit_transaction, tx}`, via `send/2`. Il n'attend pas de confirmation et ne vérifie pas le solde actuel, car la validation des transactions est assurée par le Core et le World State.

La génération des transactions repose sur un bloc `receive` avec une clause `after`, ce qui permet au client de rester réactif aux messages d'arrêt. Le client est lié à son Driver et surveille son Core. À la fin d'une expérience, le Driver attend que le client se termine avant de demander l'état final.

Cette séparation (génération de la charge / validation des transactions) nous permet de changer la charge de transactions sans modifier le protocole de la blockchain.

### 2.3 Core

Le Core est le processus principal du protocole de chaque nœud. Il coordonne l'arbre de blocs, le mempool, la map des transactions différées, l'historique du gossip et le job de minage en cours. Au lieu de donner à chacune de ces structures de données son propre processus, nous les gardons ensemble dans l'état du Core. Les modules correspondants implémentent les opérations sur ces structures, tandis que le Core décide quand elles doivent être effectuées.

Après avoir reçu sa configuration du Driver, le Core initialise son état et programme le premier échange d'anti-entropy. Il entre ensuite dans une boucle `receive` récursive. Chaque message traité produit un état mis à jour, qui est passé à l'itération suivante. Cela sérialise les mises à jour de l'état local de la blockchain et évite les modifications concurrentes du mempool et de l'arbre de blocs.

*Figure 2 : Architecture principale de la blockchain*

**Traitement des transactions.** Une transaction peut être soumise par le Client local ou reçue d'un autre nœud par gossip. Les deux cas utilisent le même gestionnaire de transactions. Le Core vérifie son format, vérifie que son hash n'est pas déjà connu du Gossip, et tente de l'ajouter au mempool par rapport à l'état du monde actuel. Seules les transactions acceptées sont enregistrées dans l'historique du gossip et propagées. Une transaction locale lance une nouvelle rumeur, tandis qu'une transaction distante est relayée selon son HTL restant.

**Traitement des blocs.** Les blocs trouvés par le mineur local et les blocs reçus d'autres nœuds suivent le même chemin de validation. Le Core appelle `Chain.add_block/2`, qui vérifie le bloc par rapport à son parent et aux règles du protocole. Les blocs invalides sont écartés sans être propagés. Un bloc valide est stocké et propagé, même s'il appartient à une branche secondaire.

Si le bloc change le tip de la chaîne principale, le Core réconcilie le mempool et les transactions différées avec le nouvel état du monde, comme décrit à la section 2.3.3. Il relance ensuite le minage sur le nouveau tip. Si un bloc valide prolonge seulement une branche secondaire sans changer la chaîne principale, le job de minage en cours n'est pas modifié.

*Figure 3 : Traitement des blocs dans le Core.* (Bloc reçu par gossip ou résultat du minage local (référence du job en cours) → validation et insertion avec `Chain.add_block/2` → invalide : rejet du bloc ; valide : mise à jour de l'arbre et préparation des messages de gossip → nouveau tip de la chaîne principale : réconciliation du mempool, puis relance du minage si activé ; branche latérale : on garde le job en cours → envoi des messages de gossip.) Un bloc valide est propagé même s'il ne change pas la chaîne principale. Dans le gestionnaire de blocs, un nouveau tip de la chaîne principale déclenche la réconciliation du mempool et la relance du minage.

**Minage non bloquant.** La preuve de travail peut demander de nombreux essais avant de trouver un nonce valide. Faire cette recherche dans le Core retarderait le traitement des transactions, des blocs et des messages de gossip entrants, et ce n'est pas ce que nous voulons. Pour que le Core reste réactif, nous exécutons donc la boucle de minage dans un processus séparé.

Le Core choisit des transactions dans le mempool, construit un candidat sur le tip actuel de la chaîne principale et appelle `Mining.start/4`. Le mineur attend le délai configuré avant chaque essai de hash, augmente le nonce après un essai raté et envoie un message au Core quand il trouve un bloc valide. Quand un tel bloc est trouvé, le mineur envoie `{:mined_block, ref, block}`. Il écoute aussi un message d'arrêt et surveille le Core, pour pouvoir se terminer si le Core disparaît.

Chaque job de minage a une référence unique. Quand le tip de la chaîne principale change, le Core annule le job précédent et en lance un nouveau. Comme l'annulation est asynchrone, un ancien mineur peut avoir déjà envoyé son résultat. Le Core n'accepte que les résultats de minage dont la référence correspond au job en cours. Cela évite de traiter des résultats de minage locaux obsolètes. Si le traitement d'un job local terminé ne lance pas de nouveau job, le Core en lance un autre quand le minage est activé. Les nouvelles transactions ne relancent pas un job en cours. Elles pourront être prises en compte lors de la construction du candidat suivant.

**Communication et limites.** Le module `DistributionEmulator` gère toute la communication entre nœuds via sa fonction `send_m/2`. La communication avec le Client, le Driver et le mineur locaux utilise des messages Elixir ordinaires. Le Core sauvegarde et restaure aussi l'état de son générateur aléatoire autour des envois réseau, pour séparer les choix aléatoires du protocole de ceux de l'émulateur.

À la fin d'une expérience, le Driver arrête le Client, puis demande l'arrêt du minage et l'état final. Le Core renvoie la hauteur de la chaîne principale, le tip, l'état du monde et les statistiques utilisées pour notre évaluation dans les différentes sections. Même si le minage tourne de façon indépendante, le Core traite toujours les événements du protocole de manière séquentielle. Sous un trafic important, des messages peuvent s'accumuler dans sa boîte aux lettres. Nous avons observé de tels timeouts lors d'expériences préliminaires avec 20 et 50 nœuds (probablement à cause de la puissance de notre ordinateur), et avons limité les expériences finales de passage à l'échelle à des configurations d'au plus 10 nœuds. Cette limite concerne notre implémentation et notre environnement d'exécution ; ce n'est pas une limite générale des algorithmes de gossip ou de blockchain.

#### 2.3.1 Bloc

L'implémentation du module Block est basée sur la conception présentée au chapitre 10, « Blockchain », slide 6 du cours. Notre bloc doit contenir :

- le parent ;
- la hauteur ;
- le nonce ;
- le mineur ;
- la liste des transactions.

La fonction `genesis` sert à créer le premier bloc (b0), qui sera la racine commune de la chaîne (une chaîne qui peut contenir ou non des forks). Par défaut, il n'a pas de parent (le hash du parent ne pointe vers rien), sa taille est 0, sa liste de transactions est vide et son nonce vaut 0. Cette fonction est appelée au début de la formation de la blockchain (voir le module blockchain). Pour créer un nouveau bloc, la fonction `candidate` prend en paramètres le bloc parent, la liste des transactions et le mineur, et renvoie un nouveau bloc avec une taille incrémentée, le hash du bloc parent et un nonce de 0, qui peut être changé avec la fonction `with_nonce`. La fonction `header` sert à créer l'en-tête du bloc, qui est appelé dans la fonction de hash du bloc. Selon l'énoncé, la fonction `header` doit inclure les attributs suivants : `[block.height, block.parent, block.miner, tx_hashed, block.nonce]`.

La fonction `pow_ok?` considère qu'un bloc est valide si son hash est bien inférieur à la cible. Elle est utilisée par la blockchain pour vérifier si un bloc est réellement valide.

Pour vérifier que le module Block implémente correctement les blocs, nous avons une fonction appelée `check_format`. Cette fonction vérifie :

- que le mineur est bien de type Integer et que sa valeur n n'est pas inférieure à 1 ;
- que sa taille est bien de type Integer et que sa valeur n n'est pas inférieure à 1 ;
- que le parent est correctement encodé en binaire et a une taille de 32 ;
- qu'il n'y a pas de transactions en double ;
- que toutes les transactions ont une signature valide ; pour cela, nous appelons la fonction `Transaction.valid_signature?/1`.

#### 2.3.2 Blockchain

Nous avons implémenté cette partie à partir des slides du chapitre « Blockchain » du cours. Notre Chain est donc un arbre de blocs, où la chaîne principale est le chemin entre le bloc genesis et le meilleur bloc.

L'arbre est représenté par plusieurs maps indexées par le hash du bloc. À partir du hash d'un bloc, on peut retrouver le bloc, sa hauteur et l'état du monde après ce bloc. La structure contient aussi le hash du meilleur bloc (bB), la cible de difficulté et le nombre maximal de transactions par bloc.

Pour ajouter un bloc à la blockchain, nous avons implémenté la fonction `add_block()`. La blockchain reçoit un bloc et effectue plusieurs vérifications : le format du bloc est-il correct ? Le bloc est-il déjà présent dans la blockchain ? Son parent est-il connu ? Sa hauteur est-elle correcte (hauteur du parent + 1) ? La preuve de travail est-elle valide ? Les transactions sont-elles bien formées et valides ? Pour cela, nous avons utilisé la fonction `valid()`, que l'on trouve dans les slides du chapitre « Blockchain » du cours.

Une fois le bloc vérifié, deux issues sont possibles : soit sa branche devient la plus longue, et le nœud change de meilleur bloc (bB), et la fonction `add_block()` renvoie `{:new_bB, rolled_back, applied}` ; soit le bloc est gardé sur une branche latérale (`:side_branch`).

Le nœud ne change de meilleur bloc que si la nouvelle branche est strictement plus longue.

Lors d'un changement de branche, la fonction `adopt()` cherche l'ancêtre commun des deux branches. Elle calcule ensuite les blocs annulés (ceux de l'ancienne branche, entre l'ancêtre commun et l'ancien bB) et les blocs appliqués (ceux de la nouvelle branche, entre l'ancêtre commun et le nouveau bB).

Les transactions encore valides qui faisaient partie des blocs annulés sont remises dans le mempool : elles ne sont donc pas perdues. Les transactions incluses dans la nouvelle branche en sont retirées.

Le vrai travail se fait lors de la mise à jour du mempool, avec la fonction `reconcile()`.

#### 2.3.3 Mempool

Le mempool stocke les transactions qui attendent d'être incluses dans la chaîne principale. Chaque nœud gère son propre mempool, qui peut différer de celui des autres nœuds selon l'ordre dans lequel les transactions et les blocs sont reçus.

Nous avons représenté le mempool par une map Elixir qui associe chaque hash de transaction à la transaction correspondante. Nous avons choisi cette structure parce qu'elle permet de vérifier si une transaction est déjà connue du mempool, et de l'insérer ou de la retirer directement grâce à son hash. Une transaction n'est ajoutée que si elle est valide par rapport à l'état du monde actuel et n'est pas déjà présente dans le mempool.

**Sélection des transactions.** Par exemple, deux transferts de 70 et 50 jetons depuis un compte qui en possède 100 sont valides séparément, mais ne peuvent pas être sélectionnés tous les deux. Utiliser un état temporaire permet de détecter ce conflit sans modifier l'état réel de la blockchain.

Quand un mineur commence à construire un nouveau bloc, il appelle la fonction `Mempool.select/3`. Elle trie d'abord les transactions par émetteur, nonce et hash, pour avoir un ordre de sélection déterministe pour un mempool donné. Nous les appliquons ensuite une à une à un état du monde temporaire, jusqu'à atteindre la taille maximale du bloc ou épuiser les transactions. Les transactions invalides sont ignorées pendant la sélection.

Par exemple, deux transferts de 70 et 50 jetons depuis un compte qui en possède 100 sont valides séparément, mais ne peuvent pas être sélectionnés tous les deux (montant insuffisant). En utilisant un état temporaire, nous pouvons détecter ce conflit sans modifier l'état réel de la blockchain.

**Réconciliation après un fork.** Quand une nouvelle branche devient la chaîne principale, certaines transactions déjà confirmées peuvent redevenir en attente. Nous avons suivi l'algorithme présenté au cours et avons décidé de restaurer les transactions éligibles de la branche abandonnée et de retirer celles incluses dans la branche nouvellement adoptée.

Cependant, nous avons identifié un problème supplémentaire : une transaction qui devient invalide après l'adoption d'un bloc peut redevenir valide après un changement de branche ultérieur. Il faut être prudent, car la retirer simplement du mempool pourrait entraîner la perte de la transaction.

Pour résoudre ce problème, nous avons introduit une map séparée appelée « deferred_txs », gérée par le Core. Quand la chaîne principale change, nous combinons trois sources de transactions :

- les transactions actuellement dans le mempool ;
- les transactions précédemment différées ;
- les transactions de la branche abandonnée.

Nous retirons les transactions confirmées dans la branche nouvellement adoptée et revalidons les candidates restantes par rapport au nouvel état du monde. Les transactions valides retournent dans le mempool, et les autres restent dans la map des différées.

Cette approche évite de parcourir tout l'historique du gossip après chaque mise à jour de la chaîne, ce qui serait très coûteux. Elle garde aussi le mempool concentré sur les transactions actuellement admissibles. Son principal inconvénient est que la map des différées peut grandir avec le temps, car certaines transactions peuvent ne jamais redevenir valides.

Enfin, la séparation entre l'admission et la sélection nous fournit aussi une bonne base pour notre extension FIFO (voir la section 3.2).

#### 2.3.4 Transaction

Pour implémenter la partie transaction, nous avons suivi cette structure :

- `from` : la clé publique de l'émetteur ;
- `to` : l'adresse de 32 octets du destinataire ;
- `nonce` : un compteur propre à l'émetteur, un entier positif ;
- `signature` : la signature de l'émetteur.

Le hash est l'identifiant unique de la transaction. Il est utilisé dans la couche de gossip, dans le mempool et dans les logs.

Le paramètre nonce permet de traiter une transaction si ce nonce est supérieur au dernier nonce traité. Cela aide à empêcher les attaques par rejeu ou la double dépense. Une même transaction ne peut donc pas être appliquée deux fois. De même, deux transactions avec le même nonce s'excluent mutuellement : dès que l'une des deux est acceptée, l'autre sera rejetée.

Les transactions sont signées avec la courbe ECDSA secp256k1 via le module `:crypto` d'Erlang. La signature couvre le payload, qui comprend l'émetteur, le destinataire, le montant et le nonce. Si un champ est modifié, la transaction devient invalide.

Cette vérification aide à empêcher certains messages mal formés.

Il existe aussi une fonction `valid_signature?/1`, qui appelle d'abord la fonction `check_format` pour vérifier que la transaction est valide. Elle vérifie ensuite la signature avec la fonction `verify` de la librairie `:crypto`. En cas d'erreur (par exemple si la signature est mal formée), la signature devient invalide, et par conséquent la transaction aussi.

La fonction `check_format` vérifie que les transactions sont correctement formatées, en vérifiant que :

- l'émetteur est une valeur binaire ;
- le destinataire est une valeur binaire de 32 octets ;
- le montant est un entier strictement positif ;
- le nonce est un entier positif ou nul ;
- la signature est un binaire.

#### 2.3.5 World State

Notre blockchain suit le modèle par comptes présenté au cours. L'état du monde représente le solde et le dernier nonce appliqué de chaque compte. Nous l'implémentons comme une map Elixir dans laquelle chaque adresse de compte est associée à son solde et à son nonce.

À l'initialisation, chaque compte participant reçoit 100 jetons par défaut et commence avec un nonce de zéro. Un compte inconnu a par défaut un solde et un nonce de zéro.

**Validation des transactions.** Avant d'appliquer une transaction, le module WorldState vérifie les conditions suivantes :

- la transaction a un format valide ;
- la signature est valide pour la clé publique de l'émetteur ;
- l'émetteur a assez de jetons pour effectuer le transfert ;
- le nonce de la transaction est strictement supérieur au dernier nonce appliqué de l'émetteur.

La vérification du solde empêche les comptes de dépenser plus de jetons qu'ils n'en ont réellement, tandis que la vérification du nonce empêche une transaction d'être appliquée plusieurs fois sur la même branche.

Dans notre implémentation obligatoire, les trous entre nonces consécutifs sont autorisés. Cette règle est cependant modifiée dans notre extension FIFO (section 3.2).

**Application des transactions.** La fonction `apply_tx/2` valide d'abord la transaction. Si elle est valide, le solde de l'émetteur diminue, celui du destinataire augmente du même montant, et le nonce de l'émetteur est mis à jour.

Cela garantit que l'application d'une transaction valide conserve le nombre total de jetons du système.

Un choix de conception important est l'utilisation de fonctions pures. Au lieu de modifier l'état du monde d'origine, une transaction réussie renvoie un nouvel état. Une transaction invalide renvoie une erreur et laisse l'état d'origine inchangé.

La fonction `apply_txs/2` étend ce mécanisme à une liste ordonnée de transactions. Chaque transaction est appliquée à l'état obtenu après la précédente. Si une transaction est invalide, la fonction renvoie une erreur.

**État du monde et forks.** Comme notre blockchain peut contenir plusieurs branches concurrentes, il n'existe pas forcément un seul état du monde partagé par tous les nœuds à un moment donné.

Notre module Chain garde l'état du monde associé à chaque bloc valide. Quand un nouveau bloc est reçu, ses transactions sont rejouées sur l'état de son parent, plutôt que sur l'état du tip actuel de la chaîne principale.

Cette conception nous permet de valider des blocs qui appartiennent à des branches secondaires. Elle nous permet aussi de retrouver directement le bon état du monde lors d'un changement de branche, sans rejouer toute la blockchain depuis le bloc genesis.

L'avantage est un changement de branche plus simple et plus efficace. L'inconvénient est la mémoire supplémentaire nécessaire pour garder les états associés aux blocs déjà validés.

### 2.4 Gossip

Notre implémentation suit le protocole de gossip présenté au cours. Son but est de diffuser les transactions et les blocs sans avoir besoin d'un coordinateur central. Nous combinons le rumor mongering, qui diffuse rapidement les nouveaux éléments, avec une anti-entropy périodique, qui aide à récupérer les éléments manquants.

Chaque nœud garde une liste de pairs (sans lui-même) et une map des éléments connus, indexée par leur hash. Le même mécanisme est utilisé pour les transactions et pour les blocs. Le module Gossip gère cet historique et prépare les messages sortants. De son côté, le Core valide les éléments entrants et envoie les messages via l'émulateur réseau. Cette séparation nous permet de tester la logique du gossip sans lancer tout le système distribué.

**Rumor mongering.** Quand un élément accepté localement est diffusé, il est ajouté à la map des éléments connus et envoyé à au plus `fanout` pairs choisis au hasard, avec la valeur initiale du hop-to-live (HTL). Quand un nœud reçoit et accepte un nouvel élément, il le stocke et, si le HTL reçu est positif, le relaie (avec le compteur diminué de un). L'expéditeur précédent est exclu de la sélection. Un élément reçu avec un HTL de 0 est stocké mais n'est pas relayé comme rumeur.

Si un élément est déjà connu, il n'est pas relayé à nouveau. Cela limite la propagation répétée, même si des messages en double peuvent encore atteindre un nœud par des chemins différents. Le rumor mongering seul ne garantit pas la livraison. En effet, un message peut être perdu, ou le compteur de relais peut atteindre 0 avant que tous les nœuds aient reçu l'élément.

**Anti-entropy.** Pour pallier ces limites, chaque Core lance périodiquement un échange avec un pair choisi au hasard. Le nœud initiateur envoie la liste des hashes qu'il connaît. Le nœud receveur compare cette liste à son propre historique. Il renvoie les éléments qui manquent à l'initiateur et demande ceux qu'il n'a pas lui-même. Si les éléments demandés sont disponibles, ils sont renvoyés. Ces messages de récupération portent un HTL de 0, pour éviter une nouvelle vague de relais de rumeur.

*Figure 4 : Exemple d'échange d'anti-entropy push-pull.* Le nœud A (initiateur) connaît KA = {h1, h2} et le nœud B (receveur) connaît KB = {h2, h3}. A envoie ses hashes connus {h1, h2} ; B pousse l'élément h3 (HTL = 0) et demande h1 ; A répond avec l'élément h1 (HTL = 0). À la fin, K′A = {h1, h2, h3} et K′B = {h1, h2, h3}, si tous les messages sont livrés et que les deux éléments manquants passent la validation. Le nœud B envoie l'élément qui manque à A et demande celui qui lui manque. Les messages de récupération ne relancent pas la propagation par rumeur.

Ce mécanisme est indépendant du tip actuel de la chaîne principale. Par exemple, un bloc reçu avant son parent est rejeté par le Core et n'est pas enregistré comme connu. Un échange d'anti-entropy ultérieur pourra le livrer à nouveau une fois le parent disponible.

**Choix de conception et limites.** Utiliser une map indexée par hash rend la détection des doublons et la récupération des éléments assez simples. Garder cet historique séparé du mempool permet aussi aux transactions déjà confirmées et aux blocs déjà acceptés de rester disponibles pour l'anti-entropy. Cependant, l'historique grandit avec le temps. L'échange de listes complètes de hashes devient plus coûteux à mesure que le nombre d'éléments connus augmente (aucun élagage de l'historique n'est implémenté).

Le fanout, le HTL initial et la période d'anti-entropy sont configurables. Ces paramètres nous permettent de changer le comportement de diffusion sans modifier les règles de consensus. Nous avons étudié leur impact sur la couverture, la latence et les livraisons redondantes à la section 3.1, comme extension (Gossip tuning and evaluation ⋆).

### 2.5 Expériences obligatoires

**Mécanismes utilisés et protocole de mesure.** Toutes les mesures utilisent les mécanismes obligatoires : la preuve de travail (PoW), la règle de la plus longue chaîne et le gossip (rumor mongering avec anti-entropy).

**Configuration de base :**

- nombre de nœuds : 5 ;
- difficulté : 8 ;
- fanout : 3 ;
- aucune perte de messages ;
- 10 secondes par run ;
- space_size : 100 ;
- taille des blocs : 10.

Dans chaque expérience, nous faisons varier un ou deux paramètres. Les autres gardent leur valeur par défaut, ce qui nous permet d'attribuer chaque effet observé au paramètre qui varie. Chaque configuration est répétée avec 3 seeds. Les graphes montrent la moyenne, et les barres d'erreur montrent l'écart-type entre les seeds.

#### Expérience 1 : débit et temps d'inclusion

*Figure 5 : Débit (en haut) et temps d'inclusion (en bas) en fonction du nombre de nœuds N, de la taille des blocs B et de la difficulté d. Un seul paramètre varie par colonne ; les autres restent à leur valeur par défaut (N = 5, B = 10, d = 8).*

La ligne du haut montre le débit et la ligne du bas le temps d'inclusion. Chaque colonne fait varier un seul paramètre.

Le débit est limité par deux facteurs : le nombre de transactions créées (on ne peut pas confirmer plus de transactions qu'il n'en arrive) et la capacité de la chaîne, c'est-à-dire le nombre de transactions par bloc multiplié par le nombre de blocs ajoutés.

**Taille des blocs :** quand les blocs sont petits, ils sont toujours pleins, et le débit augmente avec la taille des blocs : environ 5 tx/s pour B = 2, 12 tx/s pour B = 5 et 23 tx/s pour B = 10. Si on divise le débit par la taille des blocs, on obtient toujours environ 2,4 blocs par seconde : la chaîne avance au même rythme, seul le nombre de transactions par bloc change. À partir de B = 10, la capacité dépasse le nombre de transactions créées. Le débit plafonne alors autour de 22–23 tx/s : agrandir les blocs ne sert plus à rien, car il n'y a pas assez de transactions pour les remplir.

**La difficulté :** pour d = 6, 7 et 8, le débit reste à son maximum (environ 24 tx/s) : la chaîne a assez de capacité. À partir de d = 9, le débit est divisé par deux à chaque bit de difficulté en plus (12, puis 6, 3 et 1,5 tx/s). C'est exactement ce que prévoit le mécanisme de preuve de travail : un bit de plus double le nombre d'essais nécessaires pour trouver un bloc, donc les blocs sont deux fois plus rares. Le temps d'inclusion augmente pour la même raison, de 0,25 s à d = 6 jusqu'à environ 5 s à d = 12, car les transactions doivent attendre plus longtemps le prochain bloc.

**Le nombre de nœuds :** le débit reste élevé jusqu'à 15 nœuds (environ 21 tx/s), puis chute fortement : 15 tx/s pour 20 nœuds, et 5 tx/s pour 50 nœuds. Le temps d'inclusion passe d'environ 1 s à 2,5 s. Plus de nœuds signifie plus de mineurs qui trouvent des blocs presque en même temps, et un temps de propagation plus long dans le réseau. Il y a donc plus de forks, c'est-à-dire plus de blocs abandonnés et de travail perdu. Une partie de cette baisse vient aussi de notre émulation : tous les nœuds tournent sur une seule machine et se partagent le processeur.

#### Expérience 2 : taux de fork

*Figure 6 : Taux de fork (part des blocs minés abandonnés) en fonction de la latence du réseau (space_size), pour quatre niveaux de difficulté. Plus la latence est grande et la difficulté faible, plus les forks sont fréquents.*

**Ce que montre le graphe.** L'axe horizontal représente la latence du réseau : plus le « space_size » est grand, plus les messages mettent de temps à arriver. Chaque courbe correspond à un niveau de difficulté.

**Un fork ?** Un fork se produit quand deux nœuds trouvent un bloc presque en même temps : le second bloc est trouvé avant que le premier ait atteint tout le réseau. Le taux de fork dépend donc du rapport entre deux durées : le temps de propagation d'un bloc et le temps moyen entre deux blocs.

**Plus de latence, moins de forks :** pour une difficulté faible (d = 6), le taux de fork augmente régulièrement avec la latence, d'environ 10 % jusqu'à près de 70 %. Pour d = 8, il reste faible tant que la latence est faible, puis augmente jusqu'à environ 50 %. Plus les blocs mettent de temps à se propager, plus les autres nœuds ont le temps de trouver un bloc concurrent.

**Plus de difficulté, moins de forks :** plus de difficulté, moins de forks. Une difficulté plus grande rend les blocs plus rares. Chaque bloc a alors le temps d'atteindre tout le réseau avant que le suivant soit trouvé. Pour d = 10, le taux de fork reste sous 20 %, et pour d = 12, il est presque toujours nul.

**La difficulté est un compromis.** Une difficulté élevée réduit les forks, mais elle réduit aussi le débit et augmente le temps d'inclusion (expérience 1).

#### Expérience 3 : diffusion par gossip

Nous évaluons l'effet du fanout et des pertes de messages sur la diffusion des transactions. Nous utilisons cinq nœuds, une taille de bloc maximale de 10, une difficulté de 8, un HTL initial de 3 et une période d'anti-entropy de 500 ms. Le fanout varie de 1 à 4, et le taux de pertes de 0 % à 70 % par pas de 10 points de pourcentage. Chaque configuration tourne pendant 10 secondes avec trois seeds, soit 96 runs. La figure 7 montre l'impact du fanout et des pertes de messages sur la diffusion des transactions.

*Figure 7 : Impact du fanout et des pertes de messages sur la couverture des transactions (à gauche : nœuds qui ont reçu la tx, en %) et sur la latence de diffusion (à droite : temps pour les atteindre, en s) (moyenne ± écart-type sur trois seeds).*

Notre script utilise les hashes et les horodatages des transactions enregistrés dans les logs. Pour les transactions acceptées par leur nœud d'origine pendant les huit premières secondes, nous mesurons la part des nœuds atteints, origine comprise, et le temps jusqu'à la dernière première réception observée. Chaque point de la figure représente la moyenne sur les trois runs, avec l'écart-type de l'échantillon comme barre d'erreur.

Avec un taux de pertes jusqu'à 30 %, la couverture reste en moyenne d'au moins 99,7 % pour tous les fanouts testés. Cependant, le temps nécessaire pour atteindre les nœuds diffère déjà beaucoup. À 30 % de pertes, la latence de diffusion moyenne est de 1,37 s avec un fanout de 1, contre 0,19 s avec un fanout de 4.

La différence de couverture devient plus nette avec plus de pertes de messages. À 70 % de pertes, passer d'un fanout de 1 à 4 améliore la couverture de 61,7 % à 82,8 %. C'est cohérent avec le fait que le rumor mongering fournit plus de chemins de diffusion, tandis que l'anti-entropy aide à récupérer les transactions manquantes. Ce gain a un coût : sans perte de messages, le nombre moyen de réceptions en double par transaction passe de 2,88 à 12,53 entre ces deux fanouts.

Un petit fanout limite donc le trafic redondant, mais dépend davantage de l'anti-entropy quand des messages sont perdus. Un plus grand fanout améliore la diffusion dans nos expériences, au prix de plus de livraisons en double. La couverture doit aussi être considérée avec la latence : la latence de diffusion ne mesure que les nœuds qui ont effectivement reçu une transaction, et une couverture incomplète peut faire paraître cette latence plus faible. Nous étudions davantage ce compromis à la section 3.1.

#### Expérience 4 : nœuds crashés et pertes de messages

Nous évaluons le comportement de notre blockchain quand des nœuds crashent et que des messages sont perdus. Nous gardons la même configuration par défaut que dans l'expérience précédente, avec 5 nœuds et un fanout de 3. Nous faisons varier le nombre de crashs de 0 à 3 et le taux de pertes de 0 % à 60 % par pas de 10 points de pourcentage. Les instants de crash sont choisis par l'émulateur entre 2 et 6 secondes. Chaque configuration tourne pendant 10 secondes avec trois seeds, soit 84 runs.

Nous mesurons la part des nœuds survivants atteints par les transactions, le taux de fork et le débit. Nous utilisons la plus longue chaîne parmi les états finaux rapportés comme chaîne de référence. Le taux de fork est la part des blocs minés qui sont hors de cette chaîne à la fin du run, et le débit est le nombre de transactions dans cette chaîne divisé par la durée nominale. Tous les nœuds survivants ont rapporté leur état final dans ces runs. La figure 8 montre comment les crashs et les pertes de messages affectent le comportement global de notre blockchain.

*Figure 8 : Impact des crashs de nœuds et des pertes de messages sur la couverture des survivants, le taux de fork et le débit (moyenne ± écart-type sur trois seeds).*

**Diffusion des transactions.** Sans pertes de messages, la couverture parmi les nœuds survivants reste en moyenne au-dessus de 99 %, même avec trois crashs. Avec 60 % de pertes, la couverture descend à 92,4 % sans crash et à 82,6 % avec trois crashs. Ces résultats suggèrent que notre protocole de gossip peut compenser les pannes de nœuds pendant l'expérience, mais que sa capacité à récupérer les transactions manquantes diminue quand de fortes pertes de messages et des crashs se combinent.

**Taux de fork.** Le taux de fork augmente généralement avec les pertes de messages. Sans crash, il passe de 13,0 % sans pertes à 59,8 % avec 60 % de pertes. Des annonces de blocs retardées ou manquantes peuvent laisser les mineurs travailler plus longtemps sur des tips différents, ce qui crée des branches concurrentes. Les crashs seuls n'augmentent pas systématiquement le taux de fork. En effet, moins de mineurs actifs peut aussi réduire la concurrence. Les résultats montrent que les deux effets doivent être considérés ensemble.

**Débit.** Sans pertes, le débit moyen passe de 19,7 tx/s sans crash à 14,5 tx/s avec trois crashs. Avec 60 % de pertes et trois crashs, il chute à 6,1 tx/s. Les crashs retirent à la fois des générateurs de transactions et des mineurs, tandis que les pertes de messages peuvent augmenter la part du travail de minage dépensée sur des branches concurrentes. Ces facteurs aident à expliquer la baisse du débit.

Notre blockchain continue à produire des blocs et à confirmer des transactions dans toutes les configurations testées, même quand il ne reste que deux nœuds. Cependant, cela n'implique pas une convergence complète ni une livraison garantie pendant la durée de l'expérience. Les résultats montrent que le système continue de fonctionner en présence de pannes, avec une baisse de la couverture de diffusion et du travail de minage utile dans des conditions réseau sévères.

---

## 3. Extensions

### 3.1 Réglage et évaluation du gossip ⋆

https://github.com/uclthomasblaimont/LINFO2345-ElixirProject/tree/feature/gossip-tuning

Les paramètres du gossip décrits à la section 2.4 sont configurables via le Master. Cette extension évalue leur impact sur la latence de diffusion, la couverture et les livraisons redondantes.

#### 3.1.1 Implémentation et protocole expérimental

Nous avons rendu configurables le fanout, le HTL initial et la période d'anti-entropy, sans changer l'algorithme de gossip lui-même. Le Master transmet ces paramètres aux nœuds à l'initialisation. Le module Gossip garde un historique des éléments connus indexé par hash, donc un élément déjà connu n'est pas relayé à nouveau par rumor mongering. L'anti-entropy compare les ensembles de hashes des deux pairs et envoie ou demande les éléments manquants. Cette séparation est utile, car le rumor mongering fournit une diffusion rapide, tandis que l'anti-entropy peut récupérer les éléments que la diffusion initiale a ratés.

Nous utilisons l'implémentation obligatoire (non-FIFO) pour cette évaluation. EXP3 fait varier le fanout de 1 à 4 et le taux de pertes de 0 % à 50 %, avec un HTL initial de 3 et une période d'anti-entropy de 500 ms. EXP5 fixe le fanout à 3 et fait varier le HTL (1, 3 et 5), la période d'anti-entropy (100, 500 et 1000 ms) et le taux de pertes (0 %, 30 %). Les deux expériences utilisent cinq nœuds sans crash simulé. Chaque configuration tourne pendant 10 s avec trois seeds. Les figures donnent la moyenne et l'écart-type de l'échantillon sur ces runs.

Nous mesurons la part des nœuds survivants qui ont reçu une transaction bien formée (en comptant son origine comme atteinte), le temps entre sa création et sa dernière première réception observée, et le nombre de réceptions en double par transaction. Ces mesures utilisent les transactions acceptées par leur origine pendant les 8 premières secondes, ce qui laisse deux secondes nominales pour la diffusion. La latence de diffusion dépend des réceptions observées, et non d'une livraison réussie à tous les nœuds. Le nombre de doublons mesure les livraisons redondantes de transactions, et non le nombre total de messages ou d'octets sur le réseau.

#### 3.1.2 Influence du fanout

Les figures 9 à 11 montrent le compromis entre diffusion et redondance. Sans pertes de messages, toutes les valeurs de fanout testées atteignent en moyenne 100 % de couverture. Le tableau 1 se concentre sur la condition de pertes la plus difficile d'EXP3.

| Fanout | Couverture (%) | Latence de diffusion (ms) | Doublons/tx |
|---|---|---|---|
| 1 | 86,4 | 2488 | 0,73 |
| 2 | 93,1 | 2025 | 1,67 |
| 3 | 96,5 | 1132 | 3,20 |
| 4 | 98,2 | 868 | 3,83 |

*Tableau 1 : Moyennes des métriques de diffusion sur trois runs à 50 % de pertes de messages (EXP3).*

Passer d'un fanout de 1 à 4 améliore la couverture d'environ 12 points de pourcentage et réduit la latence de diffusion moyenne d'environ 65 %, mais les réceptions en double sont multipliées par plus de cinq. Un plus grand fanout donne à un élément plus de chemins pour atteindre sa destination quand des messages sont perdus. Cependant, ces chemins peuvent aussi atteindre le même nœud plusieurs fois, même si son historique empêche de relayer à nouveau. Sans pertes, un grand fanout est moins utile si la couverture est l'objectif principal, car les petites valeurs atteignent déjà une couverture complète dans nos runs.

*Figure 9 : Couverture des transactions en fonction du fanout et des pertes de messages (EXP3). Les barres d'erreur montrent l'écart-type de l'échantillon sur trois runs.*

*Figure 10 : Latence de diffusion des transactions en fonction du fanout et des pertes de messages (EXP3).*

*Figure 11 : Réceptions en double par transaction en fonction du fanout et des pertes de messages (EXP3).*

#### 3.1.3 Influence du HTL et de l'anti-entropy

Dans EXP5, la couverture est de 100 % pour toutes les configurations testées sans pertes de messages. La latence de diffusion moyenne reste entre environ 103 et 105 ms. En présence de 30 % de pertes, la période d'anti-entropy et le HTL ont un effet plus net (tableau 2 et figures 12–13).

| HTL | Période AE (ms) | Couverture (%) | Diffusion (ms) | Doublons/tx |
|---|---|---|---|---|
| 1 | 100 | 100,00 | 180 | 5,10 |
| 1 | 500 | 99,80 | 378 | 3,87 |
| 1 | 1000 | 99,37 | 535 | 3,23 |
| 3 | 500 | 99,97 | 286 | 7,07 |
| 5 | 500 | 100,00 | 245 | 6,90 |

*Tableau 2 : Résultats moyens choisis à 30 % de pertes de messages (EXP5, trois runs par configuration). AE désigne l'anti-entropy.*

Avec un HTL égal à 1, réduire la période d'anti-entropy de 1000 à 100 ms réduit la latence de diffusion moyenne d'environ deux tiers et amène la couverture à 100 % dans nos runs. L'anti-entropy peut donc compenser un relais initial limité, même si des échanges plus fréquents produisent aussi plus de livraisons redondantes dans ce scénario.

À période fixe de 500 ms, passer d'un HTL de 1 à 3 réduit aussi la latence moyenne, mais augmente le nombre de doublons. Le gain supplémentaire de 3 à 5 est plus faible dans cette comparaison. Avec seulement cinq nœuds et un fanout de 3, beaucoup de pairs peuvent déjà être atteints dans les premiers sauts. Augmenter davantage le HTL ne crée pas forcément de nouveaux chemins utiles, notamment parce que chaque nœud supprime le relais répété des éléments déjà connus.

*Figure 12 : Effet de la période d'anti-entropy et du HTL sur la latence de diffusion avec 30 % de pertes de messages (EXP5).*

*Figure 13 : Effet de la période d'anti-entropy et du HTL sur les livraisons redondantes de transactions avec 30 % de pertes de messages (EXP5).*

#### 3.1.4 Conclusion

Cette extension nous donne un moyen de régler la couche de communication de la blockchain sans changer ses règles de consensus ni de transaction. Une diffusion plus rapide peut aider les nœuds à apprendre plus tôt l'existence des transactions en attente. Une diffusion plus rapide des blocs pourrait aussi aider les mineurs à apprendre l'existence de blocs concurrents, même si nous n'avons pas mesuré cet effet séparément ici. Le coût de fanouts plus grands et d'une anti-entropy fréquente est une communication supplémentaire. En particulier, l'anti-entropy échange des listes de hashes connus dont la taille peut augmenter à mesure que l'historique grandit.

Notre configuration par défaut (fanout = 3, HTL = 3, période AE = 500 ms) est un point de départ raisonnable, et non un optimum prouvé. Une configuration adaptée dépend des pertes de messages, de la latence acceptable et des ressources réseau disponibles. Nos résultats sont descriptifs (trois runs par configuration) et limités à cinq nœuds. Nous n'avons mesuré ni la diffusion des blocs ni la bande passante consommée par les échanges de hashes, donc la métrique des doublons ne peut pas établir le coût réseau complet.

### 3.2 Ordre FIFO ⋆

https://github.com/uclthomasblaimont/LINFO2345-ElixirProject/tree/feature/FIFO

Dans l'implémentation obligatoire, une transaction est valide si son nonce est strictement supérieur au dernier nonce appliqué pour son émetteur (en plus des vérifications habituelles de format, de signature et de solde). Comme le gossip peut livrer les transactions dans le désordre, une transaction de nonce 3 peut être incluse avant celles de nonces 1 et 2, ce qui rend ces dernières invalides sur cette branche. L'extension FIFO empêche ces trous : les transactions de chaque émetteur doivent être appliquées dans leur ordre d'émission. Les transactions d'émetteurs différents n'ont pas besoin de suivre un ordre global.

#### 3.2.1 Implémentation

Nous distinguons l'admission dans le mempool de l'application à l'état du monde. La logique de validation existante est conservée dans `WorldState.validate_pending/2`. Elle vérifie le format, la signature et le solde de la transaction, et que le nonce est supérieur au dernier nonce appliqué. La nouvelle fonction `WorldState.validate_tx/2` utilise ces vérifications et exige aussi que le nonce soit exactement le suivant :

nonce(tx) = lastNonce(émetteur) + 1.

Le mempool utilise la validation la moins restrictive pour l'admission et la revalidation, donc les nonces futurs peuvent rester en attente. La sélection des blocs trie déjà les transactions par émetteur, nonce et hash, et les applique à un état du monde temporaire. Si les nonces 3, 2 et 1 arrivent dans cet ordre, les deux premiers attendent que le nonce 1 soit disponible. La sélection peut alors appliquer 1, 2 et 3 dans l'ordre, à condition que le solde et la capacité du bloc le permettent.

Un choix de conception important est que nous n'avons pas eu besoin d'introduire une file FIFO séparée. Le mempool et l'algorithme de sélection existants fournissent déjà le comportement voulu, une fois les deux règles de validation séparées. La validation des blocs utilise aussi la règle stricte quand elle applique les transactions à l'état du monde du bloc parent, donc un bloc avec un trou de nonce est rejeté même si sa preuve de travail est valide. Lors d'un changement de branche, les transactions confirmées sont retirées, et les transactions abandonnées ou différées éligibles sont réexaminées par rapport au nouvel état. Des transactions concurrentes avec le même nonce ne peuvent pas être appliquées toutes les deux sur une même branche.

#### 3.2.2 Validation

Nos tests vérifient que les nonces futurs sont acceptés dans le mempool mais ne peuvent pas être sélectionnés trop tôt, qu'ils survivent à la revalidation du mempool, et que les blocs avec un trou de nonce sont rejetés. Un test du Core vérifie aussi que des transactions reçues dans le désordre par gossip restent disponibles jusqu'à l'arrivée du prédécesseur manquant. Nous avons adapté le test de réconciliation après un fork pour utiliser des transactions concurrentes avec le même nonce, en vérifiant qu'elles peuvent redevenir éligibles après un changement de branche. L'exécution des tests rapportée a réussi les 128 tests exécutés.

#### 3.2.3 Évaluation expérimentale

Nous comparons FIFO et non-FIFO avec la même machine, les mêmes configurations, la même durée nominale (10 s) et trois seeds. Dans EXP3, nous fixons le fanout à 3, le HTL à 3 et la période d'anti-entropy à 500 ms, et faisons varier les pertes de messages. Le débit est le nombre de transactions dans la chaîne de référence finale divisé par la durée nominale. Le taux d'inclusion mesure la part des transactions acceptées par leur origine pendant les 8 premières secondes qui apparaissent dans cette chaîne. La latence d'inclusion est calculée seulement pour les transactions incluses, à partir de leurs horodatages de création et de minage.

| Pertes (%) | Débit non-FIFO (tx/s) | Débit FIFO (tx/s) | Inclusion non-FIFO (%) | Inclusion FIFO (%) | Latence non-FIFO (ms) | Latence FIFO (ms) |
|---|---|---|---|---|---|---|
| 0 | 18,2 | 20,1 | 83,4 | 91,8 | 1050 | 866 |
| 10 | 16,8 | 21,5 | 79,8 | 96,4 | 1246 | 865 |
| 30 | 19,4 | 14,3 | 87,7 | 71,1 | 1243 | 1451 |
| 50 | 11,6 | 9,6 | 58,9 | 49,0 | 1704 | 2270 |

*Tableau 3 : Performances moyennes de FIFO et non-FIFO sur trois runs par taux de pertes (EXP3, fanout = 3).*

Le tableau 3 et les figures 14 à 16 montrent que FIFO ne réduit pas systématiquement le débit. Avec peu ou pas de pertes de messages, FIFO fait mieux en moyenne dans nos runs. Cela peut s'expliquer en partie par le fait qu'une transaction ne peut plus être sautée simplement parce qu'un nonce plus grand a été inclus. Cependant, le nombre limité de runs ne permet pas d'établir cette explication comme la cause de l'amélioration.

Avec 30 % et 50 % de pertes, le débit et le taux d'inclusion de FIFO sont plus bas. À 50 % de pertes, sa latence d'inclusion moyenne est aussi environ 33 % plus élevée. C'est cohérent avec un blocage en tête de file (head-of-line blocking) : quand une transaction manque, les transactions suivantes du même émetteur doivent l'attendre, potentiellement jusqu'à ce que l'anti-entropy la récupère. Les autres émetteurs peuvent toujours avancer. Nous ne mesurons pas directement le temps d'attente des nonces manquants, donc c'est une explication possible plutôt qu'une cause prouvée. La latence d'inclusion exclut aussi les transactions qui n'entrent jamais dans la chaîne de référence, c'est pourquoi elle doit être interprétée avec le taux d'inclusion.

*Figure 14 : Débit FIFO et non-FIFO en fonction des pertes de messages, avec un fanout de 3 (EXP3).*

*Figure 15 : Taux d'inclusion des transactions FIFO et non-FIFO en fonction des pertes de messages (EXP3).*

*Figure 16 : Latence d'inclusion FIFO et non-FIFO en fonction des pertes de messages (EXP3). Les barres d'erreur représentent l'écart-type de l'échantillon sur les trois runs.*

#### 3.2.4 Conclusion

Le principal avantage de FIFO est une garantie d'ordre plus forte, obtenue avec de petites modifications de l'état du monde et du mempool plutôt qu'avec une refonte de la blockchain. Le compromis est que la progression d'un émetteur dépend maintenant de la disponibilité de ses transactions précédentes. Un prédécesseur définitivement manquant ou invalide peut bloquer les nonces suivants, et des transactions en attente peuvent s'accumuler dans le mempool.

Dans nos expériences, FIFO reste compétitif avec peu de pertes, mais ses performances sont plus sensibles aux pertes élevées. L'anti-entropy aide à récupérer les transactions valides manquantes, mais ne peut pas garantir que chaque trou de nonce finira par être comblé.

Les tests établissent le comportement attendu dans des scénarios précis, tandis que les expériences mesurent son coût. Ces résultats restent limités à de courtes expériences concurrentes avec trois seeds par configuration.

### 3.3 Nœuds byzantins ⋆ ⋆ ⋆

https://github.com/uclthomasblaimont/LINFO2345-ElixirProject/tree/feature/byzantine

Nous avons implémenté les deux versions de l'extension byzantine. Le driver peut être réglé sur deux modes : « basic » et « fork ». Le mode « basic » correspond à l'extension byzantine à 1 étoile, tandis que le mode « fork » correspond à l'extension à 3 étoiles : l'attaque 51 % sur la règle de la plus longue chaîne.

#### 3.3.1 Mode basic

Pour cette expérience, nous avons ajouté des nœuds byzantins. Le but est de vérifier que les nœuds honnêtes détectent et rejettent tout contenu invalide, et que l'état de la blockchain reste cohérent malgré la présence d'attaquants.

Nous avons implémenté et modifié certains fichiers :

- `byzantine.ex` : un module qui contient les différentes attaques et la fonction `attack/1`. Cette fonction choisit une attaque au hasard.
- `master.ex` : il accepte de nouveaux paramètres pour mener l'attaque byzantine : la liste des nœuds byzantins, le mode d'attaque et l'intervalle entre deux attaques.
- `driver.ex` : un nœud byzantin reçoit ses clés pour signer ses propres transactions et ne lance pas de client, puisque le nœud est byzantin.
- `core.ex` : un nœud byzantin programme un message à chaque intervalle d'attaque. À chaque intervalle, le nœud byzantin lance une attaque. Le reste de son comportement reste inchangé.

Pour la partie attaque, nous avons implémenté trois attaques :

- **Transaction forgée :** l'attaquant crée une transaction correctement signée (avec ses propres clés), puis change le montant à 99 après la signature. La signature ne correspond plus au contenu.
- **Double dépense :** l'attaquant crée deux transactions avec le même nonce, adressées à deux destinataires différents. Il envoie la première à la moitié de ses pairs et l'autre aux pairs restants. L'attaquant espère que les deux transactions seront incluses dans un bloc, et ainsi dépenser deux fois les mêmes jetons.
- **Bloc à preuve de travail invalide :** l'attaquant construit un bloc et choisit volontairement un nonce dont le hash ne respecte pas la cible de difficulté.

Chaque nœud honnête qui reçoit les attaques devra les valider lui-même (car HTL = 0). Nous testons la validation locale (la défense).

**Protocole expérimental :**

Les paramètres sont les suivants : 5 nœuds, difficulté 7, un temps de minage de 10 ms par essai, des blocs d'au plus 10 transactions, 10 secondes par run et une attaque toutes les 500 ms.

Nous comparons trois configurations : aucun attaquant (le témoin), un attaquant (le nœud 3) et deux attaquants (les nœuds 2 et 4). Chaque configuration est répétée sur 3 seeds.

Pour chaque run, nous comptons les attaques envoyées par type, à partir des logs des nœuds byzantins, et les rejets observés chez les nœuds honnêtes. Le taux de rejet est calculé comme le nombre de rejets divisé par le nombre d'attaques multiplié par le nombre de nœuds honnêtes : 100 % signifie que chaque nœud honnête a rejeté chaque attaque.

*Figure 17 : Attaques de base des nœuds byzantins.*

Plusieurs choses peuvent être observées sur ces graphes :

- **Rejet du contenu invalide par les nœuds honnêtes :** sur le premier graphe, on voit qu'environ 100 % des transactions forgées sont rejetées par chaque nœud honnête. Quatre attaquants lancent chacun 10 attaques par seconde. Changer le montant après la signature de la transaction amène le nœud honnête à détecter la transaction comme invalide. Avec 10 nœuds, le réseau produit beaucoup de forks, ce qui peut semer la confusion chez les nœuds honnêtes, qui ne savent pas sur quel bloc l'attaquant a construit ses blocs malveillants. Les nœuds honnêtes écarteront certainement les blocs invalides parce que le parent est inconnu, avant même de vérifier la preuve de travail. Dans tous les cas, les blocs invalides n'entrent pas dans la chaîne.

- **Impact sur le débit des nœuds honnêtes :** avec 5 nœuds, le débit avec attaquants (environ 18 et 15 tx/s) est plus bas que sans attaquant (environ 22 tx/s). Cette baisse n'est pas due aux attaques. Les nœuds byzantins n'ont pas de client, donc il y a moins de transactions honnêtes à confirmer, et le débit observé correspond presque exactement à la demande des clients honnêtes (20 et 15 tx/s). Passer d'une attaque toutes les 500 ms à une toutes les 100 ms ne fait presque aucune différence.

  Avec 10 nœuds, la demande des clients (30 à 45 tx/s) dépasse ce que la chaîne peut confirmer. Le débit est alors limité par la capacité de la chaîne, et reste autour de 21 à 28 tx/s quel que soit le nombre d'attaquants. Les valeurs légèrement plus élevées observées avec attaquants sont dans la variation entre seeds. Même avec 4 attaquants qui lancent des attaques toutes les 100 ms, le débit ne baisse pas par rapport au groupe témoin.

- **Double dépense :** le résultat principal est que la catégorie « les deux versions » (en rouge) n'apparaît dans aucune configuration. Sur plusieurs centaines de doubles dépenses (de 81 à 392 selon la configuration), les deux versions n'apparaissent jamais ensemble dans la chaîne : l'attaque échoue toujours.

  Environ 20 à 37 % des doubles dépenses aboutissent à l'inclusion d'exactement une version dans la chaîne, ce qui est le comportement attendu. Le reste aboutit à aucune version incluse. C'est dû à la vitesse des attaques : l'attaquant envoie des doubles dépenses plus vite que les blocs ne sont minés, donc plusieurs paires réutilisent le même nonce. La règle du nonce n'accepte qu'une seule transaction par émetteur et par nonce. Par conséquent, une seule transaction parmi toutes ces paires réussit, tandis que les autres deviennent invalides. Les doubles dépenses envoyées vers la fin du run n'ont pas non plus le temps d'être incluses.

**Conclusion**

Les attaques échouent parce que les vérifications effectuées par les nœuds honnêtes les empêchent d'aboutir. De plus, ces attaques n'ont pratiquement aucun impact sur le réseau. La vérification est une opération relativement rapide pour les nœuds honnêtes.

#### 3.3.2 Mode fork

Pour cette « amélioration » de l'extension byzantine, nous avons implémenté une attaque plus sérieuse : l'attaquant a une plus grande puissance de minage pour modifier la blockchain.

Nous avons modifié certains fichiers pour mener cette attaque :

- `byzantine.ex` : contient trois fonctions supplémentaires (`fork_txs`, `publish?`, `give_up?`).
- `driver.ex` : fournit à l'attaquant son délai de minage.
- `master.ex` : accepte les paramètres nécessaires pour mener l'attaque.

**Fonctionnement de l'attaque**

*Figure 18 : Logs de l'attaque byzantine 51 %.*

Pour expliquer l'attaque, nous suivons un run avec 5 nœuds, où le nœud 3 est l'attaquant (figure 18).

1. **Phase honnête.** Au début, l'attaquant se comporte comme un nœud normal : il mine sur la chaîne publique jusqu'à `time_attack`.

2. **Création du fork.** L'attaquant enregistre son tip actuel : c'est le point de départ de sa chaîne secrète. Il crée ensuite deux transactions avec le même nonce :
   - T1 paie la victime. Elle est envoyée à tout le monde ;
   - T2 renvoie le même montant à l'attaquant. Elle reste secrète.

   Comme T1 et T2 ont le même nonce, une seule des deux peut finir dans la chaîne.

   *Dans l'exemple :* à 1014 ms, le nœud 3 crée le fork au bloc 7. Il envoie T1 (d81b1cbd) et garde T2 (d4aa0e6b) pour lui.

3. **Minage secret.** L'attaquant mine sa propre chaîne à partir du point de fork. Son premier bloc contient T2, et il n'envoie ses blocs à personne. Pendant ce temps, les nœuds honnêtes incluent T1 dans un bloc et continuent d'allonger la chaîne publique. Chaque nouveau bloc au-dessus de T1 est une confirmation de plus pour la victime.

4. **Publier ou abandonner.** À chaque nouveau bloc (public ou secret), l'attaquant évalue la situation :
   - il publie sa chaîne quand T1 a au moins k confirmations (la victime croit alors qu'elle sera payée) et que sa chaîne secrète est strictement plus longue que la chaîne publique. Elle doit être plus longue, pas seulement aussi longue : en cas d'égalité, les nœuds honnêtes gardent la chaîne reçue en premier ;
   - il abandonne si son retard atteint `max_lag` = 4 blocs. Il redevient alors un nœud honnête.

   *Dans l'exemple :* à 2695 ms, la chaîne secrète atteint la hauteur 12, alors que la chaîne publique est à 11. L'attaquant publie ses 5 blocs secrets.

5. **Réécriture de la chaîne.** Les nœuds honnêtes reçoivent la chaîne de l'attaquant. Elle est plus longue, donc la règle de la plus longue chaîne les fait basculer dessus. Ils invalident les blocs publics depuis le point de fork (T1 disparaît) et appliquent les blocs secrets (T2 est appliquée). T1 ne pourra plus jamais être acceptée, car son nonce a déjà été utilisé par T2. La victime perd le paiement qu'elle croyait avoir reçu.

   *Dans l'exemple :* entre 3215 et 3656 ms, les nœuds honnêtes reçoivent les blocs de l'attaquant et changent de chaîne (`switch to new tip`) : 35 transactions sont annulées. Un dernier nœud change de chaîne un peu plus tard, à 4002 ms, grâce à un bloc relayé par un autre nœud honnête.

À la fin du run, les quatre nœuds honnêtes ont tous le même dernier bloc et les mêmes soldes. La somme des soldes vaut toujours 500 jetons : l'attaque ne crée pas d'argent, elle annule un paiement. L'attaquant a un bloc de plus, car il venait d'en miner un que les autres n'avaient pas encore reçu.

*Figure 19 : Sorties des logs de l'attaque byzantine 51 %.*

**Procédure expérimentale**

Nous avons effectué plusieurs tests pour mesurer l'efficacité de notre attaque. Une attaque est comptée comme réussie si l'attaquant publie sa chaîne privée. Nous vérifions dans les logs que les nœuds honnêtes ont bien changé de chaîne.

Sur 120 runs, nous avons obtenu 61 succès, 57 abandons et 2 timeouts.

On peut observer que :

- **Plus l'attaquant est puissant, plus il réussit :** le taux de succès, toutes valeurs de k confondues, passe de 8 % à 20 % de puissance à 100 % à 71 %. À 71 %, l'attaque réussit dans les 24 runs, quel que soit k.
- **Une majorité n'est pas nécessaire :** l'attaque réussit déjà dans 60 à 75 % des cas même si l'attaquant n'a pas la majorité. Un attaquant minoritaire peut gagner la course pendant quelques blocs, car il mine seul en secret pendant que la victime attend peu de confirmations. La sécurité doit reposer sur le nombre de confirmations, et pas sur une majorité honnête. On voit qu'avec k = 1 et k = 2, avec une puissance de 33 %, l'attaque réussit respectivement dans 50 % et 12 % des cas, mais jamais avec k = 4. Plus k est grand, plus l'attaquant doit miner de blocs en secret ; mais il risque alors de prendre du retard, et donc d'abandonner.

**Conclusion**

L'attaque 51 % ne viole aucune règle de validation. L'attaquant mine et crée des blocs de manière valide. L'attaquant ne crée pas d'argent ; il annule simplement un paiement. La seule défense possible est donc d'attendre assez de confirmations pour que l'attaquant abandonne son attaque, comme le montrent nos mesures.

---

## 4. Tests

Nous avons utilisé ExUnit pour tester les modules de la blockchain de façon indépendante, puis vérifier leurs interactions à travers le Core. La plupart des tests utilisent de petits scénarios contrôlés, ce qui nous permet de vérifier l'état obtenu plutôt que de nous fier seulement aux logs. Pour les tests de la chaîne et du Core, nous utilisons souvent une cible de 0 pour isoler le comportement du protocole du temps de minage.

| Composant | Principales propriétés testées |
|---|---|
| Transaction / Block | Signatures, formats, hashes et validation de la preuve de travail. |
| World State / Mempool | Vérification du solde et du nonce, détection des doublons, prévention de la double dépense et sélection des transactions. |
| Chain | Rejet des blocs invalides, branches de même longueur, changements de branche et mises à jour de l'état du monde. |
| Gossip | Fanout, HTL, suppression des doublons et récupération des éléments manquants par anti-entropy. |
| Client / Mining | Génération des transactions, incrémentation du nonce, résultats de minage valides et terminaison des processus. |
| Core | Traitement des transactions et des blocs, parents manquants et restauration des transactions après un fork. |
| Extensions | Ordre FIFO, rejet des éléments malveillants, et règles de publication et d'adoption de la chaîne privée. |

*Tableau 4 : Principales propriétés couvertes par nos tests.*

**Réconciliation après un fork.** Un test important du Core vérifie notre mécanisme de transactions différées. Deux transactions du même émetteur, avec les nonces 1 et 2, sont soumises. Dans la version obligatoire, un bloc contenant la deuxième transaction rend la première invalide. Quand une branche alternative devient strictement plus longue, les deux transactions doivent retourner dans le mempool, et l'état du monde doit correspondre à la nouvelle branche. Cela vérifie qu'une transaction temporairement invalidée par une mise à jour de la chaîne n'est pas simplement perdue.

**Gossip et validation des blocs.** Un autre test du Core livre un bloc enfant avant son parent. L'enfant doit être rejeté sans être ajouté à l'historique du gossip. Après avoir reçu le parent, le Core doit accepter l'enfant quand il est reçu à nouveau. Cela permet à l'anti-entropy de récupérer ces blocs plus tard. Des tests séparés du Gossip vérifient la récupération des éléments manquants et la suppression des doublons.

L'exécution des tests obligatoires (`mix test` depuis elixir-library) a réussi les 124 tests exécutés, et la version FIFO a réussi les 128 tests exécutés. La branche byzantine contient aussi des tests pour la preuve de travail invalide, les transactions forgées, la double dépense et une réécriture contrôlée de la chaîne. Ces tests complètent les expériences distribuées, qui évaluent les performances et le comportement en présence de pannes réseau plutôt que de prouver la correction pour toutes les exécutions possibles.
