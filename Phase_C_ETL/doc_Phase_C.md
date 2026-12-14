# Phase C - ETL et zone de staging (`Gr02_Ventes_Staging` -> `Gr02_Ventes_DWH`)

> [!IMPORTANT]
> **LANCEUR UNIQUE POUR TOUT EXÉCUTER  :**
> Depuis la racine du projet (PowerShell) :
> ```powershell
> .\Phase_C_ETL\Executer_ETL_Phase_C.ps1 -Mode Sql -DeploySchema -RunTests
> ```
> Cette commande unique déploie les scripts SQL (`07..11`), extrait l'OLTP et le CSV côté client (`SqlBulkCopy`), applique les règles `R01..R12`, charge `Gr02_Ventes_DWH`, recalcule le RFM, exécute la réconciliation et valide les `7` tests assertifs (`13_tests_assertifs_etl.sql`). Pour tester sans toucher aux bases réelles, ajouter `-SuffixeTest "_TEST"`.

## 1. Objectif
Extraire de manière reproductible les deux sources (`Gr02_Ventes_OLTP` et `00_sources/campagnes_promotionnelles_externes.csv` conservé intact), appliquer les contrôles et règles de qualité (`R01..R12`) dans `Gr02_Ventes_Staging`, puis charger `Gr02_Ventes_DWH` au grain défini sans double comptage ni perte de traçabilité.

## 2. Travail réalisé
- **Zone de staging à 3 couches :** `8` tables brutes (`brut_*`), `8` tables propres (`propre_*`), `rejet_anomalies`, `log_corrections`, `ref_regles_qualite` (`R01..R12`), `etl_runs`, `etl_details` et `etl_config`.
- **Choix techniques justifiés (alignement TP) :**
  - **SSIS (`Gr02_Projet_SSIS/GR02.slnx`) :** `2` packages (`Pkg_01_Sources_Staging.dtsx` et `Pkg_02_Staging_DWH.dtsx`) avec de vrais *Data Flows* (`DFT - Extraire OLTP vers Brut` 7 paires, `DFT - Extraire CSV vers Brut` *Flat File* UTF-8 avec redirection d'erreur, `5` `DFT - Charger Dim_*`), conformes aux TP4/TP5.
  - **T-SQL ensembliste (`07..11`) :** porte les règles `R01..R12`, la désaccentuation (`fn_Normaliser_ASCII`), les calculs RFM (`PERCENTILE_CONT`) et les Lookups/chargements des faits (lisibilité, testabilité et performance ensembliste).
  - **Lecture CSV côté client (`SqlBulkCopy` / `Flat File Source`) :** supprime toute dépendance aux droits NTFS de SQL Server (`BULK INSERT` désactivé par défaut).
  - **Chargement non incrémental (initial) :** rechargement complet idempotent (`DELETE` ordre inverse FK + `RESEED` + `IDENTITY_CACHE = OFF`) justifié par la volumétrie légère (`300 429` lignes) et le caractère facultatif de l'incrémental (§ 5).
  - **Second chargement incrémental (approfondissement facultatif) :** `Pkg_03_Incremental_DWH.dtsx` + `14_chargement_incremental.sql` + `00_sources/campagnes_promo_delta.csv` (`10` lignes `PRO-101..PRO-110`), basé sur `etl_watermark` et `INSERT NOT EXISTS` sur `Fait_Applications_Promo` (sans vider le DWH ni modifier le CSV brut SHA-256).
- **Scénario de démonstration (10 min) :** (1) vérifier le SHA-256 du CSV intact ; (2) exécuter `.\Phase_C_ETL\Executer_ETL_Phase_C.ps1 -Mode Sql -RunTests` ; (3) ouvrir `Gr02_Projet_SSIS.slnx` et montrer les *Data Flows* (`F5` sur `Pkg_01` puis `Pkg_02`) ; (4) lancer le 2ᵉ chargement incrémental (`F5` sur `Pkg_03_Incremental_DWH.dtsx` ou `.\Phase_C_ETL\Executer_ETL_Phase_C.ps1 -Incremental`) : `Fait_Applications_Promo` passe de `89` à `98` lignes (`+9` valides/corrigées, `1` rejet `PRO-110`), et reste à `98` si relancé (idempotence) ; (5) requêter `etl_runs`, `etl_watermark`, `rejet_anomalies` et `log_corrections`.

## 3. Résultats clés
- **Ventes (`Fait_Ventes`) :** `300 429` lignes (`CA TTC = 522 778 503,50 DA`, `601 272` unités), `0` rejet, `0` double comptage sur `[J, J+2]`.
- **CSV Promos (`100` lignes brutes) :**
  - `89` chargées dans `Fait_Applications_Promo` (`86 VALIDE_BRUT` + `3 CORRIGEE_ETL` : `R04` ligne `42` `prd-042` -> `PRD-042` ; `R06` lignes `63` et `83`).
  - `5` en quarantaine (`R01` lignes `23, 24` ; `R10` ligne `35` ; `R07` ligne `49` ; `R08` ligne `71`) et `6` rejetées (`R02` ligne `11` ; `R03` lignes `18, 77` ; `R05` ligne `30` ; `R09` lignes `55, 92`) — jamais chargées dans le DWH.
- **Dimensions DWH (avec `-1`) :** `Dim_Date = 182`, `Dim_Produit = 61`, `Dim_Magasin = 13`, `Dim_Client = 4 001` (`1 465` VIP, `1 405` Régulier, `1 068` Occasionnel, `62` Inactif, `1` Non identifié), `Dim_Campagne = 10`, `Dim_Type_Promotion = 5`.

## 4. Livrables
- `Phase_C_ETL/07_creation_staging.sql` à `11_procedures_faits.sql` - DDL Staging, extraction, qualité `R01..R12`, dimensions, faits, RFM et réconciliation.
- `Phase_C_ETL/14_chargement_incremental.sql` & `00_sources/campagnes_promo_delta.csv` - Table `etl_watermark`, chargement incrémental idempotent `Fait_Applications_Promo` et lot CSV delta (`10` lignes).
- `Phase_C_ETL/13_tests_assertifs_etl.sql` - Suite de `7` tests assertifs (`THROW` sur échec).
- `Phase_C_ETL/Executer_ETL_Phase_C.ps1` & `Phase_C_ETL/config.example.ps1` - Lanceur unique (`-Mode Sql | Ssis`, `-Incremental`, `-SuffixeTest`).
- `Phase_C_ETL/Gr02_Projet_SSIS/Gr02_Projet_SSIS.slnx` - Projet SSIS (`Pkg_01_Sources_Staging.dtsx`, `Pkg_02_Staging_DWH.dtsx`, `Pkg_03_Incremental_DWH.dtsx`, `Project.params`).

## 5. Validation
- **État :** Phase C prête pour la  Phase_D_Exploitation.
