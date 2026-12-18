/*
   Script    : 13_chargement_incremental.sql
   Objectif  : Support du second chargement incremental (approfondissement facultatif)
*/

USE Gr02_Ventes_Staging;
GO

SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

-- 1. Table de suivi des Watermarks (High-Water Mark)
IF OBJECT_ID(N'dbo.etl_watermark', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.etl_watermark (
        source_nom       NVARCHAR(80)  NOT NULL,
        dernier_code     NVARCHAR(100) NULL,
        dernier_id       BIGINT        NULL,
        dernier_run_id   INT           NULL,
        date_maj         DATETIME2(0)  NOT NULL CONSTRAINT DF_etl_wm_maj DEFAULT (SYSUTCDATETIME()),
        CONSTRAINT PK_etl_watermark PRIMARY KEY CLUSTERED (source_nom)
    );
END;
GO

-- Initialisation idempotente du watermark CSV a partir du DWH existant
IF NOT EXISTS (SELECT 1 FROM dbo.etl_watermark WHERE source_nom = N'CSV_CAMPAGNES_PROMO')
BEGIN
    DECLARE @max_ref NVARCHAR(100) = (
        SELECT MAX(ref_application)
        FROM Gr02_Ventes_DWH.dbo.Fait_Applications_Promo
    );

    INSERT INTO dbo.etl_watermark (source_nom, dernier_code, dernier_id, dernier_run_id)
    VALUES (N'CSV_CAMPAGNES_PROMO', COALESCE(@max_ref, N'PRO-000'), NULL, NULL);
END;
GO

-- 2. Purge ciblee de la zone CSV (conserve les tables OLTP intactes)
CREATE OR ALTER PROCEDURE dbo.usp_Vider_Brut_CSV_Delta
AS
BEGIN
    SET NOCOUNT ON;
    TRUNCATE TABLE dbo.brut_csv_campagnes_promo;
    TRUNCATE TABLE dbo.propre_campagnes_promo;
END;
GO

-- 3. Chargement incremental idempotent de Fait_Applications_Promo (sans DELETE du DWH)
CREATE OR ALTER PROCEDURE dbo.usp_Charger_Fait_Promos_Incremental
    @run_id INT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @t0 DATETIME2(3) = SYSUTCDATETIME();
    DECLARE @nb_lues INT = 0, @nb_chargees INT = 0, @nb_rej INT = 0, @nb_deja INT = 0, @duree INT;
    DECLARE @max_ref_apres NVARCHAR(100);

    BEGIN TRY
        BEGIN TRAN;

        SELECT @nb_lues = COUNT(*) FROM dbo.propre_campagnes_promo;

        SELECT @nb_deja = COUNT(*)
        FROM dbo.propre_campagnes_promo cp
        WHERE EXISTS (
            SELECT 1
            FROM Gr02_Ventes_DWH.dbo.Fait_Applications_Promo fp
            WHERE fp.ref_application = cp.ref_application
        );

        -- Upsert incremental des dimensions specifiques promo (Dim_Campagne, Dim_Type_Promotion)
        INSERT INTO Gr02_Ventes_DWH.dbo.Dim_Campagne (code_campagne, libelle_campagne)
        SELECT DISTINCT
            cp.code_campagne,
            CONCAT(N'Campagne ', cp.code_campagne)
        FROM dbo.propre_campagnes_promo cp
        WHERE NOT EXISTS (
            SELECT 1
            FROM Gr02_Ventes_DWH.dbo.Dim_Campagne dca
            WHERE dca.code_campagne = cp.code_campagne
        );

        INSERT INTO Gr02_Ventes_DWH.dbo.Dim_Type_Promotion (code_type_promo, libelle_type_promo)
        SELECT DISTINCT
            cp.type_promotion,
            cp.type_promotion
        FROM dbo.propre_campagnes_promo cp
        WHERE NOT EXISTS (
            SELECT 1
            FROM Gr02_Ventes_DWH.dbo.Dim_Type_Promotion dt
            WHERE dt.code_type_promo = cp.type_promotion
        );

        -- Rejet explicite uniquement pour les nouvelles lignes dont le lookup DWH echoue
        INSERT INTO dbo.rejet_anomalies (run_id, source_nom, num_ligne, code_regle, action, motif, cle_metier, ligne_source_brute)
        SELECT
            @run_id, N'DWH_LOOKUP.Fait_Applications_Promo_INC', cp.num_ligne, 'R02', 'REJETER',
            N'Echec lookup dimension DWH en mode incremental (Date, Produit, Magasin, Campagne ou Type)',
            cp.ref_application,
            CONCAT(cp.ref_application, ';', cp.code_produit, ';', cp.code_magasin, ';', cp.date_application)
        FROM dbo.propre_campagnes_promo cp
        LEFT JOIN Gr02_Ventes_DWH.dbo.Dim_Date dd           ON dd.date_complete    = cp.date_application
        LEFT JOIN Gr02_Ventes_DWH.dbo.Dim_Produit dp        ON dp.code_produit     = cp.code_produit
        LEFT JOIN Gr02_Ventes_DWH.dbo.Dim_Magasin dm        ON dm.code_magasin     = cp.code_magasin
        LEFT JOIN Gr02_Ventes_DWH.dbo.Dim_Campagne dca      ON dca.code_campagne   = cp.code_campagne
        LEFT JOIN Gr02_Ventes_DWH.dbo.Dim_Type_Promotion dt ON dt.code_type_promo  = cp.type_promotion
        WHERE NOT EXISTS (
            SELECT 1
            FROM Gr02_Ventes_DWH.dbo.Fait_Applications_Promo fp
            WHERE fp.ref_application = cp.ref_application
        )
          AND (
               dd.sk_date IS NULL
            OR dp.sk_produit IS NULL
            OR dm.sk_magasin IS NULL
            OR dca.sk_campagne IS NULL
            OR dt.sk_type_promo IS NULL
          );
        SET @nb_rej = @@ROWCOUNT;

        -- Insertion incrementale stricte (aucun DELETE, aucun doublon sur ref_application)
        INSERT INTO Gr02_Ventes_DWH.dbo.Fait_Applications_Promo (
            sk_date, sk_produit, sk_magasin, sk_campagne, sk_type_promo,
            ref_application, remise_pct, budget_da, nb_applications, statut_qualite_etl
        )
        SELECT
            dd.sk_date, dp.sk_produit, dm.sk_magasin, dca.sk_campagne, dt.sk_type_promo,
            cp.ref_application, cp.remise_pct, cp.budget_da, 1, cp.statut_qualite_etl
        FROM dbo.propre_campagnes_promo cp
        INNER JOIN Gr02_Ventes_DWH.dbo.Dim_Date dd           ON dd.date_complete    = cp.date_application
        INNER JOIN Gr02_Ventes_DWH.dbo.Dim_Produit dp        ON dp.code_produit     = cp.code_produit
        INNER JOIN Gr02_Ventes_DWH.dbo.Dim_Magasin dm        ON dm.code_magasin     = cp.code_magasin
        INNER JOIN Gr02_Ventes_DWH.dbo.Dim_Campagne dca      ON dca.code_campagne   = cp.code_campagne
        INNER JOIN Gr02_Ventes_DWH.dbo.Dim_Type_Promotion dt ON dt.code_type_promo  = cp.type_promotion
        WHERE NOT EXISTS (
            SELECT 1
            FROM Gr02_Ventes_DWH.dbo.Fait_Applications_Promo fp
            WHERE fp.ref_application = cp.ref_application
        )
        ORDER BY cp.num_ligne;

        SET @nb_chargees = @@ROWCOUNT;

        -- Mise a jour du watermark uniquement si de nouvelles lignes ont ete chargees
        IF @nb_chargees > 0
        BEGIN
            SELECT @max_ref_apres = MAX(ref_application)
            FROM Gr02_Ventes_DWH.dbo.Fait_Applications_Promo;

            UPDATE dbo.etl_watermark
            SET dernier_code   = @max_ref_apres,
                dernier_run_id = @run_id,
                date_maj       = SYSUTCDATETIME()
            WHERE source_nom = N'CSV_CAMPAGNES_PROMO';
        END;

        COMMIT;

        SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
        EXEC dbo.usp_Log_Detail @run_id, N'CHARGEMENT_INCREMENTAL', N'Fait_Applications_Promo', N'INSERT_INCREMENTAL',
            @nb_lues, @nb_chargees, 0, 0, @nb_rej, 0, @duree, 'SUCCES',
            N'Chargement incremental CSV Delta termine (deja presentes ignorees)';
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        DECLARE @msg NVARCHAR(500) = ERROR_MESSAGE();
        EXEC dbo.usp_Log_Detail @run_id, N'CHARGEMENT_INCREMENTAL', N'Fait_Applications_Promo', N'INSERT_INCREMENTAL',
            0, 0, 0, 0, 0, 1, 0, 'ECHEC', @msg;
        THROW;
    END CATCH;
END;
GO
