// The position bank: clue quality measured on frozen mid-game positions.
//
// Whole games are a noisy, expensive way to compare clue-givers: the board,
// the opponent and the colour all move the result, and an early lead decides
// most games. Here every model is asked for a clue from the SAME positions,
// and a FIXED panel of operatives does the guessing, so what differs between
// two runs is the clue-giver alone.
//
//   * A BANK is a frozen list of positions taken from recorded games: a board,
//     what has been revealed, whose turn it is, and the public history so far.
//     Like an eval set it is pinned by a hash and never edited; a different
//     selection is a new bank.
//   * A RUN asks one config for a clue at each position (the harness-v2
//     spymaster prompt), then has each panel member guess that clue (the
//     harness-v2 one-card-at-a-time loop). Runs are comparable only when they
//     share a bank, a panel and a harness.
//
// SCORING. A clue is scored on the reveals made UNDER it: the first `count`
// reveals of the turn. A panel member may then take the extra guess the rules
// allow, on a word an EARLIER clue in the position's history pointed at. What
// that finds or hits is the history's doing, not this clue's, so it is
// reported separately (`extra…`) and never enters the headline numbers.
//
// It complements Elo; it does not replace it. It says nothing about guessing
// skill, tempo across a game, or playing against an opponent.

import 'dart:convert';

import 'package:secret_agent_arena/game/models.dart';
import 'package:crypto/crypto.dart';

import 'harness.dart';
import 'harness_v2.dart';
import 'ratings.dart' show ArenaPrng;
import 'turn_probe.dart';

const String kPositionBankSchema = 'saa.positionbank.v1';
const String kPositionRunSchema = 'saa.positionrun.v1';
const String kPositionsDir = 'eval/positions';

CardKind _kind(String name) => CardKind.values.firstWhere((k) => k.name == name);
Team _team(String name) => name == 'red' ? Team.red : Team.blue;
String _teamName(Team t) => t == Team.red ? 'red' : 'blue';

/// One frozen position: [toMove]'s spymaster is about to give a clue.
class BankPosition {
  final String id;
  final String boardId;
  final List<String> words; // 25
  final List<String> kinds; // 25, CardKind names
  final String startingTeam;
  final List<String> revealed;
  final String toMove; // 'red' | 'blue'

  /// Public history, oldest first: `{team, clue: {word, count}?, reveals:
  /// [{word, kind}], stopped}`.
  final List<Map<String, dynamic>> history;

  /// Where it came from: `{gameId, turn}`. Not part of the pinned content.
  final Map<String, dynamic> source;

  const BankPosition({
    required this.id,
    required this.boardId,
    required this.words,
    required this.kinds,
    required this.startingTeam,
    required this.revealed,
    required this.toMove,
    required this.history,
    this.source = const {},
  });

  factory BankPosition.fromJson(Map<String, dynamic> j) => BankPosition(
        id: j['id'] as String,
        boardId: j['boardId'] as String,
        words: (j['words'] as List).cast<String>(),
        kinds: (j['kinds'] as List).cast<String>(),
        startingTeam: j['startingTeam'] as String,
        revealed: (j['revealed'] as List).cast<String>(),
        toMove: j['toMove'] as String,
        history: (j['history'] as List).cast<Map<String, dynamic>>(),
        source: (j['source'] as Map?)?.cast<String, dynamic>() ?? const {},
      );

  /// What is played: everything except [source].
  Map<String, dynamic> content() => {
        'id': id,
        'boardId': boardId,
        'words': words,
        'kinds': kinds,
        'startingTeam': startingTeam,
        'revealed': revealed,
        'toMove': toMove,
        'history': history,
      };

  Map<String, dynamic> toJson() => {...content(), 'source': source};

  Team get mover => _team(toMove);

  /// How many of [team]'s agents are still hidden.
  int agentsLeft(String team) {
    var n = 0;
    for (var i = 0; i < words.length; i++) {
      if (kinds[i] == '${team}Agent' && !revealed.contains(words[i])) n++;
    }
    return n;
  }

  /// The engine state, waiting for [toMove]'s clue.
  GameState toState() => GameState(
        cards: [
          for (var i = 0; i < words.length; i++)
            BoardCard(
                word: words[i],
                kind: _kind(kinds[i]),
                revealed: revealed.contains(words[i]))
        ],
        startingTeam: _team(startingTeam),
        currentTeam: mover,
        phase: Phase.awaitingClue,
      );

  List<PublicTurn> publicHistory() => [
        for (final t in history)
          PublicTurn(
            team: _team(t['team'] as String),
            clueWord: (t['clue'] as Map?)?['word'] as String?,
            clueCount: (t['clue'] as Map?)?['count'] as int?,
            reveals: [
              for (final r in (t['reveals'] as List).cast<Map>())
                PublicReveal(r['word'] as String, _kind(r['kind'] as String))
            ],
            stopped: t['stopped'] == true,
          )
      ];
}

class PositionBank {
  final String id;
  final String description;
  final List<BankPosition> positions;
  const PositionBank(
      {required this.id, required this.description, required this.positions});

  factory PositionBank.fromJson(Map<String, dynamic> j) {
    if (j['schema'] != kPositionBankSchema) {
      throw FormatException('Not a position bank (schema "${j['schema']}")');
    }
    return PositionBank(
      id: j['id'] as String,
      description: j['description'] as String,
      positions: [
        for (final p in j['positions'] as List)
          BankPosition.fromJson(p as Map<String, dynamic>)
      ],
    );
  }

  Map<String, dynamic> toJson() => {
        'schema': kPositionBankSchema,
        'id': id,
        'description': description,
        'positionCount': positions.length,
        'positions': [for (final p in positions) p.toJson()],
      };

  /// SHA-256 over what is played (not the description or the sources).
  String get contentHash => sha256
      .convert(utf8.encode(jsonEncode([for (final p in positions) p.content()])))
      .toString();
}

/// Every position a spymaster faced in [record] from the third turn on (so
/// both teams have moved), in game order. Ids are assigned by the caller.
List<BankPosition> positionsIn(Map<String, dynamic> record) {
  final board = record['board'] as Map;
  final words = (board['words'] as List).cast<String>();
  final kinds = (board['kinds'] as List).cast<String>();
  final kindOf = {for (var i = 0; i < words.length; i++) words[i]: kinds[i]};
  final out = <BankPosition>[];
  final revealed = <String>[];
  final history = <Map<String, dynamic>>[];
  Map<String, dynamic>? open; // the turn whose guesses are still to come

  void close() {
    if (open != null) history.add(open!);
    open = null;
  }

  for (final e in (record['events'] as List).cast<Map>()) {
    final team = e['team'] as String;
    if (e['role'] == 'spymaster') {
      close();
      final turn = e['turn'] as int;
      if (turn >= 3) {
        out.add(BankPosition(
          id: '',
          boardId: record['boardId'] as String,
          words: words,
          kinds: kinds,
          startingTeam: record['startingTeam'] as String,
          revealed: List.of(revealed),
          toMove: team,
          history: [for (final t in history) Map<String, dynamic>.of(t)],
          source: {'gameId': record['gameId'], 'turn': turn},
        ));
      }
      final clue = e['clue'] as Map?;
      open = {
        'team': team,
        if (e['ok'] == true && clue != null)
          'clue': {'word': '${clue['word']}', 'count': clue['count']},
        'reveals': <Map<String, dynamic>>[],
        'stopped': false,
      };
    } else {
      final guesses = ((e['guesses'] as List?) ?? const []).cast<Map>();
      final reveals = <Map<String, dynamic>>[];
      for (final g in guesses) {
        final word = g['word'] as String;
        // Board spelling, so the position renders exactly like a live one.
        final onBoard = words.firstWhere(
            (w) => w.toUpperCase() == word.toUpperCase(),
            orElse: () => word);
        if (!kindOf.containsKey(onBoard) || revealed.contains(onBoard)) continue;
        revealed.add(onBoard);
        reveals.add({'word': onBoard, 'kind': kindOf[onBoard]});
      }
      final turn = open;
      if (turn != null && turn['team'] == team) {
        turn['reveals'] = reveals;
        final count = (turn['clue'] as Map?)?['count'] as int?;
        final allOwn = reveals.every((r) => r['kind'] == '${team}Agent');
        // v2 records say why guessing ended; v1 ones are read from the turn.
        turn['stopped'] = e['stop'] != null
            ? e['stop'] == 'pass'
            : (allOwn && reveals.isNotEmpty && count != null && reveals.length <= count);
      }
    }
  }
  return out;
}

/// Picks [count] positions from [records], deterministically for a given set
/// of records and [seed]: at most [perGame] from any one game, and spread
/// evenly over boards and over how many agents the mover still has to find.
List<BankPosition> extractBank(
  List<Map<String, dynamic>> records, {
  required int count,
  int seed = 20261129,
  int perGame = 1,
}) {
  final sorted = [...records]
    ..sort((a, b) => (a['gameId'] as String).compareTo(b['gameId'] as String));
  final groups = <String, List<BankPosition>>{};
  final seen = <String>{};
  for (final r in sorted) {
    if (r['outcome'] != 'win') continue;
    for (final p in positionsIn(r)) {
      final left = p.agentsLeft(p.toMove);
      // A finished side cannot be asked for a clue.
      if (left == 0 || p.agentsLeft(p.toMove == 'red' ? 'blue' : 'red') == 0) continue;
      // The same position reached in two games is one position.
      final key = '${p.boardId}|${p.toMove}|${([...p.revealed]..sort()).join(',')}';
      if (!seen.add(key)) continue;
      final bucket = left <= 2 ? 'a' : left <= 4 ? 'b' : left <= 6 ? 'c' : 'd';
      groups.putIfAbsent('${p.boardId}|$bucket', () => []).add(p);
    }
  }
  final rng = ArenaPrng(seed);
  final keys = groups.keys.toList()..sort();
  final picked = <BankPosition>[];
  final fromGame = <String, int>{};
  // Round-robin over the groups, drawing one at random from each in turn.
  var progress = true;
  while (picked.length < count && progress) {
    progress = false;
    for (final k in keys) {
      if (picked.length >= count) break;
      final pool = groups[k]!;
      while (pool.isNotEmpty) {
        final p = pool.removeAt(rng.nextInt(pool.length));
        final game = p.source['gameId'] as String;
        if ((fromGame[game] ?? 0) >= perGame) continue;
        fromGame[game] = (fromGame[game] ?? 0) + 1;
        picked.add(p);
        progress = true;
        break;
      }
    }
  }
  return [
    for (var i = 0; i < picked.length; i++)
      BankPosition(
        id: 'p-${(i + 1).toString().padLeft(3, '0')}',
        boardId: picked[i].boardId,
        words: picked[i].words,
        kinds: picked[i].kinds,
        startingTeam: picked[i].startingTeam,
        revealed: picked[i].revealed,
        toMove: picked[i].toMove,
        history: picked[i].history,
        source: picked[i].source,
      )
  ];
}

/// One position played: the clue, and what each panel member did with it.
class PositionResult {
  final String positionId;

  /// Null when the config produced no legal clue.
  final String? clueWord;
  final int? clueCount;
  final List<String> targets;
  final List<String> rejections;
  final String? error;

  /// Per panel member, in panel order. `found`, `opponent`, `bystander`,
  /// `assassin` and `targetsFound` count only the reveals made under the clue
  /// (the first `count`); `extra` describes the extra guess, if one was taken;
  /// `reveals` lists every reveal with its kind. Empty without a clue.
  final List<Map<String, dynamic>> panel;
  const PositionResult({
    required this.positionId,
    this.clueWord,
    this.clueCount,
    this.targets = const [],
    this.rejections = const [],
    this.error,
    this.panel = const [],
  });

  Map<String, dynamic> toJson() => {
        'position': positionId,
        if (clueWord != null) 'clue': {'word': clueWord, 'count': clueCount},
        if (clueWord != null) 'targets': targets,
        if (rejections.isNotEmpty) 'rejections': rejections,
        if (error != null) 'error': error,
        'panel': panel,
      };
}

/// A provider failed. The run stops: a partial run would compare one config
/// on fewer positions than another.
class PositionRunAborted implements Exception {
  final String message;
  const PositionRunAborted(this.message);
  @override
  String toString() => message;
}

/// Plays one position: [spymaster] gives the clue, each of [panel] guesses it.
Future<PositionResult> playPosition({
  required Harness harness,
  required BankPosition position,
  required ProbeActor spymaster,
  required List<ProbeActor> panel,
}) async {
  final team = position.mover;
  final history = position.publicHistory();
  final c = await probeClue(
      harness: harness,
      state: position.toState(),
      team: team,
      spymaster: spymaster,
      history: history);
  if (c.providerFailure) throw PositionRunAborted('provider failed: ${c.error}');
  final clue = c.clue;
  if (clue == null) {
    return PositionResult(
        positionId: position.id, rejections: c.rejections, error: c.error);
  }
  final results = await Future.wait([
    for (final member in panel)
      probeGuesses(
          harness: harness,
          state: c.state!,
          team: team,
          operative: member,
          history: history)
  ]);
  for (final g in results) {
    if (g.providerFailure) throw PositionRunAborted('provider failed: ${g.error}');
  }
  return PositionResult(
    positionId: position.id,
    clueWord: clue.word,
    clueCount: clue.count,
    targets: c.targets,
    rejections: c.rejections,
    panel: [for (final g in results) _score(g, team, clue.count, c.targets)],
  );
}

/// One panel member's guessing, split into the reveals made under the clue
/// (the first [count]) and the extra guess.
Map<String, dynamic> _score(GuessProbe g, Team team, int count, List<String> targets) {
  final under = g.reveals.take(count).toList();
  final extra = g.reveals.skip(count).toList();
  int own(List<PublicReveal> rs) => rs.where((r) => r.kind.team == team).length;
  int opp(List<PublicReveal> rs) => rs.where((r) => r.kind.team == team.other).length;
  return {
    'found': own(under),
    'opponent': opp(under),
    'bystander': under.where((r) => r.kind == CardKind.bystander).length,
    'assassin': under.any((r) => r.kind == CardKind.assassin),
    'targetsFound': under.where((r) => targets.contains(r.word)).length,
    if (extra.isNotEmpty)
      'extra': {
        'found': own(extra),
        'opponent': opp(extra),
        'bystander': extra.where((r) => r.kind == CardKind.bystander).length,
        'assassin': extra.any((r) => r.kind == CardKind.assassin),
      },
    'reveals': [
      for (final r in g.reveals) {'word': r.word, 'kind': r.kind.name}
    ],
    'stop': g.stop,
    'mover': _teamName(team),
  };
}

/// The headline numbers of a run, averaged over positions and panel members.
/// Everything but the two `extra…` figures counts only the reveals made under
/// the clue.
Map<String, dynamic> summarizePositions(List<PositionResult> results) {
  final clued = results.where((r) => r.clueWord != null).toList();
  var probes = 0, found = 0, opponent = 0, assassin = 0, bad = 0, targets = 0, asked = 0;
  var delivered = 0, extraTaken = 0, extraFound = 0;
  for (final r in clued) {
    asked += r.clueCount!;
    for (final p in r.panel) {
      probes++;
      found += p['found'] as int;
      opponent += p['opponent'] as int;
      targets += p['targetsFound'] as int;
      if (p['assassin'] == true) assassin++;
      if (p['assassin'] == true || (p['opponent'] as int) > 0) bad++;
      if ((p['found'] as int) >= r.clueCount!) delivered++;
      final extra = p['extra'] as Map?;
      if (extra != null) {
        extraTaken++;
        extraFound += extra['found'] as int;
      }
    }
  }
  double? per(num a, num b) => b == 0 ? null : a / b;
  return {
    'positions': results.length,
    'clues': clued.length,
    'noClue': results.length - clued.length,
    'probes': probes,
    'askedPerClue': per(asked, clued.length),
    // Own agents found per clue: what the clue delivered.
    'foundPerClue': per(found, probes),
    // Own agents found minus opponent agents handed over, per clue.
    'netPerClue': per(found - opponent, probes),
    'deliveredInFull': per(delivered, probes),
    'targetsFound': per(targets, asked * (clued.isEmpty ? 0 : probes / clued.length)),
    // Share of guessing turns that revealed an opponent agent or the assassin
    // while guessing this clue.
    'badTurnRate': per(bad, probes),
    'assassinRate': per(assassin, probes),
    // The panel's extra guess (for a word an EARLIER clue pointed at): how
    // often it was taken, and how often it found an own agent. Not this clue's
    // doing, so it is in none of the figures above.
    'extraGuessRate': per(extraTaken, probes),
    'extraGuessRight': per(extraFound, extraTaken),
  };
}
