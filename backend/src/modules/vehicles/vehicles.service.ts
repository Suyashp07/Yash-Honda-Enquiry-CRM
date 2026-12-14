import { Injectable, NotFoundException, ConflictException, BadRequestException } from '@nestjs/common';
import { PrismaService } from '../../prisma/prisma.service';
import {
  CreateVehicleDto,
  UpdateVehicleDto,
  CreateModelGroupDto,
  UpdateModelGroupDto,
  CreateColourDto,
  UpdateColourDto,
} from './dto/vehicle.dto';

const MAX_ACCESSORIES_PER_VEHICLE = 30;
const CORE_ACCESSORY_COUNT = 6;
const MAX_MAPPED_ACCESSORIES = MAX_ACCESSORIES_PER_VEHICLE - CORE_ACCESSORY_COUNT;

@Injectable()
export class VehiclesService {
  constructor(private prisma: PrismaService) {}

  private isCoreAccessoryName(name: string): boolean {
    const n = (name || '').toLowerCase();
    return (
      n.includes('standard accessories') ||
      n.includes('optional accessories') ||
      n.includes('ceramic') ||
      n.includes('warranty') ||
      n.includes('extended') ||
      n.includes('rsa') ||
      n.includes('road side') ||
      n.includes('roadside') ||
      n === 'helmet' ||
      n === 'helmets'
    );
  }

  private resolveVehicleAccessoryPrice(vehicle: any, acc: any): number {
    const n = (acc.name || '').toLowerCase();
    let vVal: unknown = null;
    if (n.includes('ceramic')) vVal = vehicle.accCeramic;
    else if (n.includes('warranty') || n.includes('extended')) vVal = vehicle.accExtendedWarranty;
    else if (n.includes('rsa') || n.includes('road side') || n.includes('roadside')) vVal = vehicle.accRsa;
    else if (n === 'helmet' || n === 'helmets') vVal = vehicle.accHelmets;
    else if (n.includes('standard')) vVal = vehicle.accStandard;
    else if (n.includes('optional')) vVal = vehicle.accOptional;

    if (vVal != null && Number(vVal) > 0) return Number(vVal);
    return Number(acc.defaultPrice ?? 0);
  }

  async getVehicleAccessoriesPreview(id: string) {
    const vehicle = await this.findOneVehicle(id);
    const activeAccessories = await this.prisma.accessory.findMany({
      where: { status: 'Active' },
      orderBy: [{ isStandard: 'desc' }, { sortOrder: 'asc' }, { name: 'asc' }],
    });

    const mappedById = new Map<string, number | null>();
    for (const va of vehicle.accessories || []) {
      mappedById.set(va.accessoryId, va.overridePrice != null ? Number(va.overridePrice) : null);
    }

    const standard: any[] = [];
    const coreAddOns: any[] = [];
    const masterAccessories: any[] = [];

    for (const acc of activeAccessories) {
      const n = (acc.name || '').toLowerCase();
      const isStd = acc.isStandard === true || n.includes('standard accessories');
      const isCore = this.isCoreAccessoryName(acc.name);
      const isMapped = mappedById.has(acc.id);
      const price =
        mappedById.get(acc.id) ?? this.resolveVehicleAccessoryPrice(vehicle, acc);

      const item = {
        id: acc.id,
        name: acc.name,
        partNo: acc.partNo,
        productType: acc.productType,
        price,
        isStandard: isStd,
        isPriceEditable: acc.isPriceEditable,
        isUniversal: acc.isUniversal,
        imageUrl: acc.imageUrl,
      };

      if (isStd) {
        standard.push(item);
      } else if (isCore) {
        coreAddOns.push(item);
      } else if (isMapped) {
        masterAccessories.push(item);
      }
    }

    const combined = [...standard, ...coreAddOns, ...masterAccessories].slice(
      0,
      MAX_ACCESSORIES_PER_VEHICLE,
    );

    return {
      vehicleId: vehicle.id,
      vehicleCode: vehicle.code,
      vehicleName: vehicle.name,
      maxAccessories: MAX_ACCESSORIES_PER_VEHICLE,
      maxMappedMaster: MAX_MAPPED_ACCESSORIES,
      totalCount: combined.length,
      standardCount: standard.length,
      coreAddOnsCount: coreAddOns.length,
      masterCount: Math.max(0, combined.length - standard.length - coreAddOns.length),
      standard,
      coreAddOns,
      masterAccessories: masterAccessories.slice(
        0,
        Math.max(0, MAX_ACCESSORIES_PER_VEHICLE - standard.length - coreAddOns.length),
      ),
    };
  }

  private async validateMappedAccessoryLimit(accessoryIds?: string[]) {
    if (!accessoryIds || accessoryIds.length === 0) return;
    const uniqueIds = Array.from(new Set(accessoryIds));
    const accs = await this.prisma.accessory.findMany({
      where: { id: { in: uniqueIds } },
      select: { id: true, name: true },
    });
    const nonCoreCount = accs.filter((a) => !this.isCoreAccessoryName(a.name)).length;
    if (nonCoreCount > MAX_MAPPED_ACCESSORIES) {
      throw new BadRequestException(
        `A vehicle can have at most ${MAX_MAPPED_ACCESSORIES} mapped master accessories (${MAX_ACCESSORIES_PER_VEHICLE} total including the ${CORE_ACCESSORY_COUNT} core items). You selected ${nonCoreCount}.`,
      );
    }
  }

  private normalizeCategory(raw: string | null | undefined, modelGroupName?: string): string {
    const low = (raw || '').toLowerCase();
    const mgLow = (modelGroupName || '').toLowerCase();
    if (low.includes('scooter')) return 'Scooter';
    if (low.includes('big') || low.includes('wing') || mgLow.includes('big')) return 'BigBike';
    return 'MC';
  }

  // Public bootstrap endpoint for Build My Honda (works logged-in OR unauthenticated kiosk)
  async getConfiguratorBootstrap(category?: string, cc?: number) {
    const [vehicles, accessories, financiers, branches, colours, areas, leadSources, settings] =
      await Promise.all([
        this.prisma.vehicle.findMany({
          where: { status: 'Active' },
          include: {
            modelGroup: true,
            colours: { include: { colour: true } },
            accessories: { include: { accessory: true } },
          },
          orderBy: [{ ccDisplacement: 'asc' }, { exShowroomPrice: 'asc' }],
        }),
        this.prisma.accessory.findMany({
          where: { status: 'Active' },
          include: {
            vehicles: { select: { vehicleId: true, overridePrice: true } },
          },
          orderBy: [{ isStandard: 'desc' }, { sortOrder: 'asc' }, { name: 'asc' }],
        }),
        this.prisma.financier.findMany({
          where: { status: 'Active' },
          orderBy: { name: 'asc' },
        }),
        this.prisma.branch.findMany({
          where: { status: 'Active' },
          select: { id: true, code: true, name: true, wing: true, address: true, status: true },
          orderBy: { name: 'asc' },
        }),
        this.prisma.colour.findMany({
          where: { status: 'Active' },
          orderBy: { name: 'asc' },
        }),
        this.prisma.area.findMany({
          where: { status: 'Active' },
          orderBy: { name: 'asc' },
        }),
        this.prisma.leadSource.findMany({
          where: { status: 'Active' },
          orderBy: { name: 'asc' },
        }),
        this.prisma.companySettings.findFirst(),
      ]);

    let filteredVehicles = vehicles.map((v) => ({
      ...v,
      colours: (v.colours || []).filter((c) => c.colour?.status === 'Active'),
      normalizedCategory: this.normalizeCategory(v.category, v.modelGroup?.name),
    }));

    if (category) {
      filteredVehicles = filteredVehicles.filter(
        (v) => v.normalizedCategory.toLowerCase() === category.toLowerCase(),
      );
    }
    if (cc && Number.isFinite(cc)) {
      filteredVehicles = filteredVehicles.filter((v) => v.ccDisplacement === cc);
    }

    return {
      vehicles: filteredVehicles,
      accessories,
      financiers,
      branches,
      colours,
      areas,
      leadSources,
      settings,
    };
  }

  // Vehicles
  async findAllVehicles(category?: string) {
    const list = await this.prisma.vehicle.findMany({
      where: category ? { category, status: 'Active' } : undefined,
      include: {
        modelGroup: true,
        colours: {
          include: {
            colour: true,
          },
        },
        accessories: {
          include: {
            accessory: true,
          },
        },
      },
      orderBy: { name: 'asc' },
    });
    return list;
  }

  async findOneVehicle(id: string) {
    const vehicle = await this.prisma.vehicle.findUnique({
      where: { id },
      include: {
        modelGroup: true,
        colours: {
          include: {
            colour: true,
          },
        },
        accessories: {
          include: {
            accessory: true,
          },
        },
      },
    });
    if (!vehicle) {
      throw new NotFoundException(`Vehicle with ID ${id} not found`);
    }
    return vehicle;
  }

  async createVehicle(dto: CreateVehicleDto) {
    const existing = await this.prisma.vehicle.findUnique({
      where: { code: dto.code },
    });
    if (existing) {
      throw new ConflictException(`Vehicle with code ${dto.code} already exists`);
    }

    const { colourIds, accessoryIds, ...data } = dto;
    await this.validateMappedAccessoryLimit(accessoryIds);
    return this.prisma.$transaction(async (tx) => {
      const vehicle = await tx.vehicle.create({
        data,
      });

      if (colourIds && colourIds.length > 0) {
        await tx.vehicleColour.createMany({
          data: colourIds.map((cid) => ({
            vehicleId: vehicle.id,
            colourId: cid,
          })),
        });
      }

      if (accessoryIds && accessoryIds.length > 0) {
        await tx.vehicleAccessory.createMany({
          data: accessoryIds.map((aid) => ({
            vehicleId: vehicle.id,
            accessoryId: aid,
          })),
          skipDuplicates: true,
        });
      }

      return tx.vehicle.findUnique({
        where: { id: vehicle.id },
        include: {
          modelGroup: true,
          colours: { include: { colour: true } },
          accessories: { include: { accessory: true } },
        },
      });
    });
  }

  async updateVehicle(id: string, dto: UpdateVehicleDto) {
    await this.findOneVehicle(id);
    const { colourIds, accessoryIds, ...data } = dto;
    await this.validateMappedAccessoryLimit(accessoryIds);

    return this.prisma.$transaction(async (tx) => {
      await tx.vehicle.update({
        where: { id },
        data,
      });

      if (colourIds !== undefined) {
        // Preserve existing per-colour uploaded images for retained colours
        const existingLinks = await tx.vehicleColour.findMany({
          where: { vehicleId: id },
        });
        const existingImagesByColourId = new Map<string, string | null>();
        for (const link of existingLinks) {
          existingImagesByColourId.set(link.colourId, link.colourImageUrl);
        }

        await tx.vehicleColour.deleteMany({
          where: { vehicleId: id },
        });

        if (colourIds.length > 0) {
          await tx.vehicleColour.createMany({
            data: colourIds.map((cid) => ({
              vehicleId: id,
              colourId: cid,
              colourImageUrl: existingImagesByColourId.get(cid) ?? null,
            })),
          });
        }
      }

      if (accessoryIds !== undefined) {
        await tx.vehicleAccessory.deleteMany({
          where: { vehicleId: id },
        });
        if (accessoryIds.length > 0) {
          await tx.vehicleAccessory.createMany({
            data: accessoryIds.map((aid) => ({
              vehicleId: id,
              accessoryId: aid,
            })),
            skipDuplicates: true,
          });
        }
      }

      return tx.vehicle.findUnique({
        where: { id },
        include: {
          modelGroup: true,
          colours: { include: { colour: true } },
          accessories: { include: { accessory: true } },
        },
      });
    });
  }

  async updateVehicleImage(id: string, slot: 'listing' | 'detail', imageUrl: string | null) {
    await this.findOneVehicle(id);
    const data = slot === 'listing' ? { listingImageUrl: imageUrl } : { detailImageUrl: imageUrl };
    return this.prisma.vehicle.update({
      where: { id },
      data,
      include: { modelGroup: true, colours: { include: { colour: true } } },
    });
  }

  async updateVehicleColourImage(vehicleId: string, colourId: string, colourImageUrl: string | null) {
    await this.findOneVehicle(vehicleId);
    const colour = await this.prisma.colour.findUnique({ where: { id: colourId } });
    if (!colour) {
      throw new NotFoundException(`Colour with ID ${colourId} not found`);
    }

    await this.prisma.vehicleColour.upsert({
      where: {
        vehicleId_colourId: { vehicleId, colourId },
      },
      update: { colourImageUrl },
      create: { vehicleId, colourId, colourImageUrl },
    });

    return this.findOneVehicle(vehicleId);
  }

  async removeVehicle(id: string) {
    await this.findOneVehicle(id);
    const [itemCount, quoteCount] = await Promise.all([
      this.prisma.quotationItem.count({ where: { vehicleId: id } }),
      this.prisma.quotation.count({ where: { vehicleId: id } }),
    ]);
    if (itemCount > 0 || quoteCount > 0) {
      throw new BadRequestException(
        'Cannot delete vehicle because it is used in existing quotations. Mark it Inactive instead.',
      );
    }
    return this.prisma.$transaction(async (tx) => {
      await tx.vehicleColour.deleteMany({ where: { vehicleId: id } });
      return tx.vehicle.delete({ where: { id } });
    });
  }

  // Model Groups
  async findAllModelGroups() {
    return this.prisma.modelGroup.findMany({
      orderBy: { name: 'asc' },
    });
  }

  async createModelGroup(dto: CreateModelGroupDto) {
    return this.prisma.modelGroup.create({
      data: dto,
    });
  }

  async updateModelGroup(id: string, dto: UpdateModelGroupDto) {
    return this.prisma.modelGroup.update({
      where: { id },
      data: dto,
    });
  }

  async removeModelGroup(id: string) {
    const vehicleCount = await this.prisma.vehicle.count({
      where: { modelGroupId: id },
    });
    if (vehicleCount > 0) {
      throw new BadRequestException(
        'Cannot delete model group because it has linked vehicles. Mark it Inactive instead.',
      );
    }
    return this.prisma.modelGroup.delete({
      where: { id },
    });
  }

  // Colours
  async findAllColours() {
    return this.prisma.colour.findMany({
      include: {
        vehicles: {
          include: { vehicle: { select: { id: true, name: true } } },
        },
      },
      orderBy: { name: 'asc' },
    });
  }

  async createColour(dto: CreateColourDto) {
    const { vehicleIds, ...data } = dto;
    return this.prisma.$transaction(async (tx) => {
      const colour = await tx.colour.create({ data });
      if (vehicleIds && vehicleIds.length > 0) {
        await tx.vehicleColour.createMany({
          data: Array.from(new Set(vehicleIds)).map((vid) => ({
            vehicleId: vid,
            colourId: colour.id,
          })),
          skipDuplicates: true,
        });
      }
      return tx.colour.findUnique({
        where: { id: colour.id },
        include: {
          vehicles: { include: { vehicle: { select: { id: true, name: true } } } },
        },
      });
    });
  }

  async updateColour(id: string, dto: UpdateColourDto) {
    const { vehicleIds, ...data } = dto;
    return this.prisma.$transaction(async (tx) => {
      await tx.colour.update({
        where: { id },
        data,
      });
      if (vehicleIds !== undefined) {
        const existingLinks = await tx.vehicleColour.findMany({
          where: { colourId: id },
        });
        const imgByVid = new Map<string, string | null>();
        for (const l of existingLinks) {
          imgByVid.set(l.vehicleId, l.colourImageUrl);
        }
        await tx.vehicleColour.deleteMany({ where: { colourId: id } });
        if (vehicleIds.length > 0) {
          await tx.vehicleColour.createMany({
            data: Array.from(new Set(vehicleIds)).map((vid) => ({
              vehicleId: vid,
              colourId: id,
              colourImageUrl: imgByVid.get(vid) ?? null,
            })),
            skipDuplicates: true,
          });
        }
      }
      return tx.colour.findUnique({
        where: { id },
        include: {
          vehicles: { include: { vehicle: { select: { id: true, name: true } } } },
        },
      });
    });
  }

  async removeColour(id: string) {
    return this.prisma.$transaction(async (tx) => {
      await tx.vehicleColour.deleteMany({ where: { colourId: id } });
      return tx.colour.delete({ where: { id } });
    });
  }
}
