import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

void main() {
  group('AppButton', () {
    testWidgets('renders label correctly', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppButton(
              label: 'Test Button',
              onPressed: () {},
            ),
          ),
        ),
      );

      expect(find.text('Test Button'), findsOneWidget);
    });

    testWidgets('calls onPressed when tapped', (tester) async {
      bool wasPressed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppButton(
              label: 'Tap Me',
              onPressed: () => wasPressed = true,
            ),
          ),
        ),
      );

      await tester.tap(find.text('Tap Me'));
      expect(wasPressed, true);
    });

    testWidgets('shows icon when provided', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppButton(
              label: 'With Icon',
              icon: Icons.add,
              onPressed: () {},
            ),
          ),
        ),
      );

      expect(find.byIcon(Icons.add), findsOneWidget);
    });

    testWidgets('disables button when onPressed is null', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AppButton(
              label: 'Disabled',
              onPressed: null,
            ),
          ),
        ),
      );

      final button = tester.widget<ElevatedButton>(find.byType(ElevatedButton));
      expect(button.onPressed, isNull);
    });

    testWidgets('shows loading indicator when loading', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppButton(
              label: 'Loading',
              onPressed: () {},
              isLoading: true,
            ),
          ),
        ),
      );

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('expands to full width when fullWidth is true', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: AppButton(
                  // API drift: `fullWidth` was renamed to `isFullWidth`.
                  label: 'Full Width',
                  onPressed: () {},
                  isFullWidth: true,
                ),
              ),
            ),
          ),
        ),
      );

      final button = tester.getSize(find.byType(AppButton));
      expect(button.width, 300);
    });
  });

  group('large text and long labels', () {
    const label = 'Send the invoice to the customer';
    Future<Size> show(WidgetTester tester, double scale,
        {double width = 220}) async {
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: AppButton(
                    label: label, icon: Icons.send, onPressed: () {}),
              ),
            ),
          ),
        ),
      ));
      expect(tester.takeException(), isNull); // no overflow
      return tester.getSize(find.byType(AppButton));
    }

    testWidgets('normal text: one line of the usual height', (tester) async {
      expect(await show(tester, 1), const Size(220, 44));
    });

    testWidgets('200 %: the button grows and the whole label is readable',
        (tester) async {
      expect((await show(tester, 2, width: 300)).height,
          greaterThanOrEqualTo(88));
      final text = tester.renderObject<RenderParagraph>(find.text(label));
      expect(text.didExceedMaxLines, isFalse);
    });
  });

  // The buttons of the app's theme are as wide as they can be. Beside another
  // widget that is endless: the picture, file, signature and scan fields of
  // every form could not be laid out.
  group("in the app's theme, not of full width", () {
    for (final variant in AppButtonVariant.values) {
      for (final (name, theme) in [
        ('light', AppTheme.light),
        ('dark', AppTheme.dark),
      ]) {
        testWidgets('${variant.name}, $name: as wide as its label',
            (tester) async {
          await tester.pumpWidget(MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Row(children: [
                AppButton(
                    label: 'Add',
                    variant: variant,
                    isFullWidth: false,
                    onPressed: () {}),
                const Text('beside'),
              ]),
            ),
          ));
          expect(tester.takeException(), isNull);
          final size = tester.getSize(find.byType(AppButton));
          expect(size.width, inInclusiveRange(44, 200));
          expect(size.height, 44);
        });
      }
    }
  });

  group('AppButton Variants', () {
    testWidgets('primary variant renders correctly', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppButton(
              label: 'Primary',
              variant: AppButtonVariant.primary,
              onPressed: () {},
            ),
          ),
        ),
      );

      expect(find.text('Primary'), findsOneWidget);
    });

    testWidgets('secondary variant renders correctly', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppButton(
              label: 'Secondary',
              variant: AppButtonVariant.secondary,
              onPressed: () {},
            ),
          ),
        ),
      );

      expect(find.text('Secondary'), findsOneWidget);
    });

    testWidgets('destructive variant renders correctly', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppButton(
              label: 'Delete',
              variant: AppButtonVariant.destructive,
              onPressed: () {},
            ),
          ),
        ),
      );

      expect(find.text('Delete'), findsOneWidget);
    });
  });
}
