# Notice de reproduction — Phase A (`Gr02_Ventes_OLTP`)

Ce guide décrit la procédure complète pour reconstruire à l'identique la base `Gr02_Ventes_OLTP` à partir de zéro.

## 1. Vérification de l'environnement
1. Vérifier que SQL Server (`localhost`) est démarré et accessible avec l'authentification Windows.
2. Installer les dépendances Python depuis la racine du projet :
   ```powershell
   pip install -r requirements.txt
   ```
3. Vérifier l'intégrité du fichier source brut (ne jamais le modifier) :
   ```powershell
   Get-FileHash .\00_sources\campagnes_promotionnelles_externes.csv -Algorithm SHA256
   ```
   Empreinte attendue (`00_sources/campagnes_promotionnelles_externes.csv.sha256`) :
   `bf4bfd403d0a9aa25286b3a23988cb7dad470ed40c6e7d15a8f89ff40dce79d4`

## 2. Création du schéma OLTP dans SSMS
1. Ouvrir `Phase_A_OLTP/01_creation_oltp.sql` dans SSMS et l'exécuter (`F5`).
2. Vérifier le résultat affiché : `Tables = 7`, `Clés étrangères = 6`, `Contraintes CHECK = 8`, `Index non-clustered = 5`.

## 3. Validation des contraintes (optionnel, sur base vierge uniquement)
1. Ouvrir `Phase_A_OLTP/02_tests_contraintes.sql` dans SSMS et l'exécuter (`F5`).
2. Vérifier que les 11 tests négatifs affichent `[OK - REFUSÉ par ...]` et que la transaction est annulée (`ROLLBACK`) avec `prochain id = 1`.
   *(Ne pas exécuter ce script sur une base déjà alimentée.)*

## 4. Alimentation reproductible de `Gr02_Ventes_OLTP`
1. Vérifier `00_config/simulation_config.json` (`"seed": 202602`, `"server": "localhost"`, `"driver": "ODBC Driver 18 for SQL Server"`).
2. Exécuter depuis la racine du projet :
   ```powershell
   python Phase_A_OLTP/03_simulation_oltp.py
   ```
3. Vérifier dans `logs/simulation_oltp.log` :
   `SUCCÈS | Tickets=84830 | Lignes=300429 | Moyenne lignes/(PRD,MAG,J)=2.31`

## 5. Restauration rapide alternative (via `.bak`)
Si `backups/Gr02_Ventes_OLTP_final.bak` est disponible localement, la base peut être restaurée directement via SSMS (`RESTORE DATABASE Gr02_Ventes_OLTP FROM DISK = ...`).

---

# Notice de reproduction — Phase B (`Gr02_Ventes_DWH`)

## 6. Prérequis spécifiques pour `05_creation_dwh.sql`
Le script `Phase_B_Entrepot/05_creation_dwh.sql` peuple `Dim_Date` en lisant directement `00_config/simulation_config.json` via `OPENROWSET(BULK ...)`.
1. **Variable de chemin :** adapter `@chemin_config` en section 7 de `Phase_B_Entrepot/05_creation_dwh.sql` avec le chemin local du dépôt (exemple générique par défaut : `N'C:\chemin\vers\projet\00_config\simulation_config.json'`).
2. **Droits requis :**
   - Droit de lecture NTFS pour le compte de service SQL Server (`NT SERVICE\MSSQLSERVER` ou équivalent) sur `00_config\simulation_config.json`.
   - Permission SQL Server `ADMINISTER BULK OPERATIONS` (incluse dans les rôles `bulkadmin` ou `sysadmin`).

## 7. Création et validation de `Gr02_Ventes_DWH`
1. Consulter `Phase_B_Entrepot/doc_conception_entrepot.md`, puis exécuter `Phase_B_Entrepot/05_creation_dwh.sql` (SSMS `F5` ou `sqlcmd -S localhost -E -C -b -i Phase_B_Entrepot\05_creation_dwh.sql`).
   - Vérifier : `Tables = 8`, `FK = 9`, `UNIQUE = 8`, `CHECK = 12`, `Index non-clustered = 13`, `Dim_Date = 182` (181 jours + `-1`), et `1` membre `-1` dans chaque autre dimension (preuve archivée dans `Phase_B_Entrepot/preuve_structure_dwh.txt`).
   - *(Garde-fou : si un fait contient déjà des lignes, le script refuse `DROP/CREATE` sauf si `@autoriser_reinit = 1`.)*
2. Exécuter `Phase_B_Entrepot/06_tests_dwh.sql` (sur base vierge ou dans sa transaction `ROLLBACK` ; preuve archivée dans `Phase_B_Entrepot/preuve_tests_dwh.txt` avec `OK = 36 | KO = 0`).
3. Ré-exécuter `Phase_B_Entrepot/05_creation_dwh.sql` pour remettre les compteurs `IDENTITY` à zéro avant l'ETL (Phase C).

---

# Notice de reproduction — Phase C (`Gr02_Ventes_Staging` -> `Gr02_Ventes_ODS` -> `Gr02_Ventes_DWH`, SSIS)

## 8. Création et validation de `Gr02_Ventes_Staging`, `Gr02_Ventes_ODS` et des procédures SSIS
1. Exécuter les scripts DDL et procédures depuis la racine du projet :
   ```powershell
   sqlcmd -S localhost -E -C -b -i Phase_C_ETL\01_creation_staging_ssis.sql
   sqlcmd -S localhost -E -C -b -i Phase_C_ETL\02_creation_ods.sql
   sqlcmd -S localhost -E -C -b -i Phase_C_ETL\06_procedures_extraction_ssis.sql
   sqlcmd -S localhost -E -C -b -i Phase_C_ETL\07_procedures_qualite_ods_ssis.sql
   sqlcmd -S localhost -E -C -b -i Phase_C_ETL\08_procedures_dwh_ssis.sql
   ```
   - Crée `Gr02_Ventes_Staging` (`12` tables, `12` PK, `7` index) et `Gr02_Ventes_ODS` (`8` tables au grain opérationnel, sans `sk_*`, `8` FK, `6` `UNIQUE`, `10` `CHECK`, `3` index).
   - *(Garde-fous : si une table contient déjà des lignes, les scripts refusent `DROP/CREATE` sauf si `@autoriser_reinit = 1`.)*
2. Valider la structure (aucune donnée chargée) :
   ```powershell
   sqlcmd -S localhost -E -C -b -i Phase_C_ETL\04_tests_staging_ods_ssis.sql
   sqlcmd -S localhost -E -C -b -i Phase_C_ETL\05_tests_dwh_ssis.sql
   ```
   - Attendu : `OK = 10 | KO = 0` (`Staging` & `ODS`) et `OK = 37 | KO = 0` (`Gr02_Ventes_DWH`).

## 9. Exécution complète en un seul exécutable (`00_Master_ETL.dtsx` / `Executer_Phase_C_SSIS.bat`)
Règle stricte des paramètres CSV : **`CheminCSV = donnees ; CheminCSV_Sha256 = verification seulement`** (le `.sha256` n'est jamais une source de données).

Depuis la racine du projet (sans ouvrir Visual Studio) :
```powershell
.\Phase_C_ETL\Executer_Phase_C_SSIS.bat
```
Ou directement via `dtexec` :
```powershell
dtexec /F "Phase_C_ETL\ssis\00_Master_ETL.dtsx" ^
  /SET "\Package.Variables[$Package::AutoriserReinitDWH];1" ^
  /SET "\Package.Variables[$Package::CheminCSV];d:\BI Projet\00_sources\campagnes_promotionnelles_externes.csv" ^
  /SET "\Package.Variables[$Package::CheminCSV_Sha256];d:\BI Projet\00_sources\campagnes_promotionnelles_externes.csv.sha256"
```
- **Résultats attendus (un seul package, 5 *Sequence Containers*) :**
  - `SEQ_01_Extraction_Staging` : SHA-256 CSV vérifié, `389 341` lignes OLTP + `100` lignes CSV extraites brut (`num_ligne_csv = 2..101`).
  - `SEQ_02_Qualite_Staging` : `18` contrôles OLTP = `0`, CSV `100 = 89` (`stg_csv_valide`) + `5` (`etl_quarantaine`) + `6` (`etl_rejets`).
  - `SEQ_03_Chargement_ODS` : `Gr02_Ventes_ODS` chargée (`84 830` tickets dont `29 588` anonymes, `300 429` lignes, `89` promos).
  - `SEQ_04_Chargement_Dimensions` : `Dim_Produit=61`, `Dim_Magasin=13`, `Dim_Client=4 001`, `Dim_Campagne=10`, `Dim_Type_Promotion=5`, `Dim_Date=182` intacte.
  - `SEQ_05_Chargement_Faits` : `Fait_Ventes=300 429` (`522 778 503,50 DA`, `601 272` unités), `Fait_Applications_Promo=89`, `Dim_Client` recalculé (`1 465 / 1 405 / 1 068 / 62 / 1`), empreintes `CHECKSUM_AGG` `-2030231577` et `-30380297`.

## 10. Exploitation décisionnelle — Calcul reproductible du bootstrap KPI 1 (Phase D3)
Le script `Phase_D_Exploitation/02_bootstrap_kpi.py` calcule les intervalles de confiance à 95 % (méthode percentile, `B = 2 000` tirages avec remise au niveau des applications, graine fixe `SEED = 202602`) et stocke les résultats dans la table `rpt.Lift_Bootstrap_IC` de `Gr02_Ventes_DWH` (sans modifier les tables `dbo.*`).

- **Dépendances Python :** `numpy==2.5.4`, `pyodbc==5.5.0` (déjà listées dans `requirements.txt`), pilote `ODBC Driver 18 for SQL Server`, authentification Windows.
- **Lancement rejouable depuis la racine du projet :**
  ```powershell
  python Phase_D_Exploitation/02_bootstrap_kpi.py --server localhost --database Gr02_Ventes_DWH
  ```
- **Contrôle attendu :** `12` scénarios insérés dans `rpt.Lift_Bootstrap_IC` (`VALIDE_BRUT` / `AVEC_CORRIGEE_ETL` × `HORS_EVENEMENT` / `TOUTES_APPLICATIONS` × `[J, J]` / `[J, J+2]` / `[J, J+7]`), identiques à ceux consignés dans `Phase_D_Exploitation/preuve_kpi.txt`.
