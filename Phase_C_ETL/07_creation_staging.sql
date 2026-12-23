/*
   Script    : 07_creation_staging.sql
   Objectif  : Creation de la base Gr02_Ventes_Staging avec 3 zones :
               - Zone brute   (brut_*)   : copie fidele OLTP + CSV texte brut avec tracabilite
               - Zone propre  (propre_*) : donnees harmonisees et validees pretes pour le DWH
               - Zone rejets  (rejet_*, log_corrections, ref_regles_qualite)
               + Tables de journalisation (etl_runs, etl_details) et config (etl_config).
*/

SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET XACT_ABORT ON;

IF DB_ID(N'Gr02_Ventes_Staging') IS NULL
BEGIN
    CREATE DATABASE Gr02_Ventes_Staging COLLATE French_CI_AS;
    PRINT N'[INFO] Base Gr02_Ventes_Staging creee.';
END
ELSE
BEGIN
    PRINT N'[INFO] Base Gr02_Ventes_Staging deja existante.';
END;
ALTER DATABASE Gr02_Ventes_Staging SET RECOVERY SIMPLE;
GO

USE Gr02_Ventes_Staging;
GO

-- Suppression idempotente dans l'ordre inverse des dependances
DROP TABLE IF EXISTS dbo.etl_details;
DROP TABLE IF EXISTS dbo.etl_runs;
DROP TABLE IF EXISTS dbo.etl_config;
DROP TABLE IF EXISTS dbo.log_corrections;
DROP TABLE IF EXISTS dbo.rejet_anomalies;
DROP TABLE IF EXISTS dbo.ref_regles_qualite;

DROP TABLE IF EXISTS dbo.propre_campagnes_promo;
DROP TABLE IF EXISTS dbo.propre_LigneVente;
DROP TABLE IF EXISTS dbo.propre_Ticket;
DROP TABLE IF EXISTS dbo.propre_Produit;
DROP TABLE IF EXISTS dbo.propre_Magasin;
DROP TABLE IF EXISTS dbo.propre_Client;
DROP TABLE IF EXISTS dbo.propre_Categorie;
DROP TABLE IF EXISTS dbo.propre_Zone;

DROP TABLE IF EXISTS dbo.brut_csv_campagnes_promo;
DROP TABLE IF EXISTS dbo.brut_oltp_LigneVente;
DROP TABLE IF EXISTS dbo.brut_oltp_Ticket;
DROP TABLE IF EXISTS dbo.brut_oltp_Produit;
DROP TABLE IF EXISTS dbo.brut_oltp_Magasin;
DROP TABLE IF EXISTS dbo.brut_oltp_Client;
DROP TABLE IF EXISTS dbo.brut_oltp_Categorie;
DROP TABLE IF EXISTS dbo.brut_oltp_Zone;
GO

-- 1. TABLES DE JOURNALISATION ET CONFIGURATION

CREATE TABLE dbo.etl_runs (
    run_id         INT            IDENTITY(1,1) NOT NULL,
    date_debut     DATETIME2(0)   NOT NULL CONSTRAINT DF_etl_runs_debut DEFAULT (SYSUTCDATETIME()),
    date_fin       DATETIME2(0)   NULL,
    statut         VARCHAR(20)    NOT NULL CONSTRAINT DF_etl_runs_statut DEFAULT ('EN_COURS'),
    parametres     NVARCHAR(MAX)  NULL,
    message_erreur NVARCHAR(MAX)  NULL,
    CONSTRAINT PK_etl_runs PRIMARY KEY CLUSTERED (run_id),
    CONSTRAINT CK_etl_runs_statut CHECK (statut IN ('EN_COURS', 'SUCCES', 'ECHEC', 'ABANDONNE'))
);
GO

CREATE TABLE dbo.etl_details (
    detail_id          BIGINT        IDENTITY(1,1) NOT NULL,
    run_id             INT           NOT NULL,
    etape              NVARCHAR(80)  NOT NULL,
    table_cible        NVARCHAR(100) NOT NULL,
    operation          NVARCHAR(60)  NOT NULL,
    lignes_lues        INT           NOT NULL CONSTRAINT DF_etl_det_lues DEFAULT (0),
    lignes_chargees    INT           NOT NULL CONSTRAINT DF_etl_det_charg DEFAULT (0),
    lignes_corrigees   INT           NOT NULL CONSTRAINT DF_etl_det_corr DEFAULT (0),
    lignes_quarantaine INT           NOT NULL CONSTRAINT DF_etl_det_quar DEFAULT (0),
    lignes_rejetees    INT           NOT NULL CONSTRAINT DF_etl_det_rej DEFAULT (0),
    erreurs            INT           NOT NULL CONSTRAINT DF_etl_det_err DEFAULT (0),
    duree_ms           INT           NOT NULL CONSTRAINT DF_etl_det_dur DEFAULT (0),
    date_debut         DATETIME2(0)  NOT NULL CONSTRAINT DF_etl_det_debut DEFAULT (SYSUTCDATETIME()),
    date_fin           DATETIME2(0)  NULL,
    statut             VARCHAR(20)   NOT NULL CONSTRAINT DF_etl_det_statut DEFAULT ('SUCCES'),
    message            NVARCHAR(500) NULL,
    CONSTRAINT PK_etl_details PRIMARY KEY CLUSTERED (detail_id),
    CONSTRAINT FK_etl_details_run FOREIGN KEY (run_id) REFERENCES dbo.etl_runs (run_id),
    CONSTRAINT CK_etl_details_statut CHECK (statut IN ('EN_COURS', 'SUCCES', 'ECHEC'))
);
GO

CREATE TABLE dbo.etl_config (
    cle         VARCHAR(50)   NOT NULL,
    valeur      NVARCHAR(500) NOT NULL,
    description NVARCHAR(300) NULL,
    CONSTRAINT PK_etl_config PRIMARY KEY CLUSTERED (cle)
);
GO

INSERT INTO dbo.etl_config (cle, valeur, description)
VALUES (
    'FENETRE_PROMO_JOURS',
    N'2',
    N'Fenetre d''exposition promotionnelle [J, J+N] en jours (defaut N=2 soit [J, J+2])'
);
GO

-- 2. ZONE BRUTE (brut_*) : copie fidele sans aucune correction + tracabilite

CREATE TABLE dbo.brut_oltp_Zone (
    id_brut         BIGINT        IDENTITY(1,1) NOT NULL,
    source_nom      NVARCHAR(100) NOT NULL,
    date_chargement DATETIME2(0)  NOT NULL CONSTRAINT DF_brut_Zone_dt DEFAULT (SYSUTCDATETIME()),
    num_ligne       BIGINT        NOT NULL,
    run_id          INT           NOT NULL,
    id_zone         INT           NULL,
    code_zone       VARCHAR(10)   NULL,
    libelle_zone    NVARCHAR(60)  NULL,
    CONSTRAINT PK_brut_oltp_Zone PRIMARY KEY CLUSTERED (id_brut)
);

CREATE TABLE dbo.brut_oltp_Categorie (
    id_brut           BIGINT        IDENTITY(1,1) NOT NULL,
    source_nom        NVARCHAR(100) NOT NULL,
    date_chargement   DATETIME2(0)  NOT NULL CONSTRAINT DF_brut_Cat_dt DEFAULT (SYSUTCDATETIME()),
    num_ligne         BIGINT        NOT NULL,
    run_id            INT           NOT NULL,
    id_categorie      INT           NULL,
    code_categorie    VARCHAR(10)   NULL,
    libelle_categorie NVARCHAR(80)  NULL,
    CONSTRAINT PK_brut_oltp_Categorie PRIMARY KEY CLUSTERED (id_brut)
);

CREATE TABLE dbo.brut_oltp_Client (
    id_brut          BIGINT        IDENTITY(1,1) NOT NULL,
    source_nom       NVARCHAR(100) NOT NULL,
    date_chargement  DATETIME2(0)  NOT NULL CONSTRAINT DF_brut_Cli_dt DEFAULT (SYSUTCDATETIME()),
    num_ligne        BIGINT        NOT NULL,
    run_id           INT           NOT NULL,
    id_client        INT           NULL,
    code_client      VARCHAR(15)   NULL,
    date_inscription DATE          NULL,
    CONSTRAINT PK_brut_oltp_Client PRIMARY KEY CLUSTERED (id_brut)
);

CREATE TABLE dbo.brut_oltp_Magasin (
    id_brut         BIGINT        IDENTITY(1,1) NOT NULL,
    source_nom      NVARCHAR(100) NOT NULL,
    date_chargement DATETIME2(0)  NOT NULL CONSTRAINT DF_brut_Mag_dt DEFAULT (SYSUTCDATETIME()),
    num_ligne       BIGINT        NOT NULL,
    run_id          INT           NOT NULL,
    id_magasin      INT           NULL,
    code_magasin    VARCHAR(10)   NULL,
    nom_magasin     NVARCHAR(100) NULL,
    ville           NVARCHAR(60)  NULL,
    surface_m2      INT           NULL,
    date_ouverture  DATE          NULL,
    id_zone         INT           NULL,
    CONSTRAINT PK_brut_oltp_Magasin PRIMARY KEY CLUSTERED (id_brut)
);

CREATE TABLE dbo.brut_oltp_Produit (
    id_brut         BIGINT        IDENTITY(1,1) NOT NULL,
    source_nom      NVARCHAR(100) NOT NULL,
    date_chargement DATETIME2(0)  NOT NULL CONSTRAINT DF_brut_Prod_dt DEFAULT (SYSUTCDATETIME()),
    num_ligne       BIGINT        NOT NULL,
    run_id          INT           NOT NULL,
    id_produit      INT           NULL,
    code_produit    VARCHAR(10)   NULL,
    libelle_produit NVARCHAR(120) NULL,
    prix_catalogue  DECIMAL(10,2) NULL,
    actif           BIT           NULL,
    id_categorie    INT           NULL,
    CONSTRAINT PK_brut_oltp_Produit PRIMARY KEY CLUSTERED (id_brut)
);

CREATE TABLE dbo.brut_oltp_Ticket (
    id_brut           BIGINT        IDENTITY(1,1) NOT NULL,
    source_nom        NVARCHAR(100) NOT NULL,
    date_chargement   DATETIME2(0)  NOT NULL CONSTRAINT DF_brut_Tkt_dt DEFAULT (SYSUTCDATETIME()),
    num_ligne         BIGINT        NOT NULL,
    run_id            INT           NOT NULL,
    id_ticket         INT           NULL,
    numero_ticket     VARCHAR(20)   NULL,
    date_heure_ticket DATETIME2(0)  NULL,
    mode_paiement     NVARCHAR(30)  NULL,
    id_magasin        INT           NULL,
    id_client         INT           NULL,
    CONSTRAINT PK_brut_oltp_Ticket PRIMARY KEY CLUSTERED (id_brut)
);

CREATE TABLE dbo.brut_oltp_LigneVente (
    id_brut                BIGINT        IDENTITY(1,1) NOT NULL,
    source_nom             NVARCHAR(100) NOT NULL,
    date_chargement        DATETIME2(0)  NOT NULL CONSTRAINT DF_brut_LV_dt DEFAULT (SYSUTCDATETIME()),
    num_ligne              BIGINT        NOT NULL,
    run_id                 INT           NOT NULL,
    id_ligne               INT           NULL,
    id_ticket              INT           NULL,
    id_produit             INT           NULL,
    quantite               INT           NULL,
    prix_unitaire_applique DECIMAL(10,2) NULL,
    CONSTRAINT PK_brut_oltp_LigneVente PRIMARY KEY CLUSTERED (id_brut)
);

-- Table CSV brute : toutes les colonnes en NVARCHAR, aucune correction
CREATE TABLE dbo.brut_csv_campagnes_promo (
    id_brut          BIGINT        IDENTITY(1,1) NOT NULL,
    fichier_source   NVARCHAR(260) NOT NULL,
    date_chargement  DATETIME2(0)  NOT NULL CONSTRAINT DF_brut_CSV_dt DEFAULT (SYSUTCDATETIME()),
    num_ligne        INT           NOT NULL,
    run_id           INT           NOT NULL,
    ref_application  NVARCHAR(100) NULL,
    code_produit     NVARCHAR(100) NULL,
    code_magasin     NVARCHAR(100) NULL,
    date_application NVARCHAR(100) NULL,
    code_campagne    NVARCHAR(100) NULL,
    type_promotion   NVARCHAR(100) NULL,
    remise_pct       NVARCHAR(100) NULL,
    budget_da        NVARCHAR(100) NULL,
    CONSTRAINT PK_brut_csv_campagnes_promo PRIMARY KEY CLUSTERED (id_brut)
);
GO

-- 3. ZONE PROPRE (propre_*) : donnees harmonisees et validees

CREATE TABLE dbo.propre_Zone (
    id_zone      INT          NOT NULL,
    code_zone    VARCHAR(10)  NOT NULL,
    libelle_zone NVARCHAR(60) NOT NULL,
    run_id       INT          NOT NULL,
    CONSTRAINT PK_propre_Zone PRIMARY KEY CLUSTERED (id_zone)
);

CREATE TABLE dbo.propre_Categorie (
    id_categorie      INT          NOT NULL,
    code_categorie    VARCHAR(10)  NOT NULL,
    libelle_categorie NVARCHAR(80) NOT NULL,
    run_id            INT          NOT NULL,
    CONSTRAINT PK_propre_Categorie PRIMARY KEY CLUSTERED (id_categorie)
);

CREATE TABLE dbo.propre_Client (
    id_client        INT         NOT NULL,
    code_client      VARCHAR(15) NOT NULL,
    date_inscription DATE        NOT NULL,
    run_id           INT         NOT NULL,
    CONSTRAINT PK_propre_Client PRIMARY KEY CLUSTERED (id_client)
);

CREATE TABLE dbo.propre_Magasin (
    id_magasin     INT           NOT NULL,
    code_magasin   VARCHAR(10)   NOT NULL,
    nom_magasin    NVARCHAR(100) NOT NULL,
    ville          NVARCHAR(60)  NOT NULL,
    surface_m2     INT           NOT NULL,
    date_ouverture DATE          NOT NULL,
    id_zone        INT           NOT NULL,
    run_id         INT           NOT NULL,
    CONSTRAINT PK_propre_Magasin PRIMARY KEY CLUSTERED (id_magasin)
);

CREATE TABLE dbo.propre_Produit (
    id_produit      INT           NOT NULL,
    code_produit    VARCHAR(10)   NOT NULL,
    libelle_produit NVARCHAR(120) NOT NULL,
    prix_catalogue  DECIMAL(10,2) NOT NULL,
    actif           BIT           NOT NULL,
    id_categorie    INT           NOT NULL,
    run_id          INT           NOT NULL,
    CONSTRAINT PK_propre_Produit PRIMARY KEY CLUSTERED (id_produit)
);

CREATE TABLE dbo.propre_Ticket (
    id_ticket         INT          NOT NULL,
    numero_ticket     VARCHAR(20)  NOT NULL,
    date_heure_ticket DATETIME2(0) NOT NULL,
    mode_paiement     NVARCHAR(30) NOT NULL,
    id_magasin        INT          NOT NULL,
    id_client         INT          NULL,
    run_id            INT          NOT NULL,
    CONSTRAINT PK_propre_Ticket PRIMARY KEY CLUSTERED (id_ticket)
);

CREATE TABLE dbo.propre_LigneVente (
    id_ligne               INT           NOT NULL,
    id_ticket              INT           NOT NULL,
    id_produit             INT           NOT NULL,
    quantite               INT           NOT NULL,
    prix_unitaire_applique DECIMAL(10,2) NOT NULL,
    run_id                 INT           NOT NULL,
    CONSTRAINT PK_propre_LigneVente PRIMARY KEY CLUSTERED (id_ligne)
);

CREATE TABLE dbo.propre_campagnes_promo (
    ref_application    VARCHAR(20)   NOT NULL,
    code_produit       VARCHAR(10)   NOT NULL,
    code_magasin       VARCHAR(10)   NOT NULL,
    date_application   DATE          NOT NULL,
    code_campagne      VARCHAR(20)   NOT NULL,
    type_promotion     NVARCHAR(40)  NOT NULL,
    remise_pct         DECIMAL(5,2)  NOT NULL,
    budget_da          DECIMAL(12,2) NOT NULL,
    statut_qualite_etl VARCHAR(20)   NOT NULL,
    num_ligne          INT           NOT NULL,
    run_id             INT           NOT NULL,
    CONSTRAINT PK_propre_campagnes_promo PRIMARY KEY CLUSTERED (ref_application),
    CONSTRAINT CK_propre_promo_statut CHECK (statut_qualite_etl IN ('VALIDE_BRUT', 'CORRIGEE_ETL'))
);
GO

-- 4. ZONE REJETS, CORRECTIONS ET REFERENTIEL DES REGLES

CREATE TABLE dbo.ref_regles_qualite (
    code_regle    VARCHAR(10)   NOT NULL,
    source_cible  VARCHAR(30)   NOT NULL,
    action        VARCHAR(20)   NOT NULL,
    description   NVARCHAR(250) NOT NULL,
    justification NVARCHAR(400) NOT NULL,
    CONSTRAINT PK_ref_regles_qualite PRIMARY KEY CLUSTERED (code_regle),
    CONSTRAINT CK_ref_regles_action CHECK (action IN ('CORRIGER', 'QUARANTAINE', 'REJETER'))
);

CREATE TABLE dbo.rejet_anomalies (
    anomalie_id        BIGINT        IDENTITY(1,1) NOT NULL,
    run_id             INT           NOT NULL,
    source_nom         NVARCHAR(60)  NOT NULL,
    num_ligne          INT           NULL,
    code_regle         VARCHAR(10)   NOT NULL,
    action             VARCHAR(20)   NOT NULL,
    motif              NVARCHAR(300) NOT NULL,
    cle_metier         NVARCHAR(100) NULL,
    ligne_source_brute NVARCHAR(MAX) NULL,
    date_rejet         DATETIME2(0)  NOT NULL CONSTRAINT DF_rejet_dt DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT PK_rejet_anomalies PRIMARY KEY CLUSTERED (anomalie_id),
    CONSTRAINT CK_rejet_action CHECK (action IN ('QUARANTAINE', 'REJETER'))
);

CREATE TABLE dbo.log_corrections (
    correction_id    BIGINT        IDENTITY(1,1) NOT NULL,
    run_id           INT           NOT NULL,
    source_nom       NVARCHAR(60)  NOT NULL,
    num_ligne        INT           NULL,
    code_regle       VARCHAR(10)   NOT NULL,
    cle_metier       NVARCHAR(100) NULL,
    colonne_corrigee NVARCHAR(100) NOT NULL,
    valeur_origine   NVARCHAR(500) NULL,
    valeur_corrigee  NVARCHAR(500) NULL,
    date_correction  DATETIME2(0)  NOT NULL CONSTRAINT DF_log_corr_dt DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT PK_log_corrections PRIMARY KEY CLUSTERED (correction_id)
);
GO

-- Peuplement de la table de reference des regles de qualite (R01..R12)
INSERT INTO dbo.ref_regles_qualite (code_regle, source_cible, action, description, justification)
VALUES
    ('R01', 'CSV_PROMO', 'QUARANTAINE', N'Doublon sur la cle metier Ref_Application (ex: PRO-022)', N'Sans regle d''arbitrage metier, aucune des deux lignes ne peut etre choisie arbitrairement sans fausser les budgets.'),
    ('R02', 'CSV_PROMO', 'REJETER',     N'Code_Produit inexistant dans le referentiel Produit (ex: PRD-999)', N'Un produit inconnu viole l''integrite referentielle du DWH et ne peut pas etre rattache a une vente.'),
    ('R03', 'CSV_PROMO', 'REJETER',     N'Code_Magasin manquant ou inexistant dans le referentiel Magasin (ex: MAG-999)', N'Un magasin inconnu ou vide ne permet aucun rapprochement geographique.'),
    ('R04', 'CSV_PROMO', 'CORRIGER',    N'Casse minuscule ou espaces parasites sur code metier (ex: '' prd-042 '')', N'Normalisation deterministe UPPER(LTRIM(RTRIM())) sans perte d''information metier (DC-03).'),
    ('R05', 'CSV_PROMO', 'REJETER',     N'Date calendaire invalide ou hors periode S1 2026 (ex: 31/02/2026)', N'Une date impossible n''existe pas dans Dim_Date (janvier-juin 2026).'),
    ('R06', 'CSV_PROMO', 'CORRIGER',    N'Format de date non ISO mais non ambigu (YYYY/MM/DD ou JJ-MM-AAAA avec JJ > 12)', N'Conversion deterministe vers DATE ISO (YYYY-MM-DD) lorsque le jour depasse 12 (DC-30).'),
    ('R07', 'CSV_PROMO', 'QUARANTAINE', N'Code_Campagne manquant ou vide', N'Une application sans campagne identifiable fausserait l''analyse par campagne marketing (DC-26/DC-30).'),
    ('R08', 'CSV_PROMO', 'QUARANTAINE', N'Budget_DA manquant, vide ou non numerique', N'Un budget absent ne permet pas de calculer le cout d''acquisition ni le ROI marketing.'),
    ('R09', 'CSV_PROMO', 'REJETER',     N'Remise_Pct invalide, negative ou hors bornes [0 ; 100] (ex: -5, 1 200,50)', N'Une remise hors [0;100] viole la contrainte CHECK CK_FaitPromo_RemisePct du DWH.'),
    ('R10', 'CSV_PROMO', 'QUARANTAINE', N'Date ambigue JJ/MM/AAAA vs MM/JJ/AAAA (ex: 04/05/2026)', N'Impossible de trancher entre 4 mai et 5 avril sans source externe ; mise en quarantaine (DC-30/DC-31).'),
    ('R11', 'OLTP',      'REJETER',     N'Integrite, bornes numeriques (>0) et fenetre temporelle S1 2026 sur donnees OLTP', N'Toute anomalie structurelle OLTP (FK orpheline, quantite/prix <= 0, date hors S1 2026) doit etre isolee.'),
    ('R12', 'OLTP_CSV',  'CORRIGER',    N'Normalisation ASCII des libelles et modes de paiement (ex: ''Especes'', ''Fidelite'')', N'Garantit la compatibilite stricte avec CK_FaitVentes_ModePaiement et la collation ASCII du DWH (DC-34).');
GO

-- Index utiles sur staging
CREATE NONCLUSTERED INDEX IX_brut_LV_ticket ON dbo.brut_oltp_LigneVente (id_ticket);
CREATE NONCLUSTERED INDEX IX_brut_Tkt_date  ON dbo.brut_oltp_Ticket (date_heure_ticket);
CREATE NONCLUSTERED INDEX IX_rejet_run      ON dbo.rejet_anomalies (run_id, code_regle);
CREATE NONCLUSTERED INDEX IX_corr_run       ON dbo.log_corrections (run_id, code_regle);
CREATE NONCLUSTERED INDEX IX_etl_det_run    ON dbo.etl_details (run_id);
GO

PRINT N'[OK] Base Gr02_Ventes_Staging et ses 3 zones creees avec succes.';
GO
