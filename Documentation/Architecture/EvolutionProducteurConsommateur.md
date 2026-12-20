# FullQryAudit — Évolution, raisons, opportunité et décisions

Décision d’architecture du 30 novembre 2026. État du projet vérifié le 14 décembre 2026.

**Objectif principal — diminuer la charge sur chaque serveur audité.** Chaque instance source conserve la capture. Une seule instance SQL Server Standard dédiée prend en charge le traitement et la conservation des événements de tous les producteurs. Chaque producteur dispose de sa propre base et de sa propre tâche SQL Server Agent sur le consommateur.

## Pourquoi séparer la capture du traitement

Dans la version historique, le serveur audité produisait les fichiers Extended Events (XEL), les relisait, décodait le XML et rapprochait chaque requête des informations de connexion. Ce rapprochement est né d'une problématique particulière, qui demeure, et consiste à obtenir les adresses IP des connexions, information non disponible dans chaque évènement. Il assurait aussi les écritures dans `dbo.FullAudit`, l’entretien des index, la journalisation des transactions et les purges. Toutes ces opérations partageaient les ressources des applications auditées.

La lecture et l’extraction XML sont des candidates importantes au déplacement de la charge CPU. Même avec une seule boucle de traitement par source, le coût dépend du volume et du contenu des événements. Le nombre de requêtes exécutées par minute ne mesure pas ce coût. Une partie de la durée de la boucle correspond aussi à de l’attente.

Le producteur conserve le coût du déclencheur LOGON, de la capture XE, des écritures locales et du service des lectures SMB. Le consommateur concentre les coûts de traitement, de stockage et de sauvegarde. **Le gain attendu porte sur la charge des producteurs. Il reste à le mesurer à volume comparable.**

## Trois avenues étudiées pour le consommateur

Les trois avenues permettent de déplacer le traitement hors des serveurs audités. Elles diffèrent surtout par le lieu de conservation de l’historique et par ce qui autorise sa suppression.

| Avenue | Conservation et consultation | Nettoyage envisagé | Décision |
|---|---|---|---|
| SQL Server Standard dédié | Une base permanente par producteur. Requêtes directement sur `dbo.FullAudit`. | Purger les lignes échues par lots en fonction de leur date. | **Retenue.** Les outils disponibles réduisent le code à développer et facilitent la maintenance automatisée avec YourSqlDba. |
| SQL Server Express avec bases par période | Créer les bases au fil des périodes, y transférer les données de la base active et les réunir dans une vue par producteur. | Nettoyer la base active après vérification du transfert. Actualiser la vue à chaque ajout ou retrait de période, puis supprimer les bases entièrement échues. | **Écartée pour cette version.** |
| Consommateur SQL avec export vers Azure Monitor Logs | Exporter régulièrement les données SQL pour limiter la taille de chaque fichier JSON. Consulter l’historique dans Log Analytics. | Libérer le stockage SQL selon le protocole d’export et supprimer les fichiers locaux après confirmation de réception. | **Abandonnée après discussion avec le client.** Compte tenu du volume à conserver et du modèle de facturation de Log Analytics, le coût risquait de rester élevé. |

## SQL Server Standard — conserver le modèle de traitement

Le client souhaite conserver l’essentiel du fonctionnement SQL existant. Standard permet de garder une table d’audit par source, la consolidation en T-SQL, les tâches SQL Server Agent et les alertes Database Mail. Le changement principal est l’emplacement du traitement. L’ajout d’une source entraîne la création d’une base et d’une tâche, sans création régulière de nouvelles bases au fil du temps.

Le compromis est le coût de l’édition Standard et d’un serveur capable d’absorber la charge cumulée. La purge par lignes consomme des ressources et génère des écritures dans le journal. Les bases, leurs index, leurs journaux et leurs sauvegardes restent à dimensionner. Les deux plus gros audits représentaient ensemble environ 1,3 To pour 120 jours lors des échanges avec le client. Cet ordre de grandeur décrit les bases existantes. Il ne permet pas de déduire directement le débit XEL ou la taille d’un export JSON.

## SQL Server Express — répartir l’historique entre plusieurs bases

L’attrait d’Express était de réduire les coûts de licence tout en conservant une interrogation SQL. Pour **SQL Server 2025 Express**, la limite de taille relationnelle est de **50 Go par base**. Cette édition ne fournit ni SQL Server Agent ni Database Mail. Les limites dépendent de la version. Voir le [tableau Microsoft des éditions SQL Server 2025](https://learn.microsoft.com/en-us/sql/sql-server/editions-and-components-of-sql-server-latest?view=sql-server-ver17).

Une base par producteur ne résout donc pas le problème d’une source dont l’historique dépasse à lui seul cette limite. L’avenue étudiée consistait à transférer les données vers des bases nommées par jour ou par plage horaire, puis à actualiser une vue unifiée par producteur. Si une journée pouvait dépasser la capacité disponible, il fallait raccourcir la période et prévoir une marge pour les index et les pointes d’activité.

L’expiration d’une période complète aurait permis de retirer sa branche de la vue puis de supprimer sa base, évitant les suppressions rangée par rangée pour cette période. Une période à cheval sur la limite de rétention aurait exigé un choix entre la conserver un peu plus longtemps et purger une partie de ses lignes.

Cette approche aurait nécessité de coordonner le transfert, la mise à jour de la vue et la reprise après interruption. Il aurait aussi fallu traiter les événements tardifs, sauvegarder les bases et remplacer les fonctions d’Agent et de Database Mail. L’ordonnancement, la surveillance, les relances et les alertes auraient demandé du code supplémentaire, à déployer principalement par PowerShell. La complexité d’exploitation a pesé davantage que l’économie de licence. Aucun mécanisme de rotation de bases ou de vue unifiée n’a été intégré.

L’absence de SQL Server Agent aurait également compliqué l’utilisation de **YourSqlDba** pour la maintenance des bases d’audit. Il aurait fallu prévoir un autre moyen de planifier et de lancer les opérations de maintenance. Avec Standard, l’équipe peut conserver son mode de fonctionnement habituel avec YourSqlDba et SQL Server Agent.

## Log Analytics — externaliser l’historique

Cette piste permettait de garder `FullAudit` petite, notamment avec Express. L’objectif de disponibilité rapide des journaux a fait évoluer l’idée d’un export quotidien vers des exports fréquents, éventuellement à la minute. La fréquence et le découpage définitifs n’ont pas été arrêtés.

Le [prototype PowerShell](../../historique/log-analytics/Export-FullAuditToJsonLines.ps1) explorait un export JSON Lines en UTF-8. Le scénario prévoyait la collecte par Azure Monitor Agent selon une règle de collecte de données (DCR), puis une vérification distincte dans Log Analytics. Un nombre égal de lignes ne garantit pas à lui seul l’intégrité du lot, car un doublon peut masquer une omission.

Il restait à coordonner la reprise des fichiers partiels, les limites de taille des champs, la validation de réception et la libération des données locales. Le moment exact de la purge SQL dépendait de la garantie apportée par la copie locale et par la réception distante. La décision de conserver les données dans SQL a supprimé cette chaîne du périmètre. Les [prototypes et notes historiques](../../historique/log-analytics/README.md) ne sont pas des prérequis du déploiement retenu.

La décision est mise en œuvre dans les [scripts scindés](ArchitectureProducteurConsommateur.md). Les [écarts connus](../Evolution/TravauxRestants.md) et le [plan de mesure](../Validation/TestsPerformance.md) permettent de suivre sa validation.

[Index documentaire](../README.md)
