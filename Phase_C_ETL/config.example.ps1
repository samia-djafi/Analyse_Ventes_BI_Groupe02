# Configuration locale pour Phase C ETL (Modele - copier vers config.local.ps1)
# Aucun chemin absolu en dur : les chemins relatifs sont resolus par rapport a la racine du projet.

$EtlConfig = @{
    ServeurSQL       = "localhost"
    BaseOLTP         = "Gr02_Ventes_OLTP"
    BaseStaging      = "Gr02_Ventes_Staging"
    BaseDWH          = "Gr02_Ventes_DWH"
    CheminCSV        = "00_sources\campagnes_promotionnelles_externes.csv"
    CheminCSV_Sha256 = "00_sources\campagnes_promotionnelles_externes.csv.sha256"
    FenetrePromoJ    = 2
    AutoriserReinit  = 1
}
