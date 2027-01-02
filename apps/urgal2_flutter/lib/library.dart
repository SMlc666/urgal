import 'dart:convert';
import 'dart:io';

/// Closed generated-only choices. No arbitrary executable, flags or paths.
enum GeneratedEngine {
  demo('--generated', 'Generated demo', 'Demo (F1)', 'library-v1.json'),
  siglus(
    '--generated-siglus',
    'Generated Siglus',
    'Siglus (F2)',
    'library-siglus-v1.json',
  ),
  ethornell(
    '--generated-ethornell',
    'Generated Ethornell',
    'Ethornell (F3)',
    'library-ethornell-v1.json',
  ),
  hy('--generated-hy', 'Generated Hy', 'Hy (F4)', 'library-hy-v1.json'),
  entis(
    '--generated-entis',
    'Generated Entis',
    'Entis (F5)',
    'library-entis-v1.json',
  );

  const GeneratedEngine(
    this.argument,
    this.title,
    this.choice,
    this.historyFile,
  );
  final String argument;
  final String title;
  final String choice;
  final String historyFile;
}

/// Finite generated fixture diagnostic receipts, never arbitrary native log
/// content. Adapter identity is admitted only for actual software llvmpipe.
String? generatedDiagnostic(GeneratedEngine engine, String line) {
  switch (engine) {
    case GeneratedEngine.demo:
    case GeneratedEngine.hy:
      return null;
    case GeneratedEngine.siglus:
      final frame = RegExp(
        r'^SIGLUS_GENERATED_FRAME pixels=57600 backend=(Vulkan|Gl) type=Cpu adapter="llvmpipe[^"\r\n]*"$',
      ).firstMatch(line);
      if (frame != null) return 'FRAME 57600 ${frame.group(1)}';
      final input = RegExp(
        r'^SIGLUS_GENERATED_INPUT x=(0|[1-9][0-9]{0,3}) y=(0|[1-9][0-9]{0,2})$',
      ).firstMatch(line);
      if (input != null) {
        final x = int.parse(input.group(1)!);
        final y = int.parse(input.group(2)!);
        if (x < 1280 && y < 720) return 'INPUT $x $y';
      }
      if (line == 'SIGLUS_GENERATED_SAVED') return 'SAVED';
      return null;
    case GeneratedEngine.ethornell:
      final frame = RegExp(
        r'^ETHORNELL_GENERATED_PRESENT width=320 height=240 backend=(Vulkan|Gl) type=Cpu adapter="llvmpipe[^"\r\n]*"$',
      ).firstMatch(line);
      if (frame != null) return 'FRAME 76800 ${frame.group(1)}';
      if (line == 'ETHORNELL_GENERATED_INPUT_STORED') return 'INPUT_STORED';
      if (line == 'ETHORNELL_GENERATED_CLOSED') return 'CLOSED';
      return null;
    case GeneratedEngine.entis:
      final target = RegExp(
        r'^entis TARGET backend=(Vulkan|Gl) type=Cpu adapter="llvmpipe[^"\r\n]*"$',
      ).firstMatch(line);
      if (target != null) return 'TARGET ${target.group(1)}';
      switch (line) {
        case 'entis PRESENTED revision=1 stage=0 redraw=true first_ready=true executed=39':
          return 'STAGE 0';
        case 'entis PRESENTED revision=2 stage=1 redraw=true first_ready=false executed=59':
          return 'STAGE 1';
        case 'entis PRESENTED revision=3 stage=2 redraw=true first_ready=false executed=79':
          return 'STAGE 2';
        case 'entis RETIRED stage=2 executed=79':
          return 'RETIRED 2';
      }
      return null;
  }
}

/// Linux application data is separate from game data and the legacy library.
/// The same generated-only version 1 schema is isolated per explicit engine.
class DemoLibrary {
  const DemoLibrary({this.completedSessions = 0, this.lastCompletedUtc});
  final int completedSessions;
  final DateTime? lastCompletedUtc;

  DemoLibrary completed(DateTime now) => DemoLibrary(
    completedSessions: completedSessions + 1,
    lastCompletedUtc: now.toUtc(),
  );

  Map<String, Object?> toJson() => {
    'version': 1,
    'generatedDemo': {
      'completedSessions': completedSessions,
      'lastCompletedUtc': lastCompletedUtc?.toIso8601String(),
    },
  };

  factory DemoLibrary.fromJson(Object? source) {
    if (source is! Map<String, dynamic> ||
        source.length != 2 ||
        source['version'] is! int ||
        source['version'] != 1 ||
        source['generatedDemo'] is! Map<String, dynamic>) {
      throw const FormatException('Invalid library format/version');
    }
    final entry = source['generatedDemo'] as Map<String, dynamic>;
    final count = entry['completedSessions'];
    final rawDate = entry['lastCompletedUtc'];
    if (entry.length != 2 ||
        !entry.containsKey('lastCompletedUtc') ||
        count is! int ||
        count < 0 ||
        count >= 0x7fffffff ||
        (count == 0) != (rawDate == null)) {
      throw const FormatException('Invalid generated demo history');
    }
    DateTime? date;
    if (rawDate != null) {
      if (rawDate is! String)
        throw const FormatException('Invalid history date');
      date = DateTime.tryParse(rawDate);
      if (date == null || !date.isUtc || date.toIso8601String() != rawDate) {
        throw const FormatException('Invalid history date');
      }
    }
    return DemoLibrary(completedSessions: count, lastCompletedUtc: date);
  }
}

class LibraryFile {
  LibraryFile(this.file);
  final File file;
  static const maxBytes = 65536;

  factory LibraryFile.linux(
    Map<String, String> env, {
    GeneratedEngine engine = GeneratedEngine.demo,
  }) {
    final xdg = env['XDG_DATA_HOME'];
    final home = env['HOME'];
    final root = xdg != null && xdg.startsWith('/')
        ? xdg
        : home != null && home.startsWith('/')
        ? '$home/.local/share'
        : throw const FormatException('No absolute application data directory');
    return LibraryFile(File('$root/urgal2/${engine.historyFile}'));
  }

  Future<DemoLibrary> load() async {
    if (!await file.exists()) return const DemoLibrary();
    if (await file.length() > maxBytes) {
      throw const FormatException('Library exceeds size limit');
    }
    // The second bound handles a file changing after the initial length check.
    final bytes = <int>[];
    await for (final chunk in file.openRead(0, maxBytes + 1)) {
      bytes.addAll(chunk);
      if (bytes.length > maxBytes) {
        throw const FormatException('Library exceeds size limit');
      }
    }
    return DemoLibrary.fromJson(jsonDecode(utf8.decode(bytes)));
  }

  Future<void> save(DemoLibrary value) async {
    final encoded = jsonEncode(value.toJson());
    // Validate before write. Never replace a valid library with invalid state.
    DemoLibrary.fromJson(jsonDecode(encoded));
    await file.parent.create(recursive: true);
    final scratch = await file.parent.createTemp('.library-');
    try {
      final candidate = File('${scratch.path}/library.json');
      await candidate.writeAsString(encoded, flush: true);
      // On Linux, rename within this directory atomically replaces destination.
      await candidate.rename(file.path);
    } finally {
      await scratch.delete(recursive: true);
    }
  }
}
