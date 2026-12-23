// Finds games worth reading, on every site build.
//
// Each reason to read a game is a fact counted from its record (a win on the
// last possible turn, a loss one word from winning, a big upset, ...), so a
// new run's best games surface by themselves, with no model calls and nobody
// looking through hundreds of replays. The hand-written picks live in
// arena/web/featured.js; the page leaves those out of this list.
//
// Everything is deterministic: the same records give the same picks.

/// Picks published per arena version.
const kNotableGames = 10;

/// A game this many days older than the newest one counts half as much, so
/// new runs take over from old ones unless the old game is much better.
const kNotableHalfLifeDays = 14.0;

/// Words found in one turn before the turn alone is worth a look.
const kMinBigTurn = 5;

/// Words needed on the last possible turn, all found, for a comeback.
const kMinLastChanceWords = 3;

/// Words behind, and still won.
const kMinDeficit = 4;

/// Elo between the teams for a win to be an upset.
const kMinUpsetElo = 200;

/// Output tokens behind one reveal that then lost the game.
const kMinLongThought = 10000;

/// Turns (both teams) for a game to be long.
const kMinLongGame = 12;

/// Own turns a flawless winner may take.
const kMaxFastTurns = 3;

/// The reasons, in the order picks are listed.
const kNotableKinds = [
  'Comeback', 'Thrown away', 'Upset', 'Big turn', 'Long thought', 'From behind',
  'Flawless', 'Over at once', 'Marathon',
];

const _numbers = [
  'no', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine',
];
String _n(int n) => n >= 0 && n < _numbers.length ? _numbers[n] : '$n';
String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
String _words(int n) => '${_n(n)} word${n == 1 ? '' : 's'}';
String _list(List<String> w) => w.length < 2
    ? w.join()
    : '${w.sublist(0, w.length - 1).join(', ')} and ${w.last}';

/// One reason to read one game. [size] compares games with the same reason.
class NotableGame {
  final String gameId, kind, title, text;
  final int turn;
  final double size;
  const NotableGame(this.gameId, this.kind, this.size, this.turn, this.title, this.text);

  Map<String, dynamic> toJson() =>
      {'gameId': gameId, 'kind': kind, 'turn': turn, 'title': title, 'text': text};
}

/// Every reason to read [g]; empty for most games. [elo] holds the rating of
/// each fully rated team.
List<NotableGame> notableReasons(Map<String, dynamic> g, Map<String, num> elo) {
  final winner = g['winner'];
  if (g['outcome'] != 'win' || (winner != 'red' && winner != 'blue')) return const [];
  final red = (g['red'] as Map)['teamId'], blue = (g['blue'] as Map)['teamId'];
  final kinds = ((g['board'] as Map?)?['kinds'] as List?)?.cast<String>();
  if (red == blue || kinds == null) return const [];
  final events = ((g['events'] as List?) ?? const []).cast<Map>();
  // A failed or illegal call decides a game for reasons that are no fun to
  // read about.
  if (g['endKind'] == 'forfeit' || events.any((e) => e['ok'] != true)) return const [];

  final id = g['gameId'] as String;
  final loser = winner == 'red' ? 'blue' : 'red';
  final w = _cap(winner as String), l = _cap(loser);
  final need = {
    for (final s in ['red', 'blue']) s: kinds.where((k) => k == '${s}Agent').length,
  };
  final out = <NotableGame>[];
  void add(String kind, num size, int turn, String title, String text) =>
      out.add(NotableGame(id, kind, size.toDouble(), turn, title, text));

  var deficit = 0, deficitTurn = 0, winnerTurns = 0, winnerWrong = 0;
  var gifts = 0; // the winner's words, revealed by the loser
  for (var i = 0; i + 1 < events.length; i++) {
    final spy = events[i], op = events[i + 1];
    if (spy['role'] != 'spymaster' || op['role'] != 'operative' ||
        op['turn'] != spy['turn'] || op['team'] != spy['team']) {
      continue;
    }
    final team = spy['team'] as String, turn = spy['turn'] as int;
    final other = team == 'red' ? 'blue' : 'red';
    final clue = '${(spy['clue'] as Map?)?['word']}'.toUpperCase();
    final count = (spy['clue'] as Map?)?['count'];
    final guesses = ((op['guesses'] as List?) ?? const []).cast<Map>();
    final before = need[team]!, otherBefore = need[other]!;
    final found = [
      for (final q in guesses) if (q['correct'] == true) '${q['word']}'.toUpperCase(),
    ];
    if (team == winner) {
      winnerTurns++;
      winnerWrong += guesses.length - found.length;
      if (before - otherBefore > deficit) {
        deficit = before - otherBefore;
        deficitTurn = turn;
      }
    }
    for (final q in guesses) {
      if (team == loser && q['kind'] == '${winner}Agent') gifts++;
      if (q['kind'] == 'redAgent') need['red'] = need['red']! - 1;
      if (q['kind'] == 'blueAgent') need['blue'] = need['blue']! - 1;
    }

    final wonNow = team == winner && need[team] == 0 && found.length == before;
    if (wonNow && otherBefore == 1 && before >= kMinLastChanceWords) {
      add('Comeback', before, turn, '${_cap(_words(before))} on the last chance: $clue',
          '$l needs one more word. $w needs ${_n(before)} and may not get another turn. '
          'The clue is $clue for $count, and the operative finds ${_list(found)}.');
    } else if (found.length >= kMinBigTurn) {
      add('Big turn', found.length, turn, '${_cap(_words(found.length))} in one turn: $clue',
          '${_cap(team)} gives $clue for $count and finds ${_list(found)} in a single turn.');
    }

    if (team != loser || guesses.isEmpty) continue;
    final last = guesses.last;
    final word = '${last['word']}'.toUpperCase();
    final left = need[loser]!;
    final targets = [for (final t in (spy['targets'] as List? ?? const [])) '$t'.toUpperCase()];
    final meant = targets.isEmpty ? '' : ', meant for ${_list(targets)}';
    final assassin = last['kind'] == 'assassin';
    // The other team's last word, revealed for them.
    final gift = last['kind'] == '${other}Agent' && need[other] == 0;
    if (!assassin && !gift) continue;
    final what = assassin ? 'the assassin' : '$w\'s last word';
    if (left <= 2) {
      // One word from winning beats two; the assassin beats a gift.
      add('Thrown away', (3 - left) * 2 + (assassin ? 1 : 0), turn,
          assassin
              ? '${_cap(_words(left))} from winning, then the assassin: $word'
              : '${_cap(_words(left))} from winning, and it hands over the game: $word',
          '$l needs ${_n(before)} more word${before == 1 ? '' : 's'}. The clue is $clue for $count$meant. '
          'The operative ${found.isEmpty ? '' : 'finds ${_list(found)}, then '}reveals $word: $what.');
    }
    final tokens = last['outputTokens'];
    if (tokens is int && tokens >= kMinLongThought) {
      final k = (tokens / 1000).round();
      add('Long thought', tokens, turn, '$k,000 tokens of thought, then the wrong card',
          'The clue is $clue for $count$meant. $l\'s operative thinks for about $k,000 tokens '
          'over one card and settles on $word: $what.');
    }
    if (assassin && turn <= 2) {
      add('Over at once', turn == 1 ? 2 : 1, turn,
          'Lost on ${turn == 1 ? 'the first turn' : 'turn two'}: $clue',
          '$l opens with $clue for $count$meant. The operative reveals $word, the assassin.');
    }
  }

  final turns = g['turns'] as int;
  if (g['endKind'] == 'agents') {
    if (deficit >= kMinDeficit) {
      add('From behind', deficit, deficitTurn, 'Won from ${_words(deficit)} behind',
          'At the start of turn $deficitTurn, $w has ${_words(deficit)} more to find than $l. $w still wins, on turn $turns.');
    }
    if (winnerWrong == 0 && gifts == 0 && winnerTurns <= kMaxFastTurns) {
      add('Flawless', 1 / winnerTurns, turns,
          'Every word in ${_n(winnerTurns)} turns, no mistakes',
          '$w needs only ${_n(winnerTurns)} clues to find all its words, and never reveals a wrong card.');
    }
    final high = elo[g[loser]['teamId']], low = elo[g[winner]['teamId']];
    if (high != null && low != null && high - low >= kMinUpsetElo) {
      final gap = (high - low).round();
      add('Upset', gap, turns, 'The underdog wins, $gap Elo down',
          '$w is rated $gap Elo below $l and wins on turn $turns with all its words found'
          '${gifts == 0 ? '.' : ', ${_n(gifts)} of them revealed by $l by mistake.'}');
    }
  }
  if (turns >= kMinLongGame) {
    add('Marathon', turns, turns, '$turns turns to settle it',
        '$w wins on turn $turns, with $l ${_words(need[loser]!)} short.');
  }
  return out;
}

/// The picks: for each reason in turn, its best game, then the next best,
/// until [limit]. A game is picked once, and a team or board already shown is
/// passed over while another game will do.
List<Map<String, dynamic>> findNotableGames(
    List<Map<String, dynamic>> games, Map<String, num> elo, {int limit = kNotableGames}) {
  if (games.isEmpty) return const [];
  final byId = {for (final g in games) g['gameId'] as String: g};
  DateTime at(Map g) => DateTime.parse(g['startedAt'] as String);
  final newest = games.map(at).reduce((a, b) => a.isAfter(b) ? a : b);
  double weight(NotableGame n) {
    final days = newest.difference(at(byId[n.gameId]!)).inMinutes / (24 * 60);
    return n.size * (1 / (1 + days / kNotableHalfLifeDays));
  }

  final pools = <String, List<NotableGame>>{for (final k in kNotableKinds) k: []};
  for (final g in games) {
    for (final n in notableReasons(g, elo)) {
      pools[n.kind]!.add(n);
    }
  }
  for (final p in pools.values) {
    p.sort((a, b) {
      final c = weight(b).compareTo(weight(a));
      return c != 0 ? c : a.gameId.compareTo(b.gameId);
    });
  }

  final picked = <NotableGame>[];
  final used = <String>{};
  List<String> marks(NotableGame n) {
    final g = byId[n.gameId]!;
    return [(g['red'] as Map)['teamId'] as String, (g['blue'] as Map)['teamId'] as String,
        g['boardId'] as String];
  }

  var added = true;
  while (added && picked.length < limit) {
    added = false;
    for (final kind in kNotableKinds) {
      if (picked.length >= limit) break;
      final pool = pools[kind]!..removeWhere((n) => picked.any((p) => p.gameId == n.gameId));
      if (pool.isEmpty) continue;
      // Among the best few, the one that repeats least.
      final best = pool.take(5).toList();
      int repeats(NotableGame n) => marks(n).where(used.contains).length;
      final least = best.map(repeats).reduce((a, b) => a < b ? a : b);
      final n = best.firstWhere((n) => repeats(n) == least);
      picked.add(n);
      used.addAll(marks(n));
      pool.remove(n);
      added = true;
    }
  }
  return [for (final n in picked) n.toJson()];
}
