# Notice de reproduction - Phase A --> D

Ce guide décrit la procédure complète pour reconstruire à l'identique l'ensemble du projet BI 02 (Phases A à D) à partir de zéro.

# Notice de reproduction - Phase A 

## 1. Vérification de l'environnement
1. Vérifier que SQL Server (`localhost`) est démarré et accessible avec l'authentification Windows (`SSPI`).
2. Installer les dépendances Python depuis la racine du projet (`requirements.txt` : `pandas==3.1.0`, `numpy==2.5.4`, `pyodbc==5.5.0`) :
   ```powershell
   pip install -r requirements.txt
   ```
3. Vérifier l'intégrité du fichier source brut (ne jamais le modifier) :
   ```powershell
   Get-FileHash .\00_sources\campagnes_promotionnelles_externes.csv -Algorithm SHA256
   ```
   Empreinte attendue (`00_sources/campagnes_promotionnelles_externes.csv.sha256`) :
   `bf4bfd403d0a9aa25286b3a23988cb7dad470ed40c6e7d15a8f89ff40dce79d4`

## 2. Création du schéma OLTP
1. Exécuter `Phase_A_OLTP/01_creation_oltp.sql` (SSMS `F5` ou `sqlcmd -S localhost -E -C -f 65001 -b -i Phase_A_OLTP\01_creation_oltp.sql`).
2. Vérifier le résultat affiché : `Tables = 7`, `Clés étrangères = 6`, `Contraintes CHECK = 8`, `Index non-clustered = 5`.

## 3. Validation des contraintes (optionnel, sur base vierge uniquement)
1. Ouvrir `Phase_A_OLTP/02_tests_contraintes.sql` dans SSMS et l'exécuter (`F5`).
2. Vérifier que les `11` tests négatifs affichent `[OK - REFUSÉ par ...]` et que la transaction est annulée (`ROLLBACK`) avec `prochain id = 1`.
   *(Ne pas exécuter ce script sur une base déjà alimentée.)*

## 4. Alimentation reproductible de `Gr02_Ventes_OLTP`
1. Vérifier `00_config/simulation_config.json` (`"seed": 202602`, `"server": "localhost"`, `"driver": "ODBC Driver 18 for SQL Server"`).
2. Exécuter depuis la racine du projet :
   ```powershell
   python Phase_A_OLTP/03_simulation_et_alimentation_oltp.py
   ```
3. Vérifier dans la sortie console :
   `SUCCÈS | Tickets=84830 | Lignes=300429 | Moyenne lignes/(PRD,MAG,J)=2.31`
4. *(Optionnel)* Exécuter `Phase_A_OLTP/04_controles_oltp.sql` en lecture seule pour vérifier les volumétries (`CA TTC = 522 778 503,50 DA`, `601 272` unités), l'absence d'anomalies (`RG9/RG11/RG13/RG14 = 0`) et les empreintes `CHECKSUM_AGG`.

---

# Notice de reproduction - Phase B (`Gr02_Ventes_DWH`)

## 5. Création et validation de `Gr02_Ventes_DWH`
1. Consulter `Phase_B_Entrepot/doc_Phase_B_Entrepot.md`, puis exécuter `Phase_B_Entrepot/05_creation_dwh.sql` (SSMS `F5` ou `sqlcmd -S localhost -E -C -f 65001 -b -i Phase_B_Entrepot\05_creation_dwh.sql`). Le script est entièrement autonome (aucun fichier externe ni chemin en dur).
   - Vérifier : `Tables = 8`, `FK = 9`, `UNIQUE = 8`, `CHECK = 12`, `Index non-clustered = 13`, `Dim_Date = 182` (181 jours + `-1`), et `1` membre `-1` dans chaque autre dimension.
   - *(Garde-fou : si un fait contient déjà des lignes, le script refuse `DROP/CREATE` sauf si `@autoriser_reinit = 1`.)*
2. Exécuter `Phase_B_Entrepot/06_tests_dwh.sql` (`OK = 37 | KO = 0`, transaction annulée via `ROLLBACK`).
3. Ré-exécuter `Phase_B_Entrepot/05_creation_dwh.sql` pour remettre les compteurs `IDENTITY` à zéro avant l'ETL (Phase C).

---

# Notice de reproduction - Phase C (`Gr02_Ventes_Staging` -> `Gr02_Ventes_DWH`)

## 6. Prérequis Phase C
- **SQL Server** : 2012+ (testé sur SQL Server 2025, niveau de compatibilité >= 110 pour `THROW`), authentification Windows (`SSPI`).
- **Outils CLI & Pilotes** : `sqlcmd`, PowerShell 5.1+, pilote **Microsoft OLE DB Driver 19 for SQL Server (`MSOLEDBSQL19.1`)** avec `Trust Server Certificate = True`.
- **Visual Studio (pour les Data Flows SSIS)** : Visual Studio + extension *SQL Server Integration Services Projects* (`Phase_C_ETL/Gr02_Projet_SSIS/Gr02_Projet_SSIS.slnx`).
  *(Note : sur un poste sans service Integration Services autonome, `dtexec` retourne `0xC000F427` sur les Data Flows ; utilisez `-Mode Sql` en ligne de commande ou **`F5` dans Visual Studio** pour les Data Flows.)*

## 7. Exécution complète en mode SQL (chemin principal, sans droits NTFS serveur)
1. Copier `Phase_C_ETL/config.example.ps1` vers `Phase_C_ETL/config.local.ps1` (ignoré par Git) et ajuster `ServeurSQL` si besoin (`localhost` par défaut).
2. Depuis la racine du projet (fonctionne même dans un dossier contenant des espaces ; `-ExecutionPolicy Bypass` évite tout blocage de signature sur un dossier téléchargé en ZIP sans modifier la politique système) :
   ```powershell
   powershell -ExecutionPolicy Bypass -File "Phase_C_ETL\Executer_ETL_Phase_C.ps1" -Mode Sql -DeploySchema -RunTests
   ```
   - Déploie `07_creation_staging.sql`, `08_procedures_extraction.sql`, `09_procedures_qualite.sql`, `10_procedures_dimensions.sql`, `11_procedures_faits.sql` et `13_chargement_incremental.sql`.
   - Extrait l'OLTP vers `brut_oltp_*` et lit le CSV côté client via `SqlBulkCopy` (UTF-8, sans `BULK INSERT` serveur).
   - Applique `R01..R12`, charge `Gr02_Ventes_DWH`, recalcule le RFM, exécute la réconciliation et valide les `7` tests assertifs de `12_tests_assertifs_etl.sql`.
   - *(Option test isolé sans toucher aux bases réelles : ajouter `-SuffixeTest "_TEST"`.)*

- **Résultats attendus (chargement initial) :**
  - **CSV (`100` lignes)** : `89` chargées (`86 VALIDE_BRUT` + `3 CORRIGEE_ETL`), `5` quarantaine (lignes `23, 24, 35, 49, 71`), `6` rejetées (lignes `11, 18, 30, 55, 77, 92`).
  - **DWH** : `Dim_Date=182`, `Dim_Produit=61`, `Dim_Magasin=13`, `Dim_Client=4 001` (`1 465 / 1 405 / 1 068 / 62 / 1`), `Dim_Campagne=10`, `Dim_Type_Promotion=5`, `Fait_Ventes=300 429` (`522 778 503,50 DA`, `601 272` unités), `Fait_Applications_Promo=89`.
  - **Empreintes `CHECKSUM_AGG(BINARY_CHECKSUM(*))`** : `Dim_Campagne -1560979694`, `Dim_Client 259150078`, `Dim_Date -691017632`, `Dim_Magasin -947352494`, `Dim_Produit -924208626`, `Dim_Type_Promotion 2123183887`, `Fait_Applications_Promo -30380297`, `Fait_Ventes -2030231577`.

3. *(Approfondissement facultatif - Chargement incrémental)* Après un chargement initial réussi, pour injecter le lot delta (`00_sources/campagnes_promo_delta.csv`, `10` lignes `PRO-101..PRO-110`) sans vider le DWH :
   ```powershell
   powershell -ExecutionPolicy Bypass -File "Phase_C_ETL\Executer_ETL_Phase_C.ps1" -Mode Sql -Incremental
   ```

## 8. Exécution des packages SSIS dans Visual Studio (`F5`) ou via `dtexec`

1. Exécuter `Pkg_01_Sources_Staging.dtsx` puis `Pkg_02_Staging_DWH.dtsx` (via `F5` dans Visual Studio après déploiement des scripts `07..11` et `13`, ou via `powershell -ExecutionPolicy Bypass -File "Phase_C_ETL\Executer_ETL_Phase_C.ps1" -Mode Ssis` si le runtime SSIS autonome est installé).
   *(Note : dans `Project.params`, `Pkg_01` et `Pkg_03`, les chemins par défaut sont relatifs (`00_sources\...`) et résolus dynamiquement via `dbo.etl_config` (`CHEMIN_CSV_RESOLU`) initialisé par `Executer_ETL_Phase_C.ps1`.)*
2. *(Optionnel)* `Pkg_03_Incremental_DWH.dtsx` (ou `-Mode Ssis -Incremental`) exécute le chargement incrémental sur `00_sources/campagnes_promo_delta.csv`.

---

# Notice de reproduction - Phase D (`Gr02_Ventes_DWH`, Cube SSAS, MDX & Power BI)

## 9. Requêtes SQL analytiques et KPI (lecture seule)
Consulter `Phase_D_Exploitation/doc_Phase_D_Exploitation.md` pour la synthèse complète des résultats.
1. Exécuter les `5` requêtes analytiques sur `Gr02_Ventes_DWH` :
   ```powershell
   sqlcmd -S localhost -E -C -f 65001 -b -i Phase_D_Exploitation\15_requetes_analytiques.sql
   ```
2. Exécuter les `4` KPI principaux (+ tests de sensibilité, recouvrement, placebo et taux de remise globale) :
   ```powershell
   sqlcmd -S localhost -E -C -f 65001 -b -i Phase_D_Exploitation\16_kpi_exploitation.sql
   ```

## 10. Déploiement et validation du Cube OLAP SSAS (`Gr02_Ventes_Cube`)
- **Prérequis SSAS :**
  - Instance **SQL Server Analysis Services (SSAS Multidimensional)** démarrée sur `localhost`.
  - Le compte de service SSAS doit disposer des droits de lecture (`db_datareader`) sur `Gr02_Ventes_DWH` (`ImpersonateServiceAccount`, fournisseur `MSOLEDBSQL`).
  - Assemblages AMO présents dans `C:\Program Files\Microsoft SQL Server\170\DTS\Binn` (SQL Server 2025) pour `17_deploiement_cube_ssas.ps1`, et `Microsoft.AnalysisServices.AdomdClient.dll` présent dans `C:\Program Files\Microsoft Visual Studio\18\Community\Common7\IDE\CommonExtensions\Microsoft\SSAS` pour `19_verifier_cube_mdx.ps1`.
1. Déployer et traiter (`ProcessFull`) le cube `Cube_Gr02_Ventes` (base `Gr02_Ventes_Cube`) depuis la racine du projet :
   ```powershell
   powershell -ExecutionPolicy Bypass -File "Phase_D_Exploitation\17_deploiement_cube_ssas.ps1"
   ```
   *(Le projet Visual Studio SSAS équivalent est disponible dans `Phase_D_Exploitation/Gr02_Ventes_Cube/Gr02_Ventes_Cube.slnx`.)*
2. Vérifier le cube en MDX automatiquement (`6` requêtes de contrôle) :
   ```powershell
   powershell -ExecutionPolicy Bypass -File "Phase_D_Exploitation\19_verifier_cube_mdx.ps1"
   ```
   - Contrôle attendu : `[OK] Validation MDX terminee avec succes.` (`Montant TTC = 522 778 503,50`, `Quantite = 601 272`, `Nombre d applications promo = 89`, `Budget Promo DA = 335 640`).
3. *(Optionnel)* Exécuter les `9` requêtes MDX de `Phase_D_Exploitation/18_requetes_mdx.mdx` une par une dans SSMS (connexion **Analysis Services** sur `localhost`, base `Gr02_Ventes_Cube`).

## 11. Tableau de bord Power BI Desktop
1. Ouvrir `Phase_D_Exploitation/20_TableauDeBord_Gr02.pbix` dans **Power BI Desktop**.
2. Le rapport est connecté en **Connexion directe (`Connect live`)** sur `localhost` → base `Gr02_Ventes_Cube` → cube `Cube_Gr02_Ventes`.
3. **Ordre impératif de mise à jour :**
   1. Phase C ETL (`powershell -ExecutionPolicy Bypass -File "Phase_C_ETL\Executer_ETL_Phase_C.ps1" -Mode Sql`)
   2. Traitement du cube SSAS (`powershell -ExecutionPolicy Bypass -File "Phase_D_Exploitation\17_deploiement_cube_ssas.ps1"`)
   3. **Actualiser** dans Power BI Desktop.
