import 'package:dio/dio.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/sync/sync_client.dart';
import 'package:stock_flow_admin/core/sync/sync_event.dart';
import 'package:stock_flow_admin/core/sync/sync_signals.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http_mock_adapter/http_mock_adapter.dart' show Matchers;
import 'package:stock_flow_admin/features/orders/dispatch_invoice_review_screen.dart';
import 'package:stock_flow_admin/features/tally/tally_accounting_controls.dart';
import 'helpers.dart';

void main() {
  const workspace = '42:dataset:7@2';
  late ProviderContainer container;
  setUp(() async {
    await resetTestInfra();
    ApiClient.setWorkspace(workspace);
    seedAdminSession();
    container = makeTestContainer();
    addTearDown(container.dispose);
  });

  Map<String, dynamic> invoice(String status, {String review = 'APPROVED'}) => {
        'id': 1,
        'invoice_number': 'INV-1',
        'customer_name': 'Customer',
        'dispatch_order': 2,
        'review_status': review,
        'subtotal': '100.00',
        'discount': '0.00',
        'tax': '5.00',
        'total': '105.00',
        'amount_in_words': 'One Hundred and Five Rupees Only',
        'grouped_lines': [
          {
            'rate': '50.00',
            'quantity_pieces': 2,
            'amount': '100.00',
            'stock_item_description': 'Shirts',
            'hsn': '6205',
            'stock_mapping_status': 'VERIFIED',
            'original_items': [
              {'item_name': 'Design A', 'quantity_pieces': 1},
              {'item_name': 'Design B', 'quantity_pieces': 1},
            ],
          }
        ],
        'tally_mapping': <String, dynamic>{
          'connection_id': 41,
          'ledger_id': 7,
          'ledger_name': 'Customer',
          'invoice_representation': 'INVENTORY',
          'job_id': 9,
          'status': status,
          'eligible': true,
          'outbound_writes_enabled': true,
          'reconciliation_status': '',
          'tally_voucher_number': '',
        },
      };

  testWidgets('review shows one price line and preserves its original designs',
      (tester) async {
    useTallSurface(tester);
    mockGet('/api/orders/invoices/1/', body: invoice('NOT_QUEUED'));
    await pumpScreen(
        tester, const DispatchInvoiceReviewScreen(invoiceId: 1), container);
    await tester.pumpAndSettle();
    expect(find.byType(Table), findsOneWidget);
    expect(find.text('Qty'), findsOneWidget);
    expect(find.text('One Hundred and Five Rupees Only'), findsOneWidget);
    await tester.tap(find.text('Tally details'));
    await tester.pumpAndSettle();
    expect(find.text('Item Invoice'), findsOneWidget);
    expect(find.textContaining('Design A'), findsOneWidget);
    expect(find.textContaining('Design B'), findsOneWidget);
  });

  testWidgets('standalone invoice shows the sale without accounting setup',
      (tester) async {
    useTallSurface(tester);
    final local = invoice('NOT_QUEUED', review: 'AWAITING_REVIEW')
      ..['operating_mode'] = 'STANDALONE'
      ..['tally_mapping'] = null;
    mockGet('/api/orders/invoices/1/', body: local);
    await pumpScreen(
        tester, const DispatchInvoiceReviewScreen(invoiceId: 1), container);
    await tester.pumpAndSettle();
    expect(find.text('INV-1'), findsOneWidget);
    expect(find.text('Grand total'), findsOneWidget);
    expect(find.text('Accounting Readiness'), findsNothing);
    expect(find.text('Open Customer Mapping'), findsNothing);
    expect(find.text('Approve in StockFlow'), findsNothing);
  });

  testWidgets('an open invoice follows its queue and clears on a workspace switch',
      (tester) async {
    useTallSurface(tester);
    const path = '/api/orders/invoices/1/';
    mockGet(path, body: invoice('NOT_QUEUED'));
    await pumpScreen(
        tester, const DispatchInvoiceReviewScreen(invoiceId: 1), container);
    await tester.pumpAndSettle();
    mockGet(path, body: invoice('QUEUED'));
    SyncSignals.instance.invoice.value = const SyncEvent(
        eventId: 'queue-1', sequence: 1, entity: 'invoice', entityId: 1,
        action: 'updated', scope: 'administrators');
    await tester.pumpAndSettle();
    expect(find.text('Tally sync: Sync Queued'), findsOneWidget);
    ApiClient.setWorkspace('42:dataset:8@3');
    await tester.pumpAndSettle();
    expect(find.text('INV-1'), findsNothing);
    expect(find.text('Reopen this invoice in the current workspace.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('held Optional Sales intent is shown as prepared',
      (tester) async {
    useTallSurface(tester);
    final prepared = invoice('VALIDATION_ONLY');
    (prepared['tally_mapping'] as Map<String, dynamic>).addAll({
      'outbound_writes_enabled': false,
      'can_prepare': false,
      'prepared': true,
      'sync_intent': 'OPTIONAL',
    });
    mockGet('/api/orders/invoices/1/', body: prepared);
    await pumpScreen(
        tester, const DispatchInvoiceReviewScreen(invoiceId: 1), container);
    await tester.pumpAndSettle();
    expect(find.text('Optional Sales prepared. Tally writes are held.'),
        findsOneWidget);
    expect(find.text('Tally sync: Sending on hold'), findsOneWidget);
    expect(find.text('Tally invoice number: Pending'), findsOneWidget);
    expect(find.text('Prepare Optional Sales'), findsNothing);
    expect(find.textContaining('Synced and Verified'), findsNothing);
  });

  for (final status in ['PROCESSING', 'NEEDS_REVIEW']) {
    testWidgets('financial change refreshes a $status voucher', (tester) async {
      useTallSurface(tester);
      mockGet('/api/orders/invoices/1/', body: invoice(status));
      await pumpScreen(
          tester, const DispatchInvoiceReviewScreen(invoiceId: 1), container);
      await tester.pumpAndSettle();
      expect(find.text('Tally invoice number: Pending'), findsOneWidget);

      final verified = invoice('OPTIONAL_PENDING');
      (verified['tally_mapping'] as Map<String, dynamic>).addAll({
        'reconciliation_status': 'OPTIONAL_PENDING',
        'tally_voucher_number': 'TALLY-42',
      });
      mockGet('/api/orders/invoices/1/', body: verified);
      SyncSignals.instance.financial.value++;
      await tester.pumpAndSettle();
      expect(find.text('Tally invoice number: TALLY-42'), findsOneWidget);
      expect(find.textContaining('Optional Voucher Pending Finalization'),
          findsOneWidget);
    });
  }

  testWidgets('reviewed draft is approved and queued by one Sync to Tally tap',
      (tester) async {
    final approved = invoice('NOT_QUEUED', review: 'AWAITING_REVIEW')
      ..['tally_invoice_date'] = '2026-11-01';
    (approved['tally_mapping'] as Map<String, dynamic>).addAll({
      'outbound_writes_enabled': false,
      'can_send_optional': true,
      'reviewed_draft': 'frozen-draft',
    });
    mockGet('/api/orders/invoices/1/', body: approved);
    var requests = 0;
    dioAdapter.onPost(
      '/api/tally/invoice-sync/',
      (server) => server.reply(200, {'status': 'QUEUED'}),
      data: const JsonBody(
          {'invoice': 1, 'execute': true, 'reviewed_draft': 'frozen-draft'}),
    );
    ApiClient.dio.interceptors.add(InterceptorsWrapper(onResponse: (res, next) {
      if (res.requestOptions.path == '/api/tally/invoice-sync/') {
        expect(res.requestOptions.headers['X-StockFlow-Workspace'], workspace);
        expect(
            res.requestOptions.headers['X-StockFlow-Commercial-Protocol'], '2');
        requests++;
        mockGet('/api/orders/invoices/1/', body: invoice('QUEUED'));
      }
      next.next(res);
    }));
    await pumpScreen(
        tester, const DispatchInvoiceReviewScreen(invoiceId: 1), container);
    await tester.pumpAndSettle();
    final send = find.text('Sync to Tally').hitTestable();
    expect(send, findsOneWidget);
    expect(find.text('01/11/2026'), findsOneWidget);
    expect(find.text('Approve in StockFlow'), findsNothing);
    expect(requests, 0);
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(find.text('Waiting for the Windows connector.').hitTestable(),
        findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets(
      'one tap saves a prepared invoice while company execution is unavailable',
      (tester) async {
    final prepared = invoice('NOT_QUEUED', review: 'AWAITING_REVIEW');
    (prepared['tally_mapping'] as Map<String, dynamic>).addAll({
      'outbound_writes_enabled': false,
      'can_request_optional': true,
      'reviewed_draft': 'frozen-draft',
    });
    final waiting = invoice('WAITING_COMPANY_SETUP', review: 'AWAITING_REVIEW');
    (waiting['tally_mapping'] as Map<String, dynamic>).addAll({
      'outbound_writes_enabled': false,
      'reviewed_draft': 'frozen-draft',
    });
    mockGet('/api/orders/invoices/1/', body: prepared);
    dioAdapter.onPost(
      '/api/tally/invoice-sync/',
      (server) => server.reply(202, {'status': 'WAITING_COMPANY_SETUP'}),
      data: const JsonBody(
          {'invoice': 1, 'execute': true, 'reviewed_draft': 'frozen-draft'}),
    );
    ApiClient.dio.interceptors.add(InterceptorsWrapper(onResponse: (res, next) {
      if (res.requestOptions.path == '/api/tally/invoice-sync/') {
        mockGet('/api/orders/invoices/1/', body: waiting);
      }
      next.next(res);
    }));
    await pumpScreen(
        tester, const DispatchInvoiceReviewScreen(invoiceId: 1), container);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sync to Tally'));
    await tester.pumpAndSettle();
    expect(
        find.text('Waiting for company setup.').hitTestable(), findsOneWidget);
    expect(find.text('Sync to Tally'), findsNothing);
    expect(find.text('Approve in StockFlow'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets(
      'a held request can be sent by the user once the backend enables sending',
      (tester) async {
    final waiting = invoice('WAITING_COMPANY_SETUP', review: 'AWAITING_REVIEW');
    (waiting['tally_mapping'] as Map<String, dynamic>).addAll({
      'outbound_writes_enabled': false,
      'can_send_optional': true,
      'reviewed_draft': 'authorized-draft',
    });
    mockGet('/api/orders/invoices/1/', body: waiting);
    var submits = 0;
    dioAdapter.onPost(
      '/api/tally/invoice-sync/',
      (server) => server.reply(200, {'status': 'QUEUED'}),
      data: const JsonBody({
        'invoice': 1,
        'execute': true,
        'reviewed_draft': 'authorized-draft'
      }),
    );
    ApiClient.dio.interceptors.add(InterceptorsWrapper(onResponse: (res, next) {
      if (res.requestOptions.path == '/api/tally/invoice-sync/') {
        submits++;
        mockGet('/api/orders/invoices/1/', body: invoice('QUEUED'));
      }
      next.next(res);
    }));
    await pumpScreen(
        tester, const DispatchInvoiceReviewScreen(invoiceId: 1), container);
    await tester.pumpAndSettle();
    expect(submits, 0);
    await tester.tap(find.text('Sync to Tally').hitTestable());
    await tester.pumpAndSettle();
    expect(submits, 1);
    expect(find.text('Waiting for the Windows connector.').hitTestable(),
        findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets(
      'Regular voucher review shows the observed number and discrepancy',
      (tester) async {
    useTallSurface(tester);
    final regular = invoice('NEEDS_REVIEW');
    (regular['tally_mapping'] as Map<String, dynamic>).addAll({
      'readback_available': false,
      'outbound_writes_enabled': false,
      'observation': {
        'outcome': 'ACCOUNTING_DISCREPANCY',
        'observed_optional': false,
        'observed_number': 'MOCK-89',
        'number_verified': false,
        'fields': ['tax_allocations'],
      },
    });
    mockGet('/api/orders/invoices/1/', body: regular);
    await pumpScreen(
        tester, const DispatchInvoiceReviewScreen(invoiceId: 1), container);
    await tester.pumpAndSettle();
    expect(find.text('INV-1'), findsOneWidget);
    expect(find.text('Observed Tally number: MOCK-89'), findsOneWidget);
    expect(find.textContaining('Regularized with accounting discrepancy'),
        findsOneWidget);
    expect(find.text('Accounting fields to review: tax_allocations'),
        findsOneWidget);
    expect(find.text('Check Tally for Invoice'), findsNothing);
  });

  testWidgets(
      'Gateway error checks the existing Optional send without resending',
      (tester) async {
    useTallSurface(tester);
    final approved = invoice('VALIDATION_ONLY');
    (approved['tally_mapping'] as Map<String, dynamic>)
        .addAll({'outbound_writes_enabled': false, 'can_send_optional': true});
    mockGet('/api/orders/invoices/1/', body: approved);
    var sends = 0;
    dioAdapter.onPost(
      '/api/tally/invoice-sync/',
      (server) => server.reply(502, 'Bad Gateway'),
      data: const JsonBody({'invoice': 1, 'execute': true}),
    );
    ApiClient.dio.interceptors.add(InterceptorsWrapper(onError: (error, next) {
      if (error.requestOptions.path == '/api/tally/invoice-sync/') {
        sends++;
        mockGet('/api/orders/invoices/1/', body: 'Bad Gateway', status: 502);
      }
      next.next(error);
    }));
    await pumpScreen(
        tester, const DispatchInvoiceReviewScreen(invoiceId: 1), container);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sync to Tally'));
    await tester.pumpAndSettle();
    expect(find.text('Checking invoice send status…'), findsOneWidget);
    expect(find.text('Sync to Tally'), findsNothing);

    final verified = invoice('OPTIONAL_PENDING');
    (verified['tally_mapping'] as Map<String, dynamic>).addAll({
      'optional_verified': true,
      'outbound_writes_enabled': false,
      'tally_voucher_number': 'FY2627KER124',
    });
    mockGet('/api/orders/invoices/1/', body: verified);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(sends, 1);
    expect(find.text('Tally Optional voucher number: FY2627KER124'),
        findsOneWidget);
    expect(find.text('Checking invoice send status…'), findsNothing);
  });

  testWidgets('unknown outcome requests a read-only check', (tester) async {
    useTallSurface(tester);
    mockGet('/api/orders/invoices/1/', body: invoice('NEEDS_REVIEW'));
    var checked = false;
    mockPost('/api/tally/invoice-sync/9/retry/', body: {'status': 'QUEUED'});
    ApiClient.dio.interceptors
        .add(InterceptorsWrapper(onRequest: (options, handler) {
      if (options.path == '/api/tally/invoice-sync/9/retry/') {
        expect(options.data, {'reconcile_only': true});
        checked = true;
      }
      handler.next(options);
    }));
    await pumpScreen(
        tester, const DispatchInvoiceReviewScreen(invoiceId: 1), container);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Check Tally for Invoice'));
    await tester.tap(find.text('Check Tally for Invoice'));
    await tester.pumpAndSettle();
    expect(checked, isTrue);
  });

  testWidgets('verified Optional readback awaits accountant regularization',
      (tester) async {
    useTallSurface(tester);
    final optional = invoice('OPTIONAL_PENDING');
    (optional['tally_mapping'] as Map<String, dynamic>).addAll({
      'optional_verified': true,
      'readback_available': false,
      'tally_voucher_number': 'MOCK-52',
      'outbound_writes_enabled': false,
    });
    mockGet('/api/orders/invoices/1/', body: optional);
    await pumpScreen(
        tester, const DispatchInvoiceReviewScreen(invoiceId: 1), container);
    await tester.pumpAndSettle();
    expect(
        find.text(
            'Optional voucher verified. Awaiting accountant regularization in Tally.'),
        findsOneWidget);
    expect(find.text('Tally Optional voucher number: MOCK-52'), findsOneWidget);
    expect(find.text('Check Tally for Invoice'), findsNothing);
    expect(find.textContaining('Synced and Verified'), findsNothing);
  });

  testWidgets(
      'review recovers a failed workspace check and sends scoped approval',
      (tester) async {
    useTallSurface(tester);
    ApiClient.setToken(null);
    ApiClient.setToken('test-access');
    mockGet('/api/sync/state/', status: 503);
    await tester.runAsync(SyncClient.instance.confirmCommercialWorkspace);
    expect(ApiClient.workspace, isNull);
    final awaiting = invoice('NOT_QUEUED', review: 'AWAITING_REVIEW');
    (awaiting['tally_mapping'] as Map)['outbound_writes_enabled'] = false;
    mockGet('/api/orders/invoices/1/', body: awaiting);
    mockGet('/api/tally/invoices/1/readiness/',
        query: {'connection': 41},
        body: {'ready': true, 'blocking': [], 'warnings': []});
    mockPost('/api/orders/invoices/1/', body: invoice('QUEUED'));
    ApiClient.dio.interceptors.add(InterceptorsWrapper(onResponse: (res, next) {
      final request = res.requestOptions;
      if (request.method == 'POST' &&
          request.path == '/api/orders/invoices/1/') {
        expect(request.headers['X-StockFlow-Workspace'], workspace);
        expect(request.headers['X-StockFlow-Commercial-Protocol'], '2');
      }
      next.next(res);
    }));
    await pumpScreen(
        tester, const DispatchInvoiceReviewScreen(invoiceId: 1), container);
    await tester.pumpAndSettle();
    expect(find.text('Approve in StockFlow'), findsNothing);
    mockGet('/api/sync/state/',
        body: {'company_id': 42, 'workspace': 'dataset:7@2'});
    await tester.tap(find.text('Reconnect to approve or send'));
    await tester.pumpAndSettle();
    final approve = find.text('Approve in StockFlow').hitTestable();
    expect(approve, findsOneWidget);
    expect(find.text('Sending to Tally is unavailable for this invoice.'),
        findsNothing);
    mockGet('/api/orders/invoices/1/', body: invoice('QUEUED'));
    await tester.tap(approve);
    await tester.pumpAndSettle();
    final synced = invoice('SYNCED');
    (synced['tally_mapping'] as Map)['tally_voucher_number'] = 'T-100';
    (synced['tally_mapping'] as Map)['reconciliation_status'] = 'VERIFIED';
    mockGet('/api/orders/invoices/1/', body: synced);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Tally invoice number: T-100'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('changed setup can be refreshed without approving the invoice',
      (tester) async {
    final original = invoice('NOT_QUEUED', review: 'AWAITING_REVIEW');
    final refreshed = {...original, 'total': '110.00'};
    const invoicePath = '/api/orders/invoices/1/';
    const readinessPath = '/api/tally/invoices/1/readiness/';
    mockGet(invoicePath, body: original);
    mockGet(readinessPath, query: {
      'connection': 41
    }, body: {
      'ready': false,
      'blocking': [
        {
          'code': 'dispatch_evidence_config_changed',
          'message':
              'Invoice Setup changed after this shipment was dispatched.',
        }
      ],
    });
    dioAdapter.onPost(invoicePath, (server) => server.reply(200, refreshed),
        data: const JsonBody({'action': 'refresh_accounting'}));
    var refreshes = 0;
    ApiClient.dio.interceptors.add(InterceptorsWrapper(onResponse: (res, next) {
      if (res.requestOptions.method == 'POST' &&
          res.requestOptions.path == invoicePath) {
        refreshes++;
        mockGet(invoicePath, body: refreshed);
        mockGet(readinessPath,
            query: {'connection': 41},
            body: {'ready': true, 'blocking': [], 'warnings': []});
      }
      next.next(res);
    }));
    await pumpScreen(
        tester, const DispatchInvoiceReviewScreen(invoiceId: 1), container);
    await tester.pumpAndSettle();
    expect(find.text('Approve in StockFlow'), findsNothing);
    await tester.tap(find.text('Use Current Invoice Setup').hitTestable());
    await tester.pumpAndSettle();
    expect(refreshes, 1);
    expect(find.text('Approve in StockFlow').hitTestable(), findsOneWidget);
    expect(find.text('Sync to Tally'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('unsent GST invoice confirms a bill reference before sending',
      (tester) async {
    useTallSurface(tester);
    const path = '/api/orders/invoices/1/';
    final stopped = invoice('NEEDS_REVIEW');
    (stopped['tally_mapping'] as Map)['can_review_unsent'] = true;
    final prepared = invoice('VALIDATION_ONLY');
    (prepared['tally_mapping'] as Map)['can_send_optional'] = true;
    mockGet(path, body: stopped);
    dioAdapter.onPost(path, (server) => server.reply(200, prepared),
        data: const JsonBody({'action': 'review_unsent'}));
    final requests = <String>[];
    ApiClient.dio.interceptors.add(InterceptorsWrapper(onResponse: (res, next) {
      if (res.requestOptions.method == 'POST') {
        requests.add(res.requestOptions.path);
        mockGet(path, body: prepared);
      }
      next.next(res);
    }));
    await pumpScreen(
        tester, const DispatchInvoiceReviewScreen(invoiceId: 1), container);
    await tester.pumpAndSettle();
    expect(find.text('Tally sync: Stopped before sending'), findsOneWidget);
    await tester.tap(find.text('Review Bill Reference'));
    await tester.pumpAndSettle();
    expect(find.textContaining('INV-1 as its bill reference'), findsOneWidget);
    expect(requests, isEmpty);
    await tester.tap(find.text('Confirm Bill Reference'));
    await tester.pumpAndSettle();
    expect(requests, [path]);
    expect(find.text('Sync to Tally'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  for (final qualified in [false, true]) {
    testWidgets(
        qualified
            ? 'verified Invoice Setup shows manual Optional sending and the verified catalog item'
            : 'invoice setup uses an imported stock item and hides unsupported switches',
        (tester) async {
      useTallSurface(tester);
      const catalogId = 'qualified-item';
      mockGet('/api/tally/overview/', body: {
        'connections': [
          {
            'id': 41,
            'name': 'Tally Company',
            if (qualified) ...{
              'installed_optional_preparation': true,
              'hosted_invoice_draft_enabled': true,
              'installed_gst_item_setup': true,
              'accounting_config_state': 'VERIFIED',
            },
            'accounting_config': {
              'voucher_type': 'Sales',
              'sales_ledger': 'Sales A/c',
              'unit': 'pcs',
              'supplier_state': 'Maharashtra',
              'supplier_state_code': '27',
              if (qualified) ...{
                'invoice_representation': 'ACCOUNTING',
                'invoice_stock_catalog_id': catalogId,
                'optional_voucher_enabled': true,
              },
            }
          }
        ],
      });
      mockGet('/api/tally/connections/41/accounting-readiness/', query: {
        'preview': 'true'
      }, body: {
        'ready': true,
        'issues': [],
        if (qualified)
          'verified_item_invoice_setups': [
            {
              'voucher_type_id': 8,
              'voucher_type': 'GST SALE',
              'sales_ledger_id': 16,
              'sales_ledger': 'Sales@5%',
              'voucher_class': '5%',
              'invoice_stock_catalog_id': catalogId,
              'unit': 'pcs',
              'tax_ledgers': [
                {'ledger_id': 94, 'kind': 'CGST', 'rate': '2.50'},
                {'ledger_id': 93, 'kind': 'SGST', 'rate': '2.50'},
              ],
            }
          ],
        if (qualified)
          'optional_sales_setup': {
            'manual_send_configured': true,
            'uses_invoice_creation_date': true,
            'invoice_tax_mode': 'NO_GST_TEST',
            'invoice_representation': 'ACCOUNTING',
            'stock_item': {
              'external_id': catalogId,
              'name': 'Finished Shirts',
              'unit': 'pcs',
            },
          },
      });
      mockGet('/api/tally/voucher-types/', query: {
        'connection': 41,
        'page_size': 500
      }, body: {
        'results': [
          {'id': 7, 'name': 'Sales'},
          if (qualified)
            {'id': 8, 'name': 'GST SALE', 'numbering_method': 'Automatic'},
        ]
      });
      mockGet('/api/tally/ledgers/', query: {
        'connection': 41,
        'purpose': 'invoice_setup',
        'page': 1,
        'page_size': 500
      }, body: {
        'results': [
          {'name': 'Sales A/c'},
          if (qualified) ...[
            {'id': 16, 'name': 'Sales@5%', 'group_path': 'Sales Accounts'},
            {'id': 94, 'name': 'CGST 2.5%', 'group_path': 'Duties & Taxes'},
            {'id': 93, 'name': 'SGST 2.5%', 'group_path': 'Duties & Taxes'},
          ],
        ]
      });
      mockGet('/api/tally/indian-states/', body: [
        {'code': '27', 'name': 'Maharashtra'}
      ]);
      mockGet('/api/tally/stock-masters/', query: {
        'connection': 41,
        'page_size': 500
      }, body: {
        'results': [
          if (!qualified)
            {'id': 12, 'name': 'Finished Shirts', 'hsn': '6205', 'unit': 'pcs'}
        ]
      });
      if (qualified) {
        mockGet('/api/tally/stock-masters/', query: {
          'connection': 41,
          'catalog': 'true',
          'page_size': 500
        }, body: {
          'results': [
            {
              'external_id': catalogId,
              'name': 'Finished Shirts',
              'unit': 'pcs',
              'catalog_only': true
            }
          ]
        });
      }
      mockGet('/api/tally/units/',
          query: {'connection': 41, 'page_size': 500}, body: {'results': []});
      mockGet('/api/tally/gst-registrations/',
          query: {'connection': 41}, body: {'results': []});
      await pumpScreen(tester, const Scaffold(body: TallyAccountingControls()), container);
      await tester.pumpAndSettle();
      expect(find.text('Invoice Diagnostics'), findsNothing);
      expect(find.text('Invoice stock item (from Tally)'), findsOneWidget);
      expect(find.text('Party ledger required'), findsNothing);
      expect(find.text('Voucher mode'), findsNothing);
      if (qualified) {
        expect(find.textContaining('Choose Item Invoice to show the item name'),
            findsOneWidget);
        expect(find.text('Saved setup is ready for manual Optional invoices.'),
            findsOneWidget);
        expect(find.text('No-GST test · Uses the invoice creation date'),
            findsOneWidget);
        expect(find.text('Verified in saved setup · pcs'), findsOneWidget);
        expect(find.textContaining('Invoice sending is on hold'), findsNothing);

        final format = find.text('Accounting Invoice');
        await tester.ensureVisible(format);
        await tester.tap(format);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Item Invoice').last);
        await tester.pumpAndSettle();
        expect(find.text('GST SALE · 5%'), findsOneWidget);
        expect(
            find.text('Save to check the new invoice setup.'), findsOneWidget);

        final savedDrafts = <Map<String, dynamic>>[];
        ApiClient.dio.interceptors
            .add(InterceptorsWrapper(onRequest: (request, handler) {
          if (request.method == 'PATCH' &&
              request.path == '/api/tally/connections/41/') {
            savedDrafts.add(Map<String, dynamic>.from(
                (request.data as Map)['accounting_config'] as Map));
          }
          handler.next(request);
        }));
        dioAdapter.onPatch('/api/tally/connections/41/',
            (server) => server.reply(200, {'blocking': []}),
            data: Matchers.any);
        final save = find.text('Save invoice setup');
        await tester.scrollUntilVisible(
          save,
          400,
          scrollable: find.byWidgetPredicate(
            (widget) =>
                widget is Scrollable && widget.axisDirection == AxisDirection.down,
          ).first,
        );
        await tester.tap(save);
        await tester.pumpAndSettle();
        final draft = savedDrafts.single;
        expect(draft['invoice_representation'], 'INVENTORY');
        expect(draft['voucher_type_id'], 8);
        expect(draft['sales_ledger_id'], 16);
        expect(draft['invoice_stock_catalog_id'], catalogId);
        expect(draft['unit'], 'pcs');
        expect(draft['tax_ledgers'], [
          {'ledger_id': 94, 'rate': 2.5, 'kind': 'CGST'},
          {'ledger_id': 93, 'rate': 2.5, 'kind': 'SGST'},
        ]);
        expect(draft['tally_stock_deduction_allowed'], isFalse);
      }
    });
  }
}
