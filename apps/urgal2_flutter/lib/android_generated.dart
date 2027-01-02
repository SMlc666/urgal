import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

enum GeneratedEngine {
  demo('demo', 'Demo generated', 'Start generated demo', 16 / 9, 72),
  ethornell(
    'ethornell',
    'Ethornell generated',
    'Start generated Ethornell',
    4 / 3,
    96,
  ),
  entis('entis', 'Entis generated', 'Start generated Entis', 4 / 3, 96);

  const GeneratedEngine(
    this.wireName,
    this.label,
    this.startLabel,
    this.aspectRatio,
    this.minimumHeight,
  );
  final String wireName;
  final String label;
  final String startLabel;
  final double aspectRatio;
  final int minimumHeight;
}

/// The actual generated viewport in physical pixels. A sub-minimum
/// transitional layout is suspension, not a 42x24 native surface.
({int width, int height})? generatedViewportExtent(
  double width,
  double height,
  double ratio, {
  GeneratedEngine engine = GeneratedEngine.demo,
}) {
  if (!width.isFinite ||
      !height.isFinite ||
      !ratio.isFinite ||
      ratio <= 0 ||
      width < 0 ||
      height < 0)
    return null;
  final pxWidth = width * ratio;
  final pxHeight = height * ratio;
  if (!pxWidth.isFinite || !pxHeight.isFinite) return null;
  final longest = math.max(pxWidth, pxHeight);
  final scale = longest > 4096 ? 4096 / longest : 1.0;
  final w = (pxWidth * scale).floor().clamp(0, 4096).toInt();
  final h = (pxHeight * scale).floor().clamp(0, 4096).toInt();
  // Match the independent generated test's unchanged meaningful pixel floor;
  // never upscale or pretend a smaller viewport is physically visible.
  return w < 128 || h < engine.minimumHeight
      ? (width: 0, height: 0)
      : (width: w, height: h);
}

/// Separate Android entrypoint. The Linux process/player is not used here.
void main() => runApp(const GeneratedAndroidApp());

/// Reconcile a newer desired extent/lifecycle after a canceled command, with
/// at most one same-generation non-input retry. There is no queued confirm.
class GeneratedReconcileBudget {
  int _revision = 0;
  final Set<String> _retried = {};
  int get revision => _revision;
  void changed() {
    _revision++;
    _retried.clear();
  }

  bool after(
    String command,
    int issuedRevision, {
    required bool completed,
    required bool recoverable,
  }) {
    if (completed || issuedRevision != _revision) return true;
    return recoverable && command != 'confirm' && _retried.add(command);
  }
}

class GeneratedAndroidApp extends StatelessWidget {
  const GeneratedAndroidApp({super.key, this.nativeAvailable});
  // Tests may inject a method-channel host, not a real GPU receipt.
  final bool? nativeAvailable;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Urgal / Generated demo',
    theme: ThemeData(
      colorSchemeSeed: const Color(0xff275c56),
      useMaterial3: true,
    ),
    home: GeneratedAndroidShelf(nativeAvailable: nativeAvailable),
  );
}

class GeneratedAndroidShelf extends StatefulWidget {
  const GeneratedAndroidShelf({super.key, this.nativeAvailable});
  final bool? nativeAvailable;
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
  GeneratedEngine _engine = GeneratedEngine.demo;
  bool _stored = false;
  int _entisStage = 0;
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
    try {
      await _channel.invokeMethod<bool>('close', {'sessionId': id});
    } on PlatformException {
      /* Plugin owns failed/sticky cleanup; no false ack. */
    } on MissingPluginException {
      /* Engine detached; native lifecycle owns cleanup. */
    }
  }

  void _layout(BoxConstraints c, double ratio) {
    final size = generatedViewportExtent(
      c.maxWidth,
      c.maxHeight,
      ratio,
      engine: _engine,
    );
    if (size == null) return;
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
    final engine = _engine;
    if (!(widget.nativeAvailable ?? Platform.isAndroid) ||
        _busy ||
        _fatal ||
        _paused ||
        _sessionId != null ||
        size == null ||
        size.width == 0 ||
        size.height == 0)
      return;
    setState(() {
      _busy = true;
      _status = 'Preparing native GPU…';
    });
    try {
      final reply = await _channel.invokeMapMethod<String, dynamic>('start', {
        'width': size.width,
        'height': size.height,
        'engine': engine.wireName,
      });
      final id = reply?['sessionId'];
      final texture = reply?['textureId'];
      if (reply?.length != 2 ||
          id is! int ||
          id <= 0 ||
          texture is! int ||
          texture < 0) {
        if (id is int && id > 0) unawaited(_retireDetached(id));
        throw const FormatException('Invalid native start receipt');
      }
      if (!mounted) {
        await _retireDetached(id);
        return;
      }
      setState(() {
        _sessionId = id;
        _stored = false;
        _entisStage = 0;
        _textureId = texture;
        _sent = size;
        _sentPause = false;
        _status = engine == GeneratedEngine.entis
            ? 'Native Entis stage 0 presented'
            : 'Native generated frame presented';
      });
      _focus.requestFocus();
    } catch (e) {
      if (mounted) _failure(e, fatal: true);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _reconcile();
      }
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
    setState(() {
      _busy = true;
      _status = '$name pending…';
    });
    var completed = false;
    var recoverable = false;
    final issuedRevision = _budget.revision;
    try {
      final ok = await _channel.invokeMethod<bool>(name, {
        'sessionId': id,
        ...arguments,
      });
      if (ok != true)
        throw const FormatException('Invalid native command receipt');
      if (!mounted || _sessionId != id) return;
      completed = true;
      setState(() {
        if (name == 'confirm' && _engine == GeneratedEngine.ethornell) {
          _stored = true;
        }
        if (name == 'confirm' && _engine == GeneratedEngine.entis) {
          _entisStage++;
        }
        if (name == 'pause') _sentPause = true;
        if (name == 'resume') _sentPause = false;
        if (name == 'resize')
          _sent = (
            width: arguments['width']! as int,
            height: arguments['height']! as int,
          );
        final suspendedResize =
            name == 'resize' && (_sent!.width == 0 || _sent!.height == 0);
        _status = name == 'pause' || suspendedResize
            ? 'Native target retired'
            : name == 'confirm' && _stored
            ? 'Native authored input stored'
            : _engine == GeneratedEngine.entis
            ? 'Native Entis stage $_entisStage presented'
            : 'Native generated frame presented';
      });
    } catch (e) {
      if (!mounted || _sessionId != id) return;
      final code = e is PlatformException ? e.code : '';
      // Host lifecycle can cancel a visual input/resize while the command is
      // in flight; no duplicate edge is replayed. Other failures are terminal.
      recoverable = {
        'busy',
        'suspended',
        'cancelled',
        'surface_lost',
        'surface_replaced',
      }.contains(code);
      // Direct authored input is one-shot. An interrupted edge cannot be
      // replayed across native surface generations.
      if (name == 'confirm' &&
          _engine != GeneratedEngine.demo &&
          code != 'busy') {
        recoverable = false;
      }
      _failure(e, fatal: !recoverable);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        // Reconcile only discrete lifecycle/extent commands: a new desired
        // generation, a valid completion, or one bounded same-generation
        // recoverable retry. _reconcile never issues another confirm.
        if (_budget.after(
          name,
          issuedRevision,
          completed: completed,
          recoverable: recoverable,
        )) {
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
      unawaited(
        _command('resize', {'width': wanted.width, 'height': wanted.height}),
      );
    }
  }

  void _confirm() {
    if (!_paused &&
        !_busy &&
        !_fatal &&
        _textureId != null &&
        !_stored &&
        (_engine != GeneratedEngine.entis || _entisStage < 2) &&
        _wanted == _sent) {
      unawaited(_command('confirm', const {}));
    }
  }

  Future<void> _close() async {
    final id = _sessionId;
    if (id == null || _busy) return;
    setState(() {
      _busy = true;
      _status = 'Retiring native target…';
    });
    try {
      final ok = await _channel.invokeMethod<bool>('close', {'sessionId': id});
      if (ok != true)
        throw const FormatException('Invalid native close receipt');
      if (!mounted) return;
      setState(() {
        _sessionId = null;
        _stored = false;
        _entisStage = 0;
        _textureId = null;
        _sent = null;
        _sentPause = false;
        _status = 'Native owner closed';
      });
    } catch (e) {
      if (mounted) _failure(e, fatal: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _viewport() => Center(
    child: AspectRatio(
      key: const ValueKey('generated-native-viewport'),
      aspectRatio: _engine.aspectRatio,
      child: LayoutBuilder(
        builder: (context, constraints) {
          _layout(constraints, MediaQuery.devicePixelRatioOf(context));
          final texture = _textureId;
          return ColoredBox(
            color: const Color(0xff253632),
            child: texture == null
                ? const Center(
                    child: Text(
                      'No native texture',
                      style: TextStyle(color: Colors.white),
                    ),
                  )
                : Focus(
                    focusNode: _focus,
                    onKeyEvent: (_, event) {
                      if (event is KeyDownEvent &&
                          event.logicalKey == LogicalKeyboardKey.enter) {
                        _confirm();
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        _focus.requestFocus();
                        _confirm();
                      },
                      child: Texture(textureId: texture),
                    ),
                  ),
          );
        },
      ),
    ),
  );

  Widget _startButton({required bool compact}) => FilledButton(
    key: compact ? const ValueKey('generated-native-action') : null,
    style: compact
        ? FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            minimumSize: const Size(64, 40),
          )
        : null,
    onPressed:
        _busy ||
            _fatal ||
            _paused ||
            _sessionId != null ||
            _wanted == null ||
            _wanted!.width == 0 ||
            _wanted!.height == 0
        ? null
        : _start,
    child: Text(
      _engine.startLabel,
      textAlign: TextAlign.center,
      maxLines: compact ? 2 : null,
      overflow: compact ? TextOverflow.ellipsis : null,
    ),
  );

  Widget _closeButton({required bool compact}) => OutlinedButton(
    key: compact ? const ValueKey('generated-native-action') : null,
    style: compact
        ? OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            minimumSize: const Size(64, 40),
          )
        : null,
    onPressed: _busy || _sessionId == null ? null : _close,
    child: Text(
      'Close native owner',
      textAlign: TextAlign.center,
      maxLines: compact ? 2 : null,
      overflow: compact ? TextOverflow.ellipsis : null,
    ),
  );

  void _selectEngine(GeneratedEngine? engine) {
    if (engine == null ||
        engine == _engine ||
        _busy ||
        _fatal ||
        _sessionId != null)
      return;
    _budget.changed();
    // Neither the old 16:9 nor 4:3 extent may start the other engine.
    setState(() {
      _engine = engine;
      _wanted = null;
    });
  }

  Widget _engineSelector({required bool compact}) =>
      DropdownButton<GeneratedEngine>(
        key: const ValueKey('generated-native-engine'),
        value: _engine,
        isDense: compact,
        isExpanded: true,
        onChanged: _busy || _fatal || _sessionId != null ? null : _selectEngine,
        items: GeneratedEngine.values
            .map(
              (engine) => DropdownMenuItem(
                value: engine,
                child: Text(engine.label, overflow: TextOverflow.ellipsis),
              ),
            )
            .toList(),
      );

  Widget _controls({required bool compact}) {
    if (compact) {
      // The actual action is never a child of the status scroll view. At
      // small landscape heights, scrolling long status text must not push
      // the current Start/Close control off-screen. Preserve normal tap
      // target sizing and the full text/accessibility label.
      return Column(
        children: [
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_sessionId == null) _engineSelector(compact: true),
                    Text(_status, textAlign: TextAlign.center),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          if (_sessionId == null)
            _startButton(compact: true)
          else
            _closeButton(compact: true),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_sessionId == null) _engineSelector(compact: false),
        Text(_status, textAlign: TextAlign.center),
        const SizedBox(height: 12),
        _startButton(compact: false),
        _closeButton(compact: false),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        switch (_engine) {
          GeneratedEngine.demo => 'Urgal / Generated Android demo',
          GeneratedEngine.ethornell => 'Urgal / Generated Android Ethornell',
          GeneratedEngine.entis => 'Urgal / Generated Android Entis',
        },
      ),
    ),
    body: SafeArea(
      child: Padding(
        padding: EdgeInsets.all(_engine != GeneratedEngine.demo ? 12 : 16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth > constraints.maxHeight) {
              // Rotation must not squeeze the native viewport between several
              // vertically stacked controls. Use a separate scrollable side
              // column, preserving the engine's authored aspect ratio.
              final controlsWidth = math.min(224.0, constraints.maxWidth * .4);
              return Row(
                children: [
                  Expanded(child: _viewport()),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: controlsWidth,
                    child: _controls(compact: true),
                  ),
                ],
              );
            }
            return Column(
              children: [
                const Text(
                  'Generated native GPU fixture only. No game files or storage access.',
                ),
                const SizedBox(height: 12),
                Expanded(child: _viewport()),
                _controls(compact: false),
              ],
            );
          },
        ),
      ),
    ),
  );
}
