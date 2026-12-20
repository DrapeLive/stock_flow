import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/shared/loading_skeleton.dart';

void main() {
  final painted = find.descendant(
    of: find.byType(LoadingSkeleton),
    matching: find.byType(CustomPaint),
  );

  Widget screen(Widget child, {bool reduceMotion = false}) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduceMotion),
          child: Scaffold(body: child),
        ),
      );

  testWidgets('a fast result cancels the placeholder reveal', (tester) async {
    await tester.pumpWidget(screen(const LoadingSkeleton()));
    await tester.pump(const Duration(milliseconds: 90));
    expect(painted, findsNothing);
    await tester.pumpWidget(screen(const Text('Cached content')));
    await tester.pumpAndSettle();
    expect(find.text('Cached content'), findsOneWidget);
    expect(find.byType(LoadingSkeleton), findsNothing);
  });

  testWidgets('reduced motion leaves a static inline pagination placeholder', (
    tester,
  ) async {
    await tester.pumpWidget(
      screen(
        ListView(
          children: const [
            Text('Existing row'),
            LoadingSkeleton(
              layout: LoadingSkeletonLayout.ledger,
              inline: true,
              count: 1,
              label: 'Loading more transactions',
            ),
          ],
        ),
        reduceMotion: true,
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 150));
    expect(painted, findsOneWidget);
    expect(find.text('Existing row'), findsOneWidget);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('hidden skeletons stop scheduling animation frames', (
    tester,
  ) async {
    final active = ValueNotifier(true);
    addTearDown(active.dispose);
    await tester.pumpWidget(
      screen(
        ValueListenableBuilder(
          valueListenable: active,
          child: const LoadingSkeleton(layout: LoadingSkeletonLayout.cards),
          builder: (_, value, child) =>
              TickerMode(enabled: value, child: child!),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 150));
    expect(painted, findsOneWidget);
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    active.value = false;
    await tester.pumpAndSettle();
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('one additional stock row reserves the height of an item card',
      (tester) async {
    await tester.pumpWidget(
      screen(
        ListView(
          children: const [
            LoadingSkeleton(
              layout: LoadingSkeletonLayout.stock,
              inline: true,
              count: 1,
              padding: EdgeInsets.zero,
            ),
          ],
        ),
        reduceMotion: true,
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 150));
    expect(tester.getSize(painted).height, 78);
  });

  testWidgets('invoice setup and Sales Rules share the first two sections',
      (tester) async {
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    for (final (layout, height) in const [
      (LoadingSkeletonLayout.invoiceSetup, 592.0),
      (LoadingSkeletonLayout.salesRules, 327.0),
    ]) {
      await tester.pumpWidget(
        screen(
          ListView(
            children: [
              LoadingSkeleton(
                layout: layout,
                inline: layout == LoadingSkeletonLayout.salesRules,
                padding: EdgeInsets.zero,
              ),
            ],
          ),
          reduceMotion: true,
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 150));
      expect(tester.getSize(painted), Size(320, height));
      expect(tester.takeException(), isNull);
    }
  });
}
