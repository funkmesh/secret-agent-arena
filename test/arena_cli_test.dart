// Team identity, scheduling, and the free test bots behind `arena_run`.

import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/arena_runner.dart';
import '../eval/src/arena/bots.dart';
import '../eval/src/arena/eval_sets.dart';
import '../eval/src/arena/game_record.dart';
import '../eval/src/arena/harness.dart';
import '../eval/src/arena/schedule.dart';
import '../eval/src/arena/teams.dart';
import '../eval/src/eval_config.dart';

EvalConfig _cfg({
  String id = 'x',
  String label = 'X',
  String model = 'claude-opus-5',
  String? effort = 'high',
  int maxTokens = 128000,
  double price = 5,
  ThinkingMode thinking = ThinkingMode.adaptive,
}) =>
    EvalConfig(
      id: id,
      label: label,
      model: model,
      effortTier: effort ?? 'none',
      effortParam: effort,
      thinking: thinking,
      budgetTokens: null,
      maxTokens: maxTokens,
      inputPricePerMTok: price,
      outputPricePerMTok: price * 5,
    );

void main() {
  group('config fingerprint', () {
    test('ignores what does not change behaviour', () {
      final base = configFingerprint(_cfg());
      expect(base, matches(RegExp(r'^[0-9a-f]{12}$')));
      expect(configFingerprint(_cfg(id: 'other-alias')), base);
      expect(configFingerprint(_cfg(label: 'Renamed')), base);
      expect(configFingerprint(_cfg(price: 99)), base);
    });

    test('moves with anything that does', () {
      final base = configFingerprint(_cfg());
      expect(configFingerprint(_cfg(model: 'claude-sonnet-5')), isNot(base));
      expect(configFingerprint(_cfg(effort: 'max')), isNot(base));
      expect(configFingerprint(_cfg(maxTokens: 64000)), isNot(base));
      expect(configFingerprint(_cfg(thinking: ThinkingMode.none)), isNot(base));
    });

    test('a field that never reaches the wire cannot split a team', () {
      // `reasoningEffort` is the OpenAI-style knob; an Anthropic request never
      // carries it. Likewise budgetTokens without `enabled` thinking.
      EvalConfig anthropic({String? reasoningEffort, int? budget}) => EvalConfig(
            id: 'x',
            label: 'X',
            model: 'claude-opus-5',
            effortTier: 'high',
            effortParam: 'high',
            thinking: ThinkingMode.adaptive,
            budgetTokens: budget,
            maxTokens: 128000,
            inputPricePerMTok: 5,
            outputPricePerMTok: 25,
            reasoningEffort: reasoningEffort,
          );
      final base = configFingerprint(anthropic());
      expect(configFingerprint(anthropic(reasoningEffort: 'low')), base);
      expect(configFingerprint(anthropic(budget: 8000)), base);
    });

    test('describeConfig explains the fingerprint', () {
      final d = describeConfig(_cfg(id: 'opus5-high', label: 'Opus 5 · high'));
      expect(d['id'], configFingerprint(_cfg()));
      expect(d['alias'], 'opus5-high');
      expect(d['label'], 'Opus 5 · high');
      expect(d['maxTokens'], 128000);
    });
  });

  test('thinking fidelity is labelled honestly', () {
    // Anthropic never returns raw reasoning — a summary at best, on any model.
    expect(thinkingFidelity(_cfg(model: 'claude-opus-5')), 'summarized');
    expect(thinkingFidelity(_cfg(model: 'claude-sonnet-4-6')), 'summarized');
    expect(
        thinkingFidelity(
            _cfg(model: 'claude-haiku-4-5', thinking: ThinkingMode.enabled)),
        'summarized');
    // Thinking switched off: there is nothing to show.
    expect(
        thinkingFidelity(
            _cfg(model: 'claude-haiku-4-5', thinking: ThinkingMode.none)),
        'none');
  });

  group('parseTeam', () {
    final a = _cfg(id: 'a'), b = _cfg(id: 'b', model: 'claude-sonnet-5');
    EvalConfig? resolve(String s) => {'a': a, 'b': b}[s];

    test('one config plays both roles', () {
      final t = parseTeam('a', resolve);
      expect(t.homogeneous, isTrue);
      expect(t.id, configFingerprint(a));
      expect(t.id, isNot(contains('+')));
    });

    test('spymaster+operative is a mixed team, and order matters', () {
      final ab = parseTeam('a+b', resolve), ba = parseTeam(' b + a ', resolve);
      expect(ab.homogeneous, isFalse);
      expect(ab.id, '${configFingerprint(a)}+${configFingerprint(b)}');
      expect(ba.id, isNot(ab.id));
    });

    test('a+a is the same team as a', () {
      expect(parseTeam('a+a', resolve).id, parseTeam('a', resolve).id);
    });

    test('rejects nonsense', () {
      for (final bad in ['', 'a+', '+a', 'a+b+a', 'zzz', 'a+zzz']) {
        expect(() => parseTeam(bad, resolve), throwsFormatException,
            reason: '"$bad"');
      }
    });
  });

  group('board selection', () {
    final all = loadEvalSet('small-v1').boards;
    List<String> ids(List b) => [for (final x in b) x.id as String];

    test('defaults to the whole set', () {
      expect(ids(selectBoards(all)), ids(all));
    });

    test('max alone is a prefix, as --max-boards always was', () {
      expect(ids(selectBoards(all, max: 5)),
          ['sa-001', 'sa-002', 'sa-003', 'sa-004', 'sa-005']);
    });

    test('skip then max plays fresh boards without replaying the prefix', () {
      expect(ids(selectBoards(all, skip: 5, max: 5)),
          ['sa-006', 'sa-007', 'sa-008', 'sa-009', 'sa-010']);
    });

    test('max past the end is clamped, not an error', () {
      expect(ids(selectBoards(all, skip: 8, max: 5)), ['sa-009', 'sa-010']);
    });

    test('selecting nothing is refused, never an empty run', () {
      expect(() => selectBoards(all, skip: all.length), throwsArgumentError);
      expect(() => selectBoards(all, skip: -1), throwsArgumentError);
      expect(() => selectBoards(all, max: 0), throwsArgumentError);
    });
  });

  group('schedule', () {
    final boards = loadEvalSet('small-v1').boards.sublist(0, 3);
    final t1 = ArenaTeam(_cfg(id: 'a'), _cfg(id: 'a'));
    final t2 = ArenaTeam(_cfg(model: 'm2'), _cfg(model: 'm2'));
    final t3 = ArenaTeam(_cfg(model: 'm3'), _cfg(model: 'm3'));

    test('every pairing plays every board in both orientations', () {
      final s = buildSchedule(
          runId: 'r', teams: [t1, t2, t3], boards: boards, repeats: 2);
      expect(s.length, 3 /*pairs*/ * 3 /*boards*/ * 2 /*sides*/ * 2);
      expect(s.map((m) => m.gameId).toSet().length, s.length);
      // Orientations are adjacent, and swap sides on the same board.
      for (var i = 0; i < s.length; i += 2) {
        expect(s[i].board.id, s[i + 1].board.id);
        expect(s[i].red.id, s[i + 1].blue.id);
        expect(s[i].blue.id, s[i + 1].red.id);
        expect(s[i].replay, s[i + 1].replay);
      }
      // Each team moves first exactly as often as its opponent.
      for (final t in [t1, t2, t3]) {
        final asRed = s.where((m) => m.red.id == t.id).length;
        final asBlue = s.where((m) => m.blue.id == t.id).length;
        expect(asRed, asBlue);
      }
    });

    test('--versus plays cross pairs only', () {
      final s = buildSchedule(
          runId: 'r', teams: [t1, t2], versus: [t3], boards: boards);
      expect(s.length, 2 * 3 * 2);
      expect(
          s.every((m) => m.red.id == t3.id || m.blue.id == t3.id), isTrue);
    });

    test('a pairing is never scheduled twice', () {
      // Regression: two aliases can resolve to one fingerprint, and a team can
      // be named on both sides of --versus. Either used to double every game —
      // double the bill, and an inflated game count on one leaderboard row.
      final t1again = ArenaTeam(_cfg(id: 'another-alias'), _cfg(id: 'x'));
      expect(t1again.id, t1.id);
      final once = buildSchedule(runId: 'r', teams: [t1, t2], boards: boards);
      for (final s in [
        buildSchedule(runId: 'r', teams: [t1, t1again, t2], boards: boards),
        buildSchedule(
            runId: 'r', teams: [t1, t2], versus: [t1, t2], boards: boards),
        buildSchedule(
            runId: 'r', teams: [t1], versus: [t2, t2], boards: boards),
      ]) {
        expect(s.length, once.length);
      }
    });

    test('a team never plays itself', () {
      expect(buildSchedule(runId: 'r', teams: [t1, t1], boards: boards),
          isEmpty);
    });

    test('--only-games picks games by number, matching another run id', () {
      // A voided game from one run is replayed under a new run id: the same
      // number must name the same board and sides.
      final old = buildSchedule(runId: 'v-2', teams: [t1, t2, t3], boards: boards);
      final again = buildSchedule(runId: 'v-3', teams: [t1, t2, t3], boards: boards);
      final picked = selectGames(again, ' 7,2 , 18');
      expect(picked.map((m) => m.gameId), ['v-3-0002', 'v-3-0007', 'v-3-0018']);
      for (final m in picked) {
        final o = old[gameNumber(m.gameId) - 1];
        expect(gameNumber(o.gameId), gameNumber(m.gameId));
        expect((m.board.id, m.red.id, m.blue.id), (o.board.id, o.red.id, o.blue.id));
      }
      expect(gameNumber('v2-rated-2-0277'), 277);
    });

    test('--only-games rejects bad lists instead of dropping games', () {
      final s = buildSchedule(runId: 'r', teams: [t1, t2], boards: boards);
      for (final bad in ['', '0', 'x', '3,3', '${s.length + 1}']) {
        expect(() => selectGames(s, bad), throwsFormatException, reason: bad);
      }
    });
  });

  group('bots', () {
    final board = loadEvalSet('small-v1').boards.first;
    ArenaSide side(String id, {required bool careful, required int seed}) {
      final bot = BotProvider(accuracy: careful ? 1 : 0, seed: seed);
      final actor = ArenaActor(configId: id, provider: bot, maxTokens: 1000);
      return ArenaSide(teamId: id, spymaster: actor, operative: actor);
    }

    test('play complete, legal, rated games from the prompt alone', () async {
      for (var seed = 1; seed <= 5; seed++) {
        final r = await playArenaGame(
          harness: kHarnessV1,
          gameId: 'g$seed',
          evalSetId: 'small-v1',
          board: board,
          red: side('careful', careful: true, seed: seed),
          blue: side('random', careful: false, seed: seed + 100),
        );
        expect(r.outcome, ArenaOutcome.win, reason: 'seed $seed');
        // No bot move was ever rejected: they read the prompt correctly.
        expect(r.events.every((e) => e.ok && e.rejections.isEmpty), isTrue,
            reason: 'seed $seed');
        // The careful bot never reveals a wrong card.
        expect(
            r.events
                .where((e) => e.team == 'red' && e.role == 'operative')
                .every((e) => e.guesses.every((g) => g.correct)),
            isTrue,
            reason: 'seed $seed');
      }
    });
  });
}
