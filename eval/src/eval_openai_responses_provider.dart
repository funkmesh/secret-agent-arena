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
// DISCOUNTED TIERS (arena/cost_tier.dart). `flex` adds `service_tier: "flex"`
// to the same request. A completion window (`2h`, `8h`) is a background
// request:
//
//   POST {baseUrl}/responses   {..., background: true, service_tier: "default",
//                               background_options: {completion_window: "2h"}}
//   GET  {baseUrl}/responses/{id}          until status leaves queued/in_progress
//   POST {baseUrl}/responses/{id}/cancel   if it is not done within [patience]
//
// OpenAI keeps a background response for a short while so it can be collected,
// even with `store: false`.
//
// Harness v1 never sends a schema or a temperature (HarnessPolicyProvider
// strips them before they get here), so neither is mapped.

import 'dart:convert';
import 'dart:math';

import 'package:secret_agent_arena/ai/prompts.dart';
import 'package:secret_agent_arena/ai/provider.dart';
import 'package:http/http.dart' as http;

import 'arena/cost_tier.dart';
import 'eval_anthropic_provider.dart' show UsageTotals;
import 'eval_config.dart';
import 'out_of_credits.dart';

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

  /// False for a discounted-tier provider: a call that timed out there goes
  /// to the standard tier instead of waiting out another timeout.
  final bool retryTransportErrors;

  /// The processing tier every call asks for.
  final CostTier tier;

  /// How long to wait for a completion-window answer before cancelling it.
  /// The window is the provider's promise, not its usual speed; a game is
  /// dozens of calls in a row, so waiting out a whole window on one of them
  /// is rarely worth the discount.
  final Duration patience;

  /// The first wait between two looks at a queued answer; it doubles up to
  /// [maxPollInterval].
  final Duration pollInterval;
  static const Duration maxPollInterval = Duration(seconds: 20);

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
    this.tier = CostTier.standard,
    this.retryTransportErrors = true,
    this.patience = const Duration(minutes: 30),
    this.pollInterval = const Duration(seconds: 2),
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
        if (tier == CostTier.flex) 'service_tier': 'flex',
        if (tier.isWindow) ...{
          'background': true,
          'background_options': {'completion_window': tier.label},
          // A window is only discounted on standard processing.
          'service_tier': 'default',
        },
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
        final res = tier.isWindow ? await _postAndCollect(body) : await _post(body);
        final reply = _labelled(parseResponse(res));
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
        final retryable = status == null
            ? retryTransportErrors
            : status == 429 ||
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

  Future<http.Response> _post(String body, {String path = ''}) async {
    final uri = Uri.parse('${responsesUrl(baseUrl)}$path');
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

  /// A window answer is billed by its window, while OpenAI reports its
  /// processing tier as `default`: record the window it was collected from.
  LlmResponse _labelled(LlmResponse r) => !tier.isWindow
      ? r
      : LlmResponse(
          content: r.content,
          reasoning: r.reasoning,
          raw: r.raw,
          inputTokens: r.inputTokens,
          outputTokens: r.outputTokens,
          cachedInputTokens: r.cachedInputTokens,
          cacheWriteTokens: r.cacheWriteTokens,
          serviceTier: tier.label,
          servedModel: r.servedModel,
        );

  static const _waiting = {'queued', 'in_progress'};

  /// Queues a background request and returns its finished reply.
  ///
  /// Throws a 408 [LlmException] when the answer is not ready within
  /// [patience] (after asking OpenAI to cancel it), which tells the caller to
  /// send the call again at the standard tier.
  Future<http.Response> _postAndCollect(String body) async {
    var res = await _post(body);
    final deadline = DateTime.now().add(patience);
    var wait = pollInterval;
    var refusedLooks = 0;
    while (true) {
      if (res.statusCode < 200 || res.statusCode >= 300) return res;
      final Object? json;
      try {
        json = jsonDecode(res.body);
      } catch (_) {
        return res; // parseResponse reports it
      }
      final status = json is Map ? json['status']?.toString() : null;
      final id = json is Map ? json['id']?.toString() : null;
      if (status == 'cancelled') {
        throw LlmException('The queued request was cancelled.', statusCode: 408);
      }
      if (!_waiting.contains(status)) return res;
      if (id == null || id.isEmpty) {
        throw LlmException('A queued request came back without an id.',
            statusCode: 408);
      }
      if (!DateTime.now().isBefore(deadline)) {
        // Best effort: a request that cannot be cancelled may still be billed.
        try {
          final cancelled = await _post('', path: '/$id/cancel');
          // It finished in the meantime: the answer is paid for, so use it.
          if (_status(cancelled) == 'completed') return cancelled;
        } on LlmException {
          // The standard-tier resend goes ahead either way.
        }
        throw LlmException(
            'No answer within ${patience.inMinutes} min on the '
            '${tier.label} window.',
            statusCode: 408);
      }
      await Future.delayed(wait);
      if (wait < maxPollInterval) wait *= 2;
      if (wait > maxPollInterval) wait = maxPollInterval;
      try {
        final next = await _get('/$id');
        // A failed look is not a failed request: keep the last state and look
        // again, until the deadline.
        if (next.statusCode >= 200 && next.statusCode < 300) {
          res = next;
          refusedLooks = 0;
        } else if (next.statusCode >= 400 &&
            next.statusCode < 500 &&
            next.statusCode != 429 &&
            ++refusedLooks >= 2) {
          // Refused, not busy: the answer cannot be collected (it was not
          // kept, say). Waiting out the patience would do that on every call.
          throw LlmException(
              'A queued request could not be collected '
              '(status ${next.statusCode}).',
              statusCode: next.statusCode);
        }
      } on LlmException catch (e) {
        if (e.statusCode != null) rethrow;
        // As above.
      }
    }
  }

  static String? _status(http.Response res) {
    if (res.statusCode < 200 || res.statusCode >= 300) return null;
    try {
      final json = jsonDecode(res.body);
      return json is Map ? json['status']?.toString() : null;
    } catch (_) {
      return null;
    }
  }

  Future<http.Response> _get(String path) async {
    final uri = Uri.parse('${responsesUrl(baseUrl)}$path');
    try {
      return await _client
          .get(uri, headers: {'Authorization': 'Bearer $apiKey'})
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
      // "You have no credits remaining" comes without the insufficient_quota
      // code (run v2-rated-2), so the message is checked too.
      if (error.code == 'insufficient_quota' ||
          isOutOfCredits(res.statusCode, error.message)) {
        quotaExhausted = true;
      }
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
      servedModel: json['model'] is String ? json['model'] as String : null,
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
