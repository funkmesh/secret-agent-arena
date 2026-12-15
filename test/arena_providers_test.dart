// The provider registry has two jobs — integrity (a ranked config only ever
// talks to a FIXED host) and quirks (each provider's parameter names). Both
// are pinned here, along with the rule that keeps unranked configs off the
// public leaderboard.

import 'dart:convert';

import 'package:codenames_ai/ai/provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../eval/src/arena/eval_sets.dart';
import '../eval/src/arena/harness.dart';
import '../eval/src/arena/prices.dart';
import '../eval/src/arena/providers.dart';
import '../eval/src/arena/site_builder.dart';
import '../eval/src/arena/teams.dart';
import '../eval/src/eval_config.dart';
import '../eval/src/eval_openai_provider.dart';
import '../eval/src/eval_openai_responses_provider.dart';

void main() {
  group('registry', () {
    test('ids are unique, hosts are https, and the Chinese labs are covered',
        () {
      final ids = kProviders.map((p) => p.id).toList();
      expect(ids.toSet().length, ids.length);
      for (final p in kProviders) {
        expect(Uri.parse(p.baseUrl).scheme, 'https', reason: p.id);
        expect(p.keyEnv, matches(RegExp(r'^[A-Z][A-Z0-9_]*_KEY$')), reason: p.id);
        expect(['full', 'summarized', 'none'], contains(p.thinkingFidelity));
      }
      expect(
          kProviders.where((p) => p.region == 'cn').map((p) => p.id).toSet(),
          containsAll(
              ['deepseek', 'qwen', 'moonshot', 'zhipu', 'minimax', 'doubao']));
    });

    test('only providers with a real game behind them are marked verified',
        () {
      // Flip a flag here only after a rated game has been played through it.
      expect(kProviders.where((p) => p.verified).map((p) => p.id),
          ['anthropic', 'openai', 'google']);
    });
  });

  group('registryConfig', () {
    test('binds a spec to the registry\'s host, never a caller-supplied one',
        () {
      final c = registryConfig('deepseek:deepseek-v4-pro@high@tok32000')!;
      expect(c.providerId, 'deepseek');
      expect(c.baseUrl, 'https://api.deepseek.com');
      expect(c.model, 'deepseek-v4-pro');
      expect(c.reasoningEffort, 'high');
      expect(c.maxTokens, 32000);
      expect(c.kind, ProviderKind.openaiCompatible);
    });

    test('defaults the token limit per provider', () {
      expect(registryConfig('deepseek:m')!.maxTokens, 64000);
      expect(registryConfig('openai:m')!.maxTokens, 128000);
    });

    test('OpenAI effort values track GPT-6', () {
      for (final e in ['none', 'low', 'medium', 'high', 'xhigh', 'max']) {
        expect(registryConfig('openai:gpt-6-sol@$e')!.reasoningEffort, e);
      }
      // `minimal` was dropped with GPT-6; accepting it would send a request
      // the API rejects, voiding every game that team plays.
      expect(() => registryConfig('openai:gpt-6-sol@minimal'),
          throwsFormatException);
    });

    test('is not a registry spec -> null, so other config kinds can match', () {
      expect(registryConfig('haiku-medium'), isNull);
      expect(registryConfig('local:some/model'), isNull);
      expect(registryConfig('bot:careful'), isNull);
      expect(registryConfig('nosuchprovider:m'), isNull);
    });

    test('a malformed registry spec is an error, not a guess', () {
      for (final bad in [
        'openai:', // no model
        'openai:m@ultra', // not one of its effort values
        'openai:m@tok12', // not on the ladder
        'openai:m@tokabc',
        'openai:m@tok32001', // free choice would mint unlimited leaderboard rows
        'openai:m@tok0x1000',
        'openai:m@tok999999999999',
        // Separators in a model id smuggled extra teams past validation.
        'deepseek:foo,haiku-medium',
        'deepseek:m,bot:careful',
        'deepseek:m,local:evil/model',
        'deepseek:a b',
        'deepseek:a\nb',
        'deepseek:--versus',
        'deepseek:${'x' * 101}',
        'qwen:m@high', // qwen has no effort setting
      ]) {
        expect(() => registryConfig(bad), throwsFormatException, reason: bad);
      }
    });

    test('errors never echo caller input (it may be a misplaced secret)', () {
      for (final bad in ['openai:SECRETVALUE!', 'openai:m@SECRETVALUE']) {
        try {
          registryConfig(bad);
          fail('expected a FormatException');
        } on FormatException catch (e) {
          expect(e.message, isNot(contains('SECRETVALUE')));
        }
      }
    });

    test('anthropic specs land on the same team as the named Claude configs',
        () {
      final named = configById('opus5-high')!;
      final viaRegistry = registryConfig('anthropic:claude-opus-5@high')!;
      expect(viaRegistry.kind, ProviderKind.anthropic);
      expect(configFingerprint(viaRegistry), configFingerprint(named));
      // `high` is the API default, so omitting it is the SAME team — not a
      // second leaderboard row for identical behaviour.
      expect(configFingerprint(registryConfig('anthropic:claude-opus-5')!),
          configFingerprint(named));
    });

    test('Opus 5.5 plays at an EXPLICIT high effort, never the API default',
        () {
      // Its API default is `medium`; an unsent effort would be a weaker config
      // wearing the `high` label.
      final named = configById('opus55-high')!;
      expect(named.model, 'claude-opus-5-5');
      expect(named.effortParam, 'high');
      expect(named.thinking, ThinkingMode.adaptive);
      expect(named.inputPricePerMTok, 4.0);
      expect(named.outputPricePerMTok, 20.0);
      expect(isRanked(named), isTrue);
      expect(configFingerprint(named),
          isNot(configFingerprint(configById('opus5-high')!)));
      // Registry spec, with or without @high, is the same team and SENDS high.
      for (final spec in ['anthropic:claude-opus-5-5@high',
                          'anthropic:claude-opus-5-5']) {
        final c = registryConfig(spec)!;
        expect(c.effortParam, 'high', reason: spec);
        expect(configFingerprint(c), configFingerprint(named), reason: spec);
      }
    });

    test('Fable 5.2 medium sends medium and is its own team', () {
      // Its API default is `high`; `medium` must reach the wire.
      final named = configById('fable52-medium')!;
      expect(named.model, 'claude-fable-5-2');
      expect(named.effortParam, 'medium');
      expect(named.thinking, ThinkingMode.adaptive);
      expect(named.maxTokens, 128000);
      expect(named.inputPricePerMTok, 8.0);
      expect(named.outputPricePerMTok, 40.0);
      expect(isRanked(named), isTrue);
      final viaRegistry = registryConfig('anthropic:claude-fable-5-2@medium')!;
      expect(configFingerprint(viaRegistry), configFingerprint(named));
      expect(configFingerprint(registryConfig('anthropic:claude-fable-5-2')!),
          isNot(configFingerprint(named)));
    });

    test('Claude, OpenAI and Gemini teams play with one output limit', () {
      // A lower limit handicaps a family: a reply that runs out of tokens
      // costs an attempt. Gemini played v1 at 32k and truncated; nobody else
      // did.
      final limits = {
        for (final spec in [
          'anthropic:claude-opus-5-5@high',
          'openai:gpt-6.2-astra@high',
          'google:gemini-4-neon@high',
          'google:gemini-4-hydrogen@medium',
        ])
          spec: registryConfig(spec)!.maxTokens,
      };
      expect(limits.values.toSet(), {128000}, reason: '$limits');
      expect(configById('opus55-high')!.maxTokens, 128000);
      // The limit v1's Gemini teams played with is still nameable.
      expect(registryConfig('google:gemini-4-hydrogen@high@tok32000')!.maxTokens,
          32000);
    });

    test('GPT-6.2 and 6.3 model ids parse with a medium effort', () {
      for (final model in ['gpt-6.2-sol', 'gpt-6.2-astra', 'gpt-6.3-astra']) {
        final c = registryConfig('openai:$model@medium')!;
        expect(c.model, model);
        expect(c.reasoningEffort, 'medium');
        expect(c.maxTokens, 128000);
        expect(isRanked(c), isTrue);
      }
    });

    test('Haiku plays with thinking off and lands on the published team', () {
      // It rejects adaptive thinking, so it must never be sent it; and with
      // thinking off at its default limit it IS the long-standing haiku-medium.
      final c = registryConfig('anthropic:claude-haiku-4-5')!;
      expect(c.thinking, ThinkingMode.none);
      expect(c.effortParam, isNull);
      expect(configFingerprint(c), configFingerprint(configById('haiku-medium')!));
      expect(configFingerprint(c), '065e45ce6a4c'); // as published
      expect(() => registryConfig('anthropic:claude-haiku-4-5@high'),
          throwsFormatException);
    });

    test('Haiku 5.5 thinks adaptively at the effort it is given', () {
      // Unlike Haiku 4.5 it takes an effort, and its API default (medium)
      // differs from the other current models, so the effort is always sent.
      final c = registryConfig('anthropic:claude-haiku-5-5@medium@tok128000')!;
      expect(c.thinking, ThinkingMode.adaptive);
      expect(c.effortParam, 'medium');
      expect(configFingerprint(c),
          configFingerprint(configById('haiku55-medium')!));
      expect(priceFor('anthropic', 'claude-haiku-5-5')!.outputPerMTok, 0.50);
    });
  });

  group('OpenRouter', () {
    test('a spec names one endpoint, and the endpoint is part of identity',
        () {
      final a = registryConfig(
          'openrouter:z-ai/glm-5.3-flash@high@via=z-ai/fp8')!;
      final b = registryConfig(
          'openrouter:z-ai/glm-5.3-flash@high@via=deepinfra/fp4')!;
      expect(a.baseUrl, 'https://openrouter.ai/api/v1');
      expect(a.upstream, 'z-ai/fp8');
      expect(a.maxTokens, 128000);
      expect(a.label, 'z-ai/glm-5.3-flash · high via z-ai/fp8');
      expect(configIdentity(a)['upstream'], 'z-ai/fp8');
      expect(configFingerprint(a), isNot(configFingerprint(b)));
      expect(isRanked(a), isTrue);
    });

    test('flag order does not matter', () {
      expect(
          configFingerprint(registryConfig(
              'openrouter:minimax/minimax-m3.1-flash@via=minimax@low')!),
          configFingerprint(registryConfig(
              'openrouter:minimax/minimax-m3.1-flash@low@via=minimax')!));
    });

    test('an unpinned or effortless spec is refused, not routed freely', () {
      expect(() => registryConfig('openrouter:z-ai/glm-5.3-flash@high'),
          throwsFormatException);
      expect(() => registryConfig('openrouter:z-ai/glm-5.3-flash@via=z-ai/fp8'),
          throwsFormatException);
      for (final bad in ['Z-AI/FP8', 'a/b/c/d/e', '/fp8', 'z-ai fp8', '']) {
        expect(
            () => registryConfig('openrouter:z-ai/glm-5.3-flash@high@via=$bad'),
            throwsFormatException,
            reason: bad);
      }
    });

    test('@via= belongs to OpenRouter only', () {
      expect(() => registryConfig('deepseek:deepseek-v4-pro@high@via=deepseek'),
          throwsFormatException);
    });

    test('configs without an upstream keep their published fingerprints', () {
      final c = registryConfig('google:gemini-4-neon@high')!;
      expect(configIdentity(c).containsKey('upstream'), isFalse);
    });

    test('priced per endpoint; no endpoint, no price', () {
      expect(
          priceFor('openrouter', 'moonshotai/kimi-k3.1-pro',
                  upstream: 'moonshotai/mxfp4')!
              .outputPerMTok,
          10);
      expect(priceFor('openrouter', 'moonshotai/kimi-k3.1-pro'), isNull);
      expect(
          priceFor('openrouter', 'moonshotai/kimi-k3.1-pro',
              upstream: 'wafer/us'),
          isNull);
    });
  });

  group('identity and ranking', () {
    test('one model id on two hosts is two configs', () {
      final a = registryConfig('deepseek:deepseek-v4-pro')!;
      final b = registryConfig('together:deepseek-v4-pro@tok64000')!;
      expect(a.maxTokens, b.maxTokens);
      expect(configFingerprint(a), isNot(configFingerprint(b)));
    });

    test('only fixed-host configs are ranked', () {
      expect(isRanked(registryConfig('openai:gpt-x')!), isTrue);
      expect(isRanked(configById('haiku-medium')!), isTrue);
      // A caller-chosen endpoint could leak the hidden key between roles.
      expect(isRanked(adHocLocalConfig('local:some/model')!), isFalse);
      expect(isRanked(gemmaLocalConfig()), isFalse);
      final d = describeConfig(registryConfig('openai:gpt-x')!);
      expect(d['ranked'], isTrue);
      expect(d['verifiedProvider'], isTrue);
      // Reasoning summaries from the Responses API, not the raw reasoning.
      expect(d['thinkingFidelity'], 'summarized');
    });
  });

  group('on the wire', () {
    Future<Map<String, dynamic>> sentBody(String spec,
        {void Function(http.BaseRequest)? onRequest}) async {
      final config = registryConfig(spec)!;
      final provider = providerById(config.providerId!)!;
      late Map<String, dynamic> body;
      final p = EvalOpenAiProvider(
        config: config,
        apiKey: 'PLACEHOLDER',
        honorRequestedMaxTokens: provider.maxTokensParam == 'max_tokens',
        omitMaxTokens: provider.maxTokensParam != 'max_tokens',
        extraBody: registryExtraBody(provider, config),
        client: MockClient((req) async {
          onRequest?.call(req);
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
      await HarnessPolicyProvider(p, kHarnessV1, maxTokens: config.maxTokens)
          .complete([const ChatMessage.user('hi')],
              temperature: 0.7, jsonSchema: const {'type': 'object'});
      return body;
    }

    test('a provider that renames the token limit gets it under that name',
        () async {
      final body = await sentBody('moonshot:some-model@high@tok64000');
      expect(body['max_completion_tokens'], 64000);
      expect(body.containsKey('max_tokens'), isFalse);
      expect(body['reasoning_effort'], 'high');
    });

    test('a provider that uses max_tokens gets the config value', () async {
      final body = await sentBody('deepseek:some-model@tok16000');
      expect(body['max_tokens'], 16000);
      expect(body.containsKey('max_completion_tokens'), isFalse);
    });

    test('provider extras are always sent', () async {
      expect((await sentBody('minimax:some-model'))['reasoning_split'], isTrue);
      expect((await sentBody('stepfun:some-model'))['reasoning_format'],
          'deepseek-style');
    });

    test('OpenRouter: pinned to one endpoint, no fallback, effort sent',
        () async {
      final body = await sentBody(
          'openrouter:moonshotai/kimi-k3.1-pro@high@via=moonshotai/mxfp4');
      expect(body['model'], 'moonshotai/kimi-k3.1-pro');
      expect(body['provider'], {
        'order': ['moonshotai/mxfp4'],
        'allow_fallbacks': false,
        'require_parameters': true,
      });
      expect(body['reasoning_effort'], 'high');
      expect(body['max_tokens'], 128000);
      expect(body.containsKey('response_format'), isFalse);
    });

    test('harness policy still holds: no schema, no temperature', () async {
      final body = await sentBody('mistral:some-model');
      expect(body.containsKey('response_format'), isFalse);
      expect(body.containsKey('temperature'), isFalse);
    });

    test('only OpenAI plays on the Responses API', () {
      expect(kProviders.where((p) => p.api == 'responses').map((p) => p.id),
          ['openai']);
      expect(kProviders.map((p) => p.api).toSet(), {'chat', 'responses'});
    });

    test('OpenAI: Responses request to the registry host, harness policy kept',
        () async {
      final config = registryConfig('openai:gpt-6-sol@high@tok64000')!;
      final spec = providerById(config.providerId!)!;
      late http.Request sent;
      final p = EvalOpenAiResponsesProvider(
        config: config,
        apiKey: 'PLACEHOLDER',
        baseUrl: spec.baseUrl,
        client: MockClient((req) async {
          sent = req;
          return http.Response(
              jsonEncode({
                'status': 'completed',
                'output': [
                  {
                    'type': 'message',
                    'content': [
                      {'type': 'output_text', 'text': '{}'}
                    ]
                  }
                ]
              }),
              200);
        }),
      );
      await HarnessPolicyProvider(p, kHarnessV1, maxTokens: config.maxTokens)
          .complete([const ChatMessage.user('hi')],
              temperature: 0.7, jsonSchema: const {'type': 'object'});
      expect(sent.url.toString(), 'https://api.openai.com/v1/responses');
      expect(sent.headers['Authorization'], 'Bearer PLACEHOLDER');
      final body = jsonDecode(sent.body) as Map<String, dynamic>;
      expect(body['model'], 'gpt-6-sol');
      expect(body['reasoning'], {'effort': 'high', 'summary': 'auto'});
      expect(body['max_output_tokens'], 64000);
      expect(body['store'], isFalse);
      for (final k in ['temperature', 'text', 'response_format', 'messages',
          'max_completion_tokens', 'reasoning_effort']) {
        expect(body.containsKey(k), isFalse, reason: k);
      }
    });

    test('the request goes to the registry host', () async {
      late Uri url;
      await sentBody('moonshot:some-model', onRequest: (r) => url = r.url);
      expect(url.host, 'api.moonshot.ai');
      expect(url.path, endsWith('/chat/completions'));
    });
  });

  group('the public leaderboard never rates an unranked config', () {
    final sets = [for (final id in listEvalSetIds()) loadEvalSet(id)];
    Map<String, dynamic> game(String id, {required bool botInvolved}) => {
          'schema': 'saa.game.v1',
          'gameId': id,
          'runId': 'r',
          'evalSet': 'small-v1',
          'boardId': 'sa-001',
          'replay': 0,
          'harness': {'id': 'arena-v1', 'fingerprint': kHarnessV1.fingerprint()},
          'red': {'teamId': 'A', 'spymaster': 'A', 'operative': 'A'},
          'blue': {'teamId': 'B', 'spymaster': 'B', 'operative': 'B'},
          'configs': {
            'A': {'label': 'Model A', 'ranked': true},
            'B': {'label': 'B', 'ranked': !botInvolved},
          },
          'startingTeam': 'red',
          'outcome': 'win',
          'winner': 'red',
          'endKind': 'agents',
          'endReason': '',
          'turns': 8,
          'startedAt': '2026-09-21T00:00:00.000Z',
          'events': const [],
        };
    Map<String, dynamic> build(List<Map<String, dynamic>> r,
            {bool includeUnranked = false}) =>
        buildSiteIndex(
          records: r,
          sets: sets,
          harness: kHarnessV1,
          now: DateTime.utc(2026, 9, 21),
          includeUnranked: includeUnranked,
        ).json;

    test('listed, flagged, not rated', () {
      final idx = build([game('g', botInvolved: true)]);
      expect(((idx['leaderboards'] as Map)['small-v1'] as Map)['teams'], isEmpty);
      final listed = (idx['games'] as List).single as Map;
      expect(listed['unranked'], isTrue);
      expect(listed['inScope'], isFalse);
      expect((idx['totals'] as Map)['unranked'], 1);
    });

    test('a record without the flag (pre-registry) is still rated', () {
      final g = game('g', botInvolved: false);
      (g['configs'] as Map).forEach((_, c) => (c as Map).remove('ranked'));
      final idx = build([g]);
      expect(((idx['leaderboards'] as Map)['small-v1'] as Map)['games'], 1);
    });

    test('the dev-only override rates them', () {
      final idx = build([game('g', botInvolved: true)], includeUnranked: true);
      expect(((idx['leaderboards'] as Map)['small-v1'] as Map)['games'], 1);
    });
  });
}
