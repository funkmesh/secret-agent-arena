// The arena's provider registry: every hosted API a team's model may come from.
//
// Two jobs.
//
//  1. INTEGRITY. A spymaster's prompt contains the whole hidden key. If someone
//     could point a model at an endpoint they control, a colluding proxy could
//     hand that key to the operative. So a ranked config may only ever talk to
//     a FIXED host from this table, and the provider id is part of the config's
//     fingerprint — the same model id served by two hosts is two configs.
//     Anything with a caller-chosen URL (`local:`) is playable but unranked —
//     unless the operator declares its exact build, which makes it a
//     "self-hosted" config (see isRanked in teams.dart).
//
//  2. QUIRKS. Providers disagree about what the output-token parameter is
//     called and how reasoning depth is set. Those differences live here, not
//     in the harness: harness v1 asks every provider for the same thing (no
//     schema, no temperature — see harness.dart).
//
// `verified` is deliberately pessimistic. An entry is compiled from vendor docs
// (arena/PROVIDERS.md, with its UNVERIFIED flags) until a real game has been
// played through it; only then may it be flipped to true. An unverified
// provider is offered, labelled as untested, and if its first call FAILS the
// game is voided rather than rated — so a wrong entry that fails cannot hurt a
// rating. A wrong entry that SUCCEEDS can: a reasoning-effort field a provider
// silently ignores would produce rated games under a config that misdescribes
// them. That is what verifying an entry is for — check the first traces.

import '../eval_config.dart';

class ProviderSpec {
  /// Stable id used in config specs (`deepseek:deepseek-v4-pro`) and in the
  /// config fingerprint. Never rename one that has rated games.
  final String id;
  final String name;

  /// `us` | `cn` | `eu` | `aggregator` — for display and filtering only.
  final String region;

  /// API base URL. FIXED: never taken from user input.
  final String baseUrl;

  /// Wire protocol: `chat` (Chat Completions, EvalOpenAiProvider) or
  /// `responses` (OpenAI's Responses API, EvalOpenAiResponsesProvider).
  final String api;

  /// Environment variable the API key is read from.
  final String keyEnv;

  /// `max_tokens` or `max_completion_tokens`.
  final String maxTokensParam;

  /// Request field that sets reasoning depth, or null if the provider has no
  /// uniform one (depth is then chosen by picking a model).
  final String? effortParam;
  final List<String> effortValues;

  /// Always-sent body fields (e.g. asking for reasoning in its own field).
  final Map<String, dynamic> extraBody;

  /// What the provider returns of the model's reasoning: full|summarized|none.
  final String thinkingFidelity;

  /// Used when a spec gives no `@tokN`.
  final int defaultMaxTokens;
  final bool verified;
  final String docs;

  const ProviderSpec({
    required this.id,
    required this.name,
    required this.region,
    required this.baseUrl,
    required this.keyEnv,
    this.api = 'chat',
    this.maxTokensParam = 'max_tokens',
    this.effortParam = 'reasoning_effort',
    this.effortValues = const ['low', 'medium', 'high'],
    this.extraBody = const {},
    this.thinkingFidelity = 'full',
    this.defaultMaxTokens = 32000,
    this.verified = false,
    required this.docs,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'region': region,
        'host': Uri.parse(baseUrl).host,
        'api': api,
        'keyEnv': keyEnv,
        'effortValues': effortParam == null ? const [] : effortValues,
        'thinkingFidelity': thinkingFidelity,
        'defaultMaxTokens': defaultMaxTokens,
        'verified': verified,
        'docs': docs,
      };
}

/// Anthropic is served by its native Messages API (EvalAnthropicProvider), not
/// the OpenAI-compatible path, but it is listed so the registry is the one
/// place that answers "which providers can play?".
const String kAnthropicProviderId = 'anthropic';

const List<ProviderSpec> kProviders = [
  ProviderSpec(
    id: kAnthropicProviderId,
    name: 'Anthropic',
    region: 'us',
    baseUrl: 'https://api.anthropic.com/v1',
    keyEnv: 'ANTHROPIC_API_KEY',
    effortParam: 'output_config.effort',
    effortValues: ['low', 'medium', 'high', 'xhigh', 'max'],
    thinkingFidelity: 'summarized',
    defaultMaxTokens: 128000,
    verified: true, // run ci-validate-1, 2026-09-21
    docs: 'https://platform.claude.com/docs/en/build-with-claude/thinking',
  ),
  // Checked against the model pages on 2026-09-24 (GPT-6 Astra / Sol / Luna;
  // there is no GPT-6 Terra — Terra is GPT-5.6 only).
  //  * Played on the Responses API, not Chat Completions: Chat Completions
  //    returns no reasoning text at all, while Responses returns a reasoning
  //    summary when asked (`reasoning.summary`). Switched before any OpenAI
  //    game was played, so no published team id moves — the API is not part
  //    of the fingerprint.
  //  * Effort values are the union across GPT-6. Astra has no `none`; the API
  //    rejects it there, which voids the game rather than rating it.
  //  * `minimal` is gone from GPT-6 and dropped here.
  //  * Sol's default effort is `medium`. The arena only compares configs that
  //    name their effort, so always write the spec as `openai:<model>@high`.
  //  * 128k (the GPT-6 output cap), not 32k: reasoning tokens count against
  //    max_output_tokens, and a high-effort turn that hits the cap is a
  //    forfeit. Every Claude team plays with 128k; a lower cap would handicap
  //    OpenAI teams. Changed before any OpenAI game was rated, so no published
  //    team id moves.
  ProviderSpec(
    id: 'openai',
    name: 'OpenAI',
    region: 'us',
    baseUrl: 'https://api.openai.com/v1',
    keyEnv: 'OPENAI_API_KEY',
    api: 'responses',
    maxTokensParam: 'max_output_tokens',
    effortParam: 'reasoning.effort',
    effortValues: ['none', 'low', 'medium', 'high', 'xhigh', 'max'],
    thinkingFidelity: 'summarized', // Responses `reasoning.summary: auto`
    defaultMaxTokens: 128000,
    verified: true, // run ci-openai-smoke-1, 2026-09-25
    docs: 'https://developers.openai.com/api/docs/guides/reasoning',
  ),
  ProviderSpec(
    id: 'google',
    name: 'Google Gemini',
    region: 'us',
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
    keyEnv: 'GEMINI_API_KEY',
    thinkingFidelity: 'none', // summaries need a vendor extension; not requested
    // Run ci-gemini-1, 2026-11-24: 60 of 60 games rated, no forfeits.
    //  * `completion_tokens` leaves thinking out; it is read from
    //    `total_tokens` (OpenAiCompatibleProvider.outputTokensFrom).
    //  * At `high`, gemini-4-argon averaged 6,900 output tokens a call and hit
    //    the 32k limit on 4 of 245 calls; each answered on the repair retry.
    //  * No reasoning text comes back, so `high` being honoured rests on
    //    those token counts, not on a trace.
    //  * gemini-4-carbon at `high` did not finish a game in 95 minutes.
    //  * 128k, the limit Claude and OpenAI teams play with, since 2026-12-12.
    //    At 32k Gemini was the only family that truncated: 19 of the 21
    //    truncated replies in the v1 games were gemini-4-argon's, and
    //    gemini-4-neon reached 29,050 tokens in 12 v2 clue calls. The v1
    //    Gemini teams were played at 32k and keep their ids; `@tok32000`
    //    names that config. Confirmed live by run v2-probe-cap-1
    //    (2026-12-12): 8 of 8 games rated at 128k, no call refused.
    defaultMaxTokens: 128000,
    verified: true,
    docs: 'https://ai.google.dev/gemini-api/docs/openai',
  ),
  ProviderSpec(
    id: 'xai',
    name: 'xAI',
    region: 'us',
    baseUrl: 'https://api.x.ai/v1',
    keyEnv: 'XAI_API_KEY',
    thinkingFidelity: 'none',
    docs: 'https://docs.x.ai/docs/guides/reasoning',
  ),
  ProviderSpec(
    id: 'mistral',
    name: 'Mistral',
    region: 'eu',
    baseUrl: 'https://api.mistral.ai/v1',
    keyEnv: 'MISTRAL_API_KEY',
    effortValues: ['none', 'low', 'medium', 'high', 'xhigh'],
    docs: 'https://docs.mistral.ai/api/',
  ),
  ProviderSpec(
    id: 'deepseek',
    name: 'DeepSeek',
    region: 'cn',
    baseUrl: 'https://api.deepseek.com',
    keyEnv: 'DEEPSEEK_API_KEY',
    effortValues: ['none', 'low', 'high', 'max'],
    defaultMaxTokens: 64000,
    docs: 'https://api-docs.deepseek.com/api/create-chat-completion',
  ),
  ProviderSpec(
    id: 'qwen',
    name: 'Alibaba Qwen (Model Studio)',
    region: 'cn',
    baseUrl: 'https://dashscope-intl.aliyuncs.com/compatible-mode/v1',
    keyEnv: 'DASHSCOPE_API_KEY',
    maxTokensParam: 'max_completion_tokens',
    effortParam: null, // depth is `enable_thinking` / `thinking_budget`
    docs:
        'https://www.alibabacloud.com/help/en/model-studio/qwen-api-via-openai-chat-completions',
  ),
  ProviderSpec(
    id: 'moonshot',
    name: 'Moonshot Kimi',
    region: 'cn',
    baseUrl: 'https://api.moonshot.ai/v1',
    keyEnv: 'MOONSHOT_API_KEY',
    maxTokensParam: 'max_completion_tokens',
    effortValues: ['low', 'high', 'max'],
    docs: 'https://platform.kimi.ai/docs/api/chat',
  ),
  ProviderSpec(
    id: 'zhipu',
    name: 'Zhipu / Z.ai GLM',
    region: 'cn',
    baseUrl: 'https://api.z.ai/api/paas/v4',
    keyEnv: 'ZAI_API_KEY',
    effortValues: ['low', 'high', 'max'],
    docs: 'https://docs.z.ai/api-reference/llm/chat-completion',
  ),
  ProviderSpec(
    id: 'minimax',
    name: 'MiniMax',
    region: 'cn',
    baseUrl: 'https://api.minimax.io/v1',
    keyEnv: 'MINIMAX_API_KEY',
    maxTokensParam: 'max_completion_tokens',
    effortParam: null,
    // Without this the reasoning arrives as <think> inside the answer text.
    extraBody: {'reasoning_split': true},
    docs: 'https://platform.minimax.io/docs/api-reference/text-chat-openai.md',
  ),
  ProviderSpec(
    id: 'doubao',
    name: 'ByteDance Doubao (ModelArk)',
    region: 'cn',
    baseUrl: 'https://ark.ap-southeast.bytepluses.com/api/v3',
    keyEnv: 'ARK_API_KEY',
    maxTokensParam: 'max_completion_tokens',
    effortValues: ['minimal', 'low', 'medium', 'high'],
    thinkingFidelity: 'summarized',
    docs: 'https://docs.byteplus.com/en/docs/ModelArk/1449737',
  ),
  ProviderSpec(
    id: 'hunyuan',
    name: 'Tencent Hunyuan',
    region: 'cn',
    baseUrl: 'https://tokenhub.tencentmaas.com/v1',
    keyEnv: 'HUNYUAN_API_KEY',
    docs: 'https://cloud.tencent.com/document/product/1823/132252',
  ),
  ProviderSpec(
    id: 'ernie',
    name: 'Baidu ERNIE (Qianfan)',
    region: 'cn',
    baseUrl: 'https://qianfan.baidubce.com/v2',
    keyEnv: 'QIANFAN_API_KEY',
    docs: 'https://cloud.baidu.com/doc/qianfan-docs/s/Wm95lyynv',
  ),
  ProviderSpec(
    id: 'stepfun',
    name: 'StepFun',
    region: 'cn',
    baseUrl: 'https://api.stepfun.ai/v1',
    keyEnv: 'STEPFUN_API_KEY',
    // Default format puts reasoning in `reasoning`; this matches the rest.
    extraBody: {'reasoning_format': 'deepseek-style'},
    docs:
        'https://platform.stepfun.com/docs/api-reference/chat/chat-completion-create',
  ),
  // OpenRouter (checked against its docs and live /models data, 2026-12-15).
  //  * One model id is served by many hosts: DeepSeek V4.1 Flash 1017 had 60
  //    endpoints, at fp4, fp8 and unquantised, with output caps from 64k to
  //    943k and a 25x spread in price. So every OpenRouter config names ONE
  //    endpoint with `@via=<slug>` (the slug on the model's provider list,
  //    e.g. `moonshotai/mxfp4`). It is sent as `provider.order` with
  //    fallbacks off, and it is part of the fingerprint: the same model
  //    through two endpoints is two configs.
  //  * An effort is required. The API default differs by model (`max` on
  //    GLM 5.3 Flash, Kimi K3.1 Pro and MiniMax M3.1 Flash; `high` on
  //    DeepSeek), so an unsent effort would put different play under one
  //    label. Sent as top-level `reasoning_effort`, which the Chat Completions
  //    reference defines as the same as `reasoning.effort`.
  //  * Reasoning text comes back in `message.reasoning` (read as a fallback
  //    for `reasoning_content`). Out of credits is HTTP 402.
  //  * 128k like every other hosted team; reasoning counts against it.
  ProviderSpec(
    id: 'openrouter',
    name: 'OpenRouter',
    region: 'aggregator',
    baseUrl: 'https://openrouter.ai/api/v1',
    keyEnv: 'OPENROUTER_API_KEY',
    effortValues: [
      'none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max', //
    ],
    defaultMaxTokens: 128000,
    docs: 'https://openrouter.ai/docs/features/provider-routing',
  ),
  ProviderSpec(
    id: 'together',
    name: 'Together',
    region: 'aggregator',
    baseUrl: 'https://api.together.ai/v1',
    keyEnv: 'TOGETHER_API_KEY',
    docs: 'https://docs.together.ai/docs/reasoning-overview',
  ),
  ProviderSpec(
    id: 'groq',
    name: 'Groq',
    region: 'aggregator',
    baseUrl: 'https://api.groq.com/openai/v1',
    keyEnv: 'GROQ_API_KEY',
    maxTokensParam: 'max_completion_tokens', // and the default is only 1024
    docs: 'https://console.groq.com/docs/reasoning',
  ),
  ProviderSpec(
    id: 'fireworks',
    name: 'Fireworks',
    region: 'aggregator',
    baseUrl: 'https://api.fireworks.ai/inference/v1',
    keyEnv: 'FIREWORKS_API_KEY',
    docs: 'https://docs.fireworks.ai/guides/reasoning',
  ),
];

/// Model ids: see [registryConfig] for why this is strict.
final RegExp kSafeModelId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._/:-]{0,99}$');

/// The provider whose configs must name one upstream endpoint (`@via=`).
const String kOpenRouterProviderId = 'openrouter';

/// An OpenRouter endpoint slug: `provider[/variant][/region][/tier]`, lower
/// case, e.g. `deepinfra/fp8` or `fireworks/us/spot`.
final RegExp kUpstreamSlug = RegExp(r'^[a-z0-9][a-z0-9._-]{0,39}(/[a-z0-9._-]{1,40}){0,3}$');

/// The only output-token limits a registry spec may ask for.
const List<int> kTokenLimits = [
  4000, 8000, 16000, 32000, 64000, 128000, 256000, 512000, 1000000,
];

ProviderSpec? providerById(String id) {
  for (final p in kProviders) {
    if (p.id == id) return p;
  }
  return null;
}

/// Parses `provider:model[@effort][@tokN]` into a config bound to the
/// registry's fixed host. Returns null if [spec] does not name a registry
/// provider (so callers can fall through to other config kinds); throws
/// [FormatException] if it does but is malformed.
EvalConfig? registryConfig(String spec) {
  final colon = spec.indexOf(':');
  if (colon <= 0) return null;
  final provider = providerById(spec.substring(0, colon));
  if (provider == null) return null;

  final parts = spec.substring(colon + 1).split('@');
  final model = parts.first;
  if (model.isEmpty) {
    throw FormatException('missing model id after "${provider.id}:"');
  }
  // A spec is later re-joined into a comma-separated --teams argument and
  // re-split on ',' and '+'. A free-form model id therefore SMUGGLED extra
  // teams past validation ("deepseek:foo,haiku-medium" was one team to the
  // planner and two to the runner). Model ids are held to a safe alphabet —
  // no separators, no whitespace, nothing that could start a flag.
  if (!kSafeModelId.hasMatch(model)) {
    throw const FormatException(
        'model ids may use letters, digits and . _ / : - only (max 100)');
  }
  String? effort;
  String? upstream;
  var maxTokens = provider.defaultMaxTokens;
  for (final flag in parts.skip(1)) {
    if (flag.startsWith('via=') && provider.id == kOpenRouterProviderId) {
      final slug = flag.substring(4);
      if (!kUpstreamSlug.hasMatch(slug)) {
        throw const FormatException('@via= takes an OpenRouter endpoint slug '
            'such as deepinfra/fp8 (lower case, at most four parts)');
      }
      upstream = slug;
    } else if (flag.startsWith('tok')) {
      // The token limit is part of a config's fingerprint, so a free choice of
      // N would let one model mint unlimited leaderboard rows and keep the
      // luckiest. Only a fixed ladder of values is accepted.
      final digits = flag.substring(3);
      final n = RegExp(r'^\d{1,7}$').hasMatch(digits) ? int.parse(digits) : null;
      if (n == null || !kTokenLimits.contains(n)) {
        throw FormatException('@tok must be one of ${kTokenLimits.join(', ')}');
      }
      maxTokens = n;
    } else if (provider.effortParam != null &&
        provider.effortValues.contains(flag)) {
      effort = flag;
    } else {
      // Never echo caller input: it may be a secret pasted in the wrong box.
      throw FormatException('unknown @flag for '
          '${provider.name}'
          '${provider.effortParam == null ? ' (it has no effort setting)' : ' (effort: ${provider.effortValues.join(', ')})'}');
    }
  }

  if (provider.id == kOpenRouterProviderId) {
    if (upstream == null) {
      throw const FormatException('OpenRouter teams must name one endpoint: '
          'add @via=<endpoint slug>, e.g. @via=deepinfra/fp8');
    }
    if (effort == null) {
      throw FormatException('OpenRouter teams must name an effort '
          '(${provider.effortValues.join(', ')}): the default differs by model');
    }
  }

  if (provider.id == kAnthropicProviderId) {
    // Haiku 4.5 rejects adaptive thinking and has no effort setting, so it
    // plays with thinking OFF — which, at its 4,000-token default, is exactly
    // the long-standing `haiku-medium` config and lands on the same team.
    // Haiku 5.5 and later think adaptively and take an effort, like the other
    // current models, so they fall through to the general case below.
    if (model.startsWith('claude-haiku-4') || model.startsWith('claude-3')) {
      if (effort != null) {
        throw const FormatException(
            'Haiku has no effort setting — use anthropic:<haiku model> alone');
      }
      return EvalConfig(
        id: spec,
        label: model,
        model: model,
        effortTier: 'none',
        effortParam: null,
        thinking: ThinkingMode.none,
        budgetTokens: null,
        maxTokens: parts.any((f) => f.startsWith('tok')) ? maxTokens : 4000,
        inputPricePerMTok: 0,
        outputPricePerMTok: 0,
        providerId: provider.id,
      );
    }
    // An omitted effort is SENT as `high`, never left to the API: the API's
    // default differs by model (`high` on Opus 5 and Sonnet 5, `medium` on
    // Opus 5.5), so an unsent effort would put different play under one label.
    // Sending it also keeps `x` and `x@high` one leaderboard row.
    final anthropicEffort = effort ?? 'high';
    return EvalConfig(
      id: spec,
      label: '$model · $anthropicEffort',
      model: model,
      effortTier: anthropicEffort,
      effortParam: anthropicEffort,
      thinking: ThinkingMode.adaptive,
      budgetTokens: null,
      maxTokens: maxTokens,
      inputPricePerMTok: 0,
      outputPricePerMTok: 0,
      providerId: provider.id,
    );
  }
  return EvalConfig(
    id: spec,
    label: '$model${effort != null ? ' · $effort' : ''}'
        '${upstream != null ? ' via $upstream' : ''}',
    model: model,
    effortTier: effort ?? 'default',
    effortParam: null,
    thinking: ThinkingMode.none,
    budgetTokens: null,
    maxTokens: maxTokens,
    inputPricePerMTok: 0,
    outputPricePerMTok: 0,
    kind: ProviderKind.openaiCompatible,
    baseUrl: provider.baseUrl,
    reasoningEffort: effort,
    providerId: provider.id,
    upstream: upstream,
  );
}

/// The always-sent body for a registry config: the provider's extras, its
/// effort field, and — when the provider does not call it `max_tokens` — the
/// output-token limit under the right name. An aggregator config is pinned
/// to its one upstream endpoint, with no fallback to another host; and
/// `require_parameters` makes the endpoint refuse, rather than ignore, a
/// field it does not support (the effort, above all).
Map<String, dynamic> registryExtraBody(ProviderSpec p, EvalConfig c) => {
      ...p.extraBody,
      if (c.upstream != null)
        'provider': {
          'order': [c.upstream],
          'allow_fallbacks': false,
          'require_parameters': true,
        },
      if (c.reasoningEffort != null && p.effortParam != null)
        p.effortParam!: c.reasoningEffort,
      if (p.maxTokensParam != 'max_tokens') p.maxTokensParam: c.maxTokens,
    };
