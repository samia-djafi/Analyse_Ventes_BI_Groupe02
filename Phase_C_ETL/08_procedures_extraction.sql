/*
   Script    : 08_procedures_extraction.sql
   Objectif  : Procedures stockees T-SQL pour la gestion des runs (etl_runs, etl_details)
               et l'extraction brute OLTP + CSV UTF-8 vers la zone brute (brut_*).
*/

USE Gr02_Ventes_Staging;
GO

SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

-- 1. Demarrage d'un run ETL
CREATE OR ALTER PROCEDURE dbo.usp_Start_Run
    @parametres NVARCHAR(MAX) = NULL,
    @run_id     INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO dbo.etl_runs (date_debut, statut, parametres)
    VALUES (SYSUTCDATETIME(), 'EN_COURS', @parametres);

    SET @run_id = SCOPE_IDENTITY();
END;
GO

-- 2. Cloture d'un run ETL
CREATE OR ALTER PROCEDURE dbo.usp_End_Run
    @run_id         INT,
    @statut         VARCHAR(20),
    @message_erreur NVARCHAR(MAX) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.etl_runs
    SET date_fin       = SYSUTCDATETIME(),
        statut         = @statut,
        message_erreur = @message_erreur
    WHERE run_id = @run_id;
END;
GO

-- 3. Journalisation d'une etape / table
CREATE OR ALTER PROCEDURE dbo.usp_Log_Detail
    @run_id             INT,
    @etape              NVARCHAR(80),
    @table_cible        NVARCHAR(100),
    @operation          NVARCHAR(60),
    @lignes_lues        INT = 0,
    @lignes_chargees    INT = 0,
    @lignes_corrigees   INT = 0,
    @lignes_quarantaine INT = 0,
    @lignes_rejetees    INT = 0,
    @erreurs            INT = 0,
    @duree_ms           INT = 0,
    @statut             VARCHAR(20) = 'SUCCES',
    @message            NVARCHAR(500) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO dbo.etl_details (
        run_id, etape, table_cible, operation,
        lignes_lues, lignes_chargees, lignes_corrigees,
        lignes_quarantaine, lignes_rejetees, erreurs,
        duree_ms, date_debut, date_fin, statut, message
    )
    VALUES (
        @run_id, @etape, @table_cible, @operation,
        @lignes_lues, @lignes_chargees, @lignes_corrigees,
        @lignes_quarantaine, @lignes_rejetees, @erreurs,
        @duree_ms, SYSUTCDATETIME(), SYSUTCDATETIME(), @statut, @message
    );
END;
GO

-- 4. Extraction brute OLTP -> brut_oltp_* (avec comparaison des comptages)
CREATE OR ALTER PROCEDURE dbo.usp_Extraire_OLTP_Vers_Brut
    @run_id    INT,
    @base_oltp SYSNAME = N'Gr02_Ventes_OLTP'
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @t0 DATETIME2(3) = SYSUTCDATETIME();
    DECLARE @sql NVARCHAR(MAX);
    DECLARE @nb_src INT, @nb_stg INT, @duree INT;
    DECLARE @src_label NVARCHAR(100) = @base_oltp + N'.dbo.';

    -- Vider la zone brute OLTP
    TRUNCATE TABLE dbo.brut_oltp_LigneVente;
    TRUNCATE TABLE dbo.brut_oltp_Ticket;
    TRUNCATE TABLE dbo.brut_oltp_Produit;
    TRUNCATE TABLE dbo.brut_oltp_Magasin;
    TRUNCATE TABLE dbo.brut_oltp_Client;
    TRUNCATE TABLE dbo.brut_oltp_Categorie;
    TRUNCATE TABLE dbo.brut_oltp_Zone;

    -- Zone
    SET @t0 = SYSUTCDATETIME();
    SET @sql = N'
        SELECT @cnt_src = COUNT(*) FROM ' + QUOTENAME(@base_oltp) + N'.dbo.Zone;
        INSERT INTO dbo.brut_oltp_Zone (source_nom, num_ligne, run_id, id_zone, code_zone, libelle_zone)
        SELECT @src, ROW_NUMBER() OVER (ORDER BY id_zone), @rid, id_zone, code_zone, libelle_zone
        FROM ' + QUOTENAME(@base_oltp) + N'.dbo.Zone;
        SET @cnt_stg = @@ROWCOUNT;';
    EXEC sp_executesql @sql, N'@src NVARCHAR(100), @rid INT, @cnt_src INT OUTPUT, @cnt_stg INT OUTPUT',
        @src = N'OLTP.Zone', @rid = @run_id, @cnt_src = @nb_src OUTPUT, @cnt_stg = @nb_stg OUTPUT;
    SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    IF @nb_src <> @nb_stg THROW 51001, N'Ecart comptage extraction OLTP.Zone', 1;
    EXEC dbo.usp_Log_Detail @run_id, N'EXTRACTION_OLTP', N'brut_oltp_Zone', N'INSERT_BRUT', @nb_src, @nb_stg, 0, 0, 0, 0, @duree, 'SUCCES', N'Comptage source = staging';

    -- Categorie
    SET @t0 = SYSUTCDATETIME();
    SET @sql = N'
        SELECT @cnt_src = COUNT(*) FROM ' + QUOTENAME(@base_oltp) + N'.dbo.Categorie;
        INSERT INTO dbo.brut_oltp_Categorie (source_nom, num_ligne, run_id, id_categorie, code_categorie, libelle_categorie)
        SELECT @src, ROW_NUMBER() OVER (ORDER BY id_categorie), @rid, id_categorie, code_categorie, libelle_categorie
        FROM ' + QUOTENAME(@base_oltp) + N'.dbo.Categorie;
        SET @cnt_stg = @@ROWCOUNT;';
    EXEC sp_executesql @sql, N'@src NVARCHAR(100), @rid INT, @cnt_src INT OUTPUT, @cnt_stg INT OUTPUT',
        @src = N'OLTP.Categorie', @rid = @run_id, @cnt_src = @nb_src OUTPUT, @cnt_stg = @nb_stg OUTPUT;
    SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    IF @nb_src <> @nb_stg THROW 51002, N'Ecart comptage extraction OLTP.Categorie', 1;
    EXEC dbo.usp_Log_Detail @run_id, N'EXTRACTION_OLTP', N'brut_oltp_Categorie', N'INSERT_BRUT', @nb_src, @nb_stg, 0, 0, 0, 0, @duree, 'SUCCES', N'Comptage source = staging';

    -- Client
    SET @t0 = SYSUTCDATETIME();
    SET @sql = N'
        SELECT @cnt_src = COUNT(*) FROM ' + QUOTENAME(@base_oltp) + N'.dbo.Client;
        INSERT INTO dbo.brut_oltp_Client (source_nom, num_ligne, run_id, id_client, code_client, date_inscription)
        SELECT @src, ROW_NUMBER() OVER (ORDER BY id_client), @rid, id_client, code_client, date_inscription
        FROM ' + QUOTENAME(@base_oltp) + N'.dbo.Client;
        SET @cnt_stg = @@ROWCOUNT;';
    EXEC sp_executesql @sql, N'@src NVARCHAR(100), @rid INT, @cnt_src INT OUTPUT, @cnt_stg INT OUTPUT',
        @src = N'OLTP.Client', @rid = @run_id, @cnt_src = @nb_src OUTPUT, @cnt_stg = @nb_stg OUTPUT;
    SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    IF @nb_src <> @nb_stg THROW 51003, N'Ecart comptage extraction OLTP.Client', 1;
    EXEC dbo.usp_Log_Detail @run_id, N'EXTRACTION_OLTP', N'brut_oltp_Client', N'INSERT_BRUT', @nb_src, @nb_stg, 0, 0, 0, 0, @duree, 'SUCCES', N'Comptage source = staging';

    -- Magasin
    SET @t0 = SYSUTCDATETIME();
    SET @sql = N'
        SELECT @cnt_src = COUNT(*) FROM ' + QUOTENAME(@base_oltp) + N'.dbo.Magasin;
        INSERT INTO dbo.brut_oltp_Magasin (source_nom, num_ligne, run_id, id_magasin, code_magasin, nom_magasin, ville, surface_m2, date_ouverture, id_zone)
        SELECT @src, ROW_NUMBER() OVER (ORDER BY id_magasin), @rid, id_magasin, code_magasin, nom_magasin, ville, surface_m2, date_ouverture, id_zone
        FROM ' + QUOTENAME(@base_oltp) + N'.dbo.Magasin;
        SET @cnt_stg = @@ROWCOUNT;';
    EXEC sp_executesql @sql, N'@src NVARCHAR(100), @rid INT, @cnt_src INT OUTPUT, @cnt_stg INT OUTPUT',
        @src = N'OLTP.Magasin', @rid = @run_id, @cnt_src = @nb_src OUTPUT, @cnt_stg = @nb_stg OUTPUT;
    SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    IF @nb_src <> @nb_stg THROW 51004, N'Ecart comptage extraction OLTP.Magasin', 1;
    EXEC dbo.usp_Log_Detail @run_id, N'EXTRACTION_OLTP', N'brut_oltp_Magasin', N'INSERT_BRUT', @nb_src, @nb_stg, 0, 0, 0, 0, @duree, 'SUCCES', N'Comptage source = staging';

    -- Produit
    SET @t0 = SYSUTCDATETIME();
    SET @sql = N'
        SELECT @cnt_src = COUNT(*) FROM ' + QUOTENAME(@base_oltp) + N'.dbo.Produit;
        INSERT INTO dbo.brut_oltp_Produit (source_nom, num_ligne, run_id, id_produit, code_produit, libelle_produit, prix_catalogue, actif, id_categorie)
        SELECT @src, ROW_NUMBER() OVER (ORDER BY id_produit), @rid, id_produit, code_produit, libelle_produit, prix_catalogue, actif, id_categorie
        FROM ' + QUOTENAME(@base_oltp) + N'.dbo.Produit;
        SET @cnt_stg = @@ROWCOUNT;';
    EXEC sp_executesql @sql, N'@src NVARCHAR(100), @rid INT, @cnt_src INT OUTPUT, @cnt_stg INT OUTPUT',
        @src = N'OLTP.Produit', @rid = @run_id, @cnt_src = @nb_src OUTPUT, @cnt_stg = @nb_stg OUTPUT;
    SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    IF @nb_src <> @nb_stg THROW 51005, N'Ecart comptage extraction OLTP.Produit', 1;
    EXEC dbo.usp_Log_Detail @run_id, N'EXTRACTION_OLTP', N'brut_oltp_Produit', N'INSERT_BRUT', @nb_src, @nb_stg, 0, 0, 0, 0, @duree, 'SUCCES', N'Comptage source = staging';

    -- Ticket
    SET @t0 = SYSUTCDATETIME();
    SET @sql = N'
        SELECT @cnt_src = COUNT(*) FROM ' + QUOTENAME(@base_oltp) + N'.dbo.Ticket;
        INSERT INTO dbo.brut_oltp_Ticket WITH (TABLOCK) (source_nom, num_ligne, run_id, id_ticket, numero_ticket, date_heure_ticket, mode_paiement, id_magasin, id_client)
        SELECT @src, ROW_NUMBER() OVER (ORDER BY id_ticket), @rid, id_ticket, numero_ticket, date_heure_ticket, mode_paiement, id_magasin, id_client
        FROM ' + QUOTENAME(@base_oltp) + N'.dbo.Ticket;
        SET @cnt_stg = @@ROWCOUNT;';
    EXEC sp_executesql @sql, N'@src NVARCHAR(100), @rid INT, @cnt_src INT OUTPUT, @cnt_stg INT OUTPUT',
        @src = N'OLTP.Ticket', @rid = @run_id, @cnt_src = @nb_src OUTPUT, @cnt_stg = @nb_stg OUTPUT;
    SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    IF @nb_src <> @nb_stg THROW 51006, N'Ecart comptage extraction OLTP.Ticket', 1;
    EXEC dbo.usp_Log_Detail @run_id, N'EXTRACTION_OLTP', N'brut_oltp_Ticket', N'INSERT_BRUT', @nb_src, @nb_stg, 0, 0, 0, 0, @duree, 'SUCCES', N'Comptage source = staging';

    -- LigneVente
    SET @t0 = SYSUTCDATETIME();
    SET @sql = N'
        SELECT @cnt_src = COUNT(*) FROM ' + QUOTENAME(@base_oltp) + N'.dbo.LigneVente;
        INSERT INTO dbo.brut_oltp_LigneVente WITH (TABLOCK) (source_nom, num_ligne, run_id, id_ligne, id_ticket, id_produit, quantite, prix_unitaire_applique)
        SELECT @src, ROW_NUMBER() OVER (ORDER BY id_ligne), @rid, id_ligne, id_ticket, id_produit, quantite, prix_unitaire_applique
        FROM ' + QUOTENAME(@base_oltp) + N'.dbo.LigneVente;
        SET @cnt_stg = @@ROWCOUNT;';
    EXEC sp_executesql @sql, N'@src NVARCHAR(100), @rid INT, @cnt_src INT OUTPUT, @cnt_stg INT OUTPUT',
        @src = N'OLTP.LigneVente', @rid = @run_id, @cnt_src = @nb_src OUTPUT, @cnt_stg = @nb_stg OUTPUT;
    SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    IF @nb_src <> @nb_stg THROW 51007, N'Ecart comptage extraction OLTP.LigneVente', 1;
    EXEC dbo.usp_Log_Detail @run_id, N'EXTRACTION_OLTP', N'brut_oltp_LigneVente', N'INSERT_BRUT', @nb_src, @nb_stg, 0, 0, 0, 0, @duree, 'SUCCES', N'Comptage source = staging';
END;
GO

-- 5. Extraction brute CSV UTF-8 -> brut_csv_campagnes_promo (option BULK INSERT desactivee par defaut, R3)
CREATE OR ALTER PROCEDURE dbo.usp_Extraire_CSV_Vers_Brut
    @run_id               INT,
    @chemin_csv           NVARCHAR(500),
    @autoriser_bulk_insert BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF @autoriser_bulk_insert = 0
        THROW 51008, N'BULK INSERT cote serveur desactive par defaut (R3). Utilisez le chargement client (Executer_ETL_Phase_C.ps1 -Mode Sql ou SSIS Flat File Source).', 1;

    DECLARE @t0 DATETIME2(3) = SYSUTCDATETIME();
    DECLARE @nb_stg INT = 0, @duree INT = 0;
    DECLARE @sql NVARCHAR(MAX);
    DECLARE @chemin_eff NVARCHAR(500) = @chemin_csv;

    -- Si chemin relatif fourni (ex: F5 Visual Studio), utiliser le chemin resolu dans etl_config
    IF @chemin_eff NOT LIKE N'_:\\%' AND @chemin_eff NOT LIKE N'\\\\%'
    BEGIN
        SELECT @chemin_eff = valeur FROM dbo.etl_config WHERE cle = 'CHEMIN_CSV_RESOLU';
        IF @chemin_eff IS NULL
            SET @chemin_eff = @chemin_csv;
    END;

    TRUNCATE TABLE dbo.brut_csv_campagnes_promo;

    CREATE TABLE #csv_raw (
        ref_application  NVARCHAR(100) NULL,
        code_produit     NVARCHAR(100) NULL,
        code_magasin     NVARCHAR(100) NULL,
        date_application NVARCHAR(100) NULL,
        code_campagne    NVARCHAR(100) NULL,
        type_promotion   NVARCHAR(100) NULL,
        remise_pct       NVARCHAR(100) NULL,
        budget_da        NVARCHAR(100) NULL
    );

    SET @sql = N'
        BULK INSERT #csv_raw
        FROM ''' + REPLACE(@chemin_eff, '''', '''''') + N'''
        WITH (
            FIRSTROW = 2,
            FIELDTERMINATOR = '';'',
            ROWTERMINATOR = ''0x0d0a'',
            CODEPAGE = ''65001'',
            KEEPNULLS,
            TABLOCK
        );';

    EXEC sp_executesql @sql;

    INSERT INTO dbo.brut_csv_campagnes_promo (
        fichier_source, num_ligne, run_id,
        ref_application, code_produit, code_magasin, date_application,
        code_campagne, type_promotion, remise_pct, budget_da
    )
    SELECT
        @chemin_csv,
        ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) + 1, -- ligne 1 = entete
        @run_id,
        ref_application, code_produit, code_magasin, date_application,
        code_campagne, type_promotion, remise_pct, budget_da
    FROM #csv_raw;

    SET @nb_stg = @@ROWCOUNT;
    SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());

    EXEC dbo.usp_Log_Detail
        @run_id, N'EXTRACTION_CSV', N'brut_csv_campagnes_promo', N'BULK_INSERT_UTF8',
        @nb_stg, @nb_stg, 0, 0, 0, 0, @duree, 'SUCCES',
        N'Extraction brute UTF-8 sans correction (accents et espaces conserves)';
END;
GO

PRINT N'[OK] Procedures d''extraction creees dans Gr02_Ventes_Staging.';
GO
