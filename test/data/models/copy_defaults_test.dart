import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/game_config_models.dart';

/// These stand in for keys that are missing in the file, so they have to be
/// the texts the app itself falls back to.
void main() {
  test('missing first-launch texts get the wording of the app', () {
    final copy = CopyGameConfig.fromJson(const {});
    expect(copy.onboardingSubtitle, 'İlk adımı attın');
    expect(copy.onboardingNameHint, 'Adını yaz');
  });
}
