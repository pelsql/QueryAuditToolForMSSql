# Migration vers plusieurs producteurs et un consommateur SQL dédié

Document de cadrage — créé le 16 novembre 2026, mis à jour le 27 novembre 2026.

Ce document rassemble les décisions prises pour faire évoluer QueryAuditToolForMSSql. Il décrit la cible et les travaux à réaliser ; il ne constitue pas un déploiement déjà implémenté.

## État courant des décisions d'export — 27 novembre 2026

Cette section fait référence pour la suite. Les propositions journalières et de validation par identité conservées plus bas retracent la réflexion ; elles ne constituent plus la cible actuelle. Le prototype PowerShell exporte encore une journée et n'implémente pas les décisions ci-dessous.

### Lots bornés dans une seule génération de capture

- Remplacer l'alignement sur des journées entières par des lots d'au plus N événements SQL, N restant à choisir. La clôture à 3 h le lendemain n'est plus la méthode privilégiée.
- Un lot contient un seul `FirstEventTimeOfSession`. Il ne traverse donc pas le redémarrage d'une capture, où `Event_Sequence` recommence à 1, comme confirmé par le test du 27 novembre décrit ci-dessous.
- Sélectionner les événements dans l'ordre `Event_Sequence`, puis figer `FirstEventTimeOfSession`, la première séquence incluse et la dernière séquence incluse (`last_event_sequence`), ainsi que le nombre réel d'événements. Les trous de séquence ne gênent pas le filtrage.
- Le nom du fichier doit identifier le lot de façon déterministe à partir de la source, de `FirstEventTimeOfSession` et des première et dernière séquences incluses. Aucun GUID n'est retenu pour la cible. Une reprise conserve le même nom et les mêmes bornes ; le format exact du nom reste à définir, en préservant la précision de la référence et son décalage avec une représentation compatible avec les noms Windows. Le GUID encore présent dans le prototype relève de l'ancienne méthode journalière.

Filtre de reprise envisagé :

```sql
WHERE FirstEventTimeOfSession = @FirstEventTimeOfSession
  AND Event_Sequence >= @FirstEventSequence
  AND Event_Sequence <= @LastEventSequence
ORDER BY Event_Sequence;
```

La reprise réutilise les bornes enregistrées et ne recalcule pas un nouveau TOP N ni une nouvelle fin. Détruire le partiel non publié, puis recréer le même lot. Le remplissage est suspendu pendant le cycle ; conserver les données SQL et les métadonnées nécessaires tant que l'export n'est pas confirmé localement. Définir encore la stabilité de l'ensemble entre tentatives après redémarrage.

Le triplet `(event_time, FirstEventTimeOfSession, Event_Sequence)` sert au dédoublonnage dans le code actuel. L'index `iSeqEvents` n'est toutefois pas déclaré UNIQUE. La clé envisagée pour identifier un événement exporté est `(source, FirstEventTimeOfSession, Event_Sequence)` ; `SegmentNumber` s'y ajoute pour identifier une ligne JSON après découpage. Le test de redémarrage confirme la remise à 1 entre générations ; il ne constitue pas à lui seul une vérification exhaustive de l'unicité des séquences dans une génération. Vérifier cette propriété et son utilisation dans les bornes et la purge lors de l'examen du script.

### FirstEventTimeOfSession : origine et test de redémarrage

`FirstEventTimeOfSession` est l'horodatage de l'événement dont `event_sequence = 1` pour une exécution de la capture. Le consommateur l'obtient dans les fichiers `.xel`, sans serveur lié ni consultation de la DMV du producteur.

**Test réalisé et confirmé par l'utilisateur le 27 novembre 2026 :** démarrage de la capture, arrêt, puis redémarrage. Les deux fichiers suivants ont été lus séparément :

- `D:\_Tmp\FullQryAudit\FullQryAudit_0_134403144635860000.Xel`
- `D:\_Tmp\FullQryAudit\FullQryAudit_0_134403145303170000.Xel`

Chaque démarrage a produit un nouveau fichier et `event_sequence` recommence à 1 dans chacun. Ce résultat valide le comportement observé pour un arrêt/redémarrage normal. Il ne faut plus présenter la création d'un nouveau fichier et cette remise à 1 comme des points non testés. Il ne démontre pas à lui seul la présence de la séquence 1 dès la première lecture non vide d'un fichier encore actif, ni la sûreté de la suppression des fichiers.

Fonctionnement à préserver :

- Le script ne lit qu'un fichier à la fois ; un lot de lecture ne mélange donc pas deux exécutions successives de la capture.
- Lorsque la lecture contient la séquence 1, son `event_time` devient la nouvelle référence, avant l'attribution de cette référence aux événements du lot.
- L'absence de séquence 1 dans les lectures suivantes est normale : conserver la référence déjà établie. Une rotation de fichier au sein de la même exécution ne crée pas une nouvelle génération.
- La référence doit rester persistante avec les points de reprise, notamment lors d'un redéploiement reprenant une capture déjà partiellement consommée.

**Historique du type :** avant la version 2.7, `ExtendedSessionCreateTime` provenait de `sys.dm_xe_sessions.create_time`, documenté par Microsoft comme `datetime`. Le commit `9f474aa` du 13 décembre 2024 (version 2.7) remplace cette origine par le `event_time` de la séquence 1 et introduit le nom `FirstEventTimeOfSession`, en conservant le type `datetime`. L'oubli d'adaptation du type est plausible ; la raison précise de l'abandon de la DMV n'est pas confirmée par l'historique examiné.

Le `event_time` actuel est obtenu à partir de l'horodatage XE UTC en `datetime2(7)`, puis converti en `datetimeoffset(7)` dans le fuseau `Eastern Standard Time`. Ce choix régional est intentionnel pour faciliter l'analyse. Prévoir `datetimeoffset(7)` pour toutes les occurrences persistées de `FirstEventTimeOfSession`, afin de préserver la précision et le décalage de sa source. Le code utilise encore `datetime` : cette correction n'est pas implémentée.

**Examen du script à faire :** vérifier que `GetNextEvents`, `CompleteQueryAuditWithConnectionInfo`, la table de référence et les checkpoints tiennent avec ce fonctionnement, en particulier :

- la présence de la séquence 1 dans la première lecture non vide d'une nouvelle exécution, et le traitement si elle manque ; la configuration actuelle `ALLOW_SINGLE_EVENT_LOSS` ne garantit pas l'absence de pertes d'événements, même lorsque les fichiers sont conservés ;
- l'ordre des fichiers, les rotations, les reprises et l'éventuelle relecture d'un fichier d'une génération antérieure ;
- la cohérence entre la référence attribuée, les données consolidées et le checkpoint en cas d'échec ou de relance ;
- le remplacement de la recréation actuelle de `dbo.FirstEventTimeOfSession` avec `GETDATE()` au déploiement, qui peut perdre la référence d'une capture déjà lue ;
- la propagation du type et de la précision dans les tables, paramètres, exports et noms de fichiers.

Cet examen reste à réaliser ; le test utilisateur ne vaut pas validation complète du script ni de la reprise après panne.

Références Microsoft : [type de `sys.dm_xe_sessions.create_time`](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-xe-sessions-transact-sql?view=sql-server-ver17), [nouveau fichier à chaque cycle arrêt/démarrage](https://learn.microsoft.com/fr-fr/sql/relational-databases/extended-events/advanced-viewing-of-target-data-from-extended-events-in-sql-server), [rétention et pertes autorisées par XE](https://learn.microsoft.com/en-us/sql/t-sql/statements/alter-event-session-transact-sql).

### FullAudit et récupération de l'espace

La définition de `dbo.FullAudit` dans le script examiné ne contient **aucune colonne identité**. Les propositions précédentes de validation par identité BIGINT et de restauration de son compteur ne s'appliquent donc pas à cette table. L'exemple générique `IDENTITY_INSERT` reste conservé comme note technique historique.

Deux stratégies de purge restent à comparer après export local durable :

- DELETE des événements de la plage exportée, intéressant si le reste à conserver est important.
- Copie des événements non exportés dans une table temporaire sans index, TRUNCATE et réinsertion du reste, dans une seule transaction et sur la même connexion. Cette stratégie est à mesurer lorsque la majeure partie de la table a été exportée. Aucun rétablissement d'identité n'est requis pour la définition actuelle.

Préférer un filtre d'exclusion de la plage à `EXCEPT SELECT *`, qui compare toutes les colonnes et élimine les doublons. Toute donnée non couverte par un export validé doit rester conservée. Garder les checkpoints de consommation. L'espace libéré est réutilisable par SQL, sans réduction automatique du fichier physique de la base.

SQL Server **2025 Express : limite de 50 Go par base** ; SQL Server 2022 Express : 10 Go. Dimensionner aussi les fichiers locaux de tampon et les `.xel` pendant les pauses.

### Format et segmentation des textes SQL

Format retenu : **JSONL/NDJSON, UTF-8 sans BOM**, un objet JSON par ligne physique. SQL produit le JSON avec `FOR JSON PATH, WITHOUT_ARRAY_WRAPPER` ; PowerShell le lit progressivement avec `SqlDataReader` et l'écrit avec `StreamWriter`, sans charger tout le résultat en mémoire.

Le format JSONL lui-même ne fixe pas de limite de longueur de champ. La limite de **64 Ko** citée lors de la discussion provient de la section **Logs Ingestion API** de la documentation Microsoft, pas d'une limite confirmée du chemin fichier → Azure Monitor Agent → LA. La limite exacte applicable à notre collecte reste à vérifier.

Choix de travail : découper les longs `statement` en segments d'au plus **32 000 caractères**, via un APPLY qui produit les bornes et un APPLY qui applique SUBSTRING. Ce seuil offre une marge pour des requêtes majoritairement ASCII ; ce n'est pas une garantie absolue de taille en octets UTF-8. Tester les accents et autres caractères multioctets, ainsi que la longueur après sérialisation.

Chaque ligne conserve la clé de l'événement et les données d'audit, et porte `SegmentNumber` (1 à N), `SegmentCount` (total des segments de cet événement) et le texte fragmenté. Pour un événement non découpé, ces deux valeurs valent 1. Définir aussi le traitement d'un statement NULL ou vide. Le nombre d'événements SQL et le nombre de lignes JSON deviennent deux mesures distinctes ; le nombre cible du lot porte sur les événements SQL, celui de la réception sur les lignes après segmentation.

### Publication et reprise des fichiers

Protocole candidat retenu pour les essais : écrire progressivement sous un nom `.partial` **exclu du motif surveillé**. Lorsque la lecture SQL s'est terminée sans erreur, que les tampons ont été vidés et que le fichier a été fermé avec succès, renommer le fichier en retirant `.partial` pour obtenir le nom `.jsonl` surveillé. Le renommage n'est exécuté que si toutes ces opérations ont réussi : il constitue le marqueur de réussite de l'export local. Il n'y a pas d'étape distincte de relecture ou de vérification du fichier avant ce renommage. Le nombre de lignes est comptabilisé pendant l'écriture et conservé pour la comparaison ultérieure dans LA. Une erreur avant publication laisse le fichier sous son nom partiel.

L'agent est configuré pour surveiller le motif `*.jsonl`. Les fichiers nommés `fichier.jsonl.partial` ne correspondent pas à ce motif : ils sont donc invisibles à sa collecte tant que le renommage en `fichier.jsonl` n'a pas été effectué. Ce renommage rend automatiquement le fichier admissible à la collecte. La confirmation de réception dans LA reste une opération ultérieure, distincte de la réussite locale.

Un fichier publié doit ensuite rester intact : ne pas le recréer, l'écraser ou le republier comme une nouvelle livraison pendant la simple reprise d'extraction. Identifier et traiter séparément le cas d'une panne après publication mais avant enregistrement du succès ou purge SQL. Le protocole évite la cause de doublons liée à la publication répétée ; il n'établit pas une garantie d'ingestion exactement une fois de l'agent.

Microsoft distingue deux recommandations dans les [bonnes pratiques de collecte JSON](https://learn.microsoft.com/en-us/azure/azure-monitor/vm/data-collection-log-json#json-file-requirements-and-best-practices) :

- Renommer un fichier déjà surveillé vers un autre nom également surveillé provoque, selon la documentation, des doublons d'ingestion. Notre renommage `.jsonl.partial` → `.jsonl` ne correspond pas à ce cas : le nom initial est exclu du motif `*.jsonl` et sa collecte n'a donc pas commencé.
- Faire apparaître de gros fichiers déjà remplis dans le périmètre surveillé, par copie ou renommage, est déconseillé ; si nécessaire, Microsoft recommande de ne pas dépasser 50 Mo/minute. Notre publication entre dans ce second cas : même sans copie des octets sur disque, elle rend soudainement tout le contenu disponible à la lecture par l'agent.

Cette seconde recommandation figure dans un contexte de prévention des pertes et problèmes de performance. La documentation ne précise pas le mécanisme interne en cause. L'interprétation privilégiée est une précaution contre l'arrivée massive de données à traiter, et non une simple protection contre l'interruption d'un transfert en cours ; cela reste une interprétation, pas une justification explicitement fournie par Microsoft. Le protocole `.partial` → `.jsonl` reste donc candidat, à tester avec nos volumes et plusieurs publications rapprochées. Les 50 Mo/minute concernent cette arrivée de fichiers, pas un plafond général d'ingestion LA. À titre de calcul, ce rythme continu représente environ 72 Go/jour.

### Validation simplifiée dans LA et suppression

Deux confirmations distinctes :

1. Export local complet et durable → autorise le retrait des données SQL concernées.
2. Réception dans LA confirmée → autorise la suppression du JSONL local.

La direction privilégiée est de **comparer le nombre de lignes du fichier au nombre de lignes reçues dans LA pour ce fichier/lot**, plutôt que d'imposer une validation par événement et segment. Conserver le nombre réel de lignes produites après segmentation et une identité de fichier/lot retrouvable dans LA (champ explicite ou `FilePath` configuré et validé). SegmentNumber et SegmentCount restent utiles à la reconstitution du texte.

L'extraction n'est pas censée produire de doublons. Le risque évoqué concernait une réingestion après publication répétée ; aucun doublon de l'agent n'a été démontré dans notre protocole. La validation simple repose néanmoins sur l'hypothèse testée d'absence de doublons d'ingestion : un nombre égal peut sinon masquer une absence compensée par un doublon. Elle ne prouve pas l'intégrité de chaque champ ni l'absence de troncature. Ne pas présenter ces garanties plus fortes comme acquises.

Un contrôle PowerShell local interrogera l'API de requête LA avec une identité Azure autorisée, puis supprimera seulement les fichiers confirmés. L'agent ne fournit pas automatiquement cet accusé de réception par fichier. Une requête échouée, partielle ou un nombre différent interdit la suppression ; conserver et réessayer. Le contexte temporel de la requête doit couvrir les événements du lot, y compris lors d'un rattrapage ancien.

Le contrôle peut partager le même code/script que l'export, mais son **exécution doit être découplée de la pause de consommation**. Ne pas attendre LA dans l'appel synchrone xp_cmdshell suspendant la lecture des `.xel`. Le lanceur/ordonnancement de cette activité différée reste à choisir ; une tâche supplémentaire n'est pas encore implémentée.

### Travaux à reprendre sur cette cible

1. Choisir N, confirmer l'unicité et les index utiles ; concevoir le registre de bornes, nombres attendus et états des lots.
2. Adapter la requête et le prototype aux lots d'une seule génération, à l'ordre stable et aux reprises par bornes figées.
3. Implémenter et mesurer la segmentation, choisir le schéma LA et vérifier les contraintes réelles de l'agent et du service.
4. Tester publication après renommage, fichiers volumineux, crash/reprise et absence de doublons avec le protocole retenu.
5. Comparer DELETE et copie/TRUNCATE/réinsertion ; préserver les événements non exportés et gérer export réussi/purge échouée.
6. Implémenter le contrôle LA par nombre de lignes et le nettoyage différé sans prolonger la suspension de consommation.
7. Examiner le script selon le fonctionnement de `FirstEventTimeOfSession` confirmé ci-dessus ; corriger sa persistance et son type avant de valider les reprises et la nomenclature des lots.

Les paragraphes suivants conservent l'architecture de migration, les essais effectués et les pistes antérieures ; ils doivent être lus à la lumière de cet état courant.

## Objectif

Séparer la capture des événements de leur traitement. Plusieurs instances SQL Server produisent les traces ; une instance SQL Server dédiée les lit, les consolide et conserve les résultats.

Le modèle actuel regroupe ces responsabilités sur le serveur audité. La migration conserve le mécanisme de capture et les acquis des tests de reprise, tout en déplaçant le traitement et le stockage final.

## Décisions confirmées

| Sujet | Décision |
|---|---|
| Capture | Sur chaque serveur source, avec Extended Events et le déclencheur de connexion nécessaire à l'identification de l'origine des requêtes. |
| Fichiers de trace | Écriture sur le disque local du producteur. |
| Lecture | Depuis le consommateur, par chemin UNC vers le partage du producteur. |
| Transport des événements | Lecture des fichiers via SMB, sans transport par requête SQL distante. |
| Stockage final | Une base de destination par serveur source, sur le consommateur. |
| Exécution | Un traitement indépendant par source. Pour la cible SQL Express, remplacer SQL Agent par un ordonnanceur externe ou un lanceur ; voir le complément Log Analytics ci-dessous. |
| Déploiement | Orchestration PowerShell utilisant `Invoke-SqlQueries.psm1`, avec connexions SQL directes en authentification Windows et privilèges `sysadmin` sur les deux instances. Aucun serveur lié. |
| Pilotage en exploitation | Le consommateur ne démarre ni n'arrête la capture ou le déclencheur LOGON du producteur. |
| Historique existant | Conservé sur les serveurs d'origine ; l'utilisateur décide de son devenir. |
| Évolution des tables | Renommer les anciennes tables et recréer les tables courantes sous leur nom générique, plutôt que convertir systématiquement tout l'historique. |

## Répartition des responsabilités

### Producteur

- Héberger la capture Extended Events et les composants locaux requis par le déclencheur de connexion.
- Écrire les fichiers de trace dans un répertoire local dédié.
- Exposer ce répertoire au consommateur par un partage réseau.
- Continuer la capture pendant une indisponibilité du consommateur ou du réseau, dans la limite de l'espace disponible et de la configuration de rétention des fichiers.

Le détail des objets SQL devant rester sur le producteur sera établi lors du découpage du script actuel.

### Consommateur

- Lire les fichiers distants par UNC.
- Consolider les événements dans la base correspondant à leur source.
- Maintenir les points de reprise et les journaux de traitement séparément pour chaque source.
- Gérer la rétention des données consolidées et la suppression des fichiers traités.
- Héberger les tâches SQL Agent et les composants de déploiement.

La capture reste autonome sur le producteur. Les erreurs de consommation ne doivent plus déclencher son arrêt. Les dépendances actuelles aux DMV du producteur doivent être supprimées ou remplacées ; voir [l'analyse des responsabilités](RESPONSABILITES_DEPLOIEMENT.md).

## Lecture et reprise

La lecture utilise `sys.fn_xe_file_target_read_file` depuis le consommateur avec un chemin UNC. L'objectif est de récupérer les événements disponibles en un appel, puis de travailler localement sur le résultat, sans multiplier les petites lectures distantes.

Le gain de performance de lectures plus importantes reste à mesurer. La taille des fichiers, le débit SMB, le traitement XML et les écritures SQL détermineront le débit effectif.

Le couple fichier / offset identifie la progression de lecture. Plusieurs événements peuvent partager un même offset ; le point de reprise ne doit être validé qu'après prise en charge de tous les événements correspondants.

Les tests existants du projet ont notamment vérifié que le nombre d'éléments d'un offset ne change plus une fois cet offset lu. Cette propriété fait partie des acquis à préserver et à revérifier avec la lecture UNC. Elle ne justifie pas à elle seule une refonte de la reprise existante.

Principes à conserver dans la nouvelle implémentation :

- Matérialiser le résultat de la lecture sur le consommateur avant les étapes de consolidation qui le réutilisent.
- Coordonner la validation des données et celle du point de reprise pour permettre une relance sans perte ni doublons.
- Ne pas avancer le point de reprise si la lecture ou le traitement échoue.
- Ne supprimer un fichier terminé qu'après validation durable du traitement de son contenu.
- Conserver le fichier encore utilisé par la capture.

Conserver la lecture d'un fichier à la fois, depuis le dernier offset validé. La cible est actuellement configurée à 40 Mo par fichier ; une reprise lit généralement moins que le fichier complet. Ce réglage encadre le volume du fichier, pas le nombre de rangées ni la mémoire occupée après conversion XML. Aucun découpage supplémentaire par nombre d'événements n'est prévu.

La capture écrit les tampons dans le fichier ; plusieurs événements partagent donc un offset. Un appel à la fonction peut retourner plusieurs tampons. `MAX_DISPATCH_LATENCY`, actuellement à 15 secondes, pilote le dispatch de la capture et ne limite pas un appel à un offset. Rien dans les références consultées n'établit que la fonction de lecture force elle-même un flush.

## Un traitement par source

Chaque traitement s'exécute sur le consommateur et travaille dans la base de sa source. Il reprend la logique de boucle continue et de redémarrage du traitement existant. Le choix initial de SQL Agent doit être adapté à SQL Express, qui ne dispose pas de cet ordonnanceur : Planificateur Windows ou service à définir. Les mentions de création de tâches Agent dans le cadrage initial décrivent le mécanisme à remplacer pour cette édition.

Ce choix permet d'arrêter, de relancer et de diagnostiquer une source indépendamment. Une erreur de lecture sur une source ne doit pas arrêter les autres tâches.

Les tâches partagent néanmoins les ressources du consommateur : réseau, processeur, mémoire, stockage et journaux de transactions. Une limitation de concurrence pourra être ajoutée si les mesures la justifient.

Protection proposée : un verrou applicatif par base pour interdire deux traitements simultanés de la même trace, y compris lors d'un lancement manuel. Ce mécanisme reste à implémenter.

## Configuration persistante

Conserver les options propres à chaque source dans sa base de destination, en s'appuyant si possible sur la table de configuration existante `dbo.ConfigMemory`.

La persistance des options est souhaitée ; le schéma définitif reste à arrêter. Il devra couvrir notamment :

- L'identité de l'instance source et celle du consommateur, sans alias de serveur lié.
- Le répertoire local de capture et son chemin UNC correspondant.
- Les paramètres de capture, de traitement, de rétention et d'alerte.
- La version du déploiement.

Séparer logiquement la configuration de l'état de traitement : fichier courant, offset validé, progression et erreurs. Les mots de passe ne doivent pas figurer dans cette configuration ni dans les journaux.

Un redéploiement doit préserver les options existantes, sauf modification explicitement demandée.

## Ordre de déploiement retenu

### Prérequis : connexions, répertoire et partage

Supposer disponibles des connexions SQL directes en authentification Windows avec privilèges `sysadmin` sur le producteur et le consommateur. Aucun mapping de login ni serveur lié n'est requis.

Créer sur le producteur le répertoire local des `.xel` et un partage dont la nomenclature reflète l'instance auditée. Accorder au service SQL du producteur les droits d'écriture locaux, et à l'identité réseau du service SQL du consommateur l'énumération, la lecture et la suppression des fichiers. Coordonner permissions SMB et NTFS ; le partage doit permettre la suppression.

L'automatisation PowerShell de ces opérations Windows est à considérer. Elle exige des droits Windows et un canal d'administration distante, que les droits SQL `sysadmin` ne garantissent pas. Le compte du moteur SQL peut être découvert via `sys.dm_server_services` ; pour un compte virtuel, l'identité réseau peut être celle du compte ordinateur du domaine.

Valider l'accès UNC depuis le contexte réel du moteur SQL consommateur, pas seulement depuis la session PowerShell de l'administrateur.

### 1. Installer le consommateur

Créer d'abord la base propre à la source sur le consommateur, y déployer configuration, tables et mécanisme de consommation, puis créer sa tâche SQL Agent.

L'activation avant apparition des premiers `.xel` est souhaitée mais reste à tester. Le code de lecture prévoit une attente de 5 secondes lorsqu'aucun événement n'est retourné ; la procédure principale tente cependant actuellement de démarrer XE localement avant sa boucle. Retirer ce couplage et distinguer répertoire vide, partage inaccessible et fichier illisible avant de confirmer ce démarrage en attente.

### 2. Installer le producteur

Déployer directement le login d'exécution, le déclencheur LOGON et la session XE sur la source, puis démarrer la capture lors du déploiement. Préserver son démarrage automatique avec SQL Server. L'exploitation du consommateur n'assure ensuite aucun pilotage distant de ces composants.

Effectuer la bascule de l'ancien traitement et vérifier la chaîne complète. La suppression automatique reste conditionnée à la validation de sa règle de sécurité décrite ci-dessous.

Chaque étape doit pouvoir être relancée après un échec, sans renommer à nouveau des tables déjà archivées ni réinitialiser involontairement la configuration ou la progression.

## Orchestration PowerShell

Utiliser `Invoke-SqlQueries.psm1` comme moteur d'exécution, sous un script orchestrateur. Le module a été examiné : il accepte fichiers ou chaînes SQL, découpe les lots `GO`, conserve une connexion par appel, expose les messages SQL et propose journalisation et arrêt sur erreur. Aucun correctif n'a encore été appliqué.

PowerShell orchestre les connexions directes, les paramètres et l'ordre des étapes. Les opérations SQL restent dans des scripts SQL distincts. Points à traiter avant usage : découpage CRLF/LF, fermeture garantie des ressources en cas d'exception, mélange des flux avec `OutputLogFileName`, activation de `-Verbose` pour les instructions, et propagation fiable des erreurs. La branche d'authentification SQL contient aussi `$pwds` au lieu de `$Pwd`, même si le déploiement retenu utilise Windows. `Invoke-SqlQueriesWithLog` est une fonction vide. La copie sous `MiscTests` diffère du module racine : importer explicitement celui retenu.

Les instructions contenant des identifiants secrets doivent être exclues ou masquées dans les journaux.

## Tables et historique

Lors d'un changement de structure nécessitant de nouvelles tables, renommer les anciennes avec un suffixe identifiant leur génération, puis créer les nouvelles sous le nom générique utilisé par le traitement courant.

Le renommage doit prendre en compte les contraintes, index et dépendances des modules SQL. Renommer une table ne suffit pas à garantir que toutes les références pointeront vers la nouvelle table.

La convention des suffixes et la liste des tables concernées restent à définir. Les archives ne doivent pas être supprimées automatiquement par le déploiement.

Pour les installations historiques, les anciennes données restent sur la source. Leur transfert vers le consommateur ne fait pas partie de cette migration. Le traitement local remplacé doit être arrêté lors de la bascule pour éviter un traitement concurrent et une suppression concurrente des fichiers.

## Disponibilité et capacité

L'écriture locale découple la capture de la disponibilité du consommateur. Une interruption réseau retarde le traitement plutôt que de rendre immédiatement indisponible la cible d'écriture.

Cette autonomie dépend de la capacité locale. Il faut dimensionner le répertoire de trace selon le débit produit et la durée d'interruption à absorber, et surveiller l'espace libre ainsi que le retard de consommation. La politique de rollover doit être cohérente avec cette durée : elle ne doit pas supprimer silencieusement des fichiers encore nécessaires au traitement.

Une perte du disque source peut faire perdre les fichiers non encore consommés. Le choix de lecture UNC accepte cette limite en échange de l'indépendance de la capture vis-à-vis du serveur dédié.

## Suppression des fichiers : investigation ouverte

`GetCurrentTargetFile()` consulte actuellement les DMV locales pour exclure le fichier actif et régler une temporisation. Elle ne peut pas être déplacée telle quelle sur le consommateur. Aucun remplacement distant permanent n'est retenu.

L'historique Git confirme que la stratégie fondée sur les noms existait déjà : avant le commit `9f474aa` (version 2.7), `FichierLiberable()` identifiait le premier fichier lorsqu'il en existait plusieurs, et la suppression cherchait un fichier précédant le dernier fichier traité. En version 2.7, `GetCurrentTargetFile()` apparaît tandis que l'ancienne fonction, renommée `FileCanBeDisposed()`, subsiste pour la temporisation. Le motif précis du remplacement n'a pas été retrouvé.

Lors d'une observation en lecture seule de SQL2K19 le 20 novembre, le fichier actif indiqué par les DMV était vide ; plusieurs anciens fichiers étaient également vides. Dernier fichier présent, dernier fichier non vide et dernier fichier traité sont donc des notions distinctes. Ce constat ne valide pas une règle de suppression.

Hypothèse à tester : constater un successeur de la même capture, relire le précédent après son dernier offset validé, traiter tout événement supplémentaire et ne le rendre supprimable qu'après validation durable. Une lecture sans résultat à un instant donné ne prouve pas à elle seule la fermeture du fichier : il reste à démontrer que le successeur exclut toute écriture ultérieure dans le précédent.

Tester rotation, arrêt/redémarrage XE, redémarrage SQL, restauration d'anciens fichiers et visibilité UNC. Les DMV peuvent servir de référence pendant les essais locaux, sans devenir une dépendance d'exploitation. Ne pas activer la nouvelle suppression avant validation ; la lecture et la consolidation peuvent être testées séparément.

L'utilisateur a arrêté la capture FullQryAudit de SQL2K19 après l'observation du 20 novembre. L'assistant ne doit pas la redémarrer pour les essais sans instruction ; prévoir une session de test distincte. Le 27 novembre, l'utilisateur a confirmé un test arrêt/redémarrage établissant le nouveau fichier et la remise à 1 des séquences, décrit dans la section `FirstEventTimeOfSession`. Ce test ne valide pas la règle de suppression ; les essais de rotation et de suppression restent à réaliser dans cette investigation.

## Points restant à trancher

- Convention de nommage des bases, tâches, répertoires, partages et tables archivées.
- Identité stable d'une source et traitement des renommages ou remplacements d'instances.
- Droits nécessaires au fonctionnement continu, distincts des droits de déploiement.
- Règle sûre de suppression par UNC sans connaissance distante du fichier actif.
- Découpage précis des objets locaux et centraux, notamment ceux utilisés par le déclencheur de connexion.
- Reprise des fichiers déjà présents lors de la bascule et frontière entre ancien et nouveau traitement.
- Schéma de configuration, automatisation Windows et correctifs du module PowerShell.
- Remplacement ou abandon explicite du repli actuel sur les connexions vivantes du producteur.

## Validation attendue

Adapter les tests existants à cette topologie, en vérifiant particulièrement :

- La lecture UNC d'un fichier actif et la stabilité des événements associés à un offset déjà lu.
- L'absence de pertes et de doublons après arrêt brutal ou redémarrage du consommateur.
- La coupure réseau pendant la lecture, puis le rattrapage après reconnexion.
- La continuité de capture pendant l'arrêt du consommateur, dans la capacité prévue.
- L'indépendance des tâches lorsque l'une des sources devient inaccessible.
- La suppression uniquement des fichiers terminés et durablement traités.
- La relance d'un déploiement interrompu et la conservation des paramètres.
- Le débit de consommation avec plusieurs producteurs simultanés et la capacité de résorber un retard.

## Référence technique

[Documentation Microsoft de `sys.fn_xe_file_target_read_file`](https://learn.microsoft.com/fr-fr/sql/relational-databases/system-functions/sys-fn-xe-file-target-read-file-transact-sql) pour les paramètres de lecture et la sémantique de reprise par fichier et offset. Les tests du projet restent nécessaires pour valider le comportement dans la topologie retenue.

## Complément : export vers Log Analytics et reprise de la discussion

Décisions et observations du 20 novembre 2026. Objectif complémentaire : garder `FullAudit` petite dans SQL Express en exportant les événements consolidés vers des fichiers locaux, puis Azure Log Analytics (LA). La réflexion a évolué vers un fichier complet et reprenable par journée, daté par `DateStart`. Le protocole définitif reste à valider ; voir la dernière section de ce document.

### Chaîne envisagée

`FullAudit → export JSONL UTF-8 local → Azure Monitor Agent → table personnalisée LA`.

L'agent collecte les fichiers locaux et envoie les événements ; LA ne lit pas directement la table SQL et ne conserve pas le fichier original. Une table personnalisée et une règle de collecte DCR sont nécessaires. Le choix des fichiers évite de développer l'envoi des lots par l'API d'ingestion, mais ne supprime pas les contraintes de schéma ou de taille des champs du service, à valider notamment pour les longs textes SQL.

Le consommateur suspendrait sa lecture des `.xel` à un point choisi, par exemple au début de la journée après confirmation de la sauvegarde de la base : finir et valider le lot courant, exporter hors transaction bloquante, confirmer le succès de l'export, purger seulement les rangées exportées, puis reprendre au checkpoint. La capture reste autonome et accumule les événements pendant cette pause. L'intégration de ce cycle n'est pas encore implémentée.

`xp_cmdshell` peut lancer le script PowerShell et attendre sa fin. Avec un appelant sysadmin, le processus utilise le compte du service SQL ; celui-ci doit pouvoir lire le script, écrire les fichiers et ouvrir la connexion SQL Windows de l'exporteur. Aucun essai de lancement par `xp_cmdshell` n'a encore été effectué. SQL Express impose aussi de remplacer l'ordonnancement Agent prévu initialement.

### Requête retenue pour la prochaine étape

Requête révisée, testée et jugée performante par l'utilisateur : exporter une journée à la fois, celle du plus ancien événement présent. `DateStart` fournit la date du nom du fichier :

```sql
Select
 DateStart, jsonline = (Select A.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
From
  (
  select Top 1
    DateStart=Convert(date, Event_time)
  , DateOffSet=DATEPART(TZOFFSET, Event_Time)
  From FullAudit
  Order by event_time
  ) as Today
  CROSS APPLY (select TodayTs=TODATETIMEOFFSET(DateStart, DateOffSet) ) as TodayTs
  JOIN
  FullAudit as A
  ON A.event_time >= TodayTs And A.Event_time < DATEADD(Day, 1, TodayTs)
```

La borne initiale est le minuit de `DateStart` avec le décalage du plus ancien événement ; la borne de fin, exclue, est obtenue par `DATEADD(Day, 1, TodayTs)`. Le décalage reste fixe dans cet intervalle, y compris lors d'un changement d'heure. Ne purger que les rangées effectivement exportées. Une journée encore alimentée peut être exportée partiellement ; la suspension de consommation et les arrivées tardives restent à coordonner.

Cette requête remplace celle du script `Export-FullAuditToJsonLines.ps1`. Celui-ci lit `DateStart` sur la première rangée, écrit uniquement `jsonline` et nomme le fichier `FullAudit_<source>_<DateStart en yyyyMMdd>_<identifiant unique>.jsonl`. L'identifiant final évite les écrasements lors d'un nouvel export de la même journée. Si le résultat est vide, aucun fichier n'est créé et le résultat indique zéro rangée. Le script reste en lecture seule : sans purge ultérieure, une relance sélectionne de nouveau la plus ancienne journée.

### Prototype et mesures

Le fichier `Export-FullAuditToJsonLines.ps1` est un prototype PowerShell 7 : `SqlDataReader` lit progressivement les chaînes produites par SQL, puis `StreamWriter` écrit en UTF-8 sans BOM avec tampon. Pas de `ConvertTo-Json`, ni de `Utf8JsonWriter` nécessaire puisque SQL sérialise déjà les objets. Le script ne purge aucune donnée.

- Mesure de l'utilisateur : environ 878 000 rangées en 5 secondes pour quatre colonnes converties en JSON et matérialisées dans une table temporaire. Cela n'inclut pas l'export fichier et n'est pas directement comparable au test suivant.
- Export complet exécuté sur SQL2K19 : 873 639 rangées, toutes les colonnes, 461 435 283 octets (440,06 Mio), en 38,885 secondes d'export, soit environ 22 467 rangées/s et 11,32 Mio/s.
- Fichier : `export-test/FullAudit_._SQL2K19_20261120T204819215Z_d3b9eaf2db8f4e9982b5d3927b5c0357.jsonl`.
- Un premier essai de 1 000 rangées sur quatre colonnes a produit 1 000 lignes JSON valides ; le fichier complet n'a pas fait l'objet d'une validation exhaustive de chaque ligne.

Le prototype écrit un fichier `.partial`, ferme et vide les flux puis le renomme en `.jsonl`. Il s'agit d'un test autonome ; le protocole de publication reste à tester avec l'agent. Voir la section « Publication et reprise des fichiers » pour la distinction entre les deux recommandations Microsoft sur le renommage et l'arrivée de gros fichiers. La collecte exige JSONL, fichier local et UTF-8 ; les fichiers déjà suivis doivent être alimentés par ajout, sans écrasement. La taille finale et les règles de rotation restent à déterminer.

### Historique : réception et validation initialement envisagées

Séparer les deux purges : la suppression SQL peut suivre un export local complet et durable ; la suppression du fichier nécessite une confirmation LA si l'on veut éviter de se fier uniquement à un délai. Un délai de conservation ne constitue pas un accusé de réception.

Un contrôle PowerShell local, lancé par un ordonnanceur externe, interrogerait l'API de requête LA. Il n'est pas fourni automatiquement par l'agent et reste à développer, avec une identité Azure autorisée à lire la table. En cas d'erreur ou de résultat partiel, conserver le fichier et réessayer.

Métadonnées proposées : identité source/génération, identifiant de lot (éventuellement fourni par une séquence SQL), nombre attendu et chemin du fichier, destination LA, dates et états de l'export. Un nom daté peut aussi contenir lot et nombre attendu, mais les clés de recherche doivent figurer dans chaque événement JSON. Conserver un petit registre local des lots pour les reprises.

Une identité BIGINT avait été évoquée pour identifier les événements. La vérification de la définition actuelle a depuis montré que `FullAudit` n'en possède pas. La proposition initiale de compter des identités distinctes contiguës est conservée uniquement comme historique et remplacée par la cible de validation par fichier décrite en début de document.

Si un lot comporte des trous, cette preuve par intervalle ne s'applique pas : comparer les identités attendues ou adopter un autre protocole explicite. Ne pas considérer les identités comme nécessairement continues après rollback, redémarrage ou remise à zéro. La présence des rangées ne prouve pas l'intégrité de tous leurs champs ni l'absence de troncature.

### Ancienne liste de travaux — remplacée par l'état courant

1. Finaliser la clôture journalière proposée à partir de 3 h le lendemain, le contrôle des retards et le parcours de plusieurs journées sans purge intermédiaire.
2. Figer l'ensemble exporté, relever nombre et bornes, puis produire les métadonnées de lot sans changer cet ensemble.
3. Définir le protocole de fichier compatible avec l'agent, les reprises et le reset transactionnel TRUNCATE/réinsertion décrit ci-dessous.
4. Tester le lancement sous le compte réel via `xp_cmdshell`, sans transaction bloquant la lecture PowerShell.
5. Configurer et tester l'agent, la DCR et la table LA, puis le contrôle exact de réception et la suppression des fichiers confirmés.
6. Mesurer le nouvel export journalier et le reset ; les mesures précédentes ne couvrent pas ce cycle.

### Historique : clôture après 3 h et reset de FullAudit

Réflexion conservée le 20 novembre 2026. L'utilisateur ne considère pas encore cette solution comme satisfaisante ou finalisée. Le but est un seul fichier logique complet par journée, contenant uniquement ses événements, et une reprise possible sans doublons.

**Éligibilité proposée :** ne jamais exporter la journée en cours ; ne pas exporter hier avant 3 h du matin aujourd'hui. Une journée D ne devient donc admissible qu'à partir de D+1 à 03:00. Cela fixe une heure minimale d'extraction, pas une promesse de disponibilité immédiate dans LA. Avant 3 h, les journées antérieures à hier peuvent rester admissibles, sous réserve des contrôles de retard à définir.

Une variable SQL mémoriserait la journée courante pour détecter le changement de jour. Ce changement ne doit pas déclencher seul l'export à minuit : vérifier aussi l'heure et l'état du cycle. Continuer à consommer avant le déclenchement permet d'absorber les événements retardés ; la capture reste autonome pendant les pauses du consommateur.

Cycle envisagé :

1. Attendre l'éligibilité et vérifier la sauvegarde si elle reste un prérequis. Définir un contrôle du retard de consommation.
2. Terminer le lot courant, faire son COMMIT, puis suspendre le remplissage de `FullAudit`. Figer la borne de conservation pour tout le cycle, même si le traitement traverse minuit.
3. Exporter les journées admissibles de la plus ancienne à la plus récente, une journée et un fichier à la fois. Vérifier chaque fichier local : lecture SQL terminée sans erreur, nombre attendu, fichier fermé et flux vidés vers le disque. Ce succès local est distinct de la confirmation LA.
4. Seulement après succès de tous les exports, PowerShell exécuterait sur une même connexion SQL une transaction : copier les rangées à conserver dans `#Reste`, faire `TRUNCATE TABLE FullAudit`, réinsérer `#Reste`, puis COMMIT. Un échec du reset doit provoquer le rollback.
5. Reprendre la consommation au checkpoint. Les fichiers exportés restent conservés jusqu'à confirmation ultérieure dans LA.

La copie conserve les événements à partir du début de la première journée non exportée, borne incluse, et toute autre donnée non couverte par un export validé. Après export de la veille à partir de 3 h, le reste est normalement la journée courante partielle. Avant 3 h, si seules les journées plus anciennes ont été exportées, hier doit aussi être conservé. Ne pas utiliser le début de la dernière journée exportée comme borne de conservation.

L'objectif est de remplacer des DELETE volumineux par un seul TRUNCATE et la réinsertion du reste. La copie temporaire, le TRUNCATE et la réinsertion doivent être dans la même transaction et sur la connexion PowerShell hébergeant `#Reste`. Le long export fichier doit rester hors de cette transaction ; ne pas bloquer sa connexion de lecture par la transaction de la procédure appelante.

**Hypothèse historique corrigée :** les échanges suivants sur l'identité précédaient la vérification de la définition de `FullAudit`, qui n'a pas de colonne identité. Ils restent une note générique, sans exigence de restauration de compteur pour cette table. Vérifier les contraintes interdisant éventuellement TRUNCATE et préserver les checkpoints.

#### Méthode proposée pour reprendre le compteur d'identité

Exemple fourni par l'utilisateur le 24 novembre 2026, conservé pour la future implémentation. Après TRUNCATE, une insertion explicite de l'identité précédente suivie d'un DELETE permet d'amorcer le compteur sans conserver cette rangée. Contrairement à TRUNCATE, le DELETE ne remet pas le compteur à zéro. Dans cet exemple, les dernières insertions doivent reprendre à 3 puis 4.

```sql
drop table if exists #tmp
SELECT top 0
    Id = IDENTITY(bigint, 1, 1),
    j=0
INTO #Tmp

insert into #tmp (j) values (1), (2)
select * From #tmp
truncate table #tmp
insert into #tmp (j) values (3), (4)
select * From #tmp
truncate table #tmp ;
set identity_insert #tmp on;
insert into #tmp (id, j) values (2, 0);
delete #tmp
set identity_insert #tmp off;
insert into #tmp (j) values (3), (4)
select * from #tmp
```

Cet exemple générique ne s'applique pas à la définition actuelle de `FullAudit`, dépourvue d'identité. La valeur 2 et la colonne `j` sont celles de la démonstration. Pour une autre table avec identité, prévoir la gestion du compteur, des contraintes et des chemins d'erreur ; ne pas transposer le DELETE sans filtre après réinsertion de données à conserver. L'exemple n'a pas été exécuté par l'assistant lors de son enregistrement.

Points à résoudre avant implémentation :

- Trois heures donnent une marge aux arrivées, mais ne prouvent pas l'exhaustivité après panne, coupure UNC ou retard important. Définir un critère de rattrapage et le sort d'un événement de D reçu après publication de D.
- Définir le fuseau des journées et de 03:00, et les bornes lors des transitions été/hiver. La requête actuelle conserve un décalage fixe sur son intervalle.
- Parcourir plusieurs journées alors que les lignes exportées restent dans `FullAudit` jusqu'au reset final : la requête actuelle sélectionne toujours la plus ancienne journée. Ajouter une borne de parcours ou un état des jours déjà exportés.
- Reconnaître un fichier journalier complet lors d'une relance, distinguer les fichiers partiels et gérer le cas export réussi/reset non committé. Le GUID du prototype empêche l'écrasement, mais ne garantit pas un unique fichier logique par journée.
- Coordonner sauvegarde, seuil de 3 h, suspension, état du cycle et reprise après redémarrage. Un échec de fichier interdit de purger les données non confirmées.
- Mesurer copie, réinsertion, journalisation, index et occupation de `tempdb` ; dimensionner la base Express pour les journées conservées et l'espace `.xel` pour la pause.

Le filtre précédemment discuté `DateStart < CONVERT(date, SYSDATETIMEOFFSET())` exclurait aujourd'hui mais n'appliquerait pas le délai de 3 h pour hier. Il ne constitue pas l'implémentation de la nouvelle règle.

**État du code :** aucun seuil de 3 h, parcours de plusieurs journées, reset transactionnel ou contrôle LA n'est encore implémenté. Le prototype reste une lecture/export d'une journée, sans purge SQL. La requête testée ci-dessus reste enregistrée ; la présente section expose les adaptations futures, sans la modifier implicitement.

Références consultées : [collecte JSON par agent](https://learn.microsoft.com/en-us/azure/azure-monitor/vm/data-collection-log-json), [API de requête LA](https://learn.microsoft.com/en-us/azure/azure-monitor/logs/api/overview), [limites Azure Monitor](https://learn.microsoft.com/en-us/azure/azure-monitor/fundamentals/service-limits), [xp_cmdshell](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/xp-cmdshell-transact-sql), [automatisation SQL Express sans Agent](https://learn.microsoft.com/en-us/troubleshoot/sql/database-engine/backup-restore/schedule-automate-backup-database).
