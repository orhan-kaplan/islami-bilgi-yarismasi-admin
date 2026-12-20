import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The previews mirror the mobile app, whose copy follows TDK spelling:
/// "unvan" / "UNVAN" (plain U), never "ünvan" / "ÜNVAN".
void main() {
  final dir = Directory('lib/presentation/widgets/preview');
  final wrong = RegExp(r'[üÜ]nvan|ÜNVAN');

  /// Non-comment lines of every preview source file.
  Iterable<String> codeLines(File f) => f
      .readAsLinesSync()
      .where((l) => !l.trimLeft().startsWith('//'));

  test('no preview string spells "unvan" with an umlaut', () {
    final hits = <String>[];
    for (final f in dir.listSync().whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      for (final line in codeLines(f)) {
        if (wrong.hasMatch(line)) hits.add('${f.path}: ${line.trim()}');
      }
    }
    expect(hits, isEmpty);
  });

  test('the reward preview announces "YENİ UNVAN KAZANDIN!"', () {
    final source =
        File('${dir.path}/reward_preview_dialog.dart').readAsStringSync();
    expect(source, contains("'YENİ UNVAN KAZANDIN!'"));
  });

  test('the title preview falls back to "(Unvan)"', () {
    final source =
        File('${dir.path}/title_preview_dialog.dart').readAsStringSync();
    expect('(Unvan)'.allMatches(source).length, 2);
  });

  test('the matcher catches the old spelling', () {
    expect(wrong.hasMatch("'YENİ ÜNVAN KAZANDIN!'"), isTrue);
    expect(wrong.hasMatch('"(Ünvan)"'), isTrue);
    expect(wrong.hasMatch("'(Unvan)'"), isFalse);
  });
}
