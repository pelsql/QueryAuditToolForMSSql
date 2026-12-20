# Mesure de la charge

**Protocole proposé.** Les gains restent à mesurer.

La validation du bénéfice architectural doit comparer, à charge applicative équivalente, le CPU et les entrées-sorties du producteur avant et après séparation. Sur le consommateur, mesurer le retard par source, le débit de rattrapage après interruption et la charge cumulée de plusieurs producteurs. Il reste aussi à valider le dimensionnement des sauvegardes, le chiffrement et le bénéfice de la compression.

Conserver pour chaque essai la version SQL, le nombre de sources, la durée, les volumes XEL et le nombre d’événements. Distinguer l’attente de la boucle du temps CPU et comparer le nombre d’événements attendus à celui des événements traités. Relever séparément le coût des purges et de la consolidation.

[Index documentaire](../README.md)
