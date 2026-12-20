import 'package:secret_agent_arena/ai/agents.dart';
import 'package:secret_agent_arena/ai/provider.dart';
import 'package:secret_agent_arena/game/models.dart';
import 'package:flutter_test/flutter_test.dart';

/// A scripted provider that returns canned replies in order and records every
/// prompt it was sent (so tests can assert on repair retries).
class FakeProvider implements LlmProvider {
  final List<String> replies;
  final bool throwError;
  final List<List<ChatMessage>> prompts = [];
  int _i = 0;
  FakeProvider(this.replies, {this.throwError = false});

  @override
  String get displayName => 'Fake';

  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
      {double? temperature,
      int? maxTokens,
      Map<String, dynamic>? jsonSchema,
      String schemaName = 'response'}) async {
    if (throwError) throw LlmException('boom');
    prompts.add(messages);
    final r = replies[_i % replies.length];
    _i++;
    return LlmResponse(content: r, raw: r);
  }
}

/// A provider that returns a fixed content + reasoning pair, to exercise the
/// reasoning-channel fallback path.
class ReasoningProvider implements LlmProvider {
  final String content;
  final String reasoning;
  ReasoningProvider({required this.content, required this.reasoning});

  @override
  String get displayName => 'Reasoning';

  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
      {double? temperature,
      int? maxTokens,
      Map<String, dynamic>? jsonSchema,
      String schemaName = 'response'}) async =>
      LlmResponse(content: content, reasoning: reasoning, raw: content);
}

GameState board() => GameState(
      cards: const [
        BoardCard(word: 'OCEAN', kind: CardKind.redAgent),
        BoardCard(word: 'WAVE', kind: CardKind.redAgent),
        BoardCard(word: 'SHIP', kind: CardKind.blueAgent),
        BoardCard(word: 'DESK', kind: CardKind.bystander),
        BoardCard(word: 'BOMB', kind: CardKind.assassin),
      ],
      startingTeam: Team.red,
      currentTeam: Team.red,
      phase: Phase.awaitingClue,
    );

void main() {
  group('SpymasterAgent', () {
    test('returns a valid clue from good JSON', () async {
      final agent = SpymasterAgent(
          FakeProvider(['{"word":"SEA","count":2,"reasoning":"water"}']));
      final result = await agent.generateClue(board(), Team.red);
      expect(result.failed, false);
      expect(result.clue!.word, 'SEA');
      expect(result.clue!.count, 2);
    });

    test('fails (no fabricated clue) when the clue is always illegal', () async {
      // "OCEAN" is a board word -> illegal every attempt -> failure, no clue.
      final agent =
          SpymasterAgent(FakeProvider(['{"word":"OCEAN","count":1}']));
      final result = await agent.generateClue(board(), Team.red);
      expect(result.failed, true);
      expect(result.clue, isNull);
      expect(result.error, isNotNull);
      // The model answered but its output was unusable — an output failure.
      expect(result.errorKind, AiErrorKind.output);
    });

    test('fails on provider error', () async {
      final agent = SpymasterAgent(FakeProvider(['x'], throwError: true));
      final result = await agent.generateClue(board(), Team.red);
      expect(result.failed, true);
      expect(result.clue, isNull);
      // Provider failures must NOT be attributed to the model's formatting —
      // the Jul 10 eval mislabelled quota errors as "unparseable output".
      expect(result.errorKind, AiErrorKind.api);
    });

    test('classifies unparseable output as an output failure', () async {
      final agent = SpymasterAgent(FakeProvider(['not json at all']));
      final result = await agent.generateClue(board(), Team.red);
      expect(result.failed, true);
      expect(result.errorKind, AiErrorKind.output);
    });

    test('a successful clue carries no error kind', () async {
      final agent = SpymasterAgent(
          FakeProvider(['{"word":"SEA","count":2,"reasoning":"water"}']));
      final result = await agent.generateClue(board(), Team.red);
      expect(result.errorKind, isNull);
      expect(result.invalidOutputs, isEmpty);
      expect(result.attempts, 1);
    });

    group('invalid-output accounting and repair retries', () {
      test('a repaired turn still records the invalid output', () async {
        final provider = FakeProvider(
            ['garbage!!', '{"word":"SEA","count":2,"reasoning":"water"}']);
        final agent = SpymasterAgent(provider);
        final result = await agent.generateClue(board(), Team.red);
        // The turn succeeded…
        expect(result.failed, false);
        expect(result.clue!.word, 'SEA');
        // …but the failure is NOT silently absorbed:
        expect(result.attempts, 2);
        expect(result.invalidOutputs, hasLength(1));
        expect(result.invalidOutputs.first.content, 'garbage!!');
        expect(result.invalidOutputs.first.error, contains('parseable JSON'));
      });

      test('the retry is a repair: the model sees its rejected reply', () async {
        final provider = FakeProvider(
            ['garbage!!', '{"word":"SEA","count":2,"reasoning":"water"}']);
        final agent = SpymasterAgent(provider);
        await agent.generateClue(board(), Team.red);
        expect(provider.prompts, hasLength(2));
        final repair = provider.prompts[1];
        // Base prompt + the bad reply echoed back + the rejection reason.
        expect(repair.length, provider.prompts[0].length + 2);
        expect(
            repair[repair.length - 2],
            isA<ChatMessage>()
                .having((m) => m.role, 'role', ChatRole.assistant)
                .having((m) => m.content, 'content', 'garbage!!'));
        expect(repair.last.role, ChatRole.user);
        expect(repair.last.content, contains('rejected'));
        expect(repair.last.content, contains('parseable JSON'));
      });

      test('an illegal clue is repaired with the specific rule violation',
          () async {
        // First reply uses a board word (illegal); second is legal.
        final provider = FakeProvider([
          '{"word":"OCEAN","count":1}',
          '{"word":"SEA","count":2}',
        ]);
        final agent = SpymasterAgent(provider);
        final result = await agent.generateClue(board(), Team.red);
        expect(result.failed, false);
        expect(result.invalidOutputs, hasLength(1));
        // The recorded error is the engine's validation message, and the
        // repair prompt carried it back to the model.
        expect(provider.prompts[1].last.content,
            contains(result.invalidOutputs.first.error));
      });

      test('a total failure records every rejected attempt', () async {
        final agent = SpymasterAgent(FakeProvider(['nope']));
        final result = await agent.generateClue(board(), Team.red);
        expect(result.failed, true);
        expect(result.errorKind, AiErrorKind.output);
        expect(result.attempts, 3);
        expect(result.invalidOutputs, hasLength(3));
        expect(result.invalidOutputs.every((o) => o.content == 'nope'), true);
      });

      test('API errors are not counted as invalid outputs', () async {
        final agent = SpymasterAgent(FakeProvider(['x'], throwError: true));
        final result = await agent.generateClue(board(), Team.red);
        expect(result.errorKind, AiErrorKind.api);
        expect(result.invalidOutputs, isEmpty);
        expect(result.attempts, 0); // no response was ever received
      });

      test(
          'resubmitting the just-rejected clue fails fast instead of burning '
          'the third attempt', () async {
        // "OCEAN" is a board word; the model repeats it verbatim after the
        // repair prompt — the perseveration deepseek-r1 showed in eval games.
        final provider = FakeProvider(['{"word":"OCEAN","count":1}']);
        final agent = SpymasterAgent(provider);
        final result = await agent.generateClue(board(), Team.red);
        expect(result.failed, true);
        expect(result.errorKind, AiErrorKind.output);
        expect(result.attempts, 2); // not 3 — the guard cut it off
        expect(result.invalidOutputs, hasLength(2));
        expect(result.error, contains('resubmitted'));
      });

      test('different illegal clues still get all three attempts', () async {
        // Illegal every time, but never the same word twice — the guard must
        // not fire; the model is at least exploring.
        final provider = FakeProvider([
          '{"word":"OCEAN","count":1}',
          '{"word":"WAVE","count":1}',
          '{"word":"SHIP","count":1}',
        ]);
        final agent = SpymasterAgent(provider);
        final result = await agent.generateClue(board(), Team.red);
        expect(result.failed, true);
        expect(result.attempts, 3);
        expect(result.invalidOutputs, hasLength(3));
        expect(result.error, isNot(contains('resubmitted')));
      });

      test('operative failures are recorded and repaired the same way',
          () async {
        final provider = FakeProvider([
          '{"guesses":["NOT_A_WORD"]}',
          '{"guesses":["OCEAN"]}',
        ]);
        final agent = OperativeAgent(provider);
        final state = board().copyWith(
            phase: Phase.awaitingGuess,
            currentClue: const Clue(word: 'SEA', count: 2));
        final result =
            await agent.chooseGuesses(state, Team.red, state.currentClue!);
        expect(result.failed, false);
        expect(result.guesses, ['OCEAN']);
        expect(result.invalidOutputs, hasLength(1));
        expect(result.invalidOutputs.first.error,
            contains('No valid board words'));
        expect(provider.prompts[1].last.content, contains('rejected'));
      });
    });

    test('captures the prompt and raw response in the trace', () async {
      final agent = SpymasterAgent(
          FakeProvider(['{"word":"SEA","count":2,"reasoning":"water"}']));
      final result = await agent.generateClue(board(), Team.red);
      expect(result.trace, isNotNull);
      expect(result.trace!.prompt, isNotEmpty);
      expect(result.trace!.rawResponse, contains('SEA'));
    });

    test('parses JSON from the reasoning channel when content is empty',
        () async {
      // Simulates a reasoning model: empty content, answer in reasoning.
      final agent = SpymasterAgent(ReasoningProvider(
        content: '',
        reasoning: 'Let me think... maybe {"word":"BAD"} no. '
            'Final: {"word":"SEA","count":2,"reasoning":"water"}',
      ));
      final result = await agent.generateClue(board(), Team.red);
      expect(result.failed, false);
      expect(result.clue!.word, 'SEA'); // last JSON in reasoning wins
    });

    test('preserves the "zero" clue (count 0) instead of forcing 1', () async {
      final agent = SpymasterAgent(
          FakeProvider(['{"word":"SEA","count":0,"reasoning":"avoid"}']));
      final result = await agent.generateClue(board(), Team.red);
      expect(result.failed, false);
      expect(result.clue!.count, 0);
    });

    test('maps "unlimited" to the -1 sentinel', () async {
      final agent = SpymasterAgent(
          FakeProvider(['{"word":"SEA","count":"unlimited"}']));
      final result = await agent.generateClue(board(), Team.red);
      expect(result.failed, false);
      expect(result.clue!.count, -1);
      expect(result.clue!.isUnlimited, true);
    });
  });

  group('OperativeAgent', () {
    final state = board().copyWith(
        phase: Phase.awaitingGuess,
        currentClue: const Clue(word: 'SEA', count: 2));

    test('keeps only valid hidden words, capped to allowed guesses', () async {
      final agent = OperativeAgent(
          FakeProvider(['{"guesses":["OCEAN","WAVE","SHIP","NONSENSE"]}']));
      final result = await agent.chooseGuesses(state, Team.red, state.currentClue!);
      expect(result.failed, false);
      // Max guesses = count(2) + 1 = 3, and NONSENSE is dropped.
      expect(result.guesses.length, 3);
      expect(result.guesses, containsAll(['OCEAN', 'WAVE', 'SHIP']));
      expect(result.guesses, isNot(contains('NONSENSE')));
    });

    test('fails (no random guess) when output has no valid board words',
        () async {
      final agent =
          OperativeAgent(FakeProvider(['{"guesses":["NOPE","ZZZ"]}']));
      final result =
          await agent.chooseGuesses(state, Team.red, state.currentClue!);
      expect(result.failed, true);
      expect(result.guesses, isEmpty);
      expect(result.error, isNotNull);
      expect(result.errorKind, AiErrorKind.output);
    });

    test('classifies a provider error as an API failure', () async {
      final agent = OperativeAgent(FakeProvider(['x'], throwError: true));
      final result =
          await agent.chooseGuesses(state, Team.red, state.currentClue!);
      expect(result.failed, true);
      expect(result.errorKind, AiErrorKind.api);
    });
  });
}
