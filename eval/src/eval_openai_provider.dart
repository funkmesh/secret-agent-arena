// OpenAI-compatible provider for the eval harness — LM Studio, llama.cpp
// (llama-server), Ollama, vLLM, or any endpoint speaking Chat Completions.
//
// Wraps the app's OpenAiCompatibleProvider (same request shape, JSON-schema
// constrained decoding, and response parsing the UI uses) and adds what the
// eval needs on top: retry on transient failures for unattended runs, and
// cumulative token-usage tracking parsed from the raw response body.

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:secret_agent_arena/ai/prompts.dart';
import 'package:secret_agent_arena/ai/provider.dart';
import 'package:secret_agent_arena/ai/providers/openai_compatible.dart';
import 'package:http/http.dart' as http;

import 'eval_anthropic_provider.dart' show UsageTotals;
import 'eval_config.dart';
import 'out_of_credits.dart';

class EvalOpenAiProvider implements LlmProvider {
  final EvalConfig config;
  final OpenAiCompatibleProvider _inner;
  final int maxRetries;

  /// See [EvalAnthropicProvider.honorRequestedMaxTokens].
  final bool honorRequestedMaxTokens;

  /// When true, no `max_tokens` field is sent at all — for providers that name
  /// the limit differently (e.g. `max_completion_tokens`), where the caller
  /// supplies it through [extraBody] instead.
  final bool omitMaxTokens;

  /// False for a discounted-tier provider: a call that timed out there goes
  /// to the standard tier instead of waiting out another timeout.
  final bool retryTransportErrors;

  /// Cumulative usage across all calls made through this provider.
  final UsageTotals usage = UsageTotals();

  /// Set once the account has run out of credits (see [isOutOfCredits]).
  /// Every later call fails at once, and the arena runner stops starting
  /// games instead of voiding them one by one.
  bool quotaExhausted = false;

  /// Per-request timeout. Defaults to [defaultTimeout], overridable with
  /// `EVAL_LOCAL_TIMEOUT_SEC` — a big slow local reasoner needs a bigger one
  /// (see [defaultTimeout]).
  static Duration resolveTimeout() {
    final raw = Platform.environment['EVAL_LOCAL_TIMEOUT_SEC'];
    final secs = raw == null ? null : int.tryParse(raw);
    if (secs == null || secs <= 0) return defaultTimeout;
    return Duration(seconds: secs);
  }

  /// CPU servers serialize requests; a queued call can far exceed the app's
  /// interactive 90s default without anything being wrong.
  ///
  /// This is a *hard* per-call deadline: exceeding it raises an api-kind error,
  /// which the runner treats as "the provider is down" and ABORTS the game.
  /// Measured: Gemma-4-12B averages ~168s per call on an M4 Max and a single
  /// spymaster clue occasionally passes 300s, which silently cost a whole game
  /// in the 2026-07-20 slice. Raise it via EVAL_LOCAL_TIMEOUT_SEC for runs
  /// involving a slow local reasoner rather than accepting aborted games.
  static const Duration defaultTimeout = Duration(seconds: 300);

  EvalOpenAiProvider({
    required this.config,
    String? apiKey,
    this.maxRetries = 5,
    this.honorRequestedMaxTokens = false,
    this.omitMaxTokens = false,
    this.retryTransportErrors = true,
    Map<String, dynamic>? extraBody,
    http.Client? client,
    Duration? timeout,
  }) : _inner = OpenAiCompatibleProvider(
          baseUrl: config.baseUrl ?? 'http://127.0.0.1:1234/v1',
          model: config.model,
          apiKey: apiKey,
          label: 'eval',
          timeout: timeout ?? resolveTimeout(),
          // Vary a local reasoning model's effort per request (GPT-OSS accepts
          // reasoning_effort; harmless for models that ignore it).
          // A caller-supplied body (the arena's provider registry) replaces
          // the default, which knows only the OpenAI-style effort field.
          extraBody: extraBody ??
              (config.reasoningEffort != null
                  ? {'reasoning_effort': config.reasoningEffort}
                  : null),
          client: client,
        );

  @override
  String get displayName => 'OpenAI-compatible · ${config.label}';

  @override
  Future<LlmResponse> complete(
    List<ChatMessage> messages, {
    double? temperature,
    int? maxTokens,
    Map<String, dynamic>? jsonSchema,
    String schemaName = 'response',
  }) async {
    if (quotaExhausted) {
      throw LlmException('${config.id}: the account is out of credits.',
          statusCode: 402);
    }
    LlmException? lastError;
    for (var attempt = 0; attempt <= maxRetries; attempt++) {
      final startedAt = DateTime.now();
      try {
        final res = await _inner.complete(
          messages,
          temperature: temperature,
          // The config's budget is AUTHORITATIVE for local models — the
          // agents' escalating per-attempt ask (4k -> 6k -> 8k) is ignored.
          //
          // That ladder exists to rescue a model that truncated mid-thought,
          // but for a slow local reasoner it is actively harmful in both
          // directions. Measured on Gemma-4-12B (needs ~7.7k tokens for one
          // clue): the ladder's first rung is 4k, so every turn truncated
          // twice — two dead ~4-minute calls — before the third attempt was
          // finally allowed enough room. Meanwhile an unbounded ask lets a
          // verbose model generate to whatever cap it is handed.
          //
          // A single fixed budget fixes both: `@tok<N>` means "this config
          // gets exactly N tokens per call", so a model that needs room has
          // it from the first attempt and one that would ramble is bounded.
          maxTokens: omitMaxTokens
              ? null
              : (honorRequestedMaxTokens && maxTokens != null
                  ? maxTokens
                  : config.maxTokens),
          // noSchema: skip structured output for engines where constrained
          // decoding garbles the response (Harmony-format models; see
          // EvalConfig.noSchema) — the prompt still demands JSON and the
          // agents validate/repair client-side.
          jsonSchema: config.noSchema ? null : jsonSchema,
          schemaName: schemaName,
        );
        _recordUsage(res.raw,
            DateTime.now().difference(startedAt).inMilliseconds);
        return _rescueAnswerFromReasoning(res);
      } on LlmException catch (e) {
        lastError = e;
        final status = e.statusCode;
        if (status != 200 && isOutOfCredits(status, e.message)) {
          quotaExhausted = true;
          stderr.writeln('[${config.id}] out of credits: ${e.message.replaceAll(RegExp(r'\s+'), ' ')}');
          rethrow;
        }
        // Retry connection failures and transient server errors; local
        // servers briefly 503 while a model is loading.
        final retryable = status == null
            ? retryTransportErrors
            : status == 429 ||
            (status >= 500 && status < 600);
        // A game writes no record until it ends, so a call that fails and is
        // retried was invisible: gemini-4-carbon held one game for 95 minutes
        // (run ci-gemini-smoke-1) with nothing in the log to say why. Model
        // faults (status 200) are the harness's to report, not noise for here.
        if (status != 200) {
          final secs = DateTime.now().difference(startedAt).inSeconds;
          final text = e.message.replaceAll(RegExp(r'\s+'), ' ');
          stderr.writeln('[${config.id}] call failed after ${secs}s '
              '(attempt ${attempt + 1}/${maxRetries + 1}, '
              'status ${status ?? 'none'}'
              '${retryable && attempt < maxRetries ? ', retrying' : ''}): '
              '${text.length > 300 ? text.substring(0, 300) : text}');
        }
        if (!retryable || attempt == maxRetries) rethrow;
        final backoff =
            Duration(milliseconds: (500 * pow(2, attempt)).toInt()) +
                Duration(milliseconds: Random().nextInt(400));
        await Future.delayed(backoff);
      }
    }
    throw lastError ?? LlmException('Request failed after retries.');
  }

  /// Some local reasoning models emit their whole answer inside the reasoning
  /// channel and leave `content` empty. Measured with Qwen3.5-9B on LM Studio:
  /// its chat template opens `<think>` and, under schema-constrained decoding,
  /// the model goes straight to the JSON without ever closing the block — so
  /// the server files a perfectly good answer under `reasoning_content` and
  /// returns `content: ""` on *every* call.
  ///
  /// The agents already fall back to parsing the reasoning channel, so play was
  /// never affected — but everything downstream that reports the answer
  /// verbatim (traces, invalid-output records) recorded an empty string, which
  /// reads as "the model returned nothing". Promote the JSON so the answer a
  /// config is judged on is the answer the reports show. The reasoning channel
  /// is left intact.
  LlmResponse _rescueAnswerFromReasoning(LlmResponse res) {
    if (res.content.trim().isNotEmpty) return res;
    final reasoning = res.reasoning;
    if (reasoning == null || reasoning.trim().isEmpty) return res;
    final json = Prompts.extractJson(reasoning, preferLast: true);
    if (json == null) return res;
    return LlmResponse(
      content: jsonEncode(json),
      reasoning: reasoning,
      raw: res.raw,
      inputTokens: res.inputTokens,
      outputTokens: res.outputTokens,
      cachedInputTokens: res.cachedInputTokens,
      cacheWriteTokens: res.cacheWriteTokens,
      serviceTier: res.serviceTier,
      servedModel: res.servedModel,
    );
  }

  void _recordUsage(String rawBody, int latencyMs) {
    if (rawBody.isEmpty) {
      usage.add(const {}, latencyMs: latencyMs);
      return;
    }
    try {
      final json = jsonDecode(rawBody);
      final u = json is Map ? json['usage'] : null;
      if (u is Map) {
        usage.add({
          'input_tokens': u['prompt_tokens'] ?? 0,
          'output_tokens': OpenAiCompatibleProvider.outputTokensFrom(u) ?? 0,
        }, latencyMs: latencyMs);
      } else {
        usage.add(const {}, latencyMs: latencyMs);
      }
    } catch (_) {
      usage.add(const {}, latencyMs: latencyMs);
    }
  }
}
