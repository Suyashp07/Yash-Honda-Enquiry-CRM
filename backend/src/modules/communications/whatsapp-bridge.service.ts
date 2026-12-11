import { Injectable, Logger, UnauthorizedException } from '@nestjs/common';
import { PrismaService } from '../../prisma/prisma.service';
import crypto from 'crypto';

@Injectable()
export class WhatsAppBridgeService {
  private readonly logger = new Logger(WhatsAppBridgeService.name);

  constructor(private prisma: PrismaService) {}

  getBridgeConfig() {
    const url = String(process.env.WA_BRIDGE_URL || process.env.WHATSAPP_BRIDGE_URL || '')
      .trim()
      .replace(/\/+$/, '');
    const secret = String(process.env.WHATSAPP_BRIDGE_SECRET || '').trim();
    return {
      configured: Boolean(url),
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

  async callBridge(path: string, init: RequestInit & { timeoutMs?: number } = {}) {
    const cfg = this.getBridgeConfig();
    if (!cfg.configured) {
      throw new Error('WA_BRIDGE_URL is not configured yet.');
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

  async getStatus() {
    const cfg = this.getBridgeConfig();
    if (!cfg.configured) {
      return {
        ok: true,
        configured: false,
        sessionStatus: 'NOT_CONFIGURED',
        connected: false,
        phone: null,
        qrAvailable: false,
        message: 'Set WA_BRIDGE_URL and WHATSAPP_BRIDGE_SECRET in backend environment variables to connect your WhatsApp Web Bridge.',
      };
    }

    try {
      const health = await this.callBridge('/health', { method: 'GET', timeoutMs: 8000 });
      return {
        ok: true,
        configured: true,
        engine: health.engine || 'Baileys',
        sessionStatus: health.sessionStatus || health.status || 'DISCONNECTED',
        connected: Boolean(health.connected || health.sessionStatus === 'WORKING'),
        phone: health.phone || null,
        qrAvailable: Boolean(health.qrAvailable),
        lastError: health.lastError || null,
        queueLength: Number(health.queueLength || 0),
        sentTodayCount: Number(health.sentTodayCount || 0),
        dailyMaxMessages: Number(health.dailyMaxMessages || 50),
      };
    } catch (err: any) {
      return {
        ok: false,
        configured: true,
        sessionStatus: 'UNREACHABLE',
        connected: false,
        phone: null,
        qrAvailable: false,
        lastError: err.message,
        message: `WhatsApp Bridge unreachable: ${err.message}`,
      };
    }
  }

  async getQr() {
    const cfg = this.getBridgeConfig();
    if (!cfg.configured) {
      return { ok: false, configured: false, error: 'WA_BRIDGE_URL is not configured yet.' };
    }
    return this.callBridge('/session/qr', { method: 'GET', timeoutMs: 10000 });
  }

  async startSession() {
    return this.callBridge('/session/start', { method: 'POST', body: JSON.stringify({}) });
  }

  async logoutSession() {
    return this.callBridge('/session/logout', { method: 'POST', body: JSON.stringify({}) });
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
    return this.callBridge('/send-test', {
      method: 'POST',
      timeoutMs: 25000,
      body: JSON.stringify(payload),
    });
  }

  async getSessionSync(sessionKey = 'default', authHeader?: string, secretHeader?: string) {
    if (!this.verifyBridgeSecret(authHeader, secretHeader)) {
      throw new UnauthorizedException('Invalid or missing WHATSAPP_BRIDGE_SECRET.');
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

  async saveSessionSync(body: any, authHeader?: string, secretHeader?: string) {
    if (!this.verifyBridgeSecret(authHeader, secretHeader)) {
      throw new UnauthorizedException('Invalid or missing WHATSAPP_BRIDGE_SECRET.');
    }
    const sessionKey = String(body?.sessionKey || 'default').trim() || 'default';
    const clearAuth = Boolean(body?.clearAuth);
    const existing = await this.prisma.whatsAppBridgeSession.findUnique({
      where: { sessionKey },
    });

    const data: any = {
      status: body?.status || existing?.status || 'DISCONNECTED',
      connectedPhone:
        body?.connectedPhone !== undefined ? body.connectedPhone : existing?.connectedPhone || null,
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
