import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/game_config_models.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/connectivity_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/game_config_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/providers/validation_providers.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/screens/game_config/game_config_screen.dart';

class _FixedLoad extends GameConfigLoadNotifier {
  _FixedLoad(super.ref, GameConfigLoadStatus status) {
    state = status;
  }

  @override
  Future<void> performLoad({bool force = false}) async {}
}

void main() {
  late ProviderContainer container;

  Future<void> pump(
    WidgetTester tester, {
    GameConfigLoadStatus load = GameConfigLoadStatus.loaded,
  }) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        isServerConnectedProvider.overrideWithValue(true),
        gameConfigProvider
            .overrideWith((ref) => GameConfigNotifier(GameConfigState.defaults)),
        gameConfigLoadProvider.overrideWith((ref) => _FixedLoad(ref, load)),
      ],
      child: Builder(builder: (context) {
        container = ProviderScope.containerOf(context);
        return const MaterialApp(home: GameConfigScreen());
      }),
    ));
    await tester.pumpAndSettle();
  }

  Finder field(String label) => find.widgetWithText(TextFormField, label);

  String shown(WidgetTester tester, String label) =>
      tester.widget<TextField>(find.descendant(
        of: field(label),
        matching: find.byType(TextField),
      )).controller!.text;

  testWidgets('A10: fields follow the state after an import replaces it',
      (tester) async {
    await pump(tester);
    final defaultLives = GameConfigState.defaults.quiz.lives;
    expect(shown(tester, 'Lives'), '$defaultLives');

    final imported = GameConfigState.defaults.copyWith(
      quiz: GameConfigState.defaults.quiz.copyWith(lives: defaultLives + 4),
    );
    container.read(gameConfigProvider.notifier).importContent(imported);
    await tester.pumpAndSettle();

    expect(shown(tester, 'Lives'), '${defaultLives + 4}');
  });

  testWidgets('A10: fields cannot be edited before the config is loaded',
      (tester) async {
    await pump(tester, load: GameConfigLoadStatus.idle);

    final lives = field('Lives');
    final editable = lives.evaluate().isNotEmpty &&
        (tester
                .widget<TextField>(find.descendant(
                    of: lives, matching: find.byType(TextField)))
                .enabled ??
            true);
    expect(editable, isFalse,
        reason: 'an edit made in the idle state is overwritten by the load');
  });

  testWidgets('A14: typing in Lives does not re-run content validation per key',
      (tester) async {
    await pump(tester);
    var validationRuns = 0;
    container.listen(validationResultsProvider, (_, _) => validationRuns++);

    for (final text in ['3', '34', '345']) {
      await tester.enterText(field('Lives'), text);
      await tester.pump();
    }

    expect(validationRuns, 0,
        reason: 'the full content validator must not run on every keystroke');
  });
}
