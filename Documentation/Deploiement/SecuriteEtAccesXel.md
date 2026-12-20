# Sécurité et accès aux fichiers XEL

## Accès du serveur consommateur aux fichiers Extended Events (.XEL)

**Date :** 29 novembre 2026\
**Projet :** FullQryAudit\
**Statut :** architecture retenue ; validation locale et SMB sur une même machine réussie ; validation entre deux serveurs du domaine à effectuer.

**Cadrage actualisé le 30 novembre 2026 :** le consommateur de production est un seul serveur SQL Server Standard, avec une base FullQryAudit distincte et une tâche SQL Agent par producteur. La piste Log Analytics est abandonnée. Les essais sur SQL2K25EXP ci-dessous restent valables pour les accès Windows/SMB ; ils ne constituent pas un choix de SQL Express pour la production.

## 1. Objectif

Déporter le traitement des fichiers Extended Events (`.xel`) vers une instance SQL Server située sur un serveur consommateur, afin de réduire la charge de traitement sur les instances SQL Server de production.

Le serveur producteur continue de capturer les événements et de les écrire dans des fichiers XEL sur un disque local. Le consommateur accède à ces fichiers à travers un partage SMB, les lit au moyen de `sys.fn_xe_file_target_read_file`, effectue leur traitement et les enregistre dans sa propre base de données. Il supprime ensuite les fichiers dont le traitement est terminé et confirmé, à l'exclusion de ceux encore utilisés par le producteur.

L'objectif de cette note est de définir le modèle d'accès Windows nécessaire à cette architecture, sans introduire de gestion de mots de passe dans le code de FullQryAudit.

## 2. Architecture retenue

```text
Serveur producteur                         Serveur consommateur
SQL Server / Extended Events               SQL Server Standard
          |                                           |
          v                                           |
Répertoire local des fichiers XEL                     |
          |                                           |
          +----- Partage SMB / chemin UNC <------------+
                    Lecture et suppression
```

- Le producteur écrit directement sur son disque local ; il ne dépend pas du réseau pour la capture Extended Events.
- Le consommateur accède au partage par un chemin UNC, par exemple `\\SRV-PROD\Sql2k19FullQryAudit`.
- Le même consommateur peut accéder aux partages de plusieurs producteurs.
- Le nettoyage est réalisé par le consommateur, au travers de son instance SQL Server, plutôt que par une tâche PowerShell planifiée utilisant un compte Windows distinct.

## 3. Observations effectuées dans l'environnement de développement

Les essais ont été réalisés sur la machine `MAURICESQL`, avec deux instances distinctes :

| Rôle | Instance | Compte de service Windows |
| --- | --- | --- |
| Producteur | `SQL2K19` | `NT SERVICE\MSSQL$SQL2K19` |
| Consommateur | `SQL2K25EXP` | `NT SERVICE\MSSQL$SQL2K25EXP` |

Répertoire local : `D:\_Tmp\FullQryAudit`\
Partage SMB : `\\MAURICESQL\Sql2k19FullQryAudit`

### 3.1. Pourquoi le producteur pouvait initialement écrire sans autorisation explicite

Le compte de service de SQL2K19 n'apparaissait pas explicitement dans les ACL NTFS du répertoire. Cependant, les permissions héritées accordaient au groupe `BUILTIN\Utilisateurs` les droits `Write, ReadAndExecute, Synchronize`.

L'exécution de la commande suivante à partir de SQL2K19, en tant que `sysadmin`, a confirmé que ce groupe figurait bien dans le jeton de sécurité effectif du compte de service :

```sql
EXEC xp_cmdshell 'whoami /all';
```

Le compte de service bénéficiait donc de droits indirects par appartenance à ce groupe. L'onglet *Effective Access* de Windows avait pourtant affiché une absence de droits pour le compte sélectionné. La cause exacte de cet écart n'a pas été établie ; une différence entre l'évaluation de l'identité et le jeton réel du processus est une explication plausible.

Cette situation a motivé l'adoption de permissions explicites et reproductibles, indépendantes des droits généraux hérités du disque ou du répertoire parent.

### 3.2. Permissions locales et validation

L'héritage des permissions du répertoire parent a été désactivé. Les droits de `BUILTIN\Utilisateurs` et de `CREATOR OWNER` ont été retirés de la DACL du répertoire de test. Les permissions suivantes ont été appliquées explicitement et propagées aux fichiers et sous-répertoires :

| Identité | NTFS |
| --- | --- |
| `NT AUTHORITY\SYSTEM` | Full Control |
| `BUILTIN\Administrateurs` | Full Control |
| `MAURICESQL\Maurice` | Full Control |
| `NT SERVICE\MSSQL$SQL2K19` | Modify |
| `NT SERVICE\MSSQL$SQL2K25EXP` | Modify |

Un script PowerShell indépendant a confirmé la conformité des ACL, de leur propagation et des comptes de démarrage des deux services SQL Server. Au moment de cette vérification, neuf fichiers et deux sous-répertoires étaient conformes.

Les tests fonctionnels ont ensuite confirmé :

- La création, la lecture et la suppression d'un fichier temporaire par SQL2K25EXP.
- La création d'un fichier par SQL2K19, suivie de sa lecture et de sa suppression par SQL2K25EXP.
- L'accès au répertoire par le partage SMB depuis SQL2K25EXP.
- La lecture des fichiers XEL par `sys.fn_xe_file_target_read_file` à travers le chemin UNC.
- La suppression par SQL2K25EXP, via SMB, d'un véritable fichier XEL produit par SQL2K19, après sauvegarde de ce fichier.

Ces essais valident les opérations nécessaires et les permissions locales et SMB dans l'environnement de développement. Ils ne valident pas l'authentification entre deux ordinateurs distincts d'un domaine Active Directory.

## 4. Particularité de l'authentification Windows à travers le réseau

Le contexte du client est un environnement Active Directory.

Lorsqu'un service Windows exécuté sous un compte de service virtuel (`NT SERVICE\...`) accède à une ressource située sur un autre serveur du domaine, il utilise normalement les informations d'identification du compte ordinateur de sa machine.

Par exemple, si SQL Server consommateur est installé sur `SRV-AUDIT` et utilise le compte virtuel par défaut, le serveur producteur authentifie normalement la connexion SMB sous l'identité :

```text
DOMAINE\SRV-AUDIT$
```

Il ne faut donc pas attribuer sur le producteur des permissions au SID local du service SQL Server du consommateur. Ce compte virtuel est propre à l'environnement local du consommateur et ne constitue pas son identité réseau distante.

Les deux serveurs doivent être dans un même domaine ou dans des domaines dont les relations d'approbation et politiques d'accès permettent cette authentification.

### 4.1. Option A — Conserver le compte de service virtuel par défaut

Le compte ordinateur du serveur consommateur est utilisé pour les accès SMB. Aucun changement du compte de démarrage de SQL Server ni aucune gestion de mot de passe n'est nécessaire.

**Avantage :** simplicité de déploiement.

**Limite :** les autres services de ce serveur utilisant également son identité ordinateur peuvent bénéficier des mêmes permissions réseau. Cette option ne procure donc pas une isolation des droits réseau propre à l'instance SQL Server.

### 4.2. Option B — Utiliser un gMSA dédié

Un compte de service administré de groupe (*Group Managed Service Account*, gMSA) dédié à FullQryAudit peut être utilisé comme compte de démarrage de SQL Server, par exemple `DOMAINE\SvcFullQryAudit$`.

**Avantages :** identité réseau dédiée, droits mieux isolés et gestion automatique du mot de passe par Active Directory.

**Prérequis :** le gMSA doit être créé par l'administration AD, le serveur consommateur doit être autorisé à récupérer son mot de passe, et le compte doit être configuré et validé comme compte de démarrage de SQL Server. Le changement de compte de service SQL Server doit être effectué au moyen de SQL Server Configuration Manager.

Le choix entre le compte ordinateur et le gMSA appartient au client, selon ses politiques de sécurité et d'administration des comptes de service.

## 5. Groupe de sécurité Active Directory

La gestion du groupe relève de l'administrateur AD du client, avec deux possibilités de préparation :

- **Création automatique** : exécuter le lanceur avec un compte AD autorisé à créer le groupe et à modifier ses membres. Le lanceur crée le groupe s'il manque, puis y ajoute l'identité réseau du service SQL consommateur si elle n'est pas déjà membre.
- **Création préalable** : l'administrateur AD crée le groupe de sécurité global `FullQryAuditConsumers`, puis délègue au compte exécutant le lanceur le droit d'y ajouter les membres nécessaires. Le lanceur réutilise le groupe et ajoute l'identité réseau du consommateur si elle manque.

La création préalable du groupe ne donne pas automatiquement le droit de modifier ses membres. Sans cette délégation, l'administrateur AD doit également ajouter l'identité du consommateur avant le déploiement ; le lanceur vérifie alors son appartenance sans avoir à la modifier. Le retrait des anciens consommateurs reste une opération d'administration : le lanceur ne retire aucun membre.

Plutôt que d'accorder directement des permissions à un compte ordinateur ou à un gMSA sur chaque serveur producteur, créer un groupe de sécurité de domaine, par exemple :

```text
DOMAINE\FullQryAuditConsumers
```

Le modèle de déploiement prévoit un groupe de sécurité global, dans l'hypothèse d'un domaine commun. L'administration AD pourra adapter sa portée si le contexte comporte plusieurs domaines.

Ce groupe contient, selon l'option choisie :

- Le compte ordinateur du serveur qui héberge l'instance consommatrice ; **ou**
- Le gMSA dédié à FullQryAudit.

Il n'est pas nécessaire d'ajouter les deux identités si une seule est effectivement utilisée.

```text
Active Directory
  Groupe FullQryAuditConsumers
    Membre : SRV-AUDIT$ ou SvcFullQryAudit$
             |
             +-- Producteur 1 : ACL NTFS + permissions SMB
             +-- Producteur 2 : ACL NTFS + permissions SMB
             +-- Autres producteurs
```

Tous les producteurs accordent leurs permissions au même groupe. En cas de déplacement du traitement vers un autre serveur, il suffit normalement de modifier les membres du groupe AD et de renouveler les informations d'authentification si nécessaire. Les ACL et les permissions de partage n'ont pas à être modifiées sur chacun des producteurs.

L'appartenance au groupe doit être réservée aux consommateurs autorisés, puisque ce groupe dispose notamment du droit de suppression des XEL.

## 6. Permissions sur chaque serveur producteur

### 6.1. Deux niveaux de contrôle

L'accès par SMB est soumis à deux ensembles d'autorisations : les permissions du partage et les permissions NTFS du répertoire et de ses fichiers. Les deux doivent permettre l'opération demandée.

Le producteur écrit par le chemin local : il a besoin des permissions NTFS, mais pas d'une permission SMB pour cette opération.

Le consommateur lit et supprime par le chemin UNC : il a besoin des permissions SMB et NTFS correspondantes.

### 6.2. Matrice des permissions

| Identité | NTFS | SMB | Justification |
| --- | --- | --- | --- |
| SYSTEM | Full Control | — | Administration système locale |
| Administrateurs locaux | Full Control | Full | Administration du répertoire et du partage |
| Service SQL Server producteur (SID de service) | Modify | — | Création, écriture et rotation des fichiers XEL |
| `DOMAINE\FullQryAuditConsumers` | Modify | Change | Lecture et suppression des fichiers traités |
| Comptes administratifs supplémentaires (facultatif) | Full Control | Full | Besoin d'administration explicitement autorisé |

Les règles NTFS s'appliquent au répertoire, aux sous-répertoires et aux fichiers (`ContainerInherit, ObjectInherit`, sans restriction de propagation).

Les SID bien connus de SYSTEM (`S-1-5-18`) et des administrateurs locaux (`S-1-5-32-544`) peuvent être utilisés dans les scripts pour éviter les différences de noms selon la langue de Windows.

Le droit `Modify` permet aussi au consommateur d'écrire ou de modifier un fichier. Il est retenu pour la simplicité de configuration, mais il n'est pas un droit limité à la seule lecture et suppression. Une ACL plus fine serait envisageable si la politique de sécurité du client l'exige.

Il ne faut pas ajouter de règle `Deny` pour le groupe `Utilisateurs` : les comptes de service peuvent en être membres. Il suffit de ne pas accorder de droits généraux à ce groupe sur le répertoire dédié. Le contrôle de l'accès par les ACL du répertoire n'exclut pas les privilèges particuliers des administrateurs ou les droits éventuellement accordés sur des répertoires parents.

## 7. Déploiement initial et scripts PowerShell

Le déploiement doit partir d'un **répertoire neuf, exclusivement réservé à FullQryAudit**. Il n'est donc pas nécessaire de prévoir une migration d'ACL existantes, une sauvegarde d'anciennes ACL ou une réinitialisation récursive des fichiers.

Un répertoire neuf hérite toutefois normalement des permissions de son parent. Il faut désactiver cet héritage et lui attribuer immédiatement les permissions explicites retenues, avant le démarrage de la capture et la mise à disposition du partage.

Le script compagnon retenu est `Set-FullQryAuditAccess.ps1`. Il regroupe deux actions distinctes pour permettre leur exécution par des administrateurs différents.

### 7.1. Administration Active Directory — à faire une fois

Prérequis : module PowerShell `ActiveDirectory`, droits de lecture de l'annuaire et droits délégués de création du groupe ou de modification de ses membres, selon le besoin. Le compte ordinateur ou le gMSA doit déjà exister.

L'action `AD` vérifie le groupe, signale son absence, le crée au besoin et ajoute le consommateur sélectionné s'il n'est pas déjà membre.

Exemple avec le compte ordinateur :

```powershell
.\Set-FullQryAuditAccess.ps1 `
  -Action AD `
  -Domain 'client.local' `
  -ConsumerComputer 'SRV-AUDIT' `
  -GroupOU 'OU=Groups,DC=client,DC=local' `
  -Apply
```

Exemple avec un gMSA déjà provisionné :

```powershell
.\Set-FullQryAuditAccess.ps1 `
  -Action AD `
  -Domain 'client.local' `
  -ConsumerGmsa 'SvcFullQryAudit' `
  -GroupOU 'OU=Groups,DC=client,DC=local' `
  -Apply
```

Les valeurs de domaine, d'unité organisationnelle et de compte sont illustratives et doivent être adaptées au client. Le nom du groupe est paramétrable (`-GroupName`, par défaut `FullQryAuditConsumers`).

### 7.2. Configuration sur chaque serveur producteur

Prérequis : groupe AD créé et résolvable, répertoire parent existant, instance SQL Server productrice installée et droits d'administration locale.

Exemple :

```powershell
.\Set-FullQryAuditAccess.ps1 `
  -Action Producer `
  -Domain 'client.local' `
  -SourcePath 'D:\_Tmp\FullQryAudit' `
  -ShareName 'Sql2k19FullQryAudit' `
  -ProducerInstance 'SQL2K19' `
  -Apply
```

L'action `Producer` doit vérifier les prérequis, créer le répertoire, appliquer ses ACL NTFS explicites, créer le partage SMB et afficher les permissions finales. Elle doit s'arrêter si le groupe est absent ou si le répertoire de destination ou le partage existe déjà, puisqu'il s'agit d'un déploiement initial et non d'une opération de maintenance.

Exécuter d'abord sans `-Apply` pour effectuer une simulation. Les scripts doivent être validés dans un environnement de test membre du domaine avant usage en production.

## 8. Validation fonctionnelle à effectuer chez le client

### 8.1. Vérification des autorisations configurées

Sur le producteur :

```powershell
Get-SmbShareAccess -Name 'Sql2k19FullQryAudit'

(Get-Acl 'D:\_Tmp\FullQryAudit').Access |
  Format-Table IdentityReference, FileSystemRights,
    AccessControlType, IsInherited,
    InheritanceFlags, PropagationFlags -AutoSize
```

Vérifier aussi l'appartenance du compte consommateur au groupe AD. Après un changement d'appartenance, tenir compte du délai de réplication AD et du renouvellement des tickets ou sessions d'authentification réseau avant de conclure à un défaut de permissions.

### 8.2. Test de bout en bout entre deux machines distinctes

Vérifier la résolution du nom du serveur producteur et la connectivité SMB (TCP 445). Sur le producteur, créer un fichier temporaire de test distinct des XEL actifs. Depuis l'instance SQL Server du consommateur, exécuter en tant que `sysadmin`, si `xp_cmdshell` est autorisé et activé :

```sql
EXEC xp_cmdshell 'whoami';

EXEC xp_cmdshell 'dir \\SRV-PROD\Sql2k19FullQryAudit';

EXEC xp_cmdshell
  'type \\SRV-PROD\Sql2k19FullQryAudit\__AclTest.tmp';

EXEC xp_cmdshell
  'del /Q \\SRV-PROD\Sql2k19FullQryAudit\__AclTest.tmp';

EXEC xp_cmdshell
  'if exist \\SRV-PROD\Sql2k19FullQryAudit\__AclTest.tmp (echo ECHEC) else (echo ABSENT)';
```

Le fichier doit être créé au préalable et sa lecture doit réussir avant le test de suppression. Confirmer aussi son absence directement sur le producteur, afin de ne pas confondre un défaut d'accès et une suppression réussie. `whoami` indique l'identité locale du processus ; il ne démontre pas à lui seul l'identité authentifiée par le serveur SMB distant. Celle-ci peut être vérifiée sur le producteur, par exemple en examinant les sessions SMB ou les journaux d'audit Windows si nécessaire.

Tester ensuite la lecture d'un fichier XEL réel :

```sql
SELECT TOP (10) *
FROM sys.fn_xe_file_target_read_file(
  N'\\SRV-PROD\Sql2k19FullQryAudit\*.xel',
  NULL, NULL, NULL
);
```

Enfin, valider la suppression par le consommateur d'un véritable fichier XEL fermé et sauvegardé, après ingestion confirmée.

### 8.3. Identité d'exécution de xp_cmdshell

Dans le cas d'un appel par un membre de `sysadmin`, `xp_cmdshell` exécute la commande sous le compte de service SQL Server. Pour un appel par un utilisateur non-sysadmin autorisé, le compte proxy `xp_cmdshell` est utilisé ; dans ce cas, c'est l'identité réseau du proxy qu'il faut autoriser pour les opérations de nettoyage.

L'activation de `xp_cmdshell` et la politique de délégation de son exécution devront être approuvées par le client. Ne pas accorder aux utilisateurs ordinaires un accès général à cette procédure pour les seuls besoins de FullQryAudit.

## 9. Points de vigilance indépendants des permissions

- Ne supprimer que les fichiers dont le traitement et l'enregistrement dans la base du consommateur sont confirmés. Prévoir la reprise après interruption et éviter le retraitement en double.
- Ne pas supprimer un fichier XEL encore en cours d'écriture par le producteur. Les permissions de suppression n'éliminent pas les contraintes liées aux fichiers ouverts et à la rotation Extended Events.
- Le producteur conserve sa propre politique de rotation des XEL (`max_rollover_files`) : si le consommateur est indisponible suffisamment longtemps, des fichiers non traités peuvent être supprimés par cette rotation. Dimensionner la rétention en conséquence.
- Restreindre l'accès au groupe dédié : les XEL peuvent contenir du texte SQL, des valeurs de paramètres et d'autres informations sensibles.
- Un accès SMB réussi sur une même machine ne garantit pas que l'authentification, les politiques de sécurité et le pare-feu permettront le même accès entre deux serveurs distincts.

## 10. Décision et éléments restant à valider

**Mise à jour du 3 décembre 2026 :** [Deploy-FullQryAudit.ps1](../../Deploy-FullQryAudit.ps1) reçoit la racine locale `AuditDirectory` et en déduit `FullQryAudit_<sourceServer normalisé>\XEL`. Chaque instance productrice a ainsi son propre répertoire, même si plusieurs instances partagent le serveur physique et la racine d'audit. Le partage est nommé `FullQryAudit_` + identité SQL source, avec `\` et `/` remplacés par `_`. Pour `SQL01\ADM` et `D:\Audit`, il expose directement `D:\Audit\FullQryAudit_SQL01_ADM\XEL`. L'hôte UNC est découvert sur la source par `SERVERPROPERTY('MachineName')` : `SQL01\ADM` peut donner `FullQryAudit_SQL01_ADM` et `\\SQL01\FullQryAudit_SQL01_ADM`. Une invocation ne configure qu'un producteur et sa base consommatrice. Les deux instances sont interrogées pour découvrir les comptes de leurs moteurs SQL. Le lanceur prépare les ACL et le partage selon le modèle de cette note et ajoute l'identité réseau du consommateur au groupe AD dans le domaine commun. Sur une même machine, il autorise directement l'identité locale du service consommateur. Le script autonome `Set-FullQryAuditAccess.ps1` reste disponible pour les opérations séparées.

Le mode `-PrepareOnly` effectue réellement ces préparations et crée aussi la base et les tables d'options, puis s'arrête avant les deux scripts SQL d'installation. Les tests du lanceur sont simulés : aucun nouveau test Windows/AD/SMB réel n'est revendiqué. Les constats de la section 3 restent les essais fonctionnels antérieurs. Le renouvellement des appartenances AD/tickets et les essais entre deux machines restent nécessaires.

Le modèle retenu consiste à utiliser un groupe de sécurité Active Directory comme principal commun d'autorisation des consommateurs, des ACL NTFS explicites sur un répertoire neuf et un partage SMB dédié sur chaque producteur.

Le consommateur accède au partage sous son identité réseau, sans identifiants stockés dans le code FullQryAudit. Le même chemin d'accès UNC et la même logique de traitement peuvent être utilisés en développement et en production, avec une configuration adaptée au nom du producteur et de son partage.

Les choix restant à confirmer chez le client sont l'identité du consommateur (compte ordinateur ou gMSA dédié), le nom et l'emplacement du groupe AD, les conventions de nommage des répertoires et partages, ainsi que l'autorisation d'utiliser `xp_cmdshell` pour le nettoyage. Les essais entre deux machines distinctes et l'exécution du script PowerShell dans le domaine restent à réaliser.

## 11. Références techniques Microsoft

- [Configurer les comptes de service Windows et les autorisations de SQL Server](https://learn.microsoft.com/en-us/sql/database-engine/configure-windows/configure-windows-service-accounts-and-permissions?view=sql-server-ver17) — comptes virtuels, SID de service et accès aux ressources réseau.
- [New-SmbShare](https://learn.microsoft.com/en-us/powershell/module/smbshare/new-smbshare) — création d'un partage SMB.
- [Grant-SmbShareAccess](https://learn.microsoft.com/en-us/powershell/module/smbshare/grant-smbshareaccess) — attribution de permissions SMB.
- [sys.fn_xe_file_target_read_file](https://learn.microsoft.com/en-us/sql/relational-databases/system-functions/sys-fn-xe-file-target-read-file-transact-sql?view=sql-server-ver17) — lecture des fichiers Extended Events.
- [xp_cmdshell](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/xp-cmdshell-transact-sql?view=sql-server-ver17) — contexte de sécurité des commandes Windows exécutées depuis SQL Server.

Ces références sont fournies en complément des observations et des décisions de conception consignées dans cette note.

[Index documentaire](../README.md)
