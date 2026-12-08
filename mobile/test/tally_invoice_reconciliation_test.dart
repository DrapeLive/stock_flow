import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/features/tally/tally_invoice_sync_screen.dart';

import 'helpers.dart';

void main() {
  testWidgets('verified correction needs a signed authorization to settle',
      (tester) async {
    await resetTestInfra();
    seedAdminSession();
    useTallSurface(tester);
    final container = makeTestContainer();
    addTearDown(container.dispose);
    const path = '/api/tally/invoice-sync/9/reconcile/';
    const evidence = {
      'finding_audit_id': 18,
      'approval_sha256': 'sealed-approval',
      'observation_id': 'original-observation',
      'observation_sha256': 'original-digest',
    };
    mockGet('/api/tally/connections/', body: []);
    mockGet('/api/tally/invoice-sync/', query: {'page': 1, 'page_size': 100}, body: {
      'outbound_writes_enabled': false,
      'results': [
        {'id': 9, 'invoice_number': 'INV-18', 'status': 'NEEDS_REVIEW',
          'reconciliation_details': {'managed_observation': true}},
      ],
    });
    mockGet(path, body: {
      'evidence': evidence,
      'reconciliation_status': 'REQUIRED',
      'decision': {'decision': 'REQUEST_TALLY_CORRECTION', 'reason': 'Recheck 45 pieces'},
      'correction': {'observed_number': 'TALLY-50', 'quantity_pieces': 50,
        'subtotal': '17500.00', 'tax': '875.00', 'total': '18375.00'},
    });
    var submitted = false;
    dioAdapter.onPost(path, (server) {
      submitted = true;
      server.reply(200, {'id': 22, 'outcome': 'VERIFIED_CORRECTION'});
    }, data: const JsonBody({
      ...evidence, 'decision': 'RESOLVE_VERIFIED_CORRECTION',
      'reason': 'Verified the correction', 'authorization': 'synthetic-signed-grant',
    }));
    await pumpScreen(tester, const TallyInvoiceSyncScreen(), container);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.text('Corrected voucher verified'), findsOneWidget);
    expect(find.text('18375.00'), findsOneWidget);
    await tester.ensureVisible(find.text('Confirm verified resolution'));
    await tester.tap(find.text('Confirm verified resolution'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(fields.evaluate().length - 2), 'Verified the correction');
    await tester.pump();
    final submit = find.widgetWithText(FilledButton, 'Record decision');
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    await tester.enterText(fields.last, 'synthetic-signed-grant');
    await tester.pump();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(submitted, isTrue);
  });

  testWidgets('tenant admin sees both values and submits the anchored decision',
      (tester) async {
    await resetTestInfra();
    seedAdminSession();
    useTallSurface(tester);
    final container = makeTestContainer();
    addTearDown(container.dispose);
    const path = '/api/tally/invoice-sync/9/reconcile/';
    const evidence = {
      'finding_audit_id': 18,
      'approval_sha256': 'sealed-approval',
      'observation_id': 'observed-voucher',
      'observation_sha256': 'observation-report',
    };
    mockGet('/api/tally/connections/', body: []);
    mockGet('/api/tally/invoice-sync/', query: {'page': 1, 'page_size': 100}, body: {
      'outbound_writes_enabled': false,
      'results': [
        {
          'id': 9,
          'invoice_number': 'INV-18',
          'status': 'NEEDS_REVIEW',
          'reconciliation_details': {'managed_observation': true},
        },
      ],
    });
    mockGet(path, body: {
      'observed_number': 'TALLY-45',
      'classification': 'ACCOUNTING_DISCREPANCY',
      'reconciliation_status': 'REQUIRED',
      'representation': 'INVENTORY',
      'instruction': 'Review the approved and observed values with the accountant.',
      'evidence': {...evidence, 'capture_complete': true},
      'settlement': {'reason': 'Prior corrected observation matched.'},
      'differences': [
        {'field': 'inventory.quantity_pieces', 'approved': 50, 'observed': '45', 'identity': 'stock-fixture',
          'explanation': 'The observed value differs from the approval.'},
      ],
      'available_decisions': ['KEEP_INVESTIGATING', 'REQUEST_TALLY_CORRECTION'],
      'blocked_decisions': {'ACCEPT_ACCOUNTING_DIFFERENCE': 'acceptance_policy_required'},
    });
    var submitted = false;
    dioAdapter.onPost(path, (server) {
      submitted = true;
      server.reply(200, {'id': 19});
    }, data: const JsonBody({
      ...evidence,
      'decision': 'REQUEST_TALLY_CORRECTION',
      'reason': 'Confirm the five-piece variance',
    }));
    await pumpScreen(tester, const TallyInvoiceSyncScreen(), container);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.text('TALLY-45'), findsOneWidget);
    expect(find.textContaining('Approved 50 · Observed 45'), findsOneWidget);
    expect(find.text('Review reopened after settlement.'), findsOneWidget);
    expect(find.text('Complete'), findsOneWidget);
    expect(find.text('Accounting acceptance requires an approved policy.'), findsOneWidget);
    await tester.ensureVisible(find.text('Record correction request'));
    await tester.tap(find.text('Record correction request'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Record decision')).onPressed, isNull);
    await tester.enterText(find.byType(TextField).last, 'Confirm the five-piece variance');
    await tester.tap(find.text('Record decision'));
    await tester.pumpAndSettle();
    expect(submitted, isTrue);
  });
}
