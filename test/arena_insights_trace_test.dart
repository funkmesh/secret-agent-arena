// Trace insights are counted from what each clue was aimed at, so every
// number is pinned against a turn whose answer is known by construction.

import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/insights_trace.dart';

const _words = ['R1', 'R2', 'R3', 'R4', 'B1', 'B2', 'B3', 'N1', 'N2', 'X'];
const _kinds = [
  'redAgent', 'redAgent', 'redAgent', 'redAgent',
  'blueAgent', 'blueAgent', 'blueAgent',
  'bystander', 'bystander', 'assassin',
];
String _kind(String w) => _kinds[_words.indexOf(w)];

/// One turn: [team] clues [word] for [targets]; its operative reveals [taken].
List<Map<String, dynamic>> _turn(int turn, String team, List<String> targets,
        List<String> taken,
        {String word = 'CLUE', String config = 'M', int? count, List<int>? tokens}) =>
    [
      {
        'turn': turn, 'team': team, 'role': 'spymaster', 'configId': config,
        'ok': true, 'clue': {'word': word, 'count': count ?? targets.length},
        'targets': targets,
      },
      {
        'turn': turn, 'team': team, 'role': 'operative', 'configId': config,
        'ok': true,
        'guesses': [
          for (var i = 0; i < taken.length; i++)
            {
              'word': taken[i], 'kind': _kind(taken[i]),
              'correct': _kind(taken[i]) == '${team}Agent',
              if (tokens != null) 'outputTokens': tokens[i],
            }
        ],
      },
    ];

Map<String, dynamic> _game(List<Map<String, dynamic>> events, {String board = 'b1'}) => {
      'boardId': board, 'startingTeam': 'red', 'outcome': 'win', 'winner': 'red',
      'board': {'words': _words, 'kinds': _kinds}, 'events': events,
    };

Map<String, dynamic> _build(List<Map<String, dynamic>> games) =>
    buildTraceInsights(games, (id) => 'Model $id');

void main() {
  test('a wrong reveal is a misread while a meant word is hidden, else an over-reach', () {
    final o = _build([
      _game([
        // R1 found, then a bystander with R2 still hidden: a misread.
        ..._turn(1, 'red', ['R1', 'R2'], ['R1', 'N1']),
        // B1 found (the only word meant), then the extra reveal hits the
        // assassin: an over-reach.
        ..._turn(2, 'blue', ['B1'], ['B1', 'X'], config: 'N'),
      ]),
    ]);
    final m = (o['reading'] as List).firstWhere((r) => r['config'] == 'M') as Map;
    final n = (o['reading'] as List).firstWhere((r) => r['config'] == 'N') as Map;
    expect([m['misreads'], m['overreaches']], [1, 0]);
    expect([n['misreads'], n['overreaches'], n['assassinOverreaches']], [0, 1, 1]);
    expect((o['totals'] as Map)['wrong'], 2);
    expect((o['totals'] as Map)['misread'], 1);
  });

  test('the extra reveal: a catch-up on an earlier clue\'s word, or a gamble', () {
    final o = _build([
      _game([
        ..._turn(1, 'red', ['R1', 'R2'], ['R1', 'N1']), // R2 missed
        ..._turn(2, 'blue', ['B1'], ['B1']),
        // Delivered in full with R2 still hidden; the extra reveal takes it.
        ..._turn(3, 'red', ['R3'], ['R3', 'R2']),
        ..._turn(4, 'blue', ['B2'], ['B2', 'N2']), // an extra reveal at nothing
      ]),
    ]);
    final t = o['totals'] as Map;
    expect([t['bonus'], t['catchUps'], t['gambles'], t['gamblesRight']], [2, 1, 1, 0]);
    expect([t['missed'], t['pickedUp'], t['reclued']], [1, 1, 0]);
    final m = (o['reading'] as List).single as Map;
    expect([m['catchUpChances'], m['catchUps'], m['gambles']], [1, 1, 1]);
  });

  test('a missed word that is clued again is counted as re-clued, not picked up', () {
    final o = _build([
      _game([
        ..._turn(1, 'red', ['R1', 'R2'], ['R1', 'N1']),
        ..._turn(3, 'red', ['R2', 'R3'], ['R2', 'R3']),
      ]),
    ]);
    final t = o['totals'] as Map;
    expect([t['missed'], t['reclued'], t['recluedAgain'], t['pickedUp']], [1, 1, 0, 0]);
  });

  test('last turn: opponent needs one, own team needs two', () {
    final o = _build([
      _game([
        ..._turn(1, 'red', ['R1', 'R2'], ['R1', 'R2']),
        ..._turn(2, 'blue', ['B1', 'B2'], ['B1', 'B2']), // blue now needs 1
        ..._turn(3, 'red', ['R3'], ['R3']), // red needs 2, asks for 1
      ]),
      _game([
        ..._turn(1, 'red', ['R1', 'R2'], ['R1', 'R2']),
        ..._turn(2, 'blue', ['B1', 'B2'], ['B1', 'B2']),
        ..._turn(3, 'red', ['R3', 'R4'], ['R3', 'R4']), // asks for both, wins
      ]),
    ]);
    final m = (o['reading'] as List).single as Map;
    expect([m['lastChance'], m['askedAll'], m['wonNow']], [2, 1, 1]);
    // On turn 3 red has 2 left and blue 1: red is one behind.
    final states = (o['gameState'] as List).cast<Map>();
    expect(states.single['state'], '1 or 2 behind');
    expect(states.single['clues'], 2);
    expect(states.single['asked'], 1.5);
  });

  test('openings: the same first clue across models, and what was taken instead', () {
    final o = _build([
      for (var i = 0; i < 9; i++)
        _game([
          ..._turn(1, 'red', ['R1', 'R2'], ['R1', 'N1'], word: 'trap', config: 'M${i % 3}'),
        ]),
      _game([..._turn(1, 'red', ['R1'], ['R1'], word: 'SAFE')]),
    ]);
    final row = (o['openings'] as List).single as Map;
    expect([row['board'], row['team'], row['openings'], row['distinct']], ['b1', 'red', 10, 2]);
    final top = (row['clues'] as List).first as Map;
    expect([top['word'], top['clues'], top['models'], top['deliveredInFull']], ['TRAP', 9, 3, 0]);
    expect((top['takenInstead'] as List).single, {'word': 'N1', 'times': 9});
    final text = (o['findings'] as List).map((f) => f['text']).join('\n');
    expect(text, contains('3 models opened with TRAP 9 times'));
    expect(text, contains('N1 (9)'));
  });

  test('thinking length: later reveals split into thirds by tokens', () {
    final o = _build([
      for (var i = 0; i < 150; i++)
        _game([
          // The second reveal is thought about briefly when right (10 tokens)
          // and at length when wrong (900).
          ..._turn(1, 'red', ['R1', 'R2'], ['R1', i < 100 ? 'R2' : 'N1'],
              tokens: [5, i < 100 ? 10 + i % 3 : 900]),
        ]),
    ]);
    final t = (o['thinkingLength'] as List).single as Map;
    expect(t['guesses'], 150);
    expect(t['shortWrong'], 0);
    expect(t['longWrong'], 1);
  });

  test('records without declared targets (v1) produce nothing', () {
    final events = _turn(1, 'red', ['R1'], ['R1']);
    events.first.remove('targets');
    final o = _build([_game(events)]);
    expect(o['findings'], isEmpty);
    expect(o['reading'], isEmpty);
    expect(o['openings'], isEmpty);
  });

  test('withGuessTokens copies each call\'s tokens onto its reveal', () {
    final e = withGuessTokens({
      'role': 'operative',
      'guesses': [{'word': 'A'}, {'word': 'B'}],
      'calls': [{'outputTokens': 7}, {'outputTokens': 9}, {'outputTokens': 3}],
    });
    expect((e['guesses'] as List).map((g) => g['outputTokens']), [7, 9]);
    // A rejected reply breaks the one-to-one match, so nothing is copied.
    final r = withGuessTokens({
      'role': 'operative', 'rejections': ['bad'],
      'guesses': [{'word': 'A'}],
      'calls': [{'outputTokens': 7}, {'outputTokens': 9}],
    });
    expect((r['guesses'] as List).single.containsKey('outputTokens'), isFalse);
  });
}
