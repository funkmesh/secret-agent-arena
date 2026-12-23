// The maintainer's list of every run and who asked for it (arena/admin).
//
// PRIVATE. This is the only place the email address of someone who ran games
// on their own keys is put on a page. It is built from the public index plus
// the request files in the private community container, and goes only to the
// /admin folder of the Static Web App, which Azure opens to the `owner` role
// alone. deploy.sh keeps it out of the public storage container.

const String kAdminSchema = 'saa.admin.v1';

/// Written by the community-runs server beside a finished run's games.
const String kRequestSchema = 'saa.request.v1';

/// [index] is data/index.json. [requests] and [states] map a community run's
/// id to its request.json and state.json.
Map<String, dynamic> buildAdminRuns({
  required Map<String, dynamic> index,
  Map<String, Map<String, dynamic>> requests = const {},
  Map<String, Map<String, dynamic>> states = const {},
  required DateTime now,
}) {
  final rows = <Map<String, dynamic>>[];
  final listed = <String>{};

  void add(String runId, Map<String, dynamic> row) {
    if (!listed.add(runId)) return;
    final asked = requests[runId], state = states[runId];
    rows.add({
      'runId': runId,
      ...row,
      if (asked != null) ...{
        'requester': asked['requester'],
        'requestedAt': asked['requestedAt'],
        'maxCost': asked['maxCost'],
      },
      if (state?['state'] == 'published') 'publishedAt': state!['at'],
    });
  }

  for (final w in ((index['withdrawn'] as List?) ?? const []).cast<Map>()) {
    add(w['runId'] as String, {
      'state': 'withdrawn',
      'why': w['reason'],
      'withdrawnAt': w['at'],
      'version': w['version'],
      'startedAt': w['startedAt'],
      'origin': w['origin'],
      'games': (w['gameIds'] as List).length,
      'teams': w['teams'],
    });
  }
  for (final v in (index['versions'] as List).cast<Map>()) {
    final teams = v['teams'] as Map;
    for (final r in (v['runs'] as List).cast<Map>()) {
      add(r['runId'] as String, {
        'state': 'published',
        'version': v['id'],
        'startedAt': r['startedAt'],
        'origin': r['origin'],
        'games': r['games'],
        'rated': r['rated'],
        'voided': r['voided'],
        'cost': r['cost'],
        if (r['costPartial'] == true) 'costPartial': true,
        'teams': [for (final t in r['teams'] as List) (teams[t] as Map?)?['label'] ?? t],
      });
    }
    for (final p in ((v['positions'] as List?) ?? const []).cast<Map>()) {
      add(p['runId'] as String, {
        'state': 'published',
        'positions': true,
        'version': v['id'],
        'startedAt': p['startedAt'],
        'teams': [(p['config'] as Map)['label']],
      });
    }
  }
  // Finished on somebody's keys, but not on the site.
  for (final e in requests.entries) {
    final held = states[e.key]?['state'] == 'held';
    add(e.key, {
      'state': held ? 'held' : 'waiting',
      if (held) 'why': states[e.key]!['why'],
      'startedAt': e.value['requestedAt'],
      'origin': {'kind': 'own-keys', 'issue': ?e.value['issue']},
      'games': e.value['games'],
      'teams': e.value['teams'],
    });
  }
  rows.sort((a, b) => '${b['startedAt']}'.compareTo('${a['startedAt']}'));
  return {
    'schema': kAdminSchema,
    'generatedAt': now.toUtc().toIso8601String(),
    'runs': rows,
  };
}
