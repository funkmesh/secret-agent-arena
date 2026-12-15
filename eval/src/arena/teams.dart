// Team identity for the arena.
//
// A team is (spymaster config, operative config). A config's arena id is a
// FINGERPRINT of everything that changes how the model behaves — not the
// hand-written label ("opus5-high") the eval CLI uses. Two people who run the
// same provider, model and settings must land on the same leaderboard row, and
// someone who changes the token budget must not.

import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../eval_config.dart';
import 'providers.dart';

/// Scripted test players (see bots.dart) — not models.
bool _isBot(EvalConfig c) => c.model.startsWith('bot:');

/// What a config contributes to its identity. Anything that alters behaviour
/// belongs here; anything that does not (label, pricing, where a local server
/// happens to listen) must stay out.
///
/// A field only counts when it actually reaches the wire for this kind of
/// config — otherwise it is recorded as null. (`effort` is Anthropic's
/// output_config.effort; `reasoningEffort` is the OpenAI-style field;
/// `budgetTokens` is only sent with `enabled` thinking.) Without this, a stray
/// value that changes nothing about the request would still split one team
/// into two leaderboard rows.
Map<String, dynamic> configIdentity(EvalConfig c) {
  final anthropic = !_isBot(c) && c.kind == ProviderKind.anthropic;
  final openai = !_isBot(c) && c.kind == ProviderKind.openaiCompatible;
  return {
    // A registry provider id when there is one; otherwise exactly what was
    // hashed before the registry existed, so no published fingerprint moves.
    'provider': c.providerId ?? (_isBot(c) ? 'bot' : c.kind.name),
    'model': c.model,
    'effort': anthropic ? c.effortParam : null,
    'thinking': c.thinking.name,
    'budgetTokens': c.thinking == ThinkingMode.enabled ? c.budgetTokens : null,
    'reasoningEffort': openai ? c.reasoningEffort : null,
    'maxTokens': c.maxTokens,
    // Only present for a self-hosted config, so every fingerprint published
    // before self-hosted builds existed is unchanged.
    if (c.selfHostedBuild != null) 'build': c.selfHostedBuild!.identity(),
    // Only present for an aggregator config pinned to one upstream host, so
    // no fingerprint published before pinning existed moves.
    if (c.upstream != null) 'upstream': c.upstream,
  };
}

/// 12 hex chars of SHA-256 over the canonical identity. Keys are emitted in a
/// fixed order by [configIdentity], so the encoding is stable.
String configFingerprint(EvalConfig c) => sha256
    .convert(utf8.encode(jsonEncode(configIdentity(c))))
    .toString()
    .substring(0, 12);

/// How much of a model's reasoning the provider hands back — so a trace viewer
/// can label what it is showing honestly.
///
///  * `full`       the model's own reasoning text (open-weight / local models,
///                 and hosted APIs that return it)
///  * `summarized` a provider-written summary, not the raw reasoning
///  * `none`       nothing is returned
String thinkingFidelity(EvalConfig c) {
  if (_isBot(c)) return 'none';
  final registered = c.providerId == null ? null : providerById(c.providerId!);
  if (registered != null && registered.id != kAnthropicProviderId) {
    return registered.thinkingFidelity;
  }
  if (c.kind == ProviderKind.openaiCompatible) return 'full';
  // Anthropic never returns the raw chain of thought, on any model: what comes
  // back is a summary (the eval provider asks for `display: "summarized"`).
  return c.thinking == ThinkingMode.none ? 'none' : 'summarized';
}

/// Public description of a config, stored once per run/record so a
/// fingerprint can always be turned back into something readable.
Map<String, dynamic> describeConfig(EvalConfig c) => {
      'id': configFingerprint(c),
      'label': c.label,
      'alias': c.id,
      ...configIdentity(c),
      'thinkingFidelity': thinkingFidelity(c),
      'ranked': isRanked(c),
      if (c.selfHostedBuild != null) ...{
        'selfHosted': true,
        'build': c.selfHostedBuild!.toJson(),
      },
      if (c.providerId != null)
        'verifiedProvider': providerById(c.providerId!)?.verified ?? false,
    };

/// Whether a config may appear on a public leaderboard.
///
/// A spymaster's prompt holds the whole hidden key, and an endpoint the caller
/// chose (`local:`, a proxy) could leak it to the operative. So a config is
/// ranked only when it is one of:
///
///  * bound to a FIXED, known host from the provider registry — safe even for
///    games someone else asks the arena to play (bring-your-own-key);
///  * SELF-HOSTED: a `local:` config whose exact build the operator declared
///    in a manifest (self_hosted_build.dart). The endpoint is still the
///    operator's own, so this rests on trusting the operator — the same trust
///    every published record already rests on, since only the operator's runs
///    reach the public store. Such teams carry a "self-hosted" badge. For
///    now ONLY the operator can submit them: bring-your-own-key refuses every
///    `local:` team, and its publish gate refuses a run that holds one.
///
/// A bare `local:` config with no declared build can play but is never ranked:
/// its model id alone does not say what was loaded. Bots are test fixtures.
bool isRanked(EvalConfig c) {
  if (_isBot(c)) return false;
  if (c.selfHostedBuild != null) return true;
  if (c.providerId != null) return providerById(c.providerId!) != null;
  // Legacy named Claude configs: EvalAnthropicProvider's host is fixed.
  return c.kind == ProviderKind.anthropic;
}


class ArenaTeam {
  final EvalConfig spymaster;
  final EvalConfig operative;
  const ArenaTeam(this.spymaster, this.operative);

  bool get homogeneous =>
      configFingerprint(spymaster) == configFingerprint(operative);

  /// One fingerprint for a single-model team, `spy+op` for a mixed one.
  String get id => homogeneous
      ? configFingerprint(spymaster)
      : '${configFingerprint(spymaster)}+${configFingerprint(operative)}';

  String get label => homogeneous
      ? spymaster.label
      : '${spymaster.label} (clues) + ${operative.label} (guesses)';
}

/// Parses `config` (one model plays both roles) or `spymaster+operative`.
/// [resolve] turns a config alias into a config, or returns null.
ArenaTeam parseTeam(String spec, EvalConfig? Function(String) resolve) {
  final parts = spec.split('+').map((s) => s.trim()).toList();
  if (parts.isEmpty || parts.length > 2 || parts.any((p) => p.isEmpty)) {
    throw FormatException('Bad team "$spec": use CONFIG or SPYMASTER+OPERATIVE');
  }
  EvalConfig need(String alias) =>
      resolve(alias) ?? (throw FormatException('Unknown config "$alias"'));
  final spy = need(parts.first);
  return ArenaTeam(spy, parts.length == 2 ? need(parts[1]) : spy);
}
