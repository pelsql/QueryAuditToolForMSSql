# Architecture producteur-consommateur

Séparer la capture des événements de leur traitement. Plusieurs instances SQL Server produisent les traces ; une instance SQL Server dédiée les lit, les consolide et conserve les résultats.

Le modèle historique regroupait ces responsabilités sur le serveur audité. Les scripts scindés conservent le mécanisme de capture et déplacent le traitement et le stockage final sur le consommateur.

## Décisions confirmées

| Sujet | Décision |
|---|---|
| Capture | Sur chaque serveur source, avec Extended Events et le déclencheur de connexion nécessaire à l'identification de l'origine des requêtes. |
| Fichiers de trace | Écriture sur le disque local du producteur. |
| Lecture | Depuis le consommateur, par chemin UNC vers le partage du producteur. |
| Transport des événements | Lecture des fichiers via SMB, sans transport par requête SQL distante. |
| Consommateur | Un seul serveur SQL Server Standard, distinct des producteurs. |
| Stockage final | Une base `FullQryAudit_<sourceServer normalisé>` par producteur, par exemple `FullQryAudit_SQL01_ADM`. |
| Exécution | Une tâche SQL Agent indépendante par producteur, exécutée dans sa base de destination. |
| Déploiement | Orchestration PowerShell utilisant `Invoke-SqlQueries.psm1`, avec connexions SQL directes en authentification Windows et privilèges `sysadmin` sur les deux instances. Aucun serveur lié. |
| Pilotage en exploitation | Le consommateur ne démarre ni n'arrête la capture ou le déclencheur LOGON du producteur. |
| Historique existant | Conservé sur les serveurs d'origine ; l'utilisateur décide de son devenir. |
| Installation des tables | Schéma neuf : créations inconditionnelles des tables, index et séquence. Pas de conversion ni de renommage automatique des anciennes tables. Nettoyage des anciens modules et jobs conservé. |

## Répartition actuelle

| Responsable | Objets et opérations |
|---|---|
| [Deploy-FullQryAudit.ps1](../../Deploy-FullQryAudit.ps1) | Recevoir les paramètres, découvrir les instances et comptes de service, calculer les noms et chemins, préparer les options, répertoires, ACL, partage et base consommatrice ; exécuter les deux scripts dans leur contexte ; nettoyer les seules options de la source après succès complet. |
| [QueryAuditToolForMSSql.Producer.sql](../../QueryAuditToolForMSSql.Producer.sql) | Dans master : lire ses options, installer le login FullQryAuditUser, le déclencheur LogonFullQryAuditTrigger et la session XE FullQryAudit. Préparer et exécuter localement les commandes de capture. |
| [QueryAuditToolForMSSql.Consumer.sql](../../QueryAuditToolForMSSql.Consumer.sql) | Dans la base propre au producteur : configuration, tables/index/séquence, modules de lecture et consolidation, checkpoints, rétention, journalisation, Mail et tâche SQL Agent. Le script ne crée ni ne sélectionne lui-même sa base. |
| Moteur SQL producteur | Écrire les XEL dans le répertoire local de son instance et émettre les informations LOGON dans les événements capturés. |
| Moteur SQL consommateur | Énumérer et lire les XEL par UNC, consolider les données et gérer les checkpoints dans sa base ; supprimer les fichiers admissibles hors transaction. |
| Exploitant | Effectuer la bascule, valider les accès et la chaîne de traitement, activer la tâche après essais, gérer les sauvegardes et la capacité. Décider du devenir des anciennes données sur les sources. |

Le producteur n'a pas besoin d'une base applicative de consommation pour son déclencheur : les informations de connexion voyagent dans les XEL.

## Un traitement par source

Chaque traitement s'exécute sur le consommateur SQL Server Standard et travaille dans la base de sa source. Il reprend la logique de boucle continue et de redémarrage du traitement existant, au moyen d'une tâche SQL Agent distincte par producteur. Les noms des tâches, leurs étapes et la base d'exécution doivent permettre leur coexistence sur une seule instance.

Ce choix permet d'arrêter, de relancer et de diagnostiquer une source indépendamment. Une erreur de lecture sur une source ne doit pas arrêter les autres tâches.

Les tâches partagent néanmoins les ressources du consommateur : réseau, processeur, mémoire, stockage et journaux de transactions. Une limitation de concurrence pourra être ajoutée si les mesures la justifient.

Protection proposée : un verrou applicatif par base pour interdire deux traitements simultanés de la même trace, y compris lors d'un lancement manuel. Ce mécanisme reste à implémenter.

## Disponibilité et capacité

L'écriture locale découple la capture de la disponibilité du consommateur. Une interruption réseau retarde le traitement plutôt que de rendre immédiatement indisponible la cible d'écriture.

Cette autonomie dépend de la capacité locale. Il faut dimensionner le répertoire de trace selon le débit produit et la durée d'interruption à absorber, et surveiller l'espace libre ainsi que le retard de consommation. La politique de rollover doit être cohérente avec cette durée : elle ne doit pas supprimer silencieusement des fichiers encore nécessaires au traitement.

Le stockage final reste dans `dbo.FullAudit`, dans chaque base du consommateur. Conserver la rétention et la purge SQL du modèle existant, sans les conditionner à un export. Le code examiné utilise 120 jours et des suppressions par lots d'au plus 100 000 lignes ; la durée à appliquer reste un paramètre à confirmer par source. Dimensionner les bases, index, journaux de transactions, sauvegardes et ressources communes du serveur Standard pour l'historique conservé. Les propositions de TRUNCATE/réinsertion après export ne font plus partie de la cible. La définition actuelle de `FullAudit` ne comporte pas de colonne identité.

Une perte du disque source peut faire perdre les fichiers non encore consommés. Le choix de lecture UNC accepte cette limite en échange de l'indépendance de la capture vis-à-vis du serveur dédié.

- Une panne du consommateur commun peut retarder toutes les sources. Chaque producteur continue d’écrire dans la limite de sa capacité locale. Le réglage par défaut de 70 Go donne 1 792 fichiers de rotation configurés à 40 Mo. Il faut comparer cette capacité au débit de pointe et au délai de rattrapage. Une rotation trop rapide peut éliminer des fichiers non lus. La capture utilise aussi `ALLOW_SINGLE_EVENT_LOSS`.

Les [règles de reprise](GestionCheckpointsEtReprise.md) et le [nettoyage des XEL](GestionCycleDeVieFichiersXel.md) déterminent quand un fichier peut disparaître. La rétention SQL s’applique séparément aux événements consolidés.

[Index documentaire](../README.md)
