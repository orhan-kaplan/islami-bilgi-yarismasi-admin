import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/admin_theme.dart';
import '../../../data/models/game_config_models.dart';
import '../../../data/services/game_config_validator.dart';
import '../../providers/connectivity_providers.dart';
import '../../providers/game_config_auto_save_providers.dart';
import '../../providers/game_config_providers.dart';
import '../../providers/validation_providers.dart';

/// Below this width the section nav is dropped and the form runs full width.
const double _kNavBreakpoint = 1000;

/// The form never stretches past this — a 1600px window used to render a
/// single-digit "Lives" input across the whole viewport.
const double _kContentMaxWidth = 920;

const double _kNavWidth = 236;

/// Header above the section nav; also the marker tests use to assert that the
/// nav is present at a given window width.
const String kGameConfigNavHeader = 'SECTIONS';

/// Key of one section-nav entry, addressable by its section title.
Key gameConfigNavItemKey(String sectionTitle) =>
    ValueKey('game-config-nav-$sectionTitle');

/// Section descriptors. [prefixes] map validator messages onto a section so
/// each one can show how many errors live inside it.
class _SectionMeta {
  const _SectionMeta({
    required this.title,
    required this.icon,
    required this.blurb,
    required this.prefixes,
  });

  final String title;
  final IconData icon;
  final String blurb;
  final List<String> prefixes;
}

const List<_SectionMeta> _sections = [
  _SectionMeta(
    title: 'Quiz',
    icon: Icons.quiz_outlined,
    blurb: 'Lives, scoring and how a finished level is routed to a result.',
    prefixes: ['quiz.'],
  ),
  _SectionMeta(
    title: 'Speed Quiz',
    icon: Icons.bolt_outlined,
    blurb: 'Round length and the thresholds for each speed-quiz outcome.',
    prefixes: ['speed_quiz.'],
  ),
  _SectionMeta(
    title: 'Learned bands',
    icon: Icons.school_outlined,
    blurb: 'Percentage bands that pick the "learned" feedback message.',
    prefixes: ['learned_bands'],
  ),
  _SectionMeta(
    title: 'Daily goal & comeback',
    icon: Icons.flag_outlined,
    blurb: 'Daily targets and how long an absence counts as a comeback.',
    prefixes: ['comeback.', 'daily_goal.'],
  ),
  _SectionMeta(
    title: 'Time slots',
    icon: Icons.schedule_outlined,
    blurb: 'Clock ranges behind the dashboard greeting.',
    prefixes: ['time_slots'],
  ),
  _SectionMeta(
    title: 'Lottie',
    icon: Icons.animation_outlined,
    blurb: 'Animation files, as short paths under assets/lottie/.',
    prefixes: ['lottie.'],
  ),
  _SectionMeta(
    title: 'Copy',
    icon: Icons.text_fields_outlined,
    blurb: 'Turkish strings shown in the app.',
    prefixes: ['copy.'],
  ),
];

/// Human-readable names for the quiz routing keys.
const Map<String, String> _routingLabels = {
  'speed_demon': 'Speed demon',
  'perfect': 'Perfect',
  'one_wrong': 'One wrong',
  'two_wrong': 'Two wrong',
  'good': 'Good',
  'moderate': 'Moderate',
};

/// Human-readable names for the time slot keys.
const Map<String, String> _timeSlotLabels = {
  'seher': 'Seher',
  'morning': 'Morning',
  'noon': 'Noon',
  'afternoon': 'Afternoon',
  'evening': 'Evening',
  'night': 'Night',
  'teheccud': 'Teheccüd',
};

class GameConfigScreen extends ConsumerWidget {
  const GameConfigScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loadStatus = ref.watch(gameConfigLoadProvider);
    final saveStatus = ref.watch(gameConfigAutoSaveProvider);
    final state = ref.watch(gameConfigProvider);
    final errors = validateGameConfigData(state);
    final isConnected = ref.watch(isServerConnectedProvider);
    // Auto-save skips silently while offline; watching the state is what makes
    // the pending-change flag recompute.
    ref.watch(gameConfigProvider);
    final hasPendingChange =
        ref.read(gameConfigAutoSaveProvider.notifier).hasPendingChange;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Game Config'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: _SaveStatusChip(
                status: saveStatus,
                isConnected: isConnected,
                hasPendingChange: hasPendingChange,
              ),
            ),
          ),
        ],
      ),
      body: switch (loadStatus) {
        GameConfigLoadStatus.loading => const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(),
                SizedBox(height: 16),
                Text('Loading game settings…'),
              ],
            ),
          ),
        GameConfigLoadStatus.failed => _LoadFailedView(
            onRetry: () => ref
                .read(gameConfigLoadProvider.notifier)
                .performLoad(force: true),
          ),
        GameConfigLoadStatus.idle => _FormEditable(
            editable: false,
            child: _GameConfigForm(state: state, errors: errors),
          ),
        GameConfigLoadStatus.loaded => _FormEditable(
            editable: true,
            child: _GameConfigForm(state: state, errors: errors),
          ),
      },
    );
  }
}

class _LoadFailedView extends StatelessWidget {
  const _LoadFailedView({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_outlined, size: 48, color: scheme.outline),
            const SizedBox(height: 16),
            Text(
              'Could not load game settings.',
              style: Theme.of(context).textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Check that the asset server is running on port 8080.',
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

class _SaveStatusChip extends StatelessWidget {
  const _SaveStatusChip({
    required this.status,
    required this.isConnected,
    required this.hasPendingChange,
  });

  final GameConfigSaveStatus status;
  final bool isConnected;
  final bool hasPendingChange;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final semantic = context.adminColors;

    // While offline the write is skipped silently, but the chip used to stay
    // frozen on a green "Saved" — users kept editing believing it persisted.
    final (String label, Color color, IconData icon, String tooltip) =
        switch ((isConnected, hasPendingChange, status)) {
      (false, true, _) => (
          'Offline — not saved',
          scheme.error,
          Icons.cloud_off_outlined,
          'Edits are only in the browser until the asset server is back.',
        ),
      (false, false, _) => (
          'Offline',
          scheme.outline,
          Icons.cloud_off_outlined,
          'The asset server is unreachable, so nothing can be saved.',
        ),
      (_, _, GameConfigSaveStatus.idle) => (
          'No changes',
          scheme.outline,
          Icons.check_circle_outline,
          'Nothing to save.',
        ),
      (_, _, GameConfigSaveStatus.saving) => (
          'Saving',
          scheme.primary,
          Icons.sync,
          'Writing game_config.json…',
        ),
      (_, _, GameConfigSaveStatus.saved) => (
          'Saved',
          semantic.success,
          Icons.cloud_done_outlined,
          'game_config.json is up to date on disk.',
        ),
      (_, _, GameConfigSaveStatus.error) => (
          'Save failed',
          scheme.error,
          Icons.error_outline,
          'The last write to game_config.json failed.',
        ),
    };

    return Tooltip(
      message: tooltip,
      child: Chip(
        avatar: Icon(icon, size: 16, color: color),
        label: Text(label),
        labelStyle: Theme.of(context)
            .textTheme
            .labelLarge
            ?.copyWith(color: scheme.onSurface),
        visualDensity: VisualDensity.compact,
        side: BorderSide(color: color.withValues(alpha: 0.4)),
        backgroundColor: color.withValues(alpha: 0.12),
      ),
    );
  }
}

class _GameConfigForm extends ConsumerStatefulWidget {
  const _GameConfigForm({required this.state, required this.errors});

  final GameConfigState state;
  final List<String> errors;

  @override
  ConsumerState<_GameConfigForm> createState() => _GameConfigFormState();
}

class _GameConfigFormState extends ConsumerState<_GameConfigForm> {
  final _scrollController = ScrollController();
  final _anchors =
      List.generate(_sections.length, (_) => GlobalKey(), growable: false);
  int _activeSection = 0;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_handleScroll);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_handleScroll);
    _scrollController.dispose();
    super.dispose();
  }

  /// Scroll offset that puts [key]'s widget at the top of the viewport, or
  /// null while it is not laid out.
  double? _offsetOf(GlobalKey key) {
    final renderObject = key.currentContext?.findRenderObject();
    if (renderObject == null || !renderObject.attached) return null;
    final viewport = RenderAbstractViewport.maybeOf(renderObject);
    if (viewport == null) return null;
    return viewport.getOffsetToReveal(renderObject, 0).offset;
  }

  void _handleScroll() {
    if (!_scrollController.hasClients) return;
    final threshold = _scrollController.offset + 120;
    var active = 0;
    for (var i = 0; i < _anchors.length; i++) {
      final offset = _offsetOf(_anchors[i]);
      if (offset != null && offset <= threshold) active = i;
    }
    if (active != _activeSection) setState(() => _activeSection = active);
  }

  void _goToSection(int index) {
    final offset = _offsetOf(_anchors[index]);
    if (offset == null || !_scrollController.hasClients) return;
    final max = _scrollController.position.maxScrollExtent;
    _scrollController.animateTo(
      (offset - 12).clamp(0.0, max),
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
    );
  }

  int _errorCount(_SectionMeta meta) =>
      widget.errors.where((e) => meta.prefixes.any(e.startsWith)).length;

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final errors = widget.errors;
    final counts = _sections.map(_errorCount).toList(growable: false);
    final showNav = MediaQuery.sizeOf(context).width >= _kNavBreakpoint;

    final form = SingleChildScrollView(
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 48),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _kContentMaxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _buildSections(state, counts),
          ),
        ),
      ),
    );

    final editable = _FormEditable.of(context);
    return Column(
      children: [
        if (!editable) const _NotLoadedBanner(),
        if (errors.isNotEmpty) _BlockedSaveBanner(errors: errors),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showNav) ...[
                _SectionNav(
                  activeIndex: _activeSection,
                  errorCounts: counts,
                  onSelect: _goToSection,
                ),
                const VerticalDivider(width: 1, thickness: 1),
              ],
              // Switches, dropdowns and buttons are blocked too while the
              // config is not loaded.
              Expanded(child: IgnorePointer(ignoring: !editable, child: form)),
            ],
          ),
        ),
      ],
    );
  }

  /// Tells the validator when Lives is being typed, so it re-runs once on
  /// blur instead of on every keystroke (see [validationLivesProvider]).
  ValueChanged<bool> _livesFocusChanged() {
    final editing = ref.read(livesFieldEditingProvider.notifier);
    return (focused) {
      if (editing.mounted && editing.state != focused) {
        editing.state = focused;
      }
    };
  }

  List<Widget> _buildSections(GameConfigState state, List<int> counts) {
    final notifier = ref.read(gameConfigProvider.notifier);

    Widget section(int index, List<Widget> children) => _Section(
          anchorKey: _anchors[index],
          meta: _sections[index],
          errorCount: counts[index],
          children: children,
        );

    return [
      // Quiz
      section(0, [
        const _SubHeader('Economy'),
        _Grid(children: [
          _IntField(
            label: 'Lives',
            helperText: 'Wrong answers allowed before a level fails',
            value: state.quiz.lives,
            onFocusChanged: _livesFocusChanged(),
            onChanged: (v) => notifier.importContent(
              state.copyWith(quiz: state.quiz.copyWith(lives: v)),
            ),
          ),
          _IntField(
            label: 'Points per correct answer',
            value: state.quiz.pointsPerCorrect,
            onChanged: (v) => notifier.importContent(
              state.copyWith(quiz: state.quiz.copyWith(pointsPerCorrect: v)),
            ),
          ),
        ]),
        const _SubHeader(
          'Result thresholds',
          hint: 'Each rule below decides whether its result applies.',
        ),
        _Grid(children: [
          _IntField(
            label: 'Speed demon — max seconds per question',
            value: state.quiz.speedDemonMaxSecondsPerQuestion,
            onChanged: (v) => notifier.importContent(
              state.copyWith(
                quiz: state.quiz.copyWith(speedDemonMaxSecondsPerQuestion: v),
              ),
            ),
          ),
          _AccuracyField(
            label: 'Speed demon — min accuracy',
            value: state.quiz.speedDemonMinAccuracy,
            onChanged: (v) => notifier.importContent(
              state.copyWith(
                quiz: state.quiz.copyWith(speedDemonMinAccuracy: v),
              ),
            ),
          ),
          _AccuracyField(
            label: 'Perfect — min accuracy',
            value: state.quiz.perfectMinAccuracy,
            onChanged: (v) => notifier.importContent(
              state.copyWith(quiz: state.quiz.copyWith(perfectMinAccuracy: v)),
            ),
          ),
          _AccuracyField(
            label: 'Good — min accuracy',
            value: state.quiz.goodMinAccuracy,
            onChanged: (v) => notifier.importContent(
              state.copyWith(quiz: state.quiz.copyWith(goodMinAccuracy: v)),
            ),
          ),
          _IntField(
            label: 'One wrong — wrong count',
            value: state.quiz.oneWrongCount,
            onChanged: (v) => notifier.importContent(
              state.copyWith(quiz: state.quiz.copyWith(oneWrongCount: v)),
            ),
          ),
          _IntField(
            label: 'Two wrong — wrong count',
            value: state.quiz.twoWrongCount,
            onChanged: (v) => notifier.importContent(
              state.copyWith(quiz: state.quiz.copyWith(twoWrongCount: v)),
            ),
          ),
        ]),
        const _SubHeader(
          'Routing order',
          hint: 'Checked top to bottom — the first rule that matches wins. '
              'Failure is handled separately and is not listed here.',
        ),
        _RoutingPriorityList(
          keys: state.quiz.routingPriority,
          onReorder: (oldIndex, newIndex) {
            final list = [...state.quiz.routingPriority];
            if (newIndex > oldIndex) newIndex--;
            final item = list.removeAt(oldIndex);
            list.insert(newIndex, item);
            notifier.importContent(
              state.copyWith(quiz: state.quiz.copyWith(routingPriority: list)),
            );
          },
        ),
      ]),

      // Speed Quiz
      section(1, [
        const _SubHeader('Round'),
        _Grid(children: [
          _IntField(
            label: 'Duration (seconds)',
            value: state.speedQuiz.durationSeconds,
            onChanged: (v) => notifier.importContent(
              state.copyWith(
                speedQuiz: state.speedQuiz.copyWith(durationSeconds: v),
              ),
            ),
          ),
        ]),
        const _SubHeader('Result thresholds'),
        _Grid(children: [
          _IntField(
            label: 'Combo master — min combo',
            value: state.speedQuiz.comboMinCombo,
            onChanged: (v) => notifier.importContent(
              state.copyWith(
                speedQuiz: state.speedQuiz.copyWith(comboMinCombo: v),
              ),
            ),
          ),
          _AccuracyField(
            label: 'Combo master — min accuracy',
            value: state.speedQuiz.comboMinAccuracy,
            onChanged: (v) => notifier.importContent(
              state.copyWith(
                speedQuiz: state.speedQuiz.copyWith(comboMinAccuracy: v),
              ),
            ),
          ),
          _AccuracyField(
            label: 'Time expired — max accuracy',
            value: state.speedQuiz.timeExpiredMaxAccuracy,
            onChanged: (v) => notifier.importContent(
              state.copyWith(
                speedQuiz: state.speedQuiz.copyWith(timeExpiredMaxAccuracy: v),
              ),
            ),
          ),
          _AccuracyField(
            label: 'Moderate — min accuracy',
            value: state.speedQuiz.moderateMinAccuracy,
            onChanged: (v) => notifier.importContent(
              state.copyWith(
                speedQuiz: state.speedQuiz.copyWith(moderateMinAccuracy: v),
              ),
            ),
          ),
        ]),
        _InlineSwitch(
          title: 'Time expired — triggered by timeout',
          subtitle: 'Off: the result only depends on the accuracy cap above.',
          value: state.speedQuiz.timeExpiredOnTimeout,
          onChanged: (v) => notifier.importContent(
            state.copyWith(
              speedQuiz: state.speedQuiz.copyWith(timeExpiredOnTimeout: v),
            ),
          ),
        ),
        const _SubHeader(
          'High score',
          hint: 'The result applies when ANY clause matches. Within a clause '
              'every filled condition must hold — leave one empty to drop it.',
        ),
        for (var i = 0; i < state.speedQuiz.highScoreAny.length; i++)
          _HighScoreClauseRow(
            index: i,
            clause: state.speedQuiz.highScoreAny[i],
            onChanged: (clause) {
              final next = [...state.speedQuiz.highScoreAny];
              next[i] = clause;
              notifier.importContent(
                state.copyWith(
                  speedQuiz: state.speedQuiz.copyWith(highScoreAny: next),
                ),
              );
            },
          ),
      ]),

      // Learned bands
      section(2, [
        const _SubHeader(
          'Bands',
          hint: 'The highest band whose threshold the score clears is used.',
        ),
        for (var i = 0; i < state.learnedBands.length; i++)
          _LearnedBandRow(
            band: state.learnedBands[i],
            onChanged: (band) {
              final next = [...state.learnedBands];
              next[i] = band;
              notifier.importContent(state.copyWith(learnedBands: next));
            },
          ),
      ]),

      // Daily goal & comeback
      section(3, [
        _Grid(children: [
          _IntField(
            label: 'Comeback min days',
            helperText: 'Days away before the comeback message shows',
            value: state.comebackMinDays,
            onChanged: (v) =>
                notifier.importContent(state.copyWith(comebackMinDays: v)),
          ),
          _IntField(
            label: 'Daily goal — levels',
            value: state.dailyGoal.targetLevels,
            onChanged: (v) => notifier.importContent(
              state.copyWith(
                dailyGoal: state.dailyGoal.copyWith(targetLevels: v),
              ),
            ),
          ),
          _IntField(
            label: 'Daily goal — questions',
            value: state.dailyGoal.targetQuestions,
            onChanged: (v) => notifier.importContent(
              state.copyWith(
                dailyGoal: state.dailyGoal.copyWith(targetQuestions: v),
              ),
            ),
          ),
        ]),
      ]),

      // Time slots
      section(4, [
        for (final warning in timeSlotWarnings(state)) _WarningLine(warning),
        for (var i = 0; i < state.timeSlots.length; i++)
          _TimeSlotRow(
            slot: state.timeSlots[i],
            onChanged: (slot) {
              final next = [...state.timeSlots];
              next[i] = slot;
              notifier.importContent(state.copyWith(timeSlots: next));
            },
          ),
      ]),

      // Lottie
      section(5, [
        _Grid(children: [
          _LottieField(
            label: 'Confetti',
            value: state.lottie.confetti,
            onChanged: (v) => notifier.importContent(
              state.copyWith(lottie: state.lottie.copyWith(confetti: v)),
            ),
          ),
          _LottieField(
            label: 'Book finish',
            value: state.lottie.bookFinish,
            onChanged: (v) => notifier.importContent(
              state.copyWith(lottie: state.lottie.copyWith(bookFinish: v)),
            ),
          ),
          _LottieField(
            label: 'Level complete',
            value: state.lottie.levelComplete,
            onChanged: (v) => notifier.importContent(
              state.copyWith(lottie: state.lottie.copyWith(levelComplete: v)),
            ),
          ),
          _LottieField(
            label: 'Learned fallback',
            value: state.lottie.learnedFallback,
            onChanged: (v) => notifier.importContent(
              state.copyWith(
                lottie: state.lottie.copyWith(learnedFallback: v),
              ),
            ),
          ),
          _LottieField(
            label: 'Quiz loading',
            value: state.lottie.quizLoading,
            onChanged: (v) => notifier.importContent(
              state.copyWith(lottie: state.lottie.copyWith(quizLoading: v)),
            ),
          ),
          _LottieField(
            label: 'Quiz fail',
            value: state.lottie.quizFail,
            onChanged: (v) => notifier.importContent(
              state.copyWith(lottie: state.lottie.copyWith(quizFail: v)),
            ),
          ),
        ]),
      ]),

      // Copy
      section(6, [
        const _SubHeader('Dashboard'),
        _StringField(
          label: 'Dashboard greeting',
          value: state.copy.dashboardGreeting,
          onChanged: (v) => notifier.importContent(
            state.copyWith(copy: state.copy.copyWith(dashboardGreeting: v)),
          ),
        ),
        const _SubHeader('Onboarding'),
        _StringField(
          label: 'Onboarding greeting',
          value: state.copy.onboardingGreeting,
          onChanged: (v) => notifier.importContent(
            state.copyWith(copy: state.copy.copyWith(onboardingGreeting: v)),
          ),
        ),
        _StringField(
          label: 'Onboarding subtitle',
          value: state.copy.onboardingSubtitle,
          onChanged: (v) => notifier.importContent(
            state.copyWith(copy: state.copy.copyWith(onboardingSubtitle: v)),
          ),
        ),
        _StringField(
          label: 'Onboarding body',
          value: state.copy.onboardingBody,
          maxLines: 3,
          onChanged: (v) => notifier.importContent(
            state.copyWith(copy: state.copy.copyWith(onboardingBody: v)),
          ),
        ),
        const _SubHeader('Name entry'),
        _Grid(children: [
          _StringField(
            label: 'Name prompt',
            value: state.copy.onboardingNamePrompt,
            onChanged: (v) => notifier.importContent(
              state.copyWith(
                copy: state.copy.copyWith(onboardingNamePrompt: v),
              ),
            ),
          ),
          _StringField(
            label: 'Name hint',
            helperText: 'Placeholder inside the empty field',
            value: state.copy.onboardingNameHint,
            onChanged: (v) => notifier.importContent(
              state.copyWith(copy: state.copy.copyWith(onboardingNameHint: v)),
            ),
          ),
          _StringField(
            label: 'Default display name (not a title)',
            value: state.copy.defaultName,
            onChanged: (v) => notifier.importContent(
              state.copyWith(copy: state.copy.copyWith(defaultName: v)),
            ),
          ),
          _StringField(
            label: 'Empty name warning',
            value: state.copy.onboardingEmptyNameHint,
            onChanged: (v) => notifier.importContent(
              state.copyWith(
                copy: state.copy.copyWith(onboardingEmptyNameHint: v),
              ),
            ),
          ),
          _StringField(
            label: 'Start button',
            value: state.copy.onboardingStartButton,
            onChanged: (v) => notifier.importContent(
              state.copyWith(
                copy: state.copy.copyWith(onboardingStartButton: v),
              ),
            ),
          ),
        ]),
      ]),
    ];
  }
}

class _SectionNav extends StatelessWidget {
  const _SectionNav({
    required this.activeIndex,
    required this.errorCounts,
    required this.onSelect,
  });

  final int activeIndex;
  final List<int> errorCounts;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return SizedBox(
      width: _kNavWidth,
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 12, bottom: 8),
              child: Text(
                kGameConfigNavHeader,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  letterSpacing: 1.1,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            for (var i = 0; i < _sections.length; i++)
              _SectionNavItem(
                key: gameConfigNavItemKey(_sections[i].title),
                meta: _sections[i],
                selected: i == activeIndex,
                errorCount: errorCounts[i],
                onTap: () => onSelect(i),
              ),
          ],
        ),
      ),
    );
  }
}

class _SectionNavItem extends StatelessWidget {
  const _SectionNavItem({
    super.key,
    required this.meta,
    required this.selected,
    required this.errorCount,
    required this.onTap,
  });

  final _SectionMeta meta;
  final bool selected;
  final int errorCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final foreground =
        selected ? scheme.onSecondaryContainer : scheme.onSurfaceVariant;

    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? scheme.secondaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(meta.icon, size: 18, color: foreground),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    meta.title,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: foreground,
                      fontWeight:
                          selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                if (errorCount > 0) _ErrorCountBadge(count: errorCount),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ErrorCountBadge extends StatelessWidget {
  const _ErrorCountBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: '$count validation ${count == 1 ? 'error' : 'errors'}',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: scheme.error,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          '$count',
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: scheme.onError,
                fontWeight: FontWeight.w700,
              ),
        ),
      ),
    );
  }
}

/// Error banner shown above the form while validation blocks auto-save.
///
/// It is a flexible child with its own scroll area: as an unconstrained
/// `Column` child it used to overflow the form on short windows. Colors come
/// from theme tokens — the old fixed light pink was unreadable in dark mode.
class _BlockedSaveBanner extends StatelessWidget {
  const _BlockedSaveBanner({required this.errors});

  static const header = 'Saving is blocked — fix these errors:';

  final List<String> errors;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final onError = scheme.onErrorContainer;

    return Material(
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.error_outline, size: 20, color: onError),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    header,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: onError,
                    ),
                  ),
                ),
                Text(
                  '${errors.length}',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: onError,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 132),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final e in errors)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Text(
                          '• $e',
                          style: TextStyle(color: onError, height: 1.3),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.anchorKey,
    required this.meta,
    required this.errorCount,
    required this.children,
  });

  final GlobalKey anchorKey;
  final _SectionMeta meta;
  final int errorCount;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Padding(
      key: anchorKey,
      padding: const EdgeInsets.only(bottom: 20),
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: double.infinity,
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(meta.icon, size: 22, color: scheme.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          meta.title,
                          style: theme.textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          meta.blurb,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  if (errorCount > 0) ...[
                    const SizedBox(width: 12),
                    _ErrorCountBadge(count: errorCount),
                  ],
                ],
              ),
            ),
            const Divider(height: 1, thickness: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: children,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A validator finding that does not block saving.
class _WarningLine extends StatelessWidget {
  const _WarningLine(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    final color = context.adminColors.warning;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, size: 20, color: color),
          const SizedBox(width: 8),
          Expanded(child: Text(message, style: TextStyle(color: color))),
        ],
      ),
    );
  }
}

/// Label for a group of related fields inside a section.
class _SubHeader extends StatelessWidget {
  const _SubHeader(this.title, {this.hint});

  final String title;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hintText = hint;
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title.toUpperCase(),
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
            ),
          ),
          if (hintText != null) ...[
            const SizedBox(height: 4),
            Text(
              hintText,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}

/// Two fields per row once there is room — short numeric inputs used to run
/// the full width of the window.
class _Grid extends StatelessWidget {
  const _Grid({required this.children});

  final List<Widget> children;

  static const double _spacing = 16;
  static const double _minColumnWidth = 260;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = width >= _minColumnWidth * 2 + _spacing ? 2 : 1;
        final itemWidth = (width - _spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: _spacing,
          runSpacing: 0,
          children: [
            for (final child in children)
              SizedBox(width: itemWidth, child: child),
          ],
        );
      },
    );
  }
}

class _InlineSwitch extends StatelessWidget {
  const _InlineSwitch({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(title),
        subtitle: Text(
          subtitle,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
        value: value,
        onChanged: onChanged,
      ),
    );
  }
}

class _RoutingPriorityList extends StatelessWidget {
  const _RoutingPriorityList({required this.keys, required this.onReorder});

  final List<String> keys;
  final void Function(int oldIndex, int newIndex) onReorder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return ReorderableListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      onReorder: onReorder,
      children: [
        for (var i = 0; i < keys.length; i++)
          Padding(
            key: ValueKey(keys[i]),
            padding: const EdgeInsets.only(bottom: 8),
            child: Container(
              decoration: BoxDecoration(
                border: Border.all(color: scheme.outlineVariant),
                borderRadius: BorderRadius.circular(10),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Container(
                    width: 24,
                    height: 24,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '${i + 1}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onPrimaryContainer,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _routingLabels[keys[i]] ?? keys[i],
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  _KeyChip(keys[i]),
                  const SizedBox(width: 8),
                  ReorderableDragStartListener(
                    index: i,
                    child: Tooltip(
                      message: 'Drag to reorder',
                      child: Icon(Icons.drag_handle, color: scheme.outline),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Monospace chip showing the raw JSON key behind a human-readable label.
class _KeyChip extends StatelessWidget {
  const _KeyChip(this.value);

  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        value,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontFamily: 'monospace',
              color: scheme.onSurfaceVariant,
            ),
      ),
    );
  }
}

/// Container for one repeated row (a clause, a band, a time slot).
class _RowCard extends StatelessWidget {
  const _RowCard({required this.title, this.trailing, required this.child});

  final String title;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: theme.colorScheme.outlineVariant),
          borderRadius: BorderRadius.circular(10),
        ),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.labelLarge
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 10),
            child,
          ],
        ),
      ),
    );
  }
}

const String _emptyValueError = 'Enter a value — the saved value is unchanged.';
const String _wholeNumberError =
    'Whole number expected — the saved value is unchanged.';
const String _numberError = 'Number expected — the saved value is unchanged.';
const String _clockError =
    'Use HH:mm between 00:00 and 23:59 — the saved value is unchanged.';

/// Whether the game config may be edited: only once it was loaded (or
/// imported). Before that the state holds the defaults and the load
/// overwrites any edit.
class _FormEditable extends InheritedWidget {
  const _FormEditable({required this.editable, required super.child});

  final bool editable;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_FormEditable>()?.editable ??
      true;

  @override
  bool updateShouldNotify(_FormEditable oldWidget) =>
      editable != oldWidget.editable;
}

class _NotLoadedBanner extends StatelessWidget {
  const _NotLoadedBanner();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        child: Row(
          children: [
            Icon(Icons.lock_outline, color: scheme.onSurfaceVariant),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                'game_config.json is not loaded yet — editing is disabled. '
                'Connect the asset server or import a ZIP that contains it.',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A text field bound to a config value.
///
/// It used `initialValue`, so a value replaced from outside (ZIP import,
/// reload) kept showing the old text and the next keystroke wrote that stale
/// text back. The controller now follows [text] whenever the field is not
/// focused; while the user types, their text is kept.
class _BoundTextField extends StatefulWidget {
  const _BoundTextField({
    required this.text,
    required this.decoration,
    required this.onChanged,
    this.keyboardType,
    this.maxLines = 1,
    this.onFocusChanged,
  });

  final String text;
  final InputDecoration decoration;
  final ValueChanged<String> onChanged;
  final TextInputType? keyboardType;
  final int maxLines;
  final ValueChanged<bool>? onFocusChanged;

  @override
  State<_BoundTextField> createState() => _BoundTextFieldState();
}

class _BoundTextFieldState extends State<_BoundTextField> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.text);
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocus);
  }

  void _onFocus() {
    widget.onFocusChanged?.call(_focusNode.hasFocus);
    // Leaving the field shows the stored value again (e.g. after rejected
    // input the state kept the old one).
    if (!_focusNode.hasFocus && _controller.text != widget.text) {
      _controller.text = widget.text;
    }
  }

  @override
  void didUpdateWidget(covariant _BoundTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_focusNode.hasFocus && _controller.text != widget.text) {
      _controller.text = widget.text;
    }
  }

  @override
  void dispose() {
    if (_focusNode.hasFocus) {
      // Removed while focused (navigated away): the focus listener will not
      // fire any more, so report the end of editing after this frame.
      final onFocusChanged = widget.onFocusChanged;
      if (onFocusChanged != null) {
        WidgetsBinding.instance
            .addPostFrameCallback((_) => onFocusChanged(false));
      }
    }
    _focusNode.removeListener(_onFocus);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: _controller,
      focusNode: _focusNode,
      enabled: _FormEditable.of(context),
      maxLines: widget.maxLines,
      decoration: widget.decoration,
      keyboardType: widget.keyboardType,
      onChanged: widget.onChanged,
    );
  }
}

/// Input that reports rejected text instead of swallowing it: the field used
/// to show the new text while the state kept the old value silently.
/// [onChanged] returns `null` when it accepts the input, or the error to show.
class _ValidatedField extends StatefulWidget {
  const _ValidatedField({
    required this.label,
    required this.initialText,
    required this.onChanged,
    this.keyboardType,
    this.helperText,
    this.suffixText,
    this.onFocusChanged,
  });

  final String label;
  final String initialText;
  final String? Function(String raw) onChanged;
  final TextInputType? keyboardType;
  final String? helperText;
  final String? suffixText;
  final ValueChanged<bool>? onFocusChanged;

  @override
  State<_ValidatedField> createState() => _ValidatedFieldState();
}

class _ValidatedFieldState extends State<_ValidatedField> {
  String? _error;

  @override
  void didUpdateWidget(covariant _ValidatedField oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A value replaced from outside is valid by definition.
    if (widget.initialText != oldWidget.initialText && _error != null) {
      _error = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: _BoundTextField(
        text: widget.initialText,
        decoration: InputDecoration(
          labelText: widget.label,
          errorText: _error,
          errorMaxLines: 3,
          helperText: widget.helperText,
          helperMaxLines: 2,
          suffixText: widget.suffixText,
        ),
        keyboardType: widget.keyboardType,
        onFocusChanged: widget.onFocusChanged,
        onChanged: (raw) {
          final error = widget.onChanged(raw);
          if (error != _error) setState(() => _error = error);
        },
      ),
    );
  }
}

String? _acceptInt(String raw, ValueChanged<int> onParsed) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return _emptyValueError;
  final parsed = int.tryParse(trimmed);
  if (parsed == null) return _wholeNumberError;
  onParsed(parsed);
  return null;
}

String? _acceptDouble(String raw, ValueChanged<double> onParsed) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return _emptyValueError;
  final parsed = double.tryParse(trimmed);
  if (parsed == null) return _numberError;
  onParsed(parsed);
  return null;
}

/// Renders a 0–1 ratio as a percentage so the stored value stays readable.
String _asPercent(double value) {
  final percent = value * 100;
  final rounded = percent.roundToDouble();
  final text = (percent - rounded).abs() < 0.05
      ? rounded.toStringAsFixed(0)
      : percent.toStringAsFixed(1);
  return '$text%';
}

class _IntField extends StatelessWidget {
  const _IntField({
    required this.label,
    required this.value,
    required this.onChanged,
    this.helperText,
    this.onFocusChanged,
  });

  final String label;
  final int value;
  final ValueChanged<int> onChanged;
  final String? helperText;
  final ValueChanged<bool>? onFocusChanged;

  @override
  Widget build(BuildContext context) {
    return _ValidatedField(
      label: label,
      initialText: '$value',
      helperText: helperText,
      onFocusChanged: onFocusChanged,
      keyboardType: TextInputType.number,
      onChanged: (raw) => _acceptInt(raw, onChanged),
    );
  }
}

class _DoubleField extends StatelessWidget {
  const _DoubleField({
    required this.label,
    required this.value,
    required this.onChanged,
    this.helperText,
    this.suffixText,
  });

  final String label;
  final double value;
  final ValueChanged<double> onChanged;
  final String? helperText;
  final String? suffixText;

  @override
  Widget build(BuildContext context) {
    return _ValidatedField(
      label: label,
      initialText: '$value',
      helperText: helperText,
      suffixText: suffixText,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      onChanged: (raw) => _acceptDouble(raw, onChanged),
    );
  }
}

/// A 0–1 ratio field that shows the equivalent percentage as you type.
class _AccuracyField extends StatelessWidget {
  const _AccuracyField({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return _DoubleField(
      label: label,
      value: value,
      helperText: 'Ratio between 0 and 1',
      suffixText: _asPercent(value),
      onChanged: onChanged,
    );
  }
}

class _StringField extends StatelessWidget {
  const _StringField({
    required this.label,
    required this.value,
    required this.onChanged,
    this.maxLines = 1,
    this.helperText,
  });

  final String label;
  final String value;
  final ValueChanged<String> onChanged;
  final int maxLines;
  final String? helperText;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: _BoundTextField(
        text: value,
        maxLines: maxLines,
        decoration: InputDecoration(
          labelText: label,
          helperText: helperText,
          helperMaxLines: 2,
        ),
        onChanged: onChanged,
      ),
    );
  }
}

/// Lottie path field. The `assets/lottie/` prefix is shown but not stored —
/// the app adds it, and a stored path that includes it fails validation.
class _LottieField extends StatelessWidget {
  const _LottieField({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: _BoundTextField(
        text: value,
        decoration: InputDecoration(
          labelText: label,
          prefixText: 'assets/lottie/',
          helperText: 'File name only',
          helperMaxLines: 2,
        ),
        onChanged: onChanged,
      ),
    );
  }
}

class _HighScoreClauseRow extends StatelessWidget {
  const _HighScoreClauseRow({
    required this.index,
    required this.clause,
    required this.onChanged,
  });

  final int index;
  final ScoreClause clause;
  final ValueChanged<ScoreClause> onChanged;

  @override
  Widget build(BuildContext context) {
    return _RowCard(
      title: 'Clause ${index + 1}',
      trailing: Text(
        _summary(),
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
      ),
      child: _Grid(
        children: [
          _ValidatedField(
            label: 'Min accuracy',
            initialText: clause.minAccuracy?.toString() ?? '',
            helperText: 'Empty = no accuracy condition',
            suffixText: clause.minAccuracy == null
                ? null
                : _asPercent(clause.minAccuracy!),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (raw) {
              // Empty means "this condition is not used"; invalid text must
              // not silently collapse into that.
              final trimmed = raw.trim();
              if (trimmed.isEmpty) {
                onChanged(ScoreClause(minCorrect: clause.minCorrect));
                return null;
              }
              final parsed = double.tryParse(trimmed);
              if (parsed == null) return _numberError;
              onChanged(ScoreClause(
                minAccuracy: parsed,
                minCorrect: clause.minCorrect,
              ));
              return null;
            },
          ),
          _ValidatedField(
            label: 'Min correct',
            initialText: clause.minCorrect?.toString() ?? '',
            helperText: 'Empty = no answer-count condition',
            keyboardType: TextInputType.number,
            onChanged: (raw) {
              final trimmed = raw.trim();
              if (trimmed.isEmpty) {
                onChanged(ScoreClause(minAccuracy: clause.minAccuracy));
                return null;
              }
              final parsed = int.tryParse(trimmed);
              if (parsed == null) return _wholeNumberError;
              onChanged(ScoreClause(
                minAccuracy: clause.minAccuracy,
                minCorrect: parsed,
              ));
              return null;
            },
          ),
        ],
      ),
    );
  }

  String _summary() {
    final parts = <String>[
      if (clause.minAccuracy != null)
        'accuracy ≥ ${_asPercent(clause.minAccuracy!)}',
      if (clause.minCorrect != null) 'correct ≥ ${clause.minCorrect}',
    ];
    return parts.isEmpty ? 'no condition set' : parts.join(' and ');
  }
}

class _LearnedBandRow extends StatelessWidget {
  const _LearnedBandRow({required this.band, required this.onChanged});

  final LearnedBand band;
  final ValueChanged<LearnedBand> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rule = '${band.exclusiveMin ? '>' : '≥'} ${band.minPercent}%';

    return _RowCard(
      title: 'Band ${band.key}',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'matches $rule',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(width: 8),
          _KeyChip(band.key),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _DoubleField(
              label: 'Min percent',
              value: band.minPercent,
              suffixText: '%',
              helperText: 'Between 0 and 100',
              onChanged: (parsed) =>
                  onChanged(band.copyWith(minPercent: parsed)),
            ),
          ),
          const SizedBox(width: 16),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Tooltip(
              message: band.exclusiveMin
                  ? 'Strictly greater than the threshold (>)'
                  : 'Threshold included (≥)',
              child: FilterChip(
                label: const Text('exclusive_min'),
                selected: band.exclusiveMin,
                onSelected: (v) => onChanged(band.copyWith(exclusiveMin: v)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TimeSlotRow extends StatelessWidget {
  const _TimeSlotRow({required this.slot, required this.onChanged});

  final TimeSlotConfig slot;
  final ValueChanged<TimeSlotConfig> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final range = '${formatGameConfigHhMm(slot.startMinutes)} – '
        '${formatGameConfigHhMm(slot.endMinutes)}';

    return _RowCard(
      title: _timeSlotLabels[slot.key] ?? slot.key,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            range,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(width: 8),
          _KeyChip(slot.key),
        ],
      ),
      child: Column(
        children: [
          _Grid(
            children: [
              _ValidatedField(
                label: 'Start (HH:mm)',
                initialText: formatGameConfigHhMm(slot.startMinutes),
                onChanged: (raw) {
                  final parsed = parseGameConfigHhMm(raw.trim());
                  if (parsed == null) return _clockError;
                  onChanged(slot.copyWith(startMinutes: parsed));
                  return null;
                },
              ),
              _ValidatedField(
                label: 'End (HH:mm)',
                initialText: formatGameConfigHhMm(slot.endMinutes),
                onChanged: (raw) {
                  final parsed = parseGameConfigHhMm(raw.trim());
                  if (parsed == null) return _clockError;
                  onChanged(slot.copyWith(endMinutes: parsed));
                  return null;
                },
              ),
            ],
          ),
          _StringField(
            label: 'Label',
            helperText: 'Shown in the dashboard greeting',
            value: slot.label,
            onChanged: (v) => onChanged(slot.copyWith(label: v)),
          ),
        ],
      ),
    );
  }
}
