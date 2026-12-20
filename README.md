# QueryAuditToolForMSSQL

[Technical documentation / Documentation technique](Documentation/README.md)

Version 3.0.0 **[Version Française](#queryaudittoolformssql-français)**

Click **[here](#version-history)** for Version History

## Why Another Query Audit Tool?

The SQL client used by programs allows modification of the program name that appears in SQL connections. This can be useful, for example, to replace a generic engine name (such as an Apache or IIS server) with the name of the web application in the Dynamic Management View that lists active sessions. The same applies to the client machine name, which can be modified for practical reasons, especially when multiple instances of an application are running on different servers in a pool. In such cases, it is more relevant to see a name specific to the server pool rather than individual addresses.

However, SQL Server does not allow both the real source IP address and the substitution name provided at connection time to be obtained. This limitation also applies to the program name that sends the query. If this information were available simultaneously, this script would not be necessary.

None of the existing SQL audit tools address this issue:

- **SQL Profiler**, based on SQL Trace (now discouraged due to its performance impact).
- **Extended Events**, which replaces SQL Profiler, offering better performance and flexibility.
- **Server Audit**, based on Extended Events, and thus subject to the same limitations.

## How Does This Audit Tool Stand Out?

- Every audit tool must identify who made the query, which the tools mentioned above do. The connected user's name cannot be altered, which is essential for audit reliability.
- Although the program name behind the connection cannot be corrected, it is crucial to retrieve the source IP address of the query. Standard tools cannot provide this information directly, but it can be obtained via a login trigger that is installed with this tool.
- This tool combines and consolidates information from Extended Events (query, connection number, login name, execution time, event sequence) with the source IP address obtained from the login trigger.
- Reliable query auditing requires recording them on disk, allowing for later retrieval. Other audit targets may result in lost events.
- To ensure data retention, it is essential to manage audit files programmatically rather than allowing them to disappear with the "rollover" option. Without programmatic management, the disk may become full. The script handles the deletion of files whose contents have been processed.
- The continuous automation of file content retrieval provides a user-friendly interface in the form of a SQL table rather than requiring post-processing via XQuery in SQL. The query information is then reconciled with that intercepted by the login trigger.
- Each producer has a dedicated database on the consumer. Query `dbo.FullAudit` in `FullQryAudit_<source>` to review statements.

[Deploy-FullQryAudit.ps1](Deploy-FullQryAudit.ps1) installs the [producer](QueryAuditToolForMSSql.Producer.sql) and [consumer](QueryAuditToolForMSSql.Consumer.sql). Use a fresh consumer schema. See the [deployment guide](Documentation/Deploiement/OrchestrationPowerShell.md) before running either script.

- It is based on the use of SQL Server Extended Events and a login trigger.
- It traces complete queries (excluding individual SQL module queries (stored procedures, functions, triggers), although this can be implemented at low cost).
- It logs the audit of queries, as well as the query's IP origin, the user who executed it, the time of completion, the program that launched it, and the database context in which it was executed.
- The trace is recorded in external files, retrieved and processed before being inserted into the database.
- The SQL script manages processed audit files and deletes them to avoid excessive space consumption.
- The consumer reads XEL files over SMB. Only one consumer should process a given source because it deletes completed files.
- The SQL Server Agent job is disabled at installation. On Express, start `dbo.CompleteQueryAuditWithConnectionInfo` manually.
- Configure retention with `RetentionPeriodDays` and schedule regular backups.
- Data integrity follows standard database management rules, such as choosing the recovery model and performing log backups. By default, the recovery model is full, requiring regular log backups, as is typically the case for most production databases.

### Successful Quality Tests:

- **Intensive Load Tests:** 20 simultaneous processes producing thousands of connections and queries (4,000 each), some reusing session numbers. These tests verified that the consolidation accounts for the temporal distance of events, correctly associating session information with the queries executed. The tool relies on the session number and event sequence specific to login events.
- **Forced Stop/Restart:** Resilience testing in case of interruption during intense processing. No audit file queries were lost during consolidation. All queries were verified to be present in the final audit.

### Future Improvement Plans:

- Trace individual SQL module queries.

# Version History

---

- **Version 3.0.0** — Separate capture from processing, record existing connections during installation and resume XEL processing from committed buffer offsets.

- **Version 2.8.3**:
  - This version brings improvment in code clarity and improve logging needed for quick diagnostics.
---

- **Version 2.8.2** :\
  - This version improves the method for modifying administrative parameters. See **"OptionsToSetByUser"** at the beginning of the script.
---

- **Version 2.8.1** :\
  - Fix. Some XML data must be converted to bigInt instead of Int

---

- **Version 2.8**:\
  - This version introduces the ability to store administrative settings, making it unnecessary to reinitialize them during future updates on servers where the script has already been executed. The goal is to simplify updates by enabling users to retrieve and execute the latest script without needing to reconfigure administrative settings. Refer to #YourConfig near the beginning of the script and the explanatory comment above for more details.


# QueryAuditToolForMSSQL (Français)

Version 3.0.0
Cliquer **[ici](#historique-des-versions)** pour l'historique des versions

## Pourquoi un autre outil d'Audit de requête?

Le client SQL utilisé par les programmes permet de modifier le nom de programme qui apparaît dans les connexions SQL. Cela peut être utile, par exemple, pour remplacer un nom générique d'engin (comme un serveur Apache ou IIS) par le nom de l'application Web dans la Dynamic Management View qui énumère les sessions actives. Il en va de même pour le nom du poste client, qui peut être modifié pour des raisons pratiques, notamment lorsque plusieurs instances d'une application s'exécutent sur des serveurs différents d'un pool. Dans ce cas, il est plus pertinent de voir un nom spécifique au pool de serveurs plutôt que des adresses individuelles.

Cependant, SQL Server ne permet pas d'obtenir à la fois l'adresse IP réelle d'origine et le nom de substitution fourni au moment de la connexion. Cette limitation s'applique également au nom du programme qui envoie la requête. Si ces informations étaient disponibles simultanément, ce script n'aurait pas lieu d'être.

Aucun des outils d'audit SQL existants ne résout ce problème :

- **SQL Profiler**, basé sur SQL Trace (désormais déconseillé en raison de son impact sur les performances).
- **Extended Events**, qui remplace le Profiler SQL, offrant plus de performance et de flexibilité.
- **Server Audit**, basé sur Extended Events, et donc sujet aux mêmes limitations.

## En quoi cet outil d'audit se distingue-t-il ?

- Tout outil d'audit doit identifier l'auteur de la requête, ce que font les outils mentionnés ci-dessus. Le nom de l'utilisateur connecté ne peut déjà pas être altéré, ce qui est essentiel pour la fiabilité de l'audit.
- Bien que le nom de programme derrière la connexion ne puisse être corrigé, il est crucial de pouvoir retrouver l'adresse IP source de la requête. Les outils standards ne peuvent pas fournir cette information directement, mais elle peut être obtenue via un déclencheur de logon qui est installé avec cet outil.
- Cet outil combine et consolide les informations issues des Extended Events (requête, numéro de connexion, nom de login, temps d'exécution, séquence de l'événement) avec l'adresse IP d'origine obtenue par le déclencheur de logon.
- L'audit infaillible des requêtes nécessite leur enregistrement sur disque, ce qui permet une récupération ultérieure. Les autres cibles de l'audit permettent de "perdre" des évènements.
- Pour garantir la conservation des données, il est essentiel de gérer les fichiers d'audit manuellement, plutôt que de les laisser disparaître avec l'option de "rollover". Sans gestion manuelle, on risque de saturer le disque. Le script se charge de supprimer les fichiers dont le contenu a été traité.
- La récupération du contenu de ces fichiers est automatisée en continu, offrant une interface conviviale sous forme de table SQL plutôt que nécessitant un traitement postérieur via XQuery en SQL. L'information sur la requête est ensuite conciliée avec celle interceptée par le déclencheur de logon.
- Chaque producteur dispose de sa propre base sur le consommateur. Les requêtes sont consultables dans `dbo.FullAudit` de la base `FullQryAudit_<source>`.

[Deploy-FullQryAudit.ps1](Deploy-FullQryAudit.ps1) installe le [producteur](QueryAuditToolForMSSql.Producer.sql) et le [consommateur](QueryAuditToolForMSSql.Consumer.sql). Prévoir un schéma consommateur neuf. Consulter le [guide de déploiement](Documentation/Deploiement/OrchestrationPowerShell.md) avant de lancer les scripts.

- Il est basé sur l'utilisation des Extended Events de SQL Server et d'un déclencheur sur login.
- Il trace les requêtes complètes (à l'exception des requêtes individuelles des modules SQL (stored procedures, fonctions, déclencheurs), bien que cela soit réalisable à peu de frais).
- Il consigne l'audit des requêtes, ainsi que l'origine IP de la requête, l'utilisateur qui l'a exécutée, le moment de sa terminaison, le programme l'ayant lancée et le contexte de la base de données.
- La trace est enregistrée dans des fichiers externes, récupérés et traités avant d'être insérés dans la base de données.
- Le script SQL gère les fichiers d'audit traités et les supprime pour éviter une consommation excessive d'espace.
- Le consommateur lit les fichiers XEL par SMB. Affecter une source à un seul consommateur à la fois, car il supprime les fichiers traités.
- La tâche SQL Server Agent est désactivée à l’installation. Sur Express, lancer `dbo.CompleteQueryAuditWithConnectionInfo` manuellement.
- Régler la rétention avec `RetentionPeriodDays` et planifier des sauvegardes régulières.
- L'intégrité des données suit les règles standard de gestion de bases de données, telles que le choix du mode de récupération et les sauvegardes de journaux. Par défaut, le mode de récupération est complet, nécessitant des sauvegardes régulières des journaux.

Tests de qualité réussis:
- **Tests de charge intense :** 20 processus simultanés produisant des milliers de connexions et de requêtes (4 000 chacun), certaines réutilisant des numéros de session. Ces tests ont vérifié que la consolidation tient compte de la distance temporelle des événements, associant correctement les informations des sessions actives au moment des requêtes. L'outil s'appuie sur le numéro de session et la séquence d'événements propres aux événements de login.
- **Arrêt/redémarrage forcé :** Test de la résilience en cas d'interruption en traitement intense. Aucune requête des fichiers d'audit n'est perdue lors de la consolidation. Toutes les requêtes ont vérifiées comme étant présentes dans l'audit final.

### Planification d'améliorations futures:
- Traçage des requêtes individuelles des modules SQL.

# Historique des versions

---

- **Version 3.0.0** — Séparation de la capture et du traitement, collecte des connexions déjà ouvertes à l’installation et reprise des XEL à partir du dernier tampon validé.

- **Version 2.8.3** :
  - Cette version améliore la méthode de modification des paramètres administratifs. Voir "OptionsToSetByUser" en début de script. Pour plus d'explications consulter le release de la version 2.8.1. En plus apporte des améliorations à la clarté du code et à la journalisation pour faciliter les diagnostics rapides.

---
- **Version 2.8.2** :\
  - Cette version améliore la méthode de modification des paramètres administratifs. Voir "OptionsToSetByUser" en début de script.

---
- **Version 2.8.1** :\
  - Fix. L'extraction xml de certaines données devait se faire en mode Bigint

---

- **Version 2.8** :\
  - Cette version introduit la capacité de mémoriser les paramètres administratifs, rendant inutile leur réinitialisation lors des futures mises à jour sur les serveurs où le script a déjà été exécuté. L'objectif est de simplifier les mises à jour en permettant aux utilisateurs de récupérer et d'exécuter le dernier script sans avoir à reconfigurer les paramètres administratifs. Consultez #YourConfig près du début du script et le commentaire explicatif ci-dessus pour plus de détails.

---
