// Writes the messages that go on requested runs' GitHub issues. See
// ../src/arena/run_notices.dart. arena/notify.sh posts them.
//
//   run_notices.dart finished --issue N --run RUN_JSON --out DIR
//       After the games of a run asked for in issue N. A missing RUN_JSON
//       means that the run failed.
//   run_notices.dart published --index INDEX_JSON --records DIR --out DIR
//                              [--withdraw IDS] [--restore IDS]
//       After a publish that was given the game records in --records.

import 'dart:convert';
import 'dart:io';

import '../src/arena/run_notices.dart';

void main(List<String> args) {
  String opt(String name) {
    final at = args.indexOf('--$name');
    return at < 0 || at + 1 >= args.length ? '' : args[at + 1];
  }

  final out = opt('out');
  final what = args.isEmpty ? '' : args.first;
  if (out.isEmpty || !{'finished', 'published'}.contains(what)) {
    stderr.writeln('usage: run_notices.dart finished|published ... --out DIR');
    exit(64);
  }
  if (what == 'finished') {
    writeNotices(out, [
      Notice(
        issue: int.parse(opt('issue')),
        body: finishedMessage(RunProgress.read(opt('run')), ownKeys: false),
      ),
    ]);
    return;
  }

  Set<String> ids(String name) =>
      {for (final s in opt(name).split(',')) if (s.trim().isNotEmpty) s.trim()};
  final added = <String>{};
  final records = Directory(opt('records'));
  if (records.existsSync()) {
    for (final f in records.listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.json') || !f.path.contains('/games/')) continue;
      try {
        final r = jsonDecode(f.readAsStringSync());
        if (r is Map && r['runId'] is String) added.add(r['runId'] as String);
      } on FormatException {
        // The site build has already said what it thinks of this file.
      }
    }
  }
  final notices = publishNotices(
    jsonDecode(File(opt('index')).readAsStringSync()) as Map<String, dynamic>,
    added: added, withdrawn: ids('withdraw'), restored: ids('restore'),
  );
  writeNotices(out, notices);
  stdout.writeln('${notices.length} message(s) for requested runs');
}
