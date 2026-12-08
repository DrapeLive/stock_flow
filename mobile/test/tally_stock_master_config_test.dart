import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:stock_flow_admin/features/tally/tally_stock_master_configuration_screen.dart';

import 'helpers.dart';

void main() {
  setUp(() async {
    await resetTestInfra();
    seedAdminSession();
    mockGet('/api/tally/stock-master-configurations/', query: {
      'connection': 41,
      'page_size': 100,
    }, body: {
      'results': [
        {
          'id': 9,
          'description': 'Imported Shirt',
          'category': 'Shirts',
          'hsn': '6109',
          'unit': 'pcs',
          'mapping_status': 'VERIFIED',
          'verified_stock_master': 12,
          'connection_name': 'Stock_flow',
        }
      ],
    });
    mockGet('/api/tally/stock-masters/', query: {
      'connection': 41,
      'page_size': 500,
    }, body: {
      'results': [
        {
          'id': 12,
          'name': 'Imported Shirt',
          'hsn': '6109',
          'unit': 'pcs',
          'is_stale': true,
        },
      ],
    });
  });

  testWidgets('shows imported stock mappings and verification state',
      (tester) async {
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(
      tester,
      const Scaffold(
          body: TallyStockMasterConfigurationScreen(connectionId: 41)),
      container,
    );
    await tester.pumpAndSettle();

    expect(find.text('Imported Tally stock masters: 1'), findsOneWidget);
    expect(find.text('Imported Shirt'), findsOneWidget);
    expect(find.textContaining('VERIFIED · Stock sync stale'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
