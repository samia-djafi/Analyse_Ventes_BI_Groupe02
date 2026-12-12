/* ============================================================================
   COPIE PARAMETREE DE Phase_B_Entrepot/06_tests_dwh.sql POUR OPTION B (SSIS)
   Executer en mode SQLCMD (sqlcmd -S localhost -E -C -i 04_tests_dwh_ssis.sql)
   ============================================================================ */
:setvar BaseDWH "Gr02_Ventes_DWH"
/* ============================================================================
   Projet BI 02 -- Analyse des ventes et du comportement d'achat (UMMTO 4e Ing IA)
   Script    : 06_tests_dwh.sql
   Objectif  : Tests exhaustifs des contraintes DWH (9 FK, 8 UNIQUE, 12 CHECK
               avec bornes, controles Dim_Date 182 lignes / week-end / Ramadan / Aid,
               verification des 6 membres -1 et controle ASCII strict sur toutes
               les colonnes texte) dans une transaction annulee (ROLLBACK).
   Mecanisme d'identification des contraintes : chaque test negatif est encapsule
   dans un bloc TRY ... CATCH qui lit ERROR_MESSAGE() et verifie la presence
   exacte du nom de contrainte attendu (ERROR_MESSAGE() LIKE '%<NomContrainte>%').
   Si aucune erreur ne survient ou si une autre contrainte se declenche, le test
   est marque [KO] et fait echouer le script en fin d'execution.
   Note : CK_FaitVentes_MontantLigne est logiquement impliquee par Quantite,
   PrixApplique et CoherenceMontant (defense en profondeur) ; ces 3 tests ne sont
   donc pas isolables mathematiquement et reposent sur l'ordre d'evaluation SQL.
   ============================================================================ */

USE $(BaseDWH);
GO

SET NOCOUNT ON;
SET XACT_ABORT OFF;

-- Garde-fou : ce script de tests de contraintes est prevu pour un DWH vide (pre-ETL).
-- L'executer sur un DWH charge consommerait des valeurs IDENTITY malgre le ROLLBACK.
IF EXISTS (SELECT 1 FROM dbo.Fait_Ventes)
BEGIN
    THROW 50001, N'[GARDE-FOU] Fait_Ventes n''est pas vide. 05_tests_dwh_ssis.sql ne doit etre execute que sur un DWH vide (pre-ETL).', 1;
END;
GO

BEGIN TRAN;

DECLARE @nb_ok INT = 0;
DECLARE @nb_ko INT = 0;
DECLARE @err   NVARCHAR(4000);

-- ============================================================================
-- 1. Controles de peuplement de Dim_Date (182 lignes, week-end, Ramadan, Aid)
-- ============================================================================
IF (SELECT COUNT(*) FROM dbo.Dim_Date) = 182
BEGIN
    PRINT N'[OK] Dim_Date : 182 lignes (181 jours S1 2026 + membre -1).';
    SET @nb_ok += 1;
END
ELSE
BEGIN
    PRINT N'[KO] Dim_Date : nombre de lignes different de 182.';
    SET @nb_ko += 1;
END;

IF (SELECT est_weekend FROM dbo.Dim_Date WHERE date_complete = '2026-01-01') = 0
   AND (SELECT est_weekend FROM dbo.Dim_Date WHERE date_complete = '2026-01-02') = 1
   AND (SELECT est_weekend FROM dbo.Dim_Date WHERE date_complete = '2026-01-03') = 1
   AND (SELECT est_weekend FROM dbo.Dim_Date WHERE date_complete = '2026-01-04') = 0
BEGIN
    PRINT N'[OK] Dim_Date : est_weekend = 1 le 2026-01-02/03 (ven-sam), 0 le 01-01/01-04.';
    SET @nb_ok += 1;
END
ELSE
BEGIN
    PRINT N'[KO] Dim_Date : erreur sur est_weekend.';
    SET @nb_ko += 1;
END;

IF (SELECT est_ramadan_indicatif FROM dbo.Dim_Date WHERE date_complete = '2026-02-18') = 0
   AND (SELECT est_ramadan_indicatif FROM dbo.Dim_Date WHERE date_complete = '2026-02-19') = 1
   AND (SELECT est_ramadan_indicatif FROM dbo.Dim_Date WHERE date_complete = '2026-03-19') = 1
   AND (SELECT est_ramadan_indicatif FROM dbo.Dim_Date WHERE date_complete = '2026-03-20') = 0
BEGIN
    PRINT N'[OK] Dim_Date : bornes Ramadan indicatives exactes (2026-02-19..2026-03-19).';
    SET @nb_ok += 1;
END
ELSE
BEGIN
    PRINT N'[KO] Dim_Date : erreur sur bornes Ramadan.';
    SET @nb_ko += 1;
END;

-- Controle des drapeaux Aid (jours marques par evenement dans simulation_config.json)
IF (SELECT COUNT(*) FROM dbo.Dim_Date
    WHERE date_complete IN ('2026-03-19', '2026-03-20', '2026-03-21', '2026-05-25', '2026-05-26', '2026-05-27', '2026-05-28')
      AND libelle_evenement_indicatif LIKE N'%Aid%(a titre indicatif)%') = 7
   AND (SELECT libelle_evenement_indicatif FROM dbo.Dim_Date WHERE date_complete = '2026-01-10') = N'Aucun'
BEGIN
    PRINT N'[OK] Dim_Date : 7 jours Aid marques (a titre indicatif) et jour ordinaire = Aucun.';
    SET @nb_ok += 1;
END
ELSE
BEGIN
    PRINT N'[KO] Dim_Date : erreur sur les drapeaux Aid.';
    SET @nb_ko += 1;
END;

-- Controle ASCII strict : aucune colonne texte du DWH ne contient de caractere non ASCII (hors 0x20..0x7E)
DECLARE @nb_non_ascii INT = 0;
DECLARE @sql_ascii NVARCHAR(MAX) = N'';

SELECT @sql_ascii = @sql_ascii +
    N'SELECT @cnt = @cnt + COUNT(*) FROM ' + QUOTENAME(TABLE_SCHEMA) + N'.' + QUOTENAME(TABLE_NAME) +
    N' WHERE ' + QUOTENAME(COLUMN_NAME) + N' IS NOT NULL AND PATINDEX(N''%[^ -~]%'', CAST(' +
    QUOTENAME(COLUMN_NAME) + N' AS NVARCHAR(MAX)) COLLATE Latin1_General_BIN2) > 0; '
FROM INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_SCHEMA = 'dbo'
  AND DATA_TYPE IN ('varchar', 'nvarchar', 'char', 'nchar');

EXEC sp_executesql
    @stmt = @sql_ascii,
    @params = N'@cnt INT OUTPUT',
    @cnt = @nb_non_ascii OUTPUT;

IF @nb_non_ascii = 0
BEGIN
    PRINT N'[OK] Encodage ASCII strict : 0 valeur non ASCII dans les colonnes texte du DWH.';
    SET @nb_ok += 1;
END
ELSE
BEGIN
    PRINT CONCAT(N'[KO] Encodage ASCII strict : ', @nb_non_ascii, N' valeur(s) non ASCII detectee(s).');
    SET @nb_ko += 1;
END;

-- Verification des 6 membres techniques -1 (dont CLI-INC)
SELECT 'Dim_Date' AS dimension, sk_date AS sk, CAST(date_complete AS VARCHAR(20)) AS code, libelle_jour_semaine AS libelle
FROM dbo.Dim_Date WHERE sk_date = -1
UNION ALL
SELECT 'Dim_Produit', sk_produit, code_produit, libelle_produit
FROM dbo.Dim_Produit WHERE sk_produit = -1
UNION ALL
SELECT 'Dim_Magasin', sk_magasin, code_magasin, nom_magasin
FROM dbo.Dim_Magasin WHERE sk_magasin = -1
UNION ALL
SELECT 'Dim_Client', sk_client, code_client, segment
FROM dbo.Dim_Client WHERE sk_client = -1
UNION ALL
SELECT 'Dim_Campagne', sk_campagne, code_campagne, libelle_campagne
FROM dbo.Dim_Campagne WHERE sk_campagne = -1
UNION ALL
SELECT 'Dim_Type_Promotion', sk_type_promo, code_type_promo, libelle_type_promo
FROM dbo.Dim_Type_Promotion WHERE sk_type_promo = -1;

-- ============================================================================
-- 2. Jeu de donnees de reference valide (dans la transaction annulee)
-- ============================================================================
INSERT INTO dbo.Dim_Produit (code_produit, id_produit_oltp, libelle_produit, prix_catalogue, actif, id_categorie_oltp, code_categorie, libelle_categorie)
VALUES ('PRD-001', 1, N'Produit Test 1', 100.00, 1, 1, 'CAT-01', N'Categorie Test');
DECLARE @sk_prod INT = SCOPE_IDENTITY();

INSERT INTO dbo.Dim_Magasin (code_magasin, id_magasin_oltp, nom_magasin, ville, surface_m2, date_ouverture, id_zone_oltp, code_zone, libelle_zone)
VALUES ('MAG-001', 1, N'Magasin Test 1', N'Tizi Ouzou', 500, '2020-01-01', 1, 'ZON-01', N'Zone Centre');
DECLARE @sk_mag INT = SCOPE_IDENTITY();

INSERT INTO dbo.Dim_Client (code_client, id_client_oltp, date_inscription, est_identifie, segment)
VALUES ('CLI-0001', 1, '2025-01-01', 1, N'Regulier');
DECLARE @sk_cli INT = SCOPE_IDENTITY();

INSERT INTO dbo.Dim_Campagne (code_campagne, libelle_campagne)
VALUES ('CAMP-01', N'Campagne Test');
DECLARE @sk_camp INT = SCOPE_IDENTITY();

INSERT INTO dbo.Dim_Type_Promotion (code_type_promo, libelle_type_promo)
VALUES (N'Coupon', N'Coupon');
DECLARE @sk_type INT = SCOPE_IDENTITY();

-- Insertion valide de reference dans Fait_Ventes (quantite = 1 acceptee, ecart_prix_ttc negatif accepte)
INSERT INTO dbo.Fait_Ventes (
    sk_date, sk_produit, sk_magasin, sk_client,
    id_ligne_oltp, id_ticket_oltp, numero_ticket, mode_paiement,
    quantite, prix_unitaire_applique, prix_catalogue_unitaire,
    montant_ligne_ttc, montant_catalogue_ttc, ecart_prix_ttc
)
VALUES (
    20260101, @sk_prod, @sk_mag, @sk_cli,
    1, 1, 'TKT-00001', N'Especes',
    1, 120.00, 100.00, 120.00, 100.00, -20.00
);
PRINT N'[OK] Insertion valide Fait_Ventes (quantite=1, mode=Especes, ecart_prix_ttc=-20.00 acceptes).';
SET @nb_ok += 1;

-- Insertions valides bornes Fait_Applications_Promo (remise_pct = 0 et 100, budget_da = 0)
INSERT INTO dbo.Fait_Applications_Promo (
    sk_date, sk_produit, sk_magasin, sk_campagne, sk_type_promo,
    ref_application, remise_pct, budget_da, nb_applications, statut_qualite_etl
)
VALUES (20260101, @sk_prod, @sk_mag, @sk_camp, @sk_type, 'PRO-001', 0.00, 0.00, 1, 'VALIDE_BRUT');

INSERT INTO dbo.Fait_Applications_Promo (
    sk_date, sk_produit, sk_magasin, sk_campagne, sk_type_promo,
    ref_application, remise_pct, budget_da, nb_applications, statut_qualite_etl
)
VALUES (20260102, @sk_prod, @sk_mag, @sk_camp, @sk_type, 'PRO-002', 100.00, 1500.00, 1, 'CORRIGEE_ETL');
PRINT N'[OK] Insertions valides Fait_Applications_Promo (remise_pct 0/100, budget_da 0, statuts valides).';
SET @nb_ok += 1;

-- ============================================================================
-- 3. Tests negatifs : 9 FK
-- ============================================================================
BEGIN TRY
    INSERT INTO dbo.Fait_Ventes (sk_date, sk_produit, sk_magasin, sk_client, id_ligne_oltp, id_ticket_oltp, numero_ticket, mode_paiement, quantite, prix_unitaire_applique, prix_catalogue_unitaire, montant_ligne_ttc, montant_catalogue_ttc, ecart_prix_ttc)
    VALUES (99999999, @sk_prod, @sk_mag, @sk_cli, 9001, 9001, 'TKT-9001', N'Especes', 1, 10, 10, 10, 10, 0);
    PRINT N'[KO] FK_FaitVentes_Date non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%FK_FaitVentes_Date%' BEGIN PRINT N'[OK] FK_FaitVentes_Date declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour FK_FaitVentes_Date : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Fait_Ventes (sk_date, sk_produit, sk_magasin, sk_client, id_ligne_oltp, id_ticket_oltp, numero_ticket, mode_paiement, quantite, prix_unitaire_applique, prix_catalogue_unitaire, montant_ligne_ttc, montant_catalogue_ttc, ecart_prix_ttc)
    VALUES (20260101, -999, @sk_mag, @sk_cli, 9002, 9002, 'TKT-9002', N'Especes', 1, 10, 10, 10, 10, 0);
    PRINT N'[KO] FK_FaitVentes_Produit non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%FK_FaitVentes_Produit%' BEGIN PRINT N'[OK] FK_FaitVentes_Produit declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour FK_FaitVentes_Produit : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Fait_Ventes (sk_date, sk_produit, sk_magasin, sk_client, id_ligne_oltp, id_ticket_oltp, numero_ticket, mode_paiement, quantite, prix_unitaire_applique, prix_catalogue_unitaire, montant_ligne_ttc, montant_catalogue_ttc, ecart_prix_ttc)
    VALUES (20260101, @sk_prod, -999, @sk_cli, 9003, 9003, 'TKT-9003', N'Especes', 1, 10, 10, 10, 10, 0);
    PRINT N'[KO] FK_FaitVentes_Magasin non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%FK_FaitVentes_Magasin%' BEGIN PRINT N'[OK] FK_FaitVentes_Magasin declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour FK_FaitVentes_Magasin : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Fait_Ventes (sk_date, sk_produit, sk_magasin, sk_client, id_ligne_oltp, id_ticket_oltp, numero_ticket, mode_paiement, quantite, prix_unitaire_applique, prix_catalogue_unitaire, montant_ligne_ttc, montant_catalogue_ttc, ecart_prix_ttc)
    VALUES (20260101, @sk_prod, @sk_mag, -999, 9004, 9004, 'TKT-9004', N'Especes', 1, 10, 10, 10, 10, 0);
    PRINT N'[KO] FK_FaitVentes_Client non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%FK_FaitVentes_Client%' BEGIN PRINT N'[OK] FK_FaitVentes_Client declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour FK_FaitVentes_Client : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Fait_Applications_Promo (sk_date, sk_produit, sk_magasin, sk_campagne, sk_type_promo, ref_application, remise_pct, budget_da, nb_applications, statut_qualite_etl)
    VALUES (99999999, @sk_prod, @sk_mag, @sk_camp, @sk_type, 'PRO-901', 10, 100, 1, 'VALIDE_BRUT');
    PRINT N'[KO] FK_FaitPromo_Date non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%FK_FaitPromo_Date%' BEGIN PRINT N'[OK] FK_FaitPromo_Date declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour FK_FaitPromo_Date : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Fait_Applications_Promo (sk_date, sk_produit, sk_magasin, sk_campagne, sk_type_promo, ref_application, remise_pct, budget_da, nb_applications, statut_qualite_etl)
    VALUES (20260101, -999, @sk_mag, @sk_camp, @sk_type, 'PRO-902', 10, 100, 1, 'VALIDE_BRUT');
    PRINT N'[KO] FK_FaitPromo_Produit non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%FK_FaitPromo_Produit%' BEGIN PRINT N'[OK] FK_FaitPromo_Produit declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour FK_FaitPromo_Produit : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Fait_Applications_Promo (sk_date, sk_produit, sk_magasin, sk_campagne, sk_type_promo, ref_application, remise_pct, budget_da, nb_applications, statut_qualite_etl)
    VALUES (20260101, @sk_prod, -999, @sk_camp, @sk_type, 'PRO-903', 10, 100, 1, 'VALIDE_BRUT');
    PRINT N'[KO] FK_FaitPromo_Magasin non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%FK_FaitPromo_Magasin%' BEGIN PRINT N'[OK] FK_FaitPromo_Magasin declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour FK_FaitPromo_Magasin : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Fait_Applications_Promo (sk_date, sk_produit, sk_magasin, sk_campagne, sk_type_promo, ref_application, remise_pct, budget_da, nb_applications, statut_qualite_etl)
    VALUES (20260101, @sk_prod, @sk_mag, -999, @sk_type, 'PRO-904', 10, 100, 1, 'VALIDE_BRUT');
    PRINT N'[KO] FK_FaitPromo_Campagne non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%FK_FaitPromo_Campagne%' BEGIN PRINT N'[OK] FK_FaitPromo_Campagne declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour FK_FaitPromo_Campagne : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Fait_Applications_Promo (sk_date, sk_produit, sk_magasin, sk_campagne, sk_type_promo, ref_application, remise_pct, budget_da, nb_applications, statut_qualite_etl)
    VALUES (20260101, @sk_prod, @sk_mag, @sk_camp, -999, 'PRO-905', 10, 100, 1, 'VALIDE_BRUT');
    PRINT N'[KO] FK_FaitPromo_TypePromo non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%FK_FaitPromo_TypePromo%' BEGIN PRINT N'[OK] FK_FaitPromo_TypePromo declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour FK_FaitPromo_TypePromo : ' + @err; SET @nb_ko += 1; END;
END CATCH;

-- ============================================================================
-- 4. Tests negatifs : 8 UNIQUE
-- ============================================================================
BEGIN TRY
    INSERT INTO dbo.Dim_Date (sk_date, date_complete, jour_du_mois, numero_semaine_iso, annee_semaine_iso, numero_mois, libelle_mois, annee_mois, numero_trimestre, libelle_trimestre, annee, jour_semaine_iso, libelle_jour_semaine, est_weekend, est_fin_debut_mois, est_ramadan_indicatif, libelle_evenement_indicatif)
    VALUES (99999999, '2026-01-01', 1, 1, '2026-S01', 1, N'Janvier', '2026-01', 1, 'T1 2026', 2026, 4, N'Jeudi', 0, 1, 0, N'Aucun');
    PRINT N'[KO] UQ_Dim_Date_DateComplete non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%UQ_Dim_Date_DateComplete%' BEGIN PRINT N'[OK] UQ_Dim_Date_DateComplete declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour UQ_Dim_Date_DateComplete : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Dim_Produit (code_produit, id_produit_oltp, libelle_produit, prix_catalogue, actif, id_categorie_oltp, code_categorie, libelle_categorie)
    VALUES ('PRD-001', 2, N'Dup', 10, 1, 1, 'CAT-01', N'Cat');
    PRINT N'[KO] UQ_Dim_Produit_Code non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%UQ_Dim_Produit_Code%' BEGIN PRINT N'[OK] UQ_Dim_Produit_Code declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour UQ_Dim_Produit_Code : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Dim_Magasin (code_magasin, id_magasin_oltp, nom_magasin, ville, surface_m2, date_ouverture, id_zone_oltp, code_zone, libelle_zone)
    VALUES ('MAG-001', 2, N'Dup', N'V', 100, '2020-01-01', 1, 'ZON-01', N'Z');
    PRINT N'[KO] UQ_Dim_Magasin_Code non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%UQ_Dim_Magasin_Code%' BEGIN PRINT N'[OK] UQ_Dim_Magasin_Code declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour UQ_Dim_Magasin_Code : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Dim_Client (code_client, id_client_oltp, date_inscription, est_identifie, segment)
    VALUES ('CLI-0001', 2, '2025-01-01', 1, N'Regulier');
    PRINT N'[KO] UQ_Dim_Client_Code non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%UQ_Dim_Client_Code%' BEGIN PRINT N'[OK] UQ_Dim_Client_Code declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour UQ_Dim_Client_Code : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Dim_Campagne (code_campagne, libelle_campagne) VALUES ('CAMP-01', N'Dup');
    PRINT N'[KO] UQ_Dim_Campagne_Code non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%UQ_Dim_Campagne_Code%' BEGIN PRINT N'[OK] UQ_Dim_Campagne_Code declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour UQ_Dim_Campagne_Code : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Dim_Type_Promotion (code_type_promo, libelle_type_promo) VALUES (N'Coupon', N'Dup');
    PRINT N'[KO] UQ_Dim_Type_Promotion_Code non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%UQ_Dim_Type_Promotion_Code%' BEGIN PRINT N'[OK] UQ_Dim_Type_Promotion_Code declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour UQ_Dim_Type_Promotion_Code : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Fait_Ventes (sk_date, sk_produit, sk_magasin, sk_client, id_ligne_oltp, id_ticket_oltp, numero_ticket, mode_paiement, quantite, prix_unitaire_applique, prix_catalogue_unitaire, montant_ligne_ttc, montant_catalogue_ttc, ecart_prix_ttc)
    VALUES (20260101, @sk_prod, @sk_mag, @sk_cli, 1, 9005, 'TKT-9005', N'Especes', 1, 10, 10, 10, 10, 0);
    PRINT N'[KO] UQ_FaitVentes_IdLigneOLTP non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%UQ_FaitVentes_IdLigneOLTP%' BEGIN PRINT N'[OK] UQ_FaitVentes_IdLigneOLTP declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour UQ_FaitVentes_IdLigneOLTP : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Fait_Applications_Promo (sk_date, sk_produit, sk_magasin, sk_campagne, sk_type_promo, ref_application, remise_pct, budget_da, nb_applications, statut_qualite_etl)
    VALUES (20260101, @sk_prod, @sk_mag, @sk_camp, @sk_type, 'PRO-001', 10, 100, 1, 'VALIDE_BRUT');
    PRINT N'[KO] UQ_FaitPromo_RefApplication non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%UQ_FaitPromo_RefApplication%' BEGIN PRINT N'[OK] UQ_FaitPromo_RefApplication declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour UQ_FaitPromo_RefApplication : ' + @err; SET @nb_ko += 1; END;
END CATCH;

-- ============================================================================
-- 5. Tests negatifs : 12 CHECK
-- ============================================================================
BEGIN TRY
    INSERT INTO dbo.Fait_Ventes (sk_date, sk_produit, sk_magasin, sk_client, id_ligne_oltp, id_ticket_oltp, numero_ticket, mode_paiement, quantite, prix_unitaire_applique, prix_catalogue_unitaire, montant_ligne_ttc, montant_catalogue_ttc, ecart_prix_ttc)
    VALUES (20260101, @sk_prod, @sk_mag, @sk_cli, 9101, 9101, 'TKT-9101', N'Especes', 0, 10.00, 10.00, 10.00, 10.00, 0.00);
    PRINT N'[KO] CK_FaitVentes_Quantite non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%CK_FaitVentes_Quantite%' BEGIN PRINT N'[OK] CK_FaitVentes_Quantite declenchee (quantite=0 refuse).'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour CK_FaitVentes_Quantite : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Fait_Ventes (sk_date, sk_produit, sk_magasin, sk_client, id_ligne_oltp, id_ticket_oltp, numero_ticket, mode_paiement, quantite, prix_unitaire_applique, prix_catalogue_unitaire, montant_ligne_ttc, montant_catalogue_ttc, ecart_prix_ttc)
    VALUES (20260101, @sk_prod, @sk_mag, @sk_cli, 9102, 9102, 'TKT-9102', N'Especes', 1, 0.00, 10.00, 10.00, 10.00, 0.00);
    PRINT N'[KO] CK_FaitVentes_PrixApplique non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%CK_FaitVentes_PrixApplique%' BEGIN PRINT N'[OK] CK_FaitVentes_PrixApplique declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour CK_FaitVentes_PrixApplique : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Fait_Ventes (sk_date, sk_produit, sk_magasin, sk_client, id_ligne_oltp, id_ticket_oltp, numero_ticket, mode_paiement, quantite, prix_unitaire_applique, prix_catalogue_unitaire, montant_ligne_ttc, montant_catalogue_ttc, ecart_prix_ttc)
    VALUES (20260101, @sk_prod, @sk_mag, @sk_cli, 9103, 9103, 'TKT-9103', N'Especes', 1, 10.00, 0.00, 10.00, 10.00, 0.00);
    PRINT N'[KO] CK_FaitVentes_PrixCatalogue non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%CK_FaitVentes_PrixCatalogue%' BEGIN PRINT N'[OK] CK_FaitVentes_PrixCatalogue declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour CK_FaitVentes_PrixCatalogue : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Fait_Ventes (sk_date, sk_produit, sk_magasin, sk_client, id_ligne_oltp, id_ticket_oltp, numero_ticket, mode_paiement, quantite, prix_unitaire_applique, prix_catalogue_unitaire, montant_ligne_ttc, montant_catalogue_ttc, ecart_prix_ttc)
    VALUES (20260101, @sk_prod, @sk_mag, @sk_cli, 9104, 9104, 'TKT-9104', N'Especes', 1, 10.00, 10.00, 0.00, 10.00, 10.00);
    PRINT N'[KO] CK_FaitVentes_MontantLigne non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%CK_FaitVentes_MontantLigne%' BEGIN PRINT N'[OK] CK_FaitVentes_MontantLigne declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour CK_FaitVentes_MontantLigne : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Fait_Ventes (sk_date, sk_produit, sk_magasin, sk_client, id_ligne_oltp, id_ticket_oltp, numero_ticket, mode_paiement, quantite, prix_unitaire_applique, prix_catalogue_unitaire, montant_ligne_ttc, montant_catalogue_ttc, ecart_prix_ttc)
    VALUES (20260101, @sk_prod, @sk_mag, @sk_cli, 9105, 9105, 'TKT-9105', N'Especes', 1, 10.00, 10.00, 10.00, 0.00, -10.00);
    PRINT N'[KO] CK_FaitVentes_MontantCatalogue non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%CK_FaitVentes_MontantCatalogue%' BEGIN PRINT N'[OK] CK_FaitVentes_MontantCatalogue declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour CK_FaitVentes_MontantCatalogue : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Fait_Ventes (sk_date, sk_produit, sk_magasin, sk_client, id_ligne_oltp, id_ticket_oltp, numero_ticket, mode_paiement, quantite, prix_unitaire_applique, prix_catalogue_unitaire, montant_ligne_ttc, montant_catalogue_ttc, ecart_prix_ttc)
    VALUES (20260101, @sk_prod, @sk_mag, @sk_cli, 9106, 9106, 'TKT-9106', N'Cheque', 1, 10.00, 10.00, 10.00, 10.00, 0.00);
    PRINT N'[KO] CK_FaitVentes_ModePaiement non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%CK_FaitVentes_ModePaiement%' BEGIN PRINT N'[OK] CK_FaitVentes_ModePaiement declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour CK_FaitVentes_ModePaiement : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Fait_Ventes (sk_date, sk_produit, sk_magasin, sk_client, id_ligne_oltp, id_ticket_oltp, numero_ticket, mode_paiement, quantite, prix_unitaire_applique, prix_catalogue_unitaire, montant_ligne_ttc, montant_catalogue_ttc, ecart_prix_ttc)
    VALUES (20260101, @sk_prod, @sk_mag, @sk_cli, 9107, 9107, 'TKT-9107', N'Especes', 2, 10.00, 10.00, 25.00, 20.00, -5.00);
    PRINT N'[KO] CK_FaitVentes_CoherenceMontant non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%CK_FaitVentes_CoherenceMontant%' BEGIN PRINT N'[OK] CK_FaitVentes_CoherenceMontant declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour CK_FaitVentes_CoherenceMontant : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Fait_Ventes (sk_date, sk_produit, sk_magasin, sk_client, id_ligne_oltp, id_ticket_oltp, numero_ticket, mode_paiement, quantite, prix_unitaire_applique, prix_catalogue_unitaire, montant_ligne_ttc, montant_catalogue_ttc, ecart_prix_ttc)
    VALUES (20260101, @sk_prod, @sk_mag, @sk_cli, 9108, 9108, 'TKT-9108', N'Especes', 2, 10.00, 12.00, 20.00, 24.00, 99.00);
    PRINT N'[KO] CK_FaitVentes_CoherenceEcart non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%CK_FaitVentes_CoherenceEcart%' BEGIN PRINT N'[OK] CK_FaitVentes_CoherenceEcart declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour CK_FaitVentes_CoherenceEcart : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Fait_Applications_Promo (sk_date, sk_produit, sk_magasin, sk_campagne, sk_type_promo, ref_application, remise_pct, budget_da, nb_applications, statut_qualite_etl)
    VALUES (20260101, @sk_prod, @sk_mag, @sk_camp, @sk_type, 'PRO-911', -0.01, 100.00, 1, 'VALIDE_BRUT');
    PRINT N'[KO] CK_FaitPromo_RemisePct (-0.01) non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%CK_FaitPromo_RemisePct%' BEGIN PRINT N'[OK] CK_FaitPromo_RemisePct (-0.01 refuse) declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour CK_FaitPromo_RemisePct (-0.01) : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Fait_Applications_Promo (sk_date, sk_produit, sk_magasin, sk_campagne, sk_type_promo, ref_application, remise_pct, budget_da, nb_applications, statut_qualite_etl)
    VALUES (20260101, @sk_prod, @sk_mag, @sk_camp, @sk_type, 'PRO-912', 100.01, 100.00, 1, 'VALIDE_BRUT');
    PRINT N'[KO] CK_FaitPromo_RemisePct (100.01) non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%CK_FaitPromo_RemisePct%' BEGIN PRINT N'[OK] CK_FaitPromo_RemisePct (100.01 refuse) declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour CK_FaitPromo_RemisePct (100.01) : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Fait_Applications_Promo (sk_date, sk_produit, sk_magasin, sk_campagne, sk_type_promo, ref_application, remise_pct, budget_da, nb_applications, statut_qualite_etl)
    VALUES (20260101, @sk_prod, @sk_mag, @sk_camp, @sk_type, 'PRO-913', 10.00, -1.00, 1, 'VALIDE_BRUT');
    PRINT N'[KO] CK_FaitPromo_BudgetDA non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%CK_FaitPromo_BudgetDA%' BEGIN PRINT N'[OK] CK_FaitPromo_BudgetDA (-1 refuse) declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour CK_FaitPromo_BudgetDA : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Fait_Applications_Promo (sk_date, sk_produit, sk_magasin, sk_campagne, sk_type_promo, ref_application, remise_pct, budget_da, nb_applications, statut_qualite_etl)
    VALUES (20260101, @sk_prod, @sk_mag, @sk_camp, @sk_type, 'PRO-914', 10.00, 100.00, 2, 'VALIDE_BRUT');
    PRINT N'[KO] CK_FaitPromo_NbApplications non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%CK_FaitPromo_NbApplications%' BEGIN PRINT N'[OK] CK_FaitPromo_NbApplications declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour CK_FaitPromo_NbApplications : ' + @err; SET @nb_ko += 1; END;
END CATCH;

BEGIN TRY
    INSERT INTO dbo.Fait_Applications_Promo (sk_date, sk_produit, sk_magasin, sk_campagne, sk_type_promo, ref_application, remise_pct, budget_da, nb_applications, statut_qualite_etl)
    VALUES (20260101, @sk_prod, @sk_mag, @sk_camp, @sk_type, 'PRO-915', 10.00, 100.00, 1, 'AUTRE');
    PRINT N'[KO] CK_FaitPromo_StatutQualite non declenchee.'; SET @nb_ko += 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_MESSAGE();
    IF @err LIKE '%CK_FaitPromo_StatutQualite%' BEGIN PRINT N'[OK] CK_FaitPromo_StatutQualite declenchee.'; SET @nb_ok += 1; END
    ELSE BEGIN PRINT N'[KO] Mauvaise erreur pour CK_FaitPromo_StatutQualite : ' + @err; SET @nb_ko += 1; END;
END CATCH;

ROLLBACK TRAN;
PRINT CONCAT(N'[BILAN TESTS DWH] OK = ', @nb_ok, N' | KO = ', @nb_ko);
IF @nb_ko > 0
    THROW 50002, N'Au moins un test DWH a echoue.', 1;
GO


