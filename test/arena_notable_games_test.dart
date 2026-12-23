// The finder must only say what the record shows, so each reason is pinned
// against a game whose answer is known by construction.

import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/notable_games.dart';

// Red has R1-R9 (moves first), blue has B1-B8.
final _board = {
  for (var i = 1; i <= 9; i++) 'R$i': 'redAgent',
  for (var i = 1; i <= 8; i++) 'B$i': 'blueAgent',
  for (var i = 1; i <= 7; i++) 'N$i': 'bystander',
  'X': 'assassin',
};

/// Plays [turns] ("R1 R2 N1" = what that turn's operative reveals), red first.
Map<String, dynamic> _game(List<String> turns, String winner, String endKind,
    {String id = 'g', String red = 'M', String blue = 'N', String board = 'b1',
    String at = '2026-12-10T00:00:00Z', int? tokens, bool failed = false}) {
  final events = <Map<String, dynamic>>[];
  for (var t = 0; t < turns.length; t++) {
    final team = t.isEven ? 'red' : 'blue';
    final taken = turns[t].split(' ');
    events
      ..add({
        'turn': t + 1, 'team': team, 'role': 'spymaster', 'ok': true,
        'clue': {'word': 'clue${t + 1}', 'count': 2}, 'targets': ['T1', 'T2'],
      })
      ..add({
        'turn': t + 1, 'team': team, 'role': 'operative', 'ok': !failed,
        'guesses': [
          for (final w in taken)
            {'word': w, 'kind': _board[w], 'correct': _board[w] == '${team}Agent', 'outputTokens': ?tokens},
        ],
      });
  }
  return {
    'gameId': id, 'boardId': board, 'startedAt': at, 'outcome': 'win',
    'winner': winner, 'endKind': endKind, 'turns': turns.length,
    'red': {'teamId': red}, 'blue': {'teamId': blue},
    'board': {'words': _board.keys.toList(), 'kinds': _board.values.toList()},
    'events': events,
  };
}

NotableGame? _reason(Map<String, dynamic> g, String kind, [Map<String, num> elo = const {}]) =>
    notableReasons(g, elo).where((n) => n.kind == kind).firstOrNull;

void main() {
  test('comeback: every remaining word, with the other team one from winning', () {
    final n = _reason(_game(
        ['R1 R2 R3 R4', 'B1 B2 B3 B4', 'R5 R6 R7 R8', 'B5 B6 B7 B8'], 'blue', 'agents'), 'Comeback')!;
    expect(n.turn, 4);
    expect(n.title, 'Four words on the last chance: CLUE4');
    expect(n.text, contains('finds B5, B6, B7 and B8'));
    // Red still needs two: no last chance.
    expect(_reason(_game(
        ['R1 R2 R3 R4', 'B1 B2 B3 B4', 'R5 R6 R7', 'B5 B6 B7 B8'], 'blue', 'agents'), 'Comeback'), isNull);
  });

  test('thrown away: the assassin, or the other team\'s last word, near a win', () {
    final hit = _reason(_game(
        ['R1 R2 R3 R4', 'B1 N1', 'R5 R6 R7 R8', 'B2 N2', 'X'], 'blue', 'assassin'), 'Thrown away')!;
    expect(hit.title, 'One word from winning, then the assassin: X');
    expect(hit.text, 'Red needs one more word. The clue is CLUE5 for 2, meant for T1 and T2. '
        'The operative reveals X: the assassin.');
    // Needing three when the clue is given, and one when it goes wrong.
    final greedy = _reason(_game(
        ['R1 R2 R3 R4', 'B1', 'R5 R6', 'B2', 'R7 R8 X'], 'blue', 'assassin'), 'Thrown away')!;
    expect(greedy.title, 'One word from winning, then the assassin: X');
    expect(greedy.text, startsWith('Red needs three more words.'));
    expect(greedy.text, endsWith('The operative finds R7 and R8, then reveals X: the assassin.'));
    final gift = _reason(_game(
        ['R1 R2 R3 R4', 'B1 B2 B3 B4', 'R5 R6 R7 R8', 'B5 B6 B7 N1', 'B8'], 'blue', 'agents'), 'Thrown away')!;
    expect(gift.text, endsWith('The operative reveals B8: Blue\'s last word.'));
    expect(_reason(_game(['R1 R2', 'B1', 'X'], 'blue', 'assassin'), 'Thrown away'), isNull);
  });

  test('upset: only between rated teams, and it owns up to words given away', () {
    final g = _game(['R1 R2 R3 R4 R5', 'R6 B1', 'R7 R8 R9'], 'red', 'agents');
    expect(_reason(g, 'Upset', {'M': 1500, 'N': 1750})!.text,
        'Red is rated 250 Elo below Blue and wins on turn 3 with all its words found, '
        'one of them revealed by Blue by mistake.');
    expect(_reason(g, 'Upset', {'M': 1500, 'N': 1600}), isNull);
    expect(_reason(g, 'Upset', {'M': 1500}), isNull);
    // Won by the other side's assassin: not an upset worth reading.
    expect(_reason(_game(['R1', 'X'], 'red', 'assassin'), 'Upset', {'M': 1500, 'N': 1900}), isNull);
  });

  test('flawless: no wrong card, and no word given by the other team', () {
    expect(_reason(_game(['R1 R2 R3 R4 R5', 'B1', 'R6 R7 R8 R9'], 'red', 'agents'), 'Flawless')!.title,
        'Every word in two turns, no mistakes');
    expect(_reason(_game(['R1 R2 R3 R4 R5', 'R6', 'R7 R8 R9'], 'red', 'agents'), 'Flawless'), isNull);
    expect(_reason(_game(['R1 R2 R3 R4 N1', 'B1', 'R5 R6 R7 R8 R9'], 'red', 'agents'), 'Flawless'), isNull);
  });

  test('big turn, from behind, over at once, long thought and marathon', () {
    expect(_reason(_game(['R1 R2 R3 R4 R5', 'X'], 'red', 'assassin'), 'Big turn')!.title,
        'Five words in one turn: CLUE1');
    final behind = _reason(_game(
        ['R1 R2 R3 R4 R5 R6', 'N1', 'N2', 'B1 B2 B3 B4', 'N3', 'B5 B6 B7 B8'], 'blue', 'agents'), 'From behind')!;
    expect(behind.text, startsWith('At the start of turn 2, Blue has five words more to find than Red.'));
    expect(_reason(_game(['X'], 'blue', 'assassin'), 'Over at once')!.title, 'Lost on the first turn: CLUE1');
    expect(_reason(_game(['R1', 'B1', 'X'], 'blue', 'assassin'), 'Over at once'), isNull);
    expect(_reason(_game(['X'], 'blue', 'assassin', tokens: 18200), 'Long thought')!.title,
        '18,000 tokens of thought, then the wrong card');
    final long = _game([for (var i = 0; i < 11; i++) i.isEven ? 'N1' : 'N2', 'B1 X'], 'red', 'assassin');
    expect(_reason(long, 'Marathon')!.text, 'Red wins on turn 12, with Blue seven words short.');
  });

  test('draws, voided games, forfeits, failed calls and self-play are never picked', () {
    final turns = ['X'];
    expect(notableReasons(_game(turns, 'blue', 'assassin'), {}), isNotEmpty);
    expect(notableReasons({..._game(turns, 'blue', 'assassin'), 'outcome': 'voided', 'winner': null}, {}), isEmpty);
    expect(notableReasons(_game(turns, 'blue', 'forfeit'), {}), isEmpty);
    expect(notableReasons(_game(turns, 'blue', 'assassin', failed: true), {}), isEmpty);
    expect(notableReasons(_game(turns, 'blue', 'assassin', blue: 'M'), {}), isEmpty);
  });

  test('picks: one of each reason first, no game twice, new before old', () {
    final marathon = [for (var i = 0; i < 12; i++) 'N1', 'X'];
    final games = [
      _game(['X'], 'blue', 'assassin', id: 'old', at: '2026-10-01T00:00:00Z'),
      _game(['X'], 'blue', 'assassin', id: 'new', board: 'b2'),
      _game(marathon, 'blue', 'assassin', id: 'long', board: 'b3', red: 'P', blue: 'Q'),
    ];
    final picks = findNotableGames(games, {});
    expect(picks.map((p) => p['gameId']), ['new', 'long', 'old']);
    expect(findNotableGames(games.reversed.toList(), {}), picks);
    expect(findNotableGames(games, {}, limit: 1), hasLength(1));
    expect(findNotableGames([], {}), isEmpty);
  });
}
