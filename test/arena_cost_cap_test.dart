// --max-cost: what stops a requested run from costing more than was agreed.

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/cost_cap.dart';
import '../eval/src/arena/prices.dart';

/// Plays up to [costs].length games, [workers] at a time, as arena_run does.
Future<({int played, CostCap cap})> play(List<double?> costs, double max,
    {int workers = 1}) async {
  final cap = CostCap(max, gamesPlanned: costs.length);
  final random = Random(1);
  var next = 0, played = 0;
  Future<void> worker() async {
    while (next < costs.length) {
      if (!await cap.admit()) return;
      if (next >= costs.length) return cap.release();
      final cost = costs[next++];
      await Future<void>.delayed(Duration(milliseconds: random.nextInt(4)));
      cap.finished(cost);
      played++;
    }
  }

  await Future.wait([for (var i = 0; i < workers; i++) worker()]);
  return (played: played, cap: cap);
}

void main() {
  test('a run that costs what was expected plays every game', () async {
    for (final workers in [1, 4, 6]) {
      final r = await play(List.filled(40, 0.25), 15, workers: workers);
      expect(r.played, 40, reason: '$workers workers');
      expect(r.cap.spent, closeTo(10, 1e-9));
    }
  });

  test('a run dearer than expected stops at the cap, never past it', () async {
    for (final workers in [1, 4, 6]) {
      final r = await play(List.filled(40, 1.0), 15, workers: workers);
      expect(r.played, lessThan(40));
      expect(r.cap.stopped, isTrue);
      // Only the games started before any cost was known could go over.
      expect(r.cap.spent, lessThanOrEqualTo(15), reason: '$workers workers');
      expect(r.cap.spent, greaterThan(13), reason: 'the cap is used, not wasted');
    }
  });

  test('a game of unknown cost is never free', () async {
    final cap = CostCap(10, gamesPlanned: 10);
    await cap.admit();
    cap.finished(null);
    expect(cap.spent, 1); // the cap's share of one game
    await cap.admit();
    cap.finished(null, atLeast: 5);
    expect(cap.spent, 6);
  });

  test('games under way are counted before another starts', () async {
    final cap = CostCap(3, gamesPlanned: 3);
    expect(await cap.admit(), isTrue);
    expect(await cap.admit(), isTrue);
    expect(await cap.admit(), isTrue);
    var answered = false;
    final fourth = cap.admit().then((v) {
      answered = true;
      return v;
    });
    await Future<void>.delayed(Duration.zero);
    expect(answered, isFalse, reason: 'it waits to see what they cost');
    cap.finished(0.2);
    expect(await fourth, isTrue);
  });

  test('a game is priced from its calls; bots and own hardware are free', () {
    Map game(String provider, Object? out) => {
          'outcome': 'win',
          'red': {'teamId': 'a'}, 'blue': {'teamId': 'a'},
          'configs': {'a': {'provider': provider, 'model': 'm'}},
          'events': [
            {'team': 'red', 'configId': 'a', 'calls': [
              {'inputTokens': 1000000, 'outputTokens': 1000000},
              {'inputTokens': 1000000, 'outputTokens': out},
            ]},
          ],
        };
    final priceOf = cappedPrices({'openrouter|m': const ModelPrice(1, 2)});
    expect(gameListCost(game('openrouter', 0), priceOf).cost, 4);
    final partly = gameListCost(game('openrouter', null), priceOf);
    expect(partly.cost, isNull);
    expect(partly.floor, 3);
    expect(gameListCost(game('bot', null), priceOf).cost, 0);
    expect(gameListCost(game('openaiCompatible', null), priceOf).cost, 0);
  });

  test('OpenRouter prices cover the direct APIs, not free or routed models', () {
    final p = parseOpenRouterPrices(jsonEncode({'data': [
      {'id': 'openai/x', 'pricing': {'prompt': '0.000002', 'completion': '0.00001'}},
      {'id': 'anthropic/claude-x-1.5', 'pricing': {'prompt': '0.000001', 'completion': '0.000005'}},
      {'id': 'a/free:free', 'pricing': {'prompt': '0', 'completion': '0'}},
      {'id': 'openrouter/auto', 'pricing': {'prompt': '-1', 'completion': '-1'}},
    ]}));
    expect(p.keys, {'openrouter|openai/x', 'openai|x',
        'openrouter|anthropic/claude-x-1.5', 'anthropic|claude-x-1-5'});
    expect(p['openai|x']!.inputPerMTok, closeTo(2, 1e-9));
    expect(p['openai|x']!.outputPerMTok, closeTo(10, 1e-9));
  });

  test('arena_run records the cap, and refuses a nonsense one', () {
    final tmp = Directory.systemTemp.createTempSync('cap_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    ProcessResult run(String max) => Process.runSync('dart', [
          'run', 'eval/bin/arena_run.dart', '--set', 'small-v2', '--max-boards', '1',
          '--teams', 'bot:careful,bot:p50', '--max-cost', max,
          '--origin', 'request:77:some-one', '--out', '${tmp.path}/out',
        ]);
    for (final bad in ['0', 'NaN', 'lots']) {
      expect(run(bad).exitCode, 2, reason: bad);
    }
    final r = run('5');
    expect(r.exitCode, 0, reason: '${r.stderr}');
    final json = jsonDecode(File('${tmp.path}/out/run.json').readAsStringSync()) as Map;
    expect(json['costCap'], {'maxUsd': 5, 'listCostUsd': 0, 'stopped': false});
    expect(json['origin'], {'kind': 'request', 'issue': 77, 'by': 'some-one'});
    final games = Directory('${tmp.path}/out/games').listSync().whereType<File>();
    expect(games, isNotEmpty);
    for (final f in games) {
      expect((jsonDecode(f.readAsStringSync()) as Map)['origin'], json['origin']);
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
