/*
   Script    : 04_controles_oltp.sql
   Objectif  : Controles en lecture seule (SELECT uniquement) de Gr02_Ventes_OLTP :
 */

USE Gr02_Ventes_OLTP;
GO

SET NOCOUNT ON;
SET DATEFORMAT ymd;

-- 1. Volumetrie des 7 tables
SELECT 'Zone' AS table_oltp, COUNT(*) AS nb_lignes FROM dbo.Zone
UNION ALL SELECT 'Magasin', COUNT(*) FROM dbo.Magasin
UNION ALL SELECT 'Categorie', COUNT(*) FROM dbo.Categorie
UNION ALL SELECT 'Produit', COUNT(*) FROM dbo.Produit
UNION ALL SELECT 'Client', COUNT(*) FROM dbo.Client
UNION ALL SELECT 'Ticket', COUNT(*) FROM dbo.Ticket
UNION ALL SELECT 'LigneVente', COUNT(*) FROM dbo.LigneVente;

-- 2. Tickets anonymes (id_client IS NULL)
SELECT COUNT(*) AS tickets_anonymes
FROM dbo.Ticket
WHERE id_client IS NULL;

-- 3. Chiffre d'affaires TTC total et quantite totale
SELECT
    SUM(CAST(quantite AS DECIMAL(18,2)) * prix_unitaire_applique) AS ca_ttc_total,
    SUM(quantite) AS quantite_totale
FROM dbo.LigneVente;

-- 4. Controles des regles de gestion RG9, RG11, RG13, RG14 (attendu = 0)
SELECT
    (SELECT COUNT(*) FROM dbo.LigneVente WHERE quantite <= 0 OR prix_unitaire_applique <= 0) AS rg9_anomalies,
    (SELECT COUNT(*) FROM dbo.LigneVente lv JOIN dbo.Produit p ON p.id_produit = lv.id_produit WHERE lv.prix_unitaire_applique > p.prix_catalogue) AS rg11_anomalies,
    (SELECT COUNT(*) FROM dbo.Ticket WHERE date_heure_ticket < '2026-01-01' OR date_heure_ticket >= '2026-07-01') AS rg13_anomalies,
    (SELECT COUNT(*) FROM dbo.Ticket t WHERE NOT EXISTS (SELECT 1 FROM dbo.LigneVente lv WHERE lv.id_ticket = t.id_ticket)) AS rg14_anomalies;

-- 5. Empreintes CHECKSUM_AGG de reproductibilite
SELECT
    (SELECT CHECKSUM_AGG(BINARY_CHECKSUM(id_ticket, numero_ticket, date_heure_ticket, mode_paiement, id_magasin, id_client)) FROM dbo.Ticket) AS checksum_ticket,
    (SELECT CHECKSUM_AGG(BINARY_CHECKSUM(id_ligne, id_ticket, id_produit, quantite, prix_unitaire_applique)) FROM dbo.LigneVente) AS checksum_lignevente;
GO
