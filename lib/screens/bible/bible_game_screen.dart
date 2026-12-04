import 'dart:async';
import 'dart:math';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_tts/flutter_tts.dart';
import '../../services/achievement_service.dart';
import '../../services/bible_game_preferences_service.dart';
import '../../services/user_statistics_service.dart';
import '../../services/bible_source.dart';
import '../../constants/bible_verses.dart';
import '../../models/bible_game_models.dart';
import '../../utils/game_sound_effects.dart';
import '../../utils/verse_diff_analyzer.dart';
import '../../widgets/flying_star_score_overlay.dart';
import '../../widgets/star_animation_widget.dart';
import '../../widgets/custom_app_bar.dart';
import '../../widgets/voice_activity_bars.dart';
import 'components/game_settings_sheet.dart';
import 'components/meditation_preview_card.dart';
import 'components/reference_game_stage.dart';
import 'components/verse_analysis_card.dart';
import '../../l10n/l10n_extensions.dart';

// Game State Provider
final bibleGameProvider = NotifierProvider<BibleGameNotifier, BibleGameState>(
  BibleGameNotifier.new,
);

class BibleGameState {
  final BibleVerse? currentVerse;
  final String selectedVersion;
  final int currentLevel;
  final int score;
  final List<String> completedVerses;
  final GameMode gameMode;
  final bool isListening;
  final String userInput;
  final List<int> blankedWords;
  final bool showHint;
  final bool showStarAnimation;
  final bool hasCheckedAnswer;
  final int? selectedChoiceIndex;
  final List<String> multipleChoiceOptions;
  final bool showAnswer;
  final int attemptCount;
  final bool showHintButton;
  final bool isMeditating;
  final bool usedMeditationOnCurrentVerse;
  final int lastPointsEarned;
  final VerseAnalysisResult? lastAttemptAnalysis;
  final List<String> newlyUnlockedAchievementIds;
  final BibleGameSettings gameSettings;

  BibleGameState({
    this.currentVerse,
    this.selectedVersion = 'KJV',
    this.currentLevel = 1,
    this.score = 0,
    this.completedVerses = const [],
    this.gameMode = GameMode.voiceRecitation,
    this.isListening = false,
    this.userInput = '',
    this.blankedWords = const [],
    this.showHint = false,
    this.showStarAnimation = false,
    this.hasCheckedAnswer = false,
    this.selectedChoiceIndex,
    this.multipleChoiceOptions = const [],
    this.showAnswer = false,
    this.attemptCount = 0,
    this.showHintButton = false,
    this.isMeditating = false,
    this.usedMeditationOnCurrentVerse = false,
    this.lastPointsEarned = 0,
    this.lastAttemptAnalysis,
    this.newlyUnlockedAchievementIds = const [],
    BibleGameSettings? gameSettings,
  }) : gameSettings = gameSettings ?? BibleGameSettings.defaults();

  BibleGameState copyWith({
    BibleVerse? currentVerse,
    String? selectedVersion,
    int? currentLevel,
    int? score,
    List<String>? completedVerses,
    GameMode? gameMode,
    bool? isListening,
    String? userInput,
    List<int>? blankedWords,
    bool? showHint,
    bool? showStarAnimation,
    bool? hasCheckedAnswer,
    int? selectedChoiceIndex,
    List<String>? multipleChoiceOptions,
    bool? showAnswer,
    int? attemptCount,
    bool? showHintButton,
    bool? isMeditating,
    bool? usedMeditationOnCurrentVerse,
    int? lastPointsEarned,
    VerseAnalysisResult? lastAttemptAnalysis,
    bool clearLastAttemptAnalysis = false,
    List<String>? newlyUnlockedAchievementIds,
    BibleGameSettings? gameSettings,
    bool clearCurrentVerse = false,
    bool clearSelectedChoiceIndex = false,
  }) {
    return BibleGameState(
      currentVerse:
          clearCurrentVerse ? null : currentVerse ?? this.currentVerse,
      selectedVersion: selectedVersion ?? this.selectedVersion,
      currentLevel: currentLevel ?? this.currentLevel,
      score: score ?? this.score,
      completedVerses: completedVerses ?? this.completedVerses,
      gameMode: gameMode ?? this.gameMode,
      isListening: isListening ?? this.isListening,
      userInput: userInput ?? this.userInput,
      blankedWords: blankedWords ?? this.blankedWords,
      showHint: showHint ?? this.showHint,
      showStarAnimation: showStarAnimation ?? this.showStarAnimation,
      hasCheckedAnswer: hasCheckedAnswer ?? this.hasCheckedAnswer,
      selectedChoiceIndex: clearSelectedChoiceIndex
          ? null
          : selectedChoiceIndex ?? this.selectedChoiceIndex,
      multipleChoiceOptions:
          multipleChoiceOptions ?? this.multipleChoiceOptions,
      showAnswer: showAnswer ?? this.showAnswer,
      attemptCount: attemptCount ?? this.attemptCount,
      showHintButton: showHintButton ?? this.showHintButton,
      isMeditating: isMeditating ?? this.isMeditating,
      usedMeditationOnCurrentVerse:
          usedMeditationOnCurrentVerse ?? this.usedMeditationOnCurrentVerse,
      lastPointsEarned: lastPointsEarned ?? this.lastPointsEarned,
      lastAttemptAnalysis: clearLastAttemptAnalysis
          ? null
          : (lastAttemptAnalysis ?? this.lastAttemptAnalysis),
      newlyUnlockedAchievementIds:
          newlyUnlockedAchievementIds ?? this.newlyUnlockedAchievementIds,
      gameSettings: gameSettings ?? this.gameSettings,
    );
  }
}

enum GameMode {
  fillInTheGap,
  voiceRecitation,
  referenceChallenge,
  multipleChoice,
}

class BibleGameNotifier extends Notifier<BibleGameState> {
  @override
  BibleGameState build() {
    Future.microtask(_initializeAndLoad);
    return BibleGameState();
  }

  final Random _random = Random();
  List<String> _remainingVerseReferences = <String>[];
  List<VersePackEntry> _remainingCustomEntries = <VersePackEntry>[];

  /// Holds an independent active verse per game mode so switching between
  /// Voice, Fill Gaps, and #Ref never reveals another mode's verse or reference.
  final Map<GameMode, BibleVerse> _modeVerses = <GameMode, BibleVerse>{};

  /// Incremented every time a new verse is loaded so pending delayed callbacks
  /// from a previous verse can detect that they are now stale and bail.
  int _verseGeneration = 0;

  Set<String> _otherModeReferences(GameMode activeMode) {
    return _modeVerses.entries
        .where((entry) => entry.key != activeMode)
        .map((entry) => entry.value.reference)
        .toSet();
  }

  Future<void> _initializeAndLoad() async {
    final gen = _verseGeneration;
    await BibleGamePreferencesService.instance.ensureLoaded();
    if (!ref.mounted || gen != _verseGeneration) return;
    state = state.copyWith(
      gameSettings: BibleGamePreferencesService.instance.settings,
    );
    await loadNewVerse();
  }

  /// Called after any change in Game Settings (Meditation, Difficulty, Pack, Bundles).
  Future<void> reloadFromSettings() async {
    final latestSettings = BibleGamePreferencesService.instance.settings;
    final prevSettings = state.gameSettings;
    final sourceChanged =
        prevSettings.activeSource != latestSettings.activeSource ||
            prevSettings.selectedBundleId != latestSettings.selectedBundleId;
    final meditationTurnedOn =
        !prevSettings.meditationEnabled && latestSettings.meditationEnabled;
    final difficultyChanged =
        prevSettings.fillGapHiddenPercent != latestSettings.fillGapHiddenPercent;

    _remainingCustomEntries = <VersePackEntry>[];
    state = state.copyWith(
      gameSettings: latestSettings,
      isMeditating: latestSettings.meditationEnabled
          ? (meditationTurnedOn ? true : state.isMeditating)
          : false,
    );

    if (sourceChanged) {
      _modeVerses.clear();
      await loadNewVerse();
    } else if (difficultyChanged && state.currentVerse != null) {
      final textForVersion = _verseText(state.currentVerse!);
      state = state.copyWith(
        blankedWords: _generateBlankedWords(textForVersion),
        userInput: '',
        showHint: false,
        hasCheckedAnswer: false,
        showAnswer: false,
        attemptCount: 0,
        showHintButton: false,
        clearLastAttemptAnalysis: true,
      );
    }
  }

  /// Jump directly to practicing a specific passage from My Verse Pack.
  Future<void> practiceSpecificPassage(VersePackEntry entry) async {
    final gen = ++_verseGeneration;
    state = state.copyWith(
      clearCurrentVerse: true,
      clearSelectedChoiceIndex: true,
      clearLastAttemptAnalysis: true,
    );
    final resolved = await BibleGamePreferencesService.instance
        .resolveEntryToBibleVerse(entry, preferredVersion: state.selectedVersion);
    if (!ref.mounted || gen != _verseGeneration) return;
    if (resolved == null) {
      await loadNewVerse();
      return;
    }
    // Ensure no other mode holds this exact verse so switching modes can't spy.
    _modeVerses.removeWhere(
      (mode, verse) =>
          mode != state.gameMode && verse.reference == resolved.reference,
    );
    _applyLoadedVerse(resolved);
  }

  void completeMeditation() {
    if (!state.isMeditating) return;
    state = state.copyWith(
      isMeditating: false,
      usedMeditationOnCurrentVerse: true,
    );
  }

  void clearNewlyUnlockedAchievements() {
    if (state.newlyUnlockedAchievementIds.isEmpty) return;
    state = state.copyWith(newlyUnlockedAchievementIds: const []);
  }

  /// Returns the verse text for the currently selected version, falling back
  /// to the first available translation if the requested one is missing.
  String _verseText(BibleVerse verse) =>
      verse.text[state.selectedVersion] ?? verse.text.values.first;

  void _rebuildVersePool({Set<String> avoidReferences = const {}}) {
    final allReferences = BibleSource.instance.nonGenealogyCorpus
        .map((verse) => verse.reference)
        .toList();
    final filtered = allReferences
        .where((reference) => !avoidReferences.contains(reference))
        .toList();
    final references =
        filtered.isNotEmpty ? filtered : List<String>.from(allReferences);
    references.shuffle(_random);
    _remainingVerseReferences = references;
  }

  void _rebuildCustomPool({Set<String> avoidReferences = const {}}) {
    final entries =
        BibleGamePreferencesService.instance.getActiveCustomEntries();
    final filtered = entries
        .where((e) => !avoidReferences.contains(e.reference))
        .toList();
    final pool =
        filtered.isNotEmpty ? filtered : List<VersePackEntry>.from(entries);
    pool.shuffle(_random);
    _remainingCustomEntries = pool;
  }

  void _applyLoadedVerse(
    BibleVerse verse, {
    GameMode? gameMode,
    bool? isMeditating,
  }) {
    final effectiveMode = gameMode ?? state.gameMode;
    _modeVerses[effectiveMode] = verse;

    final textForVersion = _verseText(verse);
    final blankedWords = _generateBlankedWords(textForVersion);
    final multipleChoiceOptions =
        _generateMultipleChoiceOptions(verse, state.selectedVersion);
    final shouldMeditate =
        isMeditating ?? state.gameSettings.meditationEnabled;

    state = state.copyWith(
      gameMode: effectiveMode,
      currentVerse: verse,
      blankedWords: blankedWords,
      multipleChoiceOptions: multipleChoiceOptions,
      userInput: '',
      isListening: false,
      showStarAnimation: false,
      showHint: false,
      hasCheckedAnswer: false,
      clearSelectedChoiceIndex: true,
      clearLastAttemptAnalysis: true,
      showAnswer: false,
      attemptCount: 0,
      showHintButton: false,
      isMeditating: shouldMeditate,
      usedMeditationOnCurrentVerse: false,
    );
  }

  Future<void> loadNewVerse() async {
    // Invalidate any in-flight delayed callbacks tied to the previous verse.
    final gen = ++_verseGeneration;

    final activeMode = state.gameMode;
    final previousReference = state.currentVerse?.reference;
    final otherModeRefs = _otherModeReferences(activeMode);
    final avoidRefs = <String>{
      if (previousReference != null) previousReference,
      ...otherModeRefs,
    };

    // Show loading state implicitly by clearing out the current verse briefly
    state = state.copyWith(
      clearCurrentVerse: true,
      showStarAnimation: false,
      clearSelectedChoiceIndex: true,
      clearLastAttemptAnalysis: true,
    );

    BibleVerse? verse;

    // 1. Custom Verse Pack or Active Topical Bundles (100% offline SQLite)
    if (state.gameSettings.activeSource != GameVerseSource.defaultPool) {
      if (_remainingCustomEntries
          .every((entry) => avoidRefs.contains(entry.reference))) {
        _rebuildCustomPool(avoidReferences: avoidRefs);
      }
      if (_remainingCustomEntries.isEmpty) {
        _rebuildCustomPool(avoidReferences: otherModeRefs);
      }
      while (_remainingCustomEntries.isNotEmpty && verse == null) {
        final preferredIdx = _remainingCustomEntries
            .indexWhere((entry) => !avoidRefs.contains(entry.reference));
        final fallbackIdx = preferredIdx != -1
            ? preferredIdx
            : _remainingCustomEntries
                .indexWhere((entry) => !otherModeRefs.contains(entry.reference));
        final pickIdx = fallbackIdx != -1 ? fallbackIdx : 0;
        final nextEntry = _remainingCustomEntries.removeAt(pickIdx);
        verse = await BibleGamePreferencesService.instance
            .resolveEntryToBibleVerse(
          nextEntry,
          preferredVersion: state.selectedVersion,
        );
      }
      if (!ref.mounted || gen != _verseGeneration) return;
    }

    // 2. Default ALIVE Corpus (or resilient fallback if custom pool was empty)
    if (verse == null) {
      if (_remainingVerseReferences.every((ref) => avoidRefs.contains(ref))) {
        _rebuildVersePool(avoidReferences: avoidRefs);
      }
      if (_remainingVerseReferences.isEmpty) {
        _rebuildVersePool(avoidReferences: otherModeRefs);
      }
      if (_remainingVerseReferences.isEmpty) {
        _rebuildVersePool();
      }

      String? nextReference;
      if (_remainingVerseReferences.isNotEmpty) {
        final preferredIdx = _remainingVerseReferences
            .indexWhere((ref) => !avoidRefs.contains(ref));
        final fallbackIdx = preferredIdx != -1
            ? preferredIdx
            : _remainingVerseReferences
                .indexWhere((ref) => !otherModeRefs.contains(ref));
        final pickIdx = fallbackIdx != -1 ? fallbackIdx : 0;
        nextReference = _remainingVerseReferences.removeAt(pickIdx);
      }
      verse = nextReference != null
          ? BibleSource.instance.findByReference(nextReference)
          : BibleSource.instance.randomVerse(excludeGenealogy: true);
    }

    if (verse == null || !ref.mounted || gen != _verseGeneration) return;
    _applyLoadedVerse(verse, gameMode: activeMode);
  }

  List<int> _generateBlankedWords(String text) {
    final words =
        text.split(RegExp(r'\s+')).where((word) => word.isNotEmpty).toList();
    if (words.isEmpty) return const [];

    final hiddenPct = state.gameSettings.fillGapHiddenPercent.clamp(15, 100);
    if (hiddenPct >= 100) {
      return List<int>.generate(words.length, (i) => i);
    }

    final targetBlanks =
        max(1, min((words.length * (hiddenPct / 100.0)).ceil(), words.length));

    final primaryCandidates = words
        .asMap()
        .entries
        .where((entry) => _normalizeText(entry.value).length > 2)
        .map((entry) => entry.key)
        .toList()
      ..shuffle(_random);

    final shortCandidates = words
        .asMap()
        .entries
        .where((entry) => _normalizeText(entry.value).length <= 2)
        .map((entry) => entry.key)
        .toList()
      ..shuffle(_random);

    final orderedPool = [...primaryCandidates, ...shortCandidates];
    final blankedIndices = orderedPool.take(targetBlanks).toList()..sort();
    return blankedIndices;
  }

  List<String> _generateMultipleChoiceOptions(
    BibleVerse verse,
    String selectedVersion,
  ) {
    final correctAnswer =
        verse.text[selectedVersion] ?? verse.text.values.first;
    final normalizedCorrect = _normalizeText(correctAnswer);

    final wrongAnswers = BibleSource.instance.nonGenealogyCorpus
        .where((candidate) => candidate.reference != verse.reference)
        .map((candidate) =>
            candidate.text[selectedVersion] ?? candidate.text.values.first)
        .where((answer) => _normalizeText(answer) != normalizedCorrect)
        .toList()
      ..shuffle(_random);

    final options = <String>[correctAnswer];
    for (final answer in wrongAnswers) {
      if (options.length == 4) break;
      if (!options.contains(answer)) {
        options.add(answer);
      }
    }

    options.shuffle(_random);
    return options;
  }

  void setGameMode(GameMode mode) {
    if (mode == state.gameMode) return;

    // Preserve the current mode's active verse so switching modes never leaks
    // it into another mode, and returning restores this mode's own passage.
    if (state.currentVerse != null) {
      _modeVerses[state.gameMode] = state.currentVerse!;
    }
    _verseGeneration++;

    final cachedVerse = _modeVerses[mode];
    final otherRefs = _otherModeReferences(mode);
    if (cachedVerse != null && !otherRefs.contains(cachedVerse.reference)) {
      _applyLoadedVerse(cachedVerse, gameMode: mode, isMeditating: false);
      return;
    }

    state = state.copyWith(
      gameMode: mode,
      isListening: false,
      showStarAnimation: false,
      attemptCount: 0,
      showHintButton: false,
      hasCheckedAnswer: false,
      showHint: false,
      showAnswer: false,
      userInput: '',
      clearSelectedChoiceIndex: true,
      clearLastAttemptAnalysis: true,
    );
    unawaited(loadNewVerse());
  }

  void deductPoints(int points) {
    final newScore = max(0, state.score - points);
    state = state.copyWith(score: newScore);
  }

  void flipCardWithDeduction() {
    if (state.hasCheckedAnswer) return;
    deductPoints(2);
    state = state.copyWith(hasCheckedAnswer: true, showAnswer: true);
  }

  void revealReferenceWithDeduction() {
    deductPoints(2);
    state = state.copyWith(hasCheckedAnswer: true, showAnswer: true);
  }

  void submitReferenceResult({
    required bool isCorrect,
    required VerseAnalysisResult analysis,
  }) {
    if (state.currentVerse == null) return;
    if (isCorrect) {
      const pointsDelta = 10;
      final newScore = state.score + pointsDelta;
      final newCompleted = [
        ...state.completedVerses,
        state.currentVerse!.reference,
      ];
      final newLevel = 1 + (newCompleted.length ~/ 5);
      final verseRef = state.currentVerse!.reference;
      final usedMeditation = state.usedMeditationOnCurrentVerse;

      unawaited(UserStatisticsService.instance.recordQuizCompleted(
        'bible_game_${state.gameMode.name}_$verseRef',
        newScore,
        newCompleted.length,
      ));

      final generation = _verseGeneration;
      unawaited(
        BibleGamePreferencesService.instance
            .recordVerseCompletion(
          reference: verseRef,
          isVoiceMode: false,
          usedMeditation: usedMeditation,
          accuracyPercent: analysis.accuracyPercent,
          currentScore: newScore,
        )
            .then((unlocked) {
          if (unlocked.isNotEmpty &&
              ref.mounted &&
              generation == _verseGeneration) {
            state = state.copyWith(newlyUnlockedAchievementIds: unlocked);
          }
        }),
      );

      state = state.copyWith(
        score: newScore,
        currentLevel: newLevel,
        lastPointsEarned: pointsDelta,
        lastAttemptAnalysis: analysis,
        completedVerses: newCompleted,
        showStarAnimation: true,
        hasCheckedAnswer: true,
        attemptCount: 0,
        showHintButton: false,
      );

      Future.delayed(const Duration(milliseconds: 1120), () {
        if (generation != _verseGeneration || !ref.mounted) return;
        state = state.copyWith(showStarAnimation: false, userInput: '');
        loadNewVerse();
      });
    } else {
      final attempts = min(3, state.attemptCount + 1);
      state = state.copyWith(
        attemptCount: attempts,
        lastAttemptAnalysis: analysis,
        showHintButton: attempts >= 3,
      );
    }
  }

  void flipCardBack() {
    state = state.copyWith(hasCheckedAnswer: false, showAnswer: false);
  }

  void restartGame() {
    _verseGeneration++;
    _modeVerses.clear();
    state = BibleGameState(
      selectedVersion: state.selectedVersion,
      gameMode: state.gameMode,
      score: 0,
      gameSettings: state.gameSettings,
    );
    loadNewVerse();
  }

  void setListening(bool listening) {
    state = state.copyWith(isListening: listening);
  }

  void updateUserInput(String input) {
    state = state.copyWith(userInput: input);
  }

  void showHint() {
    state = state.copyWith(showHint: true);
  }

  void checkAnswer() {
    if (state.currentVerse == null) return;
    // Prevent duplicate scoring once the current verse has already been passed.
    if (state.hasCheckedAnswer && !state.showHintButton) return;

    final correctText = _verseText(state.currentVerse!);
    final isVoice = state.gameMode == GameMode.voiceRecitation;
    final analysis = VerseDiffAnalyzer.analyze(
      userText: state.userInput,
      targetText: correctText,
      fuzzyVoice: isVoice,
    );
    final isCorrect = state.gameMode == GameMode.fillInTheGap
        ? _areFillInGapWordsCorrect(state.userInput, correctText)
        : _isAnswerCorrect(state.userInput, correctText);

    if (isCorrect) {
      final pointsDelta = state.showHint ? 5 : 10;
      final newScore = state.score + pointsDelta;
      final newCompleted = [
        ...state.completedVerses,
        state.currentVerse!.reference
      ];
      final newLevel = 1 + (newCompleted.length ~/ 5);
      final verseRef = state.currentVerse!.reference;
      final usedMeditation = state.usedMeditationOnCurrentVerse;

      // Keep achievements and user statistics in sync with game progress
      unawaited(UserStatisticsService.instance.recordQuizCompleted(
        'bible_game_${state.gameMode.name}_$verseRef',
        newScore,
        newCompleted.length,
      ));

      // Offline-first mastery + achievement persistence & background cloud sync
      unawaited(
        BibleGamePreferencesService.instance
            .recordVerseCompletion(
          reference: verseRef,
          isVoiceMode: isVoice,
          usedMeditation: usedMeditation,
          accuracyPercent: analysis.accuracyPercent,
          currentScore: newScore,
        )
            .then((unlocked) {
          if (unlocked.isNotEmpty && ref.mounted) {
            state = state.copyWith(newlyUnlockedAchievementIds: unlocked);
          }
        }),
      );

      // Show star animation & flying-star burst for correct answer
      state = state.copyWith(
        score: newScore,
        currentLevel: newLevel,
        lastPointsEarned: pointsDelta,
        lastAttemptAnalysis: analysis,
        completedVerses: newCompleted,
        showStarAnimation: true,
        hasCheckedAnswer: true,
        attemptCount: 0,
        showHintButton: false,
      );

      // Hide the temporary star burst after a brief celebration, but keep
      // VerseAnalysisCard visible so the player can review accuracy/errors
      // and tap Continue themselves to move to the next verse.
      final generation = _verseGeneration;
      Future.delayed(const Duration(milliseconds: 1120), () {
        if (generation != _verseGeneration || !ref.mounted) return;
        state = state.copyWith(showStarAnimation: false);
      });
    } else {
      final attempts = min(3, state.attemptCount + 1);
      final autoShowHint = attempts >= 3 && !isVoice;

      state = state.copyWith(
        showAnswer: autoShowHint,
        hasCheckedAnswer: autoShowHint,
        lastAttemptAnalysis: analysis,
        // Offer the hint (so the Submit button surfaces the 2-pt deduction
        // popup on its next press) WITHOUT auto-revealing the blanks yet.
        // `showHint` only becomes true when the player confirms the popup,
        // which is what actually fills the blanks and arms the advance timer.
        showHint: false,
        attemptCount: attempts,
        showHintButton: attempts >= 3 && !isVoice,
      );
      if (isVoice) {
        // Keep transcript visible so users can compare and retry.
        return;
      }
      state = state.copyWith(userInput: '');
    }
  }

  void checkPartialMatch(String input) {
    if (state.currentVerse == null ||
        state.gameMode != GameMode.voiceRecitation) {
      return;
    }

    final correctText = _verseText(state.currentVerse!);

    // We only auto-verify if the user actually matched it perfectly
    if (_isAnswerCorrect(input, correctText)) {
      checkAnswer();
    }
  }

  bool _areFillInGapWordsCorrect(String userAnswer, String correctAnswer) {
    if (userAnswer.contains('__blank__')) {
      return false;
    }
    // Fill in the gap requires exact word-for-word spelling of that Bible version
    return _normalizeText(userAnswer) == _normalizeText(correctAnswer);
  }

  void hideStarAnimation() {
    state = state.copyWith(showStarAnimation: false);
  }

  void showVoiceHint() {
    state = state.copyWith(
      showHint: true,
      hasCheckedAnswer: true,
      showHintButton: true,
    );
  }

  void resetVoicePrompt() {
    state = state.copyWith(showHint: false, hasCheckedAnswer: false);
  }

  bool _isAnswerCorrect(String userAnswer, String correctAnswer) {
    final normalizedUser = _normalizeText(userAnswer);
    final normalizedCorrect = _normalizeText(correctAnswer);
    // Exact match
    if (normalizedUser == normalizedCorrect) return true;
    if (state.gameMode == GameMode.fillInTheGap) {
      return false;
    }
    // For voice recitation: sequential match with phonetic & speech resilience
    final similarity = calculateVoiceRecitationSimilarity(userAnswer, correctAnswer);
    return similarity >= 78;
  }

  String _normalizeText(String text) {
    return text
        .toLowerCase()
        .replaceAll(RegExp(r'[^\w\s]'), '') // Remove punctuation
        .replaceAll(RegExp(r'\s+'), ' ') // Normalize whitespace
        .trim();
  }

  void nextVerse() {
    loadNewVerse();
  }

  void changeVersion(String version) {
    if (state.gameSettings.activeSource != GameVerseSource.defaultPool) {
      _modeVerses.removeWhere((mode, _) => mode != state.gameMode);
    }
    if (state.currentVerse != null) {
      final current = state.currentVerse!;
      final newVersionText = current.text[version] ?? current.text.values.first;
      final blankedWords = _generateBlankedWords(newVersionText);
      final multipleChoiceOptions =
          _generateMultipleChoiceOptions(current, version);
      state = state.copyWith(
        selectedVersion: version,
        blankedWords: blankedWords,
        multipleChoiceOptions: multipleChoiceOptions,
        userInput: '',
        showHint: false,
        hasCheckedAnswer: false,
        clearSelectedChoiceIndex: true,
        clearLastAttemptAnalysis: true,
        showAnswer: false,
        attemptCount: 0,
        showHintButton: false,
      );
    } else {
      state = state.copyWith(selectedVersion: version);
      loadNewVerse();
    }
  }

  void selectChoice(int index) {
    state = state.copyWith(selectedChoiceIndex: index);
  }

  void checkMultipleChoiceAnswer() {
    final selectedIndex = state.selectedChoiceIndex;
    if (selectedIndex == null ||
        selectedIndex < 0 ||
        selectedIndex >= state.multipleChoiceOptions.length ||
        state.currentVerse == null) {
      return;
    }

    final correctAnswer = _verseText(state.currentVerse!);
    final selectedAnswer = state.multipleChoiceOptions[selectedIndex];
    final isCorrect =
        _normalizeText(selectedAnswer) == _normalizeText(correctAnswer);

    if (isCorrect) {
      final newCompleted = [
        ...state.completedVerses,
        state.currentVerse!.reference
      ];
      state = state.copyWith(
        score: state.score + 10,
        completedVerses: newCompleted,
        showStarAnimation: true,
        showAnswer: true,
      );

      // Show star animation and move to next verse after delay
      final generation = _verseGeneration;
      Future.delayed(const Duration(milliseconds: 1050), () {
        // Skip if the verse changed or the notifier was disposed meanwhile.
        if (generation != _verseGeneration || !ref.mounted) return;
        loadNewVerse();
      });
    } else {
      state = state.copyWith(showAnswer: true);
    }
  }
}

/// Clean and deduplicate voice transcript tokens from Speech-to-Text.
/// Fixes run-together words (e.g. "JesusJesusJesus"), consecutive repeated words,
/// and repeated phrases without UI glitches.
///
/// [maxWords] caps the result to the length of the verse being recited. A child
/// is repeating one verse, so anything past that length is the recogniser
/// looping -- the earlier steps only removed *adjacent* and *exact back-to-back*
/// repeats, so "the the word the the word" or a recogniser that replays the
/// tail survived them. Truncating to the target length removes any remaining
/// repetition without discarding a genuine word.
String _cleanVoiceTranscript(String text, {int? maxWords}) {
  if (text.trim().isEmpty) return '';

  // 1. Separate run-together capitalized words, e.g. "JesusJesusJesus" -> "Jesus Jesus Jesus"
  String cleaned = text.replaceAllMapped(
    RegExp(r'([a-z])([A-Z])'),
    (m) => '${m.group(1)} ${m.group(2)}',
  );

  // 2. Remove consecutive duplicate words (e.g. "Jesus Jesus Jesus loves me" -> "Jesus loves me")
  final rawWords = cleaned.split(RegExp(r'\s+'));
  final dedupedWords = <String>[];
  for (final word in rawWords) {
    if (word.isEmpty) continue;
    if (dedupedWords.isEmpty ||
        dedupedWords.last.toLowerCase() != word.toLowerCase()) {
      dedupedWords.add(word);
    }
  }
  cleaned = dedupedWords.join(' ');

  // 3. Remove repeated multi-word phrases (e.g. "for God so loved the world for God so loved the world")
  // Checks phrases from length 1 up to tokens.length ~/ 2, collapsing repeats immediately
  final tokens = List<String>.from(dedupedWords);
  bool phraseFound = true;
  while (phraseFound && tokens.length >= 2) {
    phraseFound = false;
    for (int phraseLen = tokens.length ~/ 2; phraseLen >= 1; phraseLen--) {
      for (int i = 0; i <= tokens.length - 2 * phraseLen; i++) {
        final phrase1 =
            tokens.sublist(i, i + phraseLen).join(' ').toLowerCase();
        final phrase2 = tokens
            .sublist(i + phraseLen, i + 2 * phraseLen)
            .join(' ')
            .toLowerCase();
        if (phrase1 == phrase2) {
          tokens.removeRange(i + phraseLen, i + 2 * phraseLen);
          cleaned = tokens.join(' ');
          phraseFound = true;
          break;
        }
      }
      if (phraseFound) break;
    }
  }

  // 4. Cap to reasonable verse length without cutting off legitimate expanded tokens.
  if (maxWords != null && maxWords > 0) {
    final cap = (maxWords * 1.5).ceil() + 4;
    if (tokens.length > cap) {
      return tokens.take(cap).join(' ').trim();
    }
  }

  return tokens.join(' ').trim();
}

/// Levenshtein edit distance between two strings.
int _levenshteinDistance(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  final dp =
      List.generate(a.length + 1, (i) => List.filled(b.length + 1, 0));
  for (int i = 0; i <= a.length; i++) {
    dp[i][0] = i;
  }
  for (int j = 0; j <= b.length; j++) {
    dp[0][j] = j;
  }
  for (int i = 1; i <= a.length; i++) {
    for (int j = 1; j <= b.length; j++) {
      dp[i][j] = a[i - 1] == b[j - 1]
          ? dp[i - 1][j - 1]
          : 1 +
              [dp[i - 1][j], dp[i][j - 1], dp[i - 1][j - 1]]
                  .reduce((x, y) => x < y ? x : y);
    }
  }
  return dp[a.length][b.length];
}

const Map<String, String> _biblicalWordEquivalences = {
  // Digits <-> spoken numbers only (STT often emits digits for spoken numbers).
  // Each Bible version (KJV, NKJV, NIV) is evaluated strictly against its own
  // exact wording — no cross-version KJV-to-modern substitutions.
  '1': 'one',
  '2': 'two',
  '3': 'three',
  '4': 'four',
  '5': 'five',
  '6': 'six',
  '7': 'seven',
  '8': 'eight',
  '9': 'nine',
  '10': 'ten',
  '11': 'eleven',
  '12': 'twelve',
  '13': 'thirteen',
  '14': 'fourteen',
  '15': 'fifteen',
  '16': 'sixteen',
  '17': 'seventeen',
  '18': 'eighteen',
  '19': 'nineteen',
  '20': 'twenty',
  '30': 'thirty',
  '40': 'forty',
  '50': 'fifty',
  '70': 'seventy',
  '100': 'hundred',
  '1000': 'thousand',
};

/// Normalizes text for recitation comparison: joins apostrophes cleanly ("God's" -> "gods"),
/// converts numerals to words, aligns common KJV/modern forms, and strips punctuation.
String _normalizeBiblicalVoiceText(String text) {
  if (text.trim().isEmpty) return '';
  final cleaned = text
      .toLowerCase()
      .replaceAll(RegExp(r"['’]"), '')
      .replaceAll(RegExp(r'[^\w\s]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (cleaned.isEmpty) return '';
  return cleaned
      .split(' ')
      .map((w) => _biblicalWordEquivalences[w] ?? w)
      .join(' ');
}

/// Checks whether a spoken word matches the target word in the selected Bible version.
/// Allows for minor acoustic STT inflection differences (e.g. singular/plural or tense suffixes).
bool _areWordsFuzzyEqual(String cWord, String uWord) {
  if (cWord == uWord) return true;
  if (cWord.isEmpty || uWord.isEmpty) return false;

  // Prefix / stem match for longer words (e.g. STT drops "-ed" or "-ing": "commanded" vs "command")
  if (cWord.length >= 5 && uWord.length >= 5) {
    if (cWord.startsWith(uWord) || uWord.startsWith(cWord)) return true;
  }

  // Strict Levenshtein tolerance only for minor microphone acoustic typos
  if (cWord.length <= 4) {
    return cWord == uWord; // Short words must match exactly
  } else {
    return _levenshteinDistance(cWord, uWord) <= 1; // At most 1 character acoustic variance
  }
}

/// Dynamic programming Longest Common Subsequence of matching words.
int _computeFuzzyLcs(List<String> correctWords, List<String> userWords) {
  final m = correctWords.length;
  final n = userWords.length;
  if (m == 0 || n == 0) return 0;

  final dp = List.generate(m + 1, (_) => List.filled(n + 1, 0));
  for (int i = 1; i <= m; i++) {
    final c = correctWords[i - 1];
    for (int j = 1; j <= n; j++) {
      final u = userWords[j - 1];
      if (_areWordsFuzzyEqual(c, u)) {
        dp[i][j] = dp[i - 1][j - 1] + 1;
      } else {
        dp[i][j] = dp[i - 1][j] > dp[i][j - 1] ? dp[i - 1][j] : dp[i][j - 1];
      }
    }
  }
  return dp[m][n];
}

/// Computes similarity 0-100% of user recitation against the target verse.
int calculateVoiceRecitationSimilarity(String userText, String correctText) {
  final normUser = _normalizeBiblicalVoiceText(userText);
  final normCorrect = _normalizeBiblicalVoiceText(correctText);

  final correctWords =
      normCorrect.split(' ').where((w) => w.isNotEmpty).toList();
  final userWords = normUser.split(' ').where((w) => w.isNotEmpty).toList();

  if (correctWords.isEmpty || userWords.isEmpty) return 0;

  final lcsMatches = _computeFuzzyLcs(correctWords, userWords);

  // Token overlap count as a fallback / safety check
  int overlapCount = 0;
  final remainingCorrect = List<String>.from(correctWords);
  for (final uWord in userWords) {
    final matchIndex =
        remainingCorrect.indexWhere((c) => _areWordsFuzzyEqual(c, uWord));
    if (matchIndex != -1) {
      overlapCount++;
      remainingCorrect.removeAt(matchIndex);
    }
  }

  final effectiveMatches = max(lcsMatches, (overlapCount * 0.95).round());
  final similarity = ((effectiveMatches / correctWords.length) * 100).round();
  return similarity.clamp(0, 100);
}

class BibleGameScreen extends ConsumerStatefulWidget {
  const BibleGameScreen({super.key});

  @override
  ConsumerState<BibleGameScreen> createState() => _BibleGameScreenState();
}

class _BibleGameScreenState extends ConsumerState<BibleGameScreen>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  late stt.SpeechToText _speech;
  late FlutterTts _tts;
  late AnimationController _pulseController;
  late AnimationController _flipController;
  late Animation<double> _flipAnimation;
  final TextEditingController _textController = TextEditingController();
  final Map<int, TextEditingController> _blankControllers = {};
  final Map<int, FocusNode> _blankFocusNodes = {};
  /// Per-blank locked evaluation during the current Fill-in-the-Gap attempt:
  /// `true` = exact match (green & locked), `false` = wrong (red & locked
  /// until the user finishes the current attempt and submits).
  final Map<int, bool> _blankLockedResults = {};
  String _blankControllerKey = '';
  String _bufferedTranscript = '';
  bool _isProcessingVoiceFinal = false;
  bool _speechEnabled = false;
  bool _speechReady = false;
  bool _ttsReady = false;
  double _voiceLevel = 0.0;
  bool _isGameOverShowing = false;
  bool _isSettingsOpen = false;
  final GlobalKey _scorePillKey = GlobalKey();

  /// The best available STT locale resolved at init (en-GB → en-US → en-NG).
  /// `en-GB` and `en-US` typically use Android's fast on-device neural packs,
  /// avoiding cloud-only cutoffs while handling Nigerian English accents well.
  String _resolvedSttLocale = 'en-GB';

  /// Ordered locale fallback chain: British English → US English → Nigerian English.
  static const _localeFallbackChain = [
    'en-GB',
    'en_GB',
    'en-US',
    'en_US',
    'en-NG',
    'en_NG',
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);

    _flipController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    _flipAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _flipController,
        curve: Curves.easeInOutBack,
      ),
    );

    _initializeSpeech();
    _initializeTts();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(bibleGameProvider.notifier).setListening(false);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Only react to full backgrounding (`paused`), NOT `inactive` (which fires
    // during system microphone permission dialogs and notification shades).
    if (state == AppLifecycleState.paused) {
      if (_speechReady) {
        _speech.cancel().catchError((_) {});
      }
      if (mounted) {
        ref.read(bibleGameProvider.notifier).setListening(false);
        ref.read(bibleGameProvider.notifier).loadNewVerse();
      }
    }
  }

  void _checkGameOver() {
    final gameState = ref.read(bibleGameProvider);
    if (_isGameOverShowing || !mounted) return;
    if (gameState.score <= 0 &&
        (gameState.attemptCount > 0 || gameState.completedVerses.isNotEmpty)) {
      _isGameOverShowing = true;
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) {
          final cs = Theme.of(ctx).colorScheme;
          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            titlePadding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
            title: Row(
              children: [
                const Icon(Icons.warning_amber_rounded,
                    color: Colors.orange, size: 26),
                const SizedBox(width: 8),
                Expanded(child: Text(context.l10n.game_over)),
              ],
            ),
            content: const Text(
              'Your score reached 0 points! Would you like to restart the challenge?',
            ),
            actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            actions: [
              SizedBox(
                width: double.maxFinite,
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: cs.onSurface,
                          side: BorderSide(color: cs.outlineVariant),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () {
                          _isGameOverShowing = false;
                          Navigator.of(ctx).pop();
                          ref.read(bibleGameProvider.notifier).restartGame();
                        },
                        child: Text(context.l10n.restart_game),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ).then((_) => _isGameOverShowing = false);
    }
  }

  Future<void> _confirmRevealReference(BuildContext context) async {
    final currentScore = ref.read(bibleGameProvider).score;
    if (currentScore < 2) {
      if (currentScore <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No score yet — here’s a new verse to try!'),
          ),
        );
        ref.read(bibleGameProvider.notifier).loadNewVerse();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('You need at least 2 points to reveal this reference.'),
          ),
        );
      }
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          titlePadding: const EdgeInsets.fromLTRB(20, 14, 10, 8),
          title: Row(
            children: [
              const Expanded(child: Text('Reveal Reference?')),
              IconButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                icon: const Icon(Icons.close_rounded),
                tooltip: 'Close',
              ),
            ],
          ),
          content: const Text(
            'Revealing the reference & analysis will deduct 2 points from your score.',
          ),
          actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          actions: [
            SizedBox(
              width: double.maxFinite,
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: cs.onSurface,
                        side: BorderSide(color: cs.outlineVariant),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: const Text('Reveal (-2 pts)'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );

    if (confirmed == true && mounted) {
      ref.read(bibleGameProvider.notifier).revealReferenceWithDeduction();
      if (ref.read(bibleGameProvider).score <= 0) {
        _checkGameOver();
      }
    }
  }

  Future<void> _confirmFlipCard(BuildContext context) async {
    final currentScore = ref.read(bibleGameProvider).score;
    if (currentScore <= 0) {
      final gs = ref.read(bibleGameProvider);
      if (gs.completedVerses.isEmpty && gs.attemptCount == 0) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('No score yet — here’s a new verse to try!'),
            ),
          );
          ref.read(bibleGameProvider.notifier).loadNewVerse();
        }
      } else {
        _checkGameOver();
      }
      return;
    }
    if (currentScore < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('You need at least 2 points to reveal this verse.')),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          titlePadding: const EdgeInsets.fromLTRB(20, 14, 10, 8),
          title: Row(
            children: [
              const Expanded(child: Text('Flip Card?')),
              IconButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                icon: const Icon(Icons.close_rounded),
                tooltip: 'Close',
              ),
            ],
          ),
          content: const Text(
            'Flipping this card to reveal the verse & word analysis will deduct 2 points from your score.',
          ),
          actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          actions: [
            SizedBox(
              width: double.maxFinite,
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: cs.onSurface,
                        side: BorderSide(color: cs.outlineVariant),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: const Text('Flip (-2 pts)'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );

    if (confirmed == true && mounted) {
      _flipController.forward();
      ref.read(bibleGameProvider.notifier).flipCardWithDeduction();
      final updatedScore = ref.read(bibleGameProvider).score;
      if (updatedScore <= 0) {
        _checkGameOver();
      }
    }
  }

  void _onNextAfterAutofill() {
    ref.read(bibleGameProvider.notifier).loadNewVerse();
  }

  void _switchGameMode(GameMode mode) {
    final current = ref.read(bibleGameProvider);
    if (current.gameMode == mode) return;
    if (current.isListening && _speechReady) {
      _speech.cancel().catchError((_) {});
      _bufferedTranscript = '';
      _isProcessingVoiceFinal = false;
      if (mounted) {
        setState(() => _voiceLevel = 0.0);
      }
      ref.read(bibleGameProvider.notifier).setListening(false);
    }
    if (_ttsReady) {
      _tts.stop();
    }
    if (_flipController.value > 0.0) {
      _flipController.reset();
    }
    ref.read(bibleGameProvider.notifier).setGameMode(mode);
  }

  Future<void> _confirmFillGapsHint(
      BuildContext context, BibleGameState gameState) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          titlePadding: const EdgeInsets.fromLTRB(20, 14, 10, 8),
          title: Row(
            children: [
              const Expanded(child: Text('Use Hint?')),
              IconButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                icon: const Icon(Icons.close_rounded),
                tooltip: 'Close',
              ),
            ],
          ),
          content: const Text(
            'Using a hint will deduct 2 points, auto-fill the missing words, and show your verse analysis.',
          ),
          actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          actions: [
            SizedBox(
              width: double.maxFinite,
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: cs.onSurface,
                        side: BorderSide(color: cs.outlineVariant),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: const Text('Auto-Fill (-2 pts)'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );

    if (confirmed == true && mounted) {
      ref.read(bibleGameProvider.notifier).deductPoints(2);
      ref.read(bibleGameProvider.notifier).showHint();
      if (gameState.currentVerse != null) {
        final text =
            gameState.currentVerse!.text[gameState.selectedVersion] ?? '';
        final words = text
            .split(RegExp(r'\s+'))
            .where((word) => word.isNotEmpty)
            .toList();
        for (final index in gameState.blankedWords) {
          if (_blankControllers.containsKey(index) && index < words.length) {
            _blankControllers[index]!.text = words[index];
            _blankLockedResults[index] = true;
          }
        }
        _updateFillInTheGapInput(gameState, words);
      }
      _checkGameOver();
      // Keep the auto-filled verse and VerseAnalysisCard on screen with no
      // timer so the player can review errors and tap Continue themselves.
    }
  }

  void _lockBlankIfTyped(int index, List<String> words) {
    if (_blankLockedResults.containsKey(index)) return;
    final ctrl = _blankControllers[index];
    if (ctrl == null || index >= words.length) return;
    final typed = ctrl.text.trim();
    if (typed.isEmpty) return;
    final isExact = _normalizeText(typed) == _normalizeText(words[index]);
    if (mounted) {
      setState(() {
        _blankLockedResults[index] = isExact;
      });
    }
  }

  void _submitFillGaps() {
    final currentGs = ref.read(bibleGameProvider);
    if (currentGs.attemptCount >= 3 && !currentGs.showHint) {
      _confirmFillGapsHint(context, currentGs);
      return;
    }

    final words = (currentGs.currentVerse?.text[currentGs.selectedVersion] ?? '')
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();

    // Ensure every blank is evaluated (green or red) before checking
    final evaluatedNow = <int, bool>{};
    for (final index in currentGs.blankedWords) {
      if (index < words.length && _blankControllers.containsKey(index)) {
        final typed = _blankControllers[index]!.text.trim();
        evaluatedNow[index] =
            typed.isNotEmpty && _normalizeText(typed) == _normalizeText(words[index]);
      }
    }
    setState(() {
      _blankLockedResults.addAll(evaluatedNow);
    });
    _updateFillInTheGapInput(currentGs, words);

    ref.read(bibleGameProvider.notifier).checkAnswer();
    final gs = ref.read(bibleGameProvider);
    if (!gs.showStarAnimation) {
      // On Attempts 1 & 2, clear ALL blanks for a clean next retry pass;
      // on Attempt 3, keep the green/red feedback visible while Hint &
      // Word-by-Word Verse Analysis (-2 pts) unlocks.
      if (gs.attemptCount < 3) {
        setState(() {
          _blankLockedResults.clear();
          for (final index in gs.blankedWords) {
            _blankControllers[index]?.clear();
          }
        });
      }
      _updateFillInTheGapInput(gs, words);

      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            gs.attemptCount < 3
                ? 'Not quite — all blanks cleared for your next retry! (Attempt ${gs.attemptCount} of 3)'
                : '3 failed attempts. Tap below to use Hint & Analysis (-2 pts).',
          ),
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  Future<bool> _initializeSpeech() async {
    try {
      _speech = stt.SpeechToText();
      _speechEnabled = await _speech.initialize(
        onError: (error) {
          debugPrint('Speech recognition error: $error');
          if (!mounted) return;
          setState(() => _voiceLevel = 0.0);
          if (ref.read(bibleGameProvider).isListening) {
            if (_bufferedTranscript.trim().isNotEmpty && !_isProcessingVoiceFinal) {
              _stopListening();
            } else {
              ref.read(bibleGameProvider.notifier).setListening(false);
            }
          }
        },
        onStatus: (status) {
          debugPrint('Speech recognition status: $status');
          if ((status == 'done' || status == 'notListening') && mounted) {
            setState(() => _voiceLevel = 0.0);
            if (ref.read(bibleGameProvider).isListening) {
              if (_bufferedTranscript.trim().isNotEmpty && !_isProcessingVoiceFinal) {
                _stopListening();
              } else {
                ref.read(bibleGameProvider.notifier).setListening(false);
              }
            }
          }
        },
        options: [
          stt.SpeechToText.webDoNotAggregate,
        ],
      );
      _speechReady = true;

      // Resolve the best available STT locale from the fallback chain
      if (_speechEnabled) {
        try {
          final locales = await _speech.locales();
          final availableIds = locales.map((l) => l.localeId).toSet();
          for (final candidate in _localeFallbackChain) {
            if (availableIds.contains(candidate)) {
              _resolvedSttLocale = candidate;
              debugPrint('STT locale resolved: $candidate');
              break;
            }
          }
          // If none of the preferred locales are available, try any 'en' locale
          if (!_localeFallbackChain.contains(_resolvedSttLocale) ||
              !availableIds.contains(_resolvedSttLocale)) {
            final fallback = availableIds.firstWhere(
              (id) => id.startsWith('en'),
              orElse: () => 'en-US',
            );
            _resolvedSttLocale = fallback;
            debugPrint('STT locale fallback to: $fallback');
          }
        } catch (e) {
          debugPrint('STT locale resolution warning: $e');
        }
      }

      if (mounted) {
        setState(() {});
      }
      return _speechEnabled;
    } catch (error) {
      debugPrint('Speech recognition initialization failed: $error');
      _speechReady = true;
      _speechEnabled = false;
      if (mounted) setState(() {});
      return false;
    }
  }

  void _initializeTts() async {
    try {
      _tts = FlutterTts();

      // Try locale fallback chain for TTS: en-NG → en-GB → en-US
      final languages = await _tts.getLanguages;
      final availableLangs =
          (languages as List?)?.map((l) => l.toString()).toSet() ?? <String>{};

      String resolvedTtsLang = 'en-US'; // ultimate fallback
      for (final candidate in _localeFallbackChain) {
        if (availableLangs.contains(candidate)) {
          resolvedTtsLang = candidate;
          break;
        }
      }
      // Also check with dash-to-underscore variants
      if (resolvedTtsLang == 'en-US' && !availableLangs.contains('en-US')) {
        final fallback = availableLangs.firstWhere(
          (l) => l.startsWith('en'),
          orElse: () => 'en-US',
        );
        resolvedTtsLang = fallback;
      }

      await _tts.setLanguage(resolvedTtsLang);
      debugPrint('TTS locale resolved: $resolvedTtsLang');

      await _tts.setSpeechRate(0.58);
      await _tts.setQueueMode(0);
      await _tts.awaitSpeakCompletion(true);
      _ttsReady = true;
    } catch (error) {
      debugPrint('TTS initialization failed: $error');
    }
  }

  void _startListening() async {
    if (!_speechReady || !_speechEnabled) {
      final ok = await _initializeSpeech();
      if (!ok || !mounted) {
        if (mounted) {
          ScaffoldMessenger.of(context).clearSnackBars();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text(
                'Microphone speech recognition is unavailable. Grant microphone permission or switch to Fill Gaps mode.',
              ),
              action: SnackBarAction(
                label: 'Fill Gaps',
                onPressed: () => _switchGameMode(GameMode.fillInTheGap),
              ),
            ),
          );
        }
        return;
      }
    }
    if (_speechEnabled && _speechReady) {
      _bufferedTranscript = '';
      _isProcessingVoiceFinal = false;
      ref.read(bibleGameProvider.notifier).resetVoicePrompt();
      ref.read(bibleGameProvider.notifier).updateUserInput('');
      ref.read(bibleGameProvider.notifier).setListening(true);
      if (_ttsReady) {
        await _tts.stop();
        if (!mounted) return;
      }
      _voiceLevel = 0.0;
      try {
        await _speech.listen(
          onResult: (result) {
            _bufferedTranscript = result.recognizedWords;
            if (mounted && result.recognizedWords.isNotEmpty) {
              ref.read(bibleGameProvider.notifier).updateUserInput(
                    _cleanVoiceTranscript(result.recognizedWords),
                  );
            }
            if (result.finalResult && !_isProcessingVoiceFinal) {
              _stopListening();
            }
          },
          onSoundLevelChange: (level) {
            if (!mounted) return;
            final normalized = ((level - 1.0) / 8.0).clamp(0.0, 1.0);
            setState(() => _voiceLevel = normalized);
          },
          // Uses best available: en-GB → en-US → en-NG
          listenOptions: stt.SpeechListenOptions(
            partialResults: true,
            cancelOnError: false,
            listenMode: stt.ListenMode.dictation,
            listenFor: const Duration(seconds: 90),
            pauseFor: const Duration(seconds: 7),
            localeId: _resolvedSttLocale,
          ),
        );
      } catch (e) {
        debugPrint('Speech listen failed: $e');
        if (mounted) {
          setState(() => _voiceLevel = 0.0);
          ref.read(bibleGameProvider.notifier).setListening(false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Could not start voice capture. Please check microphone permissions and try again.',
              ),
            ),
          );
        }
      }
    }
  }

  void _stopListening() async {
    if (_isProcessingVoiceFinal) return;
    _isProcessingVoiceFinal = true;
    if (_speechReady) {
      await _speech.stop();
      if (!mounted) {
        _isProcessingVoiceFinal = false;
        return;
      }
    }
    if (mounted) {
      setState(() => _voiceLevel = 0.0);
    }
    ref.read(bibleGameProvider.notifier).setListening(false);
    final gameState = ref.read(bibleGameProvider);
    if (gameState.gameMode == GameMode.voiceRecitation) {
      // Cap the transcript to the verse being recited, so a recogniser that
      // loops cannot hand back a longer and more repetitive answer than the
      // child actually spoke.
      final verse = gameState.currentVerse;
      final target = verse == null
          ? null
          : (verse.text[gameState.selectedVersion] ?? verse.text.values.first);
      final targetWords = target == null
          ? 0
          : _normalizeText(target)
              .split(RegExp(r'\s+'))
              .where((w) => w.isNotEmpty)
              .length;
      final cleaned = _cleanVoiceTranscript(
        _bufferedTranscript,
        maxWords: targetWords > 0 ? targetWords : null,
      );
      if (cleaned.isEmpty) {
        _isProcessingVoiceFinal = false;
        return;
      }
      ref.read(bibleGameProvider.notifier).updateUserInput(cleaned);
      _textController.value = TextEditingValue(
        text: cleaned,
        selection: TextSelection.collapsed(offset: cleaned.length),
      );
      ref.read(bibleGameProvider.notifier).checkAnswer();
      final updated = ref.read(bibleGameProvider);
      if (!updated.showStarAnimation) {
        if (!mounted) {
          return;
        }
        ScaffoldMessenger.of(context).clearSnackBars();
        if (updated.attemptCount < 3) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Incorrect recitation. Try again! (Attempt ${updated.attemptCount} of 3)',
              ),
              duration: const Duration(seconds: 2),
            ),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                '3 failed attempts. "TAP TO REVEAL VERSE (-2 PTS)" is now unlocked above!',
              ),
              backgroundColor: Colors.green,
              duration: Duration(seconds: 3),
            ),
          );
        }
        if (updated.score <= 0 && updated.attemptCount >= 3) {
          _checkGameOver();
        }
      }
      // Keep _isProcessingVoiceFinal locked until user starts a new listening session
      // via _startListening(), which completely prevents duplicate triggers.
    }
  }

  void _speakVerse(String text) async {
    if (text.trim().isEmpty) return;
    try {
      if (!_ttsReady) {
        _tts = FlutterTts();
        _ttsReady = true;
      }
      await _tts.stop();
      await _tts.setSpeechRate(0.58);
      await _tts.speak(text);
    } catch (e) {
      debugPrint('TTS speak error: $e');
    }
  }

  void _playSuccessSound() {
    unawaited(GameSoundEffects.instance.playWordPerfectChime());
  }

  @override
  void dispose() {
    _pulseController.dispose();
    _flipController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    if (_speechReady) {
      _speech.cancel().catchError((_) {});
    }
    if (_ttsReady) {
      _tts.stop();
    }
    _textController.dispose();
    for (final controller in _blankControllers.values) {
      controller.dispose();
    }
    for (final focusNode in _blankFocusNodes.values) {
      focusNode.dispose();
    }
    super.dispose();
  }

  Future<void> _openGameSettings({int initialTabIndex = 0}) async {
    if (!mounted || _isSettingsOpen) return;
    setState(() => _isSettingsOpen = true);
    final selectedVersion = ref.read(bibleGameProvider).selectedVersion;
    await GameSettingsSheet.show(
      context,
      initialTabIndex: initialTabIndex,
      selectedVersion: selectedVersion,
      onSettingsChanged: () {
        if (!mounted) return;
        if (_flipController.value > 0.0) {
          _flipController.reset();
        }
        ref.read(bibleGameProvider.notifier).reloadFromSettings();
      },
      onPracticePassageNow: (entry) {
        if (!mounted) return;
        if (_flipController.value > 0.0) {
          _flipController.reset();
        }
        ref.read(bibleGameProvider.notifier).practiceSpecificPassage(entry);
      },
    );
    if (mounted) {
      setState(() => _isSettingsOpen = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<BibleGameState>(bibleGameProvider, (previous, next) {
      if (next.showStarAnimation && !(previous?.showStarAnimation ?? false)) {
        _playSuccessSound();
      }
      if (next.newlyUnlockedAchievementIds.isNotEmpty &&
          (previous?.newlyUnlockedAchievementIds.isEmpty ?? true)) {
        final firstId = next.newlyUnlockedAchievementIds.first;
        final badge = AchievementService.instance.getAchievementById(firstId);
        if (badge != null && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 3),
              content: Row(
                children: [
                  Icon(Icons.emoji_events_rounded,
                      color: badge.tier.color, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Badge Unlocked: ${badge.title}!',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
              action: SnackBarAction(
                label: 'View',
                onPressed: () => _openGameSettings(initialTabIndex: 3),
              ),
            ),
          );
        }
        ref.read(bibleGameProvider.notifier).clearNewlyUnlockedAchievements();
      }
      if (next.hasCheckedAnswer && !(previous?.hasCheckedAnswer ?? false)) {
        if (!_flipController.isAnimating && _flipController.value < 0.5) {
          _flipController.forward();
        }
      } else if (!next.hasCheckedAnswer &&
          (previous?.hasCheckedAnswer ?? false)) {
        if (_flipController.value > 0.0) {
          _flipController.reset();
        }
      }
    });

    final gameState = ref.watch(bibleGameProvider);
    final isVoice = gameState.gameMode == GameMode.voiceRecitation;
    final isReference = gameState.gameMode == GameMode.referenceChallenge;
    final currentVerseText = gameState.currentVerse == null
        ? ''
        : (gameState.currentVerse!.text[gameState.selectedVersion] ??
            gameState.currentVerse!.text.values.first);
    final nextModeLabel = isVoice
        ? 'Voice Recitation'
        : (isReference ? 'Reference Challenge' : 'Fill Gaps');

    return Stack(
      children: [
        Scaffold(
          appBar: CustomAppBar(
            title: 'Bible Game',
            showBackButton: true,
            actions: [
              IconButton(
                onPressed: () => _openGameSettings(initialTabIndex: 0),
                icon: const Icon(Icons.tune_rounded),
                tooltip: 'Game Settings, Verse Pack & Bundles',
              ),
              IconButton(
                onPressed: () {
                  if (_flipController.value > 0.0) {
                    _flipController.reset();
                  }
                  ref.read(bibleGameProvider.notifier).loadNewVerse();
                },
                icon: const Icon(Icons.refresh),
                tooltip: 'New Verse',
              ),
            ],
          ),
          body: gameState.currentVerse == null
              ? const Center(child: CircularProgressIndicator())
              : SafeArea(
                  child: SingleChildScrollView(
                    physics: const ClampingScrollPhysics(),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildCompactControlHeader(gameState),
                        const SizedBox(height: 10),
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 350),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          child: gameState.isMeditating
                              ? MeditationPreviewCard(
                                  key: ValueKey(
                                    'meditate_${gameState.currentVerse!.reference}_${gameState.selectedVersion}',
                                  ),
                                  reference: gameState.currentVerse!.reference,
                                  version: gameState.selectedVersion,
                                  verseText: currentVerseText,
                                  durationSeconds:
                                      gameState.gameSettings.meditationSeconds,
                                  nextModeLabel: nextModeLabel,
                                  isPaused: _isSettingsOpen,
                                  onSpeak: () => _speakVerse(currentVerseText),
                                  onComplete: () => ref
                                      .read(bibleGameProvider.notifier)
                                      .completeMeditation(),
                                )
                              : Column(
                                  key: ValueKey(
                                    'active_${gameState.gameMode.name}_${gameState.currentVerse!.reference}',
                                  ),
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (isVoice) ...[
                                      _build3DFlipCard(
                                        gameState: gameState,
                                        front:
                                            _buildVoiceRecitationStage(gameState),
                                        back:
                                            _buildVerseBackCardReal(gameState),
                                      ),
                                    ] else if (isReference) ...[
                                      ReferenceGameStage(
                                        reference:
                                            gameState.currentVerse!.reference,
                                        version: gameState.selectedVersion,
                                        verseText: currentVerseText,
                                        attemptCount: gameState.attemptCount,
                                        showRevealAnalysis:
                                            gameState.showAnswer,
                                        lastAnalysis:
                                            gameState.lastAttemptAnalysis,
                                        onSpeak: () =>
                                            _speakVerse(currentVerseText),
                                        onSubmit: (isCorrect, analysis) {
                                          ref
                                              .read(bibleGameProvider.notifier)
                                              .submitReferenceResult(
                                                isCorrect: isCorrect,
                                                analysis: analysis,
                                              );
                                          if (!isCorrect && mounted) {
                                            final updated =
                                                ref.read(bibleGameProvider);
                                            ScaffoldMessenger.of(context)
                                                .clearSnackBars();
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                  updated.attemptCount < 3
                                                      ? 'Not quite! Try again (Attempt ${updated.attemptCount} of 3)'
                                                      : '3 failed attempts. Tap below to reveal Reference & Analysis (-2 pts).',
                                                ),
                                                duration: const Duration(
                                                    seconds: 2),
                                              ),
                                            );
                                          }
                                        },
                                        onRequestReveal: () =>
                                            _confirmRevealReference(context),
                                        onNextVerse: () => ref
                                            .read(bibleGameProvider.notifier)
                                            .loadNewVerse(),
                                      ),
                                    ] else ...[
                                      if (gameState.gameMode ==
                                          GameMode.fillInTheGap) ...[
                                        _buildFillInTheGapHeader(gameState),
                                        const SizedBox(height: 8),
                                      ],
                                      _buildVerseCard(gameState),
                                      const SizedBox(height: 10),
                                      _buildGameContent(gameState),
                                    ],
                                  ],
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
        // Celebration badge overlay
        CelebrationOverlay(
          show: gameState.showStarAnimation,
          message: 'Word Perfect!\nWell Done!',
          onComplete: () {
            ref.read(bibleGameProvider.notifier).hideStarAnimation();
          },
        ),
        // Flying golden stars burst into top score pill
        FlyingStarScoreOverlay(
          show: gameState.showStarAnimation,
          pointsEarned: gameState.lastPointsEarned,
          targetKey: _scorePillKey,
        ),
      ],
    );
  }

  Widget _buildCompactControlHeader(BibleGameState gameState) {
    final cs = Theme.of(context).colorScheme;
    const supportedVersions = ['KJV', 'NKJV', 'NIV'];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.35)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              // Mode switcher
              Expanded(
                child: Container(
                  height: 36,
                  decoration: BoxDecoration(
                    color: cs.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: cs.outlineVariant.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: _buildCompactModePill(
                          'Voice',
                          Icons.mic,
                          GameMode.voiceRecitation,
                          gameState.gameMode == GameMode.voiceRecitation,
                        ),
                      ),
                      Expanded(
                        child: _buildCompactModePill(
                          'Gaps',
                          Icons.edit_note,
                          GameMode.fillInTheGap,
                          gameState.gameMode == GameMode.fillInTheGap,
                        ),
                      ),
                      Expanded(
                        child: _buildCompactModePill(
                          'Ref',
                          Icons.tag_rounded,
                          GameMode.referenceChallenge,
                          gameState.gameMode == GameMode.referenceChallenge,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // Compact Bible Version selector pill
              Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: cs.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: cs.outlineVariant.withValues(alpha: 0.5),
                  ),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: gameState.selectedVersion,
                    icon: const Icon(Icons.arrow_drop_down, size: 18),
                    isDense: true,
                    style: TextStyle(
                      color: cs.onSurface,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                    items: supportedVersions.map((v) {
                      return DropdownMenuItem<String>(
                        value: v,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.menu_book, size: 14, color: cs.primary),
                            const SizedBox(width: 4),
                            Text(v),
                          ],
                        ),
                      );
                    }).toList(),
                    onChanged: (value) {
                      if (value != null) {
                        ref
                            .read(bibleGameProvider.notifier)
                            .changeVersion(value);
                      }
                    },
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          // Compact clickable stats row -> opens Game Achievements tab
          InkWell(
            onTap: () => _openGameSettings(initialTabIndex: 3),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  Row(
                    key: _scorePillKey,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.star_rounded, size: 15, color: cs.secondary),
                      const SizedBox(width: 4),
                      RollingScoreText(
                        score: gameState.score,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: cs.onSurface,
                        ),
                      ),
                    ],
                  ),
                  Container(
                    width: 1,
                    height: 12,
                    color: cs.outlineVariant.withValues(alpha: 0.6),
                  ),
                  _buildCompactStatItem(
                    Icons.check_circle_rounded,
                    '${gameState.completedVerses.length} done',
                    cs.tertiary,
                  ),
                  Container(
                    width: 1,
                    height: 12,
                    color: cs.outlineVariant.withValues(alpha: 0.6),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildCompactStatItem(
                        Icons.emoji_events_rounded,
                        'Lvl ${gameState.currentLevel}',
                        cs.primary,
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 14,
                        color: cs.onSurfaceVariant,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (gameState.gameSettings.meditationEnabled ||
              gameState.gameSettings.activeSource !=
                  GameVerseSource.defaultPool ||
              (gameState.gameMode == GameMode.fillInTheGap &&
                  gameState.gameSettings.fillGapHiddenPercent != 20)) ...[
            const SizedBox(height: 6),
            InkWell(
              onTap: () => _openGameSettings(initialTabIndex: 0),
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: cs.primary.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.auto_awesome_rounded,
                      size: 13,
                      color: cs.primary,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        [
                          if (gameState.gameSettings.activeSource !=
                              GameVerseSource.defaultPool)
                            gameState.gameSettings.activeSource.label,
                          if (gameState.gameSettings.meditationEnabled)
                            'Meditation ${gameState.gameSettings.meditationSeconds}s',
                          if (gameState.gameMode == GameMode.fillInTheGap &&
                              gameState.gameSettings.fillGapHiddenPercent != 20)
                            'Gaps ${gameState.gameSettings.fillGapHiddenPercent}%',
                        ].join(' • '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: cs.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCompactModePill(
    String label,
    IconData icon,
    GameMode mode,
    bool isSelected,
  ) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: () => _switchGameMode(mode),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isSelected ? cs.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 15,
              color: isSelected ? cs.onPrimary : cs.onSurfaceVariant,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                color: isSelected ? cs.onPrimary : cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompactStatItem(IconData icon, String label, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
      ],
    );
  }

  Widget _buildVoiceRecitationStage(BibleGameState gameState) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reference = gameState.currentVerse?.reference ?? '';
    final canFlip = gameState.attemptCount >= 3;
    final isListening = gameState.isListening;
    final rawUserText = gameState.userInput;
    final userText = _cleanVoiceTranscript(rawUserText);
    final correctText =
        gameState.currentVerse?.text[gameState.selectedVersion] ?? '';

    final similarity = userText.isEmpty
        ? 0
        : calculateVoiceRecitationSimilarity(userText, correctText);

    Color simColor;
    String simLabel;
    if (similarity >= 78) {
      simColor = cs.tertiary;
      simLabel = '$similarity% match • Word Perfect!';
    } else if (similarity >= 45) {
      simColor = cs.secondary;
      simLabel = '$similarity% match • Keep Going!';
    } else if (userText.isNotEmpty) {
      simColor = cs.error;
      simLabel = '$similarity% match';
    } else {
      simColor = cs.outline;
      simLabel = 'Ready';
    }

    return Container(
      key: const ValueKey('voice_stage'),
      width: double.infinity,
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isListening
              ? cs.primary
              : (userText.isNotEmpty
                  ? simColor.withValues(alpha: 0.5)
                  : cs.outlineVariant.withValues(alpha: 0.6)),
          width: isListening ? 2 : 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? cs.shadow.withValues(alpha: 0.3)
                : cs.shadow.withValues(alpha: 0.06),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Prompt & Reference Header
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'RECITE FROM MEMORY (WORD-FOR-WORD)',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            letterSpacing: 0.6,
                            fontWeight: FontWeight.w700,
                            color: cs.primary,
                          ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      reference,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: cs.tertiary,
                          ),
                    ),
                  ],
                ),
              ),
              if (gameState.showAnswer || gameState.hasCheckedAnswer)
                IconButton.filledTonal(
                  onPressed: () => _speakVerse(correctText),
                  icon: const Icon(Icons.volume_up, size: 20),
                  tooltip: 'Listen to verse',
                ),
            ],
          ),
          const SizedBox(height: 8),

          // Mic Button & Status
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildVoiceMicButton(isListening: isListening),
                const SizedBox(height: 6),
                if (isListening)
                  Text(
                    'Listening... Speak clearly, tap mic to finish',
                    style: TextStyle(
                      color: cs.error,
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                  )
                else if (userText.isEmpty)
                  Text(
                    'Tap the microphone and recite aloud',
                    style: TextStyle(
                      color: cs.onSurfaceVariant,
                      fontSize: 12,
                      fontStyle: FontStyle.italic,
                    ),
                  )
                else
                  Text(
                    'Tap microphone to retry recitation',
                    style: TextStyle(
                      color: cs.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),

          // Flip to Reveal Button with Animated Flashing Indicator Line & Glow
          AnimatedBuilder(
            animation: _pulseController,
            builder: (context, child) {
              final theme = Theme.of(context);
              final pulseVal = _pulseController.value;
              return Container(
                margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: canFlip
                    ? BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: (Color.lerp(
                                Colors.amber.shade500,
                                Colors.lightGreenAccent.shade400,
                                pulseVal,
                              ) ??
                              Colors.amber)
                              .withValues(alpha: 0.85 + 0.15 * pulseVal),
                          width: 2.0,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: (Color.lerp(
                                  Colors.amber.shade600,
                                  Colors.green.shade500,
                                  pulseVal,
                                ) ??
                                Colors.amber)
                                .withValues(alpha: 0.3 + 0.35 * pulseVal),
                            blurRadius: 10 + 6 * pulseVal,
                            spreadRadius: 1 + 2 * pulseVal,
                          ),
                        ],
                        color: (Color.lerp(
                              theme.brightness == Brightness.dark
                                  ? Colors.amber.shade900
                                  : Colors.amber.shade100,
                              theme.brightness == Brightness.dark
                                  ? Colors.green.shade900
                                  : Colors.green.shade100,
                              pulseVal,
                            ) ??
                            Colors.amber.shade900)
                            .withValues(
                          alpha: theme.brightness == Brightness.dark ? 0.22 : 0.72,
                        ),
                      )
                    : null,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (canFlip)
                      Container(
                        height: 3,
                        margin: const EdgeInsets.symmetric(horizontal: 20),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(2),
                          color: Color.lerp(
                            theme.brightness == Brightness.dark
                                ? Colors.amberAccent
                                : Colors.amber.shade700,
                            theme.brightness == Brightness.dark
                                ? Colors.lightGreenAccent
                                : Colors.green.shade700,
                            pulseVal,
                          ),
                        ),
                      ),
                    TextButton.icon(
                      onPressed: canFlip ? () => _confirmFlipCard(context) : null,
                      icon: Icon(
                        canFlip ? Icons.auto_awesome : Icons.flip_to_back,
                        size: canFlip ? 18 : 16,
                        color: canFlip
                            ? (Color.lerp(
                                  theme.brightness == Brightness.dark
                                      ? Colors.amber.shade300
                                      : Colors.amber.shade900,
                                  theme.brightness == Brightness.dark
                                      ? Colors.greenAccent
                                      : Colors.green.shade900,
                                  pulseVal,
                                ) ??
                                Colors.amber.shade900)
                            : cs.onSurfaceVariant.withValues(alpha: 0.5),
                      ),
                      label: Text(
                        canFlip
                            ? 'TAP TO REVEAL VERSE (-2 PTS)'
                            : 'Reveal unlocks after ${3 - gameState.attemptCount} attempt(s)',
                        style: TextStyle(
                          fontSize: canFlip ? 13 : 12,
                          fontWeight:
                              canFlip ? FontWeight.w900 : FontWeight.normal,
                          letterSpacing: canFlip ? 0.6 : 0.0,
                          color: canFlip
                              ? (Color.lerp(
                                    theme.brightness == Brightness.dark
                                        ? Colors.amber.shade200
                                        : Colors.amber.shade900,
                                    theme.brightness == Brightness.dark
                                        ? Colors.white
                                        : Colors.green.shade900,
                                    pulseVal,
                                  ) ??
                                  cs.onSurface)
                              : cs.onSurfaceVariant.withValues(alpha: 0.6),
                        ),
                      ),
                    ),
                    if (canFlip)
                      Container(
                        height: 3,
                        margin: const EdgeInsets.symmetric(horizontal: 20),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(2),
                          color: Color.lerp(
                            theme.brightness == Brightness.dark
                                ? Colors.lightGreenAccent
                                : Colors.green.shade700,
                            theme.brightness == Brightness.dark
                                ? Colors.amberAccent
                                : Colors.amber.shade700,
                            pulseVal,
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 6),

          // Integrated Transcript Box
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: userText.isNotEmpty
                    ? simColor.withValues(alpha: 0.4)
                    : cs.outlineVariant.withValues(alpha: 0.4),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'You said:',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: cs.onSurfaceVariant,
                          ),
                    ),
                    if (isListening)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: cs.error.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: cs.error,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Recording…',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: cs.error,
                              ),
                            ),
                          ],
                        ),
                      )
                    else if (userText.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: simColor.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: simColor.withValues(alpha: 0.5),
                          ),
                        ),
                        child: Text(
                          simLabel,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: simColor,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 110),
                  child: SingleChildScrollView(
                    child: Text(
                      isListening && userText.isEmpty
                          ? 'Listening...'
                          : (userText.isNotEmpty
                              ? userText
                              : 'Tap mic above and recite the verse.'),
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            height: 1.4,
                            fontStyle: userText.isNotEmpty
                                ? FontStyle.normal
                                : FontStyle.italic,
                            color: userText.isNotEmpty
                                ? cs.onSurface
                                : cs.onSurfaceVariant,
                          ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVerseCard(BibleGameState gameState) {
    final isVoice = gameState.gameMode == GameMode.voiceRecitation;
    return Card(
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!isVoice || gameState.hasCheckedAnswer) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    gameState.currentVerse!.reference,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                  ),
                  IconButton(
                    onPressed: () => _speakVerse(
                      gameState.currentVerse!.text[gameState.selectedVersion] ??
                          '',
                    ),
                    icon: const Icon(Icons.volume_up),
                    tooltip: 'Listen to verse',
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            if (gameState.gameMode == GameMode.fillInTheGap)
              _buildFillInTheGapText(gameState)
            else if (gameState.gameMode == GameMode.voiceRecitation)
              _buildFlipCard(gameState)
            else
              Text(
                gameState.currentVerse!.text[gameState.selectedVersion] ?? '',
                style: const TextStyle(fontSize: 16, height: 1.5),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildFlipCard(BibleGameState gameState) {
    return _build3DFlipCard(
      gameState: gameState,
      front: _buildVersePromptCard(gameState),
      back: _buildVerseBackCardReal(gameState),
    );
  }

  /// 3D Perspective Card Flip with depth and smooth rotation
  Widget _build3DFlipCard({
    required BibleGameState gameState,
    required Widget front,
    required Widget back,
  }) {
    return AnimatedBuilder(
      animation: _flipAnimation,
      builder: (context, child) {
        // Angle goes from 0 to pi (180 degrees)
        final angle = _flipAnimation.value * math.pi;
        final isBackVisible = angle >= (math.pi / 2);

        // Build 3D perspective matrix with depth 0.0015
        final transform = Matrix4.identity()
          ..setEntry(3, 2, 0.0015) // Perspective depth
          ..rotateY(angle);

        return Transform(
          transform: transform,
          alignment: Alignment.center,
          child: isBackVisible
              // Counter-rotate the back face by pi so text isn't mirrored
              ? Transform(
                  transform: Matrix4.identity()..rotateY(math.pi),
                  alignment: Alignment.center,
                  child: back,
                )
              : front,
        );
      },
    );
  }

  Widget _buildVersePromptCard(BibleGameState gameState) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reference = gameState.currentVerse?.reference ?? '';
        final canFlip = gameState.attemptCount >= 3;
    final isListening = gameState.isListening;

    return InkWell(
      onTap: canFlip ? () => _confirmFlipCard(context) : null,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        key: const ValueKey('prompt'),
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 200),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isDark
                ? [
                    Theme.of(context).colorScheme.surfaceContainerHighest,
                    Theme.of(context).colorScheme.surface,
                  ]
                : [
                    Theme.of(context)
                        .colorScheme
                        .primaryContainer
                        .withValues(alpha: 0.1),
                    Theme.of(context)
                        .colorScheme
                        .primaryContainer
                        .withValues(alpha: 0.2),
                  ],
          ),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: isDark
                  ? Theme.of(context).colorScheme.outline
                  : Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.3),
              width: 2),
          boxShadow: [
            BoxShadow(
              color: isDark
                  ? Theme.of(context).colorScheme.shadow.withValues(alpha: 0.3)
                  : Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.1),
              blurRadius: 8,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(
                'Recite this verse (word-for-word)',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.primary,
                    ),
              ),
              const SizedBox(height: 8),
              // Bible reference kept here (removed from the top-left of card).
              Text(
                reference,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).colorScheme.tertiary,
                    ),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 16),
              // Clickable mic that captures the recitation (or prompts retry / Fill Gaps fallback).
              _buildVoiceMicButton(isListening: isListening),
              const SizedBox(height: 12),
              // Note: the card only flips once 3 attempts have been used.
              if (!canFlip)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    'Flip the card after 3 attempts to reveal the verse',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontStyle: FontStyle.italic,
                        ),
                  ),
                ),
              const SizedBox(height: 4),
              Center(
                child: AnimatedBuilder(
                  animation: _pulseController,
                  builder: (context, child) {
                    final pulseVal = _pulseController.value;
                    return Container(
                      decoration: canFlip
                          ? BoxDecoration(
                              borderRadius: BorderRadius.circular(24),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.green.withValues(
                                    alpha: 0.35 + 0.35 * pulseVal,
                                  ),
                                  blurRadius: 10 + 6 * pulseVal,
                                  spreadRadius: 1 + 2 * pulseVal,
                                ),
                              ],
                            )
                          : null,
                      child: ElevatedButton.icon(
                        onPressed:
                            canFlip ? () => _confirmFlipCard(context) : null,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: canFlip
                              ? Color.lerp(
                                    Colors.green.shade600,
                                    Colors.lightGreen.shade600,
                                    pulseVal,
                                  ) ??
                                  Colors.green.shade600
                              : Theme.of(context)
                                  .colorScheme
                                  .surfaceContainerHighest
                                  .withValues(alpha: 0.5),
                          foregroundColor: canFlip
                              ? Colors.white
                              : Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant
                                  .withValues(alpha: 0.5),
                          disabledBackgroundColor: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest
                              .withValues(alpha: 0.5),
                          disabledForegroundColor: Theme.of(context)
                              .colorScheme
                              .onSurfaceVariant
                              .withValues(alpha: 0.5),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 12),
                        ),
                        icon: Icon(
                            canFlip ? Icons.auto_awesome : Icons.flip_to_back),
                        label: Text(
                          canFlip
                              ? 'TAP TO REVEAL VERSE (-2 PTS)'
                              : 'Flip (${3 - gameState.attemptCount} attempts left)',
                          style: TextStyle(
                            fontWeight:
                                canFlip ? FontWeight.w900 : FontWeight.normal,
                            letterSpacing: canFlip ? 0.5 : 0.0,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Circular mic button on the prompt-card face in Voice mode to capture
  /// the recitation.
  /// Wires into the same `_startListening` / `_stopListening` handlers.
  Widget _buildVoiceMicButton({required bool isListening}) {
    final cs = Theme.of(context).colorScheme;
    final hasVoice = isListening && _voiceLevel > 0.08;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Center(
          child: GestureDetector(
            onTap: isListening ? _stopListening : _startListening,
            child: Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: !_speechEnabled && _speechReady
                    ? cs.secondary
                    : (isListening ? cs.error : cs.primary),
                boxShadow: [
                  BoxShadow(
                    color: (isListening ? cs.error : cs.primary)
                        .withValues(alpha: 0.35),
                    blurRadius: isListening ? 20 : 8,
                    spreadRadius: isListening ? 4 : 0,
                  ),
                ],
              ),
              child: Icon(
                !_speechEnabled && _speechReady
                    ? Icons.mic_off_rounded
                    : (isListening ? Icons.stop : Icons.mic),
                color: cs.onPrimary,
                size: 30,
              ),
            ),
          ),
        ),
        if (!_speechEnabled && _speechReady) ...[
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              TextButton.icon(
                onPressed: _startListening,
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Enable Mic'),
              ),
              TextButton.icon(
                onPressed: () => _switchGameMode(GameMode.fillInTheGap),
                icon: const Icon(Icons.edit_note, size: 16),
                label: const Text('Use Fill Gaps'),
              ),
            ],
          ),
        ],
        if (isListening) ...[
          const SizedBox(height: 12),
          VoiceActivityBars(
            isActive: true,
            level: hasVoice ? _voiceLevel : null,
            barCount: 3,
            activeColor: hasVoice ? cs.error : cs.primary,
            inactiveColor: cs.onSurfaceVariant.withValues(alpha: 0.45),
            maxHeight: 22,
            barWidth: 4.0,
            spacing: 4.0,
          ),
        ],
      ],
    );
  }

  Widget _buildVerseBackCardReal(BibleGameState gameState) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      key: const ValueKey('verse'),
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? [
                  Theme.of(context).colorScheme.surfaceContainerHighest,
                  Theme.of(context).colorScheme.surface,
                ]
              : [
                  Theme.of(context)
                      .colorScheme
                      .tertiaryContainer
                      .withValues(alpha: 0.1),
                  Theme.of(context)
                      .colorScheme
                      .tertiaryContainer
                      .withValues(alpha: 0.2),
                ],
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: isDark
                ? Theme.of(context).colorScheme.outline
                : Theme.of(context).colorScheme.tertiary.withValues(alpha: 0.3),
            width: 2),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Theme.of(context).colorScheme.shadow.withValues(alpha: 0.3)
                : Theme.of(context).colorScheme.tertiary.withValues(alpha: 0.1),
            blurRadius: 8,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.menu_book_rounded,
                color: Theme.of(context).colorScheme.tertiary,
                size: 24,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Bible Verse',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).colorScheme.tertiary,
                      ),
                ),
              ),
              IconButton.filledTonal(
                onPressed: () => _speakVerse(
                  gameState.currentVerse!.text[gameState.selectedVersion] ?? '',
                ),
                icon: const Icon(Icons.volume_up, size: 20),
                visualDensity: VisualDensity.compact,
                tooltip: 'Listen to verse',
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (gameState.lastAttemptAnalysis != null)
            VerseAnalysisCard(
              analysis: gameState.lastAttemptAnalysis!,
              reference: gameState.currentVerse!.reference,
              compact: true,
            )
          else
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                    color: Theme.of(context).colorScheme.outlineVariant),
              ),
              child: Text(
                gameState.currentVerse!.text[gameState.selectedVersion] ?? '',
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      height: 1.6,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
              ),
            ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: ElevatedButton.icon(
              onPressed: () {
                void advanceToNext() {
                  if (!mounted) return;
                  final wasRevealedWithDeduction = gameState.showAnswer;
                  ref.read(bibleGameProvider.notifier).flipCardBack();
                  final currentScore = ref.read(bibleGameProvider).score;
                  if (wasRevealedWithDeduction && currentScore <= 0) {
                    _checkGameOver();
                  } else {
                    ref.read(bibleGameProvider.notifier).loadNewVerse();
                  }
                }

                if (_flipController.value > 0.0) {
                  _flipController.reverse().then((_) => advanceToNext());
                } else {
                  advanceToNext();
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.primary,
                foregroundColor: Theme.of(context).colorScheme.onPrimary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.arrow_forward_rounded, size: 18),
              label: const Text(
                'Continue',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFillInTheGapText(BibleGameState gameState) {
    final text = gameState.currentVerse!.text[gameState.selectedVersion] ?? '';
    final words =
        text.split(RegExp(r'\s+')).where((word) => word.isNotEmpty).toList();

    final controllerKey =
        '${gameState.currentVerse!.reference}|${gameState.selectedVersion}|${gameState.blankedWords.join(',')}';
    if (_blankControllerKey != controllerKey) {
      for (final controller in _blankControllers.values) {
        controller.dispose();
      }
      for (final node in _blankFocusNodes.values) {
        node.dispose();
      }
      _blankControllers.clear();
      _blankFocusNodes.clear();
      _blankLockedResults.clear();
      for (final index in gameState.blankedWords) {
        _blankControllers[index] = TextEditingController();
        final node = FocusNode();
        node.addListener(() {
          if (!node.hasFocus) {
            _lockBlankIfTyped(index, words);
          }
        });
        _blankFocusNodes[index] = node;
      }
      _blankControllerKey = controllerKey;
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final greenColor =
        isDark ? const Color(0xFF4ADE80) : const Color(0xFF15803D);
    final redColor = Theme.of(context).colorScheme.error;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          children: words.asMap().entries.map((entry) {
            final index = entry.key;
            final word = entry.value;
            final isBlank = gameState.blankedWords.contains(index);

            if (isBlank) {
              final lockResult = _blankLockedResults[index]; // null | true (green) | false (red)
              final isRoundComplete = gameState.showHint ||
                  (gameState.hasCheckedAnswer && !gameState.showHintButton);
              final isLocked = lockResult != null || isRoundComplete;
              final Color? statusColor = gameState.showHint
                  ? greenColor
                  : (lockResult == true
                      ? greenColor
                      : (lockResult == false ? redColor : null));

              return Container(
                margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                child: IntrinsicWidth(
                  child: Container(
                    constraints: BoxConstraints(
                      minWidth: min(word.length * 12.0 + 18, 200),
                      maxWidth: 200,
                    ),
                    child: TextField(
                      controller: _blankControllers[index],
                      focusNode: _blankFocusNodes[index],
                      readOnly: isLocked,
                      canRequestFocus: !isLocked,
                      enableInteractiveSelection: !isLocked,
                      textInputAction: TextInputAction.next,
                      onSubmitted: (_) {
                        _lockBlankIfTyped(index, words);
                        FocusScope.of(context).nextFocus();
                      },
                      decoration: InputDecoration(
                        hintText: gameState.showHint ? word : '_' * word.length,
                        hintStyle:
                            Theme.of(context).textTheme.bodyLarge?.copyWith(
                                  color: gameState.showHint
                                      ? Theme.of(context).colorScheme.primary
                                      : Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant
                                          .withValues(alpha: 0.5),
                                ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6),
                          borderSide: BorderSide(
                            color: statusColor ??
                                Theme.of(context).colorScheme.primary,
                            width: statusColor != null ? 1.8 : 1,
                          ),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6),
                          borderSide: BorderSide(
                            color: statusColor ??
                                Theme.of(context).colorScheme.outline,
                            width: statusColor != null ? 1.8 : 1,
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6),
                          borderSide: BorderSide(
                            color: statusColor ??
                                Theme.of(context).colorScheme.primary,
                            width: 2,
                          ),
                        ),
                        filled: true,
                        fillColor: statusColor != null
                            ? statusColor.withValues(alpha: 0.14)
                            : Theme.of(context).colorScheme.surface,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        isDense: true,
                      ),
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                            color: statusColor ??
                                Theme.of(context).colorScheme.onSurface,
                            fontWeight: FontWeight.bold,
                          ),
                      textAlign: TextAlign.center,
                      onChanged: (value) {
                        if (!isLocked) {
                          _updateFillInTheGapInput(gameState, words);
                        }
                      },
                    ),
                  ),
                ),
              );
            } else {
              return Container(
                margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                child: Text(
                  '$word ',
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                ),
              );
            }
          }).toList(),
        ),
      ],
    );
  }

  void _updateFillInTheGapInput(BibleGameState gameState, List<String> words) {
    final reconstructedText = words.asMap().entries.map((entry) {
      final index = entry.key;
      final word = entry.value;
      final isBlank = gameState.blankedWords.contains(index);

      if (isBlank && _blankControllers.containsKey(index)) {
        final typed = _blankControllers[index]!.text.trim();
        return typed.isEmpty ? '__blank__' : typed;
      }
      return word;
    }).join(' ');

    ref.read(bibleGameProvider.notifier).updateUserInput(reconstructedText);
  }

  /// Strip punctuation and lowercase text for easy comparison
  String _normalizeText(String input) {
    return input.toLowerCase().replaceAll(RegExp(r'[^\w\s]'), '').trim();
  }

  /// Compact voice transcript box: shows accurate sequential similarity
  /// matching word-for-word against the selected Bible version.
  Widget _buildVoiceTranscriptBox(BibleGameState gameState) {
    final correctText =
        gameState.currentVerse?.text[gameState.selectedVersion] ?? '';
    final rawUserText = gameState.userInput;
    final isListening = gameState.isListening;
    final userText = _cleanVoiceTranscript(rawUserText);

    final similarity = userText.isEmpty
        ? 0
        : calculateVoiceRecitationSimilarity(userText, correctText);

    Color simColor;
    if (similarity >= 78) {
      simColor = Theme.of(context).colorScheme.tertiary;
    } else if (similarity >= 45) {
      simColor = Theme.of(context).colorScheme.secondary;
    } else {
      simColor = Theme.of(context).colorScheme.error;
    }

    String displayText;
    if (isListening) {
      displayText =
          'Listening... Recite the verse aloud and tap the mic when finished.';
    } else if (userText.isNotEmpty) {
      displayText = userText;
    } else {
      displayText = 'Tap the microphone icon above and recite the verse.';
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: (isListening
                  ? Theme.of(context).colorScheme.primary
                  : (userText.isNotEmpty
                      ? simColor
                      : Theme.of(context).colorScheme.outline))
              .withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'You said:',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
              if (isListening)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .error
                        .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        'Recording…',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: Theme.of(context).colorScheme.error,
                            ),
                      ),
                    ],
                  ),
                )
              else if (userText.isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: simColor.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '$similarity% match',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: simColor,
                        ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            displayText,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  fontStyle:
                      userText.isNotEmpty ? FontStyle.normal : FontStyle.italic,
                  color: userText.isNotEmpty
                      ? Theme.of(context).colorScheme.onSurface
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                ),
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _buildGameContent(BibleGameState gameState) {
    switch (gameState.gameMode) {
      case GameMode.fillInTheGap:
        return _buildFillInTheGapInput(gameState);
      case GameMode.voiceRecitation:
        return _buildVoiceRecitationInput(gameState);
      case GameMode.referenceChallenge:
        return const SizedBox.shrink();
      case GameMode.multipleChoice:
        return _buildMultipleChoiceInput(gameState);
    }
  }

  Widget _buildFillInTheGapHeader(BibleGameState gameState) {
    final cs = Theme.of(context).colorScheme;
    final totalBlanks = gameState.blankedWords.length;
    final filledBlanks = _blankLockedResults.length.clamp(0, totalBlanks);
    final greenBlanks = _blankLockedResults.values.where((ok) => ok).length;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Fill in the missing words:',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: cs.onSurface,
                        ),
                  ),
                ),
                if (totalBlanks > 0) ...[
                  const SizedBox(width: 8),
                  Text(
                    '$greenBlanks / $totalBlanks right',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: greenBlanks == totalBlanks
                          ? cs.tertiary
                          : cs.primary,
                    ),
                  ),
                ],
              ],
            ),
            if (totalBlanks > 0) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: filledBlanks / totalBlanks,
                  minHeight: 5,
                  backgroundColor: cs.outlineVariant.withValues(alpha: 0.35),
                  valueColor: AlwaysStoppedAnimation(cs.primary),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFillInTheGapInput(BibleGameState gameState) {
    final cs = Theme.of(context).colorScheme;
    final isRoundComplete = gameState.showHint ||
        (gameState.hasCheckedAnswer && !gameState.showHintButton);
    final showAnalysis =
        isRoundComplete && gameState.lastAttemptAnalysis != null;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showAnalysis) ...[
              VerseAnalysisCard(
                analysis: gameState.lastAttemptAnalysis!,
                reference: gameState.currentVerse?.reference ?? '',
                compact: true,
              ),
              const SizedBox(height: 14),
            ] else if (!isRoundComplete) ...[
              Text(
                gameState.showHintButton
                    ? '3 failed attempts — tap below for Hint & Analysis (-2 pts)'
                    : '3 wrong attempts unlocks hint & analysis (-2 pts)',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontStyle: FontStyle.italic,
                ),
              ),
              const SizedBox(height: 14),
            ],
            SizedBox(
              height: isRoundComplete ? 46 : 52,
              child: isRoundComplete
                  ? ElevatedButton.icon(
                      onPressed: _onNextAfterAutofill,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: cs.primary,
                        foregroundColor: cs.onPrimary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                      label: const Text(
                        'Continue',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    )
                  : ElevatedButton(
                      onPressed: () {
                        if (!gameState.showHint && gameState.showHintButton) {
                          _confirmFillGapsHint(context, gameState);
                        } else {
                          _submitFillGaps();
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: cs.primary,
                        foregroundColor: cs.onPrimary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(
                        gameState.showHintButton
                            ? 'Reveal Hint & Analysis (-2 pts)'
                            : 'Submit',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVoiceRecitationInput(BibleGameState gameState) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildVoiceTranscriptBox(gameState),
          ],
        ),
      ),
    );
  }

  Widget _buildMultipleChoiceInput(BibleGameState gameState) {
    final currentVerse = gameState.currentVerse;
    if (currentVerse == null) return const SizedBox.shrink();

    final correctAnswer = currentVerse.text[gameState.selectedVersion] ??
        currentVerse.text.values.first;
    final options = gameState.multipleChoiceOptions.isEmpty
        ? <String>[correctAnswer]
        : gameState.multipleChoiceOptions;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Select the correct verse:',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
            const SizedBox(height: 16),
            ...options.asMap().entries.map((entry) {
              final index = entry.key;
              final option = entry.value;
              final isSelected = gameState.selectedChoiceIndex == index;
              final isCorrect = option == correctAnswer;
              final showResult = gameState.showAnswer;

              Color? backgroundColor;
              Color? textColor;

              if (showResult) {
                if (isCorrect) {
                  backgroundColor = Theme.of(context)
                      .colorScheme
                      .tertiary
                      .withValues(alpha: 0.2);
                  textColor = Theme.of(context).colorScheme.tertiary;
                } else if (isSelected && !isCorrect) {
                  backgroundColor = Theme.of(context)
                      .colorScheme
                      .error
                      .withValues(alpha: 0.2);
                  textColor = Theme.of(context).colorScheme.error;
                }
              } else if (isSelected) {
                backgroundColor = Theme.of(context)
                    .colorScheme
                    .primary
                    .withValues(alpha: 0.2);
                textColor = Theme.of(context).colorScheme.primary;
              }

              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: InkWell(
                  onTap: showResult
                      ? null
                      : () {
                          ref
                              .read(bibleGameProvider.notifier)
                              .selectChoice(index);
                        },
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: backgroundColor,
                      border: Border.all(
                        color: isSelected
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context)
                                .colorScheme
                                .outline
                                .withValues(alpha: 0.3),
                        width: isSelected ? 2 : 1,
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${String.fromCharCode(65 + index)}. $option',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: textColor,
                            fontWeight: isSelected
                                ? FontWeight.w600
                                : FontWeight.normal,
                          ),
                    ),
                  ),
                ),
              );
            }),
            const SizedBox(height: 16),
            if (!gameState.showAnswer)
              ElevatedButton(
                onPressed: gameState.selectedChoiceIndex != null
                    ? () => ref
                        .read(bibleGameProvider.notifier)
                        .checkMultipleChoiceAnswer()
                    : null,
                child: const Text('Check'),
              )
            else
              ElevatedButton(
                onPressed: () =>
                    ref.read(bibleGameProvider.notifier).loadNewVerse(),
                child: Text(context.l10n.next_label),
              ),
          ],
        ),
      ),
    );
  }
}

