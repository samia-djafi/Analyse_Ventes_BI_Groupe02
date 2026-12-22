# Notice de reproduction - Projet BI (Phases A à D)

Ce guide explique simplement comment relancer tout le projet depuis zéro, étape par étape.  
Pour chaque étape, j'ai indiqué la méthode manuelle (SSMS / Visual Studio) et, quand c'est possible, la commande PowerShell pour tout lancer plus vite.

---

## Avant de commencer (prérequis)

### Versions des outils (environnement de référence)

| Outil | Version de référence testée | Remarque |
|---|---|---|
| **SQL Server** | Microsoft SQL Server 2025 RTM — `17.0.1000.7` (Standard Developer Edition, 64-bit) | Minimum requis : SQL Server 2016+ (`v13+`) ; collation `French_CI_AS` |
| **SSMS** | SQL Server Management Studio 22 — `22.11.12315.225` | Pour exécuter les scripts SQL/MDX manuellement |
| **SSAS (Multidimensional)** | `17.0.1000.7` (`msmdsrv.exe` `17.0.25.218`) | Requis pour déployer le cube et ouvrir le `.pbix` |
| **ODBC Driver for SQL Server** | `ODBC Driver 18 for SQL Server` (`2018.0186.0002.01`) | Repli compatible : `ODBC Driver 17` (`2017.1710.0006.01`) |
| **Visual Studio / SSDT** | Visual Studio Community 2026 — `18.12.12430.235` | Ext. SSIS `v2.2` (`DTExec.exe` `17.0.1000.7`) & ext. SSAS `v4.0.0` |
| **Power BI Desktop** | `2.158.1304.0 (26.09)` (64-bit) | Mode *Connect live* sur `Cube_Gr02_Ventes` |
| **Python** | `3.14.7` | Dépendances figées : `pandas==3.1.0`, `numpy==2.5.4`, `pyodbc==5.5.0` |

### Vérifications initiales

1. Vérifier que **SQL Server** est bien démarré (`localhost`) avec l'authentification Windows.
2. Vérifier que **SQL Server Analysis Services (SSAS Multidimensional)** est démarré si vous voulez déployer le cube et ouvrir le tableau de bord Power BI.
3. Installer les bibliothèques Python depuis la racine du projet (dans un terminal) :
   ```powershell
   pip install -r requirements.txt
   ```
4. *(Vérification simple)* Ne jamais modifier le fichier source `00_sources\campagnes_promotionnelles_externes.csv` (`6 309` octets, encodage `UTF-8 avec BOM`, fins de ligne `CRLF` préservées par `.gitattributes`).  
   Pour vérifier qu'il est intact :
   ```powershell
   Get-FileHash .\00_sources\campagnes_promotionnelles_externes.csv -Algorithm SHA256
   ```
   Empreinte attendue (`00_sources\campagnes_promotionnelles_externes.csv.sha256`) : `bf4bfd403d0a9aa25286b3a23988cb7dad470ed40c6e7d15a8f89ff40dce79d4`

---

## Phase A – Base OLTP (`Gr02_Ventes_OLTP`)

1. **Créer la base OLTP (dans SSMS)**  
   Ouvrir **SQL Server Management Studio (SSMS)**, ouvrir `Phase_A_OLTP\01_creation_oltp.sql`, puis appuyer sur **F5** (Exécuter).  
   - Résultat attendu : `7` tables, `6` clés étrangères, `8` contraintes `CHECK`, `5` index non-clustered.

2. **Tester les contraintes (optionnel, uniquement sur base vide)**  
   Ouvrir `Phase_A_OLTP\02_tests_contraintes.sql` dans **SSMS** et appuyer sur **F5**.  
   - Les `11` tests doivent afficher `[OK - REFUSÉ ...]` et tout est annulé automatiquement (`ROLLBACK`).  
   *(À ne pas lancer si la base contient déjà des données.)*

3. **Générer et insérer les données (commande Python)**  
   - Avant de lancer le script, ouvrir `00_config\simulation_config.json` et vérifier que `"server"` est bien égal à `"localhost"` (sinon le remplacer par le nom de votre instance SQL Server).
   - Ouvrir un terminal à la racine du projet et lancer :
     ```powershell
     python Phase_A_OLTP/03_simulation_et_alimentation_oltp.py
     ```
   - Résultat attendu dans la console :  
     `SUCCÈS | Tickets=84830 | Lignes=300429 | Moyenne lignes/(PRD,MAG,J)=2.31`

4. **Vérifier les données (optionnel, dans SSMS)**  
   Ouvrir `Phase_A_OLTP\04_controles_oltp.sql` dans **SSMS** et appuyer sur **F5**.  
   - Permet de contrôler les totaux (`CA TTC = 522 778 503,50 DA`, `601 272` unités) et vérifier qu'il n'y a pas d'anomalies (`RG9/RG11/RG13/RG14 = 0`).

---

## Phase B – Entrepôt de données (`Gr02_Ventes_DWH`)

1. **Créer le DWH (dans SSMS)**  
   Ouvrir `Phase_B_Entrepot\05_creation_dwh.sql` dans **SSMS** et appuyer sur **F5**.  
   - Résultat attendu : `8` tables, `9` FK, `8` `UNIQUE`, `12` `CHECK`, `13` index non-clustered, `Dim_Date = 182` lignes (181 jours + le membre `-1`), et `1` membre `-1` dans chaque autre dimension.  

2. **Tester le DWH (optionnel, dans SSMS)**  
   Ouvrir `Phase_B_Entrepot\06_tests_dwh.sql` dans **SSMS** et appuyer sur **F5**.  
   - Résultat attendu : `OK = 37 | KO = 0` (annulé via `ROLLBACK`).

3. **Remettre à zéro avant l'ETL**  
   Si vous avez lancé les tests, ré-exécutez `Phase_B_Entrepot\05_creation_dwh.sql` dans **SSMS** pour repartir sur des compteurs `IDENTITY` propres.

---

## Phase C – ETL (`OLTP + CSV -> Staging -> DWH`)

Vous avez **deux choix** :

### Option 1 : Méthode manuelle (SQL dans SSMS + SSIS package par package)

1. **Préparer les bases et procédures SQL (obligatoire une première fois, dans SSMS)**  
   Les packages SSIS ne créent pas la base Staging ni les procédures : ils les appellent. Il faut donc d'abord exécuter ces `6` scripts dans **SSMS** (avec **F5**) dans l'ordre :
   1. `Phase_C_ETL\07_creation_staging.sql`
   2. `Phase_C_ETL\08_procedures_extraction.sql`
   3. `Phase_C_ETL\09_procedures_qualite.sql`
   4. `Phase_C_ETL\10_procedures_dimensions.sql`
   5. `Phase_C_ETL\11_procedures_faits.sql`
   6. `Phase_C_ETL\13_chargement_incremental.sql`

2. **Exécuter les packages SSIS (dans Visual Studio)**  
   - Ouvrir le dossier `Phase_C_ETL\Gr02_Projet_SSIS`.
   - Double-cliquer sur **`Gr02_Projet_SSIS.slnx`** pour ouvrir la solution dans Visual Studio (avec l'extension *SQL Server Integration Services Projects*).
   - Exécuter les packages **un par un** dans l'ordre (clic droit → *Execute Package*, ou **F5**) :
     1. `Pkg_01_Sources_Staging.dtsx` (charge l'OLTP et le CSV dans le Staging, puis applique la qualité)
     2. `Pkg_02_Staging_DWH.dtsx` (charge les dimensions, les faits, le RFM et fait la réconciliation)
     3. *(Optionnel)* `Pkg_03_Incremental_DWH.dtsx` (chargement incrémental avec le fichier delta `00_sources\campagnes_promo_delta.csv`)
   *(Note : pour `Pkg_01` et `Pkg_03`, si le chemin relatif du CSV n'est pas trouvé, renseigner le chemin complet du CSV dans les paramètres du projet, ou lancer une fois le script PowerShell ci-dessous qui configure automatiquement `dbo.etl_config`.)*

3. **Vérifier le résultat (dans SSMS)**  
   Ouvrir `Phase_C_ETL\12_tests_assertifs_etl.sql` dans **SSMS** et appuyer sur **F5** pour lancer les `7` tests de contrôle.

### Option 2 : Tout exécuter automatiquement (PowerShell Bypass)

Si vous voulez que tout se fasse en une seule commande (y compris les `6` scripts SQL et les tests), sans ouvrir SSMS ni Visual Studio :

1. Copier `Phase_C_ETL\config.example.ps1` vers `Phase_C_ETL\config.local.ps1` (et changer `ServeurSQL` si votre serveur n'est pas `localhost`).
2. Depuis la racine du projet, lancer dans PowerShell :
   ```powershell
   powershell -ExecutionPolicy Bypass -File "Phase_C_ETL\Executer_ETL_Phase_C.ps1" -Mode Sql -DeploySchema -RunTests
   ```
   *(L'option `-ExecutionPolicy Bypass` évite juste le blocage de sécurité PowerShell sur le script, si  le projet est télécharger en ZIP, selon les réglages de Windows Defender.)*

3. *(Optionnel – chargement incrémental)* Pour ajouter le lot delta (`10` lignes `PRO-101..PRO-110`) sans vider le DWH :
   ```powershell
   powershell -ExecutionPolicy Bypass -File "Phase_C_ETL\Executer_ETL_Phase_C.ps1" -Mode Sql -Incremental
   ```


### Résultats attendus après le chargement initial (Phase C)
- **CSV (`100` lignes)** : `89` chargées (`86 VALIDE_BRUT` + `3 CORRIGEE_ETL`), `5` en quarantaine (lignes `23, 24, 35, 49, 71`), `6` rejetées (lignes `11, 18, 30, 55, 77, 92`).
- **DWH** : `Dim_Date = 182`, `Dim_Produit = 61`, `Dim_Magasin = 13`, `Dim_Client = 4 001` (`1 465 / 1 405 / 1 068 / 62 / 1`), `Dim_Campagne = 10`, `Dim_Type_Promotion = 5`, `Fait_Ventes = 300 429` (`522 778 503,50 DA`, `601 272` unités), `Fait_Applications_Promo = 89`.
- **Empreintes `CHECKSUM_AGG(BINARY_CHECKSUM(*))` (contrôle avancé)** : `Dim_Campagne -1560979694`, `Dim_Client 259150078`, `Dim_Date -691017632`, `Dim_Magasin -947352494`, `Dim_Produit -924208626`, `Dim_Type_Promotion 2123183887`, `Fait_Applications_Promo -30380297`, `Fait_Ventes -2030231577`.

---

## Phase D – Cube SSAS, Requêtes et Tableau de bord

### 1. Requêtes SQL analytiques et KPI (dans SSMS)

1. Ouvrir `Phase_D_Exploitation\15_requetes_analytiques.sql` dans **SSMS** et appuyer sur **F5** (les `5` requêtes analytiques).
2. Ouvrir `Phase_D_Exploitation\16_kpi_exploitation.sql` dans **SSMS** et appuyer sur **F5** (les `4` KPI principaux + tests complémentaires).

### 2. Déployer le Cube SSAS (`Gr02_Ventes_Cube`)

*(Prérequis : service **SSAS Multidimensional** démarré sur `localhost`, et droit de lecture `db_datareader` sur `Gr02_Ventes_DWH` pour le compte de service SSAS.)*

- **Option 1 : Méthode manuelle (Visual Studio)**  
  Ouvrir le dossier `Phase_D_Exploitation\Gr02_Ventes_Cube`, puis double-cliquer sur **`Gr02_Ventes_Cube.slnx`**. Dans Visual Studio, faire un clic droit sur le projet → **Déployer** (*Deploy*) puis **Traiter** (*ProcessFull*).

- **Option 2 : Méthode automatique (PowerShell Bypass)**  
  Depuis la racine du projet :
  ```powershell
  powershell -ExecutionPolicy Bypass -File "Phase_D_Exploitation\17_deploiement_cube_ssas.ps1"
  ```

### 3. Exécuter les requêtes MDX sur le cube

- **Option 1 : Méthode manuelle (SSMS)**  
  Dans **SSMS**, se connecter à **Analysis Services** (`localhost`), choisir la base `Gr02_Ventes_Cube`, ouvrir `Phase_D_Exploitation\18_requetes_mdx.mdx`, puis sélectionner et exécuter les `9` requêtes **une par une** avec **F5**.

- **Option 2 : Vérification automatique (PowerShell Bypass)**  
  Depuis la racine du projet :
  ```powershell
  powershell -ExecutionPolicy Bypass -File "Phase_D_Exploitation\19_verifier_cube_mdx.ps1"
  ```
  - Résultat attendu : `[OK] Validation MDX terminee avec succes.` (`Montant TTC = 522 778 503,50`, `Quantite = 601 272`, `Nombre d applications promo = 89`, `Budget Promo DA = 335 640`).

### 4. Ouvrir le Tableau de bord Power BI

1. Ouvrir `Phase_D_Exploitation\20_TableauDeBord_Gr02.pbix` avec **Power BI Desktop**.
2. Le rapport est en **connexion directe** (*Connect live*) vers le cube `Cube_Gr02_Ventes` (`localhost` → base `Gr02_Ventes_Cube`).
3. Si les données ne s'affichent pas ou ont été modifiées, cliquer sur **Actualiser** dans Power BI Desktop.*(Une version de secours en PDF se trouve aussi dans Phase_E_Livrables\Gr02_TableauDeBord.pdf.)*
