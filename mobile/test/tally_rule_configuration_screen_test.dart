import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/features/tally/tally_rule_configuration_screen.dart';

import 'helpers.dart';

void main() {
  setUp(() async {
    await resetTestInfra();
    seedAdminSession();
    mockGet('/api/tally/connections/41/mapping-rules/', body: {
      'rules': [
        {
          'id': 3,
          'rule_name': 'Shirts stock mapping',
          'mode': 'REQUIRED',
          'match_condition': {'category': 'Shirts'},
          'stock_master_id': 12,
          'is_active': true,
        }
      ],
    });
    mockGet('/api/tally/connections/41/tax-ledger-rules/', body: {
      'rules': [
        {
          'id': 7,
          'rule_name': 'CGST 2.5',
          'tax_kind': 'CGST',
          'rate_thresholds': [
            {'min_rate': 2.5, 'max_rate': 2.5}
          ],
          'ledger_name': 'Output CGST',
          'place_of_supply_codes': ['27'],
          'is_active': true,
        }
      ],
    });
    mockGet('/api/tally/stock-masters/', query: {
      'connection': 41,
      'page_size': 500,
    }, body: {'results': <dynamic>[]});
    mockGet('/api/tally/ledgers/', query: {
      'connection': 41,
      'page': 1,
      'page_size': 500,
    }, body: {'results': <dynamic>[]});
  });

  testWidgets('shows explicit stock and GST ledger rules', (tester) async {
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(
      tester,
      const TallyRuleConfigurationScreen(connectionId: 41),
      container,
    );
    await tester.pumpAndSettle();

    expect(find.text('Shirts stock mapping · REQUIRED'), findsOneWidget);
    expect(find.textContaining('Category Shirts'), findsOneWidget);
    await tester.tap(find.text('GST Ledgers'));
    await tester.pumpAndSettle();
    expect(find.text('CGST 2.5 · CGST'), findsOneWidget);
    expect(find.textContaining('Output CGST'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
