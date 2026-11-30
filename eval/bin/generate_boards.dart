// Generates the fixed eval board set and writes it to eval/boards.json.
//
//   dart run eval/bin/generate_boards.dart [--count 10] [--out eval/boards.json]
//
// Run this once (and commit the output). Re-running with the same count + word
// list reproduces byte-identical boards, since each board uses a fixed seed.

import 'dart:io';

import '../src/boards.dart';

void main(List<String> args) {
  final opts = _parse(args);
  final count = int.parse(opts['count'] ?? '10');
  final wordsPath = opts['words'] ?? 'assets/words/codenames_words.txt';
  final outPath = opts['out'] ?? 'eval/boards.json';

  final wordsFile = File(wordsPath);
  if (!wordsFile.existsSync()) {
    stderr.writeln('Word list not found: $wordsPath');
    exit(1);
  }
  final words = wordsFile
      .readAsLinesSync()
      .map((w) => w.trim())
      .where((w) => w.isNotEmpty)
      .toList();

  final boards = generateBoards(words, count: count);
  File(outPath).writeAsStringSync('${encodeBoards(boards)}\n');
  stdout.writeln('Wrote $count boards to $outPath');
}

Map<String, String> _parse(List<String> args) {
  final map = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (a.startsWith('--')) {
      final key = a.substring(2);
      final eq = key.indexOf('=');
      if (eq >= 0) {
        map[key.substring(0, eq)] = key.substring(eq + 1);
      } else if (i + 1 < args.length && !args[i + 1].startsWith('--')) {
        map[key] = args[++i];
      } else {
        map[key] = 'true';
      }
    }
  }
  return map;
}
