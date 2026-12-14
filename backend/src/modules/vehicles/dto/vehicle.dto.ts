import { ApiProperty } from '@nestjs/swagger';
import { IsNotEmpty, IsOptional, IsString, IsNumber, IsArray } from 'class-validator';

export class CreateModelGroupDto {
  @ApiProperty({ example: 'RedWing' })
  @IsString()
  @IsNotEmpty()
  name: string;

  @ApiProperty({ example: 'RWQ' })
  @IsString()
  @IsNotEmpty()
  quotePrefix: string;
}

export class UpdateModelGroupDto {
  @ApiProperty({ required: false })
  @IsString()
  @IsOptional()
  name?: string;

  @ApiProperty({ required: false })
  @IsString()
  @IsOptional()
  quotePrefix?: string;

  @ApiProperty({ required: false })
  @IsString()
  @IsOptional()
  status?: string;

  @ApiProperty({ required: false, type: [String] })
  @IsArray()
  @IsString({ each: true })
  @IsOptional()
  vehicleIds?: string[];
}

export class CreateColourDto {
  @ApiProperty({ example: 'Pearl Siren Blue' })
  @IsString()
  @IsNotEmpty()
  name: string;

  @ApiProperty({ example: '#1E3A8A' })
  @IsString()
  @IsNotEmpty()
  hex: string;

  @ApiProperty({ required: false, type: [String] })
  @IsArray()
  @IsString({ each: true })
  @IsOptional()
  vehicleIds?: string[];
}

export class UpdateColourDto {
  @ApiProperty({ required: false })
  @IsString()
  @IsOptional()
  name?: string;

  @ApiProperty({ required: false })
  @IsString()
  @IsOptional()
  hex?: string;

  @ApiProperty({ required: false })
  @IsString()
  @IsOptional()
  status?: string;

  @ApiProperty({ required: false, type: [String] })
  @IsArray()
  @IsString({ each: true })
  @IsOptional()
  vehicleIds?: string[];
}

export class CreateVehicleDto {
  @ApiProperty({ example: 'ACT6G' })
  @IsString()
  @IsNotEmpty()
  code: string;

  @ApiProperty({ example: 'Activa 6G DLX' })
  @IsString()
  @IsNotEmpty()
  name: string;

  @ApiProperty({ example: 'Scooter', description: 'MC | Scooter | BigBike' })
  @IsString()
  @IsNotEmpty()
  category: string;

  @ApiProperty({ example: 'modelGroupId' })
  @IsString()
  @IsNotEmpty()
  modelGroupId: string;

  @ApiProperty({ example: 79000 })
  @IsNumber()
  exShowroomPrice: number;

  @ApiProperty({ example: 94500, description: 'Manually maintained on-road price in Pune' })
  @IsNumber()
  onRoadPrice: number;

  @ApiProperty({ required: false, example: 1 })
  @IsNumber()
  @IsOptional()
  tcsPercent?: number | null;

  @ApiProperty({ required: false, example: 6500 })
  @IsNumber()
  @IsOptional()
  insurancePrice?: number | null;

  @ApiProperty({ required: false, example: 12000 })
  @IsNumber()
  @IsOptional()
  rtoIndividual?: number | null;

  @ApiProperty({ required: false, example: 36000 })
  @IsNumber()
  @IsOptional()
  rtoCompany?: number | null;

  @ApiProperty({ required: false, example: 4000 })
  @IsNumber()
  @IsOptional()
  rtoBhPassing?: number | null;

  @ApiProperty({ required: false, example: 2400 })
  @IsNumber()
  @IsOptional()
  accStandard?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  accOptional?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  accExtendedWarranty?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  accCeramic?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  accRsa?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  accHelmets?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  accHypothecation?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  financeDownpayment?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  financeEmi24?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  financeEmi36?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  financeEmi48?: number | null;

  @ApiProperty({ required: false, example: 'Active' })
  @IsString()
  @IsOptional()
  status?: string;

  @ApiProperty({ type: [String], example: ['colourId1', 'colourId2'], required: false })
  @IsArray()
  @IsOptional()
  colourIds?: string[];

  @ApiProperty({ type: [String], example: ['accId1', 'accId2'], required: false })
  @IsArray()
  @IsOptional()
  accessoryIds?: string[];

  @ApiProperty({ example: 'https://example.com/activa-brochure.pdf', required: false })
  @IsString()
  @IsOptional()
  brochureUrl?: string;

  @ApiProperty({ example: 110, required: false })
  @IsNumber()
  @IsOptional()
  ccDisplacement?: number;

  @ApiProperty({ required: false })
  @IsString()
  @IsOptional()
  listingImageUrl?: string | null;

  @ApiProperty({ required: false })
  @IsString()
  @IsOptional()
  detailImageUrl?: string | null;

  @ApiProperty({ required: false })
  @IsString()
  @IsOptional()
  wordmarkImageUrl?: string | null;
}

export class UpdateVehicleDto {
  @ApiProperty({ required: false })
  @IsString()
  @IsOptional()
  code?: string;

  @ApiProperty({ required: false })
  @IsString()
  @IsOptional()
  name?: string;

  @ApiProperty({ required: false })
  @IsString()
  @IsOptional()
  category?: string;

  @ApiProperty({ required: false })
  @IsString()
  @IsOptional()
  modelGroupId?: string;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  exShowroomPrice?: number;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  onRoadPrice?: number;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  tcsPercent?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  insurancePrice?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  rtoIndividual?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  rtoCompany?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  rtoBhPassing?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  accStandard?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  accOptional?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  accExtendedWarranty?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  accCeramic?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  accRsa?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  accHelmets?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  accHypothecation?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  financeDownpayment?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  financeEmi24?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  financeEmi36?: number | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  financeEmi48?: number | null;

  @ApiProperty({ required: false })
  @IsString()
  @IsOptional()
  brochureUrl?: string | null;

  @ApiProperty({ required: false })
  @IsNumber()
  @IsOptional()
  ccDisplacement?: number | null;

  @ApiProperty({ required: false })
  @IsString()
  @IsOptional()
  listingImageUrl?: string | null;

  @ApiProperty({ required: false })
  @IsString()
  @IsOptional()
  detailImageUrl?: string | null;

  @ApiProperty({ required: false })
  @IsString()
  @IsOptional()
  wordmarkImageUrl?: string | null;

  @ApiProperty({ required: false })
  @IsString()
  @IsOptional()
  status?: string;

  @ApiProperty({ type: [String], required: false })
  @IsArray()
  @IsOptional()
  colourIds?: string[];

  @ApiProperty({ type: [String], required: false })
  @IsArray()
  @IsOptional()
  accessoryIds?: string[];
}
