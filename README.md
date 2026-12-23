# Projet BI 02 : Analyse des ventes et du comportement d'achat

Projet réalisé dans le cadre du module **Business Intelligence**, 4e année Ingénieur en Informatique, spécialité Intelligence Artificielle - UMMTO, année universitaire 2026/2027.

## Objectif

Concevoir une solution décisionnelle complète (OLTP, entrepôt multidimensionnel, ETL, restitution et tableau de bord Power BI) permettant d'analyser les ventes et le comportement d'achat d'une enseigne multi-magasins sur la période janvier juin 2026.

## Équipe - Groupe 02

- DJAFI SAMIA
- SADALI NUMIDIA
- AKLI MELISSA
- MEGHERFI MASSINISSA

## Technologies

| Domaine | Technologies | Versions (référence) |
|---|---|---|
| Bases de données | SQL Server, T-SQL, SSMS | SQL Server 2025 RTM (`17.0.1000.7`, min. 2016 / v13+), SSMS 22 (`22.11.12315.225`) |
| Pilote ODBC | Microsoft ODBC Driver for SQL Server | `ODBC Driver 18` (`2018.0186.0002.01`, repli `ODBC Driver 17` `2017.1710.0006.01`) |
| ETL | SSIS, Visual Studio, Python | Visual Studio Community 2026 (`18.12.12430.235`), ext. SSIS `v2.2`, `DTExec` `17.0.1000.7` |
| OLAP / Cube multidimensionnel | SSAS Multidimensional, MDX | SQL Server Analysis Services 2025 (`17.0.1000.7`, `msmdsrv` `17.0.25.218`), ext. SSAS `v4.0.0` |
| Analyse et simulation | Python, pandas, NumPy, pyodbc | Python `3.14.7` (`pandas==3.1.0`, `numpy==2.5.4`, `pyodbc==5.5.0`) |
| Visualisation | Power BI Desktop | `2.158.1304.0 (26.09)` (64-bit) |
| Versionnement | Git, GitHub | `.gitattributes` (CSV sources préservés en `binary`) |

## Architecture du projet

Le projet est organisé en quatre phases techniques (complétées par les livrables finaux dans `Phase_E_Livrables/`) :

| Phase | Description |
|---|---|
| **A - OLTP** | Modélisation, création et simulation de la base opérationnelle. |
| **B - Entrepôt de données** | Modèle multidimensionnel en constellation : 2 tables de faits et 6 dimensions (dont 3 conformes : `Date`, `Produit`, `Magasin`). |
| **C - ETL** | Extraction, staging, contrôles qualité, transformation et chargement des données. |
| **D - Exploitation** | Requêtes analytiques, KPI, tableau de bord Power BI et recommandations. |

## Sources de données

- **Ventes simulées :** données générées de manière reproductible à partir d'une simulation à graine fixe.
- **Promotions externes réelles :** fichier CSV contenant 100 applications promotionnelles, conservé intact.


## Démarrage rapide

Consulter [`NOTICE_REPRODUCTION.md`](NOTICE_REPRODUCTION.md) pour les prérequis, l'ordre d'exécution et les instructions de reproduction du projet.

> [!CAUTION]
> **Auto-détection SQL et chemin relatif (repli / fallback) :** le projet SSIS (`Phase_C_ETL/Gr02_Projet_SSIS/`) intègre deux tâches PowerShell de secours : `PRC - Detecter Serveur SQL` (détection de l'instance SQL Server locale) et `PRC - Detecter Chemin CSV` (recherche du CSV dans le profil utilisateur et les disques fixes si le chemin relatif ou `dbo.etl_config.CHEMIN_CSV_RESOLU` est absent/invalide). Ces mécanismes jouent **en cas de repli (fallback)** (voir [`NOTICE_REPRODUCTION.md`](NOTICE_REPRODUCTION.md) pour les limites et consignes d'utilisation).

**Convention de nommage :** le préfixe `Gr02_` est réservé aux bases de données (`Gr02_Ventes_OLTP`, `Gr02_Ventes_Staging`, `Gr02_Ventes_DWH`).

## Structure du dépôt

```text
.
├── README.md                                  # Présentation générale du projet et arborescence détaillée
├── NOTICE_REPRODUCTION.md                     # Guide pas à pas de reproduction complète (Phases A à D)
├── requirements.txt                           # Dépendances Python (pandas, pyodbc, numpy, etc.)
├── journal_decisions.md                       # Journal des décisions de conception
├── .gitignore                                 # Exclusions Git
├── .gitattributes                             # Préservation binaire des CSV sources (CRLF / SHA-256)
│
├── 00_config/
│   └── simulation_config.json                 # Paramètres reproductibles de la simulation 
│
├── 00_sources/
│   ├── BI_4Ing_Projet02.pdf                   # Énoncé officiel du projet BI 02
│   ├── campagnes_promotionnelles_externes.csv # Source externe brute (100 applications promotionnelles)
│   ├── campagnes_promotionnelles_externes.csv.sha256 # Empreinte d'intégrité SHA-256 du CSV brut
│   └── campagnes_promo_delta.csv              # Lot delta (10 lignes) pour le chargement incrémental
│
├── Phase_A_OLTP/
│   ├── 01_creation_oltp.sql                   # DDL de création de la base opérationnelle Gr02_Ventes_OLTP
│   ├── 02_tests_contraintes.sql               # Tests unitaires des contraintes d'intégrité 
│   ├── 03_simulation_et_alimentation_oltp.py  # Simulation reproductible et alimentation de l'OLTP
│   ├── 04_controles_oltp.sql                  # Contrôles de volumétrie et cohérence post-alimentation OLTP
│   └── doc_Phase_A_OLTP.md                    # Documentation de la Phase A
│
├── Phase_B_Entrepot/
│   ├── 05_creation_dwh.sql                    # DDL de l'entrepôt Gr02_Ventes_DWH 
│   ├── 06_tests_dwh.sql                       # Tests structurels et référentiels du DWH 
│   └── doc_Phase_B_Entrepot.md                # Documentation de la Phase B
│
├── Phase_C_ETL/
│   ├── 07_creation_staging.sql                # DDL de la zone de staging Gr02_Ventes_Staging (brut/propre/rejets/logs)
│   ├── 08_procedures_extraction.sql           # Procédures d'extraction OLTP et CSV vers brut
│   ├── 09_procedures_qualite.sql              # Règles de qualité R01..R12, normalisation ASCII et quarantaine
│   ├── 10_procedures_dimensions.sql           # Chargement des 6 dimensions et calcul de la segmentation RFM
│   ├── 11_procedures_faits.sql                # Chargement des tables de faits et réconciliation de fin de run
│   ├── 12_tests_assertifs_etl.sql             # Suite de 7 tests assertifs de validation ETL
│   ├── 13_chargement_incremental.sql          # Chargement incrémental idempotent par watermark (delta CSV)
│   ├── Executer_ETL_Phase_C.ps1               # Lanceur principal ETL 
│   ├── config.example.ps1                     # Modèle de configuration locale (serveur SQL, chemins)
│   ├── doc_Phase_C.md                         # Documentation de la Phase C
│   └── Gr02_Projet_SSIS/                      # Projet Visual Studio SSIS (Pkg_01, Pkg_02, Pkg_03, Project.params, .conmgr, auto-détection SQL en fallback)
│
├── Phase_D_Exploitation/
│   ├── 15_requetes_analytiques.sql            # 5 requêtes SQL analytiques répondant aux besoins décisionnels R1..R5
│   ├── 16_kpi_exploitation.sql                # 4 KPI principaux (+ recouvrement, placebo et taux de remise globale)
│   ├── 17_deploiement_cube_ssas.ps1           # Déploiement et traitement (ProcessFull) du cube SSAS sur localhost
│   ├── 18_requetes_mdx.mdx                    # 9 requêtes MDX de contrôle et d'analyse sur Cube_Gr02_Ventes
│   ├── 19_verifier_cube_mdx.ps1               # Script de validation automatisée du cube via MDX (AdomdClient)
│   ├── 20_TableauDeBord_Gr02.pbix             # Tableau de bord Power BI Desktop (Connexion directe sur Cube_Gr02_Ventes)
│   ├── 21_recommandations.md                  # Recommandations managériales argumentées et chiffrées (Phase D)
│   ├── doc_Phase_D_Exploitation.md            # Documentation principale unique de la Phase D
│   └── Gr02_Ventes_Cube/                      # Projet Visual Studio SSAS (.slnx, .dwproj, .ds, .dsv, 6 .dim, .cube)
│
└── Phase_E_Livrables/                         # Dossier livrables finaux
    ├── Gr02_TableauDeBord.pdf                 # Export PDF du tableau de bord Power BI
    ├── Gr02_Rapport_Projet_BI.pdf             # Rapport final du projet BI 02
    └── Gr02_Presentation_Projet_BI.pdf        # Support de présentation orale
```

--- 
<div align="center">

  <br>

  **UNIVERSITÉ MOULOUD MAMMERI DE TIZI-OUZOU**

  *Faculté de Génie Électrique et Informatique*

  **BUSINESS INTELLIGENCE**

  Année universitaire 2026–2027

</div>
