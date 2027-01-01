import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Separate Android entrypoint. The Linux process/player is not used here.
void main() => runApp(const GeneratedAndroidApp());

/// Reconcile a newer desired extent/lifecycle after a canceled command, with
/// at most one same-generation non-input retry. There is no queued confirm.
class GeneratedReconcileBudget {
  int _revision = 0;
  final Set<String> _retried = {};
  int get revision => _revision;
  void changed() { _revision++; _retried.clear(); }
  bool after(String command, int issuedRevision, {required bool completed, required bool recoverable}) {
    if (completed || issuedRevision != _revision) return true;
    return recoverable && command != 'confirm' && _retried.add(command);
  }
}

class GeneratedAndroidApp extends StatelessWidget {
  const GeneratedAndroidApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Urgal / Generated demo',
    theme: ThemeData(colorSchemeSeed: const Color(0xff275c56), useMaterial3: true),
    home: const GeneratedAndroidShelf(),
  );
}

class GeneratedAndroidShelf extends StatefulWidget {
  const GeneratedAndroidShelf({super.key});
  @override
  State<GeneratedAndroidShelf> createState() => _GeneratedAndroidShelfState();
}

class _GeneratedAndroidShelfState extends State<GeneratedAndroidShelf>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('org.urgal/native2-generated');
  final _focus = FocusNode(debugLabel: 'generated-native-confirm');
  final _budget = GeneratedReconcileBudget();
  ({int width, int height})? _wanted;
  ({int width, int height})? _sent;
  int? _sessionId;
  int? _textureId;
  bool _busy = false;
  bool _paused = false;
  bool _sentPause = false;
  bool _fatal = false;
  bool _layoutScheduled = false;
  String _status = 'Ready to start';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final initial = WidgetsBinding.instance.lifecycleState;
    _paused = initial != null && initial != AppLifecycleState.resumed;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    final paused = state != AppLifecycleState.resumed;
    if (paused != _paused) {
      _budget.changed();
      setState(() => _paused = paused);
      _reconcile();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focus.dispose();
    final id = _sessionId;
    if (id != null) unawaited(_retireDetached(id));
    super.dispose();
  }

  Future<void> _retireDetached(int id) async {
    // Actual Activity/engine detach also invalidates on main independently.
    // An asynchronously completed start after widget disposal is closed here.
    try { await _channel.invokeMethod<bool>('close', {'sessionId': id}); }
    on PlatformException { /* Plugin owns failed/sticky cleanup; no false ack. */ }
    on MissingPluginException { /* Engine detached; native lifecycle owns cleanup. */ }
  }

  void _layout(BoxConstraints c, double ratio) {
    if (!c.maxWidth.isFinite || !c.maxHeight.isFinite || !ratio.isFinite || ratio <= 0) return;
    final pxWidth = c.maxWidth * ratio;
    final pxHeight = c.maxHeight * ratio;
    if (!pxWidth.isFinite || !pxHeight.isFinite) return;
    final longest = math.max(pxWidth, pxHeight);
    final scale = longest > 4096 ? 4096 / longest : 1.0;
    final size = (
      width: (pxWidth * scale).floor().clamp(0, 4096).toInt(),
      height: (pxHeight * scale).floor().clamp(0, 4096).toInt(),
    );
    if (_wanted == size) return;
    _wanted = size;
    _budget.changed();
    if (_layoutScheduled) return;
    _layoutScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _layoutScheduled = false;
      if (!mounted) return;
      setState(() {});
      _reconcile();
    });
  }

  Future<void> _start() async {
    final size = _wanted;
    if (!Platform.isAndroid || _busy || _fatal || _paused || _sessionId != null ||
        size == null || size.width == 0 || size.height == 0) return;
    setState(() { _busy = true; _status = 'Preparing native GPU…'; });
    try {
      final reply = await _channel.invokeMapMethod<String, dynamic>('start', {
        'width': size.width, 'height': size.height,
      });
      final id = reply?['sessionId'];
      final texture = reply?['textureId'];
      if (reply?.length != 2 || id is! int || id <= 0 || texture is! int || texture < 0) {
        if (id is int && id > 0) unawaited(_retireDetached(id));
        throw const FormatException('Invalid native start receipt');
      }
      if (!mounted) { await _retireDetached(id); return; }
      setState(() {
        _sessionId = id; _textureId = texture; _sent = size; _sentPause = false;
        _status = 'Native generated frame presented';
      });
      _focus.requestFocus();
    } catch (e) {
      if (mounted) _failure(e, fatal: true);
    } finally {
      if (mounted) { setState(() => _busy = false); _reconcile(); }
    }
  }

  void _failure(Object error, {required bool fatal}) {
    final code = error is PlatformException ? error.code : 'invalid_receipt';
    setState(() {
      _fatal = _fatal || fatal;
      _status = 'Native command failed: $code';
    });
  }

  Future<void> _command(String name, Map<String, Object> arguments) async {
    final id = _sessionId;
    if (id == null || _busy || _fatal) return;
    setState(() { _busy = true; _status = '$name pending…'; });
    var completed = false;
    var recoverable = false;
    final issuedRevision = _budget.revision;
    try {
      final ok = await _channel.invokeMethod<bool>(name, {'sessionId':id, ...arguments});
      if (ok != true) throw const FormatException('Invalid native command receipt');
      if (!mounted || _sessionId != id) return;
      completed = true;
      setState(() {
        if (name == 'pause') _sentPause = true;
        if (name == 'resume') _sentPause = false;
        if (name == 'resize') _sent = (width: arguments['width']! as int, height: arguments['height']! as int);
        final suspendedResize = name == 'resize' && (_sent!.width == 0 || _sent!.height == 0);
        _status = name == 'pause' || suspendedResize ? 'Native target retired' : 'Native generated frame presented';
      });
    } catch (e) {
      if (!mounted || _sessionId != id) return;
      final code = e is PlatformException ? e.code : '';
      // Host lifecycle can cancel a visual input/resize while the command is
      // in flight; no duplicate edge is replayed. Other failures are terminal.
      recoverable = {'busy','suspended','cancelled','surface_lost','surface_replaced'}.contains(code);
      _failure(e, fatal: !recoverable);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        // Reconcile only discrete lifecycle/extent commands: a new desired
        // generation, a valid completion, or one bounded same-generation
        // recoverable retry. _reconcile never issues another confirm.
        if (_budget.after(name, issuedRevision, completed: completed, recoverable: recoverable)) {
          _reconcile();
        }
      }
    }
  }

  void _reconcile() {
    if (!mounted || _busy || _fatal || _sessionId == null) return;
    if (_paused != _sentPause) {
      unawaited(_command(_paused ? 'pause' : 'resume', const {}));
      return;
    }
    final wanted = _wanted;
    if (!_paused && wanted != null && wanted != _sent) {
      unawaited(_command('resize', {'width':wanted.width,'height':wanted.height}));
    }
  }

  void _confirm() {
    if (!_paused && !_busy && !_fatal && _textureId != null && _wanted == _sent) {
      unawaited(_command('confirm', const {}));
    }
  }

  Future<void> _close() async {
    final id = _sessionId;
    if (id == null || _busy) return;
    setState(() { _busy = true; _status = 'Retiring native target…'; });
    try {
      final ok = await _channel.invokeMethod<bool>('close', {'sessionId': id});
      if (ok != true) throw const FormatException('Invalid native close receipt');
      if (!mounted) return;
      setState(() {
        _sessionId = null; _textureId = null; _sent = null;
        _sentPause = false; _status = 'Native owner closed';
      });
    } catch (e) {
      if (mounted) _failure(e, fatal: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Urgal / Generated Android demo')),
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(children: [
          const Text('Generated native GPU fixture only. No game files or storage access.'),
          const SizedBox(height: 12),
          Expanded(child: Center(child: AspectRatio(
            aspectRatio: 16 / 9,
            child: LayoutBuilder(builder: (context,constraints) {
              _layout(constraints, MediaQuery.devicePixelRatioOf(context));
              final texture = _textureId;
              return ColoredBox(
                color: const Color(0xff253632),
                child: texture == null
                    ? const Center(child: Text('No native texture', style: TextStyle(color: Colors.white)))
                    : Focus(
                        focusNode: _focus,
                        onKeyEvent: (_,event) {
                          if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.enter) {
                            _confirm(); return KeyEventResult.handled;
                          }
                          return KeyEventResult.ignored;
                        },
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () { _focus.requestFocus(); _confirm(); },
                          child: Texture(textureId: texture),
                        ),
                      ),
              );
            }),
          ))),
          Text(_status, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy || _fatal || _paused || _sessionId != null ||
                _wanted == null || _wanted!.width == 0 || _wanted!.height == 0 ? null : _start,
            child: const Text('Start generated demo'),
          ),
          OutlinedButton(onPressed: _busy || _sessionId == null ? null : _close, child: const Text('Close native owner')),
        ]),
      ),
    ),
  );
}
