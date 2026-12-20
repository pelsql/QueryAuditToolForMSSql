# Identification des exécutions XE

Code de référence dans [QueryAuditToolForMSSql.Consumer.sql](../../QueryAuditToolForMSSql.Consumer.sql).

`SessionStartTime` identifie une exécution XE par la date régionale de création de son premier fichier identifié. La séquence 1 signale le démarrage. La référence sert à l’arrimage et au dédoublonnage.

**Test réalisé et confirmé par l'utilisateur le 27 novembre 2026 :** démarrage de la capture, arrêt, puis redémarrage. Les deux fichiers suivants ont été lus séparément :

- `D:\_Tmp\FullQryAudit\FullQryAudit_0_134403144635860000.Xel`
- `D:\_Tmp\FullQryAudit\FullQryAudit_0_134403145303170000.Xel`

Chaque démarrage a produit un nouveau fichier et `event_sequence` recommence à 1 dans chacun. Ce résultat valide le comportement observé pour un arrêt/redémarrage normal. Il ne faut plus présenter la création d'un nouveau fichier et cette remise à 1 comme des points non testés. Il ne démontre pas à lui seul la présence de la séquence 1 dès la première lecture non vide d'un fichier encore actif, ni la sûreté de la suppression des fichiers.

Fonctionnement à préserver :

- Le script ne lit qu'un fichier à la fois ; un lot de lecture ne mélange donc pas deux exécutions successives de la capture.
- Lorsque la lecture contient la séquence 1, la date régionale de création du fichier devient la référence de tout le lot.
- L'absence de séquence 1 dans les lectures suivantes est normale : conserver la référence déjà établie. Une rotation de fichier au sein de la même exécution ne crée pas une nouvelle génération.
- En exploitation, la référence doit rester cohérente avec les points de reprise. L'installation actuelle exige un schéma neuf ; une migration de checkpoints et de référence existants n'est pas automatisée.

**Historique du type :** avant la version 2.7, `ExtendedSessionCreateTime` provenait de `sys.dm_xe_sessions.create_time`, documenté par Microsoft comme `datetime`. Le commit `9f474aa` du 13 décembre 2024 (version 2.7) remplace cette origine par le `event_time` de la séquence 1 et introduit le nom `FirstEventTimeOfSession`, en conservant le type `datetime`. L'oubli d'adaptation du type est plausible ; la raison précise de l'abandon de la DMV n'est pas confirmée par l'historique examiné.

Les trois colonnes `SessionStartTime` de la table de référence, de `ConnectionsHistory` et de `FullAudit` utilisent `datetimeoffset(7)`. Les checkpoints ne stockent plus cette référence : leur ancienne colonne était alimentée mais jamais relue par le traitement. La résolution par fichier reste assurée par `dbo.SessionStartTime`. Les dates XE et FILETIME en UTC sont converties une fois dans le fuseau `Eastern Standard Time`. La date de fichier `fileCreateTime` reste en UTC (`+00:00`), en `datetimeoffset(7)`, dans les checkpoints. Les purges de `event_time` et `SessionStartTime` utilisent `SYSDATETIMEOFFSET()` pour mesurer des jours écoulés. Le [LOGON](ArrimageConnexionsEtSQL.md#contrat-temporel-du-logon) conserve également son décalage en `datetimeoffset(7)` et sa purge utilise `SYSDATETIMEOFFSET()`. La date `ChkPointTime` des [checkpoints](GestionCheckpointsEtReprise.md) utilise également `datetimeoffset(7)`. Les heures locales sans décalage des journaux conservent leur traitement existant.

**Examen du script à faire :** vérifier que `GetNextEvents`, `CompleteQueryAuditWithConnectionInfo`, la table de référence et les checkpoints tiennent avec ce fonctionnement, en particulier :

- la présence de la séquence 1 dans la première lecture non vide d'une nouvelle exécution, et le traitement si elle manque ; la configuration actuelle `ALLOW_SINGLE_EVENT_LOSS` ne garantit pas l'absence de pertes d'événements, même lorsque les fichiers sont conservés ;
- l'ordre des fichiers, les rotations, les reprises et l'éventuelle relecture d'un fichier d'une génération antérieure ;
- la cohérence entre la référence attribuée, les données consolidées et le checkpoint en cas d'échec ou de relance ;
- le repli sur la création du fichier en l’absence de référence connue et la reprise d’une capture partiellement consommée avec un état neuf
- la cohérence des références lors d’une rotation réelle et d’une restauration.

La sélection et le contrat de retour de `GetNextEvents` ont été révisés ; l'examen spécifique de la référence de session et les essais de reprise restent à compléter. Le test utilisateur ne vaut pas validation complète de ce mécanisme.

Références Microsoft : [type de `sys.dm_xe_sessions.create_time`](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-xe-sessions-transact-sql?view=sql-server-ver17), [nouveau fichier à chaque cycle arrêt/démarrage](https://learn.microsoft.com/fr-fr/sql/relational-databases/extended-events/advanced-viewing-of-target-data-from-extended-events-in-sql-server), [rétention et pertes autorisées par XE](https://learn.microsoft.com/en-us/sql/t-sql/statements/alter-event-session-transact-sql).

Le code actuel utilise le triplet `(event_time, SessionStartTime, Event_Sequence)` pour le dédoublonnage ; l'index `iSeqEvents` n'est pas déclaré UNIQUE. L'examen du script doit vérifier l'unicité attendue et la cohérence de ce mécanisme avec la reprise.

## Association au fichier et au successeur — 17 décembre 2026

`GetNextEvents` donne priorité à la séquence 1, puis à la référence du fichier enregistrée dans `dbo.SessionStartTime`, puis à sa date régionale de création. Ce dernier repli reste une approximation pour une rotation restaurée sans historique. La procédure initialise les associations absentes du fichier courant et du successeur. Elle actualise uniquement le fichier courant si sa référence change. Un successeur déjà connu conserve donc sa référence pendant le traitement de fichiers restaurés.

Les écritures de cette table précèdent la transaction de consolidation. Le [test isolé](../../MiscTests/Test-SessionStartTime.sql) exécuté sur SQL2K19 valide la transmission, la protection du successeur, la correction de la référence héritée et deux instants de même heure locale avec des décalages distincts. Il fournit les références résolues en entrée. La lecture de vrais XEL, la suppression et une interruption entre ces écritures et la consolidation restent à tester.

[Index documentaire](../README.md)
