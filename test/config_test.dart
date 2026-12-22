import 'package:secret_agent_arena/config/provider_config.dart';
import 'package:secret_agent_arena/game/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('AppConfig round-trips through JSON', () {
    final config = AppConfig(
      providers: const [
        ProviderConfig(
          id: 'p1',
          name: 'OpenAI',
          kind: ProviderKind.openAiCompatible,
          model: 'gpt-4o',
          baseUrl: 'https://api.openai.com/v1',
          apiKey: 'secret',
          contextTokens: 16384,
        ),
        ProviderConfig(
          id: 'p2',
          name: 'Claude',
          kind: ProviderKind.anthropic,
          model: 'claude-3-5-sonnet-latest',
          apiKey: 'k',
        ),
      ],
      roles: {
        Role.redSpymaster: const PlayerConfig.ai('p1'),
        Role.redOperative: const PlayerConfig.human(),
        Role.blueSpymaster: const PlayerConfig.ai('p2', temperature: 0.3),
        Role.blueOperative: const PlayerConfig.human(),
      },
      aiStepDelayMs: 500,
    );

    final restored = AppConfig.fromJson(config.toJson());

    expect(restored.providers.length, 2);
    expect(restored.providers.first.kind, ProviderKind.openAiCompatible);
    expect(restored.providers.first.apiKey, 'secret');
    expect(restored.providers.first.contextTokens, 16384);
    // Default applies when not specified.
    expect(restored.providers[1].contextTokens, kRecommendedContextTokens);
    expect(restored.aiStepDelayMs, 500);
    expect(restored.playerFor(Role.redSpymaster).isHuman, false);
    expect(restored.playerFor(Role.redSpymaster).providerId, 'p1');
    expect(restored.playerFor(Role.blueSpymaster).temperature, 0.3);
    expect(restored.playerFor(Role.redOperative).isHuman, true);
  });

  test('defaults assign all roles to human', () {
    final config = AppConfig.defaults();
    for (final role in Role.values) {
      expect(config.playerFor(role).isHuman, true);
    }
  });

  test('providerById returns null for unknown id', () {
    final config = AppConfig.defaults();
    expect(config.providerById('missing'), isNull);
    expect(config.providerById(null), isNull);
  });

  group('ProviderPreset', () {
    test('maps to the right wire kind and default endpoint', () {
      expect(ProviderPreset.lmStudio.kind, ProviderKind.openAiCompatible);
      expect(ProviderPreset.lmStudio.defaultBaseUrl, 'http://127.0.0.1:1234');
      expect(ProviderPreset.ollama.defaultBaseUrl, 'http://127.0.0.1:11434');
      expect(ProviderPreset.openAi.kind, ProviderKind.openAiCompatible);
      expect(ProviderPreset.openAi.defaultBaseUrl, 'https://api.openai.com/v1');
      expect(ProviderPreset.anthropic.kind, ProviderKind.anthropic);
      expect(ProviderPreset.google.kind, ProviderKind.google);
      expect(ProviderPreset.openAi.requiresKey, true);
      expect(ProviderPreset.lmStudio.requiresKey, false);
      expect(ProviderPreset.lmStudio.usesLmStudioApi, true);
      expect(ProviderPreset.ollama.usesLmStudioApi, false);
    });

    ProviderConfig cfg(ProviderKind k, String? base) => ProviderConfig(
        id: 'x', name: 'x', kind: k, model: 'm', baseUrl: base);

    test('infers the preset from an existing provider', () {
      expect(
          ProviderPreset.infer(
              cfg(ProviderKind.openAiCompatible, 'http://127.0.0.1:1234')),
          ProviderPreset.lmStudio);
      expect(
          ProviderPreset.infer(
              cfg(ProviderKind.openAiCompatible, 'http://127.0.0.1:11434/v1')),
          ProviderPreset.ollama);
      expect(
          ProviderPreset.infer(
              cfg(ProviderKind.openAiCompatible, 'https://api.openai.com/v1')),
          ProviderPreset.openAi);
      expect(
          ProviderPreset.infer(
              cfg(ProviderKind.openAiCompatible, 'http://192.168.1.9:9000/v1')),
          ProviderPreset.openAiCompatible);
      expect(ProviderPreset.infer(cfg(ProviderKind.anthropic, null)),
          ProviderPreset.anthropic);
      expect(ProviderPreset.infer(cfg(ProviderKind.google, null)),
          ProviderPreset.google);
    });
  });
}
