"""
Backfills official Honda 2-Wheeler India accessory image URLs from
Honda_2Wheeler_Master_Database.xlsx into the `Accessory` table for rows
that have no imageUrl or currently point to the generic `associerires.jpg` placeholder.
"""
import os
import openpyxl
import psycopg2

BASE = "https://edge.sitecorecloud.io/hondamotorc388f-hmsi8ece-prodb777-e813/media/Project/HONDA2WI/honda2wheelersindia/accessories"
FULL_FACE_HELMET = f"{BASE}/Wearable-Accessories/Helmets/Full-Face/Non-Painted-Economic-Helmet/SPFFLHEL101BB.jpg?h=518&iar=0&w=690"
HALF_FACE_HELMET = f"{BASE}/helmet/SPHFLHELEH001.jpg?h=2560&iar=0&w=2560"
STANDARD_KIT = f"{BASE}/redwing/activa/guard-kit-ss-activa110.jpg?h=518&iar=0&w=690"
OPTIONAL_KIT = f"{BASE}/redwing/activa/kit-usb-type-c-activa110.jpg?h=518&iar=0&w=690"
CERAMIC_POLISH = f"{BASE}/chemicals/Honda-LIQUID-SHINE-POLISH-FRONT-1-1.jpg?h=2076&iar=0&w=2760"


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
    repo_root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
    xlsx_path = os.path.join(repo_root, "Honda_2Wheeler_Master_Database.xlsx")
    env_path = os.path.join(repo_root, "backend", ".env")
    db_url = load_env(env_path).get("DATABASE_URL")

    wb = openpyxl.load_workbook(xlsx_path, read_only=True, data_only=True)
    ws = wb["Accessories"]
    by_part = {}
    by_name = {}
    for r in list(ws.iter_rows(values_only=True))[1:]:
        name = str(r[0] or "").strip()
        part = str(r[1] or "").strip()
        img = str(r[11] or "").strip()
        if not img or "http" not in img or "associerires.jpg" in img:
            continue
        if part:
            by_part[part.lower()] = img
        if name:
            by_name[name.lower()] = img

    conn = psycopg2.connect(db_url)
    cur = conn.cursor()
    cur.execute('SELECT id, name, "partNo", "imageUrl" FROM "Accessory"')
    rows = cur.fetchall()

    updated = 0
    for aid, name, part_no, cur_img in rows:
        cur_str = (cur_img or "").strip()
        if cur_str and "associerires.jpg" not in cur_str:
            continue
        new_img = None
        if part_no and part_no.strip().lower() in by_part:
            new_img = by_part[part_no.strip().lower()]
        elif name and name.strip().lower() in by_name:
            new_img = by_name[name.strip().lower()]
        else:
            nl = (name or "").lower()
            if "half face" in nl or "open face" in nl or "hf " in nl:
                new_img = HALF_FACE_HELMET
            elif "helmet" in nl:
                new_img = FULL_FACE_HELMET
            elif "ceramic" in nl or "polish" in nl:
                new_img = CERAMIC_POLISH
            elif "standard accessories" in nl:
                new_img = STANDARD_KIT
            elif "optional accessories" in nl:
                new_img = OPTIONAL_KIT

        if new_img:
            cur.execute('UPDATE "Accessory" SET "imageUrl" = %s WHERE id = %s', (new_img, aid))
            updated += 1

    conn.commit()
    print(f"DB Accessories checked: {len(rows)}, Updated with official Honda images: {updated}")
    cur.close()
    conn.close()


if __name__ == "__main__":
    main()
