/*
   Script    : 09_procedures_qualite.sql
   Objectif  : Procedures stockees T-SQL de nettoyage, validation des regles R01..R12,
               isolation des rejets/quarantaines, journalisation des corrections
               (origine vs corrigee) et alimentation de la zone propre (propre_*).
*/

USE Gr02_Ventes_Staging;
GO

SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

-- 1. Fonction de normalisation ASCII stricte (DC-34) via codes Unicode NCHAR
CREATE OR ALTER FUNCTION dbo.fn_Normaliser_ASCII (@txt NVARCHAR(500))
RETURNS NVARCHAR(500)
AS
BEGIN
    IF @txt IS NULL RETURN NULL;
    DECLARE @s NVARCHAR(500) = LTRIM(RTRIM(@txt));

    -- Minuscules accentuees
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(224), N'a'); -- a grave
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(226), N'a'); -- a circ
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(228), N'a'); -- a trema
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(231), N'c'); -- c cedille
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(232), N'e'); -- e grave
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(233), N'e'); -- e aigu
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(234), N'e'); -- e circ
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(235), N'e'); -- e trema
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(238), N'i'); -- i circ
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(239), N'i'); -- i trema
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(244), N'o'); -- o circ
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(246), N'o'); -- o trema
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(249), N'u'); -- u grave
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(251), N'u'); -- u circ
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(252), N'u'); -- u trema

    -- Majuscules accentuees
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(192), N'A');
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(194), N'A');
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(199), N'C');
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(200), N'E');
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(201), N'E');
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(202), N'E');
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(203), N'E');
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(206), N'I');
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(207), N'I');
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(212), N'O');
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(217), N'U');
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(219), N'U');

    -- Tirets typographiques (en-dash, em-dash)
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(8211), N'-');
    SET @s = REPLACE(@s COLLATE French_BIN2, NCHAR(8212), N'-');

    RETURN @s;
END;
GO

-- 2. Qualite et harmonisation OLTP (brut_oltp_* -> propre_* + rejet_anomalies)
CREATE OR ALTER PROCEDURE dbo.usp_Qualite_OLTP_Vers_Propre
    @run_id INT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @t0 DATETIME2(3);
    DECLARE @nb_lues INT, @nb_chargees INT, @nb_corr INT, @nb_rej INT, @duree INT;

    IF NOT EXISTS (SELECT 1 FROM dbo.brut_oltp_Ticket) OR NOT EXISTS (SELECT 1 FROM dbo.brut_oltp_LigneVente)
        THROW 51015, N'Zone brute Ticket/LigneVente vide : executez Pkg_01_Sources_Staging (extraction) avant Pkg_02_Staging_DWH.', 1;

    -- Purge idempotente des rejets/corrections OLTP et de la zone propre OLTP
    DELETE FROM dbo.rejet_anomalies WHERE source_nom LIKE N'OLTP.%';
    DELETE FROM dbo.log_corrections WHERE source_nom LIKE N'OLTP.%';

    TRUNCATE TABLE dbo.propre_LigneVente;
    TRUNCATE TABLE dbo.propre_Ticket;
    TRUNCATE TABLE dbo.propre_Produit;
    TRUNCATE TABLE dbo.propre_Magasin;
    TRUNCATE TABLE dbo.propre_Client;
    TRUNCATE TABLE dbo.propre_Categorie;
    TRUNCATE TABLE dbo.propre_Zone;

    -- 2.1 Zone
    SET @t0 = SYSUTCDATETIME();
    SELECT @nb_lues = COUNT(*) FROM dbo.brut_oltp_Zone;
    ;WITH DedupZone AS (
        SELECT *,
               ROW_NUMBER() OVER (PARTITION BY UPPER(LTRIM(RTRIM(code_zone))) ORDER BY num_ligne) AS rn
        FROM dbo.brut_oltp_Zone
    )
    INSERT INTO dbo.rejet_anomalies (run_id, source_nom, num_ligne, code_regle, action, motif, cle_metier, ligne_source_brute)
    SELECT @run_id, N'OLTP.Zone', num_ligne, 'R11', 'REJETER',
           N'Identifiant/code zone manquant ou doublon de code_zone',
           code_zone,
           CONCAT(id_zone, ';', code_zone, ';', libelle_zone)
    FROM DedupZone
    WHERE id_zone IS NULL OR NULLIF(LTRIM(RTRIM(code_zone)), '') IS NULL OR rn > 1;

    ;WITH Dedup AS (
        SELECT *, ROW_NUMBER() OVER (PARTITION BY UPPER(LTRIM(RTRIM(code_zone))) ORDER BY num_ligne) AS rn
        FROM dbo.brut_oltp_Zone
        WHERE id_zone IS NOT NULL AND NULLIF(LTRIM(RTRIM(code_zone)), '') IS NOT NULL
    )
    INSERT INTO dbo.propre_Zone (id_zone, code_zone, libelle_zone, run_id)
    SELECT id_zone, UPPER(LTRIM(RTRIM(code_zone))), dbo.fn_Normaliser_ASCII(libelle_zone), @run_id
    FROM Dedup WHERE rn = 1;
    SET @nb_chargees = @@ROWCOUNT;
    SET @nb_rej = @nb_lues - @nb_chargees;
    SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    EXEC dbo.usp_Log_Detail @run_id, N'QUALITE_OLTP', N'propre_Zone', N'NETTOYAGE_VALIDATION', @nb_lues, @nb_chargees, 0, 0, @nb_rej, 0, @duree, 'SUCCES', N'Zone validee et normalisee ASCII';

    -- 2.2 Categorie
    SET @t0 = SYSUTCDATETIME();
    SELECT @nb_lues = COUNT(*) FROM dbo.brut_oltp_Categorie;
    ;WITH DedupCat AS (
        SELECT *,
               ROW_NUMBER() OVER (PARTITION BY UPPER(LTRIM(RTRIM(code_categorie))) ORDER BY num_ligne) AS rn
        FROM dbo.brut_oltp_Categorie
    )
    INSERT INTO dbo.rejet_anomalies (run_id, source_nom, num_ligne, code_regle, action, motif, cle_metier, ligne_source_brute)
    SELECT @run_id, N'OLTP.Categorie', num_ligne, 'R11', 'REJETER',
           N'Identifiant/code categorie manquant ou doublon de code_categorie',
           code_categorie,
           CONCAT(id_categorie, ';', code_categorie, ';', libelle_categorie)
    FROM DedupCat
    WHERE id_categorie IS NULL OR NULLIF(LTRIM(RTRIM(code_categorie)), '') IS NULL OR rn > 1;

    ;WITH Dedup AS (
        SELECT *, ROW_NUMBER() OVER (PARTITION BY UPPER(LTRIM(RTRIM(code_categorie))) ORDER BY num_ligne) AS rn
        FROM dbo.brut_oltp_Categorie
        WHERE id_categorie IS NOT NULL AND NULLIF(LTRIM(RTRIM(code_categorie)), '') IS NOT NULL
    )
    INSERT INTO dbo.propre_Categorie (id_categorie, code_categorie, libelle_categorie, run_id)
    SELECT id_categorie, UPPER(LTRIM(RTRIM(code_categorie))), dbo.fn_Normaliser_ASCII(libelle_categorie), @run_id
    FROM Dedup WHERE rn = 1;
    SET @nb_chargees = @@ROWCOUNT;
    SET @nb_rej = @nb_lues - @nb_chargees;
    SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    EXEC dbo.usp_Log_Detail @run_id, N'QUALITE_OLTP', N'propre_Categorie', N'NETTOYAGE_VALIDATION', @nb_lues, @nb_chargees, 0, 0, @nb_rej, 0, @duree, 'SUCCES', N'Categorie validee et normalisee ASCII';

    -- 2.3 Client
    SET @t0 = SYSUTCDATETIME();
    SELECT @nb_lues = COUNT(*) FROM dbo.brut_oltp_Client;
    INSERT INTO dbo.rejet_anomalies (run_id, source_nom, num_ligne, code_regle, action, motif, cle_metier, ligne_source_brute)
    SELECT @run_id, N'OLTP.Client', num_ligne, 'R11', 'REJETER',
           N'Identifiant, code_client ou date_inscription manquant',
           code_client,
           CONCAT(id_client, ';', code_client, ';', date_inscription)
    FROM dbo.brut_oltp_Client
    WHERE id_client IS NULL
       OR NULLIF(LTRIM(RTRIM(code_client)), '') IS NULL
       OR date_inscription IS NULL;

    INSERT INTO dbo.propre_Client (id_client, code_client, date_inscription, run_id)
    SELECT id_client, UPPER(LTRIM(RTRIM(code_client))), date_inscription, @run_id
    FROM dbo.brut_oltp_Client
    WHERE id_client IS NOT NULL
      AND NULLIF(LTRIM(RTRIM(code_client)), '') IS NOT NULL
      AND date_inscription IS NOT NULL;
    SET @nb_chargees = @@ROWCOUNT;
    SET @nb_rej = @nb_lues - @nb_chargees;
    SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    EXEC dbo.usp_Log_Detail @run_id, N'QUALITE_OLTP', N'propre_Client', N'NETTOYAGE_VALIDATION', @nb_lues, @nb_chargees, 0, 0, @nb_rej, 0, @duree, 'SUCCES', N'Client valide';

    -- 2.4 Magasin
    SET @t0 = SYSUTCDATETIME();
    SELECT @nb_lues = COUNT(*) FROM dbo.brut_oltp_Magasin;
    INSERT INTO dbo.rejet_anomalies (run_id, source_nom, num_ligne, code_regle, action, motif, cle_metier, ligne_source_brute)
    SELECT @run_id, N'OLTP.Magasin', m.num_ligne, 'R11', 'REJETER',
           N'Identifiant manquant, surface_m2 <= 0 ou zone inexistante',
           m.code_magasin,
           CONCAT(m.id_magasin, ';', m.code_magasin, ';', m.surface_m2, ';', m.id_zone)
    FROM dbo.brut_oltp_Magasin m
    LEFT JOIN dbo.propre_Zone z ON z.id_zone = m.id_zone
    WHERE m.id_magasin IS NULL OR m.surface_m2 IS NULL OR m.surface_m2 <= 0 OR z.id_zone IS NULL;

    INSERT INTO dbo.propre_Magasin (id_magasin, code_magasin, nom_magasin, ville, surface_m2, date_ouverture, id_zone, run_id)
    SELECT m.id_magasin, UPPER(LTRIM(RTRIM(m.code_magasin))),
           dbo.fn_Normaliser_ASCII(m.nom_magasin), dbo.fn_Normaliser_ASCII(m.ville),
           m.surface_m2, m.date_ouverture, m.id_zone, @run_id
    FROM dbo.brut_oltp_Magasin m
    INNER JOIN dbo.propre_Zone z ON z.id_zone = m.id_zone
    WHERE m.id_magasin IS NOT NULL AND m.surface_m2 > 0;
    SET @nb_chargees = @@ROWCOUNT;
    SET @nb_rej = @nb_lues - @nb_chargees;
    SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    EXEC dbo.usp_Log_Detail @run_id, N'QUALITE_OLTP', N'propre_Magasin', N'NETTOYAGE_VALIDATION', @nb_lues, @nb_chargees, 0, 0, @nb_rej, 0, @duree, 'SUCCES', N'Magasin valide et normalise ASCII';

    -- 2.5 Produit
    SET @t0 = SYSUTCDATETIME();
    SELECT @nb_lues = COUNT(*) FROM dbo.brut_oltp_Produit;
    INSERT INTO dbo.rejet_anomalies (run_id, source_nom, num_ligne, code_regle, action, motif, cle_metier, ligne_source_brute)
    SELECT @run_id, N'OLTP.Produit', p.num_ligne, 'R11', 'REJETER',
           N'Identifiant manquant, prix_catalogue <= 0 ou categorie inexistante',
           p.code_produit,
           CONCAT(p.id_produit, ';', p.code_produit, ';', p.prix_catalogue, ';', p.id_categorie)
    FROM dbo.brut_oltp_Produit p
    LEFT JOIN dbo.propre_Categorie c ON c.id_categorie = p.id_categorie
    WHERE p.id_produit IS NULL OR p.prix_catalogue IS NULL OR p.prix_catalogue <= 0 OR c.id_categorie IS NULL;

    INSERT INTO dbo.propre_Produit (id_produit, code_produit, libelle_produit, prix_catalogue, actif, id_categorie, run_id)
    SELECT p.id_produit, UPPER(LTRIM(RTRIM(p.code_produit))),
           dbo.fn_Normaliser_ASCII(p.libelle_produit), p.prix_catalogue, p.actif, p.id_categorie, @run_id
    FROM dbo.brut_oltp_Produit p
    INNER JOIN dbo.propre_Categorie c ON c.id_categorie = p.id_categorie
    WHERE p.id_produit IS NOT NULL AND p.prix_catalogue > 0;
    SET @nb_chargees = @@ROWCOUNT;
    SET @nb_rej = @nb_lues - @nb_chargees;
    SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    EXEC dbo.usp_Log_Detail @run_id, N'QUALITE_OLTP', N'propre_Produit', N'NETTOYAGE_VALIDATION', @nb_lues, @nb_chargees, 0, 0, @nb_rej, 0, @duree, 'SUCCES', N'Produit valide et normalise ASCII';

    -- 2.6 Ticket (bornes S1 2026, FK Magasin/Client, normalisation mode_paiement Espèces -> Especes)
    SET @t0 = SYSUTCDATETIME();
    SELECT @nb_lues = COUNT(*) FROM dbo.brut_oltp_Ticket;

    -- Rejets eventuels Ticket
    INSERT INTO dbo.rejet_anomalies (run_id, source_nom, num_ligne, code_regle, action, motif, cle_metier, ligne_source_brute)
    SELECT @run_id, N'OLTP.Ticket', t.num_ligne, 'R11', 'REJETER',
           N'Date hors S1 2026, magasin/client inexistant ou mode paiement invalide',
           t.numero_ticket,
           CONCAT(t.id_ticket, ';', t.numero_ticket, ';', t.date_heure_ticket, ';', t.mode_paiement)
    FROM dbo.brut_oltp_Ticket t
    LEFT JOIN dbo.propre_Magasin m ON m.id_magasin = t.id_magasin
    LEFT JOIN dbo.propre_Client c ON c.id_client = t.id_client
    WHERE t.date_heure_ticket < '2026-01-01'
       OR t.date_heure_ticket >= '2026-07-01'
       OR m.id_magasin IS NULL
       OR (t.id_client IS NOT NULL AND c.id_client IS NULL)
       OR REPLACE(LTRIM(RTRIM(t.mode_paiement)) COLLATE French_BIN2, NCHAR(232), N'e') NOT IN (N'Especes', N'Carte bancaire', N'Paiement mobile');
    SET @nb_rej = @@ROWCOUNT;

    INSERT INTO dbo.propre_Ticket WITH (TABLOCK) (id_ticket, numero_ticket, date_heure_ticket, mode_paiement, id_magasin, id_client, run_id)
    SELECT t.id_ticket,
           UPPER(LTRIM(RTRIM(t.numero_ticket))),
           t.date_heure_ticket,
           REPLACE(LTRIM(RTRIM(t.mode_paiement)) COLLATE French_BIN2, NCHAR(232), N'e'),
           t.id_magasin,
           t.id_client,
           @run_id
    FROM dbo.brut_oltp_Ticket t
    INNER JOIN dbo.propre_Magasin m ON m.id_magasin = t.id_magasin
    LEFT JOIN dbo.propre_Client c ON c.id_client = t.id_client
    WHERE t.date_heure_ticket >= '2026-01-01'
      AND t.date_heure_ticket < '2026-07-01'
      AND (t.id_client IS NULL OR c.id_client IS NOT NULL)
      AND REPLACE(LTRIM(RTRIM(t.mode_paiement)) COLLATE French_BIN2, NCHAR(232), N'e') IN (N'Especes', N'Carte bancaire', N'Paiement mobile');
    SET @nb_chargees = @@ROWCOUNT;

    SELECT @nb_corr = COUNT(*) FROM dbo.brut_oltp_Ticket
    WHERE mode_paiement COLLATE French_BIN2 <> REPLACE(LTRIM(RTRIM(mode_paiement)) COLLATE French_BIN2, NCHAR(232), N'e');

    IF @nb_corr > 0
        INSERT INTO dbo.log_corrections (run_id, source_nom, num_ligne, code_regle, cle_metier, colonne_corrigee, valeur_origine, valeur_corrigee)
        VALUES (@run_id, N'OLTP.Ticket', NULL, 'R12', N'AGREGAT_MODE_PAIEMENT', N'mode_paiement', N'Especes (avec accent)', CONCAT(N'Especes (', @nb_corr, N' tickets normalises ASCII)'));

    SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    EXEC dbo.usp_Log_Detail @run_id, N'QUALITE_OLTP', N'propre_Ticket', N'NETTOYAGE_VALIDATION', @nb_lues, @nb_chargees, @nb_corr, 0, @nb_rej, 0, @duree, 'SUCCES', N'Tickets valides S1 2026 et mode_paiement ASCII';

    -- 2.7 LigneVente (quantite >= 1, prix > 0, FK Ticket/Produit)
    SET @t0 = SYSUTCDATETIME();
    SELECT @nb_lues = COUNT(*) FROM dbo.brut_oltp_LigneVente;

    INSERT INTO dbo.rejet_anomalies (run_id, source_nom, num_ligne, code_regle, action, motif, cle_metier, ligne_source_brute)
    SELECT @run_id, N'OLTP.LigneVente', l.num_ligne, 'R11', 'REJETER',
           N'Quantite <= 0, prix <= 0 ou FK Ticket/Produit invalide',
           CAST(l.id_ligne AS NVARCHAR(50)),
           CONCAT(l.id_ligne, ';', l.id_ticket, ';', l.id_produit, ';', l.quantite, ';', l.prix_unitaire_applique)
    FROM dbo.brut_oltp_LigneVente l
    LEFT JOIN dbo.propre_Ticket t ON t.id_ticket = l.id_ticket
    LEFT JOIN dbo.propre_Produit p ON p.id_produit = l.id_produit
    WHERE l.quantite IS NULL OR l.quantite < 1
       OR l.prix_unitaire_applique IS NULL OR l.prix_unitaire_applique <= 0
       OR t.id_ticket IS NULL OR p.id_produit IS NULL;
    SET @nb_rej = @@ROWCOUNT;

    INSERT INTO dbo.propre_LigneVente WITH (TABLOCK) (id_ligne, id_ticket, id_produit, quantite, prix_unitaire_applique, run_id)
    SELECT l.id_ligne, l.id_ticket, l.id_produit, l.quantite, l.prix_unitaire_applique, @run_id
    FROM dbo.brut_oltp_LigneVente l
    INNER JOIN dbo.propre_Ticket t ON t.id_ticket = l.id_ticket
    INNER JOIN dbo.propre_Produit p ON p.id_produit = l.id_produit
    WHERE l.quantite >= 1 AND l.prix_unitaire_applique > 0;
    SET @nb_chargees = @@ROWCOUNT;

    SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    EXEC dbo.usp_Log_Detail @run_id, N'QUALITE_OLTP', N'propre_LigneVente', N'NETTOYAGE_VALIDATION', @nb_lues, @nb_chargees, 0, 0, @nb_rej, 0, @duree, 'SUCCES', N'Lignes de vente validees';
END;
GO

-- 3. Qualite et harmonisation CSV (brut_csv_campagnes_promo -> propre_campagnes_promo + rejet_anomalies + log_corrections)
CREATE OR ALTER PROCEDURE dbo.usp_Qualite_CSV_Vers_Propre
    @run_id           INT,
    @mode_incremental BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    SET DATEFORMAT ymd;

    DECLARE @t0 DATETIME2(3) = SYSUTCDATETIME();
    DECLARE @nb_lues INT, @nb_chargees INT, @nb_corr INT, @nb_quar INT, @nb_rej INT, @duree INT;

    IF @mode_incremental = 0
    BEGIN
        DELETE FROM dbo.rejet_anomalies WHERE source_nom = N'CSV_PROMO';
        DELETE FROM dbo.log_corrections WHERE source_nom = N'CSV_PROMO';
    END
    ELSE
    BEGIN
        DELETE FROM dbo.rejet_anomalies WHERE source_nom = N'CSV_PROMO' AND run_id = @run_id;
        DELETE FROM dbo.log_corrections WHERE source_nom = N'CSV_PROMO' AND run_id = @run_id;
    END;
    TRUNCATE TABLE dbo.propre_campagnes_promo;

    SELECT @nb_lues = COUNT(*) FROM dbo.brut_csv_campagnes_promo;

    -- Etape intermediaire en table temporaire pour evaluer chaque regle R01..R10
    CREATE TABLE #eval (
        num_ligne          INT           NOT NULL,
        ref_raw            NVARCHAR(100) NULL,
        prd_raw            NVARCHAR(100) NULL,
        mag_raw            NVARCHAR(100) NULL,
        dt_raw             NVARCHAR(100) NULL,
        camp_raw           NVARCHAR(100) NULL,
        type_raw           NVARCHAR(100) NULL,
        remise_raw         NVARCHAR(100) NULL,
        budget_raw         NVARCHAR(100) NULL,
        ref_clean          VARCHAR(20)   NULL,
        prd_clean          VARCHAR(10)   NULL,
        mag_clean          VARCHAR(10)   NULL,
        dt_clean           DATE          NULL,
        camp_clean         VARCHAR(20)   NULL,
        type_clean         NVARCHAR(40)  NULL,
        remise_clean       DECIMAL(5,2)  NULL,
        budget_clean       DECIMAL(12,2) NULL,
        ligne_brute        NVARCHAR(MAX) NULL,
        cnt_ref            INT           NOT NULL DEFAULT (1),
        cnt_sem            INT           NOT NULL DEFAULT (1),
        est_remise_decimale BIT          NOT NULL DEFAULT (0),
        prd_existe         BIT           NOT NULL DEFAULT (0),
        mag_existe         BIT           NOT NULL DEFAULT (0),
        est_date_ambigue   BIT           NOT NULL DEFAULT (0),
        est_date_corrigee  BIT           NOT NULL DEFAULT (0),
        est_code_corrige   BIT           NOT NULL DEFAULT (0),
        est_num_corrige    BIT           NOT NULL DEFAULT (0),
        est_ligne_vide     BIT           NOT NULL DEFAULT (0),
        code_regle_anom    VARCHAR(10)   NULL,
        action_anom        VARCHAR(20)   NULL,
        motif_anom         NVARCHAR(300) NULL
    );

    INSERT INTO #eval (
        num_ligne, ref_raw, prd_raw, mag_raw, dt_raw, camp_raw, type_raw, remise_raw, budget_raw,
        ref_clean, prd_clean, mag_clean, camp_clean, type_clean, ligne_brute
    )
    SELECT
        b.num_ligne,
        b.ref_application, b.code_produit, b.code_magasin, b.date_application,
        b.code_campagne, b.type_promotion, b.remise_pct, b.budget_da,
        UPPER(LTRIM(RTRIM(b.ref_application))),
        UPPER(LTRIM(RTRIM(b.code_produit))),
        UPPER(LTRIM(RTRIM(b.code_magasin))),
        UPPER(LTRIM(RTRIM(b.code_campagne))),
        dbo.fn_Normaliser_ASCII(b.type_promotion),
        CONCAT(b.ref_application, ';', b.code_produit, ';', b.code_magasin, ';', b.date_application, ';',
               b.code_campagne, ';', b.type_promotion, ';', b.remise_pct, ';', b.budget_da)
    FROM dbo.brut_csv_campagnes_promo b;

    -- Marquage explicite des lignes entierement vides (evite le faux doublon R01)
    UPDATE #eval
    SET est_ligne_vide = 1
    WHERE NULLIF(LTRIM(RTRIM(ISNULL(ref_raw, N''))), N'') IS NULL
      AND NULLIF(LTRIM(RTRIM(ISNULL(prd_raw, N''))), N'') IS NULL
      AND NULLIF(LTRIM(RTRIM(ISNULL(mag_raw, N''))), N'') IS NULL
      AND NULLIF(LTRIM(RTRIM(ISNULL(dt_raw, N''))), N'') IS NULL
      AND NULLIF(LTRIM(RTRIM(ISNULL(camp_raw, N''))), N'') IS NULL
      AND NULLIF(LTRIM(RTRIM(ISNULL(type_raw, N''))), N'') IS NULL
      AND NULLIF(LTRIM(RTRIM(ISNULL(remise_raw, N''))), N'') IS NULL
      AND NULLIF(LTRIM(RTRIM(ISNULL(budget_raw, N''))), N'') IS NULL;

    -- Comptage doublons Ref_Application (R01) - hors lignes vides
    UPDATE e
    SET cnt_ref = d.cnt
    FROM #eval e
    INNER JOIN (
        SELECT ref_clean, COUNT(*) AS cnt
        FROM #eval
        WHERE est_ligne_vide = 0
          AND NULLIF(ref_clean, '') IS NOT NULL
        GROUP BY ref_clean
    ) d ON d.ref_clean = e.ref_clean;

    -- Verification referentiels OLTP (coherence OLTP / CSV, avec fallback DWH en mode incremental)
    UPDATE e SET prd_existe = 1 FROM #eval e INNER JOIN dbo.propre_Produit p ON p.code_produit = e.prd_clean;
    UPDATE e SET mag_existe = 1 FROM #eval e INNER JOIN dbo.propre_Magasin m ON m.code_magasin = e.mag_clean;
    IF @mode_incremental = 1
    BEGIN
        UPDATE e SET prd_existe = 1
        FROM #eval e
        INNER JOIN Gr02_Ventes_DWH.dbo.Dim_Produit dp ON dp.code_produit = e.prd_clean AND dp.sk_produit <> -1
        WHERE e.prd_existe = 0;

        UPDATE e SET mag_existe = 1
        FROM #eval e
        INNER JOIN Gr02_Ventes_DWH.dbo.Dim_Magasin dm ON dm.code_magasin = e.mag_clean AND dm.sk_magasin <> -1
        WHERE e.mag_existe = 0;
    END;

    -- Detection correction casse/espaces (incl. espaces de fin via DATALENGTH) sur codes metier (R04)
    UPDATE #eval
    SET est_code_corrige = 1
    WHERE (ISNULL(prd_raw, N'') COLLATE French_BIN2 <> CAST(ISNULL(prd_clean, '') AS NVARCHAR(100)) COLLATE French_BIN2)
       OR (DATALENGTH(ISNULL(prd_raw, N'')) <> DATALENGTH(CAST(ISNULL(prd_clean, '') AS NVARCHAR(100))))
       OR (ISNULL(mag_raw, N'') COLLATE French_BIN2 <> CAST(ISNULL(mag_clean, '') AS NVARCHAR(100)) COLLATE French_BIN2)
       OR (DATALENGTH(ISNULL(mag_raw, N'')) <> DATALENGTH(CAST(ISNULL(mag_clean, '') AS NVARCHAR(100))))
       OR (ISNULL(ref_raw, N'') COLLATE French_BIN2 <> CAST(ISNULL(ref_clean, '') AS NVARCHAR(100)) COLLATE French_BIN2)
       OR (DATALENGTH(ISNULL(ref_raw, N'')) <> DATALENGTH(CAST(ISNULL(ref_clean, '') AS NVARCHAR(100))))
       OR (ISNULL(camp_raw, N'') COLLATE French_BIN2 <> CAST(ISNULL(camp_clean, '') AS NVARCHAR(100)) COLLATE French_BIN2)
       OR (DATALENGTH(ISNULL(camp_raw, N'')) <> DATALENGTH(CAST(ISNULL(camp_clean, '') AS NVARCHAR(100))));

    -- Parsing dates :
    -- 1) Format ISO YYYY-MM-DD
    UPDATE #eval
    SET dt_clean = TRY_CONVERT(DATE, LTRIM(RTRIM(dt_raw)), 23)
    WHERE LTRIM(RTRIM(dt_raw)) LIKE '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]';

    -- 2) Format non ISO YYYY/MM/DD (R06)
    UPDATE #eval
    SET dt_clean = TRY_CONVERT(DATE, REPLACE(LTRIM(RTRIM(dt_raw)), '/', '-'), 23),
        est_date_corrigee = CASE WHEN TRY_CONVERT(DATE, REPLACE(LTRIM(RTRIM(dt_raw)), '/', '-'), 23) IS NOT NULL THEN 1 ELSE 0 END
    WHERE dt_clean IS NULL
      AND LTRIM(RTRIM(dt_raw)) LIKE '[0-9][0-9][0-9][0-9]/[0-9][0-9]/[0-9][0-9]';

    -- 3) Format JJ/MM/AAAA ou JJ-MM-AAAA
    --    Si JJ <= 12 et MM <= 12 : date ambigue (R10) -> quarantaine
    --    Si JJ > 12 : format JJ-MM-AAAA non ambigu (R06) -> TRY_CONVERT(DATE, ..., 105)
    UPDATE #eval
    SET est_date_ambigue = 1
    WHERE dt_clean IS NULL
      AND (LTRIM(RTRIM(dt_raw)) LIKE '[0-9][0-9]/[0-9][0-9]/[0-9][0-9][0-9][0-9]'
        OR LTRIM(RTRIM(dt_raw)) LIKE '[0-9][0-9]-[0-9][0-9]-[0-9][0-9][0-9][0-9]')
      AND TRY_CAST(LEFT(LTRIM(RTRIM(dt_raw)), 2) AS INT) BETWEEN 1 AND 12
      AND TRY_CAST(SUBSTRING(LTRIM(RTRIM(dt_raw)), 4, 2) AS INT) BETWEEN 1 AND 12;

    UPDATE #eval
    SET dt_clean = TRY_CONVERT(DATE, REPLACE(LTRIM(RTRIM(dt_raw)), '/', '-'), 105),
        est_date_corrigee = CASE WHEN TRY_CONVERT(DATE, REPLACE(LTRIM(RTRIM(dt_raw)), '/', '-'), 105) IS NOT NULL THEN 1 ELSE 0 END
    WHERE dt_clean IS NULL
      AND est_date_ambigue = 0
      AND (LTRIM(RTRIM(dt_raw)) LIKE '[0-9][0-9]/[0-9][0-9]/[0-9][0-9][0-9][0-9]'
        OR LTRIM(RTRIM(dt_raw)) LIKE '[0-9][0-9]-[0-9][0-9]-[0-9][0-9][0-9][0-9]');

    -- Parsing numeriques (remise_pct entre 0 et 100 uniquement, budget_da >= 0)
    UPDATE #eval
    SET remise_clean = CASE
            WHEN NULLIF(LTRIM(RTRIM(remise_raw)), '') IS NULL THEN NULL
            WHEN TRY_CAST(REPLACE(REPLACE(LTRIM(RTRIM(remise_raw)), ' ', ''), ',', '.') AS DECIMAL(12,2)) BETWEEN 0 AND 100
                THEN TRY_CAST(REPLACE(REPLACE(LTRIM(RTRIM(remise_raw)), ' ', ''), ',', '.') AS DECIMAL(5,2))
            ELSE NULL
        END,
        budget_clean = CASE
            WHEN NULLIF(LTRIM(RTRIM(budget_raw)), '') IS NULL THEN NULL
            WHEN TRY_CAST(REPLACE(REPLACE(LTRIM(RTRIM(budget_raw)), ' ', ''), ',', '.') AS DECIMAL(12,2)) >= 0
                THEN TRY_CAST(REPLACE(REPLACE(LTRIM(RTRIM(budget_raw)), ' ', ''), ',', '.') AS DECIMAL(12,2))
            ELSE NULL
        END,
        est_remise_decimale = CASE
            WHEN TRY_CAST(REPLACE(REPLACE(LTRIM(RTRIM(remise_raw)), ' ', ''), ',', '.') AS DECIMAL(12,4)) > 0
             AND TRY_CAST(REPLACE(REPLACE(LTRIM(RTRIM(remise_raw)), ' ', ''), ',', '.') AS DECIMAL(12,4)) < 1
                THEN 1
            ELSE 0
        END,
        est_num_corrige = CASE
            WHEN (
                TRY_CAST(REPLACE(REPLACE(LTRIM(RTRIM(remise_raw)), ' ', ''), ',', '.') AS DECIMAL(12,2)) BETWEEN 0 AND 100
                AND (CHARINDEX(N',', ISNULL(remise_raw, N'')) > 0 OR CHARINDEX(N' ', LTRIM(RTRIM(ISNULL(remise_raw, N'')))) > 0)
            )
            OR (
                TRY_CAST(REPLACE(REPLACE(LTRIM(RTRIM(budget_raw)), ' ', ''), ',', '.') AS DECIMAL(12,2)) >= 0
                AND (CHARINDEX(N',', ISNULL(budget_raw, N'')) > 0 OR CHARINDEX(N' ', LTRIM(RTRIM(ISNULL(budget_raw, N'')))) > 0)
            )
                THEN 1
            ELSE 0
        END;

    -- Comptage doublons semantiques (Produit, Magasin, Date_Application) (R01 etendu)
    UPDATE e
    SET cnt_sem = d.cnt
    FROM #eval e
    INNER JOIN (
        SELECT prd_clean, mag_clean, dt_clean, COUNT(*) AS cnt
        FROM #eval
        WHERE dt_clean IS NOT NULL
          AND NULLIF(prd_clean, '') IS NOT NULL
          AND NULLIF(mag_clean, '') IS NOT NULL
        GROUP BY prd_clean, mag_clean, dt_clean
    ) d ON d.prd_clean = e.prd_clean AND d.mag_clean = e.mag_clean AND d.dt_clean = e.dt_clean;

    -- Attribution de la regle d'anomalie (priorite deterministe)
    UPDATE #eval
    SET code_regle_anom = CASE
            WHEN est_ligne_vide = 1 THEN 'R05'
            WHEN NULLIF(ref_clean, '') IS NULL THEN 'R05'
            WHEN cnt_ref > 1 THEN 'R01'
            WHEN NULLIF(prd_clean, '') IS NULL OR prd_existe = 0 THEN 'R02'
            WHEN NULLIF(mag_clean, '') IS NULL OR mag_existe = 0 THEN 'R03'
            WHEN est_date_ambigue = 1 THEN 'R10'
            WHEN dt_clean IS NULL OR dt_clean < '2026-01-01' OR dt_clean > '2026-06-30' THEN 'R05'
            WHEN cnt_sem > 1 THEN 'R01'
            WHEN remise_clean IS NULL OR est_remise_decimale = 1 THEN 'R09'
            WHEN NULLIF(camp_clean, '') IS NULL OR camp_clean NOT LIKE 'CAMP-[0-9][0-9]' THEN 'R07'
            WHEN NULLIF(type_clean, N'') IS NULL
              OR type_clean NOT IN (N'Coupon', N'Fidelite', N'Offre speciale', N'Remise') THEN 'R07'
            WHEN budget_clean IS NULL THEN 'R08'
            ELSE NULL
        END;

    UPDATE e
    SET action_anom = CASE
            WHEN e.est_remise_decimale = 1 AND e.code_regle_anom = 'R09' THEN 'QUARANTAINE'
            WHEN e.est_ligne_vide = 1 OR (NULLIF(e.ref_clean, '') IS NULL AND e.code_regle_anom = 'R05') THEN 'REJETER'
            ELSE r.action
        END,
        motif_anom = CASE
            WHEN e.est_ligne_vide = 1
                THEN N'Ligne CSV entierement vide'
            WHEN NULLIF(e.ref_clean, '') IS NULL AND e.code_regle_anom = 'R05'
                THEN N'Ref_Application manquante ou vide'
            WHEN e.cnt_sem > 1 AND e.cnt_ref = 1 AND e.code_regle_anom = 'R01'
                THEN N'Doublon semantique sur (Code_Produit, Code_Magasin, Date_Application) sous deux Ref_Application distinctes'
            WHEN e.est_remise_decimale = 1 AND e.code_regle_anom = 'R09'
                THEN N'Remise_Pct ambigue dans ]0 ; 1[ (ratio decimal ex: 0.15 au lieu de 15 %)'
            WHEN e.code_regle_anom = 'R07' AND NULLIF(e.camp_clean, '') IS NOT NULL AND e.camp_clean NOT LIKE 'CAMP-[0-9][0-9]'
                THEN N'Code_Campagne hors format autorise (attendu : CAMP-XX)'
            WHEN e.code_regle_anom = 'R07' AND (NULLIF(e.type_clean, N'') IS NULL OR e.type_clean NOT IN (N'Coupon', N'Fidelite', N'Offre speciale', N'Remise'))
                THEN N'Type_Promotion manquant ou hors domaine autorise (Coupon, Fidelite, Offre speciale, Remise)'
            ELSE r.description
        END
    FROM #eval e
    INNER JOIN dbo.ref_regles_qualite r ON r.code_regle = e.code_regle_anom;

    -- Insertion dans la zone rejets (quarantaine + rejets)
    INSERT INTO dbo.rejet_anomalies (run_id, source_nom, num_ligne, code_regle, action, motif, cle_metier, ligne_source_brute)
    SELECT @run_id, N'CSV_PROMO', num_ligne, code_regle_anom, action_anom, motif_anom, ref_clean, ligne_brute
    FROM #eval
    WHERE code_regle_anom IS NOT NULL
    ORDER BY num_ligne;

    -- Journalisation des corrections (valeur d'origine et valeur corrigee) separement par colonne
    INSERT INTO dbo.log_corrections (run_id, source_nom, num_ligne, code_regle, cle_metier, colonne_corrigee, valeur_origine, valeur_corrigee)
    SELECT @run_id, N'CSV_PROMO', num_ligne, 'R04', ref_clean, N'code_produit', prd_raw, prd_clean
    FROM #eval
    WHERE code_regle_anom IS NULL
      AND ((ISNULL(prd_raw, N'') COLLATE French_BIN2 <> CAST(ISNULL(prd_clean, '') AS NVARCHAR(100)) COLLATE French_BIN2)
        OR (DATALENGTH(ISNULL(prd_raw, N'')) <> DATALENGTH(CAST(ISNULL(prd_clean, '') AS NVARCHAR(100)))));

    INSERT INTO dbo.log_corrections (run_id, source_nom, num_ligne, code_regle, cle_metier, colonne_corrigee, valeur_origine, valeur_corrigee)
    SELECT @run_id, N'CSV_PROMO', num_ligne, 'R04', ref_clean, N'code_magasin', mag_raw, mag_clean
    FROM #eval
    WHERE code_regle_anom IS NULL
      AND ((ISNULL(mag_raw, N'') COLLATE French_BIN2 <> CAST(ISNULL(mag_clean, '') AS NVARCHAR(100)) COLLATE French_BIN2)
        OR (DATALENGTH(ISNULL(mag_raw, N'')) <> DATALENGTH(CAST(ISNULL(mag_clean, '') AS NVARCHAR(100)))));

    INSERT INTO dbo.log_corrections (run_id, source_nom, num_ligne, code_regle, cle_metier, colonne_corrigee, valeur_origine, valeur_corrigee)
    SELECT @run_id, N'CSV_PROMO', num_ligne, 'R04', ref_clean, N'ref_application', ref_raw, ref_clean
    FROM #eval
    WHERE code_regle_anom IS NULL
      AND ((ISNULL(ref_raw, N'') COLLATE French_BIN2 <> CAST(ISNULL(ref_clean, '') AS NVARCHAR(100)) COLLATE French_BIN2)
        OR (DATALENGTH(ISNULL(ref_raw, N'')) <> DATALENGTH(CAST(ISNULL(ref_clean, '') AS NVARCHAR(100)))));

    INSERT INTO dbo.log_corrections (run_id, source_nom, num_ligne, code_regle, cle_metier, colonne_corrigee, valeur_origine, valeur_corrigee)
    SELECT @run_id, N'CSV_PROMO', num_ligne, 'R04', ref_clean, N'code_campagne', camp_raw, camp_clean
    FROM #eval
    WHERE code_regle_anom IS NULL
      AND ((ISNULL(camp_raw, N'') COLLATE French_BIN2 <> CAST(ISNULL(camp_clean, '') AS NVARCHAR(100)) COLLATE French_BIN2)
        OR (DATALENGTH(ISNULL(camp_raw, N'')) <> DATALENGTH(CAST(ISNULL(camp_clean, '') AS NVARCHAR(100)))));

    INSERT INTO dbo.log_corrections (run_id, source_nom, num_ligne, code_regle, cle_metier, colonne_corrigee, valeur_origine, valeur_corrigee)
    SELECT @run_id, N'CSV_PROMO', num_ligne, 'R04', ref_clean, N'remise_pct', remise_raw, CAST(remise_clean AS NVARCHAR(40))
    FROM #eval
    WHERE code_regle_anom IS NULL
      AND (CHARINDEX(N',', ISNULL(remise_raw, N'')) > 0 OR CHARINDEX(N' ', LTRIM(RTRIM(ISNULL(remise_raw, N'')))) > 0);

    INSERT INTO dbo.log_corrections (run_id, source_nom, num_ligne, code_regle, cle_metier, colonne_corrigee, valeur_origine, valeur_corrigee)
    SELECT @run_id, N'CSV_PROMO', num_ligne, 'R04', ref_clean, N'budget_da', budget_raw, CAST(budget_clean AS NVARCHAR(40))
    FROM #eval
    WHERE code_regle_anom IS NULL
      AND (CHARINDEX(N',', ISNULL(budget_raw, N'')) > 0 OR CHARINDEX(N' ', LTRIM(RTRIM(ISNULL(budget_raw, N'')))) > 0);

    INSERT INTO dbo.log_corrections (run_id, source_nom, num_ligne, code_regle, cle_metier, colonne_corrigee, valeur_origine, valeur_corrigee)
    SELECT @run_id, N'CSV_PROMO', num_ligne, 'R06', ref_clean, N'date_application', dt_raw, CONVERT(VARCHAR(10), dt_clean, 23)
    FROM #eval
    WHERE code_regle_anom IS NULL AND est_date_corrigee = 1;

    INSERT INTO dbo.log_corrections (run_id, source_nom, num_ligne, code_regle, cle_metier, colonne_corrigee, valeur_origine, valeur_corrigee)
    SELECT @run_id, N'CSV_PROMO', num_ligne, 'R12', ref_clean, N'type_promotion', type_raw, type_clean
    FROM #eval
    WHERE code_regle_anom IS NULL AND (type_raw COLLATE French_BIN2 <> type_clean COLLATE French_BIN2);

    -- Insertion dans la zone propre (propre_campagnes_promo)
    -- Note : R12 (normalisation ASCII) est trace dans log_corrections sans basculer VALIDE_BRUT en CORRIGEE_ETL
    INSERT INTO dbo.propre_campagnes_promo (
        ref_application, code_produit, code_magasin, date_application,
        code_campagne, type_promotion, remise_pct, budget_da,
        statut_qualite_etl, num_ligne, run_id
    )
    SELECT
        ref_clean, prd_clean, mag_clean, dt_clean,
        camp_clean, type_clean, remise_clean, budget_clean,
        CASE WHEN est_code_corrige = 1 OR est_date_corrigee = 1 OR est_num_corrige = 1 THEN 'CORRIGEE_ETL' ELSE 'VALIDE_BRUT' END,
        num_ligne,
        @run_id
    FROM #eval
    WHERE code_regle_anom IS NULL
    ORDER BY num_ligne;

    SET @nb_chargees = @@ROWCOUNT;
    SELECT @nb_corr = COUNT(*) FROM dbo.propre_campagnes_promo WHERE statut_qualite_etl = 'CORRIGEE_ETL';
    SELECT @nb_quar = COUNT(*) FROM dbo.rejet_anomalies WHERE source_nom = N'CSV_PROMO' AND action = 'QUARANTAINE' AND (@mode_incremental = 0 OR run_id = @run_id);
    SELECT @nb_rej  = COUNT(*) FROM dbo.rejet_anomalies WHERE source_nom = N'CSV_PROMO' AND action = 'REJETER' AND (@mode_incremental = 0 OR run_id = @run_id);

    SET @duree = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    DECLARE @msg_bilan NVARCHAR(500) = CONCAT(
        N'Bilan CSV : ', @nb_chargees, N' propres (dont ', @nb_corr, N' corrigees) + ',
        @nb_quar, N' quarantaine + ', @nb_rej, N' rejets = ', @nb_lues
    );
    EXEC dbo.usp_Log_Detail
        @run_id, N'QUALITE_CSV', N'propre_campagnes_promo', N'REGLES_R01_R12',
        @nb_lues, @nb_chargees, @nb_corr, @nb_quar, @nb_rej, 0, @duree, 'SUCCES',
        @msg_bilan;
END;
GO

PRINT N'[OK] Procedures de qualite creees dans Gr02_Ventes_Staging.';
GO
