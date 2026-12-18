import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart' as prism;

import 'package:cy_shine_music/core/models/enums.dart';
import 'package:cy_shine_music/features/settings/widgets/discovery_source_order_sheet.dart';
import 'package:cy_shine_music/theme/app_theme.dart';

import 'helpers/prism_test_environment.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const initialOrder = [
    MusicSource.wy,
    MusicSource.tx,
    MusicSource.kg,
    MusicSource.kw,
    MusicSource.mg,
    MusicSource.qs,
  ];

  Future<void> openSheet(
    WidgetTester tester, {
    required Size size,
    required ValueChanged<List<MusicSource>> onChanged,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });

    await tester.pumpWidget(
      MaterialApp(
        builder: buildPrismTestEnvironment,
        theme: AppTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () => showDiscoverySourceOrderSheet(
                  context,
                  order: initialOrder,
                  onChanged: (next) async => onChanged(next),
                ),
                child: const Text('打开平台排序'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开平台排序'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'mobile order sheet renders grouped borderless rows, supports drag reorder and drags to 2/3 detent',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      List<MusicSource>? updatedOrder;
      await openSheet(
        tester,
        size: const Size(390, 844),
        onChanged: (next) => updatedOrder = next,
      );

      final listFinder = find.byKey(
        const ValueKey('discovery-source-order-list'),
      );
      expect(listFinder, findsOneWidget);
      expect(
        find.descendant(of: listFinder, matching: find.byType(prism.Card)),
        findsNothing,
      );

      final dividers = tester
          .widgetList<Divider>(
            find.descendant(of: listFinder, matching: find.byType(Divider)),
          )
          .toList();
      expect(dividers, hasLength(initialOrder.length - 1));
      for (final divider in dividers) {
        expect(divider.indent, 44);
        expect(divider.endIndent, 16);
      }

      expect(
        find.descendant(
          of: find.byKey(const ValueKey('discovery-order-rank-wy')),
          matching: find.text('默认'),
        ),
        findsOneWidget,
      );
      for (var i = 1; i < initialOrder.length; i++) {
        expect(
          find.descendant(
            of: find.byKey(
              ValueKey('discovery-order-rank-${initialOrder[i].code}'),
            ),
            matching: find.text('${i + 1}'),
          ),
          findsOneWidget,
        );
      }

      // Drag tx above wy -> tx becomes default.
      final txHandle = find.byKey(const ValueKey('discovery-order-drag-tx'));
      final wyTop = tester.getTopLeft(find.text('网易云'));
      final txCenter = tester.getCenter(txHandle);
      await tester.timedDrag(
        txHandle,
        Offset(0, wyTop.dy - txCenter.dy - 14),
        const Duration(milliseconds: 350),
      );
      await tester.pumpAndSettle();

      expect(updatedOrder, [
        MusicSource.tx,
        MusicSource.wy,
        MusicSource.kg,
        MusicSource.kw,
        MusicSource.mg,
        MusicSource.qs,
      ]);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('discovery-order-rank-tx')),
          matching: find.text('默认'),
        ),
        findsOneWidget,
      );

      // Drag sheet upward from initial 0.5 detent to the 2/3 screen detent.
      final handleFinder = find.byType(prism.SheetDragHandle);
      final initialHeight = 844.0 - tester.getTopLeft(handleFinder).dy;
      expect(initialHeight, lessThan(844 * 0.6));

      await tester.timedDrag(
        find.text('发现页平台顺序'),
        const Offset(0, -150),
        const Duration(milliseconds: 280),
      );
      await tester.pumpAndSettle();

      final expandedHeight = 844.0 - tester.getTopLeft(handleFinder).dy;
      expect(expandedHeight, greaterThanOrEqualTo(844 * (2 / 3) - 20));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop order sheet supports drag reorder and right-click set as default',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      List<MusicSource>? updatedOrder;
      await openSheet(
        tester,
        size: const Size(1000, 800),
        onChanged: (next) => updatedOrder = next,
      );

      final kgHandle = find.byKey(const ValueKey('discovery-order-drag-kg'));
      final wyTop = tester.getTopLeft(find.text('网易云'));
      final kgCenter = tester.getCenter(kgHandle);
      await tester.timedDrag(
        kgHandle,
        Offset(0, wyTop.dy - kgCenter.dy - 14),
        const Duration(milliseconds: 350),
      );
      await tester.pumpAndSettle();

      expect(updatedOrder?.first, MusicSource.kg);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('discovery-order-rank-kg')),
          matching: find.text('默认'),
        ),
        findsOneWidget,
      );

      // Right-click a non-default row (QQ) -> 设为默认 promotes it to index 0.
      await tester.tapAt(
        tester.getCenter(find.text('QQ')),
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('设为默认'), findsOneWidget);
      await tester.tap(find.text('设为默认'));
      await tester.pumpAndSettle();

      expect(updatedOrder, [
        MusicSource.tx,
        MusicSource.kg,
        MusicSource.wy,
        MusicSource.kw,
        MusicSource.mg,
        MusicSource.qs,
      ]);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('discovery-order-rank-tx')),
          matching: find.text('默认'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
