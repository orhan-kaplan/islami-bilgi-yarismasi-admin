@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/core/utils/text_comparison.dart';

// Browser-only: the admin tool runs on the web, where String.toLowerCase is
// JavaScript's and turns 'İ' into "i" + U+0307 (combining dot above). The
// Dart VM already gives a plain 'i', so on the VM this test would pass even
// without the explicit İ -> i mapping in turkishCaseFold; only the browser
// run locks it.
//
// Run with: flutter test --platform chrome test/core/utils/text_comparison_browser_test.dart
void main() {
  test('turkishCaseFold maps İ to a plain i, not "i" + combining dot', () {
    expect('İ'.toLowerCase().codeUnits, [0x69, 0x307],
        reason: 'precondition: this platform lower-cases İ the JS way');
    expect(turkishCaseFold('İstanbul').codeUnits, 'istanbul'.codeUnits);
    expect(turkishCaseFold('İ').codeUnits, [0x69]);
  });
}
