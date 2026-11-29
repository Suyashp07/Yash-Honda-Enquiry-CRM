import {
  Injectable,
  CanActivate,
  ExecutionContext,
  ForbiddenException,
  Optional,
} from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { Role } from '@prisma/client';
import { ROLES_KEY } from '../decorators/roles.decorator';
import {
  MODULE_PERMISSION_KEY,
  ModulePermissionMeta,
} from '../decorators/module-permission.decorator';
import { PrismaService } from '../../prisma/prisma.service';

const ROLE_DISPLAY_NAMES: Record<string, string[]> = {
  SUPER_ADMIN: ['Admin', 'Super Admin'],
  OWNER: ['Owner'],
  CEO: ['CEO'],
  BRANCH_MANAGER: ['Branch Manager'],
  SALES_EXEC: ['Sales Executive'],
  ACCOUNTS: ['Accountant', 'Accounts'],
  TELE_CALLER: ['Telecaller', 'Tele-caller'],
};

@Injectable()
export class RolesGuard implements CanActivate {
  constructor(
    private reflector: Reflector,
    @Optional() private prisma?: PrismaService,
  ) {}

  async canActivate(context: ExecutionContext): Promise<boolean> {
    const requiredRoles = this.reflector.getAllAndOverride<Role[]>(ROLES_KEY, [
      context.getHandler(),
      context.getClass(),
    ]);
    const modulePerm =
      this.reflector.getAllAndOverride<ModulePermissionMeta>(
        MODULE_PERMISSION_KEY,
        [context.getHandler(), context.getClass()],
      );

    if ((!requiredRoles || requiredRoles.length === 0) && !modulePerm) {
      return true;
    }

    const { user } = context.switchToHttp().getRequest();
    if (!user || !user.role) {
      throw new ForbiddenException('User has no role assigned or is not authenticated');
    }

    // Admin, Owner, and CEO have unrestricted master access to all endpoints
    if (
      user.role === Role.OWNER ||
      user.role === Role.SUPER_ADMIN ||
      user.role === Role.CEO
    ) {
      return true;
    }

    if (requiredRoles && requiredRoles.includes(user.role)) {
      return true;
    }

    if (modulePerm && this.prisma) {
      const candidates = ROLE_DISPLAY_NAMES[user.role] || [user.role];
      const saved = await this.prisma.rolePermission.findMany({
        where: { role: { in: candidates } },
      });
      for (const row of saved) {
        const perms = row.permissions as Record<string, Record<string, boolean>> | null;
        if (perms?.[modulePerm.module]?.[modulePerm.action] === true) {
          return true;
        }
      }
    }

    throw new ForbiddenException(
      `Access restricted to roles: ${(requiredRoles || []).join(', ')}`,
    );
  }
}

