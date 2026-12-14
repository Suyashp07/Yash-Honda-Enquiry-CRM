"""
Resets and re-seeds demo enquiries, customers, quotations, quotation items, and follow-ups
for Oct 1, 2026 - Dec 31, 2026 with realistic daily variation (10-40/day):
- Larger branches (Wadki, Uruli Kanchan, Sasane Nagar): ~30/day average (21-39/day)
- Smaller branches (Saswad, BT Kawade, Phursungi): ~20/day average (10-30/day)
"""
import os
import random
import secrets
import string
from datetime import datetime, timedelta
import psycopg2
from psycopg2.extras import execute_values

FIRST_NAMES = [
    "Aarav", "Aditya", "Ajay", "Akshay", "Amol", "Aniket", "Anita", "Anjali",
    "Ashwini", "Chetan", "Deepak", "Dhananjay", "Ganesh", "Harish", "Jyoti",
    "Kailash", "Kavita", "Kiran", "Kunal", "Mahesh", "Manisha", "Meena",
    "Milind", "Namrata", "Neha", "Nikhil", "Nitin", "Omkar", "Pallavi", "Pooja",
    "Pradeep", "Prakash", "Prashant", "Priya", "Rahul", "Rajesh", "Ramesh",
    "Rohan", "Rohit", "Rupali", "Sachin", "Sandeep", "Sanjay", "Santosh",
    "Sheetal", "Shrikant", "Shruti", "Siddharth", "Sneha", "Snehal", "Sonali",
    "Sunita", "Supriya", "Swati", "Tanvi", "Tushar", "Vandana", "Varsha",
    "Vijay", "Vikram", "Vikrant", "Yogesh",
]

LAST_NAMES = [
    "Kulkarni", "Shinde", "More", "Joshi", "Patil", "Deshpande", "Pawar", "Kadam",
    "Chavan", "Jagtap", "Gokhale", "Gaikwad", "Mane", "Salunkhe", "Sawant", "Kale",
    "Bhosale", "Bhave", "Jadhav", "Thorat", "Godbole", "Phadtare", "Gholap", "Wagh",
    "Kharat", "Shitole", "Deshmukh", "Kamble", "Nimbalkar", "Raut",
]

REMARKS_POOL = [
    "Customer visited showroom for test ride. Very satisfied with pickup and comfort.",
    "Discussed finance options with HDFC & Bajaj Finance. Quotation shared on WhatsApp.",
    "Comparing models; emphasized Honda engine refinement and high resale value.",
    "Quotation breakdown explained in detail. Customer plans to book this week.",
    "Requested home test ride and colour availability check.",
    "Token advance discussed; customer finalizing down payment amount with family.",
    "Pre-owned two-wheeler exchange valuation completed and agreed.",
    "Customer liked the colour finish; documents ready for instant loan approval.",
]

EXCHANGE_MODELS = [
    "Honda Activa 5G", "Honda Activa 6G", "Honda Shine 125",
    "TVS Jupiter", "Suzuki Access 125", "Bajaj Pulsar 150", "Hero Splendor Plus",
]

BASE_COLOURS = ["Black", "White", "Red", "Blue", "Silver", "Grey"]
BIG_BRANCH_CODES = {"RWWDK", "RWURL", "RWSSN"}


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

    # Clean existing Oct-Dec 2026 enquiries so we re-seed with realistic branch variance
    print("Clearing Oct 1 - Dec 31, 2026 enquiries before re-seeding...")
    cur.execute("""
        DELETE FROM "EnquiryStatusHistory"
        WHERE "enquiryId" IN (
            SELECT id FROM "Enquiry" WHERE "createdAt" >= '2026-10-01' AND "createdAt" < '2027-01-01'
        )
    """)
    cur.execute("""
        DELETE FROM "Call"
        WHERE "enquiryId" IN (
            SELECT id FROM "Enquiry" WHERE "createdAt" >= '2026-10-01' AND "createdAt" < '2027-01-01'
        )
    """)
    cur.execute("""
        DELETE FROM "Communication"
        WHERE "enquiryId" IN (
            SELECT id FROM "Enquiry" WHERE "createdAt" >= '2026-10-01' AND "createdAt" < '2027-01-01'
        )
    """)
    cur.execute("""
        DELETE FROM "FollowUp"
        WHERE "enquiryId" IN (
            SELECT id FROM "Enquiry" WHERE "createdAt" >= '2026-10-01' AND "createdAt" < '2027-01-01'
        )
    """)
    cur.execute("""
        DELETE FROM "QuotationAccessory"
        WHERE "quotationId" IN (
            SELECT q.id FROM "Quotation" q
            JOIN "Enquiry" e ON e.id = q."enquiryId"
            WHERE e."createdAt" >= '2026-10-01' AND e."createdAt" < '2027-01-01'
        )
    """)
    cur.execute("""
        DELETE FROM "QuotationItem"
        WHERE "quotationId" IN (
            SELECT q.id FROM "Quotation" q
            JOIN "Enquiry" e ON e.id = q."enquiryId"
            WHERE e."createdAt" >= '2026-10-01' AND e."createdAt" < '2027-01-01'
        )
    """)
    cur.execute("""
        DELETE FROM "Quotation"
        WHERE "enquiryId" IN (
            SELECT id FROM "Enquiry" WHERE "createdAt" >= '2026-10-01' AND "createdAt" < '2027-01-01'
        )
    """)
    cur.execute("""
        DELETE FROM "Enquiry"
        WHERE "createdAt" >= '2026-10-01' AND "createdAt" < '2027-01-01'
    """)

    cur.execute('SELECT id, code, name FROM "Branch" WHERE status = %s', ("Active",))
    branches = cur.fetchall()

    cur.execute("""
        SELECT u.id, ub."branchId"
        FROM "User" u
        JOIN "UserBranch" ub ON ub."userId" = u.id
        WHERE u.status = 'Active' AND u.role IN ('SALES_EXEC', 'BRANCH_MANAGER')
    """)
    reps_by_branch = {}
    all_reps = []
    for uid, bid in cur.fetchall():
        reps_by_branch.setdefault(bid, []).append(uid)
        all_reps.append(uid)

    cur.execute("""
        SELECT v.id, v.name, v."exShowroomPrice", v."onRoadPrice", v."rtoIndividual", v."insurancePrice", mg."quotePrefix"
        FROM "Vehicle" v
        JOIN "ModelGroup" mg ON mg.id = v."modelGroupId"
        WHERE v.status = 'Active'
    """)
    vehicles = cur.fetchall()

    cur.execute('SELECT id FROM "Area" WHERE status = %s', ("Active",))
    areas = [r[0] for r in cur.fetchall()]

    cur.execute('SELECT id FROM "LeadSource" WHERE status = %s', ("Active",))
    lead_sources = [r[0] for r in cur.fetchall()]

    cur.execute('SELECT id FROM "Financier" WHERE status = %s', ("Active",))
    financiers = [r[0] for r in cur.fetchall()]

    cur.execute('SELECT "quoteNumber" FROM "Quotation"')
    seq_by_branch = {b[1]: 5000 for b in branches}
    for (qnum,) in cur.fetchall():
        parts = str(qnum).split("-")
        if len(parts) >= 3:
            bcode = parts[1]
            try:
                num = int(parts[-1])
                seq_by_branch[bcode] = max(seq_by_branch.get(bcode, 5000), num + 1)
            except ValueError:
                pass

    cur.execute('SELECT mobile FROM "Customer"')
    used_mobiles = {r[0] for r in cur.fetchall()}

    def next_mobile() -> str:
        while True:
            m = random.choice(["98", "97", "99", "96", "95"]) + "".join(
                str(random.randint(0, 9)) for _ in range(8)
            )
            if m not in used_mobiles:
                used_mobiles.add(m)
                return m

    statuses = (
        ["ACTIVE"] * 45
        + ["CUSTOMER_BOUGHT"] * 20
        + ["INVOICED"] * 15
        + ["RESOLVED"] * 10
        + ["CLOSED"] * 10
    )
    enq_types = ["Walk-in"] * 55 + ["Tele"] * 25 + ["Online"] * 20
    buying_whens = ["Immediate", "Within 7 Days", "Within 15 Days", "This Month"]

    customers_rows = []
    enquiries_rows = []
    quotations_rows = []
    qitems_rows = []
    followups_rows = []

    start_day = datetime(2026, 10, 1)
    end_day = datetime(2026, 12, 31)
    days = (end_day - start_day).days + 1  # 92 days

    branch_totals = {}
    for bid, bcode, bname in branches:
        branch_reps = reps_by_branch.get(bid) or all_reps
        is_big = bcode in BIG_BRANCH_CODES
        b_total = 0

        for d_off in range(days):
            day_dt = start_day + timedelta(days=d_off)
            is_weekend = day_dt.weekday() >= 5
            if is_big:
                # ~30/day average (21-39, slightly higher on weekends, capped 10-40)
                daily_target = random.randint(21, 37) + (2 if is_weekend else 0)
            else:
                # ~20/day average (10-28, slightly higher on weekends, capped 10-40)
                daily_target = random.randint(10, 28) + (2 if is_weekend else 0)
            daily_target = max(10, min(40, daily_target))
            b_total += daily_target

            for _ in range(daily_target):
                created_at = day_dt + timedelta(
                    hours=random.randint(9, 19), minutes=random.randint(0, 59)
                )
                fname = random.choice(FIRST_NAMES)
                lname = random.choice(LAST_NAMES)
                cname = f"{fname} {lname}"
                mobile = next_mobile()
                email = f"{fname.lower()}.{lname.lower()}{random.randint(10, 99)}@gmail.com"
                cust_id = cuid_like()
                area_id = random.choice(areas) if areas else None
                customers_rows.append((cust_id, cname, mobile, email, area_id, created_at, created_at))

                rep_id = random.choice(branch_reps)
                ls_id = random.choice(lead_sources) if lead_sources else None
                etype = random.choice(enq_types)
                pmode = "Finance" if random.random() < 0.62 else "Cash"
                fin_id = random.choice(financiers) if (pmode == "Finance" and financiers) else None
                has_exch = random.random() < 0.28
                status = random.choice(statuses)
                bw = random.choice(buying_whens)
                remarks = random.choice(REMARKS_POOL)
                enq_id = cuid_like()

                enquiries_rows.append((
                    enq_id, cust_id, bid, rep_id, rep_id,
                    ls_id, etype, pmode, fin_id,
                    has_exch, bw, remarks, status, created_at, created_at,
                    random.choice(EXCHANGE_MODELS) if has_exch else None,
                    random.randint(2017, 2023) if has_exch else None,
                    random.randint(12000, 58000) if has_exch else None,
                    random.randint(28000, 55000) if has_exch else None,
                    random.randint(24000, 48000) if has_exch else None,
                    "1st Owner" if has_exch else None,
                ))

                vid, vname, ex_show, on_road, rto_ind, ins_price, qprefix = random.choice(vehicles)
                ex_f = float(ex_show or 80000)
                rto_f = float(rto_ind or round(ex_f * 0.11))
                ins_f = float(ins_price or round(ex_f * 0.07))
                grand_f = float(on_road or (ex_f + rto_f + ins_f))

                seq_by_branch[bcode] = seq_by_branch.get(bcode, 5000) + 1
                qnum = f"{qprefix or 'RWQ'}-{bcode}-{seq_by_branch[bcode]:05d}"
                qid = cuid_like()
                quotations_rows.append((
                    qid, qnum, enq_id, bid, vid, random.choice(BASE_COLOURS),
                    ex_f, rto_f, ins_f, grand_f, created_at,
                ))
                qitems_rows.append((cuid_like(), qid, vid, vname, grand_f))

                fu_time = created_at + timedelta(days=random.randint(1, 5))
                completed_at = fu_time if status != "ACTIVE" else None
                followups_rows.append((
                    cuid_like(), enq_id, fu_time, completed_at,
                    "Follow-up call scheduled with customer.",
                ))

        branch_totals[bname] = (b_total, round(b_total / days, 1))

    print(f"Batch inserting {len(enquiries_rows)} enquiries across Oct-Dec 2026...")
    execute_values(
        cur,
        'INSERT INTO "Customer" (id, name, mobile, email, "areaId", "createdAt", "updatedAt") VALUES %s',
        customers_rows,
        page_size=1000,
    )
    execute_values(
        cur,
        '''INSERT INTO "Enquiry" (
            id, "customerId", "branchId", "createdById", "assignedToId",
            "leadSourceId", "enquiryType", "purchaseMode", "financierId",
            exchange, "buyingWhen", remarks, status, "createdAt", "updatedAt",
            "exchangeModel", "exchangeYear", "exchangeKms",
            "exchangeExpectedPrice", "exchangeOfferedPrice", "exchangeOwners"
        ) VALUES %s''',
        enquiries_rows,
        page_size=1000,
    )
    execute_values(
        cur,
        '''INSERT INTO "Quotation" (
            id, "quoteNumber", "enquiryId", "branchId", "vehicleId",
            "colourName", "exShowroom", "roadTax", insurance, "grandTotal", "createdAt"
        ) VALUES %s''',
        quotations_rows,
        page_size=1000,
    )
    execute_values(
        cur,
        'INSERT INTO "QuotationItem" (id, "quotationId", "vehicleId", label, amount) VALUES %s',
        qitems_rows,
        page_size=1000,
    )
    execute_values(
        cur,
        'INSERT INTO "FollowUp" (id, "enquiryId", "scheduledAt", "completedAt", remarks) VALUES %s',
        followups_rows,
        page_size=1000,
    )

    conn.commit()
    print("Done! Branch totals & daily averages (Oct-Dec 2026):")
    for bn, (tot, avg) in branch_totals.items():
        print(f"  {bn}: {tot} total ({avg}/day avg)")
    cur.close()
    conn.close()


if __name__ == "__main__":
    main()
