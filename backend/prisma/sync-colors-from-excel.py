"""
Syncs all official Honda 2-Wheeler colors from Honda_2Wheeler_Master_Database.xlsx
into the PostgreSQL `Colour` master and `VehicleColour` link tables.
- Normalizes case duplicates (e.g. ATHLETIC BLUE METALLIC vs Athletic Blue Metallic).
- Fills missing hex codes for dual-tone or blank entries.
- Preserves any existing `VehicleColour.colourImageUrl` photos (uses ON CONFLICT DO NOTHING).
"""
import argparse
import os
import re
import secrets
import string
import openpyxl
import psycopg2


def cuid_like() -> str:
    alphabet = string.ascii_lowercase + string.digits
    return "c" + "".join(secrets.choice(alphabet) for _ in range(24))


def fallback_hex(name: str) -> str:
    n = name.lower()
    if "black" in n:
        return "#1F2937"
    if "white" in n:
        return "#F8FAFC"
    if "red" in n or "maroon" in n or "crimson" in n:
        return "#DC2626"
    if "blue" in n or "cyan" in n or "teal" in n:
        return "#2563EB"
    if "silver" in n:
        return "#CBD5E1"
    if "grey" in n or "gray" in n or "titanium" in n or "graphite" in n:
        return "#6B7280"
    if "green" in n:
        return "#16A34A"
    if "yellow" in n:
        return "#EAB308"
    if "orange" in n:
        return "#EA580C"
    if "brown" in n or "bronze" in n or "beige" in n:
        return "#78350F"
    if "gold" in n:
        return "#D97706"
    return "#64748B"


def normalize_color_name(raw: str) -> str:
    s = re.sub(r"\s+", " ", (raw or "").strip())
    if not s:
        return ""
    # Normalize all-caps names to Title Case for clean consistency
    if s.isupper():
        s = s.title()
    return s


def load_env(path: str) -> dict:
    env = {}
    with open(path, "r", encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            env[k.strip()] = v.strip().strip('"').strip("'")
    return env


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    repo_root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
    xlsx_path = os.path.join(repo_root, "Honda_2Wheeler_Master_Database.xlsx")
    env_path = os.path.join(repo_root, "backend", ".env")

    env = load_env(env_path)
    db_url = env.get("DATABASE_URL")
    if not db_url:
        raise RuntimeError("DATABASE_URL not found in backend/.env")

    wb = openpyxl.load_workbook(xlsx_path, read_only=True, data_only=True)
    ws = wb["Colors"]
    rows = list(ws.iter_rows(values_only=True))[1:]

    # Collect unique normalized colors and model->color pairs
    excel_colors = {}  # lower_name -> (canonical_name, hex)
    model_color_pairs = []  # (model_name, lower_color_name)

    for r in rows:
        model_name = str(r[0] or "").strip()
        raw_color = str(r[3] or "").strip()
        raw_hex = str(r[4] or "").strip()
        norm_name = normalize_color_name(raw_color)
        if not norm_name:
            continue
        key = norm_name.lower()
        hx = raw_hex if re.match(r"^#[0-9A-Fa-f]{6}$", raw_hex) else fallback_hex(norm_name)
        if key not in excel_colors:
            excel_colors[key] = (norm_name, hx)
        elif not re.match(r"^#[0-9A-Fa-f]{6}$", excel_colors[key][1]) and re.match(r"^#[0-9A-Fa-f]{6}$", raw_hex):
            excel_colors[key] = (excel_colors[key][0], raw_hex)
        if model_name:
            model_color_pairs.append((model_name, key))

    conn = psycopg2.connect(db_url)
    cur = conn.cursor()

    cur.execute('SELECT id, name, hex FROM "Colour"')
    existing_colours = {row[1].strip().lower(): (row[0], row[1], row[2]) for row in cur.fetchall()}

    cur.execute('SELECT id, code, name FROM "Vehicle"')
    db_vehicles = cur.fetchall()

    print(f"DB Vehicles: {len(db_vehicles)}, DB Colours before: {len(existing_colours)}")
    print(f"Excel normalized unique colours: {len(excel_colors)}")

    inserted_colours = 0
    colour_id_by_key = {k: v[0] for k, v in existing_colours.items()}

    for key, (cname, chex) in excel_colors.items():
        if key not in existing_colours:
            new_id = cuid_like()
            if not args.dry_run:
                cur.execute(
                    'INSERT INTO "Colour" (id, name, hex, status) VALUES (%s, %s, %s, %s)',
                    (new_id, cname, chex, "Active"),
                )
            colour_id_by_key[key] = new_id
            inserted_colours += 1

    # Build flexible model name -> vehicle IDs map
    def clean_model(s: str) -> str:
        return re.sub(r"[^a-z0-9]", "", s.lower())

    vehicle_lookup = {}
    for vid, vcode, vname in db_vehicles:
        vehicle_lookup.setdefault(clean_model(vname), []).append(vid)
        vehicle_lookup.setdefault(clean_model(vcode), []).append(vid)

    linked_pairs = 0
    matched_models = set()
    unmatched_models = set()

    seen_vc = set()
    for model_name, ckey in model_color_pairs:
        mclean = clean_model(model_name)
        vids = vehicle_lookup.get(mclean, [])
        if not vids:
            # Try prefix/substring match (e.g. "Activa 110" matches "Activa 110 STD", "Activa 110 DLX")
            vids = [
                vid for vid, vcode, vname in db_vehicles
                if mclean in clean_model(vname) or clean_model(vname) in mclean
            ]
        if not vids:
            unmatched_models.add(model_name)
            continue
        matched_models.add(model_name)
        cid = colour_id_by_key.get(ckey)
        if not cid:
            continue
        for vid in vids:
            if (vid, cid) in seen_vc:
                continue
            seen_vc.add((vid, cid))
            if not args.dry_run:
                cur.execute(
                    'INSERT INTO "VehicleColour" (id, "vehicleId", "colourId") VALUES (%s, %s, %s) ON CONFLICT ("vehicleId", "colourId") DO NOTHING',
                    (cuid_like(), vid, cid),
                )
            linked_pairs += 1

    if not args.dry_run:
        conn.commit()
    else:
        conn.rollback()

    print(f"Inserted new colours: {inserted_colours}")
    print(f"Matched Excel models: {len(matched_models)}, Unmatched: {len(unmatched_models)}")
    if unmatched_models:
        print("Unmatched models sample:", sorted(unmatched_models)[:10])
    print(f"Processed VehicleColour links (with ON CONFLICT DO NOTHING): {linked_pairs}")

    cur.close()
    conn.close()


if __name__ == "__main__":
    main()
