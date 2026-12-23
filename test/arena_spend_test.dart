// Spend is money, so each figure is pinned against games whose token counts
// and prices are known.

import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/prices.dart';
import '../eval/src/arena/spend.dart';

Map<String, dynamic> _event(String team, String config, {int? input, int? output}) => {
      'team': team, 'role': 'spymaster', 'configId': config, 'ok': true,
      'inputTokens': ?input,
      'outputTokens': ?output,
    };

Map<String, dynamic> _game(String id, String run, List<Map<String, dynamic>> events,
        {String outcome = 'win'}) =>
    {
      'gameId': id, 'runId': run, 'outcome': outcome,
      'red': {'teamId': 'A'}, 'blue': {'teamId': 'B'},
      'events': events,
    };

void main() {
  const hosted = 'openrouter', model = 'z-ai/glm-5.4';
  final price = priceFor(hosted, model)!;
  final configs = <String, dynamic>{
    'A': {'label': 'GLM', 'provider': hosted, 'model': model},
    'B': {'label': 'Local', 'provider': 'openaiCompatible', 'model': 'openai/gpt-oss-20b'},
    'bot': {'label': 'Bot', 'provider': 'bot', 'model': 'careful'},
    'X': {'label': 'Unknown', 'provider': 'openrouter', 'model': 'nobody/knows'},
  };

  test('a hosted model is costed at list price, per model and per run', () {
    final s = buildSpend([
      _game('g1', 'r1', [
        _event('red', 'A', input: 1000000, output: 500000),
        _event('red', 'A', input: 1000000, output: 500000),
      ]),
      _game('g2', 'r2', [_event('red', 'A', input: 2000000, output: 0)]),
    ], configs);
    final a = (s['configs'] as List).single as Map;
    expect(a['games'], 2);
    expect(a['inputTokens'], 4000000);
    expect(a['outputTokens'], 1000000);
    expect(a['cost'], closeTo(price.cost(4000000, 1000000), 1e-4));
    expect(s['total'], a['cost']);
    expect((s['runs'] as Map)['r1'], closeTo(price.cost(2000000, 1000000), 1e-4));
    expect((s['runs'] as Map)['r2'], closeTo(price.cost(2000000, 0), 1e-4));
    expect(s['unpricedEvents'], 0);
  });

  test('the clue-giving share is per game played in that role', () {
    Map<String, dynamic> as(String role, int input) =>
        {..._event('red', 'A', input: input, output: 0), 'role': role};
    final s = buildSpend([
      _game('g1', 'r1', [as('spymaster', 1000000), as('operative', 3000000)]),
      // A mixed team: A only guesses here, which must not dilute its clues.
      _game('g2', 'r1', [as('operative', 3000000)]),
    ], configs);
    expect(((s['configs'] as List).single as Map)['clueShare'], 0.25);
    // Known only once both roles have been played.
    final one = buildSpend([_game('g1', 'r1', [as('spymaster', 1000000)])], configs);
    expect((one['configs'] as List).single as Map, isNot(contains('clueShare')));
  });

  test('voided games count: they were paid for', () {
    final s = buildSpend([
      _game('g1', 'r1', [_event('red', 'A', input: 1000000, output: 0)], outcome: 'voided'),
    ], configs);
    expect(s['games'], 1);
    expect(s['total'], closeTo(price.cost(1000000, 0), 1e-4));
  });

  test('a locally served model is an estimate, kept out of the total and the run', () {
    final s = buildSpend([
      _game('g1', 'r1', [
        _event('red', 'A', input: 1000000, output: 0),
        _event('blue', 'B', input: 1000000, output: 1000000),
      ]),
    ], configs);
    final b = (s['configs'] as List).firstWhere((c) => c['config'] == 'B') as Map;
    expect(b['estimated'], isTrue);
    expect(b['cost'], greaterThan(0));
    expect(s['estimatedLocal'], b['cost']);
    expect(s['total'], closeTo(price.cost(1000000, 0), 1e-4));
    expect((s['runs'] as Map)['r1'], s['total']);
  });

  test('an event with no token counts, or no price, is counted as unpriced', () {
    final s = buildSpend([
      _game('g1', 'r1', [
        _event('red', 'A', input: 1000000, output: 0),
        _event('red', 'A'), // a failed call: the provider reported nothing
        _event('blue', 'X', input: 5, output: 5), // no price known
      ]),
    ], configs);
    expect(s['unpricedEvents'], 2);
    expect(s['partialRuns'], ['r1']);
    final x = (s['configs'] as List).firstWhere((c) => c['config'] == 'X') as Map;
    expect(x['cost'], isNull);
    expect(s['total'], closeTo(price.cost(1000000, 0), 1e-4));
  });

  test('scripted bots cost nothing and are not listed', () {
    final s = buildSpend([
      _game('g1', 'r1', [_event('red', 'bot')]),
    ], configs);
    expect(s['configs'], isEmpty);
    expect(s['total'], 0);
    expect(s['unpricedEvents'], 0);
  });
}
