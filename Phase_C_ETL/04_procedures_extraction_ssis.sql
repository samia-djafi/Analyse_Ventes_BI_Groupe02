/* ============================================================================
   Projet BI 02 -- Analyse des ventes et du comportement d'achat (UMMTO 4e Ing IA)
   Script    : 06_procedures_extraction_ssis.sql (Option B - ODS + SSIS)
   Objectif  : Procedures dans Gr02_Ventes_Staging pour l'extraction brute
               OLTP -> Staging (aucune transformation ni TRIM) et la
               journalisation hors transaction dans etl_journal.
   Encodage  : ASCII strict sans accent (DC-34)
   ============================================================================ */

USE Gr02_Ventes_Staging;
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

CREATE OR ALTER PROCEDURE dbo.usp_Journaliser_ETL_SSIS
    @lot_etl_id      VARCHAR(40),
    @etape           VARCHAR(40),
    @operation       NVARCHAR(150),
    @source_ou_cible NVARCHAR(100),
    @nb_lus          INT,
    @nb_charges      INT,
    @nb_rejetes      INT = 0,
    @nb_quarantaine  INT = 0,
    @duree_ms        INT = 0,
    @version_regles  VARCHAR(30) = 'v1.0-SSIS',
    @statut          VARCHAR(10) = 'OK',
    @message_erreur  NVARCHAR(1000) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO dbo.etl_journal (
        lot_etl_id, etape, operation, source_ou_cible,
        nb_lus, nb_charges, nb_rejetes, nb_quarantaine,
        duree_ms, version_regles, statut, message_erreur, horodatage_debut
    )
    VALUES (
        @lot_etl_id, @etape, @operation, @source_ou_cible,
        @nb_lus, @nb_charges, @nb_rejetes, @nb_quarantaine,
        @duree_ms, @version_regles, @statut, @message_erreur, SYSUTCDATETIME()
    );
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_Extraire_OLTP_Vers_Staging_SSIS
    @lot_etl_id VARCHAR(40),
    @base_oltp  SYSNAME = N'Gr02_Ventes_OLTP'
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF DB_ID(@base_oltp) IS NULL
        THROW 50010, N'Base OLTP source introuvable.', 1;

    DECLARE @q_base NVARCHAR(200) = QUOTENAME(@base_oltp);
    DECLARE @sql NVARCHAR(MAX);
    DECLARE @t0 DATETIME2(3);
    DECLARE @duree_ms INT;
    DECLARE @nb_lus INT;
    DECLARE @nb_charges INT;

    -- 1. Zone
    SET @t0 = SYSUTCDATETIME();
    SET @sql = N'
        INSERT INTO dbo.stg_oltp_Zone (lot_etl_id, id_zone, code_zone, libelle_zone)
        SELECT @lot, CAST(id_zone AS NVARCHAR(50)), CAST(code_zone AS NVARCHAR(50)), libelle_zone
        FROM ' + @q_base + N'.dbo.Zone;';
    EXEC sp_executesql @sql, N'@lot VARCHAR(40)', @lot = @lot_etl_id;
    SET @nb_charges = @@ROWCOUNT;
    SET @nb_lus = @nb_charges;
    SET @duree_ms = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    EXEC dbo.usp_Journaliser_ETL_SSIS @lot_etl_id, 'S3_EXTRACT_OLTP', N'Extraction brute OLTP -> stg_oltp_Zone', N'stg_oltp_Zone', @nb_lus, @nb_charges, 0, 0, @duree_ms;

    -- 2. Categorie
    SET @t0 = SYSUTCDATETIME();
    SET @sql = N'
        INSERT INTO dbo.stg_oltp_Categorie (lot_etl_id, id_categorie, code_categorie, libelle_categorie)
        SELECT @lot, CAST(id_categorie AS NVARCHAR(50)), CAST(code_categorie AS NVARCHAR(50)), libelle_categorie
        FROM ' + @q_base + N'.dbo.Categorie;';
    EXEC sp_executesql @sql, N'@lot VARCHAR(40)', @lot = @lot_etl_id;
    SET @nb_charges = @@ROWCOUNT;
    SET @nb_lus = @nb_charges;
    SET @duree_ms = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    EXEC dbo.usp_Journaliser_ETL_SSIS @lot_etl_id, 'S3_EXTRACT_OLTP', N'Extraction brute OLTP -> stg_oltp_Categorie', N'stg_oltp_Categorie', @nb_lus, @nb_charges, 0, 0, @duree_ms;

    -- 3. Client
    SET @t0 = SYSUTCDATETIME();
    SET @sql = N'
        INSERT INTO dbo.stg_oltp_Client (lot_etl_id, id_client, code_client, date_inscription)
        SELECT @lot, CAST(id_client AS NVARCHAR(50)), CAST(code_client AS NVARCHAR(50)), CONVERT(NVARCHAR(50), date_inscription, 23)
        FROM ' + @q_base + N'.dbo.Client;';
    EXEC sp_executesql @sql, N'@lot VARCHAR(40)', @lot = @lot_etl_id;
    SET @nb_charges = @@ROWCOUNT;
    SET @nb_lus = @nb_charges;
    SET @duree_ms = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    EXEC dbo.usp_Journaliser_ETL_SSIS @lot_etl_id, 'S3_EXTRACT_OLTP', N'Extraction brute OLTP -> stg_oltp_Client', N'stg_oltp_Client', @nb_lus, @nb_charges, 0, 0, @duree_ms;

    -- 4. Magasin
    SET @t0 = SYSUTCDATETIME();
    SET @sql = N'
        INSERT INTO dbo.stg_oltp_Magasin (lot_etl_id, id_magasin, code_magasin, nom_magasin, ville, surface_m2, date_ouverture, id_zone)
        SELECT @lot, CAST(id_magasin AS NVARCHAR(50)), CAST(code_magasin AS NVARCHAR(50)), nom_magasin, ville,
               CAST(surface_m2 AS NVARCHAR(50)), CONVERT(NVARCHAR(50), date_ouverture, 23), CAST(id_zone AS NVARCHAR(50))
        FROM ' + @q_base + N'.dbo.Magasin;';
    EXEC sp_executesql @sql, N'@lot VARCHAR(40)', @lot = @lot_etl_id;
    SET @nb_charges = @@ROWCOUNT;
    SET @nb_lus = @nb_charges;
    SET @duree_ms = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    EXEC dbo.usp_Journaliser_ETL_SSIS @lot_etl_id, 'S3_EXTRACT_OLTP', N'Extraction brute OLTP -> stg_oltp_Magasin', N'stg_oltp_Magasin', @nb_lus, @nb_charges, 0, 0, @duree_ms;

    -- 5. Produit
    SET @t0 = SYSUTCDATETIME();
    SET @sql = N'
        INSERT INTO dbo.stg_oltp_Produit (lot_etl_id, id_produit, code_produit, libelle_produit, prix_catalogue, actif, id_categorie)
        SELECT @lot, CAST(id_produit AS NVARCHAR(50)), CAST(code_produit AS NVARCHAR(50)), libelle_produit,
               CAST(prix_catalogue AS NVARCHAR(50)), CAST(actif AS NVARCHAR(20)), CAST(id_categorie AS NVARCHAR(50))
        FROM ' + @q_base + N'.dbo.Produit;';
    EXEC sp_executesql @sql, N'@lot VARCHAR(40)', @lot = @lot_etl_id;
    SET @nb_charges = @@ROWCOUNT;
    SET @nb_lus = @nb_charges;
    SET @duree_ms = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    EXEC dbo.usp_Journaliser_ETL_SSIS @lot_etl_id, 'S3_EXTRACT_OLTP', N'Extraction brute OLTP -> stg_oltp_Produit', N'stg_oltp_Produit', @nb_lus, @nb_charges, 0, 0, @duree_ms;

    -- 6. Ticket
    SET @t0 = SYSUTCDATETIME();
    SET @sql = N'
        INSERT INTO dbo.stg_oltp_Ticket (lot_etl_id, id_ticket, numero_ticket, date_heure_ticket, mode_paiement, id_magasin, id_client)
        SELECT @lot, CAST(id_ticket AS NVARCHAR(50)), CAST(numero_ticket AS NVARCHAR(50)),
               CONVERT(NVARCHAR(50), date_heure_ticket, 120), mode_paiement,
               CAST(id_magasin AS NVARCHAR(50)), CAST(id_client AS NVARCHAR(50))
        FROM ' + @q_base + N'.dbo.Ticket;';
    EXEC sp_executesql @sql, N'@lot VARCHAR(40)', @lot = @lot_etl_id;
    SET @nb_charges = @@ROWCOUNT;
    SET @nb_lus = @nb_charges;
    SET @duree_ms = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    EXEC dbo.usp_Journaliser_ETL_SSIS @lot_etl_id, 'S3_EXTRACT_OLTP', N'Extraction brute OLTP -> stg_oltp_Ticket', N'stg_oltp_Ticket', @nb_lus, @nb_charges, 0, 0, @duree_ms;

    -- 7. LigneVente
    SET @t0 = SYSUTCDATETIME();
    SET @sql = N'
        INSERT INTO dbo.stg_oltp_LigneVente (lot_etl_id, id_ligne, id_ticket, id_produit, quantite, prix_unitaire_applique)
        SELECT @lot, CAST(id_ligne AS NVARCHAR(50)), CAST(id_ticket AS NVARCHAR(50)), CAST(id_produit AS NVARCHAR(50)),
               CAST(quantite AS NVARCHAR(50)), CAST(prix_unitaire_applique AS NVARCHAR(50))
        FROM ' + @q_base + N'.dbo.LigneVente;';
    EXEC sp_executesql @sql, N'@lot VARCHAR(40)', @lot = @lot_etl_id;
    SET @nb_charges = @@ROWCOUNT;
    SET @nb_lus = @nb_charges;
    SET @duree_ms = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    EXEC dbo.usp_Journaliser_ETL_SSIS @lot_etl_id, 'S3_EXTRACT_OLTP', N'Extraction brute OLTP -> stg_oltp_LigneVente', N'stg_oltp_LigneVente', @nb_lus, @nb_charges, 0, 0, @duree_ms;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_Extraire_CSV_Vers_Staging_SSIS
    @lot_etl_id VARCHAR(40),
    @chemin_csv NVARCHAR(500)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @t0 DATETIME2(3) = SYSUTCDATETIME();
    CREATE TABLE #raw_csv (
        num_ligne_csv INT IDENTITY(2,1) NOT NULL,
        ligne         NVARCHAR(500) NULL
    );
    CREATE TABLE #raw_in (ligne NVARCHAR(500) NULL);

    DECLARE @sql NVARCHAR(MAX) = N'
        BULK INSERT #raw_in FROM ''' + REPLACE(@chemin_csv, N'''', N'''''') + N'''
        WITH (CODEPAGE = ''65001'', ROWTERMINATOR = ''0x0d0a'', FIRSTROW = 2, KEEPNULLS);';
    EXEC sp_executesql @sql;

    INSERT INTO #raw_csv (ligne) SELECT ligne FROM #raw_in;

    ;WITH Split AS (
        SELECT
            num_ligne_csv,
            ligne,
            CHARINDEX(N';', ligne) AS p1
        FROM #raw_csv
    ),
    S2 AS (
        SELECT num_ligne_csv, ligne, p1, CHARINDEX(N';', ligne, p1 + 1) AS p2 FROM Split
    ),
    S3 AS (
        SELECT num_ligne_csv, ligne, p1, p2, CHARINDEX(N';', ligne, p2 + 1) AS p3 FROM S2
    ),
    S4 AS (
        SELECT num_ligne_csv, ligne, p1, p2, p3, CHARINDEX(N';', ligne, p3 + 1) AS p4 FROM S3
    ),
    S5 AS (
        SELECT num_ligne_csv, ligne, p1, p2, p3, p4, CHARINDEX(N';', ligne, p4 + 1) AS p5 FROM S4
    ),
    S6 AS (
        SELECT num_ligne_csv, ligne, p1, p2, p3, p4, p5, CHARINDEX(N';', ligne, p5 + 1) AS p6 FROM S5
    ),
    S7 AS (
        SELECT num_ligne_csv, ligne, p1, p2, p3, p4, p5, p6, CHARINDEX(N';', ligne, p6 + 1) AS p7 FROM S6
    )
    INSERT INTO dbo.stg_csv_campagnes_promo (
        lot_etl_id, num_ligne_csv,
        Ref_Application, Code_Produit, Code_Magasin, Date_Application,
        Code_Campagne, Type_Promotion, Remise_Pct, Budget_DA
    )
    SELECT
        @lot_etl_id,
        num_ligne_csv,
        SUBSTRING(ligne, 1, p1 - 1),
        SUBSTRING(ligne, p1 + 1, p2 - p1 - 1),
        SUBSTRING(ligne, p2 + 1, p3 - p2 - 1),
        SUBSTRING(ligne, p3 + 1, p4 - p3 - 1),
        SUBSTRING(ligne, p4 + 1, p5 - p4 - 1),
        SUBSTRING(ligne, p5 + 1, p6 - p5 - 1),
        SUBSTRING(ligne, p6 + 1, p7 - p6 - 1),
        SUBSTRING(ligne, p7 + 1, LEN(ligne + N'|') - 1 - p7)
    FROM S7
    ORDER BY num_ligne_csv;

    DECLARE @cnt INT = @@ROWCOUNT;
    DECLARE @duree_ms INT = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    EXEC dbo.usp_Journaliser_ETL_SSIS
        @lot_etl_id,
        'S3_EXTRACT_CSV',
        N'Extraction brute CSV (utf-8-sig, num_ligne_csv=2..101)',
        N'stg_csv_campagnes_promo',
        @cnt, @cnt, 0, 0, @duree_ms;
END;
GO

PRINT N'[OK] Procedures usp_Journaliser_ETL_SSIS, usp_Extraire_OLTP_Vers_Staging_SSIS et usp_Extraire_CSV_Vers_Staging_SSIS deployees.';
GO

