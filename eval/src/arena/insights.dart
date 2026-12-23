// Overall insights: what ALL the rated games say, not what one run said.
//
//   * what each model is good at, split by ROLE — a model that gives sharp
//     clues is not necessarily one that guesses well;
//   * TEAMWORK — does a model play better alongside itself, or with a
//     different model in the other chair?
//   * what more thinking buys, within one model (a table, not sentences);
//   * which boards are hard, and which are decided by the colour you draw.
//
// Everything is computed from the games, deterministically, and every sentence
// carries its sample size. With few games that is the honest part: a finding
// says "early" when the ratings behind it cannot yet tell its teams apart.
//
// Recomputed whenever a run is published, so the page changes only on days
// that brought new games. [OverallInsights.asOf] is the day of the newest one.

import 'insights_trace.dart';

/// Below this many rated games a team's numbers are flagged as early.
const int kEarlyGames = 20;

class OverallInsights {
  final Map<String, dynamic> json;
  const OverallInsights(this.json);
}

String _pct(num v) => '${(v * 100).round()}%';

/// Games a board needs before anything is said about it.
const kBoardMinGames = 12;

/// Chance that a fair coin splits [n] tosses at least as unevenly as [k] of
/// [n] (two-sided, exact).
double _twoSidedCoinP(int k, int n) {
  if (n == 0) return 1;
  final hi = k > n - k ? k : n - k;
  var tail = 0.0, c = 1.0; // c = C(n, i), built up from i = 0
  for (var i = 0; i <= n; i++) {
    if (i >= hi) tail += c;
    c = c * (n - i) / (i + 1);
  }
  final p = 2 * tail / _pow2(n);
  return p > 1 ? 1 : p;
}

double _pow2(int n) {
  var r = 1.0;
  for (var i = 0; i < n; i++) {
    r *= 2;
  }
  return r;
}

/// [games] are in-scope summaries (events without calls). [ratedTeams] is the
/// team list of the widest leaderboard (every in-scope game counts there).
OverallInsights buildOverallInsights({
  required List<Map<String, dynamic>> games,
  required List<Map<String, dynamic>> ratedTeams,
  required Map<String, Map<String, dynamic>> teams,
  required Map<String, dynamic> configs,
}) {
  final rated = games.where((g) => g['outcome'] != 'voided').toList();
  String label(String fp) => ((configs[fp] as Map?)?['label'] ?? fp).toString();
  final findings = <Map<String, String>>[];
  void find(String kind, String text) => findings.add({'kind': kind, 'text': text});

  // ------------------------------------------------------------ by role
  final role = <String, Map<String, num>>{};
  Map<String, num> r(String fp) => role.putIfAbsent(
      fp,
      () => {
            'clues': 0, 'clueNumberSum': 0, 'clueHits': 0, 'clueForfeits': 0,
            'cluesAnswered': 0,
            'guessTurns': 0, 'guesses': 0, 'correct': 0, 'assassin': 0,
            'opponentGifts': 0, 'firstGuessRight': 0, 'guessForfeits': 0,
          });
  for (final g in rated) {
    final events = (g['events'] as List).cast<Map>();
    for (var i = 0; i < events.length; i++) {
      final e = events[i];
      // Validated upstream, but never let one odd event throw the whole build.
      final config = e['configId'];
      if (config is! String) continue;
      final s = r(config);
      if (e['role'] == 'spymaster') {
        if (e['ok'] != true) {
          s['clueForfeits'] = s['clueForfeits']! + 1;
          continue;
        }
        s['clues'] = s['clues']! + 1;
        s['clueNumberSum'] = s['clueNumberSum']! +
            (((e['clue'] as Map?)?['count'] as int?) ?? 0);
        // How many agents the clue actually delivered: the correct guesses of
        // the operative turn that followed it.
        final next = i + 1 < events.length ? events[i + 1] : null;
        // A clue whose operative forfeited (say, ran out of tokens) says
        // nothing about the clue, so it is left out of clue delivery.
        if (next != null && next['role'] == 'operative' &&
            next['turn'] == e['turn'] && next['ok'] == true) {
          s['cluesAnswered'] = s['cluesAnswered']! + 1;
          s['clueHits'] = s['clueHits']! +
              ((next['guesses'] as List?) ?? const [])
                  .where((x) => (x as Map)['correct'] == true)
                  .length;
        }
      } else {
        if (e['ok'] != true) {
          s['guessForfeits'] = s['guessForfeits']! + 1;
          continue;
        }
        final guesses = ((e['guesses'] as List?) ?? const []).cast<Map>();
        s['guessTurns'] = s['guessTurns']! + 1;
        s['guesses'] = s['guesses']! + guesses.length;
        s['correct'] = s['correct']! + guesses.where((x) => x['correct'] == true).length;
        s['assassin'] = s['assassin']! + guesses.where((x) => x['kind'] == 'assassin').length;
        s['opponentGifts'] = s['opponentGifts']! +
            guesses.where((x) => x['correct'] != true &&
                (x['kind'] as String).endsWith('Agent')).length;
        if (guesses.isNotEmpty && guesses.first['correct'] == true) {
          s['firstGuessRight'] = s['firstGuessRight']! + 1;
        }
      }
    }
  }
  double? ratio(num a, num b) => b == 0 ? null : a / b;
  final models = [
    for (final e in role.entries)
      {
        'config': e.key,
        'label': label(e.key),
        'model': (configs[e.key] as Map?)?['model'],
        'asSpymaster': {
          'clues': e.value['clues'],
          'avgClueNumber': ratio(e.value['clueNumberSum']!, e.value['clues']!),
          // Agents delivered per clue — the spymaster's bottom line.
          'agentsPerClue': ratio(e.value['clueHits']!, e.value['cluesAnswered']!),
          'forfeits': e.value['clueForfeits'],
        },
        'asOperative': {
          'turns': e.value['guessTurns'],
          'guesses': e.value['guesses'],
          'accuracy': ratio(e.value['correct']!, e.value['guesses']!),
          'firstGuessAccuracy': ratio(e.value['firstGuessRight']!, e.value['guessTurns']!),
          'assassinReveals': e.value['assassin'],
          'agentsGivenToOpponent': e.value['opponentGifts'],
          'forfeits': e.value['guessForfeits'],
        },
      }
  ]..sort((a, b) => (a['label'] as String).compareTo(b['label'] as String));

  // "Best" needs someone to be better THAN: at least two models past the
  // sample threshold, and a lead over the runner-up of at least [margin].
  Map<String, dynamic>? best(
      String roleKey, String metric, String countKey, int min, num margin) {
    final qualified = [
      for (final m in models)
        if (((m[roleKey] as Map)[countKey] as num) >= min &&
            (m[roleKey] as Map)[metric] != null)
          m
    ]..sort((a, b) => ((b[roleKey] as Map)[metric] as num)
        .compareTo((a[roleKey] as Map)[metric] as num));
    if (qualified.length < 2) return null;
    final lead = ((qualified[0][roleKey] as Map)[metric] as num) -
        ((qualified[1][roleKey] as Map)[metric] as num);
    return lead >= margin ? qualified[0] : null;
  }

  final bestGuesser = best('asOperative', 'accuracy', 'guesses', 20, 0.03);
  if (bestGuesser != null) {
    final s = bestGuesser['asOperative'] as Map;
    find('strengths',
        '${bestGuesser['label']} is the most accurate guesser: ${_pct(s['accuracy'] as num)} '
        'of ${s['guesses']} reveals were its own agents.');
  }
  final bestCluer = best('asSpymaster', 'agentsPerClue', 'clues', 10, 0.1);
  if (bestCluer != null) {
    final s = bestCluer['asSpymaster'] as Map;
    find('strengths',
        '${bestCluer['label']} gets the most out of a clue: '
        '${(s['agentsPerClue'] as num).toStringAsFixed(2)} agents found per clue by its operatives '
        '(over ${s['clues']} clues, asking for ${(s['avgClueNumber'] as num).toStringAsFixed(2)} on average).');
  }
  final play = _playFindings(rated, ratedTeams, label);
  for (final m in models) {
    final stop = (play['stopsEarly'] as Map)[m['config']] as Map?;
    (m['asOperative'] as Map)['stopsEarly'] = stop?['rate'];
    final intent = (play['onTarget'] as Map)[m['config']] as Map?;
    (m['asSpymaster'] as Map)['onTarget'] = intent?['precision'];
  }
  for (final f in play['findings'] as List<Map<String, String>>) {
    findings.add(f);
  }
  // What the declared targets and the reveals themselves show (v2 records).
  final trace = buildTraceInsights(rated, label);
  findings.addAll(trace['findings'] as List<Map<String, String>>);

  // ------------------------------------------------------------ teamwork
  final byId = {for (final t in ratedTeams) t['team'] as String: t};
  final teamwork = <Map<String, dynamic>>[];
  for (final t in teams.values.where((t) => t['mixed'] == true)) {
    final mixed = byId[t['id']];
    final spy = byId[t['spymaster']], op = byId[t['operative']];
    if (mixed == null || spy == null || op == null) continue;
    // Elo only compares within a group of teams linked by games. Teams in
    // different groups are anchored independently; subtracting them is noise.
    if (mixed['component'] != spy['component'] ||
        mixed['component'] != op['component']) {
      continue;
    }
    final parents = ((spy['elo'] as num) + (op['elo'] as num)) / 2;
    final settled = (mixed['ciLow'] as num) > parents || (mixed['ciHigh'] as num) < parents;
    teamwork.add({
      'team': t['id'],
      'label': t['label'],
      'spymaster': label(t['spymaster'] as String),
      'operative': label(t['operative'] as String),
      // Fingerprints, because two configs can share a label.
      'spymasterConfig': t['spymaster'],
      'operativeConfig': t['operative'],
      'elo': mixed['elo'],
      'ciLow': mixed['ciLow'],
      'ciHigh': mixed['ciHigh'],
      'spymasterAloneElo': spy['elo'],
      'operativeAloneElo': op['elo'],
      // > 0: the pair plays better than its two same-model teams average.
      'synergy': (mixed['elo'] as num) - parents,
      'games': mixed['games'],
      // The mixed team's interval excludes its parents' average.
      'settled': settled,
      // A synergy rests on three ratings; it is as early as the thinnest.
      'early': [mixed, spy, op].any((x) => (x['games'] as int) < kEarlyGames),
    });
  }
  teamwork.sort((a, b) => (b['synergy'] as num).compareTo(a['synergy'] as num));
  // Mixed-team findings are made only once the ratings can tell the pair from
  // its parents: an "it is not settled" sentence says nothing worth reading.
  // The table below the findings still shows every mixed team.
  final settled = teamwork.where((t) => t['settled'] == true).toList();
  if (settled.isNotEmpty) {
    final mean = settled.fold<num>(0, (s, t) => s + (t['synergy'] as num)) / settled.length;
    final early = settled.any((t) => t['early'] == true);
    find('teamwork',
        'Across ${settled.length} mixed team(s) whose rating is clear of their '
        'parents\', pairing two different models scores ${mean.abs().round()} Elo '
        '${mean >= 0 ? 'ABOVE' : 'BELOW'} the average of the two same-model teams '
        'it is built from.'
        '${early ? ' Early: some of the teams involved have under $kEarlyGames games.' : ''}');
  }
  // Which chair matters more: compare A+B with B+A, when their intervals part.
  for (final t in teamwork) {
    final flipped = teamwork.where((o) =>
        o['spymasterConfig'] == t['operativeConfig'] &&
        o['operativeConfig'] == t['spymasterConfig']);
    if (flipped.isEmpty || (t['elo'] as num) < (flipped.first['elo'] as num)) continue;
    final gap = (t['elo'] as num) - (flipped.first['elo'] as num);
    if (gap < 1 || (t['ciLow'] as num) <= (flipped.first['ciHigh'] as num)) continue;
    find('teamwork',
        '${t['spymaster']} giving clues to ${t['operative']} rates ${gap.round()} Elo '
        'above the same two models with the chairs swapped.');
  }

  // ------------------------------------------------------------ thinking
  final byModel = <String, List<Map<String, dynamic>>>{};
  for (final t in ratedTeams) {
    final team = teams[t['team']];
    if (team == null || team['mixed'] == true) continue;
    final config = configs[team['spymaster']] as Map?;
    final model = config?['model'] as String?;
    // The same model id from two providers is not "the same model"; and only
    // teams in one linked group can be compared at all.
    if (model != null) {
      byModel
          .putIfAbsent('${config?['provider']}|$model|${t['component']}', () => [])
          .add(t);
    }
  }
  final effort = <Map<String, dynamic>>[];
  for (final e in byModel.entries.where((e) => e.value.length > 1)) {
    final sorted = [...e.value]..sort((a, b) => (b['elo'] as num).compareTo(a['elo'] as num));
    final hi = sorted.first, lo = sorted.last;
    final overlap = (hi['ciLow'] as num) <= (lo['ciHigh'] as num);
    final hiTok = hi['outputTokensPerGame'] as num?, loTok = lo['outputTokensPerGame'] as num?;
    // Labels leave out the token limit, so two settings can share one.
    String name(Map t) {
      if (hi['label'] != lo['label']) return t['label'] as String;
      final limit = (configs[teams[t['team']]?['spymaster']] as Map?)?['maxTokens'];
      return '${t['label']} (${limit ?? '?'} max tokens)';
    }

    Map<String, dynamic> setting(Map t) => {
          'label': name(t), 'elo': t['elo'], 'ciLow': t['ciLow'], 'ciHigh': t['ciHigh'],
          'games': t['games'], 'outputTokensPerGame': t['outputTokensPerGame'],
        };
    // One row per model: its highest- and lowest-rated settings. The page
    // draws these as one table, so no sentence is written per model.
    effort.add({
      'model': e.key.split('|')[1],
      'settings': [for (final t in sorted) setting(t)],
      'higher': setting(hi),
      'lower': setting(lo),
      'gap': (hi['elo'] as num) - (lo['elo'] as num),
      'tokenRatio': hiTok != null && loTok != null && loTok > 0 ? hiTok / loTok : null,
      'settled': !overlap,
    });
  }
  effort.sort((a, b) => (b['gap'] as num).compareTo(a['gap'] as num));

  // ------------------------------------------------------------ boards
  final boards = <String, Map<String, dynamic>>{};
  for (final g in rated) {
    final b = boards.putIfAbsent(g['boardId'] as String,
        () => {'board': g['boardId'], 'startingTeam': g['startingTeam'],
              'games': 0, 'assassin': 0, 'turns': 0,
              'red': 0, 'blue': 0, 'starterWins': 0});
    b['games'] = (b['games'] as int) + 1;
    b['turns'] = (b['turns'] as int) + (g['turns'] as int);
    if (g['endKind'] == 'assassin') b['assassin'] = (b['assassin'] as int) + 1;
    if (g['winner'] != null) {
      b[g['winner'] as String] = (b[g['winner'] as String] as int) + 1;
      if (g['winner'] == g['startingTeam']) b['starterWins'] = (b['starterWins'] as int) + 1;
    }
  }
  final boardList = [
    for (final b in boards.values)
      {
        ...b,
        'assassinRate': (b['assassin'] as int) / (b['games'] as int),
        'avgTurns': (b['turns'] as int) / (b['games'] as int),
        // Share of decisive games won by the more successful COLOUR. Teams swap
        // colours every pairing, so far from 50% means the board, not the
        // players, is deciding.
        'colourSkew': (b['red'] as int) + (b['blue'] as int) == 0
            ? null
            : [b['red'] as int, b['blue'] as int].reduce((x, y) => x > y ? x : y) /
                ((b['red'] as int) + (b['blue'] as int)),
      }
  ]..sort((a, b) => (a['board'] as String).compareTo(b['board'] as String));
  // With up to 100 boards, "5 of 6" happens by chance all the time. Flag a
  // board only when a fair coin would produce its split under 1 time in 200.
  final lopsided = boardList.where((b) {
    final n = (b['red'] as int) + (b['blue'] as int);
    final k = (b['red'] as int) > (b['blue'] as int) ? b['red'] as int : b['blue'] as int;
    return n >= kBoardMinGames && _twoSidedCoinP(k, n) < 0.005;
  });
  for (final b in lopsided.take(3)) {
    final colour = (b['red'] as int) > (b['blue'] as int) ? 'red' : 'blue';
    final decisive = (b['red'] as int) + (b['blue'] as int);
    find('boards',
        'Board ${b['board']} looks colour-decided: $colour '
        '${b['startingTeam'] == colour ? '(which moves first on it) ' : ''}won '
        '${_pct(b['colourSkew'] as num)} of $decisive decisive games, whichever team held it. '
        'Playing both orientations is what keeps that out of the ratings.');
  }
  final deadly = boardList.where((b) => (b['games'] as int) >= kBoardMinGames).toList()
    ..sort((a, b) => (b['assassinRate'] as num).compareTo(a['assassinRate'] as num));
  if (deadly.isNotEmpty && (deadly.first['assassinRate'] as num) >= 0.4) {
    find('boards',
        'Board ${deadly.first['board']} is the deadliest: '
        '${_pct(deadly.first['assassinRate'] as num)} of its ${deadly.first['games']} '
        'games ended on the assassin.');
  }

  if (rated.length < 60) {
    find('caution',
        'Only ${rated.length} rated game${rated.length == 1 ? '' : 's'} so far. Treat everything here as a '
        'first look: most of these comparisons rest on too few games to be settled.');
  }

  DateTime? asOf;
  for (final g in games) {
    final t = DateTime.tryParse('${g['startedAt']}');
    if (t != null && (asOf == null || t.isAfter(asOf))) asOf = t;
  }
  return OverallInsights({
    // Parsed, not sliced: validation only promises the date is parseable.
    'asOf': asOf?.toUtc().toIso8601String().substring(0, 10),
    'ratedGames': rated.length,
    'findings': findings,
    'models': models,
    'teamwork': teamwork,
    'effort': effort,
    'boards': boardList,
    'clueSizes': play['clueSizes'],
    'reading': trace['reading'],
    'gameState': trace['gameState'],
    'openings': trace['openings'],
    'thinkingLength': trace['thinkingLength'],
  });
}

// ------------------------------------------------------------ play
//
// Findings read from the moves themselves rather than from the ratings: what a
// clue of each size really delivers, operatives who stop with guesses unused,
// the unused bonus guess, whether operatives pick the words the spymaster
// meant, and how often an early lead holds.

/// Clues of a size need this many before a model is ranked on them.
const kMinBigClues = 30;

/// Multi-word clues an operative needs before its stopping is compared.
const kMinStopClues = 50;

/// Clues with readable targets a pairing needs before its reading is compared.
const kMinTargetClues = 40;

/// Board words a spymaster names in capitals in its stated reasoning.
final _named = RegExp(r"[A-Z][A-Z'\-]+");

Map<String, dynamic> _playFindings(List<Map<String, dynamic>> rated,
    List<Map<String, dynamic>> ratedTeams, String Function(String) label) {
  final findings = <Map<String, String>>[];
  void find(String kind, String text) => findings.add({'kind': kind, 'text': text});
  final elo = {for (final t in ratedTeams) t['team'] as String: t['elo'] as num};

  // Per clue size (4 stands for 4 or more): clues, agents found, delivered in
  // full, turn ended on a wrong guess.
  final sizes = <int, List<int>>{};
  // Per spymaster, clues of 3+: [all clues, 3+ clues, 3+ delivered in full].
  final big = <String, List<int>>{};
  // Per operative, multi-word clues: [clues, stopped early with no miss, words left].
  final stop = <String, List<int>>{};
  var answered = 0, bonusTaken = 0, bonusRight = 0;
  // Per (spymaster, operative): [clues read, guesses, guesses on target,
  // targets, targets found].
  final target = <String, List<int>>{};
  // Leads of 3+ agents after both teams' second turn:
  // [games, leader won, leader lower-rated, lower-rated leader won].
  final lead = [0, 0, 0, 0];

  for (final g in rated) {
    final events = (g['events'] as List).cast<Map>();
    final board = g['board'] as Map?;
    final words = (board?['words'] as List?)?.cast<String>();
    final kinds = (board?['kinds'] as List?)?.cast<String>();
    final kindOf = <String, String>{
      if (words != null && kinds != null && words.length == kinds.length)
        for (var i = 0; i < words.length; i++) words[i]: kinds[i],
    };
    final revealed = <String>{};
    final starter = g['startingTeam'] as String?;
    final left = <String, int>{
      for (final side in ['red', 'blue'])
        side: kindOf.isNotEmpty
            ? kindOf.values.where((k) => k == '${side}Agent').length
            : (side == starter ? 9 : 8),
    };
    final turnsTaken = <String, Set<int>>{'red': {}, 'blue': {}};
    var leadChecked = false;

    for (var i = 0; i < events.length; i++) {
      final e = events[i];
      final team = e['team'] as String?;
      if (team == null || !left.containsKey(team)) continue;
      if (e['role'] == 'spymaster') {
        final next = i + 1 < events.length ? events[i + 1] : null;
        final count = (e['clue'] as Map?)?['count'];
        if (e['ok'] == true && count is int && count > 0 &&
            next != null && next['role'] == 'operative' &&
            next['turn'] == e['turn'] && next['ok'] == true) {
          final guesses = ((next['guesses'] as List?) ?? const []).cast<Map>();
          final found = guesses.where((x) => x['correct'] == true).length;
          final missed = guesses.any((x) => x['correct'] != true);
          answered++;
          final size = sizes.putIfAbsent(count >= 4 ? 4 : count, () => [0, 0, 0, 0]);
          size[0]++;
          size[1] += found;
          if (found >= count) size[2]++;
          if (missed) size[3]++;

          final spy = e['configId'] as String, op = next['configId'] as String;
          final b = big.putIfAbsent(spy, () => [0, 0, 0]);
          b[0]++;
          if (count >= 3) {
            b[1]++;
            if (found >= count) b[2]++;
          }
          if (count >= 2 && guesses.isNotEmpty) {
            final s = stop.putIfAbsent(op, () => [0, 0, 0]);
            s[0]++;
            if (!missed && guesses.length < count) {
              s[1]++;
              s[2] += count - guesses.length;
            }
          }
          if (guesses.length > count) {
            bonusTaken++;
            if (guesses.skip(count).any((x) => x['correct'] == true)) bonusRight++;
          }

          // Targets. From harness v2 the spymaster DECLARES them. Before that
          // they are read from its reasoning: the team's own unrevealed agents
          // it names, used only when they number exactly what the clue asked.
          if (kindOf.isNotEmpty) {
            final declared = e['targets'];
            final named = declared is List
                ? declared.map((t) => '$t').toSet()
                : _named
                    .allMatches('${e['statedReasoning'] ?? ''}')
                    .map((m) => m.group(0)!)
                    .toSet();
            final targets = {
              for (final w in named)
                if (kindOf[w] == '${team}Agent' && !revealed.contains(w)) w
            };
            if (targets.length == count && guesses.isNotEmpty) {
              final t = target.putIfAbsent('$spy|$op', () => [0, 0, 0, 0, 0]);
              t[0]++;
              t[1] += guesses.length;
              final hits = guesses.where((x) => targets.contains(x['word'])).length;
              t[2] += hits;
              t[3] += count;
              t[4] += hits;
            }
          }
        }
      } else {
        for (final x in ((e['guesses'] as List?) ?? const []).cast<Map>()) {
          revealed.add('${x['word']}');
          final k = '${x['kind']}';
          for (final side in ['red', 'blue']) {
            if (k == '${side}Agent') left[side] = left[side]! - 1;
          }
        }
        final turn = e['turn'];
        if (turn is int) turnsTaken[team]!.add(turn);
        if (!leadChecked &&
            turnsTaken['red']!.length >= 2 && turnsTaken['blue']!.length >= 2) {
          leadChecked = true;
          final gap = left['red']! - left['blue']!;
          final winner = g['winner'];
          if (gap.abs() >= 3 && winner is String) {
            final leader = gap < 0 ? 'red' : 'blue';
            final other = leader == 'red' ? 'blue' : 'red';
            lead[0]++;
            if (winner == leader) lead[1]++;
            final le = elo[(g[leader] as Map?)?['teamId']];
            final oe = elo[(g[other] as Map?)?['teamId']];
            if (le != null && oe != null && le < oe) {
              lead[2]++;
              if (winner == leader) lead[3]++;
            }
          }
        }
      }
    }
  }

  // 1. What a clue of each size delivers.
  final clueSizes = [
    for (final n in sizes.keys.toList()..sort())
      {
        'number': n,
        'orMore': n == 4,
        'clues': sizes[n]![0],
        'foundPerClue': sizes[n]![1] / sizes[n]![0],
        'deliveredInFull': sizes[n]![2] / sizes[n]![0],
        'endedOnMiss': sizes[n]![3] / sizes[n]![0],
      }
  ];
  final two = sizes[2], three = sizes[3];
  if (answered >= 200 && two != null && three != null &&
      two[0] >= 50 && three[0] >= 50) {
    final four = sizes[4];
    find('clues',
        'Bigger clues fall short more often. A clue for 2 is '
        'delivered in full ${_pct(two[2] / two[0])} of the time, a clue for 3 '
        '${_pct(three[2] / three[0])}'
        '${four != null && four[0] >= 30 ? ', a clue for 4 or more ${_pct(four[2] / four[0])}' : ''}; '
        'the turn ends on a wrong guess ${_pct(two[3] / two[0])} of the time after a 2 and '
        '${_pct(three[3] / three[0])} after a 3 (over $answered clues).');
  }
  final bigs = [
    for (final e in big.entries)
      if (e.value[1] >= kMinBigClues) e
  ]..sort((a, b) => (b.value[2] / b.value[1]).compareTo(a.value[2] / a.value[1]));
  if (bigs.length >= 2 &&
      bigs[0].value[2] / bigs[0].value[1] - bigs[1].value[2] / bigs[1].value[1] >= 0.05) {
    final v = bigs.first.value;
    find('clues',
        '${label(bigs.first.key)} is the safest with big clues: it delivers '
        '${_pct(v[2] / v[1])} of its clues for 3 or more in full (${v[1]} clues), '
        'against ${_pct(bigs[1].value[2] / bigs[1].value[1])} for the next best, '
        '${label(bigs[1].key)}. It asks for 3 or more on ${_pct(v[1] / v[0])} of its clues.');
  }

  // 2. Operatives that stop with guesses unused.
  final stopRate = {
    for (final e in stop.entries)
      if (e.value[0] >= kMinStopClues)
        e.key: {'rate': e.value[1] / e.value[0], 'left': e.value[2] / e.value[0],
                'clues': e.value[0]}
  };
  if (stopRate.length >= 3) {
    final order = stopRate.entries.toList()
      ..sort((a, b) => (b.value['rate'] as num).compareTo(a.value['rate'] as num));
    final top = order.first, low = order.last;
    final median = order[order.length ~/ 2].value['rate'] as num;
    if ((top.value['rate'] as num) >= 0.3 && (top.value['rate'] as num) >= 2 * median) {
      find('guessing',
          '${label(top.key)} stops early. On ${_pct(top.value['rate'] as num)} of '
          '${top.value['clues']} clues for 2 or more, its operative stopped with every '
          'guess right and guesses still unused, leaving '
          '${(top.value['left'] as num).toStringAsFixed(2)} words per clue unguessed. '
          '${label(low.key)} does that on ${_pct(low.value['rate'] as num)}.');
    }
  }

  // 4. The bonus guess.
  if (answered >= 200) {
    find('guessing',
        'The bonus guess goes almost unused. Operatives may guess one word more '
        'than the clue\'s number; they did on $bonusTaken of $answered clues'
        '${bonusTaken == 0 ? '' : ', and the extra guess was right ${bonusRight == 1 ? 'once' : '$bonusRight times'}'}.');
  }

  // 5. Does the operative pick the words the spymaster meant?
  final onTarget = <String, Map<String, dynamic>>{};
  for (final e in target.entries) {
    final ids = e.key.split('|');
    if (ids[0] != ids[1] || e.value[0] < kMinTargetClues || e.value[1] == 0) continue;
    onTarget[ids[0]] = {
      'precision': e.value[2] / e.value[1],
      'recall': e.value[4] / e.value[3],
      'clues': e.value[0],
    };
  }
  if (onTarget.length >= 2) {
    final order = onTarget.entries.toList()
      ..sort((a, b) => (b.value['precision'] as num).compareTo(a.value['precision'] as num));
    final hi = order.first, lo = order.last;
    if ((hi.value['precision'] as num) - (lo.value['precision'] as num) >= 0.1) {
      find('guessing',
          'Spymasters name the words they mean in their reasoning. On '
          '${label(hi.key)}\'s team, ${_pct(hi.value['precision'] as num)} of guesses '
          'land on a word its spymaster meant (${hi.value['clues']} clues); on '
          '${label(lo.key)}\'s, ${_pct(lo.value['precision'] as num)} '
          '(${lo.value['clues']} clues).');
    }
  }
  // Mixed teams separate the roles: whose figure does the pair's reading match?
  for (final e in target.entries) {
    final ids = e.key.split('|');
    final spy = ids[0], op = ids[1];
    if (spy == op || e.value[0] < kMinTargetClues || e.value[1] == 0) continue;
    final spySelf = onTarget[spy]?['precision'] as num?;
    final opSelf = onTarget[op]?['precision'] as num?;
    if (spySelf == null || opSelf == null || (spySelf - opSelf).abs() < 0.08) continue;
    final mixed = e.value[2] / e.value[1];
    final followsSpy = (mixed - spySelf).abs() < (mixed - opSelf).abs();
    find('teamwork',
        'When ${label(op)} guesses from ${label(spy)}\'s clues, '
        '${_pct(mixed)} of its guesses land on a word the spymaster meant '
        '(${e.value[0]} clues). That is close to ${followsSpy ? label(spy) : label(op)}\'s own '
        'figure (${_pct(followsSpy ? spySelf : opSelf)}), not ${followsSpy ? label(op) : label(spy)}\'s '
        '(${_pct(followsSpy ? opSelf : spySelf)}): the ${followsSpy ? 'clue-giver' : 'guesser'} '
        'sets how well the pair reads each other.');
  }

  // 6. Early leads.
  if (lead[0] >= 30) {
    find('game',
        'Early leads hold. A team 3 or more agents ahead after both teams have '
        'played two turns won ${lead[1]} of ${lead[0]} games'
        '${lead[2] >= 5 ? ', and ${lead[3]} of the ${lead[2]} in which the leader was the lower-rated team' : ''}.');
  }

  return {
    'findings': findings,
    'clueSizes': clueSizes,
    'stopsEarly': stopRate,
    'onTarget': onTarget,
  };
}
