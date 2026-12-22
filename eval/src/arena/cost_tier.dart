// Discounted processing tiers: slower answers for a lower price.
//
// A tier changes what a call COSTS and how long it takes. It does not change
// the prompt, the model or its settings, so it is not part of the harness
// fingerprint or of a team's identity, and games played on any tier are rated
// together. It is chosen per run (`arena_run --tier …`). The default, `auto`,
// picks by the size of the run (autoTier): standard for a smoke test, where an
// answer now matters more than the price, and flex once a run plans
// kAutoTierMinGames games or more.
//
// What each provider offers (checked against their docs on 2026-12-11):
//
//   --tier     OpenAI (Responses API)              Google Gemini       Anthropic
//   standard   standard                            standard            standard
//   flex       service_tier: flex, 50% off         service_tier: flex, none
//                                                  50% off
//   2h         background, 2h window, 30% off      flex                none
//   8h         background, 8h window, 40% off      flex                none
//
// Anthropic has no discounted tier for one-at-a-time calls; its saving is the
// prompt cache, which is always on. Batch APIs (50% off everywhere) are no use
// here: a game's calls each depend on the one before.
//
// A discounted call that the provider cannot serve — no capacity, a model the
// tier does not cover, a window that runs out — is sent again at the standard
// tier (TierFallbackProvider), so choosing a tier can make a run slower but
// cannot void a game. Each recorded call says which tier served it.

import 'package:secret_agent_arena/ai/provider.dart';

enum CostTier {
  standard('standard'),
  flex('flex'),
  window2h('2h'),
  window8h('8h');

  /// The name on the command line, and in run.json.
  final String label;
  const CostTier(this.label);

  /// True for the tiers that queue a call and collect the answer later.
  bool get isWindow => this == window2h || this == window8h;

  static CostTier? parse(String? label) {
    for (final t in values) {
      if (t.label == label) return t;
    }
    return null;
  }
}

/// The `--tier` value that picks the tier from the size of the run.
const String kAutoTierLabel = 'auto';

/// The fewest planned games for which `auto` picks a discounted tier. A smoke
/// test (one board, two to four teams: 2 to 12 games) stays at standard; a
/// set-sized run (10 boards and up) is discounted.
const int kAutoTierMinGames = 20;

/// The tier `auto` picks for a run of [plannedGames] games. Flex, not a
/// completion window: flex answers in seconds, while a window may hold each
/// of a game's one-after-another calls for up to its full length.
CostTier autoTier(int plannedGames) =>
    plannedGames >= kAutoTierMinGames ? CostTier.flex : CostTier.standard;

/// Plays a call on a discounted tier, and on the standard tier when the
/// discounted one cannot serve it.
class TierFallbackProvider implements LlmProvider {
  final LlmProvider discounted;
  final LlmProvider standard;

  /// For the log line when a call falls back.
  final String configId;
  final void Function(String line) log;

  /// Set when the provider refused a request that the standard tier then
  /// served (a model the tier does not cover). That will not change during a
  /// run, so every later call goes straight to standard.
  bool tierDropped = false;

  /// After [maxConsecutiveFallbacks] calls in a row fall back, the tier is
  /// paused for [pauseFor]: calls go straight to standard, then the tier is
  /// tried again. "No capacity" comes in bursts (a full flex set saw Gemini
  /// shed load for half an hour, then serve again), so giving up for the rest
  /// of the run threw away the discount; not pausing at all would cost every
  /// call its full wait while the burst lasts.
  static const int maxConsecutiveFallbacks = 3;
  final Duration pauseFor;
  int _consecutive = 0;
  DateTime? _pausedUntil;

  /// For tests.
  final DateTime Function() now;

  /// How many times the tier was paused.
  int pauses = 0;

  /// Calls that the discounted tier could not serve, sent again at standard.
  int fallbacks = 0;

  /// Calls by the tier the harness sent them on in the end: [CostTier]'s
  /// label for the discounted tier, or `standard` (a fallback, or a call made
  /// while the tier was paused or dropped). This does not depend on the
  /// provider reporting a tier, which Gemini does not.
  final Map<String, int> sentAt = {};

  /// Calls by the tier that served them, as the provider reported it
  /// (`unreported` when it did not say). This is the check that a discount
  /// was really applied: a provider that accepts a tier it then ignores shows
  /// up here as `default`, with no fallback to count.
  final Map<String, int> servedBy = {};

  /// The discounted tier's label, for [sentAt].
  final String tierLabel;

  LlmResponse _count(LlmResponse r, String sent) {
    final tier = r.serviceTier ?? 'unreported';
    servedBy[tier] = (servedBy[tier] ?? 0) + 1;
    sentAt[sent] = (sentAt[sent] ?? 0) + 1;
    return r.sentOn(sent);
  }

  Map<String, dynamic> toJson() => {
        'fallbacks': fallbacks,
        'pauses': pauses,
        'tierDropped': tierDropped,
        'sentAt': sentAt,
        'servedBy': servedBy,
      };

  TierFallbackProvider({
    required this.discounted,
    required this.standard,
    required this.configId,
    required this.log,
    this.tierLabel = 'discounted',
    this.pauseFor = const Duration(minutes: 10),
    DateTime Function()? now,
  }) : now = now ?? DateTime.now;

  @override
  String get displayName => standard.displayName;

  /// True while calls should skip the discounted tier.
  bool get _skipping {
    if (tierDropped) return true;
    final until = _pausedUntil;
    if (until == null) return false;
    if (now().isBefore(until)) return true;
    _pausedUntil = null;
    log('[$configId] trying the discounted tier again after a '
        '${pauseFor.inMinutes}-minute pause');
    return false;
  }

  @override
  Future<LlmResponse> complete(
    List<ChatMessage> messages, {
    double? temperature,
    int? maxTokens,
    Map<String, dynamic>? jsonSchema,
    String schemaName = 'response',
  }) async {
    Future<LlmResponse> on(LlmProvider p) => p.complete(messages,
        temperature: temperature,
        maxTokens: maxTokens,
        jsonSchema: jsonSchema,
        schemaName: schemaName);
    if (_skipping) return _count(await on(standard), 'standard');
    final LlmException failure;
    try {
      final reply = await on(discounted);
      _consecutive = 0;
      return _count(reply, tierLabel);
    } on LlmException catch (e) {
      // The model's own failure would be the same on any tier, and a key the
      // provider refuses is refused on any tier.
      final status = e.statusCode;
      if (e.modelFault != null || status == 401 || status == 403) rethrow;
      failure = e;
    }
    fallbacks++;
    _consecutive++;
    final status = failure.statusCode;
    final text = failure.message.replaceAll(RegExp(r'\s+'), ' ');
    log('[$configId] discounted tier could not serve a call '
        '(status ${status ?? 'none'}): '
        '${text.length > 200 ? text.substring(0, 200) : text} — '
        'sent again at the standard tier');
    // If this throws too, the fault was the request's, not the tier's.
    final reply = await on(standard);
    final refused =
        status != null && status >= 400 && status < 500 && status != 408 && status != 429;
    if (refused && !tierDropped) {
      tierDropped = true;
      log('[$configId] giving up on the discounted tier for this run: '
          'the provider refused it');
    } else if (!refused &&
        _consecutive >= maxConsecutiveFallbacks &&
        _pausedUntil == null &&
        !tierDropped) {
      _consecutive = 0;
      pauses++;
      _pausedUntil = now().add(pauseFor);
      log('[$configId] pausing the discounted tier for '
          '${pauseFor.inMinutes} minutes: '
          '$maxConsecutiveFallbacks calls in a row fell back');
    }
    return _count(reply, 'standard');
  }
}
