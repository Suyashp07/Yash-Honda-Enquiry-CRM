import { BadRequestException, Injectable, NotFoundException } from '@nestjs/common';
import { PrismaService } from '../../prisma/prisma.service';
import { CreateAccessoryDto, UpdateAccessoryDto } from './dto/accessory.dto';

@Injectable()
export class AccessoriesService {
  constructor(private prisma: PrismaService) {}

  async findAll() {
    const existing = await this.prisma.accessory.findMany({
      include: {
        vehicles: {
          include: { vehicle: { select: { id: true, name: true } } },
        },
      },
      orderBy: [{ isStandard: 'desc' }, { sortOrder: 'asc' }, { name: 'asc' }],
    });

    const requiredDefaults = [
      { keyword: 'standard', name: 'Standard Accessories', defaultPrice: 0, isPriceEditable: true },
      { keyword: 'optional', name: 'Optional Accessories', defaultPrice: 0, isPriceEditable: true },
      { keyword: 'ceramic', name: 'Ceramic Coating', defaultPrice: 3500, isPriceEditable: true },
      { keyword: 'warranty', name: 'Extended Warranty', defaultPrice: 2200, isPriceEditable: true },
      { keyword: 'rsa', name: 'RSA', defaultPrice: 1499, isPriceEditable: false },
      { keyword: 'helmet', name: 'Helmet', defaultPrice: 1250, isPriceEditable: false },
    ];

    let createdAny = false;
    for (const def of requiredDefaults) {
      const hasMatch = existing.some((a) => {
        const n = a.name.toLowerCase();
        if (def.keyword === 'warranty') return n.includes('warranty') || n.includes('extended');
        if (def.keyword === 'rsa') return n.includes('rsa') || n.includes('road side') || n.includes('roadside');
        return n.includes(def.keyword);
      });
      if (!hasMatch) {
        await this.prisma.accessory.create({
          data: {
            name: def.name,
            defaultPrice: def.defaultPrice,
            isPriceEditable: def.isPriceEditable,
            isStandard: false,
            isUniversal: true,
            status: 'Active',
          },
        });
        createdAny = true;
      }
    }

    if (createdAny) {
      return this.prisma.accessory.findMany({
        include: {
          vehicles: {
            include: { vehicle: { select: { id: true, name: true } } },
          },
        },
        orderBy: [{ isStandard: 'desc' }, { sortOrder: 'asc' }, { name: 'asc' }],
      });
    }
    return existing;
  }

  async findOne(id: string) {
    const accessory = await this.prisma.accessory.findUnique({
      where: { id },
    });
    if (!accessory) {
      throw new NotFoundException(`Accessory with ID ${id} not found`);
    }
    return accessory;
  }

  async create(dto: CreateAccessoryDto) {
    const { vehicleIds, ...data } = dto;
    return this.prisma.$transaction(async (tx) => {
      const acc = await tx.accessory.create({ data });
      if (vehicleIds && vehicleIds.length > 0) {
        await tx.vehicleAccessory.createMany({
          data: Array.from(new Set(vehicleIds)).map((vid) => ({
            vehicleId: vid,
            accessoryId: acc.id,
          })),
          skipDuplicates: true,
        });
      }
      return tx.accessory.findUnique({
        where: { id: acc.id },
        include: {
          vehicles: { include: { vehicle: { select: { id: true, name: true } } } },
        },
      });
    });
  }

  async update(id: string, dto: UpdateAccessoryDto) {
    await this.findOne(id);
    const { vehicleIds, ...data } = dto;
    return this.prisma.$transaction(async (tx) => {
      await tx.accessory.update({
        where: { id },
        data,
      });
      if (vehicleIds !== undefined) {
        await tx.vehicleAccessory.deleteMany({ where: { accessoryId: id } });
        if (vehicleIds.length > 0) {
          await tx.vehicleAccessory.createMany({
            data: Array.from(new Set(vehicleIds)).map((vid) => ({
              vehicleId: id,
              accessoryId: vid,
            })),
            skipDuplicates: true,
          });
        }
      }
      return tx.accessory.findUnique({
        where: { id },
        include: {
          vehicles: { include: { vehicle: { select: { id: true, name: true } } } },
        },
      });
    });
  }

  async updateImage(id: string, imageUrl: string | null) {
    await this.findOne(id);
    return this.prisma.accessory.update({
      where: { id },
      data: { imageUrl },
    });
  }

  async remove(id: string) {
    await this.findOne(id);
    const usedCount = await this.prisma.quotationAccessory.count({
      where: { accessoryId: id },
    });
    if (usedCount > 0) {
      throw new BadRequestException(
        'Cannot delete accessory because it is used in existing quotations. Mark it Inactive instead.',
      );
    }
    return this.prisma.accessory.delete({
      where: { id },
    });
  }
}
