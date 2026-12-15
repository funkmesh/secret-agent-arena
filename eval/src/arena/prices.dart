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
  const ModelPrice(this.inputPerMTok, this.outputPerMTok, {this.verified = true});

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

/// OpenRouter prices are per ENDPOINT, keyed `openrouter|model|endpoint`: one
/// model costs up to 25 times more on one host than another, and a config is
/// pinned to one (see providers.dart). Taken from OpenRouter's own
/// `/api/v1/models/<id>/endpoints` on 2026-12-15, so they count as verified.
/// The endpoints are the most-used open-weight models of that week, each on
/// its maker's own endpoint where OpenRouter has one.
const Map<String, ModelPrice> _openRouterPrices = {
  // No DeepSeek endpoint for this model; Together charges what Azure does.
  'deepseek/deepseek-v4.1-flash-1017|together': ModelPrice(0.30, 1.20),
  'deepseek/deepseek-v4-pro-0813|deepseek': ModelPrice(0.66, 1.98),
  'z-ai/glm-5.3-flash|z-ai/fp8': ModelPrice(0.15, 0.50),
  'z-ai/glm-5.4|z-ai/fp8': ModelPrice(1.40, 4.40),
  'moonshotai/kimi-k3.1-pro|moonshotai/mxfp4': ModelPrice(2, 10),
  'minimax/minimax-m3.1-flash|minimax': ModelPrice(0.075, 0.30),
  'qwen/qwen4-35b-a3b|alibaba': ModelPrice(0.06, 0.36),
  'nvidia/nemotron-3-ultra-550b-a55b|baseten/fp4': ModelPrice(0.60, 2.40),
  // Output cap 117,964 at this endpoint: play it at @tok64000.
  'openai/gpt-oss-120b|nebius/fp4': ModelPrice(0.15, 0.60),
};

/// The list price of [model] at [provider] (`anthropic`, `openai`, `google`,
/// …), or null when it is not known. An OpenRouter config is priced at the
/// [upstream] endpoint it is pinned to, and has no price without one.
ModelPrice? priceFor(String? provider, String? model, {String? upstream}) {
  if (provider == null || model == null) return null;
  if (provider == 'openrouter') {
    return upstream == null ? null : _openRouterPrices['$model|$upstream'];
  }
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
