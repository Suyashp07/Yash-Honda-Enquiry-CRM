import { PrismaClient, Role, EnquiryStatus } from '@prisma/client';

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

  // Anchor to 2026-11-29 IST
  const todayIstYear = 2026;
  const todayIstMonth = 10; // November (0-indexed)
  const todayIstDay = 29;

  // Build IST timestamp converted to UTC Date
  const makeIstDate = (day: number, hour: number, minute: number) => {
    const utcMs = Date.UTC(todayIstYear, todayIstMonth, day, hour, minute, randInt(0, 59)) - 5.5 * 3600 * 1000;
    return new Date(utcMs);
  };

  let createdEnquiries = 0;
  let createdQuotes = 0;
  let createdFollowUps = 0;

  // Days 10..28 (historical MTD) + Day 29 (today)
  const dayConfigs: Array<{ day: number; countPerBranch: [number, number] }> = [];
  for (let d = 10; d <= 28; d++) {
    dayConfigs.push({ day: d, countPerBranch: [4, 6] });
  }
  dayConfigs.push({ day: 29, countPerBranch: [6, 8] }); // Heavy live volume for today!

  for (const cfg of dayConfigs) {
    const isToday = cfg.day === todayIstDay;
    for (const branch of branches) {
      const branchReps = reps.filter((r) =>
        r.userBranches.some((ub) => ub.branchId === branch.id),
      );
      const poolReps = branchReps.length > 0 ? branchReps : reps;
      const count = randInt(cfg.countPerBranch[0], cfg.countPerBranch[1]);

      for (let i = 0; i < count; i++) {
        const rep = pick(poolReps);
        const vehicle = pick(vehicles);
        const colourName =
          vehicle.colours.length > 0 ? pick(vehicle.colours).colour.name : 'Standard';
        const area = areas.length > 0 ? pick(areas) : null;
        const leadSource = leadSources.length > 0 ? pick(leadSources) : null;
        const isTele = (leadSource?.name || '').toLowerCase().includes('tele');
        const enquiryType = isTele ? 'Telephonic Enquiry' : 'Walk-in';
        const modeRoll = Math.random();
        const purchaseMode =
          modeRoll < 0.52 ? 'Finance' : modeRoll < 0.85 ? 'Cash' : 'Exchange';
        const financier =
          purchaseMode === 'Finance' && financiers.length > 0 ? pick(financiers) : null;
        const hasExchange = purchaseMode === 'Exchange' || Math.random() < 0.18;

        const hour = isToday ? randInt(9, 18) : randInt(9, 19);
        const minute = randInt(0, 59);
        const createdAt = makeIstDate(cfg.day, hour, minute);

        const statusRoll = Math.random();
        let status: EnquiryStatus;
        if (isToday) {
          status = statusRoll < 0.28 ? EnquiryStatus.CUSTOMER_BOUGHT : EnquiryStatus.ACTIVE;
        } else {
          if (statusRoll < 0.34) status = EnquiryStatus.CUSTOMER_BOUGHT;
          else if (statusRoll < 0.78) status = EnquiryStatus.ACTIVE;
          else if (statusRoll < 0.94) status = EnquiryStatus.CLOSED;
          else status = EnquiryStatus.RESOLVED;
        }

        const fName = pick(firstNames);
        const lName = pick(lastNames);
        const mobile = `9${randInt(700000000, 999999999)}`;

        const customer = await prisma.customer.create({
          data: {
            name: `${fName} ${lName}`,
            mobile,
            email: `${fName.toLowerCase()}.${lName.toLowerCase()}${randInt(10, 99)}@gmail.com`,
            areaId: area?.id,
            address: `${area?.name || branch.name}, Pune, Maharashtra`,
            createdAt,
            updatedAt: createdAt,
          },
        });

        const enquiry = await prisma.enquiry.create({
          data: {
            branchId: branch.id,
            customerId: customer.id,
            createdById: rep.id,
            assignedToId: rep.id,
            leadSourceId: leadSource?.id,
            enquiryType,
            purchaseMode,
            financierId: financier?.id,
            exchange: hasExchange ? 'Yes' : 'No',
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
          },
        });
        createdEnquiries++;

        seqByBranch[branch.code] = (seqByBranch[branch.code] || 500) + 1;
        const seqStr = String(seqByBranch[branch.code]).padStart(5, '0');
        const prefix = branch.code.startsWith('BW') ? 'BWQ' : 'RWQ';
        const quoteNumber = `${prefix}-${branch.code}-${seqStr}`;

        const exShowroom = Number(vehicle.exShowroomPrice) || 90000;
        const roadTax = Math.round(exShowroom * 0.11);
        const insurance = Math.round(exShowroom * 0.058);
        const hypothecation = purchaseMode === 'Finance' ? 1500 : 0;
        const selectedAccs = accessories.slice(0, randInt(1, Math.min(3, accessories.length)));
        const accTotal = selectedAccs.reduce((s, a) => s + Number(a.defaultPrice), 0);
        const grandTotal = exShowroom + roadTax + insurance + hypothecation + accTotal;

        await prisma.quotation.create({
          data: {
            quoteNumber,
            enquiryId: enquiry.id,
            branchId: branch.id,
            vehicleId: vehicle.id,
            colourName,
            exShowroom,
            roadTax,
            insurance,
            grandTotal,
            pdfR2Key: `quotes/${quoteNumber}.pdf`,
            createdAt,
            items: {
              create: [
                { vehicleId: vehicle.id, label: 'Ex-Showroom Price', amount: exShowroom },
                { vehicleId: vehicle.id, label: 'RTO Road Tax & Registration', amount: roadTax },
                { vehicleId: vehicle.id, label: 'Comprehensive Insurance', amount: insurance },
                ...(hypothecation > 0
                  ? [{ vehicleId: vehicle.id, label: 'Hypothecation Charges', amount: hypothecation }]
                  : []),
              ],
            },
            accessories: {
              create: selectedAccs.map((a) => ({
                accessoryId: a.id,
                amount: a.defaultPrice,
              })),
            },
          },
        });
        createdQuotes++;

        // Create follow-ups: mix of overdue, today due, upcoming, and completed
        if (status === EnquiryStatus.ACTIVE) {
          const fuRoll = Math.random();
          let schedDay = todayIstDay;
          let completedAt: Date | null = null;
          if (isToday) {
            schedDay = fuRoll < 0.45 ? todayIstDay : todayIstDay + randInt(1, 3);
          } else if (fuRoll < 0.3) {
            schedDay = todayIstDay; // Due today!
          } else if (fuRoll < 0.55) {
            schedDay = todayIstDay - randInt(1, 3); // Overdue
          } else if (fuRoll < 0.85) {
            schedDay = todayIstDay + randInt(1, 4); // Upcoming
          } else {
            schedDay = cfg.day + 1;
            completedAt = makeIstDate(Math.min(cfg.day + 1, todayIstDay), randInt(10, 18), 0);
          }

          await prisma.followUp.create({
            data: {
              enquiryId: enquiry.id,
              scheduledAt: makeIstDate(schedDay, randInt(10, 18), pick([0, 15, 30, 45])),
              completedAt,
              remarks: pick(remarksPool),
            },
          });
          createdFollowUps++;
        }
      }
    }
  }

  console.log({ createdEnquiries, createdQuotes, createdFollowUps });
}

main()
  .catch((e) => {
    console.error(e);
    process.exit(1);
  })
  .finally(() => prisma.$disconnect());
