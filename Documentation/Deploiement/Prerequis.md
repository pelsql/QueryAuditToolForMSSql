# Prérequis du déploiement

Supposer disponibles des connexions SQL directes en authentification Windows avec privilèges `sysadmin` sur le producteur et le consommateur. Aucun mapping de login ni serveur lié n'est requis.

Créer sur le producteur un répertoire neuf réservé aux `.xel` et un partage dont la nomenclature reflète l'instance auditée. Appliquer le modèle décrit dans [Sécurité et accès XEL](SecuriteEtAccesXel.md) : groupe de sécurité AD commun aux consommateurs, contenant le compte ordinateur ou un gMSA dédié ; droits NTFS `Modify` au groupe et au service SQL producteur, droits SMB `Change` au groupe. Ces droits couvrent l'énumération, la lecture et la suppression ; `Modify` autorise aussi l'écriture. Le choix de l'identité réseau appartient au client.

Le script `Set-FullQryAuditAccess.ps1` prépare le groupe AD et les accès sur chaque producteur, au moyen d'actions distinctes. Il vise un déploiement initial et refuse un répertoire ou partage déjà existant ; prévoir séparément les reprises après installation partielle. Les droits Windows et AD nécessaires ne sont pas garantis par `sysadmin` SQL. Le script producteur s'exécute localement sur le producteur ; son lancement à distance éventuel relève de l'orchestration.

La note du 29 novembre consigne des tests réussis de lecture XEL et de suppression via SMB entre deux instances sur la même machine. L'authentification et les opérations entre deux serveurs du domaine restent à valider. Ces essais de permissions ne prouvent pas qu'un fichier actif peut être supprimé sans risque. Valider l'accès UNC depuis le contexte réel du moteur SQL consommateur.

Les droits Windows/AD nécessaires sont distincts de `sysadmin` SQL ; les opérations distantes utilisent PowerShell Remoting, avec exécution locale lorsque l'hôte est la machine courante. Les gMSA doivent déjà être provisionnés. Un partage existant avec un autre chemin ou des autorisations supplémentaires n'est pas écrasé silencieusement. Un répertoire XEL non vide sans le partage attendu exige une vérification avant modification de ses droits. Le renouvellement des tickets après ajout au groupe AD et le fonctionnement SMB réel entre deux machines restent à vérifier ; aucun redémarrage de service n'est effectué par le lanceur.

Prévoir SQL Server Standard sur le consommateur, SQL Server Agent, un serveur SMTP et une adresse de notification. Entre machines, le lanceur requiert un domaine commun et le module PowerShell ActiveDirectory. Voir [la préparation](OrchestrationPowerShell.md).

[Index documentaire](../README.md)
