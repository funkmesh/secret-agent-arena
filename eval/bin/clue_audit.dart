// Reviews the clue words a v2 run refused, and keeps the ledger the clue-word
// table is replayed against. See eval/src/arena/clue_audit.dart.
//
//   dart run eval/bin/clue_audit.dart list   <run dir>
//       Every clue word the run refused as a form or compound of a board
//       word. Exits 1 if there are any: look at them before publishing.
//
//   dart run eval/bin/clue_audit.dart review <run dir> --model <config id>
//       Asks that model which refusals look wrong. It only flags; a person
//       decides. Exits 1 if anything is flagged.
//
//   dart run eval/bin/clue_audit.dart ledger <run dir>
//       Appends the checks of the run's rated games to
//       eval/sets/clue-checks-v2.jsonl. Do this when the run is published.
//
// A refusal that was wrong is fixed in tool/clue_families_extra.txt (a `-`
// line), the table is rebuilt, and that game and its side-swapped partner are
// left out of the publish and played again. Nothing here voids a game.

import 'dart:convert';
import 'dart:io';

import '../src/arena/clue_audit.dart';
import '../src/arena/provider_factory.dart';
import '../src/eval_config.dart';

const _ledgerPath = 'eval/sets/clue-checks-v2.jsonl';

Future<void> main(List<String> args) async {
  if (args.length < 2 || !{'list', 'review', 'ledger'}.contains(args[0])) {
    stderr.writeln('usage: clue_audit.dart list|review|ledger <run dir> '
        '[--model <config id>]');
    exit(64);
  }
  // An unpacked weekly backup (its data/ folder) works too: how the ledger
  // catches up on runs that published themselves.
  final own = Directory('${args[1]}/games');
  final games = own.existsSync() ? own : Directory('${args[1]}/traces');
  if (!games.existsSync()) {
    stderr.writeln('No games directory in ${args[1]}.');
    exit(66);
  }
  final records = [
    for (final f in games.listSync().whereType<File>().toList()
      ..sort((a, b) => a.path.compareTo(b.path)))
      if (f.path.endsWith('.json'))
        jsonDecode(f.readAsStringSync()) as Map<String, dynamic>,
  ];
  final all = [for (final r in records) ...checksOf(r)];
  final refused = all.where((e) => e.refusedAsRelated).toList();

  switch (args[0]) {
    case 'list':
      stdout.writeln('${all.length} clue word(s) checked in ${records.length} '
          'game(s); ${refused.length} refused as a form or compound.');
      for (final e in refused) {
        stdout.writeln('  ${e.gameId}: "${e.word}" refused for ${e.blockedBy}');
      }
      exit(refused.isEmpty ? 0 : 1);

    case 'review':
      final at = args.indexOf('--model');
      final config = at < 0 || at + 1 >= args.length ? null : configById(args[at + 1]);
      if (config == null) {
        stderr.writeln('Give the reviewer with --model <config id>.');
        exit(64);
      }
      final flags = await reviewRefusals(
          providerForConfig(config, Platform.environment), refused);
      stdout.writeln('${refused.length} refusal(s) reviewed by ${config.id}; '
          '${flags.length} flagged.');
      for (final f in flags) {
        stdout.writeln('  ${f.entry.gameId}: "${f.entry.word}" refused for '
            '${f.entry.blockedBy} — ${f.why}');
      }
      exit(flags.isEmpty ? 0 : 1);

    case 'ledger':
      final ledger = File(_ledgerPath);
      final known = {
        for (final e in parseLedger(ledger.readAsStringSync())) e.gameId,
      };
      final fresh = [
        for (final r in records)
          if (isRated(r) && !known.contains(r['gameId'])) ...checksOf(r),
      ];
      ledger.writeAsStringSync(
          [for (final e in fresh) '${jsonEncode(e.toJson())}\n'].join(),
          mode: FileMode.append);
      stdout.writeln('Appended ${fresh.length} check(s) to $_ledgerPath.');
      exit(0);
  }
}
