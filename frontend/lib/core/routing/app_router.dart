import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/auth/auth_notifier.dart';
import '../providers/permissions_provider.dart';
import '../../features/auth/login_screen.dart';
import '../../features/enquiries/enquiries_list_screen.dart';
import '../../shared/widgets/responsive_scaffold.dart';

// Deferred imports for heavy screens so initial web bundle (main.dart.js) loads faster.
import '../../features/dashboard/floor_dashboard_screen.dart'
    deferred as floor_dashboard;
import '../../features/summary/dealership_summary_screen.dart'
    deferred as dealership_summary;
import '../../features/enquiries/vehicle_picker/vehicle_picker_screen.dart'
    deferred as vehicle_picker;
import '../../features/enquiries/customize/customize_screen.dart'
    deferred as customize;
import '../../features/enquiries/quote_actions/quote_actions_screen.dart'
    deferred as quote_actions;
import '../../features/follow_ups/follow_ups_screen.dart' deferred as follow_ups;
import '../../features/reports/reports_screen.dart' deferred as reports;
import '../../features/admin/admin_panel_screen.dart' deferred as admin_panel;
import '../../features/tablet_configurator/build_my_honda_screen.dart'
    deferred as build_my_honda;

class _DeferredRoute extends StatefulWidget {
  final Future<void> Function() loadLibrary;
  final WidgetBuilder builder;

  const _DeferredRoute({
    required this.loadLibrary,
    required this.builder,
  });

  @override
  State<_DeferredRoute> createState() => _DeferredRouteState();
}

class _DeferredRouteState extends State<_DeferredRoute> {
  late final Future<void> _future = widget.loadLibrary();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<void>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.done) {
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Failed to load page. Please refresh and try again.',
                  style: TextStyle(color: Colors.red.shade700),
                ),
              ),
            );
          }
          return widget.builder(context);
        }
        return const Center(
          child: SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: Color(0xFFCC0000),
            ),
          ),
        );
      },
    );
  }
}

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
          return _DeferredRoute(
            loadLibrary: customize.loadLibrary,
            builder: (_) => customize.CustomizeScreen(
              vehicle: extra['vehicle'] ?? {},
              initialRepId: repId,
              initialEnquiry: extra['enquiry'] as Map<String, dynamic>?,
              wizardDraft: extra['wizardDraft'] as Map<String, dynamic>?,
            ),
          );
        },
      ),
      // Full-screen "Build My Honda" Showroom Tablet Configurator (7-step visual wizard)
      GoRoute(
        path: '/build-my-honda',
        builder: (context, state) {
          final extra = state.extra as Map<String, dynamic>? ?? {};
          final repId = state.uri.queryParameters['repId'];
          return _DeferredRoute(
            loadLibrary: build_my_honda.loadLibrary,
            builder: (_) => build_my_honda.BuildMyHondaScreen(
              initialRepId: repId,
              initialDraft: extra['formDraft'] as Map<String, dynamic>?,
            ),
          );
        },
      ),
      GoRoute(
        path: '/tablet-configurator',
        builder: (context, state) {
          final extra = state.extra as Map<String, dynamic>? ?? {};
          final repId = state.uri.queryParameters['repId'];
          return _DeferredRoute(
            loadLibrary: build_my_honda.loadLibrary,
            builder: (_) => build_my_honda.BuildMyHondaScreen(
              initialRepId: repId,
              initialDraft: extra['formDraft'] as Map<String, dynamic>?,
            ),
          );
        },
      ),
      GoRoute(
        path: '/enquiries/customize',
        builder: (context, state) {
          final extra = state.extra as Map<String, dynamic>? ?? {};
          final repId = state.uri.queryParameters['repId'];
          return _DeferredRoute(
            loadLibrary: customize.loadLibrary,
            builder: (_) => customize.CustomizeScreen(
              vehicle: extra['vehicle'] ?? {},
              initialRepId: repId,
              initialEnquiry: extra['enquiry'] as Map<String, dynamic>?,
              wizardDraft: extra['wizardDraft'] as Map<String, dynamic>?,
            ),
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
            builder: (context, state) => _DeferredRoute(
              loadLibrary: floor_dashboard.loadLibrary,
              builder: (_) => floor_dashboard.FloorDashboardScreen(),
            ),
          ),
          GoRoute(
            path: '/summary',
            builder: (context, state) => _DeferredRoute(
              loadLibrary: dealership_summary.loadLibrary,
              builder: (_) => dealership_summary.DealershipSummaryScreen(),
            ),
          ),
          GoRoute(
            path: '/enquiries',
            builder: (context, state) => const EnquiriesListScreen(),
          ),
          GoRoute(
            path: '/enquiries/vehicle-picker',
            builder: (context, state) => _DeferredRoute(
              loadLibrary: vehicle_picker.loadLibrary,
              builder: (_) => vehicle_picker.VehiclePickerScreen(),
            ),
          ),
          GoRoute(
            path: '/enquiries/quote-actions',
            builder: (context, state) {
              final extra = state.extra as Map<String, dynamic>? ?? {};
              return _DeferredRoute(
                loadLibrary: quote_actions.loadLibrary,
                builder: (_) => quote_actions.QuoteActionsScreen(
                  enquiry: extra['enquiry'] ?? {},
                  quotation: extra['quotation'] ?? {},
                ),
              );
            },
          ),
          GoRoute(
            path: '/follow-ups',
            builder: (context, state) => _DeferredRoute(
              loadLibrary: follow_ups.loadLibrary,
              builder: (_) => follow_ups.FollowUpsScreen(),
            ),
          ),
          GoRoute(
            path: '/reports',
            builder: (context, state) => _DeferredRoute(
              loadLibrary: reports.loadLibrary,
              builder: (_) => reports.ReportsScreen(),
            ),
          ),
          GoRoute(
            path: '/admin',
            redirect: (context, state) => '/admin/vehicles',
          ),
          GoRoute(
            path: '/admin/:section',
            builder: (context, state) {
              final section = state.pathParameters['section'] ?? 'vehicles';
              return _DeferredRoute(
                loadLibrary: admin_panel.loadLibrary,
                builder: (_) => admin_panel.AdminPanelScreen(section: section),
              );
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
