// The eval sets are the arena's measuring stick: a leaderboard is only
// comparable over time if the boards under it never move. This test is the
// tripwire — it fails if a committed set drifts from the hash pinned in
// eval/sets/MANIFEST.json, if the nesting breaks, or if a board is malformed.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/eval_sets.dart';
import '../eval/src/boards.dart';

/// The v1 pins, repeated HERE on purpose. MANIFEST.json alone is not a freeze:
/// a tool (or a person) that rewrites a set can rewrite the manifest beside it
/// and the two will still agree. Moving a shipped set must also mean editing
/// this constant — a deliberate act that is obvious in review.
const _frozen = <String, (int, String)>{
  'small-v1': (
    10,
    '2f2230a2bb24fe6cbd25a86b18474f1c17bf723b88bc59d8ecd1d2d7c60c2c3c'
  ),
  'medium-v1': (
    30,
    'f2d3647cd40219ffa74f43cc02a9e970bae663f2d0831c2e33dd810d9e47848e'
  ),
  'large-v1': (
    100,
    '00088b3ac45279bf8b0902c8b0c85ec0cdb6a0617122a3d96eb2582067ed85d7'
  ),
  // Screened 2026-11-29 (CI run 46314518878); see MANIFEST.json "screening".
  'small-v2': (
    10,
    'fdcb51253e13214ad6ab444bb077bab3adb257884268ca794350bc4dfb39caeb'
  ),
};

void main() {
  final manifest = loadManifest();
  final onDisk = listEvalSetIds();

  test('ships small, medium and large v1 and small v2, smallest first', () {
    expect(onDisk, ['small-v1', 'small-v2', 'medium-v1', 'large-v1']);
  });

  test('every set on disk is pinned, and every pin has a set', () {
    // A new set must arrive with its pin — no unpinned set can slip in, and a
    // pin can never outlive (or precede) its file.
    expect(onDisk.toSet(), manifest.keys.toSet());
    expect(onDisk.toSet().containsAll(_frozen.keys), isTrue);
  });

  for (final id in onDisk) {
    test('$id matches its pinned hash (eval sets are frozen)', () {
      final set = loadEvalSet(id);
      final pin = manifest[id] as Map<String, dynamic>;
      const why = 'Shipped eval sets are frozen — every rating earned on one '
          'would silently stop being comparable. Revert the change, or add a '
          'new set version instead.';
      expect(set.id, id, reason: 'file name and set id disagree');
      expect(set.boards.length, pin['boards'], reason: why);
      expect(set.contentHash, pin['sha256'], reason: why);
      final frozen = _frozen[id];
      if (frozen != null) {
        expect(set.boards.length, frozen.$1, reason: why);
        expect(set.contentHash, frozen.$2, reason: why);
      }
    });

    test('$id boards are well-formed', () {
      final set = loadEvalSet(id);
      final ids = <String>{};
      for (final b in set.boards) {
        expect(ids.add(b.id), isTrue, reason: 'duplicate board id ${b.id}');
        expect(b.words.length, 25);
        expect(b.words.toSet().length, 25, reason: '${b.id} repeats a word');
        expect(b.kinds.length, 25);
        int count(String k) => b.kinds.where((x) => x == k).length;
        final starter = b.startingTeam == 'red' ? 'redAgent' : 'blueAgent';
        final other = b.startingTeam == 'red' ? 'blueAgent' : 'redAgent';
        expect(count(starter), 9, reason: '${b.id} starter agents');
        expect(count(other), 8, reason: '${b.id} second-team agents');
        expect(count('bystander'), 7);
        expect(count('assassin'), 1);
        // Round-trips into a playable engine state.
        expect(b.toState().cards.length, 25);
      }
    });
  }

  test('sets nest: small ⊂ medium ⊂ large, as a shared prefix', () {
    final small = loadEvalSet('small-v1').boards;
    final medium = loadEvalSet('medium-v1').boards;
    final large = loadEvalSet('large-v1').boards;
    String enc(List<EvalBoard> b) => jsonEncode([for (final x in b) x.toJson()]);
    expect(enc(medium.sublist(0, small.length)), enc(small));
    expect(enc(large.sublist(0, medium.length)), enc(medium));
  });

  test('small-v2 carries its screening record, and shares no board with v1', () {
    final pin = manifest['small-v2'] as Map<String, dynamic>;
    final screening = pin['screening'] as Map<String, dynamic>;
    expect(screening['harness'], 'arena-v2');
    expect(screening['prefix'], 'sb');
    final accepted = [
      for (final c in (screening['candidates'] as List).cast<Map>())
        if (c['accepted'] == true) c['id']
    ];
    final set = loadEvalSet('small-v2');
    expect([for (final b in set.boards) b.id], accepted);
    final v1Words = {for (final b in loadEvalSet('large-v1').boards) jsonEncode(b.words)};
    for (final b in set.boards) {
      expect(v1Words.contains(jsonEncode(b.words)), isFalse);
    }
  });

  test('small-v1 is the legacy eval/boards.json, re-labelled', () {
    // Continuity: sa-001…sa-010 are the boards every pre-arena report used.
    final legacy = decodeBoards(File('eval/boards.json').readAsStringSync());
    final small = loadEvalSet('small-v1').boards;
    expect(small.length, legacy.length);
    for (var i = 0; i < legacy.length; i++) {
      expect(small[i].words, legacy[i].words);
      expect(small[i].kinds, legacy[i].kinds);
      expect(small[i].startingTeam, legacy[i].startingTeam);
    }
  });
}
