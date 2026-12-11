import { Module } from '@nestjs/common';
import { CommunicationsService } from './communications.service';
import { CommunicationsController } from './communications.controller';
import { WhatsAppBridgeService } from './whatsapp-bridge.service';
import { WhatsAppBridgeController } from './whatsapp-bridge.controller';

@Module({
  controllers: [CommunicationsController, WhatsAppBridgeController],
  providers: [CommunicationsService, WhatsAppBridgeService],
  exports: [CommunicationsService, WhatsAppBridgeService],
})
export class CommunicationsModule {}

