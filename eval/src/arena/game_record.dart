// The arena's unit of data: one fully traced game.
//
// A record carries everything needed to (a) rate the game, (b) replay it move
// by move, and (c) audit any single decision — every model call each actor
// made, with the exact messages sent, the answer, and whatever reasoning the
// provider returned. The heavy fields live under `events[].calls[]`; strip
// those and what is left is a compact summary suitable for a database row.

import 'clue_rule_v2.dart';
import 'ratings.dart';

const String kGameRecordSchema = 'saa.game.v1';

/// How a game ended, from the rating's point of view.
enum ArenaOutcome {
  /// One team won. Rated.
  win,

  /// Turn cap reached with no winner. Rated as half a win each.
  draw,

  /// A provider failed (outage, auth, rate limit, quota). NOT rated: it says
  /// nothing about either team. Counted for reliability reporting only.
  voided,
}

/// One request/response exchange with a model.
class ArenaCall {
  final List<Map<String, String>> messages; // exactly what was sent
  final int maxTokens;
  final String answer;
  final String thinking;
  final int latencyMs;

  /// Tokens billed for this call, as reported by the provider (output includes
  /// reasoning). Null when the provider did not say — never a made-up zero.
  final int? inputTokens;
  final int? outputTokens;

  /// Of [inputTokens], how many the provider read from its prompt cache and
  /// how many it wrote to it; and the processing tier it reported. They say
  /// what a call was billed, not how it was played. Null when not reported.
  final int? cachedInputTokens;
  final int? cacheWriteTokens;
  final String? serviceTier;

  /// The model id the provider says answered this call. A config names its
  /// model by an id that may be an alias, so this is what shows a provider
  /// changing the model behind a name part-way through a run. Null when not
  /// reported.
  final String? servedModel;

  /// On a discounted run: the tier the harness sent the call on, `standard`
  /// when it fell back or the tier was paused. Absent on a standard run.
  final String? sentTier;

  /// Set when the call itself failed: the provider's message.
  final String? error;

  /// `truncated` | `refused` | `empty` when the failure was the model's;
  /// null with a non-null [error] means a provider failure.
  final String? fault;

  /// Under one-card-at-a-time guessing (harness v2 onward): which guessing
  /// decision of the turn this call belongs to, from 0. Null otherwise.
  final int? step;

  const ArenaCall({
    required this.messages,
    required this.maxTokens,
    required this.answer,
    required this.thinking,
    required this.latencyMs,
    this.inputTokens,
    this.outputTokens,
    this.cachedInputTokens,
    this.cacheWriteTokens,
    this.serviceTier,
    this.servedModel,
    this.sentTier,
    this.error,
    this.fault,
    this.step,
  });

  ArenaCall atStep(int step) => ArenaCall(
        messages: messages,
        maxTokens: maxTokens,
        answer: answer,
        thinking: thinking,
        latencyMs: latencyMs,
        inputTokens: inputTokens,
        outputTokens: outputTokens,
        cachedInputTokens: cachedInputTokens,
        cacheWriteTokens: cacheWriteTokens,
        serviceTier: serviceTier,
        servedModel: servedModel,
        sentTier: sentTier,
        error: error,
        fault: fault,
        step: step,
      );

  Map<String, dynamic> toJson() => {
        if (step != null) 'step': step,
        'messages': messages,
        'maxTokens': maxTokens,
        'answer': answer,
        'thinking': thinking,
        'latencyMs': latencyMs,
        if (inputTokens != null) 'inputTokens': inputTokens,
        if (outputTokens != null) 'outputTokens': outputTokens,
        if (cachedInputTokens != null) 'cachedInputTokens': cachedInputTokens,
        if (cacheWriteTokens != null) 'cacheWriteTokens': cacheWriteTokens,
        if (serviceTier != null) 'serviceTier': serviceTier,
        if (servedModel != null) 'servedModel': servedModel,
        if (sentTier != null) 'sentTier': sentTier,
        if (error != null) 'error': error,
        if (fault != null) 'fault': fault,
      };
}

/// One revealed card.
class ArenaGuess {
  final String word;
  final String kind; // CardKind.name
  final bool correct;

  /// The operative's own short justification for THIS reveal (harness v2
  /// onward, where each reveal is a separate decision).
  final String? reasoning;
  const ArenaGuess(this.word, this.kind, this.correct, {this.reasoning});
  Map<String, dynamic> toJson() => {
        'word': word,
        'kind': kind,
        'correct': correct,
        if (reasoning != null) 'reasoning': reasoning,
      };
}

/// One action by one actor: a spymaster's clue or an operative's guesses.
class ArenaEvent {
  final int seq;
  final int turn;
  final String team; // 'red' | 'blue'
  final String role; // 'spymaster' | 'operative'
  final String configId;

  /// False when the actor produced no legal action and the turn was forfeited
  /// (or the game voided).
  final bool ok;
  final String? clueWord;
  final int? clueCount;
  final List<ArenaGuess> guesses;

  /// The model's own short justification, from its JSON answer.
  final String? statedReasoning;
  final String? error;
  final String? errorKind; // 'api' | 'output'

  /// Replies that were rejected along the way, with the reason for each —
  /// including ones a repair retry recovered from.
  final List<String> rejections;
  final List<ArenaCall> calls;

  /// Spymaster, harness v2 onward: the words of its own the clue points at.
  /// PRIVATE during play — never shown to the operative.
  final List<String>? targets;

  /// Operative, harness v2 onward: why the guessing ended — `pass` (chose to
  /// stop), `miss` (a wrong reveal), `limit` (used every guess), `game_over`,
  /// or `failed` (no legal decision after a legal reveal).
  final String? stop;

  /// Spymaster, harness v2 onward: every clue word the word rule was asked
  /// about, with its verdict. What a later version of the table is replayed
  /// against, and what the post-run review of refusals reads.
  final List<ClueCheck> clueChecks;

  const ArenaEvent({
    required this.seq,
    required this.turn,
    required this.team,
    required this.role,
    required this.configId,
    required this.ok,
    this.clueWord,
    this.clueCount,
    this.guesses = const [],
    this.statedReasoning,
    this.error,
    this.errorKind,
    this.rejections = const [],
    this.calls = const [],
    this.targets,
    this.stop,
    this.clueChecks = const [],
  });

  Map<String, dynamic> toJson({bool withCalls = true}) => {
        'seq': seq,
        'turn': turn,
        'team': team,
        'role': role,
        'configId': configId,
        'ok': ok,
        if (clueWord != null) 'clue': {'word': clueWord, 'count': clueCount},
        if (targets != null) 'targets': targets,
        if (role == 'operative') 'guesses': [for (final g in guesses) g.toJson()],
        if (stop != null) 'stop': stop,
        if (statedReasoning != null) 'statedReasoning': statedReasoning,
        if (error != null) 'error': error,
        if (errorKind != null) 'errorKind': errorKind,
        if (rejections.isNotEmpty) 'rejections': rejections,
        if (clueChecks.isNotEmpty)
          'clueChecks': [for (final c in clueChecks) c.toJson()],
        'callCount': calls.length,
        // Kept in the summary (which drops the calls themselves) so totals
        // survive. Emitted only when EVERY call reported: a partial sum would
        // count the silent calls as zero and understate the total — exactly
        // the made-up number this field promises never to contain.
        if (calls.isNotEmpty && calls.every((c) => c.inputTokens != null))
          'inputTokens': calls.fold<int>(0, (s, c) => s + c.inputTokens!),
        if (calls.isNotEmpty && calls.every((c) => c.outputTokens != null))
          'outputTokens': calls.fold<int>(0, (s, c) => s + c.outputTokens!),
        if (withCalls) 'calls': [for (final c in calls) c.toJson()],
      };
}

/// Who played one side.
class ArenaTeamRef {
  final String teamId;
  final String spymasterConfigId;
  final String operativeConfigId;
  const ArenaTeamRef({
    required this.teamId,
    required this.spymasterConfigId,
    required this.operativeConfigId,
  });
  Map<String, dynamic> toJson() => {
        'teamId': teamId,
        'spymaster': spymasterConfigId,
        'operative': operativeConfigId,
      };
}

class ArenaGameRecord {
  final String gameId;

  /// The `arena_run` invocation (or server-side run) this game belongs to.
  final String runId;
  final String evalSetId;
  final String boardId;

  /// 0 for the first time this pairing played this board in this orientation,
  /// 1 for the second, … Boards are replayed because models are not
  /// deterministic; every replay is another rated game.
  final int replay;
  final String harnessId;
  final String harnessFingerprint;

  /// Harness v2 onward: the version of the clue-word table
  /// (clue_families.dart) this game's clues were checked against. Not part of
  /// the fingerprint: the table may grow, the prompts may not.
  final String? clueTable;
  final ArenaTeamRef red;
  final ArenaTeamRef blue;
  final String startingTeam;
  final ArenaOutcome outcome;
  final String? winner; // 'red' | 'blue'

  /// `agents` (a team's last agent was revealed) | `assassin` | `forfeit` |
  /// `turn_cap` | `api_error`.
  final String endKind;
  final String endReason;
  final int turns;
  final DateTime startedAt;
  final int durationMs;
  final List<String> words;
  final List<String> kinds;
  final List<ArenaEvent> events;

  /// Config fingerprint -> readable description (label, model, settings,
  /// thinking fidelity), so a record explains its own ids.
  final Map<String, Map<String, dynamic>> configs;

  const ArenaGameRecord({
    required this.gameId,
    required this.evalSetId,
    required this.boardId,
    required this.replay,
    required this.harnessId,
    required this.harnessFingerprint,
    this.clueTable,
    required this.red,
    required this.blue,
    required this.startingTeam,
    required this.outcome,
    required this.winner,
    required this.endKind,
    required this.endReason,
    required this.turns,
    required this.startedAt,
    required this.durationMs,
    required this.words,
    required this.kinds,
    required this.events,
    this.configs = const {},
    this.runId = '',
  });

  /// This game as rating input, or null if it must not be rated.
  RatedGame? toRatedGame() {
    if (outcome == ArenaOutcome.voided) return null;
    return RatedGame(
      teamA: red.teamId,
      teamB: blue.teamId,
      aStarts: startingTeam == 'red',
      score: outcome == ArenaOutcome.draw ? 0.5 : (winner == 'red' ? 1 : 0),
    );
  }

  /// [withCalls] false gives the compact summary (no prompts or reasoning).
  Map<String, dynamic> toJson({bool withCalls = true}) => {
        'schema': kGameRecordSchema,
        'gameId': gameId,
        if (runId.isNotEmpty) 'runId': runId,
        'evalSet': evalSetId,
        'boardId': boardId,
        'replay': replay,
        'harness': {
          'id': harnessId,
          'fingerprint': harnessFingerprint,
          if (clueTable != null) 'clueTable': clueTable,
        },
        'red': red.toJson(),
        'blue': blue.toJson(),
        if (configs.isNotEmpty) 'configs': configs,
        'startingTeam': startingTeam,
        'outcome': outcome.name,
        'winner': winner,
        'endKind': endKind,
        'endReason': endReason,
        'turns': turns,
        'startedAt': startedAt.toUtc().toIso8601String(),
        'durationMs': durationMs,
        'board': {'words': words, 'kinds': kinds},
        'events': [for (final e in events) e.toJson(withCalls: withCalls)],
      };
}
