# Répartition des responsabilités du déploiement

**Statut au 24 novembre 2026 : inventaire technique historique à conserver comme référence du découpage du script. Les décisions courantes sont maintenues dans [MIGRATION_MULTI_PRODUCTEURS.md](MIGRATION_MULTI_PRODUCTEURS.md).** Les compléments d'export ci-dessous retracent des propositions antérieures (journées, clôture à 3 h, identité) et ne constituent plus la cible. La définition actuelle de FullAudit n'a pas de colonne identité ; voir l'état courant du cadrage pour les lots par génération/séquences, la segmentation et le contrôle LA simplifié. Éviter de maintenir deux copies concurrentes de ces décisions.

Analyse du script local `QueryAuditToolForMSSql.sql`, dans son état de travail au 16 novembre 2026. Complément à [la cible de migration](MIGRATION_MULTI_PRODUCTEURS.md). Les numéros de lignes ci-dessous sont des repères dans cet état du script.

Mise à jour des décisions : 20 novembre 2026. Déploiement PowerShell par connexions SQL Windows directes avec droits `sysadmin` sur les deux instances ; aucun serveur lié. Installer le consommateur en premier, puis la capture. Aucun pilotage distant de la capture ou du déclencheur par le consommateur en exploitation.

## Conclusion de l'examen

La majorité des objets SQL va dans la base de destination sur le consommateur. Le producteur conserve la session Extended Events, le déclencheur LOGON et son login d'exécution. Le déclencheur actuel émet directement un événement contenant les informations de connexion : il ne dépend pas des tables d'audit ni des fonctions de la base applicative.

Il n'apparaît donc pas nécessaire de conserver une base applicative de traitement sur le producteur pour ces composants. Les anciennes bases restent sur les sources pour leur historique, conformément à la décision de migration.

Le déplacement de la procédure principale ne suffit toutefois pas : elle assure également le pilotage et la surveillance de la capture et consulte les connexions vivantes de l'instance. Ces responsabilités doivent être séparées du traitement des fichiers.

## Inventaire et destination

« Déploiement » désigne le pilote PowerShell utilisant `Invoke-SqlQueries.psm1`. Il prépare et ordonne les opérations ; les objets sont créés sur le producteur ou le consommateur selon la colonne Destination.

| Responsabilité actuelle | Repères et objets | Destination et adaptation |
|---|---|---|
| Création de la base, mode FULL, tailles et croissance | 11–20 | Consommateur, une base par source. Dimensionnement et sauvegardes à prévoir sur ce serveur. |
| Initialisation et évolution des options | 21–63, `ConfigMemory` ; ajout final vers 2055 | Base de destination. Séparer les paramètres de capture locale des chemins de lecture UNC et des options de traitement. L'UPDATE actuel qui impose 120 jours à chaque déploiement doit être réévalué pour préserver les choix existants. |
| Version installée et substitution de modèles SQL | 82–133, `Version`, `TemplateReplace` | Génération pilotée par le déploiement ; version centrale dans la base de destination. Prévoir aussi une preuve de la version réellement déployée sur la source. |
| Valeurs dérivées et commandes de capture | 138–292, `EnumsAndOptions` | À scinder : options de traitement sur le consommateur ; génération des commandes de capture pour exécution sur le producteur. |
| Vérification du répertoire de trace | 294–308, `dm_os_enumerate_filesystem` | Deux vérifications : chemin local sur le producteur, chemin UNC depuis le service SQL du consommateur. Le script actuel vérifie un répertoire existant ; il ne le crée pas. |
| Suppression de l'ancienne tâche avant remplacement | 310–330 | Déploiement : arrêter le traitement concerné et confirmer son arrêt avant de remplacer ses objets. Lors de la migration, traiter aussi l'ancienne tâche sur la source. |
| Suppression globale des modules SQL | 332–349 | Consommateur, à limiter aux objets appartenant à l'outil. Ne pas appliquer cette suppression globale à `master` sur la source. |
| Activation Database Mail, compte, profil et opérateur Agent | 352–513, `EmailSetup` | Consommateur. Distinguer les ressources communes à l'instance des destinataires propres à chaque source. |
| Historique de tâche et notifications | 515–640, `ViewLastJobExec`, `ShowLastJobStatus`, `SendEmail` | Consommateur. Identifier explicitement la tâche et la source. Plusieurs noms et références sont actuellement fixes. |
| Formatage des erreurs | 653–711, `FormatRunTimeMsg`, `FormatCurrentMsg` | Consommateur pour le traitement ; le déclencheur conserve son formatage autonome sur la source. |
| Login d'exécution du déclencheur | 713–739, `FullQryAuditUser` | Producteur. Le script crée déjà ce login avec un mot de passe aléatoire et lui accorde `VIEW SERVER STATE` et `ALTER TRACE`. Ce login est distinct de l'identité Windows utilisée pour le déploiement direct. |
| Capture des informations LOGON | 745–815, `LogonFullQryAuditTrigger` | Producteur. Lecture de `EVENTDATA` et des sessions locales, émission JSON/binaire via `sp_trace_generateevent`. Pas d'appel réseau à ajouter dans ce chemin de connexion. |
| Autoprotection du déclencheur | 784–813 | Producteur : formatage de l'erreur et tentative de désactivation locale. La surveillance locale éventuelle est distincte de la consommation ; aucune interrogation distante permanente n'est retenue. |
| Arrêt, suppression, création et démarrage de la session XE | Modèles 182–265 ; exécution 819–835 | Producteur, commandes envoyées par connexion SQL directe au déploiement. Préserver le démarrage automatique de la capture au redémarrage de la source. |
| Inventaire des fichiers observés | 846–855, `FileMonitoring` | Base de destination ; alimenté à partir de l'énumération UNC. |
| Points de reprise | 876–910, `ExtEvProcessedChkPoint` | Base de destination ; noms de fichiers cohérents avec le chemin UNC utilisé pour la lecture. |
| Historique des connexions et audit consolidé | 916–976, `ConnectionsHistory`, `FullAudit` | Base de destination, avec leurs index. Anciennes tables laissées sur la source. |
| Journal du traitement | 981–1013, `ProcessAuditLog` | Base de destination. Distinguer indisponibilité du partage, panne de capture et erreur de consolidation. |
| Compression des tables | 1014–1059 | Consommateur ; évaluer son édition SQL, pas celle du producteur. Limiter l'opération aux tables voulues. |
| Énumération et sélection des fichiers | 1061–1086, `DirFromTraceDirOnly` | Consommateur, sur le répertoire UNC. Conserver le filtrage qui exclut les sous-répertoires. |
| Identification du fichier actif | 1087–1108, `GetCurrentTargetFile` | Dépendance à remplacer par une règle fondée sur les fichiers, non encore validée. Voir ci-dessous. |
| Lecture incrémentale des événements | 1109–1212, `GetNextEvents` | Consommateur, avec chemins UNC. Conserver les tests acquis sur les offsets et l'ordre de traitement. |
| Identification d'une génération de capture | 1224–1230, `FirstEventTimeOfSession` | Base de destination : état de traitement propre à cette source. Le script actuel recrée et réinitialise cette table au déploiement ; définir explicitement sa conservation ou sa remise à zéro lors d'une nouvelle génération de tables. |
| Décodage des événements LOGON | 1238–1268, `ExtractConnectionInfoFromEvents` | Consommateur. Les données nécessaires voyagent déjà dans le fichier XE. |
| Modèle de lecture, séquence et diagnostic | 1272–1314, `SeqImport`, `ModeDebug`, `TraceDataModel`, `MakeTraceInProfiler`, `DateStr` | Base de destination. Diagnostic exécuté sur le consommateur ; réexaminer le cycle de recréation des objets de debug. |
| Consolidation, dédoublonnage, checkpoint et rétention | 1329–1830, `CompleteQueryAuditWithConnectionInfo` | Consommateur, après extraction des accès à l'état vivant du producteur. Conserver la cohérence transactionnelle existante. |
| Suppression des fichiers traités | 1736–1764, `xp_delete_files` | Décision prise par le consommateur après COMMIT. Exécution proposée sur le chemin UNC avec les droits nécessaires ; à valider dans l'environnement. |
| Analyse des postes habituels par login | 1832–1860, `HostMostUsedByLoginName` | Base de destination, sur l'historique de la source concernée. |
| Création, planification, notification et lancement de tâche | 1862–1993 | Consommateur : une tâche par source. Noms de tâches, planifications et identifiants fixes à adapter pour leur coexistence. |
| Requêtes de diagnostic de fin de script | Après 1993 | Séparer les outils de diagnostic des étapes d'installation exécutées automatiquement. Les vues système de diagnostic doivent être interrogées sur l'instance concernée. |

## Dépendances à extraire de la procédure principale

### Pilotage et surveillance de la capture

Au démarrage, `CompleteQueryAuditWithConnectionInfo` exécute `StartExtendedSession` (vers 1335). En fin de boucle, elle vérifie `sys.dm_xe_sessions` et `sys.server_triggers` (vers 1783–1801). Dans son CATCH, elle arrête la session XE locale (1819–1820).

Sur le consommateur, ces références regarderaient la mauvaise instance. Décision : retirer de la consommation le démarrage, l'arrêt et les vérifications directes de l'état XE et du déclencheur. L'installation de la capture reste effectuée directement sur le producteur par PowerShell.

L'arrêt de la capture sur erreur du consommateur contredirait l'autonomie recherchée. Une erreur de traitement arrête ou fait réessayer le traitement concerné, journalise et alerte ; elle ne provoque plus automatiquement l'arrêt de la capture. Les politiques locales pour manque d'espace ou incident de capture restent à définir séparément.

Une capture arrêtée ne doit pas empêcher de vider les fichiers déjà produits. L'absence de nouveaux événements ne prouve ni une panne de capture ni sa bonne santé.

### Fichier actif : remplacement à valider

`GetCurrentTargetFile` interroge les DMV XE de l'instance locale. Son déplacement sur le consommateur ne fournirait pas l'état de la source. Aucun serveur lié ni mécanisme permanent de collecte distante n'est retenu pour remplacer cet accès.

Les chemins de capture locaux et les chemins UNC restent distincts dans la configuration. Les identités persistées dans les checkpoints et utilisées dans les comparaisons doivent rester cohérentes lors de la migration.

Le remplacement de la fonction concerne au moins :

- L'exclusion du fichier actif de la suppression, vers 1746–1748.
- La temporisation lorsque le traitement a rejoint le fichier actif, vers 1773–1779.

Ne pas revenir sans validation à la règle « garder le fichier le plus récent ». L'historique Git confirme son existence avant la version 2.7 : `FichierLiberable()` puis `FileCanBeDisposed()` ; le commit `9f474aa` introduit aussi `GetCurrentTargetFile()`. L'ancienne fonction subsiste alors pour la temporisation. La raison exacte du remplacement n'a pas été retrouvée.

Observation en lecture seule le 20 novembre sur SQL2K19 : le fichier actif indiqué par les DMV était vide et plusieurs anciens fichiers étaient également vides. Ne pas confondre dernier fichier présent, dernier fichier non vide et dernier fichier traité ; `GetNextEvents()` ignore les fichiers vides lors de sa sélection du suivant.

Hypothèse de travail : constater un successeur de la même capture, effectuer une dernière lecture du précédent après le checkpoint, puis ne supprimer qu'après validation de tous ses événements. La dernière lecture vide n'est pas une preuve autonome de fermeture : il faut démontrer que la présence du successeur implique la fin définitive des écritures dans le précédent. Tester aussi restauration de fichiers et visibilité SMB. Aucune suppression automatique nouvelle ne doit être activée avant cette validation.

La temporisation pourrait être fondée sur l'absence de nouveaux événements ; son comportement sous faible activité continue reste à mesurer. Ne pas confondre ce réglage de performance avec la preuve nécessaire à la suppression.

### Connexions ouvertes avant le début de capture

Vers 1591–1632, la consolidation recherche d'abord les informations dans `ConnectionsHistory`. Si elles manquent, elle consulte `sys.dm_exec_sessions` et `sys.dm_exec_connections` en utilisant le `session_id` de l'événement.

Ces DMV doivent désigner la source. Sur le consommateur, le même numéro de session pourrait appartenir à une connexion sans rapport avec l'événement : ce repli serait incorrect.

Deux options restent ouvertes :

- Prélever sur le producteur un état des connexions lors du démarrage de capture, avec leur identité et leur instant de connexion, puis le transmettre au consommateur.
- Abandonner le repli vivant et conserver une indication explicite lorsque les informations historiques manquent. Un repli distant permanent ne fait pas partie de la cible sans accès SQL distant en exploitation.

Un instantané initial ne garantit pas à lui seul l'exhaustivité : la coordination entre installation du déclencheur, démarrage de capture et acquisition de l'instantané doit être définie. La consolidation normale continue de reposer sur les événements LOGON du fichier.

## Configuration à découpler

`EnumsAndOptions` utilise actuellement `DB_NAME()` pour coupler base, tâche, session XE, répertoire et préfixe de fichier. Cette convention doit être rendue explicite dans la nouvelle configuration.

| Paramètre ou état | Propriétaire proposé |
|---|---|
| Identités des instances, nom de session et correspondance des chemins | Configuration de la base de destination, utilisée par le déploiement direct et la lecture UNC. |
| Répertoire local, taille des fichiers, limite de rollover, options XE | Paramètres du producteur, mémorisés centralement et appliqués à distance. |
| Répertoire UNC et motif des fichiers à lire | Consommateur. |
| Rétention de l'audit, temporisations, diagnostic | Consommateur, par base. |
| Fichier/offset validés, génération de capture, inventaire observé | État persistant du consommateur, par base. |
| Profil Mail et ressources Agent communes | Consommateur, à portée d'instance. |
| Destinataire et identification de la source dans les alertes | Configuration par source, avec choix éventuel d'un défaut commun. |
| Identifiants du déploiement | Préparation des accès ; distincts du login du déclencheur et du compte Windows d'accès UNC. |

Les références codées en dur à `FullQryAudit` doivent être recensées dans les fonctions, vues, messages et étapes Agent. Par exemple, `ViewLastJobExec` reçoit un paramètre mais construit actuellement son filtre avec la constante `FullQryAudit` (vers 521).

## Frontières proposées pour les futurs scripts

Les lots suivants sont des responsabilités logiques orchestrées par PowerShell. Le consommateur est préparé avant le producteur.

| Lot | Lieu d'exécution | Contenu |
|---|---|---|
| Préparer les accès | Connexions SQL directes et administration Windows | Authentification Windows `sysadmin`, répertoire local, partage nommé pour la source et droits du service SQL consommateur. Automatisation Windows à considérer séparément des droits SQL. |
| Préparer la destination | Consommateur | Base, configuration, génération des tables, modules de traitement, journalisation. |
| Préparer l'exploitation | Consommateur, avant la capture | Mail, opérateur, tâche par source et planifications. Activation en attente sans `.xel` à tester après retrait du démarrage XE local. |
| Déployer la capture | Connexion SQL directe au producteur | Login du déclencheur, déclencheur, session XE, vérification du répertoire local et version déployée. |
| Basculer | Pilotage du déploiement | Arrêt confirmé de l'ancien traitement, frontière de reprise, activation du nouveau traitement, vérification de bout en bout. |

La bascule doit distinguer l'arrêt du consommateur historique de l'arrêt éventuel de la capture. Il ne faut pas appeler aveuglément l'ancien chemin d'erreur qui arrête XE pour accomplir une simple suspension de traitement.

## Ordre de travail suggéré

1. Définir les identités et les chemins indépendants dans la configuration.
2. Valider une règle de suppression sans DMV distantes et un démarrage de consommation sur répertoire vide.
3. Trancher le repli sur les connexions préexistantes et la politique d'erreur du consommateur.
4. Extraire le lot producteur, sans dépendance aux tables centrales.
5. Adapter le lot consommateur et les objets Agent à plusieurs bases coexistantes.
6. Écrire le scénario de bascule et de versionnement, puis l'orchestration.
7. Rejouer les tests de reprise et de charge avec plusieurs sources, coupure UNC et redémarrages indépendants.

## Module PowerShell et paramètres

Le module racine `Invoke-SqlQueries.psm1` a été examiné et sa syntaxe PowerShell vérifiée. Il conserve une connexion entre les lots d'un appel ; les scripts peuvent ainsi utiliser `USE` et des tables temporaires. L'orchestrateur doit appeler directement chaque instance, identifier l'étape et arrêter l'enchaînement sur échec. Points relevés : `$pwds` au lieu de `$Pwd` dans la connexion SQL, séparation limitée aux fins de ligne CRLF et aux lignes `GO` simples, absence de `try/finally` garantissant la fermeture des ressources, variables globales d'erreur, et fusion des flux lorsque `OutputLogFileName` est utilisé. La journalisation des instructions nécessite `-Verbose` ; exclure les secrets. `Invoke-SqlQueriesWithLog` est vide. Aucun correctif n'est encore appliqué.

| Famille | Paramètres et valeurs actuels ou entrées à prévoir |
|---|---|
| Déploiement | Instances source et consommatrice, identifiant stable de source, base de destination, journal, activation de la tâche. Connexions Windows, sans mot de passe SQL demandé. |
| Fichiers et Windows | Répertoire local, hôte et nom de partage, UNC, option de préparation automatique. Découvrir le service moteur SQL via `sys.dm_server_services` et résoudre son identité réseau ; un compte virtuel utilise généralement le compte ordinateur de domaine pour SMB. Le producteur doit écrire localement ; le consommateur doit énumérer, lire et supprimer via SMB et NTFS. |
| `ConfigMemory` | `MaxSpaceInGB_ForExEventSessTargetFiles=70`, `RootAboveDir` à remplacer/compléter par les chemins distincts, `RetentionPeriodDays=120`, `EMailForAlert`, `mailserver_name`, `SmtpPort=25`, `enable_ssl=0`, `EmailUsername=NULL`, `EmailPassword=NULL`. |
| Capture | Fichiers de 40 Mo ; rollover calculé par Go × 1024 / 40 ; `MAX_MEMORY=40MB`, `MAX_EVENT_SIZE=40MB`, `ALLOW_SINGLE_EVENT_LOSS`, dispatch 15 s, partition mémoire NONE, causalité OFF, démarrage automatique ON. |
| Événements | `user_event`, `rpc_completed`, `sql_statement_completed` ; non système, session > 50 ; événement utilisateur 82 et marqueur `LoginTrace`. |
| Consommation | Attente 5 s sans résultat ; attente 15 s sous 100 requêtes au fichier actif à remplacer ; `MAXDOP 1`, purge de l'audit par 100 000 lignes maximum, fuseau `Eastern Standard Time`, debug désactivé. |
| Base et Agent | FULL, tailles initiales 100 Mo, croissance 100 Mo, maximum illimité ; propriétaire Agent `sa`, démarrage avec Agent et relance toutes les 15 minutes. |
| Noms dérivés | Base, tâche, planifications, session, trigger, login, profil Mail, opérateur et préfixe des fichiers ; supprimer les collisions dues aux noms fixes. |

Les réglages internes ne sont pas tous destinés à devenir des questions posées à l'utilisateur. Dériver les noms d'une convention explicite incluant l'instance auditée. Les droits Windows de création de partage ne sont pas garantis par `sysadmin` SQL ; valider les accès UNC dans le contexte réel du moteur consommateur.

## État des vérifications au 20 novembre 2026

À la date de cet inventaire : inspection du code, de l'historique Git et lectures SQL locales uniquement, sans déploiement, suppression de fichier ni essai contrôlé de rotation/redémarrage par l'assistant. Une lecture SQL a constaté la session FullQryAudit active sur SQL2K19 et le trigger désactivé ; l'utilisateur a ensuite arrêté la capture. Ne pas la redémarrer sans instruction et prévoir une session distincte pour les futurs essais. Ce constat daté ne constitue pas une surveillance de l'état courant. Depuis, le 27 novembre 2026, l'utilisateur a confirmé un test arrêt/redémarrage : nouveau fichier et séquence recommençant à 1 pour chaque démarrage. Voir [le cadrage courant](MIGRATION_MULTI_PRODUCTEURS.md#firsteventtimeofsession--origine-et-test-de-redémarrage) pour les résultats et l'examen du script restant à faire ; la suppression des fichiers n'est pas validée par ce test.

## Complément : cible SQL Express et export Log Analytics

La discussion ultérieure du 20 novembre ajoute un objectif : réduire la conservation dans `FullAudit` et exporter vers LA par fichiers JSONL. Les lignes ci-dessus décrivent le déploiement actuel ; pour SQL Express, remplacer les créations de tâches SQL Agent par un ordonnanceur externe ou un service, à définir.

| Responsabilité nouvelle | Composant prévu |
|---|---|
| Choisir le moment d'extraction | Procédure de consommation : variable de journée, seuil proposé D+1 à 03:00 pour D, contrôle de retard à définir, COMMIT du lot courant et sauvegarde si requise. Suspendre le remplissage pendant export et reset. Jamais d'export de la journée courante. |
| Sérialiser les données | SQL, avec sous-requête corrélée `FOR JSON PATH, WITHOUT_ARRAY_WRAPPER` : un objet par rangée. |
| Lire et écrire le fichier | PowerShell 7 : `SqlDataReader` et `StreamWriter` UTF-8 tamponné. Prototype `Export-FullAuditToJsonLines.ps1` présent ; aucune purge SQL. |
| Lancer depuis SQL | `xp_cmdshell` envisagé, hors transaction bloquante ; identité service SQL à valider. Exemple fourni, pas encore exécuté. |
| Remettre SQL en état et reprendre | Après validation locale de tous les fichiers du cycle, PowerShell exécuterait une transaction SQL : copie des données non exportées dans une table temporaire sur sa connexion, TRUNCATE et réinsertion avec préservation de l'identité et de son compteur. La procédure reprend au checkpoint. À concevoir et tester. |
| Acheminer vers LA | Azure Monitor Agent, fichiers locaux JSONL, DCR et table personnalisée. Pas encore configuré ou testé. |
| Confirmer réception | Contrôle PowerShell externe via API de requête LA, clés de lot dans chaque événement et registre local. À développer. |
| Supprimer les JSONL | Après validation du lot dans LA ; conserver les fichiers si contrôle incomplet ou en erreur. |

La requête journalière révisée, les métadonnées, les limites de la validation par identité BIGINT et les mesures sont consignées dans [le complément du cadrage de migration](MIGRATION_MULTI_PRODUCTEURS.md#complément--export-vers-log-analytics-et-reprise-de-la-discussion). La requête testée et jugée performante par l'utilisateur sélectionne le jour du plus ancien événement : `DateStart` et son décalage déterminent le minuit inclus, puis `DATEADD(Day, 1, TodayTs)` la fin exclue. Elle est intégrée au script PowerShell ; `DateStart`, et non la date d'exécution, date le nom du fichier. Aucun fichier créé si aucune rangée n'est retournée. L'identité BIGINT existante peut servir à la validation d'un lot contigu après vérification préalable de sa continuité ; le nom réel de cette colonne reste à confirmer dans l'implémentation.

Export complet de test réalisé : 873 639 rangées, 461 435 283 octets, 38,885 secondes. Ce test a lu toutes les colonnes et écrit un fichier local ; aucune donnée SQL supprimée, aucune ingestion LA testée, aucune capture démarrée. Le prototype utilise un renommage final de fichier partiel ; adapter cette publication avant de cibler un répertoire surveillé par l'agent.

### Dernière réflexion : fichier journalier après 3 h et reset transactionnel

Objectif souhaité : un fichier complet et reprenable par journée. Ne jamais exporter aujourd'hui ; ne rendre hier admissible qu'à partir de 03:00 aujourd'hui. Les journées plus anciennes peuvent être parcourues dans l'ordre. Ce délai est une marge opérationnelle et non une preuve que tous les événements sont consommés. La solution n'est pas encore considérée comme finalisée par l'utilisateur.

Le cycle prévoit de stabiliser le remplissage, exporter journée par journée, vérifier tous les fichiers locaux, puis remplacer les gros DELETE par une seule transaction de copie/TRUNCATE/réinsertion du reste. Figer la borne : début de la première journée non exportée, qui peut être hier avant 3 h, ou aujourd'hui après export de la veille. Préserver toute donnée non couverte par un export validé. Confirmation LA et suppression des JSONL restent ultérieures et distinctes du reset SQL.

À résoudre : retards supérieurs à 3 h et événements reçus après clôture ; fuseau et changements d'heure ; passage d'une journée à la suivante sans purge intermédiaire ; fichier stable et reprise sans doublons ; export terminé mais reset non committé ; restauration des valeurs et du compteur d'identité après TRUNCATE, y compris reste vide ; contraintes et coût du reset ; coordination avec la sauvegarde et capacité Express. Voir [la dernière réflexion du cadrage](MIGRATION_MULTI_PRODUCTEURS.md#dernière-réflexion--clôture-après-3-h-et-reset-de-fullaudit) pour le détail.

Le prototype n'applique ni le seuil de 3 h ni le parcours multijour ni le reset. Aucun script SQL ou PowerShell n'a été modifié pour cette réflexion ; les décisions et limites sont conservées dans les documents.

### Complément du 24 novembre 2026 : reprise de l'identité

L'utilisateur propose d'amorcer le compteur après TRUNCATE par une insertion explicite de la dernière identité sous `IDENTITY_INSERT ON`, puis de supprimer la rangée d'amorçage avec DELETE avant de reprendre les insertions. Son exemple complet sur `#Tmp` est conservé dans [le cadrage de migration](MIGRATION_MULTI_PRODUCTEURS.md#méthode-proposée-pour-reprendre-le-compteur-didentité). Résultat attendu de l'exemple : reprise à 3 puis 4 après amorçage à 2.

La future responsabilité du reset inclut donc la sauvegarde du compteur, la préservation des identités réinsérées, le retrait ciblé de l'éventuelle rangée d'amorçage et la remise à OFF de `IDENTITY_INSERT`, avec gestion des erreurs et des contraintes de `FullAudit`. Le DELETE sans filtre de la démonstration ne doit pas supprimer les données conservées. Méthode enregistrée, sans exécution ni intégration au code de production.
