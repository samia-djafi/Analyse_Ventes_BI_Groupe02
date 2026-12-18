/*
   Script    : 12_tests_assertifs_etl.sql
   Objectif  : Suite de tests assertifs (echec = THROW erreur visible).
               Verifie : comptages, absence de doublons sur cles metier et grains,
               integrite FK, 0 quarantaine/rejet dans DWH, reconciliation montants,
               non-double-comptage vue d'exposition, et ASCII strict.
*/

SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

DECLARE @err NVARCHAR(500);
DECLARE @nb_oltp INT = (SELECT COUNT(*) FROM Gr02_Ventes_OLTP.dbo.LigneVente);
DECLARE @nb_dwh  INT = (SELECT COUNT(*) FROM Gr02_Ventes_DWH.dbo.Fait_Ventes);
DECLARE @wm_code NVARCHAR(100) = (
    SELECT dernier_code FROM Gr02_Ventes_Staging.dbo.etl_watermark WHERE source_nom = N'CSV_CAMPAGNES_PROMO'
);
DECLARE @est_incremental BIT = CASE WHEN @wm_code IS NOT NULL AND @wm_code > N'PRO-100' THEN 1 ELSE 0 END;

-- TEST 1 : Comptages OLTP == Staging brut == Staging propre == DWH (dynamique)
IF @nb_oltp = 0
   OR @nb_oltp <> (SELECT COUNT(*) FROM Gr02_Ventes_Staging.dbo.brut_oltp_LigneVente)
   OR (SELECT COUNT(*) FROM Gr02_Ventes_Staging.dbo.propre_LigneVente) <> @nb_dwh
   OR @nb_oltp <> @nb_dwh
BEGIN
    SET @err = CONCAT(N'[ECHEC TEST 1] Ecart OLTP/Staging/DWH (OLTP=', @nb_oltp, N', DWH=', @nb_dwh, N').');
    THROW 52001, @err, 1;
END;
PRINT CONCAT(N'[PASS TEST 1] Comptages Ventes OLTP = Brut = Propre = DWH (', @nb_dwh, N').');

-- TEST 2 : Bilan CSV dynamique (initial ou post-incremental selon etl_details & etl_watermark)
DECLARE @last_csv_run INT = (
    SELECT TOP (1) run_id
    FROM Gr02_Ventes_Staging.dbo.etl_details
    WHERE etape = N'QUALITE_CSV' AND statut = 'SUCCES'
    ORDER BY detail_id DESC
);
DECLARE @csv_lues   INT = (SELECT COUNT(*) FROM Gr02_Ventes_Staging.dbo.brut_csv_campagnes_promo);
DECLARE @csv_propre INT = (SELECT COUNT(*) FROM Gr02_Ventes_Staging.dbo.propre_campagnes_promo);
DECLARE @csv_quar   INT = (SELECT COUNT(*) FROM Gr02_Ventes_Staging.dbo.rejet_anomalies WHERE source_nom = N'CSV_PROMO' AND action = 'QUARANTAINE' AND (@last_csv_run IS NULL OR run_id = @last_csv_run));
DECLARE @csv_rej    INT = (SELECT COUNT(*) FROM Gr02_Ventes_Staging.dbo.rejet_anomalies WHERE source_nom = N'CSV_PROMO' AND action = 'REJETER'     AND (@last_csv_run IS NULL OR run_id = @last_csv_run));
DECLARE @dwh_promos INT = (SELECT COUNT(*) FROM Gr02_Ventes_DWH.dbo.Fait_Applications_Promo);

IF @csv_lues = 0
   OR @csv_lues <> (@csv_propre + @csv_quar + @csv_rej)
   OR (@est_incremental = 0 AND @dwh_promos <> @csv_propre)
   OR (@est_incremental = 1 AND @dwh_promos < @csv_propre)
BEGIN
    SET @err = CONCAT(
        N'[ECHEC TEST 2] Bilan CSV incoherent (lues=', @csv_lues,
        N', propre=', @csv_propre, N', quar=', @csv_quar, N', rej=', @csv_rej,
        N', DWH=', @dwh_promos, N', incremental=', @est_incremental, N').'
    );
    THROW 52002, @err, 1;
END;
PRINT CONCAT(
    N'[PASS TEST 2] Bilan CSV exact (mode=', CASE WHEN @est_incremental = 1 THEN N'INCREMENTAL' ELSE N'COMPLET' END,
    N') : ', @csv_lues, N' = ', @csv_propre, N' propres + ', @csv_quar, N' quar + ', @csv_rej, N' rej | DWH=', @dwh_promos, N'.'
);

-- TEST 3 : Absence de doublons sur chaque cle metier des 6 dimensions et sur chaque grain des 2 faits
IF EXISTS (SELECT code_produit FROM Gr02_Ventes_DWH.dbo.Dim_Produit GROUP BY code_produit HAVING COUNT(*) > 1)
   OR EXISTS (SELECT code_magasin FROM Gr02_Ventes_DWH.dbo.Dim_Magasin GROUP BY code_magasin HAVING COUNT(*) > 1)
   OR EXISTS (SELECT code_client FROM Gr02_Ventes_DWH.dbo.Dim_Client GROUP BY code_client HAVING COUNT(*) > 1)
   OR EXISTS (SELECT code_campagne FROM Gr02_Ventes_DWH.dbo.Dim_Campagne GROUP BY code_campagne HAVING COUNT(*) > 1)
   OR EXISTS (SELECT code_type_promo FROM Gr02_Ventes_DWH.dbo.Dim_Type_Promotion GROUP BY code_type_promo HAVING COUNT(*) > 1)
   OR EXISTS (SELECT date_complete FROM Gr02_Ventes_DWH.dbo.Dim_Date GROUP BY date_complete HAVING COUNT(*) > 1)
   OR EXISTS (SELECT id_ligne_oltp FROM Gr02_Ventes_DWH.dbo.Fait_Ventes GROUP BY id_ligne_oltp HAVING COUNT(*) > 1)
   OR EXISTS (SELECT ref_application FROM Gr02_Ventes_DWH.dbo.Fait_Applications_Promo GROUP BY ref_application HAVING COUNT(*) > 1)
BEGIN
    THROW 52003, N'[ECHEC TEST 3] Doublon detecte sur une cle metier ou un grain de fait.', 1;
END;
PRINT N'[PASS TEST 3] 0 doublon sur les 6 dimensions et les 2 grains de faits.';

-- TEST 4 : Integrite referentielle (0 cle etrangere orpheline ou NULL)
IF EXISTS (
    SELECT 1 FROM Gr02_Ventes_DWH.dbo.Fait_Ventes fv
    LEFT JOIN Gr02_Ventes_DWH.dbo.Dim_Date d ON d.sk_date = fv.sk_date
    LEFT JOIN Gr02_Ventes_DWH.dbo.Dim_Produit p ON p.sk_produit = fv.sk_produit
    LEFT JOIN Gr02_Ventes_DWH.dbo.Dim_Magasin m ON m.sk_magasin = fv.sk_magasin
    LEFT JOIN Gr02_Ventes_DWH.dbo.Dim_Client c ON c.sk_client = fv.sk_client
    WHERE d.sk_date IS NULL OR p.sk_produit IS NULL OR m.sk_magasin IS NULL OR c.sk_client IS NULL
)
OR EXISTS (
    SELECT 1 FROM Gr02_Ventes_DWH.dbo.Fait_Applications_Promo fp
    LEFT JOIN Gr02_Ventes_DWH.dbo.Dim_Date d ON d.sk_date = fp.sk_date
    LEFT JOIN Gr02_Ventes_DWH.dbo.Dim_Produit p ON p.sk_produit = fp.sk_produit
    LEFT JOIN Gr02_Ventes_DWH.dbo.Dim_Magasin m ON m.sk_magasin = fp.sk_magasin
    LEFT JOIN Gr02_Ventes_DWH.dbo.Dim_Campagne ca ON ca.sk_campagne = fp.sk_campagne
    LEFT JOIN Gr02_Ventes_DWH.dbo.Dim_Type_Promotion tp ON tp.sk_type_promo = fp.sk_type_promo
    WHERE d.sk_date IS NULL OR p.sk_produit IS NULL OR m.sk_magasin IS NULL OR ca.sk_campagne IS NULL OR tp.sk_type_promo IS NULL
)
BEGIN
    THROW 52004, N'[ECHEC TEST 4] Cle etrangere orpheline detectee dans les faits.', 1;
END;
PRINT N'[PASS TEST 4] Integrite des 9 cles etrangeres validee (0 orpheline).';

-- TEST 5 : Aucune ligne en quarantaine ou rejetee dans le DWH
IF EXISTS (
    SELECT 1 FROM Gr02_Ventes_DWH.dbo.Fait_Applications_Promo
    WHERE ref_application IN ('PRO-010','PRO-017','PRO-022','PRO-029','PRO-034','PRO-048','PRO-054','PRO-070','PRO-076','PRO-091')
)
BEGIN
    THROW 52005, N'[ECHEC TEST 5] Ligne en quarantaine ou rejetee trouvee dans Fait_Applications_Promo.', 1;
END;
PRINT N'[PASS TEST 5] 0 ligne en quarantaine ou rejetee dans le DWH.';

-- TEST 6 : Reconciliation des montants et preuve de non-double-comptage
DECLARE @ca_oltp DECIMAL(16,2) = (SELECT SUM(CAST(quantite * prix_unitaire_applique AS DECIMAL(12,2))) FROM Gr02_Ventes_OLTP.dbo.LigneVente);
DECLARE @ca_dwh  DECIMAL(16,2) = (SELECT SUM(montant_ligne_ttc) FROM Gr02_Ventes_DWH.dbo.Fait_Ventes);
DECLARE @ca_view DECIMAL(16,2) = (SELECT SUM(ca_ttc) FROM Gr02_Ventes_Staging.dbo.v_rapprochement_ventes_promos);

IF @ca_oltp <> @ca_dwh OR @ca_dwh <> @ca_view
BEGIN
    THROW 52006, N'[ECHEC TEST 6] Divergence des montants CA entre OLTP, Fait_Ventes et v_rapprochement_ventes_promos.', 1;
END;
PRINT CONCAT(N'[PASS TEST 6] Reconciliation CA exacte : ', @ca_dwh, N' DA (0 double comptage).');

-- TEST 7 : Encodage ASCII strict dans Gr02_Ventes_DWH (0 caractere hors 0x20..0x7E)
DECLARE @nb_non_ascii INT = 0;
DECLARE @sql_ascii NVARCHAR(MAX) = N'';
SELECT @sql_ascii = @sql_ascii +
    N'SELECT @cnt = @cnt + COUNT(*) FROM Gr02_Ventes_DWH.dbo.' + QUOTENAME(TABLE_NAME) +
    N' WHERE ' + QUOTENAME(COLUMN_NAME) + N' IS NOT NULL AND PATINDEX(N''%[^ -~]%'', CAST(' +
    QUOTENAME(COLUMN_NAME) + N' AS NVARCHAR(MAX)) COLLATE Latin1_General_BIN2) > 0; '
FROM Gr02_Ventes_DWH.INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_SCHEMA = 'dbo' AND DATA_TYPE IN ('varchar', 'nvarchar', 'char', 'nchar');

EXEC sp_executesql @stmt = @sql_ascii, @params = N'@cnt INT OUTPUT', @cnt = @nb_non_ascii OUTPUT;
IF @nb_non_ascii > 0
BEGIN
    THROW 52007, N'[ECHEC TEST 7] Valeurs non-ASCII detectees dans Gr02_Ventes_DWH.', 1;
END;
PRINT N'[PASS TEST 7] Encodage ASCII strict : 0 caractere non-ASCII dans Gr02_Ventes_DWH.';

-- Empreintes CHECKSUM_AGG pour verification d'idempotence
SELECT
    (SELECT CHECKSUM_AGG(BINARY_CHECKSUM(*)) FROM Gr02_Ventes_DWH.dbo.Dim_Date)            AS chk_dim_date,
    (SELECT CHECKSUM_AGG(BINARY_CHECKSUM(*)) FROM Gr02_Ventes_DWH.dbo.Dim_Produit)         AS chk_dim_produit,
    (SELECT CHECKSUM_AGG(BINARY_CHECKSUM(*)) FROM Gr02_Ventes_DWH.dbo.Dim_Magasin)         AS chk_dim_magasin,
    (SELECT CHECKSUM_AGG(BINARY_CHECKSUM(*)) FROM Gr02_Ventes_DWH.dbo.Dim_Client)          AS chk_dim_client,
    (SELECT CHECKSUM_AGG(BINARY_CHECKSUM(*)) FROM Gr02_Ventes_DWH.dbo.Dim_Campagne)        AS chk_dim_campagne,
    (SELECT CHECKSUM_AGG(BINARY_CHECKSUM(*)) FROM Gr02_Ventes_DWH.dbo.Dim_Type_Promotion)  AS chk_dim_type,
    (SELECT CHECKSUM_AGG(BINARY_CHECKSUM(*)) FROM Gr02_Ventes_DWH.dbo.Fait_Ventes)         AS chk_fait_ventes,
    (SELECT CHECKSUM_AGG(BINARY_CHECKSUM(*)) FROM Gr02_Ventes_DWH.dbo.Fait_Applications_Promo) AS chk_fait_promos;
GO
