// Who asked for a run, and taking runs back out: the parts a public record or
// a typing mistake could get wrong.

import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/run_origin.dart';
import '../eval/src/arena/withdrawn.dart';

void main() {
  test('an origin is a request with its author, or a run on own keys', () {
    expect(RunOrigin.parse('own-keys').toJson(), {'kind': 'own-keys'});
    expect(RunOrigin.parse('own-keys:91').toJson(), {'kind': 'own-keys', 'issue': 91});
    expect(() => RunOrigin.parse('own-keys:x'), throwsFormatException);
    expect(RunOrigin.problem({'kind': 'own-keys', 'issue': 0}), isNotNull);
    expect(RunOrigin.problem({'kind': 'own-keys', 'issue': 1, 'by': 'a'}), isNotNull);
    expect(RunOrigin.parse('request:77:some-one').toJson(),
        {'kind': 'request', 'issue': 77, 'by': 'some-one'});
    for (final bad in ['', 'me', 'request:77', 'request:x:a', 'request:0:a',
        'request:1:a@b.example', 'request:1:a:b']) {
      expect(() => RunOrigin.parse(bad), throwsFormatException, reason: bad);
    }
  });

  test('a record cannot smuggle anything else into its origin', () {
    expect(RunOrigin.problem({'kind': 'own-keys'}), isNull);
    // An email address must never reach a public record.
    expect(RunOrigin.problem({'kind': 'own-keys', 'email': 'a@b.example'}), isNotNull);
    expect(RunOrigin.problem({'kind': 'request', 'issue': 1, 'by': 'a', 'x': 1}), isNotNull);
    expect(RunOrigin.problem({'kind': 'other'}), isNotNull);
    expect(RunOrigin.problem(null), isNotNull);
  });

  test('withdrawing keeps the first date and reason; restoring undoes it', () {
    final day1 = DateTime.utc(2026, 12, 1), day2 = DateTime.utc(2026, 12, 2);
    final one = const WithdrawnRuns({}).edited(withdraw: ['a'], reason: ' why ', now: day1);
    final two = WithdrawnRuns.fromJson(one.toJson())
        .edited(withdraw: ['a', 'b'], reason: 'later', now: day2);
    expect(two.runs['a']!.reason, 'why');
    expect(two.runs['a']!.at, startsWith('2026-12-01'));
    expect(two.runs['b']!.reason, 'later');
    expect(two.edited(restore: ['a', 'b'], now: day2).runs, isEmpty);
    expect(() => two.edited(restore: ['c'], now: day2), throwsFormatException);
    expect(() => two.edited(withdraw: ['../x'], now: day2), throwsFormatException);
    expect(() => two.edited(withdraw: ['a'], restore: ['a'], now: day2), throwsFormatException);
  });

  test('an unreadable list is an error, never an empty one', () {
    for (final bad in [null, {}, {'schema': 'saa.withdrawn.v1'},
        {'schema': 'saa.withdrawn.v1', 'runs': {'a': 'x'}}]) {
      expect(() => WithdrawnRuns.fromJson(bad), throwsFormatException);
    }
  });
}
