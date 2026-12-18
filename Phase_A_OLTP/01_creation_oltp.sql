/* 
   Script    : 01_creation_oltp.sql
   Objectif  : Création de la base Gr02_Ventes_OLTP
*/

SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET DATEFORMAT ymd;

-- 1. Création de la base Gr02_Ventes_OLTP si elle n'existe pas
IF DB_ID(N'Gr02_Ventes_OLTP') IS NULL
BEGIN
    CREATE DATABASE Gr02_Ventes_OLTP COLLATE French_CI_AS;
    PRINT N'[INFO] Base Gr02_Ventes_OLTP créée.';
END
ELSE
BEGIN
    PRINT N'[INFO] Base Gr02_Ventes_OLTP déjà existante.';
END
GO

USE Gr02_Ventes_OLTP;
GO

-- 2. Suppression des tables dans l'ordre inverse des dépendances (FK)

DROP TABLE IF EXISTS dbo.LigneVente;
DROP TABLE IF EXISTS dbo.Ticket;
DROP TABLE IF EXISTS dbo.Produit;
DROP TABLE IF EXISTS dbo.Magasin;
DROP TABLE IF EXISTS dbo.Client;
DROP TABLE IF EXISTS dbo.Categorie;
DROP TABLE IF EXISTS dbo.Zone;
GO

-- 3. Création des tables de référence (sans FK sortante)

CREATE TABLE dbo.Zone (
    id_zone      INT           IDENTITY(1,1) NOT NULL,
    code_zone    VARCHAR(10)   NOT NULL,
    libelle_zone NVARCHAR(60)  NOT NULL,
    CONSTRAINT PK_Zone PRIMARY KEY CLUSTERED (id_zone),
    CONSTRAINT UQ_Zone_Code UNIQUE (code_zone)
);
GO

CREATE TABLE dbo.Categorie (
    id_categorie      INT           IDENTITY(1,1) NOT NULL,
    code_categorie    VARCHAR(10)   NOT NULL,
    libelle_categorie NVARCHAR(80)  NOT NULL,
    CONSTRAINT PK_Categorie PRIMARY KEY CLUSTERED (id_categorie),
    CONSTRAINT UQ_Categorie_Code UNIQUE (code_categorie)
);
GO

CREATE TABLE dbo.Client (
    id_client        INT         IDENTITY(1,1) NOT NULL,
    code_client      VARCHAR(15) NOT NULL,
    date_inscription DATE        NOT NULL,
    CONSTRAINT PK_Client PRIMARY KEY CLUSTERED (id_client),
    CONSTRAINT UQ_Client_Code UNIQUE (code_client)
);
GO

-- 4. Création des tables avec dépendances

CREATE TABLE dbo.Magasin (
    id_magasin     INT           IDENTITY(1,1) NOT NULL,
    code_magasin   VARCHAR(10)   NOT NULL,
    nom_magasin    NVARCHAR(100) NOT NULL,
    ville          NVARCHAR(60)  NOT NULL,
    surface_m2     INT           NOT NULL,
    date_ouverture DATE          NOT NULL,
    id_zone        INT           NOT NULL,
    CONSTRAINT PK_Magasin PRIMARY KEY CLUSTERED (id_magasin),
    CONSTRAINT UQ_Magasin_Code UNIQUE (code_magasin),
    CONSTRAINT FK_Magasin_Zone FOREIGN KEY (id_zone)
        REFERENCES dbo.Zone (id_zone) ON DELETE NO ACTION,
    CONSTRAINT CK_Magasin_Code_Plage CHECK (
        code_magasin LIKE 'MAG-[0-9][0-9][0-9]'
        AND code_magasin BETWEEN 'MAG-001' AND 'MAG-012'
    ),
    CONSTRAINT CK_Magasin_Surface CHECK (surface_m2 > 0)
);
GO

CREATE TABLE dbo.Produit (
    id_produit      INT            IDENTITY(1,1) NOT NULL,
    code_produit    VARCHAR(10)    NOT NULL,
    libelle_produit NVARCHAR(120)  NOT NULL,
    prix_catalogue  DECIMAL(10,2)  NOT NULL,
    actif           BIT            NOT NULL CONSTRAINT DF_Produit_Actif DEFAULT (1),
    id_categorie    INT            NOT NULL,
    CONSTRAINT PK_Produit PRIMARY KEY CLUSTERED (id_produit),
    CONSTRAINT UQ_Produit_Code UNIQUE (code_produit),
    CONSTRAINT FK_Produit_Categorie FOREIGN KEY (id_categorie)
        REFERENCES dbo.Categorie (id_categorie) ON DELETE NO ACTION,
    CONSTRAINT CK_Produit_Code_Plage CHECK (
        code_produit LIKE 'PRD-[0-9][0-9][0-9]'
        AND code_produit BETWEEN 'PRD-001' AND 'PRD-060'
    ),
    CONSTRAINT CK_Produit_PrixCatalogue CHECK (prix_catalogue > 0)
);
GO

CREATE TABLE dbo.Ticket (
    id_ticket         INT          IDENTITY(1,1) NOT NULL,
    numero_ticket     VARCHAR(20)  NOT NULL,
    date_heure_ticket DATETIME2(0) NOT NULL,
    mode_paiement     NVARCHAR(30) NOT NULL,
    id_magasin        INT          NOT NULL,
    id_client         INT          NULL, -- NULL autorisé (RG5 : ticket anonyme)
    CONSTRAINT PK_Ticket PRIMARY KEY CLUSTERED (id_ticket),
    CONSTRAINT UQ_Ticket_Numero UNIQUE (numero_ticket),
    CONSTRAINT FK_Ticket_Magasin FOREIGN KEY (id_magasin)
        REFERENCES dbo.Magasin (id_magasin) ON DELETE NO ACTION,
    CONSTRAINT FK_Ticket_Client FOREIGN KEY (id_client)
        REFERENCES dbo.Client (id_client) ON DELETE NO ACTION,
    CONSTRAINT CK_Ticket_Periode CHECK (
        date_heure_ticket >= '2026-01-01'
        AND date_heure_ticket < '2026-07-01'
    ),
    CONSTRAINT CK_Ticket_ModePaiement CHECK (
        mode_paiement IN (N'Espèces', N'Carte bancaire', N'Paiement mobile')
    )
);
GO

CREATE TABLE dbo.LigneVente (
    id_ligne               INT           IDENTITY(1,1) NOT NULL,
    id_ticket              INT           NOT NULL,
    id_produit             INT           NOT NULL,
    quantite               INT           NOT NULL,
    prix_unitaire_applique DECIMAL(10,2) NOT NULL,
    CONSTRAINT PK_LigneVente PRIMARY KEY CLUSTERED (id_ligne),
    CONSTRAINT UQ_LigneVente_Ticket_Produit UNIQUE (id_ticket, id_produit), -- RG6
    CONSTRAINT FK_LigneVente_Ticket FOREIGN KEY (id_ticket)
        REFERENCES dbo.Ticket (id_ticket) ON DELETE NO ACTION,
    CONSTRAINT FK_LigneVente_Produit FOREIGN KEY (id_produit)
        REFERENCES dbo.Produit (id_produit) ON DELETE NO ACTION,
    CONSTRAINT CK_LigneVente_Quantite CHECK (quantite >= 1),
    CONSTRAINT CK_LigneVente_PrixApplique CHECK (prix_unitaire_applique > 0)
);
GO

-- 5. Index non-clustered sur les clés étrangères et la date des tickets
CREATE NONCLUSTERED INDEX IX_Ticket_IdMagasin
    ON dbo.Ticket (id_magasin);

CREATE NONCLUSTERED INDEX IX_Ticket_IdClient
    ON dbo.Ticket (id_client)
    WHERE id_client IS NOT NULL;

CREATE NONCLUSTERED INDEX IX_Ticket_DateHeure
    ON dbo.Ticket (date_heure_ticket)
    INCLUDE (id_magasin, id_client);

CREATE NONCLUSTERED INDEX IX_LigneVente_IdTicket
    ON dbo.LigneVente (id_ticket);

CREATE NONCLUSTERED INDEX IX_LigneVente_IdProduit
    ON dbo.LigneVente (id_produit);
GO

-- 6. Requête de vérification structurelle
SELECT 'Tables' AS objet, COUNT(*) AS nb
FROM sys.tables WHERE is_ms_shipped = 0
UNION ALL
SELECT 'Clés étrangères', COUNT(*)
FROM sys.foreign_keys
UNION ALL
SELECT 'Contraintes CHECK', COUNT(*)
FROM sys.check_constraints
UNION ALL
SELECT 'Index non-clustered', COUNT(*)
FROM sys.indexes
WHERE object_id IN (SELECT object_id FROM sys.tables WHERE is_ms_shipped = 0)
  AND type_desc = 'NONCLUSTERED'
  AND is_unique_constraint = 0;

SELECT t.name AS table_name,
       COUNT(DISTINCT fk.object_id) AS nb_fk,
       COUNT(DISTINCT cc.object_id) AS nb_check
FROM sys.tables t
LEFT JOIN sys.foreign_keys fk ON fk.parent_object_id = t.object_id
LEFT JOIN sys.check_constraints cc ON cc.parent_object_id = t.object_id
WHERE t.is_ms_shipped = 0
GROUP BY t.name
ORDER BY t.name;
GO
