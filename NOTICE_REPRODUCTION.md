# Notice de reproduction - Projet BI (Phases A à D)

Ce guide explique simplement comment relancer tout le projet depuis zéro, étape par étape.  
Pour chaque étape, la **méthode manuelle (SSMS / Visual Studio)** et la **commande PowerShell automatique** sont indiquées.

> [!CAUTION]
> **À LIRE IMPÉRATIVEMENT AVANT DE COMMENCER ( PARAMÈTRES OBLIGATOIRES)**
>
> 1. **Chemin des fichiers CSV obligatoire (surtout sous Visual Studio / SSIS)**  
>    Les packages SSIS contiennent des chemins **relatifs** (`00_sources\campagnes_promotionnelles_externes.csv` et `00_sources\campagnes_promo_delta.csv`). Sur un autre ordinateur, **vous DEVEZ les remplacer par le chemin absolu du dossier où VOUS avez extrait/cloné le projet** (ex. `C:\Users\<VotreNom>\Desktop\BI Projet\00_sources\campagnes_promotionnelles_externes.csv`).  
>    ⚠️ **Piège fréquent :** les packages utilisent des **paramètres de package** (onglet **`Parameters`** *à l'intérieur* de `Pkg_01_Sources_Staging.dtsx` et `Pkg_03_Incremental_DWH.dtsx`), et **non** uniquement `Project.params` !
> 2. **Nom de serveur SQL Server / SSAS (si différent de `localhost`)**  
>    Si votre instance SQL Server ou SSAS n'est pas `localhost` (ex. `.\SQLEXPRESS`, `NOM_PC\INSTANCE`), **remplacez `localhost` partout** selon le tableau récapitulatif juste ci-dessous.
> 3. **DANGER – Ne JAMAIS modifier ni ré-enregistrer le CSV source avec Excel**  
>    Ne pas ouvrir/enregistrer `00_sources\campagnes_promotionnelles_externes.csv` avec Excel : cela casse l'encodage `UTF-8 avec BOM`, le séparateur `;` ou les fins de ligne `CRLF`, et invalide l'empreinte SHA-256.
> 4. **DANGER – Scripts destructeurs (réinitialisation des bases)**  
>    Les scripts `01_creation_oltp.sql`, `05_creation_dwh.sql`, `07_creation_staging.sql`, ainsi que l'exécution initiale ETL avec `AutoriserReinit = 1`, **suppriment ou vident les tables existantes**. Ne les relancez pas si vous souhaitez conserver des données ajoutées ensuite (ex. après le chargement incrémental).

### Récapitulatif rapide : où changer le **chemin CSV** et le **nom du serveur** ?

| Étape / Outil | Fichier ou emplacement exact | Paramètre à adapter | Valeur par défaut |
|---|---|---|---|
| **Phase A – Python** | `00_config\simulation_config.json` *(ou arg `--server`)* | `"server"` | `"localhost"` |
| **Phase C – PowerShell** | `Phase_C_ETL\config.local.ps1` *(copié de `config.example.ps1`)* | `ServeurSQL` | `"localhost"` |
| **Phase C – PowerShell** | `Phase_C_ETL\config.local.ps1` *(copié de `config.example.ps1`)* | `CheminCSV` *(relatif à la racine)* | `"00_sources\campagnes_promotionnelles_externes.csv"` |
| **Phase C – SSIS (`Pkg_01`)** | Visual Studio → `Pkg_01_Sources_Staging.dtsx` → onglet **`Parameters`** | **`CheminCSV`** ⚠️ **OBLIGATOIRE** | `00_sources\campagnes_promotionnelles_externes.csv` |
| **Phase C – SSIS (`Pkg_01`)** | Visual Studio → `Pkg_01_Sources_Staging.dtsx` → onglet **`Parameters`** | `ServeurSQL` | `localhost` |
| **Phase C – SSIS (`Pkg_02`)** | Visual Studio → `Pkg_02_Staging_DWH.dtsx` → onglet **`Parameters`** | `ServeurSQL` | `localhost` |
| **Phase C – SSIS (`Pkg_03`)** | Visual Studio → `Pkg_03_Incremental_DWH.dtsx` → onglet **`Parameters`** | **`CheminCSVDelta`** ⚠️ **OBLIGATOIRE** | `00_sources\campagnes_promo_delta.csv` |
| **Phase C – SSIS (`Pkg_03`)** | Visual Studio → `Pkg_03_Incremental_DWH.dtsx` → onglet **`Parameters`** | `ServeurSQL` | `localhost` |
| **Phase D – Cube SSAS (VS)** | `Phase_D_Exploitation\Gr02_Ventes_Cube\Gr02_Ventes_DWH.ds` | `Data Source=...` | `localhost` |
| **Phase D – Cube SSAS (VS)** | Propriétés du projet `Gr02_Ventes_Cube` → *Deployment* | `Server` (instance SSAS) | `localhost` |
| **Phase D – Scripts PS** | `17_deploiement_cube_ssas.ps1` / `19_verifier_cube_mdx.ps1` | `-Serveur` (SSAS) et `-SqlServeur` (SQL) | `localhost` |
| **Phase D – Power BI** | `20_TableauDeBord_Gr02.pbix` → *Paramètres de la source de données* | Serveur SSAS | `localhost` |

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

1. Vérifier que **SQL Server** est bien démarré (noter le nom exact de votre instance : `localhost` ou `NOM_PC\INSTANCE`) avec l'authentification Windows.
2. Vérifier que **SQL Server Analysis Services (SSAS Multidimensional)** est démarré si vous voulez déployer le cube et ouvrir le tableau de bord Power BI.
3. Installer les bibliothèques Python depuis la racine du projet (dans un terminal) :
   ```powershell
   pip install -r requirements.txt
   ```
4. *(Vérification simple)* Vérifier que le fichier source `00_sources\campagnes_promotionnelles_externes.csv` (`6 309` octets, encodage `UTF-8 avec BOM`, fins de ligne `CRLF` préservées par `.gitattributes`) est intact :
   ```powershell
   Get-FileHash .\00_sources\campagnes_promotionnelles_externes.csv -Algorithm SHA256
   ```
   Empreinte attendue (`00_sources\campagnes_promotionnelles_externes.csv.sha256`) : `bf4bfd403d0a9aa25286b3a23988cb7dad470ed40c6e7d15a8f89ff40dce79d4`

---

## Phase A – Base OLTP (`Gr02_Ventes_OLTP`)

1. **Créer la base OLTP (dans SSMS)**  
   Ouvrir **SQL Server Management Studio (SSMS)**, se connecter à votre instance (`localhost` ou votre nom de serveur), ouvrir `Phase_A_OLTP\01_creation_oltp.sql`, puis appuyer sur **F5** (Exécuter).  
   - Résultat attendu : `7` tables, `6` clés étrangères, `8` contraintes `CHECK`, `5` index non-clustered.

2. **Tester les contraintes (optionnel, uniquement sur base vide)**  
   Ouvrir `Phase_A_OLTP\02_tests_contraintes.sql` dans **SSMS** et appuyer sur **F5**.  
   - Les `11` tests doivent afficher `[OK - REFUSÉ ...]` et tout est annulé automatiquement (`ROLLBACK`).  
   > [!WARNING]
   > **Ne pas exécuter `02_tests_contraintes.sql` si la base `Gr02_Ventes_OLTP` contient déjà des données.**

3. **Générer et insérer les données (commande Python)**  
   - **IMPORTANT :** Avant de lancer le script, ouvrir `00_config\simulation_config.json` et vérifier que `"server"` correspond bien à votre instance SQL Server (`"localhost"` par défaut, sinon remplacer par ex. par `"NOM_PC\\SQLEXPRESS"` — pensez à doubler le `\` en JSON).
   - Ouvrir un terminal à la racine du projet et lancer :
     ```powershell
     python Phase_A_OLTP/03_simulation_et_alimentation_oltp.py
     ```
     *(Ou passer le serveur directement en argument : `python Phase_A_OLTP/03_simulation_et_alimentation_oltp.py --server "NOM_PC\INSTANCE"`.)*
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
   Les packages SSIS ne créent pas la base Staging ni les procédures : ils les appellent. Exécuter ces `6` scripts dans **SSMS** (avec **F5**) dans l'ordre exact :
   1. `Phase_C_ETL\07_creation_staging.sql`
   2. `Phase_C_ETL\08_procedures_extraction.sql`
   3. `Phase_C_ETL\09_procedures_qualite.sql`
   4. `Phase_C_ETL\10_procedures_dimensions.sql`
   5. `Phase_C_ETL\11_procedures_faits.sql`
   6. `Phase_C_ETL\13_chargement_incremental.sql`

2. **Configurer obligatoirement les paramètres dans Visual Studio (très important !)**  
   - Ouvrir le dossier `Phase_C_ETL\Gr02_Projet_SSIS`.
   - Double-cliquer sur **`Gr02_Projet_SSIS.slnx`** pour ouvrir la solution dans Visual Studio (avec l'extension *SQL Server Integration Services Projects*).

   > [!IMPORTANT]
   > **ACTION OBLIGATOIRE AVANT DE LANCER LES PACKAGES SSIS :**  
   > Les packages lisent les paramètres de **package** (`@[$Package::...]`) définis dans l'onglet **`Parameters`** (*Paramètres*) de **chaque** fichier `.dtsx` (modifier uniquement `Project.params` ne suffit pas).  
   >
   > Dans chaque package à exécuter :
   > - **`Pkg_01_Sources_Staging.dtsx`** → onglet **`Parameters`** :
   >   - **`CheminCSV`** : remplacer la valeur relative par le **chemin complet sur VOTRE ordinateur**, par exemple :  
   >     `C:\Users\<VotreUtilisateur>\...\BI Projet\00_sources\campagnes_promotionnelles_externes.csv`
   >   - **`ServeurSQL`** : remplacer `localhost` si votre instance SQL Server a un autre nom (ex. `.\SQLEXPRESS` ou `NOM_PC\INSTANCE`).
   > - **`Pkg_02_Staging_DWH.dtsx`** → onglet **`Parameters`** :
   >   - **`ServeurSQL`** : remplacer `localhost` si différent.
   > - **`Pkg_03_Incremental_DWH.dtsx`** *(si exécuté)* → onglet **`Parameters`** :
   >   - **`CheminCSVDelta`** : remplacer par le **chemin complet sur VOTRE ordinateur**, par exemple :  
   >     `C:\Users\<VotreUtilisateur>\...\BI Projet\00_sources\campagnes_promo_delta.csv`
   >   - **`ServeurSQL`** : remplacer `localhost` si différent.
   >
   > *(Astuce : si vous avez déjà exécuté une fois le script PowerShell ci-dessous, il enregistre automatiquement le chemin absolu dans la table `dbo.etl_config` (`CHEMIN_CSV_RESOLU`), ce qui permet à `Pkg_01` et `Pkg_03` de retrouver le CSV automatiquement.)*

3. **Exécuter les packages SSIS dans l'ordre**  
   Clic droit sur le package → *Execute Package*, ou ouvrir le package et appuyer sur **F5** :
   1. `Pkg_01_Sources_Staging.dtsx` (charge l'OLTP et le CSV dans le Staging, puis applique la qualité)
   2. `Pkg_02_Staging_DWH.dtsx` (charge les dimensions, les faits, le RFM et fait la réconciliation)
   3. *(Optionnel)* `Pkg_03_Incremental_DWH.dtsx` (chargement incrémental avec le fichier delta `00_sources\campagnes_promo_delta.csv`)

4. **Vérifier le résultat (dans SSMS)**  
   Ouvrir `Phase_C_ETL\12_tests_assertifs_etl.sql` dans **SSMS** et appuyer sur **F5** pour lancer les `7` tests de contrôle.

### Option 2 : Tout exécuter automatiquement (PowerShell)

Si vous voulez que tout se fasse en une seule commande (y compris les `6` scripts SQL, la résolution automatique du chemin CSV et les tests), sans ouvrir SSMS ni Visual Studio :

1. Copier `Phase_C_ETL\config.example.ps1` vers `Phase_C_ETL\config.local.ps1`.
   - **Si votre serveur SQL n'est pas `localhost`**, modifier `ServeurSQL` dans `config.local.ps1` *(le script tente aussi une auto-détection des instances locales)*.
   - **Si le CSV se trouve ailleurs dans le projet**, indiquer son chemin **relatif** à la racine dans `CheminCSV` (le script résout automatiquement le chemin complet via `Join-Path`).
2. Depuis la racine du projet, copier et exécuter **la commande à l'intérieur du bloc** dans PowerShell :
   ```powershell
   powershell -ExecutionPolicy Bypass -File "Phase_C_ETL\Executer_ETL_Phase_C.ps1" -Mode Sql -DeploySchema -RunTests
   ```
   *(Ce script déploie les scripts SQL `07..13`, lit le CSV côté client via `SqlBulkCopy`, met à jour `dbo.etl_config`, exécute la qualité + le chargement DWH + les `7` tests assertifs. Pour tester sans toucher aux bases réelles, ajoutez `-SuffixeTest "_TEST"`.)*

3. *(Optionnel – chargement incrémental)* Pour ajouter le lot delta (`10` lignes `PRO-101..PRO-110`) **sans vider le DWH** :
   ```powershell
   powershell -ExecutionPolicy Bypass -File "Phase_C_ETL\Executer_ETL_Phase_C.ps1" -Mode Sql -Incremental
   ```

> [!WARNING]
> **Rappel :** L'étape 2 (`-Mode Sql -DeploySchema`) **réinitialise** `Gr02_Ventes_Staging` et vide `Gr02_Ventes_DWH` (`AutoriserReinit = 1`). Ne la relancez qu'après si vous voulez revenir à l'état initial (avant l'incrémental).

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

*(Prérequis : service **SSAS Multidimensional** démarré, et droit de lecture `db_datareader` sur `Gr02_Ventes_DWH` pour le compte de service SSAS.)*

- **Option 1 : Méthode manuelle (Visual Studio)**  
  1. Ouvrir `Phase_D_Exploitation\Gr02_Ventes_Cube\Gr02_Ventes_Cube.slnx`.
  2. Si votre serveur **SQL Server** n'est pas `localhost` : modifier la chaîne de connexion dans `Gr02_Ventes_DWH.ds` (*Data Sources*).
  3. Si votre serveur **SSAS** n'est pas `localhost` : clic droit sur le projet → *Propriétés* → *Deployment* → modifier **`Server`**.
  4. Clic droit sur le projet → **Déployer** (*Deploy*) puis **Traiter** (*ProcessFull*).

- **Option 2 : Méthode automatique (PowerShell)**  
  Depuis la racine du projet :
  ```powershell
  powershell -ExecutionPolicy Bypass -File "Phase_D_Exploitation\17_deploiement_cube_ssas.ps1"
  ```
  *(Si vos instances ne sont pas `localhost`, ajouter `-Serveur "<serveur_SSAS>" -SqlServeur "<instance_SQL>"`.)*

### 3. Exécuter les requêtes MDX sur le cube

- **Option 1 : Méthode manuelle (SSMS)**  
  Dans **SSMS**, se connecter à **Analysis Services** (`localhost` ou votre serveur SSAS), choisir la base `Gr02_Ventes_Cube`, ouvrir `Phase_D_Exploitation\18_requetes_mdx.mdx`, puis sélectionner et exécuter les `9` requêtes **une par une** avec **F5**.

- **Option 2 : Vérification automatique (PowerShell)**  
  Depuis la racine du projet :
  ```powershell
  powershell -ExecutionPolicy Bypass -File "Phase_D_Exploitation\19_verifier_cube_mdx.ps1"
  ```
  *(Si votre serveur SSAS n'est pas `localhost`, ajouter `-Serveur "<serveur_SSAS>"`.)*
  - Résultat attendu : `[OK] Validation MDX terminee avec succes.` (`Montant TTC = 522 778 503,50`, `Quantite = 601 272`, `Nombre d applications promo = 89`, `Budget Promo DA = 335 640`).

### 4. Ouvrir le Tableau de bord Power BI

1. Ouvrir `Phase_D_Exploitation\20_TableauDeBord_Gr02.pbix` avec **Power BI Desktop**.
2. Le rapport est en **connexion directe** (*Connect live*) vers le cube `Cube_Gr02_Ventes` (`localhost` → base `Gr02_Ventes_Cube`).
   - *Si votre serveur SSAS n'est pas `localhost` :* aller dans *Transformer les données* → *Paramètres de la source de données* → *Changer la source...* et saisir le nom de votre instance SSAS.
3. Si les données ne s'affichent pas ou ont été modifiées, cliquer sur **Actualiser** dans Power BI Desktop. *(Une version de secours en PDF se trouve aussi dans `Phase_E_Livrables\Gr02_TableauDeBord.pdf`.)*
