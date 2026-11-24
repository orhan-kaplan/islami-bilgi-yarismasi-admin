import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/book_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/content_state.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/reward_model.dart';
import 'package:islami_bilgi_yarismasi_admin/data/services/content_validator.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/content_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/screens/rewards/rewards_screen.dart';

// The mobile app looks a book's reward up with getSingleOrNull: two rewards
// for one book throw "Too many elements" when that book is finished, and the
// result dialog never opens. One reward per book is a content rule.

BookModel _book(int id) => BookModel(
      id: id,
      title: 'Kitap $id',
      description: '',
      assetImage: 'assets/images/book_$id.png',
      bookOrder: id,
      seriesId: 1,
      contentFile: 'book_$id.json',
    );

RewardModel _reward(String title, int bookId) => RewardModel(
      title: title,
      description: 'd',
      assetImage: 'assets/images/rewards/r.png',
      unlockBookId: bookId,
    );

ContentState _state(List<RewardModel> rewards) => ContentState(
      series: const [],
      books: [_book(1), _book(2)],
      contentFiles: const {},
      rewards: rewards,
      hadiths: const [],
    );

void main() {
  test('two rewards for the same book are an error on both entries', () {
    final issues = ContentValidator()
        .validateAll(_state([
          _reward('A', 1),
          _reward('B', 2),
          _reward('C', 1),
        ]))
        .where((i) =>
            i.severity == ValidationSeverity.error &&
            i.message.contains('more than one reward'))
        .toList();

    expect(issues.map((i) => i.jsonPath),
        [r'$[0].unlock_book_id', r'$[2].unlock_book_id']);
    expect(issues.every((i) => i.sourceFile == 'rewards.json'), isTrue);
  });

  test('booksAvailableForReward hides books that already have a reward', () {
    final state = _state([_reward('A', 1)]);

    expect(booksAvailableForReward(state).map((b) => b.id), [2]);
    expect(
      booksAvailableForReward(state, editingBookId: 1).map((b) => b.id),
      [1, 2],
      reason: 'the reward being edited keeps its own book selectable',
    );
  });

  testWidgets('the Add Reward dialog only offers books without a reward',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          isServerConnectedProvider.overrideWithValue(false),
          contentStateProvider.overrideWith(
            (ref) => ContentNotifier(_state([_reward('A', 1)])),
          ),
        ],
        child: const MaterialApp(home: RewardsScreen()),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('Add Reward'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();

    expect(find.text('Kitap 2'), findsWidgets);
    expect(find.text('Kitap 1'), findsNothing);
  });
}
