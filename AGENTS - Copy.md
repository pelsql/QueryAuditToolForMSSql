## Reprendre le travail sur FullQryAudit

- Utiliser [Documentation/README.md](Documentation/README.md) comme index. Lire seulement les fiches utiles au sujet et les portions correspondantes des scripts. Consulter les archives uniquement pour une recherche historique.
- Pour choisir le prochain travail, consulter [TravauxRestants.md](Documentation/Evolution/TravauxRestants.md). Pour une demande précise, aller directement à la fiche concernée.
- Vérifier le code actuel avant de conclure. Signaler les écarts avec les décisions documentées. Distinguer choix retenus, hypothèses, pistes abandonnées, observations et essais à réaliser.
- Conserver les raisons des choix, les contrats, les invariants, les cas limites et les conditions des tests. Chaque sujet a une fiche de référence. Renvoyer à cette fiche depuis les autres documents et tenir l’index à jour.
- En révision interactive, présenter un point à la fois. Une demande documentaire seule ne modifie pas le code source.

# Préférences d'écriture SQL de Maurice

Maurice privilégie une écriture qui rend le raisonnement explicite et sert de documentation à la requête.

- Décomposer les calculs en étapes successives et nommées, notamment avec `CROSS APPLY`.
- Privilégier une expression par `APPLY` lorsque cela permet de suivre chaque transformation et d'aplatir les expressions imbriquées.
- Donner aux valeurs intermédiaires des noms descriptifs qui précisent leur signification et, lorsque pertinent, leur unité, leur précision et leur référence temporelle.
- Distinguer dans les noms les quantités calculées des valeurs obtenues après leur application, par exemple un nombre de secondes et une date à laquelle ces secondes ont été ajoutées.
- Nommer les constantes utiles au raisonnement, comme les unités par seconde ou par jour et la date d'origine.
- Documenter les étapes, les unités, les bornes et les raisons des conversions de type. Conserver un type suffisamment large jusqu'à ce que la valeur soit bornée avant conversion.
- Utiliser volontiers un `CROSS APPLY (Select Expression=...) as Expression` sur une ligne lorsque sa longueur reste lisible ; l'alias peut reprendre le nom de la colonne calculée.
- Préserver les exemples de test commentés lors des modifications.

Ces étapes ont une valeur documentaire pour Maurice : elles permettent de lire, de vérifier et de maintenir le raisonnement. Conserver cette décomposition lors des révisions et des optimisations ; vérifier séparément les effets réels sur les performances et l'exactitude.
