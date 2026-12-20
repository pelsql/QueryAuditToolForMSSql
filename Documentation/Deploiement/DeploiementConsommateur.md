# Installation sur le consommateur

Exécuter [QueryAuditToolForMSSql.Consumer.sql](../../QueryAuditToolForMSSql.Consumer.sql) dans la base préparée pour la source, avec une même connexion entre les lots GO. Le script refuse les bases système et exige exactement une ligne `ConsumerDatabase = DB_NAME()` dans `tempdb.dbo.ConsumerOptions`. La copie `#ConsumerOptions` isole les paramètres de cette source. Les prérequis bloquants utilisent `RAISERROR` de sévérité 21 avec `WITH LOG` pour terminer la connexion et empêcher la poursuite des lots `GO` sur cette connexion. Le contrôle des bases système précède toute création d’objet. Le contrôle de présence de `ConsumerOptions` est séparé de sa lecture par `GO`. Ces erreurs fatales nécessitent `sysadmin` ou `ALTER TRACE`.

La décision du 7 décembre est une installation à neuf, sans branches de mise à niveau du schéma. Les tables, index et séquence sont créés à neuf. Aucun renommage automatique des anciennes tables n'est réalisé. Les anciennes données restent sur le producteur.

Le script conserve `dbo.ConfigMemory` et ne crée plus automatiquement `#DropSchema`. Pour une installation ordinaire, utiliser une nouvelle connexion. Si `#DropSchema` existe déjà dans la session, même vide, le script supprime les cinq tables de traitement et la séquence `SeqImport` avant de les recréer. Réserver cette opération aux tests. Le nettoyage des anciens modules et de la tâche reste actif. Une base réutilisée avec un schéma existant nécessite donc une vérification préalable. PP recrée la table de diagnostic `dbo.TraceDataModel` à chaque démarrage.

Les noms de tâche, planifications, profil Mail et opérateur sont dérivés de la base pour permettre plusieurs producteurs sur la même instance. La session XE et le préfixe des fichiers restent FullQryAudit sur chaque producteur. Les ressources Agent/Mail sont à portée d'instance, même si leurs noms sont propres à une base.

Sur Standard, la tâche Agent est créée **désactivée**. Sur Express, le script saute la création de la tâche et PP ne consulte pas son historique. Lancer PP manuellement sur une seule instance par source. Elle peut supprimer les fichiers XEL même en exécution manuelle.

L’essai sur SQL Server 2025 Express du 18 décembre a confirmé l’envoi du message de configuration par Database Mail au service local Papercut. Ce résultat concerne l’environnement testé.

## Configuration persistante

Les options de consommation sont copiées dans `dbo.ConfigMemory`, propre à chaque base. L'exploitation ne dépend pas des tables d'installation dans `tempdb`.

Le stockage actuel contient le chemin UNC, la rétention et les réglages Mail. Les compléments de traçabilité suivants restent à examiner ; ils ne sont pas tous persistés dans `ConfigMemory` :

- L'identité de l'instance source et celle du consommateur, sans alias de serveur lié.
- Le répertoire local de capture et son chemin UNC correspondant.
- Les paramètres de capture, de traitement, de rétention et d'alerte.
- La version du déploiement.

Le nom de la base de destination est indépendant du nom fixe de la session XE et du déclencheur. Les références applicatives et les noms de ressources Agent/Mail ont été adaptés à la base ; leur coexistence reste à valider avec plusieurs sources. PowerShell sélectionne explicitement la base de destination sur la connexion conservée entre les lots `GO`.

Séparer logiquement la configuration de l'état de traitement : fichier courant, offset validé, progression et erreurs. Les mots de passe ne doivent pas figurer dans cette configuration ni dans les journaux.

Le script consommateur crée `ConfigMemory` depuis les options préparées uniquement si elle est absente. Les contrôles de `tempdb.dbo.ConsumerOptions` restent requis lors de la réexécution, même si `ConfigMemory` existe. Il ne met pas à niveau une configuration ou un schéma déjà installé.

Voir [la bascule et la reprise d’installation](MigrationInstallationExistante.md).

[Index documentaire](../README.md)
