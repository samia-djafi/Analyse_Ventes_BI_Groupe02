/*
   Script    : 11_procedures_faits.sql
   Objectif  : Procedures stockees T-SQL pour charger Fait_Ventes et Fait_Applications_Promo
               avec lookup strict (rejet si non-correspondance), recalcul RFM Dim_Client,
               vue d'exposition [J, J+N] parametrable (etl_config) sans double comptage,
               et reconciliation obligatoire de fin de run.
*/

USE Gr02_Ventes_Staging;
GO

SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

-- 1. Chargement de Fait_Ventes (grain = ligne de ticket)
CREATE OR ALTER PROCEDURE dbo.usp_Charger_Fait_Ventes
    @run_id INT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @t0 DATETIME2(3) = SYSUTCDATETIME();
    DECLARE @nb_lues INT, @nb_chargees INT, @nb_rej INT = 0, @duree INT;

    BEGIN TRY
        BEGIN TRAN;

        DELETE FROM Gr02_Ventes_DWH.dbo.Fait_Ventes;
        IF EXISTS (SELECT 1 FROM Gr02_Ventes_DWH.sys.identity_columns WHERE object_id = OBJECT_ID(N'Gr02_Ventes_DWH.dbo.Fait_Ventes') AND CAST(last_value AS INT) >= 1)
            DBCC CHECKIDENT (N'Gr02_Ventes_DWH.dbo.Fait_Ventes', RESEED, 0) WITH NO_INFOMSGS;

        SELECT @nb_lues = COUNT(*) FROM dbo.propre_LigneVente;

        -- Lookup des 4 dimensions sur cles metier (client NULL -> sk_client = -1)
        -- Rejet explicite si aucune correspondance (jamais de cle inventee ni NULL silencieuse)
        INSERT INTO dbo.rejet_anomalies (run_id, source_nom, num_ligne, code_regle, action, motif, cle_metier, ligne_source_brute)
        SELECT
            @run_id, N'DWH_LOOKUP.Fait_Ventes', lv.id_ligne, 'R11', 'REJETER',
            N'Echec lookup dimension DWH (Date, Produit, Magasin ou Client)',
            CAST(lv.id_ligne AS NVARCHAR(50)),
            CONCAT(lv.id_ligne, ';', t.numero_ticket, ';', p.code_produit, ';', m.code_magasin)
        FROM dbo.propre_LigneVente lv
        INNER JOIN dbo.propre_Ticket t   ON t.id_ticket   = lv.id_ticket
        INNER JOIN dbo.propre_Produit p  ON p.id_produit  = lv.id_produit
        INNER JOIN dbo.propre_Magasin m  ON m.id_magasin  = t.id_magasin
        LEFT  JOIN dbo.propre_Client c   ON c.id_client   = t.id_client
        LEFT  JOIN Gr02_Ventes_DWH.dbo.Dim_Date dd    ON dd.date_complete   = CAST(t.date_heure_ticket AS DATE)
        LEFT  JOIN Gr02_Ventes_DWH.dbo.Dim_Produit dp ON dp.code_produit    = p.code_produit
        LEFT  JOIN Gr02_Ventes_DWH.dbo.Dim_Magasin dm ON dm.code_magasin    = m.code_magasin
        LEFT  JOIN Gr02_Ventes_DWH.dbo.Dim_Client dc  ON dc.code_client     = c.code_client
        WHERE dd.sk_date IS NULL
           OR dp.sk_produit IS NULL
           OR dm.sk_magasin IS NULL
           OR (t.id_client IS NOT NULL AND dc.sk_client IS NULL);
        SET @nb_rej = @@ROWCOUNT;

        INSERT INTO Gr02_Ventes_DWH.dbo.Fait_Ventes WITH (TABLOCK) (
            sk_date, sk_produit, sk_magasin, sk_client,
            id_ligne_oltp, id_ticket_oltp, numero_ticket, mode_paiement,
            quantite, prix_unitaire_applique, prix_catalogue_unitaire,
            montant_ligne_ttc, montant_catalogue_ttc, ecart_prix_ttc
        )
        SELECT
            dd.sk_date,
            dp.sk_produit,
            dm.sk_magasin,
            CASE WHEN t.id_client IS NULL THEN -1 ELSE dc.sk_client END,
            lv.id_ligne,
            t.id_ticket,
            t.numero_ticket,
            t.mode_paiement,
            lv.quantite,
            lv.prix_unitaire_applique,
            dp.prix_catalogue,
            CAST(lv.quantite * lv.prix_unitaire_applique AS DECIMAL(12,2)),
            CAST(lv.quantite * dp.prix_catalogue AS DECIMAL(12,2)),
            CAST(lv.quantite * dp.prix_catalogue AS DECIMAL(12,2)) - CAST(lv.quantite * lv.prix_unitaire_applique AS DECIMAL(12,2))
        FROM dbo.propre_LigneVente lv
        INNER JOIN dbo.propre_Ticket t   ON t.id_ticket   = lv.id_ticket
        INNER JOIN dbo.propre_Produit p  ON p.id_produit  = lv.id_produit
        INNER JOIN dbo.propre_Magasin m  ON m.id_magasin  = t.id_magasin
        LEFT  JOIN dbo.propre_Client c   ON c.id_client   = t.id_client
        INNER JOIN Gr02_Ventes_DWH.dbo.Dim_Date dd    ON dd.date_complete   = CAST(t.date_heure_ticket AS DATE)
        INNER JOIN Gr02_Ventes_DWH.dbo.Dim_Produit dp ON dp.code_produit    = p.code_produit
        INNER JOIN Gr02_Ventes_DWH.dbo.Dim_Magasin dm ON dm.code_magasin    = m.code_magasin
        LEFT  JOIN Gr02_Ventes_DWH.dbo.Dim_Client dc  ON dc.code_client     = c.code_client
        WHERE (t.id_client IS NULL OR dc.sk_client IS NOT NULL)
        ORDER BY lv.id_ligne;

        SET @nb_chargees = @@ROWCOUNT;
        COMMIT;

        SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
        EXEC dbo.usp_Log_Detail @run_id, N'CHARGEMENT_FAIT', N'Fait_Ventes', N'INSERT_LOOKUP',
            @nb_lues, @nb_chargees, 0, 0, @nb_rej, 0, @duree, 'SUCCES', N'Fait_Ventes charge via lookup DWH';
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        DECLARE @msg NVARCHAR(500) = ERROR_MESSAGE();
        EXEC dbo.usp_Log_Detail @run_id, N'CHARGEMENT_FAIT', N'Fait_Ventes', N'INSERT_LOOKUP',
            0, 0, 0, 0, 0, 1, 0, 'ECHEC', @msg;
        THROW;
    END CATCH;
END;
GO

-- 2. Chargement de Fait_Applications_Promo (grain = application CSV)
CREATE OR ALTER PROCEDURE dbo.usp_Charger_Fait_Promos
    @run_id INT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @t0 DATETIME2(3) = SYSUTCDATETIME();
    DECLARE @nb_lues INT, @nb_chargees INT, @nb_rej INT = 0, @duree INT;

    BEGIN TRY
        BEGIN TRAN;

        DELETE FROM Gr02_Ventes_DWH.dbo.Fait_Applications_Promo;
        IF EXISTS (SELECT 1 FROM Gr02_Ventes_DWH.sys.identity_columns WHERE object_id = OBJECT_ID(N'Gr02_Ventes_DWH.dbo.Fait_Applications_Promo') AND CAST(last_value AS INT) >= 1)
            DBCC CHECKIDENT (N'Gr02_Ventes_DWH.dbo.Fait_Applications_Promo', RESEED, 0) WITH NO_INFOMSGS;

        SELECT @nb_lues = COUNT(*) FROM dbo.propre_campagnes_promo;

        -- Rejet explicite si lookup dimension echoue
        INSERT INTO dbo.rejet_anomalies (run_id, source_nom, num_ligne, code_regle, action, motif, cle_metier, ligne_source_brute)
        SELECT
            @run_id, N'DWH_LOOKUP.Fait_Applications_Promo', cp.num_ligne, 'R02', 'REJETER',
            N'Echec lookup dimension DWH (Date, Produit, Magasin, Campagne ou Type)',
            cp.ref_application,
            CONCAT(cp.ref_application, ';', cp.code_produit, ';', cp.code_magasin, ';', cp.date_application)
        FROM dbo.propre_campagnes_promo cp
        LEFT JOIN Gr02_Ventes_DWH.dbo.Dim_Date dd           ON dd.date_complete    = cp.date_application
        LEFT JOIN Gr02_Ventes_DWH.dbo.Dim_Produit dp        ON dp.code_produit     = cp.code_produit
        LEFT JOIN Gr02_Ventes_DWH.dbo.Dim_Magasin dm        ON dm.code_magasin     = cp.code_magasin
        LEFT JOIN Gr02_Ventes_DWH.dbo.Dim_Campagne dca      ON dca.code_campagne   = cp.code_campagne
        LEFT JOIN Gr02_Ventes_DWH.dbo.Dim_Type_Promotion dt ON dt.code_type_promo  = cp.type_promotion
        WHERE dd.sk_date IS NULL
           OR dp.sk_produit IS NULL
           OR dm.sk_magasin IS NULL
           OR dca.sk_campagne IS NULL
           OR dt.sk_type_promo IS NULL;
        SET @nb_rej = @@ROWCOUNT;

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
        ORDER BY cp.num_ligne;

        SET @nb_chargees = @@ROWCOUNT;
        COMMIT;

        SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
        EXEC dbo.usp_Log_Detail @run_id, N'CHARGEMENT_FAIT', N'Fait_Applications_Promo', N'INSERT_LOOKUP',
            @nb_lues, @nb_chargees, 0, 0, @nb_rej, 0, @duree, 'SUCCES', N'Fait_Applications_Promo charge via lookup DWH';
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        DECLARE @msg NVARCHAR(500) = ERROR_MESSAGE();
        EXEC dbo.usp_Log_Detail @run_id, N'CHARGEMENT_FAIT', N'Fait_Applications_Promo', N'INSERT_LOOKUP',
            0, 0, 0, 0, 0, 1, 0, 'ECHEC', @msg;
        THROW;
    END CATCH;
END;
GO

-- 3. Recalcul RFM de Dim_Client (DC-28 / DC-45 : terciles PERCENTILE_CONT sur actifs, sk_client=-1 exclu)
CREATE OR ALTER PROCEDURE dbo.usp_Recalculer_RFM_Clients
    @run_id INT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @t0 DATETIME2(3) = SYSUTCDATETIME();
    DECLARE @nb_maj INT, @duree INT;

    BEGIN TRY
        BEGIN TRAN;

        DECLARE @date_ref DATE = (
            SELECT COALESCE(MAX(dd.date_complete), CAST('2026-06-30' AS DATE))
            FROM Gr02_Ventes_DWH.dbo.Fait_Ventes fv
            INNER JOIN Gr02_Ventes_DWH.dbo.Dim_Date dd ON dd.sk_date = fv.sk_date
        );

        ;WITH Agg AS (
            SELECT
                fv.sk_client,
                COUNT(DISTINCT fv.id_ticket_oltp) AS nb_tickets,
                SUM(fv.montant_ligne_ttc)         AS ca_total,
                DATEDIFF(DAY, MAX(dd.date_complete), @date_ref) AS recence_jours
            FROM Gr02_Ventes_DWH.dbo.Fait_Ventes fv
            INNER JOIN Gr02_Ventes_DWH.dbo.Dim_Date dd ON dd.sk_date = fv.sk_date
            WHERE fv.sk_client <> -1
            GROUP BY fv.sk_client
        ),
        Seuils AS (
            SELECT DISTINCT
                PERCENTILE_CONT(1.0/3.0) WITHIN GROUP (ORDER BY CAST(nb_tickets AS FLOAT)) OVER () AS f_t1,
                PERCENTILE_CONT(2.0/3.0) WITHIN GROUP (ORDER BY CAST(nb_tickets AS FLOAT)) OVER () AS f_t2,
                PERCENTILE_CONT(1.0/3.0) WITHIN GROUP (ORDER BY CAST(ca_total AS FLOAT))   OVER () AS m_t1,
                PERCENTILE_CONT(2.0/3.0) WITHIN GROUP (ORDER BY CAST(ca_total AS FLOAT))   OVER () AS m_t2
            FROM Agg
        ),
        Scores AS (
            SELECT
                a.sk_client,
                a.nb_tickets,
                a.ca_total,
                a.recence_jours,
                (CASE WHEN a.nb_tickets < s.f_t1 THEN 1 WHEN a.nb_tickets < s.f_t2 THEN 2 ELSE 3 END) +
                (CASE WHEN a.ca_total   < s.m_t1 THEN 1 WHEN a.ca_total   < s.m_t2 THEN 2 ELSE 3 END) AS score_fm
            FROM Agg a
            CROSS JOIN Seuils s
        )
        UPDATE dc
        SET nb_tickets_s1    = COALESCE(sc.nb_tickets, 0),
            ca_total_s1_ttc  = COALESCE(sc.ca_total, 0.00),
            recence_jours_s1 = sc.recence_jours,
            segment = CASE
                WHEN sc.sk_client IS NULL THEN N'Inactif'
                WHEN sc.score_fm >= 5     THEN N'VIP / Fidele'
                WHEN sc.score_fm IN (3,4) THEN N'Regulier'
                ELSE N'Occasionnel'
            END
        FROM Gr02_Ventes_DWH.dbo.Dim_Client dc
        LEFT JOIN Scores sc ON sc.sk_client = dc.sk_client
        WHERE dc.sk_client <> -1;

        SET @nb_maj = @@ROWCOUNT;
        COMMIT;

        SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
        EXEC dbo.usp_Log_Detail @run_id, N'RFM_DIM_CLIENT', N'Dim_Client', N'UPDATE_TERCILES_FM',
            @nb_maj, @nb_maj, @nb_maj, 0, 0, 0, @duree, 'SUCCES', N'Segmentation RFM recalculee (sk_client=-1 exclu)';
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        DECLARE @msg NVARCHAR(500) = ERROR_MESSAGE();
        EXEC dbo.usp_Log_Detail @run_id, N'RFM_DIM_CLIENT', N'Dim_Client', N'UPDATE_TERCILES_FM',
            0, 0, 0, 0, 0, 1, 0, 'ECHEC', @msg;
        THROW;
    END CATCH;
END;
GO

-- 4. Vue d'exposition promotionnelle au grain (sk_produit, sk_magasin, sk_date)
--    Fenetre [J, J+N] lue depuis dbo.etl_config (un seul endroit)
CREATE OR ALTER VIEW dbo.v_exposition_promos
AS
SELECT
    fp.sk_produit,
    fp.sk_magasin,
    dd_exp.sk_date,
    COUNT(DISTINCT fp.id_fait_promo) AS nb_promos_actives,
    MAX(fp.remise_pct)               AS remise_pct_max,
    SUM(fp.budget_da)                AS budget_da_expose
FROM Gr02_Ventes_DWH.dbo.Fait_Applications_Promo fp
INNER JOIN Gr02_Ventes_DWH.dbo.Dim_Date dd_j
    ON dd_j.sk_date = fp.sk_date
CROSS JOIN (
    SELECT TRY_CAST(valeur AS INT) AS fenetre_jours
    FROM dbo.etl_config
    WHERE cle = 'FENETRE_PROMO_JOURS'
) cfg
INNER JOIN Gr02_Ventes_DWH.dbo.Dim_Date dd_exp
    ON dd_exp.date_complete BETWEEN dd_j.date_complete
                                AND DATEADD(DAY, COALESCE(cfg.fenetre_jours, 2), dd_j.date_complete)
GROUP BY fp.sk_produit, fp.sk_magasin, dd_exp.sk_date;
GO

-- Vue de rapprochement ventes / promos sans double comptage (agregation au meme grain avant jointure)
CREATE OR ALTER VIEW dbo.v_rapprochement_ventes_promos
AS
WITH VentesGrain AS (
    SELECT
        fv.sk_produit,
        fv.sk_magasin,
        fv.sk_date,
        SUM(fv.quantite)          AS quantite_vendue,
        SUM(fv.montant_ligne_ttc) AS ca_ttc
    FROM Gr02_Ventes_DWH.dbo.Fait_Ventes fv
    GROUP BY fv.sk_produit, fv.sk_magasin, fv.sk_date
)
SELECT
    v.sk_produit,
    v.sk_magasin,
    v.sk_date,
    v.quantite_vendue,
    v.ca_ttc,
    CASE WHEN e.nb_promos_actives IS NOT NULL THEN 1 ELSE 0 END AS est_sous_promo,
    COALESCE(e.nb_promos_actives, 0) AS nb_promos_actives,
    COALESCE(e.remise_pct_max, 0.00) AS remise_pct_max
FROM VentesGrain v
LEFT JOIN dbo.v_exposition_promos e
    ON e.sk_produit = v.sk_produit
   AND e.sk_magasin = v.sk_magasin
   AND e.sk_date    = v.sk_date;
GO

-- 5. Reconciliation obligatoire en fin de run
CREATE OR ALTER PROCEDURE dbo.usp_Reconciliation_Fin_Run
    @run_id INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @t0 DATETIME2(3) = SYSUTCDATETIME();

    DECLARE @oltp_lignes INT, @oltp_qte INT, @oltp_ca DECIMAL(16,2);
    DECLARE @dwh_lignes  INT, @dwh_qte  INT, @dwh_ca  DECIMAL(16,2);
    DECLARE @rej_lv      INT;
    DECLARE @rappr_ca    DECIMAL(16,2), @rappr_qte INT;
    DECLARE @csv_lues    INT, @dwh_promos INT, @csv_corr INT, @csv_quar INT, @csv_rej INT;

    SELECT @oltp_lignes = COUNT(*),
           @oltp_qte    = SUM(quantite),
           @oltp_ca     = SUM(CAST(quantite * prix_unitaire_applique AS DECIMAL(12,2)))
    FROM Gr02_Ventes_OLTP.dbo.LigneVente;

    SELECT @dwh_lignes = COUNT(*),
           @dwh_qte    = SUM(quantite),
           @dwh_ca     = SUM(montant_ligne_ttc)
    FROM Gr02_Ventes_DWH.dbo.Fait_Ventes;

    SELECT @rej_lv = COUNT(*)
    FROM dbo.rejet_anomalies
    WHERE source_nom IN (N'OLTP.LigneVente', N'DWH_LOOKUP.Fait_Ventes');

    SELECT @rappr_qte = SUM(quantite_vendue),
           @rappr_ca  = SUM(ca_ttc)
    FROM dbo.v_rapprochement_ventes_promos;

    SELECT @csv_lues   = COUNT(*) FROM dbo.brut_csv_campagnes_promo;
    SELECT @dwh_promos = COUNT(*) FROM Gr02_Ventes_DWH.dbo.Fait_Applications_Promo;
    SELECT @csv_corr   = COUNT(*) FROM Gr02_Ventes_DWH.dbo.Fait_Applications_Promo WHERE statut_qualite_etl = 'CORRIGEE_ETL';
    SELECT @csv_quar   = COUNT(*) FROM dbo.rejet_anomalies WHERE source_nom = N'CSV_PROMO' AND action = 'QUARANTAINE';
    SELECT @csv_rej    = COUNT(*) FROM dbo.rejet_anomalies WHERE source_nom IN (N'CSV_PROMO', N'DWH_LOOKUP.Fait_Applications_Promo') AND action = 'REJETER';

    IF @oltp_lignes <> (@dwh_lignes + @rej_lv)
        THROW 51020, N'[RECONCILIATION ECHEC] Ecart nombre de lignes OLTP vs Fait_Ventes + rejets.', 1;

    IF @oltp_ca <> @dwh_ca AND @rej_lv = 0
        THROW 51021, N'[RECONCILIATION ECHEC] Ecart montant CA OLTP vs Fait_Ventes.', 1;

    IF @rappr_ca <> @dwh_ca OR @rappr_qte <> @dwh_qte
        THROW 51022, N'[RECONCILIATION ECHEC] Double comptage detecte dans v_rapprochement_ventes_promos.', 1;

    IF @csv_lues <> (@dwh_promos + @csv_quar + @csv_rej)
        THROW 51023, N'[RECONCILIATION ECHEC] Ecart bilan CSV (lues != chargees + quarantaine + rejets).', 1;

    -- Alignement deterministe des compteurs IDENTITY = MAX(cle) (protection contre IDENTITY_CACHE)
    DECLARE @max_id BIGINT;
    SELECT @max_id = ISNULL(MAX(sk_produit), 0) FROM Gr02_Ventes_DWH.dbo.Dim_Produit;
    DBCC CHECKIDENT (N'Gr02_Ventes_DWH.dbo.Dim_Produit', RESEED, @max_id) WITH NO_INFOMSGS;
    SELECT @max_id = ISNULL(MAX(sk_magasin), 0) FROM Gr02_Ventes_DWH.dbo.Dim_Magasin;
    DBCC CHECKIDENT (N'Gr02_Ventes_DWH.dbo.Dim_Magasin', RESEED, @max_id) WITH NO_INFOMSGS;
    SELECT @max_id = ISNULL(MAX(sk_client), 0) FROM Gr02_Ventes_DWH.dbo.Dim_Client;
    DBCC CHECKIDENT (N'Gr02_Ventes_DWH.dbo.Dim_Client', RESEED, @max_id) WITH NO_INFOMSGS;
    SELECT @max_id = ISNULL(MAX(sk_campagne), 0) FROM Gr02_Ventes_DWH.dbo.Dim_Campagne;
    DBCC CHECKIDENT (N'Gr02_Ventes_DWH.dbo.Dim_Campagne', RESEED, @max_id) WITH NO_INFOMSGS;
    SELECT @max_id = ISNULL(MAX(sk_type_promo), 0) FROM Gr02_Ventes_DWH.dbo.Dim_Type_Promotion;
    DBCC CHECKIDENT (N'Gr02_Ventes_DWH.dbo.Dim_Type_Promotion', RESEED, @max_id) WITH NO_INFOMSGS;
    SELECT @max_id = ISNULL(MAX(id_fait_vente), 0) FROM Gr02_Ventes_DWH.dbo.Fait_Ventes;
    DBCC CHECKIDENT (N'Gr02_Ventes_DWH.dbo.Fait_Ventes', RESEED, @max_id) WITH NO_INFOMSGS;
    SELECT @max_id = ISNULL(MAX(id_fait_promo), 0) FROM Gr02_Ventes_DWH.dbo.Fait_Applications_Promo;
    DBCC CHECKIDENT (N'Gr02_Ventes_DWH.dbo.Fait_Applications_Promo', RESEED, @max_id) WITH NO_INFOMSGS;

    -- Realignement du watermark CSV apres un rechargement complet (evite un faux mode INCREMENTAL dans 12_tests_assertifs_etl.sql)
    IF OBJECT_ID(N'dbo.etl_watermark', N'U') IS NOT NULL
    BEGIN
        DECLARE @max_ref_full NVARCHAR(100) = (
            SELECT MAX(ref_application)
            FROM Gr02_Ventes_DWH.dbo.Fait_Applications_Promo
        );
        UPDATE dbo.etl_watermark
        SET dernier_code   = COALESCE(@max_ref_full, N'PRO-000'),
            dernier_run_id = @run_id,
            date_maj       = SYSUTCDATETIME()
        WHERE source_nom = N'CSV_CAMPAGNES_PROMO';
    END;

    DECLARE @duree INT = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    DECLARE @msg NVARCHAR(500) = CONCAT(
        N'Ventes=', @dwh_lignes, N' (CA=', @dwh_ca, N' DA, 0 double comptage) | ',
        N'Promos=', @dwh_promos, N' (dont ', @csv_corr, N' corrigees) + ', @csv_quar, N' quar + ', @csv_rej, N' rej = ', @csv_lues
    );

    EXEC dbo.usp_Log_Detail @run_id, N'RECONCILIATION', N'Gr02_Ventes_DWH', N'CONTROLE_GLOBAL',
        @oltp_lignes, @dwh_lignes, @csv_corr, @csv_quar, @csv_rej, 0, @duree, 'SUCCES', @msg;

    SELECT
        @oltp_lignes AS oltp_lignes, @dwh_lignes AS dwh_lignes, @rej_lv AS rejets_ventes,
        @oltp_ca AS oltp_ca_ttc, @dwh_ca AS dwh_ca_ttc, @rappr_ca AS rapprochement_ca_ttc,
        @csv_lues AS csv_lues, @dwh_promos AS dwh_promos, @csv_corr AS csv_corrigees,
        @csv_quar AS csv_quarantaine, @csv_rej AS csv_rejetees;
END;
GO

PRINT N'[OK] Procedures de chargement des faits, RFM, vue d''exposition et reconciliation creees.';
GO
