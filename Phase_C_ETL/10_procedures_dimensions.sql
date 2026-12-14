/*
   Script    : 10_procedures_dimensions.sql
   Objectif  : Procedures stockees T-SQL idempotentes pour vider le DWH dans l'ordre
               inverse des FK (DELETE + RESEED conditionnel, en conservant Dim_Date
               et les membres techniques -1) et charger les 6 dimensions.
*/

USE Gr02_Ventes_Staging;
GO

SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

-- 1. Purge idempotente du DWH (ordre inverse des FK, sans TRUNCATE sur tables referencees)
CREATE OR ALTER PROCEDURE dbo.usp_Vider_DWH
    @run_id          INT,
    @autoriser_reinit BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @t0 DATETIME2(3) = SYSUTCDATETIME();
    DECLARE @nb_fv INT = (SELECT COUNT(*) FROM Gr02_Ventes_DWH.dbo.Fait_Ventes);
    DECLARE @nb_fp INT = (SELECT COUNT(*) FROM Gr02_Ventes_DWH.dbo.Fait_Applications_Promo);

    IF (@nb_fv > 0 OR @nb_fp > 0) AND @autoriser_reinit = 0
        THROW 51010, N'[GARDE-FOU] DWH deja charge. Passez @autoriser_reinit = 1 pour autoriser le rechargement.', 1;

    BEGIN TRY
        BEGIN TRAN;

        DELETE FROM Gr02_Ventes_DWH.dbo.Fait_Applications_Promo;
        DELETE FROM Gr02_Ventes_DWH.dbo.Fait_Ventes;
        DELETE FROM Gr02_Ventes_DWH.dbo.Dim_Type_Promotion WHERE sk_type_promo <> -1;
        DELETE FROM Gr02_Ventes_DWH.dbo.Dim_Campagne WHERE sk_campagne <> -1;
        DELETE FROM Gr02_Ventes_DWH.dbo.Dim_Client WHERE sk_client <> -1;
        DELETE FROM Gr02_Ventes_DWH.dbo.Dim_Magasin WHERE sk_magasin <> -1;
        DELETE FROM Gr02_Ventes_DWH.dbo.Dim_Produit WHERE sk_produit <> -1;

        -- RESEED conditionnel (DC-18 / DC-43) : si last_value >= 1 -> RESEED 0
        IF EXISTS (SELECT 1 FROM Gr02_Ventes_DWH.sys.identity_columns WHERE object_id = OBJECT_ID(N'Gr02_Ventes_DWH.dbo.Fait_Applications_Promo') AND CAST(last_value AS INT) >= 1)
            DBCC CHECKIDENT (N'Gr02_Ventes_DWH.dbo.Fait_Applications_Promo', RESEED, 0) WITH NO_INFOMSGS;
        IF EXISTS (SELECT 1 FROM Gr02_Ventes_DWH.sys.identity_columns WHERE object_id = OBJECT_ID(N'Gr02_Ventes_DWH.dbo.Fait_Ventes') AND CAST(last_value AS INT) >= 1)
            DBCC CHECKIDENT (N'Gr02_Ventes_DWH.dbo.Fait_Ventes', RESEED, 0) WITH NO_INFOMSGS;
        IF EXISTS (SELECT 1 FROM Gr02_Ventes_DWH.sys.identity_columns WHERE object_id = OBJECT_ID(N'Gr02_Ventes_DWH.dbo.Dim_Type_Promotion') AND CAST(last_value AS INT) >= 1)
            DBCC CHECKIDENT (N'Gr02_Ventes_DWH.dbo.Dim_Type_Promotion', RESEED, 0) WITH NO_INFOMSGS;
        IF EXISTS (SELECT 1 FROM Gr02_Ventes_DWH.sys.identity_columns WHERE object_id = OBJECT_ID(N'Gr02_Ventes_DWH.dbo.Dim_Campagne') AND CAST(last_value AS INT) >= 1)
            DBCC CHECKIDENT (N'Gr02_Ventes_DWH.dbo.Dim_Campagne', RESEED, 0) WITH NO_INFOMSGS;
        IF EXISTS (SELECT 1 FROM Gr02_Ventes_DWH.sys.identity_columns WHERE object_id = OBJECT_ID(N'Gr02_Ventes_DWH.dbo.Dim_Client') AND CAST(last_value AS INT) >= 1)
            DBCC CHECKIDENT (N'Gr02_Ventes_DWH.dbo.Dim_Client', RESEED, 0) WITH NO_INFOMSGS;
        IF EXISTS (SELECT 1 FROM Gr02_Ventes_DWH.sys.identity_columns WHERE object_id = OBJECT_ID(N'Gr02_Ventes_DWH.dbo.Dim_Magasin') AND CAST(last_value AS INT) >= 1)
            DBCC CHECKIDENT (N'Gr02_Ventes_DWH.dbo.Dim_Magasin', RESEED, 0) WITH NO_INFOMSGS;
        IF EXISTS (SELECT 1 FROM Gr02_Ventes_DWH.sys.identity_columns WHERE object_id = OBJECT_ID(N'Gr02_Ventes_DWH.dbo.Dim_Produit') AND CAST(last_value AS INT) >= 1)
            DBCC CHECKIDENT (N'Gr02_Ventes_DWH.dbo.Dim_Produit', RESEED, 0) WITH NO_INFOMSGS;

        COMMIT;

        DECLARE @duree INT = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
        EXEC dbo.usp_Log_Detail @run_id, N'PURGE_DWH', N'Gr02_Ventes_DWH', N'DELETE_FK_ORDER',
            0, 0, 0, 0, 0, 0, @duree, 'SUCCES', N'Purge idempotente DWH (membres -1 et Dim_Date conserves)';
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        DECLARE @msg NVARCHAR(500) = ERROR_MESSAGE();
        EXEC dbo.usp_Log_Detail @run_id, N'PURGE_DWH', N'Gr02_Ventes_DWH', N'DELETE_FK_ORDER',
            0, 0, 0, 0, 0, 1, 0, 'ECHEC', @msg;
        THROW;
    END CATCH;
END;
GO

-- 2. Chargement des 6 dimensions du DWH depuis la zone propre
CREATE OR ALTER PROCEDURE dbo.usp_Charger_Dimensions
    @run_id INT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @t0 DATETIME2(3);
    DECLARE @nb_lues INT, @nb_chargees INT, @duree INT;

    BEGIN TRY
        BEGIN TRAN;

        -- 2.1 Verification Dim_Date (Type 0, 182 lignes attendues)
        SET @t0 = SYSUTCDATETIME();
        SELECT @nb_chargees = COUNT(*) FROM Gr02_Ventes_DWH.dbo.Dim_Date;
        IF @nb_chargees <> 182
            THROW 51011, N'Dim_Date ne contient pas exactement 182 lignes (181 jours S1 2026 + membre -1).', 1;
        SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
        EXEC dbo.usp_Log_Detail @run_id, N'CHARGEMENT_DIM', N'Dim_Date', N'VERIF_TYPE_0',
            182, @nb_chargees, 0, 0, 0, 0, @duree, 'SUCCES', N'Dim_Date conservee intacte (182 lignes)';

        -- 2.2 Dim_Produit
        SET @t0 = SYSUTCDATETIME();
        SELECT @nb_lues = COUNT(*) FROM dbo.propre_Produit;
        INSERT INTO Gr02_Ventes_DWH.dbo.Dim_Produit (
            code_produit, id_produit_oltp, libelle_produit, prix_catalogue,
            actif, id_categorie_oltp, code_categorie, libelle_categorie
        )
        SELECT
            p.code_produit, p.id_produit, p.libelle_produit, p.prix_catalogue,
            p.actif, c.id_categorie, c.code_categorie, c.libelle_categorie
        FROM dbo.propre_Produit p
        INNER JOIN dbo.propre_Categorie c ON c.id_categorie = p.id_categorie
        ORDER BY p.id_produit;
        SET @nb_chargees = @@ROWCOUNT;
        SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
        EXEC dbo.usp_Log_Detail @run_id, N'CHARGEMENT_DIM', N'Dim_Produit', N'INSERT_SCD1',
            @nb_lues, @nb_chargees, 0, 0, 0, 0, @duree, 'SUCCES', N'Dim_Produit chargee (+ membre -1)';

        -- 2.3 Dim_Magasin
        SET @t0 = SYSUTCDATETIME();
        SELECT @nb_lues = COUNT(*) FROM dbo.propre_Magasin;
        INSERT INTO Gr02_Ventes_DWH.dbo.Dim_Magasin (
            code_magasin, id_magasin_oltp, nom_magasin, ville, surface_m2,
            date_ouverture, id_zone_oltp, code_zone, libelle_zone
        )
        SELECT
            m.code_magasin, m.id_magasin, m.nom_magasin, m.ville, m.surface_m2,
            m.date_ouverture, z.id_zone, z.code_zone, z.libelle_zone
        FROM dbo.propre_Magasin m
        INNER JOIN dbo.propre_Zone z ON z.id_zone = m.id_zone
        ORDER BY m.id_magasin;
        SET @nb_chargees = @@ROWCOUNT;
        SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
        EXEC dbo.usp_Log_Detail @run_id, N'CHARGEMENT_DIM', N'Dim_Magasin', N'INSERT_SCD1',
            @nb_lues, @nb_chargees, 0, 0, 0, 0, @duree, 'SUCCES', N'Dim_Magasin chargee (+ membre -1)';

        -- 2.4 Dim_Client (segment initial 'En attente', recalcule apres Fait_Ventes)
        SET @t0 = SYSUTCDATETIME();
        SELECT @nb_lues = COUNT(*) FROM dbo.propre_Client;
        INSERT INTO Gr02_Ventes_DWH.dbo.Dim_Client (
            code_client, id_client_oltp, date_inscription, est_identifie,
            segment, nb_tickets_s1, ca_total_s1_ttc, recence_jours_s1
        )
        SELECT
            c.code_client, c.id_client, c.date_inscription, 1,
            N'En attente', 0, 0.00, NULL
        FROM dbo.propre_Client c
        ORDER BY c.id_client;
        SET @nb_chargees = @@ROWCOUNT;
        SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
        EXEC dbo.usp_Log_Detail @run_id, N'CHARGEMENT_DIM', N'Dim_Client', N'INSERT_SCD1',
            @nb_lues, @nb_chargees, 0, 0, 0, 0, @duree, 'SUCCES', N'Dim_Client chargee (RFM apres Fait_Ventes)';

        -- 2.5 Dim_Campagne
        SET @t0 = SYSUTCDATETIME();
        SELECT @nb_lues = COUNT(DISTINCT code_campagne) FROM dbo.propre_campagnes_promo;
        INSERT INTO Gr02_Ventes_DWH.dbo.Dim_Campagne (code_campagne, libelle_campagne)
        SELECT DISTINCT
            p.code_campagne,
            CONCAT(N'Campagne ', p.code_campagne)
        FROM dbo.propre_campagnes_promo p
        ORDER BY p.code_campagne;
        SET @nb_chargees = @@ROWCOUNT;
        SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
        EXEC dbo.usp_Log_Detail @run_id, N'CHARGEMENT_DIM', N'Dim_Campagne', N'INSERT_SCD1',
            @nb_lues, @nb_chargees, 0, 0, 0, 0, @duree, 'SUCCES', N'Dim_Campagne chargee (+ membre -1)';

        -- 2.6 Dim_Type_Promotion
        SET @t0 = SYSUTCDATETIME();
        SELECT @nb_lues = COUNT(DISTINCT type_promotion) FROM dbo.propre_campagnes_promo;
        INSERT INTO Gr02_Ventes_DWH.dbo.Dim_Type_Promotion (code_type_promo, libelle_type_promo)
        SELECT DISTINCT
            p.type_promotion,
            p.type_promotion
        FROM dbo.propre_campagnes_promo p
        ORDER BY p.type_promotion;
        SET @nb_chargees = @@ROWCOUNT;
        SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
        EXEC dbo.usp_Log_Detail @run_id, N'CHARGEMENT_DIM', N'Dim_Type_Promotion', N'INSERT_SCD1',
            @nb_lues, @nb_chargees, 0, 0, 0, 0, @duree, 'SUCCES', N'Dim_Type_Promotion chargee (+ membre -1)';

        COMMIT;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        DECLARE @msg NVARCHAR(500) = ERROR_MESSAGE();
        EXEC dbo.usp_Log_Detail @run_id, N'CHARGEMENT_DIM', N'Gr02_Ventes_DWH', N'INSERT_SCD1',
            0, 0, 0, 0, 0, 1, 0, 'ECHEC', @msg;
        THROW;
    END CATCH;
END;
GO

PRINT N'[OK] Procedures de chargement des dimensions creees.';
GO
