"""
Script    : 03_simulation_oltp.py
Objectif  : Simulation reproductible des données de Gr02_Ventes_OLTP (Jan–Juin 2026)

"""

import argparse
import json
import logging
import os
import re
import time
from datetime import date, datetime, timedelta
from pathlib import Path

try:
    import winreg
except ImportError:  # pragma: no cover - non-Windows
    winreg = None

import numpy as np
import pandas as pd
import pyodbc

BASE_DIR = Path(__file__).resolve().parent.parent
CONFIG_PATH = BASE_DIR / "00_config" / "simulation_config.json"
CSV_PATH = BASE_DIR / "00_sources" / "campagnes_promotionnelles_externes.csv"
LOCAL_PS_CONFIG_PATH = BASE_DIR / "Phase_C_ETL" / "config.local.ps1"

PREFERRED_ODBC_DRIVERS = (
    "ODBC Driver 18 for SQL Server",
    "ODBC Driver 17 for SQL Server",
    "ODBC Driver 13 for SQL Server",
    "SQL Server Native Client 11.0",
    "SQL Server",
)


def setup_logger() -> logging.Logger:
    logger = logging.getLogger("simulation_oltp")
    logger.setLevel(logging.INFO)
    logger.handlers.clear()
    fmt = logging.Formatter("%(asctime)s | %(levelname)s | %(message)s")
    sh = logging.StreamHandler()
    sh.setFormatter(fmt)
    logger.addHandler(sh)
    return logger


def _dedupe(items: list[str]) -> list[str]:
    seen: set[str] = set()
    result: list[str] = []
    for item in items:
        val = (item or "").strip()
        key = val.lower()
        if val and key not in seen:
            seen.add(key)
            result.append(val)
    return result


def read_server_from_local_ps_config(path: Path = LOCAL_PS_CONFIG_PATH) -> str | None:
    """Lit éventuellement ServeurSQL depuis Phase_C_ETL/config.local.ps1 si présent."""
    if not path.is_file():
        return None
    try:
        content = path.read_text(encoding="utf-8-sig")
    except OSError:
        return None
    match = re.search(r'ServeurSQL\s*=\s*["\']([^"\']+)["\']', content)
    return match.group(1).strip() if match else None


def resolve_candidate_drivers(preferred_driver: str | None) -> list[str]:
    """Retourne les pilotes ODBC SQL Server disponibles, par ordre de préférence."""
    installed = pyodbc.drivers()
    sql_drivers = [d for d in installed if "sql server" in d.lower()]
    if not sql_drivers:
        return [preferred_driver] if preferred_driver else []

    ordered: list[str] = []
    if preferred_driver and preferred_driver in sql_drivers:
        ordered.append(preferred_driver)
    for drv in PREFERRED_ODBC_DRIVERS:
        if drv in sql_drivers:
            ordered.append(drv)
    ordered.extend(sorted(sql_drivers, reverse=True))
    return _dedupe(ordered)


def discover_local_sql_instances() -> list[str]:
    """Découvre automatiquement les instances SQL Server locales installées (Windows)."""
    instances: list[str] = []
    if winreg is not None:
        reg_path = r"SOFTWARE\Microsoft\Microsoft SQL Server\Instance Names\SQL"
        access_flags = [winreg.KEY_READ]
        for flag_name in ("KEY_WOW64_64KEY", "KEY_WOW64_32KEY"):
            flag = getattr(winreg, flag_name, 0)
            if flag:
                access_flags.append(winreg.KEY_READ | flag)

        seen_flags: set[int] = set()
        for access in access_flags:
            if access in seen_flags:
                continue
            seen_flags.add(access)
            try:
                with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, reg_path, 0, access) as key:
                    idx = 0
                    while True:
                        try:
                            name, _, _ = winreg.EnumValue(key, idx)
                            idx += 1
                            if name.upper() == "MSSQLSERVER":
                                instances.append("localhost")
                            else:
                                instances.append(f"localhost\\{name}")
                        except OSError:
                            break
            except OSError:
                continue

    instances.extend(["localhost", ".", "(local)", r"(localdb)\MSSQLLocalDB"])
    return _dedupe(instances)


def _build_conn_str(
    driver: str,
    server: str,
    database: str,
    trusted_connection: str,
    trust_server_certificate: str,
) -> str:
    parts = [
        f"DRIVER={{{driver}}}",
        f"SERVER={server}",
        f"DATABASE={database}",
        f"Trusted_Connection={trusted_connection}",
    ]
    if any(tag in driver for tag in ("ODBC Driver 18", "ODBC Driver 17")):
        parts.append(f"TrustServerCertificate={trust_server_certificate}")
    return ";".join(parts) + ";"


def get_connection(
    cfg_db: dict,
    logger: logging.Logger | None = None,
    server_override: str | None = None,
    driver_override: str | None = None,
    database_override: str | None = None,
) -> pyodbc.Connection:
    """
    Établit la connexion SQL Server de manière tolérante :
    - Priorité : CLI (--server/--driver/--database) > variables d'env (SQL_SERVER/SQL_DRIVER/SQL_DATABASE)
      > Phase_C_ETL/config.local.ps1 > 00_config/simulation_config.json > auto-découverte locale.
    - Sélectionne automatiquement un pilote ODBC SQL Server installé.
    - En l'absence de serveur explicite, essaie toutes les instances locales détectées
      (par ex. localhost, localhost\\MSSQLSERVER01, localhost\\SQLEXPRESS, (localdb)\\MSSQLLocalDB).
    """
    database = (
        database_override
        or os.getenv("SQL_DATABASE")
        or cfg_db["database"]
    )
    trusted = cfg_db.get("trusted_connection", "yes")
    trust_cert = cfg_db.get("trust_server_certificate", "yes")

    explicit_server = (
        server_override
        or os.getenv("SQL_SERVER")
        or os.getenv("MSSQL_SERVER")
    )
    preferred_driver = (
        driver_override
        or os.getenv("SQL_DRIVER")
        or cfg_db.get("driver")
    )
    drivers = resolve_candidate_drivers(preferred_driver)
    if not drivers:
        raise RuntimeError(
            "Aucun pilote ODBC pour SQL Server n'est installé sur ce poste. "
            "Installez 'ODBC Driver 18 for SQL Server' (ou 17) puis relancez."
        )

    if explicit_server:
        servers = [explicit_server.strip()]
    else:
        ps_server = read_server_from_local_ps_config()
        servers = _dedupe(
            ([ps_server] if ps_server else [])
            + [cfg_db.get("server", "localhost")]
            + discover_local_sql_instances()
        )

    if logger:
        logger.info(
            f"Recherche SQL Server (base='{database}') | serveurs={servers} | pilotes={drivers}"
        )

    server_with_master_only: list[tuple[int, str, str]] = []
    errors: list[str] = []

    for server in servers:
        server_reachable = False
        for driver in drivers:
            conn_str = _build_conn_str(driver, server, database, trusted, trust_cert)
            try:
                conn = pyodbc.connect(conn_str, autocommit=False, timeout=5)
                cur = conn.cursor()
                cur.execute("SET DATEFORMAT ymd;")
                cur.close()
                if logger:
                    logger.info(
                        f"Connexion établie | server='{server}' | database='{database}' | driver='{driver}'"
                    )
                return conn
            except pyodbc.Error as exc:
                err_msg = str(exc)
                errors.append(f"[{server} | {driver}] {err_msg}")
                # Si la base cible est introuvable/inaccessible mais que l'instance répond,
                # on vérifie master + version SQL Server pour produire un diagnostic exact.
                if not server_reachable and ("4060" in err_msg or "18456" in err_msg):
                    master_str = _build_conn_str(driver, server, "master", trusted, trust_cert)
                    try:
                        mconn = pyodbc.connect(master_str, autocommit=True, timeout=4)
                        mcur = mconn.cursor()
                        mcur.execute(
                            "SELECT DB_ID(?), CAST(SERVERPROPERTY('ProductMajorVersion') AS INT);",
                            (database,),
                        )
                        row = mcur.fetchone()
                        db_exists = row[0] is not None
                        major_ver = int(row[1]) if row[1] is not None else 0
                        mcur.close()
                        mconn.close()
                        server_reachable = True
                        if not db_exists:
                            server_with_master_only.append((major_ver, server, driver))
                        break
                    except pyodbc.Error:
                        pass

    if server_with_master_only:
        # Prioriser SQL Server 2016+ (v13+) et la version majeure la plus récente
        server_with_master_only.sort(key=lambda item: (item[0] >= 13, item[0]), reverse=True)
        major_ver, srv, drv = server_with_master_only[0]
        ver_note = f"v{major_ver}"
        if major_ver < 13:
            ver_note += " - ATTENTION : SQL Server 2016+ (v13+) est requis pour le projet"
        raise RuntimeError(
            f"SQL Server détecté sur '{srv}' ({ver_note}, pilote '{drv}'), mais la base '{database}' "
            f"n'existe pas encore sur cette instance.\n"
            f"Exécutez d'abord le schéma OLTP :\n"
            f'  sqlcmd -S "{srv}" -E -C -f 65001 -b -i Phase_A_OLTP\\01_creation_oltp.sql\n'
            f"Puis relancez :\n"
            f'  python Phase_A_OLTP\\03_simulation_et_alimentation_oltp.py --server "{srv}"'
        )

    details = "\n".join(f"  - {e}" for e in errors[:6])
    extra = f"\n  (... et {len(errors) - 6} autre(s) tentative(s))" if len(errors) > 6 else ""
    raise RuntimeError(
        f"Impossible de se connecter à la base '{database}' sur les instances testées ({servers}).\n"
        f"Vérifiez que :\n"
        f"  1) Le service SQL Server est démarré (PowerShell : Get-Service *SQL*).\n"
        f"  2) La base '{database}' existe (exécutez Phase_A_OLTP\\01_creation_oltp.sql).\n"
        f"  3) Votre compte Windows a accès à l'instance SQL Server.\n"
        f"  4) Vous pouvez forcer l'instance avec : --server \"localhost\\\\NOM_INSTANCE\"\n"
        f"Détails des erreurs :\n{details}{extra}"
    )


def load_strict_valid_csv_promos(csv_path: Path, logger: logging.Logger) -> pd.DataFrame:
    """
    Lit le CSV brut intact et ne retient QUE
    les lignes strictement valides (aucune anomalie). Les lignes corrigibles
    plus tard par l'ETL  sont
    volontairement exclues.
    """
    df = pd.read_csv(
        csv_path, sep=";", encoding="utf-8-sig", dtype=str, keep_default_na=False
    )
    ref_counts = df["Ref_Application"].value_counts()

    valid_rows = []
    for _, row in df.iterrows():
        ref = row["Ref_Application"]
        cp = row["Code_Produit"]
        cm = row["Code_Magasin"]
        da = row["Date_Application"]
        cc = row["Code_Campagne"]
        rp = row["Remise_Pct"]
        bd = row["Budget_DA"]

        if ref_counts[ref] > 1:
            continue
        if not re.match(r"^PRD-(0[0-5][0-9]|060)$", cp) or cp == "PRD-000":
            continue
        if not re.match(r"^MAG-(00[1-9]|01[0-2])$", cm):
            continue
        if not re.match(r"^\d{4}-\d{2}-\d{2}$", da):
            continue
        try:
            d_obj = datetime.strptime(da, "%Y-%m-%d").date()
        except ValueError:
            continue
        if not (date(2026, 1, 1) <= d_obj <= date(2026, 6, 30)):
            continue
        if cc.strip() == "" or bd.strip() == "":
            continue
        if not re.match(r"^\d+(\.\d+)?$", rp):
            continue
        remise = float(rp)
        if not (0.0 <= remise <= 100.0):
            continue

        valid_rows.append(
            {
                "code_produit": cp,
                "code_magasin": cm,
                "date_app": d_obj,
                "remise_pct": remise,
            }
        )

    df_valid = pd.DataFrame(valid_rows)
    logger.info(
        f"CSV lu en lecture seule : {len(df)} lignes brutes, "
        f"{len(df_valid)} lignes strictement valides retenues pour l'hypothèse promo."
    )
    return df_valid


def purge_tables_idempotent(cur: pyodbc.Cursor, logger: logging.Logger) -> None:
    """
    Vide les 7 tables dans l'ordre inverse des FK et n'exécute RESEED 0
    QUE sur les tables ayant déjà reçu des lignes (last_value IS NOT NULL),
    afin de ne jamais décaler le premier IDENTITY à 0 sur une table neuve.
    """
    tables_order = [
        "LigneVente",
        "Ticket",
        "Produit",
        "Magasin",
        "Client",
        "Categorie",
        "Zone",
    ]
    for tbl in tables_order:
        cur.execute(f"DELETE FROM dbo.{tbl};")
        cur.execute(
            """
            SELECT CAST(last_value AS BIGINT)
            FROM sys.identity_columns
            WHERE object_id = OBJECT_ID(?)
            """,
            (f"dbo.{tbl}",),
        )
        row = cur.fetchone()
        if row is not None and row[0] is not None:
            cur.execute(f"DBCC CHECKIDENT ('dbo.{tbl}', RESEED, 0) WITH NO_INFOMSGS;")
    logger.info("Purge idempotente et réinitialisation IDENTITY effectuées.")


def build_reference_data(rng: np.random.Generator, nb_clients: int):
    zones = [
        ("ZON-01", "Centre"),
        ("ZON-02", "Est"),
        ("ZON-03", "Ouest"),
        ("ZON-04", "Sud"),
    ]
    magasins = [
        ("MAG-001", "Magasin Alger Centre", "Alger", 1200, "2021-03-15", "ZON-01", 1.55),
        ("MAG-002", "Magasin Blida", "Blida", 650, "2022-06-01", "ZON-01", 0.95),
        ("MAG-003", "Magasin Tizi Ouzou", "Tizi Ouzou", 500, "2023-01-10", "ZON-01", 0.85),
        ("MAG-004", "Magasin Constantine", "Constantine", 1100, "2021-09-20", "ZON-02", 1.40),
        ("MAG-005", "Magasin Sétif", "Sétif", 750, "2022-11-05", "ZON-02", 1.05),
        ("MAG-006", "Magasin Béjaïa", "Béjaïa", 450, "2024-02-14", "ZON-02", 0.80),
        ("MAG-007", "Magasin Oran", "Oran", 1300, "2021-01-12", "ZON-03", 1.60),
        ("MAG-008", "Magasin Tlemcen", "Tlemcen", 600, "2023-05-18", "ZON-03", 0.90),
        ("MAG-009", "Magasin Sidi Bel Abbès", "Sidi Bel Abbès", 400, "2024-07-01", "ZON-03", 0.75),
        ("MAG-010", "Magasin Ouargla", "Ouargla", 700, "2022-04-22", "ZON-04", 0.85),
        ("MAG-011", "Magasin Biskra", "Biskra", 550, "2023-10-08", "ZON-04", 0.75),
        ("MAG-012", "Magasin Ghardaïa", "Ghardaïa", 350, "2026-02-01", "ZON-04", 0.55),
    ]
    categories = [
        ("CAT-01", "Alimentaire sec", (120, 950), 1.35),
        ("CAT-02", "Boissons", (80, 350), 1.45),
        ("CAT-03", "Produits frais", (150, 1200), 1.30),
        ("CAT-04", "Hygiène & Beauté", (250, 1800), 0.75),
        ("CAT-05", "Entretien maison", (200, 1500), 0.70),
        ("CAT-06", "Équipement & Bazar", (600, 6500), 0.45),
    ]

    produits = []
    for c_idx, (c_code, c_lib, (p_min, p_max), c_weight) in enumerate(categories):
        for k in range(1, 11):
            prd_num = c_idx * 10 + k
            p_code = f"PRD-{prd_num:03d}"
            # Prix TTC arrondi à 5 DA près pour réalisme
            raw_price = rng.uniform(p_min, p_max)
            prix = round(float(np.round(raw_price / 5.0) * 5.0), 2)
            produits.append(
                (p_code, f"{c_lib} — Article {prd_num:03d}", prix, 1, c_code, c_weight)
            )

    clients = []
    d_2024 = date(2024, 1, 1)
    d_2025_end = date(2025, 12, 31)
    d_2026_start = date(2026, 1, 5)
    d_2026_max = date(2026, 5, 15)
    span_hist = (d_2025_end - d_2024).days
    span_2026 = (d_2026_max - d_2026_start).days

    for i in range(1, nb_clients + 1):
        c_code = f"CLI-{i:04d}"
        if rng.random() < 0.85:
            d_ins = d_2024 + timedelta(days=int(rng.integers(0, span_hist + 1)))
        else:
            d_ins = d_2026_start + timedelta(days=int(rng.integers(0, span_2026 + 1)))
        clients.append((c_code, d_ins))

    return zones, magasins, categories, produits, clients


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Simulation reproductible et alimentation de Gr02_Ventes_OLTP."
    )
    parser.add_argument(
        "--server",
        default=None,
        help="Instance SQL Server cible (ex: localhost, localhost\\MSSQLSERVER01, localhost\\SQLEXPRESS).",
    )
    parser.add_argument(
        "--driver",
        default=None,
        help="Pilote ODBC SQL Server (auto-détecté par défaut).",
    )
    parser.add_argument(
        "--database",
        default=None,
        help="Nom de la base OLTP cible (par défaut: valeur de simulation_config.json).",
    )
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    t0 = time.perf_counter()
    logger = setup_logger()
    with open(CONFIG_PATH, "r", encoding="utf-8") as f:
        cfg = json.load(f)

    seed = int(cfg["seed"])
    rng = np.random.default_rng(seed)
    logger.info(f"Démarrage simulation Gr02_Ventes_OLTP | SEED={seed}")

    df_promo = load_strict_valid_csv_promos(CSV_PATH, logger)

    # Indexation des boosts promo par (code_magasin, date) -> dict {code_produit: (coeff_fenetre, remise_pct, is_day_j)}
    hyp = cfg["hypothese_promo"]
    fenetre = {int(k): float(v) for k, v in hyp["fenetre_decroissance"].items()}
    promo_lookup: dict[tuple[str, date], dict[str, tuple[float, float, bool]]] = {}
    for _, r in df_promo.iterrows():
        for offset, coeff in fenetre.items():
            target_d = r["date_app"] + timedelta(days=offset)
            if date(2026, 1, 1) <= target_d <= date(2026, 6, 30):
                key = (r["code_magasin"], target_d)
                promo_lookup.setdefault(key, {})
                # En cas de recouvrement sur un même couple, garder le coeff max
                prev = promo_lookup[key].get(r["code_produit"])
                if prev is None or coeff > prev[0]:
                    promo_lookup[key][r["code_produit"]] = (
                        coeff,
                        float(r["remise_pct"]),
                        offset == 0,
                    )

    zones, magasins, categories, produits, clients = build_reference_data(
        rng, cfg["volumetrie"]["nb_clients"]
    )

    conn = get_connection(
        cfg["connexion_sql_server"],
        logger=logger,
        server_override=args.server,
        driver_override=args.driver,
        database_override=args.database,
    )
    cur = conn.cursor()
    cur.fast_executemany = True

    try:
        purge_tables_idempotent(cur, logger)

        # 1. Insertion des référentiels
        cur.executemany(
            "INSERT INTO dbo.Zone (code_zone, libelle_zone) VALUES (?, ?);", zones
        )
        cur.execute("SELECT code_zone, id_zone FROM dbo.Zone;")
        zone_map = {r[0]: r[1] for r in cur.fetchall()}

        cur.executemany(
            "INSERT INTO dbo.Categorie (code_categorie, libelle_categorie) VALUES (?, ?);",
            [(c[0], c[1]) for c in categories],
        )
        cur.execute("SELECT code_categorie, id_categorie FROM dbo.Categorie;")
        cat_map = {r[0]: r[1] for r in cur.fetchall()}

        mag_rows = [
            (m[0], m[1], m[2], m[3], m[4], zone_map[m[5]]) for m in magasins
        ]
        cur.executemany(
            """
            INSERT INTO dbo.Magasin
                (code_magasin, nom_magasin, ville, surface_m2, date_ouverture, id_zone)
            VALUES (?, ?, ?, ?, ?, ?);
            """,
            mag_rows,
        )
        cur.execute("SELECT code_magasin, id_magasin, date_ouverture FROM dbo.Magasin;")
        mag_info = {
            r[0]: (r[1], r[2] if isinstance(r[2], date) else datetime.strptime(str(r[2]), "%Y-%m-%d").date())
            for r in cur.fetchall()
        }

        prd_rows = [
            (p[0], p[1], p[2], p[3], cat_map[p[4]]) for p in produits
        ]
        cur.executemany(
            """
            INSERT INTO dbo.Produit
                (code_produit, libelle_produit, prix_catalogue, actif, id_categorie)
            VALUES (?, ?, ?, ?, ?);
            """,
            prd_rows,
        )
        cur.execute("SELECT code_produit, id_produit, prix_catalogue FROM dbo.Produit;")
        prd_info = {r[0]: (r[1], float(r[2])) for r in cur.fetchall()}

        cur.executemany(
            "INSERT INTO dbo.Client (code_client, date_inscription) VALUES (?, ?);",
            clients,
        )
        cur.execute("SELECT id_client, date_inscription FROM dbo.Client;")
        cli_rows = [
            (
                r[0],
                r[1] if isinstance(r[1], date) else datetime.strptime(str(r[1]), "%Y-%m-%d").date(),
            )
            for r in cur.fetchall()
        ]
        cli_ids = np.array([c[0] for c in cli_rows], dtype=np.int64)
        cli_dates = np.array([c[1] for c in cli_rows], dtype=object)
        # DC-19 & DC-20 : hétérogénéité réaliste sans valeurs extrêmes excessives.
        # Loi log-normale (sigma=0.82) avec écrêtage doux des poids à 9.0x la moyenne
        # afin de préserver les profils (occasionnels 1-10, réguliers 15-60, VIP 80-175)
        # tout en restant naturellement sous le plafond de 180 tickets sur 6 mois.
        raw_weights = rng.lognormal(mean=0.0, sigma=0.82, size=len(cli_ids))
        max_w = 9.0 * float(raw_weights.mean())
        cli_freq_weights = np.minimum(raw_weights, max_w)
        cli_basket_bias = np.clip(
            rng.normal(0.0, 0.55, size=len(cli_ids)) + 0.45 * np.log(cli_freq_weights),
            -1.2,
            2.0,
        )
        cli_id_to_idx = {int(cid): idx for idx, cid in enumerate(cli_ids)}
        cli_tkt_counts = np.zeros(len(cli_ids), dtype=np.int32)

        conn.commit()
        logger.info("Référentiels insérés (4 zones, 12 magasins, 6 catégories, 60 produits, 4000 clients).")

        # 2. Génération des tickets et lignes sur Jan–Juin 2026
        sais = cfg["saisonnalite"]
        ram_deb = datetime.strptime(sais["ramadan"]["debut"], "%Y-%m-%d").date()
        ram_fin = datetime.strptime(sais["ramadan"]["fin"], "%Y-%m-%d").date()
        evt_mult = {}
        for ev in sais["evenements"]:
            for ds in ev["dates"]:
                evt_mult[datetime.strptime(ds, "%Y-%m-%d").date()] = float(ev["multiplicateur"])

        mag_codes = [m[0] for m in magasins]
        mag_weights = np.array([m[6] for m in magasins], dtype=np.float64)
        mag_weights /= mag_weights.sum()

        prd_codes = [p[0] for p in produits]
        prd_cats = [p[4] for p in produits]
        prd_base_w = np.array([p[5] for p in produits], dtype=np.float64)

        modes_paiement = ["Espèces", "Carte bancaire", "Paiement mobile"]
        modes_probs = [0.55, 0.30, 0.15]

        d_start = datetime.strptime(cfg["periode"]["debut"], "%Y-%m-%d").date()
        d_end = datetime.strptime(cfg["periode"]["fin_inclusive"], "%Y-%m-%d").date()
        nb_days = (d_end - d_start).days + 1

        tickets_batch = []
        lignes_raw_by_tkt_idx = []
        tkt_seq = 0

        for day_offset in range(nb_days):
            cur_date = d_start + timedelta(days=day_offset)
            mult = 1.0
            if cur_date.isoweekday() in sais["weekend_jours_iso"]:
                mult *= float(sais["weekend_multiplicateur_trafic"])
            if cur_date.day in sais["fin_debut_mois_jours"]:
                mult *= float(sais["fin_debut_mois_multiplicateur_trafic"])
            in_ramadan = ram_deb <= cur_date <= ram_fin
            if in_ramadan:
                mult *= float(sais["ramadan"]["multiplicateur_trafic_global"])
            if cur_date in evt_mult:
                mult *= evt_mult[cur_date]

            # Poids des produits pour ce jour (Ramadan modifie les catégories de manière multiplicative)
            day_prd_w = prd_base_w.copy()
            if in_ramadan:
                cat_mults = sais["ramadan"]["multiplicateurs_categories_cumules"]
                for i_p, c_code in enumerate(prd_cats):
                    day_prd_w[i_p] *= float(cat_mults.get(c_code, 1.0))

            # Nombre de tickets du jour
            expected_tkts = cfg["volumetrie"]["tickets_moyen_par_jour_base"] * mult
            n_tkts_day = int(rng.poisson(expected_tkts))

            # Clients éligibles ce jour (RG14 : date_inscription <= cur_date et plafond DC-20 < 180)
            eligible_mask = (cli_dates <= cur_date) & (cli_tkt_counts < 180)
            eligible_cli_ids = cli_ids[eligible_mask]
            eligible_cli_probs = cli_freq_weights[eligible_mask]
            if eligible_cli_probs.sum() > 0:
                eligible_cli_probs = eligible_cli_probs / eligible_cli_probs.sum()

            # Répartition des tickets par magasin (uniquement magasins ouverts : RG13)
            open_mask = np.array([mag_info[mc][1] <= cur_date for mc in mag_codes])
            day_mag_w = mag_weights * open_mask
            day_mag_w /= day_mag_w.sum()
            chosen_mags = rng.choice(len(mag_codes), size=n_tkts_day, p=day_mag_w)

            for m_idx in chosen_mags:
                tkt_seq += 1
                mc = mag_codes[m_idx]
                id_mag = mag_info[mc][0]
                sec_offset = int(rng.integers(8 * 3600, 21 * 3600 + 3600))
                dt_tkt = datetime.combine(cur_date, datetime.min.time()) + timedelta(seconds=sec_offset)

                if len(eligible_cli_ids) > 0 and rng.random() >= cfg["volumetrie"]["part_tickets_anonymes"]:
                    id_cli = int(rng.choice(eligible_cli_ids, p=eligible_cli_probs))
                    c_idx = cli_id_to_idx[id_cli]
                    # Garde-fou DC-20 : si un client atteint 180 dans la même journée, basculer sur un autre éligible
                    if cli_tkt_counts[c_idx] >= 180:
                        under_cap = cli_ids[(cli_dates <= cur_date) & (cli_tkt_counts < 180)]
                        if len(under_cap) > 0:
                            id_cli = int(rng.choice(under_cap))
                            c_idx = cli_id_to_idx[id_cli]
                        else:
                            id_cli = None
                    if id_cli is not None:
                        cli_tkt_counts[c_idx] += 1
                        basket_mean = 2.5 + float(cli_basket_bias[c_idx])
                    else:
                        basket_mean = 2.2
                else:
                    id_cli = None
                    basket_mean = 2.2

                mode_p = str(rng.choice(modes_paiement, p=modes_probs))
                tickets_batch.append((f"TKT-{tkt_seq:07d}", dt_tkt, mode_p, id_mag, id_cli))

                # Taille du panier (1..7, différenciée par client selon DC-19)
                n_lines = int(
                    np.clip(
                        rng.poisson(max(0.5, basket_mean)) + 1,
                        cfg["volumetrie"]["panier_min_lignes"],
                        cfg["volumetrie"]["panier_max_lignes"],
                    )
                )

                # Boost promo éventuel sur (mc, cur_date)
                w_vec = day_prd_w.copy()
                promos_mag_day = promo_lookup.get((mc, cur_date), {})
                if promos_mag_day:
                    for p_i, p_c in enumerate(prd_codes):
                        if p_c in promos_mag_day:
                            coeff, remise_pct, _ = promos_mag_day[p_c]
                            boost = (
                                hyp["base_boost_pour_15pct"]
                                * (remise_pct / hyp["remise_reference_pct"])
                                * coeff
                            )
                            noise = float(rng.normal(0.0, hyp["bruit_sigma"] * coeff))
                            w_vec[p_i] *= max(1.0, 1.0 + boost + noise)

                w_probs = w_vec / w_vec.sum()
                # Tirage sans remise : garantit RG6 (1 produit max par ticket)
                chosen_prds = rng.choice(len(prd_codes), size=n_lines, replace=False, p=w_probs)

                tkt_lines = []
                for p_i in chosen_prds:
                    pc = prd_codes[p_i]
                    id_prd, prix_cat = prd_info[pc]
                    qte = int(rng.integers(1, 4))

                    if pc in promos_mag_day:
                        coeff, remise_pct, is_day_j = promos_mag_day[pc]
                        if is_day_j and rng.random() < hyp["proba_plus_1_unite_jour_j"]:
                            qte += 1
                        if is_day_j and hyp["prix_remise_uniquement_jour_j"]:
                            prix_app = round(prix_cat * (1.0 - remise_pct / 100.0), 2)
                        else:
                            prix_app = prix_cat
                    else:
                        if rng.random() < cfg["volumetrie"]["remise_caisse_hors_promo_proba"]:
                            r_caisse = int(rng.choice(cfg["volumetrie"]["remise_caisse_hors_promo_pcts"]))
                            prix_app = round(prix_cat * (1.0 - r_caisse / 100.0), 2)
                        else:
                            prix_app = prix_cat

                    tkt_lines.append((id_prd, qte, prix_app))
                lignes_raw_by_tkt_idx.append(tkt_lines)

        logger.info(f"Génération en mémoire terminée : {len(tickets_batch)} tickets. Insertion SQL en cours...")

        # Insertion des tickets par lots de 20 000
        batch_size = 20000
        for i in range(0, len(tickets_batch), batch_size):
            cur.executemany(
                """
                INSERT INTO dbo.Ticket (numero_ticket, date_heure_ticket, mode_paiement, id_magasin, id_client)
                VALUES (?, ?, ?, ?, ?);
                """,
                tickets_batch[i : i + batch_size],
            )
        conn.commit()

        # Récupération des id_ticket générés dans l'ordre exact
        cur.execute("SELECT numero_ticket, id_ticket FROM dbo.Ticket ORDER BY id_ticket;")
        tkt_id_map = {r[0]: r[1] for r in cur.fetchall()}

        lignes_batch = []
        for idx_t, t_row in enumerate(tickets_batch):
            id_tkt = tkt_id_map[t_row[0]]
            for id_prd, qte, prix_app in lignes_raw_by_tkt_idx[idx_t]:
                lignes_batch.append((id_tkt, id_prd, qte, prix_app))

        for i in range(0, len(lignes_batch), batch_size):
            cur.executemany(
                """
                INSERT INTO dbo.LigneVente (id_ticket, id_produit, quantite, prix_unitaire_applique)
                VALUES (?, ?, ?, ?);
                """,
                lignes_batch[i : i + batch_size],
            )
        conn.commit()

        elapsed = time.perf_counter() - t0
        avg_cell = len(lignes_batch) / (60 * 12 * nb_days)
        logger.info(
            f"SUCCÈS | Tickets={len(tickets_batch)} | Lignes={len(lignes_batch)} | "
            f"Moyenne lignes/(PRD,MAG,J)={avg_cell:.2f} | Durée totale={elapsed:.2f} s"
        )
    except Exception as exc:
        conn.rollback()
        logger.exception(f"ÉCHEC de simulation (rollback effectué) : {exc}")
        raise
    finally:
        cur.close()
        conn.close()


if __name__ == "__main__":
    main()
