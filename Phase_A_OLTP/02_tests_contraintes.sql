/* 
   Script    : 02_tests_contraintes.sql
   Objectif  : Vérifier chaque contrainte CHECK, UNIQUE et FK de Gr02_Ventes_OLTP
               en contrôlant le nom exact de la contrainte déclenchée.
*/

USE Gr02_Ventes_OLTP;
GO

SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET XACT_ABORT OFF; -- Permet de capturer les erreurs CHECK/FK/UNIQUE via TRY..CATCH
SET DATEFORMAT ymd;

-- Garde-fou : refuser l'execution si une table contient deja des donnees (protege contre RESEED 0)
IF EXISTS (SELECT 1 FROM dbo.Zone)
   OR EXISTS (SELECT 1 FROM dbo.Categorie)
   OR EXISTS (SELECT 1 FROM dbo.Client)
   OR EXISTS (SELECT 1 FROM dbo.Magasin)
   OR EXISTS (SELECT 1 FROM dbo.Produit)
   OR EXISTS (SELECT 1 FROM dbo.Ticket)
   OR EXISTS (SELECT 1 FROM dbo.LigneVente)
BEGIN
    THROW 50001, N'[GARDE-FOU] Gr02_Ventes_OLTP contient deja des donnees. Videz les tables avant d''executer 02_tests_contraintes.sql (DBCC CHECKIDENT RESEED 0).', 1;
END;

BEGIN TRANSACTION;

DECLARE @id_zone INT, @id_cat INT, @id_mag INT,
        @id_prd1 INT, @id_prd2 INT, @id_prd3 INT,
        @id_cli INT, @id_tkt INT;

PRINT N'=== 1. INSERTIONS VALIDES DE RÉFÉRENCE ET CAS LIMITES ACCEPTÉS ===';

INSERT INTO dbo.Zone (code_zone, libelle_zone) VALUES ('ZON-01', N'Centre');
SET @id_zone = SCOPE_IDENTITY();

INSERT INTO dbo.Categorie (code_categorie, libelle_categorie) VALUES ('CAT-01', N'Alimentaire sec');
SET @id_cat = SCOPE_IDENTITY();

INSERT INTO dbo.Magasin (code_magasin, nom_magasin, ville, surface_m2, date_ouverture, id_zone)
VALUES ('MAG-001', N'Magasin Test 01', N'Tizi Ouzou', 450, '2024-01-15', @id_zone);
SET @id_mag = SCOPE_IDENTITY();

INSERT INTO dbo.Produit (code_produit, libelle_produit, prix_catalogue, actif, id_categorie)
VALUES ('PRD-001', N'Produit Test 01', 250.00, 1, @id_cat);
SET @id_prd1 = SCOPE_IDENTITY();

INSERT INTO dbo.Produit (code_produit, libelle_produit, prix_catalogue, actif, id_categorie)
VALUES ('PRD-002', N'Produit Test 02', 300.00, 1, @id_cat);
SET @id_prd2 = SCOPE_IDENTITY();

INSERT INTO dbo.Produit (code_produit, libelle_produit, prix_catalogue, actif, id_categorie)
VALUES ('PRD-003', N'Produit Test 03', 150.00, 1, @id_cat);
SET @id_prd3 = SCOPE_IDENTITY();

-- Limite de collation insensible à la casse : 'prd-042' accepté par CK_Produit_Code_Plage
INSERT INTO dbo.Produit (code_produit, libelle_produit, prix_catalogue, actif, id_categorie)
VALUES ('prd-042', N'Produit Test Casse', 100.00, 1, @id_cat);
PRINT N'[OK - ACCEPTÉ (limite collation CI)] ''prd-042'' en minuscules accepté (normalisé en majuscules par l''ETL).';

INSERT INTO dbo.Client (code_client, date_inscription) VALUES ('CLI-0001', '2025-05-10');
SET @id_cli = SCOPE_IDENTITY();

-- Ticket valide à la dernière seconde autorisée (2026-06-30 23:59:59)
INSERT INTO dbo.Ticket (numero_ticket, date_heure_ticket, mode_paiement, id_magasin, id_client)
VALUES ('TKT-VALID-01', '2026-06-30 23:59:59', N'Carte bancaire', @id_mag, @id_cli);
SET @id_tkt = SCOPE_IDENTITY();
PRINT N'[OK - ACCEPTÉ] Ticket valide au 2026-06-30 23:59:59 avec client.';

-- Ticket anonyme valide à la première seconde autorisée (2026-01-01 00:00:00)
INSERT INTO dbo.Ticket (numero_ticket, date_heure_ticket, mode_paiement, id_magasin, id_client)
VALUES ('TKT-VALID-02', '2026-01-01 00:00:00', N'Espèces', @id_mag, NULL);
PRINT N'[OK - ACCEPTÉ] Ticket anonyme valide au 2026-01-01 00:00:00 (id_client NULL).';

-- LigneVente valide sur @id_prd1
INSERT INTO dbo.LigneVente (id_ticket, id_produit, quantite, prix_unitaire_applique)
VALUES (@id_tkt, @id_prd1, 2, 225.00);
PRINT N'[OK - ACCEPTÉ] LigneVente valide sur PRD-001.';

PRINT N'';
PRINT N'=== 2. TESTS D''INSERTIONS INVALIDES (CONTRAINTE EXACTE VÉRIFIÉE) ===';

-- Test 1 : PRD-999 hors plage -> attendu CK_Produit_Code_Plage
BEGIN TRY
    INSERT INTO dbo.Produit (code_produit, libelle_produit, prix_catalogue, actif, id_categorie)
    VALUES ('PRD-999', N'Produit Invalide', 100.00, 1, @id_cat);
    PRINT N'[ERREUR - ACCEPTÉ] Test 1 (PRD-999) : attendu CK_Produit_Code_Plage !';
END TRY
BEGIN CATCH
    IF ERROR_MESSAGE() LIKE '%CK_Produit_Code_Plage%'
        PRINT N'[OK - REFUSÉ par CK_Produit_Code_Plage] Test 1 (PRD-999).';
    ELSE
        PRINT N'[ERREUR - MAUVAISE CONTRAINTE] Test 1 : attendu CK_Produit_Code_Plage, reçu : ' + ERROR_MESSAGE();
END CATCH;

-- Test 2 : MAG-013 hors plage -> attendu CK_Magasin_Code_Plage
BEGIN TRY
    INSERT INTO dbo.Magasin (code_magasin, nom_magasin, ville, surface_m2, date_ouverture, id_zone)
    VALUES ('MAG-013', N'Magasin Invalide', N'Alger', 300, '2025-01-01', @id_zone);
    PRINT N'[ERREUR - ACCEPTÉ] Test 2 (MAG-013) : attendu CK_Magasin_Code_Plage !';
END TRY
BEGIN CATCH
    IF ERROR_MESSAGE() LIKE '%CK_Magasin_Code_Plage%'
        PRINT N'[OK - REFUSÉ par CK_Magasin_Code_Plage] Test 2 (MAG-013).';
    ELSE
        PRINT N'[ERREUR - MAUVAISE CONTRAINTE] Test 2 : attendu CK_Magasin_Code_Plage, reçu : ' + ERROR_MESSAGE();
END CATCH;

-- Test 3 : quantite = 0 sur PRD-002 (distinct de PRD-001) -> attendu CK_LigneVente_Quantite
BEGIN TRY
    INSERT INTO dbo.LigneVente (id_ticket, id_produit, quantite, prix_unitaire_applique)
    VALUES (@id_tkt, @id_prd2, 0, 200.00);
    PRINT N'[ERREUR - ACCEPTÉ] Test 3 (quantite = 0) : attendu CK_LigneVente_Quantite !';
END TRY
BEGIN CATCH
    IF ERROR_MESSAGE() LIKE '%CK_LigneVente_Quantite%'
        PRINT N'[OK - REFUSÉ par CK_LigneVente_Quantite] Test 3 (quantite = 0).';
    ELSE
        PRINT N'[ERREUR - MAUVAISE CONTRAINTE] Test 3 : attendu CK_LigneVente_Quantite, reçu : ' + ERROR_MESSAGE();
END CATCH;

-- Test 4 : prix_unitaire_applique <= 0 sur PRD-003 (distinct de PRD-001) -> attendu CK_LigneVente_PrixApplique
BEGIN TRY
    INSERT INTO dbo.LigneVente (id_ticket, id_produit, quantite, prix_unitaire_applique)
    VALUES (@id_tkt, @id_prd3, 1, 0.00);
    PRINT N'[ERREUR - ACCEPTÉ] Test 4 (prix <= 0) : attendu CK_LigneVente_PrixApplique !';
END TRY
BEGIN CATCH
    IF ERROR_MESSAGE() LIKE '%CK_LigneVente_PrixApplique%'
        PRINT N'[OK - REFUSÉ par CK_LigneVente_PrixApplique] Test 4 (prix_unitaire_applique <= 0).';
    ELSE
        PRINT N'[ERREUR - MAUVAISE CONTRAINTE] Test 4 : attendu CK_LigneVente_PrixApplique, reçu : ' + ERROR_MESSAGE();
END CATCH;

-- Test 5 : date_heure_ticket = 2026-07-01 00:00:00 -> attendu CK_Ticket_Periode
BEGIN TRY
    INSERT INTO dbo.Ticket (numero_ticket, date_heure_ticket, mode_paiement, id_magasin, id_client)
    VALUES ('TKT-BAD-DATE-SUP', '2026-07-01 00:00:00', N'Espèces', @id_mag, NULL);
    PRINT N'[ERREUR - ACCEPTÉ] Test 5 (2026-07-01) : attendu CK_Ticket_Periode !';
END TRY
BEGIN CATCH
    IF ERROR_MESSAGE() LIKE '%CK_Ticket_Periode%'
        PRINT N'[OK - REFUSÉ par CK_Ticket_Periode] Test 5 (2026-07-01 00:00:00).';
    ELSE
        PRINT N'[ERREUR - MAUVAISE CONTRAINTE] Test 5 : attendu CK_Ticket_Periode, reçu : ' + ERROR_MESSAGE();
END CATCH;

-- Test 6 : date_heure_ticket = 2025-12-31 23:59:59 -> attendu CK_Ticket_Periode
BEGIN TRY
    INSERT INTO dbo.Ticket (numero_ticket, date_heure_ticket, mode_paiement, id_magasin, id_client)
    VALUES ('TKT-BAD-DATE-INF', '2025-12-31 23:59:59', N'Espèces', @id_mag, NULL);
    PRINT N'[ERREUR - ACCEPTÉ] Test 6 (2025-12-31 23:59:59) : attendu CK_Ticket_Periode !';
END TRY
BEGIN CATCH
    IF ERROR_MESSAGE() LIKE '%CK_Ticket_Periode%'
        PRINT N'[OK - REFUSÉ par CK_Ticket_Periode] Test 6 (2025-12-31 23:59:59).';
    ELSE
        PRINT N'[ERREUR - MAUVAISE CONTRAINTE] Test 6 : attendu CK_Ticket_Periode, reçu : ' + ERROR_MESSAGE();
END CATCH;

-- Test 7 : mode_paiement inconnu -> attendu CK_Ticket_ModePaiement
BEGIN TRY
    INSERT INTO dbo.Ticket (numero_ticket, date_heure_ticket, mode_paiement, id_magasin, id_client)
    VALUES ('TKT-BAD-PAY', '2026-03-15 10:00:00', N'Chèque', @id_mag, NULL);
    PRINT N'[ERREUR - ACCEPTÉ] Test 7 (mode_paiement) : attendu CK_Ticket_ModePaiement !';
END TRY
BEGIN CATCH
    IF ERROR_MESSAGE() LIKE '%CK_Ticket_ModePaiement%'
        PRINT N'[OK - REFUSÉ par CK_Ticket_ModePaiement] Test 7 (mode_paiement = Chèque).';
    ELSE
        PRINT N'[ERREUR - MAUVAISE CONTRAINTE] Test 7 : attendu CK_Ticket_ModePaiement, reçu : ' + ERROR_MESSAGE();
END CATCH;

-- Test 8 : doublon (id_ticket, id_produit) (RG6) -> attendu UQ_LigneVente_Ticket_Produit
BEGIN TRY
    INSERT INTO dbo.LigneVente (id_ticket, id_produit, quantite, prix_unitaire_applique)
    VALUES (@id_tkt, @id_prd1, 1, 250.00);
    PRINT N'[ERREUR - ACCEPTÉ] Test 8 (doublon ticket/produit) : attendu UQ_LigneVente_Ticket_Produit !';
END TRY
BEGIN CATCH
    IF ERROR_MESSAGE() LIKE '%UQ_LigneVente_Ticket_Produit%'
        PRINT N'[OK - REFUSÉ par UQ_LigneVente_Ticket_Produit] Test 8 (doublon ticket/produit).';
    ELSE
        PRINT N'[ERREUR - MAUVAISE CONTRAINTE] Test 8 : attendu UQ_LigneVente_Ticket_Produit, reçu : ' + ERROR_MESSAGE();
END CATCH;

-- Test 9 : clé étrangère inexistante (id_magasin = 99999) -> attendu FK_Ticket_Magasin
BEGIN TRY
    INSERT INTO dbo.Ticket (numero_ticket, date_heure_ticket, mode_paiement, id_magasin, id_client)
    VALUES ('TKT-BAD-FK', '2026-03-15 10:00:00', N'Paiement mobile', 99999, NULL);
    PRINT N'[ERREUR - ACCEPTÉ] Test 9 (FK inexistante) : attendu FK_Ticket_Magasin !';
END TRY
BEGIN CATCH
    IF ERROR_MESSAGE() LIKE '%FK_Ticket_Magasin%'
        PRINT N'[OK - REFUSÉ par FK_Ticket_Magasin] Test 9 (id_magasin inexistant).';
    ELSE
        PRINT N'[ERREUR - MAUVAISE CONTRAINTE] Test 9 : attendu FK_Ticket_Magasin, reçu : ' + ERROR_MESSAGE();
END CATCH;

-- Test 10 : prix_catalogue <= 0 -> attendu CK_Produit_PrixCatalogue
BEGIN TRY
    INSERT INTO dbo.Produit (code_produit, libelle_produit, prix_catalogue, actif, id_categorie)
    VALUES ('PRD-004', N'Produit Prix Nul', 0.00, 1, @id_cat);
    PRINT N'[ERREUR - ACCEPTÉ] Test 10 (prix_catalogue <= 0) : attendu CK_Produit_PrixCatalogue !';
END TRY
BEGIN CATCH
    IF ERROR_MESSAGE() LIKE '%CK_Produit_PrixCatalogue%'
        PRINT N'[OK - REFUSÉ par CK_Produit_PrixCatalogue] Test 10 (prix_catalogue <= 0).';
    ELSE
        PRINT N'[ERREUR - MAUVAISE CONTRAINTE] Test 10 : attendu CK_Produit_PrixCatalogue, reçu : ' + ERROR_MESSAGE();
END CATCH;

-- Test 11 : surface_m2 <= 0 -> attendu CK_Magasin_Surface
BEGIN TRY
    INSERT INTO dbo.Magasin (code_magasin, nom_magasin, ville, surface_m2, date_ouverture, id_zone)
    VALUES ('MAG-002', N'Magasin Surface Nulle', N'Oran', 0, '2025-01-01', @id_zone);
    PRINT N'[ERREUR - ACCEPTÉ] Test 11 (surface_m2 <= 0) : attendu CK_Magasin_Surface !';
END TRY
BEGIN CATCH
    IF ERROR_MESSAGE() LIKE '%CK_Magasin_Surface%'
        PRINT N'[OK - REFUSÉ par CK_Magasin_Surface] Test 11 (surface_m2 <= 0).';
    ELSE
        PRINT N'[ERREUR - MAUVAISE CONTRAINTE] Test 11 : attendu CK_Magasin_Surface, reçu : ' + ERROR_MESSAGE();
END CATCH;

-- Annulation complète de la transaction de test
ROLLBACK TRANSACTION;

-- Réinitialisation des compteurs IDENTITY (non annulés par ROLLBACK sous SQL Server)
DBCC CHECKIDENT ('dbo.LigneVente', RESEED, 0) WITH NO_INFOMSGS;
DBCC CHECKIDENT ('dbo.Ticket', RESEED, 0) WITH NO_INFOMSGS;
DBCC CHECKIDENT ('dbo.Produit', RESEED, 0) WITH NO_INFOMSGS;
DBCC CHECKIDENT ('dbo.Magasin', RESEED, 0) WITH NO_INFOMSGS;
DBCC CHECKIDENT ('dbo.Client', RESEED, 0) WITH NO_INFOMSGS;
DBCC CHECKIDENT ('dbo.Categorie', RESEED, 0) WITH NO_INFOMSGS;
DBCC CHECKIDENT ('dbo.Zone', RESEED, 0) WITH NO_INFOMSGS;

PRINT N'';
PRINT N'[INFO] Transaction annulée (ROLLBACK) et IDENTITY réinitialisés (prochain id = 1). Base vide et prête pour A4.';
GO
