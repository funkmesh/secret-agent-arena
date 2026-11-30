// Serializable configuration for providers and player-role assignments.
// Pure Dart so it can be unit-tested without Flutter.

import '../game/models.dart';

/// Which wire protocol a provider speaks.
enum ProviderKind {
  openAiCompatible,
  anthropic,
  google;

  String get id {
    switch (this) {
      case ProviderKind.openAiCompatible:
        return 'openai_compatible';
      case ProviderKind.anthropic:
        return 'anthropic';
      case ProviderKind.google:
        return 'google';
    }
  }

  String get label {
    switch (this) {
      case ProviderKind.openAiCompatible:
        return 'OpenAI-compatible / Local';
      case ProviderKind.anthropic:
        return 'Anthropic';
      case ProviderKind.google:
        return 'Google Gemini';
    }
  }

  static ProviderKind fromId(String id) => ProviderKind.values.firstWhere(
        (k) => k.id == id,
        orElse: () => ProviderKind.openAiCompatible,
      );
}

/// A friendly preset shown in the settings UI. It maps to a wire [ProviderKind]
/// and supplies sensible defaults — the local endpoint/port and whether an API
/// key is needed — so the user picks "LM Studio" rather than wiring up a URL.
///
/// The stored [ProviderConfig] only keeps the [ProviderKind] + base URL; the
/// preset is recovered from those via [infer] when editing.
enum ProviderPreset {
  lmStudio,
  ollama,
  openAiCompatible, // other / custom OpenAI-compatible endpoint
  openAi,
  anthropic,
  google;

  String get label {
    switch (this) {
      case ProviderPreset.lmStudio:
        return 'LM Studio (local)';
      case ProviderPreset.ollama:
        return 'Ollama (local)';
      case ProviderPreset.openAiCompatible:
        return 'Other OpenAI-compatible';
      case ProviderPreset.openAi:
        return 'OpenAI';
      case ProviderPreset.anthropic:
        return 'Anthropic';
      case ProviderPreset.google:
        return 'Google Gemini';
    }
  }

  ProviderKind get kind {
    switch (this) {
      case ProviderPreset.anthropic:
        return ProviderKind.anthropic;
      case ProviderPreset.google:
        return ProviderKind.google;
      case ProviderPreset.lmStudio:
      case ProviderPreset.ollama:
      case ProviderPreset.openAiCompatible:
      case ProviderPreset.openAi:
        return ProviderKind.openAiCompatible;
    }
  }

  /// Endpoint to pre-fill when this preset is chosen, or null to leave blank.
  String? get defaultBaseUrl {
    switch (this) {
      case ProviderPreset.lmStudio:
        return 'http://127.0.0.1:1234';
      case ProviderPreset.ollama:
        return 'http://127.0.0.1:11434';
      case ProviderPreset.openAi:
        return 'https://api.openai.com/v1';
      case ProviderPreset.openAiCompatible:
      case ProviderPreset.anthropic:
      case ProviderPreset.google:
        return null;
    }
  }

  String get defaultName {
    switch (this) {
      case ProviderPreset.lmStudio:
        return 'LM Studio';
      case ProviderPreset.ollama:
        return 'Ollama';
      case ProviderPreset.openAiCompatible:
        return 'Local model';
      case ProviderPreset.openAi:
        return 'OpenAI';
      case ProviderPreset.anthropic:
        return 'Anthropic';
      case ProviderPreset.google:
        return 'Google Gemini';
    }
  }

  /// Commercial presets require an API key; local ones don't.
  bool get requiresKey =>
      this == ProviderPreset.openAi ||
      this == ProviderPreset.anthropic ||
      this == ProviderPreset.google;

  /// LM Studio exposes a richer native REST API (`/api/v0`) for model discovery.
  bool get usesLmStudioApi => this == ProviderPreset.lmStudio;

  String get modelHint {
    switch (this) {
      case ProviderPreset.lmStudio:
        return 'e.g. google/gemma-4-12b';
      case ProviderPreset.ollama:
        return 'e.g. llama3.1, qwen2.5';
      case ProviderPreset.openAiCompatible:
        return 'the model id your server exposes';
      case ProviderPreset.openAi:
        return 'e.g. gpt-4o, gpt-4o-mini';
      case ProviderPreset.anthropic:
        return 'e.g. claude-3-5-sonnet-latest';
      case ProviderPreset.google:
        return 'e.g. gemini-1.5-flash';
    }
  }

  /// Recovers the preset for an existing provider (for the edit dialog).
  static ProviderPreset infer(ProviderConfig c) {
    switch (c.kind) {
      case ProviderKind.anthropic:
        return ProviderPreset.anthropic;
      case ProviderKind.google:
        return ProviderPreset.google;
      case ProviderKind.openAiCompatible:
        final b = (c.baseUrl ?? '').toLowerCase();
        if (b.contains(':1234') || b.contains('lmstudio')) {
          return ProviderPreset.lmStudio;
        }
        if (b.contains(':11434') || b.contains('ollama')) {
          return ProviderPreset.ollama;
        }
        if (b.contains('openai.com')) return ProviderPreset.openAi;
        return ProviderPreset.openAiCompatible;
    }
  }
}

/// The smallest context window (in tokens) this game reliably needs: the
/// strategy prompt (~700 tokens) plus room for the model's chain-of-thought and
/// the answer. Reasoning models can think for a few thousand tokens before
/// answering, so below this the answer can get truncated. 8192 is the
/// comfortable recommended default.
const int kMinContextTokens = 4096;
const int kRecommendedContextTokens = 8192;

/// A configured model backend the user can assign to AI roles.
class ProviderConfig {
  final String id; // stable unique id
  final String name; // user-facing label, e.g. "OpenAI", "Local Ollama"
  final ProviderKind kind;
  final String model;
  final String? baseUrl; // optional override; required for local endpoints
  final String? apiKey; // never persisted to git; stored in local prefs only

  /// The model's loaded context window in tokens. Used to cap each request so
  /// the prompt + completion never overflow it. Defaults to
  /// [kRecommendedContextTokens].
  final int contextTokens;

  const ProviderConfig({
    required this.id,
    required this.name,
    required this.kind,
    required this.model,
    this.baseUrl,
    this.apiKey,
    this.contextTokens = kRecommendedContextTokens,
  });

  ProviderConfig copyWith({
    String? name,
    ProviderKind? kind,
    String? model,
    String? baseUrl,
    String? apiKey,
    int? contextTokens,
  }) =>
      ProviderConfig(
        id: id,
        name: name ?? this.name,
        kind: kind ?? this.kind,
        model: model ?? this.model,
        baseUrl: baseUrl ?? this.baseUrl,
        apiKey: apiKey ?? this.apiKey,
        contextTokens: contextTokens ?? this.contextTokens,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'kind': kind.id,
        'model': model,
        if (baseUrl != null) 'baseUrl': baseUrl,
        if (apiKey != null) 'apiKey': apiKey,
        'contextTokens': contextTokens,
      };

  factory ProviderConfig.fromJson(Map<String, dynamic> json) => ProviderConfig(
        id: json['id'] as String,
        name: json['name'] as String? ?? 'Provider',
        kind: ProviderKind.fromId(json['kind'] as String? ?? 'openai_compatible'),
        model: json['model'] as String? ?? '',
        baseUrl: json['baseUrl'] as String?,
        apiKey: json['apiKey'] as String?,
        contextTokens: (json['contextTokens'] as num?)?.toInt() ??
            kRecommendedContextTokens,
      );
}

/// Who controls a given role: a human, or an AI backed by a provider.
class PlayerConfig {
  final bool isHuman;
  final String? providerId; // referenced ProviderConfig.id when AI
  final double temperature;

  const PlayerConfig.human()
      : isHuman = true,
        providerId = null,
        temperature = 0.7;

  const PlayerConfig.ai(this.providerId, {this.temperature = 0.7})
      : isHuman = false;

  Map<String, dynamic> toJson() => {
        'isHuman': isHuman,
        if (providerId != null) 'providerId': providerId,
        'temperature': temperature,
      };

  factory PlayerConfig.fromJson(Map<String, dynamic> json) {
    final isHuman = json['isHuman'] as bool? ?? true;
    if (isHuman) return const PlayerConfig.human();
    return PlayerConfig.ai(
      json['providerId'] as String?,
      temperature: (json['temperature'] as num?)?.toDouble() ?? 0.7,
    );
  }
}

/// The full persisted app configuration.
class AppConfig {
  final List<ProviderConfig> providers;
  final Map<Role, PlayerConfig> roles;

  /// Delay between automatic AI actions (ms) so AI-vs-AI is watchable.
  final int aiStepDelayMs;

  const AppConfig({
    required this.providers,
    required this.roles,
    this.aiStepDelayMs = 700,
  });

  factory AppConfig.defaults() => AppConfig(
        providers: const [],
        roles: {
          Role.redSpymaster: const PlayerConfig.human(),
          Role.redOperative: const PlayerConfig.human(),
          Role.blueSpymaster: const PlayerConfig.human(),
          Role.blueOperative: const PlayerConfig.human(),
        },
      );

  ProviderConfig? providerById(String? id) {
    if (id == null) return null;
    for (final p in providers) {
      if (p.id == id) return p;
    }
    return null;
  }

  PlayerConfig playerFor(Role role) =>
      roles[role] ?? const PlayerConfig.human();

  AppConfig copyWith({
    List<ProviderConfig>? providers,
    Map<Role, PlayerConfig>? roles,
    int? aiStepDelayMs,
  }) =>
      AppConfig(
        providers: providers ?? this.providers,
        roles: roles ?? this.roles,
        aiStepDelayMs: aiStepDelayMs ?? this.aiStepDelayMs,
      );

  Map<String, dynamic> toJson() => {
        'providers': providers.map((p) => p.toJson()).toList(),
        'roles': {
          for (final entry in roles.entries) entry.key.name: entry.value.toJson()
        },
        'aiStepDelayMs': aiStepDelayMs,
      };

  factory AppConfig.fromJson(Map<String, dynamic> json) {
    final providers = (json['providers'] as List? ?? [])
        .map((p) => ProviderConfig.fromJson(p as Map<String, dynamic>))
        .toList();
    final rolesJson = json['roles'] as Map<String, dynamic>? ?? {};
    final roles = <Role, PlayerConfig>{};
    for (final role in Role.values) {
      final entry = rolesJson[role.name];
      roles[role] = entry is Map<String, dynamic>
          ? PlayerConfig.fromJson(entry)
          : const PlayerConfig.human();
    }
    return AppConfig(
      providers: providers,
      roles: roles,
      aiStepDelayMs: (json['aiStepDelayMs'] as num?)?.toInt() ?? 700,
    );
  }
}
