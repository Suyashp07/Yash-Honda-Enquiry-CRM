import { PrismaClient, Role, EnquiryStatus } from '@prisma/client';
import { randomUUID } from 'crypto';

const prisma = new PrismaClient();

function pick<T>(arr: T[]): T {
  return arr[Math.floor(Math.random() * arr.length)];
}

function randInt(min: number, max: number): number {
  return Math.floor(Math.random() * (max - min + 1)) + min;
}

const firstNames = [
  'Aarav', 'Aditya', 'Ajay', 'Akshay', 'Amol', 'Aniket', 'Anita', 'Anjali',
  'Ashwini', 'Chetan', 'Deepak', 'Dhananjay', 'Ganesh', 'Harish', 'Jyoti',
  'Kailash', 'Kavita', 'Kiran', 'Kunal', 'Mahesh', 'Manisha', 'Meena',
  'Milind', 'Namrata', 'Neha', 'Nikhil', 'Nitin', 'Omkar', 'Pallavi', 'Pooja',
  'Pradeep', 'Prakash', 'Prashant', 'Priya', 'Rahul', 'Rajesh', 'Ramesh',
  'Rohan', 'Rohit', 'Rupali', 'Sachin', 'Sandeep', 'Sanjay', 'Santosh',
  'Sheetal', 'Shrikant', 'Shruti', 'Siddharth', 'Sneha', 'Snehal', 'Sonali',
  'Sunita', 'Supriya', 'Swati', 'Tanvi', 'Tushar', 'Vandana', 'Varsha',
  'Vijay', 'Vikram', 'Vikrant', 'Yogesh',
];

const lastNames = [
  'Kulkarni', 'Shinde', 'More', 'Joshi', 'Patil', 'Deshpande', 'Pawar', 'Kadam',
  'Chavan', 'Jagtap', 'Gokhale', 'Gaikwad', 'Mane', 'Salunkhe', 'Sawant', 'Kale',
  'Bhosale', 'Bhave', 'Jadhav', 'Thorat', 'Godbole', 'Phadtare', 'Gholap', 'Wagh',
  'Kharat', 'Shitole', 'Deshmukh', 'Kamble', 'Nimbalkar', 'Raut',
];

const remarksPool = [
  'Customer visited showroom for test ride. Very satisfied with pickup and comfort.',
  'Discussed finance options with HDFC & Bajaj Finance. Quotation shared on WhatsApp.',
  'Comparing models; emphasized Honda engine refinement and high resale value.',
  'Quotation breakdown explained in detail. Customer plans to book this week.',
  'Requested home test ride and colour availability check.',
  'Token advance discussed; customer finalizing down payment amount with family.',
  'Pre-owned two-wheeler exchange valuation completed and agreed.',
  'Customer liked the colour finish; documents ready for instant loan approval.',
];

const exchangeModels = [
  'Honda Activa 5G',
  'Honda Activa 6G',
  'Honda Shine 125',
  'TVS Jupiter',
  'Suzuki Access 125',
  'Bajaj Pulsar 150',
  'Hero Splendor Plus',
];

const ownerLabels = ['1st Owner', '2nd Owner', '3rd Owner'];

async function insertInBatches<T>(
  items: T[],
  batchSize: number,
  fn: (batch: T[]) => Promise<unknown>,
) {
  for (let i = 0; i < items.length; i += batchSize) {
    await fn(items.slice(i, i + batchSize));
  }
}

async function main() {
  const [branches, reps, vehicles, areas, leadSources, financiers, accessories, existingQuotes] =
    await Promise.all([
      prisma.branch.findMany({ where: { status: 'Active' } }),
      prisma.user.findMany({
        where: { role: { in: [Role.SALES_EXEC, Role.BRANCH_MANAGER] }, status: 'Active' },
        include: { userBranches: true },
      }),
      prisma.vehicle.findMany({
        where: { status: 'Active' },
        include: { colours: { include: { colour: true } }, modelGroup: true },
      }),
      prisma.area.findMany({ where: { status: 'Active' } }),
      prisma.leadSource.findMany({ where: { status: 'Active' } }),
      prisma.financier.findMany({ where: { status: 'Active' } }),
      prisma.accessory.findMany({ where: { status: 'Active' } }),
      prisma.quotation.findMany({ select: { quoteNumber: true } }),
    ]);

  if (!branches.length || !reps.length || !vehicles.length) {
    throw new Error('Missing branches, reps, or vehicles in DB');
  }

  // Categorize LeadSources into Walk-in, Tele, Referral, and Online
  const walkinSource = leadSources.find((s) => s.name.toLowerCase().includes('walk'));
  const teleSource = leadSources.find((s) => s.name.toLowerCase().includes('tele'));
  const referralSource = leadSources.find((s) => s.name.toLowerCase().includes('referral'));
  const onlineSources = leadSources.filter((s) => {
    const n = s.name.toLowerCase();
    return (
      !n.includes('walk') &&
      !n.includes('tele') &&
      !n.includes('referral')
    );
  });

  // Track highest sequence per branch code so quoteNumber never collides
  const seqByBranch: Record<string, number> = {};
  for (const b of branches) seqByBranch[b.code] = 500;
  for (const q of existingQuotes) {
    const parts = q.quoteNumber.split('-');
    const code = parts[1];
    const num = parseInt(parts[parts.length - 1], 10);
    if (code && !Number.isNaN(num)) {
      seqByBranch[code] = Math.max(seqByBranch[code] || 500, num + 10);
    }
  }

  // Anchor to today's IST date
  const nowIst = new Date(Date.now() + 5.5 * 3600 * 1000);
  const todayY = nowIst.getUTCFullYear();
  const todayM = nowIst.getUTCMonth();
  const todayD = nowIst.getUTCDate();

  const makeIstDate = (offsetDays: number, hour: number, minute: number) => {
    const utcMs =
      Date.UTC(todayY, todayM, todayD + offsetDays, hour, minute, randInt(0, 59)) -
      5.5 * 3600 * 1000;
    return new Date(utcMs);
  };

  // Count existing enquiries per YYYY-MM-DD (IST) so we only top up days under 30
  const yearStart = makeIstDate(-364, 0, 0);
  const existingEnqs = await prisma.enquiry.findMany({
    where: { createdAt: { gte: yearStart } },
    select: { createdAt: true },
  });

  const existingByDay: Record<string, number> = {};
  for (const e of existingEnqs) {
    const ist = new Date(e.createdAt.getTime() + 5.5 * 3600 * 1000);
    const key = ist.toISOString().slice(0, 10);
    existingByDay[key] = (existingByDay[key] || 0) + 1;
  }

  const customersBatch: any[] = [];
  const enquiriesBatch: any[] = [];
  const quotationsBatch: any[] = [];
  const quoteItemsBatch: any[] = [];
  const quoteAccsBatch: any[] = [];
  const followUpsBatch: any[] = [];

  for (let offset = -364; offset <= 0; offset++) {
    const istDay = new Date(Date.UTC(todayY, todayM, todayD + offset));
    const dayKey = istDay.toISOString().slice(0, 10);
    const existingCount = existingByDay[dayKey] || 0;
    const isToday = offset === 0;

    // Target 30-38 enquiries/day across all branches (min 30)
    const targetDayTotal = isToday ? randInt(34, 40) : randInt(30, 38);
    const needed = Math.max(0, targetDayTotal - existingCount);
    if (needed === 0) continue;

    for (let idx = 0; idx < needed; idx++) {
      const branch = branches[idx % branches.length];
      const branchReps = reps.filter((r) =>
        r.userBranches.some((ub) => ub.branchId === branch.id),
      );
      const poolReps = branchReps.length > 0 ? branchReps : reps;
      const rep = pick(poolReps);
      const vehicle = pick(vehicles);
      const colourName =
        vehicle.colours.length > 0 ? pick(vehicle.colours).colour.name : 'Standard';
      const area = areas.length > 0 ? pick(areas) : null;

      // Distribute across Walk-in (45%), Tele (28%), Referral (17%), Online (10%)
      const srcRoll = Math.random();
      let leadSource = walkinSource || pick(leadSources);
      let enquiryType = 'Walk-in';
      if (srcRoll < 0.45 && walkinSource) {
        leadSource = walkinSource;
        enquiryType = 'Walk-in';
      } else if (srcRoll < 0.73 && teleSource) {
        leadSource = teleSource;
        enquiryType = 'Tele';
      } else if (srcRoll < 0.90 && referralSource) {
        leadSource = referralSource;
        enquiryType = 'Referral';
      } else if (onlineSources.length > 0) {
        leadSource = pick(onlineSources);
        enquiryType = 'Online';
      }

      const modeRoll = Math.random();
      const purchaseMode =
        modeRoll < 0.50 ? 'Finance' : modeRoll < 0.85 ? 'Cash' : 'Exchange';
      const financier =
        purchaseMode === 'Finance' && financiers.length > 0 ? pick(financiers) : null;
      const hasExchange = purchaseMode === 'Exchange' || Math.random() < 0.14;

      const createdAt = makeIstDate(offset, randInt(9, 19), randInt(0, 59));

      const statusRoll = Math.random();
      let status: EnquiryStatus;
      if (isToday) {
        status = statusRoll < 0.20 ? EnquiryStatus.CUSTOMER_BOUGHT : EnquiryStatus.ACTIVE;
      } else if (offset >= -7) {
        if (statusRoll < 0.25) status = EnquiryStatus.CUSTOMER_BOUGHT;
        else if (statusRoll < 0.85) status = EnquiryStatus.ACTIVE;
        else status = EnquiryStatus.CLOSED;
      } else {
        if (statusRoll < 0.34) status = EnquiryStatus.CUSTOMER_BOUGHT;
        else if (statusRoll < 0.72) status = EnquiryStatus.ACTIVE;
        else if (statusRoll < 0.92) status = EnquiryStatus.CLOSED;
        else status = EnquiryStatus.RESOLVED;
      }

      const fName = pick(firstNames);
      const lName = pick(lastNames);
      const mobile = `9${randInt(700000000, 999999999)}`;
      const customerId = `c_${randomUUID().replace(/-/g, '').slice(0, 22)}`;
      const enquiryId = `e_${randomUUID().replace(/-/g, '').slice(0, 22)}`;
      const quotationId = `q_${randomUUID().replace(/-/g, '').slice(0, 22)}`;

      customersBatch.push({
        id: customerId,
        name: `${fName} ${lName}`,
        mobile,
        email: `${fName.toLowerCase()}.${lName.toLowerCase()}${randInt(10, 99)}@gmail.com`,
        areaId: area?.id ?? null,
        address: `${area?.name || branch.name}, Pune, Maharashtra`,
        createdAt,
        updatedAt: createdAt,
      });

      const expPrice = hasExchange ? randInt(25, 65) * 1000 : null;
      const offPrice = expPrice ? Math.max(15000, expPrice - randInt(2, 6) * 1000) : null;

      enquiriesBatch.push({
        id: enquiryId,
        branchId: branch.id,
        customerId,
        createdById: rep.id,
        assignedToId: rep.id,
        leadSourceId: leadSource?.id ?? null,
        enquiryType,
        purchaseMode,
        financierId: financier?.id ?? null,
        exchange: hasExchange ? 'Yes' : 'No',
        exchangeModel: hasExchange ? pick(exchangeModels) : null,
        exchangeYear: hasExchange ? String(randInt(2017, 2024)) : null,
        exchangeKms: hasExchange ? String(randInt(8, 48) * 1000) : null,
        exchangeOwners: hasExchange ? pick(ownerLabels) : null,
        exchangeExpectedPrice: expPrice,
        exchangeOfferedPrice: offPrice,
        buyingWhen: pick([
          'Immediately (Within 3 Days)',
          'This Week',
          'Within 15 Days',
          'This Month',
        ]),
        remarks: pick(remarksPool),
        status,
        createdAt,
        updatedAt: createdAt,
      });

      seqByBranch[branch.code] = (seqByBranch[branch.code] || 500) + 1;
      const seqStr = String(seqByBranch[branch.code]).padStart(5, '0');
      const prefix = branch.code.startsWith('BW') ? 'BWQ' : 'RWQ';
      const quoteNumber = `${prefix}-${branch.code}-${seqStr}`;

      const exShowroom = Number(vehicle.exShowroomPrice) || 90000;
      const roadTax = Number(vehicle.rtoIndividual) || Math.round(exShowroom * 0.11);
      const insurance = 0;
      const hypothecation =
        purchaseMode === 'Finance' ? Number(vehicle.accHypothecation) || 500 : 0;
      const selectedAccs =
        accessories.length > 0 && Math.random() < 0.45
          ? accessories.slice(0, randInt(1, Math.min(2, accessories.length)))
          : [];
      const accTotal = selectedAccs.reduce((s, a) => s + Number(a.defaultPrice), 0);
      const grandTotal = exShowroom + roadTax + hypothecation + accTotal;

      quotationsBatch.push({
        id: quotationId,
        quoteNumber,
        enquiryId,
        branchId: branch.id,
        vehicleId: vehicle.id,
        colourName,
        exShowroom,
        roadTax,
        insurance,
        grandTotal,
        pdfR2Key: `quotes/${quoteNumber}.pdf`,
        createdAt,
      });

      quoteItemsBatch.push(
        {
          id: `qi_${randomUUID().replace(/-/g, '').slice(0, 21)}`,
          quotationId,
          vehicleId: vehicle.id,
          label: 'Ex-Showroom Price',
          amount: exShowroom,
        },
        {
          id: `qi_${randomUUID().replace(/-/g, '').slice(0, 21)}`,
          quotationId,
          vehicleId: vehicle.id,
          label: 'RTO Registration (Individual)',
          amount: roadTax,
        },
      );
      if (hypothecation > 0) {
        quoteItemsBatch.push({
          id: `qi_${randomUUID().replace(/-/g, '').slice(0, 21)}`,
          quotationId,
          vehicleId: vehicle.id,
          label: 'Bank Hypothecation Loan Endorsement',
          amount: hypothecation,
        });
      }

      for (const a of selectedAccs) {
        quoteAccsBatch.push({
          id: `qa_${randomUUID().replace(/-/g, '').slice(0, 21)}`,
          quotationId,
          accessoryId: a.id,
          amount: a.defaultPrice,
        });
      }

      if (status === EnquiryStatus.ACTIVE && (offset >= -30 || Math.random() < 0.35)) {
        const fuOffset =
          offset === 0
            ? randInt(0, 3)
            : offset >= -5
              ? randInt(offset + 1, 2)
              : offset + randInt(1, 5);
        const completedAt =
          fuOffset < -1 ? makeIstDate(fuOffset, randInt(10, 18), 0) : null;
        followUpsBatch.push({
          id: `fu_${randomUUID().replace(/-/g, '').slice(0, 21)}`,
          enquiryId,
          scheduledAt: makeIstDate(fuOffset, randInt(10, 18), pick([0, 15, 30, 45])),
          completedAt,
          remarks: pick(remarksPool),
        });
      }
    }
  }

  console.log('Inserting batches:', {
    customers: customersBatch.length,
    enquiries: enquiriesBatch.length,
    quotations: quotationsBatch.length,
    quoteItems: quoteItemsBatch.length,
    quoteAccs: quoteAccsBatch.length,
    followUps: followUpsBatch.length,
  });

  await insertInBatches(customersBatch, 500, (data) =>
    prisma.customer.createMany({ data }),
  );
  await insertInBatches(enquiriesBatch, 500, (data) =>
    prisma.enquiry.createMany({ data }),
  );
  await insertInBatches(quotationsBatch, 500, (data) =>
    prisma.quotation.createMany({ data }),
  );
  await insertInBatches(quoteItemsBatch, 1000, (data) =>
    prisma.quotationItem.createMany({ data }),
  );
  await insertInBatches(quoteAccsBatch, 1000, (data) =>
    prisma.quotationAccessory.createMany({ data }),
  );
  await insertInBatches(followUpsBatch, 500, (data) =>
    prisma.followUp.createMany({ data }),
  );

  console.log('Seeded 1-year demo dataset successfully.');
}

main()
  .catch((e) => {
    console.error(e);
    process.exit(1);
  })
  .finally(() => prisma.$disconnect());
