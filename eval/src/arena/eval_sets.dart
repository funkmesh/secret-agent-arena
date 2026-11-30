// Secret Agent Arena eval sets: frozen, versioned board collections.
//
// A rating only means something relative to the boards it was earned on, so
// every leaderboard is scoped to one eval set, and a set NEVER changes after it
// ships. Want different boards? Add `small-v2` next to `small-v1`; the old
// leaderboard stays valid and comparable forever.
//
// The three v1 sets are NESTED — small ⊂ medium ⊂ large — so a game played on
// a shared board counts toward every set that contains it. A team that has run
// the large set is automatically rated on small and medium too, and a quick
// small run is a down payment on the bigger ones.
//
// Freezing is enforced, not just promised: eval/sets/MANIFEST.json pins a
// SHA-256 of each set's canonical board content, and test/arena_sets_test.dart
// fails if a committed set drifts from its pin.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../boards.dart';

const String kEvalSetSchema = 'saa.evalset.v1';
const String kEvalSetsDir = 'eval/sets';

class EvalSet {
  /// Stable id, e.g. `small-v1`. Appears in every game record and leaderboard.
  final String id;
  final String title;
  final String description;
  final List<EvalBoard> boards;

  const EvalSet({
    required this.id,
    required this.title,
    required this.description,
    required this.boards,
  });

  factory EvalSet.fromJson(Map<String, dynamic> json) {
    if (json['schema'] != kEvalSetSchema) {
      throw FormatException(
          'Not an eval set (schema "${json['schema']}", want $kEvalSetSchema)');
    }
    return EvalSet(
      id: json['id'] as String,
      title: json['title'] as String,
      description: json['description'] as String,
      boards: [
        for (final b in json['boards'] as List)
          EvalBoard.fromJson(b as Map<String, dynamic>)
      ],
    );
  }

  Map<String, dynamic> toJson() => {
        'schema': kEvalSetSchema,
        'id': id,
        'title': title,
        'description': description,
        'boardCount': boards.length,
        'boards': [for (final b in boards) b.toJson()],
      };

  /// SHA-256 over the canonical board content (ids, words, keys, starters —
  /// NOT the title/description, which may be reworded without changing what
  /// is being measured).
  String get contentHash => sha256
      .convert(utf8.encode(jsonEncode([for (final b in boards) b.toJson()])))
      .toString();
}

/// Loads a set by id (`small-v1`) from [dir], or from an explicit .json path.
EvalSet loadEvalSet(String idOrPath, {String dir = kEvalSetsDir}) {
  final path = idOrPath.endsWith('.json') ? idOrPath : '$dir/$idOrPath.json';
  final file = File(path);
  if (!file.existsSync()) {
    throw FileSystemException('Eval set not found', path);
  }
  return EvalSet.fromJson(
      jsonDecode(file.readAsStringSync()) as Map<String, dynamic>);
}

/// Ids of every set committed under [dir], smallest first.
List<String> listEvalSetIds({String dir = kEvalSetsDir}) {
  final d = Directory(dir);
  if (!d.existsSync()) return const [];
  final sets = [
    for (final f in d.listSync().whereType<File>())
      if (f.path.endsWith('.json') && !f.path.endsWith('MANIFEST.json'))
        EvalSet.fromJson(
            jsonDecode(f.readAsStringSync()) as Map<String, dynamic>)
  ]..sort((a, b) {
      final c = a.boards.length.compareTo(b.boards.length);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
  return [for (final s in sets) s.id];
}

/// The pinned hashes: `{ "<set id>": {"boards": N, "sha256": "..."} }`.
Map<String, dynamic> loadManifest({String dir = kEvalSetsDir}) =>
    jsonDecode(File('$dir/MANIFEST.json').readAsStringSync())
        as Map<String, dynamic>;
