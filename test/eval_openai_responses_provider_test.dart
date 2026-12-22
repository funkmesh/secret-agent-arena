// Covers the OpenAI Responses API provider the arena's `openai` registry entry
// plays through: request shape, where the reasoning summary is read from, the
// model-fault mapping, usage, retries and the quota wall.
//
// The fixtures follow the documented Responses shape. No live call has been
// made through this provider yet; the first smoke game is what confirms it.

import 'dart:convert';

import 'package:secret_agent_arena/ai/provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../eval/src/arena/providers.dart';
import '../eval/src/eval_openai_responses_provider.dart';

const _answer = '{"reasoning":"RIVER links two.","word":"RIVER","count":2}';

Map<String, dynamic> _reply({
  String status = 'completed',
  String? incomplete,
  List<Map<String, dynamic>>? output,
}) =>
    {
      'id': 'resp_test',
      'object': 'response',
      'model': 'gpt-6-sol-2026-08-01',
      'status': status,
      if (incomplete != null) 'incomplete_details': {'reason': incomplete},
      'output': output ??
          [
            {
              'type': 'reasoning',
              'id': 'rs_1',
              'summary': [
                {'type': 'summary_text', 'text': 'Look for a two-word link.'},
                {'type': 'summary_text', 'text': 'RIVER avoids the assassin.'},
              ],
            },
            {
              'type': 'message',
              'id': 'msg_1',
              'role': 'assistant',
              'status': 'completed',
              'content': [
                {'type': 'output_text', 'text': _answer, 'annotations': []}
              ],
            },
          ],
      'usage': {
        'input_tokens': 900,
        'input_tokens_details': {'cached_tokens': 600},
        'output_tokens': 4000,
        'output_tokens_details': {'reasoning_tokens': 3950},
        'total_tokens': 4900,
      },
    };

EvalOpenAiResponsesProvider _provider(
  Future<http.Response> Function(http.Request) handler, {
  String spec = 'openai:gpt-6-sol@high',
}) =>
    EvalOpenAiResponsesProvider(
      config: registryConfig(spec)!,
      apiKey: 'PLACEHOLDER',
      baseUrl: 'https://api.openai.com/v1',
      client: MockClient(handler),
    );

Future<LlmException> _failure(EvalOpenAiResponsesProvider p) async {
  try {
    await p.complete([const ChatMessage.user('hi')]);
  } on LlmException catch (e) {
    return e;
  }
  fail('expected an LlmException');
}

void main() {
  test('sends the Responses request, reads answer, summary and usage',
      () async {
    late Map<String, dynamic> sent;
    final p = _provider((req) async {
      sent = jsonDecode(req.body) as Map<String, dynamic>;
      return http.Response(jsonEncode(_reply()), 200);
    });
    final res = await p.complete([
      const ChatMessage.system('You are the spymaster.'),
      const ChatMessage.user('Give a clue.'),
      const ChatMessage.assistant('not json'),
      const ChatMessage.user('JSON only, please.'),
    ], maxTokens: 128000);
    expect(res.servedModel, 'gpt-6-sol-2026-08-01');

    expect(sent['input'], [
      {'role': 'system', 'content': 'You are the spymaster.'},
      {'role': 'user', 'content': 'Give a clue.'},
      {'role': 'assistant', 'content': 'not json'},
      {'role': 'user', 'content': 'JSON only, please.'},
    ]);
    expect(sent['reasoning'], {'effort': 'high', 'summary': 'auto'});
    expect(sent['max_output_tokens'], 128000);

    expect(res.content, _answer);
    expect(res.reasoning,
        'Look for a two-word link.\n\nRIVER avoids the assassin.');
    expect(res.inputTokens, 900);
    expect(res.outputTokens, 4000);
    expect(p.usage.calls, 1);
    expect(p.usage.outputTokens, 4000);
    // The 600 cached tokens are part of the 900, and are counted once.
    expect(res.cachedInputTokens, 600);
    expect(p.usage.inputTokens, 300);
    expect(p.usage.cacheReadTokens, 600);
  });

  test('no effort in the spec sends no effort, only the summary request',
      () async {
    late Map<String, dynamic> sent;
    final p = _provider((req) async {
      sent = jsonDecode(req.body) as Map<String, dynamic>;
      return http.Response(jsonEncode(_reply()), 200);
    }, spec: 'openai:gpt-6-luna');
    await p.complete([const ChatMessage.user('hi')]);
    expect(sent['reasoning'], {'summary': 'auto'});
    expect(sent['max_output_tokens'], 128000); // the registry default
  });

  test('raw reasoning text, when a model returns it, wins over the summary',
      () async {
    final p = _provider((req) async => http.Response(
        jsonEncode(_reply(output: [
          {
            'type': 'reasoning',
            'summary': [
              {'type': 'summary_text', 'text': 'summary'}
            ],
            'content': [
              {'type': 'reasoning_text', 'text': 'raw thoughts'}
            ],
          },
          {
            'type': 'message',
            'content': [
              {'type': 'output_text', 'text': _answer}
            ],
          },
        ])),
        200));
    expect((await p.complete([const ChatMessage.user('hi')])).reasoning,
        'raw thoughts');
  });

  test('an empty summary leaves reasoning null, not an empty string',
      () async {
    final p = _provider((req) async => http.Response(
        jsonEncode(_reply(output: [
          {'type': 'reasoning', 'summary': []},
          {
            'type': 'message',
            'content': [
              {'type': 'output_text', 'text': _answer}
            ],
          },
        ])),
        200));
    expect((await p.complete([const ChatMessage.user('hi')])).reasoning,
        isNull);
  });

  group('model faults', () {
    test('out of tokens with no answer is truncated, and not retried',
        () async {
      var calls = 0;
      final p = _provider((req) async {
        calls++;
        return http.Response(
            jsonEncode(_reply(
                status: 'incomplete',
                incomplete: 'max_output_tokens',
                output: [
                  {
                    'type': 'reasoning',
                    'summary': [
                      {'type': 'summary_text', 'text': 'Still thinking'}
                    ]
                  }
                ])),
            200);
      });
      final e = await _failure(p);
      expect(e.modelFault, ModelFault.truncated);
      expect(calls, 1);
    });

    test('out of tokens after a complete answer still plays it', () async {
      final p = _provider((req) async => http.Response(
          jsonEncode(
              _reply(status: 'incomplete', incomplete: 'max_output_tokens')),
          200));
      expect((await p.complete([const ChatMessage.user('hi')])).content,
          _answer);
    });

    test('a refusal part is refused', () async {
      final p = _provider((req) async => http.Response(
          jsonEncode(_reply(output: [
            {
              'type': 'message',
              'content': [
                {'type': 'refusal', 'refusal': 'I cannot help with that.'}
              ],
            },
          ])),
          200));
      expect((await _failure(p)).modelFault, ModelFault.refused);
    });

    test('a content filter stop is refused', () async {
      final p = _provider((req) async => http.Response(
          jsonEncode(
              _reply(status: 'incomplete', incomplete: 'content_filter')),
          200));
      expect((await _failure(p)).modelFault, ModelFault.refused);
    });

    test('no message at all is empty', () async {
      final p = _provider((req) async => http.Response(
          jsonEncode(_reply(output: [
            {'type': 'reasoning', 'summary': []}
          ])),
          200));
      expect((await _failure(p)).modelFault, ModelFault.empty);
    });
  });

  group('provider faults', () {
    test('a failed response is the provider\'s fault', () async {
      final p = _provider((req) async => http.Response(
          jsonEncode({
            'status': 'failed',
            'error': {'code': 'server_error', 'message': 'boom'},
            'output': [],
          }),
          200));
      final e = await _failure(p);
      expect(e.modelFault, isNull);
      expect(e.message, contains('boom'));
    });

    test('retries transient 500s, then succeeds', () async {
      var calls = 0;
      final p = _provider((req) async {
        calls++;
        if (calls < 3) {
          return http.Response('{"error":{"message":"overloaded"}}', 500);
        }
        return http.Response(jsonEncode(_reply()), 200);
      });
      expect((await p.complete([const ChatMessage.user('hi')])).content,
          _answer);
      expect(calls, 3);
      expect(p.usage.calls, 1);
    });

    test('does not retry a 400', () async {
      var calls = 0;
      final p = _provider((req) async {
        calls++;
        return http.Response(
            '{"error":{"message":"Unsupported value: \'none\'",'
            '"type":"invalid_request_error","code":"unsupported_value"}}',
            400);
      });
      final e = await _failure(p);
      expect(e.statusCode, 400);
      expect(e.message, contains('Unsupported value'));
      expect(calls, 1);
    });

    test('insufficient_quota stops at once and stays stopped', () async {
      var calls = 0;
      final p = _provider((req) async {
        calls++;
        return http.Response(
            '{"error":{"message":"You exceeded your current quota.",'
            '"type":"insufficient_quota","code":"insufficient_quota"}}',
            429);
      });
      expect((await _failure(p)).statusCode, 429);
      expect(calls, 1); // a 429 is normally retried; this one never clears
      expect(p.quotaExhausted, isTrue);
      await _failure(p);
      expect(calls, 1); // later calls fail without going on the wire
    });

    test('"no credits remaining" without a code also stops (run v2-rated-2)',
        () async {
      var calls = 0;
      final p = _provider((req) async {
        calls++;
        return http.Response(
            '{"error":{"message":"You have no credits remaining. Add credits '
            'to continue using the API."}}',
            429);
      });
      await _failure(p);
      expect(calls, 1);
      expect(p.quotaExhausted, isTrue);
    });
  });
}
