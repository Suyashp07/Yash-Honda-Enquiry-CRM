import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../features/auth/auth_notifier.dart';
import '../../shared/models/user_model.dart';
import '../networking/api_client.dart';

typedef RolePermissionMatrix = Map<String, Map<String, Map<String, bool>>>;

final rolePermissionsProvider =
    FutureProvider<RolePermissionMatrix>((ref) async {
  final authState = ref.watch(authStateProvider);
  if (!authState.isAuthenticated) return {};

  try {
    final dio = ref.read(dioProvider);
    final res = await dio.get('/users/permissions');
    if (res.data is Map) {
      final raw = Map<String, dynamic>.from(res.data);
      final parsed = <String, Map<String, Map<String, bool>>>{};
      const aliasMap = {
        'Super Admin': 'Admin',
        'Accounts': 'Accountant',
        'Tele-caller': 'Telecaller',
      };
      for (final rEntry in raw.entries) {
        final roleName = aliasMap[rEntry.key] ?? rEntry.key;
        parsed.putIfAbsent(roleName, () => {});
        if (rEntry.value is Map) {
          for (final mEntry in (rEntry.value as Map).entries) {
            final moduleName = mEntry.key.toString();
            parsed[roleName]!.putIfAbsent(moduleName, () => {});
            if (mEntry.value is Map) {
              for (final aEntry in (mEntry.value as Map).entries) {
                parsed[roleName]![moduleName]![aEntry.key.toString()] =
                    aEntry.value == true;
              }
            }
          }
        }
      }
      return parsed;
    }
  } catch (_) {}
  return {};
});

bool hasModulePermission(
  RolePermissionMatrix? matrix,
  UserModel user,
  String module,
  String action,
) {
  if (user.isSuperAdmin || user.isOwner || user.isCeo) {
    return true;
  }

  final rolePerms = matrix?[user.roleDisplayName];
  if (rolePerms != null && rolePerms.containsKey(module)) {
    final val = rolePerms[module]?[action];
    if (val != null) return val;
  }

  // Fallback to default role capabilities if matrix not yet loaded
  switch (module) {
    case 'Dashboard':
    case 'Summary':
      return user.canAccessDashboard;
    case 'Reports':
      return user.canAccessReports;
    case 'Masters':
      return user.canAccessAdminPanel;
    case 'Users':
    case 'Company Profile':
      return user.isSuperAdmin;
    case 'Leads':
    case 'Follow-ups':
      return true;
    default:
      return false;
  }
}
