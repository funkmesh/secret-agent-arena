// Decides whether a decoded game record is fit to be built into the public
// site. Everything in a record is treated as hostile: ids become FILE NAMES,
// strings end up on a public page, and one record that makes the builder throw
// would otherwise take the whole site — and every later publish — down with it.
//
// A record that fails is skipped and reported, never "repaired".
//
// What this cannot do is prove a record is TRUE. Team ids, labels and outcomes
// are whatever the record says; forged records could poison ratings. The
// defence against that is structural, not syntactic: the public store must only
// ever be written by a runner the operator controls (CI, or the server that
// plays bring-your-own-key games itself). Records are never accepted as
// uploads from the public.

import '../self_hosted_build.dart';
import 'game_record.dart';
import 'run_origin.dart';

/// Ids become file names and URL segments. No dots, no slashes, no surprises.
final RegExp kSafeId = RegExp(r'^[A-Za-z0-9_-]{1,80}$');

/// Team ids are one config fingerprint, or `spymaster+operative`.
final RegExp _teamId = RegExp(r'^[A-Za-z0-9_:.@/-]{1,120}(\+[A-Za-z0-9_:.@/-]{1,120})?$');

const int _maxLabel = 160;

/// Returns null when [r] is acceptable, otherwise why it is not.
String? validateGameRecord(Object? r) {
  if (r is! Map<String, dynamic>) return 'not a JSON object';
  if (r['schema'] != kGameRecordSchema) return 'schema is not $kGameRecordSchema';

  final gameId = r['gameId'];
  if (gameId is! String || !kSafeId.hasMatch(gameId)) {
    return 'gameId must match ${kSafeId.pattern}';
  }
  final runId = r['runId'];
  if (runId != null && (runId is! String || (runId.isNotEmpty && !kSafeId.hasMatch(runId)))) {
    return 'runId must match ${kSafeId.pattern}';
  }
  for (final key in ['boardId', 'evalSet']) {
    final v = r[key];
    if (v is! String || !kSafeId.hasMatch(v)) return '$key is missing or unsafe';
  }

  if (r.containsKey('origin')) {
    final problem = RunOrigin.problem(r['origin']);
    if (problem != null) return problem;
  }

  final harness = r['harness'];
  if (harness is! Map || harness['id'] is! String || harness['fingerprint'] is! String) {
    return 'harness must carry a string id and fingerprint';
  }

  final teamIds = <String>[];
  for (final side in ['red', 'blue']) {
    final t = r[side];
    if (t is! Map) return '$side is missing';
    final id = t['teamId'], spy = t['spymaster'], op = t['operative'];
    if (id is! String || spy is! String || op is! String) {
      return '$side needs string teamId, spymaster and operative';
    }
    if (!_teamId.hasMatch(id)) return '$side.teamId is malformed';
    // A team id is derived from its configs; a record may not claim otherwise.
    if (id != (spy == op ? spy : '$spy+$op')) {
      return '$side.teamId does not match its spymaster/operative';
    }
    teamIds.add(id);
  }

  if (!const {'red', 'blue'}.contains(r['startingTeam'])) {
    return 'startingTeam must be red or blue';
  }
  final outcome = r['outcome'], winner = r['winner'];
  if (!const {'win', 'draw', 'voided'}.contains(outcome)) {
    return 'outcome must be win, draw or voided';
  }
  if (outcome == 'win' && !const {'red', 'blue'}.contains(winner)) {
    return 'a win needs a winner of red or blue';
  }
  if (outcome != 'win' && winner != null) {
    return 'only a win may name a winner';
  }
  if (r['endKind'] is! String) return 'endKind is missing';

  final turns = r['turns'];
  if (turns is! int || turns < 0 || turns > 1000) return 'turns must be a small whole number';

  final startedAt = r['startedAt'];
  if (startedAt is! String || DateTime.tryParse(startedAt) == null) {
    return 'startedAt is not a date';
  }

  final configs = r['configs'];
  if (configs != null) {
    if (configs is! Map) return 'configs must be an object';
    for (final c in configs.values) {
      if (c is! Map) return 'every config must be an object';
      final label = c['label'];
      if (label != null && (label is! String || label.length > _maxLabel)) {
        return 'a config label is not a short string';
      }
      // A self-hosted config is rated on the strength of its declared build,
      // so a record may not claim the badge without one.
      if (c['selfHosted'] == true) {
        try {
          final build = c['build'];
          SelfHostedBuild.fromJson(
              build is Map ? Map<String, dynamic>.from(build) : build);
        } on FormatException catch (e) {
          return 'a self-hosted config has a bad build: ${e.message}';
        }
      }
    }
  }

  final board = r['board'];
  if (board is! Map) return 'board is missing';
  for (final key in ['words', 'kinds']) {
    final list = board[key];
    if (list is! List || list.length != 25 || list.any((w) => w is! String)) {
      return 'board.$key must be 25 strings';
    }
  }

  final events = r['events'];
  if (events is! List) return 'events is missing';
  for (final e in events) {
    if (e is! Map) return 'every event must be an object';
    if (!const {'red', 'blue'}.contains(e['team'])) return 'an event has a bad team';
    if (!const {'spymaster', 'operative'}.contains(e['role'])) {
      return 'an event has a bad role';
    }
    // The insights builder reads these; a record without them must not be
    // able to make the whole site build throw.
    if (e['configId'] is! String) return 'an event has no configId';
    if (e['turn'] is! int) return 'an event has no turn number';
    final clue = e['clue'];
    if (clue != null && (clue is! Map || clue['count'] is! int)) {
      return 'a clue needs a whole-number count';
    }
    final guesses = e['guesses'];
    if (guesses != null && guesses is! List) return 'guesses must be a list';
    for (final g in (guesses as List?) ?? const []) {
      if (g is! Map || g['kind'] is! String) return 'a guess needs a kind';
      // Read by the insights builder and the game page.
      if (g['word'] is! String) return 'a guess needs a word';
      final why = g['reasoning'];
      if (why != null && why is! String) return 'a guess reasoning must be text';
    }
    // Harness v2 onward. Optional, but never the wrong type.
    final targets = e['targets'];
    if (targets != null &&
        (targets is! List || targets.length > 9 || targets.any((t) => t is! String))) {
      return 'targets must be a short list of words';
    }
    final stop = e['stop'];
    if (stop != null && stop is! String) return 'stop must be text';
  }
  return null;
}

/// Returns null when [r] is an acceptable position-bank run (see
/// position_bank.dart), otherwise why it is not. Same stance as game records:
/// ids become file names and labels reach a public page.
String? validatePositionRun(Object? r) {
  if (r is! Map<String, dynamic>) return 'not a JSON object';
  final runId = r['runId'];
  if (runId is! String || !kSafeId.hasMatch(runId)) {
    return 'runId must match ${kSafeId.pattern}';
  }
  final startedAt = r['startedAt'];
  if (startedAt is! String || DateTime.tryParse(startedAt) == null) {
    return 'startedAt is not a date';
  }
  final bank = r['bank'];
  if (bank is! Map ||
      bank['id'] is! String ||
      !kSafeId.hasMatch(bank['id'] as String) ||
      bank['sha256'] is! String ||
      bank['positions'] is! int ||
      bank['of'] is! int) {
    return 'bank must carry a safe id, a sha256 and position counts';
  }
  final harness = r['harness'];
  if (harness is! Map || harness['id'] is! String || harness['fingerprint'] is! String) {
    return 'harness must carry a string id and fingerprint';
  }
  bool config(Object? c) =>
      c is Map &&
      c['id'] is String &&
      c['label'] is String &&
      (c['label'] as String).length <= _maxLabel;
  if (!config(r['config'])) return 'config needs an id and a short label';
  final panel = r['panel'];
  if (panel is! List || panel.isEmpty || panel.length > 8 || !panel.every(config)) {
    return 'panel must be a short list of configs';
  }
  final summary = r['summary'];
  if (summary is! Map) return 'summary is missing';
  for (final key in ['positions', 'clues', 'noClue', 'probes']) {
    if (summary[key] is! int) return 'summary.$key must be a whole number';
  }
  for (final key in [
    'askedPerClue', 'foundPerClue', 'netPerClue', 'deliveredInFull',
    'targetsFound', 'badTurnRate', 'assassinRate', 'extraGuessRate', 'extraGuessRight',
  ]) {
    final v = summary[key];
    if (v != null && v is! num) return 'summary.$key must be a number';
  }
  return null;
}
