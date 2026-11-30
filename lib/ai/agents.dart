// AI agents that turn an LlmProvider into Codenames decisions. Pure Dart.
//
// Agents are deliberately defensive: they request constrained JSON output,
// validate it against the real rules, and re-sample a few times on malformed or
// illegal output. If the model still can't produce a legal action the turn fails
// explicitly (surfaced to the user) — there is no fabricated fallback action.

import '../game/game_engine.dart';
import '../game/models.dart';
import 'prompts.dart';
import 'provider.dart';

/// Debug provenance attached to every AI result: the exact prompt sent, the
/// model's chain-of-thought, and its raw answer text. Surfaced by debug mode.
class AiTrace {
  final List<ChatMessage> prompt;
  final String providerName;
  final String? thinking;
  final String? rawResponse;
  const AiTrace({
    required this.prompt,
    required this.providerName,
    this.thinking,
    this.rawResponse,
  });
}

/// Why an AI turn failed. Kept distinct so downstream reporting can tell a
/// provider outage apart from a model that produced unusable output — the two
/// mean opposite things when judging a model's formatting reliability.
enum AiErrorKind {
  /// The provider call itself failed (network, timeout, rate limit, quota…).
  /// Says nothing about the model's ability to follow the output contract.
  api,

  /// The model responded, but with output that couldn't be used: unparseable
  /// JSON, a rules-illegal clue, or guesses that aren't on the board.
  output,
}

/// One rejected model response: the raw output and why it was unusable.
/// Every invalid output is recorded — including ones a later retry repaired —
/// so formatting failures are countable and inspectable, never silently
/// absorbed by the retry loop.
class InvalidOutput {
  final String error; // why it was rejected (parse / rules / validation)
  final String? content; // the offending answer text, verbatim
  final String? reasoning; // the model's reasoning channel, if any
  const InvalidOutput({required this.error, this.content, this.reasoning});
}

/// Result of a spymaster turn. On success [clue] is non-null; on failure it is
/// null and [error] explains why. There is no fabricated fallback clue — a
/// failed AI turn is surfaced to the user, not papered over.
///
/// [invalidOutputs] lists every rejected response along the way (possibly
/// non-empty even on success, when a repair retry recovered the turn);
/// [attempts] is the number of model responses consumed.
class ClueResult {
  final Clue? clue;
  final String? error;
  final AiErrorKind? errorKind; // set iff this is a failure
  final AiTrace? trace;
  final List<InvalidOutput> invalidOutputs;
  final int attempts;
  const ClueResult.success(Clue this.clue,
      {this.trace, this.invalidOutputs = const [], this.attempts = 1})
      : error = null,
        errorKind = null;
  const ClueResult.failure(this.error,
      {this.errorKind, this.trace, this.invalidOutputs = const [],
      this.attempts = 0})
      : clue = null;

  bool get failed => clue == null;
}

/// Result of an operative turn: words to reveal, in order. On success [guesses]
/// is non-empty; on failure [error] is set and [guesses] is empty.
/// [invalidOutputs]/[attempts]: see [ClueResult].
class GuessResult {
  final List<String> guesses; // validated to be hidden board words
  final String? reasoning;
  final String? error;
  final AiErrorKind? errorKind; // set iff this is a failure
  final AiTrace? trace;
  final List<InvalidOutput> invalidOutputs;
  final int attempts;
  const GuessResult.success(this.guesses,
      {this.reasoning, this.trace, this.invalidOutputs = const [],
      this.attempts = 1})
      : error = null,
        errorKind = null;
  const GuessResult.failure(this.error,
      {this.errorKind, this.trace, this.invalidOutputs = const [],
      this.attempts = 0})
      : guesses = const [],
        reasoning = null;

  bool get failed => error != null;
}

/// Base completion token budget for AI calls. It's a CAP, not a target — a model
/// that concludes early stops early and stays fast. The budget must be large
/// enough for the model's native chain-of-thought to finish and then emit the
/// (compact) JSON answer; too small a cap truncates mid-thought and the answer
/// never arrives. Retries escalate this (see [_attemptBudget]); providers cap it
/// to fit the configured context window (see [ProviderConfig.contextTokens]).
const int kAiMaxTokens = 4096;

/// Per-attempt budget: each retry grants more room so a turn that truncated
/// mid-thought can complete on the next try.
int _attemptBudget(int attempt) => kAiMaxTokens + attempt * 2048;

class SpymasterAgent {
  final LlmProvider provider;
  final double temperature;

  /// Wording to play with. Defaults to the app's live prompts.
  final PromptSet prompts;

  SpymasterAgent(this.provider,
      {this.temperature = 0.7, this.prompts = const DefaultPromptSet()});

  Future<ClueResult> generateClue(GameState state, Team team) async {
    String? lastError;
    var lastErrorKind = AiErrorKind.output;
    final basePrompt = prompts.spymaster(state, team);
    AiTrace traceOf(LlmResponse? r) => AiTrace(
          prompt: basePrompt,
          providerName: provider.displayName,
          thinking: r?.reasoning,
          rawResponse: r?.content,
        );
    LlmResponse? lastReply;
    final invalidOutputs = <InvalidOutput>[];
    var attempts = 0;
    String? lastRejectedWord; // uppercased; for the perseveration guard
    void reject(LlmResponse reply, String error) {
      lastError = error;
      lastErrorKind = AiErrorKind.output;
      invalidOutputs.add(InvalidOutput(
          error: error, content: reply.content, reasoning: reply.reasoning));
    }

    // A few attempts. Every rejected response is RECORDED in invalidOutputs
    // (never silently dropped), and each retry is a repair: the model sees its
    // own rejected reply and the reason. There is no fabricated fallback clue.
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final prompt = invalidOutputs.isEmpty
            ? basePrompt
            : prompts.repair(basePrompt,
                rejectedReply: invalidOutputs.last.content,
                reason: invalidOutputs.last.error);
        final reply = await provider.complete(
          prompt,
          temperature: temperature,
          maxTokens: _attemptBudget(attempt),
          jsonSchema: prompts.clueSchema,
          schemaName: prompts.clueSchemaName,
        );
        attempts++;
        lastReply = reply;
        // Prefer the answer channel; fall back to JSON embedded in the model's
        // chain-of-thought (reasoning models sometimes leave `content` empty).
        final json = Prompts.extractJson(reply.content) ??
            (prompts.answerMayComeFromReasoning && reply.reasoning != null
                ? Prompts.extractJson(reply.reasoning!, preferLast: true)
                : null);
        if (json == null) {
          reject(reply, prompts.noJsonReason);
          continue;
        }
        final word = (json['word'] ?? '').toString().trim();
        final count = prompts.parseCount(json['count']);
        if (count == null) {
          // A bad NUMBER is its own rejection, ahead of the word rules and of
          // the perseveration guard below: keeping the same word while fixing
          // the number is the right repair, not a sign of not listening.
          reject(reply, prompts.countRejection(json['count']));
          continue;
        }
        final reasoning = json['reasoning']?.toString();
        final clue = Clue(word: word, count: count, reasoning: reasoning);
        final invalid = GameEngine.validateClue(state, clue);
        if (invalid != null) {
          // Perseveration guard: a model that answers a repair prompt by
          // RESUBMITTING the very word that was just rejected has stopped
          // listening (deepseek-r1 argued "MUG is not on the board" for six
          // straight turns in one eval game). Further identical retries only
          // burn calls — fail the turn now.
          final resubmitted = lastRejectedWord != null &&
              word.toUpperCase() == lastRejectedWord;
          lastRejectedWord = word.toUpperCase();
          reject(reply, invalid);
          if (resubmitted) {
            lastError =
                'Model resubmitted the rejected clue "$word" ($invalid)';
            break;
          }
          continue; // repair retry
        }
        return ClueResult.success(clue,
            trace: traceOf(reply),
            invalidOutputs: invalidOutputs,
            attempts: attempts);
      } on LlmException catch (e) {
        final fault = e.modelFault;
        if (fault != null) {
          // The MODEL's failure (ran out of tokens, refused, said nothing),
          // not the provider's: count it as a rejected reply and repair.
          final reason = prompts.modelFaultReason(fault);
          attempts++;
          lastError = reason;
          lastErrorKind = AiErrorKind.output;
          invalidOutputs.add(InvalidOutput(error: reason));
          continue;
        }
        lastError = e.message;
        lastErrorKind = AiErrorKind.api;
        break; // provider errors won't fix themselves on retry of same call
      } catch (e) {
        lastError = e.toString();
        lastErrorKind = AiErrorKind.output;
      }
    }
    return ClueResult.failure(lastError ?? 'Unknown error',
        errorKind: lastErrorKind,
        trace: traceOf(lastReply),
        invalidOutputs: invalidOutputs,
        attempts: attempts);
  }
}

class OperativeAgent {
  final LlmProvider provider;
  final double temperature;

  /// Wording to play with. Defaults to the app's live prompts.
  final PromptSet prompts;

  OperativeAgent(this.provider,
      {this.temperature = 0.7, this.prompts = const DefaultPromptSet()});

  Future<GuessResult> chooseGuesses(
      GameState state, Team team, Clue clue) async {
    final hidden = state.hiddenWords;
    final hiddenUpper = {for (final w in hidden) w.toUpperCase(): w};
    String? lastError;
    var lastErrorKind = AiErrorKind.output;
    final basePrompt = prompts.operative(state, team, clue);
    AiTrace traceOf(LlmResponse? r) => AiTrace(
          prompt: basePrompt,
          providerName: provider.displayName,
          thinking: r?.reasoning,
          rawResponse: r?.content,
        );
    LlmResponse? lastReply;
    final invalidOutputs = <InvalidOutput>[];
    var attempts = 0;
    void reject(LlmResponse reply, String error) {
      lastError = error;
      lastErrorKind = AiErrorKind.output;
      invalidOutputs.add(InvalidOutput(
          error: error, content: reply.content, reasoning: reply.reasoning));
    }

    // Constrained decoding limits guesses to real board words; every rejected
    // response is recorded, and each retry is a repair (see generateClue).
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final prompt = invalidOutputs.isEmpty
            ? basePrompt
            : prompts.repair(basePrompt,
                rejectedReply: invalidOutputs.last.content,
                reason: invalidOutputs.last.error);
        final reply = await provider.complete(
          prompt,
          temperature: temperature,
          maxTokens: _attemptBudget(attempt),
          jsonSchema: prompts.guessSchema(hidden),
          schemaName: prompts.guessSchemaName,
        );
        attempts++;
        lastReply = reply;
        final json = Prompts.extractJson(reply.content) ??
            (prompts.answerMayComeFromReasoning && reply.reasoning != null
                ? Prompts.extractJson(reply.reasoning!, preferLast: true)
                : null);
        if (json == null) {
          reject(reply, prompts.noJsonReason);
          continue;
        }
        final rawGuesses = json['guesses'];
        if (rawGuesses is! List) {
          reject(reply, prompts.noGuessListReason);
          continue;
        }
        if (rawGuesses.isEmpty) {
          reject(reply, prompts.emptyGuessesReason);
          continue;
        }
        final valid = <String>[];
        for (final g in rawGuesses) {
          final key = g.toString().trim().toUpperCase();
          final match = hiddenUpper[key];
          if (match != null && !valid.contains(match)) valid.add(match);
        }
        // Cap to what the rules allow this turn.
        final capped = valid.take(state.maxGuessesThisTurn).toList();
        if (capped.isEmpty) {
          reject(reply, prompts.noValidGuessesReason);
          continue; // repair retry
        }
        return GuessResult.success(capped,
            reasoning: json['reasoning']?.toString(),
            trace: traceOf(reply),
            invalidOutputs: invalidOutputs,
            attempts: attempts);
      } on LlmException catch (e) {
        final fault = e.modelFault;
        if (fault != null) {
          // See SpymasterAgent: the model's failure, so reject and repair.
          final reason = prompts.modelFaultReason(fault);
          attempts++;
          lastError = reason;
          lastErrorKind = AiErrorKind.output;
          invalidOutputs.add(InvalidOutput(error: reason));
          continue;
        }
        lastError = e.message;
        lastErrorKind = AiErrorKind.api;
        break;
      } catch (e) {
        lastError = e.toString();
        lastErrorKind = AiErrorKind.output;
      }
    }

    return GuessResult.failure(lastError ?? 'Unknown error',
        errorKind: lastErrorKind,
        trace: traceOf(lastReply),
        invalidOutputs: invalidOutputs,
        attempts: attempts);
  }
}
