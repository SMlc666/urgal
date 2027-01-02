import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:urgal2_shell/session.dart';
import 'package:urgal2_shell/library.dart';
import 'package:urgal2_shell/main.dart';

class FakeChild implements SessionChild {
  final out = StreamController<List<int>>();
  final err = StreamController<List<int>>();
  final ended = Completer<int>();
  final commands = <String?>[];
  final signals = <ProcessSignal>[];
  @override
  Stream<List<int>> get stdout => out.stream;
  @override
  Stream<List<int>> get stderr => err.stream;
  @override
  Future<int> get exitCode => ended.future;
  @override
  Future<void> closeInput(String? command) async => commands.add(command);
  @override
  bool kill(ProcessSignal signal) {
    signals.add(signal);
    return true;
  }

  void status(String value) => out.add(ascii.encode(value));
  void finish(int code) {
    ended.complete(code); // process exit deliberately precedes pipe EOF
    unawaited(out.close());
    unawaited(err.close());
  }
}

class MemoryLibrary extends LibraryFile {
  MemoryLibrary() : super(File('/generated-shell-test-unused'));
  DemoLibrary value = const DemoLibrary();
  int saves = 0;
  @override
  Future<DemoLibrary> load() async => value;
  @override
  Future<void> save(DemoLibrary data) async {
    saves++;
    value = data;
  }
}

Future<void> tick() => Future<void>.delayed(Duration.zero);

void main() {
  testWidgets('actual demo shelf controls and clean history commit', (
    tester,
  ) async {
    final store = MemoryLibrary();
    final child = FakeChild();
    var launches = 0;
    final receipts = <String>[];
    await tester.pumpWidget(
      UrgalApp(
        libraryStore: store,
        receipt: receipts.add,
        launch: (id, engine) async {
          expect(id, 1);
          expect(engine, GeneratedEngine.demo);
          launches++;
          return child;
        },
      ),
    );
    await tester.pump();
    expect(find.text('Ready to play · 0 completed sessions'), findsOneWidget);
    await tester.pump();
    expect(
      receipts,
      containsAllInOrder(['SHELL/1 LIBRARY 0', 'SHELL/1 PLAY_FOCUSED 0']),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(launches, 1);
    expect(
      find.text('Starting native player… · 0 completed sessions'),
      findsOneWidget,
    );
    child.status('URGAL/1 READY 1\n');
    await tester.pump();
    expect(
      find.text('Native player is running · 0 completed sessions'),
      findsOneWidget,
    );
    expect(store.saves, 0);
    await tester.pump();
    expect(
      receipts,
      containsAll([
        'SHELL/1 STARTING 1',
        'SHELL/1 READY 1',
        'SHELL/1 CLOSE_FOCUSED 1',
      ]),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(child.commands, ['URGAL/1 CLOSE 1\n']);
    child.status('URGAL/1 CLOSED 1\n');
    child.finish(0);
    await tester.pump();
    expect(find.text('Ready to play · 1 completed sessions'), findsOneWidget);
    expect(store.saves, 1);
    expect(store.value.completedSessions, 1);
    expect(
      receipts,
      containsAllInOrder([
        'SHELL/1 STARTING 1',
        'SHELL/1 READY 1',
        'SHELL/1 CLOSE_REQUESTED 1',
        'SHELL/1 COMPLETED 1 1',
        'SHELL/1 IDLE 1',
      ]),
    );
  });

  testWidgets(
    'visible direct engine choices retain exact active history and generated receipts',
    (tester) async {
      final stores = {
        for (final engine in GeneratedEngine.values) engine: MemoryLibrary(),
      };
      final children = [FakeChild(), FakeChild(), FakeChild()];
      final launches = <GeneratedEngine>[];
      final receipts = <String>[];
      await tester.pumpWidget(
        UrgalApp(
          libraryStores: stores,
          receipt: receipts.add,
          launch: (id, engine) async {
            expect(id, launches.length + 1);
            launches.add(engine);
            return children[id - 1];
          },
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Siglus (F2)'));
      await tester.pump();
      expect(find.text('Generated Siglus'), findsOneWidget);
      await tester.pump();
      await tester.tap(find.text('Play Generated Siglus'));
      await tester.pump();
      expect(launches, [GeneratedEngine.siglus]);
      // Selection is refused during the actual active generation.
      await tester.sendKeyEvent(LogicalKeyboardKey.f3);
      await tester.pump();
      expect(find.text('Generated Siglus'), findsOneWidget);
      children[0].status('URGAL/1 READY 1\n');
      children[0].err.add(
        ascii.encode(
          'SIGLUS_GENERATED_FRAME pixels=57600 backend=Gl type=Cpu adapter="llvmpipe fixture"\nSIGLUS_GENERATED_IN',
        ),
      );
      children[0].err.add(
        ascii.encode(
          'PUT x=320 y=180\nETHORNELL_GENERATED_INPUT_STORED\nSIGLUS_GENERATED_SAVED\n',
        ),
      );
      await tester.pump();
      expect(
        receipts,
        containsAll([
          'SHELL/1 ENGINE 1 siglus FRAME 57600 Gl',
          'SHELL/1 ENGINE 1 siglus INPUT 320 180',
          'SHELL/1 ENGINE 1 siglus SAVED',
        ]),
      );
      expect(receipts.where((r) => r.contains('INPUT_STORED')), isEmpty);
      children[0].status('URGAL/1 CLOSED 1\n');
      children[0].finish(0);
      await tester.pump();
      expect(stores[GeneratedEngine.siglus]!.value.completedSessions, 1);
      expect(stores[GeneratedEngine.demo]!.saves, 0);
      expect(stores[GeneratedEngine.ethornell]!.saves, 0);
      await tester.pump(); // Actual Play focus after clean completion.
      await tester.sendKeyEvent(LogicalKeyboardKey.f3);
      await tester.pump();
      await tester.pump();
      expect(find.text('Generated Ethornell'), findsOneWidget);
      await tester.tap(find.text('Play Generated Ethornell'));
      await tester.pump();
      expect(launches, [GeneratedEngine.siglus, GeneratedEngine.ethornell]);
      children[1].status('URGAL/1 READY 2\nURGAL/1 CLOSED 2\n');
      children[1].err.add(
        ascii.encode(
          'ETHORNELL_GENERATED_INPUT_STORED\nETHORNELL_GENERATED_CLOSED\n',
        ),
      );
      children[1].finish(0);
      await tester.pump();
      expect(stores[GeneratedEngine.ethornell]!.value.completedSessions, 1);
      expect(stores[GeneratedEngine.siglus]!.value.completedSessions, 1);
      expect(
        receipts,
        containsAll([
          'SHELL/1 ENGINE 2 ethornell INPUT_STORED',
          'SHELL/1 ENGINE 2 ethornell CLOSED',
        ]),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pump();
      await tester.pump();
      expect(find.text('Generated Entis'), findsOneWidget);
      await tester.tap(find.text('Play Generated Entis'));
      await tester.pump();
      expect(launches, [
        GeneratedEngine.siglus,
        GeneratedEngine.ethornell,
        GeneratedEngine.entis,
      ]);
      await tester.sendKeyEvent(LogicalKeyboardKey.f4);
      await tester.pump();
      expect(find.text('Generated Entis'), findsOneWidget);
      children[2].status('URGAL/1 READY 3\n');
      children[2].err.add(
        ascii.encode(
          'entis TARGET backend=Gl type=Cpu adapter="llvmpipe fixture"\n'
          'entis PRESENTED revision=1 stage=0 redraw=true first_ready=true executed=39\n'
          'ETHORNELL_GENERATED_CLOSED\n',
        ),
      );
      await tester.pump();
      expect(stores[GeneratedEngine.entis]!.saves, 0);
      expect(
        receipts,
        containsAll([
          'SHELL/1 ENGINE 3 entis TARGET Gl',
          'SHELL/1 ENGINE 3 entis STAGE 0',
        ]),
      );
      expect(receipts, isNot(contains('SHELL/1 ENGINE 3 entis CLOSED')));
      children[2].status('URGAL/1 CLOSED 3\n');
      children[2].err.add(
        ascii.encode('entis RETIRED stage=2 executed=79\n'),
      );
      children[2].finish(0);
      await tester.pump();
      expect(stores[GeneratedEngine.entis]!.value.completedSessions, 1);
      expect(stores[GeneratedEngine.siglus]!.value.completedSessions, 1);
      expect(stores[GeneratedEngine.ethornell]!.value.completedSessions, 1);
      expect(stores[GeneratedEngine.hy]!.saves, 0);
      expect(stores[GeneratedEngine.demo]!.saves, 0);
      expect(receipts, contains('SHELL/1 ENGINE 3 entis RETIRED 2'));
    },
  );

  test(
    'generated diagnostic parser emits only finite matching engine markers',
    () {
      expect(
        generatedDiagnostic(
          GeneratedEngine.siglus,
          'SIGLUS_GENERATED_INPUT x=1279 y=719',
        ),
        'INPUT 1279 719',
      );
      expect(
        generatedDiagnostic(
          GeneratedEngine.siglus,
          'SIGLUS_GENERATED_INPUT x=1280 y=0',
        ),
        isNull,
      );
      expect(
        generatedDiagnostic(
          GeneratedEngine.siglus,
          'SIGLUS_GENERATED_INPUT x=01 y=0',
        ),
        isNull,
      );
      expect(
        generatedDiagnostic(
          GeneratedEngine.ethornell,
          'SIGLUS_GENERATED_SAVED',
        ),
        isNull,
      );
      expect(
        generatedDiagnostic(GeneratedEngine.demo, 'ETHORNELL_GENERATED_CLOSED'),
        isNull,
      );
      expect(
        generatedDiagnostic(
          GeneratedEngine.ethornell,
          'ETHORNELL_GENERATED_PRESENT width=320 height=240 backend=Vulkan type=Cpu adapter="llvmpipe fixture"',
        ),
        'FRAME 76800 Vulkan',
      );
      expect(
        generatedDiagnostic(
          GeneratedEngine.ethornell,
          'ETHORNELL_GENERATED_PRESENT width=320 height=240 backend=Vulkan type=DiscreteGpu adapter="llvmpipe fake"',
        ),
        isNull,
      );
      expect(
        generatedDiagnostic(
          GeneratedEngine.entis,
          'entis TARGET backend=Vulkan type=Cpu adapter="llvmpipe fixture"',
        ),
        'TARGET Vulkan',
      );
      expect(
        generatedDiagnostic(
          GeneratedEngine.entis,
          'entis PRESENTED revision=3 stage=2 redraw=true first_ready=false executed=79',
        ),
        'STAGE 2',
      );
      for (final line in [
        'entis TARGET backend=Gl type=DiscreteGpu adapter="llvmpipe fake"',
        'entis PRESENTED revision=2 stage=2 redraw=true first_ready=false executed=79',
        'entis RETIRED stage=2 executed=80',
        'ETHORNELL_GENERATED_CLOSED',
      ]) {
        expect(generatedDiagnostic(GeneratedEngine.entis, line), isNull);
      }
      expect(
        generatedDiagnostic(
          GeneratedEngine.hy,
          'entis RETIRED stage=2 executed=79',
        ),
        isNull,
      );
    },
  );

  test(
    'exact fragmented READY, CLOSED and clean exit; reject overlap',
    () async {
      final child = FakeChild();
      var starts = 0, completions = 0;
      final session = SessionController(
        startChild: (id, engine) async {
          expect(id, 1);
          starts++;
          return child;
        },
        onCompleted: (_) async {
          completions++;
        },
      );
      final done = session.play();
      await session.play();
      expect(starts, 1);
      await tick();
      child.status('URGAL/1 RE');
      child.status('ADY 1\n');
      child.err.add(List.filled(10000, 65));
      await tick();
      expect(session.state, SessionState.playing);
      expect(completions, 0);
      session.close();
      session.close();
      expect(child.commands, ['URGAL/1 CLOSE 1\n']);
      child.status('URGAL/1 CLOSED 1\n');
      child.finish(0);
      await done;
      expect(completions, 1);
      expect(session.state, SessionState.idle);
      session.dispose();
    },
  );

  test(
    'second session has new ID; native window close is legitimate',
    () async {
      final children = [FakeChild(), FakeChild()];
      var starts = 0, completions = 0;
      final session = SessionController(
        startChild: (id, engine) async {
          expect(id, starts + 1);
          return children[starts++];
        },
        onCompleted: (_) async {
          completions++;
        },
      );
      for (var i = 0; i < 2; i++) {
        final done = session.play();
        await tick();
        children[i].status('URGAL/1 READY ${i + 1}\nURGAL/1 CLOSED ${i + 1}\n');
        children[i].finish(0);
        await done;
        expect(session.state, SessionState.idle);
      }
      expect(completions, 2);
      session.dispose();
    },
  );

  test('close before READY is cancellation, even if READY races', () async {
    for (final races in [false, true]) {
      final child = FakeChild();
      final started = Completer<SessionChild>();
      var completions = 0;
      final session = SessionController(
        startChild: (_, __) => started.future,
        onCompleted: (_) async {
          completions++;
        },
      );
      final done = session.play();
      session.close();
      started.complete(child);
      await tick();
      expect(child.commands, ['URGAL/1 CLOSE 1\n']);
      if (races) child.status('URGAL/1 READY 1\n');
      child.status('URGAL/1 CLOSED 1\n');
      child.finish(0);
      await done;
      expect(session.state, SessionState.idle);
      expect(completions, 0);
      session.dispose();
    }
  });

  test(
    'malformed, stale, duplicate, missing, nonzero receipts never commit',
    () async {
      final cases = <(String, int)>[
        ('URGAL/1 READY 2\nURGAL/1 CLOSED 2\n', 0),
        ('URGAL/1 READY 01\n', 0),
        ('URGAL/1 READY 1\r\n', 0),
        ('URGAL/1 READY 1\nURGAL/1 READY 1\n', 0),
        ('URGAL/1 READY 1\nURGAL/1 CLOSED 1\nURGAL/1 CLOSED 1\n', 0),
        ('URGAL/1 CLOSED 1\n', 0),
        ('URGAL/1 READY 1\n', 0),
        ('URGAL/1 READY 1\nURGAL/1 CLOSED 1', 0),
        ('URGAL/1 READY 1\nURGAL/1 CLOSED 1\n', 9),
        ('URGAL/1 ERROR 1 PLAYER_FAILED\n', 1),
        ('${List.filled(130, 'x').join()}\n', 0),
        ('unexpected stdout\n', 0),
      ];
      for (final (wire, code) in cases) {
        final child = FakeChild();
        var completions = 0;
        final session = SessionController(
          startChild: (_, __) async => child,
          onCompleted: (_) async {
            completions++;
          },
        );
        final done = session.play();
        await tick();
        child.status(wire);
        child.finish(code);
        await done;
        expect(session.state, SessionState.failed, reason: wire);
        expect(completions, 0);
        expect(session.busy, false);
        session.dispose();
      }
    },
  );

  test('readiness timeout terminates and never records play', () async {
    final child = FakeChild();
    var completions = 0;
    final session = SessionController(
      startChild: (_, __) async => child,
      startTimeout: const Duration(milliseconds: 20),
      forceTimeout: const Duration(milliseconds: 100),
      onCompleted: (_) async {
        completions++;
      },
    );
    final done = session.play();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(child.signals, [ProcessSignal.sigterm]);
    child.finish(1);
    await done;
    expect(session.state, SessionState.failed);
    expect(completions, 0);
    session.dispose();
  });

  test('valid slow shutdown survives native ten-second GPU drain', () {
    fakeAsync((time) {
      final child = FakeChild();
      var completions = 0;
      var finished = false;
      final session = SessionController(
        startChild: (_, __) async => child,
        onCompleted: (_) async {
          completions++;
        },
      );
      session.play().then((_) {
        finished = true;
      });
      time.flushMicrotasks();
      child.status('URGAL/1 READY 1\n');
      time.flushMicrotasks();
      expect(session.state, SessionState.playing);
      session.close();
      time.elapse(const Duration(seconds: 11));
      expect(child.signals, isEmpty);
      expect(completions, 0);
      child.status('URGAL/1 CLOSED 1\n');
      child.finish(0);
      time.flushMicrotasks();
      time.elapse(Duration.zero);
      time.flushMicrotasks();
      expect(
        finished,
        true,
        reason:
            "state ${session.state}, busy ${session.busy}, timers ${time.pendingTimers}",
      );
      expect(session.state, SessionState.idle);
      expect(completions, 1);
      session.dispose();
    });
  });

  test('hung close escalates and refuses overlapping unconfirmed child', () {
    fakeAsync((time) {
      final child = FakeChild();
      var starts = 0;
      var finished = false;
      final session = SessionController(
        startChild: (_, __) async {
          starts++;
          return child;
        },
        onCompleted: (_) async {
          fail('Unverified completion');
        },
      );
      session.play().then((_) {
        finished = true;
      });
      time.flushMicrotasks();
      child.status('URGAL/1 READY 1\n');
      time.flushMicrotasks();
      session.close();
      time.elapse(const Duration(seconds: 15));
      expect(child.signals, [ProcessSignal.sigterm]);
      time.elapse(const Duration(seconds: 3));
      expect(child.signals, [ProcessSignal.sigterm, ProcessSignal.sigkill]);
      // Neither process exit nor pipe EOF observed; finite pipe deadline fails.
      time.elapse(const Duration(seconds: 3));
      time.flushMicrotasks();
      time.elapse(Duration.zero);
      time.flushMicrotasks();
      expect(
        finished,
        true,
        reason:
            "state ${session.state}, busy ${session.busy}, timers ${time.pendingTimers}",
      );
      expect(session.state, SessionState.failed);
      expect(session.canStart, false);
      session.play();
      time.flushMicrotasks();
      expect(starts, 1);
      child.finish(1);
      time.flushMicrotasks();
      session.dispose();
    });
  });

  test(
    'timed-out spawn does not permit another session; late child is killed',
    () async {
      final started = Completer<SessionChild>();
      final child = FakeChild();
      var starts = 0;
      final session = SessionController(
        startChild: (_, __) {
          starts++;
          return started.future;
        },
        startTimeout: const Duration(milliseconds: 20),
        onCompleted: (_) async {
          fail('Unverified completion');
        },
      );
      await session.play();
      expect(session.state, SessionState.failed);
      expect(session.canStart, false);
      await session.play();
      expect(starts, 1);
      started.complete(child);
      await tick();
      expect(child.signals, [ProcessSignal.sigkill]);
      child.finish(1);
      session.dispose();
    },
  );

  test('clean process exit but failed library commit is not success', () async {
    final child = FakeChild();
    final session = SessionController(
      startChild: (_, __) async => child,
      onCompleted: (_) async {
        throw StateError('write failed');
      },
    );
    final done = session.play();
    await tick();
    child.status('URGAL/1 READY 1\nURGAL/1 CLOSED 1\n');
    child.finish(0);
    await done;
    expect(session.state, SessionState.failed);
    session.dispose();
  });
}
