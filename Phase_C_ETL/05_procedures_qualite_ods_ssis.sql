/* ============================================================================
   Projet BI 02 -- Analyse des ventes et du comportement d'achat (UMMTO 4e Ing IA)
   Script    : 07_procedures_qualite_ods_ssis.sql (Option B - ODS + SSIS)
   Objectif  : Fonctions et procedures T-SQL dans Gr02_Ventes_Staging :
               - fn_Normaliser_ASCII (port exact de normaliser_ascii Python)
               - usp_Controles_OLTP_Staging_SSIS (18 controles OLTP bloquants)
               - usp_Qualite_CSV_SSIS (regles R01..R10 -> 89 / 5 / 6, purge par source)
               - usp_Charger_ODS_SSIS (chargement transactionnel de Gr02_Ventes_ODS)
   Encodage  : ASCII strict sans accent (DC-34)
   ============================================================================ */

USE Gr02_Ventes_Staging;
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER FUNCTION dbo.fn_Normaliser_ASCII (@texte NVARCHAR(MAX))
RETURNS NVARCHAR(MAX)
AS
BEGIN
    IF @texte IS NULL RETURN N'';
    DECLARE @s NVARCHAR(MAX) = LTRIM(RTRIM(@texte));

    -- Ligatures et ponctuation typographique (meme table que normaliser_ascii Python)
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(339), N'oe');  -- oe
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(338), N'OE');  -- OE
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(230), N'ae');  -- ae
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(198), N'AE');  -- AE
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(8217), N''''); -- apostrophe courbe
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(8216), N''''); -- guillemet simple
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(8211), N'-');  -- en-dash
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(8212), N'-');  -- em-dash

    -- Voyelles et consonnes accentuees (minuscules et majuscules)
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(224), N'a'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(225), N'a');
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(226), N'a'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(228), N'a');
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(192), N'A'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(193), N'A');
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(194), N'A'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(196), N'A');

    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(232), N'e'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(233), N'e');
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(234), N'e'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(235), N'e');
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(200), N'E'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(201), N'E');
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(202), N'E'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(203), N'E');

    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(236), N'i'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(237), N'i');
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(238), N'i'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(239), N'i');
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(204), N'I'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(205), N'I');
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(206), N'I'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(207), N'I');

    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(242), N'o'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(243), N'o');
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(244), N'o'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(246), N'o');
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(210), N'O'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(211), N'O');
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(212), N'O'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(214), N'O');

    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(249), N'u'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(250), N'u');
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(251), N'u'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(252), N'u');
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(217), N'U'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(218), N'U');
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(219), N'U'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(220), N'U');

    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(231), N'c'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(199), N'C');
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(241), N'n'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(209), N'N');
    SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(255), N'y'); SET @s = REPLACE(@s COLLATE Latin1_General_100_BIN2, NCHAR(376), N'Y');

    -- Filtrage ASCII strict (codes 32..126)
    DECLARE @res NVARCHAR(MAX) = N'';
    DECLARE @i INT = 1;
    DECLARE @n INT = LEN(@s);
    DECLARE @ch NCHAR(1);
    WHILE @i <= @n
    BEGIN
        SET @ch = SUBSTRING(@s, @i, 1);
        IF UNICODE(@ch) BETWEEN 32 AND 126
            SET @res = @res + @ch;
        SET @i += 1;
    END;
    RETURN @res;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_Controles_OLTP_Staging_SSIS
    @lot_etl_id VARCHAR(40)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @t0 DATETIME2(3) = SYSUTCDATETIME();
    DECLARE @err NVARCHAR(1000) = N'';
    DECLARE @cnt INT;

    -- 1..7 Doublons
    SELECT @cnt = COUNT(*) FROM (SELECT code_zone FROM dbo.stg_oltp_Zone GROUP BY code_zone HAVING COUNT(*) > 1) t;
    IF @cnt > 0 SET @err += N'OLTP_DUP_Zone_Code=' + CAST(@cnt AS NVARCHAR(10)) + N'; ';

    SELECT @cnt = COUNT(*) FROM (SELECT code_categorie FROM dbo.stg_oltp_Categorie GROUP BY code_categorie HAVING COUNT(*) > 1) t;
    IF @cnt > 0 SET @err += N'OLTP_DUP_Categorie_Code=' + CAST(@cnt AS NVARCHAR(10)) + N'; ';

    SELECT @cnt = COUNT(*) FROM (SELECT code_client FROM dbo.stg_oltp_Client GROUP BY code_client HAVING COUNT(*) > 1) t;
    IF @cnt > 0 SET @err += N'OLTP_DUP_Client_Code=' + CAST(@cnt AS NVARCHAR(10)) + N'; ';

    SELECT @cnt = COUNT(*) FROM (SELECT code_magasin FROM dbo.stg_oltp_Magasin GROUP BY code_magasin HAVING COUNT(*) > 1) t;
    IF @cnt > 0 SET @err += N'OLTP_DUP_Magasin_Code=' + CAST(@cnt AS NVARCHAR(10)) + N'; ';

    SELECT @cnt = COUNT(*) FROM (SELECT code_produit FROM dbo.stg_oltp_Produit GROUP BY code_produit HAVING COUNT(*) > 1) t;
    IF @cnt > 0 SET @err += N'OLTP_DUP_Produit_Code=' + CAST(@cnt AS NVARCHAR(10)) + N'; ';

    SELECT @cnt = COUNT(*) FROM (SELECT numero_ticket FROM dbo.stg_oltp_Ticket GROUP BY numero_ticket HAVING COUNT(*) > 1) t;
    IF @cnt > 0 SET @err += N'OLTP_DUP_Ticket_Numero=' + CAST(@cnt AS NVARCHAR(10)) + N'; ';

    SELECT @cnt = COUNT(*) FROM (SELECT id_ticket, id_produit FROM dbo.stg_oltp_LigneVente GROUP BY id_ticket, id_produit HAVING COUNT(*) > 1) t;
    IF @cnt > 0 SET @err += N'OLTP_DUP_LigneVente_TicketProduit=' + CAST(@cnt AS NVARCHAR(10)) + N'; ';

    -- 8 NULL ou vide obligatoire
    SELECT @cnt =
          (SELECT COUNT(*) FROM dbo.stg_oltp_Zone WHERE NULLIF(LTRIM(RTRIM(id_zone)), '') IS NULL OR NULLIF(LTRIM(RTRIM(code_zone)), '') IS NULL OR NULLIF(LTRIM(RTRIM(libelle_zone)), '') IS NULL)
        + (SELECT COUNT(*) FROM dbo.stg_oltp_Categorie WHERE NULLIF(LTRIM(RTRIM(id_categorie)), '') IS NULL OR NULLIF(LTRIM(RTRIM(code_categorie)), '') IS NULL OR NULLIF(LTRIM(RTRIM(libelle_categorie)), '') IS NULL)
        + (SELECT COUNT(*) FROM dbo.stg_oltp_Client WHERE NULLIF(LTRIM(RTRIM(id_client)), '') IS NULL OR NULLIF(LTRIM(RTRIM(code_client)), '') IS NULL OR NULLIF(LTRIM(RTRIM(date_inscription)), '') IS NULL)
        + (SELECT COUNT(*) FROM dbo.stg_oltp_Magasin WHERE NULLIF(LTRIM(RTRIM(id_magasin)), '') IS NULL OR NULLIF(LTRIM(RTRIM(code_magasin)), '') IS NULL OR NULLIF(LTRIM(RTRIM(id_zone)), '') IS NULL)
        + (SELECT COUNT(*) FROM dbo.stg_oltp_Produit WHERE NULLIF(LTRIM(RTRIM(id_produit)), '') IS NULL OR NULLIF(LTRIM(RTRIM(code_produit)), '') IS NULL OR NULLIF(LTRIM(RTRIM(prix_catalogue)), '') IS NULL OR NULLIF(LTRIM(RTRIM(id_categorie)), '') IS NULL)
        + (SELECT COUNT(*) FROM dbo.stg_oltp_Ticket WHERE NULLIF(LTRIM(RTRIM(id_ticket)), '') IS NULL OR NULLIF(LTRIM(RTRIM(numero_ticket)), '') IS NULL OR NULLIF(LTRIM(RTRIM(date_heure_ticket)), '') IS NULL OR NULLIF(LTRIM(RTRIM(mode_paiement)), '') IS NULL OR NULLIF(LTRIM(RTRIM(id_magasin)), '') IS NULL)
        + (SELECT COUNT(*) FROM dbo.stg_oltp_LigneVente WHERE NULLIF(LTRIM(RTRIM(id_ligne)), '') IS NULL OR NULLIF(LTRIM(RTRIM(id_ticket)), '') IS NULL OR NULLIF(LTRIM(RTRIM(id_produit)), '') IS NULL OR NULLIF(LTRIM(RTRIM(quantite)), '') IS NULL OR NULLIF(LTRIM(RTRIM(prix_unitaire_applique)), '') IS NULL);
    IF @cnt > 0 SET @err += N'OLTP_NULL_OU_VIDE_OBLIGATOIRE=' + CAST(@cnt AS NVARCHAR(10)) + N'; ';

    -- 9..14 Orphelins
    SELECT @cnt = COUNT(*) FROM dbo.stg_oltp_Magasin m LEFT JOIN dbo.stg_oltp_Zone z ON z.id_zone = m.id_zone WHERE z.id_zone IS NULL;
    IF @cnt > 0 SET @err += N'OLTP_ORPHELIN_Magasin_Zone=' + CAST(@cnt AS NVARCHAR(10)) + N'; ';

    SELECT @cnt = COUNT(*) FROM dbo.stg_oltp_Produit p LEFT JOIN dbo.stg_oltp_Categorie c ON c.id_categorie = p.id_categorie WHERE c.id_categorie IS NULL;
    IF @cnt > 0 SET @err += N'OLTP_ORPHELIN_Produit_Categorie=' + CAST(@cnt AS NVARCHAR(10)) + N'; ';

    SELECT @cnt = COUNT(*) FROM dbo.stg_oltp_Ticket t LEFT JOIN dbo.stg_oltp_Magasin m ON m.id_magasin = t.id_magasin WHERE m.id_magasin IS NULL;
    IF @cnt > 0 SET @err += N'OLTP_ORPHELIN_Ticket_Magasin=' + CAST(@cnt AS NVARCHAR(10)) + N'; ';

    SELECT @cnt = COUNT(*) FROM dbo.stg_oltp_Ticket t LEFT JOIN dbo.stg_oltp_Client c ON c.id_client = t.id_client WHERE t.id_client IS NOT NULL AND c.id_client IS NULL;
    IF @cnt > 0 SET @err += N'OLTP_ORPHELIN_Ticket_Client=' + CAST(@cnt AS NVARCHAR(10)) + N'; ';

    SELECT @cnt = COUNT(*) FROM dbo.stg_oltp_LigneVente l LEFT JOIN dbo.stg_oltp_Ticket t ON t.id_ticket = l.id_ticket WHERE t.id_ticket IS NULL;
    IF @cnt > 0 SET @err += N'OLTP_ORPHELIN_LigneVente_Ticket=' + CAST(@cnt AS NVARCHAR(10)) + N'; ';

    SELECT @cnt = COUNT(*) FROM dbo.stg_oltp_LigneVente l LEFT JOIN dbo.stg_oltp_Produit p ON p.id_produit = l.id_produit WHERE p.id_produit IS NULL;
    IF @cnt > 0 SET @err += N'OLTP_ORPHELIN_LigneVente_Produit=' + CAST(@cnt AS NVARCHAR(10)) + N'; ';

    -- 15..18 Coherence & domaine
    SELECT @cnt = COUNT(*) FROM dbo.stg_oltp_LigneVente
    WHERE TRY_CAST(quantite AS INT) IS NULL OR TRY_CAST(quantite AS INT) < 1
       OR TRY_CAST(prix_unitaire_applique AS DECIMAL(10,2)) IS NULL OR TRY_CAST(prix_unitaire_applique AS DECIMAL(10,2)) <= 0
       OR (TRY_CAST(quantite AS INT) * TRY_CAST(prix_unitaire_applique AS DECIMAL(10,2))) <= 0;
    IF @cnt > 0 SET @err += N'OLTP_COHERENCE_LigneVente_Montant=' + CAST(@cnt AS NVARCHAR(10)) + N'; ';

    SELECT @cnt = COUNT(*) FROM dbo.stg_oltp_Produit
    WHERE TRY_CAST(prix_catalogue AS DECIMAL(10,2)) IS NULL OR TRY_CAST(prix_catalogue AS DECIMAL(10,2)) <= 0;
    IF @cnt > 0 SET @err += N'OLTP_COHERENCE_Produit_PrixCatalogue=' + CAST(@cnt AS NVARCHAR(10)) + N'; ';

    SELECT @cnt = COUNT(*) FROM dbo.stg_oltp_Ticket
    WHERE TRY_CAST(date_heure_ticket AS DATETIME2(0)) IS NULL
       OR TRY_CAST(date_heure_ticket AS DATETIME2(0)) < '2026-01-01'
       OR TRY_CAST(date_heure_ticket AS DATETIME2(0)) >= '2026-07-01';
    IF @cnt > 0 SET @err += N'OLTP_PERIODE_Ticket_Hors_S1_2026=' + CAST(@cnt AS NVARCHAR(10)) + N'; ';

    SELECT @cnt = COUNT(*) FROM dbo.stg_oltp_Ticket
    WHERE mode_paiement NOT IN (N'Esp' + NCHAR(232) + N'ces', N'Carte bancaire', N'Paiement mobile');
    IF @cnt > 0 SET @err += N'OLTP_DOMAINE_ModePaiement=' + CAST(@cnt AS NVARCHAR(10)) + N'; ';

    DECLARE @duree INT = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    IF LEN(@err) > 0
    BEGIN
        INSERT INTO dbo.etl_rejets (lot_etl_id, source_donnee, num_ligne_source, ref_metier, code_regle, champ_en_erreur, valeur_brute, motif_rejet)
        VALUES (@lot_etl_id, 'OLTP', NULL, 'CONTROLE_OLTP', 'OLTP_QC', 'MULTIPLE', LEFT(@err, 200), LEFT(N'Anomalies OLTP detectees : ' + @err, 300));
        EXEC dbo.usp_Journaliser_ETL_SSIS @lot_etl_id, 'S4_QC_OLTP', N'Controles qualite OLTP (18 controles)', N'stg_oltp_*', 389341, 0, 1, 0, @duree, 'v1.0-R01-R10', 'ERREUR', @err;
        THROW 50030, @err, 1;
    END;

    EXEC dbo.usp_Journaliser_ETL_SSIS @lot_etl_id, 'S4_QC_OLTP', N'Controles qualite OLTP (18 controles = 0)', N'stg_oltp_*', 389341, 389341, 0, 0, @duree, 'v1.0-R01-R10', 'OK', NULL;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_Qualite_CSV_SSIS
    @lot_etl_id VARCHAR(40)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @t0 DATETIME2(3) = SYSUTCDATETIME();

    -- Purge par source pour zero duplication sur re-execution
    DELETE FROM dbo.etl_rejets WHERE source_donnee = 'CSV_PROMO';
    DELETE FROM dbo.etl_quarantaine WHERE source_donnee = 'CSV_PROMO';
    TRUNCATE TABLE dbo.stg_csv_valide;

    DECLARE @ref_counts TABLE (ref_norm NVARCHAR(100) PRIMARY KEY, nb INT);
    INSERT INTO @ref_counts (ref_norm, nb)
    SELECT UPPER(dbo.fn_Normaliser_ASCII(Ref_Application)), COUNT(*)
    FROM dbo.stg_csv_campagnes_promo
    GROUP BY UPPER(dbo.fn_Normaliser_ASCII(Ref_Application));

    DECLARE @num_ligne INT, @raw_ref NVARCHAR(100), @raw_prd NVARCHAR(100), @raw_mag NVARCHAR(100),
            @raw_date NVARCHAR(100), @raw_camp NVARCHAR(100), @raw_type NVARCHAR(100),
            @raw_rem NVARCHAR(100), @raw_bud NVARCHAR(100);

    DECLARE @nb_lus INT = 0, @nb_val INT = 0, @nb_quar INT = 0, @nb_rej INT = 0, @nb_corr INT = 0, @nb_brut INT = 0;

    DECLARE cur_csv CURSOR LOCAL FAST_FORWARD FOR
        SELECT num_ligne_csv, Ref_Application, Code_Produit, Code_Magasin,
               Date_Application, Code_Campagne, Type_Promotion, Remise_Pct, Budget_DA
        FROM dbo.stg_csv_campagnes_promo
        ORDER BY num_ligne_csv;

    OPEN cur_csv;
    FETCH NEXT FROM cur_csv INTO @num_ligne, @raw_ref, @raw_prd, @raw_mag, @raw_date, @raw_camp, @raw_type, @raw_rem, @raw_bud;

    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @nb_lus += 1;
        DECLARE @ref_norm NVARCHAR(100) = UPPER(dbo.fn_Normaliser_ASCII(@raw_ref));
        DECLARE @prd_norm NVARCHAR(100) = UPPER(dbo.fn_Normaliser_ASCII(@raw_prd));
        DECLARE @mag_norm NVARCHAR(100) = UPPER(dbo.fn_Normaliser_ASCII(@raw_mag));
        DECLARE @date_str NVARCHAR(100) = dbo.fn_Normaliser_ASCII(@raw_date);
        DECLARE @camp_norm NVARCHAR(100) = UPPER(dbo.fn_Normaliser_ASCII(@raw_camp));
        DECLARE @type_norm NVARCHAR(100) = dbo.fn_Normaliser_ASCII(@raw_type);
        DECLARE @corrigee BIT = 0;

        DECLARE @raw_json NVARCHAR(MAX) = (
            SELECT @num_ligne AS num_ligne_csv, @raw_ref AS Ref_Application, @raw_prd AS Code_Produit,
                   @raw_mag AS Code_Magasin, @raw_date AS Date_Application, @raw_camp AS Code_Campagne,
                   @raw_type AS Type_Promotion, @raw_rem AS Remise_Pct, @raw_bud AS Budget_DA
            FOR JSON PATH, WITHOUT_ARRAY_WRAPPER
        );

        -- R01 : Doublon Ref_Application sans arbitre -> Quarantaine
        IF (SELECT nb FROM @ref_counts WHERE ref_norm = @ref_norm) > 1
        BEGIN
            SET @nb_quar += 1;
            INSERT INTO dbo.etl_quarantaine (lot_etl_id, source_donnee, num_ligne_source, ref_metier, code_regle, champ_en_erreur, valeur_brute, motif_quarantaine, ligne_brute_json)
            VALUES (@lot_etl_id, 'CSV_PROMO', @num_ligne, @raw_ref, 'R01', N'Ref_Application', @raw_ref, N'Doublon Ref_Application avec attributs conflictuels (conflit sans arbitre)', @raw_json);
            GOTO next_row;
        END;

        -- R02 / R04 : Code_Produit
        IF @prd_norm = N'' OR NOT EXISTS (SELECT 1 FROM dbo.stg_oltp_Produit WHERE UPPER(LTRIM(RTRIM(code_produit))) = @prd_norm)
        BEGIN
            SET @nb_rej += 1;
            INSERT INTO dbo.etl_rejets (lot_etl_id, source_donnee, num_ligne_source, ref_metier, code_regle, champ_en_erreur, valeur_brute, motif_rejet, ligne_brute_json)
            VALUES (@lot_etl_id, 'CSV_PROMO', @num_ligne, @raw_ref, 'R02', N'Code_Produit', @raw_prd, N'Code_Produit absent ou inconnu du referentiel OLTP', @raw_json);
            GOTO next_row;
        END;
        IF @raw_prd COLLATE Latin1_General_100_BIN2 <> @prd_norm COLLATE Latin1_General_100_BIN2
            SET @corrigee = 1;

        -- R03 / R04 : Code_Magasin
        IF @mag_norm = N'' OR NOT EXISTS (SELECT 1 FROM dbo.stg_oltp_Magasin WHERE UPPER(LTRIM(RTRIM(code_magasin))) = @mag_norm)
        BEGIN
            SET @nb_rej += 1;
            INSERT INTO dbo.etl_rejets (lot_etl_id, source_donnee, num_ligne_source, ref_metier, code_regle, champ_en_erreur, valeur_brute, motif_rejet, ligne_brute_json)
            VALUES (@lot_etl_id, 'CSV_PROMO', @num_ligne, @raw_ref, 'R03', N'Code_Magasin', @raw_mag, N'Code_Magasin vide ou inconnu du referentiel OLTP', @raw_json);
            GOTO next_row;
        END;
        IF @raw_mag COLLATE Latin1_General_100_BIN2 <> @mag_norm COLLATE Latin1_General_100_BIN2
            SET @corrigee = 1;

        -- R05 / R06 / R10 : Date_Application
        DECLARE @parsed_date DATE = NULL;
        DECLARE @date_err VARCHAR(10) = NULL;
        DECLARE @date_motif NVARCHAR(300) = NULL;

        IF @date_str LIKE '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'
        BEGIN
            SET @parsed_date = TRY_CONVERT(DATE, @date_str, 23);
            IF @parsed_date IS NULL BEGIN SET @date_err = 'R05'; SET @date_motif = N'Date ISO calendairement impossible'; END;
        END
        ELSE IF @date_str LIKE '[0-9][0-9][0-9][0-9]/[0-9][0-9]/[0-9][0-9]'
        BEGIN
            SET @parsed_date = TRY_CONVERT(DATE, @date_str, 111);
            IF @parsed_date IS NULL BEGIN SET @date_err = 'R05'; SET @date_motif = N'Date YYYY/MM/DD calendairement impossible'; END
            ELSE SET @corrigee = 1;
        END
        ELSE IF @date_str LIKE '[0-9][0-9][-/][0-9][0-9][-/][0-9][0-9][0-9][0-9]'
        BEGIN
            DECLARE @p1 INT = TRY_CAST(LEFT(@date_str, 2) AS INT);
            DECLARE @p2 INT = TRY_CAST(SUBSTRING(@date_str, 4, 2) AS INT);
            IF @p1 <= 12 AND @p2 <= 12
            BEGIN
                SET @date_err = 'R10';
                SET @date_motif = N'Date ambigue JJ/MM vs MM/JJ (aucune supposition)';
            END
            ELSE
            BEGIN
                SET @parsed_date = CASE WHEN SUBSTRING(@date_str, 3, 1) = '-' THEN TRY_CONVERT(DATE, @date_str, 105) ELSE TRY_CONVERT(DATE, @date_str, 103) END;
                IF @parsed_date IS NULL BEGIN SET @date_err = 'R05'; SET @date_motif = N'Date calendairement impossible (ex. 31/02)'; END
                ELSE SET @corrigee = 1;
            END;
        END
        ELSE
        BEGIN
            SET @date_err = 'R05';
            SET @date_motif = N'Format de date non reconnu';
        END;

        IF @date_err = 'R10'
        BEGIN
            SET @nb_quar += 1;
            INSERT INTO dbo.etl_quarantaine (lot_etl_id, source_donnee, num_ligne_source, ref_metier, code_regle, champ_en_erreur, valeur_brute, motif_quarantaine, ligne_brute_json)
            VALUES (@lot_etl_id, 'CSV_PROMO', @num_ligne, @raw_ref, 'R10', N'Date_Application', @raw_date, @date_motif, @raw_json);
            GOTO next_row;
        END;
        IF @date_err = 'R05' OR @parsed_date IS NULL OR @parsed_date < '2026-01-01' OR @parsed_date > '2026-06-30'
        BEGIN
            SET @nb_rej += 1;
            INSERT INTO dbo.etl_rejets (lot_etl_id, source_donnee, num_ligne_source, ref_metier, code_regle, champ_en_erreur, valeur_brute, motif_rejet, ligne_brute_json)
            VALUES (@lot_etl_id, 'CSV_PROMO', @num_ligne, @raw_ref, 'R05', N'Date_Application', @raw_date, COALESCE(@date_motif, N'Date hors periode S1 2026'), @raw_json);
            GOTO next_row;
        END;

        -- R07 : Code_Campagne manquant ou vide -> Quarantaine
        IF @camp_norm = N''
        BEGIN
            SET @nb_quar += 1;
            INSERT INTO dbo.etl_quarantaine (lot_etl_id, source_donnee, num_ligne_source, ref_metier, code_regle, champ_en_erreur, valeur_brute, motif_quarantaine, ligne_brute_json)
            VALUES (@lot_etl_id, 'CSV_PROMO', @num_ligne, @raw_ref, 'R07', N'Code_Campagne', @raw_camp, N'Code_Campagne manquant ou vide', @raw_json);
            GOTO next_row;
        END;

        -- R08 : Budget_DA manquant ou non numerique -> Quarantaine
        DECLARE @bud_str NVARCHAR(100) = REPLACE(REPLACE(dbo.fn_Normaliser_ASCII(@raw_bud), N' ', N''), N',', N'.');
        DECLARE @bud_val DECIMAL(12,2) = CASE WHEN @bud_str = N'' THEN NULL ELSE TRY_CAST(@bud_str AS DECIMAL(12,2)) END;
        IF @bud_val IS NULL
        BEGIN
            SET @nb_quar += 1;
            INSERT INTO dbo.etl_quarantaine (lot_etl_id, source_donnee, num_ligne_source, ref_metier, code_regle, champ_en_erreur, valeur_brute, motif_quarantaine, ligne_brute_json)
            VALUES (@lot_etl_id, 'CSV_PROMO', @num_ligne, @raw_ref, 'R08', N'Budget_DA', @raw_bud, N'Budget_DA manquant ou non numerique', @raw_json);
            GOTO next_row;
        END;

        -- R09 : Remise_Pct non conforme ou hors [0 ; 100] -> Rejet
        DECLARE @rem_str NVARCHAR(100) = dbo.fn_Normaliser_ASCII(@raw_rem);
        DECLARE @rem_val DECIMAL(5,2) = CASE WHEN @rem_str LIKE '%[^0-9.]%' OR @rem_str = N'' THEN NULL ELSE TRY_CAST(@rem_str AS DECIMAL(5,2)) END;
        IF @rem_val IS NULL OR @rem_val < 0 OR @rem_val > 100
        BEGIN
            SET @nb_rej += 1;
            INSERT INTO dbo.etl_rejets (lot_etl_id, source_donnee, num_ligne_source, ref_metier, code_regle, champ_en_erreur, valeur_brute, motif_rejet, ligne_brute_json)
            VALUES (@lot_etl_id, 'CSV_PROMO', @num_ligne, @raw_ref, 'R09', N'Remise_Pct', @raw_rem, N'Remise_Pct non conforme ou hors intervalle [0 ; 100]', @raw_json);
            GOTO next_row;
        END;

        DECLARE @statut_q VARCHAR(20) = CASE WHEN @corrigee = 1 THEN 'CORRIGEE_ETL' ELSE 'VALIDE_BRUT' END;
        IF @corrigee = 1 SET @nb_corr += 1 ELSE SET @nb_brut += 1;
        SET @nb_val += 1;

        INSERT INTO dbo.stg_csv_valide (
            lot_etl_id, num_ligne_csv, ref_application, code_produit, code_magasin,
            date_application, code_campagne, type_promotion, remise_pct, budget_da, statut_qualite_etl
        )
        VALUES (
            @lot_etl_id, @num_ligne, @ref_norm, @prd_norm, @mag_norm,
            CONVERT(NVARCHAR(100), @parsed_date, 23), @camp_norm, @type_norm,
            CAST(@rem_val AS NVARCHAR(100)), CAST(@bud_val AS NVARCHAR(100)), @statut_q
        );

        next_row:
        FETCH NEXT FROM cur_csv INTO @num_ligne, @raw_ref, @raw_prd, @raw_mag, @raw_date, @raw_camp, @raw_type, @raw_rem, @raw_bud;
    END;

    CLOSE cur_csv;
    DEALLOCATE cur_csv;

    DECLARE @duree INT = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    DECLARE @op NVARCHAR(150) = N'Validation CSV R01..R10 (VALIDE_BRUT=' + CAST(@nb_brut AS NVARCHAR(10)) + N', CORRIGEE_ETL=' + CAST(@nb_corr AS NVARCHAR(10)) + N')';
    EXEC dbo.usp_Journaliser_ETL_SSIS @lot_etl_id, 'S4_BILAN_CSV', @op, N'stg_csv_valide', @nb_lus, @nb_val, @nb_rej, @nb_quar, @duree, 'v1.0-R01-R10', 'OK', NULL;

    IF @nb_val <> 89 OR @nb_quar <> 5 OR @nb_rej <> 6
    BEGIN
        DECLARE @msg NVARCHAR(400) = N'Bilan CSV inattendu: val=' + CAST(@nb_val AS NVARCHAR(10)) + N' quar=' + CAST(@nb_quar AS NVARCHAR(10)) + N' rej=' + CAST(@nb_rej AS NVARCHAR(10));
        THROW 50031, @msg, 1;
    END;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_Charger_ODS_SSIS
    @lot_etl_id VARCHAR(40),
    @base_ods   SYSNAME = N'Gr02_Ventes_ODS'
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF DB_ID(@base_ods) IS NULL
        THROW 50032, N'Base ODS cible introuvable.', 1;

    DECLARE @q_ods NVARCHAR(200) = QUOTENAME(@base_ods);
    DECLARE @q_stg NVARCHAR(200) = QUOTENAME(DB_NAME());
    DECLARE @t0 DATETIME2(3) = SYSUTCDATETIME();
    DECLARE @sql NVARCHAR(MAX);

    BEGIN TRAN;
    BEGIN TRY
        SET @sql = CAST(N'' AS NVARCHAR(MAX)) + N'
            DELETE FROM ' + @q_ods + N'.dbo.ods_Applications_Promo;
            DELETE FROM ' + @q_ods + N'.dbo.ods_LigneVente;
            DELETE FROM ' + @q_ods + N'.dbo.ods_Ticket;
            DELETE FROM ' + @q_ods + N'.dbo.ods_Produit;
            DELETE FROM ' + @q_ods + N'.dbo.ods_Magasin;
            DELETE FROM ' + @q_ods + N'.dbo.ods_Client;
            DELETE FROM ' + @q_ods + N'.dbo.ods_Categorie;
            DELETE FROM ' + @q_ods + N'.dbo.ods_Zone;

            INSERT INTO ' + @q_ods + N'.dbo.ods_Zone (id_zone_oltp, code_zone, libelle_zone, lot_etl_id)
            SELECT CAST(id_zone AS INT), UPPER(' + @q_stg + N'.dbo.fn_Normaliser_ASCII(code_zone)), ' + @q_stg + N'.dbo.fn_Normaliser_ASCII(libelle_zone), @lot
            FROM ' + @q_stg + N'.dbo.stg_oltp_Zone;

            INSERT INTO ' + @q_ods + N'.dbo.ods_Categorie (id_categorie_oltp, code_categorie, libelle_categorie, lot_etl_id)
            SELECT CAST(id_categorie AS INT), UPPER(' + @q_stg + N'.dbo.fn_Normaliser_ASCII(code_categorie)), ' + @q_stg + N'.dbo.fn_Normaliser_ASCII(libelle_categorie), @lot
            FROM ' + @q_stg + N'.dbo.stg_oltp_Categorie;

            INSERT INTO ' + @q_ods + N'.dbo.ods_Client (id_client_oltp, code_client, date_inscription, lot_etl_id)
            SELECT CAST(id_client AS INT), UPPER(' + @q_stg + N'.dbo.fn_Normaliser_ASCII(code_client)), CAST(date_inscription AS DATE), @lot
            FROM ' + @q_stg + N'.dbo.stg_oltp_Client;

            INSERT INTO ' + @q_ods + N'.dbo.ods_Magasin (id_magasin_oltp, code_magasin, nom_magasin, ville, surface_m2, date_ouverture, id_zone_oltp, lot_etl_id)
            SELECT CAST(id_magasin AS INT), UPPER(' + @q_stg + N'.dbo.fn_Normaliser_ASCII(code_magasin)),
                   ' + @q_stg + N'.dbo.fn_Normaliser_ASCII(nom_magasin), ' + @q_stg + N'.dbo.fn_Normaliser_ASCII(ville),
                   CAST(surface_m2 AS INT), CAST(date_ouverture AS DATE), CAST(id_zone AS INT), @lot
            FROM ' + @q_stg + N'.dbo.stg_oltp_Magasin;

            INSERT INTO ' + @q_ods + N'.dbo.ods_Produit (id_produit_oltp, code_produit, libelle_produit, prix_catalogue, actif, id_categorie_oltp, lot_etl_id)
            SELECT CAST(id_produit AS INT), UPPER(' + @q_stg + N'.dbo.fn_Normaliser_ASCII(code_produit)),
                   ' + @q_stg + N'.dbo.fn_Normaliser_ASCII(libelle_produit), CAST(prix_catalogue AS DECIMAL(10,2)),
                   CAST(actif AS BIT), CAST(id_categorie AS INT), @lot
            FROM ' + @q_stg + N'.dbo.stg_oltp_Produit;

            INSERT INTO ' + @q_ods + N'.dbo.ods_Ticket (id_ticket_oltp, numero_ticket, date_heure_ticket, mode_paiement, id_magasin_oltp, id_client_oltp, lot_etl_id)
            SELECT CAST(id_ticket AS INT), UPPER(LTRIM(RTRIM(numero_ticket))),
                   CAST(date_heure_ticket AS DATETIME2(0)),
                   CASE WHEN LTRIM(RTRIM(mode_paiement)) = N''Esp'' + NCHAR(232) + N''ces'' THEN N''Especes'' ELSE ' + @q_stg + N'.dbo.fn_Normaliser_ASCII(mode_paiement) END,
                   CAST(id_magasin AS INT), CAST(id_client AS INT), @lot
            FROM ' + @q_stg + N'.dbo.stg_oltp_Ticket;

            INSERT INTO ' + @q_ods + N'.dbo.ods_LigneVente (id_ligne_oltp, id_ticket_oltp, id_produit_oltp, quantite, prix_unitaire_applique, lot_etl_id)
            SELECT CAST(id_ligne AS INT), CAST(id_ticket AS INT), CAST(id_produit AS INT),
                   CAST(quantite AS INT), CAST(prix_unitaire_applique AS DECIMAL(10,2)), @lot
            FROM ' + @q_stg + N'.dbo.stg_oltp_LigneVente;

            INSERT INTO ' + @q_ods + N'.dbo.ods_Applications_Promo (
                ref_application, num_ligne_csv, code_produit, code_magasin, date_application,
                code_campagne, type_promotion, remise_pct, budget_da, statut_qualite_etl, lot_etl_id
            )
            SELECT ref_application, num_ligne_csv, code_produit, code_magasin, CAST(date_application AS DATE),
                   code_campagne, type_promotion, CAST(remise_pct AS DECIMAL(5,2)), CAST(budget_da AS DECIMAL(12,2)),
                   statut_qualite_etl, @lot
            FROM ' + @q_stg + N'.dbo.stg_csv_valide;
        ';
        EXEC sp_executesql @sql, N'@lot VARCHAR(40)', @lot = @lot_etl_id;
        COMMIT TRAN;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRAN;
        THROW;
    END CATCH;

    DECLARE @duree INT = DATEDIFF(MILLISECOND, @t0, SYSUTCDATETIME());
    EXEC dbo.usp_Journaliser_ETL_SSIS @lot_etl_id, 'S4_LOAD_ODS', N'Chargement complet Gr02_Ventes_ODS (8 tables)', N'Gr02_Ventes_ODS', 389430, 389430, 0, 0, @duree, 'v1.0-R01-R10', 'OK', NULL;
END;
GO

PRINT N'[OK] Fonctions et procedures S4 deployees dans Gr02_Ventes_Staging.';
GO

