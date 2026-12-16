import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:stock_flow_admin/features/tally/tally_imported_masters_screen.dart';
import 'package:stock_flow_admin/features/tally/tally_ledger_detail_screen.dart';
import 'package:stock_flow_admin/features/tally/tally_ui.dart';
import 'package:stock_flow_admin/features/tally/voucher_document_screen.dart';

import 'helpers.dart';

Future<void> openMasterSection(WidgetTester tester, String title) async {
  if (find.widgetWithText(AppBar, 'Imported Masters').evaluate().isEmpty) {
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
  }
  final card = find.widgetWithText(TallyMetricCard, title);
  await tester.ensureVisible(card);
  await tester.tap(card);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() async {
    await resetTestInfra();
    seedAdminSession();
    mockGet('/api/tally/connections/', body: [
      {'id': 41, 'name': 'Tally A', 'period_start': '2026-04-01'}
    ]);
    mockGet('/api/tally/sync-requests/', query: {
      'connection': 41,
      'page': 1,
      'page_size': 20,
    }, body: {
      'results': []
    });
    mockGet('/api/tally/customer-groups/', query: {
      'connection': 41
    }, body: {
      'results': [
        {
          'id': 5,
          'name': 'Kerala',
          'customers': [
            {
              'id': 7,
              'name': 'ABC Textiles',
              'gst': '',
              'import_status': 'ACTIVE',
              'ledger': 19,
              'group': 5,
            }
          ]
        },
        {
          'id': 4,
          'name': 'Sundry Debtors',
          'customers': [
            {'id': 7, 'name': 'ABC Textiles', 'ledger': 19, 'group': 5}
          ],
        },
      ]
    });
    mockGet('/api/tally/stock-masters/', query: {
      'connection': 41,
      'page_size': 500
    }, body: {
      'count': 2,
      'results': [
        {'id': 1, 'name': 'Shirt', 'hsn': '6109', 'unit': 'pcs'},
        {'id': 2, 'name': 'Trouser', 'hsn': '6203', 'unit': 'pcs'}
      ]
    });
    mockGet('/api/tally/groups/', query: {
      'connection': 41,
      'page': 1,
      'page_size': 500
    }, body: {
      'count': 1,
      'results': [
        {
          'id': 5,
          'name': 'Kerala',
          'path': 'Sundry/Kerala',
          'customer_count': 1,
          'assigned_agents': <dynamic>[]
        }
      ]
    });
    mockGet('/api/tally/units/', query: {
      'connection': 41,
      'page_size': 500,
    }, body: {
      'results': [
        {'id': 1, 'name': 'pcs', 'formal_name': 'Pieces'},
        {'id': 2, 'name': 'box', 'formal_name': 'Box'},
      ],
    });
  });

  testSessionWidgets('imported masters shows customers, stock, groups and units',
      (tester) async {
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyImportedMastersScreen(), container);
    await tester.pumpAndSettle();

    await openMasterSection(tester, 'Customers');
    expect(find.text('ABC Textiles'), findsOneWidget);

    await openMasterSection(tester, 'Stock Items');
    await tester.pumpAndSettle();
    expect(find.text('Shirt'), findsOneWidget);
    expect(find.textContaining('Unit pcs'), findsNWidgets(2));

    await openMasterSection(tester, 'Groups');
    await tester.pumpAndSettle();
    expect(find.text('Sundry/Kerala'), findsOneWidget);
    expect(find.text('1 customers'), findsOneWidget);

    await openMasterSection(tester, 'Units');
    await tester.pumpAndSettle();
    expect(find.text('pcs'), findsOneWidget);
    expect(find.text('Pieces'), findsOneWidget);
    expect(find.text('box'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testSessionWidgets('search filters imported stock', (tester) async {
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyImportedMastersScreen(), container);
    await tester.pumpAndSettle();

    await openMasterSection(tester, 'Stock Items');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'shirt');
    await tester.pumpAndSettle();
    expect(find.text('Shirt'), findsOneWidget);
    expect(find.text('Trouser'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testSessionWidgets('imported master sections fit a phone width with company context',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyImportedMastersScreen(), container);
    await tester.pumpAndSettle();

    await openMasterSection(tester, 'Customers');
    expect(find.text('Tally A'), findsOneWidget);
    expect(find.text('Financial year 2026–27'), findsOneWidget);
    expect(find.text('Search customers, GSTIN or group'), findsOneWidget);
    expect(find.text('ABC Textiles'), findsOneWidget);
    expect(find.text('Active'), findsWidgets);
    expect(tester.takeException(), isNull);

    await openMasterSection(tester, 'Stock Items');
    expect(find.text('Search stock items, unit or group'), findsOneWidget);
    expect(find.text('Shirt'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await openMasterSection(tester, 'Groups');
    expect(find.text('Search groups or assignments'), findsOneWidget);
    expect(find.text('Sundry/Kerala'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await openMasterSection(tester, 'Units');
    expect(find.text('Search units'), findsOneWidget);
    expect(find.text('pcs'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final linked in [true, false]) {
    testSessionWidgets(
        'opens the exact customer ledger when the link is current ($linked)',
        (tester) async {
      useTallSurface(tester);
      mockGet('/api/tally/ledgers/19/', body: {
        'id': 19,
        'name': 'ABC Ledger',
        'customer': linked ? 7 : 8,
        'customer_name': linked ? 'ABC Textiles' : 'A different customer',
        'ledger_balance': {'currency': 'INR', 'as_of': '2026-11-01'},
        'signed_closing_balance': '-420.00',
      });
      mockGet('/api/tally/ledgers/19/statement/',
          query: {'page': 1, 'category': 'all', 'customer': 7},
          status: linked ? 200 : 404,
          body: linked
              ? {
                  'count': 1,
                  'ledger_name': 'ABC Ledger',
                  'customer': {'name': 'ABC Textiles'},
                  'summary': {'currency': 'INR', 'closing': '-419.00'},
                  'source': {
                    'capture_id': 'fixture',
                    'period_start': '2026-04-01',
                    'period_end': '2026-11-01'
                  },
                  'period': {'from': '2026-04-01', 'to': '2026-11-01'},
                  'results': [
                    {
                      'id': 23,
                      'version': 31,
                      'kind': 'capture',
                      'state': 'REGULAR',
                      'category': 'journals',
                      'voucher_date': '2026-09-01',
                      'voucher_type': 'Journal',
                      'voucher_number': 'JV-214',
                      'currency': 'INR',
                      'debit': '420.00',
                      'credit': '0.00',
                      'counterparties': ['Sales ledger'],
                    }
                  ],
                }
              : {'detail': 'Not found.'});
      mockGet('/api/tally/ledgers/19/vouchers/23/', query: {
        'kind': 'capture',
        'version': 31,
        'customer': 7
      }, body: {
        'voucher_number': 'JV-214',
        'voucher_date': '2026-09-01',
        'postings': [
          {
            'ledger_name': 'ABC Ledger',
            'currency': 'INR',
            'debit': '420.00',
            'credit': '0.00'
          },
          {
            'ledger_name': 'Sales ledger',
            'currency': 'INR',
            'debit': '0.00',
            'credit': '420.00'
          },
        ],
      });
      final container = makeTestContainer();
      addTearDown(container.dispose);
      final router = GoRouter(routes: [
        GoRoute(
            path: '/', builder: (_, __) => const TallyImportedMastersScreen()),
        GoRoute(
            path: '/admin/tally/ledger',
            builder: (_, state) {
              final extra = state.extra! as Map<String, dynamic>;
              return TallyLedgerDetailScreen(
                  ledger: extra['ledger'] as Map<String, dynamic>);
            }),
        GoRoute(
            path: '/admin/tally/voucher/:id',
            builder: (_, state) {
              final query = state.uri.queryParameters;
              return VoucherDocumentScreen(
                voucherId: int.parse(state.pathParameters['id']!),
                ledgerId: int.parse(query['ledger']!),
                version: int.parse(query['version']!),
                kind: query['kind']!,
                customerId: int.parse(query['customer']!),
              );
            }),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ));
      await tester.pumpAndSettle();
      await openMasterSection(tester, 'Customers');
      expect(find.text('ABC Textiles'), findsOneWidget);
      expect(find.textContaining('Kerala'), findsOneWidget);
      await tester.tap(find.text('ABC Textiles'));
      await tester.pumpAndSettle();
      if (linked) {
        expect(find.text('Customer Ledger'), findsOneWidget);
        expect(find.text('₹419 Dr'), findsOneWidget);
        expect(find.text('₹420'), findsOneWidget);
        await tester.tap(find.byTooltip('Customer ledger options'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Customer finances'));
        await tester.pumpAndSettle();
        expect(find.text('Tally ledger: ABC Ledger'), findsOneWidget);
        router.pop();
        await tester.pumpAndSettle();
        await tester.tap(find.text('JV-214'));
        await tester.pumpAndSettle();
        expect(find.text('Ledger entries'), findsOneWidget);
        expect(find.text('Sales ledger'), findsOneWidget);
      } else {
        expect(find.text('Not found.'), findsOneWidget);
        expect(find.text('JV-214'), findsNothing);
        expect(find.text('A different customer'), findsNothing);
      }
    });
  }

  testSessionWidgets('explains empty stock and units in ledger-only qualification',
      (tester) async {
    mockGet('/api/tally/connections/', body: [
      {'id': 41, 'name': 'Tally A', 'master_profile': 'TALLY_XML_CUSTOMERS_V1'}
    ]);
    mockGet('/api/tally/stock-masters/', query: {
      'connection': 41,
      'page_size': 500,
    }, body: {
      'count': 0,
      'results': []
    });
    mockGet('/api/tally/units/', query: {
      'connection': 41,
      'page_size': 500,
    }, body: {
      'count': 0,
      'results': []
    });
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyImportedMastersScreen(), container);
    await tester.pumpAndSettle();
    await openMasterSection(tester, 'Stock Items');
    await tester.pumpAndSettle();
    expect(
        find.textContaining(
            'Stock items require a verified full master import'),
        findsOneWidget);
    await openMasterSection(tester, 'Units');
    await tester.pumpAndSettle();
    expect(find.textContaining('Units require a verified full master import'),
        findsOneWidget);
  });

  testSessionWidgets('shows the verified catalog without stock tax fields',
      (tester) async {
    mockGet('/api/tally/connections/', body: [
      {
        'id': 41,
        'name': 'Tally A',
        'master_profile': 'TALLY_XML_CUSTOMER_CATALOG_V1'
      }
    ]);
    const params = {'connection': 41, 'page_size': 500, 'catalog': 'true'};
    mockGet('/api/tally/stock-masters/', query: params, body: {
      'count': 1,
      'results': [
        {
          'name': 'Catalog shirt',
          'unit': 'pcs',
          'parent_group': 'Shirts',
          'catalog_only': true
        }
      ],
    });
    mockGet('/api/tally/units/', query: params, body: {
      'results': [
        {'name': 'pcs', 'formal_name': 'Pieces', 'catalog_only': true}
      ],
    });
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyImportedMastersScreen(), container);
    await tester.pumpAndSettle();
    await openMasterSection(tester, 'Stock Items');
    await tester.pumpAndSettle();
    expect(find.text('Catalog shirt'), findsOneWidget);
    expect(find.textContaining('Catalog only'), findsOneWidget);
    expect(find.textContaining('GST'), findsNothing);
    await openMasterSection(tester, 'Units');
    await tester.pumpAndSettle();
    expect(find.text('Pieces'), findsOneWidget);
  });
}
