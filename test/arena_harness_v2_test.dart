// Harness v2 plays one card at a time, shows both roles the public history,
// and has spymasters declare their targets. These tests pin:
//
//   * its FINGERPRINT (everything it can put in front of a model, and the
//     game engine's verdicts on which clue words are legal);
//   * what a fingerprint cannot see: the one-at-a-time loop, the attempts each
//     decision gets, the count+1 cap, what a failure costs, and that nothing
//     private (targets, spymaster reasoning) ever reaches an operative.
//
// The golden value may be re-pinned UNTIL the first rated v2 game is
// published. After that it is frozen, exactly like v1's: a change is harness
// v3. Harness v1's own golden lives in arena_harness_test.dart and must never
// move because of anything done here.

import 'dart:convert';

import 'package:codenames_ai/ai/provider.dart';
import 'package:codenames_ai/game/game_engine.dart';
import 'package:codenames_ai/game/models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/arena_runner.dart';
import '../eval/src/arena/bots.dart';
import '../eval/src/arena/clue_rule_v2.dart';
import '../eval/src/arena/game_record.dart';
import '../eval/src/arena/harness.dart';
import '../eval/src/arena/harness_v2.dart';
import '../eval/src/arena/record_validation.dart';
import '../eval/src/boards.dart';

/// Golden fingerprint of harness v2. See the file header before touching this.
const _v2Fingerprint =
    'ea0799a309aad2aa116935d40400a061ce4b485621b77676d10c602921edd6ca';

const _red = ['APPLE', 'BREAD', 'CHAIR', 'DOOR', 'EAGLE', 'FLAME', 'GRAPE', 'HOUSE', 'IGLOO'];
const _blue = ['JUICE', 'KNIFE', 'LEMON', 'MOUSE', 'NURSE', 'OCEAN', 'PIANO', 'QUEEN'];
const _grey = ['RIVER', 'STONE', 'TIGER', 'UNCLE', 'VIOLIN', 'WAGON', 'XRAY'];

/// Red starts; YACHT is the assassin.
final _board = EvalBoard(
  id: 'v2-test',
  words: [..._red, ..._blue, ..._grey, 'YACHT'],
  kinds: [
    for (final _ in _red) 'redAgent',
    for (final _ in _blue) 'blueAgent',
    for (final _ in _grey) 'bystander',
    'assassin',
  ],
  startingTeam: 'red',
);

List<String> _line(String text, String marker) {
  final at = text.indexOf(marker);
  if (at < 0) return const [];
  final line = text.substring(at + marker.length).split('\n').first.trim();
  return line.isEmpty || line == '(none)' ? const [] : [for (final w in line.split(',')) w.trim()];
}

String _clue(int count, List<String> targets, {String word = 'ZEPHYR', String why = 'r'}) =>
    jsonEncode({'reasoning': why, 'word': word, 'count': count, 'targets': targets});
String _guess(String word) => jsonEncode({'reasoning': 'g', 'guess': word});
final _stop = jsonEncode({'reasoning': 's', 'stop': true});

/// A scripted team. By default its spymaster points at its first [size] hidden
/// words and its operative reveals exactly those, then stops. [spy] and [op]
/// override a reply; returning null falls back to the default.
class _Team implements LlmProvider {
  final int size;
  final String? Function(List<String> own, int call)? spy;
  final String? Function(String user, List<String> targets, int call)? op;
  _Team({this.size = 1, this.spy, this.op});

  final spyPrompts = <List<ChatMessage>>[], opPrompts = <List<ChatMessage>>[];
  List<String> targets = const [];

  @override
  String get displayName => 'scripted';

  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
      {double? temperature,
      int? maxTokens,
      Map<String, dynamic>? jsonSchema,
      String schemaName = 'response'}) async {
    final user = messages[1].content;
    if (messages.first.content.contains('Spymaster in')) {
      spyPrompts.add(messages);
      final own = _line(user, 'YOUR agents, still hidden:');
      final scripted = spy?.call(own, spyPrompts.length - 1);
      if (scripted != null) {
        final t = (jsonDecode(scripted) as Map)['targets'];
        if (t is List) targets = t.cast<String>();
        return LlmResponse(content: scripted);
      }
      targets = own.take(size).toList();
      return LlmResponse(content: _clue(targets.length, targets));
    }
    opPrompts.add(messages);
    final scripted = op?.call(user, targets, opPrompts.length - 1);
    if (scripted != null) return LlmResponse(content: scripted);
    final hidden = _line(user, 'Remaining words on the board:');
    final next = targets.where(hidden.contains);
    return LlmResponse(content: next.isEmpty ? _stop : _guess(next.first));
  }
}

class _Throws implements LlmProvider {
  final LlmProvider inner;
  final bool Function(List<ChatMessage>) when;
  final LlmException error;
  _Throws(this.inner, this.when, this.error);
  @override
  String get displayName => inner.displayName;
  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
      {double? temperature,
      int? maxTokens,
      Map<String, dynamic>? jsonSchema,
      String schemaName = 'response'}) {
    if (when(messages)) throw error;
    return inner.complete(messages);
  }
}

ArenaSide _side(String id, LlmProvider p) => ArenaSide(
      teamId: id,
      spymaster: ArenaActor(configId: id, provider: p, maxTokens: 32000),
      operative: ArenaActor(configId: id, provider: p, maxTokens: 32000),
    );

Future<ArenaGameRecord> _play(LlmProvider red, LlmProvider blue) => playArenaGame(
      harness: kHarnessV2,
      gameId: 'g1',
      evalSetId: 'test',
      board: _board,
      red: _side('red-team', red),
      blue: _side('blue-team', blue),
    );

List<ArenaEvent> _of(ArenaGameRecord r, String team, String role) =>
    [for (final e in r.events) if (e.team == team && e.role == role) e];

String _text(List<ChatMessage> m) => m.map((x) => x.content).join('\n');

void main() {
  group('fingerprint', () {
    test('matches the pinned golden value', () {
      expect(kHarnessV2.fingerprint(), _v2Fingerprint,
          reason: 'Harness v2 changed. Before a rated v2 game is published '
              'this may be re-pinned; after, add harness v3 instead.');
    });

    test('covers the engine\'s clue-shape check, not the clue table', () {
      // v2 still runs the app engine's shape check on every clue. Its verdicts
      // on fixed words are hashed, so editing it moves the pin. Which words
      // clash with the board is the table, versioned in each record instead.
      final verdicts = {
        for (final part in arenaV2FingerprintParts())
          if (part.startsWith('[["'))
            for (final v in jsonDecode(part) as List)
              (v as List)[0] as String: v[1] as String?,
      };
      expect(verdicts['HARBOUR'], isNull);
      expect(verdicts['Paris'], isNull, reason: 'a proper noun is legal');
      expect(verdicts['two words'], contains('single word'));
      expect(verdicts['route66'], contains('single word'));
      expect(verdicts[''], contains('empty'));
      expect(verdicts['BRIDGE'], isNull, reason: 'the board clash is the table');
      expect(verdicts.length, greaterThan(40));
    });

    test('is not v1, and v1 is registered unchanged beside it', () {
      expect(kHarnessV2.fingerprint(), isNot(kHarnessV1.fingerprint()));
      expect(harnessById('arena-v2'), same(kHarnessV2));
      expect(harnessById('arena-v1'), same(kHarnessV1));
      expect(kHarnessV1.policy.containsKey('guessing'), isFalse);
      expect(kHarnessV2.policy['guessing'], 'oneAtATime');
    });

    test('covers the history, the later-guess prompt and every v2 rejection', () {
      final parts = arenaV2FingerprintParts().join('\n');
      for (final needle in [
        'EARLIER TURNS (both teams saw every clue and every reveal; what is marked "your" only you see):',
        '0. The cards were dealt.',
        'THE BOARD AS DEALT (all 25 cards, the same list all game):',
        'THE BOARD AS DEALT (all 25 words, the same list all game; some are revealed by now):',
        'Your reasoning: "Both sit by the water; nothing of blue\'s does."', // a spymaster's own
        // An operative's own, made one line with no double quotes of its own.
        'Your reasoning — ANCHOR: "A ship drops anchor in a harbour."; '
            'RIBBON: "A stretch: ribbons on a \'launch\' day."',
        'Your reasoning — JACKET: "Clothing, plainly."; stopping: "Nothing else is clearly clothing."',
        '${'x' * ArenaPromptsV2.reasoningShownMax}…"', // cut at the limit
        'Your targets were ANCHOR, BRIDGE.', // a spymaster sees its own
        'then stopped',
        'gave no clue; the turn was lost.',
        'Nothing was revealed; the turn was lost.',
        'Revealed so far this turn: no reveals yet',
        'Revealed so far this turn: FOREST (your agent).',
        'Reveal another card, or stop?',
        'opponent agent',
        'the assassin',
        const ArenaPromptsV2().noTargetsReason,
        const ArenaPromptsV2().bothDecisionReason,
        const ArenaPromptsV2().noDecisionReason,
        const ArenaPromptsV2().stopBeforeFirstReason,
        'is not a word still on the board',
        'must list exactly as many words as the count',
        'must be one of YOUR agents',
      ]) {
        expect(parts, contains(needle));
      }
    });
  });

  group('the spymaster prompt states rules, not strategy', () {
    const p = ArenaPromptsV2();
    List<ChatMessage> at(int redFound, int blueFound, Team team) {
      var state = _board.toState();
      state = state.copyWith(cards: [
        for (final c in state.cards)
          (_red.take(redFound).contains(c.word) || _blue.take(blueFound).contains(c.word))
              ? c.copyWith(revealed: true)
              : c
      ]);
      return p.spymasterTurn(state, team, const []);
    }

    test('no advice on how bold to be, and no label for who is ahead', () {
      // Every card-count gap a game can reach, for both teams.
      for (final team in Team.values) {
        for (final (r, b) in [(0, 0), (0, 3), (3, 0), (4, 4), (8, 1), (1, 7)]) {
          final text = _text(at(r, b, team));
          for (final advice in [
            'STRATEGY', 'BEHIND', 'AHEAD', 'tempo', 'UNSAFE', 'SAFETY', 'safe',
            'DISCIPLINE', 'Go big', 'greedy', 'never pad', 'RATIONALIZE',
            'never point', 'high-coverage', 'best', 'weigh', 'information too',
          ]) {
            expect(text, isNot(contains(advice)), reason: '"$advice" at ($r, $b)');
          }
        }
      }
    });

    test('the system message is the same all game; the position is in the user message', () {
      final opening = at(0, 0, Team.red), late = at(7, 2, Team.red);
      expect(late.first.content, opening.first.content);
      expect(opening[1].content, contains('Your team still needs 9 agent(s); the opponent needs 8.'));
      expect(opening[1].content, contains('NOW: turn 1 of ${kHarnessV2.maxTurns}.'));
      expect(opening.first.content, contains('Each team\'s turn counts as one turn'));
      expect(opening.first.content, isNot(contains('grid')));
      expect(late[1].content, contains('Your team still needs 2 agent(s); the opponent needs 6.'));
      expect(late[1].content, contains('YOUR agents, still hidden: HOUSE, IGLOO'));
      expect(late[1].content, contains('ASSASSIN: YACHT'));
    });

    test('says what the operative sees and may do, and what a rejected reply costs', () {
      final system = at(0, 0, Team.red).first.content;
      for (final rule in [
        'They never see the hidden identities, your\n  targets or your reasoning.',
        'They must reveal at least one card each turn. After any reveal they may stop.',
        'They may reveal at most the number plus one cards in a turn.',
        'There is no zero clue, no unlimited clue and no pass.',
        'exactly as many as the number',
        'wins, whichever team revealed them',
        'A proper noun (the name of a person, place, brand and\n   so on) is allowed if it is one word.',
        'There are 25 cards: 9 belong to the team that moves first, 8 to the other team, 7 are '
            'bystanders and 1 is the assassin.',
        'Giving again the\nword last rejected under rule 3 ends them at once; after any other rejection you may keep\nyour word and fix the rest.',
      ]) {
        expect(system, contains(rule));
      }
    });

    test('the numbers it quotes are the harness policy', () {
      expect(ArenaPromptsV2.attemptsPerAction, kHarnessV2.attemptsPerAction);
      expect(ArenaPromptsV2.maxTurns, kHarnessV2.maxTurns);
      expect(ArenaPromptsV2.forfeitLossStreak, kHarnessV2.forfeitLossStreak);
      final system = at(0, 0, Team.red).first.content;
      expect(system, contains('You have ${kHarnessV2.attemptsPerAction} attempts each turn'));
      expect(system, contains('no winner after\n${kHarnessV2.maxTurns} turns (${kHarnessV2.maxTurns ~/ 2} for each team) is a draw'));
      expect(system, contains('loses ${kHarnessV2.forfeitLossStreak} of its turns in a row'));
      expect(system, contains('a whole number from 1 to 9'));
    });

    test('the operative is told what a rejected reply costs, with the same numbers', () {
      final clued = GameEngine.giveClue(_board.toState(), const Clue(word: 'ZEPHYR', count: 2));
      final system =
          p.operativeDecision(clued, Team.red, clued.currentClue!, const [], const []).first.content;
      expect(system, contains('You have ${kHarnessV2.attemptsPerAction} attempts for each decision.'));
      expect(system, contains('With no legal\nfirst reveal, your team\'s turn is lost and no card is revealed.'));
      expect(system, contains('With no legal decision\nafter a reveal, your turn ends there.'));
      expect(system, contains('loses ${kHarnessV2.forfeitLossStreak} of its turns in a row'));
    });

    test('the operative is told the same rules of the game as the spymaster', () {
      final clued = GameEngine.giveClue(_board.toState(), const Clue(word: 'ZEPHYR', count: 2));
      String system(GameState s) =>
          p.operativeDecision(s, Team.red, clued.currentClue!, const [], const []).first.content;
      for (final rule in [
        'There are 25 cards: 9 belong to the team that moves first, 8 to the other team, 7 are '
            'bystanders and 1 is the assassin.',
        'wins, whichever team revealed them',
        'no winner after\n${kHarnessV2.maxTurns} turns (${kHarnessV2.maxTurns ~/ 2} for each team) is a draw',
        'It may be a proper noun',
      ]) {
        expect(system(clued), contains(rule));
      }
      expect(system(clued), isNot(contains('grid')));
      final user = p
          .operativeDecision(clued, Team.red, clued.currentClue!, const [], const [])[1]
          .content;
      expect(user, contains('THIS TURN: turn 1 of ${kHarnessV2.maxTurns}.'));
      // Counted over every card, so a reveal does not change the system message.
      final later = GameEngine.guess(clued, clued.cards.indexWhere((c) => c.word == 'APPLE'));
      expect(system(later), system(clued));
    });

    test('the clue-word rule is stated to both roles as the game states it', () {
      final state = _board.toState();
      final spy = const ArenaPromptsV2().spymasterTurn(state, Team.red, const []).first.content;
      expect(spy, contains('"planet" is legal with "PLANE"'));
      expect(spy, contains('with "HORSESHOE" hidden you may not say "horse", "shoe" or'));
      expect(spy, isNot(contains('contain')));
      expect(spy, isNot(contains('no compound')));
      final clued = GameEngine.giveClue(state, const Clue(word: 'ZEPHYR', count: 1));
      final op = const ArenaPromptsV2()
          .operativeDecision(clued, Team.red, const Clue(word: 'ZEPHYR', count: 1), const [], const [])
          .first
          .content;
      expect(op, contains('("shoe" or "snowshoe" for "HORSESHOE")'));
    });

    test('a clue that only shares letters with a board word is legal; a form of '
        'one is refused, repaired and recorded', () async {
      // APPLE is on the board: APPLES is a form of it, GRAPPLE just contains it.
      final red = _Team(
          spy: (own, call) => switch (call) {
                0 => _clue(1, [own.first], word: 'APPLES'),
                1 => _clue(1, [own.first], word: 'GRAPPLE'),
                _ => null,
              });
      final r = await _play(red, _Team());
      final first = _of(r, 'red', 'spymaster').first;
      expect(first.clueWord?.toUpperCase(), 'GRAPPLE');
      expect(first.rejections.single, contains('is a form of the hidden board word "APPLE"'));
      expect([for (final c in first.clueChecks) (c.word, c.blockedBy)],
          [('APPLES', 'APPLE'), ('GRAPPLE', null)]);
      final json = r.toJson();
      expect((json['harness'] as Map)['clueTable'], ClueRuleV2.tableVersion);
      expect(((json['events'] as List).first as Map)['clueChecks'], [
        {'word': 'APPLES', 'blockedBy': 'APPLE'},
        {'word': 'GRAPPLE'},
      ]);
    });

    test('a one-word proper noun is a legal clue', () async {
      final red = _Team(spy: (own, _) => _clue(1, [own.first], word: 'JAPAN'));
      final r = await _play(red, _Team());
      final first = _of(r, 'red', 'spymaster').first;
      expect(first.clueWord?.toUpperCase(), 'JAPAN');
      expect(first.rejections, isEmpty);
    });
  });

  group('one card at a time', () {
    test('each reveal is its own decision, shown back before the next', () async {
      final red = _Team(size: 2), blue = _Team();
      final r = await _play(red, blue);
      final first = _of(r, 'red', 'operative').first;

      // APPLE, BREAD, then a decision to stop: three calls, three steps.
      expect([for (final g in first.guesses) g.word], ['APPLE', 'BREAD']);
      expect(first.stop, 'pass');
      expect(first.ok, isTrue);
      expect([for (final c in first.calls) c.step], [0, 1, 2]);
      expect(first.guesses.first.reasoning, 'g');
      expect(first.statedReasoning, 's');

      final prompts = red.opPrompts.take(3).map((m) => m[1].content).toList();
      expect(prompts[0], contains('no reveals yet — you must reveal a card'));
      expect(prompts[0], contains('up to 3 more card(s)')); // 2 + the extra
      expect(prompts[0], contains('Which card do you reveal first?'));
      expect(prompts[1], contains('Revealed so far this turn: APPLE (your agent). Your reasoning — APPLE: "g"'));
      expect(prompts[1], contains('up to 2 more card(s)'));
      expect(prompts[1], isNot(contains('Remaining words on the board: APPLE')));
      expect(prompts[2], contains('Revealed so far this turn: APPLE (your agent), BREAD (your agent). '
          'Your reasoning — APPLE: "g"; BREAD: "g"'));
      expect(prompts[2], contains('Reveal another card, or stop?'));

      expect(_of(r, 'red', 'spymaster').first.targets, ['APPLE', 'BREAD']);
      expect(validateGameRecord(jsonDecode(jsonEncode(r.toJson()))), isNull);
    });

    test('a turn is capped at the clue number plus one, with no further call', () async {
      // Clue for 1, then keep revealing own agents: 2 reveals and the turn ends.
      final red = _Team(op: (user, _, _) {
        final hidden = _line(user, 'Remaining words on the board:');
        return _guess(hidden.firstWhere(_red.contains));
      });
      final r = await _play(red, _Team());
      final first = _of(r, 'red', 'operative').first;
      expect(first.guesses.length, 2);
      expect(first.stop, 'limit');
      expect(first.calls.length, 2);
    });

    test('a wrong reveal ends the turn; the assassin ends the game', () async {
      final red = _Team(op: (_, _, call) => _guess(call == 0 ? 'APPLE' : 'RIVER'));
      final miss = await _play(red, _Team());
      expect(_of(miss, 'red', 'operative').first.stop, 'miss');

      final r = await _play(_Team(op: (_, _, _) => _guess('YACHT')), _Team());
      expect(_of(r, 'red', 'operative').single.stop, 'game_over');
      expect(r.endKind, 'assassin');
      expect(r.winner, 'blue');
    });

    test('stopping before the first reveal is rejected and repaired', () async {
      final red = _Team(op: (_, t, call) => call == 0 ? _stop : null);
      final r = await _play(red, _Team());
      final first = _of(r, 'red', 'operative').first;
      expect(first.rejections, [const ArenaPromptsV2().stopBeforeFirstReason]);
      expect(first.guesses.first.word, 'APPLE');
      // The repair turn showed the model its reply and the reason.
      expect(red.opPrompts[1].length, 4);
      expect(red.opPrompts[1].last.content, contains('You may not stop yet'));
    });

    test('a guess and a stop together, neither, or a word off the board are '
        'each rejected', () async {
      final replies = [
        jsonEncode({'reasoning': 'x', 'guess': 'APPLE', 'stop': true}),
        jsonEncode({'reasoning': 'x'}),
        _guess('ZZZZ'),
      ];
      const p = ArenaPromptsV2();
      final wants = [p.bothDecisionReason, p.noDecisionReason, p.notOnBoardReason('ZZZZ')];
      for (var i = 0; i < replies.length; i++) {
        final red = _Team(op: (_, _, call) => call == 0 ? replies[i] : null);
        final r = await _play(red, _Team());
        expect(_of(r, 'red', 'operative').first.rejections, [wants[i]]);
      }
    });

    test('no legal FIRST decision forfeits the turn: three attempts each, and '
        'three such turns running lose the game', () async {
      final red = _Team(op: (_, _, _) => 'not json at all');
      final r = await _play(red, _Team());
      expect(r.outcome, ArenaOutcome.win);
      expect(r.endKind, 'forfeit');
      expect(r.winner, 'blue');
      final ops = _of(r, 'red', 'operative');
      expect(ops.length, kHarnessV2.forfeitLossStreak);
      for (final e in ops) {
        expect(e.ok, isFalse);
        expect(e.stop, 'failed');
        expect(e.guesses, isEmpty);
        expect(e.calls.length, kHarnessV2.attemptsPerAction);
        expect(e.errorKind, 'output');
      }
    });

    test('a LATER decision failing just ends the turn: nothing is forfeited', () async {
      // Every turn: one legal reveal, then garbage.
      final red = _Team(
          size: 2, op: (user, _, _) => user.contains('no reveals yet') ? null : 'garbage');
      final r = await _play(red, _Team());
      final ops = _of(r, 'red', 'operative');
      expect(ops.length, greaterThan(kHarnessV2.forfeitLossStreak));
      for (final e in ops.take(4)) {
        expect(e.ok, isTrue);
        expect(e.stop, 'failed');
        expect(e.guesses.length, 1);
        expect(e.calls.length, 1 + kHarnessV2.attemptsPerAction);
      }
      expect(r.endKind, isNot('forfeit'));
    });

    test('a provider failure mid-turn voids the game', () async {
      final inner = _Team(size: 2);
      final red = _Throws(inner, (m) => m[1].content.contains('Revealed so far this turn: APPLE'),
          LlmException('503 from provider'));
      final r = await _play(red, _Team());
      expect(r.outcome, ArenaOutcome.voided);
      expect(r.endKind, 'api_error');
      final last = r.events.last;
      expect(last.guesses.single.word, 'APPLE');
      expect(last.errorKind, 'api');
    });

    test('running out of tokens is the model\'s failure and gets a repair turn', () async {
      var thrown = false;
      final inner = _Team();
      final red = _Throws(inner, (m) {
        if (thrown || m.first.content.contains('Spymaster in')) return false;
        return thrown = true;
      }, LlmException('max_tokens', modelFault: ModelFault.truncated));
      final r = await _play(red, _Team());
      final first = _of(r, 'red', 'operative').first;
      expect(first.ok, isTrue);
      expect(first.rejections.single, contains('ran out of output tokens'));
      expect(r.outcome, ArenaOutcome.win);
    });
  });

  group('targets', () {
    test('must be own hidden agents, as many as the count', () async {
      const p = ArenaPromptsV2();
      final cases = <String, String>{
        jsonEncode({'reasoning': 'r', 'word': 'ZEPHYR', 'count': 1}): p.noTargetsReason,
        _clue(2, ['APPLE']): p.targetsCountReason(2, 1),
        _clue(1, ['JUICE']): p.targetsNotOwnReason(['JUICE']), // the opponent's
        _clue(2, ['APPLE', 'apple']): p.targetsNotOwnReason(['apple']), // a repeat
        _clue(1, ['MANGO']): p.targetsNotOwnReason(['MANGO']), // not on the board
      };
      for (final entry in cases.entries) {
        final red = _Team(spy: (_, call) => call == 0 ? entry.key : null);
        final r = await _play(red, _Team());
        final first = _of(r, 'red', 'spymaster').first;
        expect(first.rejections, [entry.value], reason: entry.key);
        expect(first.ok, isTrue);
        expect(first.calls.length, 2);
      }
    });

    test('are recorded in board spelling', () async {
      final red = _Team(spy: (_, call) => call == 0 ? _clue(2, [' apple', 'Bread']) : null);
      final r = await _play(red, _Team());
      expect(_of(r, 'red', 'spymaster').first.targets, ['APPLE', 'BREAD']);
    });

    test('a spymaster with no legal clue loses the turn; three attempts', () async {
      final red = _Team(spy: (_, _) => _clue(1, ['APPLE'], word: 'APPLE'));
      final r = await _play(red, _Team());
      expect(r.endKind, 'forfeit');
      final clues = _of(r, 'red', 'spymaster');
      expect(clues.length, kHarnessV2.forfeitLossStreak);
      // The very same rejected word again ends the attempts early.
      expect(clues.first.calls.length, 2);
      expect(clues.first.targets, isNull);
    });
  });

  group('what each role is shown', () {
    test('both roles get every earlier clue and reveal', () async {
      final red = _Team(size: 2), blue = _Team();
      await _play(red, blue);
      // Blue's first turn comes after red's.
      final blueSpy = blue.spyPrompts.first[1].content;
      final blueOp = blue.opPrompts.first[1].content;
      for (final text in [blueSpy, blueOp]) {
        expect(text, contains('1. Red (opponent): clue "ZEPHYR" for 2. '
            'Revealed APPLE (opponent agent), BREAD (opponent agent), then stopped.'));
      }
      expect(red.spyPrompts.first[1].content, contains('0. The cards were dealt.'));
      // Red's second turn sees its own first turn and blue's reply.
      final redOp = red.opPrompts[3][1].content;
      expect(redOp, contains('1. Red (your team): clue "ZEPHYR" for 2.'));
      expect(redOp, contains('2. Blue (opponent): clue "ZEPHYR" for 1. Revealed JUICE (opponent agent)'));
    });

    test('an operative NEVER sees targets or its spymaster\'s reasoning', () async {
      // The spymaster's reasoning and targets carry a marker; the operative
      // deliberately misses, so a target stays unrevealed and "in play".
      final red = _Team(
        spy: (own, _) => _clue(2, own.take(2).toList(), why: 'SECRETMARK ${own.take(2).join(' ')}'),
        op: (user, _, _) => user.contains('no reveals yet') ? _guess('RIVER') : null,
      );
      final blue = _Team(spy: (own, _) => _clue(1, [own.first], why: 'SECRETMARK'));
      final r = await _play(red, blue);
      expect(red.opPrompts, isNotEmpty);
      for (final prompt in [...red.opPrompts, ...blue.opPrompts]) {
        expect(_text(prompt), isNot(contains('SECRETMARK')));
        expect(_text(prompt), isNot(contains('targets were')));
      }
      // Its own spymaster is reminded of them; the opposing one is not.
      expect(_text(red.spyPrompts[1]), contains('Your targets were APPLE, BREAD.'));
      for (final prompt in blue.spyPrompts) {
        expect(_text(prompt), isNot(contains('targets were APPLE')));
        expect(_text(prompt), isNot(contains('SECRETMARK APPLE')));
      }
      // And the recorded calls agree with what the fakes saw.
      for (final e in r.events.where((e) => e.role == 'operative')) {
        for (final c in e.calls) {
          expect(c.messages.map((m) => m['content']).join(), isNot(contains('SECRETMARK')));
        }
      }
    });

    test('each agent gets its OWN earlier reasoning back, and nobody else\'s', () async {
      String op(String mark, String user, List<String> targets) {
        final hidden = _line(user, 'Remaining words on the board:');
        final next = targets.where(hidden.contains);
        return jsonEncode(next.isEmpty
            ? {'reasoning': '$mark-STOP', 'stop': true}
            : {'reasoning': '$mark-${next.first}', 'guess': next.first});
      }

      final red = _Team(
        spy: (own, _) => _clue(2, own.take(2).toList(), why: 'REDSPY'),
        op: (user, targets, _) => op('REDOP', user, targets),
      );
      final blue = _Team(
        spy: (own, _) => _clue(1, [own.first], why: 'BLUESPY'),
        op: (user, targets, _) => op('BLUEOP', user, targets),
      );
      await _play(red, blue);

      // Red's second turn: its spymaster reads its own clue reasoning, its
      // operative its own reveal and stop reasoning.
      final spy2 = red.spyPrompts[1][1].content;
      expect(spy2, contains('Your targets were APPLE, BREAD. Your reasoning: "REDSPY"'));
      final op2 = red.opPrompts[3][1].content;
      expect(
          op2,
          contains('Revealed APPLE (your agent), BREAD (your agent), then stopped. '
              'Your reasoning — APPLE: "REDOP-APPLE"; BREAD: "REDOP-BREAD"; stopping: "REDOP-STOP"'));

      // Nothing crosses roles or teams.
      for (final m in red.spyPrompts) {
        expect(_text(m), isNot(anyOf(contains('REDOP'), contains('BLUESPY'), contains('BLUEOP'))));
      }
      for (final m in red.opPrompts) {
        expect(_text(m), isNot(anyOf(contains('REDSPY'), contains('BLUESPY'), contains('BLUEOP'))));
      }
      for (final m in blue.spyPrompts) {
        expect(_text(m), isNot(anyOf(contains('BLUEOP'), contains('REDSPY'), contains('REDOP'))));
      }
      for (final m in blue.opPrompts) {
        expect(_text(m), isNot(anyOf(contains('BLUESPY'), contains('REDSPY'), contains('REDOP'))));
      }
    });

    test('the deal comes first, then the turns, and that part only ever grows', () async {
      final red = _Team(size: 2), blue = _Team();
      await _play(red, blue);

      // Everything above the last block: the deal and the finished turns.
      String stable(String user, String marker) => user.substring(0, user.indexOf(marker));
      for (final (prompts, marker) in [
        (red.spyPrompts, '\n\nNOW: turn'),
        (blue.spyPrompts, '\n\nNOW: turn'),
        (red.opPrompts, '\n\nTHIS TURN: turn'),
        (blue.opPrompts, '\n\nTHIS TURN: turn'),
      ]) {
        expect(prompts.length, greaterThan(2));
        for (var i = 0; i < prompts.length; i++) {
          final user = prompts[i][1].content;
          expect(user, startsWith('THE BOARD AS DEALT'));
          expect(user.indexOf('THE BOARD AS DEALT'), lessThan(user.indexOf('EARLIER TURNS')));
          expect(user.indexOf('EARLIER TURNS'), lessThan(user.indexOf(marker)));
          if (i == 0) continue;
          expect(prompts[i].first.content, prompts[i - 1].first.content);
          expect(stable(user, marker), startsWith(stable(prompts[i - 1][1].content, marker)));
        }
      }
      // Within a turn the clue and the reveals so far only grow too.
      final a = red.opPrompts[1][1].content, b = red.opPrompts[2][1].content;
      final cut = a.indexOf('. Your reasoning —', a.indexOf('Revealed so far this turn:'));
      expect(b, startsWith(a.substring(0, cut)));
      // The operative's deal has every word and no identities.
      final deal = red.opPrompts.last[1].content.split('\n')[1];
      expect(deal.split(', '), _board.words);
    });
  });

  group('bots', () {
    Future<ArenaGameRecord> botGame(String a, String b, int seed) {
      ArenaSide side(String id, int s) =>
          _side(id, BotProvider(accuracy: botAccuracy(id)!, seed: s));
      return playArenaGame(
        harness: kHarnessV2,
        gameId: 'bot-$seed',
        evalSetId: 'test',
        board: _board,
        red: side(a, seed),
        blue: side(b, seed + 100),
      );
    }

    test('play complete v2 games: multi-word clues, passes, misses, the extra guess', () async {
      final stops = <String, int>{};
      var bonus = 0, multi = 0;
      for (var seed = 1; seed <= 12; seed++) {
        final r = await botGame('bot:p75', 'bot:p50', seed);
        expect(r.outcome, ArenaOutcome.win, reason: 'seed $seed: ${r.endReason}');
        expect(validateGameRecord(jsonDecode(jsonEncode(r.toJson()))), isNull);
        for (var i = 0; i + 1 < r.events.length; i += 2) {
          final spy = r.events[i], op = r.events[i + 1];
          expect(spy.role, 'spymaster');
          expect(op.role, 'operative');
          expect(spy.targets!.length, spy.clueCount);
          if (spy.clueCount! > 1) multi++;
          if (op.guesses.length > spy.clueCount!) bonus++;
          stops[op.stop!] = (stops[op.stop!] ?? 0) + 1;
        }
      }
      expect(multi, greaterThan(20));
      expect(bonus, greaterThan(0), reason: 'the extra guess was never taken');
      expect(stops.keys, containsAll(['pass', 'miss', 'limit', 'game_over']));
    });

    test('the careful bot never misses, so it beats the random bot', () async {
      var wins = 0;
      for (var seed = 1; seed <= 6; seed++) {
        final r = await botGame('bot:careful', 'bot:random', seed);
        if (r.winner == 'red') wins++;
        for (final e in r.events.where((e) => e.team == 'red' && e.role == 'operative')) {
          expect(e.guesses.every((g) => g.correct), isTrue);
        }
      }
      expect(wins, 6);
    });
  });

  test('extractJsonV2 reads bare, fenced and embedded objects', () {
    expect(extractJsonV2('{"a":1}'), {'a': 1});
    expect(extractJsonV2('Sure!\n```json\n{"a": 2}\n```'), {'a': 2});
    expect(extractJsonV2('<think>{"a":0}</think> so {"a": {"b": "}"}} done'), {
      'a': {'b': '}'}
    });
    expect(extractJsonV2('no json here'), isNull);
    expect(extractJsonV2('[1,2]'), isNull);
  });

  test('a v2 game on the app\'s Team enum labels', () {
    // The prompts say "Red"/"Blue"; the history lines in the tests rely on it.
    expect(Team.red.label, 'Red');
    expect(Team.blue.label, 'Blue');
  });
}
