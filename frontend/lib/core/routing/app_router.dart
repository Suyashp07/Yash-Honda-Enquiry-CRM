import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/auth/auth_notifier.dart';
import '../providers/permissions_provider.dart';
import '../../features/auth/login_screen.dart';
import '../../features/dashboard/floor_dashboard_screen.dart';
import '../../features/summary/dealership_summary_screen.dart';
import '../../features/enquiries/vehicle_picker/vehicle_picker_screen.dart';
import '../../features/enquiries/customize/customize_screen.dart';
import '../../features/enquiries/quote_actions/quote_actions_screen.dart';
import '../../features/enquiries/enquiries_list_screen.dart';
import '../../features/follow_ups/follow_ups_screen.dart';
import '../../features/reports/reports_screen.dart';
import '../../features/admin/admin_panel_screen.dart';
import '../../features/tablet_configurator/build_my_honda_screen.dart';
import '../../shared/widgets/responsive_scaffold.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  final authState = ref.watch(authStateProvider);
  final permMatrix = ref.watch(rolePermissionsProvider).valueOrNull;

  return GoRouter(
    initialLocation: '/summary',
    redirect: (context, state) {
      if (authState.isLoading) return null;

      final isLoggingIn = state.uri.path == '/login';
      final isConfigurator = state.uri.path == '/build-my-honda' ||
          state.uri.path == '/tablet-configurator';
      if (!authState.isAuthenticated) {
        if (isConfigurator) return null;
        return isLoggingIn ? null : '/login';
      }

      final user = authState.user;
      final path = state.uri.path;

      // If user is authenticated and on login page, route according to role:
      if (isLoggingIn) {
        if (user != null) {
          if (hasModulePermission(permMatrix, user, 'Summary', 'view')) {
            return '/summary';
          }
          if (hasModulePermission(permMatrix, user, 'Dashboard', 'view')) {
            return '/dashboard';
          }
        }
        return '/enquiries';
      }

      if (user == null) {
        return '/login';
      }

      // --- RBAC ROUTE PROTECTION ---

      if (path == '/dashboard') {
        if (!hasModulePermission(permMatrix, user, 'Dashboard', 'view')) {
          return '/enquiries';
        }
      }
      if (path == '/summary') {
        if (!hasModulePermission(permMatrix, user, 'Summary', 'view')) {
          return hasModulePermission(permMatrix, user, 'Dashboard', 'view')
              ? '/dashboard'
              : '/enquiries';
        }
      }

      final isAdminRoute = path == '/admin' ||
          path.startsWith('/admin/') ||
          path == '/masters' ||
          path.startsWith('/masters/') ||
          path == '/settings' ||
          path.startsWith('/settings/');

      if (isAdminRoute) {
        final canMasters =
            hasModulePermission(permMatrix, user, 'Masters', 'view');
        final canUsers =
            hasModulePermission(permMatrix, user, 'Users', 'view');
        final canProfile =
            hasModulePermission(permMatrix, user, 'Company Profile', 'view');

        if (!canMasters && !canUsers && !canProfile) {
          return user.isSalesExec ? '/enquiries/vehicle-picker' : '/enquiries';
        }

        if (path == '/admin/users' && !canUsers) {
          return canMasters ? '/admin/vehicles' : '/enquiries';
        }
        if ((path == '/admin/company-profile' ||
                path == '/settings' ||
                path.startsWith('/settings/')) &&
            !canProfile) {
          return canMasters ? '/admin/vehicles' : '/enquiries';
        }
        if (path != '/admin/users' &&
            path != '/admin/company-profile' &&
            !path.startsWith('/settings') &&
            !canMasters) {
          return canUsers ? '/admin/users' : '/enquiries';
        }
      }

      if (path == '/reports' || path.startsWith('/reports/')) {
        if (!hasModulePermission(permMatrix, user, 'Reports', 'view')) {
          return user.isSalesExec ? '/enquiries/vehicle-picker' : '/enquiries';
        }
      }

      return null;
    },
    routes: [
      GoRoute(
        path: '/login',
        builder: (context, state) => const LoginScreen(),
      ),

      // Full-screen Tablet POS & Live Enquiry Customizer (matching prototype)
      GoRoute(
        path: '/tablet',
        builder: (context, state) {
          final extra = state.extra as Map<String, dynamic>? ?? {};
          final repId = state.uri.queryParameters['repId'];
          return CustomizeScreen(
            vehicle: extra['vehicle'] ?? {},
            initialRepId: repId,
            initialEnquiry: extra['enquiry'] as Map<String, dynamic>?,
            wizardDraft: extra['wizardDraft'] as Map<String, dynamic>?,
          );
        },
      ),
      // Full-screen "Build My Honda" Showroom Tablet Configurator (7-step visual wizard)
      GoRoute(
        path: '/build-my-honda',
        builder: (context, state) {
          final extra = state.extra as Map<String, dynamic>? ?? {};
          final repId = state.uri.queryParameters['repId'];
          return BuildMyHondaScreen(
            initialRepId: repId,
            initialDraft: extra['formDraft'] as Map<String, dynamic>?,
          );
        },
      ),
      GoRoute(
        path: '/tablet-configurator',
        builder: (context, state) {
          final extra = state.extra as Map<String, dynamic>? ?? {};
          final repId = state.uri.queryParameters['repId'];
          return BuildMyHondaScreen(
            initialRepId: repId,
            initialDraft: extra['formDraft'] as Map<String, dynamic>?,
          );
        },
      ),
      GoRoute(
        path: '/enquiries/customize',
        builder: (context, state) {
          final extra = state.extra as Map<String, dynamic>? ?? {};
          final repId = state.uri.queryParameters['repId'];
          return CustomizeScreen(
            vehicle: extra['vehicle'] ?? {},
            initialRepId: repId,
            initialEnquiry: extra['enquiry'] as Map<String, dynamic>?,
            wizardDraft: extra['wizardDraft'] as Map<String, dynamic>?,
          );
        },
      ),

      // App Shell with Responsive Navigation Rail
      ShellRoute(
        builder: (context, state, child) {
          return ResponsiveScaffold(
            currentRoute: state.uri.path,
            body: child,
          );
        },
        routes: [
          GoRoute(
            path: '/dashboard',
            builder: (context, state) => const FloorDashboardScreen(),
          ),
          GoRoute(
            path: '/summary',
            builder: (context, state) => const DealershipSummaryScreen(),
          ),
          GoRoute(
            path: '/enquiries',
            builder: (context, state) => const EnquiriesListScreen(),
          ),
          GoRoute(
            path: '/enquiries/vehicle-picker',
            builder: (context, state) => const VehiclePickerScreen(),
          ),
          GoRoute(
            path: '/enquiries/quote-actions',
            builder: (context, state) {
              final extra = state.extra as Map<String, dynamic>? ?? {};
              return QuoteActionsScreen(
                enquiry: extra['enquiry'] ?? {},
                quotation: extra['quotation'] ?? {},
              );
            },
          ),
          GoRoute(
            path: '/follow-ups',
            builder: (context, state) => const FollowUpsScreen(),
          ),
          GoRoute(
            path: '/reports',
            builder: (context, state) => const ReportsScreen(),
          ),
          GoRoute(
            path: '/admin',
            redirect: (context, state) => '/admin/vehicles',
          ),
          GoRoute(
            path: '/admin/:section',
            builder: (context, state) {
              final section = state.pathParameters['section'] ?? 'vehicles';
              return AdminPanelScreen(section: section);
            },
          ),
          GoRoute(
            path: '/masters',
            redirect: (context, state) => '/admin/vehicles',
          ),
          GoRoute(
            path: '/settings',
            redirect: (context, state) => '/admin/company-profile',
          ),
        ],
      ),
    ],
  );
});
