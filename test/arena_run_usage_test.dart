import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/run_usage.dart';

Map<String, Object?> _game({
  required String red,
  required String blue,
  required List<Map<String, Object?>> events,
}) =>
    {
      'red': {'teamId': red},
      'blue': {'teamId': blue},
      'configs': {
        'astra': {'provider': 'openai', 'model': 'gpt-6.2-astra'},
        'mystery': {'provider': 'openai', 'model': 'no-such-model'},
      },
      'events': events,
    };

Map<String, Object?> _event(String team, String config, List<Map<String, Object?>> calls) =>
    {'team': team, 'configId': config, 'calls': calls};

void main() {
  test('tallies tokens and list cost by team and in total', () {
    final u = RunUsage()
      ..addGame(_game(red: 'astra', blue: 'astra2', events: [
        _event('red', 'astra', [
          {'inputTokens': 1000000, 'outputTokens': 100000, 'cachedInputTokens': 400000},
        ]),
        _event('blue', 'astra', [
          {'inputTokens': 500000, 'outputTokens': 50000},
        ]),
      ]));
    final j = u.toJson();
    final total = j['total'] as Map;
    expect(total['games'], 1);
    expect(total['inputTokens'], 1500000);
    expect(total['cachedInputTokens'], 400000);
    expect(total['outputTokens'], 150000);
    // 1.5M × $8 + 0.15M × $40 = $12 + $6, at list price (cache ignored).
    expect(total['listCostUsd'], 18.0);
    expect(total['priceVerified'], isFalse);
    final red = (j['byTeam'] as Map)['astra'] as Map;
    expect(red['listCostPerGameUsd'], 12.0);
    expect(u.teamPerGame('astra2').outputTokensPerGame, 50000);
    expect(u.summaryLine(), contains('\$18.00 at list price'));
  });

  test('an unpriced model or an unreported call gives no cost, not a guess', () {
    final u = RunUsage()
      ..addGame(_game(red: 'a', blue: 'b', events: [
        _event('red', 'mystery', [
          {'inputTokens': 10, 'outputTokens': 10},
        ]),
        _event('blue', 'astra', [
          {'latencyMs': 5},
        ]),
      ]));
    expect(u.teamPerGame('a').listCostPerGame, isNull);
    expect(u.teamPerGame('a').outputTokensPerGame, 10);
    expect(u.teamPerGame('b').listCostPerGame, isNull);
    expect(u.teamPerGame('b').outputTokensPerGame, isNull);
    expect((u.toJson()['total'] as Map)['listCostUsd'], isNull);
    expect(u.summaryLine(), contains('list cost unknown'));
  });

  test('a voided game counts in the total but not in a team\'s per-game figures', () {
    final u = RunUsage()
      ..addGame(_game(red: 'a', blue: 'b', events: [
        _event('red', 'astra', [
          {'inputTokens': 1000000, 'outputTokens': 0},
        ]),
      ]))
      ..addGame({
        ..._game(red: 'a', blue: 'b', events: [
          _event('red', 'astra', [
            {'inputTokens': 1000000, 'outputTokens': 0},
          ]),
        ]),
        'outcome': 'voided',
      });
    final total = u.toJson()['total'] as Map;
    expect(total['listCostUsd'], 16.0);
    expect(total['voidedGames'], 1);
    expect(u.teamPerGame('a').listCostPerGame, 8.0);
    expect(u.summaryLine(), contains('2 games played (1 voided)'));
  });

  test('a failed call reports no usage and is not billed', () {
    final u = RunUsage()
      ..addGame(_game(red: 'a', blue: 'b', events: [
        _event('red', 'astra', [
          {'error': '429 rate limited'},
          {'inputTokens': 1000000, 'outputTokens': 0},
        ]),
      ]));
    expect(u.teamPerGame('a').listCostPerGame, 8.0);
    expect(((u.toJson()['byTeam'] as Map)['a'] as Map)['failedCalls'], 1);
  });
}
