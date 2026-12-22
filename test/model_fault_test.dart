// "The model failed" must never be confused with "the provider failed".
//
// A model that runs out of output tokens, declines, or says nothing has made
// its OWN mistake: in the arena that is a forfeited turn, and the game is still
// rated. A provider outage says nothing about the model, and voids the game.
// Filing the first under the second is what threw away 6 of 10 games in the
// Sonnet 5 max-effort run — and it has to hold for EVERY provider, or play
// differs by provider under one harness.

import 'dart:convert';

import 'package:secret_agent_arena/ai/agents.dart';
import 'package:secret_agent_arena/ai/provider.dart';
import 'package:secret_agent_arena/ai/providers/openai_compatible.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../eval/src/arena/eval_sets.dart';
import '../eval/src/arena/harness.dart';
import '../eval/src/eval_anthropic_provider.dart';
import '../eval/src/eval_config.dart';
import '../eval/src/eval_openai_provider.dart';

/// An OpenAI-compatible provider whose server always answers with [choice].
OpenAiCompatibleProvider _openai(Map<String, dynamic> choice,
    {void Function()? onRequest}) {
  return OpenAiCompatibleProvider(
    baseUrl: 'http://test/v1',
    model: 'm',
    client: MockClient((req) async {
      onRequest?.call();
      return http.Response(
          jsonEncode({
            'choices': [choice]
          }),
          200,
          headers: {'content-type': 'application/json'});
    }),
  );
}

Future<LlmException> _failure(LlmProvider p) async {
  try {
    await p.complete([const ChatMessage.user('hi')]);
  } on LlmException catch (e) {
    return e;
  }
  fail('expected an LlmException');
}

void main() {
  group('OpenAI-compatible provider tags the model\'s own failures', () {
    test('cut off with an empty answer -> truncated', () async {
      final e = await _failure(_openai({
        'finish_reason': 'length',
        'message': {'content': '', 'reasoning_content': 'still thinking…'},
      }));
      expect(e.modelFault, ModelFault.truncated);
    });

    test('cut off with NULL content -> truncated (this used to void the game)',
        () async {
      final e = await _failure(_openai({
        'finish_reason': 'length',
        'message': {'content': null},
      }));
      expect(e.modelFault, ModelFault.truncated);
    });

    test('cut off mid-answer -> truncated, and a draft in the reasoning is '
        'NOT promoted to an answer', () async {
      final e = await _failure(_openai({
        'finish_reason': 'length',
        'message': {
          'content': '{"reasoning":"I will go with',
          'reasoning_content': 'maybe {"word":"DRAFT","count":2} … or not',
        },
      }));
      expect(e.modelFault, ModelFault.truncated);
    });

    test('hit the limit but the answer is complete -> a normal reply',
        () async {
      final r = await _openai({
        'finish_reason': 'length',
        'message': {'content': '{"word":"RIVER","count":2}'},
      }).complete([const ChatMessage.user('hi')]);
      expect(r.content, contains('RIVER'));
    });

    test('a refusal field, or a content filter -> refused', () async {
      expect(
          (await _failure(_openai({
            'finish_reason': 'stop',
            'message': {'content': null, 'refusal': 'I cannot help with that.'},
          })))
              .modelFault,
          ModelFault.refused);
      expect(
          (await _failure(_openai({
            'finish_reason': 'content_filter',
            'message': {'content': ''},
          })))
              .modelFault,
          ModelFault.refused);
    });

    test('nothing at all -> empty', () async {
      final e = await _failure(_openai({
        'finish_reason': 'stop',
        'message': {'content': null},
      }));
      expect(e.modelFault, ModelFault.empty);
    });

    test('a healthy reply is untouched, reasoning channel included', () async {
      final r = await _openai({
        'finish_reason': 'stop',
        'message': {
          'content': '{"word":"RIVER","count":2}',
          'reasoning_content': 'thinking',
        },
      }).complete([const ChatMessage.user('hi')]);
      expect(r.content, contains('RIVER'));
      expect(r.reasoning, 'thinking');
    });

    test('a real provider failure carries NO fault', () async {
      final down = OpenAiCompatibleProvider(
        baseUrl: 'http://test/v1',
        model: 'm',
        client: MockClient((req) async => http.Response('overloaded', 503)),
      );
      final e = await _failure(down);
      expect(e.modelFault, isNull);
      expect(e.statusCode, 503);
    });
  });

  group('Anthropic provider tags the model\'s own failures', () {
    const config = EvalConfig(
      id: 'opus5-high',
      label: 'Opus 5 · high',
      model: 'claude-opus-5',
      effortTier: 'high',
      effortParam: 'high',
      thinking: ThinkingMode.adaptive,
      budgetTokens: null,
      maxTokens: 64000,
      inputPricePerMTok: 5,
      outputPricePerMTok: 25,
    );

    /// One SSE exchange with the given thinking, answer text and stop reason.
    EvalAnthropicProvider anthropic(
        {String thinking = '', String text = '', required String stop}) {
      final events = [
        {'type': 'message_start', 'message': {'usage': {'input_tokens': 1}}},
        if (thinking.isNotEmpty)
          {
            'type': 'content_block_delta',
            'delta': {'type': 'thinking_delta', 'thinking': thinking}
          },
        if (text.isNotEmpty)
          {
            'type': 'content_block_delta',
            'delta': {'type': 'text_delta', 'text': text}
          },
        {
          'type': 'message_delta',
          'delta': {'stop_reason': stop},
          'usage': {'output_tokens': 1}
        },
      ];
      final body = events.map((e) => 'data: ${jsonEncode(e)}\n\n').join();
      return EvalAnthropicProvider(
        config: config,
        apiKey: 'k',
        maxRetries: 0,
        client: MockClient.streaming((req, _) async => http.StreamedResponse(
            Stream.value(utf8.encode(body)), 200)),
      );
    }

    test('all budget spent thinking -> truncated', () async {
      final e = await _failure(anthropic(thinking: 'hmm', stop: 'max_tokens'));
      expect(e.modelFault, ModelFault.truncated);
    });

    test('cut off MID-ANSWER -> truncated (was returned as a normal reply, '
        'letting a draft from the thinking text be played)', () async {
      final e = await _failure(anthropic(
          thinking: 'maybe {"word":"DRAFT","count":2}',
          text: '{"reasoning":"I will go wi',
          stop: 'max_tokens'));
      expect(e.modelFault, ModelFault.truncated);
    });

    test('hit the limit but the answer is complete -> a normal reply',
        () async {
      final r = await anthropic(
              text: '{"word":"RIVER","count":2}', stop: 'max_tokens')
          .complete([const ChatMessage.user('hi')]);
      expect(r.content, contains('RIVER'));
    });

    test('refusal -> refused; nothing at all -> empty', () async {
      expect(
          (await _failure(anthropic(text: 'partial', stop: 'refusal')))
              .modelFault,
          ModelFault.refused);
      expect((await _failure(anthropic(stop: 'end_turn'))).modelFault,
          ModelFault.empty);
    });
  });

  test('a model fault is not retried by the eval wrapper', () async {
    // It would only fail the same way; the agent's repair turn is the retry.
    var requests = 0;
    const config = EvalConfig(
      id: 'local',
      label: 'local',
      model: 'm',
      effortTier: 'local',
      effortParam: null,
      thinking: ThinkingMode.none,
      budgetTokens: null,
      maxTokens: 4000,
      inputPricePerMTok: 0,
      outputPricePerMTok: 0,
      kind: ProviderKind.openaiCompatible,
      baseUrl: 'http://test/v1',
    );
    final provider = EvalOpenAiProvider(
      config: config,
      maxRetries: 3,
      client: MockClient((req) async {
        requests++;
        return http.Response(
            jsonEncode({
              'choices': [
                {
                  'finish_reason': 'length',
                  'message': {'content': null}
                }
              ]
            }),
            200);
      }),
    );
    final e = await _failure(provider);
    expect(e.modelFault, ModelFault.truncated);
    expect(requests, 1);
  });

  group('eval providers and the requested token value', () {
    const config = EvalConfig(
      id: 'local',
      label: 'local',
      model: 'm',
      effortTier: 'local',
      effortParam: null,
      thinking: ThinkingMode.none,
      budgetTokens: null,
      maxTokens: 100,
      inputPricePerMTok: 0,
      outputPricePerMTok: 0,
      kind: ProviderKind.openaiCompatible,
      baseUrl: 'http://test/v1',
    );
    Future<int> sentMaxTokens({required bool honor}) async {
      late Map<String, dynamic> body;
      final p = EvalOpenAiProvider(
        config: config,
        honorRequestedMaxTokens: honor,
        client: MockClient((req) async {
          body = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(
              jsonEncode({
                'choices': [
                  {
                    'finish_reason': 'stop',
                    'message': {'content': '{}'}
                  }
                ]
              }),
              200);
        }),
      );
      await p.complete([const ChatMessage.user('hi')], maxTokens: 64000);
      return (body['max_tokens'] ?? body['max_completion_tokens']) as int;
    }

    test('legacy eval: the config wins over the agents\' ladder', () async {
      expect(await sentMaxTokens(honor: false), 100);
    });

    test('arena: what the harness asks for is what goes on the wire',
        () async {
      // Regression: the trace recorded 64000 while the wire carried 100.
      expect(await sentMaxTokens(honor: true), 64000);
    });
  });

  group('a draft in the thinking text is never played under the arena', () {
    final state = loadEvalSet('small-v1').boards.first.toState();

    LlmProvider thinksAloud() => _Fixed(const LlmResponse(
          content: 'Let me think about this some more.',
          reasoning: 'candidates… {"reasoning":"r","word":"ORCHARD","count":2}',
        ));

    test('arena prompts: rejected, not played', () async {
      final r = await SpymasterAgent(thinksAloud(), prompts: kHarnessV1.prompts)
          .generateClue(state, state.currentTeam);
      expect(r.failed, isTrue);
      expect(r.errorKind, AiErrorKind.output);
      expect(r.invalidOutputs.length, kHarnessV1.attemptsPerAction);
    });

    test('app prompts: still accepted (behaviour unchanged)', () async {
      final r = await SpymasterAgent(thinksAloud())
          .generateClue(state, state.currentTeam);
      expect(r.failed, isFalse);
      expect(r.clue!.word, 'ORCHARD');
    });

    test('the policy records it', () {
      expect(kHarnessV1.policy['answerFromReasoning'], isFalse);
    });
  });
}

class _Fixed implements LlmProvider {
  final LlmResponse reply;
  _Fixed(this.reply);
  @override
  String get displayName => 'fixed';
  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
          {double? temperature,
          int? maxTokens,
          Map<String, dynamic>? jsonSchema,
          String schemaName = 'response'}) async =>
      reply;
}
