// The "Request a run" page: the catalog it is built from, and its cost
// arithmetic, which lives in arena/web/request.js and is run under node.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/byok.dart';
import '../eval/src/arena/prices.dart';
import '../eval/src/arena/providers.dart';
import '../eval/src/arena/run_catalog.dart';
import '../eval/src/arena/teams.dart';
import '../eval/src/arena/versions.dart';

/// Loads request.js with a stub page and returns what [body] evaluates to.
Object? _js(String body) {
  final script = '''
    const SAA = globalThis.SAA = { views: {}, h() {}, money: (v) => '\$' + v };
    new Function('SAA', require('fs').readFileSync('arena/web/picker.js', 'utf8'))(SAA);
    const src = require('fs').readFileSync('arena/web/request.js', 'utf8');
    new Function('SAA', src)(SAA);
    new Function('SAA', require('fs').readFileSync('arena/web/own-keys.js', 'utf8'))(SAA);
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

  test('the range shown never passes the cap', () {
    expect(_js('''
      const text = (high, unknown = []) => SAA.costText({ rows: [1, 2], unknown, cost: 1.8, low: 1.46, high });
      return [text(2.74), text(2.5), text(2.74, ['x'])];
    '''), [
      r'about $1.80 (could be $1.46 to $2.70)',
      r'about $1.80 (could be $1.46 to $2.50)',
      // No cap without a price for every team.
      r'at least about $1.80 (could be $1.46 to $2.74)',
    ]);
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

  group('mixed teams', () {
    const mixed = '''
      const a = { ...measured[0], clueShare: 0.4 }, c = { ...measured[2], clueShare: 0.7 };
      const known = [a, measured[1], c], team = SAA.teamOf(a, c);
    ''';

    test('are named as arena_run reads them, and one model twice is one model', () {
      final got = _js('''$_measured $mixed
        return [SAA.specOf(team), SAA.specOf(SAA.teamOf(a, { ...a })), SAA.specOf(SAA.teamOf(c, a))];''') as List;
      expect(got, ['openai:a@medium+google:c@high', 'openai:a@medium', 'google:c@high+openai:a@medium']);
      final team = parseTeam(got[0] as String, registryConfig);
      expect([team.homogeneous, team.spymaster.model, team.operative.model], [false, 'a', 'c']);
    });

    test('cost each model for the role it plays', () {
      // 0.4 of a's 0.50 for the clues, and 0.3 of c's 0.90 for the guesses.
      final s = _js('$_measured $mixed return SAA.teamCost(team, known, () => price);') as Map;
      expect(s['basis'], 'mixed');
      expect(s['clues'], closeTo(0.2, 1e-9));
      expect(s['guesses'], closeTo(0.27, 1e-9));
      expect(s['cost'], closeTo(0.47, 1e-9));
    });

    test('that have played cost what they have cost', () {
      final s = _js('''$_measured $mixed
        return SAA.teamCost(team, [...known, { ...team, costPerGame: 0.33 }], () => price);''') as Map;
      expect([s['cost'], s['basis']], [0.33, 'measured']);
    });

    test('have no price when either model has none', () {
      final t = _js('''$_measured $mixed
        const half = SAA.teamOf(a, { provider: 'openai', model: 'new', effort: 'low' });
        const t = SAA.runCost({ models: [half], opponents: [a], boards: 1 }, known, () => null);
        return [t.unknown, SAA.costCap(t)];''');
      expect(t, [['openai:a@medium+openai:new@low'], null]);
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

  test('the model list searches every provider, rated then newest first, each model once', () {
    final got = _js(r'''
      const list = [
        { provider: 'openai', model: 'gpt-6.2-sol', created: 5 },
        { provider: 'openrouter', model: 'openai/gpt-6.2-sol', created: 5, direct: true },
        { provider: 'openrouter', model: 'moonshotai/kimi-k3.1-pro', created: 9 },
        { provider: 'openai', model: 'gpt-old' },
      ];
      const ids = (text, rating) => SAA.searchModels(list, text, rating).map((m) => m.model);
      return [ids(), ids('sol GPT'), ids('openrouter'), ids('openai/'), ids('nothing'), ids('', (m) => m.model === 'gpt-old' && 1500)];
    ''');
    expect(got, [
      ['moonshotai/kimi-k3.1-pro', 'gpt-6.2-sol', 'gpt-old'],
      ['gpt-6.2-sol'],
      ['moonshotai/kimi-k3.1-pro', 'openai/gpt-6.2-sol'],
      ['openai/gpt-6.2-sol'],
      [],
      ['gpt-old', 'moonshotai/kimi-k3.1-pro', 'gpt-6.2-sol'],
    ]);
  }, skip: hasNode ? false : 'node is not installed');

  test('an unlisted id is offered from each provider it could belong to', () {
    expect(_js('''const from = (text) => SAA.typedModels(text, ['anthropic', 'openai', 'openrouter']).map((m) => m.provider);
      return [from('gpt-9'), from('x/y'), from('a, b'), from('')];'''), [
      ['anthropic', 'openai'], ['openrouter'], [], [],
    ]);
  }, skip: hasNode ? false : 'node is not installed');

  test('teams that cannot meet, or would say nothing, are pointed out', () {
    final got = _js('''
      const t = (model) => ({ provider: 'openai', model, effort: 'low' });
      const mixed = SAA.teamOf(t('a'), t('b'));
      const check = (team, opponents, rated = 'z') => {
        const { problem, warning } = SAA.checkTeams(team, opponents, (x) => SAA.specOf(x).includes(rated));
        return problem ?? warning ?? 'fine';
      };
      return [check(null, [t('z')]), check(t('a'), [t('z'), null]), check(t('a'), [t('a')]), check(t('a'), [t('z'), t('z')]),
        check(t('a'), [t('b')]), check(t('a'), [t('z')]), check(mixed, [t('a'), t('z')]),
        SAA.teamName(mixed), SAA.teamName(t('a'))];
    ''') as List;
    expect(got, [
      startsWith('Pick a spymaster'), startsWith('Opponent 2 needs'), startsWith('The opponent is the same as your team'),
      startsWith('Opponent 2 is the same as Opponent 1'), startsWith('None of these teams'), 'fine', 'fine',
      'a · low (clues) + b · low (guesses)', 'a · low',
    ]);
  }, skip: hasNode ? false : 'node is not installed');

  group('own keys', () {
    test('a sign-in reply counts only if this tab asked for it', () {
      final got = _js(r'''
        const reply = (state) => new URLSearchParams({ state, code: 'c' });
        const kept = { state: 's1', verifier: 'v1' };
        return [SAA.acceptSignIn(reply('s1'), kept), SAA.acceptSignIn(reply('other'), kept), SAA.acceptSignIn(reply('s1'), null),
          SAA.acceptSignIn(new URLSearchParams({ error: 'access_denied', state: 's1' }), kept)];
      ''');
      expect(got, [{'code': 'c', 'verifier': 'v1'}, null, null, null]);
    });

    test('there is a key for every team, opponents and reference included', () {
      final got = _js('''
        const t = (provider, model) => ({ provider, model, effort: 'medium' });
        const plan = SAA.serverPlan({ models: [t('openai', 'x')], opponents: [t('openrouter', 'a/b'), t('openai', 'y')], boards: 1 }, '$kDefaultReferenceTeam');
        return [...SAA.keysFor(plan)];
      ''');
      expect(got, [
        ['openai', ['x · medium', 'y · medium']], ['openrouter', ['a/b · medium']], ['anthropic', ['claude-haiku-5-5 · medium']],
      ]);
    });

    test('a mixed team needs a key for each provider, and only one if they share it', () {
      final got = _js('''
        const m = (provider, model) => ({ provider, model, effort: 'high' });
        const plan = { models: [SAA.teamOf(m('openai', 'x'), m('google', 'y')), SAA.teamOf(m('openai', 'x'), m('openai', 'z'))], opponents: [] };
        return [...SAA.keysFor(plan)];
      ''');
      expect(got, [
        ['openai', ['x · high (clues)', 'x · high (clues) + z · high (guesses)']],
        ['google', ['y · high (guesses)']],
      ]);
    });

    test('the reference opponent is priced in, once', () {
      final got = _js('''
        const x = { provider: 'openai', model: 'x', effort: 'low' }, ref = '$kDefaultReferenceTeam';
        const one = SAA.serverPlan({ models: [x], opponents: [], boards: 1 }, ref);
        return [one.opponents.map(SAA.specOf), SAA.serverPlan(one, ref) === one];
      ''');
      expect(got, [[kDefaultReferenceTeam], true]);
    });
  }, skip: hasNode ? false : 'node is not installed');

  test('--commit is recorded in the index, and must be a full commit id', () {
    final tmp = Directory.systemTemp.createTempSync('arena_commit_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    Directory('${tmp.path}/none').createSync();
    ProcessResult build(String commit) => Process.runSync('dart', ['run', 'eval/bin/arena_site.dart',
        '--records', '${tmp.path}/none', '--out', '${tmp.path}/out', '--commit', commit]);
    final id = 'a1' * 20;
    expect(build(id).exitCode, 0);
    final index = jsonDecode(File('${tmp.path}/out/data/index.json').readAsStringSync()) as Map;
    expect(index['builtFrom'], id);
    expect(build('main').exitCode, 2);
  }, timeout: const Timeout(Duration(minutes: 3)));

  group('--run-server', () {
    ProcessResult build(Directory tmp, String server) {
      Directory('${tmp.path}/none').createSync();
      return Process.runSync('dart', ['run', 'eval/bin/arena_site.dart',
        '--records', '${tmp.path}/none', '--out', '${tmp.path}/out', '--run-server', server]);
    }

    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('arena_run_server_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('is published in the index and allowed by the page', () {
      final r = build(tmp, 'https://runs.example');
      expect(r.exitCode, 0, reason: '${r.stderr}');
      final index = jsonDecode(File('${tmp.path}/out/data/index.json').readAsStringSync()) as Map;
      expect(index['runServer'], 'https://runs.example');
      expect(File('${tmp.path}/out/index.html').readAsStringSync(),
          contains("connect-src 'self' https://runs.example https://openrouter.ai;"));
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('must be a bare https origin: visitors send keys there', () {
      for (final bad in ['http://runs.example', 'https://runs.example/x', "https://a.example; script-src *"]) {
        expect(build(tmp, bad).exitCode, 2, reason: bad);
      }
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
