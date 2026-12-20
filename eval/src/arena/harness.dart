// A harness is everything about HOW a game is played that is not the model and
// not the board: the wording, the output contract, the retry policy, the turn
// cap. Ratings are scoped to one harness, so each is pinned by a fingerprint.
//
// The policies below are deliberately UNIFORM across providers. A survey of 18
// provider APIs (arena/PROVIDERS.md) found no server-side feature that behaves
// the same everywhere:
//
//   * Structured output: json_object-only at some labs, incompatible with
//     streaming at one host, silently disables reasoning output at another,
//     "may return invalid JSON" in thinking mode at a fourth. The one contract
//     available everywhere is a prompt that asks for JSON plus client-side
//     validation with a repair retry — which is also the path with the clean
//     record (Anthropic models have only ever run this way: 0 invalid outputs
//     in the 194 frontier-model turns recorded with invalid-output accounting).
//   * Temperature: rejected outright by several current reasoning models and
//     ignored by others. Every model plays at its provider default.
//   * Max output tokens: part of a team's CONFIG (like its model id), applied
//     to every call. The app's agents ask for a growing 4k/6k/8k budget per
//     attempt; some providers honour that and some ignore it, which would make
//     play differ by provider under one fingerprint.
//
// Asking each provider for whatever it happens to support would make the
// harness differ per provider — the opposite of a constant measuring stick.

import 'dart:convert';

import 'package:secret_agent_arena/ai/prompts.dart';
import 'package:secret_agent_arena/ai/provider.dart';
import 'package:secret_agent_arena/game/game_engine.dart';
import 'package:secret_agent_arena/game/models.dart';
import 'package:crypto/crypto.dart';

import '../boards.dart';
import 'harness_v1.dart';
import 'harness_v2.dart';

/// How an operative's turn is played.
enum Guessing {
  /// The operative commits its whole ordered list of guesses in one move
  /// (harness v1).
  wholeList,

  /// One card at a time: the operative sees each reveal before deciding
  /// whether to reveal another or stop (harness v2 onward).
  oneAtATime,
}

class Harness {
  /// Recorded on every game; part of a leaderboard's scope.
  final String id;
  final PromptSet prompts;

  /// Model responses allowed per action (first try + repair retries) before
  /// the turn is forfeited. Mirrors the agents' loop; pinned by a behavioural
  /// test, since the fingerprint cannot see inside lib/ai/agents.dart.
  final int attemptsPerAction;

  /// Turn cap. A game still undecided here is a draw.
  final int maxTurns;

  /// A team whose OWN turns are forfeited this many times in a row loses by
  /// forfeit. A model that cannot produce a legal move should lose, not drag
  /// the game to the turn cap or have it thrown away as an error.
  final int forfeitLossStreak;

  /// Never send a server-side JSON schema / response_format (see file header).
  final bool sendsSchema;

  /// Never send a sampling temperature (see file header).
  final bool sendsTemperature;

  /// How the operative's turn is played. Decides which game loop runs.
  final Guessing guessing;

  /// Model-facing text this harness adds beyond what [fingerprint] renders
  /// through the [PromptSet] interface (v2's history and one-card decisions).
  /// Null for v1, whose fingerprint must never move.
  final List<String> Function()? extraFingerprintParts;

  const Harness({
    required this.id,
    required this.prompts,
    required this.attemptsPerAction,
    required this.maxTurns,
    required this.forfeitLossStreak,
    required this.sendsSchema,
    required this.sendsTemperature,
    this.guessing = Guessing.wholeList,
    this.extraFingerprintParts,
  });

  Map<String, dynamic> get policy => {
        'attemptsPerAction': attemptsPerAction,
        'maxTurns': maxTurns,
        'forfeitLossStreak': forfeitLossStreak,
        'sendsSchema': sendsSchema,
        'sendsTemperature': sendsTemperature,
        // The max-output-tokens value comes from the team's config and is
        // applied to every call; the agents' per-attempt 4k/6k/8k ladder is
        // not used. See HarnessPolicyProvider.
        'maxTokens': 'from-config',
        'answerFromReasoning': prompts.answerMayComeFromReasoning,
        // Absent for v1, so its published fingerprint is unchanged.
        if (guessing != Guessing.wholeList) 'guessing': guessing.name,
      };

  /// SHA-256 over what this harness actually puts in front of a model: the
  /// prompts rendered for fixed positions, the schemas, and the policy. Any
  /// edit that could change play moves it.
  String fingerprint() {
    final board = _fixtureBoard;
    final opening = board.toState();
    final first = opening.currentTeam;

    // After a clue, so count-dependent operative wording is covered.
    const clue = Clue(word: 'ORCHARD', count: 2);
    final mid = GameEngine.giveClue(opening, clue);

    // Late game: every bystander already revealed, so the spymaster prompt
    // renders an empty category. Both are positions a real game reaches.
    final late = GameState(
      cards: [
        for (final c in opening.cards)
          c.kind == CardKind.bystander ? c.copyWith(revealed: true) : c
      ],
      startingTeam: opening.startingTeam,
      currentTeam: opening.currentTeam,
      phase: opening.phase,
      log: opening.log,
    );
    final lateClued = GameEngine.giveClue(late, clue);

    // Typed, not `List`: enum `.name` is an extension getter and cannot be
    // resolved on a dynamic receiver (it throws at runtime, unseen by analysis).
    String render(List<ChatMessage> msgs) =>
        msgs.map((m) => '${m.role.name}\n${m.content}').join('\n--message--\n');

    final parts = <String>[
      id,
      prompts.id,
      jsonEncode(policy),
      prompts.clueSchemaName,
      prompts.guessSchemaName,
      jsonEncode(prompts.clueSchema),
      jsonEncode(prompts.guessSchema(opening.hiddenWords)),
      render(prompts.spymaster(opening, first)),
      render(prompts.spymaster(opening, first.other)),
      render(prompts.operative(mid, first, clue)),
      render(prompts.spymaster(late, first)),
      render(prompts.operative(lateClued, first, clue)),
      // The retry turn and every reason the agents can give are model-facing
      // text too, so they are fingerprinted like the prompts.
      for (final reason in [
        prompts.noJsonReason,
        prompts.noGuessListReason,
        prompts.noValidGuessesReason,
        prompts.emptyGuessesReason,
        for (final fault in ModelFault.values) prompts.modelFaultReason(fault),
        for (final raw in <Object?>[null, 0, -1, 10, 2.7, 'many'])
          prompts.countRejection(raw),
      ])
        render(prompts.repair(prompts.spymaster(opening, first),
            rejectedReply: '{"word":"X"}', reason: reason)),
      render(prompts.repair(prompts.spymaster(opening, first),
          rejectedReply: '', reason: prompts.noJsonReason)),
      // Which raw numbers are accepted is part of the contract.
      jsonEncode([
        for (final raw in <Object?>[null, 0, 1, 9, 10, -1, 2.0, 2.7, '3', 'many'])
          prompts.parseCount(raw),
      ]),
      ...?extraFingerprintParts?.call(),
    ];
    // Length-prefix every part so the encoding is unambiguous whatever the
    // prompt text happens to contain.
    final framed = parts.map((p) => '${p.length}:$p').join('\n');
    return sha256.convert(utf8.encode(framed)).toString();
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'prompts': prompts.id,
        'fingerprint': fingerprint(),
        ...policy,
      };
}

/// Makes a harness's request policy REAL rather than declared: wraps any
/// provider and withholds the schema and/or temperature the agents would
/// otherwise pass through. Every arena game plays through one of these, so no
/// provider implementation can opt itself out of the uniform contract.
class HarnessPolicyProvider implements LlmProvider {
  final LlmProvider inner;
  final Harness harness;

  /// Max output tokens for every call, taken from the team's config.
  final int maxTokens;

  const HarnessPolicyProvider(this.inner, this.harness,
      {required this.maxTokens});

  @override
  String get displayName => inner.displayName;

  @override
  Future<LlmResponse> complete(
    List<ChatMessage> messages, {
    double? temperature,
    int? maxTokens,
    Map<String, dynamic>? jsonSchema,
    String schemaName = 'response',
  }) =>
      inner.complete(
        messages,
        temperature: harness.sendsTemperature ? temperature : null,
        // The config's value, not the per-attempt value the agent asked for.
        maxTokens: this.maxTokens,
        jsonSchema: harness.sendsSchema ? jsonSchema : null,
        schemaName: schemaName,
      );
}

/// The harness every v1 leaderboard is played under.
const Harness kHarnessV1 = Harness(
  id: 'arena-v1',
  prompts: ArenaPromptsV1(),
  attemptsPerAction: 3,
  maxTurns: 40,
  forfeitLossStreak: 3,
  sendsSchema: false,
  sendsTemperature: false,
);

/// The harness every v2 leaderboard is played under: one-card-at-a-time
/// guessing, public history for both roles, declared targets, neutral guessing
/// guidance. See harness_v2.dart.
const Harness kHarnessV2 = Harness(
  id: 'arena-v2',
  prompts: ArenaPromptsV2(),
  attemptsPerAction: 3,
  maxTurns: 40,
  forfeitLossStreak: 3,
  sendsSchema: false,
  sendsTemperature: false,
  guessing: Guessing.oneAtATime,
  extraFingerprintParts: arenaV2FingerprintParts,
);

const List<Harness> kHarnesses = [kHarnessV1, kHarnessV2];

Harness? harnessById(String id) {
  for (final h in kHarnesses) {
    if (h.id == id) return h;
  }
  return null;
}

/// A fixed, hand-written position for fingerprinting — NOT one of the eval
/// boards, so the fingerprint cannot be moved by (or entangled with) a set.
const EvalBoard _fixtureBoard = EvalBoard(
  id: 'fingerprint-fixture',
  words: [
    'APPLE', 'BREAD', 'CHAIR', 'DOOR', 'EAGLE', 'FLAME', 'GRAPE', 'HOUSE',
    'IGLOO', 'JUICE', 'KNIFE', 'LEMON', 'MOUSE', 'NURSE', 'OCEAN', 'PIANO',
    'QUEEN', 'RIVER', 'STONE', 'TIGER', 'UNCLE', 'VIOLIN', 'WAGON', 'XRAY',
    'YACHT',
  ],
  kinds: [
    'redAgent', 'redAgent', 'redAgent', 'redAgent', 'redAgent', 'redAgent',
    'redAgent', 'redAgent', 'redAgent', 'blueAgent', 'blueAgent', 'blueAgent',
    'blueAgent', 'blueAgent', 'blueAgent', 'blueAgent', 'blueAgent',
    'bystander', 'bystander', 'bystander', 'bystander', 'bystander',
    'bystander', 'bystander', 'assassin',
  ],
  startingTeam: 'red',
);
