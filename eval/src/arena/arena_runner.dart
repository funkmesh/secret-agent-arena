// Plays one rated arena game and returns its full record.
//
// This is deliberately NOT the legacy eval runner (../game_runner.dart) with
// flags bolted on. How a rated game is played is part of the frozen harness,
// so it gets its own loop that only changes when a harness version does.
//
// Outcome rules (the legacy runner calls all of these "errored"):
//
//   * A provider failure — outage, auth, rate limit, quota — VOIDS the game.
//     It says nothing about either team, so it is never rated.
//   * A model that cannot produce a legal move FORFEITS that turn, and play
//     continues. That includes running out of output tokens: the budget is part
//     of the team's config, so exhausting it is the team's failure, not an
//     outage. (Filing truncation under "API error" is what voided 6 of 10
//     games in the Sonnet 5 max-effort run.)
//   * [Harness.forfeitLossStreak] forfeits in a row by one team is a LOSS.
//   * Reaching [Harness.maxTurns] undecided is a DRAW.

import 'package:codenames_ai/ai/agents.dart';
import 'package:codenames_ai/ai/provider.dart';
import 'package:codenames_ai/game/game_engine.dart';
import 'package:codenames_ai/game/models.dart';

import '../boards.dart';
import 'agents_v2.dart';
import 'clue_rule_v2.dart';
import 'game_record.dart';
import 'harness.dart';
import 'harness_v2.dart';

/// One actor: a model plus the settings that are part of its identity.
class ArenaActor {
  final String configId;
  final LlmProvider provider;

  /// Max output tokens for every call this actor makes.
  final int maxTokens;
  const ArenaActor(
      {required this.configId, required this.provider, required this.maxTokens});
}

class ArenaSide {
  final String teamId;
  final ArenaActor spymaster;
  final ArenaActor operative;
  const ArenaSide(
      {required this.teamId, required this.spymaster, required this.operative});

  ArenaTeamRef get ref => ArenaTeamRef(
        teamId: teamId,
        spymasterConfigId: spymaster.configId,
        operativeConfigId: operative.configId,
      );
}

/// Records every exchange that actually reaches the wrapped provider. It sits
/// INSIDE [HarnessPolicyProvider], so what it logs is what was really sent.
class _Recorder implements LlmProvider {
  final LlmProvider inner;
  final List<ArenaCall> calls = [];
  _Recorder(this.inner);

  @override
  String get displayName => inner.displayName;

  List<ArenaCall> drain() {
    final out = List<ArenaCall>.of(calls);
    calls.clear();
    return out;
  }

  @override
  Future<LlmResponse> complete(
    List<ChatMessage> messages, {
    double? temperature,
    int? maxTokens,
    Map<String, dynamic>? jsonSchema,
    String schemaName = 'response',
  }) async {
    final sent = [
      for (final m in messages) {'role': m.role.name, 'content': m.content}
    ];
    final clock = Stopwatch()..start();
    try {
      final reply = await inner.complete(messages,
          temperature: temperature,
          maxTokens: maxTokens,
          jsonSchema: jsonSchema,
          schemaName: schemaName);
      calls.add(ArenaCall(
        messages: sent,
        maxTokens: maxTokens ?? 0,
        answer: reply.content,
        thinking: reply.reasoning ?? '',
        latencyMs: clock.elapsedMilliseconds,
        inputTokens: reply.inputTokens,
        outputTokens: reply.outputTokens,
        cachedInputTokens: reply.cachedInputTokens,
        cacheWriteTokens: reply.cacheWriteTokens,
        serviceTier: reply.serviceTier,
        servedModel: reply.servedModel,
        sentTier: reply.sentTier,
      ));
      return reply;
    } on LlmException catch (e) {
      calls.add(ArenaCall(
        messages: sent,
        maxTokens: maxTokens ?? 0,
        answer: '',
        thinking: '',
        latencyMs: clock.elapsedMilliseconds,
        error: e.message,
        fault: e.modelFault?.name,
      ));
      rethrow;
    } catch (e) {
      // Anything else a provider throws is a provider bug or a transport
      // failure it failed to wrap. The agents would file it as the MODEL's bad
      // output — a rated forfeit with no trace. Record it and surface it as a
      // provider failure instead, so the game is voided.
      calls.add(ArenaCall(
        messages: sent,
        maxTokens: maxTokens ?? 0,
        answer: '',
        thinking: '',
        latencyMs: clock.elapsedMilliseconds,
        error: 'Provider threw ${e.runtimeType}: $e',
      ));
      throw LlmException('Provider threw ${e.runtimeType}: $e');
    }
  }
}

String _name(Team t) => t == Team.red ? 'red' : 'blue';

Future<ArenaGameRecord> playArenaGame({
  required Harness harness,
  required String gameId,
  required String evalSetId,
  required EvalBoard board,
  required ArenaSide red,
  required ArenaSide blue,
  int replay = 0,
  Map<String, Map<String, dynamic>> configs = const {},
  String runId = '',
}) async {
  if (harness.guessing == Guessing.oneAtATime) {
    return _playOneAtATime(
      harness: harness,
      gameId: gameId,
      evalSetId: evalSetId,
      board: board,
      red: red,
      blue: blue,
      replay: replay,
      configs: configs,
      runId: runId,
    );
  }
  final startedAt = DateTime.now();
  final clock = Stopwatch()..start();

  _Recorder wrap(ArenaActor a) => _Recorder(a.provider);
  final recorders = {
    Team.red: (spy: wrap(red.spymaster), op: wrap(red.operative)),
    Team.blue: (spy: wrap(blue.spymaster), op: wrap(blue.operative)),
  };
  ArenaSide sideOf(Team t) => t == Team.red ? red : blue;
  LlmProvider policy(_Recorder r, ArenaActor a) =>
      HarnessPolicyProvider(r, harness, maxTokens: a.maxTokens);

  final spymasters = {
    for (final t in Team.values)
      t: SpymasterAgent(policy(recorders[t]!.spy, sideOf(t).spymaster),
          prompts: harness.prompts)
  };
  final operatives = {
    for (final t in Team.values)
      t: OperativeAgent(policy(recorders[t]!.op, sideOf(t).operative),
          prompts: harness.prompts)
  };

  var state = board.toState();
  final events = <ArenaEvent>[];
  final streak = {Team.red: 0, Team.blue: 0};
  var turns = 0;
  var seq = 0;

  ArenaOutcome? outcome;
  Team? winner;
  var endKind = '';
  var endReason = '';

  /// Records a forfeited turn; returns true if it cost [team] the game.
  bool forfeit(Team team) {
    streak[team] = streak[team]! + 1;
    if (streak[team]! < harness.forfeitLossStreak) return false;
    outcome = ArenaOutcome.win;
    winner = team.other;
    endKind = 'forfeit';
    endReason = '${team.label} forfeited ${harness.forfeitLossStreak} turns '
        'in a row.';
    return true;
  }

  void voidGame(String why) {
    outcome = ArenaOutcome.voided;
    endKind = 'api_error';
    endReason = why;
  }

  while (!state.isOver && turns < harness.maxTurns && outcome == null) {
    turns++;
    final team = state.currentTeam;
    final side = sideOf(team);

    // 1) Spymaster.
    final clueResult = await spymasters[team]!.generateClue(state, team);
    final clue = clueResult.clue;
    events.add(ArenaEvent(
      seq: ++seq,
      turn: turns,
      team: _name(team),
      role: 'spymaster',
      configId: side.spymaster.configId,
      ok: clue != null,
      clueWord: clue?.word,
      clueCount: clue?.count,
      statedReasoning: clue?.reasoning,
      error: clueResult.error,
      errorKind: clueResult.errorKind?.name,
      rejections: [for (final o in clueResult.invalidOutputs) o.error],
      calls: recorders[team]!.spy.drain(),
    ));
    if (clue == null) {
      if (clueResult.errorKind == AiErrorKind.api) {
        voidGame(clueResult.error ?? 'provider error');
        break;
      }
      if (forfeit(team)) break;
      state = GameEngine.forfeitTurn(state);
      continue;
    }
    state = GameEngine.giveClue(state, clue);

    // 2) Operative.
    final guessResult = await operatives[team]!.chooseGuesses(state, team, clue);
    final revealed = <ArenaGuess>[];
    if (!guessResult.failed) {
      for (final word in guessResult.guesses) {
        if (state.phase != Phase.awaitingGuess) break; // turn ended on a miss
        final idx = state.cards.indexWhere(
            (c) => !c.revealed && c.word.toUpperCase() == word.toUpperCase());
        if (idx < 0) continue;
        final kind = state.cards[idx].kind;
        state = GameEngine.guess(state, idx);
        revealed.add(ArenaGuess(word, kind.name, kind.team == team));
        if (state.isOver) break;
      }
    }
    events.add(ArenaEvent(
      seq: ++seq,
      turn: turns,
      team: _name(team),
      role: 'operative',
      configId: side.operative.configId,
      ok: !guessResult.failed,
      guesses: revealed,
      statedReasoning: guessResult.reasoning,
      error: guessResult.error,
      errorKind: guessResult.errorKind?.name,
      rejections: [for (final o in guessResult.invalidOutputs) o.error],
      calls: recorders[team]!.op.drain(),
    ));
    if (guessResult.failed) {
      if (guessResult.errorKind == AiErrorKind.api) {
        voidGame(guessResult.error ?? 'provider error');
        break;
      }
      if (forfeit(team)) break;
      state = GameEngine.forfeitTurn(state);
      continue;
    }

    streak[team] = 0; // a complete legal turn clears the streak
    if (!state.isOver && state.phase == Phase.awaitingGuess) {
      state = GameEngine.stopGuessing(state);
    }
  }

  if (outcome == null) {
    if (state.isOver) {
      outcome = ArenaOutcome.win;
      winner = state.winner;
      endReason = state.endReason ?? '';
      endKind =
          endReason.toLowerCase().contains('assassin') ? 'assassin' : 'agents';
    } else {
      outcome = ArenaOutcome.draw;
      endKind = 'turn_cap';
      endReason = 'No winner after ${harness.maxTurns} turns.';
    }
  }

  return ArenaGameRecord(
    gameId: gameId,
    evalSetId: evalSetId,
    boardId: board.id,
    replay: replay,
    harnessId: harness.id,
    harnessFingerprint: harness.fingerprint(),
    red: red.ref,
    blue: blue.ref,
    startingTeam: board.startingTeam,
    outcome: outcome!,
    winner: winner == null ? null : _name(winner!),
    endKind: endKind,
    endReason: endReason,
    turns: turns,
    startedAt: startedAt,
    durationMs: clock.elapsedMilliseconds,
    words: board.words,
    kinds: board.kinds,
    events: events,
    configs: configs,
    runId: runId,
  );
}

/// The game loop for one-card-at-a-time harnesses (v2 onward).
///
/// Same outcome rules as the loop above. What differs is the operative's turn:
/// one decision per call — reveal a word or stop — with each reveal applied
/// and shown back before the next decision. Both roles are given the public
/// history of every earlier turn.
///
/// A turn's FIRST decision failing is a forfeited turn, as in v1. A LATER
/// decision failing (the model has already made a legal reveal) just ends the
/// turn there: the team did move, so nothing is forfeited.
Future<ArenaGameRecord> _playOneAtATime({
  required Harness harness,
  required String gameId,
  required String evalSetId,
  required EvalBoard board,
  required ArenaSide red,
  required ArenaSide blue,
  required int replay,
  required Map<String, Map<String, dynamic>> configs,
  required String runId,
}) async {
  final prompts = harness.prompts;
  if (prompts is! ArenaPromptsV2) {
    throw ArgumentError('${harness.id}: one-at-a-time guessing needs v2 prompts');
  }
  final startedAt = DateTime.now();
  final clock = Stopwatch()..start();

  ArenaSide sideOf(Team t) => t == Team.red ? red : blue;
  final spyRec = {for (final t in Team.values) t: _Recorder(sideOf(t).spymaster.provider)};
  final opRec = {for (final t in Team.values) t: _Recorder(sideOf(t).operative.provider)};
  LlmProvider policy(_Recorder r, ArenaActor a) =>
      HarnessPolicyProvider(r, harness, maxTokens: a.maxTokens);
  final spymasters = {
    for (final t in Team.values)
      t: SpymasterV2(policy(spyRec[t]!, sideOf(t).spymaster),
          prompts: prompts, attempts: harness.attemptsPerAction)
  };
  final operatives = {
    for (final t in Team.values)
      t: OperativeV2(policy(opRec[t]!, sideOf(t).operative),
          prompts: prompts, attempts: harness.attemptsPerAction)
  };

  var state = board.toState();
  final history = <PublicTurn>[];
  final events = <ArenaEvent>[];
  final streak = {Team.red: 0, Team.blue: 0};
  var turns = 0;
  var seq = 0;

  ArenaOutcome? outcome;
  Team? winner;
  var endKind = '';
  var endReason = '';

  bool forfeit(Team team) {
    streak[team] = streak[team]! + 1;
    if (streak[team]! < harness.forfeitLossStreak) return false;
    outcome = ArenaOutcome.win;
    winner = team.other;
    endKind = 'forfeit';
    endReason = '${team.label} forfeited ${harness.forfeitLossStreak} turns '
        'in a row.';
    return true;
  }

  void voidGame(String why) {
    outcome = ArenaOutcome.voided;
    endKind = 'api_error';
    endReason = why;
  }

  while (!state.isOver && turns < harness.maxTurns && outcome == null) {
    turns++;
    final team = state.currentTeam;
    final side = sideOf(team);

    // 1) Spymaster.
    final c = await spymasters[team]!.clue(state, team, List.unmodifiable(history));
    final clue = c.clue;
    events.add(ArenaEvent(
      seq: ++seq,
      turn: turns,
      team: _name(team),
      role: 'spymaster',
      configId: side.spymaster.configId,
      ok: clue != null,
      clueWord: clue?.word,
      clueCount: clue?.count,
      targets: clue == null ? null : c.targets,
      statedReasoning: clue?.reasoning,
      error: c.error,
      errorKind: c.errorKind?.name,
      rejections: c.rejections,
      clueChecks: c.checks,
      calls: spyRec[team]!.drain(),
    ));
    if (clue == null) {
      if (c.errorKind == FailureKind.api) {
        voidGame(c.error ?? 'provider error');
        break;
      }
      history.add(PublicTurn(team: team));
      if (forfeit(team)) break;
      state = GameEngine.forfeitTurn(state);
      continue;
    }
    state = GameEngine.giveClue(state, clue, wordRuleApplied: true);
    final played = state.currentClue!; // the engine's normalised copy

    // 2) Operative: one decision at a time.
    final revealed = <ArenaGuess>[];
    final shown = <PublicReveal>[];
    final calls = <ArenaCall>[];
    final rejections = <String>[];
    String? stop, stopReasoning, error;
    FailureKind? errorKind;
    for (var step = 0; stop == null; step++) {
      final d = await operatives[team]!
          .decide(state, team, played, List.unmodifiable(history), List.unmodifiable(shown));
      calls.addAll([for (final call in opRec[team]!.drain()) call.atStep(step)]);
      rejections.addAll(d.rejections);
      if (d.failed) {
        error = d.error;
        errorKind = d.errorKind;
        stop = 'failed';
      } else if (d.stop) {
        stopReasoning = d.reasoning;
        stop = 'pass';
        state = GameEngine.stopGuessing(state);
      } else {
        final idx = state.cards.indexWhere((x) => !x.revealed && x.word == d.word);
        final kind = state.cards[idx].kind;
        state = GameEngine.guess(state, idx);
        final correct = kind.team == team;
        revealed.add(ArenaGuess(d.word!, kind.name, correct, reasoning: d.reasoning));
        shown.add(PublicReveal(d.word!, kind, reasoning: d.reasoning));
        if (state.isOver) {
          stop = 'game_over';
        } else if (state.phase != Phase.awaitingGuess) {
          stop = correct ? 'limit' : 'miss';
        }
      }
    }
    // No legal first decision: the turn is forfeited, exactly as in v1.
    final forfeited = stop == 'failed' && revealed.isEmpty;
    events.add(ArenaEvent(
      seq: ++seq,
      turn: turns,
      team: _name(team),
      role: 'operative',
      configId: side.operative.configId,
      ok: !forfeited,
      guesses: revealed,
      stop: stop,
      statedReasoning: stopReasoning,
      error: error,
      errorKind: errorKind?.name,
      rejections: rejections,
      calls: calls,
    ));
    if (stop == 'failed' && errorKind == FailureKind.api) {
      voidGame(error ?? 'provider error');
      break;
    }
    history.add(PublicTurn(
      team: team,
      clueWord: played.word,
      clueCount: played.count,
      reveals: shown,
      stopped: stop == 'pass',
      targets: c.targets,
      clueReasoning: clue.reasoning,
      stopReasoning: stopReasoning,
    ));
    if (forfeited) {
      if (forfeit(team)) break;
      state = GameEngine.forfeitTurn(state);
      continue;
    }
    streak[team] = 0; // a legal reveal clears the streak
    if (stop == 'failed') state = GameEngine.stopGuessing(state);
  }

  if (outcome == null) {
    if (state.isOver) {
      outcome = ArenaOutcome.win;
      winner = state.winner;
      endReason = state.endReason ?? '';
      endKind =
          endReason.toLowerCase().contains('assassin') ? 'assassin' : 'agents';
    } else {
      outcome = ArenaOutcome.draw;
      endKind = 'turn_cap';
      endReason = 'No winner after ${harness.maxTurns} turns.';
    }
  }

  return ArenaGameRecord(
    gameId: gameId,
    evalSetId: evalSetId,
    boardId: board.id,
    replay: replay,
    harnessId: harness.id,
    harnessFingerprint: harness.fingerprint(),
    clueTable: ClueRuleV2.tableVersion,
    red: red.ref,
    blue: blue.ref,
    startingTeam: board.startingTeam,
    outcome: outcome!,
    winner: winner == null ? null : _name(winner!),
    endKind: endKind,
    endReason: endReason,
    turns: turns,
    startedAt: startedAt,
    durationMs: clock.elapsedMilliseconds,
    words: board.words,
    kinds: board.kinds,
    events: events,
    configs: configs,
    runId: runId,
  );
}
