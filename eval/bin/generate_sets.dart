// Generates the Secret Agent Arena eval sets and their hash manifest.
//
//   dart run eval/bin/generate_sets.dart            # add any set not yet pinned
//   dart run eval/bin/generate_sets.dart --force    # also rewrite existing files
//
// v1 is one seeded sequence of 100 boards cut at three lengths, so the sets
// nest: small-v1 = boards 1–10, medium-v1 = 1–30, large-v1 = 1–100. The seeds
// (7000…) are the ones the original eval/boards.json used, so sa-001…sa-010 are
// the very boards every pre-arena report was played on.
//
// SHIPPED SETS ARE FROZEN, AND THIS TOOL CANNOT UNFREEZE THEM. A pin in
// MANIFEST.json is never overwritten: if regenerating a pinned set would
// produce different boards (the word list changed, or an SDK upgrade changed
// dart:math's Random stream), the tool refuses and exits non-zero — no flag
// overrides that. `--force` only permits rewriting a file whose content still
// matches its pin, i.e. a formatting-only regeneration. To change the boards,
// add a new set version below; it gets a new pin and the old one is untouched.

import 'dart:convert';
import 'dart:io';

import '../src/arena/eval_sets.dart';
import '../src/boards.dart';

const _seedBase = 7000;

const _cuts = <(String, String, int, String)>[
  (
    'small-v1',
    'Small',
    10,
    'Quick read: 10 boards, 20 games per pairing once both orientations are '
        'played — resolves a head-to-head to about ±150 Elo (95%). Enough to '
        'separate clearly different teams; close calls need a bigger set.'
  ),
  (
    'medium-v1',
    'Medium',
    30,
    '30 boards, 60 games per pairing (about ±90 Elo, 95%). Contains every '
        'Small board.'
  ),
  (
    'large-v1',
    'Large',
    100,
    '100 boards, 200 games per pairing (about ±50 Elo, 95%). Contains every '
        'Medium board.'
  ),
];

void main(List<String> args) {
  final force = args.contains('--force');
  const wordsPath = 'assets/words/codenames_words.txt';
  final words = File(wordsPath)
      .readAsLinesSync()
      .map((w) => w.trim())
      .where((w) => w.isNotEmpty)
      .toList();

  final total = _cuts.map((c) => c.$3).reduce((a, b) => a > b ? a : b);
  final generated = generateBoards(words, count: total, seedBase: _seedBase);
  final all = [
    for (var i = 0; i < generated.length; i++)
      EvalBoard(
        id: 'sa-${(i + 1).toString().padLeft(3, '0')}',
        words: generated[i].words,
        kinds: generated[i].kinds,
        startingTeam: generated[i].startingTeam,
      )
  ];

  Directory(kEvalSetsDir).createSync(recursive: true);
  final manifestFile = File('$kEvalSetsDir/MANIFEST.json');
  final manifest = manifestFile.existsSync()
      ? (jsonDecode(manifestFile.readAsStringSync()) as Map<String, dynamic>)
      : <String, dynamic>{};

  // Pass 1: verify EVERYTHING before writing ANYTHING, so a refusal can never
  // leave the directory half-updated.
  final sets = <EvalSet>[];
  for (final (id, title, count, description) in _cuts) {
    final set = EvalSet(
      id: id,
      title: title,
      description: description,
      boards: all.sublist(0, count),
    );
    final pin = (manifest[id] as Map<String, dynamic>?)?['sha256'];
    if (pin != null && pin != set.contentHash) {
      stderr.writeln('REFUSING: regenerating $id would change its boards.\n'
          '  pinned:      $pin\n'
          '  regenerated: ${set.contentHash}\n'
          'Shipped eval sets are frozen — every rating earned on $id would stop '
          'being comparable. The committed $id.json is the source of truth; '
          'leave it alone and add a new set version instead.');
      exit(3);
    }
    sets.add(set);
  }

  // Pass 2: write what is missing (or everything, under --force — which by
  // now is known to be content-identical to its pin).
  for (final set in sets) {
    final file = File('$kEvalSetsDir/${set.id}.json');
    final pinned = manifest.containsKey(set.id);
    if (file.existsSync() && !force) {
      stdout.writeln('${set.id}: exists and matches its pin — left alone');
      continue;
    }
    file.writeAsStringSync(
        '${const JsonEncoder.withIndent(' ').convert(set.toJson())}\n');
    if (!pinned) {
      manifest[set.id] = {
        'boards': set.boards.length,
        'sha256': set.contentHash,
      };
    }
    stdout.writeln('${set.id}: wrote ${set.boards.length} boards '
        '(${pinned ? 'pin unchanged' : 'NEW pin'}) ${set.contentHash}');
  }
  manifestFile.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(manifest)}\n');
}
