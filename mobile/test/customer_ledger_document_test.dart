import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:printing/printing.dart';
// ignore: depend_on_referenced_packages
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/core/sync/sync_event.dart';
import 'package:stock_flow_admin/core/sync/sync_signals.dart';
import 'package:stock_flow_admin/core/utils/formatters.dart';
import 'package:stock_flow_admin/features/tally/accounting_pdf.dart';
import 'package:stock_flow_admin/features/tally/customer_ledger_screen.dart';
import 'package:stock_flow_admin/features/tally/tally_ledger_detail_screen.dart';
import 'package:stock_flow_admin/features/tally/voucher_document_screen.dart';

import 'helpers.dart';

const _statement = '/api/tally/ledgers/7/statement/';
const _visuals = String.fromEnvironment('STOCKFLOW_LEDGER_VISUALS');
const _iconFont = String.fromEnvironment('STOCKFLOW_LEDGER_ICON_FONT');
const _business = {'name': 'Sample Textiles', 'address': 'Kozhikode, Kerala'};
const _customer = {'name': 'Example Clothing', 'address': 'Thrissur, Kerala'};
const _item = {
  'tally_stock_item_name': 'Junior shirt with extended product description',
  'quantity_pieces': 30,
  'unit': 'pcs',
  'rate': '500.00',
  'amount': '15000.00',
  'hsn': '62052000',
};
const _invoice = <String, dynamic>{
  'business': _business,
  'customer': _customer,
  'voucher_number': 'EX/12',
  'voucher_type': 'Sales',
  'voucher_date': '2026-11-01',
  'invoice_reference': 'INV-12',
  'state': 'OPTIONAL',
  'currency': 'INR',
  'category': 'sales',
  'item_lines': [_item, _item],
  'totals': {'subtotal': '30000.00', 'total': '31500.00'},
  'taxes': [
    {'ledger': 'CGST', 'amount': '750.00'},
    {'ledger': 'SGST', 'amount': '750.00'},
  ],
};

AccountingData _row(int id, String type, {String state = 'REGULAR'}) => {
      'id': id,
      'version': id * 10,
      'kind': 'capture',
      'voucher_number': 'EX/12',
      'voucher_type': type,
      'voucher_date': '2026-11-01',
      'category': switch (type) {
        'Receipt' => 'receipts',
        'Payment' => 'payments',
        _ => 'sales',
      },
      'state': state,
      'currency': 'INR',
      if (state == 'REGULAR') 'credit': '8000.00',
      if (state == 'REGULAR') 'balance': '-15500.00',
    };

AccountingData _ledger(List<AccountingData> rows, {bool next = false}) => {
      'business': _business,
      'customer': {..._customer, 'agent': 'Sample Agent'},
      'ledger_name': 'Example Clothing - Main',
      'source': {
        'published_at': '2026-11-01T12:00:00Z',
        'accounting_as_of': '2026-11-01',
      },
      'version': 'statement-version',
      'complete': true,
      'sync_running': true,
      'period': {'from': '2026-10-01', 'to': '2026-11-01'},
      'summary': {
        'currency': 'INR',
        'opening': '-23500.00',
        'closing': '-15500.00',
        'debit': '0.00',
        'credit': '8000.00',
      },
      'results': rows,
      'count': rows.length + (next ? 1 : 0),
      'next': next ? 'page 2' : null,
    };

Future<void> _capture(
    WidgetTester tester, GlobalKey key, String filename) async {
  if (_visuals.isEmpty) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    File('$_visuals/$filename.png')
        .writeAsBytesSync(bytes.buffer.asUint8List());
    image.dispose();
  });
}

class _TemporaryPath extends PathProviderPlatform {
  _TemporaryPath(this.path);
  final String path;

  @override
  Future<String?> getTemporaryPath() async => path;
}

class _NativeShare extends SharePlatform {
  final files = <XFile>[];

  @override
  Future<ShareResult> shareXFiles(List<XFile> paths,
      {String? subject,
      String? text,
      Rect? sharePositionOrigin,
      List<String>? fileNameOverrides}) async {
    files.addAll(paths);
    return ShareResult.unavailable;
  }
}

void main() {
  setUp(resetTestInfra);

  test('imported item rows keep the original quantity, rate and amount', () {
    final data = <String, dynamic>{
      'source_item_detail': true,
      'item_lines': [
        {
          'tally_stock_item_name': 'Sample Shirt',
          'quantity_pieces': '2.50 Box = 25 pcs',
          'billed_quantity': '2.50 Box = 25 pcs',
          'actual_quantity': '3.00 Box = 30 pcs',
          'source_rate': '459.125/Box',
          'source_amount': '1147.81',
        },
      ],
      'postings': [
        {'ledger_name': 'Output CGST', 'credit': '28.70'},
      ],
    };
    final tables = voucherTables(data, includeAccounting: true);
    expect(tables.map((table) => table.title), ['Items', 'Ledger entries']);
    expect(tables.first.rows.single, [
      '1',
      'Sample Shirt\nActual quantity 3.00 Box = 30 pcs',
      '2.50 Box = 25 pcs',
      '459.125/Box',
      '1147.81'
    ]);
  });

  test('shares the voucher detail status between the screen and document', () {
    expect(voucherDetailNotice({'source_detail_state': 'AVAILABLE'}), isNull);
    expect(voucherDetailNotice({'source_detail_state': 'PENDING'}),
        contains('Tally sync'));
    expect(voucherDetailNotice({'source_detail_state': 'SOURCE_UNAVAILABLE'}),
        contains('did not return'));
    expect(
        voucherTables({
          'category': 'receipts',
          'postings': [
            {'ledger_name': 'Bank', 'debit': '120.00'}
          ],
        }).single.title,
        'Ledger entries');
  });

  test('date presets use inclusive local dates and the April financial year',
      () {
    final now = DateTime(2026, 1, 2, 12);
    expect(ledgerPreset('Last 7 days', now)!.start, DateTime(2025, 12, 27));
    expect(ledgerPreset('Last 30 days', now)!.start, DateTime(2025, 12, 4));
    expect(ledgerPreset('This Month', now)!.start, DateTime(2026));
    expect(ledgerPreset('This Financial Year', now)!.start, DateTime(2025, 4));
  });

  testWidgets('a non-customer ledger opens the synced statement in Vouchers',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 880));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    mockGet('/api/tally/ledgers/7/', body: {'id': 7, 'name': 'Sales ledger'});
    mockGet(_statement,
        query: {'page': 1, 'category': 'all'},
        body: _ledger([_row(17, 'Receipt')]));
    await tester.pumpWidget(const MaterialApp(
        home: TallyLedgerDetailScreen(
            ledger: {'id': 7, 'name': 'Sales ledger'})));
    await tester.pumpAndSettle();
    expect(find.textContaining('Receipt'), findsWidgets);
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.text('External ID'), findsOneWidget);
  });

  testWidgets(
      'ledger applies filters, pages, and opens the exact voucher version',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 880));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const base = {'customer': 12, 'page': 1};
    mockGet(_statement,
        query: {...base, 'category': 'all'},
        body: _ledger(
            [_row(16, 'Sales', state: 'OPTIONAL'), _row(17, 'Receipt')],
            next: true));
    mockGet(_statement,
        query: {...base, 'category': 'payment_activity'},
        body: _ledger([_row(17, 'Receipt'), _row(18, 'Payment')]));
    final today = toApiDate(DateTime.now());
    mockGet(_statement, query: {
      ...base,
      'category': 'all',
      'from': today,
      'to': today
    }, body: {
      ..._ledger([]),
      'period': {'from': today, 'to': today}
    });
    mockGet(_statement,
        query: {...base, 'category': 'receipts', 'from': today, 'to': today},
        body: _ledger([_row(17, 'Receipt')], next: true));
    mockGet(_statement,
        query: {
          ...base,
          'category': 'receipts',
          'from': today,
          'to': today,
          'search': 'EX/12'
        },
        body: _ledger([_row(17, 'Receipt')], next: true));
    mockGet(_statement,
        query: {
          'customer': 12,
          'page': 2,
          'version': 'statement-version',
          'category': 'receipts',
          'from': today,
          'to': today,
          'search': 'EX/12'
        },
        body: _ledger([_row(19, 'Receipt', state: 'CANCELLED')]));
    mockGet('/api/tally/ledgers/7/vouchers/16/',
        query: {'kind': 'capture', 'version': 160, 'customer': 12},
        body: _invoice);
    final router = GoRouter(initialLocation: '/ledger', routes: [
      GoRoute(path: '/', builder: (_, __) => const SizedBox.shrink(), routes: [
        GoRoute(
            path: 'ledger',
            builder: (_, __) =>
                const CustomerLedgerScreen(ledgerId: 7, customerId: 12))
      ]),
      GoRoute(
          path: '/admin/tally/voucher/:id',
          builder: (_, state) {
            final query = state.uri.queryParameters;
            return VoucherDocumentScreen(
              ledgerId: int.parse(query['ledger']!),
              voucherId: int.parse(state.pathParameters['id']!),
              version: int.parse(query['version']!),
              customerId: int.parse(query['customer']!),
              kind: query['kind']!,
            );
          }),
    ]);
    addTearDown(router.dispose);
    final key = GlobalKey();
    if (_visuals.isNotEmpty) {
      await tester.runAsync(() async {
        await (FontLoader('LedgerFixture')
              ..addFont(rootBundle.load('assets/fonts/roboto-regular.ttf')))
            .load();
        if (_iconFont.isNotEmpty) {
          await (FontLoader('MaterialIcons')
                ..addFont(
                    File(_iconFont).readAsBytes().then(ByteData.sublistView)))
              .load();
        }
      });
    }
    await tester.pumpWidget(ProviderScope(
        child: MaterialApp.router(
      routerConfig: router,
      theme: ThemeData(
          colorSchemeSeed: const Color(0xffec6608),
          fontFamily: _visuals.isEmpty ? null : 'LedgerFixture'),
      builder: (context, child) => RepaintBoundary(key: key, child: child),
    )));
    await tester.pumpAndSettle();
    expect(find.text('Customer Ledger'), findsOneWidget);
    expect(find.textContaining('Sync in progress'), findsOneWidget);
    expect(find.text('Share Ledger PDF'), findsOneWidget);
    await _capture(tester, key, 'customer-ledger');
    await tester.tap(find.textContaining('Sales · Optional').first);
    await tester.pumpAndSettle();
    expect(
        find.descendant(
            of: find.byType(AppBar),
            matching: find.text('Optional Sales Voucher')),
        findsOneWidget);
    expect(find.text('Qty'), findsOneWidget);
    expect(find.text('60 pcs'), findsOneWidget);
    expect(find.text('₹31,500.00'), findsOneWidget);
    expect(find.text('Preview PDF'), findsOneWidget);
    await _capture(tester, key, 'sales-voucher');
    router.pop();
    await tester.pumpAndSettle();
    expect(find.textContaining('Sales · Optional'), findsOneWidget);
    await tester.tap(find.byTooltip('Customer ledger options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Filter vouchers'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Receipts & payments'));
    await tester.pumpAndSettle();
    expect(find.textContaining('01 Nov 2026 · Receipt'), findsOneWidget);
    expect(find.textContaining('01 Nov 2026 · Payment'), findsOneWidget);
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.calendar_today_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();
    expect(find.text('No vouchers in this selection.'), findsOneWidget);
    await tester.ensureVisible(find.text('Receipts'));
    await tester.tap(find.text('Receipts'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'EX/12');
    await tester.pump(const Duration(milliseconds: 330));
    await tester.pumpAndSettle();
    expect(find.textContaining('01 Nov 2026 · Receipt'), findsOneWidget);
    await tester.ensureVisible(find.text('Next'));
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Cancelled · Non-posting'), findsOneWidget);
  });

  testWidgets('keeps customer details available when the ledger cannot load',
      (tester) async {
    useTallSurface(tester);
    mockGet(_statement,
        query: {'customer': 12, 'page': 1, 'category': 'all'},
        status: 503,
        body: {'detail': 'Ledger unavailable'});
    await tester.pumpWidget(const MaterialApp(
        home: CustomerLedgerScreen(ledgerId: 7, customerId: 12)));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Customer ledger options'));
    await tester.pumpAndSettle();
    expect(find.text('Customer details'), findsOneWidget);
    expect(find.text('Customer finances'), findsNothing);
    expect(find.text('Filter vouchers'), findsNothing);
  });

  testWidgets('shows verified zero balances and outstanding on the ledger',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    mockGet(_statement, query: {
      'customer': 12,
      'page': 1,
      'category': 'all'
    }, body: {
      ..._ledger([]),
      'summary': {
        'currency': 'INR',
        'opening': '0.00',
        'closing': '0.00',
        'outstanding': {'currency': 'INR', 'amount': '0.00', 'credit': '0.00'},
      },
    });
    await tester.pumpWidget(const MaterialApp(
        home: CustomerLedgerScreen(ledgerId: 7, customerId: 12)));
    await tester.pumpAndSettle();
    expect(find.text('Outstanding'), findsOneWidget);
    expect(find.text('₹0.00'), findsNWidgets(3));
  });

  testWidgets(
      'customer orders search across pages and keep the customer on Add Order',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    mockGet(_statement,
        query: {'customer': 12, 'page': 1, 'category': 'all'},
        body: _ledger([_row(17, 'Receipt')]));
    Map<String, dynamic> order(int id, String status, String item) => {
          'id': id,
          'status': status,
          'created_at': '2026-11-01T12:00:00Z',
          'items': [
            {
              'id': id,
              'item_name': item,
              'item_price': '125.00',
              'piece_count': 2,
              'quantity': 4,
            }
          ],
        };
    mockGet('/api/orders/', query: {
      'customer': 12,
      'page': 1,
      'page_size': 50
    }, body: {
      'count': 3,
      'next': 'page 2',
      'results': [
        order(901, 'PENDING', 'Junior shirt'),
        order(903, 'DRAFT', 'Draft')
      ],
    });
    mockGet('/api/orders/', query: {
      'customer': 12,
      'page': 2,
      'page_size': 50
    }, body: {
      'count': 3,
      'results': [order(902, 'PACKED', 'Silk shirt')]
    });
    final router = GoRouter(routes: [
      GoRoute(
          path: '/',
          builder: (_, __) =>
              const CustomerLedgerScreen(ledgerId: 7, customerId: 12)),
      GoRoute(
          path: '/admin/order/new',
          builder: (_, state) => Scaffold(
              body: Text(
                  "Add order for ${state.uri.queryParameters['customer']}"))),
      GoRoute(
          path: '/admin/order/status/:id',
          builder: (_, state) =>
              Scaffold(body: Text("Open order ${state.pathParameters['id']}"))),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    expect(find.text('Opening Balance'), findsOneWidget);
    expect(find.text('Closing Balance'), findsOneWidget);
    await tester.tap(find.text('Orders'));
    await tester.pumpAndSettle();
    expect(find.text('Share Ledger PDF'), findsNothing);
    expect(find.text('#901'), findsOneWidget);
    expect(find.text('#903'), findsNothing);
    await tester.enterText(find.byType(TextField), 'silk');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('#902'), findsOneWidget);
    expect(find.text('#901'), findsNothing);
    expect(find.text('₹1,000.00'), findsOneWidget);
    await tester.tap(find.text('#902'));
    await tester.pumpAndSettle();
    expect(find.text('Open order 902'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add Order'));
    await tester.pumpAndSettle();
    expect(find.text('Add order for 12'), findsOneWidget);
  });

  testWidgets(
      'receipt shows verified on-account detail and journal uses ledger entries',
      (tester) async {
    final receipt = {
      ..._invoice,
      'category': 'receipts',
      'voucher_type': 'Receipt',
      'state': 'REGULAR',
      'item_lines': [],
      'totals': {},
      'taxes': [],
      'receipt_amount': '8000.25',
      'allocations': [
        {
          'bill_reference': 'EX/01',
          'bill_type': 'Agst Ref',
          'amount': '5000.00'
        },
        {
          'bill_reference': 'On Account',
          'bill_type': 'On Account',
          'amount': '3000.00'
        },
      ],
      'postings': [
        {'ledger_name': 'Bank', 'debit': '8000.25', 'credit': '0.00'},
        {
          'ledger_name': 'Example Clothing',
          'debit': '0.00',
          'credit': '8000.25'
        },
      ],
    };
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: VoucherDocument(data: receipt))));
    expect(find.text('Verified bill allocations'), findsOneWidget);
    expect(find.text('On Account'), findsNWidgets(2));
    expect(find.text('Advance'), findsNothing);
    expect(find.text('Item'), findsNothing);
    expect(find.text('Received from'), findsOneWidget);
    expect(find.text('Total'), findsOneWidget);
    expect(find.text('₹8,000.25'), findsNWidgets(5));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: VoucherDocument(data: {
      ...receipt,
      'category': 'journals',
      'allocations': [],
      'receipt_amount': null,
    }))));
    expect(find.text('Ledger entries'), findsOneWidget);
    expect(find.text('Receipt amount'), findsNothing);
    expect(accountingMoney(null, 'INR'), 'Unavailable');
    expect(accountingMoney('-1234567.25', 'INR', balance: true),
        '₹12,34,567.25 Dr');
    expect(
        itemQuantityTotal([
          _item,
          {..._item, 'unit': 'box'}
        ]),
        isNull);
  });

  test('multipage PDFs contain ledger and invoice data and use safe filenames',
      () async {
    final ledger = _ledger([
      for (var i = 0; i < 120; i++)
        {
          ..._row(i, 'Receipt'),
          'voucher_number': 'RECEIPT-$i',
          'balance': '${-985000 + (i + 1) * 8000}.00'
        },
      _row(121, 'Sales', state: 'CANCELLED'),
    ])
      ..['summary'] = {
        'currency': 'INR',
        'opening': '-985000.00',
        'closing': '-25000.00',
        'debit': '0.00',
        'credit': '960000.00',
      };
    final largeInvoice = {
      ..._invoice,
      'item_lines': List.filled(125, _item),
      'totals': {'subtotal': '1875000.00', 'total': '1968750.00'},
      'taxes': [
        {'ledger': 'CGST', 'amount': '46875.00'},
        {'ledger': 'SGST', 'amount': '46875.00'},
      ],
    };
    for (final (filename, data, statement) in [
      ('ledger-statement', ledger, true),
      ('optional-sales', largeInvoice, false),
    ]) {
      final pdf = await renderAccountingPdf(data, statement: statement);
      expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
      expect(pdf.length, greaterThan(10000));
      if (_visuals.isNotEmpty) {
        File('$_visuals/$filename.pdf').writeAsBytesSync(pdf);
      }
    }
    expect(accountingFilename(_invoice, statement: false),
        'Optional_Sales_Voucher_EX_12.pdf');
  });

  testWidgets('an open saved voucher disappears when its lease expires',
      (tester) async {
    final expiry = DateTime.now().add(const Duration(seconds: 5));
    await tester.pumpWidget(MaterialApp(
      home: VoucherDocumentScreen.archived(
        archivedLoader: () async => {
          ..._invoice,
          'available_offline': true,
          '_retained_until': expiry.millisecondsSinceEpoch,
        },
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Example Clothing'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('Example Clothing'), findsNothing);
    expect(find.text('Offline access has expired. Connect to the internet to securely renew access.'),
        findsOneWidget);
  });

  testWidgets('an open customer invoice follows a published voucher change',
      (tester) async {
    useTallSurface(tester);
    const path = '/api/tally/ledgers/7/vouchers/8/';
    const scope = {'version': 80, 'kind': 'capture', 'customer': 3};
    mockGet(path, query: scope, body: _invoice);
    const refreshDelay = Duration(seconds: 2);
    dioAdapter.onGet(path, (server) => server.reply(200, {
          ..._invoice,
          'state': 'CANCELLED',
          'voucher_number': 'EX/12-CANCELLED',
        }, delay: refreshDelay),
        queryParameters: {...scope, 'latest': '1'});
    await tester.pumpWidget(const MaterialApp(
      home: VoucherDocumentScreen(
          ledgerId: 7, voucherId: 8, version: 80, kind: 'capture', customerId: 3),
    ));
    await tester.pumpAndSettle();
    expect(find.text('EX/12'), findsWidgets);

    SyncSignals.instance.financial.value++;
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('EX/12'), findsWidgets);
    expect(find.text('EX/12-CANCELLED'), findsNothing);
    await tester.pump(refreshDelay);
    await tester.pumpAndSettle();
    expect(find.text('EX/12-CANCELLED'), findsWidgets);
    expect(find.text('EX/12'), findsNothing);

    ApiClient.commercialReadRevision.value++;
    await tester.pump();
    expect(find.text('EX/12-CANCELLED'), findsNothing);
    await tester.pump(refreshDelay);
    await tester.pumpAndSettle();
  });

  testWidgets('customer access removal hides an open ledger before reloading',
      (tester) async {
    useTallSurface(tester);
    const query = {'customer': 12, 'page': 1, 'category': 'all'};
    mockGet(_statement, query: query, body: _ledger([_row(17, 'Receipt')]));
    await tester.pumpWidget(const MaterialApp(
        home: CustomerLedgerScreen(ledgerId: 7, customerId: 12)));
    await tester.pumpAndSettle();
    final content = find.text('Example Clothing');
    expect(content, findsWidgets);

    void revoke(int customer) {
      SyncSignals.instance.customerAccessRemoved.value = SyncEvent(
          eventId: 'removed-$customer', sequence: customer, entity: 'customer',
          entityId: customer, action: 'invalidated', scope: 'company');
    }

    revoke(20);
    await tester.pump();
    expect(content, findsWidgets);
    revoke(12);
    await tester.pump();
    expect(content, findsNothing);
    expect(find.text('Access to this customer ledger has changed.'), findsOneWidget);
  });

  testWidgets('preview and native share recheck the document and share one PDF',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('ledger-share-test-');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const printing = MethodChannel('net.nfet.printing');
    final originalPaths = PathProviderPlatform.instance;
    final originalSharing = SharePlatform.instance;
    final sharing = _NativeShare();
    PathProviderPlatform.instance = _TemporaryPath(dir.path);
    SharePlatform.instance = sharing;
    var reads = 0;
    messenger.setMockMethodCallHandler(
        printing, (_) async => {'canRaster': false});
    addTearDown(() {
      messenger.setMockMethodCallHandler(printing, null);
      PathProviderPlatform.instance = originalPaths;
      SharePlatform.instance = originalSharing;
      dir.deleteSync(recursive: true);
    });
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: AccountingPdfActions(load: () async {
      reads++;
      return _invoice;
    }))));
    Future<void> action(String label, bool Function() done) async {
      await tester.runAsync(() async {
        await tester.tap(find.text(label));
        for (var attempt = 0; attempt < 200 && !done(); attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump(const Duration(milliseconds: 25));
        }
      });
      expect(done(), isTrue,
          reason:
              '$label after $reads reads. ${find.textContaining('PDF unavailable').evaluate().map((e) => (e.widget as Text).data).join()}');
    }

    await action(
        'Preview PDF', () => find.byType(PdfPreview).evaluate().isNotEmpty);
    expect(reads, 1);
    ApiClient.commercialReadRevision.value++;
    await tester.pumpAndSettle();
    expect(find.byType(PdfPreview), findsNothing);
    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.runAsync(() async {
      final share = find.ancestor(
          of: find.text('Share PDF'),
          matching: find.byWidgetPredicate((widget) => widget is FilledButton));
      for (var i = 0;
          i < 30 && tester.widget<FilledButton>(share).onPressed == null;
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump(const Duration(milliseconds: 25));
      }
      expect(tester.widget<FilledButton>(share).onPressed, isNotNull);
    });
    await action('Share PDF', () => sharing.files.isNotEmpty);
    expect(reads, 2);
    expect(sharing.files.single.path,
        endsWith('Optional_Sales_Voucher_EX_12.pdf'));
    expect(sharing.files.single.mimeType, 'application/pdf');
    expect(File(sharing.files.single.path).readAsBytesSync().take(5),
        '%PDF-'.codeUnits);
  });
}
