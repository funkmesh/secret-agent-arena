// The board screen decides which boards an eval set is frozen with, so its
// rule and its refusal to touch a pinned set are pinned here. No model is
// called: probes are scripted.

import 'dart:convert';
import 'dart:io';

import 'package:codenames_ai/ai/provider.dart';
import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/board_screen.dart';
import '../eval/src/arena/eval_sets.dart';
import '../eval/src/arena/harness.dart';
import '../eval/src/arena/turn_probe.dart';
import '../eval/src/boards.dart';

SideProbe _side(String colour, List<int> found) =>
    SideProbe(colour: colour, found: found, failed: 0, clues: const []);

final _words = File('assets/words/codenames_words.txt')
    .readAsLinesSync()
    .map((w) => w.trim())
    .where((w) => w.isNotEmpty)
    .toList();

EvalBoard _candidate(int i) =>
    candidateBoard(_words, index: i, seedBase: 9000, prefix: 'sb');

BoardProbe _probe(int i, List<int> starter, List<int> second) => BoardProbe(
    board: _candidate(i), seed: 9000 + i - 1, starter: _side('red', starter), second: _side('blue', second));

/// Points at its first [reach] own words and reveals exactly those.
class _Reach implements LlmProvider {
  final int Function(String system) reach;
  _Reach(this.reach);
  @override
  String get displayName => 'reach';

  static List<String> _line(String text, String marker) {
    final at = text.indexOf(marker);
    final line = text.substring(at + marker.length).split('\n').first.trim();
    return [for (final w in line.split(',')) w.trim()];
  }

  final _targets = <String, List<String>>{};

  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
      {double? temperature,
      int? maxTokens,
      Map<String, dynamic>? jsonSchema,
      String schemaName = 'response'}) async {
    final system = messages.first.content, user = messages[1].content;
    final team = system.contains('the Red team') ? 'red' : 'blue';
    if (system.contains('Spymaster in')) {
      final own = _line(user, 'make them guess ALL of these:');
      final t = _targets[team] = own.take(reach(system)).toList();
      return LlmResponse(
          content: jsonEncode(
              {'reasoning': 'r', 'word': 'ZEPHYR', 'count': t.length, 'targets': t}));
    }
    final hidden = _line(user, 'Remaining words on the board:');
    final next = _targets[team]!.where(hidden.contains);
    return LlmResponse(
        content: jsonEncode(next.isEmpty
            ? {'reasoning': 's', 'stop': true}
            : {'reasoning': 'g', 'guess': next.first}));
  }
}

void main() {
  group('rule', () {
    const rule = ScreenRule();

    test('a balanced board passes', () {
      expect(rule.reject(_probe(1, [2, 2, 3, 1], [2, 2, 2, 2])), isNull);
      expect(rule.reject(_probe(1, [3, 3, 2, 2], [2, 2, 1, 1])), isNull); // gap +1.0
    });

    test('a gap of more than one agent between the colours is rejected', () {
      // sa-009 in small-v1: 3.79 for the starter against 1.97.
      final why = rule.reject(_probe(1, [3, 3, 3, 3], [2, 2, 1, 2]));
      expect(why, contains('gap +1.25'));
      expect(rule.reject(_probe(1, [1, 1, 1, 1], [3, 2, 3, 2])), contains('gap -1.50'));
    });

    test('an opening clue that finds four or more in half the probes is rejected', () {
      final why = rule.reject(_probe(1, [4, 4, 2, 2], [3, 3, 3, 3]));
      expect(why, contains('red\'s opening clue found 4+ agents in 2 of 4 probes'));
      expect(rule.reject(_probe(1, [4, 3, 3, 3], [3, 3, 3, 3])), isNull); // 1 of 4
    });

    test('a side with no completed probe is not judged on size', () {
      expect(rule.reject(_probe(1, [], [])), isNull);
    });
  });

  group('candidates', () {
    test('depend only on their own seed', () {
      final a = _candidate(7), b = _candidate(7);
      expect(a.id, 'sb-007');
      expect(jsonEncode(a.toJson()), jsonEncode(b.toJson()));
      expect(jsonEncode(_candidate(8).toJson()), isNot(jsonEncode(a.toJson())));
      // A legal key: 9 for the starter, 8, 7 bystanders, 1 assassin.
      int n(String k) => a.kinds.where((x) => x == k).length;
      expect(n('bystander'), 7);
      expect(n('assassin'), 1);
      expect([n('redAgent'), n('blueAgent')]..sort(), [8, 9]);
    });

    test('are not small-v1 boards', () {
      final v1 = {for (final b in loadEvalSet('large-v1').boards) jsonEncode(b.words)};
      for (var i = 1; i <= 30; i++) {
        expect(v1.contains(jsonEncode(_candidate(i).words)), isFalse);
      }
    });
  });

  group('screening', () {
    test('goes through candidates in order until enough pass', () async {
      final seen = <int>[];
      final out = await screenBoards(
        count: 2,
        maxCandidates: 10,
        candidate: _candidate,
        probe: (board, i) async {
          seen.add(i);
          // Candidate 2 has a dominant opener.
          return i == 2 ? _probe(i, [4, 4, 4], [2, 2, 2]) : _probe(i, [2, 2, 2], [2, 2, 2]);
        },
      );
      expect(seen, [1, 2, 3]);
      expect([for (final s in out) s.accepted], [true, false, true]);
      expect(out[1].toJson()['why'], contains('4+ agents'));
      expect(out[1].toJson()['id'], 'sb-002');
    });

    test('stops at the candidate limit even when too few passed', () async {
      final out = await screenBoards(
        count: 5,
        maxCandidates: 3,
        candidate: _candidate,
        probe: (board, i) async => _probe(i, [4, 4], [1, 1]),
      );
      expect(out.length, 3);
      expect(out.where((s) => s.accepted), isEmpty);
    });
  });

  group('probeBoard', () {
    test('plays the opening clue for each colour under the real harness', () async {
      // Reaches for 4 as red and 2 as blue, and always delivers.
      final model = _Reach((system) => system.contains('the Red team') ? 4 : 2);
      final board = _candidate(1);
      final p = await probeBoard(
        harness: kHarnessV2,
        board: board,
        seed: 9000,
        panel: [ProbeActor(model, maxTokens: 1000)],
        samples: 2,
      );
      final red = board.startingTeam == 'red' ? p.starter : p.second;
      final blue = board.startingTeam == 'red' ? p.second : p.starter;
      expect(red.colour, 'red');
      expect(red.found, [4, 4]);
      expect(blue.found, [2, 2]);
      expect(red.clues, ['ZEPHYR 4', 'ZEPHYR 4']);
      expect(const ScreenRule().reject(p), contains('red\'s opening clue found 4+'));
    });

    test('a provider failure aborts instead of judging the board', () async {
      final failing = _Failing();
      expect(
          () => probeBoard(
                harness: kHarnessV2,
                board: _candidate(1),
                seed: 9000,
                panel: [ProbeActor(failing, maxTokens: 1000)],
                samples: 1,
              ),
          throwsA(isA<ScreenAborted>()));
    });

    test('needs a one-card-at-a-time harness', () {
      expect(
          () => probeBoard(
                harness: kHarnessV1,
                board: _candidate(1),
                seed: 9000,
                panel: [ProbeActor(_Reach((_) => 1), maxTokens: 1000)],
                samples: 1,
              ),
          throwsArgumentError);
    });
  });

  group('screen_boards (as a process)', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('screen_'));
    tearDown(() => tmp.deleteSync(recursive: true));
    ProcessResult run(List<String> args) =>
        Process.runSync('dart', ['run', 'eval/bin/screen_boards.dart', ...args]);

    test('a bot dry run writes a set, a pin and a report — outside eval/sets', () {
      final r = run([
        '--set', 'small-v9', '--count', '2', '--panel', 'bot:careful',
        '--samples', '1', '--out', tmp.path,
      ]);
      expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
      final set = EvalSet.fromJson(
          jsonDecode(File('${tmp.path}/small-v9.json').readAsStringSync()));
      final manifest = jsonDecode(File('${tmp.path}/MANIFEST.json').readAsStringSync()) as Map;
      final pin = manifest['small-v9'] as Map;
      expect(set.boards.length, 2);
      expect(pin['sha256'], set.contentHash);
      final screening = pin['screening'] as Map;
      expect(screening['harness'], 'arena-v2');
      expect((screening['candidates'] as List).where((c) => (c as Map)['accepted'] == true).length, 2);
      expect(File('${tmp.path}/small-v9.screen.json').existsSync(), isTrue);

      // The same set id again is refused: a pinned set is never rewritten.
      final again = run([
        '--set', 'small-v9', '--count', '2', '--panel', 'bot:careful', '--out', tmp.path,
      ]);
      expect(again.exitCode, 2);
      expect(again.stderr, contains('already exists'));
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('refuses a bot panel in eval/sets, a shipped set id, and a missing key', () {
      final bots = run(['--set', 'small-v9', '--count', '2', '--panel', 'bot:careful']);
      expect(bots.exitCode, 2);
      expect(bots.stderr, contains('dry run'));

      final shipped = run(['--set', 'small-v1', '--count', '2', '--panel', 'bot:careful']);
      expect(shipped.exitCode, 2);
      expect(shipped.stderr, contains('already exists'));

      final noKey = Process.runSync(
          'dart',
          ['run', 'eval/bin/screen_boards.dart', '--set', 'small-v9', '--count', '1',
            '--panel', 'haiku-medium', '--out', tmp.path],
          environment: {'ANTHROPIC_API_KEY': ''});
      expect(noKey.exitCode, 3);
      expect(noKey.stderr, contains('ANTHROPIC_API_KEY is not set'));
      expect(File('${tmp.path}/small-v9.json').existsSync(), isFalse);
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}

class _Failing implements LlmProvider {
  @override
  String get displayName => 'failing';
  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
          {double? temperature,
          int? maxTokens,
          Map<String, dynamic>? jsonSchema,
          String schemaName = 'response'}) =>
      throw LlmException('503');
}
