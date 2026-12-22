// The rules a community (bring-your-own-credential) run must obey, tested
// directly against the planning core — no server, no network.

import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/byok.dart';
import '../eval/src/arena/teams.dart';
import '../eval/src/eval_config.dart';

// Most rules are tested without the reference opponent in the way.
const _policy = ByokPolicy(referenceTeam: null);
const _a = 'VALUE-FOR-DEEPSEEK';
const _b = 'VALUE-FOR-OPENAI';

ByokRequest _req({
  List<String> teams = const ['deepseek:model-x', 'openai:model-y'],
  String evalSet = 'small-v2',
  int boards = 2,
  Map<String, String> credentials = const {'deepseek': _a, 'openai': _b},
}) =>
    ByokRequest(
        teams: teams, evalSet: evalSet, boards: boards, credentials: credentials);

ByokPlan _plan(ByokRequest r, [ByokPolicy p = _policy]) =>
    planByokRun(r, p, boardsInSet: 10);

Matcher _rejects(String fragment) => throwsA(isA<ByokRejection>()
    .having((e) => e.message, 'message', contains(fragment)));

void main() {
  test('a valid request becomes a plan', () {
    final plan = _plan(_req());
    expect(plan.teams.length, 2);
    expect(plan.games, 1 /*pairing*/ * 2 /*boards*/ * 2 /*sides*/);
    expect(plan.teamsArgument, 'deepseek:model-x,openai:model-y');
  });

  group('rule 1+2: each credential goes to its own provider, and only there',
      () {
    test('the job environment holds exactly the providers in play', () {
      final env = _plan(_req()).jobEnvironment;
      expect(env, {'DEEPSEEK_API_KEY': _a, 'OPENAI_API_KEY': _b});
      // Nothing of the arena's own: no variable the caller did not supply.
      expect(env.containsKey('ANTHROPIC_API_KEY'), isFalse);
    });

    test('a credential for a provider no team uses is refused, not carried',
        () {
      expect(
          () => _plan(_req(credentials: {
                'deepseek': _a,
                'openai': _b,
                'mistral': 'VALUE-FOR-MISTRAL',
              })),
          _rejects('none of your teams uses it'));
    });

    test('a credential shaped like a piece of a game record is refused', () {
      // Credentials are scrubbed from run output wherever they occur; one that
      // could match record JSON would let a caller delete chosen results.
      for (final shaped in [
        '"outcome":"win","winner":"blue"',
        'has spaces in the middle',
        'short',
        '{"a":1,"b":2,"c":3,"d":4}',
        'x' * 513,
      ]) {
        expect(() => _plan(_req(credentials: {'deepseek': shaped, 'openai': _b})),
            _rejects('unexpected shape'), reason: shaped);
      }
    });

    test('a missing credential is refused', () {
      expect(() => _plan(_req(credentials: {'deepseek': _a})),
          _rejects('supply a credential for "openai"'));
      expect(() => _plan(_req(credentials: {'deepseek': _a, 'openai': '  '})),
          _rejects('"openai"'));
    });

    test('an unknown provider id is refused', () {
      expect(
          () => _plan(_req(
              credentials: {'deepseek': _a, 'openai': _b, 'evilcorp': 'x'})),
          _rejects('unknown provider'));
    });

    test('a mixed team needs both providers\' credentials', () {
      final plan = _plan(_req(
        teams: ['deepseek:m+openai:n', 'mistral:p'],
        credentials: {'deepseek': _a, 'openai': _b, 'mistral': 'VALUE-FOR-MISTRAL'},
      ));
      expect(plan.jobEnvironment.keys.toSet(),
          {'DEEPSEEK_API_KEY', 'OPENAI_API_KEY', 'MISTRAL_API_KEY'});
    });
  });

  group('rule 3: registry providers only — fixed hosts', () {
    for (final spec in [
      'haiku-medium', // a named config: would run on the ARENA's credential
      'local:some/model', // caller-chosen endpoint
      'bot:careful',
      'nosuchprovider:model',
      'openai:', // malformed
      'openai:m@ultra',
      'anthropic:claude-haiku-4-5@high', // Haiku has no effort setting
    ]) {
      test('"$spec" cannot play', () {
        expect(
            () => _plan(_req(
                teams: [spec, 'deepseek:model-x'],
                credentials: {'deepseek': _a})),
            throwsA(isA<ByokRejection>()));
      });
    }
  });

  group('spec smuggling (a review got all of these accepted)', () {
    // A model id was free-form, and the plan's --teams argument is re-split
    // on ',' and '+' by the runner: one validated team became several.
    for (final teams in [
      ['deepseek:foo,haiku-medium', 'openai:y'], // named config: OPERATOR's key
      ['deepseek:m,bot:careful', 'openai:y'],
      ['deepseek:m,local:evil/model', 'openai:y'], // caller-chosen endpoint
      ['anthropic:claude-opus-5,sonnet5-max', 'deepseek:m'],
      // 8 teams / 560 games under a plan that would have said 20:
      ['deepseek:a,deepseek:b,deepseek:c,deepseek:d,deepseek:e,deepseek:f,deepseek:g', 'openai:y'],
      ['deepseek:a b', 'openai:y'],
      ['deepseek:a\nb', 'openai:y'],
    ]) {
      test('${teams.first.replaceAll('\n', r'\n')} is refused', () {
        expect(
            () => _plan(_req(teams: teams, credentials: {
                  'deepseek': _a,
                  'openai': _b,
                  'anthropic': 'VALUE-FOR-ANTHROPIC',
                })),
            throwsA(isA<ByokRejection>()));
      });
    }

    test('what the runner will split is exactly what was validated', () {
      final plan = _plan(_req(
        teams: ['deepseek:m+openai:n', 'mistral:p'],
        credentials: {'deepseek': _a, 'openai': _b, 'mistral': 'VALUE-FOR-MISTRAL'},
      ));
      expect(plan.teamsArgument.split(','), hasLength(plan.teams.length));
      expect(plan.teamsArgument, isNot(contains(' ')));
    });
  });

  group('rule 4: credentials never leak', () {
    test('caller input is never echoed — it may be a misplaced secret', () {
      final attempts = [
        // key and value swapped in the form
        _req(credentials: {'PASTED-SECRET': 'deepseek', 'deepseek': _a, 'openai': _b}),
        // a secret pasted into the team box
        _req(teams: ['PASTED-SECRET', 'openai:y'], credentials: {'openai': _b}),
        _req(teams: ['openai:m@PASTED-SECRET', 'deepseek:x']),
        _req(teams: ['openai:PASTED-SECRET!', 'deepseek:x']),
      ];
      for (final r in attempts) {
        try {
          _plan(r);
          fail('expected a rejection');
        } on ByokRejection catch (e) {
          expect(e.message, isNot(contains('PASTED-SECRET')));
        }
      }
    });

    test('not through the description or toString', () {
      final plan = _plan(_req());
      for (final text in ['${plan.describe()}', '$plan']) {
        expect(text, isNot(contains(_a)));
        expect(text, isNot(contains(_b)));
      }
    });

    test('not through a rejection message', () {
      final attempts = [
        _req(credentials: {'deepseek': _a, 'openai': _b, 'mistral': 'SECRET-M'}),
        _req(credentials: {'deepseek': _a, 'openai': _b, 'evilcorp': 'SECRET-E'}),
        _req(teams: ['deepseek:x'], credentials: {'deepseek': _a}),
        _req(boards: 99),
      ];
      for (final r in attempts) {
        try {
          _plan(r);
          fail('expected a rejection');
        } on ByokRejection catch (e) {
          for (final secret in [_a, _b, 'SECRET-M', 'SECRET-E']) {
            expect(e.message, isNot(contains(secret)));
            expect('$e', isNot(contains(secret)));
          }
        }
      }
    });
  });

  group('opponents: each team plays each of them, and nobody else', () {
    ByokPlan versus(List<String> teams, List<String> opponents,
            {ByokPolicy policy = _policy, int boards = 10}) =>
        planByokRun(
            ByokRequest(
                teams: teams,
                opponents: opponents,
                evalSet: 'small-v2',
                boards: boards,
                credentials: {
                  'deepseek': _a,
                  'openai': _b,
                  if (policy.referenceTeam != null)
                    'anthropic': 'VALUE-FOR-ANTHROPIC',
                }),
            policy,
            boardsInSet: 10);

    test('games between two opponents are not played or counted', () {
      final plan = versus(['deepseek:x'], ['openai:a', 'openai:b']);
      expect(plan.games, 1 * 2 * 10 * 2); // a round robin would be 60
      expect(plan.teamsArgument, 'deepseek:x');
      expect(plan.versusArgument, 'openai:a,openai:b');
      expect(plan.describe()['teams'], hasLength(3));
    });

    test('the reference joins the opponents, unless it is already playing', () {
      final plan = versus(['deepseek:x'], ['openai:a'],
          policy: const ByokPolicy());
      expect(plan.versusArgument, 'openai:a,$kDefaultReferenceTeam');
      expect(plan.games, 40);
    });

    test('they obey every rule a team does', () {
      for (final bad in ['haiku-medium', 'local:x/y', 'bot:careful', 'openai:y,haiku-medium']) {
        expect(() => versus(['deepseek:x'], [bad, 'openai:a']),
            throwsA(isA<ByokRejection>()), reason: bad);
      }
      expect(() => versus(['deepseek:x'], ['deepseek:x', 'openai:a']),
          _rejects('more than once'));
      expect(() => versus([], ['openai:a', 'deepseek:x']), _rejects('at least two'));
      expect(() => versus(['deepseek:x', 'deepseek:y'], ['openai:a', 'openai:b']),
          _rejects('80 games'));
      expect(() => _plan(const ByokRequest(teams: ['deepseek:x'], opponents: ['openai:a'],
              evalSet: 'small-v2', boards: 1, credentials: {'deepseek': _a})),
          _rejects('"openai"'));
    });
  });

  group('rule 5: bounded', () {
    test('only the allowed eval set', () {
      expect(() => _plan(_req(evalSet: 'large-v1')), _rejects('small-v2'));
    });
    test('boards within the set', () {
      expect(() => _plan(_req(boards: 0)), _rejects('between 1 and 10'));
      expect(() => _plan(_req(boards: 11)), _rejects('between 1 and 10'));
    });
    test('at least two, at most maxTeams, no duplicates', () {
      expect(
          () => _plan(_req(teams: ['deepseek:x'], credentials: {'deepseek': _a})),
          _rejects('at least two'));
      expect(
          () => _plan(_req(
              teams: ['deepseek:a', 'deepseek:b', 'deepseek:c', 'deepseek:d', 'deepseek:e'],
              credentials: {'deepseek': _a})),
          _rejects('at most 4'));
      expect(
          () => _plan(_req(
              teams: ['deepseek:x', 'deepseek:x@tok64000'],
              credentials: {'deepseek': _a})),
          _rejects('more than once')); // 64000 is deepseek's default: same team
    });
    test('a cap on games', () {
      // 4 teams = 6 pairings x 10 boards x 2 = 120 > 60
      expect(
          () => _plan(_req(
              teams: ['deepseek:a', 'deepseek:b', 'deepseek:c', 'deepseek:d'],
              boards: 10,
              credentials: {'deepseek': _a})),
          _rejects('120 games'));
    });
  });

  group('selection bias: a required reference opponent', () {
    test('is on by default, and is the published Haiku team', () {
      expect(const ByokPolicy().referenceTeam, kDefaultReferenceTeam);
      final plan = planByokRun(
          _req(credentials: {
            'deepseek': _a,
            'openai': _b,
            'anthropic': 'VALUE-FOR-ANTHROPIC',
          }),
          const ByokPolicy(),
          boardsInSet: 10);
      expect(plan.teams.map((t) => t.id), contains(configFingerprint(configById('haiku55-medium')!)));
    });

    const withRef = ByokPolicy(referenceTeam: 'anthropic:claude-sonnet-5@low');

    test('is added automatically, and the CALLER pays for it', () {
      // Without an anthropic credential the run is refused — the arena's own
      // credential is never part of a community run.
      expect(() => _plan(_req(), withRef), _rejects('"anthropic"'));

      final plan = _plan(
          _req(credentials: {
            'deepseek': _a,
            'openai': _b,
            'anthropic': 'VALUE-FOR-ANTHROPIC',
          }),
          withRef);
      expect(plan.teams.length, 3);
      expect(plan.games, 3 * 2 * 2);
      expect(plan.jobEnvironment['ANTHROPIC_API_KEY'], 'VALUE-FOR-ANTHROPIC');
    });

    test('is matched by identity, not spelling', () {
      // "…@low" under a policy of "…@low@tok128000" is the SAME config. This
      // used to append the reference and then reject the caller for a
      // duplicate they did not create.
      const policy = ByokPolicy(
          referenceTeam: 'anthropic:claude-sonnet-5@low@tok128000');
      final plan = _plan(
          _req(
            teams: ['deepseek:model-x', 'anthropic:claude-sonnet-5@low'],
            credentials: {'deepseek': _a, 'anthropic': 'VALUE-FOR-ANTHROPIC'},
          ),
          policy);
      expect(plan.teams.length, 2);
    });

    test('does not count against the caller\'s team limit', () {
      final plan = _plan(
          _req(
            teams: ['deepseek:a', 'deepseek:b', 'deepseek:c', 'deepseek:d'],
            boards: 1,
            credentials: {'deepseek': _a, 'anthropic': 'VALUE-FOR-ANTHROPIC'},
          ),
          withRef);
      expect(plan.teams.length, 5);
    });

    test('a misconfigured reference blames the operator, not the caller', () {
      expect(() => _plan(_req(), const ByokPolicy(referenceTeam: 'opus5-high')),
          _rejects('misconfigured'));
    });

    test('is not duplicated when the caller already listed it', () {
      final plan = _plan(
          _req(
            teams: ['deepseek:model-x', 'anthropic:claude-sonnet-5@low'],
            credentials: {'deepseek': _a, 'anthropic': 'VALUE-FOR-ANTHROPIC'},
          ),
          withRef);
      expect(plan.teams.length, 2);
    });
  });

  group('rate limit', () {
    test('a rolling day per user, independent between users', () {
      var now = DateTime.utc(2026, 9, 21, 12);
      final limiter = RunRateLimiter(2, now: () => now);
      limiter.admit('alice');
      limiter.admit('alice');
      expect(() => limiter.admit('alice'), _rejects('Try again after'));
      limiter.admit('bob'); // unaffected

      now = now.add(const Duration(hours: 23, minutes: 59));
      expect(() => limiter.admit('alice'), throwsA(isA<ByokRejection>()));
      now = now.add(const Duration(minutes: 2));
      limiter.admit('alice'); // the oldest run has aged out
    });

    test('a refused attempt does not count against the user', () {
      var now = DateTime.utc(2026, 9, 21);
      final limiter = RunRateLimiter(1, now: () => now);
      limiter.admit('alice');
      for (var i = 0; i < 5; i++) {
        expect(() => limiter.admit('alice'), throwsA(isA<ByokRejection>()));
      }
      now = now.add(const Duration(hours: 24, minutes: 1));
      limiter.admit('alice');
    });
  });
}
