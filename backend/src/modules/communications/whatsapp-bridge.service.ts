import {
  Injectable,
  Logger,
  OnModuleDestroy,
  OnModuleInit,
  UnauthorizedException,
} from '@nestjs/common';
import { PrismaService } from '../../prisma/prisma.service';
import crypto from 'crypto';
import pino from 'pino';
import * as QRCode from 'qrcode';

const dynamicImport = new Function('specifier', 'return import(specifier)') as (
  specifier: string,
) => Promise<any>;

@Injectable()
export class WhatsAppBridgeService implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(WhatsAppBridgeService.name);
  private readonly sessionKey = process.env.WHATSAPP_SESSION_KEY || 'default';
  private readonly defaultCountryCode =
    process.env.DEFAULT_COUNTRY_CODE || '91';

  // Embedded Baileys runtime state
  private sock: any = null;
  private connectionState: 'DISCONNECTED' | 'CONNECTING' | 'QR_READY' | 'WORKING' =
    'DISCONNECTED';
  private currentQrDataUrl: string | null = null;
  private connectedPhone: string | null = null;
  private lastError: string | null = null;
  private connectingPromise: Promise<void> | null = null;
  private reconnectTimer: NodeJS.Timeout | null = null;
  private syncTimer: NodeJS.Timeout | null = null;
  private shuttingDown = false;
  private sentTodayCount = 0;
  private sentDateKey = '';

  constructor(private prisma: PrismaService) {}

  async onModuleInit() {
    if (this.hasExternalBridge()) return;
    // Auto-restore only if a previously linked session exists in PostgreSQL
    try {
      const existing = await this.prisma.whatsAppBridgeSession.findUnique({
        where: { sessionKey: this.sessionKey },
      });
      const files = (existing?.authFiles as Record<string, any>) || {};
      if (files && files['creds.json']) {
        this.logger.log(
          'Found saved WhatsApp Web session in PostgreSQL — restoring connection...',
        );
        this.startEmbeddedSession().catch((err) =>
          this.logger.warn(`Auto-restore notice: ${err.message}`),
        );
      }
    } catch (err: any) {
      this.logger.warn(`Could not check saved WhatsApp session: ${err.message}`);
    }
  }

  async onModuleDestroy() {
    this.shuttingDown = true;
    if (this.reconnectTimer) clearTimeout(this.reconnectTimer);
    if (this.syncTimer) clearTimeout(this.syncTimer);
    try {
      this.sock?.end?.(undefined);
    } catch {}
    this.sock = null;
  }

  private hasExternalBridge(): boolean {
    return Boolean(
      String(
        process.env.WA_BRIDGE_URL || process.env.WHATSAPP_BRIDGE_URL || '',
      ).trim(),
    );
  }

  getBridgeConfig() {
    const url = String(
      process.env.WA_BRIDGE_URL || process.env.WHATSAPP_BRIDGE_URL || '',
    )
      .trim()
      .replace(/\/+$/, '');
    const secret = String(process.env.WHATSAPP_BRIDGE_SECRET || '').trim();
    return {
      // Embedded Baileys is always available even without WA_BRIDGE_URL
      configured: true,
      mode: url ? 'external' : 'embedded',
      url,
      secret,
    };
  }

  verifyBridgeSecret(authHeader?: string, secretHeader?: string): boolean {
    const { secret } = this.getBridgeConfig();
    if (!secret) {
      return process.env.NODE_ENV !== 'production';
    }
    const bearer = String(authHeader || '').replace(/^Bearer\s+/i, '').trim();
    const headerSec = String(secretHeader || '').trim();
    const candidate = bearer || headerSec;
    if (!candidate) return false;
    const a = Buffer.from(candidate);
    const b = Buffer.from(secret);
    return a.length === b.length && crypto.timingSafeEqual(a, b);
  }

  async callBridge(
    path: string,
    init: RequestInit & { timeoutMs?: number } = {},
  ) {
    const cfg = this.getBridgeConfig();
    if (!cfg.url) {
      throw new Error('WA_BRIDGE_URL is not configured.');
    }
    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
      ...(init.headers as Record<string, string> | undefined),
    };
    if (cfg.secret) {
      headers['Authorization'] = `Bearer ${cfg.secret}`;
      headers['x-whatsapp-bridge-secret'] = cfg.secret;
    }

    const res = await fetch(`${cfg.url}${path}`, {
      ...init,
      headers,
      signal: AbortSignal.timeout(init.timeoutMs || 15000),
    });
    const text = await res.text();
    let json: any = {};
    try {
      json = text ? JSON.parse(text) : {};
    } catch {
      json = { raw: text };
    }
    if (!res.ok) {
      throw new Error(json?.error || json?.message || `Bridge HTTP ${res.status}`);
    }
    return json;
  }

  private resetDailyIfNeeded() {
    const today = new Date().toISOString().slice(0, 10);
    if (this.sentDateKey !== today) {
      this.sentDateKey = today;
      this.sentTodayCount = 0;
    }
  }

  private normalizePhoneToJid(
    phone: string,
  ): { jid: string; digits: string } | null {
    let digits = String(phone || '').replace(/\D/g, '');
    if (!digits) return null;
    if (digits.length === 10) {
      digits = `${this.defaultCountryCode}${digits}`;
    } else if (digits.length === 11 && digits.startsWith('0')) {
      digits = `${this.defaultCountryCode}${digits.slice(1)}`;
    }
    if (digits.length < 10) return null;
    return { jid: `${digits}@s.whatsapp.net`, digits };
  }

  /**
   * PostgreSQL-backed Baileys auth state stored in WhatsAppBridgeSession.authFiles
   */
  private async createPgAuthState(baileys: any) {
    const { initAuthCreds, BufferJSON, proto } = baileys;

    const row = await this.prisma.whatsAppBridgeSession.findUnique({
      where: { sessionKey: this.sessionKey },
    });
    const store: Record<string, string> = {
      ...((row?.authFiles as Record<string, string>) || {}),
    };

    const readData = (key: string) => {
      const raw = store[key];
      if (!raw) return null;
      try {
        return JSON.parse(raw, BufferJSON.reviver);
      } catch {
        return null;
      }
    };

    const writeData = (key: string, data: any) => {
      if (data === null || data === undefined) {
        delete store[key];
      } else {
        store[key] = JSON.stringify(data, BufferJSON.replacer);
      }
      this.schedulePgPersist(store);
    };

    const creds = readData('creds.json') || initAuthCreds();

    return {
      state: {
        creds,
        keys: {
          get: async (type: string, ids: string[]) => {
            const data: Record<string, any> = {};
            for (const id of ids) {
              let value = readData(`${type}-${id}.json`);
              if (type === 'app-state-sync-key' && value) {
                value = proto.Message.AppStateSyncKeyData.fromObject(value);
              }
              data[id] = value;
            }
            return data;
          },
          set: async (data: Record<string, Record<string, any>>) => {
            for (const category of Object.keys(data)) {
              for (const id of Object.keys(data[category])) {
                const value = data[category][id];
                const fileKey = `${category}-${id}.json`;
                writeData(fileKey, value || null);
              }
            }
          },
        },
      },
      saveCreds: async () => {
        writeData('creds.json', creds);
      },
    };
  }

  private schedulePgPersist(store: Record<string, string>) {
    if (this.syncTimer) clearTimeout(this.syncTimer);
    this.syncTimer = setTimeout(async () => {
      try {
        await this.prisma.whatsAppBridgeSession.upsert({
          where: { sessionKey: this.sessionKey },
          create: {
            sessionKey: this.sessionKey,
            authFiles: store,
            status: this.connectionState,
            connectedPhone: this.connectedPhone,
          },
          update: {
            authFiles: store,
            status: this.connectionState,
            connectedPhone: this.connectedPhone,
          },
        });
      } catch (err: any) {
        this.logger.warn(`Session persist error: ${err.message}`);
      }
    }, 800);
  }

  private async startEmbeddedSession(): Promise<void> {
    if (this.connectingPromise) return this.connectingPromise;
    if (this.connectionState === 'WORKING' && this.sock) return;

    this.connectingPromise = (async () => {
      try {
        this.connectionState = 'CONNECTING';
        this.lastError = null;
        if (this.reconnectTimer) {
          clearTimeout(this.reconnectTimer);
          this.reconnectTimer = null;
        }

        const baileys = await dynamicImport('@whiskeysockets/baileys');
        const makeWASocket =
          baileys.default?.default || baileys.default || baileys.makeWASocket;
        const {
          DisconnectReason,
          fetchLatestBaileysVersion,
          Browsers,
          makeCacheableSignalKeyStore,
        } = baileys;

        const { state, saveCreds } = await this.createPgAuthState(baileys);
        const waLogger = pino({ level: 'silent' });
        let version: [number, number, number] | undefined;
        try {
          const v = await Promise.race([
            fetchLatestBaileysVersion(),
            new Promise((_, reject) =>
              setTimeout(() => reject(new Error('version timeout')), 3000),
            ),
          ]);
          version = (v as any)?.version;
        } catch {}

        try {
          this.sock?.end?.(undefined);
        } catch {}

        const nextSock = makeWASocket({
          version,
          auth: {
            creds: state.creds,
            keys: makeCacheableSignalKeyStore
              ? makeCacheableSignalKeyStore(state.keys, waLogger)
              : state.keys,
          },
          logger: waLogger,
          browser: Browsers?.macOS
            ? Browsers.macOS('Yash Honda CRM')
            : ['Yash Honda CRM', 'Chrome', '1.0.0'],
          printQRInTerminal: false,
          syncFullHistory: false,
          markOnlineOnConnect: false,
          keepAliveIntervalMs: 25000,
          connectTimeoutMs: 60000,
          defaultQueryTimeoutMs: 60000,
        });

        this.sock = nextSock;

        nextSock.ev.on('creds.update', saveCreds);

        nextSock.ev.on('connection.update', async (update: any) => {
          const { connection, lastDisconnect, qr } = update;

          if (qr) {
            this.connectionState = 'QR_READY';
            this.connectedPhone = null;
            try {
              this.currentQrDataUrl = await QRCode.toDataURL(qr, {
                width: 280,
                margin: 2,
              });
            } catch {
              this.currentQrDataUrl = null;
            }
          }

          if (connection === 'open') {
            this.connectionState = 'WORKING';
            this.currentQrDataUrl = null;
            this.lastError = null;
            const userJid = nextSock?.user?.id || '';
            this.connectedPhone =
              (userJid.split(':')[0] || userJid.split('@')[0] || '').replace(
                /\D/g,
                '',
              ) || null;
            this.logger.log(
              `Embedded WhatsApp Web connected as +${this.connectedPhone || 'unknown'}`,
            );
            await this.prisma.whatsAppBridgeSession.upsert({
              where: { sessionKey: this.sessionKey },
              create: {
                sessionKey: this.sessionKey,
                status: 'WORKING',
                connectedPhone: this.connectedPhone,
              },
              update: {
                status: 'WORKING',
                connectedPhone: this.connectedPhone,
              },
            });
          }

          if (connection === 'close') {
            const statusCode =
              lastDisconnect?.error?.output?.statusCode ||
              lastDisconnect?.error?.statusCode;
            const loggedOut = statusCode === DisconnectReason?.loggedOut;

            this.connectionState = 'DISCONNECTED';
            this.currentQrDataUrl = null;
            this.sock = null;

            if (loggedOut) {
              this.connectedPhone = null;
              this.lastError = 'Device logged out from WhatsApp.';
              await this.prisma.whatsAppBridgeSession
                .upsert({
                  where: { sessionKey: this.sessionKey },
                  create: {
                    sessionKey: this.sessionKey,
                    authFiles: {},
                    status: 'DISCONNECTED',
                    connectedPhone: null,
                  },
                  update: {
                    authFiles: {},
                    status: 'DISCONNECTED',
                    connectedPhone: null,
                  },
                })
                .catch(() => {});
            } else if (!this.shuttingDown) {
              this.lastError =
                lastDisconnect?.error?.message || 'Connection closed';
              this.reconnectTimer = setTimeout(
                () => this.startEmbeddedSession().catch(() => {}),
                4000,
              );
            }
          }
        });

        // Vibe-style inbound message webhook handler
        nextSock.ev.on('messages.upsert', async (m: any) => {
          try {
            if (!m || m.type !== 'notify' || !Array.isArray(m.messages)) return;
            for (const msg of m.messages) {
              if (!msg?.message || msg.key?.fromMe) continue;
              const remoteJid = msg.key?.remoteJid || '';
              if (
                !remoteJid ||
                remoteJid.endsWith('@g.us') ||
                remoteJid === 'status@broadcast'
              ) {
                continue;
              }
              const text =
                msg.message.conversation ||
                msg.message.extendedTextMessage?.text ||
                msg.message.imageMessage?.caption ||
                msg.message.documentMessage?.caption ||
                '';
              const fromDigits = remoteJid
                .split('@')[0]
                .split(':')[0]
                .replace(/\D/g, '');
              const last10 =
                fromDigits.length > 10 ? fromDigits.slice(-10) : fromDigits;
              if (!last10) continue;

              const enquiry = await this.prisma.enquiry.findFirst({
                where: { customer: { mobile: { endsWith: last10 } } },
                orderBy: { createdAt: 'desc' },
              });
              if (enquiry) {
                await this.prisma.communication.create({
                  data: {
                    enquiryId: enquiry.id,
                    channel: 'whatsapp',
                    status: 'received',
                    payload: {
                      direction: 'inbound',
                      from: fromDigits,
                      senderName: msg.pushName || '',
                      text,
                      messageId: msg.key?.id || null,
                      receivedAt: new Date().toISOString(),
                    },
                  },
                });
              }
            }
          } catch (err: any) {
            this.logger.warn(`Inbound WA message log error: ${err.message}`);
          }
        });
      } catch (err: any) {
        this.connectionState = 'DISCONNECTED';
        this.lastError = err.message;
        this.logger.error(`Embedded WhatsApp startup error: ${err.message}`);
      } finally {
        this.connectingPromise = null;
      }
    })();

    return this.connectingPromise;
  }

  async getStatus() {
    const cfg = this.getBridgeConfig();
    if (cfg.mode === 'external') {
      try {
        const health = await this.callBridge('/health', {
          method: 'GET',
          timeoutMs: 8000,
        });
        return {
          ok: true,
          configured: true,
          mode: 'external',
          engine: health.engine || 'Baileys',
          sessionStatus: health.sessionStatus || health.status || 'DISCONNECTED',
          connected: Boolean(
            health.connected || health.sessionStatus === 'WORKING',
          ),
          phone: health.phone || null,
          qrAvailable: Boolean(health.qrAvailable),
          lastError: health.lastError || null,
          sentTodayCount: Number(health.sentTodayCount || 0),
          dailyMaxMessages: Number(health.dailyMaxMessages || 50),
        };
      } catch (err: any) {
        return {
          ok: false,
          configured: true,
          mode: 'external',
          sessionStatus: 'UNREACHABLE',
          connected: false,
          phone: null,
          qrAvailable: false,
          lastError: err.message,
        };
      }
    }

    this.resetDailyIfNeeded();
    return {
      ok: true,
      configured: true,
      mode: 'embedded',
      engine: 'Baileys (Embedded)',
      sessionStatus: this.connectionState,
      connected: this.connectionState === 'WORKING',
      phone: this.connectedPhone,
      qrAvailable: Boolean(this.currentQrDataUrl),
      lastError: this.lastError,
      sentTodayCount: this.sentTodayCount,
      dailyMaxMessages: 200,
    };
  }

  async getQr() {
    const cfg = this.getBridgeConfig();
    if (cfg.mode === 'external') {
      return this.callBridge('/session/qr', { method: 'GET', timeoutMs: 10000 });
    }

    if (
      this.connectionState === 'DISCONNECTED' &&
      !this.connectingPromise
    ) {
      this.startEmbeddedSession().catch((err) =>
        this.logger.warn(`startEmbeddedSession error: ${err.message}`),
      );
      // Give Baileys up to 4s to emit initial QR without blocking HTTP request
      for (let i = 0; i < 16; i++) {
        if (
          this.currentQrDataUrl ||
          (this.connectionState as string) === 'WORKING'
        ) {
          break;
        }
        await new Promise((r) => setTimeout(r, 250));
      }
    }

    return {
      ok: true,
      sessionStatus: this.connectionState,
      connected: this.connectionState === 'WORKING',
      phone: this.connectedPhone,
      qrCode: this.currentQrDataUrl,
      message:
        this.connectionState === 'WORKING'
          ? 'WhatsApp is already connected.'
          : this.currentQrDataUrl
            ? 'Scan QR code with WhatsApp → Linked Devices.'
            : 'Generating QR code, tap Refresh QR in a moment.',
    };
  }

  async startSession() {
    const cfg = this.getBridgeConfig();
    if (cfg.mode === 'external') {
      return this.callBridge('/session/start', {
        method: 'POST',
        body: JSON.stringify({}),
      });
    }
    if (this.connectionState === 'DISCONNECTED' && !this.connectingPromise) {
      this.startEmbeddedSession().catch((err) =>
        this.logger.warn(`startSession error: ${err.message}`),
      );
    }
    return {
      ok: true,
      sessionStatus: this.connectionState,
      connected: this.connectionState === 'WORKING',
    };
  }

  async logoutSession() {
    const cfg = this.getBridgeConfig();
    if (cfg.mode === 'external') {
      return this.callBridge('/session/logout', {
        method: 'POST',
        body: JSON.stringify({}),
      });
    }

    try {
      await this.sock?.logout?.();
    } catch {}
    try {
      this.sock?.end?.(undefined);
    } catch {}
    this.sock = null;
    this.connectionState = 'DISCONNECTED';
    this.connectedPhone = null;
    this.currentQrDataUrl = null;
    await this.prisma.whatsAppBridgeSession.upsert({
      where: { sessionKey: this.sessionKey },
      create: {
        sessionKey: this.sessionKey,
        authFiles: {},
        status: 'DISCONNECTED',
        connectedPhone: null,
      },
      update: {
        authFiles: {},
        status: 'DISCONNECTED',
        connectedPhone: null,
      },
    });
    return { ok: true, status: 'DISCONNECTED' };
  }

  async sendMessage(payload: {
    phone: string;
    text: string;
    name?: string;
    refId?: string;
    type?: string;
    documentBase64?: string;
    fileName?: string;
    mimetype?: string;
    includeFooter?: boolean;
  }) {
    const cfg = this.getBridgeConfig();
    if (cfg.mode === 'external') {
      return this.callBridge('/send-test', {
        method: 'POST',
        timeoutMs: 25000,
        body: JSON.stringify(payload),
      });
    }

    if (this.connectionState !== 'WORKING' || !this.sock) {
      throw new Error(
        'WhatsApp Web is not linked yet. Go to Admin Panel → Company Profile → Link WhatsApp (QR).',
      );
    }

    const normalized = this.normalizePhoneToJid(payload.phone);
    if (!normalized) {
      throw new Error('Invalid recipient mobile number.');
    }

    // Verify & resolve exact WhatsApp JID before dispatching
    let targetJid = normalized.jid;
    try {
      const waLookup = await this.sock.onWhatsApp?.(normalized.digits);
      if (Array.isArray(waLookup) && waLookup.length > 0) {
        const hit = waLookup[0];
        if (hit && hit.exists === false) {
          throw new Error(
            `Number +${normalized.digits} is not registered on WhatsApp.`,
          );
        }
        if (hit?.jid) targetJid = hit.jid;
      }
    } catch (lookupErr: any) {
      if (lookupErr?.message?.includes('not registered')) throw lookupErr;
    }

    try {
      await this.sock.sendPresenceUpdate?.('composing', targetJid);
      await new Promise((r) => setTimeout(r, 450));
      await this.sock.sendPresenceUpdate?.('paused', targetJid);
    } catch {}

    const caption = String(payload.text || '').trim();
    let sent: any;
    if (payload.documentBase64) {
      const cleanB64 = String(payload.documentBase64).replace(
        /^data:[^;]+;base64,/,
        '',
      );
      sent = await this.sock.sendMessage(targetJid, {
        document: Buffer.from(cleanB64, 'base64'),
        mimetype: payload.mimetype || 'application/pdf',
        fileName: payload.fileName || 'YashHonda_Quotation.pdf',
        caption: caption || undefined,
      });
    } else {
      sent = await this.sock.sendMessage(targetJid, { text: caption });
    }

    this.logger.log(
      `WhatsApp sent to ${targetJid} (msgId=${sent?.key?.id || 'none'})`,
    );

    this.resetDailyIfNeeded();
    this.sentTodayCount += 1;

    return {
      ok: true,
      messageId: sent?.key?.id || `wa-${Date.now()}`,
      recipient: normalized.digits,
      sentTodayCount: this.sentTodayCount,
    };
  }

  async getSessionSync(
    sessionKey = 'default',
    authHeader?: string,
    secretHeader?: string,
  ) {
    if (!this.verifyBridgeSecret(authHeader, secretHeader)) {
      throw new UnauthorizedException(
        'Invalid or missing WHATSAPP_BRIDGE_SECRET.',
      );
    }
    const row = await this.prisma.whatsAppBridgeSession.findUnique({
      where: { sessionKey },
    });
    return {
      ok: true,
      sessionKey,
      authFiles: row?.authFiles || {},
      queueState: row?.queueState || null,
      status: row?.status || 'DISCONNECTED',
      connectedPhone: row?.connectedPhone || null,
    };
  }

  async saveSessionSync(
    body: any,
    authHeader?: string,
    secretHeader?: string,
  ) {
    if (!this.verifyBridgeSecret(authHeader, secretHeader)) {
      throw new UnauthorizedException(
        'Invalid or missing WHATSAPP_BRIDGE_SECRET.',
      );
    }
    const sessionKey = String(body?.sessionKey || 'default').trim() || 'default';
    const clearAuth = Boolean(body?.clearAuth);
    const existing = await this.prisma.whatsAppBridgeSession.findUnique({
      where: { sessionKey },
    });

    const data: any = {
      status: body?.status || existing?.status || 'DISCONNECTED',
      connectedPhone:
        body?.connectedPhone !== undefined
          ? body.connectedPhone
          : existing?.connectedPhone || null,
    };
    if (clearAuth) {
      data.authFiles = {};
    } else if (body?.authFiles !== undefined) {
      data.authFiles = body.authFiles;
    }
    if (body?.queueState !== undefined) {
      data.queueState = body.queueState;
    }

    await this.prisma.whatsAppBridgeSession.upsert({
      where: { sessionKey },
      create: { sessionKey, ...data },
      update: data,
    });

    return { ok: true, sessionKey, status: data.status };
  }
}
