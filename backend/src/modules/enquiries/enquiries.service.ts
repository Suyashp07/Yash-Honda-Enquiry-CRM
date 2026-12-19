import { Injectable, NotFoundException, BadRequestException, ForbiddenException } from '@nestjs/common';
import { PrismaService } from '../../prisma/prisma.service';
import { QuotationsService } from '../quotations/quotations.service';
import { CreateEnquiryDto, UpdateEnquiryStatusDto, AssignEnquiryDto, UpdateEnquiryDto } from './dto/enquiry.dto';
import { EnquiryStatus, Role } from '@prisma/client';

@Injectable()
export class EnquiriesService {
  constructor(
    private prisma: PrismaService,
    private quotationsService: QuotationsService,
  ) {}

  async createKiosk(dto: CreateEnquiryDto) {
    if (!dto.quotation || !dto.quotation.vehicleId) {
      throw new BadRequestException('Vehicle quotation is required for kiosk submission');
    }
    // Resolve a fallback active staff member in the target branch (or Super Admin) for attribution
    let fallbackUser = dto.assignedToId
      ? await this.prisma.user.findUnique({ where: { id: dto.assignedToId }, select: { id: true } })
      : null;

    if (!fallbackUser && dto.branchId) {
      const ub = await this.prisma.userBranch.findFirst({
        where: { branchId: dto.branchId, user: { status: 'Active' } },
        select: { userId: true },
      });
      if (ub) fallbackUser = { id: ub.userId };
    }

    if (!fallbackUser) {
      fallbackUser = await this.prisma.user.findFirst({
        where: { status: 'Active' },
        orderBy: { createdAt: 'asc' },
        select: { id: true },
      });
    }

    if (!fallbackUser) {
      throw new BadRequestException('No active dealership staff account available for kiosk enquiry');
    }

    return this.create(dto, fallbackUser.id);
  }

  async create(dto: CreateEnquiryDto, userId: string) {
    return this.prisma.$transaction(async (tx) => {
      // 1. Resolve or create customer
      let customerId = dto.customerId;
      if (!customerId) {
        if (!dto.customer || !dto.customer.mobile || !dto.customer.name) {
          throw new BadRequestException('Customer details (name & mobile) are required');
        }

        let customer = await tx.customer.findFirst({
          where: { mobile: dto.customer.mobile },
        });

        if (!customer) {
          customer = await tx.customer.create({
            data: {
              name: dto.customer.name,
              mobile: dto.customer.mobile,
              email: dto.customer.email,
              address: dto.customer.address,
              areaId: dto.customer.areaId,
            },
          });
        }
        customerId = customer.id;
      }

      // 2. Create Enquiry (if Buying Immediately / Immediate -> mark as CUSTOMER_BOUGHT)
      const isBuyingImmediately =
        typeof dto.buyingWhen === 'string' &&
        dto.buyingWhen.trim().toLowerCase().includes('immediate');
      const initialStatus = isBuyingImmediately
        ? EnquiryStatus.CUSTOMER_BOUGHT
        : EnquiryStatus.ACTIVE;

      const creator = await tx.user.findUnique({
        where: { id: userId },
        select: { role: true },
      });
      const resolvedCreId =
        dto.creId || (creator?.role === Role.TELE_CALLER ? userId : null);

      const enquiry = await tx.enquiry.create({
        data: {
          customerId,
          branchId: dto.branchId,
          createdById: userId,
          assignedToId: dto.assignedToId || userId,
          creId: resolvedCreId,
          visitDate: dto.visitDate ? new Date(dto.visitDate) : null,
          leadSourceId: dto.leadSourceId,
          enquiryType: dto.enquiryType,
          purchaseMode: dto.purchaseMode,
          financierId: dto.financierId,
          exchange: dto.exchange || 'No',
          exchangeModel: dto.exchangeModel || null,
          exchangeYear: dto.exchangeYear || null,
          exchangeKms: dto.exchangeKms || null,
          exchangeOwners: dto.exchangeOwners || null,
          exchangeExpectedPrice: dto.exchangeExpectedPrice ?? null,
          exchangeOfferedPrice: dto.exchangeOfferedPrice ?? null,
          buyingWhen: dto.buyingWhen,
          remarks: dto.remarks,
          status: initialStatus,
          statusHistory: {
            create: {
              toStatus: initialStatus,
            },
          },
        },
      });

      // 3. If quotation payload provided (Unified Enquiry Flow), create Quotation atomically
      let quotation = null;
      if (dto.quotation) {
        quotation = await this.quotationsService.create(
          {
            enquiryId: enquiry.id,
            branchId: dto.branchId,
            vehicleId: dto.quotation.vehicleId,
            colourName: dto.quotation.colourName,
            purchaseMode: dto.purchaseMode,
            accessories: dto.quotation.accessories,
            hypothecationCharge: dto.quotation.hypothecationCharge,
            rtoType: dto.quotation.rtoType,
            rtoAmount: dto.quotation.rtoAmount,
          },
          tx,
          userId,
        );
      }

      return tx.enquiry.findUnique({
        where: { id: enquiry.id },
        include: {
          customer: true,
          branch: true,
          createdBy: { select: { id: true, name: true, mobile: true, role: true } },
          assignedTo: { select: { id: true, name: true, mobile: true, role: true } },
          cre: { select: { id: true, name: true, mobile: true, role: true } },
          leadSource: true,
          financier: true,
          quotations: {
            include: {
              vehicle: true,
              items: true,
              accessories: { include: { accessory: true } },
            },
          },
          statusHistory: { orderBy: { changedAt: 'desc' } },
        },
      });
    });
  }

  async findAll(user: any, filters: {
    branchId?: string;
    status?: EnquiryStatus;
    assignedToId?: string;
    search?: string;
    from?: string;
    to?: string;
    page?: number;
    limit?: number;
    summary?: boolean;
  }) {
    const where: any = {};

    // Branch scoping
    if (user.role !== Role.SUPER_ADMIN && user.role !== Role.OWNER && user.role !== Role.CEO) {
      if (filters.branchId && filters.branchId !== 'all') {
        if (!user.assignedBranchIds.includes(filters.branchId)) {
          throw new ForbiddenException('Access denied to this branch');
        }
        where.branchId = filters.branchId;
      } else {
        where.branchId = { in: user.assignedBranchIds };
      }
    } else if (filters.branchId && filters.branchId !== 'all') {
      where.branchId = filters.branchId;
    }

    if (filters.status) {
      where.status = filters.status;
    }

    if (filters.assignedToId) {
      where.assignedToId = filters.assignedToId;
    }

    if (filters.from || filters.to) {
      where.createdAt = {};
      if (filters.from) where.createdAt.gte = new Date(filters.from);
      if (filters.to) where.createdAt.lte = new Date(filters.to);
    }

    if (filters.search) {
      where.OR = [
        {
          customer: {
            OR: [
              { name: { contains: filters.search, mode: 'insensitive' } },
              { mobile: { contains: filters.search } },
            ],
          },
        },
        {
          quotations: {
            some: {
              OR: [
                { quoteNumber: { contains: filters.search, mode: 'insensitive' } },
                { vehicle: { name: { contains: filters.search, mode: 'insensitive' } } },
              ],
            },
          },
        },
      ];
    }

    const isPaginated =
      (typeof filters.page === 'number' && !Number.isNaN(filters.page)) ||
      (typeof filters.limit === 'number' && !Number.isNaN(filters.limit));
    const safeLimit = isPaginated
      ? Math.min(Math.max(filters.limit || 25, 1), 100)
      : 100;
    const safePage = isPaginated ? Math.max(filters.page || 1, 1) : 1;
    const skip = isPaginated ? (safePage - 1) * safeLimit : 0;

    const include = filters.summary
      ? {
          customer: { include: { area: true } },
          branch: true,
          createdBy: { select: { id: true, name: true, mobile: true, role: true } },
          assignedTo: { select: { id: true, name: true, mobile: true, role: true } },
          cre: { select: { id: true, name: true, mobile: true, role: true } },
          leadSource: true,
          financier: true,
          quotations: {
            select: {
              id: true,
              quoteNumber: true,
              colourName: true,
              exShowroom: true,
              roadTax: true,
              insurance: true,
              grandTotal: true,
              createdAt: true,
              vehicle: {
                select: {
                  id: true,
                  name: true,
                  variant: true,
                  category: true,
                  cc: true,
                  modelGroup: { select: { id: true, name: true } },
                },
              },
            },
            orderBy: { createdAt: 'desc' as const },
            take: 1,
          },
          followUps: {
            where: { completedAt: null },
            orderBy: { scheduledAt: 'asc' as const },
            take: 1,
          },
          _count: {
            select: { followUps: true, calls: true, quotations: true },
          },
        }
      : {
          customer: { include: { area: true } },
          branch: true,
          createdBy: { select: { id: true, name: true, mobile: true, role: true } },
          assignedTo: { select: { id: true, name: true, mobile: true, role: true } },
          cre: { select: { id: true, name: true, mobile: true, role: true } },
          leadSource: true,
          financier: true,
          quotations: {
            include: {
              vehicle: true,
              items: true,
              accessories: { include: { accessory: true } },
            },
            orderBy: { createdAt: 'desc' as const },
          },
          followUps: {
            orderBy: { scheduledAt: 'desc' as const },
          },
          statusHistory: {
            orderBy: { changedAt: 'desc' as const },
          },
          _count: {
            select: { followUps: true, calls: true, quotations: true },
          },
        };

    if (!isPaginated) {
      return this.prisma.enquiry.findMany({
        where,
        include,
        orderBy: { createdAt: 'desc' },
        take: safeLimit,
      });
    }

    const [data, total] = await Promise.all([
      this.prisma.enquiry.findMany({
        where,
        include,
        orderBy: { createdAt: 'desc' },
        skip,
        take: safeLimit,
      }),
      this.prisma.enquiry.count({ where }),
    ]);

    return {
      data,
      total,
      page: safePage,
      limit: safeLimit,
      totalPages: Math.max(Math.ceil(total / safeLimit), 1),
    };
  }

  async getPriceLogs(id: string, user: any) {
    await this.findOne(id, user);
    return this.prisma.auditLog.findMany({
      where: {
        entity: 'Enquiry',
        entityId: id,
        action: 'PRICE_CHANGE',
      },
      orderBy: { createdAt: 'desc' },
    });
  }

  async remove(id: string, user: any) {
    const enquiry = await this.prisma.enquiry.findUnique({
      where: { id },
      include: { branch: true },
    });
    if (!enquiry) {
      throw new NotFoundException(`Enquiry with ID ${id} not found`);
    }
    // Delete cascaded records
    await this.prisma.$transaction(async (tx) => {
      const quotes = await tx.quotation.findMany({ where: { enquiryId: id }, select: { id: true } });
      const quoteIds = quotes.map((q) => q.id);
      if (quoteIds.length > 0) {
        await tx.quotationItem.deleteMany({ where: { quotationId: { in: quoteIds } } });
        await tx.quotationAccessory.deleteMany({ where: { quotationId: { in: quoteIds } } });
        await tx.quotation.deleteMany({ where: { enquiryId: id } });
      }
      await tx.call.deleteMany({ where: { enquiryId: id } });
      await tx.followUp.deleteMany({ where: { enquiryId: id } });
      await tx.communication.deleteMany({ where: { enquiryId: id } });
      await tx.enquiryStatusHistory.deleteMany({ where: { enquiryId: id } });
      await tx.enquiry.delete({ where: { id } });
    });
    return { success: true, message: 'Enquiry deleted successfully' };
  }

  async findOne(id: string, user: any) {
    const enquiry = await this.prisma.enquiry.findUnique({
      where: { id },
      include: {
        customer: { include: { area: true } },
        branch: true,
        createdBy: { select: { id: true, name: true, mobile: true, role: true } },
        assignedTo: { select: { id: true, name: true, mobile: true, role: true } },
        cre: { select: { id: true, name: true, mobile: true, role: true } },
        leadSource: true,
        financier: true,
        quotations: {
          include: {
            vehicle: true,
            items: true,
            accessories: { include: { accessory: true } },
          },
          orderBy: { createdAt: 'desc' },
        },
        followUps: { orderBy: { scheduledAt: 'desc' } },
        statusHistory: { orderBy: { changedAt: 'desc' } },
        calls: { orderBy: { createdAt: 'desc' } },
        communications: { orderBy: { createdAt: 'desc' } },
      },
    });

    if (!enquiry) {
      throw new NotFoundException(`Enquiry with ID ${id} not found`);
    }

    if (user.role !== Role.SUPER_ADMIN && user.role !== Role.OWNER && user.role !== Role.CEO && !user.assignedBranchIds.includes(enquiry.branchId)) {
      throw new ForbiddenException('Access denied: You are not assigned to this enquiry branch');
    }

    return enquiry;
  }

  async updateStatus(id: string, dto: UpdateEnquiryStatusDto, user: any) {
    const enquiry = await this.findOne(id, user);

    if (enquiry.status === dto.status) {
      return enquiry;
    }

    return this.prisma.$transaction(async (tx) => {
      await tx.enquiryStatusHistory.create({
        data: {
          enquiryId: id,
          fromStatus: enquiry.status,
          toStatus: dto.status,
        },
      });

      return tx.enquiry.update({
        where: { id },
        data: {
          status: dto.status,
          remarks: dto.remarks ? `${enquiry.remarks || ''}\n${dto.remarks}`.trim() : enquiry.remarks,
        },
        include: {
          statusHistory: { orderBy: { changedAt: 'desc' } },
        },
      });
    });
  }

  async assign(id: string, dto: AssignEnquiryDto, user: any) {
    const enquiry = await this.findOne(id, user);

    // Verify assigned user belongs to that branch
    const targetUserBranch = await this.prisma.userBranch.findUnique({
      where: {
        userId_branchId: {
          userId: dto.assignedToId,
          branchId: enquiry.branchId,
        },
      },
    });

    if (!targetUserBranch) {
      throw new BadRequestException('Assigned executive does not belong to this enquiry branch');
    }

    return this.prisma.enquiry.update({
      where: { id },
      data: {
        assignedToId: dto.assignedToId,
      },
      include: {
        assignedTo: { select: { id: true, name: true, mobile: true } },
      },
    });
  }

  async update(id: string, dto: UpdateEnquiryDto, user: any) {
    const existing = await this.findOne(id, user);

    return this.prisma.$transaction(async (tx) => {
      if (
        dto.customerName !== undefined ||
        dto.customerMobile !== undefined ||
        dto.customerEmail !== undefined
      ) {
        await tx.customer.update({
          where: { id: existing.customerId },
          data: {
            ...(dto.customerName !== undefined && { name: dto.customerName }),
            ...(dto.customerMobile !== undefined && { mobile: dto.customerMobile }),
            ...(dto.customerEmail !== undefined && { email: dto.customerEmail }),
          },
        });
      }

      if (dto.status && dto.status !== existing.status) {
        await tx.enquiryStatusHistory.create({
          data: {
            enquiryId: id,
            fromStatus: existing.status,
            toStatus: dto.status,
          },
        });
      }

      return tx.enquiry.update({
        where: { id },
        data: {
          ...(dto.enquiryType !== undefined && { enquiryType: dto.enquiryType }),
          ...(dto.leadSourceId !== undefined && { leadSourceId: dto.leadSourceId }),
          ...(dto.assignedToId !== undefined && { assignedToId: dto.assignedToId }),
          ...(dto.purchaseMode !== undefined && { purchaseMode: dto.purchaseMode }),
          ...(dto.financierId !== undefined && { financierId: dto.financierId }),
          ...(dto.exchange !== undefined && { exchange: dto.exchange }),
          ...(dto.exchangeModel !== undefined && { exchangeModel: dto.exchangeModel }),
          ...(dto.exchangeYear !== undefined && { exchangeYear: dto.exchangeYear }),
          ...(dto.exchangeKms !== undefined && { exchangeKms: dto.exchangeKms }),
          ...(dto.exchangeOwners !== undefined && { exchangeOwners: dto.exchangeOwners }),
          ...(dto.exchangeExpectedPrice !== undefined && {
            exchangeExpectedPrice: dto.exchangeExpectedPrice,
          }),
          ...(dto.exchangeOfferedPrice !== undefined && {
            exchangeOfferedPrice: dto.exchangeOfferedPrice,
          }),
          ...(dto.buyingWhen !== undefined && { buyingWhen: dto.buyingWhen }),
          ...(dto.remarks !== undefined && { remarks: dto.remarks }),
          ...(dto.status !== undefined && { status: dto.status }),
        },
        include: {
          customer: true,
          branch: true,
          createdBy: { select: { id: true, name: true, mobile: true, role: true } },
          assignedTo: { select: { id: true, name: true, mobile: true, role: true } },
          cre: { select: { id: true, name: true, mobile: true, role: true } },
          leadSource: true,
          financier: true,
          quotations: {
            include: {
              vehicle: true,
              items: true,
              accessories: { include: { accessory: true } },
            },
          },
        },
      });
    });
  }

  async endTalk(id: string, user: any) {
    await this.findOne(id, user);
    return this.prisma.enquiry.update({
      where: { id },
      data: { talkEndedAt: new Date() },
      select: { id: true, talkEndedAt: true },
    });
  }
}

