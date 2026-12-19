import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/zip_importer.dart';

// A6: a file with the right JSON syntax but the wrong value types ("id": "3")
// raised a TypeError that only FormatException handlers missed, so the whole
// import crashed instead of reporting the file.
// A17: content/ keys must be plain file names.

Uint8List _zip(Map<String, String> files) {
  final archive = Archive();
  for (final e in files.entries) {
    archive.add(ArchiveFile.string(e.key, e.value));
  }
  return Uint8List.fromList(ZipEncoder().encodeBytes(archive));
}

Uint8List _bytes(String s) => Uint8List.fromList(utf8.encode(s));

const _badSeries =
    '[{"id":"3","name":"S","sort_order":1,"is_locked":false,"icon_emoji":"x"}]';
const _badBooksShape = '{"not":"a list"}';
const _badLevels =
    '{"levels":[{"id":"7","book_id":1,"category_name":"c","level_order":1,"title":"L","questions":[]}]}';

void main() {
  final importer = ZipImporter();

  bool hasErrorFor(List<ImportIssue> issues, String file) => issues.any((i) =>
      i.severity == ImportIssueSeverity.error && i.fileName.contains(file));

  group('A6 wrong value types are reported, not thrown', () {
    test('importZip reports a string id in series.json as an error issue', () {
      late List<ImportIssue> issues;
      expect(() {
        issues = importer.importZip(_zip({'series.json': _badSeries})).$2;
      }, returnsNormally);
      expect(hasErrorFor(issues, 'series.json'), isTrue);
    });

    test('importZip reports a non-list books.json as an error issue', () {
      late List<ImportIssue> issues;
      expect(() {
        issues = importer.importZip(_zip({'books.json': _badBooksShape})).$2;
      }, returnsNormally);
      expect(hasErrorFor(issues, 'books.json'), isTrue);
    });

    test('importZip reports a string level id in a content file', () {
      late List<ImportIssue> issues;
      expect(() {
        issues = importer
            .importZip(_zip({'content/book_1.json': _badLevels}))
            .$2;
      }, returnsNormally);
      expect(hasErrorFor(issues, 'book_1.json'), isTrue);
    });

    test('importFiles reports a string id in series.json as an error issue',
        () {
      late List<ImportIssue> issues;
      expect(() {
        issues = importer.importFiles({'series.json': _bytes(_badSeries)}).$2;
      }, returnsNormally);
      expect(hasErrorFor(issues, 'series.json'), isTrue);
    });

    test('importFiles reports a string level id in a content file', () {
      late List<ImportIssue> issues;
      expect(() {
        issues =
            importer.importFiles({'book_1.json': _bytes(_badLevels)}).$2;
      }, returnsNormally);
      expect(hasErrorFor(issues, 'book_1.json'), isTrue);
    });

    test('importAll reports a string id instead of throwing', () {
      late ZipImportBundle bundle;
      expect(() {
        bundle = importer.importAll(_zip({'series.json': _badSeries}));
      }, returnsNormally);
      expect(hasErrorFor(bundle.issues, 'series.json'), isTrue);
    });
  });

  group('A17 content/ keys must be plain file names', () {
    const level =
        '{"levels":[{"id":1,"book_id":1,"category_name":"c","level_order":1,"title":"L","questions":[]}]}';

    for (final key in [
      'content/../evil.json',
      'content/sub/nested.json',
      r'content/a\b.json',
    ]) {
      test('rejects $key', () {
        final (state, issues) = importer.importZip(_zip({
          'series.json': '[]',
          key: level,
          'content/book_1.json': level,
        }));
        expect(state.contentFiles.keys, ['book_1.json']);
        expect(
          issues.any((i) =>
              i.severity != ImportIssueSeverity.warning ||
              i.message.toLowerCase().contains('content')),
          isTrue,
          reason: 'the rejected key must be reported',
        );
      });
    }
  });
}
