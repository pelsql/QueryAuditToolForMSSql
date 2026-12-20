# Bascule d’une installation existante

La décision du 7 décembre remplace la proposition initiale de versionnement automatique des tables : l'installation consommatrice repart sur un **schéma neuf**, avec créations inconditionnelles des tables, index et séquence. Aucun renommage, archivage ou transfert des tables existantes n'est implémenté. Le nettoyage des anciens modules SQL et jobs reste présent.

Les anciennes données demeurent sur les producteurs ; l'utilisateur décide de leur devenir. Leur transfert vers le consommateur ne fait pas partie de cette migration. Lors de la bascule, arrêter le traitement local remplacé pour éviter une consommation et une suppression concurrentes des mêmes fichiers.

La conservation ou la migration d'un état de traitement déjà existant doit faire l'objet d'une procédure distincte ; rejouer le script d'installation complet sur une base déjà installée n'est pas une mise à niveau.

La préparation PowerShell prévoit la réutilisation des options et de la base. Le script SQL consommateur installe cependant un schéma neuf : ne pas présenter sa relance après une installation partielle comme automatique ou sans effet. Examiner les objets déjà créés avant de reprendre.

## Points à établir avant la bascule

Identifier le dernier tampon validé par l’ancien traitement et les fichiers encore nécessaires. Confirmer l’arrêt de l’ancienne tâche avant de confier les mêmes fichiers au nouveau traitement. Vérifier la correspondance des chemins locaux et UNC et la référence de génération XE. Le lanceur ne convertit pas les checkpoints existants. La procédure détaillée de reprise reste à tester.

[Index documentaire](../README.md)
