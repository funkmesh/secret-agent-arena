// Covers the eval's OpenAI-compatible provider (LM Studio / llama-server):
// request shape, usage accounting from the raw body, and transient-failure
// retries.

import 'dart:convert';

import 'package:secret_agent_arena/ai/provider.dart';
import 'package:secret_agent_arena/ai/providers/openai_compatible.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../eval/src/eval_config.dart';
import '../eval/src/arena/provider_factory.dart' show providerQuotaExhausted;
import '../eval/src/eval_openai_provider.dart';
import '../eval/src/out_of_credits.dart';

EvalConfig _config() => const EvalConfig(
      id: 'gemma-local',
      label: 'Gemma (local) · test',
      model: 'stub-gemma',
      effortTier: 'local',
      effortParam: null,
      thinking: ThinkingMode.none,
      budgetTokens: null,
      maxTokens: 2000,
      inputPricePerMTok: 0,
      outputPricePerMTok: 0,
      kind: ProviderKind.openaiCompatible,
      baseUrl: 'http://127.0.0.1:9/v1', // never dialed — MockClient intercepts
    );

String _completion(String content) => jsonEncode({
      'choices': [
        {
          'message': {'role': 'assistant', 'content': content}
        }
      ],
      'usage': {'prompt_tokens': 100, 'completion_tokens': 25},
    });

void main() {
  test('sends Chat Completions request and accumulates usage', () async {
    late Map<String, dynamic> sent;
    final provider = EvalOpenAiProvider(
      config: _config(),
      client: MockClient((req) async {
        sent = jsonDecode(req.body) as Map<String, dynamic>;
        expect(req.url.toString(),
            'http://127.0.0.1:9/v1/chat/completions');
        return http.Response(_completion('{"word":"RIVER","count":2}'), 200);
      }),
    );

    final res = await provider.complete(
      [const ChatMessage.user('hi')],
      temperature: 0.7,
      jsonSchema: const {'type': 'object'},
    );
    expect(res.content, contains('RIVER'));
    expect(sent['model'], 'stub-gemma');
    expect(sent['temperature'], 0.7);
    expect(sent['response_format']?['type'], 'json_schema');

    await provider.complete([const ChatMessage.user('again')]);
    expect(provider.usage.calls, 2);
    expect(provider.usage.inputTokens, 200);
    expect(provider.usage.outputTokens, 50);
  });

  test('retries transient 503s then succeeds', () async {
    var attempts = 0;
    final provider = EvalOpenAiProvider(
      config: _config(),
      client: MockClient((req) async {
        attempts++;
        if (attempts < 3) {
          return http.Response('{"error":{"message":"loading model"}}', 503);
        }
        return http.Response(_completion('ok'), 200);
      }),
    );
    final res = await provider.complete([const ChatMessage.user('hi')]);
    expect(res.content, 'ok');
    expect(attempts, 3);
    expect(provider.usage.calls, 1); // only the successful call is counted
  });

  test('does not retry non-transient errors', () async {
    var attempts = 0;
    final provider = EvalOpenAiProvider(
      config: _config(),
      client: MockClient((req) async {
        attempts++;
        return http.Response('{"error":{"message":"bad request"}}', 400);
      }),
    );
    await expectLater(
        provider.complete([const ChatMessage.user('hi')]),
        throwsA(isA<LlmException>()));
    expect(attempts, 1);
  });

  test('a Gemini 402 (prepayment depleted) stops at once and stays stopped',
      () async {
    var attempts = 0;
    final provider = EvalOpenAiProvider(
      config: _config(),
      client: MockClient((req) async {
        attempts++;
        return http.Response(
            '[{"error":{"code":402,"message":"Your prepayment credits are '
            'depleted. Please go to AI Studio to manage your project."}}]',
            402);
      }),
    );
    await expectLater(provider.complete([const ChatMessage.user('hi')]),
        throwsA(isA<LlmException>()));
    expect(attempts, 1);
    expect(provider.quotaExhausted, isTrue);
    expect(providerQuotaExhausted(provider), isTrue);
    await expectLater(provider.complete([const ChatMessage.user('hi')]),
        throwsA(isA<LlmException>()));
    expect(attempts, 1); // later calls fail without going on the wire
  });

  test('a Gemini 429 rate limit is retried, not taken as out of credits',
      () async {
    var attempts = 0;
    final provider = EvalOpenAiProvider(
      config: _config(),
      client: MockClient((req) async {
        attempts++;
        if (attempts < 2) {
          return http.Response(
              '[{"error":{"code":429,"message":"You exceeded your current '
              'quota, please check your plan and billing details.",'
              '"status":"RESOURCE_EXHAUSTED"}}]',
              429);
        }
        return http.Response(_completion('ok'), 200);
      }),
    );
    expect((await provider.complete([const ChatMessage.user('hi')])).content,
        'ok');
    expect(provider.quotaExhausted, isFalse);
  });

  test('isOutOfCredits', () {
    expect(isOutOfCredits(402, ''), isTrue);
    expect(
        isOutOfCredits(429,
            'You have no credits remaining. Add credits to continue using the API.'),
        isTrue);
    expect(
        isOutOfCredits(429,
            'Your project is temporarily rate-limited to prevent exceeding its monthly spending cap. Please raise your project spend cap or wait before retrying.'),
        isTrue);
    expect(isOutOfCredits(429, 'You exceeded your current quota'), isFalse);
    expect(isOutOfCredits(503, 'overloaded'), isFalse);
  });

  test('gemma-local config reads endpoint/model from the environment', () {
    final c = gemmaLocalConfig();
    expect(c.kind, ProviderKind.openaiCompatible);
    expect(c.baseUrl, isNotEmpty);
    expect(c.inputPricePerMTok, 0);
    expect(configById('gemma-local')?.id, 'gemma-local');
  });

  test('qwen-local is a selectable local reasoning config', () {
    final c = qwenLocalConfig();
    expect(c.kind, ProviderKind.openaiCompatible);
    expect(c.baseUrl, contains('1235')); // its own port, alongside gemma on 1234
    expect(configById('qwen-local')?.id, 'qwen-local');
    // Without EVAL_QWEN_EFFORT set, no reasoning_effort is sent.
    expect(c.reasoningEffort, isNull);
  });

  test('reasoningEffort is forwarded as reasoning_effort in the request', () async {
    late Map<String, dynamic> sent;
    final cfg = const EvalConfig(
      id: 'gpt-oss-local',
      label: 'GPT-OSS (local)',
      model: 'gpt-oss-20b',
      effortTier: 'high',
      effortParam: null,
      thinking: ThinkingMode.none,
      budgetTokens: null,
      maxTokens: 2000,
      inputPricePerMTok: 0,
      outputPricePerMTok: 0,
      kind: ProviderKind.openaiCompatible,
      baseUrl: 'http://127.0.0.1:9/v1',
      reasoningEffort: 'high',
    );
    final provider = EvalOpenAiProvider(
      config: cfg,
      client: MockClient((req) async {
        sent = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(_completion('{"word":"X","count":1}'), 200);
      }),
    );
    await provider.complete([const ChatMessage.user('hi')]);
    expect(sent['reasoning_effort'], 'high');
    expect(sent['model'], 'gpt-oss-20b');
  });

  group('lineupConfig (mixed vs homogeneous teams)', () {
    final gemma = gemmaLocalConfig();
    final qwen = qwenLocalConfig();

    test('homogeneous lineup keeps the single model id', () {
      final l = lineupConfig(gemma, gemma);
      expect(l.id, gemma.id); // no '+' — detected as homogeneous downstream
      expect(l.label, gemma.label);
      expect(l.model, gemma.model);
    });

    test('mixed lineup encodes spymaster+operative and is priced at zero', () {
      final l = lineupConfig(qwen, gemma); // Qwen clues, Gemma guesses
      expect(l.id, '${qwen.id}+${gemma.id}');
      expect(l.id, contains('+'));
      expect(l.model, 'mixed');
      expect(l.inputPricePerMTok, 0);
      expect(l.outputPricePerMTok, 0);
      // Label names both roles so the standings are readable.
      expect(l.label, contains(qwen.label));
      expect(l.label, contains(gemma.label));
    });
  });

  group('adHocLocalConfig (local:<model-id>[@effort] CLI specs)', () {
    test('builds a config for an arbitrary server model id', () {
      final c = adHocLocalConfig('local:openai/gpt-oss-20b')!;
      expect(c.id, 'gpt-oss-20b'); // report-friendly short id
      expect(c.model, 'openai/gpt-oss-20b'); // exact id sent to the server
      expect(c.kind, ProviderKind.openaiCompatible);
      expect(c.baseUrl, isNotEmpty);
      expect(c.reasoningEffort, isNull);
      expect(c.inputPricePerMTok, 0);
    });

    test('an @effort suffix sets reasoning_effort and tags the id', () {
      final c = adHocLocalConfig('local:openai/gpt-oss-20b@high')!;
      expect(c.id, 'gpt-oss-20b-high');
      expect(c.model, 'openai/gpt-oss-20b');
      expect(c.reasoningEffort, 'high');
      expect(c.effortTier, 'high');
    });

    test('@tok<N> sets max_tokens; default is 4000', () {
      expect(adHocLocalConfig('local:google/gemma-4-12b')!.maxTokens, 4000);
      final c = adHocLocalConfig('local:google/gemma-4-12b@tok1500')!;
      expect(c.maxTokens, 1500);
    });

    test('rejects malformed specs', () {
      expect(adHocLocalConfig('local:'), isNull);
      expect(adHocLocalConfig('local:model@turbo'), isNull); // unknown effort
      expect(adHocLocalConfig('local:model@tok0'), isNull); // non-positive tok
      expect(adHocLocalConfig('local:model@tokx'), isNull); // non-numeric tok
      expect(adHocLocalConfig('gemma-local'), isNull); // not a local: spec
    });

    test('@noschema flag disables structured output, alone or with effort',
        () {
      final plain = adHocLocalConfig('local:openai/gpt-oss-20b@noschema')!;
      expect(plain.noSchema, isTrue);
      expect(plain.id, 'gpt-oss-20b-noschema');
      expect(plain.outputConstraint, contains('prompt-only'));

      final both = adHocLocalConfig('local:openai/gpt-oss-20b@low@noschema')!;
      expect(both.noSchema, isTrue);
      expect(both.reasoningEffort, 'low');
      expect(both.id, 'gpt-oss-20b-low-noschema');
      // Order-independent.
      final flipped =
          adHocLocalConfig('local:openai/gpt-oss-20b@noschema@low')!;
      expect(flipped.id, both.id);

      // Default stays schema-on.
      expect(adHocLocalConfig('local:m')!.noSchema, isFalse);
    });
  });

  test('noSchema config omits response_format from the request', () async {
    late Map<String, dynamic> sent;
    final cfg = adHocLocalConfig('local:openai/gpt-oss-20b@noschema')!;
    final provider = EvalOpenAiProvider(
      config: cfg,
      client: MockClient((req) async {
        sent = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(_completion('{"word":"X","count":1}'), 200);
      }),
    );
    await provider.complete(
      [const ChatMessage.user('hi')],
      jsonSchema: const {'type': 'object'}, // agent still passes one
    );
    // The schema the agent supplied must NOT reach the wire.
    expect(sent.containsKey('response_format'), isFalse);
  });

  test('timeout falls back to the default when the env var is absent/bogus',
      () {
    // A slow local reasoner (Gemma: ~168s/call) needs a raised deadline;
    // exceeding it aborts a whole game, so a malformed override must never
    // silently shrink it.
    expect(EvalOpenAiProvider.resolveTimeout(),
        EvalOpenAiProvider.defaultTimeout);
    expect(EvalOpenAiProvider.defaultTimeout, const Duration(seconds: 300));
  });

  test('rescues a JSON answer stranded in the reasoning channel', () async {
    // Qwen3.5 on LM Studio leaves `content` empty and files the whole answer
    // under `reasoning_content`; without the rescue every trace records an
    // empty answer even though play was fine.
    final body = jsonEncode({
      'choices': [
        {
          'message': {
            'role': 'assistant',
            'content': '',
            'reasoning_content':
                'Let me think... the best clue is {"word":"RIVER","count":2}',
          }
        }
      ],
      'usage': {'prompt_tokens': 10, 'completion_tokens': 5},
    });
    final provider = EvalOpenAiProvider(
      config: _config(),
      client: MockClient((req) async => http.Response(body, 200)),
    );
    final res = await provider.complete([const ChatMessage.user('hi')]);
    // The answer channel now carries the JSON, so downstream reporting shows
    // the real answer instead of an empty string.
    expect(res.content, contains('RIVER'));
    expect(res.content.trim().startsWith('{'), isTrue);
    // The reasoning channel is preserved.
    expect(res.reasoning, contains('Let me think'));
  });

  test('the config budget overrides the agent ask in BOTH directions',
      () async {
    late Map<String, dynamic> sent;
    final provider = EvalOpenAiProvider(
      config: _config(), // maxTokens: 2000
      client: MockClient((req) async {
        sent = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(_completion('{"word":"X","count":1}'), 200);
      }),
    );
    // Asking for MORE than the config allows must not let a verbose local
    // model run past its budget...
    await provider.complete([const ChatMessage.user('hi')], maxTokens: 8000);
    expect(sent['max_tokens'], 2000);

    // ...and asking for LESS must not starve a model that needs the room.
    // The agents' first repair rung is 4k, which truncated Gemma (needs
    // ~7.7k) twice per turn before the ladder finally reached its budget.
    await provider.complete([const ChatMessage.user('hi')], maxTokens: 512);
    expect(sent['max_tokens'], 2000);
  });

  group('output tokens', () {
    test('count reasoning a provider leaves out of completion_tokens',
        () async {
      // Gemini's OpenAI-compatible endpoint: thinking shows up only in
      // total_tokens (run ci-gemini-smoke-1 recorded 57 on an 87-second call).
      final provider = EvalOpenAiProvider(
        config: _config(),
        client: MockClient((req) async => http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {'role': 'assistant', 'content': '{"word":"TEA"}'}
                }
              ],
              'usage': {
                'prompt_tokens': 1123,
                'completion_tokens': 57,
                'total_tokens': 9180,
              },
            }),
            200)),
      );
      final res = await provider.complete([const ChatMessage.user('hi')]);
      expect(res.outputTokens, 8057);
      expect(provider.usage.outputTokens, 8057);
    });

    test('are unchanged where completion_tokens already includes reasoning',
        () {
      expect(
          OpenAiCompatibleProvider.outputTokensFrom(const {
            'prompt_tokens': 100,
            'completion_tokens': 25,
            'total_tokens': 125,
          }),
          25);
      expect(
          OpenAiCompatibleProvider.outputTokensFrom(
              const {'prompt_tokens': 100, 'completion_tokens': 25}),
          25);
      expect(OpenAiCompatibleProvider.outputTokensFrom(const {}), isNull);
    });
  });
}
