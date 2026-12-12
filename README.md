# Projet BI 02 — Analyse des ventes et du comportement d'achat

Solution décisionnelle complète (OLTP, entrepôt multidimensionnel, ETL et restitution) visant à consolider les ventes simulées d'une enseigne multi-magasins (`Gr02_Ventes_OLTP`) et les campagnes promotionnelles externes réelles (`00_sources/campagnes_promotionnelles_externes.csv`) sur la période janvier–juin 2026.

## Prérequis
- **SQL Server** (instance locale `localhost`, authentification Windows) et **SSMS**
- **ODBC Driver 18 for SQL Server**
- **Python 3.x** avec les dépendances de `requirements.txt` (`pip install -r requirements.txt`)

## Ordre d'exécution complet (Phase A — OLTP)
1. **Créer la base et le schéma :** exécuter `Phase_A_OLTP/01_creation_oltp.sql` dans SSMS (`F5`).
2. **Valider les contraintes (sur base vierge uniquement) :** exécuter `Phase_A_OLTP/02_tests_contraintes.sql` dans SSMS (`F5`).
3. **Alimenter la base (simulation reproductible `SEED=202602`) :**
   ```powershell
   python Phase_A_OLTP/03_simulation_oltp.py
   ```
   *(Lit `00_config/simulation_config.json` et `00_sources/campagnes_promotionnelles_externes.csv` en lecture seule ; écrit dans `logs/simulation_oltp.log`.)*
4. **Contrôler l'OLTP (lecture seule) :** exécuter `Phase_A_OLTP/04_controles_oltp.sql` (preuves archivées dans `Phase_A_OLTP/preuve_controles_oltp.txt` et `Phase_A_OLTP/preuve_simulation_oltp.txt`).

> **Avertissement :** Ne jamais ré-exécuter `01_creation_oltp.sql` ou `02_tests_contraintes.sql` sur une base déjà remplie si l'on souhaite conserver les données ; pour repartir de zéro, exécuter `Phase_A_OLTP/01_creation_oltp.sql` puis `Phase_A_OLTP/03_simulation_oltp.py`.

## Phase B — Entrepôt de données (`Gr02_Ventes_DWH`)
1. **Conception logique :** consulter `Phase_B_Entrepot/doc_conception_entrepot.md` (constellation 6 dimensions + 2 faits, dimensions conformes, règles anomalies CSV).
2. **Créer la base et le schéma DWH :** adapter `@chemin_config` dans `Phase_B_Entrepot/05_creation_dwh.sql` si nécessaire (droits `ADMINISTER BULK OPERATIONS` + lecture NTFS sur `00_config/simulation_config.json`), puis exécuter `Phase_B_Entrepot/05_creation_dwh.sql` (`8` tables, `9` FK, `8` `UNIQUE`, `12` `CHECK`, `13` index non-clustered, `Dim_Date = 182` lignes, 6 membres `-1`).
3. **Valider les contraintes :** exécuter `Phase_B_Entrepot/06_tests_dwh.sql` (`OK = 36 | KO = 0`, transaction annulée), puis ré-exécuter `Phase_B_Entrepot/05_creation_dwh.sql` pour remettre les `IDENTITY` à zéro.
   *(Preuves archivées dans `Phase_B_Entrepot/preuve_structure_dwh.txt` et `Phase_B_Entrepot/preuve_tests_dwh.txt`.)*

## Phase C — Intégration ETL (`Gr02_Ventes_Staging` -> `Gr02_Ventes_ODS` -> `Gr02_Ventes_DWH` via SSIS)
1. **Créer les bases et procédures ETL :**
   ```powershell
   sqlcmd -S localhost -E -C -b -i Phase_C_ETL\01_creation_staging_ssis.sql
   sqlcmd -S localhost -E -C -b -i Phase_C_ETL\02_creation_ods.sql
   sqlcmd -S localhost -E -C -b -i Phase_C_ETL\06_procedures_extraction_ssis.sql
   sqlcmd -S localhost -E -C -b -i Phase_C_ETL\07_procedures_qualite_ods_ssis.sql
   sqlcmd -S localhost -E -C -b -i Phase_C_ETL\08_procedures_dwh_ssis.sql
   ```
   *(Tests structurels : `Phase_C_ETL/04_tests_staging_ods_ssis.sql` et `Phase_C_ETL/05_tests_dwh_ssis.sql`.)*
2. **Exécuter la chaîne ETL complète en une seule commande (un seul package SSIS `00_Master_ETL.dtsx`) :**
   ```powershell
   .\Phase_C_ETL\Executer_Phase_C_SSIS.bat
   ```
   *(Ou ouvrir `Phase_C_ETL/ssis/Projet_SSIS.sln` dans Visual Studio 2026 Community pour inspecter le package unique `00_Master_ETL.dtsx` structuré en 5 Sequence Containers ; preuves archivées dans `Phase_C_ETL/preuve_execution_phase_c.txt` et documentation dans `Phase_C_ETL/doc_Phase_C_ETL.md`.)*

## Résultats clés (Phases A, B et C validées)
- **Volumétrie OLTP (`Gr02_Ventes_OLTP`) :** `Zone=4`, `Magasin=12`, `Categorie=6`, `Produit=60`, `Client=4 000`, `Ticket=84 830` (dont `29 588` anonymes avec `id_client = NULL`, soit `34,88 %`), `LigneVente=300 429` (`601 272` unités, CA TTC global `522 778 503,50 DA`).
- **Règles de gestion OLTP :** `RG9 = 0`, `RG13 = 0`, `RG14 = 0`, `RG11 = 0`, plafond `> 180 tickets = 0` (`MAX = 144`).
- **Reproductibilité OLTP (`SEED=202602`, 2 exécutions identiques) :**
  - `CHECKSUM_AGG` : `Ticket = -542820915` | `LigneVente = -994943098`
  - `SHA-256` `Ticket` : `91e0d42e9a0e0d28fcc11f4fb6224de25366cce5c7bda5a1c260125bb097efd9`
  - `SHA-256` `LigneVente` : `4e4a554fae60f6a752c39614e1d87faf531e9df34f249cfb3c94ec964e532991`
- **Entrepôt `Gr02_Ventes_DWH` & Qualité CSV (Phase C) :**
  - **Dimensions (avec membre `-1`) :** `Dim_Date=182`, `Dim_Produit=61`, `Dim_Magasin=13`, `Dim_Client=4 001` (`3 938` actifs : `VIP / Fidele=1 465`, `Regulier=1 405`, `Occasionnel=1 068` ; `Inactif=62` ; `Non identifie=1`), `Dim_Campagne=10`, `Dim_Type_Promotion=5`.
  - **Faits :** `Fait_Ventes = 300 429` (`522 778 503,50 DA`, `601 272` unités, `84 830` tickets dont `29 588` anonymes) ; `Fait_Applications_Promo = 89` (`86` `VALIDE_BRUT` + `3` `CORRIGEE_ETL`).
  - **Bilan anomalies CSV (`100 = 89 + 5 + 6`) :** `5` en quarantaine (`etl_quarantaine`), `6` rejets (`etl_rejets`), `0` caractère non-ASCII (`DC-34`).
  - **Empreintes DWH (`CHECKSUM_AGG`, identiques avant/après ré-exécution complète) :** `Fait_Ventes = -2030231577`, `Fait_Applications_Promo = -30380297`, `Dim_Date = -324190662`, `Dim_Produit = -515057554`, `Dim_Magasin = 824846567`, `Dim_Client = -1807060639`, `Dim_Campagne = -853193607`, `Dim_Type_Promotion = -1356482783`.

## Limites méthodologiques
- Les transactions de `Gr02_Ventes_OLTP` sont **simulées** (à la différence des 100 lignes réelles de `00_sources/campagnes_promotionnelles_externes.csv`).
- L'impact promotionnel (lift indexé sur `Remise_Pct` avec décroissance `J`, `J+1`, `J+2`) et la dispersion des achats clients (`DC-19`, `DC-20`) sont des **hypothèses de simulation** explicites (`00_config/simulation_config.json`) et ne constituent pas des preuves causales réelles.
- Les libellés `'Campagne CAMP-01'`..`'Campagne CAMP-09'` de `Dim_Campagne` sont fabriqués à l'ETL (absent du CSV) ; les `5` lignes en quarantaine sont exclues des KPI promo (`DC-31`) ; les seuils `PERCENTILE_CONT(1/3, 2/3)` de `Dim_Client` sont propres à S1 2026.

## Arborescence
```text
.
├── README.md
├── NOTICE_REPRODUCTION.md
├── requirements.txt
├── .gitignore
├── journal_decisions.md
├── 00_sources/
│   ├── BI_4Ing_Projet02.pdf
│   ├── campagnes_promotionnelles_externes.csv
│   └── campagnes_promotionnelles_externes.csv.sha256
├── 00_config/
│   ├── simulation_config.json
│   └── connexion.example.json
├── Phase_A_OLTP/
│   ├── 01_creation_oltp.sql
│   ├── 02_tests_contraintes.sql
│   ├── 03_simulation_oltp.py
│   ├── 04_controles_oltp.sql
│   ├── doc_analyse_besoins.md
│   ├── doc_modeles_mcd_mld.md
│   ├── doc_simulation.md
│   ├── preuve_controles_oltp.txt
│   └── preuve_simulation_oltp.txt
├── Phase_B_Entrepot/
│   ├── doc_conception_entrepot.md
│   ├── 05_creation_dwh.sql
│   ├── 06_tests_dwh.sql
│   ├── preuve_structure_dwh.txt
│   └── preuve_tests_dwh.txt
├── Phase_C_ETL/
│   ├── doc_plan_integration.md
│   ├── 07_creation_staging.sql
│   ├── 07_tests_staging.sql
│   ├── 08_extraction_oltp.sql
│   ├── 08_extraction_staging.py
│   ├── 08_qualite_staging.py
│   ├── 08_chargement_dimensions.py
│   ├── 08_chargement_faits.py
│   ├── 08_reconciliation_etl.py
│   ├── preuve_staging.txt
│   ├── preuve_extraction.txt
│   ├── preuve_qualite.txt
│   ├── preuve_dimensions.txt
│   ├── preuve_faits.txt
│   └── preuve_reconciliation.txt
├── Phase_D_Exploitation/
├── Phase_E_Livrables/
├── backups/
└── logs/
```
