// Eval player configurations: a (model × reasoning-effort) matrix.
//
// "Reasoning effort (medium vs max)" does NOT map to a single uniform API knob
// across the three models, so each config records exactly how effort is applied:
//
//   * Sonnet 5 / Opus 5      -> `output_config.effort`, which on these models
//     spans "low".."max" (default "high"), with adaptive thinking.
//   * Opus 4.8 / Sonnet 4.6  -> `output_config.effort` ("medium" | "max") with
//     adaptive thinking. These models reject `temperature` / accept `effort`.
//   * Haiku 4.5              -> the `effort` parameter is REJECTED and adaptive
//     thinking is unavailable, so effort is expressed via extended thinking:
//       - medium = no extended thinking (direct answer)
//       - max    = extended thinking with a `budget_tokens` allowance
//
// This asymmetry is intrinsic to the models, not a shortcut — it is surfaced in
// the eval report so comparisons stay honest.

import 'dart:io';

import 'self_hosted_build.dart';

/// Which wire protocol / backend a config runs on.
enum ProviderKind {
  /// Anthropic Messages API (the default competitor pool).
  anthropic,

  /// Any OpenAI-compatible Chat Completions endpoint: LM Studio, llama.cpp's
  /// llama-server, Ollama, vLLM, … Local servers are typically keyless.
  openaiCompatible,
}

/// How the request asks the model to think.
enum ThinkingMode {
  /// No thinking parameter sent (Haiku "medium").
  none,

  /// `thinking: {type: "adaptive"}` — Claude decides depth (Sonnet/Opus).
  adaptive,

  /// `thinking: {type: "enabled", budget_tokens: N}` — extended thinking on a
  /// fixed budget (Haiku "max"; pre-4.6 thinking API).
  enabled,
}

/// One competitor in the eval: a model at a chosen reasoning effort.
class EvalConfig {
  /// Stable short id used in results and the CLI, e.g. "opus-max".
  final String id;

  /// Human label for reports, e.g. "Opus 4.8 · max".
  final String label;

  /// Anthropic model id, e.g. "claude-opus-4-8".
  final String model;

  /// The effort tier this config represents ("medium" or "max").
  final String effortTier;

  /// `output_config.effort` value, or null if the model doesn't support it.
  final String? effortParam;

  final ThinkingMode thinking;

  /// `budget_tokens` when [thinking] is [ThinkingMode.enabled].
  final int? budgetTokens;

  /// `max_tokens` for the request. Must exceed [budgetTokens] and leave room
  /// for thinking + the JSON answer.
  final int maxTokens;

  /// USD per 1M input / output tokens, for cost estimation in the report.
  final double inputPricePerMTok;
  final double outputPricePerMTok;

  /// Backend protocol. Anthropic unless stated otherwise.
  final ProviderKind kind;

  /// Chat Completions base URL for [ProviderKind.openaiCompatible] configs,
  /// e.g. LM Studio's `http://127.0.0.1:1234/v1`. Null for Anthropic.
  final String? baseUrl;

  /// Reasoning effort for OpenAI-compatible reasoning models that accept it as a
  /// request field (e.g. GPT-OSS: `reasoning_effort: low|medium|high`). Sent as
  /// an extra top-level body field; null omits it. Anthropic configs express
  /// effort via [effortParam] instead.
  final String? reasoningEffort;

  /// When true, structured output (`response_format` json_schema) is NOT sent
  /// for this config even though the endpoint supports it, and the JSON
  /// contract is prompt-driven + client-validated instead.
  ///
  /// Exists because grammar/schema-constrained decoding collides with
  /// Harmony-format models (gpt-oss): the constrained sampler rejects Harmony
  /// control tokens and substitutes `?` runs — 40% of gpt-oss responses came
  /// back garbled in a live A/B (lmstudio-bug-tracker#1555 tracks the
  /// llama.cpp variant). Measure before flipping this on: in the same A/B,
  /// schema-free gpt-oss at medium effort burned its whole token budget in
  /// the reasoning channel and returned an empty final 29/30 times, so
  /// schema-free only makes sense together with a LOW reasoning effort.
  final bool noSchema;

  /// Arena provider-registry id (eval/src/arena/providers.dart) when this
  /// config is bound to a registry host, e.g. `deepseek`. Null for the legacy
  /// named configs and for `local:` endpoints. Part of the arena fingerprint,
  /// so one model id served by two hosts is two configs.
  final String? providerId;

  /// The declared build of a model the operator serves themselves (see
  /// self_hosted_build.dart). Null for everything else. When set, the build is
  /// part of the arena fingerprint and the config may be rated.
  final SelfHostedBuild? selfHostedBuild;

  /// For an aggregator (OpenRouter), the ONE upstream endpoint every call is
  /// pinned to, e.g. `moonshotai/mxfp4`. One model id is served by dozens of
  /// hosts at different precisions and output caps; without a pin, calls in a
  /// single game could reach different builds. Part of the fingerprint when
  /// set. Null for every other config.
  final String? upstream;

  const EvalConfig({
    required this.id,
    required this.label,
    required this.model,
    required this.effortTier,
    required this.effortParam,
    required this.thinking,
    required this.budgetTokens,
    required this.maxTokens,
    required this.inputPricePerMTok,
    required this.outputPricePerMTok,
    this.kind = ProviderKind.anthropic,
    this.baseUrl,
    this.reasoningEffort,
    this.noSchema = false,
    this.providerId,
    this.selfHostedBuild,
    this.upstream,
  });

  /// A one-line description of how effort is applied, for the report legend.
  String get effortMechanism {
    if (kind == ProviderKind.openaiCompatible) {
      final effort = reasoningEffort != null
          ? ', reasoning_effort="$reasoningEffort"'
          : '';
      return 'local OpenAI-compatible endpoint ($baseUrl)$effort';
    }
    switch (thinking) {
      case ThinkingMode.adaptive:
        return 'adaptive thinking + output_config.effort="$effortParam"';
      case ThinkingMode.enabled:
        return 'extended thinking, budget_tokens=$budgetTokens';
      case ThinkingMode.none:
        return 'no extended thinking (direct)';
    }
  }

  /// How the JSON output contract is enforced for this config — surfaced in
  /// the report legend so "prompt-and-hope" paths are never mistaken for
  /// grammar-constrained ones.
  ///
  /// * OpenAI-compatible: the JSON Schema is sent as strict `response_format`
  ///   and enforced server-side, but ENFORCEMENT IS ENGINE-DEPENDENT —
  ///   llama.cpp/GGUF applies the full grammar (incl. `pattern`), while
  ///   LM Studio's MLX engine was observed enforcing only the JSON shape and
  ///   ignoring `pattern` (gpt-oss emitted "SAND DUNE" through a
  ///   `^[A-Za-z]+$` constraint).
  /// * Anthropic: the schema is NOT sent — forced tool choice is incompatible
  ///   with extended/adaptive thinking, so the contract is prompt-driven and
  ///   enforced client-side (validate → repair-retry → explicit failure).
  String get outputConstraint {
    if (kind != ProviderKind.openaiCompatible || noSchema) {
      return 'prompt-only (no schema sent) + client validate/repair';
    }
    return 'server-side json_schema (engine-dependent enforcement) '
        '+ client validate/repair';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'model': model,
        'effortTier': effortTier,
        'effortParam': effortParam,
        'thinking': thinking.name,
        'budgetTokens': budgetTokens,
        'maxTokens': maxTokens,
        'effortMechanism': effortMechanism,
        'outputConstraint': outputConstraint,
        'kind': kind.name,
        if (baseUrl != null) 'baseUrl': baseUrl,
        if (reasoningEffort != null) 'reasoningEffort': reasoningEffort,
        if (noSchema) 'noSchema': true,
        if (providerId != null) 'providerId': providerId,
        if (upstream != null) 'upstream': upstream,
        if (selfHostedBuild != null)
          'selfHostedBuild': selfHostedBuild!.toJson(),
      };
}

/// The default competitor pool: Haiku, Sonnet, Opus × {medium, high}.
///
/// **Effort tops out at `high`, not `max`**, and every reasoning config carries
/// a generous `max_tokens`. `max_tokens` is a hard ceiling on *thinking +
/// answer combined*; at high/max effort the model can spend the whole budget
/// thinking and truncate its JSON answer, which the agents then reject as a
/// fallback. The first tournament ran every max-effort config to a 0% win rate
/// for exactly this reason (8k budget, all of it consumed by thinking). 32k
/// leaves ample room for the tiny clue/guess JSON to survive.
///
/// Pricing per Anthropic list prices (USD / 1M tokens) at time of writing.
const List<EvalConfig> kDefaultConfigs = [
  EvalConfig(
    id: 'haiku-medium',
    label: 'Haiku 4.5 · medium',
    model: 'claude-haiku-4-5',
    effortTier: 'medium',
    effortParam: null, // Haiku rejects output_config.effort.
    thinking: ThinkingMode.none,
    budgetTokens: null,
    maxTokens: 4000,
    inputPricePerMTok: 1.0,
    outputPricePerMTok: 5.0,
  ),
  EvalConfig(
    id: 'haiku-high',
    label: 'Haiku 4.5 · high',
    model: 'claude-haiku-4-5',
    effortTier: 'high',
    effortParam: null, // Haiku has no effort param — "high" = extended thinking.
    thinking: ThinkingMode.enabled,
    budgetTokens: 8000,
    maxTokens: 16000,
    inputPricePerMTok: 1.0,
    outputPricePerMTok: 5.0,
  ),
  EvalConfig(
    id: 'sonnet-medium',
    label: 'Sonnet 4.6 · medium',
    model: 'claude-sonnet-4-6',
    effortTier: 'medium',
    effortParam: 'medium',
    thinking: ThinkingMode.adaptive,
    budgetTokens: null,
    maxTokens: 32000,
    inputPricePerMTok: 3.0,
    outputPricePerMTok: 15.0,
  ),
  EvalConfig(
    id: 'sonnet-high',
    label: 'Sonnet 4.6 · high',
    model: 'claude-sonnet-4-6',
    effortTier: 'high',
    effortParam: 'high',
    thinking: ThinkingMode.adaptive,
    budgetTokens: null,
    maxTokens: 32000,
    inputPricePerMTok: 3.0,
    outputPricePerMTok: 15.0,
  ),
  EvalConfig(
    id: 'opus-medium',
    label: 'Opus 4.8 · medium',
    model: 'claude-opus-4-8',
    effortTier: 'medium',
    effortParam: 'medium',
    thinking: ThinkingMode.adaptive,
    budgetTokens: null,
    maxTokens: 32000,
    inputPricePerMTok: 5.0,
    outputPricePerMTok: 25.0,
  ),
  EvalConfig(
    id: 'opus-high',
    label: 'Opus 4.8 · high',
    model: 'claude-opus-4-8',
    effortTier: 'high',
    effortParam: 'high',
    thinking: ThinkingMode.adaptive,
    budgetTokens: null,
    maxTokens: 32000,
    inputPricePerMTok: 5.0,
    outputPricePerMTok: 25.0,
  ),
];

/// The current-generation Anthropic models (Sonnet 5, Opus 5) at the top two
/// effort levels.
///
/// Deliberately NOT in [kDefaultConfigs]: `--models all` would jump from 15
/// pairs to 36, which at high/max effort is a multi-hundred-dollar run nobody
/// asked for. Name these explicitly (`--models sonnet5-high,sonnet5-max`).
///
/// `effort` on these models spans low/medium/high/xhigh/max with `high` as the
/// default, so `max` is a real level here — unlike the 4.6/4.8 pool above,
/// where the tournament capped effort at `high`. Every config carries the SAME
/// `max_tokens`: the budget is a hard cap on thinking + answer combined, so an
/// effort comparison where the levels also differ in headroom measures two
/// things at once.
///
/// That shared budget is the model's full 128K output ceiling, because `max`
/// needs nearly all of it. Measured 2026-09-10 over 44 calls per side, one
/// Codenames clue or guess costs:
///
///   effort=high  ->  2,216 output tokens/call   (24s)
///   effort=max   -> 23,186 output tokens/call  (257s)
///
/// A 64k budget looked like ample headroom against that 23k average and was
/// not: the per-call distribution has a long tail, 6 of 44 max-effort calls ran
/// the budget to zero while still thinking, and each one forfeited its turn
/// (6 of 10 games ended undecided). This is the same failure the 4.6/4.8 pool
/// hit at 8k and "fixed" at 32k — the ceiling has to clear the tail, not the
/// mean. Raising it is close to free for the lower tiers: `max_tokens` is a cap
/// the Anthropic models spend against on demand, not a target they fill, so
/// `high` still returns in ~2k.
const List<EvalConfig> kCurrentGenConfigs = [
  EvalConfig(
    id: 'sonnet5-high',
    label: 'Sonnet 5 · high',
    model: 'claude-sonnet-5',
    effortTier: 'high',
    effortParam: 'high',
    thinking: ThinkingMode.adaptive,
    budgetTokens: null,
    maxTokens: 128000,
    inputPricePerMTok: 2.0,
    outputPricePerMTok: 10.0,
  ),
  EvalConfig(
    id: 'sonnet5-max',
    label: 'Sonnet 5 · max',
    model: 'claude-sonnet-5',
    effortTier: 'max',
    effortParam: 'max',
    thinking: ThinkingMode.adaptive,
    budgetTokens: null,
    maxTokens: 128000,
    inputPricePerMTok: 2.0,
    outputPricePerMTok: 10.0,
  ),
  EvalConfig(
    id: 'opus5-high',
    label: 'Opus 5 · high',
    model: 'claude-opus-5',
    effortTier: 'high',
    effortParam: 'high',
    thinking: ThinkingMode.adaptive,
    budgetTokens: null,
    maxTokens: 128000,
    inputPricePerMTok: 5.0,
    outputPricePerMTok: 25.0,
  ),
  // Haiku 5.5 thinks adaptively and its API default effort is `medium`; the
  // effort is sent anyway so the label always names what was played. The same
  // config as the registry spec `anthropic:claude-haiku-5-5@medium@tok128000`.
  EvalConfig(
    id: 'haiku55-medium',
    label: 'Haiku 5.5 · medium',
    model: 'claude-haiku-5-5',
    effortTier: 'medium',
    effortParam: 'medium',
    thinking: ThinkingMode.adaptive,
    budgetTokens: null,
    maxTokens: 128000,
    inputPricePerMTok: 0.10,
    outputPricePerMTok: 0.50,
  ),
  // Opus 5.5 CANNOT run with thinking off (disabled/budget_tokens are a 400 at
  // every effort), and its API default effort is `medium`, one level below
  // Opus 5's `high`. `effortParam: 'high'` is therefore load-bearing: leaving
  // it out would silently play a weaker config under this label.
  EvalConfig(
    id: 'opus55-high',
    label: 'Opus 5.5 · high',
    model: 'claude-opus-5-5',
    effortTier: 'high',
    effortParam: 'high',
    thinking: ThinkingMode.adaptive,
    budgetTokens: null,
    maxTokens: 128000,
    inputPricePerMTok: 4.0,
    outputPricePerMTok: 20.0,
  ),
  // Thinking is always on for Fable; `adaptive` is the one explicit setting it
  // accepts. No server-side `fallbacks`: in an eval a refused turn must stay
  // Fable's failure, not be silently answered by another model.
  EvalConfig(
    id: 'fable51-high',
    label: 'Fable 5.1 · high',
    model: 'claude-fable-5-1',
    effortTier: 'high',
    effortParam: 'high',
    thinking: ThinkingMode.adaptive,
    budgetTokens: null,
    maxTokens: 128000,
    inputPricePerMTok: 10.0,
    outputPricePerMTok: 50.0,
  ),
  // Fable 5.2 at `medium`, one level below the API default (`high`), so the
  // effort is load-bearing here too. Same request surface as 5.1 for a
  // single-turn call: thinking always on, no `fallbacks`. $8 / $40 per MTok.
  EvalConfig(
    id: 'fable52-medium',
    label: 'Fable 5.2 · medium',
    model: 'claude-fable-5-2',
    effortTier: 'medium',
    effortParam: 'medium',
    thinking: ThinkingMode.adaptive,
    budgetTokens: null,
    maxTokens: 128000,
    inputPricePerMTok: 8.0,
    outputPricePerMTok: 40.0,
  ),
];

/// A local model served over an OpenAI-compatible API (LM Studio by default).
///
/// The model id and endpoint come from the environment so the same config
/// works against LM Studio on a dev machine and a llama-server bootstrapped
/// in CI:
///   EVAL_LOCAL_MODEL     model id as the server reports it
///                        (default: google/gemma-3-4b)
///   EVAL_LOCAL_BASE_URL  Chat Completions base
///                        (default: http://127.0.0.1:1234/v1 — LM Studio's)
EvalConfig gemmaLocalConfig() => localConfig(
      id: 'gemma-local',
      brand: 'Gemma',
      envPrefix: 'EVAL_LOCAL', // EVAL_LOCAL_MODEL / EVAL_LOCAL_BASE_URL
      defaultModel: 'google/gemma-3-4b',
    );

/// A local **reasoning** model (Qwen3, GPT-OSS, DeepSeek-R1-distill, …) served
/// over an OpenAI-compatible API. Reads `EVAL_QWEN_MODEL` / `EVAL_QWEN_BASE_URL`
/// (default port 1235, so it can run alongside gemma-local on 1234) and, when
/// `EVAL_QWEN_EFFORT` is set (`low`/`medium`/`high`), sends it as
/// `reasoning_effort` — the request-level effort knob GPT-OSS accepts and the
/// "play with effort parameters" surface for local models.
EvalConfig qwenLocalConfig() => localConfig(
      id: 'qwen-local',
      brand: 'Qwen',
      envPrefix: 'EVAL_QWEN',
      defaultModel: 'qwen3-8b',
      defaultBaseUrl: 'http://127.0.0.1:1235/v1',
    );

/// Builds an env-driven local OpenAI-compatible config. `${envPrefix}_MODEL`,
/// `${envPrefix}_BASE_URL`, and `${envPrefix}_EFFORT` override the defaults.
EvalConfig localConfig({
  required String id,
  required String brand,
  required String envPrefix,
  required String defaultModel,
  String defaultBaseUrl = 'http://127.0.0.1:1234/v1',
}) {
  final env = Platform.environment;
  final model = env['${envPrefix}_MODEL'] ?? defaultModel;
  final baseUrl = env['${envPrefix}_BASE_URL'] ?? defaultBaseUrl;
  final effort = env['${envPrefix}_EFFORT']; // low|medium|high or null
  return EvalConfig(
    id: id,
    label: '$brand (local) · $model'
        '${effort != null ? ' · $effort' : ''}',
    model: model,
    effortTier: effort ?? 'local',
    effortParam: null,
    thinking: ThinkingMode.none,
    budgetTokens: null,
    maxTokens: 2000,
    inputPricePerMTok: 0, // local inference — no API cost
    outputPricePerMTok: 0,
    kind: ProviderKind.openaiCompatible,
    baseUrl: baseUrl,
    reasoningEffort: effort,
  );
}

/// Builds a config from a `local:<model-id>[@<flag>...]` CLI spec, so any
/// model the local OpenAI-compatible server exposes can join a round-robin
/// without a hardcoded config. `@`-flags, in any order:
///   * `@low|@medium|@high` — sets `reasoning_effort` (honored by e.g.
///     GPT-OSS, ignored by others);
///   * `@noschema` — do not send `response_format` structured output; the
///     JSON contract is prompt-driven + client-validated (see
///     [EvalConfig.noSchema] for when this is the right call);
///   * `@tok<N>` — `max_tokens` for this config (default 4000). Raise it only
///     for a model measured to need it: it is a ceiling for some models and a
///     verbosity target for others (see [localConfig]).
/// The base URL comes from EVAL_LOCAL_BASE_URL (default: LM Studio on :1234).
/// Returns null for a malformed spec (empty model id or unknown flag).
EvalConfig? adHocLocalConfig(String spec) {
  if (!spec.startsWith('local:')) return null;
  final parts = spec.substring('local:'.length).split('@');
  final modelId = parts.first;
  String? effort;
  var noSchema = false;
  var maxTokens = 4000;
  for (final flag in parts.skip(1)) {
    if (const {'low', 'medium', 'high'}.contains(flag)) {
      effort = flag;
    } else if (flag == 'noschema') {
      noSchema = true;
    } else if (flag.startsWith('tok')) {
      final n = int.tryParse(flag.substring(3));
      if (n == null || n <= 0) return null;
      maxTokens = n;
    } else {
      return null; // unknown flag
    }
  }
  if (modelId.isEmpty) return null;
  final baseUrl =
      Platform.environment['EVAL_LOCAL_BASE_URL'] ?? 'http://127.0.0.1:1234/v1';
  // Report-friendly id: last path segment, lowercased ("openai/gpt-oss-20b"
  // -> "gpt-oss-20b"), with the flags appended when present.
  final shortName = modelId.split('/').last.toLowerCase();
  final idSuffix =
      '${effort != null ? '-$effort' : ''}${noSchema ? '-noschema' : ''}';
  return EvalConfig(
    id: '$shortName$idSuffix',
    label: '$modelId (local)'
        '${effort != null ? ' · $effort' : ''}'
        '${noSchema ? ' · no-schema' : ''}',
    model: modelId,
    effortTier: effort ?? 'local',
    effortParam: null,
    thinking: ThinkingMode.none,
    budgetTokens: null,
    // Uniform across local configs so the answer budget is never a confound
    // when comparing models; `@tok<N>` overrides it per config.
    //
    // Do NOT raise this globally as "harmless headroom". `max_tokens` is a
    // ceiling for constrained models but a *target* for chatty ones: measured
    // on Gemma-4-12B, the same prompt drew 288 output tokens at a 4k cap and
    // 1281 (43s) at an 8k cap, which starved every other game on the box.
    maxTokens: maxTokens,
    inputPricePerMTok: 0, // local inference — no API cost
    outputPricePerMTok: 0,
    kind: ProviderKind.openaiCompatible,
    baseUrl: baseUrl,
    reasoningEffort: effort,
    noSchema: noSchema,
  );
}

/// Binds a `local:` config to the [build] its server is declared to be
/// running, which makes it a self-hosted config: the build joins the arena
/// fingerprint and the config may be rated. The label names the build, since
/// two builds of one model are two teams; "self-hosted" itself is a flag on
/// the published config (shown as a badge), not part of the label.
EvalConfig withSelfHostedBuild(EvalConfig c, SelfHostedBuild build) {
  if (c.kind != ProviderKind.openaiCompatible || c.providerId != null) {
    throw ArgumentError('only a local: config can carry a self-hosted build');
  }
  if (c.model != build.model) {
    throw ArgumentError(
        'build is for "${build.model}", not "${c.model}"');
  }
  return EvalConfig(
    id: c.id,
    label: '${c.model} · ${build.quantization} ${build.format}'
        '${c.reasoningEffort != null ? ' · ${c.reasoningEffort}' : ''}',
    model: c.model,
    effortTier: c.effortTier,
    effortParam: c.effortParam,
    thinking: c.thinking,
    budgetTokens: c.budgetTokens,
    maxTokens: c.maxTokens,
    inputPricePerMTok: c.inputPricePerMTok,
    outputPricePerMTok: c.outputPricePerMTok,
    kind: c.kind,
    baseUrl: c.baseUrl,
    reasoningEffort: c.reasoningEffort,
    noSchema: c.noSchema,
    selfHostedBuild: build,
  );
}

/// Every selectable config: the Anthropic pool plus the local-model entries.
List<EvalConfig> allConfigs() => [
      ...kDefaultConfigs,
      ...kCurrentGenConfigs,
      gemmaLocalConfig(),
      qwenLocalConfig(),
    ];

/// A synthetic config representing a **team lineup**: [spymaster] gives the
/// clues, [operative] does the guessing. When the two differ it's a *mixed*
/// team; when they're the same model it's *homogeneous*. Used only for win
/// attribution and labelling in the roles-matrix analysis — pricing is zeroed
/// (per-lineup cost isn't meaningful when two models share a game; the
/// underlying providers still track their own usage). The id encodes the pair
/// so downstream code can tell mixed from homogeneous.
EvalConfig lineupConfig(EvalConfig spymaster, EvalConfig operative) {
  final homogeneous = spymaster.id == operative.id;
  return EvalConfig(
    id: homogeneous ? spymaster.id : '${spymaster.id}+${operative.id}',
    label: homogeneous
        ? spymaster.label
        : '${spymaster.label} 🗣 / ${operative.label} 🎯',
    model: homogeneous ? spymaster.model : 'mixed',
    effortTier: homogeneous ? spymaster.effortTier : 'mixed',
    effortParam: null,
    thinking: ThinkingMode.none,
    budgetTokens: null,
    maxTokens: spymaster.maxTokens,
    inputPricePerMTok: 0,
    outputPricePerMTok: 0,
  );
}

EvalConfig? configById(String id) {
  for (final c in allConfigs()) {
    if (c.id == id) return c;
  }
  return null;
}
