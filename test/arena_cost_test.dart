// "$ per game" on the leaderboard is read by people choosing a model, so it is
// pinned against games whose cost is known by construction — and against the
// rule that an unknown price or a missing token count gives NO figure rather
// than a low one.

import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/eval_sets.dart';
import '../eval/src/arena/harness.dart';
import '../eval/src/arena/prices.dart';
import '../eval/src/arena/site_builder.dart';

final _fp = kHarnessV1.fingerprint();

const _configs = <String, Map<String, dynamic>>{
  'OPUS': {'id': 'OPUS', 'label': 'Opus', 'provider': 'anthropic', 'model': 'claude-opus-5'},
  'ASTRA': {'id': 'ASTRA', 'label': 'Astra', 'provider': 'openai', 'model': 'gpt-6.2-astra'},
  'HAIKU': {'id': 'HAIKU', 'label': 'Haiku', 'provider': 'anthropic', 'model': 'claude-haiku-4-5'},
  'MYSTERY': {'id': 'MYSTERY', 'label': 'Mystery', 'provider': 'openai', 'model': 'no-such-model'},
};

/// One event of [tokens] = (input, output); null means "not reported".
Map<String, dynamic> _event(String team, String role, String config, (int, int)? tokens) => {
      'turn': 1, 'team': team, 'role': role, 'configId': config, 'ok': true,
      if (role == 'spymaster') 'clue': {'word': 'X', 'count': 1},
      if (role == 'operative') 'guesses': const [],
      if (tokens != null) 'inputTokens': tokens.$1,
      if (tokens != null) 'outputTokens': tokens.$2,
    };

var _n = 0;
Map<String, dynamic> _game(String red, String blue, String winner,
        {(int, int)? redTokens = (1000000, 100000),
        (int, int)? blueTokens = (1000000, 100000),
        String? redOperative}) =>
    {
      'schema': 'saa.game.v1',
      'gameId': 'g${++_n}',
      'runId': 'r',
      'evalSet': 'small-v1',
      'boardId': 'sa-001',
      'replay': 0,
      'harness': {'id': 'arena-v1', 'fingerprint': _fp},
      'red': {
        'teamId': redOperative == null ? red : '$red+$redOperative',
        'spymaster': red,
        'operative': redOperative ?? red,
      },
      'blue': {'teamId': blue, 'spymaster': blue, 'operative': blue},
      'configs': _configs,
      'startingTeam': 'red',
      'outcome': 'win',
      'winner': winner,
      'endKind': 'agents',
      'endReason': '',
      'turns': 2,
      'startedAt': '2026-09-21T10:00:00.000Z',
      'events': [
        _event('red', 'spymaster', red, redTokens),
        _event('red', 'operative', redOperative ?? red, redTokens),
        _event('blue', 'spymaster', blue, blueTokens),
        _event('blue', 'operative', blue, blueTokens),
      ],
    };

Map<String, Map> _teams(List<Map<String, dynamic>> records) {
  final idx = buildSiteIndex(
    records: records,
    sets: [loadEvalSet('small-v1')],
    harness: kHarnessV1,
    now: DateTime.utc(2026, 9, 21),
  ).json;
  expect(idx['pricesAsOf'], kPricesAsOf);
  return {
    for (final t in (((idx['leaderboards'] as Map)['small-v1'] as Map)['teams'] as List).cast<Map>())
      t['team'] as String: t
  };
}

void main() {
  test('prices: Anthropic from the eval configs, others from the table', () {
    expect(priceFor('anthropic', 'claude-opus-5')!.outputPerMTok, 25);
    expect(priceFor('anthropic', 'claude-opus-5')!.verified, isTrue);
    expect(priceFor('openai', 'gpt-6.2-astra')!.inputPerMTok, 8);
    expect(priceFor('openai', 'gpt-6.2-astra')!.verified, isFalse);
    expect(priceFor('openai', 'gpt-6.3-astra')!.outputPerMTok, 40);
    expect(priceFor('openai', 'gpt-6.3-astra')!.verified, isFalse);
    expect(priceFor('google', 'gemini-4-argon')!.cost(1000000, 1000000), 12);
    expect(priceFor('openaiCompatible', 'qwen/qwen3.6-27b')!.outputPerMTok, 3.20);
    expect(priceFor('openaiCompatible', 'local/gemma-4-31b-mlx')!.verified, isFalse);
    expect(priceFor('openaiCompatible', 'some/unknown-local'), isNull);
    expect(priceFor('openai', 'no-such-model'), isNull);
    expect(priceFor('bot', 'bot:careful'), isNull);
    expect(priceFor(null, 'claude-opus-5'), isNull);
  });

  test('cost per game is both roles, input and output, at list price', () {
    // Each event: 1M in, 100k out. Opus: 2 × ($5 + $2.50). Astra: 2 × ($8 + $4).
    final t = _teams([_game('OPUS', 'ASTRA', 'red'), _game('ASTRA', 'OPUS', 'blue')]);
    expect(t['OPUS']!['costPerGame'], 15.0);
    expect(t['OPUS']!['costVerified'], isTrue);
    expect(t['OPUS']!['costGames'], 2);
    expect(t['ASTRA']!['costPerGame'], 24.0);
    expect(t['ASTRA']!['costVerified'], isFalse); // a third-party price
  });

  test('a mixed team is priced role by role', () {
    final t = _teams([_game('OPUS', 'ASTRA', 'red', redOperative: 'HAIKU')]);
    // Opus clue $7.50 + Haiku guesses ($1 + $0.50).
    expect(t['OPUS+HAIKU']!['costPerGame'], 9.0);
  });

  test('an unknown price or a silent call gives no figure, never a low one', () {
    final t = _teams([
      _game('OPUS', 'MYSTERY', 'red'),
      // Astra's tokens went unreported in this game: it does not count…
      _game('ASTRA', 'OPUS', 'red', redTokens: null),
      // …but this one does.
      _game('ASTRA', 'OPUS', 'red'),
    ]);
    expect(t['MYSTERY']!['costPerGame'], isNull);
    expect(t['MYSTERY']!.containsKey('costFrontier'), isFalse);
    expect(t['ASTRA']!['costPerGame'], 24.0);
    expect(t['ASTRA']!['costGames'], 1);
  });

  test('the cost frontier: nobody is rated as high for less', () {
    // Opus beats everyone; Haiku is cheapest; Astra is dearer AND weaker than Opus.
    final games = [
      for (var i = 0; i < 6; i++) _game('OPUS', 'ASTRA', 'red'),
      for (var i = 0; i < 6; i++) _game('OPUS', 'HAIKU', 'red'),
      for (var i = 0; i < 6; i++) _game('ASTRA', 'HAIKU', i < 4 ? 'red' : 'blue'),
    ];
    final t = _teams(games);
    expect(t['OPUS']!['elo'], greaterThan(t['ASTRA']!['elo'] as num));
    expect(t['ASTRA']!['elo'], greaterThan(t['HAIKU']!['elo'] as num));
    expect(t['OPUS']!['costFrontier'], isTrue); // the strongest
    expect(t['HAIKU']!['costFrontier'], isTrue); // the cheapest
    expect(t['ASTRA']!['costFrontier'], isFalse); // Opus is stronger and cheaper
  });
}
