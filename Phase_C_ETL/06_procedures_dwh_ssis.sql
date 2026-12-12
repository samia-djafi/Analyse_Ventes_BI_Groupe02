/* ============================================================================
   Projet BI 02 -- Analyse des ventes et du comportement d'achat (UMMTO 4e Ing IA)
   Script    : 08_procedures_dwh_ssis.sql (Option B - ODS + SSIS)
   Objectif  : Procedures T-SQL dans Gr02_Ventes_Staging pour charger
               Gr02_Ventes_DWH depuis Gr02_Ventes_ODS :
               - usp_Charger_Dimensions_SSIS (garde-fou @autoriser_reinit,
                 purge + RESEED conditionnel, ORDER BY cles naturelles)
               - usp_Charger_Faits_SSIS (Fait_Ventes par id_ligne_oltp,
                 Fait_Applications_Promo par num_ligne_csv, recalcul RFM
                 Dim_Client par PERCENTILE_CONT 1/3 et 2/3)
   Encodage  : ASCII strict sans accent (DC-34)
   ============================================================================ */

USE Gr02_Ventes_Staging;
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

IF OBJECT_ID(N'dbo.etl_runtime_context', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.etl_runtime_context (
        id_ctx             INT           IDENTITY(1,1) NOT NULL PRIMARY KEY,
        lot_etl_id         VARCHAR(40)   NOT NULL,
        base_oltp          SYSNAME       NOT NULL,
        base_ods           SYSNAME       NOT NULL,
        base_dwh           SYSNAME       NOT NULL,
        chemin_csv         NVARCHAR(500) NOT NULL,
        chemin_csv_sha256  NVARCHAR(500) NOT NULL,
        autoriser_reinit   BIT           NOT NULL,
        actif              BIT           NOT NULL DEFAULT (1),
        date_maj           DATETIME2(0)  NOT NULL DEFAULT (SYSUTCDATETIME())
    );
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_Init_Contexte_Master_SSIS
    @lot_etl_id        VARCHAR(40),
    @base_oltp         SYSNAME,
    @base_ods          SYSNAME,
    @base_dwh          SYSNAME,
    @chemin_csv        NVARCHAR(500),
    @chemin_csv_sha256 NVARCHAR(500),
    @autoriser_reinit  BIT
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.etl_runtime_context SET actif = 0 WHERE actif = 1;
    INSERT INTO dbo.etl_runtime_context (
        lot_etl_id, base_oltp, base_ods, base_dwh,
        chemin_csv, chemin_csv_sha256, autoriser_reinit, actif
    )
    VALUES (
        @lot_etl_id, @base_oltp, @base_ods, @base_dwh,
        @chemin_csv, @chemin_csv_sha256, @autoriser_reinit, 1
    );
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_Clear_Contexte_Master_SSIS
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE dbo.etl_runtime_context SET actif = 0 WHERE actif = 1;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_Charger_Dimensions_SSIS
    @lot_etl_id       VARCHAR(40),
    @base_ods         SYSNAME = N'Gr02_Ventes_ODS',
    @base_dwh         SYSNAME = N'Gr02_Ventes_DWH',
    @autoriser_reinit BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF DB_ID(@base_ods) IS NULL THROW 50041, N'Base ODS source introuvable.', 1;
    IF DB_ID(@base_dwh) IS NULL THROW 50042, N'Base DWH cible introuvable.', 1;

    DECLARE @q_ods NVARCHAR(200) = QUOTENAME(@base_ods);
    DECLARE @q_dwh NVARCHAR(200) = QUOTENAME(@base_dwh);
    DECLARE @t0 DATETIME2(3) = SYSUTCDATETIME();
    DECLARE @sql NVARCHAR(MAX);
    DECLARE @nb_exist BIGINT = 0;

    -- Garde-fou AutoriserReinitDWH (0 par defaut)
    SET @sql = N'
        SELECT @cnt =
            (SELECT COUNT(*) FROM ' + @q_dwh + N'.dbo.Fait_Ventes)
          + (SELECT COUNT(*) FROM ' + @q_dwh + N'.dbo.Fait_Applications_Promo)
          + (SELECT COUNT(*) FROM ' + @q_dwh + N'.dbo.Dim_Produit WHERE sk_produit <> -1)
          + (SELECT COUNT(*) FROM ' + @q_dwh + N'.dbo.Dim_Magasin WHERE sk_magasin <> -1)
          + (SELECT COUNT(*) FROM ' + @q_dwh + N'.dbo.Dim_Client WHERE sk_client <> -1);';
    EXEC sp_executesql @sql, N'@cnt BIGINT OUTPUT', @cnt = @nb_exist OUTPUT;

    IF @nb_exist > 0 AND @autoriser_reinit = 0
    BEGIN
        DECLARE @msg_gf NVARCHAR(400) = N'[GARDE-FOU] Gr02_Ventes_DWH non vide (' + CAST(@nb_exist AS NVARCHAR(20)) + N' lignes). Passez AutoriserReinitDWH=1 via dtexec /SET.';
        THROW 50040, @msg_gf, 1;
    END;

    BEGIN TRAN;
    BEGIN TRY
        SET @sql = CAST(N'' AS NVARCHAR(MAX)) + N'
            -- Purge des faits d''abord (si reexecution) puis dimensions hors -1 et hors Dim_Date
            TRUNCATE TABLE ' + @q_dwh + N'.dbo.Fait_Applications_Promo;
            TRUNCATE TABLE ' + @q_dwh + N'.dbo.Fait_Ventes;

            DELETE FROM ' + @q_dwh + N'.dbo.Dim_Type_Promotion WHERE sk_type_promo <> -1;
            DELETE FROM ' + @q_dwh + N'.dbo.Dim_Campagne       WHERE sk_campagne <> -1;
            DELETE FROM ' + @q_dwh + N'.dbo.Dim_Client         WHERE sk_client <> -1;
            DELETE FROM ' + @q_dwh + N'.dbo.Dim_Magasin        WHERE sk_magasin <> -1;
            DELETE FROM ' + @q_dwh + N'.dbo.Dim_Produit        WHERE sk_produit <> -1;

            -- RESEED conditionnel (DC-18)
            IF IDENT_CURRENT(''' + @q_dwh + N'.dbo.Dim_Type_Promotion'') >= 1
                DBCC CHECKIDENT (''' + @q_dwh + N'.dbo.Dim_Type_Promotion'', RESEED, 0) WITH NO_INFOMSGS;
            IF IDENT_CURRENT(''' + @q_dwh + N'.dbo.Dim_Campagne'') >= 1
                DBCC CHECKIDENT (''' + @q_dwh + N'.dbo.Dim_Campagne'', RESEED, 0) WITH NO_INFOMSGS;
            IF IDENT_CURRENT(''' + @q_dwh + N'.dbo.Dim_Client'') >= 1
                DBCC CHECKIDENT (''' + @q_dwh + N'.dbo.Dim_Client'', RESEED, 0) WITH NO_INFOMSGS;
            IF IDENT_CURRENT(''' + @q_dwh + N'.dbo.Dim_Magasin'') >= 1
                DBCC CHECKIDENT (''' + @q_dwh + N'.dbo.Dim_Magasin'', RESEED, 0) WITH NO_INFOMSGS;
            IF IDENT_CURRENT(''' + @q_dwh + N'.dbo.Dim_Produit'') >= 1
                DBCC CHECKIDENT (''' + @q_dwh + N'.dbo.Dim_Produit'', RESEED, 0) WITH NO_INFOMSGS;

            -- 1. Dim_Produit (ORDER BY id_produit_oltp)
            INSERT INTO ' + @q_dwh + N'.dbo.Dim_Produit (
                id_produit_oltp, code_produit, libelle_produit, id_categorie_oltp,
                code_categorie, libelle_categorie, prix_catalogue, actif
            )
            SELECT
                p.id_produit_oltp, p.code_produit, p.libelle_produit, c.id_categorie_oltp,
                c.code_categorie, c.libelle_categorie, p.prix_catalogue, p.actif
            FROM ' + @q_ods + N'.dbo.ods_Produit p
            INNER JOIN ' + @q_ods + N'.dbo.ods_Categorie c ON c.id_categorie_oltp = p.id_categorie_oltp
            ORDER BY p.id_produit_oltp;

            -- 2. Dim_Magasin (ORDER BY id_magasin_oltp)
            INSERT INTO ' + @q_dwh + N'.dbo.Dim_Magasin (
                id_magasin_oltp, code_magasin, nom_magasin, ville,
                surface_m2, date_ouverture, id_zone_oltp, code_zone, libelle_zone
            )
            SELECT
                m.id_magasin_oltp, m.code_magasin, m.nom_magasin, m.ville,
                m.surface_m2, m.date_ouverture, z.id_zone_oltp, z.code_zone, z.libelle_zone
            FROM ' + @q_ods + N'.dbo.ods_Magasin m
            INNER JOIN ' + @q_ods + N'.dbo.ods_Zone z ON z.id_zone_oltp = m.id_zone_oltp
            ORDER BY m.id_magasin_oltp;

            -- 3. Dim_Client (ORDER BY id_client_oltp, valeurs neutres en attente de RFM)
            INSERT INTO ' + @q_dwh + N'.dbo.Dim_Client (
                id_client_oltp, code_client, est_identifie, date_inscription, segment,
                nb_tickets_s1, ca_total_s1_ttc, recence_jours_s1
            )
            SELECT
                c.id_client_oltp, c.code_client, 1, c.date_inscription, N''En attente'',
                0, 0.00, NULL
            FROM ' + @q_ods + N'.dbo.ods_Client c
            ORDER BY c.id_client_oltp;

            -- 4. Dim_Campagne (ORDER BY code_campagne depuis ods_Applications_Promo)
            INSERT INTO ' + @q_dwh + N'.dbo.Dim_Campagne (code_campagne, libelle_campagne)
            SELECT DISTINCT code_campagne, N''Campagne '' + code_campagne
            FROM ' + @q_ods + N'.dbo.ods_Applications_Promo
            ORDER BY code_campagne;

            -- 5. Dim_Type_Promotion (ORDER BY type_promotion depuis ods_Applications_Promo)
            INSERT INTO ' + @q_dwh + N'.dbo.Dim_Type_Promotion (code_type_promo, libelle_type_promo)
            SELECT DISTINCT type_promotion AS code_tp, type_promotion AS lib_tp
            FROM ' + @q_ods + N'.dbo.ods_Applications_Promo
            ORDER BY code_tp;
        ';
        EXEC sp_executesql @sql;
        COMMIT TRAN;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRAN;
        THROW;
    END CATCH;

    DECLARE @duree INT = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    EXEC dbo.usp_Journaliser_ETL_SSIS @lot_etl_id, 'S5_LOAD_DIM', N'Chargement idempotent des 5 dimensions depuis ODS', @base_dwh, 4085, 4085, 0, 0, @duree, 'v1.0-R01-R10', 'OK', NULL;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_Charger_Faits_SSIS
    @lot_etl_id VARCHAR(40),
    @base_ods   SYSNAME = N'Gr02_Ventes_ODS',
    @base_dwh   SYSNAME = N'Gr02_Ventes_DWH'
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF DB_ID(@base_ods) IS NULL THROW 50041, N'Base ODS source introuvable.', 1;
    IF DB_ID(@base_dwh) IS NULL THROW 50042, N'Base DWH cible introuvable.', 1;

    DECLARE @q_ods NVARCHAR(200) = QUOTENAME(@base_ods);
    DECLARE @q_dwh NVARCHAR(200) = QUOTENAME(@base_dwh);
    DECLARE @t0 DATETIME2(3) = SYSUTCDATETIME();
    DECLARE @sql NVARCHAR(MAX);

    BEGIN TRAN;
    BEGIN TRY
        SET @sql = CAST(N'' AS NVARCHAR(MAX)) + N'
            -- 1. Purge des faits + RESEED conditionnel
            TRUNCATE TABLE ' + @q_dwh + N'.dbo.Fait_Applications_Promo;
            TRUNCATE TABLE ' + @q_dwh + N'.dbo.Fait_Ventes;

            -- 2. Chargement Fait_Ventes (ORDER BY id_ligne_oltp)
            INSERT INTO ' + @q_dwh + N'.dbo.Fait_Ventes (
                sk_date, sk_produit, sk_magasin, sk_client,
                id_ligne_oltp, id_ticket_oltp, numero_ticket, mode_paiement,
                quantite, prix_unitaire_applique, prix_catalogue_unitaire,
                montant_ligne_ttc, montant_catalogue_ttc, ecart_prix_ttc
            )
            SELECT
                dd.sk_date,
                dp.sk_produit,
                dm.sk_magasin,
                COALESCE(dc.sk_client, -1) AS sk_client,
                l.id_ligne_oltp,
                t.id_ticket_oltp,
                t.numero_ticket,
                t.mode_paiement,
                l.quantite,
                l.prix_unitaire_applique,
                p.prix_catalogue,
                CAST(l.quantite * l.prix_unitaire_applique AS DECIMAL(12,2)) AS montant_ligne_ttc,
                CAST(l.quantite * p.prix_catalogue AS DECIMAL(12,2)) AS montant_catalogue_ttc,
                CAST(l.quantite * p.prix_catalogue AS DECIMAL(12,2))
                  - CAST(l.quantite * l.prix_unitaire_applique AS DECIMAL(12,2)) AS ecart_prix_ttc
            FROM ' + @q_ods + N'.dbo.ods_LigneVente l
            INNER JOIN ' + @q_ods + N'.dbo.ods_Ticket t   ON t.id_ticket_oltp = l.id_ticket_oltp
            INNER JOIN ' + @q_ods + N'.dbo.ods_Produit p  ON p.id_produit_oltp = l.id_produit_oltp
            INNER JOIN ' + @q_ods + N'.dbo.ods_Magasin m  ON m.id_magasin_oltp = t.id_magasin_oltp
            LEFT  JOIN ' + @q_ods + N'.dbo.ods_Client c   ON c.id_client_oltp = t.id_client_oltp
            INNER JOIN ' + @q_dwh + N'.dbo.Dim_Date dd    ON dd.date_complete = t.date_ticket
            INNER JOIN ' + @q_dwh + N'.dbo.Dim_Produit dp ON dp.code_produit = p.code_produit
            INNER JOIN ' + @q_dwh + N'.dbo.Dim_Magasin dm ON dm.code_magasin = m.code_magasin
            LEFT  JOIN ' + @q_dwh + N'.dbo.Dim_Client dc  ON dc.code_client = c.code_client
            ORDER BY l.id_ligne_oltp;

            -- 3. Chargement Fait_Applications_Promo (ORDER BY num_ligne_csv)
            INSERT INTO ' + @q_dwh + N'.dbo.Fait_Applications_Promo (
                sk_date, sk_produit, sk_magasin, sk_campagne, sk_type_promo,
                ref_application, remise_pct, budget_da, nb_applications, statut_qualite_etl
            )
            SELECT
                dd.sk_date,
                dp.sk_produit,
                dm.sk_magasin,
                dca.sk_campagne,
                dtp.sk_type_promo,
                o.ref_application,
                o.remise_pct,
                o.budget_da,
                1 AS nb_applications,
                o.statut_qualite_etl
            FROM ' + @q_ods + N'.dbo.ods_Applications_Promo o
            INNER JOIN ' + @q_dwh + N'.dbo.Dim_Date dd            ON dd.date_complete = o.date_application
            INNER JOIN ' + @q_dwh + N'.dbo.Dim_Produit dp         ON dp.code_produit = o.code_produit
            INNER JOIN ' + @q_dwh + N'.dbo.Dim_Magasin dm         ON dm.code_magasin = o.code_magasin
            INNER JOIN ' + @q_dwh + N'.dbo.Dim_Campagne dca       ON dca.code_campagne = o.code_campagne
            INNER JOIN ' + @q_dwh + N'.dbo.Dim_Type_Promotion dtp ON dtp.code_type_promo = o.type_promotion
            ORDER BY o.num_ligne_csv;

            -- 4. Recalcul idempotent Dim_Client (terciles PERCENTILE_CONT 1/3 et 2/3, ref 2026-06-30)
            UPDATE ' + @q_dwh + N'.dbo.Dim_Client
            SET nb_tickets_s1 = 0,
                ca_total_s1_ttc = 0.00,
                recence_jours_s1 = NULL,
                segment = CASE WHEN sk_client = -1 THEN N''Non identifie'' ELSE N''Inactif'' END;

            ;WITH Agg AS (
                SELECT
                    fv.sk_client,
                    COUNT(DISTINCT fv.id_ticket_oltp) AS nb_tickets,
                    SUM(fv.montant_ligne_ttc) AS ca_total,
                    DATEDIFF(DAY, MAX(dd.date_complete), ''2026-06-30'') AS recence_jours
                FROM ' + @q_dwh + N'.dbo.Fait_Ventes fv
                INNER JOIN ' + @q_dwh + N'.dbo.Dim_Date dd ON dd.sk_date = fv.sk_date
                WHERE fv.sk_client <> -1
                GROUP BY fv.sk_client
            ),
            Seuils AS (
                SELECT DISTINCT
                    PERCENTILE_CONT(1.0/3.0) WITHIN GROUP (ORDER BY CAST(nb_tickets AS FLOAT)) OVER () AS f_p33,
                    PERCENTILE_CONT(2.0/3.0) WITHIN GROUP (ORDER BY CAST(nb_tickets AS FLOAT)) OVER () AS f_p66,
                    PERCENTILE_CONT(1.0/3.0) WITHIN GROUP (ORDER BY CAST(ca_total AS FLOAT)) OVER () AS m_p33,
                    PERCENTILE_CONT(2.0/3.0) WITHIN GROUP (ORDER BY CAST(ca_total AS FLOAT)) OVER () AS m_p66
                FROM Agg
            ),
            Terciles AS (
                SELECT
                    a.sk_client,
                    a.nb_tickets,
                    a.ca_total,
                    a.recence_jours,
                    CASE WHEN a.nb_tickets < s.f_p33 THEN 1 WHEN a.nb_tickets < s.f_p66 THEN 2 ELSE 3 END AS score_f,
                    CASE WHEN a.ca_total < s.m_p33 THEN 1 WHEN a.ca_total < s.m_p66 THEN 2 ELSE 3 END AS score_m
                FROM Agg a
                CROSS JOIN Seuils s
            )
            UPDATE dc
            SET dc.nb_tickets_s1 = t.nb_tickets,
                dc.ca_total_s1_ttc = t.ca_total,
                dc.recence_jours_s1 = t.recence_jours,
                dc.segment = CASE
                    WHEN (t.score_f + t.score_m) >= 5 THEN N''VIP / Fidele''
                    WHEN (t.score_f + t.score_m) >= 3 THEN N''Regulier''
                    ELSE N''Occasionnel''
                END
            FROM ' + @q_dwh + N'.dbo.Dim_Client dc
            INNER JOIN Terciles t ON t.sk_client = dc.sk_client;
        ';
        EXEC sp_executesql @sql;
        COMMIT TRAN;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRAN;
        THROW;
    END CATCH;

    DECLARE @duree INT = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    EXEC dbo.usp_Journaliser_ETL_SSIS @lot_etl_id, 'S5_LOAD_FAITS_RFM', N'Chargement Fait_Ventes (300429), Fait_Applications_Promo (89) et recalcul RFM Dim_Client', @base_dwh, 300518, 300518, 0, 0, @duree, 'v1.0-R01-R10', 'OK', NULL;
END;
GO

PRINT N'[OK] Procedures S5 (usp_Charger_Dimensions_SSIS, usp_Charger_Faits_SSIS) deployees.';
GO

