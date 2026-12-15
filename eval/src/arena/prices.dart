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

/// OpenRouter prices, per model. OpenRouter picks the host per call and hosts
/// charge different prices, so this is the reference price: the model maker's
/// own endpoint where OpenRouter has one, else the endpoint matching the
/// maker's list price. OpenRouter's default routing favours cheaper hosts, so
/// a run usually costs this or less. Read from OpenRouter's own
/// `/api/v1/models/<id>/endpoints` on 2026-12-15. Marked unverified because
/// the price actually paid per call can differ.
const Map<String, ModelPrice> _openRouterPrices = {
  'deepseek/deepseek-v4.1-flash-1017': ModelPrice(0.30, 1.20, verified: false),
  'deepseek/deepseek-v4-pro-0813': ModelPrice(0.66, 1.98, verified: false),
  'z-ai/glm-5.3-flash': ModelPrice(0.15, 0.50, verified: false),
  'z-ai/glm-5.4': ModelPrice(1.40, 4.40, verified: false),
  'moonshotai/kimi-k3.1-pro': ModelPrice(2, 10, verified: false),
  'minimax/minimax-m3.1-flash': ModelPrice(0.075, 0.30, verified: false),
  'qwen/qwen4-35b-a3b': ModelPrice(0.06, 0.36, verified: false),
  'nvidia/nemotron-3-ultra-550b-a55b': ModelPrice(0.60, 2.40, verified: false),
  'openai/gpt-oss-120b': ModelPrice(0.15, 0.60, verified: false),
};

/// The list price of [model] at [provider] (`anthropic`, `openai`, `google`,
/// …), or null when it is not known.
ModelPrice? priceFor(String? provider, String? model) {
  if (provider == null || model == null) return null;
  if (provider == 'openrouter') return _openRouterPrices[model];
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
