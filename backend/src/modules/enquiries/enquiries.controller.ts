import { Controller, Get, Post, Put, Patch, Delete, Body, Param, Query, UseGuards } from '@nestjs/common';
import { ApiTags, ApiOperation, ApiBearerAuth, ApiQuery } from '@nestjs/swagger';
import { EnquiriesService } from './enquiries.service';
import { CreateEnquiryDto, UpdateEnquiryStatusDto, AssignEnquiryDto, UpdateEnquiryDto } from './dto/enquiry.dto';
import { JwtAuthGuard } from '../../common/guards/jwt-auth.guard';
import { CurrentUser } from '../../common/decorators/current-user.decorator';
import { Public } from '../../common/decorators/public.decorator';
import { EnquiryStatus } from '@prisma/client';

@ApiTags('enquiries')
@Controller('enquiries')
@UseGuards(JwtAuthGuard)
@ApiBearerAuth()
export class EnquiriesController {
  constructor(private readonly enquiriesService: EnquiriesService) {}

  @Post()
  @ApiOperation({ summary: 'Create new enquiry (supports atomic quotation in Unified Flow)' })
  create(@Body() dto: CreateEnquiryDto, @CurrentUser('id') userId: string) {
    return this.enquiriesService.create(dto, userId);
  }

  @Post('kiosk')
  @Public()
  @ApiOperation({ summary: 'Create new enquiry + quotation from Build My Honda kiosk mode' })
  createKiosk(@Body() dto: CreateEnquiryDto) {
    return this.enquiriesService.createKiosk(dto);
  }

  @Get()
  @ApiOperation({ summary: 'List enquiries scoped to authorized branches with filters' })
  @ApiQuery({ name: 'branchId', required: false })
  @ApiQuery({ name: 'status', required: false, enum: EnquiryStatus })
  @ApiQuery({ name: 'assignedToId', required: false })
  @ApiQuery({ name: 'search', required: false })
  @ApiQuery({ name: 'from', required: false })
  @ApiQuery({ name: 'to', required: false })
  @ApiQuery({ name: 'page', required: false })
  @ApiQuery({ name: 'limit', required: false })
  @ApiQuery({ name: 'summary', required: false })
  findAll(
    @CurrentUser() user: any,
    @Query('branchId') branchId?: string,
    @Query('status') status?: EnquiryStatus,
    @Query('assignedToId') assignedToId?: string,
    @Query('search') search?: string,
    @Query('from') from?: string,
    @Query('to') to?: string,
    @Query('page') page?: string,
    @Query('limit') limit?: string,
    @Query('summary') summary?: string,
  ) {
    return this.enquiriesService.findAll(user, {
      branchId,
      status,
      assignedToId,
      search,
      from,
      to,
      page: page ? parseInt(page, 10) : undefined,
      limit: limit ? parseInt(limit, 10) : undefined,
      summary: summary === '1' || summary === 'true',
    });
  }

  @Get(':id')
  @ApiOperation({ summary: 'Get full enquiry details, timeline history, quotations, and calls' })
  findOne(@Param('id') id: string, @CurrentUser() user: any) {
    return this.enquiriesService.findOne(id, user);
  }

  @Get(':id/price-logs')
  @ApiOperation({ summary: 'Get price change audit logs for an enquiry' })
  getPriceLogs(@Param('id') id: string, @CurrentUser() user: any) {
    return this.enquiriesService.getPriceLogs(id, user);
  }

  @Patch(':id')
  @ApiOperation({ summary: 'Update enquiry details, customer info, and exchange fields' })
  update(
    @Param('id') id: string,
    @Body() dto: UpdateEnquiryDto,
    @CurrentUser() user: any,
  ) {
    return this.enquiriesService.update(id, dto, user);
  }

  @Patch(':id/status')
  @ApiOperation({ summary: 'Update enquiry status and append to EnquiryStatusHistory' })
  updateStatus(
    @Param('id') id: string,
    @Body() dto: UpdateEnquiryStatusDto,
    @CurrentUser() user: any,
  ) {
    return this.enquiriesService.updateStatus(id, dto, user);
  }

  @Patch(':id/assign')
  @ApiOperation({ summary: 'Assign enquiry to a sales executive at the same branch' })
  assign(
    @Param('id') id: string,
    @Body() dto: AssignEnquiryDto,
    @CurrentUser() user: any,
  ) {
    return this.enquiriesService.assign(id, dto, user);
  }

  @Post(':id/end-talk')
  @ApiOperation({ summary: 'Mark enquiry talk as ended now and record end time' })
  endTalk(@Param('id') id: string, @CurrentUser() user: any) {
    return this.enquiriesService.endTalk(id, user);
  }

  @Delete(':id')
  @ApiOperation({ summary: 'Delete enquiry and related records' })
  remove(@Param('id') id: string, @CurrentUser() user: any) {
    return this.enquiriesService.remove(id, user);
  }
}

