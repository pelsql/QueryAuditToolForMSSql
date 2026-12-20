# Installation sur le producteur

Exécuter [QueryAuditToolForMSSql.Producer.sql](../../QueryAuditToolForMSSql.Producer.sql) dans `master` après [préparation](OrchestrationPowerShell.md). Garder une même connexion entre les lots GO. Le script choisit la ligne de `tempdb.dbo.ProducerOptions` correspondant à `SERVERPROPERTY('ServerName')`. Les tables de travail `#ProducerOptions` et `#ProducerActions` sont temporaires.

Les objets permanents sont de portée serveur. Le script retire le déclencheur existant, installe `FullQryAuditUser`, remplace et démarre la session `FullQryAudit`, effectue la [collecte initiale](../Architecture/ArrimageConnexionsEtSQL.md#collecte-initiale-des-connexions), puis crée le déclencheur `LogonFullQryAuditTrigger`. Le déclencheur reste autonome et n’appelle aucun module applicatif du consommateur.

La capture écrit dans le répertoire local XEL de l’instance. Le nombre de fichiers de rotation est calculé par capacité en Go × 1024 ÷ 40. Le délai de dispatch est de 15 secondes et `STARTUP_STATE=ON` demande le démarrage avec SQL Server. La capacité ne garantit pas que tous les événements seront conservés pendant une panne prolongée.

[Index documentaire](../README.md)
