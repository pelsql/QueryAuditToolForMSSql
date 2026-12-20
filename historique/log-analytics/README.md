# Piste Log Analytics abandonnée

Décision du 30 novembre 2026 : le stockage final de l'audit reste sur un seul serveur SQL Server Standard consommateur, avec une base FullQryAudit distincte et une tâche SQL Agent par producteur.

Ce répertoire conserve uniquement l'historique de la piste abandonnée :

- les versions des deux documents de cadrage avant le retrait de Log Analytics ;
- le prototype `Export-FullAuditToJsonLines.ps1` ;
- les exemples de DCR, de table et de JSONL dans `azure-monitor`, ainsi que l'archive `azure-monitor.7z`.

Ces éléments ne font plus partie du déploiement ni des travaux à implémenter. Les exports JSONL, la segmentation des textes pour Azure, la publication de fichiers partiels, les contrôles de réception dans Log Analytics et les purges SQL conditionnées à un export sont abandonnés.

Les décisions actuelles sont décrites dans [MIGRATION_MULTI_PRODUCTEURS.md](../../MIGRATION_MULTI_PRODUCTEURS.md). Les éventuels résultats de tests dans `export-test` sont des artefacts historiques, pas des données à intégrer à la nouvelle chaîne.
