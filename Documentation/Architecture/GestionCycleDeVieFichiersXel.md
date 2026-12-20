# Cycle de vie des fichiers XEL

Code de référence dans [QueryAuditToolForMSSql.Consumer.sql](../../QueryAuditToolForMSSql.Consumer.sql).

`DirFromTraceDirOnly` utilise `sys.dm_os_enumerate_filesystem` pour énumérer les noms et chemins. La date de référence est `FileCreationTimeFromNameUtc`, extraite du suffixe FILETIME du nom en `datetimeoffset(7)` UTC (`+00:00`). Les étapes arithmétiques conservent `datetime2(7)` ; une étape nommée ajoute ensuite explicitement le décalage UTC. La fonction expose aussi `FileCreationTimeFromNameRegional`, le même instant en `datetimeoffset(7)` dans le fuseau `Eastern Standard Time`, ainsi que les dates Windows `creation_time`, `last_write_time` et `last_access_time` pour consultation.

`GetNextEvents` transmet les deux représentations sous les noms `fileCreateTime` et `fileCreateTimeRegional` jusque dans `#CurrentFileWithUnreadEventsAndNextFile`, y compris sur une lecture vide. Les checkpoints conservent uniquement la date UTC en `datetimeoffset(7)` ; leur branche de reprise reconstruit la représentation régionale sans nouvelle énumération. Le repli initial de [la référence de session](IdentificationSessionsXE.md) utilise la date régionale. Les calculs restent décomposés en étapes nommées et les exemples commentés sont conservés.

Les deux dates sont disponibles pour les diagnostics directs des fonctions. Les journaux existants conservent leur date UTC et le chemin du fichier : aucune seconde date persistée n’est nécessaire pour identifier celui-ci. Observation utilisateur du 16 décembre 2026 : les dates extraites des noms correspondent aux dates Windows retournées par SQL à quelques fractions de seconde près ; l’Explorateur affiche cinq heures de moins pour les fichiers de décembre, conformément à leur représentation régionale.

## Invariant de lecture des fichiers XEL

Pour une même capture, dès que le successeur F2 est visible dans le répertoire, **F1 est complet et entièrement lisible**. Aucune écriture ultérieure dans F1 n’est attendue. Par définition, un fichier restauré est lui aussi complet et entièrement lisible dès sa mise à disposition du consommateur.

Cet invariant du projet permet de traiter le dernier tampon de F1 sans imposer une lecture vide de confirmation. Le checkpoint indique jusqu’où les événements ont été traités. La seule présence de F2 ne suffit donc pas à autoriser la suppression de F1.

## Suppression des fichiers — mécanisme actuel

`GetCurrentTargetFile()` reste une référence de l'ancien modèle local ; le consommateur n'interroge aucune DMV distante pour identifier le fichier actif. La stratégie courante utilise l'ordre des noms, les offsets traités et le successeur connu.

La boucle de nettoyage se trouve au début de chaque tour, **hors transaction** : elle reprend les suppressions au démarrage, puis après le COMMIT du lot précédent, même sans nouveaux événements.

1. Choisir, par nom décroissant, un fichier ayant un checkpoint `Committed = 1` et `NextEvFileName IS NOT NULL`.
2. Si le fichier existe, appeler `master.sys.xp_delete_files` et vérifier le retour.
3. Confirmer que le fichier est absent et que le répertoire parent reste accessible.
4. Supprimer toutes les lignes de checkpoint de ce fichier, puis poursuivre la boucle.
5. En cas d'échec, lever l'erreur et conserver les checkpoints pour reprendre après correction et redémarrage. Un fichier déjà absent avec parent accessible est accepté, notamment après une interruption entre suppression physique et nettoyage SQL.

### Diagnostic d’une suppression manquée

Si `xp_delete_files` retourne `NULL` ou un code non nul, la procédure consigne le chemin et le code dans `dbo.ProcessAuditLog`. Si elle ne peut confirmer à la fois l’absence du fichier et l’accès au répertoire parent, elle consigne le chemin et l’échec de la vérification. Dans ces deux branches, `fileCreationTime` reprend la date UTC du fichier enregistrée dans le checkpoint. La variable de transfert et la colonne du journal utilisent également `datetimeoffset(7)` pour conserver le décalage. `MsgDate` indique quand l’erreur a été consignée.

L’erreur levée ensuite passe par le [traitement commun des erreurs](GestionCheckpointsEtReprise.md). Deux entrées peuvent donc décrire un seul échec. Une exception levée directement par `xp_delete_files` peut atteindre le `CATCH` avant l’écriture du détail.

`xp_delete_files` n'est pas transactionnel. Les suppressions ne se font jamais dans la transaction de consolidation ; un rollback du lot ne rend pas ses nouveaux checkpoints supprimables. L'ancienne proposition de descendre une chaîne et de s'arrêter au premier fichier manquant ne décrit pas la boucle implémentée.

La présence d'un successeur peut être enregistrée avec un lot non vide ; le code n'impose pas systématiquement une lecture vide supplémentaire avant suppression. Sur une lecture vide après un tampon déjà traité, le successeur est ajouté au checkpoint existant. La validation fonctionnelle doit donc couvrir les deux chemins.

À chaque tour, PP appelle `GetNextEvents`, enregistre les références de session, puis nettoie les fichiers avant la transaction de consolidation. Si F1 est restauré après suppression de ses checkpoints, il peut être relu depuis le début. Sa disponibilité intégrale ne renseigne pas sur un éventuel traitement antérieur.

Les [observations de reprise](../Validation/TestsRepriseEtSuppression.md) couvrent les redémarrages de XE et de PP ainsi que la restauration de fichiers. Restent notamment à vérifier la reprise après annulation de transaction ou arrêt brutal, la suppression refusée puis rétablie et le cas d’un fichier vide suivi d’un autre.

L'historique `FichierLiberable()` / `FileCanBeDisposed()` puis `GetCurrentTargetFile()` (commit `9f474aa`, version 2.7) reste utile pour retrouver d'anciens cas limites. Il ne constitue plus la description du mécanisme courant. Aucun essai de suppression n'a été exécuté dans le cadre de la mise à jour documentaire du 14 décembre.

Le [plan de tests](../Validation/TestsRepriseEtSuppression.md) distingue les scénarios à reproduire des observations déjà acquises.

[Index documentaire](../README.md)
