// OpenAI Chat Completions provider. Also covers any OpenAI-compatible endpoint:
// Ollama (http://localhost:11434/v1), LM Studio, vLLM, OpenRouter, Groq,
// Together, DeepInfra, etc. For local servers the API key is often optional.

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../prompts.dart';
import '../provider.dart';

/// A model the endpoint exposes. `contextLength` and `loaded` are only known via
/// LM Studio's native API; for plain `/v1/models` they are null/false.
class ModelInfo {
  final String id;
  final int? contextLength;
  final bool loaded;
  const ModelInfo(this.id, {this.contextLength, this.loaded = false});
}

class OpenAiCompatibleProvider implements LlmProvider {
  /// Base URL ending before `/chat/completions`, e.g.
  /// `https://api.openai.com/v1` or `http://localhost:11434/v1`.
  final String baseUrl;
  final String? apiKey;
  final String model;
  final String label;

  /// Model's loaded context window, used to cap completion budget. Null = no cap.
  final int? contextTokens;

  /// Per-request timeout. The default suits interactive use; batch callers
  /// (e.g. the eval driving a queued CPU server) may need much longer.
  final Duration timeout;

  /// Extra top-level fields merged into every request body — e.g.
  /// `{'reasoning_effort': 'high'}` for GPT-OSS or
  /// `{'chat_template_kwargs': {'enable_thinking': false}}` for Qwen3. Lets a
  /// caller vary a local reasoning model's effort without changing this class.
  /// Merged last, so it can override defaults.
  final Map<String, dynamic>? extraBody;
  final http.Client _client;

  OpenAiCompatibleProvider({
    required this.baseUrl,
    required this.model,
    this.apiKey,
    this.contextTokens,
    this.timeout = const Duration(seconds: 90),
    this.extraBody,
    String? label,
    http.Client? client,
  })  : label = label ?? 'OpenAI-compatible',
        _client = client ?? http.Client();

  @override
  String get displayName => '$label · $model';

  @override
  Future<LlmResponse> complete(
    List<ChatMessage> messages, {
    double? temperature,
    int? maxTokens,
    Map<String, dynamic>? jsonSchema,
    String schemaName = 'response',
  }) async {
    final uri = Uri.parse(chatCompletionsUrl(baseUrl));
    final body = <String, dynamic>{
      'model': model,
      'messages': [
        for (final m in messages) {'role': _role(m.role), 'content': m.content}
      ],
      'temperature': ?temperature,
      'max_tokens': ?fitMaxTokens(messages, maxTokens, contextTokens),
      // Constrained decoding: forces a compact, valid JSON answer and stops
      // reasoning models from looping in their chain-of-thought.
      if (jsonSchema != null)
        'response_format': {
          'type': 'json_schema',
          'json_schema': {
            'name': schemaName,
            'strict': true,
            'schema': jsonSchema,
          },
        },
      ...?extraBody,
    };

    http.Response res;
    try {
      res = await _client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              if (apiKey != null && apiKey!.isNotEmpty)
                'Authorization': 'Bearer $apiKey',
            },
            body: jsonEncode(body),
          )
          .timeout(timeout);
    } catch (e) {
      throw LlmException('Request to $uri failed: $e');
    }

    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw LlmException(_errorMessage(res.body), statusCode: res.statusCode);
    }

    try {
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final choices = json['choices'] as List?;
      if (choices == null || choices.isEmpty) {
        throw LlmException('No choices in response.');
      }
      final choice = choices.first as Map<String, dynamic>;
      final message = choice['message'] as Map<String, dynamic>?;
      final finish = choice['finish_reason']?.toString();
      final content = _readText(message?['content']);

      // The MODEL's failures, as opposed to the provider's. Tagged so callers
      // can tell "this model ran out of room / declined" from "the API is
      // down" — statusCode 200 also keeps retry wrappers from re-sending a
      // request that would only fail the same way.
      final refusal = _readText(message?['refusal']);
      if (finish == 'content_filter' ||
          (refusal != null && refusal.trim().isNotEmpty)) {
        throw LlmException('Model declined to answer.',
            statusCode: 200, modelFault: ModelFault.refused);
      }
      if (finish == 'length' && Prompts.extractJson(content ?? '') == null) {
        // Cut off before a complete answer. Any JSON sitting in the reasoning
        // channel at this point is a draft, not a decision — do not play it.
        throw LlmException('Reply hit the output-token limit before an answer.',
            statusCode: 200, modelFault: ModelFault.truncated);
      }
      // Reasoning models (LM Studio, vLLM, DeepSeek, …) expose the
      // chain-of-thought on a sibling field instead of in `content`.
      final reasoning = _readText(
              message?['reasoning_content'] ?? message?['reasoning']) ??
          '';
      if (content == null && reasoning.isEmpty) {
        throw LlmException('The model returned no content.',
            statusCode: 200, modelFault: ModelFault.empty);
      }
      final usage = json['usage'];
      return LlmResponse(
        content: content ?? '',
        reasoning: reasoning.isEmpty ? null : reasoning,
        raw: res.body,
        inputTokens: usage is Map ? (usage['prompt_tokens'] as num?)?.toInt() : null,
        outputTokens: usage is Map ? outputTokensFrom(usage) : null,
        cachedInputTokens: usage is Map ? cachedTokensFrom(usage) : null,
        serviceTier: json['service_tier'] is String
            ? json['service_tier'] as String
            : null,
        servedModel: json['model'] is String ? json['model'] as String : null,
      );
    } on LlmException {
      rethrow;
    } catch (e) {
      throw LlmException('Failed to parse response: $e');
    }
  }

  /// Output tokens billed for a reply, reasoning included.
  ///
  /// OpenAI counts reasoning inside `completion_tokens`. Gemini's
  /// OpenAI-compatible endpoint does not: a high-effort call that thought for
  /// 87 seconds reported 57 `completion_tokens` (run ci-gemini-smoke-1), with
  /// the thinking visible only in `total_tokens`. Taking the larger of the two
  /// readings is right for both: where reasoning is already included,
  /// `total_tokens - prompt_tokens` equals `completion_tokens`.
  /// Prompt tokens served from the provider's cache
  /// (`prompt_tokens_details.cached_tokens`), when reported.
  static int? cachedTokensFrom(Map usage) {
    final details = usage['prompt_tokens_details'];
    return details is Map ? (details['cached_tokens'] as num?)?.toInt() : null;
  }

  static int? outputTokensFrom(Map usage) {
    final completion = (usage['completion_tokens'] as num?)?.toInt();
    final total = (usage['total_tokens'] as num?)?.toInt();
    final prompt = (usage['prompt_tokens'] as num?)?.toInt();
    if (total == null || prompt == null) return completion;
    final rest = total - prompt;
    return completion == null || rest > completion ? rest : completion;
  }

  /// Reads a chat field that may be a plain string or a list of content parts.
  static String? _readText(dynamic value) {
    if (value is String) return value;
    if (value is List) {
      return value
          .map((p) => p is Map ? (p['text'] ?? '') : p.toString())
          .join();
    }
    return null;
  }

  static String _role(ChatRole r) {
    switch (r) {
      case ChatRole.system:
        return 'system';
      case ChatRole.user:
        return 'user';
      case ChatRole.assistant:
        return 'assistant';
    }
  }

  /// Resolves the API base (ending at the version segment) from a user-supplied
  /// [baseUrl], tolerating the common variants people enter:
  ///   http://127.0.0.1:1234                 -> http://127.0.0.1:1234/v1  (bare host)
  ///   http://127.0.0.1:1234/v1              -> http://127.0.0.1:1234/v1
  ///   http://host:1234/v1/chat/completions  -> http://host:1234/v1
  ///
  /// LM Studio (and other OpenAI-compatible servers) only accept the API under
  /// `/v1`; posting to a bare host hits a catch-all that returns 200 with an
  /// error body, which used to stall the game. This normalisation prevents that.
  static String apiBase(String baseUrl) {
    var b = baseUrl.trim();
    while (b.endsWith('/')) {
      b = b.substring(0, b.length - 1);
    }
    const endpoint = '/chat/completions';
    if (b.endsWith(endpoint)) b = b.substring(0, b.length - endpoint.length);
    final path = Uri.tryParse(b)?.path ?? '';
    // A bare host (no path) needs the OpenAI `/v1` prefix added; any explicit
    // path (e.g. `/v1`, `/openai/v1`) is respected as-is.
    if (path.isEmpty || path == '/') return '$b/v1';
    return b;
  }

  static String chatCompletionsUrl(String baseUrl) =>
      '${apiBase(baseUrl)}/chat/completions';

  static String modelsUrl(String baseUrl) => '${apiBase(baseUrl)}/models';

  /// Fetches the list of model ids the endpoint exposes (`GET /v1/models`), so
  /// the UI can offer the exact identifiers instead of relying on the user to
  /// type one correctly. Throws [LlmException] on failure.
  static Future<List<String>> fetchModels({
    required String baseUrl,
    String? apiKey,
    http.Client? client,
  }) async {
    final c = client ?? http.Client();
    try {
      final uri = Uri.parse(modelsUrl(baseUrl));
      final http.Response res;
      try {
        res = await c.get(
          uri,
          headers: {
            if (apiKey != null && apiKey.isNotEmpty)
              'Authorization': 'Bearer $apiKey',
          },
        ).timeout(const Duration(seconds: 20));
      } catch (e) {
        throw LlmException('Could not reach $uri: $e');
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw LlmException(_errorMessage(res.body), statusCode: res.statusCode);
      }
      final dynamic json;
      try {
        json = jsonDecode(res.body);
      } catch (_) {
        throw LlmException('Endpoint did not return JSON (check the base URL).');
      }
      final data = json is Map<String, dynamic> ? json['data'] : null;
      if (data is! List) {
        throw LlmException('No model list in the response.');
      }
      final ids = <String>[
        for (final m in data)
          if (m is Map && m['id'] != null) m['id'].toString(),
      ]..sort();
      return ids;
    } finally {
      if (client == null) c.close();
    }
  }

  /// Returns models as [ModelInfo]. When [tryLmStudioApi] is set, it first queries
  /// LM Studio's native `GET /api/v0/models` (which reports each model's loaded
  /// state and context length) and falls back to the standard `/v1/models`
  /// (ids only) if that isn't available.
  static Future<List<ModelInfo>> fetchModelInfos({
    required String baseUrl,
    String? apiKey,
    bool tryLmStudioApi = false,
    http.Client? client,
  }) async {
    if (tryLmStudioApi) {
      try {
        final rich = await _fetchLmStudioModels(baseUrl, client);
        if (rich.isNotEmpty) return rich;
      } catch (_) {
        // Native API unavailable (older LM Studio / different server) — fall back.
      }
    }
    final ids = await fetchModels(
        baseUrl: baseUrl, apiKey: apiKey, client: client);
    return [for (final id in ids) ModelInfo(id)];
  }

  /// LM Studio's native REST root (`http://host:port`), derived from the base URL.
  static String _hostRoot(String baseUrl) {
    final u = Uri.parse(apiBase(baseUrl));
    return '${u.scheme}://${u.authority}';
  }

  static Future<List<ModelInfo>> _fetchLmStudioModels(
      String baseUrl, http.Client? client) async {
    final c = client ?? http.Client();
    try {
      final uri = Uri.parse('${_hostRoot(baseUrl)}/api/v0/models');
      final res =
          await c.get(uri).timeout(const Duration(seconds: 20));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw LlmException('LM Studio API ${res.statusCode}');
      }
      final json = jsonDecode(res.body);
      final data = json is Map<String, dynamic> ? json['data'] : null;
      if (data is! List) throw LlmException('No model list.');
      final infos = <ModelInfo>[];
      for (final m in data) {
        if (m is! Map || m['id'] == null) continue;
        // Only chat-capable models (skip embeddings).
        if (m['type'] != null && m['type'] != 'llm' && m['type'] != 'vlm') {
          continue;
        }
        final loaded = m['state'] == 'loaded';
        final ctx = (m['loaded_context_length'] ?? m['max_context_length']);
        infos.add(ModelInfo(
          m['id'].toString(),
          loaded: loaded,
          contextLength: ctx is num ? ctx.toInt() : null,
        ));
      }
      // Loaded models first, then alphabetical.
      infos.sort((a, b) {
        if (a.loaded != b.loaded) return a.loaded ? -1 : 1;
        return a.id.compareTo(b.id);
      });
      return infos;
    } finally {
      if (client == null) c.close();
    }
  }

  static String _errorMessage(String body) {
    try {
      final json = jsonDecode(body);
      if (json is Map && json['error'] != null) {
        final err = json['error'];
        if (err is Map && err['message'] != null) return err['message'];
        return err.toString();
      }
    } catch (_) {}
    return body.isEmpty ? 'Request failed.' : body;
  }
}
