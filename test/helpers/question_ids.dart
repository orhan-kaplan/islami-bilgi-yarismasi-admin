import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';

/// Returns [state] with every id-less question numbered, the way the app's
/// [ContentNotifier.importContent] does.
///
/// Fixtures build questions without ids for brevity; a missing id is an
/// error-level validation issue, so states meant to be valid go through this.
ContentState withQuestionIds(ContentState state) =>
    (ContentNotifier()..importContent(state)).state;
