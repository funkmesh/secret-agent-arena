// List prices, so the site can say what a game costs.
//
// A game record carries token counts but no prices: prices change, and a
// record must stay true. The site prices games at build time from this table,
// and says as of when.
//
// Anthropic prices come from the eval configs (eval_config.dart), which carry
// the list price each was written against. Every other price here was taken
// from a secondary source when its first arena run was reported — the run
// reports name them — and is marked unverified. A model missing from the table
// gets no cost at all: an unknown price is shown as "—", never guessed.

import '../eval_config.dart';

/// The date the table below was last reviewed.
const String kPricesAsOf = '2026-12-15';

class ModelPrice {
  /// USD per million tokens.
  final double inputPerMTok;
  final double outputPerMTok;

  /// False when the figure comes from a third-party page rather than the
  /// provider's own price list.
  final bool verified;
  const ModelPrice(
    this.inputPerMTok,
    this.outputPerMTok, {
    this.verified = true,
  });

  double cost(int inputTokens, int outputTokens) =>
      (inputTokens * inputPerMTok + outputTokens * outputPerMTok) / 1e6;
}

/// `provider|model` -> price, for models played through the provider registry.
const Map<String, ModelPrice> _registryPrices = {
  // eval/reports/arena-ci-openai-2026-09-26.md
  'openai|gpt-6-sol': ModelPrice(2, 10, verified: false),
  'openai|gpt-6-luna': ModelPrice(0.10, 0.50, verified: false),
  // eval/reports/arena-ci-medium-2026-11-24.md
  'openai|gpt-6.2-astra': ModelPrice(8, 40, verified: false),
  'openai|gpt-6.2-sol': ModelPrice(2, 10, verified: false),
  // Launch coverage, 2026-12-11 (VentureBeat, Fortune): same price as 6.2.
  'openai|gpt-6.3-astra': ModelPrice(8, 40, verified: false),
  // eval/reports/arena-ci-gemini-2026-11-25.md
  'google|gemini-4-argon': ModelPrice(2, 10, verified: false),
  'google|gemini-4-hydrogen': ModelPrice(1.50, 7.50, verified: false),
  'google|gemini-4-neon': ModelPrice(3, 15, verified: false),
};

/// OpenRouter prices, per model: the model-level price on OpenRouter's live
/// `/api/v1/models` list (`pricing.prompt` / `pricing.completion`), read on
/// 2026-12-15. OpenRouter picks the host per call and hosts charge different
/// prices, so this is a reference, not what each call was billed. Marked
/// unverified for that reason.
const Map<String, ModelPrice> _openRouterPrices = {
  'deepseek/deepseek-v4.1-flash-1017': ModelPrice(0.036, 0.50, verified: false),
  'deepseek/deepseek-v4-pro-0813': ModelPrice(0.55, 2.00, verified: false),
  'z-ai/glm-5.3-flash': ModelPrice(0.074, 0.24, verified: false),
  'z-ai/glm-5.4': ModelPrice(1.40, 4.40, verified: false),
  'moonshotai/kimi-k3.1-pro': ModelPrice(0.21, 8.10, verified: false),
  'minimax/minimax-m3.1-flash': ModelPrice(0.075, 0.30, verified: false),
  'qwen/qwen4-35b-a3b': ModelPrice(0.024, 0.144, verified: false),
  'nvidia/nemotron-3-ultra-550b-a55b': ModelPrice(0.50, 2.20, verified: false),
  'openai/gpt-oss-120b': ModelPrice(0.09, 0.36, verified: false),
};

/// Open-weight models played locally (`openaiCompatible`, LM Studio) cost
/// nothing per call. So the site can still compare them, each is priced as an
/// estimate at its OpenRouter model-level price (as above, read 2026-12-15),
/// keyed by the local model id. Unverified, so the site marks it with ~.
const Map<String, ModelPrice> _localOpenRouterEstimates = {
  // openai/gpt-oss-20b on OpenRouter
  'openai/gpt-oss-20b': ModelPrice(0.03, 0.13, verified: false),
  // google/gemma-4-31b-it on OpenRouter
  'local/gemma-4-31b-mlx': ModelPrice(0.20, 0.40, verified: false),
  // qwen/qwen3.6-27b on OpenRouter
  'qwen/qwen3.6-27b': ModelPrice(0.32, 3.20, verified: false),
};

/// The list price of [model] at [provider] (`anthropic`, `openai`, `google`,
/// …), or null when it is not known.
ModelPrice? priceFor(String? provider, String? model) {
  if (provider == null || model == null) return null;
  if (provider == 'openrouter') return _openRouterPrices[model];
  if (provider == 'openaiCompatible') return _localOpenRouterEstimates[model];
  if (provider == 'anthropic') {
    for (final c in [...kDefaultConfigs, ...kCurrentGenConfigs]) {
      if (c.model == model) {
        return ModelPrice(c.inputPricePerMTok, c.outputPricePerMTok);
      }
    }
    return null;
  }
  return _registryPrices['$provider|$model'];
}

/// Every hosted model with a known price, as `(provider, model, price)`.
/// Local models are left out: nobody can be billed for one.
List<(String, String, ModelPrice)> listedPrices() {
  final anthropic = {
    for (final c in [...kDefaultConfigs, ...kCurrentGenConfigs]) c.model,
  };
  return [
    for (final m in anthropic) ('anthropic', m, priceFor('anthropic', m)!),
    for (final e in _registryPrices.entries)
      (e.key.split('|').first, e.key.split('|').last, e.value),
    for (final e in _openRouterPrices.entries) ('openrouter', e.key, e.value),
  ];
}
