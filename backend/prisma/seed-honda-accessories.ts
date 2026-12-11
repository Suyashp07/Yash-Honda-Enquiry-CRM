import { PrismaClient } from '@prisma/client';
import * as fs from 'fs';
import * as path from 'path';

const prisma = new PrismaClient();

const MODEL_ALIASES: Record<string, string[]> = {
  'Activa 110': ['Activa 110', 'Activa 110 Anniversary Edition', 'Activa 6G DLX'],
  'Activa 125': ['Activa 125', 'Activa 125 Anniversary Edition'],
  'Activa 125 Anniversary Edition': ['Activa 125 Anniversary Edition'],
  'CB125 Hornet': ['CB125 Hornet'],
  'CB350': ['CB350', 'CB350 (2026)', 'CB350C', 'CB350C 2026', 'CB350C Special Edition'],
  "CB350 H'ness": ["H'ness CB350"],
  'CB350RS': ['CB350RS', 'CB350RS (New)'],
  'Dio 110': ['Dio 110'],
  'Dio 125': ['Dio 125', 'Dio 125 X-Edition'],
  'Hornet 2.0 (BigWing)': ['Hornet 2.0 (BigWing)'],
  'Hornet 2.0 (RedWing)': ['Hornet 2.0 (RedWing)'],
  'Livo': ['Livo'],
  'NX200 (RedWing)': ['NX200 (RedWing)', 'NX200 (BigWing)'],
  'NX500 E-Clutch': ['NX500 E-Clutch', 'CB500'],
  'SP125': ['SP 125'],
  'SP160': ['SP 160'],
  'Shine100': ['Shine 100'],
  'Shine100 DX': ['Shine 100 DX'],
  'Shine125': ['Shine 125', 'Shine 125 Limited Edition'],
  'Unicorn': ['Unicorn'],
  'XL750 Transalp E-Clutch': ['XL750 Transalp E-Clutch'],
};

async function main() {
  const jsonPath = path.join(__dirname, 'honda-accessories.json');
  const rows: Array<{
    name: string;
    partNo: string;
    mrp: number;
    mappedModel: string;
    fitmentModels: string;
    fitmentType: string;
    productType: string;
    segment: string;
    color: string;
    material: string;
    division: string;
    imageUrl: string;
    description: string;
  }> = JSON.parse(fs.readFileSync(jsonPath, 'utf8'));

  // 1. Keep existing service/default accessories available for all vehicles
  await prisma.accessory.updateMany({
    where: { partNo: null },
    data: { isUniversal: true },
  });

  // 2. Preload existing accessories & vehicles
  const existingAcc = await prisma.accessory.findMany({
    select: { id: true, name: true, partNo: true },
  });
  const accByPartNo = new Map<string, string>();
  const accByNameNoPart = new Map<string, string>();
  for (const a of existingAcc) {
    if (a.partNo) accByPartNo.set(a.partNo, a.id);
    else accByNameNoPart.set(a.name.toLowerCase(), a.id);
  }

  const vehicles = await prisma.vehicle.findMany({
    select: { id: true, name: true },
  });
  const vehicleByName = new Map<string, string>();
  for (const v of vehicles) {
    vehicleByName.set(v.name.toLowerCase(), v.id);
  }

  // 3. Deduplicate unique accessories to create in bulk
  const toCreate: any[] = [];
  const seenPartNos = new Set<string>();
  const seenNoPartNames = new Set<string>();

  for (let i = 0; i < rows.length; i++) {
    const r = rows[i];
    const partNo = r.partNo || null;
    const isUniversal =
      r.mappedModel.toLowerCase().startsWith('universal') ||
      r.fitmentType.toLowerCase() === 'universal';
    const price = Number.isFinite(r.mrp) && r.mrp > 0 ? r.mrp : 0;

    if (partNo) {
      if (accByPartNo.has(partNo) || seenPartNos.has(partNo)) continue;
      seenPartNos.add(partNo);
    } else {
      const nKey = r.name.toLowerCase();
      if (accByNameNoPart.has(nKey) || seenNoPartNames.has(nKey)) continue;
      seenNoPartNames.add(nKey);
    }

    toCreate.push({
      name: r.name,
      partNo,
      productType: r.productType || null,
      description: r.description || null,
      defaultPrice: price,
      isPriceEditable: price === 0,
      isStandard: false,
      isUniversal,
      imageUrl: r.imageUrl || null,
      sortOrder: 100 + i,
      status: 'Active',
    });
  }

  if (toCreate.length > 0) {
    await prisma.accessory.createMany({
      data: toCreate,
      skipDuplicates: true,
    });
  }

  // 4. Reload all accessories to build VehicleAccessory links in 1 bulk insert
  const allAcc = await prisma.accessory.findMany({
    select: { id: true, name: true, partNo: true },
  });
  const finalByPartNo = new Map<string, string>();
  const finalByName = new Map<string, string>();
  for (const a of allAcc) {
    if (a.partNo) finalByPartNo.set(a.partNo, a.id);
    finalByName.set(a.name.toLowerCase(), a.id);
  }

  const linkRows: Array<{
    vehicleId: string;
    accessoryId: string;
    overridePrice: number | null;
  }> = [];
  const seenLinks = new Set<string>();

  for (const r of rows) {
    const isUniversal =
      r.mappedModel.toLowerCase().startsWith('universal') ||
      r.fitmentType.toLowerCase() === 'universal';
    if (isUniversal || !r.mappedModel) continue;

    const accessoryId = r.partNo
      ? finalByPartNo.get(r.partNo)
      : finalByName.get(r.name.toLowerCase());
    if (!accessoryId) continue;

    const price = Number.isFinite(r.mrp) && r.mrp > 0 ? r.mrp : 0;
    const targetNames = MODEL_ALIASES[r.mappedModel] || [r.mappedModel];
    for (const tName of targetNames) {
      const vehicleId = vehicleByName.get(tName.toLowerCase());
      if (!vehicleId) continue;
      const key = `${vehicleId}:${accessoryId}`;
      if (seenLinks.has(key)) continue;
      seenLinks.add(key);
      linkRows.push({
        vehicleId,
        accessoryId,
        overridePrice: price > 0 ? price : null,
      });
    }
  }

  if (linkRows.length > 0) {
    await prisma.vehicleAccessory.createMany({
      data: linkRows,
      skipDuplicates: true,
    });
  }

  console.log(
    `Created ${toCreate.length} new accessories (total ${allAcc.length}) and ensured ${linkRows.length} vehicle-accessory mappings.`,
  );
}

main()
  .catch((err) => {
    console.error(err);
    process.exit(1);
  })
  .finally(() => prisma.$disconnect());
