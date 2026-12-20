# Arrimage des connexions et des requêtes SQL

Les événements de requête ne donnent pas systématiquement l’adresse IP. Sur le [producteur](../../QueryAuditToolForMSSql.Producer.sql), `LogonFullQryAuditTrigger` émet un `user_event` 82 marqué `LoginTrace` si la capture est active. Le JSON encodé en binaire contient `LoginName`, `LoginTime`, `spid`, `client_net_address` et `client_app_name`.

Sur le [consommateur](../../QueryAuditToolForMSSql.Consumer.sql), `dbo.ExtractConnectionInfoFromEvents` décode le JSON et la procédure alimente `dbo.ConnectionsHistory`. Pour chaque requête, elle retient avec `TOP 1` la connexion du même SPID qui la précède, par [génération XE](IdentificationSessionsXE.md) puis séquence décroissantes. Elle peut remonter à une génération précédente. Après consolidation, le nettoyage conserve la dernière séquence de chaque couple SPID/génération.

Le consommateur ne consulte plus ses propres DMV pour retrouver une connexion du producteur. Si l'historique ne fournit aucune correspondance, le résultat porte `Connection not captured in XEL`.

## Contrat temporel du LOGON

`LoginTime` représente l’instant d’exécution du déclencheur, exprimé dans `Eastern Standard Time` avec son décalage UTC. Le producteur utilise `SYSDATETIMEOFFSET()` puis `AT TIME ZONE` : la conversion conserve l’instant même si le producteur utilise un autre fuseau. Le JSON conserve le décalage ; le consommateur le décode explicitement en `datetimeoffset(7)` et le stocke dans `ConnectionsHistory.LoginTime`. Sa purge utilise `SYSDATETIMEOFFSET()` pour comparer des instants, comme celles de `event_time` et `SessionStartTime`. L’arrimage reste fondé sur la génération XE et la séquence, sans comparaison de `LoginTime`.

Ce contrat vise les nouveaux événements et une installation sur schéma neuf. Les anciens JSON sans décalage et les anciennes colonnes `datetime2` nécessitent une migration fondée sur le fuseau du producteur ; leur attribuer implicitement UTC serait incorrect. Une heure locale ambiguë lors du retour à l’heure d’hiver ne peut pas être résolue à partir de cette seule valeur. Aucune migration de données existantes n’est automatisée ici.

## Collecte initiale des connexions

À l’installation complète du producteur, le script respecte cet ordre pour éviter qu'un événement initial tardif supplante un LOGON plus récent dans `ConnectionsHistory`.

1. Démarrer la capture XE.
2. Recenser les connexions utilisateur déjà ouvertes et terminer l'émission des `user_event` au format du déclencheur, avec le marqueur `LoginTrace`.
3. Créer immédiatement le déclencheur LOGON. Conserver son autonomie en évitant toute dépendance à un module applicatif commun.

Une connexion ouverte entre le recensement et l'activation du déclencheur peut échapper aux deux mécanismes. Si une connexion recensée se ferme et qu'une connexion de longue durée reprend son SPID dans cet intervalle, le consommateur peut lui attribuer les informations de la précédente. Ce scénario est jugé peu probable, sans mesure à ce jour. L'erreur peut persister pendant la durée de la nouvelle connexion.

Le curseur statique `InitialLogins` recense les sessions utilisateur de SPID supérieur à 50 dont l’authentification est terminée, y compris les sessions inactives. Il utilise `original_login_name` et la connexion principale pour éviter les doublons MARS. Le filtre XE voit le SPID de l’installateur. Le champ JSON `spid` identifie la session recensée. Seules les requêtes postérieures à son événement peuvent bénéficier de cette association.

Pour la collecte initiale, `LoginTime` provient de `sys.dm_exec_sessions.login_time`. Le script suppose que l’heure locale du producteur est celle de l’Est et applique `AT TIME ZONE 'Eastern Standard Time'`. Cette valeur locale ne distingue pas les deux occurrences d’une heure répétée à l’automne.

La collecte ne s’exécute ni avec `-PrepareOnly`, ni lors d’un simple redémarrage de XE ou de SQL Server.

## Pourquoi émettre avant de créer le déclencheur

Deux signalements d’une même connexion ont des séquences distinctes. Ils peuvent entrer tous deux dans l’historique sans multiplier les lignes d’audit grâce au TOP 1. En revanche, si A est recensée, puis B reprend son SPID et déclenche un LOGON avant l’émission différée de A, la séquence la plus récente désigne A à tort. Le déclencheur utilise `SYSDATETIMEOFFSET() AT TIME ZONE 'Eastern Standard Time'`. Une égalité exacte avec `login_time` de la DMV ne peut pas être présumée. Une procédure auto-start ne garantit pas de précéder les premières connexions clientes.

[Index documentaire](../README.md)
