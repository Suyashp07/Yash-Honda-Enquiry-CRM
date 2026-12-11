import {
  Controller,
  Get,
  Post,
  Body,
  Query,
  Headers,
  UseGuards,
} from '@nestjs/common';
import { ApiTags, ApiOperation, ApiBearerAuth } from '@nestjs/swagger';
import { JwtAuthGuard } from '../../common/guards/jwt-auth.guard';
import { WhatsAppBridgeService } from './whatsapp-bridge.service';

@ApiTags('whatsapp')
@Controller('whatsapp')
export class WhatsAppBridgeController {
  constructor(private readonly bridgeService: WhatsAppBridgeService) {}

  @Get('status')
  @UseGuards(JwtAuthGuard)
  @ApiBearerAuth()
  @ApiOperation({ summary: 'Get WhatsApp Web Bridge connection status' })
  getStatus() {
    return this.bridgeService.getStatus();
  }

  @Get('qr')
  @UseGuards(JwtAuthGuard)
  @ApiBearerAuth()
  @ApiOperation({ summary: 'Get WhatsApp Web QR code for device linking' })
  getQr() {
    return this.bridgeService.getQr();
  }

  @Post('session/start')
  @UseGuards(JwtAuthGuard)
  @ApiBearerAuth()
  @ApiOperation({ summary: 'Start/refresh WhatsApp Web Bridge session' })
  startSession() {
    return this.bridgeService.startSession();
  }

  @Post('session/logout')
  @UseGuards(JwtAuthGuard)
  @ApiBearerAuth()
  @ApiOperation({ summary: 'Logout and unlink WhatsApp Web Bridge device' })
  logoutSession() {
    return this.bridgeService.logoutSession();
  }

  @Post('test')
  @UseGuards(JwtAuthGuard)
  @ApiBearerAuth()
  @ApiOperation({ summary: 'Send a test WhatsApp message via WhatsApp Web Bridge' })
  sendTest(@Body() body: { phone: string; text?: string; name?: string }) {
    return this.bridgeService.sendMessage({
      phone: body.phone,
      text: body.text || 'Hello from Yash Honda CRM! Your WhatsApp Web Bridge is connected.',
      name: body.name,
      type: 'Test Alert',
    });
  }

  // Called by Render whatsapp-bridge using WHATSAPP_BRIDGE_SECRET
  @Get('session-sync')
  @ApiOperation({ summary: 'Restore Baileys auth session from PostgreSQL' })
  getSessionSync(
    @Query('sessionKey') sessionKey: string,
    @Headers('authorization') authHeader: string,
    @Headers('x-whatsapp-bridge-secret') secretHeader: string,
  ) {
    return this.bridgeService.getSessionSync(sessionKey || 'default', authHeader, secretHeader);
  }

  @Post('session-sync')
  @ApiOperation({ summary: 'Persist Baileys auth session to PostgreSQL' })
  saveSessionSync(
    @Body() body: any,
    @Headers('authorization') authHeader: string,
    @Headers('x-whatsapp-bridge-secret') secretHeader: string,
  ) {
    return this.bridgeService.saveSessionSync(body, authHeader, secretHeader);
  }
}
