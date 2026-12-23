// Which finished community runs may be published without the maintainer.
//
// A run on a visitor's own keys is played by the arena's server and left in a
// private container (arena/submit.sh). community-publish.yml then publishes
// the ones this file accepts. Everything else is HELD for a person, never
// dropped and never repaired.
//
// These checks do not prove a record is true. That rests on the server having
// played the games: only it can write to the container.

import 'clue_audit.dart';
import 'harness.dart';
import 'record_validation.dart';
import 'run_origin.dart';
import 'versions.dart';

/// Ids the server hands out (server.dart). The maintainer's runs are never
/// named like this by habit, but the origin check is what tells them apart.
final RegExp kCommunityRunId = RegExp(r'^c[a-z0-9]{10,60}$');

/// The runs to look at now, oldest first: finished, with no verdict yet, and
/// within the daily [limit]. [release] is one held run to publish regardless
/// of the limit.
List<String> selectCommunityRuns({
  required Map<String, Map<String, dynamic>> requests,
  required Map<String, Map<String, dynamic>> states,
  required int limit,
  required DateTime now,
  String? release,
}) {
  if (release != null) {
    if (!requests.containsKey(release)) {
      throw FormatException('no finished community run is called "$release"');
    }
    return [release];
  }
  final dayAgo = now.subtract(const Duration(hours: 24));
  final today = states.values
      .where((s) =>
          s['state'] == 'published' &&
          (DateTime.tryParse('${s['at']}')?.isAfter(dayAgo) ?? true))
      .length;
  final waiting = [
    for (final id in requests.keys)
      if (kCommunityRunId.hasMatch(id) && !states.containsKey(id)) id,
  ]..sort((a, b) =>
      '${requests[a]!['requestedAt']}'.compareTo('${requests[b]!['requestedAt']}'));
  return waiting.take((limit - today).clamp(0, waiting.length)).toList();
}

/// Why run [runId] cannot be published automatically, or null when it can.
/// [released]: a person has looked at the refused clues and accepts them.
/// Nothing else can be waved through.
String? holdReason(
  String runId,
  List<Object?> records, {
  required Object? gamesAsked,
  bool released = false,
}) {
  if (!kCommunityRunId.hasMatch(runId)) return 'the run id is not a community run id';
  if (records.isEmpty) return 'it has no games';
  if (gamesAsked is! int || records.length > gamesAsked) {
    return 'it has more games than were asked for';
  }
  final Harness current = kArenaVersions.first.harness;
  final seen = <String>{};
  final refused = <LedgerEntry>[];
  for (final r in records) {
    if (validateGameRecord(r) != null) return 'a game record is not valid';
    r as Map<String, dynamic>;
    final gameId = r['gameId'] as String;
    if (r['runId'] != runId || !gameId.startsWith('$runId-') || !seen.add(gameId)) {
      return 'a game does not belong to this run';
    }
    if ((r['origin'] as Map?)?['kind'] != RunOrigin.ownKeys) {
      return 'a game is not marked as a community game';
    }
    if ((r['harness'] as Map)['fingerprint'] != current.fingerprint()) {
      return 'a game was not played under the current rules';
    }
    final configs = r['configs'];
    if (configs is! Map ||
        configs.isEmpty ||
        configs.values.any((c) => (c as Map)['selfHosted'] == true || c['ranked'] == false)) {
      return 'a game has a self-hosted or unranked team';
    }
    refused.addAll(checksOf(r).where((e) => e.refusedAsRelated));
  }
  if (refused.isEmpty || released) return null;
  // This goes in a public issue, and a clue word is a model's own text.
  String safe(String? w) =>
      w != null && RegExp(r"^[A-Za-z' -]{1,30}$").hasMatch(w) ? w : '(odd text)';
  final pairs = {for (final e in refused) '${safe(e.word)} for ${safe(e.blockedBy)}'};
  return '${refused.length} clue word(s) refused as related to a board word: '
      '${pairs.take(10).join(', ')}';
}
