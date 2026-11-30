// Orchestrates a game: applies human actions and drives AI turns, always
// routing state changes through the pure GameEngine (the rule authority).

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../ai/agents.dart';
import '../ai/ai_log.dart';
import '../ai/provider.dart';
import '../ai/provider_factory.dart';
import '../config/config_store.dart';
import '../config/provider_config.dart';
import '../game/game_engine.dart';
import '../game/models.dart';
import '../game/word_lists.dart';

class GameController extends ChangeNotifier {
  final ConfigStore _store;
  WordRepository _words;

  AppConfig _config = AppConfig.defaults();
  GameState? _state;

  /// True while an AI action is in flight (drives the "thinking" indicator).
  bool _aiThinking = false;
  String? _aiStatus;

  /// When true, the local human can see the key (spymaster view toggle).
  bool _revealKey = false;

  /// Debug mode (default on): captures each AI turn's prompt, chain-of-thought,
  /// and raw response, surfaces reasoning in the UI, and echoes a transcript to
  /// the developer console.
  bool _debugMode = true;

  /// Per-game transcript of AI actions, in order. Cleared on a new game.
  final List<AiTurnRecord> _aiTurns = [];

  /// Whether AI turns auto-advance. Pauses let a human watch step by step.
  bool _autoPlay = true;

  /// Guards against re-entrant AI scheduling.
  bool _advancing = false;
  bool _disposed = false;

  /// Bumped on every new game. An in-flight AI drive from a previous game checks
  /// this and abandons itself instead of blocking or mutating the new game.
  int _driveGen = 0;

  final Random _rng;

  GameController({ConfigStore? store, WordRepository? words, Random? rng})
      : _store = store ?? ConfigStore(),
        _words = words ?? WordRepository.defaults(),
        _rng = rng ?? Random();

  // ---- exposed state ----
  AppConfig get config => _config;
  GameState? get state => _state;
  bool get hasGame => _state != null;
  bool get aiThinking => _aiThinking;
  String? get aiStatus => _aiStatus;
  bool get revealKey => _revealKey;
  bool get autoPlay => _autoPlay;
  bool get debugMode => _debugMode;
  List<AiTurnRecord> get aiTurns => List.unmodifiable(_aiTurns);

  Role? get currentRole {
    final s = _state;
    if (s == null || s.isOver) return null;
    return Role.of(s.currentTeam, spymaster: s.phase == Phase.awaitingClue);
  }

  bool get isCurrentRoleHuman {
    final role = currentRole;
    if (role == null) return false;
    return _config.playerFor(role).isHuman;
  }

  // ---- lifecycle ----
  Future<void> init() async {
    _config = await _store.load();
    notifyListeners();
  }

  Future<void> updateConfig(AppConfig config) async {
    _config = config;
    await _store.save(config);
    notifyListeners();
    // A config change may hand the current turn to/from an AI.
    _maybeRunAi();
  }

  void setWordRepository(WordRepository words) => _words = words;

  void newGame({Team? startingTeam}) {
    _state = GameEngine.newGame(_words.words,
        random: _rng, forcedStartingTeam: startingTeam);
    _revealKey = false;
    _aiStatus = null;
    _aiThinking = false;
    // A new game is a fresh start. Abandon any in-flight AI drive from the prior
    // game (it may be stuck awaiting a slow/hung request) and clear the guards so
    // this game's AI starts immediately — otherwise "New Game" would sit on
    // "Waiting for AI…" and never call the model.
    _driveGen++;
    _advancing = false;
    // Re-enable auto-play in case a previous error paused it (e.g. CORS/model
    // not ready).
    _autoPlay = true;
    _aiTurns.clear();
    notifyListeners();
    _maybeRunAi();
  }

  /// Appends an AI turn to the transcript and (in debug mode) echoes it to the
  /// developer console so it lands in `flutter run` / browser-console logs.
  void _recordAiTurn(AiTurnRecord record) {
    _aiTurns.add(record);
    if (_debugMode) {
      debugPrint(record.toLogText());
    }
  }

  void setRevealKey(bool value) {
    _revealKey = value;
    notifyListeners();
  }

  void setDebugMode(bool value) {
    _debugMode = value;
    notifyListeners();
  }

  /// The full AI transcript rendered as a text log (for export/copy).
  String exportDebugLog() => formatTranscript(_aiTurns,
      title: 'Game in progress · ${_aiTurns.length} AI action(s)');

  void setAutoPlay(bool value) {
    _autoPlay = value;
    notifyListeners();
    if (value) _maybeRunAi();
  }

  /// Manually trigger the next AI step when auto-play is off.
  void stepAi() {
    _maybeRunAi(force: true);
  }

  // ---- human actions ----
  void humanGiveClue(String word, int count) {
    final s = _state;
    if (s == null) return;
    final clue = Clue(word: word.trim(), count: count);
    _state = GameEngine.giveClue(s, clue); // throws on illegal clue
    notifyListeners();
    _maybeRunAi();
  }

  void humanGuess(int index) {
    final s = _state;
    if (s == null || s.phase != Phase.awaitingGuess) return;
    _state = GameEngine.guess(s, index);
    notifyListeners();
    _maybeRunAi();
  }

  void humanStopGuessing() {
    final s = _state;
    if (s == null || s.phase != Phase.awaitingGuess) return;
    _state = GameEngine.stopGuessing(s);
    notifyListeners();
    _maybeRunAi();
  }

  // ---- AI orchestration ----
  //
  // A single drive loop runs consecutive AI roles. When auto-play is on it
  // chains through every AI turn until a human's turn (or game over); when
  // off, [force] runs exactly one AI action (the "Run AI step" button).
  void _maybeRunAi({bool force = false}) {
    if (_disposed) return;
    if (_advancing) return; // a drive loop is already running
    final s = _state;
    if (s == null || s.isOver) return;
    if (isCurrentRoleHuman) return;
    if (!_autoPlay && !force) return;

    _advancing = true;
    final gen = _driveGen;
    final singleStep = !_autoPlay; // forced step while paused
    unawaited(_drive(singleStep: singleStep, gen: gen).whenComplete(() {
      // A newer game has superseded this drive; leave its guards alone.
      if (gen != _driveGen) return;
      _advancing = false;
      // If auto-play resumed mid-run or a human just acted, re-check.
      if (!_disposed && _autoPlay) _maybeRunAi();
    }));
  }

  Future<void> _drive({required bool singleStep, required int gen}) async {
    while (!_disposed && gen == _driveGen) {
      final s = _state;
      if (s == null || s.isOver) return;
      if (isCurrentRoleHuman) return;
      if (!_autoPlay && !singleStep) return;

      final ok = await _runOneAiAction(gen);
      if (!ok) return; // error / misconfiguration already reported
      if (singleStep) return; // one action per forced step
    }
  }

  /// Runs the current AI role's full action (a clue, or a sequence of guesses).
  /// Returns false if the AI could not run (misconfig/error), having already
  /// updated [aiStatus] and paused auto-play. [gen] ties this action to the game
  /// it was started for; if a new game supersedes it mid-flight, it bails.
  Future<bool> _runOneAiAction(int gen) async {
    final s = _state;
    final role = currentRole;
    if (s == null || role == null) return false;

    final playerCfg = _config.playerFor(role);
    final providerCfg = _config.providerById(playerCfg.providerId);

    LlmProvider provider;
    try {
      if (providerCfg == null) {
        throw LlmException('No provider assigned to ${role.label}.');
      }
      provider = ProviderFactory.build(providerCfg);
    } catch (e) {
      _autoPlay = false;
      _aiThinking = false;
      _aiStatus = 'Cannot run ${role.label}: ${_msg(e)}';
      notifyListeners();
      return false;
    }

    _aiThinking = true;
    _aiStatus = '${role.label} (${provider.displayName}) is thinking…';
    notifyListeners();

    final delay = Duration(milliseconds: _config.aiStepDelayMs);
    try {
      if (role.isSpymaster) {
        final agent =
            SpymasterAgent(provider, temperature: playerCfg.temperature);
        final result = await agent.generateClue(s, s.currentTeam);
        await Future.delayed(delay);
        if (_disposed || gen != _driveGen || _state != s) return !_disposed;
        // No fabricated clue: a genuine failure pauses auto-play and is
        // surfaced so the user can retry or reconfigure.
        if (result.failed) {
          _recordAiTurn(_clueRecord(role, result));
          _autoPlay = false;
          _aiThinking = false;
          _aiStatus =
              '${role.label} could not produce a clue: ${_short(result.error)}';
          notifyListeners();
          return false;
        }
        _state = GameEngine.giveClue(_state!, result.clue!);
        _recordAiTurn(_clueRecord(role, result));
        _aiStatus = null;
      } else {
        final clue = s.currentClue;
        if (clue == null) return true;
        final agent =
            OperativeAgent(provider, temperature: playerCfg.temperature);
        final result = await agent.chooseGuesses(s, s.currentTeam, clue);
        if (_disposed || gen != _driveGen || _state != s) return !_disposed;
        if (result.failed) {
          _recordAiTurn(_guessRecord(role, result, const []));
          _autoPlay = false;
          _aiThinking = false;
          _aiStatus =
              '${role.label} could not choose a guess: ${_short(result.error)}';
          notifyListeners();
          return false;
        }
        _aiStatus = null;
        // Reveal one word at a time through the engine, pausing for visibility.
        final outcomes = <String>[];
        for (final word in result.guesses) {
          await Future.delayed(delay);
          if (_disposed || gen != _driveGen) return false;
          final cur = _state;
          if (cur == null || cur.phase != Phase.awaitingGuess) break;
          final idx = _indexOfHidden(cur, word);
          if (idx < 0) break;
          final kind = cur.cards[idx].kind;
          _state = GameEngine.guess(cur, idx);
          outcomes.add('$word → ${_cardKindLabel(kind)}');
          notifyListeners();
          if (_state!.phase != Phase.awaitingGuess) break; // turn/game ended
        }
        _recordAiTurn(_guessRecord(role, result, outcomes));
      }
    } catch (e) {
      if (_disposed || gen != _driveGen) return false; // superseded; stay quiet
      _autoPlay = false;
      _aiThinking = false;
      _aiStatus = 'AI error for ${role.label}: ${_msg(e)}';
      notifyListeners();
      return false;
    }

    _aiThinking = false;
    notifyListeners();
    return true;
  }

  AiTurnRecord _clueRecord(Role role, ClueResult result) {
    final clue = result.clue;
    return AiTurnRecord(
      index: _aiTurns.length + 1,
      time: DateTime.now(),
      role: role,
      kind: AiActionKind.clue,
      providerName: result.trace?.providerName ?? 'AI',
      prompt: result.trace?.prompt ?? const [],
      thinking: result.trace?.thinking,
      rawResponse: result.trace?.rawResponse,
      outcome: clue == null
          ? '(no clue — failed)'
          : '"${clue.word}" (${_clueCount(clue)})',
      statedReasoning: clue?.reasoning,
      failed: result.failed,
      error: result.error,
    );
  }

  AiTurnRecord _guessRecord(
          Role role, GuessResult result, List<String> outcomes) =>
      AiTurnRecord(
        index: _aiTurns.length + 1,
        time: DateTime.now(),
        role: role,
        kind: AiActionKind.guess,
        providerName: result.trace?.providerName ?? 'AI',
        prompt: result.trace?.prompt ?? const [],
        thinking: result.trace?.thinking,
        rawResponse: result.trace?.rawResponse,
        outcome: outcomes.isEmpty
            ? (result.failed ? '(no guess — failed)' : '(no guesses)')
            : outcomes.join(', '),
        statedReasoning: result.reasoning,
        failed: result.failed,
        error: result.error,
      );

  static String _clueCount(Clue clue) {
    if (clue.count < 0) return '∞';
    if (clue.count == 0) return '0';
    return '${clue.count}';
  }

  static String _cardKindLabel(CardKind kind) {
    switch (kind) {
      case CardKind.redAgent:
        return 'Red agent';
      case CardKind.blueAgent:
        return 'Blue agent';
      case CardKind.bystander:
        return 'bystander';
      case CardKind.assassin:
        return 'ASSASSIN';
    }
  }

  int _indexOfHidden(GameState s, String word) {
    final target = word.toUpperCase();
    for (var i = 0; i < s.cards.length; i++) {
      if (!s.cards[i].revealed && s.cards[i].word.toUpperCase() == target) {
        return i;
      }
    }
    return -1;
  }

  static String _msg(Object e) =>
      e is LlmException ? e.message : e.toString();

  static String _short(String? s) {
    if (s == null) return 'unknown';
    return s.length > 80 ? '${s.substring(0, 77)}…' : s;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
