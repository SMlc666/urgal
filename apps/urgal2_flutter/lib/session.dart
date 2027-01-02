import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'library.dart';

enum SessionState { idle, starting, playing, closing, failed }

abstract interface class SessionChild {
  Stream<List<int>> get stdout;
  Stream<List<int>> get stderr;
  Future<int> get exitCode;
  Future<void> closeInput(String? command);
  bool kill(ProcessSignal signal);
}

class NativeSessionChild implements SessionChild {
  NativeSessionChild(this.process);
  final Process process;
  @override
  Stream<List<int>> get stdout => process.stdout;
  @override
  Stream<List<int>> get stderr => process.stderr;
  @override
  Future<int> get exitCode => process.exitCode;
  @override
  Future<void> closeInput(String? command) async {
    if (command != null) {
      process.stdin.write(command);
      await process.stdin.flush();
    }
    await process.stdin.close();
  }

  @override
  bool kill(ProcessSignal signal) => process.kill(signal);

  static Future<SessionChild> start(
    int sessionId,
    GeneratedEngine engine,
  ) async {
    final bundle = File(Platform.resolvedExecutable).parent;
    final executable = File('${bundle.path}/libexec/urgal-native-runtime');
    // No PATH lookup, arbitrary argument, user path, or shell evaluation.
    final process = await Process.start(
      executable.absolute.path,
      ['window-player', '--session-id', '$sessionId', engine.argument],
      environment: engine == GeneratedEngine.hy
          ? {
              'URGAL2_GENERATED_HY_READ_DIR': LibraryFile.linux(
                Platform.environment,
                engine: engine,
              ).file.parent.uri.resolve('generated-hy/').toFilePath(),
            }
          : null,
      runInShell: false,
    );
    return NativeSessionChild(process);
  }
}

typedef StartChild = Future<SessionChild> Function(
  int id,
  GeneratedEngine engine,
);
typedef GeneratedReceipt = void Function(
  int id,
  GeneratedEngine engine,
  String body,
);

/// One process, one generation, no frame traffic. A library completion is
/// emitted exactly once only after READY/CLOSED plus a successful process exit.
class SessionController extends ChangeNotifier {
  SessionController({
    required this.startChild,
    required this.onCompleted,
    this.onGeneratedReceipt,
    this.startTimeout = const Duration(seconds: 20),
    // Native GPU drain itself can legitimately take ten seconds.
    this.closeTimeout = const Duration(seconds: 15),
    this.forceTimeout = const Duration(seconds: 3),
    this.pipeDrainTimeout = const Duration(seconds: 3),
  });
  final StartChild startChild;
  final Future<void> Function(GeneratedEngine engine) onCompleted;
  final GeneratedReceipt? onGeneratedReceipt;
  final Duration startTimeout;
  final Duration closeTimeout;
  final Duration forceTimeout;
  final Duration pipeDrainTimeout;
  SessionState state = SessionState.idle;
  String? error;
  int _nextId = 0;
  _Active? _active;
  bool _disposed = false;
  bool _unreaped = false;

  int? get activeId => _active?.id;
  GeneratedEngine? get activeEngine => _active?.engine;
  bool get busy => _active != null;
  bool get canStart => !busy && !_unreaped && !_disposed;

  Future<void> play([GeneratedEngine engine = GeneratedEngine.demo]) async {
    if (!canStart) return;
    if (_nextId == 0x7fffffffffffffff) {
      state = SessionState.failed;
      error = 'Session ID exhausted';
      _changed();
      return;
    }
    final active = _Active(++_nextId, engine);
    _active = active;
    state = SessionState.starting;
    error = null;
    _changed();
    try {
      // Bound UI readiness even if the platform process launch itself stalls.
      final launched = startChild(active.id, active.engine);
      launched.then(
        (lateChild) {
          active.launchSettled = true;
          if (active.abandoned) {
            // A timed-out launch can still produce a child. Drain its pipes and
            // terminate it, but never admit another generation until app restart.
            lateChild.stdout.drain<void>().ignore();
            lateChild.stderr.drain<void>().ignore();
            lateChild.kill(ProcessSignal.sigkill);
          }
        },
        onError: (Object _) {
          active.launchSettled = true;
        },
      );
      final child = await launched.timeout(startTimeout);
      active.child = child;
      if (active.requestedClose) _requestClose(active);
      // Attach both pipes immediately, before waiting for process exit.
      active.outSub = child.stdout.listen(
        (bytes) => _stdout(active, bytes),
        onError: (Object _) => _fault(active, 'Native stdout failed'),
        onDone: () {
          if (active.line.isNotEmpty)
            _fault(active, 'Unterminated native status');
          if (!active.outDone.isCompleted) active.outDone.complete();
        },
      );
      active.errSub = child.stderr.listen(
        (bytes) {
          // Drain diagnostics, but retain only a bounded suffix in memory.
          final tail = bytes.length > 4096
              ? bytes.sublist(bytes.length - 4096)
              : bytes;
          final excess = active.diagnostics.length + tail.length - 4096;
          if (excess > 0) active.diagnostics.removeRange(0, excess);
          active.diagnostics.addAll(tail);
          if (onGeneratedReceipt != null) _generatedStderr(active, bytes);
        },
        onError: (Object _) => _fault(active, 'Native stderr failed'),
        onDone: () {
          if (!active.errDone.isCompleted) active.errDone.complete();
        },
      );
      active.readyTimer = Timer(startTimeout, () {
        if (!active.ready && !active.requestedClose)
          _fault(active, 'Native readiness timed out');
      });
      final code = await Future.any<int>([
        child.exitCode.then((exit) {
          active.exited = true;
          return exit;
        }),
        active.forcedExit.future,
      ]);
      active.readyTimer?.cancel();
      // An exit notification can arrive before stdout's final CLOSED line.
      await Future.wait([active.outDone.future, active.errDone.future])
          .timeout(pipeDrainTimeout);
      active.closeTimer?.cancel();
      active.forceTimer?.cancel();
      if (active.failure != null) throw StateError(active.failure!);
      if (code != 0) throw StateError('Native player exited with status $code');
      if (!active.closed)
        throw StateError('Native player did not report CLOSED');
      if (!active.ready && !active.cancelledBeforeReady) {
        throw StateError('Native player did not report READY');
      }
      if (active.ready && !active.cancelledBeforeReady && !_disposed) {
        await onCompleted(active.engine);
      }
      if (!_disposed) state = SessionState.idle;
    } catch (e) {
      active.abandoned = true;
      if (!active.exited) active.child?.kill(ProcessSignal.sigkill);
      // No overlapping generation if the old process has not actually been
      // reaped, or a timed-out platform launch can still create a child.
      if (!active.launchSettled || (active.child != null && !active.exited)) {
        _unreaped = true;
      }
      if (!_disposed) {
        final cause =
            active.failure ??
            (e is TimeoutException
                ? 'Native session timed out'
                : 'Native session failed: $e');
        error = _unreaped
            ? '$cause. Native termination is unconfirmed; restart Urgal before retrying.'
            : cause;
        state = SessionState.failed;
      }
    } finally {
      active.readyTimer?.cancel();
      active.closeTimer?.cancel();
      active.forceTimer?.cancel();
      // Closed pipes need no extra cancellation. For a broken/hung child,
      // initiate cancellation but do not await an unbounded stream cleanup.
      // Identity checks and the unconfirmed-exit latch still prevent overlap.
      if (!active.outDone.isCompleted) active.outSub?.cancel().ignore();
      if (!active.errDone.isCompleted) active.errSub?.cancel().ignore();
      if (identical(_active, active)) _active = null;
      _changed();
    }
  }

  void close() {
    final active = _active;
    if (active == null || active.requestedClose || active.closed) return;
    active.requestedClose = true;
    active.cancelledBeforeReady = !active.ready;
    state = SessionState.closing;
    _changed();
    _requestClose(active);
  }

  void _requestClose(_Active active) {
    if (active.child == null || active.closeSent) return;
    active.closeSent = true;
    active.readyTimer?.cancel();
    active.closeTimer = Timer(
      closeTimeout,
      () => _fault(active, 'Native close timed out'),
    );
    unawaited(
      active.child!.closeInput('URGAL/1 CLOSE ${active.id}\n').catchError((
        Object _,
      ) {
        if (!active.closed) _fault(active, 'Native close request failed');
      }),
    );
  }

  // The optional generated-only diagnostic witness is not the process
  // protocol or a success decision. Keep only a bounded ASCII line and emit
  // finite known engine markers; ordinary shells never enable this parser.
  void _generatedStderr(_Active active, List<int> bytes) {
    if (!identical(_active, active) ||
        active.failure != null ||
        active.engine == GeneratedEngine.demo)
      return;
    for (final byte in bytes) {
      if (byte == 10) {
        if (!active.discardDiagnosticLine) {
          final line = ascii.decode(active.diagnosticLine);
          final body = generatedDiagnostic(active.engine, line);
          if (body != null)
            onGeneratedReceipt?.call(active.id, active.engine, body);
        }
        active.diagnosticLine.clear();
        active.discardDiagnosticLine = false;
      } else if (byte < 32 ||
          byte > 126 ||
          active.diagnosticLine.length >= 240) {
        active.diagnosticLine.clear();
        active.discardDiagnosticLine = true;
      } else if (!active.discardDiagnosticLine) {
        active.diagnosticLine.add(byte);
      }
    }
  }

  void _stdout(_Active active, List<int> bytes) {
    if (!identical(_active, active) || active.failure != null) return;
    for (final byte in bytes) {
      if (byte == 10) {
        final line = ascii.decode(active.line);
        active.line.clear();
        final id = active.id;
        if (line == 'URGAL/1 READY $id' && !active.ready && !active.closed) {
          active.ready = true;
          active.readyTimer?.cancel();
          if (!active.requestedClose) state = SessionState.playing;
          _changed();
        } else if (line == 'URGAL/1 CLOSED $id' &&
            !active.closed &&
            (active.ready || active.cancelledBeforeReady)) {
          active.closed = true;
          // A reported close is not sufficient: wait boundedly for actual exit.
          active.closeTimer ??= Timer(
            closeTimeout,
            () => _fault(active, 'Native exit timed out'),
          );
        } else if (line == 'URGAL/1 ERROR $id PLAYER_FAILED' &&
            !active.closed) {
          _fault(active, 'Native player reported PLAYER_FAILED');
        } else {
          _fault(active, 'Unexpected, duplicate or stale native status');
        }
        if (active.failure != null) return;
      } else {
        if (byte < 32 || byte > 126 || active.line.length == 127) {
          _fault(active, 'Invalid or oversized native status');
          return;
        }
        active.line.add(byte);
      }
    }
  }

  void _fault(_Active active, String reason) {
    if (!identical(_active, active) || active.failure != null) return;
    active.failure = reason;
    if (!active.exited) active.child?.kill(ProcessSignal.sigterm);
    active.forceTimer = Timer(forceTimeout, () {
      if (!active.exited) active.child?.kill(ProcessSignal.sigkill);
      if (!active.forcedExit.isCompleted) active.forcedExit.complete(-1);
    });
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    final active = _active;
    if (active != null) {
      active.requestedClose = true;
      active.cancelledBeforeReady = !active.ready;
      _requestClose(active);
    }
    super.dispose();
  }
}

class _Active {
  _Active(this.id, this.engine);
  final int id;
  final GeneratedEngine engine;
  SessionChild? child;
  bool abandoned = false, ready = false, closed = false, exited = false;
  bool launchSettled = false;
  bool requestedClose = false, cancelledBeforeReady = false, closeSent = false;
  String? failure;
  final line = <int>[];
  final diagnostics = <int>[];
  final diagnosticLine = <int>[];
  bool discardDiagnosticLine = false;
  final outDone = Completer<void>();
  final errDone = Completer<void>();
  final forcedExit = Completer<int>();
  StreamSubscription<List<int>>? outSub, errSub;
  Timer? readyTimer, closeTimer, forceTimer;
}
