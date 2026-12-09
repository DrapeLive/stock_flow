import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/features/tally/tally_workspace_screen.dart';

import 'helpers.dart';

void main() {
  setUp(() async {
    await resetTestInfra();
    seedAdminSession();
  });

  testWidgets('shows the archive preview and holds an unprepared first switch',
      (tester) async {
    const company = {
      'id': 2,
      'name': 'XL APPARAL - 26-27',
      'status': 'PREPARING',
    };
    mockGet('/api/tally/workspaces/', body: {
      'workspace': {'workspace': 'legacy'},
      'datasets': [company],
    });
    mockGet('/api/tally/workspaces/2/', body: {
      'current': {'name': 'Existing StockFlow data'},
      'destination': company,
      'archive': {'customers': 1431, 'orders': 326, 'open_orders': 12},
      'destination_customers': 1425,
      'blockers': [
        {'code': 'LEGACY_ARCHIVE_REQUIRED', 'count': 1}
      ],
    });
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyWorkspaceScreen(), container);
    await tester.pumpAndSettle();
    await tester.tap(find.text('XL APPARAL - 26-27'));
    await tester.pumpAndSettle();
    expect(find.text('Customers to archive'), findsOneWidget);
    expect(find.text('326'), findsOneWidget);
    expect(find.textContaining('need a verified archive'), findsOneWidget);
    expect(find.text('Review and confirm'), findsNothing);
  });

  testWidgets('first activation offers a separate archive confirmation',
      (tester) async {
    const company = {
      'id': 2,
      'name': 'XL APPARAL - 26-27',
      'status': 'PREPARING',
    };
    mockGet('/api/tally/workspaces/', body: {
      'workspace': {'workspace': 'legacy'},
      'datasets': [company],
    });
    mockGet('/api/tally/workspaces/2/', body: {
      'current': {'name': 'Existing StockFlow data'},
      'destination': company,
      'archive': {'customers': 1431, 'orders': 326, 'open_orders': 12},
      'destination_customers': 1425,
      'initial_migration': true,
      'blockers': [],
      'confirmation': 'signed migration preview',
    });
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyWorkspaceScreen(), container);
    await tester.pumpAndSettle();
    await tester.tap(find.text('XL APPARAL - 26-27'));
    await tester.pumpAndSettle();
    final review = find.text('Review data migration');
    await tester.ensureVisible(review);
    await tester.tap(review);
    await tester.pumpAndSettle();
    expect(find.text('Archive and activate'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(review, findsOneWidget);
  });

  testWidgets('restoration requires confirmation of the current archive',
      (tester) async {
    const archive = {'id': 1, 'name': 'Legacy workspace', 'status': 'ARCHIVED'};
    mockGet('/api/tally/workspaces/', body: {
      'workspace': {'workspace': 'dataset:2@3'},
      'datasets': [archive],
    });
    mockGet('/api/tally/workspaces/1/', body: {
      'current': {'name': 'XL APPARAL - 26-27'},
      'destination': archive,
      'archive': {'customers': 1425, 'orders': 0, 'open_orders': 0},
      'destination_customers': 1431,
      'blockers': [],
      'confirmation': 'signed preview',
    });
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyWorkspaceScreen(), container);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Legacy workspace'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Review and confirm'));
    await tester.tap(find.text('Review and confirm'));
    await tester.pumpAndSettle();
    expect(find.text('Switch to Legacy workspace?'), findsOneWidget);
    expect(find.text('Archive and switch'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Review and confirm'), findsOneWidget);
  });
}
