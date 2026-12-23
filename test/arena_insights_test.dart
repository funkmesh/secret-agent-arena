// Overall insights are read by people deciding which model is good at what, so
// each number is pinned against a game whose answer is known by construction.

import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/insights.dart';

/// One turn: [spy] clues for [asked]; [op] reveals [kinds] in order.
List<Map<String, dynamic>> _turn(int turn, String team, String spy, String op,
        int asked, List<String> kinds) =>
    [
      {
        'turn': turn, 'team': team, 'role': 'spymaster', 'configId': spy,
        'ok': true, 'clue': {'word': 'X', 'count': asked},
      },
      {
        'turn': turn, 'team': team, 'role': 'operative', 'configId': op,
        'ok': true,
        'guesses': [
          for (final k in kinds)
            {'word': 'W', 'kind': k, 'correct': k == '${team}Agent'}
        ],
      },
    ];

Map<String, dynamic> _game(String id, String board, String winner,
        List<Map<String, dynamic>> events,
        {String endKind = 'agents', String starts = 'red', String day = '21'}) =>
    {
      'gameId': id, 'boardId': board, 'outcome': 'win', 'winner': winner,
      'endKind': endKind, 'startingTeam': starts, 'turns': 8,
      'startedAt': '2026-09-${day}T10:00:00.000Z', 'events': events,
    };

Map<String, dynamic> _rated(String team, num elo, int games,
        {num? lo, num? hi, int? tokens}) =>
    {
      'team': team, 'label': team, 'elo': elo, 'games': games,
      'ciLow': lo ?? elo - 50, 'ciHigh': hi ?? elo + 50,
      'outputTokensPerGame': tokens,
    };

void main() {
  final configs = <String, dynamic>{
    'S': {'label': 'Sharp', 'model': 'sharp-1'},
    'D': {'label': 'Dull', 'model': 'dull-1'},
  };
  Map<String, Map<String, dynamic>> teams({bool mixed = false}) => {
        'S': {'id': 'S', 'label': 'Sharp', 'spymaster': 'S', 'operative': 'S', 'mixed': false},
        'D': {'id': 'D', 'label': 'Dull', 'spymaster': 'D', 'operative': 'D', 'mixed': false},
        if (mixed) ...{
          'S+D': {'id': 'S+D', 'label': 'S+D', 'spymaster': 'S', 'operative': 'D', 'mixed': true},
          'D+S': {'id': 'D+S', 'label': 'D+S', 'spymaster': 'D', 'operative': 'S', 'mixed': true},
        },
      };

  test('role stats: clues delivered vs asked, accuracy, gifts, assassin', () {
    final o = buildOverallInsights(
      games: [
        _game('g1', 'b1', 'red', [
          // Sharp asks for 2 and both land.
          ..._turn(1, 'red', 'S', 'S', 2, ['redAgent', 'redAgent']),
          // Dull asks for 3: one lands, then it hands the opponent an agent.
          ..._turn(2, 'blue', 'D', 'D', 3, ['blueAgent', 'redAgent']),
          // Dull asks for 2 and walks into the assassin first guess.
          ..._turn(3, 'blue', 'D', 'D', 2, ['assassin']),
        ]),
      ],
      ratedTeams: [_rated('S', 1600, 1), _rated('D', 1400, 1)],
      teams: teams(),
      configs: configs,
    ).json;

    Map model(String id) =>
        (o['models'] as List).cast<Map>().firstWhere((m) => m['config'] == id);
    expect(model('S')['asSpymaster'],
        {'clues': 1, 'avgClueNumber': 2.0, 'agentsPerClue': 2.0, 'forfeits': 0, 'onTarget': null});
    final d = model('D');
    expect((d['asSpymaster'] as Map)['avgClueNumber'], 2.5);
    expect((d['asSpymaster'] as Map)['agentsPerClue'], 0.5);
    final op = d['asOperative'] as Map;
    expect(op['guesses'], 3);
    expect(op['accuracy'], closeTo(1 / 3, 1e-9));
    expect(op['firstGuessAccuracy'], 0.5);
    expect(op['assassinReveals'], 1);
    expect(op['agentsGivenToOpponent'], 1);
    expect(o['asOf'], '2026-09-21');
  });

  test('an operative\'s forfeit is not charged to the spymaster\'s clues', () {
    final turn = _turn(1, 'red', 'S', 'D', 3, []);
    turn[1] = {...turn[1], 'ok': false}; // e.g. the operative ran out of tokens
    final o = buildOverallInsights(
      games: [
        _game('g1', 'b1', 'red',
            [...turn, ..._turn(2, 'red', 'S', 'D', 2, ['redAgent', 'redAgent'])]),
      ],
      ratedTeams: const [],
      teams: teams(mixed: true),
      configs: configs,
    ).json;
    final s = (o['models'] as List).cast<Map>().firstWhere((m) => m['config'] == 'S');
    expect((s['asSpymaster'] as Map)['clues'], 2);
    expect((s['asSpymaster'] as Map)['agentsPerClue'], 2.0); // not 1.0
  });

  test('"best at" needs a rival past the threshold, and a real lead', () {
    // Sharp has plenty of guesses; Dull has 2. Nobody to be better THAN.
    final o = buildOverallInsights(
      games: [
        _game('g1', 'b1', 'red', [
          for (var t = 1; t <= 12; t++)
            ..._turn(t, 'red', 'S', 'S', 2, ['redAgent', 'redAgent']),
          ..._turn(13, 'blue', 'D', 'D', 2, ['blueAgent', 'bystander']),
        ]),
      ],
      ratedTeams: const [],
      teams: teams(),
      configs: configs,
    ).json;
    expect('${o['findings']}', isNot(contains('most accurate')));
    expect('${o['findings']}', isNot(contains('gets the most out of')));
  });

  test('a short but parseable date does not break the build', () {
    final o = buildOverallInsights(
      games: [{..._game('g', 'b', 'red', []), 'startedAt': '20260921'}],
      ratedTeams: const [],
      teams: teams(),
      configs: configs,
    ).json;
    expect(o['asOf'], '2026-09-21');
  });

  test('a mixed team credits each model with ITS role only', () {
    final o = buildOverallInsights(
      games: [
        _game('g1', 'b1', 'red',
            [..._turn(1, 'red', 'S', 'D', 2, ['redAgent', 'bystander'])]),
      ],
      ratedTeams: const [],
      teams: teams(mixed: true),
      configs: configs,
    ).json;
    Map model(String id) =>
        (o['models'] as List).cast<Map>().firstWhere((m) => m['config'] == id);
    expect((model('S')['asSpymaster'] as Map)['clues'], 1);
    expect((model('S')['asOperative'] as Map)['guesses'], 0);
    expect((model('D')['asSpymaster'] as Map)['clues'], 0);
    expect((model('D')['asOperative'] as Map)['accuracy'], 0.5);
  });

  group('teamwork', () {
    test('with no mixed teams there is no teamwork finding', () {
      final o = buildOverallInsights(
        games: [_game('g', 'b', 'red', [])],
        ratedTeams: [_rated('S', 1600, 9), _rated('D', 1400, 9)],
        teams: teams(),
        configs: configs,
      ).json;
      expect(o['teamwork'], isEmpty);
      expect((o['findings'] as List).cast<Map>().where((f) => f['kind'] == 'teamwork'),
          isEmpty);
    });

    test('synergy is the mixed team against the mean of its parents', () {
      final o = buildOverallInsights(
        games: [_game('g', 'b', 'red', [])],
        ratedTeams: [
          _rated('S', 1600, 40),
          _rated('D', 1400, 40),
          _rated('S+D', 1580, 40), // parents average 1500 -> +80
          _rated('D+S', 1440, 40), // -> -60
        ],
        teams: teams(mixed: true),
        configs: configs,
      ).json;
      final tw = (o['teamwork'] as List).cast<Map>();
      expect(tw.map((t) => t['team']), ['S+D', 'D+S']); // best synergy first
      expect(tw.first['synergy'], 80);
      expect(tw.last['synergy'], -60);
      expect(tw.first['early'], isFalse);
      final texts = (o['findings'] as List)
          .cast<Map>()
          .where((f) => f['kind'] == 'teamwork')
          .map((f) => f['text'] as String)
          .join('\n');
      expect(texts, contains('10 Elo ABOVE')); // mean of +80 and -60
      // The chair that matters: Sharp clueing beats Sharp guessing by 140.
      expect(texts, contains('Sharp giving clues to Dull rates 140 Elo above'));
    });

    test('few games are labelled early', () {
      final o = buildOverallInsights(
        games: [_game('g', 'b', 'red', [])],
        ratedTeams: [_rated('S', 1600, 40), _rated('D', 1400, 40), _rated('S+D', 1580, 4)],
        teams: teams(mixed: true),
        configs: configs,
      ).json;
      expect(((o['teamwork'] as List).single as Map)['early'], isTrue);
      expect('${o['findings']}', contains('Early'));
    });

    test('teams never linked by games are not compared', () {
      // Separate groups are anchored independently: their Elo gap is noise.
      final o = buildOverallInsights(
        games: [_game('g', 'b', 'red', [])],
        ratedTeams: [
          {..._rated('S', 1600, 40), 'component': 0},
          {..._rated('D', 1400, 40), 'component': 0},
          {..._rated('S+D', 1580, 40), 'component': 1},
        ],
        teams: teams(mixed: true),
        configs: configs,
      ).json;
      expect(o['teamwork'], isEmpty);
    });

    test('a synergy inside the margin of error is shown but not stated', () {
      final o = buildOverallInsights(
        games: [_game('g', 'b', 'red', [])],
        ratedTeams: [
          _rated('S', 1600, 40),
          _rated('D', 1400, 40),
          _rated('S+D', 1508, 40, lo: 1400, hi: 1620), // parents' mean: 1500
        ],
        teams: teams(mixed: true),
        configs: configs,
      ).json;
      expect(((o['teamwork'] as List).single as Map)['settled'], isFalse);
      expect((o['findings'] as List).cast<Map>().where((f) => f['kind'] == 'teamwork'),
          isEmpty);
    });

    test('a mixed team missing a same-model parent is left out', () {
      final o = buildOverallInsights(
        games: [_game('g', 'b', 'red', [])],
        ratedTeams: [_rated('S', 1600, 40), _rated('S+D', 1580, 40)],
        teams: teams(mixed: true),
        configs: configs,
      ).json;
      expect(o['teamwork'], isEmpty);
    });
  });

  test('thinking: same model at two settings, and whether it is settled', () {
    final cfg = <String, dynamic>{
      'lo': {'label': 'M · low', 'model': 'm'},
      'hi': {'label': 'M · high', 'model': 'm'},
    };
    final t = {
      'lo': {'id': 'lo', 'label': 'M · low', 'spymaster': 'lo', 'operative': 'lo', 'mixed': false},
      'hi': {'id': 'hi', 'label': 'M · high', 'spymaster': 'hi', 'operative': 'hi', 'mixed': false},
    };
    Map<String, dynamic> build(List<Map<String, dynamic>> rated) => buildOverallInsights(
          games: [_game('g', 'b', 'red', [])],
          ratedTeams: rated,
          teams: t,
          configs: cfg,
        ).json;
    Map thinking(List<Map<String, dynamic>> rated) => (build(rated)['effort'] as List).single as Map;

    final rated = [
      {..._rated('hi', 1700, 80, lo: 1650, hi: 1750, tokens: 9000), 'label': 'M · high'},
      {..._rated('lo', 1500, 80, lo: 1450, hi: 1550, tokens: 3000), 'label': 'M · low'},
    ];
    final settled = thinking(rated);
    expect(settled['model'], 'm');
    expect(settled['higher']['label'], 'M · high');
    expect(settled['lower']['label'], 'M · low');
    expect(settled['higher']['ciLow'], 1650);
    expect(settled['gap'], 200);
    expect(settled['tokenRatio'], 3.0);
    expect(settled['settled'], isTrue);
    // The table replaces the per-model sentences.
    expect((build(rated)['findings'] as List).where((f) => f['kind'] == 'thinking'), isEmpty);

    final open = thinking([
      {..._rated('hi', 1560, 8, lo: 1400, hi: 1700), 'label': 'M · high'},
      {..._rated('lo', 1500, 8, lo: 1350, hi: 1650), 'label': 'M · low'},
    ]);
    expect(open['settled'], isFalse);
    expect(open['tokenRatio'], isNull); // none reported
  });

  test('boards: colour skew and the deadliest board', () {
    final games = [
      // b1: red wins 13 of 14, whoever plays it; 7 end on the assassin.
      for (var i = 0; i < 14; i++)
        _game('a$i', 'b1', i == 0 ? 'blue' : 'red', [],
            endKind: i < 7 ? 'assassin' : 'agents'),
      // b2: an even split.
      for (var i = 0; i < 14; i++) _game('c$i', 'b2', i.isEven ? 'red' : 'blue', []),
      // b3: 5 of 6 — a fair coin does that one time in five. Not a finding.
      for (var i = 0; i < 6; i++)
        _game('d$i', 'b3', i == 0 ? 'blue' : 'red', [], endKind: 'assassin'),
    ];
    final o = buildOverallInsights(
        games: games, ratedTeams: const [], teams: teams(), configs: configs).json;
    final b1 = (o['boards'] as List).cast<Map>().firstWhere((b) => b['board'] == 'b1');
    expect(b1['colourSkew'], closeTo(13 / 14, 1e-9));
    expect(b1['assassinRate'], 0.5);
    final texts = (o['findings'] as List).map((f) => (f as Map)['text']).join('\n');
    expect(texts, contains('Board b1 looks colour-decided: red (which moves '
        'first on it) won 93% of 14 decisive games'));
    expect(texts, contains('Board b1 is the deadliest: 50%'));
    expect(texts, isNot(contains('Board b2 looks')));
    expect(texts, isNot(contains('Board b3'))); // too few games to say anything
  });

  test('voided games are ignored; a small sample carries a caution', () {
    final o = buildOverallInsights(
      games: [
        _game('g', 'b', 'red', [..._turn(1, 'red', 'S', 'S', 1, ['redAgent'])]),
        {..._game('v', 'b', 'red', [..._turn(1, 'red', 'S', 'S', 9, ['assassin'])]),
          'outcome': 'voided', 'winner': null},
      ],
      ratedTeams: const [],
      teams: teams(),
      configs: configs,
    ).json;
    expect(o['ratedGames'], 1);
    final s = (o['models'] as List).cast<Map>().firstWhere((m) => m['config'] == 'S');
    expect((s['asSpymaster'] as Map)['avgClueNumber'], 1.0);
    expect('${o['findings']}', contains('Only 1 rated game so far'));
  });

  group('play', () {
    // Board: RA–RI red, BA–BH blue, NA–NG bystanders, ZZ the assassin.
    // (Board words are letters: that is what the target parser looks for.)
    const abc = 'ABCDEFGHI';
    final words = [
      for (var i = 0; i < 9; i++) 'R${abc[i]}',
      for (var i = 0; i < 8; i++) 'B${abc[i]}',
      for (var i = 0; i < 7; i++) 'N${abc[i]}',
      'ZZ',
    ];
    final kinds = [
      for (final w in words)
        w == 'ZZ' ? 'assassin' : w[0] == 'R' ? 'redAgent' : w[0] == 'B' ? 'blueAgent' : 'bystander'
    ];
    String kindOf(String w) => kinds[words.indexOf(w)];
    List<Map<String, dynamic>> turn(int t, String team, String cfg, int asked,
            List<String> meant, List<String> guessed) =>
        [
          {
            'turn': t, 'team': team, 'role': 'spymaster', 'configId': cfg, 'ok': true,
            'clue': {'word': 'X', 'count': asked},
            'statedReasoning': 'Targets ${meant.join(' and ')}.',
          },
          {
            'turn': t, 'team': team, 'role': 'operative', 'configId': cfg, 'ok': true,
            'guesses': [
              for (final w in guessed)
                {'word': w, 'kind': kindOf(w), 'correct': kindOf(w) == '${team}Agent'}
            ],
          },
        ];
    // Sharp (red) asks for 3 twice and lands both; Dull (blue) misses a 3 and
    // stops one short on a 2. Red leads 3–6 left after two turns each.
    Map<String, dynamic> game(int i) => {
          ..._game('p$i', 'b1', 'red', [
            ...turn(1, 'red', 'S', 3, ['RA', 'RB', 'RC'], ['RA', 'RB', 'RC']),
            ...turn(2, 'blue', 'D', 3, ['BA', 'BB', 'BC'], ['BA', 'NA']),
            ...turn(3, 'red', 'S', 3, ['RD', 'RE', 'RF'], ['RD', 'RE', 'RF']),
            ...turn(4, 'blue', 'D', 2, ['BB', 'BC'], ['BB']),
          ]),
          'board': {'words': words, 'kinds': kinds},
          'red': {'teamId': 'S'},
          'blue': {'teamId': 'D'},
        };
    final o = buildOverallInsights(
      games: [for (var i = 0; i < 60; i++) game(i)],
      ratedTeams: [_rated('S', 1600, 60), _rated('D', 1400, 60)],
      teams: teams(),
      configs: configs,
    ).json;
    final texts = (o['findings'] as List).map((f) => (f as Map)['text']).join('\n');
    Map model(String id) =>
        (o['models'] as List).cast<Map>().firstWhere((m) => m['config'] == id);

    test('clue sizes: what each number delivered', () {
      final sizes = (o['clueSizes'] as List).cast<Map>();
      expect(sizes.map((c) => c['number']), [2, 3]);
      final three = sizes.last;
      expect(three['clues'], 180);
      expect(three['deliveredInFull'], closeTo(2 / 3, 1e-9));
      expect(three['endedOnMiss'], closeTo(1 / 3, 1e-9));
      expect(texts, contains('a clue for 3 67%'));
      expect(texts, contains('Sharp is the safest with big clues: it delivers 100%'));
    });

    test('stopping early counts only clean, short turns', () {
      // Dull: the missed 3 is not "stopping early"; the 2 it left half of is.
      expect((model('D')['asOperative'] as Map)['stopsEarly'], 0.5);
      expect((model('S')['asOperative'] as Map)['stopsEarly'], 0);
      // Two operatives are too few to single one out.
      expect(texts, isNot(contains('stops early')));
    });

    test('the bonus guess is counted', () {
      expect(texts, contains('they did on 0 of 240 clues'));
    });

    test('guesses on the words the spymaster named', () {
      expect((model('S')['asSpymaster'] as Map)['onTarget'], 1.0);
      expect((model('D')['asSpymaster'] as Map)['onTarget'], closeTo(2 / 3, 1e-9));
      expect(texts, contains("On Sharp's team, 100% of guesses land on a word"));
    });

    test('early leads, split by who was rated higher', () {
      expect(texts, contains('won 60 of 60 games'));
      expect(texts, isNot(contains('lower-rated'))); // the leader was the favourite
    });
  });
}
