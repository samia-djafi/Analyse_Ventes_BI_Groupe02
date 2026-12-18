# Phase B - Entrepôt de données (`Gr02_Ventes_DWH`)

## Objectif
Concevoir et implémenter le modèle multidimensionnel de l'entrepôt de données (`Gr02_Ventes_DWH`) afin de répondre aux 5 besoins décisionnels en croisant les ventes OLTP et les promotions externes.

## Travail réalisé
- Définition d'un schéma en constellation à 2 tables de faits (`Fait_Ventes` au grain ligne de ticket et `Fait_Applications_Promo` au grain application promotionnelle) et 6 dimensions.
- Identification de 3 dimensions conformes partagées (`Dim_Date`, `Dim_Produit`, `Dim_Magasin`) et définition des règles de traitement des 14 anomalies du CSV avant l'ETL.
- Création de la base `Gr02_Ventes_DWH`, des tables, des contraintes d'intégrité, des index, des membres techniques `-1` (dont `CLI-INC`) et peuplement autonome du calendrier S1 2026 (cohérent avec `00_config/simulation_config.json`).
- Harmonisation en ASCII strict sans accent des libellés du DWH et exécution d'une batterie de tests automatisés.

## Résultats clés
- **Structure créée** : 8 tables (6 dimensions, 2 faits), 9 clés étrangères, 8 contraintes `UNIQUE`, 12 contraintes `CHECK` et 13 index non-clustered.
- **Peuplement initial** : `Dim_Date` = 182 lignes (181 jours + `-1`), 1 ligne `-1` dans chacune des 5 autres dimensions, 0 ligne dans les 2 faits (prêts pour la Phase C).
- **Règles CSV arrêtées** : sur 100 lignes brutes, 89 seront chargées (`86` valides brutes + `3` corrigées), `5` mises en quarantaine et `6` rejetées.

## Livrables
- `Phase_B_Entrepot/05_creation_dwh.sql` : script DDL idempotent de création et peuplement de `Dim_Date`.
- `Phase_B_Entrepot/06_tests_dwh.sql` : script de validation des contraintes et de l'encodage (sous `ROLLBACK`).

## Validation
- Tous les contrôles DDL et contraintes ont réussi (`OK = 37 | KO = 0`, 0 valeur non ASCII, 0 contrainte désactivée ou non fiable).
- **État de la phase** : Phase B clôturée et validée; l'entrepôt est vierge et prêt pour l'alimentation ETL (Phase C).
