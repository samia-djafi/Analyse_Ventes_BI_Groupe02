/* ============================================================================
   Projet BI 02 -- Analyse des ventes et du comportement d'achat (UMMTO 4e Ing IA)
   Script    : 04_tests_staging_ods_ssis.sql (Option B - ODS + SSIS)
   Objectif  : Tests de creation et de structure de Gr02_Ventes_Staging
               et Gr02_Ventes_ODS (tables, PK, FK, UNIQUE, CHECK, index,
               absence de sk_* dans l'ODS, garde-fous 50002 et 50003 en ROLLBACK).
   Encodage  : ASCII strict sans accent (DC-34)
   ============================================================================ */

SET NOCOUNT ON;
SET XACT_ABORT OFF;

DECLARE @nb_ok INT = 0;
DECLARE @nb_ko INT = 0;

-- ============================================================================
-- PARTIE 1 : Gr02_Ventes_Staging
-- ============================================================================
USE Gr02_Ventes_Staging;

DECLARE @nb_tables_stg INT = (
    SELECT COUNT(*)
    FROM sys.tables
    WHERE schema_id = SCHEMA_ID(N'dbo')
      AND name IN (
          N'stg_oltp_Zone', N'stg_oltp_Categorie', N'stg_oltp_Client',
          N'stg_oltp_Magasin', N'stg_oltp_Produit', N'stg_oltp_Ticket',
          N'stg_oltp_LigneVente', N'stg_csv_campagnes_promo', N'stg_csv_valide',
          N'etl_rejets', N'etl_quarantaine', N'etl_journal'
      )
);
IF @nb_tables_stg = 12
BEGIN
    PRINT N'[OK] Gr02_Ventes_Staging : 12 tables presentes.';
    SET @nb_ok += 1;
END
ELSE
BEGIN
    PRINT N'[KO] Gr02_Ventes_Staging : attendu 12 tables, trouve = ' + CAST(@nb_tables_stg AS NVARCHAR(10));
    SET @nb_ko += 1;
END;

DECLARE @nb_pk_stg INT = (
    SELECT COUNT(*) FROM sys.key_constraints kc
    INNER JOIN sys.tables t ON t.object_id = kc.parent_object_id
    WHERE kc.type = 'PK' AND t.schema_id = SCHEMA_ID(N'dbo')
);
IF @nb_pk_stg = 12
BEGIN
    PRINT N'[OK] Gr02_Ventes_Staging : 12 PK presentes.';
    SET @nb_ok += 1;
END
ELSE
BEGIN
    PRINT N'[KO] Gr02_Ventes_Staging : PK attendu = 12, trouve = ' + CAST(@nb_pk_stg AS NVARCHAR(10));
    SET @nb_ko += 1;
END;

DECLARE @nb_ix_stg INT = (
    SELECT COUNT(*) FROM sys.indexes i
    INNER JOIN sys.tables t ON t.object_id = i.object_id
    WHERE t.schema_id = SCHEMA_ID(N'dbo') AND i.type_desc = N'NONCLUSTERED'
);
IF @nb_ix_stg = 7
BEGIN
    PRINT N'[OK] Gr02_Ventes_Staging : 7 index non-clustered presents.';
    SET @nb_ok += 1;
END
ELSE
BEGIN
    PRINT N'[KO] Gr02_Ventes_Staging : index attendu = 7, trouve = ' + CAST(@nb_ix_stg AS NVARCHAR(10));
    SET @nb_ko += 1;
END;

DECLARE @nb_ctr_stg INT = (
    SELECT
        (SELECT COUNT(*) FROM sys.check_constraints cc INNER JOIN sys.tables t ON t.object_id = cc.parent_object_id WHERE t.name LIKE N'stg_%')
      + (SELECT COUNT(*) FROM sys.foreign_keys fk INNER JOIN sys.tables t ON t.object_id = fk.parent_object_id WHERE t.name LIKE N'stg_%')
      + (SELECT COUNT(*) FROM sys.key_constraints kc INNER JOIN sys.tables t ON t.object_id = kc.parent_object_id WHERE kc.type = 'UQ' AND t.name LIKE N'stg_%')
);
IF @nb_ctr_stg = 0
BEGIN
    PRINT N'[OK] Gr02_Ventes_Staging : 0 contrainte metier sur stg_*.';
    SET @nb_ok += 1;
END
ELSE
BEGIN
    PRINT N'[KO] Gr02_Ventes_Staging : contraintes metier sur stg_* = ' + CAST(@nb_ctr_stg AS NVARCHAR(10));
    SET @nb_ko += 1;
END;

DECLARE @nb_non_nvarchar INT = (
    SELECT COUNT(*)
    FROM sys.tables t
    INNER JOIN sys.columns c ON c.object_id = t.object_id
    INNER JOIN sys.types ty ON ty.user_type_id = c.user_type_id
    WHERE t.name LIKE N'stg_%'
      AND c.name NOT IN (N'id_stg', N'id_valide', N'lot_etl_id', N'date_extraction', N'num_ligne_csv')
      AND ty.name <> N'nvarchar'
);
IF @nb_non_nvarchar = 0
BEGIN
    PRINT N'[OK] Gr02_Ventes_Staging : toutes les colonnes metier stg_* en NVARCHAR.';
    SET @nb_ok += 1;
END
ELSE
BEGIN
    PRINT N'[KO] Gr02_Ventes_Staging : colonnes non-NVARCHAR = ' + CAST(@nb_non_nvarchar AS NVARCHAR(10));
    SET @nb_ko += 1;
END;

-- Garde-fou 50002 en ROLLBACK
BEGIN TRAN;
    INSERT INTO dbo.stg_oltp_Zone (lot_etl_id, id_zone, code_zone, libelle_zone)
    VALUES ('TEST_GF', N'1', N'ZN-01', N'Test');
    DECLARE @gf_stg BIT = 0;
    BEGIN TRY
        IF (SELECT COALESCE(SUM(p.rows), 0) FROM sys.partitions p INNER JOIN sys.tables t ON t.object_id = p.object_id WHERE t.schema_id = SCHEMA_ID(N'dbo') AND p.index_id IN (0, 1)) > 0
            THROW 50002, N'[GARDE-FOU] Staging non vide.', 1;
    END TRY
    BEGIN CATCH
        IF ERROR_NUMBER() = 50002 SET @gf_stg = 1;
    END CATCH;
ROLLBACK TRAN;

IF @gf_stg = 1
BEGIN
    PRINT N'[OK] Garde-fou Staging_SSIS (50002) declenche en ROLLBACK.';
    SET @nb_ok += 1;
END
ELSE
BEGIN
    PRINT N'[KO] Garde-fou Staging_SSIS non declenche.';
    SET @nb_ko += 1;
END;

-- ============================================================================
-- PARTIE 2 : Gr02_Ventes_ODS
-- ============================================================================
USE Gr02_Ventes_ODS;

DECLARE @nb_tables_ods INT = (
    SELECT COUNT(*)
    FROM sys.tables
    WHERE schema_id = SCHEMA_ID(N'dbo')
      AND name IN (
          N'ods_Zone', N'ods_Categorie', N'ods_Magasin', N'ods_Produit',
          N'ods_Client', N'ods_Ticket', N'ods_LigneVente', N'ods_Applications_Promo'
      )
);
IF @nb_tables_ods = 8
BEGIN
    PRINT N'[OK] Gr02_Ventes_ODS : 8 tables presentes.';
    SET @nb_ok += 1;
END
ELSE
BEGIN
    PRINT N'[KO] Gr02_Ventes_ODS : attendu 8 tables, trouve = ' + CAST(@nb_tables_ods AS NVARCHAR(10));
    SET @nb_ko += 1;
END;

DECLARE @nb_sk_ods INT = (
    SELECT COUNT(*) FROM sys.columns c
    INNER JOIN sys.tables t ON t.object_id = c.object_id
    WHERE t.schema_id = SCHEMA_ID(N'dbo') AND c.name LIKE N'sk[_]%'
);
IF @nb_sk_ods = 0
BEGIN
    PRINT N'[OK] Gr02_Ventes_ODS : aucune cle de substitution sk_* (grain operationnel respecte).';
    SET @nb_ok += 1;
END
ELSE
BEGIN
    PRINT N'[KO] Gr02_Ventes_ODS : colonnes sk_* trouvees = ' + CAST(@nb_sk_ods AS NVARCHAR(10));
    SET @nb_ko += 1;
END;

DECLARE @nb_fk_ods INT = (SELECT COUNT(*) FROM sys.foreign_keys WHERE schema_id = SCHEMA_ID(N'dbo'));
DECLARE @nb_uq_ods INT = (SELECT COUNT(*) FROM sys.key_constraints WHERE type = 'UQ' AND schema_id = SCHEMA_ID(N'dbo'));
DECLARE @nb_ck_ods INT = (SELECT COUNT(*) FROM sys.check_constraints WHERE schema_id = SCHEMA_ID(N'dbo'));
DECLARE @nb_ix_ods INT = (
    SELECT COUNT(*) FROM sys.indexes i
    INNER JOIN sys.tables t ON t.object_id = i.object_id
    WHERE t.schema_id = SCHEMA_ID(N'dbo') AND i.type_desc = N'NONCLUSTERED' AND i.is_unique_constraint = 0
);
IF @nb_fk_ods = 8 AND @nb_uq_ods = 6 AND @nb_ck_ods = 10 AND @nb_ix_ods = 3
BEGIN
    PRINT N'[OK] Gr02_Ventes_ODS : 8 FK, 6 UNIQUE, 10 CHECK, 3 index non-clustered.';
    SET @nb_ok += 1;
END
ELSE
BEGIN
    PRINT N'[KO] Gr02_Ventes_ODS : FK=' + CAST(@nb_fk_ods AS NVARCHAR(10)) + N' UQ=' + CAST(@nb_uq_ods AS NVARCHAR(10)) + N' CK=' + CAST(@nb_ck_ods AS NVARCHAR(10)) + N' IX=' + CAST(@nb_ix_ods AS NVARCHAR(10));
    SET @nb_ko += 1;
END;

-- Garde-fou 50003 en ROLLBACK
BEGIN TRAN;
    INSERT INTO dbo.ods_Zone (id_zone_oltp, code_zone, libelle_zone, lot_etl_id)
    VALUES (1, 'ZN-01', N'Test', 'TEST_GF');
    DECLARE @gf_ods BIT = 0;
    BEGIN TRY
        IF (SELECT COALESCE(SUM(p.rows), 0) FROM sys.partitions p INNER JOIN sys.tables t ON t.object_id = p.object_id WHERE t.schema_id = SCHEMA_ID(N'dbo') AND p.index_id IN (0, 1)) > 0
            THROW 50003, N'[GARDE-FOU] ODS non vide.', 1;
    END TRY
    BEGIN CATCH
        IF ERROR_NUMBER() = 50003 SET @gf_ods = 1;
    END CATCH;
ROLLBACK TRAN;

IF @gf_ods = 1
BEGIN
    PRINT N'[OK] Garde-fou ODS (50003) declenche en ROLLBACK.';
    SET @nb_ok += 1;
END
ELSE
BEGIN
    PRINT N'[KO] Garde-fou ODS non declenche.';
    SET @nb_ko += 1;
END;

PRINT N'';
PRINT N'=== BILAN TESTS STAGING_SSIS & ODS : OK = ' + CAST(@nb_ok AS NVARCHAR(10)) + N' | KO = ' + CAST(@nb_ko AS NVARCHAR(10)) + N' ===';
IF @nb_ko > 0
    RAISERROR(N'Echec d''au moins un test DDL Option B.', 16, 1);
GO

