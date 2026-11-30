// Builds a concrete LlmProvider from a ProviderConfig.

import '../config/provider_config.dart';
import 'provider.dart';
import 'providers/anthropic.dart';
import 'providers/google.dart';
import 'providers/openai_compatible.dart';

class ProviderFactory {
  /// Returns a usable [LlmProvider] for [config], or throws [LlmException] if
  /// the configuration is incomplete (e.g. missing API key for a cloud model).
  static LlmProvider build(ProviderConfig config) {
    if (config.model.trim().isEmpty) {
      throw LlmException('Provider "${config.name}" has no model set.');
    }
    switch (config.kind) {
      case ProviderKind.openAiCompatible:
        final base = (config.baseUrl != null && config.baseUrl!.trim().isNotEmpty)
            ? config.baseUrl!.trim()
            : 'https://api.openai.com/v1';
        return OpenAiCompatibleProvider(
          baseUrl: base,
          model: config.model,
          apiKey: config.apiKey,
          contextTokens: config.contextTokens,
          label: config.name,
        );
      case ProviderKind.anthropic:
        if (_blank(config.apiKey)) {
          throw LlmException('Anthropic provider needs an API key.');
        }
        return AnthropicProvider(
          apiKey: config.apiKey!,
          model: config.model,
          baseUrl: _orNull(config.baseUrl),
        );
      case ProviderKind.google:
        if (_blank(config.apiKey)) {
          throw LlmException('Google provider needs an API key.');
        }
        return GoogleProvider(
          apiKey: config.apiKey!,
          model: config.model,
          baseUrl: _orNull(config.baseUrl),
        );
    }
  }

  static bool _blank(String? s) => s == null || s.trim().isEmpty;
  static String? _orNull(String? s) =>
      (s == null || s.trim().isEmpty) ? null : s.trim();
}
