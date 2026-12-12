/* ============================================================================
   COPIE PARAMETREE DE Phase_B_Entrepot/05_creation_dwh.sql POUR OPTION B (SSIS)
   Executer en mode SQLCMD (sqlcmd -S localhost -E -C -i 03_creation_dwh_ssis.sql)
   ou avec :setvar BaseDWH / :setvar CheminConfig adaptes.
   ============================================================================ */
:setvar BaseDWH "Gr02_Ventes_DWH"
:setvar CheminConfig "C:\chemin\vers\projet\00_config\simulation_config.json"
/* ============================================================================
   Projet BI 02 ? Analyse des ventes et du comportement d'achat (UMMTO 4e Ing IA)
   Script    : 05_creation_dwh.sql
   Objectif  : Cr?ation idempotente de $(BaseDWH) (8 tables en constellation),
               contraintes (9 FK, 8 UNIQUE, 12 CHECK), 13 index non-clustered,
               membres techniques -1 et peuplement de Dim_Date depuis simulation_config.json.
   SGBD      : SQL Server (T-SQL 2016+)
   ============================================================================ */

SET NOCOUNT ON;
SET XACT_ABORT ON;

-- 1. Cr?ation de la base $(BaseDWH) si absente
IF DB_ID(N'$(BaseDWH)') IS NULL
BEGIN
    CREATE DATABASE $(BaseDWH);
    PRINT N'[INFO] Base $(BaseDWH) cr??e.';
END
ELSE
BEGIN
    PRINT N'[INFO] Base $(BaseDWH) d?j? existante.';
END
GO

USE $(BaseDWH);
GO

-- ============================================================================
-- 2. Garde-fou d'idempotence et suppression dans l'ordre inverse des FK
--    Note : pour un rechargement ETL sans DROP/CREATE, utiliser une proc?dure
--    s?par?e : DELETE dans l'ordre des FK puis DBCC CHECKIDENT (RESEED, 0)
--    conditionnel (uniquement si last_value IS NOT NULL, voir DC-18).
-- ============================================================================
DECLARE @autoriser_reinit BIT = 0; -- Passer ? 1 uniquement pour autoriser DROP/CREATE sur faits non vides

IF (
    COALESCE((SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'dbo.Fait_Ventes', N'U') AND p.index_id IN (0, 1)), 0) > 0
    OR
    COALESCE((SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'dbo.Fait_Applications_Promo', N'U') AND p.index_id IN (0, 1)), 0) > 0
)
AND @autoriser_reinit = 0
BEGIN
    THROW 50001, N'[GARDE-FOU] Une table de faits contient d?j? des lignes. Passez @autoriser_reinit = 1 pour autoriser DROP/CREATE.', 1;
END;

DROP TABLE IF EXISTS dbo.Fait_Applications_Promo;
DROP TABLE IF EXISTS dbo.Fait_Ventes;
DROP TABLE IF EXISTS dbo.Dim_Type_Promotion;
DROP TABLE IF EXISTS dbo.Dim_Campagne;
DROP TABLE IF EXISTS dbo.Dim_Client;
DROP TABLE IF EXISTS dbo.Dim_Magasin;
DROP TABLE IF EXISTS dbo.Dim_Produit;
DROP TABLE IF EXISTS dbo.Dim_Date;
GO

-- ============================================================================
-- 3. Cr?ation des 6 tables de dimensions
-- ============================================================================

CREATE TABLE dbo.Dim_Date (
    sk_date                     INT          NOT NULL,
    date_complete               DATE         NOT NULL,
    jour_du_mois                TINYINT      NOT NULL,
    numero_semaine_iso          TINYINT      NOT NULL,
    annee_semaine_iso           VARCHAR(10)  NOT NULL,
    numero_mois                 TINYINT      NOT NULL,
    libelle_mois                NVARCHAR(20) NOT NULL,
    annee_mois                  VARCHAR(7)   NOT NULL,
    numero_trimestre            TINYINT      NOT NULL,
    libelle_trimestre           VARCHAR(10)  NOT NULL,
    annee                       SMALLINT     NOT NULL,
    jour_semaine_iso            TINYINT      NOT NULL,
    libelle_jour_semaine        NVARCHAR(15) NOT NULL,
    est_weekend                 BIT          NOT NULL,
    est_fin_debut_mois          BIT          NOT NULL,
    est_ramadan_indicatif       BIT          NOT NULL,
    libelle_evenement_indicatif NVARCHAR(60) NOT NULL,
    CONSTRAINT PK_Dim_Date PRIMARY KEY CLUSTERED (sk_date),
    CONSTRAINT UQ_Dim_Date_DateComplete UNIQUE (date_complete)
);
GO

CREATE TABLE dbo.Dim_Produit (
    sk_produit        INT            IDENTITY(1,1) NOT NULL,
    code_produit      VARCHAR(10)    NOT NULL,
    id_produit_oltp   INT            NULL,
    libelle_produit   NVARCHAR(120)  NOT NULL,
    prix_catalogue    DECIMAL(10,2)  NOT NULL,
    actif             BIT            NOT NULL,
    id_categorie_oltp INT            NULL,
    code_categorie    VARCHAR(10)    NOT NULL,
    libelle_categorie NVARCHAR(80)   NOT NULL,
    CONSTRAINT PK_Dim_Produit PRIMARY KEY CLUSTERED (sk_produit),
    CONSTRAINT UQ_Dim_Produit_Code UNIQUE (code_produit)
);
GO

CREATE TABLE dbo.Dim_Magasin (
    sk_magasin     INT           IDENTITY(1,1) NOT NULL,
    code_magasin   VARCHAR(10)   NOT NULL,
    id_magasin_oltp INT          NULL,
    nom_magasin    NVARCHAR(100) NOT NULL,
    ville          NVARCHAR(60)  NOT NULL,
    surface_m2     INT           NOT NULL,
    date_ouverture DATE          NULL,
    id_zone_oltp   INT           NULL,
    code_zone      VARCHAR(10)   NOT NULL,
    libelle_zone   NVARCHAR(60)  NOT NULL,
    CONSTRAINT PK_Dim_Magasin PRIMARY KEY CLUSTERED (sk_magasin),
    CONSTRAINT UQ_Dim_Magasin_Code UNIQUE (code_magasin)
);
GO

CREATE TABLE dbo.Dim_Client (
    sk_client           INT           IDENTITY(1,1) NOT NULL,
    code_client         VARCHAR(15)   NOT NULL,
    id_client_oltp      INT           NULL,
    date_inscription    DATE          NULL,
    est_identifie       BIT           NOT NULL,
    segment             NVARCHAR(30)  NOT NULL,
    nb_tickets_s1       INT           NOT NULL CONSTRAINT DF_DimClient_NbTickets DEFAULT (0),
    ca_total_s1_ttc     DECIMAL(12,2) NOT NULL CONSTRAINT DF_DimClient_CaTotal DEFAULT (0.00),
    recence_jours_s1    INT           NULL,
    periode_ref_segment VARCHAR(25)   NOT NULL CONSTRAINT DF_DimClient_PeriodeRef DEFAULT ('2026-01-01..2026-06-30'),
    CONSTRAINT PK_Dim_Client PRIMARY KEY CLUSTERED (sk_client),
    CONSTRAINT UQ_Dim_Client_Code UNIQUE (code_client)
);
GO

CREATE TABLE dbo.Dim_Campagne (
    sk_campagne      INT          IDENTITY(1,1) NOT NULL,
    code_campagne    VARCHAR(20)  NOT NULL,
    libelle_campagne NVARCHAR(80) NOT NULL,
    CONSTRAINT PK_Dim_Campagne PRIMARY KEY CLUSTERED (sk_campagne),
    CONSTRAINT UQ_Dim_Campagne_Code UNIQUE (code_campagne)
);
GO

CREATE TABLE dbo.Dim_Type_Promotion (
    sk_type_promo      INT          IDENTITY(1,1) NOT NULL,
    code_type_promo    NVARCHAR(40) NOT NULL,
    libelle_type_promo NVARCHAR(60) NOT NULL,
    CONSTRAINT PK_Dim_Type_Promotion PRIMARY KEY CLUSTERED (sk_type_promo),
    CONSTRAINT UQ_Dim_Type_Promotion_Code UNIQUE (code_type_promo)
);
GO

-- ============================================================================
-- 4. Cr?ation des 2 tables de faits (9 FK, 2 UNIQUE, 12 CHECK)
-- ============================================================================

CREATE TABLE dbo.Fait_Ventes (
    id_fait_vente           INT           IDENTITY(1,1) NOT NULL,
    sk_date                 INT           NOT NULL,
    sk_produit              INT           NOT NULL,
    sk_magasin              INT           NOT NULL,
    sk_client               INT           NOT NULL,
    id_ligne_oltp           INT           NOT NULL,
    id_ticket_oltp          INT           NOT NULL,
    numero_ticket           VARCHAR(20)   NOT NULL,
    mode_paiement           NVARCHAR(30)  NOT NULL,
    quantite                INT           NOT NULL,
    prix_unitaire_applique  DECIMAL(10,2) NOT NULL,
    prix_catalogue_unitaire DECIMAL(10,2) NOT NULL,
    montant_ligne_ttc       DECIMAL(12,2) NOT NULL,
    montant_catalogue_ttc   DECIMAL(12,2) NOT NULL,
    ecart_prix_ttc          DECIMAL(12,2) NOT NULL,
    CONSTRAINT PK_Fait_Ventes PRIMARY KEY CLUSTERED (id_fait_vente),
    CONSTRAINT UQ_FaitVentes_IdLigneOLTP UNIQUE (id_ligne_oltp),
    CONSTRAINT FK_FaitVentes_Date FOREIGN KEY (sk_date)
        REFERENCES dbo.Dim_Date (sk_date) ON DELETE NO ACTION,
    CONSTRAINT FK_FaitVentes_Produit FOREIGN KEY (sk_produit)
        REFERENCES dbo.Dim_Produit (sk_produit) ON DELETE NO ACTION,
    CONSTRAINT FK_FaitVentes_Magasin FOREIGN KEY (sk_magasin)
        REFERENCES dbo.Dim_Magasin (sk_magasin) ON DELETE NO ACTION,
    CONSTRAINT FK_FaitVentes_Client FOREIGN KEY (sk_client)
        REFERENCES dbo.Dim_Client (sk_client) ON DELETE NO ACTION,
    CONSTRAINT CK_FaitVentes_Quantite CHECK (quantite >= 1),
    CONSTRAINT CK_FaitVentes_PrixApplique CHECK (prix_unitaire_applique > 0),
    CONSTRAINT CK_FaitVentes_PrixCatalogue CHECK (prix_catalogue_unitaire > 0),
    CONSTRAINT CK_FaitVentes_MontantLigne CHECK (montant_ligne_ttc > 0),
    CONSTRAINT CK_FaitVentes_MontantCatalogue CHECK (montant_catalogue_ttc > 0),
    CONSTRAINT CK_FaitVentes_ModePaiement CHECK (
        mode_paiement IN (N'Especes', N'Carte bancaire', N'Paiement mobile')
    ),
    CONSTRAINT CK_FaitVentes_CoherenceMontant CHECK (
        montant_ligne_ttc = CAST(quantite * prix_unitaire_applique AS DECIMAL(12,2))
    ),
    CONSTRAINT CK_FaitVentes_CoherenceEcart CHECK (
        ecart_prix_ttc = montant_catalogue_ttc - montant_ligne_ttc
    )
);
GO

CREATE TABLE dbo.Fait_Applications_Promo (
    id_fait_promo      INT           IDENTITY(1,1) NOT NULL,
    sk_date            INT           NOT NULL,
    sk_produit         INT           NOT NULL,
    sk_magasin         INT           NOT NULL,
    sk_campagne        INT           NOT NULL,
    sk_type_promo      INT           NOT NULL,
    ref_application    VARCHAR(20)   NOT NULL,
    remise_pct         DECIMAL(5,2)  NOT NULL,
    budget_da          DECIMAL(12,2) NOT NULL,
    nb_applications    INT           NOT NULL CONSTRAINT DF_FaitPromo_NbApp DEFAULT (1),
    statut_qualite_etl VARCHAR(20)   NOT NULL,
    CONSTRAINT PK_Fait_Applications_Promo PRIMARY KEY CLUSTERED (id_fait_promo),
    CONSTRAINT UQ_FaitPromo_RefApplication UNIQUE (ref_application),
    CONSTRAINT FK_FaitPromo_Date FOREIGN KEY (sk_date)
        REFERENCES dbo.Dim_Date (sk_date) ON DELETE NO ACTION,
    CONSTRAINT FK_FaitPromo_Produit FOREIGN KEY (sk_produit)
        REFERENCES dbo.Dim_Produit (sk_produit) ON DELETE NO ACTION,
    CONSTRAINT FK_FaitPromo_Magasin FOREIGN KEY (sk_magasin)
        REFERENCES dbo.Dim_Magasin (sk_magasin) ON DELETE NO ACTION,
    CONSTRAINT FK_FaitPromo_Campagne FOREIGN KEY (sk_campagne)
        REFERENCES dbo.Dim_Campagne (sk_campagne) ON DELETE NO ACTION,
    CONSTRAINT FK_FaitPromo_TypePromo FOREIGN KEY (sk_type_promo)
        REFERENCES dbo.Dim_Type_Promotion (sk_type_promo) ON DELETE NO ACTION,
    CONSTRAINT CK_FaitPromo_RemisePct CHECK (remise_pct BETWEEN 0 AND 100),
    CONSTRAINT CK_FaitPromo_BudgetDA CHECK (budget_da >= 0),
    CONSTRAINT CK_FaitPromo_NbApplications CHECK (nb_applications = 1),
    CONSTRAINT CK_FaitPromo_StatutQualite CHECK (
        statut_qualite_etl IN ('VALIDE_BRUT', 'CORRIGEE_ETL')
    )
);
GO

-- ============================================================================
-- 5. Index non-clustered (13 index : 10 sur faits dont couvrant + 3 sur dims)
-- ============================================================================

CREATE NONCLUSTERED INDEX IX_FaitVentes_SkDate
    ON dbo.Fait_Ventes (sk_date);

CREATE NONCLUSTERED INDEX IX_FaitVentes_SkProduit
    ON dbo.Fait_Ventes (sk_produit);

CREATE NONCLUSTERED INDEX IX_FaitVentes_SkMagasin
    ON dbo.Fait_Ventes (sk_magasin);

CREATE NONCLUSTERED INDEX IX_FaitVentes_SkClient
    ON dbo.Fait_Ventes (sk_client);

CREATE NONCLUSTERED INDEX IX_FaitVentes_DrillAcross
    ON dbo.Fait_Ventes (sk_produit, sk_magasin, sk_date)
    INCLUDE (quantite, montant_ligne_ttc, montant_catalogue_ttc, ecart_prix_ttc, numero_ticket);

CREATE NONCLUSTERED INDEX IX_FaitPromo_SkDate
    ON dbo.Fait_Applications_Promo (sk_date);

CREATE NONCLUSTERED INDEX IX_FaitPromo_SkProduit
    ON dbo.Fait_Applications_Promo (sk_produit);

CREATE NONCLUSTERED INDEX IX_FaitPromo_SkMagasin
    ON dbo.Fait_Applications_Promo (sk_magasin);

CREATE NONCLUSTERED INDEX IX_FaitPromo_SkCampagne
    ON dbo.Fait_Applications_Promo (sk_campagne);

CREATE NONCLUSTERED INDEX IX_FaitPromo_SkTypePromo
    ON dbo.Fait_Applications_Promo (sk_type_promo);

CREATE NONCLUSTERED INDEX IX_DimProduit_CodeCategorie
    ON dbo.Dim_Produit (code_categorie);

CREATE NONCLUSTERED INDEX IX_DimMagasin_CodeZone
    ON dbo.Dim_Magasin (code_zone);

CREATE NONCLUSTERED INDEX IX_DimClient_Segment
    ON dbo.Dim_Client (segment);
GO

-- ============================================================================
-- 6. Insertion des membres techniques -1 (s?curit? r?f?rentielle)
-- ============================================================================

INSERT INTO dbo.Dim_Date (
    sk_date, date_complete, jour_du_mois, numero_semaine_iso, annee_semaine_iso,
    numero_mois, libelle_mois, annee_mois, numero_trimestre, libelle_trimestre,
    annee, jour_semaine_iso, libelle_jour_semaine, est_weekend, est_fin_debut_mois,
    est_ramadan_indicatif, libelle_evenement_indicatif
)
VALUES (
    -1, '1900-01-01', 0, 0, 'INCONNU',
    0, N'Inconnu', 'INCONNU', 0, 'INCONNU',
    1900, 0, N'Inconnu', 0, 0,
    0, N'Inconnu'
);

SET IDENTITY_INSERT dbo.Dim_Produit ON;
INSERT INTO dbo.Dim_Produit (
    sk_produit, code_produit, id_produit_oltp, libelle_produit, prix_catalogue,
    actif, id_categorie_oltp, code_categorie, libelle_categorie
)
VALUES (
    -1, 'PRD-INC', NULL, N'Produit inconnu / non conforme', 0.00,
    0, NULL, 'CAT-INC', N'Categorie inconnue'
);
SET IDENTITY_INSERT dbo.Dim_Produit OFF;

SET IDENTITY_INSERT dbo.Dim_Magasin ON;
INSERT INTO dbo.Dim_Magasin (
    sk_magasin, code_magasin, id_magasin_oltp, nom_magasin, ville,
    surface_m2, date_ouverture, id_zone_oltp, code_zone, libelle_zone
)
VALUES (
    -1, 'MAG-INC', NULL, N'Magasin inconnu / non conforme', N'Inconnue',
    0, NULL, NULL, 'ZON-INC', N'Zone inconnue'
);
SET IDENTITY_INSERT dbo.Dim_Magasin OFF;

SET IDENTITY_INSERT dbo.Dim_Client ON;
INSERT INTO dbo.Dim_Client (
    sk_client, code_client, id_client_oltp, date_inscription,
    est_identifie, segment, nb_tickets_s1, ca_total_s1_ttc, recence_jours_s1
)
VALUES (
    -1, 'CLI-INC', NULL, NULL,
    0, N'Non identifie', 0, 0.00, NULL
);
SET IDENTITY_INSERT dbo.Dim_Client OFF;

SET IDENTITY_INSERT dbo.Dim_Campagne ON;
INSERT INTO dbo.Dim_Campagne (sk_campagne, code_campagne, libelle_campagne)
VALUES (-1, 'CAMP-INC', N'Campagne inconnue / non renseignee');
SET IDENTITY_INSERT dbo.Dim_Campagne OFF;

SET IDENTITY_INSERT dbo.Dim_Type_Promotion ON;
INSERT INTO dbo.Dim_Type_Promotion (sk_type_promo, code_type_promo, libelle_type_promo)
VALUES (-1, N'TYPE-INC', N'Type de promotion inconnu');
SET IDENTITY_INSERT dbo.Dim_Type_Promotion OFF;
GO

-- ============================================================================
-- 7. Peuplement de Dim_Date (181 jours) depuis simulation_config.json
--    Param?tre ? adapter selon l'emplacement du d?p?t sur le poste h?te.
--    Droits requis : lecture NTFS du compte de service SQL Server sur le
--    fichier JSON + permission SQL Server ADMINISTER BULK OPERATIONS.
-- ============================================================================

DECLARE @chemin_config NVARCHAR(400) = N'$(CheminConfig)';
DECLARE @json NVARCHAR(MAX);
DECLARE @sql_openrowset NVARCHAR(MAX) = N'
    SELECT @json_out = BulkColumn
    FROM OPENROWSET(BULK ''' + REPLACE(@chemin_config, N'''', N'''''') + N''', SINGLE_CLOB) AS j;';

EXEC sp_executesql
    @stmt = @sql_openrowset,
    @params = N'@json_out NVARCHAR(MAX) OUTPUT',
    @json_out = @json OUTPUT;

DECLARE @date_debut DATE = CAST(JSON_VALUE(@json, '$.periode.debut') AS DATE);
DECLARE @date_fin   DATE = CAST(JSON_VALUE(@json, '$.periode.fin_inclusive') AS DATE);
DECLARE @ramadan_debut DATE = CAST(JSON_VALUE(@json, '$.saisonnalite.ramadan.debut') AS DATE);
DECLARE @ramadan_fin   DATE = CAST(JSON_VALUE(@json, '$.saisonnalite.ramadan.fin') AS DATE);

DECLARE @weekend_jours TABLE (jour_iso TINYINT PRIMARY KEY);
INSERT INTO @weekend_jours (jour_iso)
SELECT CAST([value] AS TINYINT)
FROM OPENJSON(@json, '$.saisonnalite.weekend_jours_iso');

DECLARE @fin_debut_jours TABLE (jour_mois TINYINT PRIMARY KEY);
INSERT INTO @fin_debut_jours (jour_mois)
SELECT CAST([value] AS TINYINT)
FROM OPENJSON(@json, '$.saisonnalite.fin_debut_mois_jours');

DECLARE @evenements TABLE (dt DATE PRIMARY KEY, libelle NVARCHAR(60));
INSERT INTO @evenements (dt, libelle)
SELECT CAST(d.[value] AS DATE),
       CASE
           WHEN CHARINDEX(N'(', ev.nom) > 0
               THEN LEFT(ev.nom, CHARINDEX(N'(', ev.nom) - 1) + N'(a titre indicatif)'
           ELSE ev.nom + N' (a titre indicatif)'
       END
FROM OPENJSON(@json, '$.saisonnalite.evenements')
WITH (
    nom   NVARCHAR(60)  '$.nom',
    dates NVARCHAR(MAX) '$.dates' AS JSON
) AS ev
CROSS APPLY OPENJSON(ev.dates) AS d;

;WITH DatesCTE AS (
    SELECT @date_debut AS dt
    UNION ALL
    SELECT DATEADD(DAY, 1, dt)
    FROM DatesCTE
    WHERE dt < @date_fin
)
INSERT INTO dbo.Dim_Date (
    sk_date, date_complete, jour_du_mois, numero_semaine_iso, annee_semaine_iso,
    numero_mois, libelle_mois, annee_mois, numero_trimestre, libelle_trimestre,
    annee, jour_semaine_iso, libelle_jour_semaine, est_weekend, est_fin_debut_mois,
    est_ramadan_indicatif, libelle_evenement_indicatif
)
SELECT
    CAST(CONVERT(CHAR(8), c.dt, 112) AS INT) AS sk_date,
    c.dt AS date_complete,
    CAST(DAY(c.dt) AS TINYINT) AS jour_du_mois,
    CAST(DATEPART(ISO_WEEK, c.dt) AS TINYINT) AS numero_semaine_iso,
    CONCAT(
        CASE
            WHEN MONTH(c.dt) = 1 AND DATEPART(ISO_WEEK, c.dt) >= 52 THEN YEAR(c.dt) - 1
            WHEN MONTH(c.dt) = 12 AND DATEPART(ISO_WEEK, c.dt) = 1 THEN YEAR(c.dt) + 1
            ELSE YEAR(c.dt)
        END,
        '-S',
        RIGHT('0' + CAST(DATEPART(ISO_WEEK, c.dt) AS VARCHAR(2)), 2)
    ) AS annee_semaine_iso,
    CAST(MONTH(c.dt) AS TINYINT) AS numero_mois,
    CASE MONTH(c.dt)
        WHEN 1 THEN N'Janvier'  WHEN 2 THEN N'Fevrier' WHEN 3 THEN N'Mars'
        WHEN 4 THEN N'Avril'    WHEN 5 THEN N'Mai'     WHEN 6 THEN N'Juin'
        WHEN 7 THEN N'Juillet'  WHEN 8 THEN N'Aout'    WHEN 9 THEN N'Septembre'
        WHEN 10 THEN N'Octobre' WHEN 11 THEN N'Novembre' ELSE N'Decembre'
    END AS libelle_mois,
    CONVERT(CHAR(7), c.dt, 120) AS annee_mois,
    CAST(DATEPART(QUARTER, c.dt) AS TINYINT) AS numero_trimestre,
    CONCAT('T', DATEPART(QUARTER, c.dt), ' ', YEAR(c.dt)) AS libelle_trimestre,
    CAST(YEAR(c.dt) AS SMALLINT) AS annee,
    CAST((DATEDIFF(DAY, '1900-01-01', c.dt) % 7) + 1 AS TINYINT) AS jour_semaine_iso,
    CASE (DATEDIFF(DAY, '1900-01-01', c.dt) % 7) + 1
        WHEN 1 THEN N'Lundi'    WHEN 2 THEN N'Mardi'   WHEN 3 THEN N'Mercredi'
        WHEN 4 THEN N'Jeudi'    WHEN 5 THEN N'Vendredi' WHEN 6 THEN N'Samedi'
        ELSE N'Dimanche'
    END AS libelle_jour_semaine,
    CASE WHEN EXISTS (
        SELECT 1 FROM @weekend_jours w
        WHERE w.jour_iso = (DATEDIFF(DAY, '1900-01-01', c.dt) % 7) + 1
    ) THEN 1 ELSE 0 END AS est_weekend,
    CASE WHEN EXISTS (
        SELECT 1 FROM @fin_debut_jours f WHERE f.jour_mois = DAY(c.dt)
    ) THEN 1 ELSE 0 END AS est_fin_debut_mois,
    CASE WHEN c.dt BETWEEN @ramadan_debut AND @ramadan_fin THEN 1 ELSE 0 END AS est_ramadan_indicatif,
    COALESCE(
        ev.libelle,
        CASE WHEN c.dt BETWEEN @ramadan_debut AND @ramadan_fin
             THEN N'Ramadan (a titre indicatif)'
             ELSE N'Aucun'
        END
    ) AS libelle_evenement_indicatif
FROM DatesCTE c
LEFT JOIN @evenements ev ON ev.dt = c.dt
OPTION (MAXRECURSION 366);
GO

-- ============================================================================
-- 8. Requ?te de v?rification structurelle et des volumes initiaux
-- ============================================================================
SELECT 'Tables' AS objet, COUNT(*) AS nb
FROM sys.tables WHERE is_ms_shipped = 0
UNION ALL
SELECT 'Cles etrangeres (FK)', COUNT(*)
FROM sys.foreign_keys
UNION ALL
SELECT 'Contraintes UNIQUE', COUNT(*)
FROM sys.key_constraints WHERE type = 'UQ'
UNION ALL
SELECT 'Contraintes CHECK', COUNT(*)
FROM sys.check_constraints
UNION ALL
SELECT 'Index non-clustered (hors PK/UQ)', COUNT(*)
FROM sys.indexes
WHERE object_id IN (SELECT object_id FROM sys.tables WHERE is_ms_shipped = 0)
  AND type_desc = 'NONCLUSTERED'
  AND is_unique_constraint = 0;

SELECT 'Dim_Date' AS dimension, COUNT(*) AS nb_lignes FROM dbo.Dim_Date
UNION ALL SELECT 'Dim_Produit', COUNT(*) FROM dbo.Dim_Produit
UNION ALL SELECT 'Dim_Magasin', COUNT(*) FROM dbo.Dim_Magasin
UNION ALL SELECT 'Dim_Client', COUNT(*) FROM dbo.Dim_Client
UNION ALL SELECT 'Dim_Campagne', COUNT(*) FROM dbo.Dim_Campagne
UNION ALL SELECT 'Dim_Type_Promotion', COUNT(*) FROM dbo.Dim_Type_Promotion
UNION ALL SELECT 'Fait_Ventes', COUNT(*) FROM dbo.Fait_Ventes
UNION ALL SELECT 'Fait_Applications_Promo', COUNT(*) FROM dbo.Fait_Applications_Promo;
GO


