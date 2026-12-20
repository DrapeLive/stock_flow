import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stock_flow_admin/features/items/items_screen.dart';
import 'package:stock_flow_admin/shared/loading_skeleton.dart';

import 'helpers.dart';

Finder widgetText(String value) =>
    find.byWidgetPredicate((widget) => widget is Text && widget.data == value);

void main() {
  late ProviderContainer container;

  setUp(() async {
    await resetTestInfra();
    container = makeTestContainer();
    addTearDown(container.dispose);
  });

  Map<String, dynamic> stockItem(
    int id,
    String name,
    String category, {
    int stock = 5,
  }) {
    return {
      'id': id,
      'name': name,
      'type': 'gents',
      'category': category,
      'price': '100',
      'image': '',
      'variants': [
        {
          'id': id * 10,
          'qr_code': 'QR$id',
          'image': '',
          'display_order': '1',
          'sizes': [
            {'id': id * 100, 'size_range': 'S', 'stock': stock},
            {'id': id * 100 + 1, 'size_range': 'M,L,XL', 'stock': stock},
          ],
        },
      ],
    };
  }

  final entries = [
    stockItem(1, 'ITEM-A', 'Shirts'),
    stockItem(2, 'ITEM-B', 'Pants'),
    stockItem(3, 'NO-CAT', ''),
    stockItem(4, 'PANTS-OUT', 'Pants', stock: 0),
  ];

  List<Map<String, dynamic>> categoryJson() => [
        {'id': 1, 'name': 'Shirts'},
        {'id': 2, 'name': 'Pants'},
      ];

  Future<void> pumpInventory(
    WidgetTester tester, {
    List<Map<String, dynamic>>? categories,
  }) async {
    useTallSurface(tester);
    seedAdminSession();
    seedItemStore(entries);
    mockItemSync(items: entries);
    mockGet('/api/orders/order-items/unpacked/', body: const []);
    mockGet('/api/items/size-ranges', body: sizeRangesJson());
    mockGet('/api/items/categories/', body: categories ?? categoryJson());

    await pumpScreen(tester, const ItemsScreen(), container);
    await tester.pumpAndSettle();
  }

  testSessionWidgets(
      'tapping Stock In from another tab activates it without a selector',
      (tester) async {
    await pumpInventory(tester);

    await tester.tap(find.textContaining('Stock Out'));
    await tester.pumpAndSettle();
    expect(find.text('PANTS-OUT'), findsOneWidget);

    await tester.tap(find.textContaining('Stock In'));
    await tester.pumpAndSettle();

    expect(find.text('Filter by category'), findsNothing);
    expect(find.text('ITEM-A'), findsOneWidget);
  });

  testSessionWidgets('second Stock In tap filters by category and All restores',
      (tester) async {
    await pumpInventory(tester);

    await tester.tap(find.textContaining('Stock In'));
    await tester.pumpAndSettle();
    expect(find.text('Filter by category'), findsOneWidget);
    expect(find.text('All Categories'), findsOneWidget);
    expect(find.text('Shirts'), findsOneWidget);

    await tester.tap(find.text('Shirts'));
    await tester.pumpAndSettle();

    expect(find.text('Category: Shirts'), findsOneWidget);
    expect(find.text('ITEM-A'), findsOneWidget);
    expect(find.text('ITEM-B'), findsNothing);
    expect(find.text('NO-CAT'), findsNothing);

    await tester.tap(find.textContaining('Stock In'));
    await tester.pumpAndSettle();
    final shirtsTile = find.widgetWithText(ListTile, 'Shirts');
    expect(
      find.descendant(of: shirtsTile, matching: find.byIcon(Icons.check)),
      findsOneWidget,
    );

    await tester.tap(find.text('All Categories'));
    await tester.pumpAndSettle();

    expect(find.text('Category: Shirts'), findsNothing);
    expect(find.text('ITEM-A'), findsOneWidget);
    expect(find.text('ITEM-B'), findsOneWidget);
    expect(find.text('NO-CAT'), findsOneWidget);
  });

  testSessionWidgets('category filter combines with search', (tester) async {
    await pumpInventory(tester);
    await tester.tap(find.textContaining('Stock In'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shirts'));
    await tester.pumpAndSettle();

    final search = find.byType(TextField);
    await tester.enterText(search, 'ITEM-A');
    await tester.pumpAndSettle();
    expect(widgetText('ITEM-A'), findsOneWidget);
    expect(widgetText('ITEM-B'), findsNothing);

    await tester.enterText(search, 'ITEM-B');
    await tester.pumpAndSettle();
    expect(widgetText('ITEM-A'), findsNothing);
    expect(widgetText('ITEM-B'), findsNothing);
    expect(find.text('No items found'), findsOneWidget);

    await tester.tap(find.textContaining('Stock In'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All Categories'));
    await tester.pumpAndSettle();
    expect(widgetText('ITEM-B'), findsOneWidget);
  });

  testSessionWidgets(
      'Stock Out ignores the selected category and Stock In preserves it',
      (tester) async {
    await pumpInventory(tester);
    await tester.tap(find.textContaining('Stock In'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shirts'));
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('Stock Out'));
    await tester.pumpAndSettle();
    expect(find.text('PANTS-OUT'), findsOneWidget);
    expect(find.text('ITEM-A'), findsNothing);
    expect(find.text('Category: Shirts'), findsNothing);

    await tester.tap(find.textContaining('Stock In'));
    await tester.pumpAndSettle();
    expect(find.text('Category: Shirts'), findsOneWidget);
    expect(find.text('ITEM-A'), findsOneWidget);
    expect(find.text('PANTS-OUT'), findsNothing);
  });

  testSessionWidgets('selector shows loading before categories arrive',
      (tester) async {
    useTallSurface(tester);
    seedAdminSession();
    seedItemStore(entries);
    mockItemSync(items: entries);
    mockGet('/api/orders/order-items/unpacked/', body: const []);
    mockGet('/api/items/size-ranges', body: sizeRangesJson());
    dioAdapter.onGet(
      '/api/items/categories/',
      (server) => server.reply(
        200,
        categoryJson(),
        delay: const Duration(milliseconds: 300),
      ),
    );

    await pumpScreen(tester, const ItemsScreen(), container);
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('Stock In'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(LoadingSkeleton), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('Shirts'), findsOneWidget);
  });

  testSessionWidgets('selector shows empty state when there are no categories',
      (tester) async {
    await pumpInventory(tester, categories: const []);

    await tester.tap(find.textContaining('Stock In'));
    await tester.pumpAndSettle();

    expect(find.text('No categories yet'), findsOneWidget);
    expect(find.text('All Categories'), findsNothing);
  });

  testSessionWidgets('selector error offers Retry', (tester) async {
    useTallSurface(tester);
    seedAdminSession();
    seedItemStore(entries);
    mockItemSync(items: entries);
    mockGet('/api/orders/order-items/unpacked/', body: const []);
    mockGet('/api/items/size-ranges', body: sizeRangesJson());
    mockGet('/api/items/categories/', status: 500, body: const {});

    await pumpScreen(tester, const ItemsScreen(), container);
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('Stock In'));
    await tester.pumpAndSettle();
    expect(find.text('Could not load categories'), findsOneWidget);

    mockGet('/api/items/categories/', body: categoryJson());
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.text('Could not load categories'), findsNothing);
    expect(find.text('Shirts'), findsOneWidget);
  });
}
