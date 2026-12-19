import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/services/audio_playback.dart';

export 'asset_list_providers.dart';

/// Ses önizlemesini çalan oynatıcı.
///
/// Testler oynatma durumunu gerçek tarayıcı sesi olmadan doğrulayabilsin
/// diye provider üzerinden veriliyor.
final audioPlaybackProvider = Provider<AudioPlayback>(
  (ref) => WebAudioPlayback(),
);
