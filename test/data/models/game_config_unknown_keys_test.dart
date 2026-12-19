import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/game_config_models.dart';

// A20: keys the admin tool does not know (added by a newer app version or by
// hand) were dropped on the next save.

void main() {
  Map<String, dynamic> withUnknownKeys() {
    final json = GameConfigState.defaults.toJson();
    json['future_top_level'] = {'enabled': true};
    (json['quiz'] as Map<String, dynamic>)['future_quiz_knob'] = 42;
    (json['speed_quiz'] as Map<String, dynamic>)['future_speed_knob'] = 'x';
    (json['daily_goal'] as Map<String, dynamic>)['future_goal'] = [1, 2];
    return json;
  }

  test('unknown top-level keys survive parse and serialize', () {
    final out = GameConfigState.fromJson(withUnknownKeys()).toJson();
    expect(out['future_top_level'], {'enabled': true});
  });

  test('unknown keys inside a section survive parse and serialize', () {
    final out = GameConfigState.fromJson(withUnknownKeys()).toJson();
    expect((out['quiz'] as Map)['future_quiz_knob'], 42);
    expect((out['speed_quiz'] as Map)['future_speed_knob'], 'x');
    expect((out['daily_goal'] as Map)['future_goal'], [1, 2]);
  });

  test('editing a known field keeps the unknown keys', () {
    final parsed = GameConfigState.fromJson(withUnknownKeys());
    final edited = parsed.copyWith(
      quiz: parsed.quiz.copyWith(lives: parsed.quiz.lives + 1),
    );
    final out = edited.toJson();
    expect((out['quiz'] as Map)['lives'], parsed.quiz.lives + 1);
    expect((out['quiz'] as Map)['future_quiz_knob'], 42);
    expect(out['future_top_level'], {'enabled': true});
  });

  test('known keys are unchanged by the round trip', () {
    final original = GameConfigState.defaults.toJson();
    expect(GameConfigState.fromJson(original).toJson(), original);
  });

  group('audio section', () {
    test('unknown keys under a default audio section keep the defaults '
        'next to them', () {
      final json = GameConfigState.defaults.toJson();
      json['audio'] = {'future_audio_knob': 1};

      final out = GameConfigState.fromJson(json).toJson();

      expect(out['audio'], {
        'correct': 'correct.mp3',
        'wrong': 'wrong.mp3',
        'win': 'win.mp3',
        'future_audio_knob': 1,
      });
    });

    test('a default config without an audio section still writes none', () {
      final out = GameConfigState.fromJson(GameConfigState.defaults.toJson())
          .toJson();
      expect(out.containsKey('audio'), isFalse);
    });
  });

  group('unknown keys inside list items', () {
    test('learned_bands and time_slots items keep their extra keys', () {
      final json = GameConfigState.defaults.toJson();
      final bands = (json['learned_bands'] as List)
          .map((e) => Map<String, dynamic>.of(e as Map<String, dynamic>))
          .toList();
      final slots = (json['time_slots'] as List)
          .map((e) => Map<String, dynamic>.of(e as Map<String, dynamic>))
          .toList();
      bands.first['future_band_key'] = 'b';
      slots.first['future_slot_key'] = 's';
      json['learned_bands'] = bands;
      json['time_slots'] = slots;

      final out = GameConfigState.fromJson(json).toJson();

      expect((out['learned_bands'] as List).first['future_band_key'], 'b');
      expect((out['time_slots'] as List).first['future_slot_key'], 's');
    });

    test('editing a band keeps the extra keys of the others', () {
      final json = GameConfigState.defaults.toJson();
      final bands = (json['learned_bands'] as List)
          .map((e) => Map<String, dynamic>.of(e as Map<String, dynamic>))
          .toList();
      bands.last['future_band_key'] = 'kept';
      json['learned_bands'] = bands;

      final parsed = GameConfigState.fromJson(json);
      final out = parsed.copyWith(comebackMinDays: parsed.comebackMinDays + 1)
          .toJson();

      expect((out['learned_bands'] as List).last['future_band_key'], 'kept');
    });
  });

  group('speed_quiz.high_score.any clauses', () {
    test('unknown keys inside a clause survive a round trip', () {
      final json = GameConfigState.defaults.toJson();
      final speed = Map<String, dynamic>.of(json['speed_quiz'] as Map<String, dynamic>);
      final high = Map<String, dynamic>.of(speed['high_score'] as Map<String, dynamic>);
      final any = (high['any'] as List)
          .map((e) => Map<String, dynamic>.of(e as Map<String, dynamic>))
          .toList();
      expect(any, isNotEmpty, reason: 'precondition: defaults carry clauses');
      any.first['future_clause_key'] = 'kept';
      high['any'] = any;
      speed['high_score'] = high;
      json['speed_quiz'] = speed;

      final out = GameConfigState.fromJson(json).toJson();

      final outAny =
          ((out['speed_quiz'] as Map)['high_score'] as Map)['any'] as List;
      expect(outAny.first['future_clause_key'], 'kept');
    });
  });
}
