# Historique des décisions et des versions

Ces repères retracent le développement. Ils ne constituent pas une liste de versions déployées chez le client.

| Date | Changement |
|---|---|
| 13 décembre 2024 | Version 2.7, commit `9f474aa`. La référence de génération passe de la DMV à l’événement de séquence 1. |
| 27 novembre 2026 | Essai d’arrêt et de redémarrage de la capture. Voir [les fichiers et résultats](../Architecture/IdentificationSessionsXE.md). |
| 30 novembre | Choix du consommateur Standard. Les [prototypes Log Analytics](../../historique/log-analytics/README.md) sont archivés. |
| 1er au 8 décembre | Découpage producteur et consommateur, répertoires par instance, installation neuve et nettoyage ciblé des options. |
| 9 décembre | [Lecture d’un fichier actif](../Validation/TestsLectureIncrementale.md). |
| 14 décembre | Intégration de la fonction expérimentale dans le consommateur, adaptation des appels et renommage de la colonne en `Committed`. Le fichier expérimental a été retiré. |
| 15 décembre | Distinction entre présence d’événements et position de reprise, sélection de cinq colonnes au premier appel et calcul du dernier tampon dans `#Tmp`. Précision des diagnostics de suppression et conservation du message d’erreur après annulation de la transaction. |
| 20 décembre 2026 | **3.0.0** — Déploiement séparé du producteur et du consommateur, collecte initiale des connexions et essais locaux sur Express. GNE calcule désormais le dernier tampon. PP charge le lot et récupère les métadonnées en un seul appel avec `INSERT ... OUTPUT`. [Résultats de reprise](../Validation/TestsRepriseEtSuppression.md). |

Le script combiné ne figure plus à la racine de la copie examinée. Son historique est accessible par `git log -- QueryAuditToolForMSSql.sql`. Les scripts scindés constituent la référence de travail.

[Index documentaire](../README.md)
