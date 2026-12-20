# Essais de reprise et de suppression

## Observations de décembre 2026

Maurice a arrêté et redémarré la trace XE et la procédure consommatrice sans incident observé. Lors de restaurations de fichiers XEL, l’ordre de traitement s’est ajusté aux fichiers disponibles. Ces essais confirment la reprise dans les cas observés. Le détail des autres contrôles de cohérence et les comptages par scénario restent à consigner.

Le 20 décembre, les cinq scénarios du [chargement unique](../../MiscTests/Test-SingleReadCapture.sql) et le [test de transmission des références de session](../../MiscTests/Test-SessionStartTime.sql) ont réussi sur SQL Server Express. Ces tests utilisent des tables temporaires.

## Scénarios à contrôler

Utiliser des copies de test. La boucle de suppression est active même si la tâche Agent est désactivée.

| Situation provoquée | Résultat à contrôler |
|---|---|
| Répertoire vide ou dernier fichier sans événement | Attente de cinq secondes, aucune progression artificielle. |
| Plusieurs tampons dont un avec plusieurs événements | Vérifier la consolidation de tous les événements et le maximum calculé par GNE dans `LastfileOffsetInBatch`, indépendamment de la ligne capturée par `BatchRowNumber = 1`. |
| Erreur SQL provoquée dans la transaction | Vérifier l’annulation des écritures du lot, la persistance du message dans `dbo.ProcessAuditLog`, l’alerte et le journal SQL Server. |
| Arrêt avant COMMIT | Le checkpoint antérieur reste utilisable et le fichier du lot reste disponible. |
| F2 apparaît pendant une lecture de F1 | Contrôler les séquences jusqu’au dernier tampon de F1 et la prise en compte de F2 au tour suivant. |
| F2 apparaît après une pause supérieure à la rétention, sans nouvel événement dans F1 | Vérifier que le checkpoint de F1 reste disponible pour le nettoyage et qu’aucune relecture de F1 ne survient. |
| Fin de F1 sans nouvel événement, F2 visible | `fileOffsetNextEvents` vaut `NULL`. `CurrentOrNewerfileOffset` conserve la position de F1. `#Tmp` reste vide et seul le checkpoint existant de F1 reçoit le successeur. |
| Suppression refusée puis accès rétabli | Vérifier les checkpoints conservés et le message dans `dbo.ProcessAuditLog`. Si un code d’échec est retourné, vérifier aussi le chemin, le code et `fileCreationTime`. Au redémarrage, vérifier la nouvelle tentative puis le retrait des checkpoints. |
| Arrêt après suppression physique | La reprise confirme l’absence du fichier et l’accès au parent avant de nettoyer les checkpoints. |
| Ancien fichier restauré, complet et entièrement lisible | Contrôler la génération XE et la priorité de sélection. Si le fichier a déjà été traité et ses checkpoints supprimés, relever les éventuels doublons. |
| Restauration d’un fichier plus ancien sans checkpoint | Vérifier que les événements de `#Tmp` et les métadonnées capturées par `OUTPUT` désignent le même fichier. |
| Fichier vide suivi d’un autre | Vérifier si XE produit ce cas, puis contrôler le checkpoint à 0, sa validation, la suppression et le passage au fichier suivant. |

## Scénarios de relecture prévus par Maurice

Protocole détaillé à rapprocher des essais observés. Consommateur de test : `.\SQL2k25`, base `FullQryAudit_mauricesql_SQL2K19`.

Préparation : arrêter la session XE `FullQryAudit` sur le producteur, puis sauvegarder les fichiers XEL hors du répertoire consommé. La boucle de consommation peut supprimer les fichiers traités ; conserver cette copie de référence pour les trois essais. Arrêter le consommateur avant chaque remise à neuf des tables. `#DropSchema` réinitialise les tables de traitement ; `dbo.ConfigMemory` reste conservée.

1. **Lot complet, capture arrêtée.** Tester le traitement de l’ensemble des fichiers sauvegardés. Relever les événements consolidés, les références de session, les checkpoints et les suppressions pour constituer le résultat de référence.
2. **Démarrage plus loin, puis restauration des anciens fichiers.** Repartir avec les fichiers sauvegardés en laissant de côté la moitié des plus anciens. Pendant la consommation, restaurer les fichiers écartés. Vérifier leur reprise, les références de session et les écarts de pertes ou doublons par rapport au lot complet. Si le premier fichier disponible est une rotation sans historique de session, le repli sur sa date de création reste une approximation à observer.
3. **Relecture puis reprise de la capture en direct.** Repartir à neuf avec les fichiers sauvegardés, lancer la consommation, puis redémarrer la session XE pendant que le consommateur tourne. Vérifier le passage aux nouveaux fichiers, la nouvelle génération XE et la continuité du traitement.

Les fichiers restaurés doivent être entièrement copiés avant leur exposition au répertoire consommé, conformément au contrat de lecture. Les résultats restent à consigner après exécution.

## Contrôle isolé du 15 décembre 2026

Sur SQL Server 2019, les fragments de calcul, de mise à jour, d’insertion et de validation ont été exécutés avec des tables temporaires de session. Les cinq cas ont réussi, y compris la répétition de l’insertion sans doublon.

| Entrée simulée | Résultat observé |
|---|---|
| Plusieurs tampons, dont deux événements à 1024 | Un checkpoint à 1024. |
| Tampon 420 déjà traité, lecture vide avec successeur | Position 420 conservée, successeur ajouté. |
| Fichier vide depuis l’origine avec successeur | Checkpoint à 0 validé pour le nettoyage. |
| Fichier vide sans successeur | Aucun checkpoint, même en testant le calcul indépendamment de l’attente. |
| Événement simulé à l’offset 0 | Position 0 conservée. |

Ces essais ne lancent ni le lecteur XE ni le Profiler et ne suppriment aucun fichier.

## Validation attendue

Adapter les tests existants à cette topologie, en vérifiant particulièrement :

- La lecture UNC d'un fichier actif et la stabilité des événements associés à un offset déjà lu.
- L'absence de pertes et de doublons après arrêt brutal ou redémarrage du consommateur.
- La coupure réseau pendant la lecture, puis le rattrapage après reconnexion.
- La continuité de capture pendant l'arrêt du consommateur, dans la capacité prévue.
- L'indépendance des tâches lorsque l'une des sources devient inaccessible.
- La suppression uniquement des fichiers terminés et durablement traités.
- La relance d'un déploiement interrompu et la conservation des paramètres.
- L'isolation des bases, checkpoints, tâches et alertes de chaque producteur sur la même instance Standard.
- Le débit de consommation avec plusieurs producteurs simultanés et la capacité de résorber un retard.

Voir [les checkpoints](../Architecture/GestionCheckpointsEtReprise.md) et [la suppression](../Architecture/GestionCycleDeVieFichiersXel.md).

[Index documentaire](../README.md)
