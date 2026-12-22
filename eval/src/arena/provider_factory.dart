// Builds the provider that plays a config. Shared by every arena tool that
// calls a model (arena_run, the board screen, the position bank), so a config
// is played the same way whichever tool asked.

import 'package:secret_agent_arena/ai/provider.dart';

import '../anthropic_credentials.dart';
import '../eval_anthropic_provider.dart';
import '../eval_config.dart';
import '../eval_openai_provider.dart';
import '../eval_openai_responses_provider.dart';
import 'bots.dart';
import 'cost_tier.dart';
import 'providers.dart';

/// The API key a config needs is not in the environment.
class MissingKeyException implements Exception {
  final String envVar;
  final String configId;

  /// Why the credential cannot be built, when it is more than a missing
  /// variable (federation set up in part).
  final String? detail;
  const MissingKeyException(this.envVar, this.configId, {this.detail});
  @override
  String toString() => detail == null
      ? '$envVar is not set (needed for $configId).'
      : '$detail (needed for $configId).';
}

/// The provider for a hosted or local [config] (never a bot: bots keep
/// per-game state and are created per game).
///
/// honorRequestedMaxTokens: the harness hands every call the config's token
/// value, and the trace must show what really went on the wire.
///
/// [tier]: the processing tier to ask for (cost_tier.dart). A provider with no
/// such tier plays at standard; one that has it falls back to standard call by
/// call when the tier cannot serve.
LlmProvider providerForConfig(EvalConfig c, Map<String, String> env,
    {CostTier tier = CostTier.standard, void Function(String)? log}) {
  final discounted = tier == CostTier.standard
      ? null
      : _discountedProvider(c, env, tier);
  // On a discounted run the other team's calls can take many minutes, which
  // would outlive Claude's five-minute prompt cache between a config's turns.
  final standard = _standardProvider(c, env,
      cacheTtl: tier == CostTier.standard ? null : '1h');
  return discounted == null
      ? standard
      : TierFallbackProvider(
          discounted: discounted,
          standard: standard,
          configId: c.id,
          log: log ?? (_) {},
          tierLabel: tier.label,
        );
}

/// A discounted call is tried only a few times before the standard tier takes
/// it: "no capacity" tends to last longer than a backoff.
const int _discountedRetries = 2;

/// The discounted-tier provider for [c], or null when its provider has none.
LlmProvider? _discountedProvider(
    EvalConfig c, Map<String, String> env, CostTier tier) {
  if (c.providerId == null || c.kind == ProviderKind.anthropic) return null;
  final spec = providerById(c.providerId!)!;
  final key = env[spec.keyEnv] ?? '';
  if (key.isEmpty) throw MissingKeyException(spec.keyEnv, c.id);
  if (spec.id == 'openai') {
    return EvalOpenAiResponsesProvider(
      config: c,
      apiKey: key,
      baseUrl: spec.baseUrl,
      tier: tier,
      maxRetries: _discountedRetries,
      retryTransportErrors: false,
    );
  }
  if (spec.id == 'google') {
    // Gemini has one discounted tier; the windows are OpenAI's.
    return EvalOpenAiProvider(
      config: c,
      apiKey: key,
      honorRequestedMaxTokens: spec.maxTokensParam == 'max_tokens',
      omitMaxTokens: spec.maxTokensParam != 'max_tokens',
      extraBody: {...registryExtraBody(spec, c), 'service_tier': 'flex'},
      timeout: const Duration(minutes: 15),
      maxRetries: _discountedRetries,
      retryTransportErrors: false,
    );
  }
  return null;
}

LlmProvider _standardProvider(EvalConfig c, Map<String, String> env,
    {String? cacheTtl}) {
  if (c.kind == ProviderKind.anthropic) {
    return EvalAnthropicProvider(
      config: c,
      cacheTtl: cacheTtl,
      credentials: _anthropicCredentials(env, c.id),
      honorRequestedMaxTokens: true,
    );
  }
  if (c.providerId != null) {
    // A registry provider: fixed host, key from its own environment variable,
    // and the provider's quirks carried in the always-sent body.
    final spec = providerById(c.providerId!)!;
    final key = env[spec.keyEnv] ?? '';
    if (key.isEmpty) throw MissingKeyException(spec.keyEnv, c.id);
    return spec.api == 'responses'
        ? EvalOpenAiResponsesProvider(
            config: c,
            apiKey: key,
            baseUrl: spec.baseUrl,
          )
        : EvalOpenAiProvider(
            config: c,
            apiKey: key,
            honorRequestedMaxTokens: spec.maxTokensParam == 'max_tokens',
            omitMaxTokens: spec.maxTokensParam != 'max_tokens',
            extraBody: registryExtraBody(spec, c),
            timeout: const Duration(minutes: 15),
          );
  }
  return EvalOpenAiProvider(
    config: c,
    honorRequestedMaxTokens: true,
  );
}

/// True when a provider has hit a quota that will not clear by retrying.
bool providerQuotaExhausted(LlmProvider p) =>
    (p is TierFallbackProvider &&
        (providerQuotaExhausted(p.discounted) ||
            providerQuotaExhausted(p.standard))) ||
    (p is EvalAnthropicProvider && p.quotaExhausted) ||
    (p is EvalOpenAiResponsesProvider && p.quotaExhausted) ||
    (p is EvalOpenAiProvider && p.quotaExhausted);

/// Resolves a config name for the arena's measuring tools (board screen,
/// position bank): `bot:…`, `local:<model>[@flags]`, `provider:model[@effort]`
/// or a named eval config. Null when unknown. (arena_run has its own resolver,
/// which also understands self-hosted build manifests.)
EvalConfig? resolveToolConfig(String name) {
  final accuracy = botAccuracy(name);
  if (accuracy != null) {
    return EvalConfig(
      id: name,
      label: name,
      model: name,
      effortTier: 'bot',
      effortParam: null,
      thinking: ThinkingMode.none,
      budgetTokens: null,
      maxTokens: 1000,
      inputPricePerMTok: 0,
      outputPricePerMTok: 0,
      kind: ProviderKind.openaiCompatible,
    );
  }
  if (name.startsWith('local:')) return adHocLocalConfig(name);
  return registryConfig(name) ?? configById(name);
}

/// The provider for [c], scripted bots included. [botSeed] seeds a bot.
LlmProvider providerOrBot(EvalConfig c, Map<String, String> env, {int botSeed = 1}) {
  final accuracy = botAccuracy(c.model);
  return accuracy != null
      ? BotProvider(accuracy: accuracy, seed: botSeed)
      : providerForConfig(c, env);
}

/// One set of Claude API credentials per environment, so every Anthropic
/// config in a run shares one federated token (and one refresh) instead of
/// each exchanging its own.
final Expando<AnthropicCredentials> _credentialsFor = Expando();

AnthropicCredentials _anthropicCredentials(
    Map<String, String> env, String configId) {
  final cached = _credentialsFor[env];
  if (cached != null) return cached;
  final AnthropicCredentials? credentials;
  try {
    credentials = anthropicCredentialsFromEnv(env);
  } on CredentialsConfigException catch (e) {
    throw MissingKeyException('ANTHROPIC_API_KEY', configId,
        detail: e.message);
  }
  if (credentials == null) {
    throw MissingKeyException('ANTHROPIC_API_KEY', configId);
  }
  return _credentialsFor[env] = credentials;
}

/// Signs in to the Claude API now, if a provider built from [env] will need
/// to, and returns what went wrong (null when all is well or nothing is
/// needed).
///
/// Call it after building the providers and before the first game. Building
/// federated credentials makes no network call, so without this a refused
/// sign-in (a run dispatched from a branch the federation rule does not
/// trust, say) would surface only inside the first game: every Claude game
/// would then be voided one by one, after the other providers in those games
/// had already been paid. The token it obtains is the one the run then uses.
Future<String?> anthropicSignInProblem(Map<String, String> env) async {
  final credentials = _credentialsFor[env];
  if (credentials == null) return null;
  try {
    await credentials.headers();
    return null;
  } on LlmException catch (e) {
    return 'Claude API sign-in failed: ${e.message}';
  }
}

/// Test hook: makes [env] resolve to [credentials], so a test can stand a fake
/// GitHub and a fake Claude API behind the factory.
void useCredentialsForTesting(
        Map<String, String> env, AnthropicCredentials credentials) =>
    _credentialsFor[env] = credentials;
