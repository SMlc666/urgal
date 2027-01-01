import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:urgal2_shell/android_generated.dart';

void main() {
  test(
    'sub-minimum viewport suspends rather than admitting impossible pixels',
    () {
      expect(generatedViewportExtent(42, 24, 1), (width: 0, height: 0));
      expect(generatedViewportExtent(128, 72, 1), (width: 128, height: 72));
      expect(generatedViewportExtent(64, 36, 2), (width: 128, height: 72));
      expect(generatedViewportExtent(8192, 4608, 1), (
        width: 4096,
        height: 2304,
      ));
      expect(generatedViewportExtent(double.infinity, 72, 1), isNull);
    },
  );

  testWidgets(
    'compact landscape preserves real viewport and separate controls',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 180);
      // Explicitly bind the logical test viewport as well as its real
      // physical metrics; compare actual render-box geometry, not just DPR.
      await tester.binding.setSurfaceSize(const Size(320, 180));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const GeneratedAndroidApp());
      await tester.pumpAndSettle();
      final screen = tester.getRect(find.byType(Scaffold));
      expect(screen.size, const Size(320, 180));
      expect(
        tester.view.physicalSize / tester.view.devicePixelRatio,
        screen.size,
      );
      final viewport = tester.getRect(
        find.byKey(const ValueKey('generated-native-viewport')),
      );
      expect(viewport.width, greaterThanOrEqualTo(128));
      expect(viewport.height, greaterThanOrEqualTo(72));
      expect(viewport.width / viewport.height, closeTo(16 / 9, .01));
      expect(find.text('Start generated demo'), findsOneWidget);
      // Compact layout keeps the one currently actionable control visible.
      expect(find.text('Close native owner'), findsNothing);
      final action = tester.getRect(
        find.byKey(const ValueKey('generated-native-action')),
      );
      final label = tester.getRect(find.text('Start generated demo'));
      void inside(Rect inner, Rect outer) {
        expect(inner.left, greaterThanOrEqualTo(outer.left));
        expect(inner.top, greaterThanOrEqualTo(outer.top));
        expect(inner.right, lessThanOrEqualTo(outer.right));
        expect(inner.bottom, lessThanOrEqualTo(outer.bottom));
      }

      inside(viewport, screen);
      inside(action, screen);
      inside(label, action);
      expect(action.overlaps(viewport), false);
      expect(action.height, greaterThanOrEqualTo(40));
      expect(tester.takeException(), isNull);
    },
  );

  test('new desired extent survives a canceled command while busy', () {
    final budget = GeneratedReconcileBudget();
    final issued = budget.revision;
    budget.changed(); // rotation or lifecycle arrived during the command
    expect(
      budget.after('resize', issued, completed: false, recoverable: true),
      true,
    );
    final latest = budget.revision;
    expect(
      budget.after('resize', latest, completed: false, recoverable: true),
      true,
    );
    expect(
      budget.after('resize', latest, completed: false, recoverable: true),
      false,
    );
  });
  test(
    'no same-generation confirm replay; only new desired state reconciles',
    () {
      final budget = GeneratedReconcileBudget();
      final issued = budget.revision;
      expect(
        budget.after('confirm', issued, completed: false, recoverable: true),
        false,
      );
      budget.changed();
      // The caller only reconciles pause/resume/resize, never confirm.
      expect(
        budget.after('confirm', issued, completed: false, recoverable: true),
        true,
      );
      expect(
        budget.after(
          'confirm',
          budget.revision,
          completed: false,
          recoverable: true,
        ),
        false,
      );
      expect(
        budget.after(
          'resume',
          budget.revision,
          completed: false,
          recoverable: false,
        ),
        false,
      );
    },
  );
}
