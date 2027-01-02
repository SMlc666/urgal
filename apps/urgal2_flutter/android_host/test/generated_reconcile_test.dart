import 'package:flutter/services.dart';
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
  test('Ethornell requires its authored 4:3 meaningful extent', () {
    expect(
      generatedViewportExtent(128, 72, 1, engine: GeneratedEngine.ethornell),
      (width: 0, height: 0),
    );
    expect(
      generatedViewportExtent(128, 96, 1, engine: GeneratedEngine.ethornell),
      (width: 128, height: 96),
    );
    expect(GeneratedEngine.demo.aspectRatio, 16 / 9);
    expect(GeneratedEngine.ethornell.aspectRatio, 4 / 3);
  });

  testWidgets(
    'compact Ethornell selection keeps 4:3 viewport and Start accessible',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 180);
      await tester.binding.setSurfaceSize(const Size(320, 180));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const GeneratedAndroidApp());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('generated-native-engine')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ethornell generated').last);
      await tester.pumpAndSettle();
      final viewport = tester.getRect(
        find.byKey(const ValueKey('generated-native-viewport')),
      );
      final action = tester.getRect(
        find.byKey(const ValueKey('generated-native-action')),
      );
      expect(viewport.width, greaterThanOrEqualTo(128));
      expect(viewport.height, greaterThanOrEqualTo(96));
      expect(viewport.width / viewport.height, closeTo(4 / 3, .01));
      expect(find.text('Start generated Ethornell'), findsOneWidget);
      expect(action.overlaps(viewport), false);
      expect(action.height, greaterThanOrEqualTo(40));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'mocked native receipt locks engine and permits only one authored confirm',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      const channel = MethodChannel('org.urgal/native2-generated');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'start') return {'sessionId': 7, 'textureId': 11};
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(const GeneratedAndroidApp(nativeAvailable: true));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('generated-native-engine')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ethornell generated').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start generated Ethornell'));
      await tester.pumpAndSettle();
      final start = calls.singleWhere((c) => c.method == 'start');
      final args = start.arguments as Map;
      expect(args.keys.toSet(), {'engine', 'width', 'height'});
      expect(args['engine'], 'ethornell');
      expect(
        (args['width'] as int) / (args['height'] as int),
        closeTo(4 / 3, .02),
      );
      expect(
        find.byKey(const ValueKey('generated-native-engine')),
        findsNothing,
      );
      final viewport = find.byKey(const ValueKey('generated-native-viewport'));
      await tester.tap(viewport);
      await tester.pumpAndSettle();
      expect(find.text('Native authored input stored'), findsOneWidget);
      await tester.tap(viewport);
      await tester.pumpAndSettle();
      final confirms = calls.where((c) => c.method == 'confirm').toList();
      expect(confirms.length, 1);
      expect(confirms.single.arguments, {'sessionId': 7});
      await tester.tap(find.text('Close native owner'));
      await tester.pumpAndSettle();
      expect(calls.where((c) => c.method == 'close').length, 1);
      expect(
        find.byKey(const ValueKey('generated-native-engine')),
        findsOneWidget,
      );
      expect(find.text('Start generated Ethornell'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'mocked Entis receipt admits two advances and refuses a third',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      const channel = MethodChannel('org.urgal/native2-generated');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'start') return {'sessionId': 7, 'textureId': 11};
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(const GeneratedAndroidApp(nativeAvailable: true));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('generated-native-engine')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Entis generated').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start generated Entis'));
      await tester.pumpAndSettle();
      final start = calls.singleWhere((c) => c.method == 'start');
      final args = start.arguments as Map;
      expect(args.keys.toSet(), {'engine', 'width', 'height'});
      expect(args['engine'], 'entis');
      expect(
        (args['width'] as int) / (args['height'] as int),
        closeTo(4 / 3, .02),
      );
      expect(
        find.byKey(const ValueKey('generated-native-engine')),
        findsNothing,
      );
      final viewport = find.byKey(const ValueKey('generated-native-viewport'));
      await tester.tap(viewport);
      await tester.pumpAndSettle();
      expect(find.text('Native Entis stage 1 presented'), findsOneWidget);
      await tester.tap(viewport);
      await tester.pumpAndSettle();
      expect(find.text('Native Entis stage 2 presented'), findsOneWidget);
      await tester.tap(viewport);
      await tester.pumpAndSettle();
      final confirms = calls.where((c) => c.method == 'confirm').toList();
      expect(confirms.length, 2);
      expect(confirms.map((c) => c.arguments), everyElement({'sessionId': 7}));
      await tester.tap(find.text('Close native owner'));
      await tester.pumpAndSettle();
      expect(calls.where((c) => c.method == 'close').length, 1);
      expect(
        find.byKey(const ValueKey('generated-native-engine')),
        findsOneWidget,
      );
      expect(find.text('Start generated Entis'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
