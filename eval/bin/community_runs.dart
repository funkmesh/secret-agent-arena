// The decisions behind community-publish.yml. See
// ../src/arena/community_runs.dart.
//
//   community_runs.dart select DIR --limit N [--release ID]
//       DIR holds <run id>/request.json and <run id>/state.json. Prints the
//       ids of the runs to look at, one per line.
//   community_runs.dart check DIR --out DIR2 --ids FILE [--release ID]
//       DIR/<run id>/games holds each run's records. Copies the runs that may
//       be published to DIR2/<run id>/games and names them in DIR/accepted.txt.
//       Writes state.json for the others, names them in DIR/held.txt, and writes
//       a message about each to DIR/notices for arena/notify.sh.
//
// CI logs are public: a requester's details are never printed.

import 'dart:convert';
import 'dart:io';

import '../src/arena/community_runs.dart';
import '../src/arena/run_notices.dart';

void main(List<String> args) {
  if (args.length < 2 || !{'select', 'check'}.contains(args[0])) {
    stderr.writeln('usage: community_runs.dart select|check DIR ...');
    exit(64);
  }
  final dir = args[1];
  String? opt(String name) {
    final at = args.indexOf('--$name');
    final value = at < 0 || at + 1 >= args.length ? '' : args[at + 1];
    return value.isEmpty ? null : value;
  }

  Map<String, dynamic>? read(String path) {
    final f = File(path);
    return f.existsSync() ? jsonDecode(f.readAsStringSync()) as Map<String, dynamic> : null;
  }

  final release = opt('release');
  if (args[0] == 'select') {
    final requests = <String, Map<String, dynamic>>{};
    final states = <String, Map<String, dynamic>>{};
    for (final d in Directory(dir).listSync().whereType<Directory>()) {
      final id = d.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      final request = read('${d.path}/request.json'), state = read('${d.path}/state.json');
      if (request != null) requests[id] = request;
      if (state != null) states[id] = state;
    }
    try {
      selectCommunityRuns(
        requests: requests,
        states: states,
        limit: int.parse(opt('limit') ?? '6'),
        now: DateTime.now().toUtc(),
        release: release,
      ).forEach(stdout.writeln);
    } on FormatException catch (e) {
      stderr.writeln(e.message);
      exit(2);
    }
    return;
  }

  final out = opt('out')!, ids = File(opt('ids')!).readAsLinesSync();
  final accepted = <String>[], held = <String>[], notices = <Notice>[];
  for (final id in ids.where((s) => s.isNotEmpty)) {
    final games = Directory('$dir/$id/games');
    final files = games.existsSync()
        ? games.listSync().whereType<File>().where((f) => f.path.endsWith('.json')).toList()
        : <File>[];
    final records = <Object?>[];
    for (final f in files) {
      try {
        records.add(jsonDecode(f.readAsStringSync()));
      } catch (_) {
        records.add(null); // not valid, so the run is held
      }
    }
    final request = read('$dir/$id/request.json');
    final why = holdReason(id, records,
        gamesAsked: request?['games'], released: id == release);
    if (why == null) {
      Directory('$out/$id/games').createSync(recursive: true);
      for (var i = 0; i < files.length; i++) {
        // Named from the checked id, not from the blob's own name.
        files[i].copySync('$out/$id/games/${(records[i] as Map)['gameId']}.json');
      }
      accepted.add(id);
      stdout.writeln('$id: publish, ${files.length} game(s)');
    } else {
      File('$dir/$id/state.json').writeAsStringSync(jsonEncode({
        'state': 'held', 'at': DateTime.now().toUtc().toIso8601String(), 'why': why,
      }));
      held.add(id);
      final issue = request?['issue'];
      notices.add(Notice(
          issue: issue is int ? issue : null,
          title: 'Community run $id is held for review',
          body: heldMessage(id, why)));
      stdout.writeln('$id: held, $why');
    }
  }
  void lines(String name, List<String> l) =>
      File('$dir/$name.txt').writeAsStringSync([for (final s in l) '$s\n'].join());
  lines('accepted', accepted);
  lines('held', held);
  writeNotices('$dir/notices', notices);
}
