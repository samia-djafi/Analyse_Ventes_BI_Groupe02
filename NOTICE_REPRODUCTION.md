# Notice de reproduction - Projet BI (Phases A à D)

Ce guide explique comment relancer le projet depuis zéro, étape par étape.  
Pour chaque phase, la méthode manuelle (SSMS / Visual Studio) et les commandes PowerShell disponibles sont indiquées.

> [!CAUTION]
> 1. **Chemin des fichiers CSV obligatoire (surtout sous Visual Studio / SSIS)**  
>    Les packages SSIS contiennent des chemins relatifs (`00_sources\campagnes_promotionnelles_externes.csv` et `00_sources\campagnes_promo_delta.csv`). Sur un autre ordinateur, il faut les remplacer par le chemin absolu du dossier où vous avez extrait ou cloné le projet (ex. `C:\Users\<VotreNom>\Desktop\BI Projet\00_sources\campagnes_promotionnelles_externes.csv`).  
>    Attention : les packages utilisent des paramètres de package (onglet `Parameters` à l'intérieur de `Pkg_01_Sources_Staging.dtsx` et `Pkg_03_Incremental_DWH.dtsx`), et non uniquement `Project.params`.
> 2. **Nom de serveur SQL Server / SSAS (si différent de `localhost`)**  
>    Si votre instance SQL Server ou SSAS n'est pas `localhost` (ex. `.\SQLEXPRESS`, `NOM_PC\INSTANCE`), remplacez `localhost` partout selon le tableau récapitulatif à la fin de ce document.
> 3. **Détection automatique SQL et chemin relatif en solution de secours (fallback)**  
>    Le projet SSIS `Phase_C_ETL\Gr02_Projet_SSIS\` intègre le mécanisme de repli sur les chemins CSV relatifs via `dbo.etl_config` (`CHEMIN_CSV_RESOLU`, initialisé par `Executer_ETL_Phase_C.ps1`) ainsi que deux tâches PowerShell de secours :
>    - `PRC - Detecter Serveur SQL` (en entrée de `Pkg_01`, `Pkg_02` et `Pkg_03`) : détecte automatiquement l'instance SQL Server locale (registre Windows, `localhost`, `.`, `(local)`, `(localdb)\MSSQLLocalDB`) si `ServeurSQL` est inaccessible ou ne contient pas la base attendue.
>    - `PRC - Detecter Chemin CSV` (après `SQL - Resoudre Chemin CSV` dans `Pkg_01` et `SQL - Resoudre Chemin CSV Delta` dans `Pkg_03`) : si le chemin transmis n'existe pas sur le disque (clé `CHEMIN_CSV_RESOLU` absente ou ancien chemin déplacé), recherche automatiquement le fichier `00_sources\...` (profondeur max 3) dans le dossier courant, le profil utilisateur (`Desktop`, `Bureau`, `Downloads`, `Documents`, `OneDrive`) et les disques fixes.  
>    *Mécanisme de secours (fallback) :* les packages ont été validés par `DTExec 130 /Validate` et `ExecProcTask.LoadFromXML` (SSIS 170), mais leur exécution complète hors Visual Studio nécessite le runtime Integration Services (sinon, erreur `0xC000F427` — lancer via **F5** dans Visual Studio ou utiliser `Executer_ETL_Phase_C.ps1 -Mode Sql`).
> 4. **Ne pas modifier ni ré-enregistrer le CSV source avec Excel**  
>    Ne pas ouvrir/enregistrer `00_sources\campagnes_promotionnelles_externes.csv` avec Excel : cela casse l'encodage `UTF-8 avec BOM`, le séparateur `;` ou les fins de ligne `CRLF`, et invalide l'empreinte SHA-256.
> 5. **Scripts destructeurs (réinitialisation des bases)**  
>    Les scripts `01_creation_oltp.sql`, `05_creation_dwh.sql`, `07_creation_staging.sql`, ainsi que l'exécution initiale ETL, suppriment ou vident les tables existantes. Ne les relancez pas si vous souhaitez conserver des données ajoutées ensuite (ex. après le chargement incrémental).

---

## Avant de commencer (prérequis)

### Versions des outils (environnement de référence)

| Outil | Version testée |
|---|---|
| SQL Server | Microsoft SQL Server 2025 RTM - `17.0.1000.7` (Standard Developer Edition, 64-bit)  |
| SSMS | SQL Server Management Studio 22 - `22.11.12315.225`  |
| SSAS (Multidimensional) | `17.0.1000.7` (`msmdsrv.exe` `17.0.25.218`) |
| ODBC Driver for SQL Server | `ODBC Driver 19 for SQL Server` (`2018.0186.0002.01`)  |
| Visual Studio / SSDT | Visual Studio Community 2026 - `18.12.12430.235` |
| Power BI Desktop | `2.158.1304.0 (26.09)` (64-bit) |
| Python | `3.14.7` `pandas==3.1.0`, `numpy==2.5.4`, `pyodbc==5.5.0` |

### Vérifications initiales

1. Vérifier que SQL Server est démarré (`localhost`, ou noter le nom de votre instance : `.\SQLEXPRESS`, `NOM_PC\INSTANCE`, etc.) avec l'authentification Windows.
2. Vérifier que SQL Server Analysis Services (SSAS Multidimensional) est démarré si vous voulez déployer le cube et ouvrir le tableau de bord Power BI.
3. Installer les dépendances Python depuis la racine du projet :
   ```powershell
   pip install -r requirements.txt
   ```
4. Ne pas modifier ni ré-enregistrer `00_sources\campagnes_promotionnelles_externes.csv` avec Excel (cela change l'encodage `UTF-8 avec BOM`, le séparateur `;` ou les fins de ligne `CRLF` préservées par `.gitattributes`, et fausse l'empreinte SHA-256). Pour vérifier que le fichier (6 309 octets) est intact :
   ```powershell
   Get-FileHash .\00_sources\campagnes_promotionnelles_externes.csv -Algorithm SHA256
   ```
   Empreinte attendue (`00_sources\campagnes_promotionnelles_externes.csv.sha256`) : `bf4bfd403d0a9aa25286b3a23988cb7dad470ed40c6e7d15a8f89ff40dce79d4`

---

## Phase A - Base OLTP (`Gr02_Ventes_OLTP`)

1. **Créer la base OLTP (SSMS)**  
   Ouvrir SSMS, se connecter à votre instance (`localhost` ou autre), ouvrir `Phase_A_OLTP\01_creation_oltp.sql`, puis appuyer sur **F5**.  
   *(Attention : ce script recrée la base et supprime les tables existantes.)*  
   - Résultat attendu : 7 tables, 6 clés étrangères, 8 contraintes `CHECK`, 5 index non-clustered.

2. **Tester les contraintes (optionnel, base vide uniquement)**  
   Ouvrir `Phase_A_OLTP\02_tests_contraintes.sql` dans SSMS et appuyer sur **F5**.  
   - Les 11 tests doivent afficher `[OK - REFUSÉ ...]`. Tout est annulé à la fin via `ROLLBACK`.  
   - Ne pas lancer ce script si `Gr02_Ventes_OLTP` contient déjà des données.

3. **Générer et insérer les données (Python)**  
   - Vérifier dans `00_config\simulation_config.json` que `"server"` correspond à votre instance SQL Server (`"localhost"` par défaut ; si besoin, par exemple `"NOM_PC\\SQLEXPRESS"` en doublant le `\` en JSON).
   - Depuis la racine du projet :
     ```powershell
     python Phase_A_OLTP/03_simulation_et_alimentation_oltp.py
     ```
     *(On peut aussi passer le serveur en argument : `python Phase_A_OLTP/03_simulation_et_alimentation_oltp.py --server "NOM_PC\INSTANCE"`.)*
   - Résultat attendu :  
     `SUCCÈS | Tickets=84830 | Lignes=300429 | Moyenne lignes/(PRD,MAG,J)=2.31`

4. **Vérifier les données (optionnel, SSMS)**  
   Ouvrir `Phase_A_OLTP\04_controles_oltp.sql` dans SSMS et appuyer sur **F5**.  
   - Permet de vérifier les totaux (`CA TTC = 522 778 503,50 DA`, `601 272` unités) et l'absence d'anomalies (`RG9/RG11/RG13/RG14 = 0`).

---

## Phase B - Entrepôt de données (`Gr02_Ventes_DWH`)

1. **Créer le DWH (SSMS)**  
   Ouvrir `Phase_B_Entrepot\05_creation_dwh.sql` dans SSMS et appuyer sur **F5**.  
   *(Recrée la base si elle existe déjà.)*  
   - Résultat attendu : 8 tables, 9 FK, 8 `UNIQUE`, 12 `CHECK`, 13 index non-clustered, `Dim_Date = 182` lignes (181 jours + le membre `-1`), et 1 membre `-1` dans chaque autre dimension.

2. **Tester le DWH (optionnel, SSMS)**  
   Ouvrir `Phase_B_Entrepot\06_tests_dwh.sql` dans SSMS et appuyer sur **F5**.  
   - Résultat attendu : `OK = 37 | KO = 0` (annulé via `ROLLBACK`).

3. **Remettre à zéro avant l'ETL**  
   Si vous avez lancé les tests, ré-exécutez `Phase_B_Entrepot\05_creation_dwh.sql` dans SSMS pour repartir sur des compteurs `IDENTITY` propres.

---

## Phase C - ETL (`OLTP + CSV -> Staging -> DWH`)

Deux méthodes sont possibles :

### Option 1 : Méthode manuelle (SSMS + Visual Studio SSIS)

1. **Créer la base Staging et les procédures SQL (SSMS)**  
   Les packages SSIS appellent ces procédures sans les créer. Exécuter ces 6 scripts dans l'ordre avec **F5** :
   1. `Phase_C_ETL\07_creation_staging.sql` *(réinitialise la base Staging)*
   2. `Phase_C_ETL\08_procedures_extraction.sql`
   3. `Phase_C_ETL\09_procedures_qualite.sql`
   4. `Phase_C_ETL\10_procedures_dimensions.sql`
   5. `Phase_C_ETL\11_procedures_faits.sql`
   6. `Phase_C_ETL\13_chargement_incremental.sql`

2. **Adapter les paramètres dans Visual Studio**  
   Ouvrir `Phase_C_ETL\Gr02_Projet_SSIS\Gr02_Projet_SSIS.slnx` dans Visual Studio (avec l'extension *SQL Server Integration Services Projects*).  

   Les packages utilisent des paramètres de package (onglet **Parameters** dans chaque fichier `.dtsx`, pas seulement `Project.params`). Sur un autre PC, il faut remplacer les chemins relatifs des CSV par le chemin complet du dossier où le projet a été copié, et changer `ServeurSQL` si votre instance n'est pas `localhost` :
   - `Pkg_01_Sources_Staging.dtsx` -> onglet **Parameters** :
     - `CheminCSV` : chemin complet vers `00_sources\campagnes_promotionnelles_externes.csv`
     - `ServeurSQL` : nom de votre instance SQL (par défaut `localhost`)
   - `Pkg_02_Staging_DWH.dtsx` -> onglet **Parameters** :
     - `ServeurSQL` : nom de votre instance SQL (par défaut `localhost`)
   - `Pkg_03_Incremental_DWH.dtsx` *(si utilisé)* -> onglet **Parameters** :
     - `CheminCSVDelta` : chemin complet vers `00_sources\campagnes_promo_delta.csv`
     - `ServeurSQL` : nom de votre instance SQL (par défaut `localhost`)

   *(Note : si vous avez déjà lancé le script PowerShell ci-dessous au moins une fois, il enregistre le chemin absolu dans `dbo.etl_config` sous la clé `CHEMIN_CSV_RESOLU`, ce qui permet à `Pkg_01` et `Pkg_03` de retrouver le CSV automatiquement.)*

3. **Exécuter les packages SSIS dans l'ordre**  
   Clic droit sur le package -> *Execute Package* (ou **F5**) :
   1. `Pkg_01_Sources_Staging.dtsx` (extraction OLTP + CSV vers Staging et contrôles qualité)
   2. `Pkg_02_Staging_DWH.dtsx` (chargement des dimensions, faits, RFM et réconciliation)
   3. *(Optionnel)* `Pkg_03_Incremental_DWH.dtsx` (chargement incrémental avec `00_sources\campagnes_promo_delta.csv`)

4. **Vérifier le résultat (SSMS)**  
   Ouvrir `Phase_C_ETL\12_tests_assertifs_etl.sql` dans SSMS et appuyer sur **F5** pour lancer les 7 tests de contrôle.

### Option 2 : Exécution automatique (PowerShell)

Pour tout lancer en une commande (les 6 scripts SQL, le chargement CSV, la qualité, le DWH et les 7 tests) sans passer par SSMS ni Visual Studio :

1. Copier `Phase_C_ETL\config.example.ps1` vers `Phase_C_ETL\config.local.ps1`.
   - Si votre serveur SQL n'est pas `localhost`, modifier `ServeurSQL` dans `config.local.ps1` *(le script tente aussi une détection des instances locales)*.
   - Si le CSV est déplacé ailleurs dans le projet, modifier `CheminCSV` (chemin relatif à la racine).
2. Depuis la racine du projet :
   ```powershell
   powershell -ExecutionPolicy Bypass -File "Phase_C_ETL\Executer_ETL_Phase_C.ps1" -Mode Sql -DeploySchema -RunTests
   ```
   *(Ce script déploie les scripts `07..13`, charge le CSV via `SqlBulkCopy`, met à jour `dbo.etl_config`, applique la qualité, charge le DWH et lance les 7 tests. Pour tester sur des bases séparées, ajouter `-SuffixeTest "_TEST"`.)*  
   *Remarque : `-Mode Sql -DeploySchema` réinitialise `Gr02_Ventes_Staging` et vide `Gr02_Ventes_DWH` (`AutoriserReinit = 1`). Ne pas le relancer si vous voulez garder des données ajoutées par l'incrémental.*

3. *(Optionnel - chargement incrémental)* Pour ajouter le lot delta (10 lignes `PRO-101..PRO-110`) sans vider le DWH :
   ```powershell
   powershell -ExecutionPolicy Bypass -File "Phase_C_ETL\Executer_ETL_Phase_C.ps1" -Mode Sql -Incremental
   ```

### Résultats attendus après le chargement initial (Phase C)

- **CSV (100 lignes)** : 89 chargées (`86 VALIDE_BRUT` + `3 CORRIGEE_ETL`), 5 en quarantaine (lignes 23, 24, 35, 49, 71), 6 rejetées (lignes 11, 18, 30, 55, 77, 92).
- **DWH** : `Dim_Date = 182`, `Dim_Produit = 61`, `Dim_Magasin = 13`, `Dim_Client = 4 001` (`1 465 / 1 405 / 1 068 / 62 / 1`), `Dim_Campagne = 10`, `Dim_Type_Promotion = 5`, `Fait_Ventes = 300 429` (`522 778 503,50 DA`, `601 272` unités), `Fait_Applications_Promo = 89`.
- **Empreintes `CHECKSUM_AGG(BINARY_CHECKSUM(*))`** : `Dim_Campagne -1560979694`, `Dim_Client 259150078`, `Dim_Date -691017632`, `Dim_Magasin -947352494`, `Dim_Produit -924208626`, `Dim_Type_Promotion 2123183887`, `Fait_Applications_Promo -30380297`, `Fait_Ventes -2030231577`.

---

## Phase D - Cube SSAS, requêtes et tableau de bord

### 1. Requêtes SQL analytiques et KPI (SSMS)

1. Ouvrir `Phase_D_Exploitation\15_requetes_analytiques.sql` dans SSMS et appuyer sur **F5** (5 requêtes analytiques).
2. Ouvrir `Phase_D_Exploitation\16_kpi_exploitation.sql` dans SSMS et appuyer sur **F5** (4 KPI principaux + tests complémentaires).

### 2. Déployer le cube SSAS (`Gr02_Ventes_Cube`)

*(Prérequis : service SSAS Multidimensional démarré, et droit `db_datareader` sur `Gr02_Ventes_DWH` pour le compte de service SSAS.)*

- **Option 1 : Méthode manuelle (Visual Studio)**
  1. Ouvrir `Phase_D_Exploitation\Gr02_Ventes_Cube\Gr02_Ventes_Cube.slnx`.
  2. Si le serveur SQL n'est pas `localhost`, modifier la chaîne de connexion dans `Gr02_Ventes_DWH.ds` (*Data Sources*).
  3. Si le serveur SSAS n'est pas `localhost`, faire un clic droit sur le projet -> *Propriétés* -> *Deployment* -> modifier `Server`.
  4. Clic droit sur le projet -> *Déployer* (*Deploy*), puis *Traiter* (*ProcessFull*).

- **Option 2 : Méthode automatique (PowerShell)**  
  Depuis la racine du projet :
  ```powershell
  powershell -ExecutionPolicy Bypass -File "Phase_D_Exploitation\17_deploiement_cube_ssas.ps1"
  ```
  *(Si vos instances ne sont pas `localhost`, ajouter `-Serveur "<serveur_SSAS>" -SqlServeur "<instance_SQL>"`.)*

### 3. Exécuter les requêtes MDX sur le cube

- **Option 1 : Méthode manuelle (SSMS)**  
  Dans SSMS, se connecter à Analysis Services (`localhost` ou votre serveur SSAS), sélectionner la base `Gr02_Ventes_Cube`, ouvrir `Phase_D_Exploitation\18_requetes_mdx.mdx`, puis sélectionner et exécuter les 9 requêtes une par une avec **F5**.

- **Option 2 : Vérification automatique (PowerShell)**  
  Depuis la racine du projet :
  ```powershell
  powershell -ExecutionPolicy Bypass -File "Phase_D_Exploitation\19_verifier_cube_mdx.ps1"
  ```
  *(Si votre serveur SSAS n'est pas `localhost`, ajouter `-Serveur "<serveur_SSAS>"`.)*
  - Résultat attendu : `[OK] Validation MDX terminee avec succes.` (`Montant TTC = 522 778 503,50`, `Quantite = 601 272`, `Nombre d applications promo = 89`, `Budget Promo DA = 335 640`).

### 4. Ouvrir le tableau de bord Power BI

1. Ouvrir `Phase_D_Exploitation\20_TableauDeBord_Gr02.pbix` avec Power BI Desktop.
2. Le rapport est en connexion directe (*Connect live*) vers `Cube_Gr02_Ventes` (`localhost` -> base `Gr02_Ventes_Cube`).
   - Si votre serveur SSAS n'est pas `localhost` : aller dans *Transformer les données* -> *Paramètres de la source de données* -> *Changer la source...* et saisir le nom de votre instance SSAS.
3. Si les données ne s'affichent pas ou ont été modifiées, cliquer sur **Actualiser**. *(Un export PDF est aussi disponible dans `Phase_E_Livrables\Gr02_TableauDeBord.pdf`.)*

---

## Récapitulatif : où changer le chemin CSV et le nom du serveur

| Étape / Outil | Fichier ou emplacement | Paramètre | Valeur par défaut |
|---|---|---|---|
| Phase A - Python | `00_config\simulation_config.json` (ou `--server`) | `"server"` | `"localhost"` |
| Phase C - PowerShell | `Phase_C_ETL\config.local.ps1` (copié de `config.example.ps1`) | `ServeurSQL` | `"localhost"` |
| Phase C - PowerShell | `Phase_C_ETL\config.local.ps1` (copié de `config.example.ps1`) | `CheminCSV` (relatif à la racine) | `"00_sources\campagnes_promotionnelles_externes.csv"` |
| Phase C - SSIS (`Pkg_01`) | Visual Studio -> `Pkg_01_Sources_Staging.dtsx` -> onglet `Parameters` | `CheminCSV` | `00_sources\campagnes_promotionnelles_externes.csv` |
| Phase C - SSIS (`Pkg_01`) | Visual Studio -> `Pkg_01_Sources_Staging.dtsx` -> onglet `Parameters` | `ServeurSQL` | `localhost` |
| Phase C - SSIS (`Pkg_02`) | Visual Studio -> `Pkg_02_Staging_DWH.dtsx` -> onglet `Parameters` | `ServeurSQL` | `localhost` |
| Phase C - SSIS (`Pkg_03`) | Visual Studio -> `Pkg_03_Incremental_DWH.dtsx` -> onglet `Parameters` | `CheminCSVDelta` | `00_sources\campagnes_promo_delta.csv` |
| Phase C - SSIS (`Pkg_03`) | Visual Studio -> `Pkg_03_Incremental_DWH.dtsx` -> onglet `Parameters` | `ServeurSQL` | `localhost` |
| Phase D - Cube SSAS (VS) | `Phase_D_Exploitation\Gr02_Ventes_Cube\Gr02_Ventes_DWH.ds` | `Data Source=...` | `localhost` |
| Phase D - Cube SSAS (VS) | Propriétés du projet `Gr02_Ventes_Cube` -> *Deployment* | `Server` (SSAS) | `localhost` |
| Phase D - Scripts PS | `17_deploiement_cube_ssas.ps1` / `19_verifier_cube_mdx.ps1` | `-Serveur` (SSAS) et `-SqlServeur` (SQL) | `localhost` |
| Phase D - Power BI | `20_TableauDeBord_Gr02.pbix` -> *Paramètres de la source de données* | Serveur SSAS | `localhost` |
