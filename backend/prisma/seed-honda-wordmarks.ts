import { PrismaClient } from '@prisma/client';
// eslint-disable-next-line @typescript-eslint/no-var-requires
const sharp = require('sharp');

function escXml(s: string): string {
  return s
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

const DEFS = `
  <defs>
    <linearGradient id="obsidian" x1="0%" y1="0%" x2="0%" y2="100%">
      <stop offset="0%" stop-color="#1E293B"/>
      <stop offset="55%" stop-color="#0F172A"/>
      <stop offset="100%" stop-color="#020617"/>
    </linearGradient>
    <linearGradient id="crimson" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#EF4444"/>
      <stop offset="50%" stop-color="#CC0000"/>
      <stop offset="100%" stop-color="#991B1B"/>
    </linearGradient>
    <linearGradient id="gold" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#F59E0B"/>
      <stop offset="50%" stop-color="#B45309"/>
      <stop offset="100%" stop-color="#78350F"/>
    </linearGradient>
  </defs>
`;

function buildWordmarkSvg(name: string): string {
  const n = name.trim();
  const lower = n.toLowerCase();

  // 1. ADV 160 — wide angular ADV + 160 matching ADV160 brochure
  if (lower.includes('adv')) {
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2400 190" width="2400" height="190">
      ${DEFS}
      <g transform="translate(90, 18) scale(1.12, 1)">
        <polygon points="58,0 112,0 132,110 92,110 85,78 46,78 34,110 0,110" fill="url(#obsidian)"/>
        <polygon points="62,28 50,58 80,58 76,28" fill="#FFFFFF"/>
        <path d="M150,0 L236,0 C268,0 282,20 274,55 C266,90 242,110 208,110 L128,110 Z" fill="url(#obsidian)"/>
        <path d="M180,26 L168,84 L208,84 C226,84 238,72 242,55 C246,38 238,26 220,26 Z" fill="#FFFFFF"/>
        <polygon points="292,0 336,0 350,74 398,0 442,0 364,110 318,110" fill="url(#obsidian)"/>
        <polygon points="10,66 430,44 432,52 8,74" fill="#FFFFFF"/>
        <text x="454" y="102" font-family="'Arial Black', 'Avenir Next', sans-serif" font-size="92" font-weight="900" letter-spacing="2" transform="skewX(-18) translate(32,0)" fill="url(#crimson)">160</text>
      </g>
      <polygon points="18,140 690,140 674,150 8,150" fill="url(#crimson)"/>
    </svg>`;
  }

  // 2. Shine series — Brochure white-filled black-outlined wide italic Shine + wide 100/125 + crimson DX
  if (lower.includes('shine')) {
    const suffix = n.replace(/shine/i, '').trim();
    const isDx = suffix.toUpperCase().includes('DX');
    const numPart = suffix.replace(/dx|limited edition/gi, '').trim();
    const extraPart = suffix.replace(numPart, '').trim();
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2400 190" width="2400" height="190">
      ${DEFS}
      <g transform="translate(90, 8) scale(1.22, 1) skewX(-16)">
        <text x="16" y="104" font-family="'Arial Black', 'Futura', sans-serif" font-size="94" font-weight="900" font-style="italic" fill="#FFFFFF" stroke="#0F172A" stroke-width="10" stroke-linejoin="round" paint-order="stroke fill">Shine</text>
        <text x="328" y="104" font-family="'Arial Black', 'Futura', sans-serif" font-size="82" font-weight="900" font-style="italic" fill="#FFFFFF" stroke="#0F172A" stroke-width="9" stroke-linejoin="round" paint-order="stroke fill">${escXml(numPart)}</text>
        ${extraPart ? `<text x="${342 + numPart.length * 52}" y="102" font-family="'Arial Black', 'Futura', sans-serif" font-size="${isDx ? 78 : 42}" font-weight="900" font-style="italic" fill="url(#crimson)">${escXml(extraPart.toUpperCase())}</text>` : ''}
      </g>
      <path d="M16 132 Q 260 116 620 132 L 602 143 Q 260 128 8 143 Z" fill="url(#crimson)"/>
    </svg>`;
  }

  // 3. Activa series — Brochure ultra-wide razor-slanted ACTIVA all-caps + suffix
  if (lower.includes('activa')) {
    const suffix = n.replace(/activa/i, '').trim().toUpperCase();
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2400 190" width="2400" height="190">
      ${DEFS}
      <g transform="translate(104, 8) scale(1.32, 0.92) skewX(-24)">
        <text x="0" y="114" font-family="'Arial Black', 'Avenir Next', sans-serif" font-size="92" font-weight="900" letter-spacing="3" fill="url(#obsidian)">ACTIVA</text>
        <text x="415" y="114" font-family="'Arial Black', 'Avenir Next', sans-serif" font-size="68" font-weight="900" letter-spacing="2" fill="url(#crimson)">${escXml(suffix)}</text>
      </g>
      <polygon points="18,130 560,130 546,138 8,138" fill="url(#obsidian)"/>
      <polygon points="568,130 680,130 666,138 554,138" fill="url(#crimson)"/>
    </svg>`;
  }

  // 4. Dio series — Brochure wide bold italic Dio + numerals / X-Edition
  if (lower.includes('dio')) {
    const suffix = n.replace(/dio/i, '').trim().toUpperCase();
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2400 190" width="2400" height="190">
      ${DEFS}
      <g transform="translate(104, 8) scale(1.24, 0.96) skewX(-20)">
        <text x="0" y="110" font-family="'Arial Black', 'Futura', sans-serif" font-size="102" font-weight="900" font-style="italic" letter-spacing="2" fill="url(#crimson)">Dio</text>
        <text x="210" y="110" font-family="'Arial Black', 'Avenir Next', sans-serif" font-size="76" font-weight="900" font-style="italic" letter-spacing="2" fill="url(#obsidian)">${escXml(suffix)}</text>
      </g>
      <polygon points="18,132 450,132 432,143 8,143" fill="url(#obsidian)"/>
    </svg>`;
  }

  // 5. SP 125 / SP 160 — Brochure split-horizontal futuristic SP + wide slanted numerals
  if (lower.startsWith('sp ') || lower === 'sp125' || lower === 'sp160') {
    const suffix = n.replace(/sp/i, '').trim();
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2400 190" width="2400" height="190">
      ${DEFS}
      <g transform="translate(104, 8) scale(1.28, 0.92) skewX(-24)">
        <text x="0" y="112" font-family="'Arial Black', 'Futura', sans-serif" font-size="104" font-weight="900" font-style="italic" letter-spacing="3" fill="url(#crimson)">SP</text>
        <text x="172" y="112" font-family="'Arial Black', 'Futura', sans-serif" font-size="96" font-weight="900" font-style="italic" letter-spacing="2" fill="url(#obsidian)">${escXml(suffix)}</text>
      </g>
      <!-- Signature SP horizontal speed slice -->
      <rect x="0" y="62" width="380" height="6" fill="#FFFFFF"/>
      <polygon points="18,134 450,134 436,144 8,144" fill="url(#crimson)"/>
    </svg>`;
  }

  // 6. Hornet series — Brochure ultra-wide sharp-slanted HORNET + model badge
  if (lower.includes('hornet')) {
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2400 190" width="2400" height="190">
      ${DEFS}
      <g transform="translate(96, 8) scale(1.18, 0.94) skewX(-20)">
        <text x="0" y="108" font-family="'Arial Black', 'Avenir Next', sans-serif" font-size="84" font-weight="900" letter-spacing="2" fill="url(#obsidian)">${escXml(n.toUpperCase())}</text>
      </g>
      <polygon points="18,132 580,132 560,143 8,143" fill="url(#crimson)"/>
    </svg>`;
  }

  // 7a. H'ness CB350 — Brochure metallic shield + CB350 + gold H'ness
  if (lower.includes('h\'ness')) {
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2400 190" width="2400" height="190">
      ${DEFS}
      <g transform="translate(90, 8) scale(1.14, 1)">
        <text x="0" y="96" font-family="'Georgia', 'Didot', serif" font-size="82" font-weight="900" font-style="italic" fill="url(#gold)">H'ness</text>
        <text x="295" y="96" font-family="'Arial Black', 'Futura', sans-serif" font-size="82" font-weight="900" letter-spacing="3" fill="url(#obsidian)">CB350</text>
      </g>
      <line x1="18" y1="126" x2="310" y2="126" stroke="url(#gold)" stroke-width="7" stroke-linecap="round"/>
      <line x1="324" y1="126" x2="540" y2="126" stroke="url(#obsidian)" stroke-width="7" stroke-linecap="round"/>
    </svg>`;
  }

  // 7b. CB350RS — Brochure wide geometric CB350 + heavy RS
  if (lower.includes('cb350rs')) {
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2400 190" width="2400" height="190">
      ${DEFS}
      <g transform="translate(90, 8) scale(1.2, 0.96)">
        <text x="0" y="106" font-family="'Arial Black', 'Futura', sans-serif" font-size="88" font-weight="900" letter-spacing="3" fill="url(#obsidian)">CB350</text>
        <text x="370" y="106" font-family="'Arial Black', 'Futura', sans-serif" font-size="92" font-weight="900" font-style="italic" letter-spacing="2" fill="url(#crimson)">RS</text>
      </g>
      <polygon points="18,130 560,130 546,140 8,140" fill="url(#crimson)"/>
    </svg>`;
  }

  // 7c. CB350 / CB350C / CB500 — Brochure stadium pill emblem with horizontal bars
  if (lower.includes('cb350') || lower.includes('cb500')) {
    const label = n.replace(/\s*\(2026\)|\s*2026/gi, '').trim().toUpperCase();
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2400 190" width="2400" height="190">
      ${DEFS}
      <rect x="16" y="42" width="52" height="10" fill="url(#obsidian)"/>
      <rect x="16" y="64" width="52" height="10" fill="url(#obsidian)"/>
      <rect x="16" y="86" width="52" height="10" fill="url(#obsidian)"/>
      <g transform="translate(84, 0) scale(1.18, 0.96)">
        <text x="0" y="104" font-family="'Arial Black', 'Futura', sans-serif" font-size="86" font-weight="900" letter-spacing="3" fill="url(#obsidian)">${escXml(label)}</text>
      </g>
      <line x1="18" y1="130" x2="480" y2="130" stroke="url(#gold)" stroke-width="6" stroke-linecap="round"/>
    </svg>`;
  }

  // 8. Rebel 300 / Rebel 500 — Brochure ultra-wide lowercase geometric `rebel`
  if (lower.includes('rebel')) {
    const suffix = n.replace(/rebel/i, '').trim().toUpperCase();
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2400 190" width="2400" height="190">
      ${DEFS}
      <g transform="translate(90, 8) scale(1.3, 0.94)">
        <text x="0" y="104" font-family="'Futura', 'Arial Black', sans-serif" font-size="94" font-weight="900" letter-spacing="5" fill="url(#obsidian)">rebel</text>
        <text x="340" y="104" font-family="'Arial Black', 'Futura', sans-serif" font-size="64" font-weight="900" letter-spacing="2" fill="url(#crimson)">${escXml(suffix)}</text>
      </g>
      <rect x="18" y="128" width="460" height="7" fill="url(#crimson)"/>
    </svg>`;
  }

  // 9. Gold Wing Tour — Brochure wide-tracked metallic GOLDWING + gold bar
  if (lower.includes('gold wing')) {
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2400 190" width="2400" height="190">
      ${DEFS}
      <g transform="translate(90, 8) scale(1.18, 0.96)">
        <text x="0" y="104" font-family="'Copperplate', 'Futura', sans-serif" font-size="82" font-weight="800" letter-spacing="6" fill="url(#obsidian)">GOLD WING TOUR</text>
      </g>
      <line x1="18" y1="128" x2="640" y2="128" stroke="url(#gold)" stroke-width="7" stroke-linecap="round"/>
    </svg>`;
  }

  // 10. CBR1000RR-R Fireblade SP — Brochure wide slanted CBR + FIREBLADE
  if (lower.includes('cbr')) {
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2400 190" width="2400" height="190">
      ${DEFS}
      <g transform="translate(96, 8) scale(1.22, 0.94) skewX(-20)">
        <text x="0" y="106" font-family="'Arial Black', 'Futura', sans-serif" font-size="94" font-weight="900" font-style="italic" letter-spacing="2" fill="url(#obsidian)">CBR</text>
        <text x="242" y="106" font-family="'Arial Black', 'Futura', sans-serif" font-size="68" font-weight="900" font-style="italic" letter-spacing="2" fill="url(#crimson)">1000RR-R FIREBLADE SP</text>
      </g>
      <polygon points="18,130 680,130 662,140 8,140" fill="url(#crimson)"/>
    </svg>`;
  }

  // 11. NX200 / NX500 — Brochure giant geometric NX + numerals
  if (lower.includes('nx')) {
    const suffix = n.replace(/nx/i, '').trim().toUpperCase();
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2400 190" width="2400" height="190">
      ${DEFS}
      <g transform="translate(90, 8) scale(1.26, 0.96)">
        <text x="0" y="108" font-family="'Arial Black', 'Futura', sans-serif" font-size="104" font-weight="900" letter-spacing="2" fill="url(#obsidian)">NX</text>
        <text x="196" y="108" font-family="'Arial Black', 'Futura', sans-serif" font-size="78" font-weight="900" letter-spacing="2" fill="url(#crimson)">${escXml(suffix)}</text>
      </g>
      <polygon points="18,132 360,132 346,142 8,142" fill="url(#obsidian)"/>
    </svg>`;
  }

  // 12. XR300L / XR300 Rally — Brochure wide slanted XR + 300L / 300 RALLY
  if (lower.includes('xr')) {
    const suffix = n.replace(/xr/i, '').trim().toUpperCase();
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2400 190" width="2400" height="190">
      ${DEFS}
      <g transform="translate(96, 8) scale(1.28, 0.92) skewX(-22)">
        <text x="0" y="108" font-family="'Arial Black', 'Futura', sans-serif" font-size="98" font-weight="900" font-style="italic" letter-spacing="2" fill="url(#obsidian)">XR</text>
        <text x="182" y="108" font-family="'Arial Black', 'Futura', sans-serif" font-size="82" font-weight="900" font-style="italic" letter-spacing="2" fill="url(#crimson)">${escXml(suffix)}</text>
      </g>
      <polygon points="18,132 520,132 506,140 8,140" fill="url(#crimson)"/>
    </svg>`;
  }

  // 13. XL750 Transalp — Brochure wide slanted TRANSALP
  if (lower.includes('transalp') || lower.includes('xl750')) {
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2400 190" width="2400" height="190">
      ${DEFS}
      <g transform="translate(96, 8) scale(1.2, 0.94) skewX(-18)">
        <text x="0" y="106" font-family="'Arial Black', 'Futura', sans-serif" font-size="84" font-weight="900" font-style="italic" letter-spacing="2" fill="url(#obsidian)">XL750 TRANSALP</text>
      </g>
      <polygon points="18,130 620,130 604,140 8,140" fill="url(#crimson)"/>
    </svg>`;
  }

  // 14. Unicorn — Brochure wide-tracked outlined/bold UNICORN
  if (lower.includes('unicorn')) {
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2400 190" width="2400" height="190">
      ${DEFS}
      <g transform="translate(96, 8) scale(1.28, 0.94) skewX(-18)">
        <text x="0" y="108" font-family="'Arial Black', 'Futura', sans-serif" font-size="92" font-weight="900" font-style="italic" letter-spacing="4" fill="#FFFFFF" stroke="#0F172A" stroke-width="9" stroke-linejoin="round" paint-order="stroke fill">UNICORN</text>
      </g>
      <polygon points="18,132 560,132 544,142 8,142" fill="url(#crimson)"/>
    </svg>`;
  }

  // 15. Livo / CB300R / fallback — wide sleek italic
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2400 190" width="2400" height="190">
    ${DEFS}
    <g transform="translate(96, 8) scale(1.22, 0.96) skewX(-16)">
      <text x="0" y="108" font-family="'Arial Black', 'Futura', sans-serif" font-size="92" font-weight="900" font-style="italic" letter-spacing="2" fill="url(#obsidian)">${escXml(n)}</text>
    </g>
    <rect x="18" y="130" width="240" height="7" rx="3.5" fill="url(#crimson)"/>
  </svg>`;
}

async function main() {
  const prisma = new PrismaClient();
  try {
    const vehicles = await prisma.vehicle.findMany({
      where: { status: 'Active' },
      orderBy: { name: 'asc' },
    });

    let updated = 0;
    for (const v of vehicles) {
      const svg = buildWordmarkSvg(v.name);
      const trimmed = await sharp(Buffer.from(svg, 'utf8'))
        .trim({ threshold: 5 })
        .toBuffer();

      const webp = await sharp(trimmed)
        .resize({
          width: 760,
          height: 130,
          fit: 'inside',
          withoutEnlargement: false,
        })
        .webp({ quality: 94 })
        .toBuffer();

      const dataUri = `data:image/webp;base64,${webp.toString('base64')}`;
      await prisma.vehicle.update({
        where: { id: v.id },
        data: { wordmarkImageUrl: dataUri },
      });
      updated++;
    }
    console.log({ wordmarksGenerated: updated });
  } finally {
    await prisma.$disconnect();
  }
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
