// Builds the private data behind the admin page. See ../src/arena/admin_runs.dart.
//
//   dart run eval/bin/arena_admin.dart --index build/arena/data/index.json \
//       [--community DIR] --out build/arena/admin/runs.json
//
// --community  <run id>/request.json and <run id>/state.json files, as
//              downloaded from the private community container.
//
// Prints counts only: the output holds GitHub usernames, and CI logs are public.

import 'dart:convert';
import 'dart:io';

import '../src/arena/admin_runs.dart';

void main(List<String> args) {
  final opts = {
    for (var i = 0; i + 1 < args.length; i += 2) args[i].replaceFirst('--', ''): args[i + 1],
  };
  final index = opts['index'], out = opts['out'];
  if (index == null || out == null) {
    stderr.writeln('Usage: arena_admin.dart --index FILE [--community DIR] --out FILE');
    exit(2);
  }
  final requests = <String, Map<String, dynamic>>{};
  final states = <String, Map<String, dynamic>>{};
  final dir = Directory(opts['community'] ?? '');
  if (opts['community'] != null && dir.existsSync()) {
    for (final run in dir.listSync().whereType<Directory>()) {
      final id = run.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      for (final (name, into) in [('request', requests), ('state', states)]) {
        final f = File('${run.path}/$name.json');
        if (!f.existsSync()) continue;
        try {
          into[id] = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
        } catch (_) {
          // The content could be private, so only the run is named.
          stderr.writeln('warning: $name.json of run $id is unreadable; ignored.');
        }
      }
    }
  }
  final data = buildAdminRuns(
    index: jsonDecode(File(index).readAsStringSync()) as Map<String, dynamic>,
    requests: requests,
    states: states,
    now: DateTime.now(),
  );
  File(out)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(jsonEncode(data));
  stdout.writeln('Admin page: ${(data['runs'] as List).length} run(s), '
      '${requests.length} on visitors\' own keys.');
}
