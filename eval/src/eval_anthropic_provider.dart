// Anthropic provider for the eval harness.
//
// Purpose-built (rather than reusing lib/ai/providers/anthropic.dart) so it can:
//   * apply per-config reasoning effort (output_config.effort / extended thinking),
//   * omit `temperature` (Opus 4.8 rejects it; thinking models don't want it),
//   * track cumulative token usage for cost reporting,
//   * retry on rate-limit / overload (429 / 5xx) for unattended CI runs.
//
// Requests are **streamed** (SSE). High-effort configs think for many minutes;
// a non-streaming POST holds one silent connection open the whole time, which
// the API terminates ("Connection reset by peer") or the client's own
// whole-request timeout kills first. The Jul 10 tournament lost every
// Sonnet 4.6 · high game to exactly those two failures. With streaming the
// connection carries a steady event trickle, so [timeout] can be an *idle*
// timeout between events — generation can take arbitrarily long while a truly
// dead connection still fails fast.
//
// It implements the same LlmProvider interface the app's agents already use, so
// the eval exercises the EXACT prompts + validation + fallback logic the app
// ships with.

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:secret_agent_arena/ai/prompts.dart';
import 'package:secret_agent_arena/ai/provider.dart';
import 'package:http/http.dart' as http;

import 'anthropic_credentials.dart';
import 'eval_config.dart';

/// Running token totals for one config (summed across every API call).
class UsageTotals {
  int inputTokens = 0;
  int outputTokens = 0;
  int cacheReadTokens = 0;
  int cacheWriteTokens = 0;
  int calls = 0;

  /// Cumulative wall-clock spent inside model calls for this config. Games run
  /// concurrently, so this is *model time*, not run wall-clock: it is the right
  /// number for "how slow is this model per call/token", and it sums across
  /// parallel games rather than tracking the clock on the wall.
  int latencyMs = 0;

  void add(Map<String, dynamic> usage, {int latencyMs = 0}) {
    calls++;
    this.latencyMs += latencyMs;
    inputTokens += (usage['input_tokens'] as num?)?.toInt() ?? 0;
    outputTokens += (usage['output_tokens'] as num?)?.toInt() ?? 0;
    cacheReadTokens += (usage['cache_read_input_tokens'] as num?)?.toInt() ?? 0;
    cacheWriteTokens +=
        (usage['cache_creation_input_tokens'] as num?)?.toInt() ?? 0;
  }

  /// List-price cost: every input token at the input rate, cached or not.
  /// What a run is billed can be lower; the cache counts are kept so that can
  /// be worked out.
  double costUsd(EvalConfig c) =>
      (inputTokens + cacheReadTokens + cacheWriteTokens) / 1e6 *
          c.inputPricePerMTok +
      outputTokens / 1e6 * c.outputPricePerMTok;

  Map<String, dynamic> toJson() => {
        'calls': calls,
        'inputTokens': inputTokens,
        'outputTokens': outputTokens,
        'cacheReadTokens': cacheReadTokens,
        'cacheWriteTokens': cacheWriteTokens,
        'latencyMs': latencyMs,
      };
}

class EvalAnthropicProvider implements LlmProvider {
  final EvalConfig config;

  /// What signs each request: an API key, or a federated access token that is
  /// refreshed as the run goes. See anthropic_credentials.dart.
  final AnthropicCredentials credentials;
  final String baseUrl;
  final String apiVersion;
  final int maxRetries;

  /// When true, a non-null `maxTokens` passed to [complete] is what goes on
  /// the wire. The legacy eval leaves this off on purpose: there the agents ask
  /// for a growing 4k/6k/8k ladder and the config's budget must win. The arena
  /// turns it on, because its harness already passes the config's value and the
  /// trace must report what was really sent.
  final bool honorRequestedMaxTokens;

  /// Max silence between SSE events (and for the response headers to arrive) —
  /// NOT a cap on total generation time. See the file header.
  final Duration timeout;
  final http.Client _client;

  /// Set when the API reports the workspace's hard spend cap is exhausted
  /// (HTTP 429 "You have reached your specified API usage limits ...").
  /// Unlike a rate limit this cannot recover within a run, so the runner
  /// checks it to abort remaining games instead of playing them all to
  /// guaranteed errors — that failure mode is what turned the Jul 10 run's
  /// last 60 games into garbage.
  bool quotaExhausted = false;

  /// Cumulative usage across all calls made through this provider.
  final UsageTotals usage = UsageTotals();

  /// How long a cached system prompt lives: null for the API's five minutes,
  /// or `1h`. Five minutes is enough when a config's calls are a minute or so
  /// apart, as they are against standard-tier opponents; an opponent on a
  /// slow discounted tier can stretch the gap past it.
  final String? cacheTtl;

  /// Hashes of the system prompts already sent (see the request body).
  final Set<int> _sentBefore = {};

  /// Pass [credentials], or [apiKey] as shorthand for a plain API key.
  EvalAnthropicProvider({
    required this.config,
    String? apiKey,
    AnthropicCredentials? credentials,
    this.baseUrl = 'https://api.anthropic.com',
    this.apiVersion = '2023-06-01',
    this.maxRetries = 5,
    this.honorRequestedMaxTokens = false,
    this.timeout = const Duration(seconds: 120),
    this.cacheTtl,
    http.Client? client,
  })  : assert((apiKey == null) != (credentials == null),
            'pass exactly one of apiKey and credentials'),
        credentials = credentials ?? ApiKeyCredentials(apiKey!),
        _client = client ?? http.Client();

  @override
  String get displayName => 'Anthropic · ${config.label}';

  @override
  Future<LlmResponse> complete(
    List<ChatMessage> messages, {
    double? temperature, // intentionally ignored — see file header
    int? maxTokens, // see [honorRequestedMaxTokens]
    Map<String, dynamic>? jsonSchema, // not used; prompt-driven JSON
    String schemaName = 'response',
  }) async {
    final systemParts = messages
        .where((m) => m.role == ChatRole.system)
        .map((m) => m.content)
        .toList();
    final system = systemParts.isEmpty ? null : systemParts.join('\n\n');
    final turns = [
      for (final m in messages.where((m) => m.role != ChatRole.system))
        {
          'role': m.role == ChatRole.assistant ? 'assistant' : 'user',
          'content': m.content,
        }
    ];

    final body = <String, dynamic>{
      'model': config.model,
      'max_tokens': honorRequestedMaxTokens && maxTokens != null
          ? maxTokens
          : config.maxTokens,
      'stream': true,
      'messages': turns,
      // A system prompt this provider has sent before is marked cacheable, so
      // later calls read it at the cache rate. This changes the bill, not the
      // prompt: an unmarked prompt goes as the plain string it always was.
      //
      // Only a REPEATED prompt is marked, because writing to the cache costs
      // more than a plain read. Harness v2's system prompt is the same all
      // run, so it is marked from its second call on; harness v1's carries
      // the position, never repeats, and is never marked. A model whose
      // minimum cacheable length the prompt does not reach ignores the marker.
      if (system != null)
        'system': _sentBefore.add(system.hashCode)
            ? system
            : [
                {
                  'type': 'text',
                  'text': system,
                  'cache_control': {
                    'type': 'ephemeral',
                    'ttl': ?cacheTtl,
                  },
                }
              ],
    };

    if (config.effortParam != null) {
      body['output_config'] = {'effort': config.effortParam};
    }
    switch (config.thinking) {
      case ThinkingMode.adaptive:
        // `display` is visibility only — thinking happens and is billed the
        // same either way. The default on Opus 5 / Sonnet 5 / Fable / Opus
        // 4.7+ is "omitted", which returns EMPTY thinking text; ask for the
        // readable summary so game traces can show it. (The raw chain of
        // thought is never returned by any model.)
        body['thinking'] = {'type': 'adaptive', 'display': 'summarized'};
        break;
      case ThinkingMode.enabled:
        body['thinking'] = {
          'type': 'enabled',
          'budget_tokens': config.budgetTokens,
        };
        break;
      case ThinkingMode.none:
        break;
    }
    // No `temperature`: Opus 4.8 rejects it (400) and thinking modes forbid it.

    final uri = Uri.parse('${_trim(baseUrl)}/v1/messages');
    final encoded = jsonEncode(body);

    LlmException? lastError;
    var reauthenticated = false;
    for (var attempt = 0; attempt <= maxRetries; attempt++) {
      // Asked for on every attempt: a federated token is refreshed shortly
      // before it expires, and a run outlives many of them.
      final Map<String, String> auth;
      try {
        auth = await credentials.headers();
      } on LlmException catch (e) {
        // No credential, so no request. A refusal will not change on a retry;
        // a network failure might.
        lastError = e;
        if (!_retryable(e.statusCode) || attempt == maxRetries) rethrow;
        await _backoff(attempt, null);
        continue;
      }

      http.StreamedResponse res;
      try {
        final request = http.Request('POST', uri)
          ..headers.addAll({
            'Content-Type': 'application/json',
            'Accept': 'text/event-stream',
            'anthropic-version': apiVersion,
            ...auth,
          })
          ..body = encoded;
        res = await _client.send(request).timeout(timeout);
      } catch (e) {
        lastError = LlmException('Request to $uri failed: $e');
        await _backoff(attempt, null);
        continue;
      }

      if (res.statusCode >= 200 && res.statusCode < 300) {
        try {
          return await _consumeStream(res);
        } on LlmException catch (e) {
          // Mid-stream API error event (overloaded, api_error, …) or the idle
          // timeout tripping between events. Retry the transient ones.
          lastError = e;
          if (!_retryable(e.statusCode) || attempt == maxRetries) rethrow;
          await _backoff(attempt, null);
          continue;
        } catch (e) {
          // Transport failure mid-stream (socket closed, decode error, idle
          // timeout) — retryable like any connection error.
          lastError = LlmException('Streaming from $uri failed: $e');
          if (attempt == maxRetries) throw lastError;
          await _backoff(attempt, null);
          continue;
        }
      }

      final errorBody = await _readBody(res);
      final message = _errorMessage(errorBody);
      lastError = LlmException(message, statusCode: res.statusCode);

      // A 401 on a refreshable credential usually means the token expired
      // between being handed out and reaching the API. Get a new one and try
      // once more; a second 401 is a real refusal.
      if (res.statusCode == 401 &&
          !reauthenticated &&
          attempt < maxRetries &&
          credentials.invalidate(auth)) {
        reauthenticated = true;
        continue;
      }

      // The workspace's hard spend cap is NOT transient — it won't clear until
      // the next billing window, so retrying just burns time. It is matched on
      // any 4xx, not only 429: run ci-openai-claude-2 (2026-09-26) hit the
      // cap on a non-429 status, the flag stayed down, and the runner went on
      // to void 43 games one by one instead of skipping them.
      if (res.statusCode >= 400 &&
          res.statusCode < 500 &&
          _isQuotaExhausted(message)) {
        quotaExhausted = true;
        throw lastError;
      }

      // Retry transient failures; surface everything else for the agent to
      // handle (retry-once-then-fallback) so a bad model can't deadlock a game.
      if (!_retryable(res.statusCode) || attempt == maxRetries) {
        throw lastError;
      }
      final retryAfter = int.tryParse(res.headers['retry-after'] ?? '');
      await _backoff(attempt, retryAfter);
    }
    throw lastError ?? LlmException('Request failed after retries.');
  }

  static bool _retryable(int? status) =>
      status == null || // transport-level / mid-stream failure, no HTTP status
      status == 429 ||
      status == 500 ||
      status == 502 ||
      status == 503 ||
      status == 529;

  /// The billing-cap 429 ("You have reached your specified API usage limits.
  /// You will regain access on `<date>`...") vs an ordinary rate limit.
  static bool _isQuotaExhausted(String message) {
    final m = message.toLowerCase();
    return m.contains('usage limits') || m.contains('regain access');
  }

  /// Reads the SSE stream into an [LlmResponse], enforcing [timeout] as the
  /// max silence *between* events rather than on the whole generation.
  Future<LlmResponse> _consumeStream(http.StreamedResponse res) async {
    final startedAt = DateTime.now();
    final text = StringBuffer();
    final thinking = StringBuffer();
    final rawEvents = StringBuffer();
    final usageJson = <String, dynamic>{};
    String? servedModel;
    String? stopReason;

    final lines = res.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .timeout(timeout); // default onTimeout: error the stream

    await for (final line in lines) {
      if (!line.startsWith('data:')) continue;
      final payload = line.substring(5).trim();
      if (payload.isEmpty) continue;
      final event = jsonDecode(payload) as Map<String, dynamic>;
      rawEvents.writeln(payload);
      switch (event['type']) {
        case 'message_start':
          final message = event['message'] as Map?;
          final u = message?['usage'];
          if (u is Map) usageJson.addAll(u.cast<String, dynamic>());
          if (message?['model'] is String) servedModel = message!['model'] as String;
          break;
        case 'content_block_delta':
          final delta = event['delta'];
          if (delta is Map) {
            if (delta['type'] == 'text_delta') {
              text.write(delta['text'] ?? '');
            } else if (delta['type'] == 'thinking_delta') {
              thinking.write(delta['thinking'] ?? '');
            }
          }
          break;
        case 'message_delta':
          final delta = event['delta'];
          if (delta is Map && delta['stop_reason'] != null) {
            stopReason = delta['stop_reason'] as String?;
          }
          final u = event['usage'];
          if (u is Map) usageJson.addAll(u.cast<String, dynamic>());
          break;
        case 'error':
          final err = event['error'];
          final type = err is Map ? err['type']?.toString() : null;
          final msg = err is Map
              ? (err['message']?.toString() ?? err.toString())
              : 'Unknown stream error.';
          // Map stream error types onto the HTTP codes the retry logic knows.
          final status = switch (type) {
            'overloaded_error' => 529,
            'api_error' => 500,
            'rate_limit_error' => 429,
            _ => null,
          };
          throw LlmException('Stream error ($type): $msg',
              statusCode: status ?? 400);
      }
    }

    usage.add(usageJson,
        latencyMs: DateTime.now().difference(startedAt).inMilliseconds);

    // Semantic failures on a successful HTTP exchange: statusCode 200 marks
    // them non-retryable here — the agent layer re-samples with a fresh call.
    if (stopReason == 'refusal') {
      // Safety-classifier decline (Fable/Opus 5): any partial text is not an
      // answer, and "Empty content" would misattribute the cause in reports.
      throw LlmException('Model refused the request (stop_reason: refusal).',
          statusCode: 200, modelFault: ModelFault.refused);
    }
    if (text.isEmpty && thinking.isEmpty) {
      throw LlmException(
          stopReason == 'max_tokens'
              ? 'Response hit max_tokens (${config.maxTokens}) with no output.'
              : 'Empty content in response.',
          statusCode: 200,
          modelFault: stopReason == 'max_tokens'
              ? ModelFault.truncated
              : ModelFault.empty);
    }
    // Cut off, not merely empty: a PARTIAL answer is still not an answer. Without
    // this, a truncated reply came back as a normal one, the agent found no
    // JSON in it, fell back to the thinking text, and could play a clue the
    // model had only floated while deliberating.
    if (stopReason == 'max_tokens' &&
        Prompts.extractJson(text.toString()) == null) {
      // All budget went to thinking; the answer never started. Surfaced as an
      // explicit error so the agent's re-sample is visible in logs rather than
      // a silent parse failure.
      throw LlmException(
          'Response hit max_tokens (${config.maxTokens}) while still thinking '
          '— no answer text was produced.',
          statusCode: 200,
          modelFault: ModelFault.truncated);
    }
    int? tokens(String key) => (usageJson[key] as num?)?.toInt();
    final input = [
      tokens('input_tokens'),
      tokens('cache_read_input_tokens'),
      tokens('cache_creation_input_tokens'),
    ].whereType<int>();
    return LlmResponse(
      content: text.toString(),
      reasoning: thinking.isEmpty ? null : thinking.toString(),
      raw: rawEvents.toString(),
      inputTokens: input.isEmpty ? null : input.reduce((a, b) => a + b),
      outputTokens: tokens('output_tokens'),
      cachedInputTokens: tokens('cache_read_input_tokens'),
      cacheWriteTokens: tokens('cache_creation_input_tokens'),
      serviceTier: usageJson['service_tier'] is String
          ? usageJson['service_tier'] as String
          : null,
      servedModel: servedModel,
    );
  }

  Future<String> _readBody(http.StreamedResponse res) async {
    try {
      return await res.stream.bytesToString().timeout(timeout);
    } catch (_) {
      return '';
    }
  }

  Future<void> _backoff(int attempt, int? retryAfterSeconds) async {
    final base = retryAfterSeconds != null
        ? Duration(seconds: retryAfterSeconds)
        : Duration(milliseconds: (500 * pow(2, attempt)).toInt());
    final jitter = Duration(milliseconds: Random().nextInt(400));
    await Future.delayed(base + jitter);
  }

  static String _trim(String url) =>
      url.endsWith('/') ? url.substring(0, url.length - 1) : url;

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
