# FullQryAudit — Index documentaire

Le producteur capture les événements sur son disque local. Un serveur SQL Server Standard dédié lit les XEL par UNC et traite chaque source dans une base distincte. Le but est de réduire la charge sur les serveurs audités.

Pour reprendre une séance, choisir le sujet ci-dessous et consulter les objets cités dans sa fiche. Pour une revue générale, commencer par les [travaux restants](Evolution/TravauxRestants.md). Les fiches de lecture, de reprise et de suppression ont été révisées le 15 décembre 2026. Les plans d’essais indiquent ce qui reste à vérifier.

**Avant un essai manuel**, tenir compte de la boucle de suppression XEL active dans la procédure, même lorsque la tâche Agent est désactivée. L’installation SQL consommatrice suppose un schéma neuf.

## Architecture

| Document | À consulter pour |
|---|---|
| [FullQryAudit — Évolution, raisons, opportunité et décisions](Architecture/EvolutionProducteurConsommateur.md) | Pourquoi séparer les rôles et choisir Standard ? Express, YourSqlDba et Log Analytics. |
| [Architecture producteur-consommateur](Architecture/ArchitectureProducteurConsommateur.md) | Flux XEL, rôles, isolation des sources et capacité. |
| [Lecture incrémentale avec GetNextEvents](Architecture/CollecteIncrementaleGetNextEvents.md) | Priorités, fichiers restaurés, modes de lecture, `fileOffsetNextEvents` et `CurrentOrNewerfileOffset`. |
| [Checkpoints et reprise transactionnelle](Architecture/GestionCheckpointsEtReprise.md) | Tampons, #Tmp, Committed, transaction et reprise après incident. |
| [Cycle de vie des fichiers XEL](Architecture/GestionCycleDeVieFichiersXel.md) | Énumération, date FILETIME, successeur, suppression et reprise. |
| [Identification des exécutions XE](Architecture/IdentificationSessionsXE.md) | Séquence 1, rotations, SessionStartTime, précision et dédoublonnage. |
| [Arrimage des connexions et des requêtes SQL](Architecture/ArrimageConnexionsEtSQL.md) | Origine des IP, SPID réutilisés, événements LOGON et collecte initiale. |

## Déploiement

| Document | À consulter pour |
|---|---|
| [Prérequis du déploiement](Deploiement/Prerequis.md) | Connexions Windows, privilèges SQL, AD et préparation des hôtes. |
| [Orchestration PowerShell](Deploiement/OrchestrationPowerShell.md) | Paramètres, conventions, tempdb, -PrepareOnly et séquence d’installation. |
| [Installation sur le producteur](Deploiement/DeploiementProducteur.md) | Login, déclencheur autonome et capture XE locale. |
| [Installation sur le consommateur](Deploiement/DeploiementConsommateur.md) | Contexte de base, ConfigMemory, Agent, Mail et schéma neuf. |
| [Bascule d’une installation existante](Deploiement/MigrationInstallationExistante.md) | Historique sur la source, frontière de reprise et installation partielle. |
| [Sécurité et accès aux fichiers XEL](Deploiement/SecuriteEtAccesXel.md) | Comptes de service, groupe AD, droits NTFS et SMB, tests d’accès. |

## Validation

| Document | À consulter pour |
|---|---|
| [Essais de lecture incrémentale](Validation/TestsLectureIncrementale.md) | Observation du 9 décembre sur un XEL actif et limites du test. |
| [Essais de reprise et de suppression](Validation/TestsRepriseEtSuppression.md) | Scénarios à valider avec la procédure intégrée. |
| [Mesure de la charge](Validation/TestsPerformance.md) | Comparaison avant et après migration, débit et rattrapage. |

## Évolution

| Document | À consulter pour |
|---|---|
| [Historique des décisions et des versions](Evolution/HistoriqueVersions.md) | Repères datés, ancienne version combinée et découpage. |
| [Travaux restants](Evolution/TravauxRestants.md) | Écarts avec le code, décisions ouvertes et validations prioritaires. |

## Fichiers de travail

[Lanceur PowerShell](../Deploy-FullQryAudit.ps1) · [Producteur SQL](../QueryAuditToolForMSSql.Producer.sql) · [Consommateur SQL](../QueryAuditToolForMSSql.Consumer.sql) · [Module SQL](../Invoke-SqlQueries.psm1)

Les [archives Log Analytics](../historique/log-analytics/README.md) décrivent une avenue abandonnée.
