# Orchestration PowerShell

[Deploy-FullQryAudit.ps1](../../Deploy-FullQryAudit.ps1) prépare un producteur et sa base par invocation. Vérifier les [prérequis](Prerequis.md) avant de lancer la préparation.

## Séquence du lanceur

1. Recevoir les paramètres combinés, se connecter au producteur, découvrir son identité et créer/alimenter `tempdb.dbo.ProducerOptions`. Cette première connexion ne lance pas l'installation de la trace.
2. Se connecter au consommateur et créer/alimenter `tempdb.dbo.ConsumerOptions`, avec la source et la base de destination dérivée.
3. Préparer la racine `AuditDirectory`, le dossier propre à l'instance `FullQryAudit_<sourceServer normalisé>`, puis son sous-répertoire `XEL` sur le producteur. Les droits et le partage visent ce XEL propre à l'instance ; ne publier le partage qu'après application des droits.
4. Lire sur le producteur le compte du **moteur SQL de l'instance auditée**, dans `sys.dm_server_services`, filtré par le `ProcessID` de cette instance.
5. Lire de même sur le consommateur le compte de son **moteur SQL**, sans le confondre avec SQL Agent.
6. Résoudre les identités Windows utiles, préparer le groupe AD entre machines, appliquer les ACL et créer le partage. Enregistrer les comptes découverts dans les tables d'installation.
7. Sur le consommateur, créer si nécessaire la base `FullQryAudit_<sourceServer normalisé>`, en FULL avec les tailles/croissances initiales de 100 Mo du modèle existant. Une base existante est réutilisée sans lui réappliquer ces réglages de fichiers.
8. Avec `-PrepareOnly`, exécuter uniquement les blocs balisés `XE DEFINITION` et `XE APPLY` du script producteur : arrêter la capture existante, supprimer sa définition puis la recréer avec les paramètres courants, sans démarrage immédiat et avec `STARTUP_STATE=ON`. Aucun login ni trigger n’est installé dans ce mode. Sans `-PrepareOnly`, exécuter le script producteur complet : installation du login, démarrage de XE avec `STARTUP_STATE=ON`, [collecte initiale](../Architecture/ArrimageConnexionsEtSQL.md#collecte-initiale-des-connexions), puis création du déclencheur LOGON.
9. Sauf `-PrepareOnly`, exécuter `QueryAuditToolForMSSql.Consumer.sql` dans la base correspondante via `Invoke-SqlQueries -Database ...`. Conserver la même connexion entre les lots `GO`.
10. Après réussite des deux scripts SQL, supprimer uniquement la ligne `WHERE sourceServer = <producteur installé>` dans `tempdb.dbo.ProducerOptions` sur la source et `tempdb.dbo.ConsumerOptions` sur le consommateur. Conserver les tables et les lignes des autres producteurs. En mode `-PrepareOnly`, ou après un échec de préparation ou d'installation, aucun nettoyage des options n'est effectué. Cette règle est appliquée et couverte par les tests simulés depuis le 8 décembre 2026.

**Mode de tests manuels :** `-PrepareOnly` termine par la redéfinition XE de l’étape 8 et conserve les options sur les deux instances. Les fichiers XEL existants ne sont pas supprimés par cette redéfinition. Les blocs XE proviennent du script producteur afin de conserver une seule définition de la capture. Il crée réellement les options, répertoires, droits, partage et base ; ce n'est pas une simulation. Après réussite, la capture reste arrêtée. Exécuter le script producteur complet dans `master` installe le login, recrée et démarre XE, recense les connexions ouvertes puis installe le déclencheur ; cette étape est nécessaire pour une première installation avant la capture des connexions. Pour les essais sur un producteur déjà installé, démarrer explicitement la session au moment prévu avec `ALTER EVENT SESSION FullQryAudit ON SERVER STATE = START;`. `STARTUP_STATE=ON` permet également le démarrage automatique au prochain démarrage de SQL Server ; il ne démarre pas la session lors de sa création. Exécuter le script consommateur séparément dans la base dérivée. Le producteur choisit sa ligne par `SERVERPROPERTY('ServerName')` ; le consommateur la choisit par `DB_NAME()`. Ne pas copier ni réécrire les paramètres pour ces exécutions manuelles.

Exemple de préparation :

```powershell
.\Deploy-FullQryAudit.ps1 `
  -SourceServer 'SQL01\ADM' `
  -ConsumerServer 'SQL-AUDIT\ADM' `
  -AuditDirectory 'D:\Audit' `
  -EmailForAlert 'dba@example.com' `
  -mailServer_name 'smtp.example.com' `
  -RetentionPeriodDays 120 `
  -MaxSpaceInGB_ForExEventSessTargetFiles 70 `
  -PrepareOnly
```

Sans `-PrepareOnly`, le lanceur utilise `Invoke-SqlQueries -InputFile` avec `-Database master` pour le [producteur](DeploiementProducteur.md) et `-Database $databaseName` pour le [consommateur](DeploiementConsommateur.md).

## Paramètres et valeurs déduites

**Transmission des paramètres retenue le 1er décembre :** PowerShell utilise `Invoke-SqlQueries.psm1` pour créer et alimenter **deux tables ordinaires distinctes**, chacune sur l'instance qui exécutera le script correspondant. La proposition de table temporaire globale `##` est abandonnée.

| Instance | Table d'installation | Contenu utile au script |
|---|---|---|
| Producteur | `tempdb.dbo.ProducerOptions` | Identité `sourceServer`, répertoire local de capture, capacité XEL et autres valeurs spécifiques à l'installation de la trace. |
| Consommateur | `tempdb.dbo.ConsumerOptions` | Identité de la source correspondante, chemin UNC, `EmailForAlert`, `mailServer_name`, `RetentionPeriodDays` et autres valeurs nécessaires à son installation. Le contexte de base est choisi par PowerShell. |

Chaque table reçoit les paramètres PowerShell propres à son script, les valeurs communes nécessaires (notamment l'identité de la source) et les valeurs découvertes ou calculées qu'il doit utiliser. Les informations réservées à l'orchestration Windows ne sont pas systématiquement copiées dans les deux tables. Aucun script ne lit la table distante de l'autre instance ; PowerShell effectue les transmissions nécessaires, sans serveur lié.

Ces tables restent disponibles après fermeture des connexions d'initialisation ; les appels suivants peuvent donc utiliser des connexions différentes. Les noms complets `tempdb.dbo.ProducerOptions` et `tempdb.dbo.ConsumerOptions` permettent de les lire quel que soit le contexte de base courant.

Il s'agit de supports d'installation, pas de dépendances du traitement en exploitation : le consommateur recopie ses options durables dans sa base. Ces tables disparaissent lors de la recréation de `tempdb` au redémarrage SQL ; une reprise d'installation doit alors les recréer et les remplir. Le lanceur crée les tables si elles manquent et insère ou actualise la ligne du producteur, identifiée par `sourceServer`. `ConsumerDatabase` est également unique dans `ConsumerOptions` pour détecter les collisions. Les lignes d'autres producteurs sont conservées et chaque script prend seulement sa ligne. Le schéma de cette première version reste à réviser ; ne pas lancer simultanément deux préparations du même producteur.

## Tableau des paramètres et valeurs dérivées

Ce tableau décrit la première version du lanceur et des scripts, encore soumise à révision. La portée indique qui utilise effectivement une valeur ; une information employée uniquement par PowerShell n'a pas à être transmise aux deux scripts SQL.

| Entrée explicite | Portée | Utilisation |
|---|---|---|
| `sourceServer` | PowerShell ; identité commune au déploiement producteur/consommateur | Instance auditée à laquelle se connecter, par exemple `SQL01\ADM`. L'identité est confirmée sur la source par `SERVERPROPERTY('ServerName')`, puis communiquée au consommateur. |
| `ConsumerServer` | PowerShell | Cible de connexion pour découvrir le service, créer la base et y installer le consommateur. |
| `AuditDirectory` | Préparation Windows et producteur | Racine locale fournie, par exemple `D:\Audit`, sous laquelle créer `FullQryAudit_<sourceServer normalisé>\XEL`. Le consommateur utilisera le chemin UNC calculé. |
| `MaxSpaceInGB_ForExEventSessTargetFiles` | Producteur | Capacité réservée aux fichiers XEL ; valeur actuelle 70 Go. Sert à calculer `max_rollover_files`. |
| `EmailForAlert` | Consommateur | Destinataire des notifications. |
| `mailServer_name` | Consommateur | Serveur SMTP utilisé pour les notifications. |
| `RetentionPeriodDays` | Consommateur | Conservation des données SQL consolidées, actuellement 120 jours par défaut. |

| Valeur découverte après connexion | Portée | Origine |
|---|---|---|
| Identité SQL du producteur | Commune | `CONVERT(sysname, SERVERPROPERTY('ServerName'))` sur le producteur ; conserver l'identité d'instance originale. |
| Hôte du producteur | Préparation Windows et calcul UNC | `SERVERPROPERTY('MachineName')` sur la source, sans suffixe d'instance. |
| Compte de démarrage du moteur producteur | Préparation Windows | `sys.dm_server_services` sur l'instance source, en ciblant son moteur SQL. |
| Compte de démarrage du moteur consommateur | Préparation Windows | Même découverte sur l'instance consommatrice. |
| Identité réseau du consommateur | Préparation Windows | Déduite du compte de démarrage et de son environnement : compte ordinateur pour un compte virtuel, ou identité du compte de domaine/gMSA. |

| Valeur calculée ou convention | Portée | Règle et exemple |
|---|---|---|
| Identifiant de source pour les noms | PowerShell et noms dérivés | Remplacer `\` et `/` par `_` : `SQL01\ADM` → `SQL01_ADM` ; vérifier les collisions. |
| Répertoire local XEL | Producteur et préparation Windows | Racine + `\FullQryAudit_<sourceServer normalisé>\XEL` : `D:\Audit\FullQryAudit_SQL01_ADM\XEL`. |
| Nom du partage | Préparation Windows | `FullQryAudit_` + identifiant de source : `FullQryAudit_SQL01_ADM`. |
| Répertoire UNC des XEL | Consommateur et préparation Windows | Hôte producteur + partage : `\\SQL01\FullQryAudit_SQL01_ADM`. Ce partage expose directement le répertoire XEL. |
| Base de destination | PowerShell ; contexte du consommateur | `FullQryAudit_` + identifiant de source : `FullQryAudit_SQL01_ADM`. Le SQL consommateur utilise la base courante. |
| Tâche SQL Agent | Consommateur | Nom dérivé de la base de destination ; actuellement `DB_NAME()`. |
| Planifications SQL Agent | Consommateur | Base + `AutoStart` / `AutoRestart`, selon la convention de la copie actuelle. |
| Profil et opérateur Mail | Consommateur | Base + `_EmailProfile` / `_Operator`. Le compte Mail est également dérivé de l'instance consommatrice et de la base. |
| Session XE, déclencheur et login | Producteur | Noms fixes actuels : `FullQryAudit`, `LogonFullQryAuditTrigger`, `FullQryAuditUser` ; ils sont locaux à l'instance productrice. |
| Préfixe des fichiers | Commun aux deux scripts SQL | `FullQryAudit` : le producteur écrit avec ce préfixe, le consommateur recherche `FullQryAudit*.xel`, indépendamment du nom de sa base. |
| Fichier cible de capture | Producteur | Répertoire local XEL + `\FullQryAudit.xel` ; les suffixes des fichiers réels sont ajoutés par XE. |
| Nombre maximal de fichiers | Producteur | Capacité XEL en Go × 1024 ÷ 40, pour des fichiers configurés à 40 Mo ; actuellement 1 792 pour 70 Go. |

Les réglages internes existants (fichiers de 40 Mo, dispatch XE de 15 secondes, paramètres SMTP supplémentaires, etc.) restent des valeurs par défaut à revoir si nécessaire, sans en faire systématiquement des arguments PowerShell. Le compte de démarrage consommateur sert à préparer l'accès SMB ; il n'est pas un paramètre de fonctionnement du script SQL producteur. La durée de rétention SQL et la capacité du répertoire XEL sont deux choix distincts.

## Module PowerShell

`Invoke-SqlQueries.psm1` accepte une chaîne SQL ou un fichier et conserve une connexion entre les lots d'un appel. L'orchestrateur sélectionne explicitement la base et demande l'arrêt sur erreur. La journalisation des instructions nécessite -Verbose ; les secrets doivent être exclus des journaux.

Les points précédemment relevés restent présents dans le module examiné : variable `$pwds` au lieu de `$Pwd` dans la branche SQL authentication, découpage dépendant de CRLF et des lignes GO, fermeture des ressources à garantir sur exception, variables globales d'erreur et fusion des flux avec OutputLogFileName. Invoke-SqlQueriesWithLog est vide. Aucun correctif du module n'est apporté dans cette mise à jour documentaire.

Le [test de séquence](../../MiscTests/Test-DeploymentSequence.ps1) simule les appels externes. Les résultats ne valident pas l’accès SMB réel.

[Index documentaire](../README.md)
