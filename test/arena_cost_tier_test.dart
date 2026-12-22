// Discounted processing tiers: what goes on the wire for each, how a queued
// answer is collected, and that a tier which cannot serve a call hands it to
// the standard tier instead of failing the game.

import 'dart:convert';

import 'package:secret_agent_arena/ai/provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../eval/src/arena/cost_tier.dart';
import '../eval/src/arena/provider_factory.dart';
import '../eval/src/arena/providers.dart';
import '../eval/src/eval_anthropic_provider.dart';
import '../eval/src/eval_openai_provider.dart';
import '../eval/src/eval_openai_responses_provider.dart';

const _answer = '{"reasoning":"RIVER links two.","word":"RIVER","count":2}';
const _messages = [ChatMessage.user('Board: ...')];

Map<String, dynamic> _reply(String status,
        {bool background = false, String? serviceTier}) =>
    {
      'id': 'resp_1',
      'status': status,
      'background': background,
      'service_tier': ?serviceTier,
      'output': [
        if (status == 'completed')
          {
            'type': 'message',
            'content': [
              {'type': 'output_text', 'text': _answer}
            ],
          },
      ],
      'usage': {'input_tokens': 10, 'output_tokens': 20},
    };

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

EvalOpenAiResponsesProvider _openai(
  CostTier tier,
  Future<http.Response> Function(http.Request) handler, {
  Duration patience = const Duration(minutes: 30),
}) =>
    EvalOpenAiResponsesProvider(
      config: registryConfig('openai:gpt-6-sol@high')!,
      apiKey: 'PLACEHOLDER',
      baseUrl: 'https://api.openai.com/v1',
      tier: tier,
      patience: patience,
      pollInterval: Duration.zero,
      maxRetries: 0,
      client: MockClient(handler),
    );

class _Scripted implements LlmProvider {
  Object result; // an LlmResponse, or an LlmException to throw
  int calls = 0;
  _Scripted(this.result);
  @override
  String get displayName => 'scripted';
  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
      {double? temperature,
      int? maxTokens,
      Map<String, dynamic>? jsonSchema,
      String schemaName = 'response'}) async {
    calls++;
    final r = result;
    if (r is LlmException) throw r;
    return r as LlmResponse;
  }
}

void main() {
  test('tier names parse; an unknown one does not', () {
    expect(CostTier.parse('standard'), CostTier.standard);
    expect(CostTier.parse('flex'), CostTier.flex);
    expect(CostTier.parse('2h'), CostTier.window2h);
    expect(CostTier.parse('8h'), CostTier.window8h);
    expect(CostTier.parse('cheap'), isNull);
  });

  test('auto is not a tier of its own', () {
    expect(CostTier.parse(kAutoTierLabel), isNull);
  });

  test('auto plays a smoke test at standard and a large run at flex', () {
    expect(autoTier(2), CostTier.standard); // one board, two teams
    expect(autoTier(12), CostTier.standard); // one board, four teams
    expect(autoTier(kAutoTierMinGames - 1), CostTier.standard);
    expect(autoTier(kAutoTierMinGames), CostTier.flex);
    expect(autoTier(60), CostTier.flex); // small-v2, three teams
  });

  group('OpenAI request', () {
    test('standard asks for no tier and no background', () {
      final body = _openai(CostTier.standard, (_) async => _json({}))
          .requestBody(_messages);
      expect(body.containsKey('service_tier'), isFalse);
      expect(body.containsKey('background'), isFalse);
    });

    test('flex is the same request with service_tier: flex', () async {
      late Map<String, dynamic> sent;
      final p = _openai(CostTier.flex, (req) async {
        sent = jsonDecode(req.body) as Map<String, dynamic>;
        return _json(_reply('completed', serviceTier: 'flex'));
      });
      final r = await p.complete(_messages);
      expect(sent['service_tier'], 'flex');
      expect(sent.containsKey('background'), isFalse);
      expect(r.content, _answer);
      expect(r.serviceTier, 'flex');
    });

    test('a window is a background request on standard processing', () {
      final body =
          _openai(CostTier.window8h, (_) async => _json({})).requestBody(_messages);
      expect(body['background'], isTrue);
      expect(body['background_options'], {'completion_window': '8h'});
      expect(body['service_tier'], 'default');
      expect(body.containsKey('stream'), isFalse);
      // Same model, effort, summary and token limit as a standard call.
      expect(body['reasoning'], {'effort': 'high', 'summary': 'auto'});
      expect(body['max_output_tokens'], 128000);
    });
  });

  group('OpenAI completion window', () {
    test('polls the queued answer until it is done', () async {
      final seen = <String>[];
      final states = ['queued', 'in_progress', 'completed'];
      final p = _openai(CostTier.window2h, (req) async {
        seen.add('${req.method} ${req.url.path}');
        return _json(_reply(states.removeAt(0),
            background: true, serviceTier: 'default'));
      });
      final r = await p.complete(_messages);
      expect(seen, [
        'POST /v1/responses',
        'GET /v1/responses/resp_1',
        'GET /v1/responses/resp_1',
      ]);
      expect(r.content, _answer);
      expect(r.serviceTier, '2h');
      expect(p.usage.calls, 1);
    });

    test('a failed look does not lose the request', () async {
      var n = 0;
      final p = _openai(CostTier.window2h, (req) async {
        n++;
        if (n == 1) return _json(_reply('queued', background: true));
        if (n == 2) return _json({'error': {'message': 'busy'}}, 503);
        return _json(_reply('completed', background: true));
      });
      expect((await p.complete(_messages)).content, _answer);
      expect(n, 3);
    });

    test('out of patience: cancels, and fails with a 408', () async {
      final seen = <String>[];
      final p = _openai(CostTier.window2h, (req) async {
        seen.add('${req.method} ${req.url.path}');
        return _json(_reply(
            req.url.path.endsWith('/cancel') ? 'cancelled' : 'queued',
            background: true));
      }, patience: Duration.zero);
      await expectLater(
          p.complete(_messages),
          throwsA(isA<LlmException>()
              .having((e) => e.statusCode, 'statusCode', 408)
              .having((e) => e.modelFault, 'modelFault', isNull)));
      expect(seen, ['POST /v1/responses', 'POST /v1/responses/resp_1/cancel']);
    });

    test('an answer that lands as it is cancelled is used', () async {
      final p = _openai(CostTier.window2h, (req) async {
        return _json(_reply(
            req.url.path.endsWith('/cancel') ? 'completed' : 'queued',
            background: true));
      }, patience: Duration.zero);
      expect((await p.complete(_messages)).content, _answer);
    });

    test('an answer that cannot be collected fails fast, not after the wait',
        () async {
      final seen = <String>[];
      final p = _openai(CostTier.window2h, (req) async {
        seen.add(req.method);
        return req.method == 'GET'
            ? _json({'error': {'message': 'not found'}}, 404)
            : _json(_reply('queued', background: true));
      });
      await expectLater(
          p.complete(_messages),
          throwsA(isA<LlmException>()
              .having((e) => e.statusCode, 'statusCode', 404)));
      expect(seen, ['POST', 'GET', 'GET']);
    });

    test('a timed-out discounted call is not retried on the tier', () async {
      var n = 0;
      final p = EvalOpenAiResponsesProvider(
        config: registryConfig('openai:gpt-6-sol@high')!,
        apiKey: 'PLACEHOLDER',
        baseUrl: 'https://api.openai.com/v1',
        tier: CostTier.flex,
        maxRetries: 2,
        retryTransportErrors: false,
        client: MockClient((_) async {
          n++;
          throw Exception('timed out');
        }),
      );
      await expectLater(p.complete(_messages), throwsA(isA<LlmException>()));
      expect(n, 1);
    });

    test('a rejected request is reported with its status', () async {
      final p = _openai(
          CostTier.window2h,
          (_) async => _json({
                'error': {'message': 'background_options is not supported'}
              }, 400));
      await expectLater(
          p.complete(_messages),
          throwsA(isA<LlmException>()
              .having((e) => e.statusCode, 'statusCode', 400)));
    });
  });

  group('falling back to the standard tier', () {
    const ok = LlmResponse(content: _answer, serviceTier: 'default');
    var clock = DateTime.utc(2026, 12, 12, 18);
    setUp(() => clock = DateTime.utc(2026, 12, 12, 18));
    TierFallbackProvider wrap(_Scripted discounted, _Scripted standard,
            List<String> log) =>
        TierFallbackProvider(
            discounted: discounted,
            standard: standard,
            configId: 'c',
            log: log.add,
            tierLabel: 'flex',
            now: () => clock);

    test('a served call never touches the standard tier', () async {
      final d = _Scripted(const LlmResponse(content: _answer, serviceTier: 'flex'));
      final s = _Scripted(ok);
      final p = wrap(d, s, []);
      final r = await p.complete(_messages);
      expect(r.serviceTier, 'flex');
      expect(r.sentTier, 'flex');
      expect(s.calls, 0);
      expect(p.fallbacks, 0);
      expect(p.servedBy, {'flex': 1});
      expect(p.sentAt, {'flex': 1});
    });

    test('no capacity: that call goes to standard, the next tries again',
        () async {
      final d = _Scripted(LlmException('Resource unavailable', statusCode: 429));
      final s = _Scripted(ok);
      final log = <String>[];
      final p = wrap(d, s, log);
      final r = await p.complete(_messages);
      expect(r.serviceTier, 'default');
      expect(r.sentTier, 'standard');
      await p.complete(_messages);
      expect(d.calls, 2);
      expect(s.calls, 2);
      expect(p.fallbacks, 2);
      expect(p.tierDropped, isFalse);
      expect(log.first, contains('sent again at the standard tier'));
      expect(p.servedBy, {'default': 2});
    });

    test('three calls in a row falling back pause the tier, not drop it',
        () async {
      final d = _Scripted(LlmException('Resource unavailable', statusCode: 429));
      final s = _Scripted(ok);
      final log = <String>[];
      final p = wrap(d, s, log);
      for (var i = 0; i < 5; i++) {
        await p.complete(_messages);
      }
      expect(d.calls, 3);
      expect(s.calls, 5);
      expect(p.tierDropped, isFalse);
      expect(log.last, contains('pausing the discounted tier for 10 minutes'));
      expect(p.toJson(), {
        'fallbacks': 3,
        'pauses': 1,
        'tierDropped': false,
        'sentAt': {'standard': 5},
        'servedBy': {'default': 5},
      });
    });

    test('after the pause the tier is tried again', () async {
      final d = _Scripted(LlmException('Resource unavailable', statusCode: 503));
      final s = _Scripted(ok);
      final log = <String>[];
      final p = wrap(d, s, log);
      for (var i = 0; i < 3; i++) {
        await p.complete(_messages);
      }
      clock = clock.add(const Duration(minutes: 9));
      await p.complete(_messages);
      expect(d.calls, 3, reason: 'still paused');
      clock = clock.add(const Duration(minutes: 2));
      d.result = const LlmResponse(content: _answer, serviceTier: 'flex');
      final r = await p.complete(_messages);
      expect(d.calls, 4);
      expect(r.sentTier, 'flex');
      expect(log, contains(contains('trying the discounted tier again')));
      expect(p.sentAt, {'standard': 4, 'flex': 1});
      expect(p.pauses, 1);
    });

    test('a burst that is still on after the pause pauses it again',
        () async {
      final d = _Scripted(LlmException('Resource unavailable', statusCode: 503));
      final p = wrap(d, _Scripted(ok), []);
      for (var i = 0; i < 3; i++) {
        await p.complete(_messages);
      }
      clock = clock.add(const Duration(minutes: 11));
      for (var i = 0; i < 3; i++) {
        await p.complete(_messages);
      }
      expect(d.calls, 6);
      expect(p.pauses, 2);
      expect(p.tierDropped, isFalse);
    });

    test('a request that standard refuses too does not drop the tier',
        () async {
      final d = _Scripted(LlmException('bad effort', statusCode: 400));
      final s = _Scripted(LlmException('bad effort', statusCode: 400));
      final p = wrap(d, s, []);
      await expectLater(p.complete(_messages), throwsA(isA<LlmException>()));
      expect(p.tierDropped, isFalse);
    });

    test('a window that ran out goes to standard', () async {
      final s = _Scripted(ok);
      final p = wrap(_Scripted(LlmException('No answer', statusCode: 408)), s, []);
      expect((await p.complete(_messages)).content, _answer);
      expect(s.calls, 1);
    });

    test('a tier the model does not have is not asked for again', () async {
      final d = _Scripted(LlmException('flex is not supported', statusCode: 400));
      final s = _Scripted(ok);
      final log = <String>[];
      final p = wrap(d, s, log);
      await p.complete(_messages);
      await p.complete(_messages);
      expect(d.calls, 1);
      expect(s.calls, 2);
      expect(p.tierDropped, isTrue);
      expect(log.last, contains('the provider refused it'));
    });

    test("the model's own failure is not sent again", () async {
      final s = _Scripted(ok);
      final p = wrap(
          _Scripted(LlmException('truncated',
              statusCode: 200, modelFault: ModelFault.truncated)),
          s,
          []);
      await expectLater(p.complete(_messages), throwsA(isA<LlmException>()));
      expect(s.calls, 0);
    });

    test('a refused key is not sent again', () async {
      final s = _Scripted(ok);
      final p =
          wrap(_Scripted(LlmException('bad key', statusCode: 401)), s, []);
      await expectLater(p.complete(_messages), throwsA(isA<LlmException>()));
      expect(s.calls, 0);
    });
  });

  group('which providers get a discounted tier', () {
    const env = {
      'OPENAI_API_KEY': 'PLACEHOLDER',
      'GEMINI_API_KEY': 'PLACEHOLDER',
      'ANTHROPIC_API_KEY': 'PLACEHOLDER',
    };
    LlmProvider build(String spec, CostTier tier) =>
        providerForConfig(registryConfig(spec)!, env, tier: tier);

    test('standard is the plain provider for everyone', () {
      expect(build('openai:gpt-6-sol@high', CostTier.standard),
          isA<EvalOpenAiResponsesProvider>());
      expect(build('google:gemini-4-hydrogen@high', CostTier.standard),
          isA<EvalOpenAiProvider>());
    });

    test('OpenAI gets the tier asked for, with standard behind it', () {
      for (final tier in [CostTier.flex, CostTier.window2h, CostTier.window8h]) {
        final p = build('openai:gpt-6-sol@high', tier) as TierFallbackProvider;
        expect((p.discounted as EvalOpenAiResponsesProvider).tier, tier);
        expect((p.standard as EvalOpenAiResponsesProvider).tier,
            CostTier.standard);
      }
    });

    test('Gemini gets its one discounted tier for any of them', () {
      for (final tier in [CostTier.flex, CostTier.window2h]) {
        final p = build('google:gemini-4-hydrogen@high', tier);
        expect(p, isA<TierFallbackProvider>());
      }
    });

    test('Claude has none: standard, with a longer-lived prompt cache', () {
      final slow = build('anthropic:claude-opus-5-5@high', CostTier.window8h);
      expect((slow as EvalAnthropicProvider).cacheTtl, '1h');
      final quick = build('anthropic:claude-opus-5-5@high', CostTier.standard);
      expect((quick as EvalAnthropicProvider).cacheTtl, isNull);
    });
  });
}
