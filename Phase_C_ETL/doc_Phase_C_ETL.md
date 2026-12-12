# Phase C - Intégration ETL (`Gr02_Ventes_Staging` $\rightarrow$ `Gr02_Ventes_ODS` $\rightarrow$ `Gr02_Ventes_DWH`)

## 1. Objectif
Extraire de façon brute et reproductible les données de `Gr02_Ventes_OLTP` et du CSV externe (`00_sources/campagnes_promotionnelles_externes.csv`), appliquer les contrôles qualité et règles `R01..R10`, intégrer les données harmonisées dans `Gr02_Ventes_ODS` (grain opérationnel sans `sk_*`), puis alimenter `Gr02_Ventes_DWH` via **un seul package SSIS exécutable** (`00_Master_ETL.dtsx`).

## 2. Travail réalisé
- Création des bases `Gr02_Ventes_Staging` (12 tables brutes/audit) et `Gr02_Ventes_ODS` (8 tables intégrées, 8 FK, 6 `UNIQUE`, 10 `CHECK`).
- Contrôle d'intégrité SHA-256 du CSV (`CheminCSV = donnees ; CheminCSV_Sha256 = verification seulement`), extraction brute OLTP/CSV (`num_ligne_csv = 2..101`, espaces conservés) et journalisation hors transaction (`etl_journal`).
- Exécution des 18 contrôles OLTP bloquants (`0` anomalie), des règles `R01..R10` (`fn_Normaliser_ASCII`, parseurs dates mixtes et nombres FR), et chargement de `Gr02_Ventes_ODS`.
- Chargement idempotent des 5 dimensions (avec `ORDER BY` sur clés naturelles et `RESEED` conditionnel), des 2 tables de faits et recalcul RFM de `Dim_Client` par terciles `PERCENTILE_CONT(1/3, 2/3)`.
- Regroupement complet en un seul package SSIS (`00_Master_ETL.dtsx`, 5 *Sequence Containers*, compatible Visual Studio 2026 Community et `dtexec`) et lanceur unique `Executer_Phase_C_SSIS.bat`.

## 3. Résultats clés
- **Qualité CSV (`100 = 89 + 5 + 6`) :** `89` valides (`86 VALIDE_BRUT` + `3 CORRIGEE_ETL`), `5` en quarantaine (`etl_quarantaine`), `6` rejets (`etl_rejets`).
- **Couche ODS (`Gr02_Ventes_ODS`) :** `84 830` tickets (dont `29 588` anonymes `id_client_oltp = NULL`), `300 429` lignes de vente, `89` promotions.
- **Entrepôt (`Gr02_Ventes_DWH`) :** `Dim_Date = 182`, `Dim_Produit = 61`, `Dim_Magasin = 13`, `Dim_Client = 4 001` (`1 465` `VIP / Fidele`, `1 405` `Regulier`, `1 068` `Occasionnel`, `62` `Inactif`, `1` `Non identifie`), `Dim_Campagne = 10`, `Dim_Type_Promotion = 5`.
- **Faits :** `Fait_Ventes = 300 429` (`522 778 503,50 DA`, `601 272` unités) et `Fait_Applications_Promo = 89`.

## 4. Livrables
- `Phase_C_ETL/01_creation_staging_ssis.sql`, `02_creation_ods.sql`, `03_creation_dwh_ssis.sql` - DDL des bases Phase C.
- `Phase_C_ETL/04_tests_staging_ods_ssis.sql`, `05_tests_dwh_ssis.sql` - Tests structurels et contraintes.
- `Phase_C_ETL/06_procedures_extraction_ssis.sql`, `07_procedures_qualite_ods_ssis.sql`, `08_procedures_dwh_ssis.sql` - Procédures et fonctions T-SQL (`fn_Normaliser_ASCII`, `R01..R10`, ODS, DWH, RFM).
- `Phase_C_ETL/ssis/Projet_SSIS.sln`, `Projet_SSIS.dtproj`, `Project.params`, `00_Master_ETL.dtsx` - Package SSIS unique tout-en-un.
- `Phase_C_ETL/Executer_Phase_C_SSIS.bat` - Lanceur en un clic (`dtexec`).

## 5. Validation
- **Exécution `dtexec` :** `DTSER_SUCCESS (0)` sur le package unique `00_Master_ETL.dtsx` (`preuve_execution_phase_c.txt`).
- **Empreintes `CHECKSUM_AGG` :** `Fait_Ventes = -2030231577`, `Fait_Applications_Promo = -30380297`, `0` `sk_*` `NULL`, `0` doublon, `0` non-ASCII.
- **État :** Phase C clôturée et validée ; `Gr02_Ventes_DWH` prête pour la Phase D (Exploitation décisionnelle).
