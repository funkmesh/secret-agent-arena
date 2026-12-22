// Runs taken back out of the results.
//
// Withdrawing deletes nothing. The run's records stay in storage and its id
// goes on this list, which every site build reads: the run's games then leave
// the leaderboards, insights, spend and game lists. Taking the id off the list
// puts everything back exactly as it was.
//
// The list is public (data/withdrawn.json), reasons included.

import 'record_validation.dart';

const String kWithdrawnSchema = 'saa.withdrawn.v1';
const int _maxReason = 300;

class WithdrawnRuns {
  /// Run id -> when and why.
  final Map<String, ({String at, String reason})> runs;
  const WithdrawnRuns(this.runs);

  /// Throws [FormatException] rather than build a site that ignored the list.
  factory WithdrawnRuns.fromJson(Object? json) {
    if (json is! Map || json['schema'] != kWithdrawnSchema || json['runs'] is! Map) {
      throw const FormatException('not a $kWithdrawnSchema file');
    }
    final runs = <String, ({String at, String reason})>{};
    for (final e in (json['runs'] as Map).entries) {
      if (e.value case {'at': String at, 'reason': String reason}) {
        runs['${e.key}'] = (at: at, reason: reason);
      } else {
        throw FormatException('bad entry for ${e.key}');
      }
    }
    return WithdrawnRuns(runs);
  }

  Map<String, dynamic> toJson() => {
        'schema': kWithdrawnSchema,
        'runs': {
          for (final e in runs.entries)
            e.key: {'at': e.value.at, 'reason': e.value.reason},
        },
      };

  /// Withdraws [withdraw] and puts back [restore]. Throws [FormatException]
  /// for an unusable id, one in both lists, or a restore of a run that is not
  /// withdrawn: each is a typing mistake, and must not pass as done.
  WithdrawnRuns edited({
    Iterable<String> withdraw = const [],
    Iterable<String> restore = const [],
    String reason = '',
    required DateTime now,
  }) {
    final next = {...runs};
    for (final id in restore) {
      if (withdraw.contains(id)) throw FormatException('$id is in both lists');
      if (next.remove(id) == null) throw FormatException('$id is not withdrawn');
    }
    final why = reason.trim();
    if (why.length > _maxReason) {
      throw const FormatException('the reason is over $_maxReason characters');
    }
    for (final id in withdraw) {
      if (!kSafeId.hasMatch(id)) throw FormatException('"$id" is not a run id');
      next.putIfAbsent(id, () => (at: now.toUtc().toIso8601String(), reason: why));
    }
    return WithdrawnRuns(next);
  }
}
