"""
Reduces active SALES_EXEC users to 7 (covering all 6 active branches)
and reassigns Oct-Dec 2026 enquiries to those 7 active reps so Live Floor
and Summary reports show a clean 7-rep team.
"""
import os
import random
import secrets
import string
import psycopg2


def cuid_like() -> str:
    alphabet = string.ascii_lowercase + string.digits
    return "c" + "".join(secrets.choice(alphabet) for _ in range(24))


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
    db_url = load_env(os.path.join(repo_root, "backend", ".env")).get("DATABASE_URL")
    conn = psycopg2.connect(db_url)
    cur = conn.cursor()

    cur.execute('SELECT id, code, name FROM "Branch" WHERE status = %s ORDER BY code', ("Active",))
    branches = cur.fetchall()  # 6 active branches

    keep_names = [
        "Rahul Sharma",
        "Sneha Kulkarni",
        "Aditya Deshmukh",
        "Priya Kulkarni",
        "Vikram Jadhav",
        "Pooja More",
        "Kunal Patil",
    ]

    cur.execute('SELECT id, name FROM "User" WHERE role = %s', ("SALES_EXEC",))
    all_execs = cur.fetchall()

    kept_ids = []
    deactivated = 0
    for uid, uname in all_execs:
        if uname in keep_names:
            kept_ids.append((uid, uname))
            cur.execute('UPDATE "User" SET status = %s WHERE id = %s', ("Active", uid))
        else:
            cur.execute('UPDATE "User" SET status = %s WHERE id = %s', ("Inactive", uid))
            deactivated += 1

    # Ensure every active branch has 1-2 of the 7 kept reps linked in UserBranch
    reps_by_branch = {}
    for i, (bid, bcode, bname) in enumerate(branches):
        rep_id, rep_name = kept_ids[i % len(kept_ids)]
        cur.execute(
            'INSERT INTO "UserBranch" (id, "userId", "branchId") VALUES (%s, %s, %s) ON CONFLICT ("userId", "branchId") DO NOTHING',
            (cuid_like(), rep_id, bid),
        )
        reps_by_branch.setdefault(bid, []).append(rep_id)
    # Assign the 7th rep to the first branch (Wadki/Phursungi) as well
    if len(kept_ids) > len(branches):
        extra_rep_id, _ = kept_ids[len(branches)]
        first_bid = branches[0][0]
        cur.execute(
            'INSERT INTO "UserBranch" (id, "userId", "branchId") VALUES (%s, %s, %s) ON CONFLICT ("userId", "branchId") DO NOTHING',
            (cuid_like(), extra_rep_id, first_bid),
        )
        reps_by_branch[first_bid].append(extra_rep_id)

    # Reassign Oct-Dec 2026 enquiries to the 7 active reps (matching branchId)
    kept_id_set = {u[0] for u in kept_ids}
    cur.execute("""
        SELECT id, "branchId", "assignedToId"
        FROM "Enquiry"
        WHERE "createdAt" >= '2026-10-01' AND "createdAt" < '2027-01-01'
    """)
    enqs = cur.fetchall()
    reassigned = 0
    for eid, bid, cur_rep in enqs:
        if cur_rep not in kept_id_set:
            new_rep = random.choice(reps_by_branch.get(bid, [kept_ids[0][0]]))
            cur.execute(
                'UPDATE "Enquiry" SET "assignedToId" = %s, "createdById" = %s WHERE id = %s',
                (new_rep, new_rep, eid),
            )
            reassigned += 1

    conn.commit()
    print(f"Active SALES_EXEC kept: {len(kept_ids)} -> {[u[1] for u in kept_ids]}")
    print(f"Deactivated extra SALES_EXEC: {deactivated}")
    print(f"Reassigned Oct-Dec 2026 enquiries to active 7 reps: {reassigned}")
    cur.close()
    conn.close()


if __name__ == "__main__":
    main()
