// Insights read from INSIDE a game: what each clue was aimed at, which card
// the operative took instead, what it did with a word it missed, how a team
// plays when it is behind, and how long a model thought before a wrong reveal.
//
// The rest of the Insights page works from results (who won, how many agents
// a clue found). These need what a v2 record adds: the `targets` a spymaster
// declares with each clue. A game without them (all of v1) is skipped, so on
// such a version every list here is empty and no finding is written.
//
// Everything is counted from the game summaries, deterministically, and every
// sentence carries its sample size.

String _pct(num a, num b) => b == 0 ? '—' : '${(100 * a / b).round()}%';

/// Wrong guesses needed before they are split into misread and over-reach.
const kMinWrongGuesses = 50;

/// Extra guesses needed before anything is said about them.
const kMinBonusGuesses = 30;

/// Clues for 3 with exactly one word missed, before the order is reported.
const kMinOrderClues = 40;

/// Missed targets needed before their fate is reported.
const kMinMissedTargets = 100;

/// Clues a game-state bucket needs before it is compared.
const kMinStateClues = 50;

/// Last-chance turns a model needs before it is named.
const kMinLastChance = 15;

/// Times one opening clue must be given, and by how many models, to count as
/// shared.
const kMinOpeningClues = 8;
const kMinOpeningModels = 3;

/// Later guesses with a token count a model needs for the thinking split.
const kMinTimedGuesses = 150;

/// Copies each reveal's output tokens from the call that made it onto the
/// guess, so the compact summary (which drops the calls) still says how long
/// the model thought before each reveal. Only when calls and decisions line
/// up one to one: an operative turn with a rejected reply is left alone.
Map<String, dynamic> withGuessTokens(Map<String, dynamic> event) {
  final calls = event['calls'], guesses = event['guesses'];
  if (event['role'] != 'operative' || calls is! List || guesses is! List) return event;
  if (event['rejections'] != null) return event;
  if (calls.length != guesses.length && calls.length != guesses.length + 1) return event;
  return {
    ...event,
    'guesses': [
      for (var i = 0; i < guesses.length; i++)
        {
          ...(guesses[i] as Map).cast<String, dynamic>(),
          if ((calls[i] as Map)['outputTokens'] is int)
            'outputTokens': (calls[i] as Map)['outputTokens'],
        }
    ],
  };
}

const _states = ['3 or more behind', '1 or 2 behind', 'Level', '1 or 2 ahead', '3 or more ahead'];

int _state(int lead) => lead <= -3 ? 0 : lead < 0 ? 1 : lead == 0 ? 2 : lead < 3 ? 3 : 4;

/// [rated] are in-scope, non-voided game summaries.
Map<String, dynamic> buildTraceInsights(
    List<Map<String, dynamic>> rated, String Function(String) label) {
  final findings = <Map<String, String>>[];
  void find(String kind, String text) => findings.add({'kind': kind, 'text': text});

  // Per operative config.
  final ops = <String, Map<String, int>>{};
  Map<String, int> op(String id) => ops.putIfAbsent(
      id,
      () => {
            'turns': 0, 'misreads': 0, 'overreaches': 0,
            'assassinMisreads': 0, 'assassinOverreaches': 0,
            'catchUpChances': 0, 'catchUps': 0, 'gambles': 0, 'gamblesRight': 0,
            'pickedUp': 0,
          });
  // Per spymaster config.
  final spies = <String, Map<String, int>>{};
  Map<String, int> spy(String id) => spies.putIfAbsent(
      id, () => {'lastChance': 0, 'askedAll': 0, 'wonNow': 0, 'missed': 0, 'reclued': 0});
  void add(Map<String, int> m, String k, [int n = 1]) => m[k] = m[k]! + n;

  var wrong = 0, misread = 0;
  var bonus = 0, catchUps = 0, gambles = 0, gamblesRight = 0;
  var ordered = 0, firstIsFirst = 0, oneMissed = 0, lastMissed = 0;
  var missed = 0, reclued = 0, recluedAgain = 0, pickedUp = 0;
  // [clues, asked, found, turns with a wrong reveal]
  final states = [for (final _ in _states) [0, 0, 0, 0]];
  // "board|team" -> clue word -> opening clues.
  final openings = <String, Map<String, List<Map<String, dynamic>>>>{};
  // operative -> [(tokens, correct)] for the 2nd and later reveals of a turn.
  final timed = <String, List<List<int>>>{};

  for (final g in rated) {
    final board = g['board'] as Map?;
    final words = (board?['words'] as List?)?.cast<String>();
    final kinds = (board?['kinds'] as List?)?.cast<String>();
    if (words == null || kinds == null || words.length != kinds.length) continue;
    final kindOf = {for (var i = 0; i < words.length; i++) words[i].toUpperCase(): kinds[i]};
    final hidden = kindOf.keys.toSet();
    final need = {
      for (final side in ['red', 'blue'])
        side: kindOf.values.where((k) => k == '${side}Agent').length,
    };
    // Words a team's earlier clues were aimed at and that are still hidden,
    // with the spymaster who aimed at them.
    final pending = <String, Map<String, String>>{'red': {}, 'blue': {}};
    final events = (g['events'] as List).cast<Map>();

    for (var i = 0; i + 1 < events.length; i++) {
      final e = events[i], next = events[i + 1];
      final team = e['team'];
      final count = (e['clue'] as Map?)?['count'];
      final declared = e['targets'];
      if (e['role'] != 'spymaster' || e['ok'] != true || team is! String ||
          !need.containsKey(team) || count is! int || count < 1 ||
          declared is! List || declared.isEmpty ||
          next['role'] != 'operative' || next['turn'] != e['turn'] || next['ok'] != true) {
        continue;
      }
      final other = team == 'red' ? 'blue' : 'red';
      final targets = [for (final t in declared) '$t'.toUpperCase()];
      final earlier = pending[team]!.keys.where((w) => !targets.contains(w)).toSet();
      final guesses = ((next['guesses'] as List?) ?? const []).cast<Map>();
      final spyId = e['configId'] as String, opId = next['configId'] as String;
      final s = spy(spyId), o = op(opId);
      final needOwn = need[team]!, needOther = need[other]!;
      final atStart = hidden.length == kindOf.length;
      add(o, 'turns');
      for (final t in targets) {
        if (pending[team]!.containsKey(t)) {
          reclued++;
          add(spy(pending[team]![t]!), 'reclued');
        }
      }

      var targetsFound = 0, found = 0, anyWrong = false;
      final taken = <String>[];
      for (var j = 0; j < guesses.length; j++) {
        final q = guesses[j];
        final w = '${q['word']}'.toUpperCase();
        final right = q['correct'] == true;
        final isTarget = targets.contains(w), isEarlier = earlier.contains(w);
        taken.add(w);
        if (right) found++;
        if (!right) {
          anyWrong = true;
          wrong++;
          final left = targetsFound < targets.length;
          if (left) misread++;
          add(o, left ? 'misreads' : 'overreaches');
          if (q['kind'] == 'assassin') add(o, left ? 'assassinMisreads' : 'assassinOverreaches');
        }
        if (j >= count) {
          // The one reveal past the clue's number.
          bonus++;
          if (isEarlier) {
            catchUps++;
            add(o, 'catchUps');
          } else if (!isTarget) {
            gambles++;
            add(o, 'gambles');
            if (right) {
              gamblesRight++;
              add(o, 'gamblesRight');
            }
          }
        }
        if (isEarlier && right) {
          pickedUp++;
          add(o, 'pickedUp');
        }
        if (j > 0 && q['outputTokens'] is int) {
          timed.putIfAbsent(opId, () => []).add([q['outputTokens'] as int, right ? 1 : 0]);
        }
        if (isTarget) targetsFound++;
        hidden.remove(w);
        final k = q['kind'];
        if (k == 'redAgent') need['red'] = need['red']! - 1;
        if (k == 'blueAgent') need['blue'] = need['blue']! - 1;
      }
      // Delivered in full with an earlier word still to pick up: the case the
      // extra reveal exists for.
      if (earlier.isNotEmpty && guesses.length >= count &&
          guesses.take(count).every((q) => q['correct'] == true)) {
        add(o, 'catchUpChances');
      }

      if (count >= 2 && guesses.isNotEmpty && targets.contains(taken.first)) {
        ordered++;
        if (taken.first == targets.first) firstIsFirst++;
      }
      final left = [for (final t in targets) if (hidden.contains(t)) t];
      if (count == 3 && targets.length == 3 && left.length == 1) {
        oneMissed++;
        if (left.single == targets.last) lastMissed++;
      }
      for (final t in left) {
        if (pending[team]!.containsKey(t)) {
          recluedAgain++;
        } else {
          missed++;
          add(s, 'missed');
        }
      }
      pending[team]!.removeWhere((w, _) => !hidden.contains(w));
      for (final t in left) {
        pending[team]!.putIfAbsent(t, () => spyId);
      }

      if (e['turn'] is int && (e['turn'] as int) > 2) {
        final st = states[_state(needOther - needOwn)];
        st[0]++;
        st[1] += count;
        st[2] += found;
        if (anyWrong) st[3]++;
      }
      if (needOther == 1 && (needOwn == 2 || needOwn == 3)) {
        add(s, 'lastChance');
        if (count >= needOwn) add(s, 'askedAll');
        if (found >= needOwn) add(s, 'wonNow');
      }
      if (atStart) {
        openings
            .putIfAbsent('${g['boardId']}|$team', () => {})
            .putIfAbsent('${(e['clue'] as Map)['word']}'.toUpperCase(), () => [])
            .add({
          'spy': spyId,
          'full': found >= count && guesses.take(count).every((q) => q['correct'] == true),
          'wrong': [for (final q in guesses) if (q['correct'] != true) '${q['word']}'.toUpperCase()],
        });
      }
    }
  }

  // ---------------------------------------------------------------- findings
  if (wrong >= kMinWrongGuesses) {
    find('guessing',
        'Wrong guesses are misreadings, not greed. Of $wrong wrong reveals, $misread '
        '(${_pct(misread, wrong)}) were made while a word the spymaster meant was still hidden: '
        'the operative read the clue differently from how it was meant. Only ${wrong - misread} came '
        'after every meant word had been found, from pushing on for one more.');
  }
  if (bonus >= kMinBonusGuesses && catchUps > 0 && gambles > 0) {
    find('guessing',
        'The extra guess pays only as a catch-up. Aimed at a word an earlier clue was meant for, '
        'it was right all $catchUps times (such a word is always the team\'s own). Aimed at anything '
        'else, it was right $gamblesRight of $gambles times.');
  }
  if (oneMissed >= kMinOrderClues) {
    find('clues',
        'Spymasters know which word is the stretch. They list a clue\'s words strongest first: '
        'the operative\'s first reveal is the first word listed ${_pct(firstIsFirst, ordered)} of the time, '
        'and when a clue for 3 loses exactly one word, it is the one listed last '
        '${_pct(lastMissed, oneMissed)} of the time ($lastMissed of $oneMissed).');
  }
  if (missed >= kMinMissedTargets) {
    final recluedFound = reclued - recluedAgain;
    find('clues',
        'A missed word usually costs a second clue. Of $missed words a clue was meant for and did '
        'not get, ${recluedFound > 0 ? recluedFound : 0} were found only after being clued again, '
        '$pickedUp were picked up later by the operative from the public record of earlier clues, '
        'and the rest were still hidden when the game ended.');
  }
  final behind = states[0], level = states[2];
  if (behind[0] >= kMinStateClues && level[0] >= kMinStateClues) {
    find('game',
        'Teams that are behind over-reach. From the third turn on, a team 3 or more agents behind '
        'asks for ${(behind[1] / behind[0]).toStringAsFixed(1)} words a clue and reveals a wrong card on '
        '${_pct(behind[3], behind[0])} of its turns (${behind[0]} clues); a team that is level asks for '
        '${(level[1] / level[0]).toStringAsFixed(1)} and goes wrong on ${_pct(level[3], level[0])} (${level[0]} clues).');
  }
  final chance = [
    for (final e in spies.entries)
      if (e.value['lastChance']! >= kMinLastChance) e
  ]..sort((a, b) => (b.value['askedAll']! / b.value['lastChance']!)
      .compareTo(a.value['askedAll']! / a.value['lastChance']!));
  if (chance.length >= 2) {
    final hi = chance.first, lo = chance.last;
    final hiRate = hi.value['askedAll']! / hi.value['lastChance']!;
    final loRate = lo.value['askedAll']! / lo.value['lastChance']!;
    if (hiRate - loRate >= 0.25) {
      find('game',
          'Not every model sees that it is on its last turn. With the opponent one agent from '
          'winning and 2 or 3 of its own left, ${label(hi.key)} asks for all of them on '
          '${hi.value['askedAll']} of ${hi.value['lastChance']} such turns; ${label(lo.key)} on '
          '${lo.value['askedAll']} of ${lo.value['lastChance']}, leaving a clue that cannot win.');
    }
  }

  // Openings: every game on a board starts from the same position, so the
  // same clue given there by different models is a like-for-like comparison.
  final openingRows = <Map<String, dynamic>>[];
  Map<String, dynamic>? trap, shared;
  for (final b in openings.entries) {
    final total = b.value.values.fold<int>(0, (a, l) => a + l.length);
    final clues = <Map<String, dynamic>>[];
    for (final c in b.value.entries) {
      final list = c.value;
      final wrongWords = <String, int>{};
      for (final x in list) {
        for (final w in x['wrong'] as List) {
          wrongWords[w as String] = (wrongWords[w] ?? 0) + 1;
        }
      }
      final top = wrongWords.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      clues.add({
        'word': c.key,
        'clues': list.length,
        'models': list.map((x) => x['spy']).toSet().length,
        'deliveredInFull': list.where((x) => x['full'] == true).length,
        'takenInstead': [for (final w in top.take(2)) {'word': w.key, 'times': w.value}],
      });
    }
    clues.sort((a, b) => (b['clues'] as int).compareTo(a['clues'] as int));
    final parts = b.key.split('|');
    final row = {
      'board': parts[0], 'team': parts[1], 'openings': total,
      'distinct': clues.length, 'clues': clues.take(3).toList(),
    };
    openingRows.add(row);
    for (final c in clues) {
      if ((c['clues'] as int) < kMinOpeningClues || (c['models'] as int) < kMinOpeningModels) continue;
      final withBoard = {...c, 'board': parts[0], 'openings': total};
      if (shared == null || (c['clues'] as int) / total > (shared['clues'] as int) / (shared['openings'] as int)) {
        shared = withBoard;
      }
      final rate = (c['deliveredInFull'] as int) / (c['clues'] as int);
      if (rate <= 0.25 &&
          (trap == null || (c['clues'] as int) > (trap['clues'] as int))) {
        trap = withBoard;
      }
    }
  }
  openingRows.sort((a, b) => (a['board'] as String).compareTo(b['board'] as String));
  if (shared != null) {
    find('clues',
        'Models think of the same clue. On board ${shared['board']}, ${shared['models']} different '
        'models opened with ${shared['word']}: ${shared['clues']} of the ${shared['openings']} games there, '
        'delivered in full ${shared['deliveredInFull']} times.');
  }
  if (trap != null) {
    final instead = (trap['takenInstead'] as List).cast<Map>();
    find('clues',
        'And they walk into the same trap. On board ${trap['board']}, ${trap['models']} models opened with '
        '${trap['word']} ${trap['clues']} times; it was delivered in full '
        '${trap['deliveredInFull'] == 1 ? 'once' : '${trap['deliveredInFull']} times'}'
        '${instead.isEmpty ? '' : ', because operatives took ${instead.map((w) => '${w['word']} (${w['times']})').join(' or ')} instead'}. '
        'When different operatives make the same wrong reveal, the clue is at fault, not the guesser.');
  }

  // How long a model thought before a reveal, against whether it was right.
  final thinking = <Map<String, dynamic>>[];
  for (final e in timed.entries) {
    final list = e.value;
    if (list.length < kMinTimedGuesses) continue;
    final sorted = [for (final x in list) x[0]]..sort();
    final lo = sorted[sorted.length ~/ 3], hi = sorted[2 * sorted.length ~/ 3];
    final short = list.where((x) => x[0] <= lo).toList();
    // At or above the upper cut, so a tie there cannot empty the group.
    final long = list.where((x) => x[0] >= hi && x[0] > lo).toList();
    if (short.isEmpty || long.isEmpty) continue;
    thinking.add({
      'config': e.key, 'label': label(e.key), 'guesses': list.length,
      'shortWrong': short.where((x) => x[1] == 0).length / short.length,
      'longWrong': long.where((x) => x[1] == 0).length / long.length,
      'shortTokens': lo, 'longTokens': hi,
    });
  }
  thinking.sort((a, b) => (b['guesses'] as int).compareTo(a['guesses'] as int));
  final hesitant = thinking.where((t) => (t['longWrong'] as num) > (t['shortWrong'] as num)).length;
  if (thinking.length >= 3 && hesitant >= thinking.length - 1) {
    final los = [for (final t in thinking) t['shortWrong'] as num]..sort();
    final his = [for (final t in thinking) t['longWrong'] as num]..sort();
    find('guessing',
        'Long thinking marks the reveals that go wrong. After the first reveal of a turn, '
        '${hesitant == thinking.length ? 'every one of the ${thinking.length} models' : '$hesitant of ${thinking.length} models'} '
        'with enough data is wrong more often on the third of reveals it thought longest about '
        '(${_pct(his.first, 1)} to ${_pct(his.last, 1)} wrong) than on the third it thought least about '
        '(${_pct(los.first, 1)} to ${_pct(los.last, 1)}). A model hesitates where it is unsure, and reveals anyway.');
  }

  return {
    'findings': findings,
    'reading': [
      for (final e in ops.entries)
        {
          'config': e.key, 'label': label(e.key), ...e.value,
          'lastChance': spies[e.key]?['lastChance'] ?? 0,
          'askedAll': spies[e.key]?['askedAll'] ?? 0,
          'wonNow': spies[e.key]?['wonNow'] ?? 0,
        }
    ]..sort((a, b) => (b['turns'] as int).compareTo(a['turns'] as int)),
    'gameState': [
      for (var i = 0; i < _states.length; i++)
        if (states[i][0] > 0)
          {
            'state': _states[i], 'clues': states[i][0],
            'asked': states[i][1] / states[i][0],
            'found': states[i][2] / states[i][0],
            'wrongTurnRate': states[i][3] / states[i][0],
          }
    ],
    'openings': openingRows,
    'thinkingLength': thinking,
    'totals': {
      'wrong': wrong, 'misread': misread, 'bonus': bonus, 'catchUps': catchUps,
      'gambles': gambles, 'gamblesRight': gamblesRight, 'missed': missed,
      'reclued': reclued, 'recluedAgain': recluedAgain, 'pickedUp': pickedUp,
    },
  };
}
