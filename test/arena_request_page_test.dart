// The "Request a run" page: the catalog it is built from, and its cost
// arithmetic, which lives in arena/web/request.js and is run under node.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/prices.dart';
import '../eval/src/arena/providers.dart';
import '../eval/src/arena/run_catalog.dart';
import '../eval/src/arena/teams.dart';
import '../eval/src/arena/versions.dart';

/// Loads request.js with a stub page and returns what [body] evaluates to.
Object? _js(String body) {
  final script = '''
    const SAA = globalThis.SAA = { views: {}, h() {}, money: (v) => '\$' + v };
    const src = require('fs').readFileSync('arena/web/request.js', 'utf8');
    new Function('SAA', src)(SAA);
    console.log(JSON.stringify((() => { $body })()));
  ''';
  final r = Process.runSync('node', ['-e', script]);
  if (r.exitCode != 0) fail('node: ${r.stderr}');
  return jsonDecode(r.stdout as String);
}

const _measured = '''
  const measured = [
    { provider: 'openai', model: 'a', effort: 'medium', input: 10000, output: 1000, costPerGame: 0.5 },
    { provider: 'openai', model: 'b', effort: 'medium', input: 10000, output: 3000, costPerGame: 0.7 },
    { provider: 'google', model: 'c', effort: 'high', input: 10000, output: 50000, costPerGame: 0.9 },
  ];
  const price = { input: 1, output: 10 };
  const side = (provider, model, effort, p = price) => SAA.sideCost({ provider, model, effort }, measured, p);
''';

void main() {
  final hasNode = () {
    try {
      return Process.runSync('node', ['--version']).exitCode == 0;
    } on ProcessException {
      return false;
    }
  }();

  group('catalog', () {
    final catalog = buildRunCatalog();

    test('offers only providers a real game has been played through', () {
      final ids = [for (final p in catalog['providers'] as List) (p as Map)['id']];
      expect(ids, containsAll(['anthropic', 'openai', 'google', 'openrouter']));
      expect(ids.every((id) => providerById(id as String)!.verified), isTrue);
    });

    test('every listed model has the price the leaderboard uses', () {
      final models = (catalog['models'] as List).cast<Map>();
      expect(models, isNotEmpty);
      for (final m in models) {
        final p = priceFor(m['provider'] as String, m['model'] as String)!;
        expect([m['input'], m['output']], [p.inputPerMTok, p.outputPerMTok]);
      }
    });

    test('suggested opponents are registry teams, and requests go to the newest version', () {
      for (final spec in kSuggestedOpponents) {
        expect(parseTeam(spec, registryConfig).homogeneous, isTrue);
      }
      expect(catalog['version'], kArenaVersions.first.id);
      expect(versionForSet(catalog['evalSet'] as String)!.id, catalog['version']);
    });
  });

  test('the cost cap is half as much again as expected, rounded up', () {
    expect(_js('''
      const cap = (cost, unknown = []) => SAA.costCap({ cost, unknown });
      return [cap(10), cap(10.1), cap(2.41), cap(0.101), cap(10, ['x']), cap(0),
        SAA.capText(16), SAA.capText(3.7)];
    '''), [15, 16, 3.7, 0.16, null, null, r'\$16', r'\$3.70'].map((v) => v is String ? v.replaceAll(r'\', '') : v));
  }, skip: hasNode ? false : 'node is not installed');

  group('expected cost', () {
    test('a team that has played costs what it has cost', () {
      expect(_js("$_measured return side('openai', 'a', 'medium');"),
          {'cost': 0.5, 'low': 0.5, 'high': 0.5, 'basis': 'measured'});
    });

    test('another effort of the same model scales its own tokens', () {
      // 10k in at $1 + 2k out at $10, per million.
      final s = _js("$_measured return side('openai', 'a', 'high');") as Map;
      expect(s['basis'], 'effort');
      expect(s['cost'], closeTo(0.03, 1e-9));
      expect(s['low'], closeTo(0.02, 1e-9));
      expect(s['high'], closeTo(0.05, 1e-9));
    });

    test('a new model is judged by its provider, or by every team', () {
      final s = _js("$_measured return side('openai', 'new', 'medium');") as Map;
      expect(s['basis'], 'provider');
      expect(s['cost'], closeTo(0.03, 1e-9));
      // One Google team is too few to judge a second by.
      final g = _js("$_measured return side('google', 'new', 'high');") as Map;
      expect(g['basis'], 'all');
      expect(g['high'], closeTo(0.51, 1e-9));
    });

    test('an unknown price is unknown, never guessed', () {
      expect(_js("$_measured return side('openai', 'new', 'medium', null);"), isNull);
      final t = _js('''$_measured
        const t = SAA.runCost({ models: [{ provider: 'openai', model: 'new', effort: 'low' }],
          opponents: [measured[0]], boards: 10 }, measured, () => null);
        return [t.unknown, t.cost, SAA.costText(t)];''') as List;
      expect(t[0], ['openai:new@low']);
      expect(t[1], closeTo(10, 1e-9));
      expect(t[2], startsWith('at least'));
    });

    test('both sides of every game are counted', () {
      // 1 model x 2 opponents x 10 boards x 2 sides = 40 games.
      final t = _js('''$_measured
        return SAA.runCost({ models: [measured[2]], opponents: [measured[0], measured[1]], boards: 10 },
          measured, () => price);''') as Map;
      expect(t['games'], 40);
      expect(t['cost'], closeTo(40 * 0.9 + 20 * 0.5 + 20 * 0.7, 1e-9));
    });
  }, skip: hasNode ? false : 'node is not installed');

  test('OpenRouter\'s list becomes catalog entries, without what cannot play', () {
    final got = _js(r'''
      const m = (id, more = {}) => ({ id, pricing: { prompt: '0.000004', completion: '0.00002' },
        architecture: { output_modalities: ['text'] }, reasoning: { supported_efforts: ['high'] }, ...more });
      return SAA.fromOpenRouter([m('anthropic/claude-opus-5.6'), m('x/y:free'), m('~x/y-latest'),
        m('x/router', { pricing: { prompt: '-1', completion: '-1' } }), m('x/plain', { reasoning: null }),
        m('x/draws', { architecture: { output_modalities: ['image', 'text'] } })])
        .map((e) => SAA.specOf({ ...e, effort: 'high' }) + ' ' + e.input + '/' + e.output);
    ''');
    expect(got, [
      'openrouter:anthropic/claude-opus-5.6@high 4/20',
      'anthropic:claude-opus-5-6@high 4/20',
    ]);
  }, skip: hasNode ? false : 'node is not installed');
}
