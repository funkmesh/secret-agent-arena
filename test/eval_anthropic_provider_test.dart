// Covers the eval's Anthropic provider: streaming (SSE) request/response
// handling, per-config thinking/effort request shape, idle-timeout behaviour,
// transient-failure retries, and hard-quota fail-fast.
//
// Regression context (Jul 10 tournament): high-effort configs died to
// whole-request timeouts / connection resets because requests were not
// streamed, and a tripped workspace spend cap burned 60+ games and was then
// reported as "unparseable output". These tests pin the fixes.

import 'dart:async';
import 'dart:convert';

import 'package:secret_agent_arena/ai/provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../eval/src/eval_config.dart';
import '../eval/src/eval_anthropic_provider.dart';

const _sonnetHigh = EvalConfig(
  id: 'sonnet-high',
  label: 'Sonnet 4.6 · high',
  model: 'claude-sonnet-4-6',
  effortTier: 'high',
  effortParam: 'high',
  thinking: ThinkingMode.adaptive,
  budgetTokens: null,
  maxTokens: 32000,
  inputPricePerMTok: 3.0,
  outputPricePerMTok: 15.0,
);

const _haikuHigh = EvalConfig(
  id: 'haiku-high',
  label: 'Haiku 4.5 · high',
  model: 'claude-haiku-4-5',
  effortTier: 'high',
  effortParam: null,
  thinking: ThinkingMode.enabled,
  budgetTokens: 8000,
  maxTokens: 16000,
  inputPricePerMTok: 1.0,
  outputPricePerMTok: 5.0,
);

/// Formats [events] as an SSE body (one `data:` line per event).
String _sse(List<Map<String, dynamic>> events) =>
    events.map((e) => 'data: ${jsonEncode(e)}\n\n').join();

/// A complete, healthy SSE exchange: thinking deltas, then the answer text,
/// then usage + stop reason.
List<Map<String, dynamic>> _goodEvents({
  String text = '{"word":"RIVER","count":2}',
  String stopReason = 'end_turn',
}) =>
    [
      {
        'type': 'message_start',
        'message': {
          'usage': {'input_tokens': 100, 'cache_read_input_tokens': 7}
        }
      },
      {
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'thinking_delta', 'thinking': 'let me '}
      },
      {
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'thinking_delta', 'thinking': 'think'}
      },
      if (text.isNotEmpty) ...[
        {
          'type': 'content_block_delta',
          'index': 1,
          'delta': {'type': 'text_delta', 'text': text.substring(0, 5)}
        },
        {
          'type': 'content_block_delta',
          'index': 1,
          'delta': {'type': 'text_delta', 'text': text.substring(5)}
        },
      ],
      {
        'type': 'message_delta',
        'delta': {'stop_reason': stopReason},
        'usage': {'output_tokens': 25}
      },
      {'type': 'message_stop'},
    ];

http.StreamedResponse _streamOk(String body) => http.StreamedResponse(
    Stream.value(utf8.encode(body)), 200,
    headers: {'content-type': 'text/event-stream'});

http.StreamedResponse _streamError(int status, String message,
        {Map<String, String> headers = const {}}) =>
    http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode({
          'error': {'type': 'error', 'message': message}
        }))),
        status,
        headers: headers);

EvalAnthropicProvider _provider(
  EvalConfig config,
  Future<http.StreamedResponse> Function(http.BaseRequest) handler, {
  int maxRetries = 5,
  Duration timeout = const Duration(seconds: 5),
}) =>
    EvalAnthropicProvider(
      config: config,
      apiKey: 'test-key',
      maxRetries: maxRetries,
      timeout: timeout,
      client: MockClient.streaming((req, bodyStream) => handler(req)),
    );

void main() {
  group('prompt cache', () {
    Future<List<Object?>> systems(List<String> prompts, {String? ttl}) async {
      final sent = <Object?>[];
      final provider = EvalAnthropicProvider(
        config: _sonnetHigh,
        apiKey: 'test-key',
        cacheTtl: ttl,
        client: MockClient.streaming((req, _) async {
          sent.add((jsonDecode((req as http.Request).body) as Map)['system']);
          return _streamOk(_sse(_goodEvents()));
        }),
      );
      for (final prompt in prompts) {
        await provider.complete(
            [ChatMessage.system(prompt), const ChatMessage.user('go')]);
      }
      return sent;
    }

    Map<String, dynamic> marked(String text, [String? ttl]) => {
          'type': 'text',
          'text': text,
          'cache_control': {'type': 'ephemeral', 'ttl': ?ttl},
        };

    test('a repeated system prompt is marked cacheable from its second call',
        () async {
      expect(await systems(['rules', 'rules', 'rules']), [
        'rules',
        [marked('rules')],
        [marked('rules')],
      ]);
    });

    test('a prompt that never repeats (harness v1) is never marked', () async {
      expect(await systems(['turn 1', 'turn 2', 'turn 3']),
          ['turn 1', 'turn 2', 'turn 3']);
    });

    test('each distinct prompt is tracked on its own (red and blue)', () async {
      expect(await systems(['red', 'blue', 'red', 'blue']), [
        'red',
        'blue',
        [marked('red')],
        [marked('blue')],
      ]);
    });

    test('the lifetime asked for is sent', () async {
      expect((await systems(['rules', 'rules'], ttl: '1h')).last,
          [marked('rules', '1h')]);
    });
  });

  test('streams the request and assembles text/thinking/usage from SSE',
      () async {
    late Map<String, dynamic> sent;
    late http.BaseRequest sentReq;
    final provider = _provider(_sonnetHigh, (req) async {
      sentReq = req;
      sent = jsonDecode((req as http.Request).body) as Map<String, dynamic>;
      return _streamOk(_sse(_goodEvents()));
    });

    final res = await provider.complete([
      const ChatMessage.system('sys'),
      const ChatMessage.user('clue please'),
    ]);

    // Streaming is on — the fix for high-effort generations outliving a
    // non-streaming request (5-min timeouts / connection resets).
    expect(sent['stream'], isTrue);
    expect(sent['model'], 'claude-sonnet-4-6');
    expect(sent['max_tokens'], 32000);
    // "summarized": the default on current models is "omitted", which returns
    // empty thinking text and would leave arena traces blank.
    expect(sent['thinking'], {'type': 'adaptive', 'display': 'summarized'});
    expect(sent['output_config'], {'effort': 'high'});
    expect(sent.containsKey('temperature'), isFalse);
    // A system prompt not sent before goes as the plain string.
    expect(sent['system'], 'sys');
    expect(sentReq.headers['x-api-key'], 'test-key');

    expect(res.content, '{"word":"RIVER","count":2}');
    expect(res.reasoning, 'let me think');
    expect(provider.usage.calls, 1);
    expect(provider.usage.inputTokens, 100);
    expect(provider.usage.cacheReadTokens, 7);
    expect(provider.usage.outputTokens, 25);
  });

  test('haiku-style config sends enabled thinking with a token budget',
      () async {
    late Map<String, dynamic> sent;
    final provider = _provider(_haikuHigh, (req) async {
      sent = jsonDecode((req as http.Request).body) as Map<String, dynamic>;
      return _streamOk(_sse(_goodEvents()));
    });
    await provider.complete([const ChatMessage.user('hi')]);
    expect(sent['thinking'], {'type': 'enabled', 'budget_tokens': 8000});
    expect(sent.containsKey('output_config'), isFalse);
  });

  test('retries transient overload (529) and rate limit (429), then succeeds',
      () async {
    var attempts = 0;
    final provider = _provider(_sonnetHigh, (req) async {
      attempts++;
      if (attempts == 1) return _streamError(529, 'Overloaded');
      if (attempts == 2) {
        return _streamError(429, 'Rate limited',
            headers: {'retry-after': '0'});
      }
      return _streamOk(_sse(_goodEvents()));
    });
    final res = await provider.complete([const ChatMessage.user('hi')]);
    expect(res.content, contains('RIVER'));
    expect(attempts, 3);
    expect(provider.quotaExhausted, isFalse);
    expect(provider.usage.calls, 1); // only the successful call is counted
  });

  test('hard quota exhaustion fails immediately and raises the abort flag',
      () async {
    var attempts = 0;
    final provider = _provider(_sonnetHigh, (req) async {
      attempts++;
      return _streamError(
          429,
          'You have reached your specified API usage limits. '
          'You will regain access on 2026-08-01 at 00:00 UTC.',
          headers: {'retry-after': '30'});
    });
    await expectLater(
      provider.complete([const ChatMessage.user('hi')]),
      throwsA(isA<LlmException>()
          .having((e) => e.message, 'message', contains('usage limits'))
          .having((e) => e.statusCode, 'statusCode', 429)),
    );
    // No retry burn: a spend cap won't clear within the run.
    expect(attempts, 1);
    expect(provider.quotaExhausted, isTrue);
  });

  test('a usage-limit error on a non-429 status also raises the abort flag',
      () async {
    var attempts = 0;
    final provider = _provider(_sonnetHigh, (req) async {
      attempts++;
      return _streamError(
          400,
          'You have reached your specified workspace API usage limits. '
          'You will regain access on 2026-10-01 at 00:00 UTC.');
    });
    await expectLater(
      provider.complete([const ChatMessage.user('hi')]),
      throwsA(isA<LlmException>()
          .having((e) => e.statusCode, 'statusCode', 400)),
    );
    expect(attempts, 1);
    expect(provider.quotaExhausted, isTrue);
  });

  test('an ordinary 400 does not raise the abort flag', () async {
    final provider = _provider(_sonnetHigh, (req) async {
      return _streamError(400, 'max_tokens: must be at most 128000');
    });
    await expectLater(provider.complete([const ChatMessage.user('hi')]),
        throwsA(isA<LlmException>()));
    expect(provider.quotaExhausted, isFalse);
  });

  test('recovers from a connection reset mid-run by retrying', () async {
    var attempts = 0;
    final provider = _provider(_sonnetHigh, (req) async {
      attempts++;
      if (attempts == 1) {
        throw http.ClientException('Connection reset by peer');
      }
      return _streamOk(_sse(_goodEvents()));
    });
    final res = await provider.complete([const ChatMessage.user('hi')]);
    expect(res.content, contains('RIVER'));
    expect(attempts, 2);
  });

  test('idle timeout is between events, not on the whole generation',
      () async {
    // Events arrive slowly but steadily — total time exceeds the idle timeout,
    // yet no single gap does, so the call must succeed. (The old
    // whole-request timeout is exactly what killed Sonnet 4.6 · high.)
    const gap = Duration(milliseconds: 30);
    final provider = _provider(_sonnetHigh, (req) async {
      final controller = StreamController<List<int>>();
      final events = _goodEvents();
      Future(() async {
        for (final e in events) {
          await Future.delayed(gap);
          controller.add(utf8.encode('data: ${jsonEncode(e)}\n\n'));
        }
        await controller.close();
      });
      return http.StreamedResponse(controller.stream, 200);
    }, timeout: const Duration(milliseconds: 150));
    // 8 events x 30ms ≈ 240ms total > 150ms idle timeout — still fine.
    final res = await provider.complete([const ChatMessage.user('hi')]);
    expect(res.content, contains('RIVER'));
  });

  test('a stalled stream trips the idle timeout instead of hanging', () async {
    final provider = _provider(_sonnetHigh, (req) async {
      final controller = StreamController<List<int>>();
      controller.add(utf8.encode(
          'data: ${jsonEncode({'type': 'message_start', 'message': {'usage': {'input_tokens': 1}}})}\n\n'));
      // ... and then silence, forever.
      return http.StreamedResponse(controller.stream, 200);
    }, maxRetries: 0, timeout: const Duration(milliseconds: 100));
    await expectLater(
      provider.complete([const ChatMessage.user('hi')]),
      throwsA(isA<LlmException>()
          .having((e) => e.message, 'message', contains('Timeout'))),
    );
  });

  test('retries a mid-stream overloaded error event', () async {
    var attempts = 0;
    final provider = _provider(_sonnetHigh, (req) async {
      attempts++;
      if (attempts == 1) {
        return _streamOk(_sse([
          {
            'type': 'message_start',
            'message': {
              'usage': {'input_tokens': 100}
            }
          },
          {
            'type': 'error',
            'error': {'type': 'overloaded_error', 'message': 'Overloaded'}
          },
        ]));
      }
      return _streamOk(_sse(_goodEvents()));
    });
    final res = await provider.complete([const ChatMessage.user('hi')]);
    expect(res.content, contains('RIVER'));
    expect(attempts, 2);
  });

  test(
      'max_tokens exhausted by thinking surfaces an explicit error, no retry',
      () async {
    var attempts = 0;
    final provider = _provider(_sonnetHigh, (req) async {
      attempts++;
      return _streamOk(_sse(_goodEvents(text: '', stopReason: 'max_tokens')));
    });
    await expectLater(
      provider.complete([const ChatMessage.user('hi')]),
      throwsA(isA<LlmException>()
          .having((e) => e.message, 'message', contains('max_tokens'))),
    );
    // A semantic failure on a healthy exchange: the agent layer re-samples;
    // the provider must not burn its own retries on it.
    expect(attempts, 1);
  });

  test('non-transient HTTP errors are not retried', () async {
    var attempts = 0;
    final provider = _provider(_sonnetHigh, (req) async {
      attempts++;
      return _streamError(400, 'bad request');
    });
    await expectLater(provider.complete([const ChatMessage.user('hi')]),
        throwsA(isA<LlmException>()));
    expect(attempts, 1);
  });
}
