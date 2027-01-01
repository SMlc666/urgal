import 'dart:io';

import 'package:material_ui/material_ui.dart';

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
  const UrgalApp({super.key, this.libraryStore, this.launch, this.receipt});
  final LibraryFile? libraryStore;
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
      launch: launch,
      receipt: receipt,
    ),
  );
}

class DemoShelf extends StatefulWidget {
  const DemoShelf({super.key, this.libraryStore, this.launch, this.receipt});
  final LibraryFile? libraryStore;
  final StartChild? launch;
  final void Function(String)? receipt;
  @override
  State<DemoShelf> createState() => _DemoShelfState();
}

class _DemoShelfState extends State<DemoShelf> {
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
      if (mounted && node.canRequestFocus) node.requestFocus();
    });
  }

  @override
  void initState() {
    super.initState();
    session = SessionController(
      startChild: widget.launch ?? NativeSessionChild.start,
      onCompleted: _recordCompletion,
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
    _load();
  }

  Future<void> _load() async {
    try {
      final store =
          widget.libraryStore ?? LibraryFile.linux(Platform.environment);
      final loaded = await store.load();
      if (!mounted) return;
      setState(() {
        persistence = store;
        library = loaded;
        loadError = null;
      });
      _emit('LIBRARY ${loaded.completedSessions}');
      _focusAfterFrame(playFocus);
    } catch (_) {
      if (mounted)
        setState(
          () => loadError = 'Unable to read the local library. Existing data was not replaced.',
        );
    }
  }

  Future<void> _recordCompletion() async {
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
    return Scaffold(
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
                  'Generated demo',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(height: 8),
                const Text(
                  'A native rendering and input demonstration. No commercial game files.',
                ),
                const SizedBox(height: 24),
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
                    onPressed: session.canStart ? session.play : null,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Play generated demo'),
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
    );
  }
}
