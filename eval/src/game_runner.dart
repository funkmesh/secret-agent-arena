// Plays one full headless game between two model configs.
//
// Both teams are driven by the app's real SpymasterAgent / OperativeAgent, so
// the eval measures the shipped prompts + validation + fallback behaviour. The
// GameEngine remains the single rule authority — agent output is always applied
// through it, never trusted directly.

import 'dart:convert';

import 'package:secret_agent_arena/ai/agents.dart';
import 'package:secret_agent_arena/ai/provider.dart';
import 'package:secret_agent_arena/game/game_engine.dart';
import 'package:secret_agent_arena/game/models.dart';

import 'boards.dart';
import 'eval_config.dart';

class GuessRecord {
  final String word;
  final String kind; // CardKind.name
  final bool correct;
  GuessRecord(this.word, this.kind, this.correct);
  Map<String, dynamic> toJson() =>
      {'word': word, 'kind': kind, 'correct': correct};
}

class TurnRecord {
  final String team; // 'red' | 'blue'
  final String configId; // config controlling this team
  final String clueWord;
  final int clueCount;
  final String? clueReasoning; // model's stated (concise) justification for the clue
  final bool clueFallback;
  final String? clueError;
  final String? clueErrorKind; // AiErrorKind.name: 'api' | 'output'
  final String? guessReasoning; // model's stated justification for the guesses
  final bool guessFallback;
  final String? guessError;
  final String? guessErrorKind; // AiErrorKind.name: 'api' | 'output'
  final List<GuessRecord> guesses;
  // Rejected model responses this turn (parse/rules failures), INCLUDING ones
  // a repair retry recovered — invalid output is never silently absorbed.
  final int clueInvalidOutputs;
  final int guessInvalidOutputs;

  TurnRecord({
    required this.team,
    required this.configId,
    required this.clueWord,
    required this.clueCount,
    required this.clueFallback,
    required this.clueError,
    required this.guessFallback,
    required this.guessError,
    required this.guesses,
    this.clueErrorKind,
    this.guessErrorKind,
    this.clueInvalidOutputs = 0,
    this.guessInvalidOutputs = 0,
    this.clueReasoning,
    this.guessReasoning,
  });

  Map<String, dynamic> toJson() => {
        'team': team,
        'configId': configId,
        'clueWord': clueWord,
        'clueCount': clueCount,
        if (clueReasoning != null) 'clueReasoning': clueReasoning,
        'clueFallback': clueFallback,
        if (clueError != null) 'clueError': clueError,
        if (clueErrorKind != null) 'clueErrorKind': clueErrorKind,
        if (clueInvalidOutputs > 0) 'clueInvalidOutputs': clueInvalidOutputs,
        if (guessReasoning != null) 'guessReasoning': guessReasoning,
        'guessFallback': guessFallback,
        if (guessError != null) 'guessError': guessError,
        if (guessErrorKind != null) 'guessErrorKind': guessErrorKind,
        if (guessInvalidOutputs > 0) 'guessInvalidOutputs': guessInvalidOutputs,
        'guesses': [for (final g in guesses) g.toJson()],
      };
}

class GameResult {
  final String boardId;
  final String redConfigId;
  final String blueConfigId;
  final String startingTeam;
  final String? winnerTeam; // 'red' | 'blue' | null (error/timeout)
  final String? winnerConfigId;
  final String endReason;
  final bool assassinTriggered;
  final String? assassinTeam; // team that revealed the assassin
  final int turns;
  final int redFallbacks;
  final int blueFallbacks;
  final bool errored;
  final int durationMs;
  final List<TurnRecord> log;

  GameResult({
    required this.boardId,
    required this.redConfigId,
    required this.blueConfigId,
    required this.startingTeam,
    required this.winnerTeam,
    required this.winnerConfigId,
    required this.endReason,
    required this.assassinTriggered,
    required this.assassinTeam,
    required this.turns,
    required this.redFallbacks,
    required this.blueFallbacks,
    required this.errored,
    required this.durationMs,
    required this.log,
  });

  Map<String, dynamic> toJson() => {
        'boardId': boardId,
        'redConfigId': redConfigId,
        'blueConfigId': blueConfigId,
        'startingTeam': startingTeam,
        'winnerTeam': winnerTeam,
        'winnerConfigId': winnerConfigId,
        'endReason': endReason,
        'assassinTriggered': assassinTriggered,
        'assassinTeam': assassinTeam,
        'turns': turns,
        'redFallbacks': redFallbacks,
        'blueFallbacks': blueFallbacks,
        'errored': errored,
        'durationMs': durationMs,
        'log': [for (final t in log) t.toJson()],
      };
}

/// Receives one complete JSON line per trace record. Deliberately NOT an
/// [IOSink]: concurrent workers sharing an IOSink race its write/flush state
/// ("StreamSink is bound to a stream"), which killed a finished 60-game run
/// at the results-writing step. The runner supplies a callback that serializes
/// writes; games only ever hand over finished lines.
typedef TraceWriter = void Function(String jsonLine);

/// Emits one JSON line per API call — the full prompt, the model's
/// chain-of-thought, and its answer — tagged with the game/turn/role in [base].
/// Uses the [AiTrace] the agents already attach to every result, so no thinking
/// is lost even though it's otherwise only shown in the app's debug mode.
void _writeTrace(
    TraceWriter? sink, Map<String, dynamic> base, String role, AiTrace? trace) {
  if (sink == null || trace == null) return;
  final system = trace.prompt
      .where((m) => m.role == ChatRole.system)
      .map((m) => m.content)
      .join('\n\n');
  final user = trace.prompt
      .where((m) => m.role != ChatRole.system)
      .map((m) => m.content)
      .join('\n\n');
  sink(jsonEncode({
    ...base,
    'role': role,
    'provider': trace.providerName,
    'system': system,
    'user': user,
    'thinking': trace.thinking ?? '',
    'answer': trace.rawResponse ?? '',
  }));
}

/// Emits one JSON line per REJECTED model response, with the verbatim
/// offending output and the rejection reason, so formatting failures can be
/// inspected directly from the trace — not just counted.
void _writeInvalidTraces(TraceWriter? sink, Map<String, dynamic> base,
    String role, String provider, List<InvalidOutput> invalid) {
  if (sink == null) return;
  for (var i = 0; i < invalid.length; i++) {
    final o = invalid[i];
    sink(jsonEncode({
      ...base,
      'role': role,
      'provider': provider,
      'invalid': true,
      'attempt': i + 1,
      'error': o.error,
      'thinking': o.reasoning ?? '',
      'answer': o.content ?? '',
    }));
  }
}

/// Plays [board] with [redProvider] driving Red and [blueProvider] driving Blue.
///
/// By default each team's spymaster *and* operative use the same provider
/// (a homogeneous team). To pit **mixed-role teams** — a spymaster from one
/// model, an operative from another — pass [redOperativeProvider] /
/// [blueOperativeProvider]; when null they fall back to the team provider.
/// [redConfig] / [blueConfig] are used only for win attribution and labelling,
/// so a mixed team is represented by a synthetic lineup config.
///
/// If [traceSink] is set, every API call's full trace (prompt + chain-of-thought
/// + answer) is appended as a JSON line, tagged with [gameId]/turn/role.
Future<GameResult> playGame({
  required String gameId,
  required EvalBoard board,
  required EvalConfig redConfig,
  required LlmProvider redProvider,
  required EvalConfig blueConfig,
  required LlmProvider blueProvider,
  LlmProvider? redOperativeProvider,
  LlmProvider? blueOperativeProvider,
  TraceWriter? traceSink,
  int maxTurns = 60,
  bool verbose = false,
}) async {
  final started = DateTime.now();

  final spymasters = {
    Team.red: SpymasterAgent(redProvider),
    Team.blue: SpymasterAgent(blueProvider),
  };
  final operatives = {
    Team.red: OperativeAgent(redOperativeProvider ?? redProvider),
    Team.blue: OperativeAgent(blueOperativeProvider ?? blueProvider),
  };
  String configIdFor(Team t) => t == Team.red ? redConfig.id : blueConfig.id;

  var state = board.toState();
  final log = <TurnRecord>[];
  var redFallbacks = 0;
  var blueFallbacks = 0;
  var turns = 0;
  var errored = false;
  // Consecutive turns lost to fallbacks (either team). A model that answers
  // but keeps producing unusable output forfeits its turn and the game goes
  // on; this guard ends games where BOTH sides have stopped making progress,
  // so a hopeless matchup can't grind to the turn cap on failed calls.
  var consecutiveForfeits = 0;
  const maxConsecutiveForfeits = 6;

  while (!state.isOver && turns < maxTurns) {
    turns++;
    final team = state.currentTeam;
    final traceBase = <String, dynamic>{
      'gameId': gameId,
      'boardId': board.id,
      'turn': turns,
      'team': team == Team.red ? 'red' : 'blue',
      'configId': configIdFor(team),
    };

    try {
      // 1) Spymaster clue.
      final clueResult = await spymasters[team]!.generateClue(state, team);
      _writeTrace(traceSink, traceBase, 'spymaster', clueResult.trace);
      _writeInvalidTraces(traceSink, traceBase, 'spymaster',
          clueResult.trace?.providerName ?? '', clueResult.invalidOutputs);
      final clue = clueResult.clue;
      if (clue == null) {
        // No usable clue after retries (no fabricated fallback exists).
        team == Team.red ? redFallbacks++ : blueFallbacks++;
        log.add(TurnRecord(
          team: team == Team.red ? 'red' : 'blue',
          configId: configIdFor(team),
          clueWord: '(no clue)',
          clueCount: 0,
          clueFallback: true,
          clueError: clueResult.error,
          clueErrorKind: clueResult.errorKind?.name,
          clueInvalidOutputs: clueResult.invalidOutputs.length,
          guessFallback: false,
          guessError: null,
          guesses: const [],
        ));
        // An API failure means the provider is down/limited — no point playing
        // on. Unusable *output* only costs the failing team its turn, so weak
        // models still finish games and win rates stay meaningful.
        if (clueResult.errorKind == AiErrorKind.api ||
            ++consecutiveForfeits >= maxConsecutiveForfeits) {
          errored = true;
          break;
        }
        state = GameEngine.forfeitTurn(state);
        continue;
      }
      consecutiveForfeits = 0;
      state = GameEngine.giveClue(state, clue);

      // 2) Operative guesses.
      final guessResult =
          await operatives[team]!.chooseGuesses(state, team, clue);
      _writeTrace(traceSink, traceBase, 'operative', guessResult.trace);
      _writeInvalidTraces(traceSink, traceBase, 'operative',
          guessResult.trace?.providerName ?? '', guessResult.invalidOutputs);
      if (guessResult.failed) {
        team == Team.red ? redFallbacks++ : blueFallbacks++;
        if (guessResult.errorKind == AiErrorKind.api) {
          log.add(TurnRecord(
            team: team == Team.red ? 'red' : 'blue',
            configId: configIdFor(team),
            clueWord: clue.word,
            clueCount: clue.count,
            clueReasoning: clue.reasoning,
            clueFallback: false,
            clueError: null,
            clueInvalidOutputs: clueResult.invalidOutputs.length,
            guessFallback: true,
            guessError: guessResult.error,
            guessErrorKind: guessResult.errorKind?.name,
            guessInvalidOutputs: guessResult.invalidOutputs.length,
            guesses: const [],
          ));
          errored = true;
          break;
        }
        consecutiveForfeits++;
      } else {
        consecutiveForfeits = 0;
      }

      final guessRecords = <GuessRecord>[];
      for (final word in guessResult.guesses) {
        if (state.phase != Phase.awaitingGuess) break; // turn ended on a miss
        final idx = _hiddenIndexOf(state, word);
        if (idx < 0) continue; // already revealed (shouldn't happen)
        final kind = state.cards[idx].kind;
        state = GameEngine.guess(state, idx);
        final correct = kind.team == team;
        guessRecords.add(GuessRecord(word, kind.name, correct));
        if (state.isOver) break;
      }

      if (!state.isOver && state.phase == Phase.awaitingGuess) {
        if (state.guessesMade >= 1) {
          // Operative stopped short of the limit with all guesses correct.
          state = GameEngine.stopGuessing(state);
        } else {
          // No usable guess (unusable output) — the turn is forfeited.
          state = GameEngine.forfeitTurn(state);
        }
      }

      log.add(TurnRecord(
        team: team == Team.red ? 'red' : 'blue',
        configId: configIdFor(team),
        clueWord: clue.word,
        clueCount: clue.count,
        clueReasoning: clue.reasoning,
        clueFallback: false,
        clueError: null,
        clueInvalidOutputs: clueResult.invalidOutputs.length,
        guessReasoning: guessResult.reasoning,
        guessFallback: guessResult.failed,
        guessError: guessResult.error,
        guessErrorKind: guessResult.errorKind?.name,
        guessInvalidOutputs: guessResult.invalidOutputs.length,
        guesses: guessRecords,
      ));

      if (consecutiveForfeits >= maxConsecutiveForfeits) {
        errored = true;
        break;
      }

      if (verbose) {
        final g = guessRecords
            .map((r) => '${r.word}${r.correct ? '✓' : '✗'}')
            .join(' ');
        // ignore: avoid_print
        print('  ${team.label} "${clue.word}" ${clue.count} -> $g');
      }
    } catch (e) {
      // Defensive: the engine should never reject a validated agent clue, but
      // if anything throws we end the game as an error rather than hang.
      errored = true;
      log.add(TurnRecord(
        team: team == Team.red ? 'red' : 'blue',
        configId: configIdFor(team),
        clueWord: '(error)',
        clueCount: 0,
        clueFallback: true,
        clueError: e.toString(),
        guessFallback: false,
        guessError: null,
        guesses: const [],
      ));
      break;
    }
  }

  final winner = state.winner;
  String? winnerConfigId;
  if (winner != null) {
    winnerConfigId = configIdFor(winner);
  }
  final assassinTriggered =
      (state.endReason ?? '').toLowerCase().contains('assassin');
  // The assassin is revealed by the LOSING team, i.e. the winner's opponent.
  final assassinTeam = assassinTriggered && winner != null
      ? (winner.other == Team.red ? 'red' : 'blue')
      : null;

  return GameResult(
    boardId: board.id,
    redConfigId: redConfig.id,
    blueConfigId: blueConfig.id,
    startingTeam: board.startingTeam,
    winnerTeam: winner == null ? null : (winner == Team.red ? 'red' : 'blue'),
    winnerConfigId: winnerConfigId,
    endReason: state.endReason ?? (errored ? 'error' : 'turn limit reached'),
    assassinTriggered: assassinTriggered,
    assassinTeam: assassinTeam,
    turns: turns,
    redFallbacks: redFallbacks,
    blueFallbacks: blueFallbacks,
    errored: errored || winner == null,
    durationMs: DateTime.now().difference(started).inMilliseconds,
    log: log,
  );
}

int _hiddenIndexOf(GameState state, String word) {
  final upper = word.toUpperCase();
  for (var i = 0; i < state.cards.length; i++) {
    final c = state.cards[i];
    if (!c.revealed && c.word.toUpperCase() == upper) return i;
  }
  return -1;
}
