# Checkpoints et reprise transactionnelle

Code de référence dans [QueryAuditToolForMSSql.Consumer.sql](../../QueryAuditToolForMSSql.Consumer.sql).

`dbo.CompleteQueryAuditWithConnectionInfo` matérialise les événements d’un seul fichier. Les événements d’un même tampon doivent tous être traités avant de valider sa position.

Le point de reprise dans `dbo.ExtEvProcessedChkPoint` est le couple (`evFileName`, `OfBufferOffset`). Plusieurs événements peuvent partager le même `#Tmp.fileOffsetNextEvents`.

## Sélection du fichier et lecture du lot

La procédure charge le lot avec un seul appel à [GetNextEvents](CollecteIncrementaleGetNextEvents.md), avant la transaction de consolidation. Un `INSERT` imbriqué remplit `#Tmp` avec les événements et les métadonnées du fichier ; son `OUTPUT` alimente `#CurrentFileWithUnreadEventsAndNextFile` depuis les lignes effectivement insérées.

`BatchRowNumber`, calculé par `ROW_NUMBER()` dans la projection finale de `GetNextEvents` (GNE), permet de capturer la ligne 1 sans `TOP` extérieur sur le DML imbriqué. Ce numéro local ne représente ni un ordre XE ni un offset. GNE calcule `LastfileOffsetInBatch` par `MAX(F.file_Offset) OVER (PARTITION BY NULL)` sur les événements lus. Chaque événement porte le même maximum. La ligne de suivi d’une lecture vide porte `NULL`.

La ligne de suivi d’une lecture vide doit entrer dans `#Tmp` afin que son nom, ses offsets, son successeur et sa référence soient capturés. Elle est ensuite supprimée de `#Tmp` par `fileOffsetNextEvents IS NULL`, avant les diagnostics et la consolidation. Sans fichier sélectionné, les deux tables restent vides. Sans événement ni successeur, la procédure attend cinq secondes hors transaction.

`#Tmp` reprend les colonnes de GNE. La procédure principale (PP) ajoute `CheckpointOffset` uniquement à la table de suivi. Elle capture `OUTPUT inserted.*` avec `BatchRowNumber = 1`. L’offset individuel de cette ligne peut différer du maximum du lot.

La table de suivi conserve aussi les dates de création UTC et régionale, le nom du fichier, son successeur et `SessionStartTime`. Le coût des métadonnées répétées dans `#Tmp` et, en mode diagnostic, dans `TraceDataModel` reste à mesurer.

`ChkPointTime` utilise `datetimeoffset(7)` avec `SYSDATETIMEOFFSET()` comme valeur par défaut. Le choix du dernier checkpoint par date décroissante compare ainsi des instants avec leur décalage, y compris lors du retour à l’heure d’hiver. Les checkpoints sont retirés par fichier après confirmation de sa suppression, sans purge par âge.

La transaction couvre les données consolidées et le checkpoint.

- Si la lecture donne `fileOffsetNextEvents IS NULL` avec un successeur, la procédure inscrit `NextEvFileName` sur le checkpoint du même fichier où `OfBufferOffset = CurrentOrNewerfileOffset`.
- Pour un lot non vide, PP reprend directement `LastfileOffsetInBatch` dans `CheckpointOffset` avant la transaction. Pour une lecture vide après un tampon déjà traité, il reste à `NULL`. Le tampon existant conserve sa position.
- Si le fichier est vide depuis l’origine et que son successeur existe, `EmptyCompletedFile = 1` et `CheckpointOffset` reçoit la valeur conventionnelle 0. Ce cas exige à la fois `CurrentOrNewerfileOffset IS NULL` et un maximum nul dans `#Tmp`. La valeur 0 seule ne permet pas de conclure que le fichier est vide.
- Si `CheckpointOffset` est non nul et que le couple fichier/offset est absent, la procédure insère le checkpoint. Le Profiler reprend cette position. Sans nouvelle position, la procédure efface le message précédent et ne le réémet pas.
- Juste avant `COMMIT`, la procédure réutilise `CheckpointOffset` pour renseigner le successeur et passer `Committed` à 1 sur le checkpoint correspondant. Ce bit vaut 0 par défaut.
- Après un rollback, ces changements ne sont pas validés. La suppression physique se fait hors transaction, au tour suivant, à partir des checkpoints persistés.

Les [essais de reprise](../Validation/TestsRepriseEtSuppression.md) distinguent les tests isolés des observations sur les fichiers réels.

## Diagnostic et traitement des erreurs

À chaque démarrage de la procédure, `dbo.TraceDataModel` est recréée à partir de `#Tmp` vide avec une colonne supplémentaire `SeqImport`. Elle reçoit les événements uniquement si `dbo.ModeDebug() = 1`. Son contenu de diagnostic disparaît au redémarrage.

Dans le `CATCH`, la procédure conserve le résultat de `dbo.FormatRunTimeMsg` dans la variable table `@ProcessAuditLog` avant d’annuler la transaction éventuelle. Le message survit au `ROLLBACK`. La procédure l’inscrit ensuite dans `dbo.ProcessAuditLog`, appelle `dbo.SendEmail` et signale l’erreur au journal SQL Server avec `RAISERROR ... WITH LOG`. La capture du producteur continue.

## Cas de reprise

La procédure ne resélectionne plus le fichier entre la capture des métadonnées et le chargement du lot : les deux proviennent du même résultat. Tant que F1 contient des événements après le tampon 420, la branche `StillWorkingOnFile` lui donne priorité, même si un successeur est déjà enregistré. Sans successeur enregistré, F1 conserve cette priorité même pendant une pause.

Si F2 apparaît après l’énumération du successeur, sa présence pourra être reconnue au tour suivant. La lecture unique ne rend pas l’état du répertoire et du fichier actif atomique.

Si F1 ne retourne plus rien après le tampon 420, la ligne de suivi contient `fileOffsetNextEvents = NULL` et `CurrentOrNewerfileOffset = 420`. Sans F2, la procédure attend. Dès que la lecture voit F2, la procédure inscrit son nom sur le checkpoint existant de F1 à la position 420. Après validation, le nettoyage intervient au tour suivant, après la lecture de GNE.

## Cas limites à vérifier

- **Restauration sans checkpoint.** Vérifier que les métadonnées capturées et les événements chargés désignent le même fichier. Le risque antérieur de sélectionner deux fichiers différents entre deux appels est supprimé par le chargement unique.
- **Fichier vide dès l’origine avec successeur.** Le checkpoint à 0 permet le nettoyage au tour suivant. Le [test sur tables temporaires](../Validation/TestsRepriseEtSuppression.md) couvre cette logique. Il reste à établir si XE produit ce cas en capture réelle.
- **Inactivité au-delà de la rétention.** Vérifier que le dernier checkpoint de F1 reste disponible après la pause et reçoit le nom de F2 à la rotation.

Voir aussi le [nettoyage après validation](GestionCycleDeVieFichiersXel.md).

[Index documentaire](../README.md)
