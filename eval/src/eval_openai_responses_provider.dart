// OpenAI Responses API provider for the arena's `openai` registry entry.
//
// Chat Completions hands back the answer only: OpenAI does not return any
// reasoning text there. The Responses API returns a reasoning SUMMARY when the
// request asks for one (`reasoning.summary`), which is what a trace viewer can
// show. It is a summary OpenAI writes, not the raw chain of thought — the same
// fidelity the arena records for Claude (`thinkingFidelity: summarized`).
//
//   POST {baseUrl}/responses
//   {model, input: [{role, content}], reasoning: {effort, summary: "auto"},
//    max_output_tokens, store: false}
//
// The reply's `output` is a list of items: `reasoning` items carry the summary
// in `summary: [{type: "summary_text", text}]` (and, for open-weight models,
// raw text in `content: [{type: "reasoning_text", text}]`); the `message` item
// carries the answer in `content: [{type: "output_text", text}]` or a
// `{type: "refusal", refusal}` part. `status: "incomplete"` with
// `incomplete_details.reason` marks a reply that ran out of tokens
// (`max_output_tokens`) or was filtered (`content_filter`).
//
// Harness v1 never sends a schema or a temperature (HarnessPolicyProvider
// strips them before they get here), so neither is mapped.

import 'dart:convert';
import 'dart:math';

import 'package:codenames_ai/ai/prompts.dart';
import 'package:codenames_ai/ai/provider.dart';
import 'package:http/http.dart' as http;

import 'eval_anthropic_provider.dart' show UsageTotals;
import 'eval_config.dart';

class EvalOpenAiResponsesProvider implements LlmProvider {
  final EvalConfig config;
  final String apiKey;

  /// API base ending at the version segment, e.g. `https://api.openai.com/v1`.
  /// Comes from the provider registry, never from user input.
  final String baseUrl;

  /// `auto` asks for the most detailed summary the model supports. A value a
  /// model rejects is a 400, which voids the game rather than rating it.
  final String reasoningSummary;

  final int maxRetries;
  final Duration timeout;
  final http.Client _client;

  /// Cumulative usage across all calls made through this provider.
  final UsageTotals usage = UsageTotals();

  /// Set once OpenAI reports `insufficient_quota`. Every later call would fail
  /// the same way, so the runner stops scheduling games instead of voiding
  /// each remaining one in turn.
  bool quotaExhausted = false;

  EvalOpenAiResponsesProvider({
    required this.config,
    required this.apiKey,
    required this.baseUrl,
    this.reasoningSummary = 'auto',
    this.maxRetries = 5,
    this.timeout = const Duration(minutes: 15),
    http.Client? client,
  }) : _client = client ?? http.Client();

  @override
  String get displayName => 'OpenAI Responses · ${config.label}';

  static String responsesUrl(String baseUrl) {
    var b = baseUrl.trim();
    while (b.endsWith('/')) {
      b = b.substring(0, b.length - 1);
    }
    return '$b/responses';
  }

  /// The request body. The config's token limit is authoritative, as for every
  /// registry provider: the harness passes it on every call anyway.
  Map<String, dynamic> requestBody(List<ChatMessage> messages,
          {int? maxTokens}) =>
      {
        'model': config.model,
        'input': [
          for (final m in messages) {'role': m.role.name, 'content': m.content}
        ],
        'reasoning': {
          'effort': ?config.reasoningEffort,
          'summary': reasoningSummary,
        },
        'max_output_tokens': maxTokens ?? config.maxTokens,
        // Single-turn calls: nothing needs to be retrievable later, so nothing
        // is kept server-side for it.
        'store': false,
      };

  @override
  Future<LlmResponse> complete(
    List<ChatMessage> messages, {
    double? temperature,
    int? maxTokens,
    Map<String, dynamic>? jsonSchema,
    String schemaName = 'response',
  }) async {
    if (quotaExhausted) {
      throw LlmException('OpenAI quota exhausted (insufficient_quota).',
          statusCode: 429);
    }
    final body = jsonEncode(requestBody(messages, maxTokens: maxTokens));
    LlmException? lastError;
    for (var attempt = 0; attempt <= maxRetries; attempt++) {
      final startedAt = DateTime.now();
      try {
        final res = await _post(body);
        final reply = parseResponse(res);
        usage.add({
          // OpenAI's input count includes the cached tokens; the totals keep
          // the two apart.
          'input_tokens':
              (reply.inputTokens ?? 0) - (reply.cachedInputTokens ?? 0),
          'output_tokens': reply.outputTokens ?? 0,
          'cache_read_input_tokens': reply.cachedInputTokens ?? 0,
        }, latencyMs: DateTime.now().difference(startedAt).inMilliseconds);
        return reply;
      } on LlmException catch (e) {
        lastError = e;
        // A model fault (truncated, refused, empty) would only repeat.
        if (e.modelFault != null || quotaExhausted) rethrow;
        final status = e.statusCode;
        final retryable = status == null ||
            status == 429 ||
            (status >= 500 && status < 600);
        if (!retryable || attempt == maxRetries) rethrow;
        final backoff =
            Duration(milliseconds: (500 * pow(2, attempt)).toInt()) +
                Duration(milliseconds: Random().nextInt(400));
        await Future.delayed(backoff);
      }
    }
    throw lastError ?? LlmException('Request failed after retries.');
  }

  Future<http.Response> _post(String body) async {
    final uri = Uri.parse(responsesUrl(baseUrl));
    try {
      return await _client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $apiKey',
            },
            body: body,
          )
          .timeout(timeout);
    } catch (e) {
      throw LlmException('Request to $uri failed: $e');
    }
  }

  /// Turns an HTTP reply into an [LlmResponse], or throws [LlmException] —
  /// tagged with a [ModelFault] when the failure is the model's.
  LlmResponse parseResponse(http.Response res) {
    if (res.statusCode < 200 || res.statusCode >= 300) {
      final error = _error(res.body);
      if (error.code == 'insufficient_quota') quotaExhausted = true;
      throw LlmException(error.message, statusCode: res.statusCode);
    }

    final Map<String, dynamic> json;
    try {
      json = jsonDecode(res.body) as Map<String, dynamic>;
    } catch (e) {
      throw LlmException('Failed to parse response: $e');
    }

    final status = json['status']?.toString();
    if (status == 'failed') {
      final err = json['error'];
      throw LlmException(
          'Response failed: '
          '${err is Map ? err['message'] ?? err : err ?? 'no error given'}',
          statusCode: 200);
    }

    final summaries = <String>[];
    final rawReasoning = <String>[];
    final answer = StringBuffer();
    String? refusal;
    for (final item in (json['output'] as List?) ?? const []) {
      if (item is! Map) continue;
      switch (item['type']) {
        case 'reasoning':
          for (final part in (item['summary'] as List?) ?? const []) {
            final text = part is Map ? part['text'] : null;
            if (text is String && text.trim().isNotEmpty) summaries.add(text);
          }
          for (final part in (item['content'] as List?) ?? const []) {
            final text = part is Map ? part['text'] : null;
            if (text is String && text.trim().isNotEmpty) {
              rawReasoning.add(text);
            }
          }
        case 'message':
          for (final part in (item['content'] as List?) ?? const []) {
            if (part is! Map) continue;
            if (part['type'] == 'output_text' && part['text'] is String) {
              answer.write(part['text']);
            } else if (part['type'] == 'refusal') {
              refusal = part['refusal']?.toString() ?? '';
            }
          }
      }
    }
    final content = answer.toString();
    final details = json['incomplete_details'];
    final incomplete = status == 'incomplete' && details is Map
        ? details['reason']?.toString()
        : null;

    // The MODEL's failures, as opposed to the provider's; statusCode 200 keeps
    // any retry wrapper from re-sending a request that would fail the same way.
    if (refusal != null || incomplete == 'content_filter') {
      throw LlmException('Model declined to answer.',
          statusCode: 200, modelFault: ModelFault.refused);
    }
    if (incomplete == 'max_output_tokens' &&
        Prompts.extractJson(content) == null) {
      throw LlmException('Reply hit the output-token limit before an answer.',
          statusCode: 200, modelFault: ModelFault.truncated);
    }
    if (content.trim().isEmpty) {
      throw LlmException('The model returned no content.',
          statusCode: 200, modelFault: ModelFault.empty);
    }

    // Raw reasoning text when a model returns it, else the summary.
    final reasoning =
        (rawReasoning.isNotEmpty ? rawReasoning : summaries).join('\n\n');
    final u = json['usage'];
    final inputDetails = u is Map ? u['input_tokens_details'] : null;
    return LlmResponse(
      content: content,
      reasoning: reasoning.isEmpty ? null : reasoning,
      raw: res.body,
      inputTokens: u is Map ? (u['input_tokens'] as num?)?.toInt() : null,
      outputTokens: u is Map ? (u['output_tokens'] as num?)?.toInt() : null,
      cachedInputTokens: inputDetails is Map
          ? (inputDetails['cached_tokens'] as num?)?.toInt()
          : null,
      serviceTier:
          json['service_tier'] is String ? json['service_tier'] as String : null,
    );
  }

  static ({String message, String? code}) _error(String body) {
    try {
      final json = jsonDecode(body);
      final err = json is Map ? json['error'] : null;
      if (err is Map) {
        return (
          message: (err['message'] ?? err).toString(),
          code: err['code']?.toString() ?? err['type']?.toString(),
        );
      }
    } catch (_) {}
    return (message: body.isEmpty ? 'Request failed.' : body, code: null);
  }
}
