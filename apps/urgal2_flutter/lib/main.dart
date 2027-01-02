import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'library.dart';
import 'session.dart';

void main(List<String> args) {
  // The explicit generated-only smoke option emits lifecycle receipts, never
  // frame traffic or application/user data. Ordinary launches remain silent.
  final receipt =
      args.length == 1 && args.single == '--generated-smoke-receipts'
      ? (String line) => stdout.writeln(line)
      : null;
  runApp(UrgalApp(receipt: receipt));
}

class UrgalApp extends StatelessWidget {
  const UrgalApp({
    super.key,
    this.libraryStore,
    this.libraryStores,
    this.launch,
    this.receipt,
  });
  final LibraryFile? libraryStore;
  final Map<GeneratedEngine, LibraryFile>? libraryStores;
  final StartChild? launch;
  final void Function(String)? receipt;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Urgal',
    theme: ThemeData(
      colorSchemeSeed: const Color(0xff275c56),
      useMaterial3: true,
    ),
    home: DemoShelf(
      libraryStore: libraryStore,
      libraryStores: libraryStores,
      launch: launch,
      receipt: receipt,
    ),
  );
}

class DemoShelf extends StatefulWidget {
  const DemoShelf({
    super.key,
    this.libraryStore,
    this.libraryStores,
    this.launch,
    this.receipt,
  });
  final LibraryFile? libraryStore;
  final Map<GeneratedEngine, LibraryFile>? libraryStores;
  final StartChild? launch;
  final void Function(String)? receipt;
  @override
  State<DemoShelf> createState() => _DemoShelfState();
}

class _DemoShelfState extends State<DemoShelf> {
  GeneratedEngine selected = GeneratedEngine.demo;
  DemoLibrary? library;
  LibraryFile? persistence;
  String? loadError;
  late final SessionController session;
  final playFocus = FocusNode(debugLabel: 'generated-demo-play');
  final closeFocus = FocusNode(debugLabel: 'generated-demo-close');
  SessionState previous = SessionState.idle;
  int? latestId;

  void _emit(String body) => widget.receipt?.call('SHELL/1 $body');

  void _focusAfterFrame(FocusNode node) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && node.canRequestFocus) {
        node.requestFocus();
        // Selection can retain the existing play focus while loading a new
        // history; report the already-observed focus as well as real changes.
        if (node == playFocus && node.hasFocus && !session.busy) {
          _emit('PLAY_FOCUSED ${latestId ?? 0}');
        }
      }
    });
  }

  @override
  void initState() {
    super.initState();
    session = SessionController(
      startChild: widget.launch ?? NativeSessionChild.start,
      onCompleted: _recordCompletion,
      onGeneratedReceipt: widget.receipt == null
          ? null
          : (id, engine, body) => _emit('ENGINE $id ${engine.name} $body'),
    );
    session.addListener(_sessionChanged);
    playFocus.addListener(() {
      if (playFocus.hasFocus && !session.busy)
        _emit('PLAY_FOCUSED ${latestId ?? 0}');
    });
    closeFocus.addListener(() {
      if (closeFocus.hasFocus && session.activeId != null) {
        _emit('CLOSE_FOCUSED ${session.activeId}');
      }
    });
    _load(selected);
  }

  bool get canSelect =>
      session.canStart && (library != null || loadError != null);

  void _select(GeneratedEngine engine) {
    if (!canSelect || engine == selected) return;
    setState(() {
      selected = engine;
      library = null;
      persistence = null;
      loadError = null;
    });
    _load(engine);
  }

  Future<void> _load(GeneratedEngine engine) async {
    try {
      final store =
          widget.libraryStores?[engine] ??
          (engine == GeneratedEngine.demo ? widget.libraryStore : null) ??
          LibraryFile.linux(Platform.environment, engine: engine);
      final loaded = await store.load();
      if (!mounted || selected != engine) return;
      setState(() {
        persistence = store;
        library = loaded;
        loadError = null;
      });
      _emit('SELECTED ${engine.name}');
      _emit('LIBRARY ${loaded.completedSessions}');
      _focusAfterFrame(playFocus);
    } catch (_) {
      if (mounted && selected == engine)
        setState(
          () => loadError = 'Unable to read the local library. Existing data was not replaced.',
        );
    }
  }

  Future<void> _recordCompletion(GeneratedEngine engine) async {
    if (engine != selected || persistence == null || library == null)
      throw StateError('Generated history owner changed');
    final next = library!.completed(DateTime.now());
    await persistence!.save(next);
    if (mounted) setState(() => library = next);
    final id = session.activeId;
    if (id != null) _emit('COMPLETED $id ${next.completedSessions}');
  }

  void _sessionChanged() {
    if (!mounted) return;
    final current = session.state;
    final id = session.activeId;
    if (id != null) latestId = id;
    if (current != previous) {
      previous = current;
      switch (current) {
        case SessionState.starting:
          _emit('STARTING $id');
          _focusAfterFrame(closeFocus);
        case SessionState.playing:
          _emit('READY $id');
          _focusAfterFrame(closeFocus);
        case SessionState.closing:
          _emit('CLOSE_REQUESTED $id');
        case SessionState.failed:
          _emit('FAILED $latestId');
          if (session.canStart) _focusAfterFrame(playFocus);
        case SessionState.idle:
          _emit('IDLE $latestId');
          _focusAfterFrame(playFocus);
      }
    }
    setState(() {});
  }

  @override
  void dispose() {
    session.removeListener(_sessionChanged);
    session.dispose();
    playFocus.dispose();
    closeFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = switch (session.state) {
      SessionState.idle => 'Ready to play',
      SessionState.starting => 'Starting native player…',
      SessionState.playing => 'Native player is running',
      SessionState.closing => 'Closing native player…',
      SessionState.failed => 'Session failed',
    };
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f1): () =>
            _select(GeneratedEngine.demo),
        const SingleActivator(LogicalKeyboardKey.f2): () =>
            _select(GeneratedEngine.siglus),
        const SingleActivator(LogicalKeyboardKey.f3): () =>
            _select(GeneratedEngine.ethornell),
        const SingleActivator(LogicalKeyboardKey.f4): () =>
            _select(GeneratedEngine.hy),
        const SingleActivator(LogicalKeyboardKey.f5): () =>
            _select(GeneratedEngine.entis),
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Urgal / Library')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.auto_stories_outlined, size: 64),
                  const SizedBox(height: 16),
                  Text(
                    selected.title,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'A native rendering and input demonstration. No commercial game files.',
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final engine in GeneratedEngine.values)
                        ChoiceChip(
                          label: Text(engine.choice),
                          selected: selected == engine,
                          onSelected: canSelect ? (_) => _select(engine) : null,
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (loadError != null)
                    Text(
                      loadError!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  if (library == null && loadError == null)
                    const CircularProgressIndicator(),
                  if (library != null) ...[
                    Text(
                      '$status · ${library!.completedSessions} completed sessions',
                    ),
                    if (library!.lastCompletedUtc != null)
                      Text(
                        'Last completed: ${library!.lastCompletedUtc!.toLocal()}',
                      ),
                    if (session.error != null)
                      Text(
                        session.error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      focusNode: playFocus,
                      onPressed: session.canStart
                          ? () => session.play(selected)
                          : null,
                      icon: const Icon(Icons.play_arrow),
                      label: Text(
                        selected == GeneratedEngine.demo
                            ? 'Play generated demo'
                            : 'Play ${selected.title}',
                      ),
                    ),
                    OutlinedButton(
                      focusNode: closeFocus,
                      onPressed:
                          session.busy && session.state != SessionState.closing
                          ? session.close
                          : null,
                      child: const Text('Close native player'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
