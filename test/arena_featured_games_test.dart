// "Games worth reading" (arena/web/featured.js), run under node.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Loads featured.js over an index listing [gameIds] and evaluates [body].
Object? _js(List<String> gameIds, String body) {
  final games = jsonEncode([for (final id in gameIds) {'gameId': id}]);
  final script = '''
    const SAA = { h() {}, index: { games: $games } };
    globalThis.window = { SAA };
    new Function(require('fs').readFileSync('arena/web/featured.js', 'utf8'))();
    console.log(JSON.stringify((() => { $body })()));
  ''';
  final r = Process.runSync('node', ['-e', script]);
  if (r.exitCode != 0) fail('node: ${r.stderr}');
  return jsonDecode(r.stdout as String);
}

void main() {
  final hasNode = () {
    try {
      return Process.runSync('node', ['--version']).exitCode == 0;
    } on ProcessException {
      return false;
    }
  }();

  group('featured games', () {
    test('each game is listed once', () {
      final ids = _js([], 'return SAA.FEATURED.map((f) => f.id);') as List;
      expect(ids, isNotEmpty);
      expect(ids.toSet(), hasLength(ids.length));
    });

    test('a game the index does not list is left out', () {
      expect(_js(['v2-rated-1-0037', 'other-1'], 'return SAA.featuredGames().map((f) => f.id);'),
          ['v2-rated-1-0037']);
      expect(_js([], 'return SAA.featuredSection();'), isNull);
    });

    test('the build\'s finds follow, without the hand-written games', () {
      final found = _js(['v2-rated-1-0037', 'new-1'], '''
        SAA.index.notable = [
          { gameId: 'v2-rated-1-0037', kind: 'Comeback', turn: 5, title: 'a', text: 'b' },
          { gameId: 'new-1', kind: 'Upset', turn: 7, title: 'T', text: 'why' },
          { gameId: 'gone-1', kind: 'Upset', turn: 7, title: 'a', text: 'b' },
        ];
        return SAA.foundGames().map(({ id, kind, title, text, look }) => ({ id, kind, title, text, look }));
      ''');
      expect(found, [
        {'id': 'new-1', 'kind': 'Upset', 'title': 'T', 'text': ['why'], 'look': 'Turn 7.'},
      ]);
      // An index built before the finder existed.
      expect(_js(['new-1'], 'return SAA.foundGames();'), isEmpty);
    });
  }, skip: hasNode ? false : 'node is not installed');
}
