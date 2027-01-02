import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:urgal2_shell/library.dart';

void main() {
  test(
    'versioned generated-only data round trips after successful completion',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'urgal2-library-test-',
      );
      try {
        final file = LibraryFile.linux({'XDG_DATA_HOME': temp.path});
        expect(file.file.path, '${temp.path}/urgal2/library-v1.json');
        final initial = await file.load();
        expect(initial.completedSessions, 0);
        final now = DateTime.utc(2027, 1, 1, 12);
        await file.save(initial.completed(now));
        final reopened = await file.load();
        expect(reopened.completedSessions, 1);
        expect(reopened.lastCompletedUtc, now);
        expect(await file.file.parent.list().length, 1);
      } finally {
        await temp.delete(recursive: true);
      }
    },
  );

  test(
    'explicit engine histories are independent and keep the v1 demo path',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'urgal2-engine-history-',
      );
      try {
        final files = {
          for (final engine in GeneratedEngine.values)
            engine: LibraryFile.linux({
              'XDG_DATA_HOME': temp.path,
            }, engine: engine),
        };
        expect(files.values.map((f) => f.file.path).toSet().length, 5);
        expect(
          files[GeneratedEngine.demo]!.file.path,
          '${temp.path}/urgal2/library-v1.json',
        );
        expect(
          files[GeneratedEngine.hy]!.file.path,
          '${temp.path}/urgal2/library-hy-v1.json',
        );
        expect(
          files[GeneratedEngine.entis]!.file.path,
          '${temp.path}/urgal2/library-entis-v1.json',
        );
        final now = DateTime.utc(2027, 1, 1);
        await files[GeneratedEngine.hy]!.save(
          const DemoLibrary().completed(now),
        );
        await files[GeneratedEngine.siglus]!.save(
          const DemoLibrary().completed(now),
        );
        expect(
          (await files[GeneratedEngine.demo]!.load()).completedSessions,
          0,
        );
        expect(
          (await files[GeneratedEngine.ethornell]!.load()).completedSessions,
          0,
        );
        await files[GeneratedEngine.ethornell]!.save(
          const DemoLibrary().completed(now).completed(now),
        );
        expect(
          (await files[GeneratedEngine.siglus]!.load()).completedSessions,
          1,
        );
        expect(
          (await files[GeneratedEngine.ethornell]!.load()).completedSessions,
          2,
        );
        expect((await files[GeneratedEngine.hy]!.load()).completedSessions, 1);
        expect(
          (await files[GeneratedEngine.entis]!.load()).completedSessions,
          0,
        );
        await files[GeneratedEngine.entis]!.save(
          const DemoLibrary().completed(now).completed(now).completed(now),
        );
        for (final entry in [
          (GeneratedEngine.demo, 0),
          (GeneratedEngine.siglus, 1),
          (GeneratedEngine.ethornell, 2),
          (GeneratedEngine.hy, 1),
          (GeneratedEngine.entis, 3),
        ]) {
          expect(
            (await files[entry.$1]!.load()).completedSessions,
            entry.$2,
          );
        }
      } finally {
        await temp.delete(recursive: true);
      }
    },
  );

  test('corrupt and oversized library are not silently reset', () async {
    final temp = await Directory.systemTemp.createTemp('urgal2-library-test-');
    try {
      final file = LibraryFile(File('${temp.path}/library.json'));
      await file.file.writeAsString('{"version":2}');
      await expectLater(file.load(), throwsFormatException);
      expect(await file.file.readAsString(), '{"version":2}');
      await file.file.writeAsBytes(List.filled(LibraryFile.maxBytes + 1, 65));
      await expectLater(file.load(), throwsFormatException);
    } finally {
      await temp.delete(recursive: true);
    }
  });

  test('schema rejects inconsistent, negative and unexpected entries', () {
    for (final value in [
      {'version': 2, 'generatedDemo': {}},
      {
        'version': 1.0,
        'generatedDemo': {'completedSessions': 0, 'lastCompletedUtc': null},
      },
      {
        'version': 1,
        'generatedDemo': {'completedSessions': -1, 'lastCompletedUtc': null},
      },
      {
        'version': 1,
        'generatedDemo': {'completedSessions': 1, 'lastCompletedUtc': null},
      },
      {
        'version': 1,
        'generatedDemo': {
          'completedSessions': 0,
          'lastCompletedUtc': '2027-01-01T00:00:00.000Z',
        },
      },
      {
        'version': 1,
        'generatedDemo': {
          'completedSessions': 0,
          'lastCompletedUtc': null,
          'gamePath': '/tmp/demo',
        },
      },
    ]) {
      expect(() => DemoLibrary.fromJson(value), throwsFormatException);
    }
  });
}
