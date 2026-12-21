import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/analytics/agent_analytics_screen.dart';
import '../../features/analytics/analytics_screen.dart';
import '../../features/analytics/item_analytics_screen.dart';
import '../../features/auth/forgot_screen.dart';
import '../../features/auth/login_screen.dart';
import '../../features/auth/reset_screen.dart';
import '../../features/bulk_import/bulk_import_screen.dart';
import '../../features/dashboard/dashboard_screen.dart';
import '../../features/items/item_edit_screen.dart';
import '../../features/items/item_wizard_screen.dart';
import '../../features/items/items_screen.dart';
import '../../features/items/ordered_items_screen.dart';
import '../../features/items/qr_label_screen.dart';
import '../../features/items/qr_print_select_screen.dart';
import '../../features/orders/order_create_customer_screen.dart';
import '../../features/orders/order_create_item_screen.dart';
import '../../features/orders/order_create_scanner_screen.dart';
import '../../features/orders/order_create_search_screen.dart';
import '../../features/orders/order_create_screen.dart';
import '../../features/orders/order_form_screen.dart';
import '../../features/orders/order_status_screen.dart';
import '../../features/orders/dispatch_invoice_review_screen.dart';
import '../../features/tally/tally_diagnostics_screen.dart';
import '../../features/tally/tally_incidents_screen.dart';
import '../../features/tally/tally_diagnostic_navigation.dart';
import '../../features/tally/tally_connector_setup_screen.dart';
import '../../features/tally/tally_workspace_screen.dart';
import '../../features/tally/tally_ui.dart';
import '../../features/profile/item_categories_screen.dart';
import '../../features/profile/profile_screen.dart';
import '../../features/profile/tally_settings_screen.dart';
import '../../features/summary/summary_screen.dart';
import '../../features/tally/tally_invoice_setup_screen.dart';
import '../../features/tally/tally_agent_assignment_screen.dart';
import '../../features/tally/tally_customer_admin_pages.dart';
import '../../features/tally/tally_customer_mapping_screen.dart';
import '../../features/tally/tally_data_viewer_screen.dart';
import '../../features/tally/tally_financial_panel.dart';
import '../../features/tally/tally_group_settings_screen.dart';
import '../../features/tally/tally_imported_masters_screen.dart';
import '../../features/tally/tally_invoice_sync_screen.dart';
import '../../features/tally/tally_ledger_sync_screen.dart';
import '../../features/tally/tally_stock_master_page.dart';
import '../../features/tally/tally_rule_configuration_screen.dart';
import '../../features/tally/tally_sync_logs_screen.dart';
import '../../features/tally/tally_sync_status_screen.dart';
import '../../features/tally/tally_ledger_detail_screen.dart';
import '../../features/tally/tally_voucher_detail_screen.dart';
import '../../features/tally/voucher_document_screen.dart';
import '../../features/users/agent_detail_screen.dart';
import '../../features/users/agent_new_screen.dart';
import '../../features/users/customer_detail_screen.dart';
import '../../features/users/customer_new_screen.dart';
import '../../features/users/users_screen.dart';
import '../../providers.dart';
import 'route_observer.dart';

// Agents use the same commercial screens. Only these shared routes are
// available to them, including customer-scoped voucher documents.
const _agentRoutes = {
  '/admin', '/admin/users', '/admin/items', '/admin/profile', '/admin/analytics',
  '/admin/users/customers/:id',
  '/admin/order/new', '/admin/order/new/:id', '/admin/order/new/:id/scan',
  '/admin/order/new/:id/search', '/admin/order/new/:id/pick/:itemId',
  '/admin/order/new/:id/item/:qr', '/admin/order/status/:id',
  '/admin/order/status/:id/edit',
  '/admin/order/status/:id/form',
};

int? _positiveId(String? value) {
  final id = int.tryParse(value ?? '');
  return id != null && id > 0 ? id : null;
}

final routerProvider = Provider<GoRouter>((ref) {
  final refreshListenable = ValueNotifier<int>(0);
  ref.listen(
    sessionProvider.select((s) => s?.user.role),
    (_, __) => refreshListenable.value++,
    fireImmediately: true,
  );

  return GoRouter(
    initialLocation: '/login',
    refreshListenable: refreshListenable,
    observers: [routeObserver],
    redirect: (context, state) {
      final session = ref.read(sessionProvider);
      final loggedIn = session != null;
      final location = state.matchedLocation;
      if (!loggedIn && location != '/login') return '/login';
      if (loggedIn && (location == '/login' || location == '/')) {
        return '/admin';
      }
      if (session?.user.role == 'AGENT') {
        final route = state.fullPath;
        final query = state.uri.queryParameters;
        final scopedLedger = _positiveId(query['ledger']) != null &&
            _positiveId(query['customer']) != null;
        final customerFinancialRoute = scopedLedger &&
            (route == '/admin/tally/ledger' ||
                (route == '/admin/tally/voucher/:id' &&
                    _positiveId(query['version']) != null));
        if ((!_agentRoutes.contains(route) && !customerFinancialRoute) ||
            (route == '/admin/profile' && query['tab'] != null &&
                query['tab'] != 'profile')) {
          return '/admin';
        }
      }
      if ((location == tallyConnectorSetupPath ||
              location == tallyWorkspacesPath ||
              location == '/admin/profile/tally/diagnostics' ||
              location.startsWith(tallyIncidentsPath)) &&
          session?.user.role != 'ADMIN') {
        return '/admin';
      }
      return null;
    },
    routes: [
      GoRoute(path: '/login', builder: (c, s) => const LoginScreen()),
      GoRoute(
        path: '/forgot-password',
        builder: (c, s) => const ForgotScreen(),
      ),
      GoRoute(
        path: '/reset-password/:token',
        builder: (c, s) => ResetScreen(
            token: Uri.decodeComponent(s.pathParameters['token'] ?? '')),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => shell,
        branches: [
          StatefulShellBranch(routes: [
            GoRoute(path: '/admin', builder: (c, s) => const DashboardScreen()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
                path: '/admin/users', builder: (c, s) => const UsersScreen()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
                path: '/admin/analytics',
                builder: (c, s) => const AnalyticsScreen()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
                path: '/admin/items', builder: (c, s) => const ItemsScreen()),
          ]),
        ],
      ),
      GoRoute(
        path: '/admin/profile',
        builder: (c, s) => ProfileScreen(
          initialTab: s.uri.queryParameters['tab'] ?? 'profile',
        ),
      ),
      GoRoute(
        path: '/admin/profile/categories',
        builder: (c, s) => const ItemCategoriesScreen(),
      ),
      GoRoute(
        path: '/admin/profile/tally',
        builder: (c, s) => const TallySettingsScreen(),
      ),
      GoRoute(
        path: '/admin/profile/tally/settings',
        builder: (c, s) => const TallySettingsScreen(advanced: true),
      ),
      GoRoute(
        path: '/admin/profile/tally/customers-agents',
        builder: (c, s) => const TallyCustomersAgentsScreen(),
      ),
      GoRoute(
        path: '/admin/profile/tally/unlinked',
        builder: (c, s) => TallyPage(
          title: 'Unlinked customers',
          body: TallyCustomerMappingScreen(
            connectionId:
                int.tryParse(s.uri.queryParameters['connection'] ?? ''),
            initiallyUnlinked: true,
          ),
        ),
      ),
      GoRoute(
        path: tallyConnectorSetupPath,
        builder: (c, s) => const TallyConnectorSetupScreen(),
      ),
      GoRoute(
        path: tallyWorkspacesPath,
        builder: (c, s) => const TallyWorkspaceScreen(),
      ),
      GoRoute(
        path: '/admin/profile/tally/status',
        builder: (c, s) => const TallySyncStatusScreen(),
      ),
      GoRoute(
        path: '/admin/profile/tally/diagnostics',
        builder: (c, s) => const TallyDiagnosticsScreen(),
      ),
      GoRoute(
        path: tallyIncidentsPath,
        builder: (c, s) => TallyIncidentsScreen(
          history: s.uri.queryParameters['history'] == 'true',
        ),
      ),
      GoRoute(
        path: '$tallyIncidentsPath/:incidentId',
        builder: (c, s) => TallyIncidentsScreen(
          incidentId: s.pathParameters['incidentId'],
          history: s.uri.queryParameters['history'] == 'true',
        ),
      ),
      GoRoute(
        path: '/admin/profile/tally/masters',
        builder: (c, s) => const TallyImportedMastersScreen(),
      ),
      GoRoute(
        path: '/admin/profile/tally/mapping',
        builder: (c, s) => const TallyCustomerMappingPage(),
      ),
      GoRoute(
        path: '/admin/profile/tally/agents',
        builder: (c, s) => const TallyAgentAssignmentScreen(),
      ),
      GoRoute(
        path: '/admin/profile/tally/stock',
        builder: (c, s) => const TallyStockMasterPage(),
      ),
      GoRoute(
        path: '/admin/profile/tally/accounting',
        builder: (c, s) => const TallyInvoiceSetupScreen(),
      ),
      GoRoute(
        path: '/admin/profile/tally/stock-mappings',
        builder: (c, s) => TallyStockMasterPage(
          connectionId: int.tryParse(s.uri.queryParameters['connection'] ?? ''),
        ),
      ),
      GoRoute(
        path: '/admin/profile/tally/rules',
        builder: (c, s) => TallyRuleConfigurationScreen(
          connectionId: int.tryParse(s.uri.queryParameters['connection'] ?? ''),
        ),
      ),
      GoRoute(
        path: '/admin/profile/tally/invoices',
        builder: (c, s) => const TallyInvoiceSyncScreen(),
      ),
      GoRoute(
        path: '/admin/profile/tally/ledgers',
        builder: (c, s) => const TallyLedgerSyncScreen(),
      ),
      GoRoute(
        path: '/admin/profile/tally/migration',
        builder: (c, s) => const TallyCustomerMigrationPage(),
      ),
      GoRoute(
        path: '/admin/profile/tally/logs',
        builder: (c, s) => const TallySyncLogsScreen(),
      ),
      GoRoute(
        path: '/admin/tally',
        builder: (c, s) => const TallyDataViewerScreen(),
      ),
      GoRoute(
        path: '/admin/tally/ledger',
        builder: (c, s) {
          if (ref.read(sessionProvider)?.user.role == 'AGENT') {
            final query = s.uri.queryParameters;
            return TallyFinancialDetailScope(
              child: TallyLedgerDetailScreen(ledger: {
                'id': _positiveId(query['ledger']),
                'expected_customer_id': _positiveId(query['customer']),
              }),
            );
          }
          final extra = s.extra as Map<String, dynamic>? ?? {};
          return TallyFinancialDetailScope(
            child: TallyLedgerDetailScreen(
              ledger: extra['ledger'] as Map<String, dynamic>? ?? {},
              outstanding: extra['outstanding'] as Map<String, dynamic>?,
            ),
          );
        },
      ),
      GoRoute(
        path: '/admin/tally/voucher/:id',
        builder: (c, s) {
          final id = int.tryParse(s.pathParameters['id'] ?? '') ?? 0;
          final query = s.uri.queryParameters;
          final ledger = int.tryParse(query['ledger'] ?? '');
          final version = int.tryParse(query['version'] ?? '');
          return TallyFinancialDetailScope(
            child: ledger != null && version != null
                ? VoucherDocumentScreen(
                    ledgerId: ledger,
                    voucherId: id,
                    version: version,
                    kind: query['kind'] ?? '',
                    customerId: int.tryParse(query['customer'] ?? ''))
                : TallyVoucherDetailScreen(
                    voucherId: id,
                    postedVersion: int.tryParse(query['postedVersion'] ?? ''),
                    voucher: s.extra as Map<String, dynamic>?),
          );
        },
      ),
      GoRoute(
        path: '/admin/tally/group/:id',
        builder: (c, s) => TallyGroupSettingsScreen(
          groupId: int.parse(s.pathParameters['id'] ?? '0'),
        ),
      ),
      GoRoute(
        path: '/admin/analytics/agents',
        builder: (c, s) => AgentAnalyticsScreen(
          from: s.uri.queryParameters['from'] ?? '',
          to: s.uri.queryParameters['to'] ?? '',
        ),
      ),
      GoRoute(
        path: '/admin/analytics/items',
        builder: (c, s) => ItemAnalyticsScreen(
          from: s.uri.queryParameters['from'] ?? '',
          to: s.uri.queryParameters['to'] ?? '',
        ),
      ),
      GoRoute(path: '/admin/summary', builder: (c, s) => const SummaryScreen()),
      GoRoute(
        path: '/admin/bulk-import',
        builder: (c, s) => const BulkImportScreen(),
      ),
      GoRoute(
        path: '/admin/users/customers/new',
        builder: (c, s) => const CustomerNewScreen(),
      ),
      GoRoute(
        path: '/admin/users/customers/:id',
        builder: (c, s) => CustomerDetailScreen(
          customerId: int.parse(s.pathParameters['id'] ?? '0'),
          profileOnly: s.uri.queryParameters['profile'] == '1',
        ),
      ),
      GoRoute(
        path: '/admin/users/agents/new',
        builder: (c, s) => const AgentNewScreen(),
      ),
      GoRoute(
        path: '/admin/users/agents/:id',
        builder: (c, s) => AgentDetailScreen(
            agentId: int.parse(s.pathParameters['id'] ?? '0')),
      ),
      GoRoute(
        path: '/admin/items/new',
        builder: (c, s) => const ItemWizardScreen(),
      ),
      GoRoute(
        path: '/admin/items/edit/:id',
        builder: (c, s) =>
            ItemEditScreen(itemId: int.parse(s.pathParameters['id'] ?? '0')),
      ),
      GoRoute(
        path: '/admin/items/ordered/:id',
        builder: (c, s) => OrderedItemsScreen(
          itemId: int.parse(s.pathParameters['id'] ?? '0'),
        ),
      ),
      GoRoute(
        path: '/admin/items/qr/:qr',
        builder: (c, s) => QrLabelScreen(qr: s.pathParameters['qr'] ?? ''),
      ),
      GoRoute(
        path: '/admin/items/qr-print',
        builder: (c, s) => QrPrintSelectScreen(
          itemId: int.tryParse(s.uri.queryParameters['item'] ?? ''),
        ),
      ),
      GoRoute(
        path: '/admin/order/new',
        builder: (c, s) => OrderCreateCustomerScreen(
          presetCustomerId:
              int.tryParse(s.uri.queryParameters['customer'] ?? ''),
        ),
      ),
      GoRoute(
        path: '/admin/order/new/:id',
        builder: (c, s) => OrderCreateScreen(
          customerId: int.parse(s.pathParameters['id'] ?? '0'),
        ),
      ),
      GoRoute(
        path: '/admin/order/new/:id/scan',
        builder: (c, s) => OrderCreateScannerScreen(
          customerId: int.parse(s.pathParameters['id'] ?? '0'),
        ),
      ),
      GoRoute(
        path: '/admin/order/new/:id/search',
        builder: (c, s) => OrderCreateSearchScreen(
          customerId: int.parse(s.pathParameters['id'] ?? '0'),
        ),
      ),
      GoRoute(
        path: '/admin/order/new/:id/pick/:itemId',
        builder: (c, s) => OrderCreateItemScreen(
          customerId: int.parse(s.pathParameters['id'] ?? '0'),
          itemId: int.parse(s.pathParameters['itemId'] ?? '0'),
        ),
      ),
      GoRoute(
        path: '/admin/order/new/:id/item/:qr',
        builder: (c, s) => OrderCreateItemScreen(
          customerId: int.parse(s.pathParameters['id'] ?? '0'),
          qr: Uri.decodeComponent(s.pathParameters['qr'] ?? ''),
        ),
      ),
      GoRoute(
        path: '/admin/order/status/:id',
        builder: (c, s) => OrderStatusScreen(
          orderId: int.parse(s.pathParameters['id'] ?? '0'),
        ),
        routes: [
          GoRoute(
            path: 'form',
            builder: (c, s) => OrderFormScreen(
              orderId: int.parse(s.pathParameters['id'] ?? '0'),
            ),
          ),
        ],
      ),
      GoRoute(
        path: '/admin/invoice/:id',
        builder: (c, s) => DispatchInvoiceReviewScreen(
          invoiceId: int.parse(s.pathParameters['id'] ?? '0'),
        ),
      ),
      GoRoute(
        path: '/admin/order/status/:id/edit',
        builder: (c, s) => OrderCreateScreen(
          customerId: 0,
          editOrderId: int.parse(s.pathParameters['id'] ?? '0'),
        ),
      ),
    ],
  );
});
