# Travaux restants

État au 20 décembre 2026, version 3.0.0. L’harmonisation des dates est terminée. Les [essais de reprise](../Validation/TestsRepriseEtSuppression.md) couvrent les redémarrages de XE et de PP ainsi que le retour de fichiers restaurés. Les [tests simulés du déploiement](../../MiscTests/Test-DeploymentSequence.ps1) ne couvrent pas une installation complète entre deux serveurs.

## Écarts à traiter en priorité

- **Nettoyage du fichier relu.** Si GNE trouve encore des événements dans F1 malgré un checkpoint validé qui désigne déjà F2, PP peut supprimer F1 et sa référence de session avant de consolider le lot. Le 20 décembre, avec cet état simulé sur tables temporaires, le sélecteur de nettoyage a retenu F1. Vérifier si cet état survient sur XEL réels et différer le nettoyage du fichier en cours. Aucun incident de ce type n’a été signalé lors des essais.
- **Événements utilisateur.** PP tente de décoder tout `user_event` comme un LOGON. Vérifier le comportement avec un événement étranger au format `LoginTrace` avant d’élargir le déploiement.

- [Collecte initiale des connexions](../Architecture/ArrimageConnexionsEtSQL.md#collecte-initiale-des-connexions) — vérifier dans les XEL et dans PP l’association des requêtes d’une connexion ouverte avant l’installation, puis d’une nouvelle connexion après activation du déclencheur.
- [Cas limites de reprise](../Architecture/GestionCheckpointsEtReprise.md#cas-limites-à-vérifier) — vérifier sur XEL réels la rotation après une inactivité supérieure à la rétention et le fichier vide avec successeur.
- [Arrimage](../Architecture/ArrimageConnexionsEtSQL.md) — décider comment conserver l’identité d’une connexion encore active lorsque son `LoginTime` dépasse la rétention. La purge par date peut supprimer le dernier LOGON du SPID.
- [Nettoyage](../Architecture/GestionCycleDeVieFichiersXel.md) — exécuter le [plan de tests](../Validation/TestsRepriseEtSuppression.md), notamment la reprise après suppression refusée et la vérification des messages dans `dbo.ProcessAuditLog`.
- [Installation](../Deploiement/DeploiementConsommateur.md) — la tâche Agent est créée désactivée. Définir les contrôles précédant sa mise en service.

## Décisions ouvertes

- Frontière de bascule entre ancien et nouveau consommateur, et reprise d'une installation partiellement exécutée.
- Isolation et charge avec plusieurs bases/tâches, droits SMB entre machines, renouvellement des identités réseau et prévention de deux consommateurs simultanés d'une même source.
- Identité de source en cas de renommage/remplacement d'instance, traçabilité des versions et compléments de configuration.
- Correctifs du module PowerShell, chiffrement, compression et dimensionnement des sauvegardes.

## Étude complémentaire : chiffrement et compression

- Examiner le chiffrement de la base consommatrice, notamment TDE : disponibilité pour la version exacte de SQL Server Standard retenue, mise en place, conservation des clés/certificats, sauvegarde/restauration et coût d'exploitation. Distinguer ce besoin du chiffrement des connexions et des fichiers XEL, qui sont des périmètres séparés.
- Réexaminer le mécanisme de compression déjà présent dans le script et mesurer l'intérêt de la compression des tables/index d'audit : espace gagné, coût CPU et effet sur les insertions, lectures et purges, en tenant compte des longs `statement`. Examiner séparément la compression des sauvegardes et son interaction éventuelle avec le chiffrement.

Ces études sont à faire ; aucun mode de chiffrement ni nouvelle politique de compression n'est décidé ou activé à ce stade. L'édition Standard est confirmée, mais sa version de production reste à préciser pour les vérifications de compatibilité.

[Index documentaire](../README.md)
