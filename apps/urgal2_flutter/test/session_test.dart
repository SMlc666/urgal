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
        launch: (id) async {
          expect(id, 1);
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

  test(
    'exact fragmented READY, CLOSED and clean exit; reject overlap',
    () async {
      final child = FakeChild();
      var starts = 0, completions = 0;
      final session = SessionController(
        startChild: (id) async {
          expect(id, 1);
          starts++;
          return child;
        },
        onCompleted: () async {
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
        startChild: (id) async {
          expect(id, starts + 1);
          return children[starts++];
        },
        onCompleted: () async {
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
        startChild: (_) => started.future,
        onCompleted: () async {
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
          startChild: (_) async => child,
          onCompleted: () async {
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
      startChild: (_) async => child,
      startTimeout: const Duration(milliseconds: 20),
      forceTimeout: const Duration(milliseconds: 100),
      onCompleted: () async {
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
        startChild: (_) async => child,
        onCompleted: () async {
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
        startChild: (_) async {
          starts++;
          return child;
        },
        onCompleted: () async {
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
        startChild: (_) {
          starts++;
          return started.future;
        },
        startTimeout: const Duration(milliseconds: 20),
        onCompleted: () async {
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
      startChild: (_) async => child,
      onCompleted: () async {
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
