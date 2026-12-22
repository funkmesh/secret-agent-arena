// Harness v1 is the constant every v1 rating is measured against. These tests
// are the tripwire that keeps it constant:
//
//   * the FINGERPRINT pins everything the harness puts in front of a model
//     (rendered prompts, schemas, policy);
//   * the BEHAVIOURAL tests pin what a fingerprint cannot see, because it lives
//     in lib/ai/agents.dart: how many attempts an action gets, and that the
//     arena's narrower clue-number rule is actually enforced.
//
// If one of these fails you changed how rated games are played. Do not update
// the golden value to make it pass — add a new harness version instead, which
// starts a new leaderboard and leaves every published rating valid.
//
// HARNESS v1 IS FROZEN. The first rated games under it (run ci-validate-1,
// 2026-09-21) are published, so the golden value below may never change again.
// Before that point it was re-pinned a few times, legitimately, as reviews
// found real defects — the operative prompt contradicting the engine, the
// forfeit rule, the wording a model sees after running out of tokens, and the
// rule that a draft found in the thinking text is never played. That
// pre-launch window is closed. A change now is a new harness version.

import 'package:secret_agent_arena/ai/agents.dart';
import 'package:secret_agent_arena/ai/prompts.dart';
import 'package:secret_agent_arena/ai/provider.dart';
import 'package:secret_agent_arena/game/game_engine.dart';
import 'package:secret_agent_arena/game/models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/eval_sets.dart';
import '../eval/src/arena/harness.dart';
import '../eval/src/arena/harness_v1.dart';

/// Golden fingerprint of harness v1. See the file header before touching this.
const _v1Fingerprint =
    'bd69f228fce32369f96cf90a825631bd5118ec6b8e551d8c400b4cbc360acc02';

/// Replies with each of [replies] in turn (repeating the last), counting calls
/// and remembering what it was sent.
class _Scripted implements LlmProvider {
  final List<String> replies;
  int calls = 0;
  final List<List<ChatMessage>> prompts = [];
  final List<Map<String, dynamic>?> schemas = [];
  final List<double?> temperatures = [];
  final List<int?> maxTokens = [];
  final List<String> schemaNames = [];
  _Scripted(this.replies);

  @override
  String get displayName => 'scripted';

  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
      {double? temperature,
      int? maxTokens,
      Map<String, dynamic>? jsonSchema,
      String schemaName = 'response'}) async {
    prompts.add(messages);
    schemas.add(jsonSchema);
    temperatures.add(temperature);
    this.maxTokens.add(maxTokens);
    schemaNames.add(schemaName);
    final reply = replies[calls < replies.length ? calls : replies.length - 1];
    calls++;
    return LlmResponse(content: reply);
  }
}

/// Harness v1's prompts with exactly one optional deviation, and the SAME id —
/// used to prove the fingerprint reacts to wording rather than to an id.
class _Tweaked extends ArenaPromptsV1 {
  final String? emptyReason;
  final String repairSuffix;
  final bool acceptZero;
  const _Tweaked(
      {this.emptyReason, this.repairSuffix = '', this.acceptZero = false});

  @override
  String get emptyGuessesReason => emptyReason ?? super.emptyGuessesReason;

  @override
  int? parseCount(Object? raw) =>
      acceptZero && raw == 0 ? 0 : super.parseCount(raw);

  @override
  List<ChatMessage> repair(List<ChatMessage> base,
      {required String? rejectedReply, required String reason}) {
    final msgs = super.repair(base, rejectedReply: rejectedReply, reason: reason);
    if (repairSuffix.isEmpty) return msgs;
    return [
      ...msgs.take(msgs.length - 1),
      ChatMessage.user(msgs.last.content + repairSuffix),
    ];
  }
}

void main() {
  final board = loadEvalSet('small-v1').boards.first;
  GameState opening() => board.toState();

  group('fingerprint', () {
    test('harness v1 matches its golden fingerprint (the harness is frozen)',
        () {
      expect(kHarnessV1.fingerprint(), _v1Fingerprint,
          reason: 'Harness v1 changed. Every rating earned under it would '
              'silently stop being comparable. Revert, or ship the change as '
              'a new harness version with its own leaderboard.');
    });

    test('is stable across calls', () {
      expect(kHarnessV1.fingerprint(), kHarnessV1.fingerprint());
    });

    test('moves when the policy moves', () {
      const tweaked = Harness(
        id: 'arena-v1',
        prompts: ArenaPromptsV1(),
        attemptsPerAction: 3,
        maxTurns: 41, // only difference
        forfeitLossStreak: 3,
        sendsSchema: false,
        sendsTemperature: false,
      );
      expect(tweaked.fingerprint(), isNot(kHarnessV1.fingerprint()));
    });

    test('moves when any model-facing wording moves — same ids throughout',
        () {
      Harness withPrompts(PromptSet p) => Harness(
            id: 'arena-v1',
            prompts: p,
            attemptsPerAction: 3,
            maxTurns: 40,
            forfeitLossStreak: 3,
            sendsSchema: false,
            sendsTemperature: false,
          );
      final base = kHarnessV1.fingerprint();
      // Sanity: an untouched subclass reproduces the golden value, so each
      // difference below is caused by the one override and nothing else.
      expect(withPrompts(const _Tweaked()).fingerprint(), base);
      expect(withPrompts(const _Tweaked(emptyReason: 'x')).fingerprint(),
          isNot(base));
      expect(withPrompts(const _Tweaked(repairSuffix: '!')).fingerprint(),
          isNot(base));
      expect(withPrompts(const _Tweaked(acceptZero: true)).fingerprint(),
          isNot(base));
    });

    test('is looked up by id', () {
      expect(harnessById('arena-v1'), same(kHarnessV1));
      expect(harnessById('arena-v0'), isNull);
    });
  });

  group('wording', () {
    const p = ArenaPromptsV1();

    test('never names the commercial board game', () {
      final state = opening();
      final team = state.currentTeam;
      const clue = Clue(word: 'ORCHARD', count: 2);
      final afterClue = GameEngine.giveClue(state, clue);
      final everything = [
        ...p.spymaster(state, team),
        ...p.operative(afterClue, team, clue),
      ].map((m) => m.content).join('\n') +
          p.clueSchemaName +
          p.guessSchemaName +
          p.id;
      expect(everything.toLowerCase(), isNot(contains('codename')));
    });

    test('spymaster sees the whole key; operative sees none of it', () {
      final state = opening();
      final team = state.currentTeam;
      final spy = p.spymaster(state, team).map((m) => m.content).join('\n');
      final assassin =
          state.cards.firstWhere((c) => c.kind == CardKind.assassin).word;
      expect(spy, contains('ASSASSIN — pointing here loses the game instantly: '
          '$assassin'));

      // The real property: the operative's WHOLE prompt (system + user) must
      // not depend on the hidden key at all. Swap which card is the assassin
      // and which is a bystander — same words, same counts, different key —
      // and the prompt has to come out byte-identical. A leak through either
      // message, or through word ordering, would break this.
      const clue = Clue(word: 'ORCHARD', count: 2);
      String render(GameState s) => p
          .operative(GameEngine.giveClue(s, clue), team, clue)
          .map((m) => m.content)
          .join('\n--\n');

      final a = state.cards.indexWhere((c) => c.kind == CardKind.assassin);
      final b = state.cards.indexWhere((c) => c.kind == CardKind.bystander);
      final swapped = [...state.cards];
      swapped[a] = BoardCard(word: state.cards[a].word, kind: CardKind.bystander);
      swapped[b] = BoardCard(word: state.cards[b].word, kind: CardKind.assassin);
      final other = GameState(
        cards: swapped,
        startingTeam: state.startingTeam,
        currentTeam: state.currentTeam,
        phase: state.phase,
        log: state.log,
      );

      expect(render(other), render(state));
      for (final c in state.cards) {
        expect(render(state), contains(c.word));
      }
    });

    test('both roles are told the rules, and the operative must guess', () {
      final state = opening();
      final team = state.currentTeam;
      const clue = Clue(word: 'ORCHARD', count: 2);
      final spy = p.spymaster(state, team).first.content;
      final op =
          p.operative(GameEngine.giveClue(state, clue), team, clue).first.content;
      for (final prompt in [spy, op]) {
        expect(prompt, contains('=== HOW THE GAME WORKS ==='));
        expect(prompt, contains('The first team to have all of its agents '
            'revealed wins.'));
        expect(prompt, contains('scores that card for the other team'));
      }
      expect(op, contains('AT LEAST ONE word every turn'));
    });

    test('the situation label does not contradict itself', () {
      final state = opening();
      final prompts = [
        p.spymaster(state, state.currentTeam).first.content,
        p.spymaster(state, state.currentTeam.other).first.content,
      ];
      for (final s in prompts) {
        expect(s, isNot(contains('BEHIND or tied')));
        expect(s, isNot(contains('AHEAD or even')));
      }
      expect(prompts.join(), contains('BEHIND — consider tempo'));
      expect(prompts.join(), contains('AHEAD or level — favour safe clues'));
    });

    test('the clue number is 1–9 in the rules, the schema and the validator',
        () {
      final state = opening();
      final spy = p.spymaster(state, state.currentTeam).first.content;
      expect(spy, contains('whole number from 1 to 9'));
      expect(spy, isNot(contains('unlimited')));
      expect(
          ((p.clueSchema['properties'] as Map)['count'] as Map)['enum'],
          [1, 2, 3, 4, 5, 6, 7, 8, 9]);
      // Accepted: anything that is unambiguously a whole number in range.
      expect(p.parseCount(1), 1);
      expect(p.parseCount(9), 9);
      expect(p.parseCount(2.0), 2);
      expect(p.parseCount('3'), 3);
      // Rejected — including everything the app would quietly read as 1.
      for (final raw in <Object?>[null, 0, -1, 10, 2.7, 0.9, 'many', '', true]) {
        expect(p.parseCount(raw), isNull, reason: 'raw=$raw');
      }
      // The rejection reports what was actually sent.
      expect(p.countRejection(0.9), contains('0.9'));
      expect(p.countRejection('many'), contains('many'));
      expect(p.countRejection(null), contains('no count'));
    });
  });

  group('behaviour the fingerprint cannot see', () {
    test('an action gets exactly attemptsPerAction tries, then is forfeited',
        () async {
      final garbage = _Scripted(['this is not json']);
      final state = opening();
      final result = await SpymasterAgent(garbage,
              prompts: kHarnessV1.prompts)
          .generateClue(state, state.currentTeam);
      expect(result.failed, isTrue);
      expect(result.errorKind, AiErrorKind.output);
      expect(garbage.calls, kHarnessV1.attemptsPerAction);

      const clue = Clue(word: 'ORCHARD', count: 2);
      final guessing = _Scripted(['still not json']);
      final guesses = await OperativeAgent(guessing,
              prompts: kHarnessV1.prompts)
          .chooseGuesses(
              GameEngine.giveClue(state, clue), state.currentTeam, clue);
      expect(guesses.failed, isTrue);
      expect(guessing.calls, kHarnessV1.attemptsPerAction);
    });

    test('a zero clue is rejected and repaired under the arena rules',
        () async {
      // The app accepts 0 ("none of my words"); the arena does not — recorded
      // games only ever used it to dodge giving a clue.
      final provider = _Scripted([
        '{"reasoning":"nothing is safe","word":"NOCLUE","count":0}',
        '{"reasoning":"fruit trees","word":"ORCHARD","count":2}',
      ]);
      final state = opening();
      final result = await SpymasterAgent(provider,
              prompts: kHarnessV1.prompts)
          .generateClue(state, state.currentTeam);
      expect(result.failed, isFalse);
      expect(result.clue!.word.toUpperCase(), 'ORCHARD');
      expect(result.invalidOutputs, hasLength(1));
      expect(result.invalidOutputs.single.error, contains('from 1 to 9'));
      // The repair prompt shows the model its rejected reply and the reason.
      expect(provider.prompts.last.last.content, contains('from 1 to 9'));
    });

    test('the same zero clue is still legal under the app prompts', () async {
      final provider = _Scripted(
          ['{"reasoning":"avoid these","word":"ORCHARD","count":0}']);
      final state = opening();
      final result = await SpymasterAgent(provider)
          .generateClue(state, state.currentTeam);
      expect(result.failed, isFalse, reason: 'app behaviour must not change');
      expect(result.clue!.count, 0);
    });

    test('the request policy is enforced, not just declared', () async {
      // Agents always offer a schema and a temperature; under harness v1
      // neither may reach a provider, whichever provider it is.
      final inner = _Scripted(
          ['{"reasoning":"fruit trees","word":"ORCHARD","count":2}']);
      final state = opening();
      await SpymasterAgent(
              HarnessPolicyProvider(inner, kHarnessV1, maxTokens: 32000),
              prompts: kHarnessV1.prompts)
          .generateClue(state, state.currentTeam);
      expect(inner.calls, 1);
      expect(inner.schemas.single, isNull);
      expect(inner.temperatures.single, isNull);
      expect(inner.maxTokens.single, 32000);

      // Control: without the wrapper the agent really does send both, so the
      // assertions above are testing the wrapper and not an agent default.
      final bare = _Scripted(
          ['{"reasoning":"fruit trees","word":"ORCHARD","count":2}']);
      await SpymasterAgent(bare, prompts: kHarnessV1.prompts)
          .generateClue(state, state.currentTeam);
      expect(bare.schemas.single, isNotNull);
      expect(bare.temperatures.single, isNotNull);
      expect(bare.maxTokens.single, isNot(32000));
    });

    test('every attempt gets the config token value, not a growing one',
        () async {
      final inner = _Scripted(['not json']);
      final state = opening();
      await SpymasterAgent(
              HarnessPolicyProvider(inner, kHarnessV1, maxTokens: 32000),
              prompts: kHarnessV1.prompts)
          .generateClue(state, state.currentTeam);
      expect(inner.maxTokens, [32000, 32000, 32000]);
    });

    test('a missing or garbled number is rejected and repaired, not read as 1',
        () async {
      for (final bad in [
        '{"reasoning":"r","word":"ORCHARD"}',
        '{"reasoning":"r","word":"ORCHARD","count":null}',
        '{"reasoning":"r","word":"ORCHARD","count":"many"}',
        '{"reasoning":"r","word":"ORCHARD","count":2.7}',
      ]) {
        final provider = _Scripted(
            [bad, '{"reasoning":"r","word":"ORCHARD","count":2}']);
        final state = opening();
        final result = await SpymasterAgent(provider,
                prompts: kHarnessV1.prompts)
            .generateClue(state, state.currentTeam);
        expect(result.failed, isFalse, reason: bad);
        expect(result.clue!.count, 2, reason: bad);
        expect(result.invalidOutputs, hasLength(1), reason: bad);
        expect(provider.calls, 2, reason: bad);
      }
    });

    test('fixing only the number while keeping the word uses every attempt',
        () async {
      // Regression: the resubmitted-clue guard compared the word alone, so a
      // second bad NUMBER on the same word ended the turn after 2 calls even
      // though a valid third reply was available.
      final provider = _Scripted([
        '{"reasoning":"r","word":"ORCHARD","count":0}',
        '{"reasoning":"r","word":"ORCHARD","count":10}',
        '{"reasoning":"r","word":"ORCHARD","count":2}',
      ]);
      final state = opening();
      final result = await SpymasterAgent(provider,
              prompts: kHarnessV1.prompts)
          .generateClue(state, state.currentTeam);
      expect(provider.calls, 3);
      expect(result.failed, isFalse);
      expect(result.clue!.count, 2);
    });

    test('an empty guess list is named as the problem and repaired',
        () async {
      const clue = Clue(word: 'ORCHARD', count: 2);
      final state = GameEngine.giveClue(opening(), clue);
      final word = state.hiddenWords.first;
      final provider = _Scripted([
        '{"reasoning":"unsure","guesses":[]}',
        '{"reasoning":"ok","guesses":["$word"]}',
      ]);
      final result = await OperativeAgent(provider,
              prompts: kHarnessV1.prompts)
          .chooseGuesses(state, state.currentTeam, clue);
      expect(result.failed, isFalse);
      expect(result.guesses, [word]);
      expect(result.invalidOutputs.single.error,
          contains('at least one word'));
      expect(provider.prompts.last.last.content,
          contains('at least one word'));
    });

    test('engine clue rejections reach the model with this exact wording', () {
      // These strings live in lib/game and are sent to the model in the repair
      // turn. Rewording one changes what rated models see, so it must be a
      // deliberate decision made here, not a side effect of an app edit.
      final state = opening();
      String? why(String w) =>
          GameEngine.validateClue(state, Clue(word: w, count: 2));
      expect(why(''), 'Clue word cannot be empty.');
      expect(
          why('SAND DUNE'),
          'Clue must be a single word with letters only '
          '(no spaces, hyphens, digits, or punctuation).');
      expect(why('agent'), 'Clue "agent" is a word on the board.');
      expect(why('WARS'), 'Clue "WARS" is too close to board word "WAR".');
      expect(
          why('SPIES'), 'Clue "SPIES" shares a root with board word "SPY".');
      expect(why('ORCHARD'), isNull);
    });

    test('agents play with the arena schema names, not the app ones',
        () async {
      final provider = _Scripted(
          ['{"reasoning":"fruit trees","word":"ORCHARD","count":2}']);
      final state = opening();
      await SpymasterAgent(provider, prompts: kHarnessV1.prompts)
          .generateClue(state, state.currentTeam);
      expect(provider.schemaNames.single, 'arena_clue');
    });
  });
}
