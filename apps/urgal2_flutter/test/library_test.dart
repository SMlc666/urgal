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
