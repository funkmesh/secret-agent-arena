// What a requested run says on its GitHub issue, from start to results.
//
// Every message is PUBLIC. It is built from numbers and cleaned model names
// only, never from an error message (providers have echoed credentials in
// those). The one thing it says about a visitor is their GitHub username.

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'byok.dart';

const kSite = 'https://secretagentarena.com';

/// [text] as inline code, so that it can hold no markup and mention nobody.
String code(String text) {
  final clean = text.replaceAll(RegExp(r'[^A-Za-z0-9 .:_/@+·()-]'), '').trim();
  if (clean.isEmpty) return '(unnamed)';
  return '`${clean.length > 120 ? clean.substring(0, 120) : clean}`';
}

String _usd(num v) => '\$${v.toStringAsFixed(2)}';

/// How far a run is, from its run.json. Numbers only.
class RunProgress {
  final int planned, played, failed;
  final double? cost, cap;
  final bool atCap, complete;
  const RunProgress({
    required this.planned,
    required this.played,
    this.failed = 0,
    this.cost,
    this.cap,
    this.atCap = false,
    this.complete = false,
  });

  static RunProgress? fromRunJson(Object? run) {
    if (run is! Map) return null;
    final planned = run['planned'], played = run['played'], failed = run['failed'];
    if (planned is! int || played is! int) return null;
    final cap = run['costCap'];
    double? number(String key) =>
        cap is Map && cap[key] is num ? (cap[key] as num).toDouble() : null;
    return RunProgress(
      planned: planned,
      played: played,
      failed: failed is List ? failed.length : 0,
      cost: number('listCostUsd'),
      cap: number('maxUsd'),
      atCap: cap is Map && cap['stopped'] == true,
      complete: run['finished'] == true,
    );
  }

  /// The run.json at [path], or null when there is none that can be read (it
  /// may be half written: the run rewrites it after every game).
  static RunProgress? read(String path) {
    try {
      return fromRunJson(jsonDecode(File(path).readAsStringSync()));
    } catch (_) {
      return null;
    }
  }

  String get line => '$played of $planned games played'
      '${cost == null ? '' : ', ${_usd(cost!)} spent at list price'}'
      '${cap == null ? '' : ' (cap ${_usd(cap!)})'}';
}

String ownKeysTitle(String runId) => 'Community run $runId';

/// The body of a run's own issue. It is rewritten as the games are played:
/// GitHub sends no email for an edit, only for the comments that follow.
///
/// The mention subscribes the visitor, so GitHub tells them about the comments.
String ownKeysBody(String runId, ByokPlan plan, VerifiedUser user, {RunProgress? progress}) => [
      '@${user.login} started this run on their own API keys. '
          'Progress and results are posted here.',
      '',
      '- Run: ${code(runId)}',
      '- Teams: ${[
        for (final t in [...plan.teams, ...plan.opponents]) code(t.label)
      ].join(', ')}',
      '- Games: ${plan.games}',
      if (plan.maxCost != null) '- Cost cap: ${_usd(plan.maxCost!)} at list price',
      '',
      '**Progress:** ${progress?.line ?? 'starting'}',
    ].join('\n');

/// The games are over. [p] is null when nothing usable came out of the run.
/// [ownKeys]: published by the checks in community_runs.dart, not by hand.
String finishedMessage(RunProgress? p, {required bool ownKeys}) {
  if (p == null || p.played == 0) {
    return ownKeys
        ? 'This run failed, so there are no results. Check that each key is '
            'valid, has credit, and can use the model you picked.'
        : 'This run failed before any game was finished. The maintainer will look into it.';
  }
  return [
    '**The games are finished.** ${p.line}.',
    if (p.atCap) 'It stopped early because another game could have passed the cost cap.',
    if (!p.complete) 'It was stopped before the end.',
    if (p.failed > 0)
      p.failed == 1 ? '1 game failed and does not count.' : '${p.failed} games failed and do not count.',
    ownKeys
        ? 'They are checked next, then published, usually within a few hours.'
        : 'The results are posted here when they are published.',
  ].join('\n\n');
}

String heldMessage(String runId, String why) => [
      'Run ${code(runId)} is waiting for the maintainer to look at it: $why.',
      '',
      'Maintainer: only refused clues can be released. To publish it:',
      '',
      '```',
      'gh workflow run community-publish.yml --ref main -f release=$runId',
      '```',
    ].join('\n');

/// One message to post. [once] makes a retry harmless: it is not posted again
/// to an issue that already has a comment holding it.
class Notice {
  /// Null: open a new issue called [title].
  final int? issue;
  final String? title;
  final String body;
  final String? once;
  final bool close;
  const Notice(
      {this.issue, this.title, required this.body, this.once, this.close = false});
}

/// What to say after a publish. [index] is the data/index.json just built.
/// [added] are the runs whose games this publish was given.
List<Notice> publishNotices(
  Map<String, dynamic> index, {
  Set<String> added = const {},
  Set<String> withdrawn = const {},
  Set<String> restored = const {},
}) {
  int? issueOf(Object? run) {
    final issue = ((run as Map)['origin'] as Map?)?['issue'];
    return issue is int ? issue : null;
  }

  final notices = <Notice>[];
  for (final v in (index['versions'] as List).cast<Map<String, dynamic>>()) {
    for (final run in (v['runs'] as List).cast<Map<String, dynamic>>()) {
      final id = run['runId'] as String, issue = issueOf(run);
      if (issue == null || !(added.contains(id) || restored.contains(id))) continue;
      notices.add(Notice(
        issue: issue,
        body: _results(v, run, again: restored.contains(id)),
        once: restored.contains(id) ? null : 'published:$id:${run['games']}',
        close: true,
      ));
    }
  }
  for (final w in ((index['withdrawn'] as List?) ?? const []).cast<Map>()) {
    final id = '${w['runId']}', issue = issueOf(w);
    if (issue == null || !withdrawn.contains(id)) continue;
    final reason = '${w['reason'] ?? ''}'.trim();
    notices.add(Notice(
      issue: issue,
      body: 'The maintainer took run ${code(id)} out of the results. '
          'None of its games count on the site.'
          '${reason.isEmpty ? '' : ' Reason: $reason'}',
    ));
  }
  return notices;
}

String _results(Map<String, dynamic> version, Map<String, dynamic> run,
    {required bool again}) {
  final id = run['runId'] as String;
  final board = (version['leaderboards'] as Map)[run['evalSet']] as Map?;
  final rows = ((board?['teams'] as List?) ?? const []).cast<Map>();
  final labels = version['teams'] as Map;
  final record = <String, List<int>>{};
  for (final g in (version['games'] as List).cast<Map>()) {
    if (g['runId'] != id || g['inScope'] != true) continue;
    for (final side in const ['red', 'blue']) {
      final wld = record.putIfAbsent('${g[side]}', () => [0, 0, 0]);
      wld[g['outcome'] == 'draw' ? 2 : (g['winner'] == side ? 0 : 1)]++;
    }
  }
  final teams = (run['teams'] as List).cast<String>();
  int place(String t) {
    final at = rows.indexWhere((r) => r['team'] == t);
    return at < 0 ? rows.length : at;
  }

  final link = '$kSite/#/${version['id']}';
  return [
    again
        ? '**The results of run ${code(id)} are back on the site.**'
        : '**The results of run ${code(id)} are published.** '
            '${run['rated']} rated ${run['rated'] == 1 ? 'game' : 'games'}'
            '${run['cost'] == null ? '' : ', ${run['costPartial'] == true ? 'at least ' : ''}'
                '${_usd(run['cost'] as num)} at list price'}.',
    '',
    '| Team | In this run (won-lost-drawn) | Rating now | Place |',
    '|---|---|---|---|',
    for (final t in [...teams]..sort((a, b) => place(a).compareTo(place(b))))
      () {
        final r = place(t) < rows.length ? rows[place(t)] : null;
        final rating = r == null
            ? 'not rated'
            : '${(r['elo'] as num).round()} (${(r['ciLow'] as num).round()} to ${(r['ciHigh'] as num).round()})';
        return '| ${code('${(labels[t] as Map?)?['label'] ?? t}')} '
            '| ${(record[t] ?? const [0, 0, 0]).join('-')} | $rating '
            '| ${r == null ? '' : '${place(t) + 1} of ${rows.length}'} |';
      }(),
    '',
    'The rating counts every rated game a team has played, not only these. '
        'The range is where the true rating probably lies.',
    '',
    '[See the games]($link/games?run=${Uri.encodeQueryComponent(id)}) · '
        '[Leaderboard]($link/leaderboard)',
  ].join('\n');
}

/// The public issue that follows one run on a visitor's own keys.
///
/// Nothing here throws: a run goes on whether or not GitHub can be reached.
class RunIssue {
  final int number;
  final RunIssues _issues;
  final String _runId;
  final ByokPlan _plan;
  final VerifiedUser _user;
  String? _last;
  RunIssue._(this._issues, this.number, this._runId, this._plan, this._user);

  String get url => 'https://github.com/${_issues.repository}/issues/$number';

  Future<void> progress(RunProgress p) async {
    if (p.line == _last) return;
    _last = p.line;
    await _issues._send('PATCH', '/$number',
        {'body': ownKeysBody(_runId, _plan, _user, progress: p)});
  }

  Future<void> finished(RunProgress? p) async {
    if (p != null) await progress(p);
    await _issues._send(
        'POST', '/$number/comments', {'body': finishedMessage(p, ownKeys: true)});
  }

  Future<void> failed() async {
    await _issues._send(
        'POST', '/$number/comments', {'body': finishedMessage(null, ownKeys: true)});
    await _issues._send(
        'PATCH', '/$number', {'state': 'closed', 'state_reason': 'not_planned'});
  }
}

/// Opens run issues in [repository] (`owner/name`). [token] needs write access
/// to that repository's issues and to nothing else.
class RunIssues {
  final String repository;
  final String token;
  final http.Client _client;
  RunIssues({required this.repository, required this.token, http.Client? client})
      : _client = client ?? http.Client();

  /// Null when GitHub could not be reached or said no.
  Future<RunIssue?> open(String runId, ByokPlan plan, VerifiedUser user) async {
    final made = await _send('POST', '', {
      'title': ownKeysTitle(runId),
      'body': ownKeysBody(runId, plan, user),
      'labels': ['community run'],
    });
    final number = made?['number'];
    return number is int ? RunIssue._(this, number, runId, plan, user) : null;
  }

  Future<Map<String, dynamic>?> _send(String method, String path, Object body) async {
    try {
      final req = http.Request(
          method, Uri.https('api.github.com', '/repos/$repository/issues$path'))
        ..headers.addAll({
          'authorization': 'Bearer $token',
          'accept': 'application/vnd.github+json',
          'content-type': 'application/json',
          'user-agent': 'secret-agent-arena',
        })
        ..body = jsonEncode(body);
      final res = await (() async => http.Response.fromStream(await _client.send(req)))()
          .timeout(const Duration(seconds: 10));
      if (res.statusCode ~/ 100 == 2) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
      stderr.writeln('run issue: GitHub answered ${res.statusCode}');
    } catch (e) {
      stderr.writeln('run issue: ${e.runtimeType}');
    }
    return null;
  }
}

/// Writes [notices] to [dir] for arena/notify.sh: one file each, and a list.
void writeNotices(String dir, List<Notice> notices) {
  Directory(dir).createSync(recursive: true);
  final list = StringBuffer();
  for (final (i, n) in notices.indexed) {
    final mark = n.once == null ? '' : '\n\n<!-- arena:${n.once} -->';
    File('$dir/$i.md').writeAsStringSync('${n.body}$mark\n');
    // "-" for nothing: `read` in bash would run empty columns together.
    list.writeln([
      n.issue ?? '-', n.once ?? '-', n.close ? 'close' : '-', '$i.md', n.title ?? '-',
    ].join('\t'));
  }
  File('$dir/list.tsv').writeAsStringSync('$list');
}
