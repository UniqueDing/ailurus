import 'package:ailurus/features/events/presentation/widgets/editor_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final variant in [
    (name: 'narrow', screen: const Size(331, 800), width: 295.0),
    (name: 'desktop', screen: const Size(1280, 800), width: 380.0),
  ]) {
    testWidgets('dropdown popup aligns with its field on ${variant.name}', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = variant.screen;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var selected = 'regular';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: variant.width,
                child: StatefulBuilder(
                  builder: (context, setState) => DropdownField<String>(
                    key: const ValueKey('test-dropdown-field'),
                    label: '农历月份',
                    value: selected,
                    items: const [
                      DropdownMenuItem(value: 'regular', child: Text('普通月份')),
                      DropdownMenuItem(value: 'leap', child: Text('农历闰月')),
                      DropdownMenuItem(value: 'skip', child: Text('没有闰月时跳过')),
                    ],
                    onChanged: (value) => setState(() => selected = value!),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      final field = find.byKey(const ValueKey('test-dropdown-field'));
      final fieldRect = tester.getRect(field);
      await tester.tap(field);
      await tester.pumpAndSettle();

      // The unselected option exists only in the popup. Its nearest transparent
      // Material is the popup's actual surface, not the padded option label.
      final option = find.text('农历闰月');
      expect(option, findsOneWidget);
      final popup = find
          .ancestor(
            of: option,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Material &&
                  widget.type == MaterialType.transparency,
            ),
          )
          .first;
      expect(popup, findsOneWidget);
      final popupRect = tester.getRect(popup);
      expect(popupRect.width, lessThanOrEqualTo(fieldRect.width + 0.5));
      expect(popupRect.left, closeTo(fieldRect.left, 0.5));
      expect(popupRect.right, lessThanOrEqualTo(fieldRect.right + 0.5));

      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(selected, 'leap');
      expect(find.text('农历闰月'), findsOneWidget);
      expect(find.text('没有闰月时跳过'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
