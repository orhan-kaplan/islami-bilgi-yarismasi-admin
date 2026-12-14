/// How two pieces of option text are compared when looking for duplicates.
///
/// Shared by `ContentValidator` and the question forms so the form can never
/// accept a question the validator rejects (or the other way round).
enum TextMatch {
  /// Equal after trimming surrounding whitespace; case matters.
  exact,

  /// Equal after trimming and a Turkish-aware case fold
  /// (see [turkishCaseFold]).
  turkishCaseInsensitive,
}

/// Lower-cases [text] the Turkish way.
///
/// Dart's [String.toLowerCase] is locale-independent: it maps 'I' to 'i',
/// and on the web (where the admin tool runs, backed by JS) it maps 'İ' to
/// "i" + U+0307 (combining dot above). In Turkish, 'İ' is the capital of 'i'
/// and 'I' is the capital of 'ı', so those two letters are mapped
/// explicitly before the generic lower-casing.
String turkishCaseFold(String text) =>
    text.replaceAll('İ', 'i').replaceAll('I', 'ı').toLowerCase();

/// The key two texts must share to count as duplicates under [match].
String duplicateKey(String text, TextMatch match) {
  final trimmed = text.trim();
  return switch (match) {
    TextMatch.exact => trimmed,
    TextMatch.turkishCaseInsensitive => turkishCaseFold(trimmed),
  };
}

/// Groups the indices of [values] that are duplicates of each other under
/// [match]. Each group has at least two indices, in ascending order, and the
/// groups are ordered by their first index.
///
/// Blank values (empty or whitespace-only) are never duplicates: they are
/// "missing" and reported by the empty-field rules instead.
List<List<int>> duplicateGroups(List<String> values, TextMatch match) {
  final byKey = <String, List<int>>{};
  for (var i = 0; i < values.length; i++) {
    final key = duplicateKey(values[i], match);
    if (key.isEmpty) continue;
    byKey.putIfAbsent(key, () => []).add(i);
  }
  return [
    for (final group in byKey.values)
      if (group.length > 1) group,
  ];
}

/// The indices of the other entries of [values] that duplicate
/// `values[index]` under [match]; empty when it is unique or blank.
List<int> duplicatesOf(List<String> values, int index, TextMatch match) {
  for (final group in duplicateGroups(values, match)) {
    if (group.contains(index)) {
      return [
        for (final i in group)
          if (i != index) i,
      ];
    }
  }
  return const [];
}
