import 'package:islami_bilgi_yarismasi_admin/presentation/providers/file_versions_provider.dart';

/// For containers that stub the load status instead of loading: every file
/// they save may be replaced, as in a session that really read or imported it.
/// Without this a save of a never-read file is a create (POST).
final replaceableFiles = fileVersionsProvider.overrideWith((ref) {
  final versions = FileVersions();
  for (final name in [
    'series',
    'books',
    'rewards',
    'hadiths',
    'feedback',
    'game_config',
    'content/book_1',
    'content/book_2',
  ]) {
    versions.allowReplace('data/$name.json');
  }
  return versions;
});
