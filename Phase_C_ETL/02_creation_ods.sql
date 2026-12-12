/* 
   Script    : 02_creation_ods.sql
   Objectif  : Creation idempotente de Gr02_Ventes_ODS (8 tables au grain
               operationnel, sans cles de substitution sk_*, donnees integrees,
               typees, normalisees ASCII et post-R01..R10).
*/

SET NOCOUNT ON;
SET XACT_ABORT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;

-- 1. Creation de la base Gr02_Ventes_ODS si absente
IF DB_ID(N'Gr02_Ventes_ODS') IS NULL
BEGIN
    CREATE DATABASE Gr02_Ventes_ODS;
    PRINT N'[INFO] Base Gr02_Ventes_ODS creee.';
END
ELSE
BEGIN
    PRINT N'[INFO] Base Gr02_Ventes_ODS deja existante.';
END
GO

USE Gr02_Ventes_ODS;
GO

-- 2. Garde-fou d'idempotence : refuse DROP/CREATE si une table contient des lignes
DECLARE @autoriser_reinit BIT = 0; -- Passer a 1 uniquement pour autoriser la reinitialisation

IF (
    SELECT COALESCE(SUM(p.rows), 0)
    FROM sys.partitions p
    INNER JOIN sys.tables t ON t.object_id = p.object_id
    WHERE t.schema_id = SCHEMA_ID(N'dbo')
      AND t.name IN (
          N'ods_Zone',
          N'ods_Categorie',
          N'ods_Magasin',
          N'ods_Produit',
          N'ods_Client',
          N'ods_Ticket',
          N'ods_LigneVente',
          N'ods_Applications_Promo'
      )
      AND p.index_id IN (0, 1)
) > 0
AND @autoriser_reinit = 0
BEGIN
    THROW 50003, N'[GARDE-FOU] Une table de Gr02_Ventes_ODS contient deja des lignes. Passez @autoriser_reinit = 1 pour autoriser DROP/CREATE.', 1;
END;

DROP TABLE IF EXISTS dbo.ods_Applications_Promo;
DROP TABLE IF EXISTS dbo.ods_LigneVente;
DROP TABLE IF EXISTS dbo.ods_Ticket;
DROP TABLE IF EXISTS dbo.ods_Produit;
DROP TABLE IF EXISTS dbo.ods_Magasin;
DROP TABLE IF EXISTS dbo.ods_Client;
DROP TABLE IF EXISTS dbo.ods_Categorie;
DROP TABLE IF EXISTS dbo.ods_Zone;
GO

-- 3. Tables operationnelles integrees (grain OLTP, sans cles de substitution)

CREATE TABLE dbo.ods_Zone (
    id_zone_oltp INT           NOT NULL,
    code_zone    VARCHAR(20)   NOT NULL,
    libelle_zone NVARCHAR(100) NOT NULL,
    lot_etl_id   VARCHAR(40)   NOT NULL,
    date_maj_ods DATETIME2(0)  NOT NULL CONSTRAINT DF_ods_Zone_DateMaj DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT PK_ods_Zone PRIMARY KEY CLUSTERED (id_zone_oltp),
    CONSTRAINT UQ_ods_Zone_Code UNIQUE (code_zone)
);
GO

CREATE TABLE dbo.ods_Categorie (
    id_categorie_oltp INT           NOT NULL,
    code_categorie    VARCHAR(20)   NOT NULL,
    libelle_categorie NVARCHAR(100) NOT NULL,
    lot_etl_id        VARCHAR(40)   NOT NULL,
    date_maj_ods      DATETIME2(0)  NOT NULL CONSTRAINT DF_ods_Categorie_DateMaj DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT PK_ods_Categorie PRIMARY KEY CLUSTERED (id_categorie_oltp),
    CONSTRAINT UQ_ods_Categorie_Code UNIQUE (code_categorie)
);
GO

CREATE TABLE dbo.ods_Client (
    id_client_oltp   INT          NOT NULL,
    code_client      VARCHAR(20)  NOT NULL,
    date_inscription DATE         NOT NULL,
    lot_etl_id       VARCHAR(40)  NOT NULL,
    date_maj_ods     DATETIME2(0) NOT NULL CONSTRAINT DF_ods_Client_DateMaj DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT PK_ods_Client PRIMARY KEY CLUSTERED (id_client_oltp),
    CONSTRAINT UQ_ods_Client_Code UNIQUE (code_client)
);
GO

CREATE TABLE dbo.ods_Magasin (
    id_magasin_oltp INT           NOT NULL,
    code_magasin    VARCHAR(20)   NOT NULL,
    nom_magasin     NVARCHAR(120) NOT NULL,
    ville           NVARCHAR(80)  NOT NULL,
    surface_m2      INT           NOT NULL,
    date_ouverture  DATE          NOT NULL,
    id_zone_oltp    INT           NOT NULL,
    lot_etl_id      VARCHAR(40)   NOT NULL,
    date_maj_ods    DATETIME2(0)  NOT NULL CONSTRAINT DF_ods_Magasin_DateMaj DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT PK_ods_Magasin PRIMARY KEY CLUSTERED (id_magasin_oltp),
    CONSTRAINT UQ_ods_Magasin_Code UNIQUE (code_magasin),
    CONSTRAINT FK_ods_Magasin_Zone FOREIGN KEY (id_zone_oltp)
        REFERENCES dbo.ods_Zone (id_zone_oltp) ON DELETE NO ACTION,
    CONSTRAINT CK_ods_Magasin_Surface CHECK (surface_m2 > 0)
);
GO

CREATE TABLE dbo.ods_Produit (
    id_produit_oltp   INT           NOT NULL,
    code_produit      VARCHAR(20)   NOT NULL,
    libelle_produit   NVARCHAR(150) NOT NULL,
    prix_catalogue    DECIMAL(10,2) NOT NULL,
    actif             BIT           NOT NULL,
    id_categorie_oltp INT           NOT NULL,
    lot_etl_id        VARCHAR(40)   NOT NULL,
    date_maj_ods      DATETIME2(0)  NOT NULL CONSTRAINT DF_ods_Produit_DateMaj DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT PK_ods_Produit PRIMARY KEY CLUSTERED (id_produit_oltp),
    CONSTRAINT UQ_ods_Produit_Code UNIQUE (code_produit),
    CONSTRAINT FK_ods_Produit_Categorie FOREIGN KEY (id_categorie_oltp)
        REFERENCES dbo.ods_Categorie (id_categorie_oltp) ON DELETE NO ACTION,
    CONSTRAINT CK_ods_Produit_Prix CHECK (prix_catalogue > 0)
);
GO

CREATE TABLE dbo.ods_Ticket (
    id_ticket_oltp    INT          NOT NULL,
    numero_ticket     VARCHAR(30)  NOT NULL,
    date_heure_ticket DATETIME2(0) NOT NULL,
    date_ticket       AS CAST(date_heure_ticket AS DATE) PERSISTED,
    mode_paiement     NVARCHAR(30) NOT NULL,
    id_magasin_oltp   INT          NOT NULL,
    id_client_oltp    INT          NULL,
    lot_etl_id        VARCHAR(40)  NOT NULL,
    date_maj_ods      DATETIME2(0) NOT NULL CONSTRAINT DF_ods_Ticket_DateMaj DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT PK_ods_Ticket PRIMARY KEY CLUSTERED (id_ticket_oltp),
    CONSTRAINT UQ_ods_Ticket_Numero UNIQUE (numero_ticket),
    CONSTRAINT FK_ods_Ticket_Magasin FOREIGN KEY (id_magasin_oltp)
        REFERENCES dbo.ods_Magasin (id_magasin_oltp) ON DELETE NO ACTION,
    CONSTRAINT FK_ods_Ticket_Client FOREIGN KEY (id_client_oltp)
        REFERENCES dbo.ods_Client (id_client_oltp) ON DELETE NO ACTION,
    CONSTRAINT CK_ods_Ticket_ModePaiement CHECK (
        mode_paiement IN (N'Especes', N'Carte bancaire', N'Paiement mobile')
    ),
    CONSTRAINT CK_ods_Ticket_Periode CHECK (
        date_heure_ticket >= '2026-01-01 00:00:00'
        AND date_heure_ticket < '2026-07-01 00:00:00'
    )
);
GO

CREATE TABLE dbo.ods_LigneVente (
    id_ligne_oltp          INT           NOT NULL,
    id_ticket_oltp         INT           NOT NULL,
    id_produit_oltp        INT           NOT NULL,
    quantite               INT           NOT NULL,
    prix_unitaire_applique DECIMAL(10,2) NOT NULL,
    montant_ligne_ttc      AS CAST(quantite * prix_unitaire_applique AS DECIMAL(12,2)) PERSISTED,
    lot_etl_id             VARCHAR(40)   NOT NULL,
    date_maj_ods           DATETIME2(0)  NOT NULL CONSTRAINT DF_ods_LigneVente_DateMaj DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT PK_ods_LigneVente PRIMARY KEY CLUSTERED (id_ligne_oltp),
    CONSTRAINT FK_ods_LigneVente_Ticket FOREIGN KEY (id_ticket_oltp)
        REFERENCES dbo.ods_Ticket (id_ticket_oltp) ON DELETE NO ACTION,
    CONSTRAINT FK_ods_LigneVente_Produit FOREIGN KEY (id_produit_oltp)
        REFERENCES dbo.ods_Produit (id_produit_oltp) ON DELETE NO ACTION,
    CONSTRAINT CK_ods_LigneVente_Qte CHECK (quantite > 0),
    CONSTRAINT CK_ods_LigneVente_Prix CHECK (prix_unitaire_applique > 0)
);
GO

-- 4. Table integree des campagnes promotionnelles externes (apres R01..R10)

CREATE TABLE dbo.ods_Applications_Promo (
    ref_application    VARCHAR(20)   NOT NULL,
    num_ligne_csv      INT           NOT NULL,
    code_produit       VARCHAR(20)   NOT NULL,
    code_magasin       VARCHAR(20)   NOT NULL,
    date_application   DATE          NOT NULL,
    code_campagne      VARCHAR(20)   NOT NULL,
    type_promotion     NVARCHAR(50)  NOT NULL,
    remise_pct         DECIMAL(5,2)  NOT NULL,
    budget_da          DECIMAL(12,2) NOT NULL,
    statut_qualite_etl VARCHAR(20)   NOT NULL,
    lot_etl_id         VARCHAR(40)   NOT NULL,
    date_maj_ods       DATETIME2(0)  NOT NULL CONSTRAINT DF_ods_Promo_DateMaj DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT PK_ods_Applications_Promo PRIMARY KEY CLUSTERED (ref_application),
    CONSTRAINT FK_ods_Promo_Produit FOREIGN KEY (code_produit)
        REFERENCES dbo.ods_Produit (code_produit) ON DELETE NO ACTION,
    CONSTRAINT FK_ods_Promo_Magasin FOREIGN KEY (code_magasin)
        REFERENCES dbo.ods_Magasin (code_magasin) ON DELETE NO ACTION,
    CONSTRAINT CK_ods_Promo_Remise CHECK (remise_pct >= 0 AND remise_pct <= 100),
    CONSTRAINT CK_ods_Promo_Budget CHECK (budget_da >= 0),
    CONSTRAINT CK_ods_Promo_Periode CHECK (
        date_application >= '2026-01-01' AND date_application <= '2026-06-30'
    ),
    CONSTRAINT CK_ods_Promo_Statut CHECK (
        statut_qualite_etl IN ('VALIDE_BRUT', 'CORRIGEE_ETL')
    )
);
GO

-- 5. Index non-clustered pour jointures ODS -> DWH

CREATE NONCLUSTERED INDEX IX_ods_Ticket_DateMagCli
    ON dbo.ods_Ticket (date_ticket, id_magasin_oltp, id_client_oltp);

CREATE NONCLUSTERED INDEX IX_ods_LigneVente_TicketProduit
    ON dbo.ods_LigneVente (id_ticket_oltp, id_produit_oltp);

CREATE NONCLUSTERED INDEX IX_ods_Promo_DateProdMag
    ON dbo.ods_Applications_Promo (date_application, code_produit, code_magasin);
GO

PRINT N'[OK] Base Gr02_Ventes_ODS creee avec 8 tables integrees (sans sk_*) et 3 index non-clustered.';
GO

