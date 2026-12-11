import { Injectable, NotFoundException, BadRequestException } from '@nestjs/common';
import { PrismaService } from '../../prisma/prisma.service';
import { CalculateQuotationDto, CreateQuotationDto } from './dto/quotation.dto';
import {
  renderCanonicalQuotationHtml,
  reconcileQuotationTotals,
  signPrintToken,
} from './quotation-renderer';

@Injectable()
export class QuotationsService {
  constructor(private prisma: PrismaService) { }

  async calculate(dto: CalculateQuotationDto) {
    const vehicle = await this.prisma.vehicle.findUnique({
      where: { id: dto.vehicleId },
      include: { modelGroup: true },
    });
    if (!vehicle || vehicle.status !== 'Active') {
      throw new NotFoundException('Vehicle not found or inactive');
    }

    const branch = await this.prisma.branch.findUnique({
      where: { id: dto.branchId },
    });
    if (!branch || branch.status !== 'Active') {
      throw new NotFoundException('Branch not found or inactive');
    }

    const settings = await this.prisma.companySettings.findFirst();

    // Line items breakdown (do not add Insurance or Standard Accessories by default)
    const exShowroom = Number(vehicle.exShowroomPrice);
    const onRoad = Number(vehicle.onRoadPrice);
    const stdAccessories = 0;

    // Approximate RTO Road Tax fallback from stored onRoad delta if no explicit RTO is set
    const diff = Math.max(0, onRoad - exShowroom);
    const defaultRoadTax = Math.round(diff * 0.613143);
    const insurance = 0;

    let roadTax = defaultRoadTax;
    if (dto.rtoAmount !== undefined && dto.rtoAmount !== null) {
      roadTax = Math.max(0, Number(dto.rtoAmount));
    } else if (dto.rtoType === 'Company' && vehicle.rtoCompany != null) {
      roadTax = Number(vehicle.rtoCompany);
    } else if (dto.rtoType === 'BH Passing' && vehicle.rtoBhPassing != null) {
      roadTax = Number(vehicle.rtoBhPassing);
    } else if (vehicle.rtoIndividual != null) {
      roadTax = Number(vehicle.rtoIndividual);
    }

    const rtoLabel = dto.rtoType
      ? `RTO Registration (${dto.rtoType})`
      : 'RTO Registration & Road Tax';

    const items: Array<{ label: string; amount: number }> = [
      { label: 'Ex-Showroom Price', amount: exShowroom },
      { label: rtoLabel, amount: roadTax },
    ];

    // Hypothecation charge if Finance
    if (dto.purchaseMode?.toLowerCase() === 'finance') {
      const hypoCharge =
        dto.hypothecationCharge !== undefined && dto.hypothecationCharge !== null
          ? Number(dto.hypothecationCharge)
          : vehicle.accHypothecation != null
          ? Number(vehicle.accHypothecation)
          : Number(settings?.hypothecationCharge ?? 0);
      if (hypoCharge > 0) {
        items.push({
          label: 'Bank Hypothecation Loan Endorsement',
          amount: hypoCharge,
        });
      }
    }

    const resolveVehicleAccessoryPrice = (acc: any): number => {
      const n = String(acc?.name || '').toLowerCase();
      if (n.includes('ceramic') && vehicle.accCeramic != null) return Number(vehicle.accCeramic);
      if ((n.includes('warranty') || n.includes('extended')) && vehicle.accExtendedWarranty != null) {
        return Number(vehicle.accExtendedWarranty);
      }
      if ((n.includes('rsa') || n.includes('road side') || n.includes('roadside')) && vehicle.accRsa != null) {
        return Number(vehicle.accRsa);
      }
      if (n.includes('helmet') && vehicle.accHelmets != null) return Number(vehicle.accHelmets);
      if (n.includes('standard') && vehicle.accStandard != null) return Number(vehicle.accStandard);
      if (n.includes('optional') && vehicle.accOptional != null) return Number(vehicle.accOptional);
      return Number(acc.defaultPrice);
    };

    // Process accessories
    const accessoriesBreakdown: Array<{
      accessoryId: string;
      name: string;
      amount: number;
      isPriceEditable: boolean;
    }> = [];

    if (dto.accessories && dto.accessories.length > 0) {
      for (const item of dto.accessories) {
        const acc = await this.prisma.accessory.findUnique({
          where: { id: item.accessoryId },
        });
        if (!acc || acc.status !== 'Active') continue;

        const finalPrice =
          item.amount !== undefined && item.amount !== null
            ? Math.max(0, Number(item.amount))
            : resolveVehicleAccessoryPrice(acc);

        accessoriesBreakdown.push({
          accessoryId: acc.id,
          name: acc.name,
          amount: finalPrice,
          isPriceEditable: acc.isPriceEditable,
        });
      }
    }

    const itemsTotal = items.reduce((sum, it) => sum + it.amount, 0);
    const accessoriesTotal = accessoriesBreakdown.reduce((sum, it) => sum + it.amount, 0);
    const grandTotal = itemsTotal + accessoriesTotal;

    return {
      vehicle: {
        id: vehicle.id,
        code: vehicle.code,
        name: vehicle.name,
        category: vehicle.category,
        modelGroup: vehicle.modelGroup.name,
        quotePrefix: vehicle.modelGroup.quotePrefix,
      },
      branch: {
        id: branch.id,
        code: branch.code,
        name: branch.name,
      },
      colourName: dto.colourName,
      purchaseMode: dto.purchaseMode,
      exShowroom,
      roadTax,
      insurance,
      stdAccessories,
      items,
      accessories: accessoriesBreakdown,
      itemsTotal,
      accessoriesTotal,
      grandTotal,
    };
  }

  async generateQuoteNumber(quotePrefix: string, branchCode: string, tx: any = this.prisma) {
    // BigWing branch quotes always start with BWQ, RedWing with RWQ
    let prefix = quotePrefix;
    if (branchCode.startsWith('BW')) {
      prefix = 'BWQ';
    } else if (branchCode.startsWith('RW')) {
      prefix = 'RWQ';
    }

    // Find highest existing sequence for this prefix + branchCode to avoid collisions after deletions
    const basePrefix = `${prefix}-${branchCode}-`;
    const existing = await tx.quotation.findMany({
      where: {
        quoteNumber: { startsWith: basePrefix },
      },
      select: { quoteNumber: true },
    });

    let maxSeq = 0;
    for (const q of existing) {
      const suffix = q.quoteNumber.slice(basePrefix.length);
      const parsed = parseInt(suffix, 10);
      if (Number.isFinite(parsed) && parsed > maxSeq) {
        maxSeq = parsed;
      }
    }

    const sequence = String(maxSeq + 1).padStart(5, '0');
    return `${basePrefix}${sequence}`;
  }

  private formatRoleLabel(role?: string | null): string {
    switch (role) {
      case 'SALES_EXEC':
        return 'Sales Rep';
      case 'TELE_CALLER':
        return 'CRE';
      case 'BRANCH_MANAGER':
        return 'Branch Manager';
      case 'SUPER_ADMIN':
      case 'OWNER':
        return 'Admin';
      default:
        return 'Staff';
    }
  }

  async create(dto: CreateQuotationDto, prismaTx?: any, actorUserId?: string) {
    const runInTx = async (tx: any) => {
      const prevQuote = await tx.quotation.findFirst({
        where: { enquiryId: dto.enquiryId },
        orderBy: { createdAt: 'desc' },
        include: {
          accessories: { include: { accessory: true } },
        },
      });

      const calc = await this.calculate(dto);
      const quoteNumber = await this.generateQuoteNumber(
        calc.vehicle.quotePrefix,
        calc.branch.code,
        tx,
      );

      const quotation = await tx.quotation.create({
        data: {
          quoteNumber,
          enquiryId: dto.enquiryId,
          branchId: dto.branchId,
          vehicleId: dto.vehicleId,
          colourName: dto.colourName,
          exShowroom: calc.exShowroom,
          roadTax: calc.roadTax,
          insurance: calc.insurance,
          grandTotal: calc.grandTotal,
          pdfR2Key: `quotes/${quoteNumber}.pdf`,
          items: {
            create: calc.items.map((it) => ({
              vehicleId: dto.vehicleId,
              label: it.label,
              amount: it.amount,
            })),
          },
          accessories: {
            create: calc.accessories.map((acc) => ({
              accessoryId: acc.accessoryId,
              amount: acc.amount,
            })),
          },
        },
        include: {
          items: true,
          accessories: {
            include: { accessory: true },
          },
          vehicle: {
            include: { modelGroup: true },
          },
          branch: true,
          enquiry: {
            include: { customer: true },
          },
        },
      });

      // Record price change audit log (for sales reps & managers revisiting the enquiry)
      try {
        const actor = actorUserId
          ? await tx.user.findUnique({
              where: { id: actorUserId },
              select: { id: true, name: true, role: true },
            })
          : null;
        const actorName = actor?.name || 'System';
        const actorRole = this.formatRoleLabel(actor?.role);
        const actorLabel = `${actorName} (${actorRole})`;
        const fmt = (n: number) => `₹${Math.round(n).toLocaleString('en-IN')}`;
        const changes: Array<{
          label: string;
          oldPrice: number | null;
          newPrice: number | null;
          summary: string;
        }> = [];

        if (prevQuote) {
          const oldRto = Number(prevQuote.roadTax || 0);
          const newRto = Number(quotation.roadTax || 0);
          if (Math.round(oldRto) !== Math.round(newRto)) {
            changes.push({
              label: 'RTO Registration',
              oldPrice: oldRto,
              newPrice: newRto,
              summary: `${actorLabel} changed RTO Registration price from ${fmt(oldRto)} to ${fmt(newRto)}`,
            });
          }

          const oldEx = Number(prevQuote.exShowroom || 0);
          const newEx = Number(quotation.exShowroom || 0);
          if (Math.round(oldEx) !== Math.round(newEx)) {
            changes.push({
              label: 'Ex-Showroom',
              oldPrice: oldEx,
              newPrice: newEx,
              summary: `${actorLabel} changed Ex-Showroom price from ${fmt(oldEx)} to ${fmt(newEx)}`,
            });
          }

          const prevAccMap = new Map<string, any>();
          for (const pa of prevQuote.accessories || []) {
            prevAccMap.set(pa.accessoryId, pa);
          }
          const newAccMap = new Map<string, any>();
          for (const na of quotation.accessories || []) {
            newAccMap.set(na.accessoryId, na);
          }

          for (const [accId, na] of newAccMap.entries()) {
            const accName = na.accessory?.name || 'Accessory';
            const newAmt = Number(na.amount || 0);
            const pa = prevAccMap.get(accId);
            if (pa) {
              const oldAmt = Number(pa.amount || 0);
              if (Math.round(oldAmt) !== Math.round(newAmt)) {
                changes.push({
                  label: accName,
                  oldPrice: oldAmt,
                  newPrice: newAmt,
                  summary: `${actorLabel} changed ${accName} price from ${fmt(oldAmt)} to ${fmt(newAmt)}`,
                });
              }
            } else {
              changes.push({
                label: accName,
                oldPrice: null,
                newPrice: newAmt,
                summary: `${actorLabel} added ${accName} at ${fmt(newAmt)}`,
              });
            }
          }

          for (const [accId, pa] of prevAccMap.entries()) {
            if (!newAccMap.has(accId)) {
              const accName = pa.accessory?.name || 'Accessory';
              const oldAmt = Number(pa.amount || 0);
              changes.push({
                label: accName,
                oldPrice: oldAmt,
                newPrice: null,
                summary: `${actorLabel} removed ${accName} (was ${fmt(oldAmt)})`,
              });
            }
          }

          const oldGt = Number(prevQuote.grandTotal || 0);
          const newGt = Number(quotation.grandTotal || 0);
          if (Math.round(oldGt) !== Math.round(newGt)) {
            changes.push({
              label: 'Grand Total',
              oldPrice: oldGt,
              newPrice: newGt,
              summary: `${actorLabel} changed Grand Total from ${fmt(oldGt)} to ${fmt(newGt)}`,
            });
          }
        } else {
          // On initial creation, log any overridden accessory prices vs default master price
          for (const na of quotation.accessories || []) {
            const accName = na.accessory?.name || 'Accessory';
            const defAmt = Number(na.accessory?.defaultPrice || 0);
            const newAmt = Number(na.amount || 0);
            if (defAmt > 0 && Math.round(defAmt) !== Math.round(newAmt)) {
              changes.push({
                label: accName,
                oldPrice: defAmt,
                newPrice: newAmt,
                summary: `${actorLabel} changed ${accName} price from ${fmt(defAmt)} to ${fmt(newAmt)}`,
              });
            }
          }
        }

        if (changes.length > 0) {
          await tx.auditLog.create({
            data: {
              userId: actorUserId || null,
              action: 'PRICE_CHANGE',
              entity: 'Enquiry',
              entityId: dto.enquiryId,
              metadata: {
                actorName,
                actorRole,
                quoteNumber: quotation.quoteNumber,
                changes,
              },
            },
          });
        }
      } catch {
        // Non-blocking audit log
      }

      return quotation;
    };

    if (prismaTx) {
      return runInTx(prismaTx);
    } else {
      return this.prisma.$transaction(runInTx);
    }
  }

  async findAll(branchId?: string) {
    return this.prisma.quotation.findMany({
      where: branchId ? { branchId } : undefined,
      include: {
        vehicle: true,
        branch: true,
        enquiry: {
          include: { customer: true },
        },
      },
      orderBy: { createdAt: 'desc' },
      take: 100,
    });
  }

  async findOne(idOrQuoteNumber: string) {
    const quote = await this.prisma.quotation.findFirst({
      where: {
        OR: [
          { id: idOrQuoteNumber },
          { quoteNumber: idOrQuoteNumber },
        ],
      },
      include: {
        items: true,
        accessories: {
          include: { accessory: true },
        },
        vehicle: {
          include: { modelGroup: true },
        },
        branch: true,
        enquiry: {
          include: {
            customer: true,
            createdBy: { select: { id: true, name: true, mobile: true } },
          },
        },
      },
    });
    if (!quote) {
      throw new NotFoundException(`Quotation ${idOrQuoteNumber} not found`);
    }
    return quote;
  }

  async generatePrintableHtml(idOrQuoteNumber: string): Promise<string> {
    const quote = await this.findOne(idOrQuoteNumber);
    const reconciliation = reconcileQuotationTotals(quote);
    if (!reconciliation.reconciled) {
      throw new BadRequestException(
        `Quotation totals do not reconcile (computed ${reconciliation.computedTotal}, stored ${reconciliation.storedTotal}).`,
      );
    }
    const settings = await this.prisma.companySettings.findFirst();
    return renderCanonicalQuotationHtml(quote, settings, { mode: 'print' });
  }

  getSignedPrintParams(idOrQuoteNumber: string): { expires: number; token: string } {
    const expires = Date.now() + 24 * 60 * 60 * 1000; // 24 hours
    const token = signPrintToken(idOrQuoteNumber, expires);
    return { expires, token };
  }
}

