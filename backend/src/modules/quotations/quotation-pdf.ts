// eslint-disable-next-line @typescript-eslint/no-var-requires
const PDFDocument = require('pdfkit');

const HONDA_LOGO_URL =
  'https://edge.sitecorecloud.io/hondamotorc388f-hmsi8ece-prodb777-e813/media/Project/HONDA2WI/logo/honda-new-redwing-logo.png';

let cachedLogoBuffer: Buffer | null = null;

async function fetchImageBuffer(url: string): Promise<Buffer | null> {
  try {
    const res = await fetch(url);
    if (!res.ok) return null;
    const arr = await res.arrayBuffer();
    return Buffer.from(arr);
  } catch {
    return null;
  }
}

async function getHondaLogoBuffer(): Promise<Buffer | null> {
  if (cachedLogoBuffer) return cachedLogoBuffer;
  cachedLogoBuffer = await fetchImageBuffer(HONDA_LOGO_URL);
  return cachedLogoBuffer;
}

async function getQrBuffer(settings: any): Promise<Buffer | null> {
  const rawQr = (settings?.upiQrUrl || '').trim();
  if (rawQr.startsWith('data:image/')) {
    const idx = rawQr.indexOf('base64,');
    if (idx !== -1) {
      return Buffer.from(rawQr.slice(idx + 7), 'base64');
    }
  }
  if (rawQr.startsWith('http://') || rawQr.startsWith('https://')) {
    const buf = await fetchImageBuffer(rawQr);
    if (buf) return buf;
  }
  if (settings?.upiId) {
    const upiUri = `upi://pay?pa=${encodeURIComponent(settings.upiId)}&pn=${encodeURIComponent(
      settings?.companyName || 'Yash Honda',
    )}&cu=INR`;
    const qrUrl = `https://api.qrserver.com/v1/create-qr-code/?size=180x180&data=${encodeURIComponent(upiUri)}`;
    return fetchImageBuffer(qrUrl);
  }
  return null;
}

function fmtINR(amount: unknown): string {
  const num = Math.round(Number((amount as any)?.toString?.() ?? amount) || 0);
  return 'Rs. ' + num.toLocaleString('en-IN');
}

export async function generateQuotationPdfBuffer(
  quotation: any,
  enquiry: any,
  settings: any,
): Promise<Buffer> {
  const [logoBuf, qrBuf] = await Promise.all([
    getHondaLogoBuffer(),
    getQrBuffer(settings),
  ]);

  return new Promise((resolve, reject) => {
    const doc = new PDFDocument({ size: 'A4', margin: 40 });
    const chunks: Buffer[] = [];
    doc.on('data', (chunk: Buffer) => chunks.push(chunk));
    doc.on('end', () => resolve(Buffer.concat(chunks)));
    doc.on('error', reject);

    const red = '#CC0000';
    const companyName = settings?.companyName || 'Yash Honda';
    const branchName = quotation?.branch?.name || enquiry?.branch?.name || 'Pune';
    const branchAddress =
      quotation?.branch?.address || settings?.address || 'Pune, Maharashtra';
    const quoteDate = new Date(quotation?.createdAt || Date.now()).toLocaleDateString('en-IN', {
      day: '2-digit',
      month: 'short',
      year: 'numeric',
    });

    // Clean Red & White Header
    doc.roundedRect(40, 36, 515, 84, 8).fillAndStroke('#FFFFFF', '#E2E8F0');
    doc.rect(40, 117, 515, 3).fill(red);

    if (logoBuf) {
      try {
        doc.image(logoBuf, 54, 52, { height: 34 });
      } catch {
        // Ignore if image decode fails
      }
    }

    const textLeft = logoBuf ? 114 : 56;
    doc.fillColor(red).fontSize(20).font('Helvetica-Bold').text(companyName, textLeft, 48);
    doc
      .fillColor(red)
      .fontSize(9.5)
      .font('Helvetica-Bold')
      .text('Authorised Honda Dealer', textLeft, 72);
    doc
      .fillColor('#475569')
      .fontSize(8.5)
      .font('Helvetica')
      .text(`Branch: ${branchName} · ${branchAddress}`, textLeft, 88, {
        width: 310,
      });

    doc
      .fillColor('#334155')
      .fontSize(9)
      .font('Helvetica-Bold')
      .text(`Quote No: ${quotation?.quoteNumber || 'DRAFT'}`, 380, 48, { width: 160, align: 'right' })
      .font('Helvetica')
      .text(`Date: ${quoteDate}`, 380, 64, { width: 160, align: 'right' })
      .text(`GSTIN: ${settings?.gstNumber || 'Not configured'}`, 380, 80, { width: 160, align: 'right' });

    // Customer & Vehicle Details
    let y = 140;
    const customer = enquiry?.customer || {};
    const cleanVehicleName = (quotation?.vehicle?.name || 'Honda Two-Wheeler')
      .replace(/\s*\((BigWing|RedWing)\)/gi, '')
      .trim();

    doc.roundedRect(40, y, 250, 74, 6).fillAndStroke('#F8FAFC', '#E2E8F0');
    doc
      .fillColor('#64748B')
      .fontSize(8)
      .font('Helvetica-Bold')
      .text('CUSTOMER DETAILS', 52, y + 10);
    doc
      .fillColor('#0F172A')
      .fontSize(11)
      .font('Helvetica-Bold')
      .text(customer.name || 'Valued Customer', 52, y + 24, { width: 226 });
    doc
      .fillColor('#334155')
      .fontSize(9)
      .font('Helvetica')
      .text(`Mobile: ${customer.mobile ? `+91 ${customer.mobile}` : '-'}`, 52, y + 40, { width: 226 })
      .text(customer.email ? `Email: ${customer.email}` : '', 52, y + 54, { width: 226 });

    doc.roundedRect(305, y, 250, 74, 6).fillAndStroke('#F8FAFC', '#E2E8F0');
    doc
      .fillColor('#64748B')
      .fontSize(8)
      .font('Helvetica-Bold')
      .text('VEHICLE DETAILS', 317, y + 10);
    doc
      .fillColor('#0F172A')
      .fontSize(11)
      .font('Helvetica-Bold')
      .text(cleanVehicleName, 317, y + 24, { width: 226 });
    doc
      .fillColor('#334155')
      .fontSize(9)
      .font('Helvetica')
      .text(`Colour: ${quotation?.colourName || 'Standard'}`, 317, y + 40, { width: 226 })
      .text(`Payment Mode: ${enquiry?.purchaseMode || 'Cash'}`, 317, y + 54, { width: 226 });

    y += 94;

    // Price Breakdown Table Header
    doc.rect(40, y, 515, 24).fill('#F1F5F9');
    doc
      .fillColor('#0F172A')
      .fontSize(9)
      .font('Helvetica-Bold')
      .text('Price Breakdown', 50, y + 7)
      .text('Amount', 420, y + 7, { width: 125, align: 'right' });
    y += 30;

    const addLine = (label: string, amount: unknown) => {
      doc.fillColor('#334155').fontSize(9.5).font('Helvetica').text(label, 50, y);
      doc
        .fillColor('#0F172A')
        .font('Helvetica-Bold')
        .text(fmtINR(amount), 420, y, { width: 125, align: 'right' });
      y += 20;
      doc
        .moveTo(40, y - 5)
        .lineTo(555, y - 5)
        .lineWidth(0.5)
        .strokeColor('#E2E8F0')
        .stroke();
    };

    const items: any[] = Array.isArray(quotation?.items) ? quotation.items : [];
    if (items.length > 0) {
      for (const it of items) {
        addLine(it.label || 'Vehicle Charge', it.amount);
      }
    } else {
      addLine('Ex-Showroom Price', quotation?.exShowroom || 0);
      addLine('RTO Registration & Road Tax', quotation?.roadTax || 0);
      addLine('Comprehensive Insurance', quotation?.insurance || 0);
    }

    const accessories: any[] = Array.isArray(quotation?.accessories)
      ? quotation.accessories
      : [];
    for (const acc of accessories) {
      addLine(acc.accessory?.name || 'Accessory', acc.amount);
    }

    y += 8;
    doc.roundedRect(40, y, 515, 30, 6).fillAndStroke('#FEF2F2', '#FECACA');
    doc
      .fillColor('#991B1B')
      .fontSize(12)
      .font('Helvetica-Bold')
      .text('Grand Total (On-Road)', 52, y + 9);
    doc
      .fillColor(red)
      .fontSize(13)
      .font('Helvetica-Bold')
      .text(fmtINR(quotation?.grandTotal || 0), 400, y + 8, {
        width: 143,
        align: 'right',
      });

    y += 50;
    const isFinance = String(enquiry?.purchaseMode || '').toLowerCase() === 'finance';
    if (isFinance) {
      const gtNum = Number(quotation?.grandTotal || 0);
      const veh = quotation?.vehicle || {};
      const finVal = (raw: any, fb: number) => {
        const n = Number(raw);
        return Number.isFinite(n) && n > 0 ? n : fb;
      };
      doc.roundedRect(40, y, 515, 48, 6).fillAndStroke('#F8FAFC', '#E2E8F0');
      doc
        .fillColor('#1E293B')
        .fontSize(8)
        .font('Helvetica-Bold')
        .text('FINANCE OPTION', 52, y + 8);
      doc
        .fillColor('#0F172A')
        .fontSize(9)
        .font('Helvetica')
        .text(
          `Down Payment: ${fmtINR(finVal(veh?.financeDownpayment, Math.round(gtNum * 0.2)))}   |   EMI 24m: ${fmtINR(finVal(veh?.financeEmi24, Math.round((gtNum * 0.8 * 1.12) / 24)))}   |   EMI 36m: ${fmtINR(finVal(veh?.financeEmi36, Math.round((gtNum * 0.8 * 1.18) / 36)))}   |   EMI 48m: ${fmtINR(finVal(veh?.financeEmi48, Math.round((gtNum * 0.8 * 1.24) / 48)))}`,
          52,
          y + 24,
          { width: 490 },
        );
      y += 58;
    }

    const hasExchange =
      (enquiry?.exchange && String(enquiry.exchange).toLowerCase() !== 'no') ||
      Boolean(enquiry?.exchangeModel) ||
      enquiry?.exchangeExpectedPrice != null ||
      enquiry?.exchangeOfferedPrice != null;

    if (hasExchange) {
      doc.roundedRect(40, y, 515, 56, 6).fillAndStroke('#FFFBEB', '#FDE68A');
      doc
        .fillColor('#92400E')
        .fontSize(8)
        .font('Helvetica-Bold')
        .text('VEHICLE EXCHANGE DETAILS', 52, y + 10);
      doc
        .fillColor('#0F172A')
        .fontSize(9)
        .font('Helvetica')
        .text(
          `Model: ${enquiry?.exchangeModel || '-'}   |   Year: ${enquiry?.exchangeYear || '-'}   |   Kms: ${enquiry?.exchangeKms || '-'}   |   Owners: ${enquiry?.exchangeOwners || '-'}`,
          52,
          y + 24,
          { width: 490 },
        )
        .text(
          `Expected Price: ${enquiry?.exchangeExpectedPrice != null ? fmtINR(enquiry.exchangeExpectedPrice) : '-'}   |   Offered Price: ${enquiry?.exchangeOfferedPrice != null ? fmtINR(enquiry.exchangeOfferedPrice) : '-'}`,
          52,
          y + 38,
          { width: 490 },
        );
      y += 68;
    }

    if (settings?.bankName || settings?.upiId) {
      doc.roundedRect(40, y, 515, 96, 6).fillAndStroke('#F8FAFC', '#E2E8F0');
      doc
        .fillColor('#64748B')
        .fontSize(8)
        .font('Helvetica-Bold')
        .text('PAYMENT DETAILS', 52, y + 10);
      doc
        .fillColor('#0F172A')
        .fontSize(9)
        .font('Helvetica')
        .text(`Bank: ${settings?.bankName || '-'}`, 52, y + 26)
        .text(`Account No: ${settings?.accountNumber || '-'}`, 52, y + 42)
        .text(`IFSC Code: ${settings?.ifsc || '-'}`, 52, y + 58)
        .text(`UPI ID: ${settings?.upiId || '-'}`, 52, y + 74);

      if (qrBuf) {
        try {
          doc.image(qrBuf, 464, y + 12, { width: 72, height: 72 });
        } catch {
          // Ignore invalid QR image bytes
        }
      }
      y += 108;
    }

    doc
      .fillColor('#94A3B8')
      .fontSize(7.5)
      .font('Helvetica')
      .text(
        'Prices indicative and subject to change. Insurance as applicable. Delivery subject to availability. Exchange value declared by customer and recorded for reference only. E&OE.',
        40,
        y,
        { width: 515 },
      );

    doc.end();
  });
}
