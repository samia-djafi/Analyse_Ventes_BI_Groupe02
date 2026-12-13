"""
Script    : 03_simulation_oltp.py
Objectif  : Simulation reproductible des données de Gr02_Ventes_OLTP (Jan–Juin 2026)

"""

import json
import logging
import re
import time
from datetime import date, datetime, timedelta
from pathlib import Path

import numpy as np
import pandas as pd
import pyodbc

BASE_DIR = Path(__file__).resolve().parent.parent
CONFIG_PATH = BASE_DIR / "00_config" / "simulation_config.json"
CSV_PATH = BASE_DIR / "00_sources" / "campagnes_promotionnelles_externes.csv"
LOG_DIR = BASE_DIR / "logs"
LOG_DIR.mkdir(parents=True, exist_ok=True)
LOG_PATH = LOG_DIR / "simulation_oltp.log"


def setup_logger() -> logging.Logger:
    logger = logging.getLogger("simulation_oltp")
    logger.setLevel(logging.INFO)
    logger.handlers.clear()
    fmt = logging.Formatter("%(asctime)s | %(levelname)s | %(message)s")
    fh = logging.FileHandler(LOG_PATH, mode="w", encoding="utf-8")
    fh.setFormatter(fmt)
    sh = logging.StreamHandler()
    sh.setFormatter(fmt)
    logger.addHandler(fh)
    logger.addHandler(sh)
    return logger


def get_connection(cfg_db: dict) -> pyodbc.Connection:
    conn_str = (
        f"DRIVER={{{cfg_db['driver']}}};"
        f"SERVER={cfg_db['server']};"
        f"DATABASE={cfg_db['database']};"
        f"Trusted_Connection={cfg_db['trusted_connection']};"
        f"TrustServerCertificate={cfg_db['trust_server_certificate']};"
    )
    conn = pyodbc.connect(conn_str, autocommit=False)
    cur = conn.cursor()
    cur.execute("SET DATEFORMAT ymd;")
    cur.close()
    return conn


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


def main() -> None:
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

    conn = get_connection(cfg["connexion_sql_server"])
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
