# Phase A - Système opérationnel (`Gr02_Ventes_OLTP`)

## 1. Objectif
Concevoir, implémenter et alimenter de manière reproductible la base opérationnelle `Gr02_Ventes_OLTP` sur janvier–juin 2026, en cohérence avec les référentiels du fichier externe brut.

## 2. Travail réalisé
- Formalisation des règles de gestion, du MCD (6 entités + association `CONTIENT`) et du MLD (7 tables en 3FN).
- Implémentation idempotente du schéma SQL Server et validation transactionnelle des contraintes.
- Simulation déterministe des ventes (`SEED = 202602`) avec saisonnalités et hypothèse promotionnelle documentée (CSV lu en lecture seule, jamais copié dans l'OLTP).

## 3. Résultats clés
- **Référentiels :** `4` zones, `12` magasins (`MAG-001`..`MAG-012`), `6` catégories, `60` produits (`PRD-001`..`PRD-060`), `4 000` clients identifiés.
- **Transactions :** `84 830` tickets (dont `29 588` anonymes `id_client = NULL`, soit `34,88 %`) et `300 429` lignes de vente (`601 272` unités).
- **Chiffre d'affaires TTC global :** `522 778 503,50 DA` (`358 689 717,75 DA` identifiés ; `164 088 785,75 DA` anonymes).
- **Fréquence client (hors anonymes) :** `1` à `144` tickets (plafond ≤ 180 respecté, médiane `10`).

## 4. Livrables
- `Phase_A_OLTP/01_creation_oltp.sql` - Création de `Gr02_Ventes_OLTP` (7 tables, 6 FK, 8 `CHECK`, 5 index).
- `Phase_A_OLTP/02_tests_contraintes.sql` - Tests de contraintes sous `ROLLBACK`.
- `Phase_A_OLTP/03_simulation_et_alimentation_oltp.py` - Générateur reproductible des données.
- `Phase_A_OLTP/04_controles_oltp.sql` - Controles / Verification en lecture seule (SELECT uniquement).
- `00_config/simulation_config.json` - Paramètres de simulation et connexion.

## 5. Validation
- **Contrôles de règles :** `RG9 = 0`, `RG13 = 0`, `RG14 = 0`, `RG11 = 0`, plafond `> 180 = 0`.
- **Reproductibilité :** 2 exécutions indépendantes produisant des empreintes `CHECKSUM_AGG` et `SHA-256` strictement identiques.
- **État :** Base opérationnelle prête et validée.
- **Responsable Phase A :** Massy (`megherfimassinissa569-png`)

