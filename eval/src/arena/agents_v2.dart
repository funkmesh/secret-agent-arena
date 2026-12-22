// The two actors of a harness-v2 game: a spymaster that gives a clue and names
// its targets, and an operative that makes ONE guessing decision at a time.
//
// These live with the arena, not in lib/ai/agents.dart: how a rated v2 game is
// played must not move when the app's agents evolve. The repair loop is the
// same shape as v1's — every rejected reply is recorded, each retry shows the
// model its own rejected reply and the reason, and there is never a fabricated
// fallback move.

import 'package:secret_agent_arena/ai/provider.dart';
import 'package:secret_agent_arena/game/models.dart';

import 'clue_rule_v2.dart';
import 'harness_v2.dart';

/// Why an action failed: the provider (the game is voided) or the model's
/// output (the turn is lost).
enum FailureKind { api, output }

class ClueDecision {
  final Clue? clue;

  /// The team's own hidden agents the spymaster said the clue points at, in
  /// board spelling. Exactly `clue.count` of them.
  final List<String> targets;
  final String? error;
  final FailureKind? errorKind;
  final List<String> rejections;

  /// Every clue word the word rule was asked about this turn, in order, with
  /// its verdict — the refused ones and the accepted one alike.
  final List<ClueCheck> checks;
  const ClueDecision.ok(Clue this.clue, this.targets, this.rejections,
      [this.checks = const []])
      : error = null,
        errorKind = null;
  const ClueDecision.failed(this.error, this.errorKind, this.rejections,
      [this.checks = const []])
      : clue = null,
        targets = const [];
  bool get failed => clue == null;
}

class GuessDecision {
  /// The word to reveal, in board spelling; null when [stop] or failed.
  final String? word;
  final bool stop;
  final String? reasoning;
  final String? error;
  final FailureKind? errorKind;
  final List<String> rejections;
  const GuessDecision.reveal(String this.word, this.reasoning, this.rejections)
      : stop = false,
        error = null,
        errorKind = null;
  const GuessDecision.stop(this.reasoning, this.rejections)
      : word = null,
        stop = true,
        error = null,
        errorKind = null;
  const GuessDecision.failed(this.error, this.errorKind, this.rejections)
      : word = null,
        stop = false,
        reasoning = null;
  bool get failed => error != null;
}

/// Runs one action's attempts. [parse] returns the result, or throws
/// [_Rejected] with the reason to show the model on the repair turn.
class _Rejected implements Exception {
  final String reason;

  /// Stop retrying now (the model resubmitted what was just rejected).
  final bool giveUp;
  const _Rejected(this.reason, {this.giveUp = false});
}

Future<({T? value, String? error, FailureKind? kind, List<String> rejections})>
    _attempt<T>({
  required LlmProvider provider,
  required ArenaPromptsV2 prompts,
  required int attempts,
  required List<ChatMessage> base,
  required Map<String, dynamic> schema,
  required String schemaName,
  required T Function(Map<String, dynamic> json) parse,
}) async {
  final rejections = <String>[];
  String? lastReply;
  String? lastError;
  var kind = FailureKind.output;
  for (var attempt = 0; attempt < attempts; attempt++) {
    final prompt = rejections.isEmpty
        ? base
        : prompts.repair(base, rejectedReply: lastReply, reason: rejections.last);
    try {
      final reply = await provider.complete(prompt,
          jsonSchema: schema, schemaName: schemaName);
      lastReply = reply.content;
      final json = extractJsonV2(reply.content);
      if (json == null) {
        rejections.add(prompts.noJsonReason);
        lastError = prompts.noJsonReason;
        continue;
      }
      try {
        return (value: parse(json), error: null, kind: null, rejections: rejections);
      } on _Rejected catch (r) {
        rejections.add(r.reason);
        lastError = r.reason;
        if (r.giveUp) break;
      }
    } on LlmException catch (e) {
      final fault = e.modelFault;
      if (fault == null) {
        // A provider failure will not fix itself on a retry of the same call.
        return (value: null, error: e.message, kind: FailureKind.api, rejections: rejections);
      }
      // The MODEL's failure (ran out of tokens, refused, said nothing).
      final reason = prompts.modelFaultReason(fault);
      rejections.add(reason);
      lastError = reason;
      lastReply = null;
    }
  }
  return (value: null, error: lastError ?? 'Unknown error', kind: kind, rejections: rejections);
}

class SpymasterV2 {
  final LlmProvider provider;
  final ArenaPromptsV2 prompts;
  final int attempts;
  const SpymasterV2(this.provider, {required this.prompts, required this.attempts});

  Future<ClueDecision> clue(
      GameState state, Team team, List<PublicTurn> history) async {
    final own = {
      for (final c in state.cards)
        if (!c.revealed && c.kind.team == team) c.word.toUpperCase(): c.word
    };
    String? lastRejectedWord;
    final checks = <ClueCheck>[];
    final r = await _attempt<(Clue, List<String>)>(
      provider: provider,
      prompts: prompts,
      attempts: attempts,
      base: prompts.spymasterTurn(state, team, history),
      schema: prompts.clueSchema,
      schemaName: prompts.clueSchemaName,
      parse: (json) {
        final word = (json['word'] ?? '').toString().trim();
        final count = prompts.parseCount(json['count']);
        // A bad NUMBER is its own rejection, ahead of the word rules: keeping
        // the word while fixing the number is the right repair.
        if (count == null) throw _Rejected(prompts.countRejection(json['count']));
        final clue =
            Clue(word: word, count: count, reasoning: json['reasoning']?.toString());
        // One token of letters: the published "one word" rule, and all the
        // spelling this harness looks at.
        if (!RegExp(r'^[A-Za-z]+$').hasMatch(word)) {
          throw _Rejected(prompts.clueShapeReason);
        }
        final card = ClueRuleV2.blockedIn(word, state);
        checks.add(ClueCheck(word.toUpperCase(), card));
        if (card != null) {
          final invalid = prompts.clueBlockedReason(word, card);
          // Resubmitting the very word that was just rejected means the model
          // has stopped listening; further retries only burn calls.
          final again = lastRejectedWord == word.toUpperCase();
          lastRejectedWord = word.toUpperCase();
          throw _Rejected(
              again ? 'Model resubmitted the rejected clue "$word" ($invalid)' : invalid,
              giveUp: again);
        }
        final raw = json['targets'];
        if (raw is! List) throw _Rejected(prompts.noTargetsReason);
        final targets = <String>[], bad = <String>[];
        for (final t in raw) {
          final match = own[t.toString().trim().toUpperCase()];
          if (match == null || targets.contains(match)) {
            bad.add(t.toString());
          } else {
            targets.add(match);
          }
        }
        if (bad.isNotEmpty) throw _Rejected(prompts.targetsNotOwnReason(bad));
        if (targets.length != count) {
          throw _Rejected(prompts.targetsCountReason(count, targets.length));
        }
        return (clue, targets);
      },
    );
    final v = r.value;
    return v == null
        ? ClueDecision.failed(r.error, r.kind, r.rejections, checks)
        : ClueDecision.ok(v.$1, v.$2, r.rejections, checks);
  }
}

class OperativeV2 {
  final LlmProvider provider;
  final ArenaPromptsV2 prompts;
  final int attempts;
  const OperativeV2(this.provider, {required this.prompts, required this.attempts});

  /// One decision under [clue]: reveal a word, or stop. [thisTurn] is what has
  /// been revealed so far this turn; when it is empty, stopping is not allowed.
  Future<GuessDecision> decide(GameState state, Team team, Clue clue,
      List<PublicTurn> history, List<PublicReveal> thisTurn) async {
    final hidden = {for (final w in state.hiddenWords) w.toUpperCase(): w};
    final r = await _attempt<GuessDecision>(
      provider: provider,
      prompts: prompts,
      attempts: attempts,
      base: prompts.operativeDecision(state, team, clue, history, thisTurn),
      schema: prompts.guessSchema(state.hiddenWords),
      schemaName: prompts.guessSchemaName,
      parse: (json) {
        final reasoning = json['reasoning']?.toString();
        final stop = json['stop'] == true;
        final raw = json['guess'];
        final guess = raw == null ? '' : raw.toString().trim();
        if (stop && guess.isNotEmpty) throw _Rejected(prompts.bothDecisionReason);
        if (stop) {
          if (thisTurn.isEmpty) throw _Rejected(prompts.stopBeforeFirstReason);
          return GuessDecision.stop(reasoning, const []);
        }
        if (guess.isEmpty) throw _Rejected(prompts.noDecisionReason);
        final match = hidden[guess.toUpperCase()];
        if (match == null) throw _Rejected(prompts.notOnBoardReason(guess));
        return GuessDecision.reveal(match, reasoning, const []);
      },
    );
    final v = r.value;
    if (v == null) return GuessDecision.failed(r.error, r.kind, r.rejections);
    return v.stop
        ? GuessDecision.stop(v.reasoning, r.rejections)
        : GuessDecision.reveal(v.word!, v.reasoning, r.rejections);
  }
}
