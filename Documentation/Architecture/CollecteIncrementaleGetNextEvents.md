# Lecture incrémentale avec GetNextEvents

Code de référence dans [QueryAuditToolForMSSql.Consumer.sql](../../QueryAuditToolForMSSql.Consumer.sql).

Le consommateur lit les XEL par UNC avec `sys.fn_xe_file_target_read_file`. La sélection automatique peut elle-même vérifier l’existence d’événements après le checkpoint. Un lot peut donc occasionner plusieurs appels au lecteur XE. La [procédure de reprise](GestionCheckpointsEtReprise.md) appelle désormais `GetNextEvents` une seule fois par lot et capture les métadonnées avec `INSERT ... OUTPUT`. Le test interne de présence d’événements peut toujours occasionner une lecture XE supplémentaire.

Le gain de performance de lectures plus importantes reste à mesurer. La taille des fichiers, le débit SMB, le traitement XML et les écritures SQL détermineront le débit effectif.

Le couple fichier / offset identifie la progression de lecture. Plusieurs événements peuvent partager un même offset ; le point de reprise ne doit être validé qu'après prise en charge de tous les événements correspondants.

Les tests existants du projet ont notamment vérifié que le nombre d'éléments d'un offset ne change plus une fois cet offset lu. Cette propriété fait partie des acquis à préserver et à revérifier avec la lecture UNC. Elle ne justifie pas à elle seule une refonte de la reprise existante.

Conserver la lecture d'un fichier à la fois, depuis le dernier offset validé. La cible est actuellement configurée à 40 Mo par fichier ; une reprise lit généralement moins que le fichier complet. Ce réglage encadre le volume du fichier, pas le nombre de rangées ni la mémoire occupée après conversion XML. Aucun découpage supplémentaire par nombre d'événements n'est prévu.

La capture écrit les tampons dans le fichier ; plusieurs événements partagent donc un offset. Un appel à la fonction peut retourner plusieurs tampons. `MAX_DISPATCH_LATENCY`, actuellement à 15 secondes, pilote le dispatch de la capture et ne limite pas un appel à un offset. Rien dans les références consultées n'établit que la fonction de lecture force elle-même un flush.

## Contrat de GetNextEvents

`dbo.GetNextEvents(@evFileName nvarchar(256), @fileOffset bigint)` classe les fichiers par `Priority` dans `Candidates`. La première branche admissible détermine `ToGo.fileOffsetToStart`.

1. Le fichier explicitement demandé, s’il appartient au répertoire configuré. La lecture reprend après `@fileOffset` ou commence au début si ce paramètre vaut `NULL`.
2. Le fichier du dernier checkpoint, déterminé par `ChkPointTime DESC`, si son offset est positif et qu’aucun successeur n’a été enregistré ou que la lecture après cet offset retourne encore des événements. La valeur conventionnelle 0 signale un fichier vide terminé. Elle ne sert jamais de position de reprise automatique.
3. Le plus ancien nom précédant celui du checkpoint, par exemple un fichier restauré, lorsque cette branche est admissible et que la continuation n'a pas priorité. La lecture commence au début du fichier.
4. Le premier nom suivant celui du checkpoint ou, sans checkpoint, le premier fichier disponible. La lecture commence au début du fichier.

`NextEvFileName` désigne le successeur immédiat selon l'ordre des noms présents. Ce n'est pas nécessairement le prochain fichier qui sera traité : un fichier ancien restauré peut avoir priorité. Sans successeur enregistré, une pause du fichier courant ne suffit pas à passer aux fichiers restaurés. La sélection du successeur ne lit pas son contenu et n'exclut pas les fichiers vides.

`BatchRowNumber` numérote les lignes du résultat final de chaque appel, y compris la ligne de suivi d’un fichier vide. La procédure capture la ligne 1 par `OUTPUT` ; ce numéro ne définit ni un ordre d’événements XE ni une position de reprise. Les deux tables temporaires partagent le schéma retourné par la fonction, augmenté de `CheckpointOffset`.

### Deux offsets pour distinguer lecture et reprise

Contrat vérifié le 15 décembre 2026 dans `dbo.GetNextEvents` et `dbo.CompleteQueryAuditWithConnectionInfo`.

- `fileOffsetNextEvents` reprend directement `ev.file_offset`, la position du tampon contenant l’événement lu. Si le lecteur XE ne renvoie aucun événement pour le fichier sélectionné, l’`OUTER APPLY` conserve une ligne de suivi où cette colonne vaut `NULL`. Le test de présence est donc `IS NOT NULL`, même si la position vaut zéro.
- `CurrentOrNewerfileOffset` vaut `ISNULL(ev.file_offset, ToGo.fileOffsetToStart)`. Pour chaque événement, les deux offsets sont identiques. Sur la ligne de suivi, seul `CurrentOrNewerfileOffset` conserve la position de départ. Il reste lui aussi à `NULL` si la lecture a commencé sans offset.

| Résultat en mode automatique | Traitement par la procédure |
|---|---|
| Zéro ligne | Aucun fichier sélectionné : attendre 5 secondes hors transaction. |
| `fileOffsetNextEvents IS NOT NULL` | Insérer l’événement dans `#Tmp` en conservant le nom `fileOffsetNextEvents`. |
| `fileOffsetNextEvents IS NULL` et `NextEvFileName IS NULL` | Attendre 5 secondes hors transaction avant de réessayer. |
| `fileOffsetNextEvents IS NULL` et `NextEvFileName IS NOT NULL` | Inscrire le successeur sur le checkpoint existant. Si le fichier est vide depuis l’origine et que la lecture reste vide, la procédure crée un checkpoint à 0 pour le nettoyage. |

En inspection avec un nom de fichier explicite, la fonction ne retourne pas de successeur. Dans les deux modes, `CurrentOrNewerfileOffset` seul ne permet pas de savoir si la lecture a produit un événement. Sa valeur par ligne ne devient pas automatiquement le checkpoint du lot.

Les noms `NextFileToThisOne`, `ResumeAfterProcessedBuffer` et `forwardMove` ne décrivent plus cette version. La [note de test du 9 décembre](../Validation/TestsLectureIncrementale.md) reste valable pour l'observation d'une lecture vide immédiate sur fichier actif ; son analyse de l'ancienne sélection `forwardMove` est historique.

Le [contrat de reprise](GestionCheckpointsEtReprise.md) décrit le traitement de ces résultats par la procédure.

## Référence technique

[Documentation Microsoft de `sys.fn_xe_file_target_read_file`](https://learn.microsoft.com/fr-fr/sql/relational-databases/system-functions/sys-fn-xe-file-target-read-file-transact-sql) pour les paramètres de lecture et la sémantique de reprise par fichier et offset. Les tests du projet restent nécessaires pour valider le comportement dans la topologie retenue.

[Index documentaire](../README.md)
