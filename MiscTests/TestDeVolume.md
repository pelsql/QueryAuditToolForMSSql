## Conditions des essais de performance

| Paramètre | Valeur |
|---|---|
| Instance productrice | SQL2K19 |
| Instance consommatrice | SQL2K25 |
| Base de données sollicitée | StackOverflow2013 |
| Transport | TCP |
| Nombre de processus clients | 20 |
| Requêtes par processus | 3 000 |
| Requêtes par connexion | 10 |
| Nombre total de requêtes | 60 000 |
| Nombre de connexions physiques de charge | 6 000 |
| Changements de SPID attendus | 5 980 |
| Pooling | Désactivé |
| Affichage individuel des résultats | Désactivé |
| Procédure consommatrice (PP) | Désactivée |

## Test 1 — XE et déclencheur LOGON désactivés

# Résultat du test de performance — 2026-12-18 21:34:41 -05:00

SQL Server (tcp) · 20 clients · 10 requêtes par connexion

| Client | PID | État | Requêtes | % | Req/s | SPID | Changements de SPID | Erreurs |
|---:|---:|:---|---:|---:|---:|---:|---:|---:|
| 001 | 146728 | Terminé | 3000/3000 | 100,0 | 196,8 | 68 | 299 | 0 |
| 002 | 20220 | Terminé | 3000/3000 | 100,0 | 193,9 | 63 | 299 | 0 |
| 003 | 133568 | Terminé | 3000/3000 | 100,0 | 201,4 | 70 | 299 | 0 |
| 004 | 51728 | Terminé | 3000/3000 | 100,0 | 202,7 | 77 | 299 | 0 |
| 005 | 64716 | Terminé | 3000/3000 | 100,0 | 202,4 | 74 | 299 | 0 |
| 006 | 159432 | Terminé | 3000/3000 | 100,0 | 196,6 | 63 | 299 | 0 |
| 007 | 81428 | Terminé | 3000/3000 | 100,0 | 202,7 | 78 | 299 | 0 |
| 008 | 10212 | Terminé | 3000/3000 | 100,0 | 199,3 | 71 | 299 | 0 |
| 009 | 129684 | Terminé | 3000/3000 | 100,0 | 204,1 | 80 | 299 | 0 |
| 010 | 151188 | Terminé | 3000/3000 | 100,0 | 212,0 | 54 | 299 | 0 |
| 011 | 68712 | Terminé | 3000/3000 | 100,0 | 195,6 | 55 | 299 | 0 |
| 012 | 26268 | Terminé | 3000/3000 | 100,0 | 196,1 | 64 | 299 | 0 |
| 013 | 49180 | Terminé | 3000/3000 | 100,0 | 200,2 | 58 | 299 | 0 |
| 014 | 47708 | Terminé | 3000/3000 | 100,0 | 204,0 | 67 | 299 | 0 |
| 015 | 37596 | Terminé | 3000/3000 | 100,0 | 194,1 | 57 | 299 | 0 |
| 016 | 53480 | Terminé | 3000/3000 | 100,0 | 204,4 | 64 | 299 | 0 |
| 017 | 104432 | Terminé | 3000/3000 | 100,0 | 192,9 | 55 | 299 | 0 |
| 018 | 49276 | Terminé | 3000/3000 | 100,0 | 198,1 | 54 | 299 | 0 |
| 019 | 124720 | Terminé | 3000/3000 | 100,0 | 191,0 | 55 | 299 | 0 |
| 020 | 61736 | Terminé | 3000/3000 | 100,0 | 193,7 | 55 | 299 | 0 |

**Total** — 60000/60000 (100,0 %) · 60000 lignes · **3 820,4 req/s** · 15,7 s · erreurs 0


## Test 2 — XE désactivé et déclencheur LOGON activé

# Résultat du test de performance — 2026-12-18 21:36:17 -05:00

SQL Server (tcp) · 20 clients · 10 requêtes par connexion

| Client | PID | État | Requêtes | % | Req/s | SPID | Changements de SPID | Erreurs |
|---:|---:|:---|---:|---:|---:|---:|---:|---:|
| 001 | 119280 | Terminé | 3000/3000 | 100,0 | 171,3 | 74 | 299 | 0 |
| 002 | 120116 | Terminé | 3000/3000 | 100,0 | 174,8 | 64 | 299 | 0 |
| 003 | 98460 | Terminé | 3000/3000 | 100,0 | 171,4 | 69 | 299 | 0 |
| 004 | 46492 | Terminé | 3000/3000 | 100,0 | 176,1 | 77 | 299 | 0 |
| 005 | 33636 | Terminé | 3000/3000 | 100,0 | 173,9 | 71 | 299 | 0 |
| 006 | 11216 | Terminé | 3000/3000 | 100,0 | 180,5 | 68 | 299 | 0 |
| 007 | 388 | Terminé | 3000/3000 | 100,0 | 176,8 | 67 | 299 | 0 |
| 008 | 118116 | Terminé | 3000/3000 | 100,0 | 181,9 | 72 | 299 | 0 |
| 009 | 25576 | Terminé | 3000/3000 | 100,0 | 169,5 | 66 | 299 | 0 |
| 010 | 141420 | Terminé | 3000/3000 | 100,0 | 181,4 | 63 | 299 | 0 |
| 011 | 110600 | Terminé | 3000/3000 | 100,0 | 171,2 | 68 | 299 | 0 |
| 012 | 13588 | Terminé | 3000/3000 | 100,0 | 177,4 | 77 | 299 | 0 |
| 013 | 100524 | Terminé | 3000/3000 | 100,0 | 183,1 | 82 | 299 | 0 |
| 014 | 109308 | Terminé | 3000/3000 | 100,0 | 177,1 | 66 | 299 | 0 |
| 015 | 15000 | Terminé | 3000/3000 | 100,0 | 170,6 | 69 | 299 | 0 |
| 016 | 42312 | Terminé | 3000/3000 | 100,0 | 172,0 | 67 | 299 | 0 |
| 017 | 110616 | Terminé | 3000/3000 | 100,0 | 169,3 | 64 | 299 | 0 |
| 018 | 149848 | Terminé | 3000/3000 | 100,0 | 170,5 | 68 | 299 | 0 |
| 019 | 77232 | Terminé | 3000/3000 | 100,0 | 170,0 | 66 | 299 | 0 |
| 020 | 31932 | Terminé | 3000/3000 | 100,0 | 172,2 | 64 | 299 | 0 |

**Total** — 60000/60000 (100,0 %) · 60000 lignes · **3 385,2 req/s** · 17,7 s · erreurs 0

## Test 3 — XE et déclencheur LOGON activés

# Résultat du test de performance — 2026-12-18 21:38:02 -05:00

SQL Server (tcp) · 20 clients · 10 requêtes par connexion

| Client | PID | État | Requêtes | % | Req/s | SPID | Changements de SPID | Erreurs |
|---:|---:|:---|---:|---:|---:|---:|---:|---:|
| 001 | 107420 | Terminé | 3000/3000 | 100,0 | 181,7 | 74 | 299 | 0 |
| 002 | 42560 | Terminé | 3000/3000 | 100,0 | 183,8 | 81 | 299 | 0 |
| 003 | 25808 | Terminé | 3000/3000 | 100,0 | 182,5 | 76 | 299 | 0 |
| 004 | 162064 | Terminé | 3000/3000 | 100,0 | 188,6 | 79 | 299 | 0 |
| 005 | 116964 | Terminé | 3000/3000 | 100,0 | 183,9 | 85 | 299 | 0 |
| 006 | 57532 | Terminé | 3000/3000 | 100,0 | 183,4 | 79 | 299 | 0 |
| 007 | 34960 | Terminé | 3000/3000 | 100,0 | 188,8 | 76 | 299 | 0 |
| 008 | 130132 | Terminé | 3000/3000 | 100,0 | 189,5 | 91 | 299 | 0 |
| 009 | 4792 | Terminé | 3000/3000 | 100,0 | 185,8 | 80 | 299 | 0 |
| 010 | 376 | Terminé | 3000/3000 | 100,0 | 186,8 | 88 | 299 | 0 |
| 011 | 82720 | Terminé | 3000/3000 | 100,0 | 190,8 | 94 | 299 | 0 |
| 012 | 154868 | Terminé | 3000/3000 | 100,0 | 187,2 | 89 | 299 | 0 |
| 013 | 143140 | Terminé | 3000/3000 | 100,0 | 186,4 | 75 | 299 | 0 |
| 014 | 153952 | Terminé | 3000/3000 | 100,0 | 180,7 | 74 | 299 | 0 |
| 015 | 150680 | Terminé | 3000/3000 | 100,0 | 183,8 | 80 | 299 | 0 |
| 016 | 16960 | Terminé | 3000/3000 | 100,0 | 193,7 | 97 | 299 | 0 |
| 017 | 139208 | Terminé | 3000/3000 | 100,0 | 183,0 | 74 | 299 | 0 |
| 018 | 121464 | Terminé | 3000/3000 | 100,0 | 186,3 | 85 | 299 | 0 |
| 019 | 59964 | Terminé | 3000/3000 | 100,0 | 189,2 | 74 | 299 | 0 |
| 020 | 162224 | Terminé | 3000/3000 | 100,0 | 181,7 | 79 | 299 | 0 |

**Total** — 60000/60000 (100,0 %) · 60000 lignes · **3 613,6 req/s** · 16,6 s · erreurs 0

## Comparaison des résultats

| Test | XE | LOGON | PP | Durée médiane (s) | Débit médian (req/s) | Perte de débit (%) |
# Résultat du test de performance — 2026-12-18 22:08:16 -05:00

SQL Server (tcp) · 20 clients · 10 requêtes par connexion

TIME_WAIT vers SQL2K19 local (port 2433) · avant lancement 0 · dernière mesure 6120 · pic observé 6120

| Client | PID | État | Requêtes | % | Req/s | SPID | Changements de SPID | Erreurs |
|---:|---:|:---|---:|---:|---:|---:|---:|---:|
| 001 | 153360 | Terminé | 3000/3000 | 100,0 | 178,7 | 82 | 299 | 0 |
| 002 | 102176 | Terminé | 3000/3000 | 100,0 | 165,3 | 74 | 299 | 0 |
| 003 | 106892 | Terminé | 3000/3000 | 100,0 | 183,7 | 90 | 299 | 0 |
| 004 | 90924 | Terminé | 3000/3000 | 100,0 | 168,8 | 92 | 299 | 0 |
| 005 | 118036 | Terminé | 3000/3000 | 100,0 | 167,7 | 78 | 299 | 0 |
| 006 | 92560 | Terminé | 3000/3000 | 100,0 | 170,9 | 74 | 299 | 0 |
| 007 | 62472 | Terminé | 3000/3000 | 100,0 | 170,4 | 87 | 299 | 0 |
| 008 | 18292 | Terminé | 3000/3000 | 100,0 | 166,6 | 73 | 299 | 0 |
| 009 | 55640 | Terminé | 3000/3000 | 100,0 | 165,4 | 76 | 299 | 0 |
| 010 | 136672 | Terminé | 3000/3000 | 100,0 | 168,7 | 73 | 299 | 0 |
| 011 | 102168 | Terminé | 3000/3000 | 100,0 | 164,6 | 74 | 299 | 0 |
| 012 | 136952 | Terminé | 3000/3000 | 100,0 | 165,6 | 79 | 299 | 0 |
| 013 | 117532 | Terminé | 3000/3000 | 100,0 | 165,5 | 80 | 299 | 0 |
| 014 | 107120 | Terminé | 3000/3000 | 100,0 | 167,9 | 81 | 299 | 0 |
| 015 | 114100 | Terminé | 3000/3000 | 100,0 | 171,2 | 78 | 299 | 0 |
| 016 | 156140 | Terminé | 3000/3000 | 100,0 | 166,3 | 82 | 299 | 0 |
| 017 | 151544 | Terminé | 3000/3000 | 100,0 | 169,5 | 86 | 299 | 0 |
| 018 | 153972 | Terminé | 3000/3000 | 100,0 | 165,6 | 78 | 299 | 0 |
| 019 | 45332 | Terminé | 3000/3000 | 100,0 | 166,9 | 82 | 299 | 0 |
| 020 | 118868 | Terminé | 3000/3000 | 100,0 | 168,1 | 82 | 299 | 0 |

**Total** — 60000/60000 (100,0 %) · 60000 lignes · **3 292,4 req/s** · 18,2 s · erreurs 0

# Résultat du test de performance — 2026-12-18 22:09:50 -05:00

SQL Server (tcp) · 20 clients · 10 requêtes par connexion

TIME_WAIT vers SQL2K19 local (port 2433) · avant lancement 6120 · dernière mesure 10512 · pic observé 11335

| Client | PID | État | Requêtes | % | Req/s | SPID | Changements de SPID | Erreurs |
|---:|---:|:---|---:|---:|---:|---:|---:|---:|
| 001 | 129876 | Terminé | 3000/3000 | 100,0 | 118,6 | 64 | 299 | 0 |
| 002 | 158184 | Terminé | 3000/3000 | 100,0 | 117,6 | 70 | 299 | 0 |
| 003 | 25512 | Terminé | 3000/3000 | 100,0 | 115,7 | 51 | 299 | 0 |
| 004 | 88868 | Terminé | 3000/3000 | 100,0 | 121,8 | 70 | 299 | 0 |
| 005 | 34352 | Terminé | 3000/3000 | 100,0 | 126,6 | 69 | 299 | 0 |
| 006 | 5728 | Terminé | 3000/3000 | 100,0 | 121,9 | 88 | 299 | 0 |
| 007 | 58232 | Terminé | 3000/3000 | 100,0 | 119,5 | 70 | 299 | 0 |
| 008 | 150464 | Terminé | 3000/3000 | 100,0 | 120,4 | 70 | 299 | 0 |
| 009 | 98896 | Terminé | 3000/3000 | 100,0 | 122,7 | 67 | 299 | 0 |
| 010 | 76740 | Terminé | 3000/3000 | 100,0 | 122,5 | 71 | 299 | 0 |
| 011 | 106320 | Terminé | 3000/3000 | 100,0 | 114,6 | 51 | 299 | 0 |
| 012 | 36076 | Terminé | 3000/3000 | 100,0 | 121,8 | 75 | 299 | 0 |
| 013 | 150356 | Terminé | 3000/3000 | 100,0 | 123,7 | 82 | 299 | 0 |
| 014 | 110520 | Terminé | 3000/3000 | 100,0 | 118,3 | 64 | 299 | 0 |
| 015 | 142876 | Terminé | 3000/3000 | 100,0 | 115,9 | 51 | 299 | 0 |
| 016 | 51880 | Terminé | 3000/3000 | 100,0 | 115,4 | 51 | 299 | 0 |
| 017 | 155460 | Terminé | 3000/3000 | 100,0 | 117,4 | 67 | 299 | 0 |
| 018 | 105428 | Terminé | 3000/3000 | 100,0 | 118,0 | 69 | 299 | 0 |
| 019 | 50308 | Terminé | 3000/3000 | 100,0 | 116,8 | 53 | 299 | 0 |
| 020 | 153668 | Terminé | 3000/3000 | 100,0 | 118,1 | 58 | 299 | 0 |

**Total** — 60000/60000 (100,0 %) · 60000 lignes · **2 291,7 req/s** · 26,2 s · erreurs 0


## Évaluation du coût relatif

| Composante évaluée | Calcul de la perte de débit | Résultat |
|---|---|---:|
| Déclencheur LOGON | 100 × (1 − Débit T2 / Débit T1) | |
| Capture XE avec LOGON actif | 100 × (1 − Débit T3 / Débit T2) | |
| Ensemble du producteur | 100 × (1 − Débit T3 / Débit T1) | |

## Observations

- Les débits retenus pour les comparaisons sont les médianes des trois essais.
- Une perte de débit négative indique une amélioration mesurée.
- Les connexions de préparation des processus sont exclues des 6 000 connexions de charge.
- La durée affichée correspond approximativement à celle du processus le plus lent.
- Le coût du consommateur sera évalué séparément.