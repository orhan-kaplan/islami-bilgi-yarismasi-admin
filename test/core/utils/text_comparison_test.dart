import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/core/utils/text_comparison.dart';

void main() {
  group('turkishCaseFold', () {
    test('maps İ to a plain i', () {
      // On the VM this holds even without the explicit İ -> i mapping (the
      // VM's toLowerCase already gives 'i'); the case that needs it — JS
      // lower-casing İ to "i" + U+0307 — is locked by
      // text_comparison_browser_test.dart, which runs only on the browser.
      expect(turkishCaseFold('İstanbul').codeUnits, 'istanbul'.codeUnits);
      expect(turkishCaseFold('İ').codeUnits, [0x69]);
    });

    test('maps I to dotless ı', () {
      expect(turkishCaseFold('Isparta'), 'ısparta');
      expect(turkishCaseFold('IŞIK'), 'ışık');
    });

    test('lower-cases the remaining letters, Turkish ones included', () {
      expect(turkishCaseFold('ÇĞÖŞÜ Mekke'), 'çğöşü mekke');
    });
  });

  group('duplicateKey', () {
    test('exact trims but keeps case', () {
      expect(duplicateKey('  Bir ', TextMatch.exact), 'Bir');
    });

    test('turkishCaseInsensitive trims and folds', () {
      expect(duplicateKey(' İKİ ', TextMatch.turkishCaseInsensitive), 'iki');
    });
  });

  group('duplicateGroups', () {
    test('finds an exact duplicate after trimming', () {
      expect(duplicateGroups(['Bir', 'İki', ' Bir  ', 'Dört'], TextMatch.exact),
          [
            [0, 2]
          ]);
    });

    test('exact does not treat case variants as duplicates', () {
      expect(duplicateGroups(['Bir', 'bir'], TextMatch.exact), isEmpty);
    });

    test('turkishCaseInsensitive treats İ/i and I/ı as the same letter', () {
      expect(
          duplicateGroups(['İstanbul', 'Isparta', 'istanbul', 'ısparta'],
              TextMatch.turkishCaseInsensitive),
          [
            [0, 2],
            [1, 3],
          ]);
    });

    test('turkishCaseInsensitive keeps i and ı apart', () {
      // "ılık" and "ilik" are different words.
      expect(
          duplicateGroups(['ılık', 'ilik'], TextMatch.turkishCaseInsensitive),
          isEmpty);
    });

    test('blank values are never duplicates', () {
      expect(duplicateGroups(['', '  ', 'A', '\t'], TextMatch.exact), isEmpty);
    });

    test('three equal values form one group', () {
      expect(duplicateGroups(['x', 'x', 'y', 'x'], TextMatch.exact), [
        [0, 1, 3]
      ]);
    });
  });

  group('duplicatesOf', () {
    test('returns the other members of the group', () {
      expect(duplicatesOf(['x', 'y', 'x', 'x'], 2, TextMatch.exact), [0, 3]);
    });

    test('returns nothing for a unique or blank value', () {
      expect(duplicatesOf(['x', 'y', 'x'], 1, TextMatch.exact), isEmpty);
      expect(duplicatesOf(['', 'y', ''], 0, TextMatch.exact), isEmpty);
    });
  });
}
