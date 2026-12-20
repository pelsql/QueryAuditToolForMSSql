# Essais de lecture incrémentale

## Observation confirmee par Maurice — 9 decembre 2026

La capture reste demarree et le fichier XEL est encore actif. Lorsqu'on appelle
`sys.fn_xe_file_target_read_file` avec le nom exact du fichier et le dernier
`file_offset` lu, l'appel retourne immediatement zero rangee s'il n'y a pas de
nouveaux evenements apres cet offset. Il n'attend pas la prochaine emission.

```sql
SELECT *
FROM sys.fn_xe_file_target_read_file(
    @evFileName,
    NULL,
    @evFileName,
    @ProcessedBufferOffset
);
```

Dans cet essai historique, `@ProcessedBufferOffset` représente la position du dernier tampon traité. Dans le code actuel, cette valeur correspond à `dbo.ExtEvProcessedChkPoint.OfBufferOffset` et au paramètre `@fileOffset` de `dbo.GetNextEvents` en lecture explicite.

Ce resultat est une observation du test dans l'environnement de Maurice.
Zero rangee signifie que rien de nouveau n'est disponible a cet instant ;
cela ne prouve pas que le fichier est ferme ou definitivement termine.

## Condition du test

Le script `Test-XelReadActiveFile.sql` filtre les evenements sur le SPID de la
connexion ayant cree la capture. La premiere tentative de production depuis
une autre fenetre ne pouvait donc pas etre capturee. Le test a fonctionne apres
le retour dans la connexion productrice correcte. La lecture peut se faire
depuis une autre connexion.

## Conséquence pour la version actuelle

Une lecture vide ne démontre pas la fermeture du fichier. [GetNextEvents](../Architecture/CollecteIncrementaleGetNextEvents.md) conserve le fichier du dernier checkpoint tant qu’aucun successeur n’a été enregistré. L’ancienne branche `forwardMove` permettait de basculer sur un fichier restauré pendant une simple pause et risquait de relire le fichier actif depuis le début. L’essai du 9 décembre précède ce changement.

À reproduire sur UNC avec le même fichier, en comparant le nombre d’événements de chaque tampon déjà lu avant et après une nouvelle écriture. La stabilité de ce nombre a été observée lors des essais antérieurs.

[Index documentaire](../README.md)
