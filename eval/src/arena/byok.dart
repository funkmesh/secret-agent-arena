// Bring-your-own-key runs: validating a stranger's request and planning it.
//
// This is the security core of the feature, kept free of HTTP, cloud SDKs and
// I/O so that every rule can be tested directly. A server wraps it; it does not
// get to relax it.
//
// THE RULES
//
//  1. Strangers' games run on strangers' credentials — never the arena's. The
//     plan's environment holds ONLY what the caller supplied, and the job must
//     be started with exactly that environment, inheriting nothing.
//  2. A credential goes to its own provider and nowhere else. Credentials are
//     keyed by provider id; a credential for a provider no team uses is
//     rejected outright rather than carried along.
//  3. Only registry providers can play. A registry config talks to a FIXED
//     host (providers.dart), so a caller cannot route a model through a proxy
//     that leaks the spymaster's view of the hidden key to the operative.
//     This also keeps SELF-HOSTED teams (a `local:` model with a declared
//     build) out of community runs: for now only the operator submits those,
//     through their own arena_run. The server's publish gate checks it again.
//  4. Credentials never appear in anything that is stored, logged or shown:
//     [ByokPlan.describe] is the only thing meant for those, and it has none.
//  5. Runs are bounded — a fixed eval set, a cap on teams and games — and each
//     signed-in user is rate limited.
//
// SELECTION BIAS. A caller chooses the opponents, so a rating could be farmed
// by only ever playing the weakest team. [ByokPolicy.referenceTeam], when set,
// forces every run to include a fixed opponent — added automatically if the
// caller left it out. The CALLER pays for that side too (see rule 1), so
// turning it on costs the operator nothing; it only asks more of callers.

import 'providers.dart';
import 'teams.dart';

/// What a provider credential may look like. Deliberately excludes quotes,
/// braces, commas, colons and spaces — see its use in [planByokRun].
final RegExp kCredentialShape = RegExp(r'^[A-Za-z0-9._~+/=-]{16,512}$');

/// The opponent every community run must include. Haiku 5.5 at medium: under a
/// cent a game, so it costs callers the least, and the team most others on the
/// v2 board have met (the same config as `haiku55-medium`), so it anchors a
/// newcomer from its first run. On v1 it was Haiku 4.5 (2026-09-21).
const String kDefaultReferenceTeam = 'anthropic:claude-haiku-5-5@medium';

class ByokPolicy {
  /// Eval sets a community run may use.
  final Set<String> allowedEvalSets;
  final int maxTeams;

  /// Hard cap on games in one run (pairings x boards x 2 orientations).
  final int maxGames;

  /// Runs one signed-in user may start per rolling day.
  final int runsPerUserPerDay;

  /// A team spec every run must include, or null. See SELECTION BIAS above.
  final String? referenceTeam;

  /// The highest cost cap a caller may set, in dollars at list price.
  final double maxCostUsd;

  const ByokPolicy({
    this.allowedEvalSets = const {'small-v2'},
    this.maxTeams = 4,
    this.maxGames = 60,
    this.runsPerUserPerDay = 3,
    this.referenceTeam = kDefaultReferenceTeam,
    this.maxCostUsd = 250,
  });
}

/// What a caller submits. [credentials] maps a registry provider id to the
/// caller's credential for that provider.
class ByokRequest {
  final List<String> teams;

  /// When given, each of [teams] plays each of these and nobody else, so the
  /// caller does not pay for games between two teams that are already rated.
  /// When empty, [teams] play a round robin.
  final List<String> opponents;
  final String evalSet;
  final int boards;
  final Map<String, String> credentials;

  /// The most the caller agreed to pay, in dollars at list price. The page
  /// sets it above the expected cost; the server insists on one.
  final double? maxCost;
  const ByokRequest({
    required this.teams,
    this.opponents = const [],
    required this.evalSet,
    required this.boards,
    required this.credentials,
    this.maxCost,
  });
}

/// A request that must not run. [message] is safe to show the caller: it never
/// echoes a credential.
class ByokRejection implements Exception {
  final String message;
  const ByokRejection(this.message);
  @override
  String toString() => 'ByokRejection: $message';
}

class ByokPlan {
  final List<ArenaTeam> teams;

  /// Empty for a round robin. See [ByokRequest.opponents].
  final List<ArenaTeam> opponents;
  final String evalSet;
  final int boards;
  final int games;

  /// Passed to arena_run as `--max-cost`. See cost_cap.dart.
  final double? maxCost;

  /// The COMPLETE environment for the job: credential variable -> value, for
  /// the providers this run uses and nothing else. Never log or store it.
  final Map<String, String> jobEnvironment;

  const ByokPlan._({
    required this.teams,
    required this.opponents,
    required this.evalSet,
    required this.boards,
    required this.games,
    required this.maxCost,
    required this.jobEnvironment,
  });

  /// The `--teams` argument for arena_run.
  String get teamsArgument => _argument(teams);

  /// The `--versus` argument for arena_run; empty for a round robin.
  String get versusArgument => _argument(opponents);

  static String _argument(List<ArenaTeam> teams) => teams
      .map((t) => t.homogeneous
          ? t.spymaster.id
          : '${t.spymaster.id}+${t.operative.id}')
      .join(',');

  /// Everything about the plan that is safe to store, log or show.
  /// The caller's keys, by provider id: one for every provider in play.
  Map<String, String> get credentials => {
        for (final p in kProviders) p.id: ?jobEnvironment[p.keyEnv],
      };

  Map<String, dynamic> describe() => {
        'evalSet': evalSet,
        'boards': boards,
        'games': games,
        'maxCost': ?maxCost,
        'teams': [for (final t in [...teams, ...opponents]) t.label],
        'providers': jobEnvironment.keys.length,
      };

  @override
  String toString() => 'ByokPlan(${describe()})';
}

/// Validates [request] against [policy] and returns a plan, or throws
/// [ByokRejection]. [boardsInSet] is the size of the requested eval set.
ByokPlan planByokRun(ByokRequest request, ByokPolicy policy,
    {required int boardsInSet}) {
  if (!policy.allowedEvalSets.contains(request.evalSet)) {
    throw ByokRejection('Community runs may use: '
        '${policy.allowedEvalSets.join(', ')}.');
  }
  if (request.boards < 1 || request.boards > boardsInSet) {
    throw ByokRejection('Choose between 1 and $boardsInSet boards.');
  }

  final maxCost = request.maxCost;
  if (maxCost != null &&
      !(maxCost.isFinite && maxCost > 0 && maxCost <= policy.maxCostUsd)) {
    throw ByokRejection('The cost cap must be above \$0 and at most '
        '\$${policy.maxCostUsd.toStringAsFixed(0)}.');
  }

  // Rule 3: registry configs only. registryConfig returns null for anything
  // else (named configs, local:, bots), and throws on a malformed spec.
  //
  // Messages below never echo what the caller typed: a credential pasted into
  // the wrong box must not come back in an error, a log line or a page.
  List<ArenaTeam> parse(List<String> specs, String what) {
    final parsed = <ArenaTeam>[];
    for (final spec in specs.map((t) => t.trim()).where((t) => t.isNotEmpty)) {
      try {
        parsed.add(parseTeam(spec, registryConfig));
      } on FormatException catch (e) {
        final detail = e.message.startsWith('Unknown config') ||
                e.message.startsWith('Bad team')
            ? 'not a registry team'
            : e.message;
        throw ByokRejection('$what ${parsed.length + 1}: $detail. Use '
            'PROVIDER:MODEL[@effort][@tokN] with a provider from the registry.');
      }
    }
    return parsed;
  }

  final teams = parse(request.teams, 'Team');
  final opponents = parse(request.opponents, 'Opponent');
  final versus = opponents.isNotEmpty;
  final listed = [...teams, ...opponents];
  if (listed.map((t) => t.id).toSet().length != listed.length) {
    throw const ByokRejection('The same team is listed more than once.');
  }
  if (teams.length > policy.maxTeams || opponents.length > policy.maxTeams) {
    throw ByokRejection('A run may have at most ${policy.maxTeams} teams.');
  }

  // The reference opponent is matched by IDENTITY, not spelling: a caller who
  // lists it as "…@high" when the policy says "…" (the same config) has
  // already included it. It does not count against maxTeams; the games cap
  // below still covers everything.
  if (policy.referenceTeam != null) {
    final ArenaTeam reference;
    try {
      reference = parseTeam(policy.referenceTeam!.trim(), registryConfig);
    } on FormatException {
      // The operator's mistake, not the caller's — say so.
      throw const ByokRejection('Community runs are unavailable: this arena\'s '
          'reference opponent is misconfigured.');
    }
    if (!listed.any((t) => t.id == reference.id)) {
      (versus ? opponents : teams).add(reference);
    }
  }
  if (versus ? teams.isEmpty : teams.length < 2) {
    throw const ByokRejection('A run needs at least two teams.');
  }

  // Every board in both orientations (see schedule.dart).
  final pairings = versus
      ? teams.length * opponents.length
      : teams.length * (teams.length - 1) ~/ 2;
  final total = pairings * request.boards * 2;
  if (total > policy.maxGames) {
    throw ByokRejection('That is $total games; the limit is '
        '${policy.maxGames}. Use fewer teams or boards.');
  }

  // Rules 1 and 2.
  final needed = <String>{
    for (final t in [...teams, ...opponents])
      for (final c in [t.spymaster, t.operative]) c.providerId!
  };
  // Every side is paid for by the caller — the reference opponent included.
  // Credentials are one variable per provider, so if the caller's team and the
  // reference team shared a provider there would be no way to tell whose
  // credential is whose; making the caller cover both keeps rule 1 absolute:
  // the arena's own credentials are never part of a community run.
  final callerNeeds = needed;

  final supplied = {
    for (final e in request.credentials.entries)
      if (e.value.trim().isNotEmpty) e.key: e.value.trim()
  };
  for (final id in supplied.keys) {
    if (providerById(id) == null) {
      // Not echoed: a key and its value are easily swapped in a form.
      throw ByokRejection('A credential was supplied for an unknown provider. '
          'Known providers: ${kProviders.map((p) => p.id).join(', ')}.');
    }
    if (!callerNeeds.contains(id)) {
      throw ByokRejection('A credential was supplied for "$id", but none of '
          'your teams uses it. Remove it.');
    }
    // A credential is later removed from the run's output wherever it occurs.
    // Left free-form, a caller could supply a "credential" that IS a piece of
    // a game record — say, the JSON of their own team losing — and have the
    // scrubber corrupt exactly those records out of the published results.
    if (!kCredentialShape.hasMatch(supplied[id]!)) {
      throw const ByokRejection('A credential has an unexpected shape: expected '
          '16–512 characters from letters, digits and . _ ~ + / = -');
    }
  }
  for (final id in callerNeeds) {
    if (!supplied.containsKey(id)) {
      throw ByokRejection(
          'Your teams use ${providerById(id)!.name}; supply a credential for '
          '"$id".');
    }
  }

  final plan = ByokPlan._(
    teams: teams,
    opponents: opponents,
    evalSet: request.evalSet,
    boards: request.boards,
    games: total,
    maxCost: request.maxCost,
    jobEnvironment: {
      for (final id in needed)
        if (supplied.containsKey(id)) providerById(id)!.keyEnv: supplied[id]!,
    },
  );

  // DEFENCE IN DEPTH against spec smuggling. The runner receives
  // [ByokPlan.teamsArgument] and [ByokPlan.versusArgument] and splits them on
  // ',' and '+'. Do the same here
  // and insist it yields exactly the teams that were validated — so no future
  // change to spec syntax can make the runner see more than the planner did.
  final reparsed = [
    for (final argument in [plan.teamsArgument, plan.versusArgument])
      if (argument.isNotEmpty)
        for (final part in argument.split(','))
          parseTeam(part, registryConfig).id
  ];
  final validated = [for (final t in [...teams, ...opponents]) t.id];
  if (reparsed.length != validated.length ||
      !List.generate(reparsed.length, (i) => reparsed[i] == validated[i])
          .every((same) => same)) {
    throw const ByokRejection('This request could not be planned safely.');
  }
  return plan;
}

/// Who is asking. [subject] never changes; [login] is their GitHub username,
/// which they can change.
class VerifiedUser {
  final String subject;
  final String login;
  const VerifiedUser({required this.subject, required this.login});
}

/// Turns what the site got back from a sign-in into a user, or throws
/// [ByokRejection]. The GitHub one is in github_sign_in.dart.
abstract class SignIn {
  Future<VerifiedUser> verify({required String code, required String verifier});
}

/// Rolling 24-hour limit per user. In-memory: fine for a single small server,
/// and it fails safe (a restart forgets counts, it never grants extra trust).
class RunRateLimiter {
  final int perDay;
  final DateTime Function() _now;
  final Map<String, List<DateTime>> _starts = {};
  RunRateLimiter(this.perDay, {DateTime Function()? now})
      : _now = now ?? DateTime.now;

  /// Records a run for [subject], or throws if they are over the limit.
  void admit(String subject) {
    final now = _now();
    final recent = (_starts[subject] ?? [])
        .where((t) => now.difference(t) < const Duration(hours: 24))
        .toList();
    if (recent.length >= perDay) {
      final next = recent.first.add(const Duration(hours: 24));
      throw ByokRejection('You have started $perDay runs in the last 24 '
          'hours. Try again after ${next.toUtc().toIso8601String()}.');
    }
    _starts[subject] = [...recent, now];
  }

  /// Takes back the last run admitted for [subject]: it never started.
  void forgive(String subject) {
    final starts = _starts[subject];
    if (starts != null && starts.isNotEmpty) starts.removeLast();
  }
}
