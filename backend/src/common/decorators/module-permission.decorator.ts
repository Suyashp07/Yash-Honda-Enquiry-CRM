import { SetMetadata } from '@nestjs/common';

export const MODULE_PERMISSION_KEY = 'module_permission';

export interface ModulePermissionMeta {
  module: string;
  action: 'view' | 'create' | 'edit' | 'delete' | 'export' | 'send';
}

export const ModulePermission = (
  module: string,
  action: 'view' | 'create' | 'edit' | 'delete' | 'export' | 'send',
) => SetMetadata(MODULE_PERMISSION_KEY, { module, action } as ModulePermissionMeta);
