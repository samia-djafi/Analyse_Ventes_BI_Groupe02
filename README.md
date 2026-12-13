# Projet BI 02 : Analyse des ventes et du comportement d'achat

Projet réalisé dans le cadre du module **Business Intelligence**, 4e année Ingénieur en Informatique, spécialité Intelligence Artificielle - UMMTO, année universitaire 2026/2027.

## Objectif

Concevoir une solution décisionnelle complète (OLTP, entrepôt multidimensionnel, ETL, restitution et tableau de bord Power BI) permettant d'analyser les ventes et le comportement d'achat d'une enseigne multi-magasins sur la période janvier–juin 2026.

## Équipe - Groupe 02

- DJAFI SAMIA
- SADALI NUMIDIA
- AKLI MELISSA
- MEGHERFI MASSINISSA

## Technologies

| Domaine | Technologies |
|---|---|
| Bases de données | SQL Server, T-SQL, SSMS |
| ETL | SSIS, Visual Studio, Python |
| Analyse et simulation | Python, pandas, NumPy |
| Visualisation | Power BI Desktop |
| Versionnement | Git, GitHub |

## Architecture du projet

Le projet est organisé en quatre phases :

| Phase | Description |
|---|---|
| **A - OLTP** | Modélisation, création et simulation de la base opérationnelle. |
| **B - Entrepôt de données** | Modèle multidimensionnel en constellation : 2 tables de faits et 6 dimensions conformes. |
| **C - ETL** | Extraction, staging, contrôles qualité, transformation et chargement des données. |
| **D - Exploitation** | Requêtes analytiques, KPI, tableau de bord Power BI et recommandations. |

## Sources de données

- **Ventes simulées :** données générées de manière reproductible à partir d'une simulation à graine fixe.
- **Promotions externes réelles :** fichier CSV contenant 100 applications promotionnelles, conservé intact.


## Démarrage rapide

Consulter [`NOTICE_REPRODUCTION.md`](NOTICE_REPRODUCTION.md) pour les prérequis, l'ordre d'exécution et les instructions de reproduction du projet.

**Convention de nommage :** le préfixe `Gr02_` est réservé aux bases de données (`Gr02_Ventes_OLTP`, `Gr02_Ventes_Staging`, `Gr02_Ventes_DWH`).

## Structure du dépôt

```text
.
├── README.md
├── NOTICE_REPRODUCTION.md
├── requirements.txt
├── journal_decisions.md
├── 00_sources/
├── 00_config/
├── Phase_A_OLTP/
├── Phase_B_Entrepot/
├── Phase_C_ETL/
├── Phase_D_Exploitation/
├── Phase_E_Livrables/
├── backups/
└── logs/
```

--- 
<div align="center">

  <br>

  **UNIVERSITÉ MOULOUD MAMMERI DE TIZI-OUZOU**

  *Faculté de Génie Électrique et Informatique*

  **BUSINESS INTELLIGENCE**

  Année universitaire 2026–2027

</div>
