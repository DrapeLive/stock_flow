import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/sync/sync_signals.dart';
import 'package:stock_flow_admin/features/tally/tally_data_viewer_screen.dart';
import 'package:stock_flow_admin/features/tally/tally_customer_mapping_screen.dart';
import 'package:stock_flow_admin/features/tally/tally_voucher_detail_screen.dart';

import 'helpers.dart';

void main() {
  late ProviderContainer container;

  setUp(() async {
    await resetTestInfra();
    seedAdminSession();
    container = makeTestContainer();
    addTearDown(container.dispose);
    mockGet('/api/tally/connections/', body: [
      {'id': 41, 'name': 'Stock flow'},
    ]);
  });

  void mockTabs({int? connectionId, bool failGroups = false, Map<String, dynamic>? financialSummary,
      bool moreLedgers = false}) {
    final query = <String, dynamic>{
      'page': 1,
      'page_size': 500,
      if (connectionId != null) 'connection': connectionId,
    };
    const empty = {'count': 0, 'results': <dynamic>[]};
    mockGet('/api/tally/overview/', body: <String, dynamic>{});
    mockGet('/api/tally/agents/', body: <dynamic>[]);
    mockGet('/api/tally/invoice-sync/',
        query: {'page': 1, 'page_size': 500}, body: empty);
    mockGet('/api/tally/groups/',
        query: query,
        status: failGroups ? 500 : 200,
        body: failGroups ? {'detail': 'Groups unavailable'} : empty);
    mockGet('/api/tally/ledgers/', query: {...query, 'page_size': 50}, body: {
      'count': moreLedgers ? 2 : 1,
      'next': moreLedgers ? '/api/tally/ledgers/?page=2' : null,
      'results': [
        {
          'id': 7,
          'name': connectionId == null ? 'Synced ledger' : 'Filtered ledger',
          'group_path': 'Sundry Debtors',
          'is_customer': true
        },
      ],
    });
    mockGet('/api/tally/sync-requests/',
        query: {if (connectionId != null) 'connection': connectionId, 'page': 1, 'page_size': 20},
        body: empty);
    mockGet('/api/tally/sync-runs/', query: query, body: empty);
    mockGet('/api/tally/vouchers/', query: {...query, 'page_size': 50}, body: empty);
    mockGet('/api/tally/outstanding/customers/', query: query, body: empty);
    mockGet('/api/tally/outstanding/summary/',
        query: {if (connectionId != null) 'connection': connectionId},
        body: financialSummary ?? {'availability': 'UNAVAILABLE'});
  }

  testSessionWidgets('outstanding shows verified zero by currency and the failed latest attempt',
      (tester) async {
    useTallSurface(tester);
    mockTabs(financialSummary: {
      'availability': 'VERIFIED',
      'has_current_snapshot': true,
      'totals_by_currency': [
        {'currency': 'INR', 'receivable': '0.00', 'credit': '0.00'},
        {'currency': 'USD', 'receivable': '0.00', 'credit': '50.25'},
      ],
      'latest_attempt': {'diagnostic': 'currency_unverified', 'status': 'FAILED'},
    });
    await pumpScreen(tester, const TallyDataViewerScreen(), container);
    await tester.pumpAndSettle();
    final tab = find.widgetWithText(Tab, 'Outstanding');
    await tester.ensureVisible(tab);
    await tester.tap(tab);
    await tester.pumpAndSettle();
    expect(find.textContaining('INR 0.00 receivable · 0.00 credit'), findsOneWidget);
    expect(find.textContaining('USD 0.00 receivable · 50.25 credit'), findsOneWidget);
    expect(find.text('Verify the accounting currency before publishing.'), findsOneWidget);
    expect(find.text('Showing the last verified snapshot.'), findsOneWidget);
    expect(find.text('Bill-wise information unavailable'), findsOneWidget);
  });

  testSessionWidgets('visible outstanding totals refresh their verified coverage',
      (tester) async {
    useTallSurface(tester);
    final coverage = <String, dynamic>{
      'scope': 'PARTIAL',
      'verified_ledgers': 1,
      'eligible_ledgers': 5,
      'verified_by_currency': [
        {'currency': 'INR', 'receivable': '50.00'},
      ],
    };
    mockTabs(financialSummary: {'receivables_coverage': coverage});
    await pumpScreen(tester, const TallyDataViewerScreen(), container);
    await tester.pumpAndSettle();
    final tab = find.widgetWithText(Tab, 'Outstanding');
    await tester.ensureVisible(tab);
    await tester.tap(tab);
    await tester.pumpAndSettle();
    expect(find.textContaining('1 of 5 ledgers verified'), findsOneWidget);
    coverage['verified_ledgers'] = 3;
    SyncSignals.instance.financial.value++;
    await tester.pump(const Duration(milliseconds: 260));
    await tester.pumpAndSettle();
    expect(find.textContaining('3 of 5 ledgers verified'), findsOneWidget);
  });

  testSessionWidgets('voucher publication refreshes only the visible voucher tab',
      (tester) async {
    useTallSurface(tester);
    mockTabs();
    var reads = 0;
    var number = 'Published voucher';
    final requests = InterceptorsWrapper(onRequest: (request, handler) {
      if (request.path != '/api/tally/vouchers/' ||
          request.queryParameters['page_size'] != 50) {
        handler.next(request);
        return;
      }
      reads++;
      handler.resolve(Response(requestOptions: request, statusCode: 200, data: {
        'count': 1,
        'results': [{'id': 9, 'voucher_number': number}],
      }));
    });
    ApiClient.dio.interceptors.add(requests);
    addTearDown(() => ApiClient.dio.interceptors.remove(requests));
    await pumpScreen(tester, const TallyDataViewerScreen(), container);
    await tester.pumpAndSettle();
    final signal = SyncSignals.instance.vouchers;
    final initialReads = reads;
    signal.value = {9};
    await tester.pump(const Duration(milliseconds: 200));
    expect(reads, initialReads);
    final tab = find.widgetWithText(Tab, 'Vouchers');
    await tester.ensureVisible(tab);
    await tester.tap(tab);
    signal.value = {9};
    signal.value = {9};
    await tester.pumpAndSettle();
    expect(reads, initialReads + 1);
    expect(find.text('Published voucher'), findsOneWidget);

    number = 'Newly published voucher';
    final start = tester.binding.clock.now();
    signal.value = {9};
    signal.value = {9};
    final visible = find.text(number);
    for (var frame = 0; frame < 20 && visible.evaluate().isEmpty; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(visible, findsOneWidget);
    expect(reads, initialReads + 2);
    final elapsed = tester.binding.clock.now().difference(start).inMilliseconds;
    debugPrint('P07 signal to visible voucher list, simulated frame clock: ${elapsed}ms');
  });

  testSessionWidgets('open voucher detail reloads its own publication and hides after workspace changes',
      (tester) async {
    useTallSurface(tester);
    ApiClient.setWorkspace('11:dataset:15@1');
    var label = 'Previous verified entry';
    final documents = InterceptorsWrapper(onRequest: (request, handler) {
      if (request.path != '/api/tally/vouchers/9/') {
        handler.next(request);
        return;
      }
      handler.resolve(Response(requestOptions: request, statusCode: 200, data: {
        'entries': [{'ledger_name': label, 'amount': '10.00'}],
      }));
    });
    ApiClient.dio.interceptors.add(documents);
    addTearDown(() => ApiClient.dio.interceptors.remove(documents));
    await pumpScreen(tester, const TallyVoucherDetailScreen(voucherId: 9), container);
    await tester.pumpAndSettle();
    expect(find.text('Previous verified entry'), findsOneWidget);

    label = 'New verified entry';
    SyncSignals.instance.vouchers.value = {10};
    await tester.pumpAndSettle();
    expect(find.text('Previous verified entry'), findsOneWidget);
    expect(find.text('New verified entry'), findsNothing);

    SyncSignals.instance.vouchers.value = {9};
    await tester.pumpAndSettle();
    expect(find.text('New verified entry'), findsOneWidget);
    ApiClient.setWorkspace('11:dataset:16@2');
    await tester.pumpAndSettle();
    expect(find.text('New verified entry'), findsNothing);
    expect(find.text('Reopen this voucher in the current workspace.'), findsOneWidget);
  });

  testSessionWidgets('customer mapping includes nested customer ledger without GSTIN',
      (tester) async {
    useTallSurface(tester);
    mockGet('/api/tally/customer-mapping/', query: {
      'connection': 41,
      'page_size': 200
    }, body: {
      'customers': {'count': 0, 'results': <dynamic>[]},
      'ledgers': {
        'count': 1,
        'results': [
          {
            'id': 7,
            'name': 'Chennai customer',
            'party_type': 'CUSTOMER',
            'is_customer': true,
            'gstin': '',
            'customer_name': null,
            'group_path': 'Sundry Debtors/South/Chennai'
          }
        ],
      },
    });
    mockGet('/api/tally/ledgers/unmatched/', query: {
      'connection': 41,
      'page_size': 50
    }, body: {
      'count': 1,
      'results': <dynamic>[],
      'suggestions': [
        {
          'ledger_id': 7,
          'ledger_name': 'Chennai customer',
          'mapping_status': 'UNMATCHED',
          'suggestions': [
            {
              'customer_id': 3,
              'customer_name': 'Chennai customer',
              'evidence': ['name'],
            }
          ],
        }
      ],
    });
    await pumpScreen(
        tester, const TallyCustomerMappingScreen(connectionId: 41), container);
    await tester.pumpAndSettle();
    expect(find.text('Chennai customer'), findsWidgets);
    expect(find.text('Run GSTIN auto-match'), findsOneWidget);
    expect(find.text('Name match - review'), findsOneWidget);
    expect(find.text('Review & link'), findsOneWidget);
  });

  testSessionWidgets('voucher detail shows entries and bill allocations',
      (tester) async {
    useTallSurface(tester);
    mockGet('/api/tally/vouchers/9/', body: {
      'id': 9,
      'voucher_number': 'INV-9',
      'voucher_type': 'Sales',
      'voucher_date': '2026-08-01',
      'party_ledger_name': 'Chennai customer',
      'entries': [
        {
          'ledger_name': 'Sales Account',
          'amount': '1180.00',
          'bill_allocations': [
            {'bill_name': 'INV-9', 'bill_type': 'New Ref', 'amount': '1180.00'}
          ],
        }
      ],
    });
    await pumpScreen(
        tester, const TallyVoucherDetailScreen(voucherId: 9), container);
    await tester.pumpAndSettle();
    expect(find.text('Ledger entries'), findsOneWidget);
    expect(find.text('Sales Account'), findsOneWidget);
    expect(find.text('1180.00'), findsWidgets);
    expect(find.textContaining('INV-9'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testSessionWidgets('verified receipt keeps on-account and bill allocations separate',
      (tester) async {
    useTallSurface(tester);
    mockGet('/api/tally/vouchers/19/', body: {
      'id': 19,
      'voucher_number': 'REC-19',
      'financial_verification': 'VERIFIED_FINANCIAL',
      'financial_as_of': '2026-10-31T12:00:00Z',
      'financial_evidence': {
        'category': 'RECEIPT',
        'state': 'REGULAR',
        'currency': 'USD',
        'amount': '-600.50',
        'postings': [
          {
            'balance_type': 'CREDIT',
            'currency': 'USD',
            'amount': '-600.50',
            'allocations': [
              {'classification': 'AGAINST_BILL', 'amount': '-500.25'},
              {'classification': 'ON_ACCOUNT', 'amount': '-100.25'},
            ],
          },
        ],
      },
    });
    await pumpScreen(
        tester, const TallyVoucherDetailScreen(voucherId: 19), container);
    await tester.pumpAndSettle();
    expect(find.text('Verified financial history'), findsOneWidget);
    expect(find.text('2026-10-31T12:00:00Z'), findsOneWidget);
    expect(find.text('ON ACCOUNT'), findsOneWidget);
    expect(find.text('USD -500.25'), findsOneWidget);
    expect(find.text('USD -100.25'), findsOneWidget);
  });

  testSessionWidgets('ledgers remain visible when another Tally endpoint fails',
      (tester) async {
    useTallSurface(tester);
    mockTabs(failGroups: true);
    await pumpScreen(tester, const TallyDataViewerScreen(), container);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ledgers'));
    await tester.pumpAndSettle();

    expect(find.text('Synced ledger'), findsOneWidget);
    expect(find.textContaining('Groups unavailable'), findsOneWidget);
    expect(find.byTooltip('Refresh Tally data'), findsOneWidget);
  });

  testSessionWidgets('company selection uses its backend ID instead of list position',
      (tester) async {
    useTallSurface(tester);
    mockTabs();
    mockTabs(connectionId: 41);
    await pumpScreen(tester, const TallyDataViewerScreen(), container);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ledgers'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All Connections').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stock flow').last);
    await tester.pumpAndSettle();

    expect(find.text('Filtered ledger'), findsOneWidget);
    expect(find.text('Synced ledger'), findsNothing);
    expect(find.textContaining('Network error'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testSessionWidgets('refreshes visible ledgers when the connector completes a sync',
      (tester) async {
    useTallSurface(tester);
    ApiClient.setToken('test-access');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    mockTabs();
    await pumpScreen(tester, const TallyDataViewerScreen(), container);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ledgers'));
    await tester.pumpAndSettle();
    expect(find.text('Synced ledger'), findsOneWidget);

    mockGet('/api/tally/sync-runs/',
        query: {'status': 'COMPLETED', 'page': 1, 'page_size': 1},
        body: {
          'results': [
            {'sync_id': 'latest-completed-publication'},
          ],
        });
    mockGet('/api/tally/ledgers/', query: {'page': 1, 'page_size': 50}, body: {
      'count': 1,
      'results': [
        {'id': 8, 'name': 'Ledger from latest sync', 'is_customer': true},
      ],
    });

    await tester.pump(const Duration(seconds: 15));
    await tester.pumpAndSettle();
    expect(find.text('Ledger from latest sync'), findsOneWidget);
    expect(find.text('Synced ledger'), findsNothing);
  });

  testSessionWidgets('load more appends the next ledger page', (tester) async {
    useTallSurface(tester);
    mockTabs(moreLedgers: true);
    mockGet('/api/tally/ledgers/', query: {'page': 2, 'page_size': 50}, body: {
      'count': 2,
      'results': [{'id': 8, 'name': 'Later ledger'}],
    });
    await pumpScreen(tester, const TallyDataViewerScreen(), container);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ledgers'));
    await tester.pumpAndSettle();
    expect(find.text('1 of 2 ledgers'), findsOneWidget);
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(find.text('Synced ledger'), findsOneWidget);
    expect(find.text('Later ledger'), findsOneWidget);
    expect(find.text('2 of 2 ledgers'), findsOneWidget);
    expect(find.text('Load more'), findsNothing);
  });

  testSessionWidgets('voucher pages append and search restarts pagination',
      (tester) async {
    useTallSurface(tester);
    mockTabs();
    mockGet('/api/tally/vouchers/', query: {'page': 1, 'page_size': 50}, body: {
      'count': 2,
      'next': '/api/tally/vouchers/?page=2',
      'results': [{'id': 1, 'voucher_number': 'V-100'}],
    });
    mockGet('/api/tally/vouchers/', query: {'page': 2, 'page_size': 50}, body: {
      'count': 2,
      'next': null,
      'results': [{'id': 2, 'voucher_number': 'V-101'}],
    });
    mockGet('/api/tally/vouchers/',
        query: {'search': 'V-101', 'page': 1, 'page_size': 50},
        body: {
          'count': 1,
          'results': [{'id': 2, 'voucher_number': 'V-101'}],
        });
    await pumpScreen(tester, const TallyDataViewerScreen(), container);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, 'Vouchers'));
    await tester.pumpAndSettle();
    expect(find.text('1 of 2 vouchers'), findsOneWidget);
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(find.text('V-100'), findsOneWidget);
    expect(find.text('V-101'), findsOneWidget);
    expect(find.text('2 of 2 vouchers'), findsOneWidget);
    expect(find.text('Load more'), findsNothing);

    final search = find.widgetWithText(TextField, 'Search vouchers...');
    await tester.enterText(search, 'V-101');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('V-100'), findsNothing);
    expect(find.text('1 of 1 vouchers'), findsOneWidget);
  });
}
