/* 
   Script    : 01_creation_staging_ssis.sql
   Objectif  : Creation de Gr02_Ventes_Staging (12 tables :
               7 tables stg_oltp_*, 1 table stg_csv_campagnes_promo,
               1 table tampon stg_csv_valide, etl_rejets, etl_quarantaine,
               etl_journal), PK et 7 index non-clustered.
 */

SET NOCOUNT ON;
SET XACT_ABORT ON;

-- 1. Creation de la base Gr02_Ventes_Staging si absente
IF DB_ID(N'Gr02_Ventes_Staging') IS NULL
BEGIN
    CREATE DATABASE Gr02_Ventes_Staging;
    PRINT N'[INFO] Base Gr02_Ventes_Staging creee.';
END
ELSE
BEGIN
    PRINT N'[INFO] Base Gr02_Ventes_Staging deja existante.';
END
GO

USE Gr02_Ventes_Staging;
GO

-- 2. Garde-fou d'idempotence : refuse DROP/CREATE si une table contient des lignes
DECLARE @autoriser_reinit BIT = 0; -- Passer a 1 uniquement pour autoriser la reinitialisation

IF (
    SELECT COALESCE(SUM(p.rows), 0)
    FROM sys.partitions p
    INNER JOIN sys.tables t ON t.object_id = p.object_id
    WHERE t.schema_id = SCHEMA_ID(N'dbo')
      AND t.name IN (
          N'stg_oltp_Zone',
          N'stg_oltp_Categorie',
          N'stg_oltp_Client',
          N'stg_oltp_Magasin',
          N'stg_oltp_Produit',
          N'stg_oltp_Ticket',
          N'stg_oltp_LigneVente',
          N'stg_csv_campagnes_promo',
          N'stg_csv_valide',
          N'etl_rejets',
          N'etl_quarantaine',
          N'etl_journal'
      )
      AND p.index_id IN (0, 1)
) > 0
AND @autoriser_reinit = 0
BEGIN
    THROW 50002, N'[GARDE-FOU] Une table de Gr02_Ventes_Staging contient deja des lignes. Passez @autoriser_reinit = 1 pour autoriser DROP/CREATE.', 1;
END;

DROP TABLE IF EXISTS dbo.etl_journal;
DROP TABLE IF EXISTS dbo.etl_quarantaine;
DROP TABLE IF EXISTS dbo.etl_rejets;
DROP TABLE IF EXISTS dbo.stg_csv_valide;
DROP TABLE IF EXISTS dbo.stg_csv_campagnes_promo;
DROP TABLE IF EXISTS dbo.stg_oltp_LigneVente;
DROP TABLE IF EXISTS dbo.stg_oltp_Ticket;
DROP TABLE IF EXISTS dbo.stg_oltp_Produit;
DROP TABLE IF EXISTS dbo.stg_oltp_Magasin;
DROP TABLE IF EXISTS dbo.stg_oltp_Client;
DROP TABLE IF EXISTS dbo.stg_oltp_Categorie;
DROP TABLE IF EXISTS dbo.stg_oltp_Zone;
GO

-- 3. Creation des 7 tables de staging OLTP (colonnes brutes NVARCHAR)

CREATE TABLE dbo.stg_oltp_Zone (
    id_stg          BIGINT        IDENTITY(1,1) NOT NULL,
    lot_etl_id      VARCHAR(40)   NOT NULL,
    date_extraction DATETIME2(0)  NOT NULL CONSTRAINT DF_stg_oltp_Zone_DateExt DEFAULT (SYSUTCDATETIME()),
    id_zone         NVARCHAR(50)  NULL,
    code_zone       NVARCHAR(50)  NULL,
    libelle_zone    NVARCHAR(120) NULL,
    CONSTRAINT PK_stg_oltp_Zone PRIMARY KEY CLUSTERED (id_stg)
);
GO

CREATE TABLE dbo.stg_oltp_Categorie (
    id_stg            BIGINT        IDENTITY(1,1) NOT NULL,
    lot_etl_id        VARCHAR(40)   NOT NULL,
    date_extraction   DATETIME2(0)  NOT NULL CONSTRAINT DF_stg_oltp_Categorie_DateExt DEFAULT (SYSUTCDATETIME()),
    id_categorie      NVARCHAR(50)  NULL,
    code_categorie    NVARCHAR(50)  NULL,
    libelle_categorie NVARCHAR(120) NULL,
    CONSTRAINT PK_stg_oltp_Categorie PRIMARY KEY CLUSTERED (id_stg)
);
GO

CREATE TABLE dbo.stg_oltp_Client (
    id_stg           BIGINT       IDENTITY(1,1) NOT NULL,
    lot_etl_id       VARCHAR(40)  NOT NULL,
    date_extraction  DATETIME2(0) NOT NULL CONSTRAINT DF_stg_oltp_Client_DateExt DEFAULT (SYSUTCDATETIME()),
    id_client        NVARCHAR(50) NULL,
    code_client      NVARCHAR(50) NULL,
    date_inscription NVARCHAR(50) NULL,
    CONSTRAINT PK_stg_oltp_Client PRIMARY KEY CLUSTERED (id_stg)
);
GO

CREATE TABLE dbo.stg_oltp_Magasin (
    id_stg          BIGINT        IDENTITY(1,1) NOT NULL,
    lot_etl_id      VARCHAR(40)   NOT NULL,
    date_extraction DATETIME2(0)  NOT NULL CONSTRAINT DF_stg_oltp_Magasin_DateExt DEFAULT (SYSUTCDATETIME()),
    id_magasin      NVARCHAR(50)  NULL,
    code_magasin    NVARCHAR(50)  NULL,
    nom_magasin     NVARCHAR(150) NULL,
    ville           NVARCHAR(100) NULL,
    surface_m2      NVARCHAR(50)  NULL,
    date_ouverture  NVARCHAR(50)  NULL,
    id_zone         NVARCHAR(50)  NULL,
    CONSTRAINT PK_stg_oltp_Magasin PRIMARY KEY CLUSTERED (id_stg)
);
GO

CREATE TABLE dbo.stg_oltp_Produit (
    id_stg          BIGINT        IDENTITY(1,1) NOT NULL,
    lot_etl_id      VARCHAR(40)   NOT NULL,
    date_extraction DATETIME2(0)  NOT NULL CONSTRAINT DF_stg_oltp_Produit_DateExt DEFAULT (SYSUTCDATETIME()),
    id_produit      NVARCHAR(50)  NULL,
    code_produit    NVARCHAR(50)  NULL,
    libelle_produit NVARCHAR(200) NULL,
    prix_catalogue  NVARCHAR(50)  NULL,
    actif           NVARCHAR(20)  NULL,
    id_categorie    NVARCHAR(50)  NULL,
    CONSTRAINT PK_stg_oltp_Produit PRIMARY KEY CLUSTERED (id_stg)
);
GO

CREATE TABLE dbo.stg_oltp_Ticket (
    id_stg            BIGINT       IDENTITY(1,1) NOT NULL,
    lot_etl_id        VARCHAR(40)  NOT NULL,
    date_extraction   DATETIME2(0) NOT NULL CONSTRAINT DF_stg_oltp_Ticket_DateExt DEFAULT (SYSUTCDATETIME()),
    id_ticket         NVARCHAR(50) NULL,
    numero_ticket     NVARCHAR(50) NULL,
    date_heure_ticket NVARCHAR(50) NULL,
    mode_paiement     NVARCHAR(60) NULL,
    id_magasin        NVARCHAR(50) NULL,
    id_client         NVARCHAR(50) NULL,
    CONSTRAINT PK_stg_oltp_Ticket PRIMARY KEY CLUSTERED (id_stg)
);
GO

CREATE TABLE dbo.stg_oltp_LigneVente (
    id_stg                 BIGINT       IDENTITY(1,1) NOT NULL,
    lot_etl_id             VARCHAR(40)  NOT NULL,
    date_extraction        DATETIME2(0) NOT NULL CONSTRAINT DF_stg_oltp_LigneVente_DateExt DEFAULT (SYSUTCDATETIME()),
    id_ligne               NVARCHAR(50) NULL,
    id_ticket              NVARCHAR(50) NULL,
    id_produit             NVARCHAR(50) NULL,
    quantite               NVARCHAR(50) NULL,
    prix_unitaire_applique NVARCHAR(50) NULL,
    CONSTRAINT PK_stg_oltp_LigneVente PRIMARY KEY CLUSTERED (id_stg)
);
GO

-- 4. Creation de la table de staging CSV brute et de la table tampon valide

CREATE TABLE dbo.stg_csv_campagnes_promo (
    id_stg           BIGINT        IDENTITY(1,1) NOT NULL,
    lot_etl_id       VARCHAR(40)   NOT NULL,
    date_extraction  DATETIME2(0)  NOT NULL CONSTRAINT DF_stg_csv_promo_DateExt DEFAULT (SYSUTCDATETIME()),
    num_ligne_csv    INT           NOT NULL,
    Ref_Application  NVARCHAR(100) NULL,
    Code_Produit     NVARCHAR(100) NULL,
    Code_Magasin     NVARCHAR(100) NULL,
    Date_Application NVARCHAR(100) NULL,
    Code_Campagne    NVARCHAR(100) NULL,
    Type_Promotion   NVARCHAR(100) NULL,
    Remise_Pct       NVARCHAR(100) NULL,
    Budget_DA        NVARCHAR(100) NULL,
    CONSTRAINT PK_stg_csv_campagnes_promo PRIMARY KEY CLUSTERED (id_stg)
);
GO

CREATE TABLE dbo.stg_csv_valide (
    id_valide          BIGINT        IDENTITY(1,1) NOT NULL,
    lot_etl_id         VARCHAR(40)   NOT NULL,
    num_ligne_csv      INT           NOT NULL,
    ref_application    NVARCHAR(100) NULL,
    code_produit       NVARCHAR(100) NULL,
    code_magasin       NVARCHAR(100) NULL,
    date_application   NVARCHAR(100) NULL,
    code_campagne      NVARCHAR(100) NULL,
    type_promotion     NVARCHAR(100) NULL,
    remise_pct         NVARCHAR(100) NULL,
    budget_da          NVARCHAR(100) NULL,
    statut_qualite_etl NVARCHAR(50)  NULL,
    CONSTRAINT PK_stg_csv_valide PRIMARY KEY CLUSTERED (id_valide)
);
GO

-- 5. Creation des tables d'audit : etl_rejets, etl_quarantaine, etl_journal

CREATE TABLE dbo.etl_rejets (
    id_rejet         BIGINT        IDENTITY(1,1) NOT NULL,
    lot_etl_id       VARCHAR(40)   NOT NULL,
    source_donnee    VARCHAR(30)   NOT NULL,
    num_ligne_source INT           NULL,
    ref_metier       NVARCHAR(60)  NULL,
    code_regle       VARCHAR(20)   NOT NULL,
    champ_en_erreur  NVARCHAR(80)  NOT NULL,
    valeur_brute     NVARCHAR(200) NULL,
    motif_rejet      NVARCHAR(300) NOT NULL,
    ligne_brute_json NVARCHAR(MAX) NULL,
    date_rejet       DATETIME2(0)  NOT NULL CONSTRAINT DF_etl_rejets_Date DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT PK_etl_rejets PRIMARY KEY CLUSTERED (id_rejet)
);
GO

CREATE TABLE dbo.etl_quarantaine (
    id_quarantaine    BIGINT        IDENTITY(1,1) NOT NULL,
    lot_etl_id        VARCHAR(40)   NOT NULL,
    source_donnee     VARCHAR(30)   NOT NULL,
    num_ligne_source  INT           NULL,
    ref_metier        NVARCHAR(60)  NULL,
    code_regle        VARCHAR(20)   NOT NULL,
    champ_en_erreur   NVARCHAR(80)  NOT NULL,
    valeur_brute      NVARCHAR(200) NULL,
    motif_quarantaine NVARCHAR(300) NOT NULL,
    ligne_brute_json  NVARCHAR(MAX) NULL,
    statut_arbitrage  VARCHAR(30)   NOT NULL CONSTRAINT DF_etl_quarantaine_Statut DEFAULT ('EN_ATTENTE'),
    date_quarantaine  DATETIME2(0)  NOT NULL CONSTRAINT DF_etl_quarantaine_Date DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT PK_etl_quarantaine PRIMARY KEY CLUSTERED (id_quarantaine),
    CONSTRAINT CK_etl_quarantaine_Statut CHECK (
        statut_arbitrage IN ('EN_ATTENTE', 'VALIDE_APRES_ARBITRAGE', 'REJET_CONFIRME')
    )
);
GO

CREATE TABLE dbo.etl_journal (
    id_journal       BIGINT         IDENTITY(1,1) NOT NULL,
    lot_etl_id       VARCHAR(40)    NOT NULL,
    etape            VARCHAR(40)    NOT NULL,
    operation        NVARCHAR(150)  NOT NULL,
    source_ou_cible  NVARCHAR(100)  NOT NULL,
    nb_lus           INT            NOT NULL CONSTRAINT DF_etl_journal_Lus DEFAULT (0),
    nb_charges       INT            NOT NULL CONSTRAINT DF_etl_journal_Charges DEFAULT (0),
    nb_rejetes       INT            NOT NULL CONSTRAINT DF_etl_journal_Rejetes DEFAULT (0),
    nb_quarantaine   INT            NOT NULL CONSTRAINT DF_etl_journal_Quar DEFAULT (0),
    duree_ms         INT            NOT NULL CONSTRAINT DF_etl_journal_Duree DEFAULT (0),
    version_regles   VARCHAR(30)    NOT NULL,
    statut           VARCHAR(10)    NOT NULL,
    message_erreur   NVARCHAR(1000) NULL,
    horodatage_debut DATETIME2(0)   NOT NULL,
    horodatage_fin   DATETIME2(0)   NOT NULL CONSTRAINT DF_etl_journal_Fin DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT PK_etl_journal PRIMARY KEY CLUSTERED (id_journal),
    CONSTRAINT CK_etl_journal_Statut CHECK (statut IN ('OK', 'ERREUR'))
);
GO

-- 6. Creation des 7 index non-clustered prevus

CREATE NONCLUSTERED INDEX IX_stg_oltp_Ticket_Lot
    ON dbo.stg_oltp_Ticket (lot_etl_id);

CREATE NONCLUSTERED INDEX IX_stg_oltp_LigneVente_Lot
    ON dbo.stg_oltp_LigneVente (lot_etl_id);

CREATE NONCLUSTERED INDEX IX_stg_csv_promo_Lot
    ON dbo.stg_csv_campagnes_promo (lot_etl_id, num_ligne_csv);

CREATE NONCLUSTERED INDEX IX_stg_csv_valide_Lot
    ON dbo.stg_csv_valide (lot_etl_id, num_ligne_csv);

CREATE NONCLUSTERED INDEX IX_etl_rejets_Lot
    ON dbo.etl_rejets (lot_etl_id, code_regle);

CREATE NONCLUSTERED INDEX IX_etl_quarantaine_Lot
    ON dbo.etl_quarantaine (lot_etl_id, code_regle);

CREATE NONCLUSTERED INDEX IX_etl_journal_Lot
    ON dbo.etl_journal (lot_etl_id, horodatage_debut);
GO

PRINT N'[OK] Base Gr02_Ventes_Staging creee avec 12 tables et 7 index non-clustered.';
GO

