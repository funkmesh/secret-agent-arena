// Covers how the eval harness signs Claude API requests: an API key, or in
// GitHub Actions a federated access token exchanged for the job's identity
// token (eval/src/anthropic_credentials.dart).
//
// What must hold, and why:
//   * A non-empty API key wins and an empty one is unset: an unset repository
//     secret reaches a workflow step as an empty string.
//   * Every exchange presents a NEW identity token. GitHub's are single-use.
//   * Concurrent games share one exchange, and one refresh.
//   * The token is refreshed before it expires: it lives about ten minutes
//     and a run lasts hours.
//   * No token ever appears in an exception. Failed calls are written into
//     game records, and game records are published.

import 'dart:async';
import 'dart:convert';

import 'package:secret_agent_arena/ai/provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../eval/src/anthropic_credentials.dart';
import '../eval/src/arena/provider_factory.dart';
import '../eval/src/eval_anthropic_provider.dart';
import '../eval/src/eval_config.dart';

const _config = EvalConfig(
  id: 'sonnet-high',
  label: 'Sonnet 5 · high',
  model: 'claude-sonnet-5',
  effortTier: 'high',
  effortParam: 'high',
  thinking: ThinkingMode.adaptive,
  budgetTokens: null,
  maxTokens: 32000,
  inputPricePerMTok: 2.0,
  outputPricePerMTok: 10.0,
);

const _federationEnv = {
  'ANTHROPIC_FEDERATION_RULE_ID': 'fdrl_test',
  'ANTHROPIC_ORGANIZATION_ID': '00000000-0000-0000-0000-000000000000',
  'ACTIONS_ID_TOKEN_REQUEST_URL': 'https://oidc.test/token?api-version=2',
  'ACTIONS_ID_TOKEN_REQUEST_TOKEN': 'gh-request-token',
};

/// A fake GitHub + Claude API. Identity tokens are `jwt-1`, `jwt-2`, …;
/// access tokens are `access-1`, `access-2`, ….
class _Fake {
  int identityTokens = 0;
  final List<Map<String, dynamic>> exchanges = [];
  final List<http.BaseRequest> messages = [];
  final List<String> githubRequests = [];

  /// Seconds the next access tokens live.
  int expiresIn = 600;

  /// Status for the exchange; anything but 200 is a refusal.
  int exchangeStatus = 200;

  /// Statuses for successive Messages requests; 200 once exhausted.
  final List<int> messageStatuses = [];

  /// Held open while set, to keep an exchange in flight.
  Completer<void>? holdExchange;

  late final http.Client client = MockClient.streaming((req, body) async {
    final text = await body.bytesToString();
    http.StreamedResponse reply(int status, Object json) =>
        http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode(json))), status);

    if (req.url.host == 'oidc.test') {
      githubRequests.add('${req.url} ${req.headers['Authorization']}');
      return reply(200, {'value': 'jwt-${++identityTokens}'});
    }
    if (req.url.path == '/v1/oauth/token') {
      exchanges.add(jsonDecode(text) as Map<String, dynamic>);
      await holdExchange?.future;
      if (exchangeStatus != 200) {
        return reply(exchangeStatus, {
          'error': {'type': 'authentication_error', 'message': 'no'}
        });
      }
      return reply(200, {
        'access_token': 'access-${exchanges.length}',
        'token_type': 'Bearer',
        'expires_in': expiresIn,
      });
    }
    messages.add(req);
    final status =
        messageStatuses.isEmpty ? 200 : messageStatuses.removeAt(0);
    if (status != 200) {
      return reply(status, {
        'error': {'type': 'authentication_error', 'message': 'bad token'}
      });
    }
    final events = [
      {
        'type': 'content_block_delta',
        'delta': {'type': 'text_delta', 'text': 'ok'}
      },
      {
        'type': 'message_delta',
        'delta': {'stop_reason': 'end_turn'},
        'usage': {'output_tokens': 1}
      },
    ];
    return http.StreamedResponse(
        Stream.value(utf8
            .encode(events.map((e) => 'data: ${jsonEncode(e)}\n\n').join())),
        200);
  });
}

void main() {
  group('anthropicCredentialsFromEnv', () {
    test('nothing configured gives no credentials', () {
      expect(anthropicCredentialsFromEnv(const {}), isNull);
    });

    test('an API key is sent as x-api-key', () async {
      final c = anthropicCredentialsFromEnv(const {'ANTHROPIC_API_KEY': 'k'})!;
      expect(await c.headers(), {'x-api-key': 'k'});
      expect(c.invalidate(await c.headers()), isFalse,
          reason: 'a rejected key stays rejected');
    });

    test('a non-empty API key wins over federation', () {
      final c = anthropicCredentialsFromEnv(
          {..._federationEnv, 'ANTHROPIC_API_KEY': 'k'});
      expect(c, isA<ApiKeyCredentials>());
    });

    test('an empty API key is unset, so federation is used', () {
      // An unset repository secret arrives as an empty string.
      for (final empty in ['', '  ']) {
        final c = anthropicCredentialsFromEnv(
            {..._federationEnv, 'ANTHROPIC_API_KEY': empty});
        expect(c, isA<FederatedCredentials>());
      }
    });

    test('half of the federation pair is an error, not a silent no', () {
      for (final only in [
        'ANTHROPIC_FEDERATION_RULE_ID',
        'ANTHROPIC_ORGANIZATION_ID'
      ]) {
        expect(
            () => anthropicCredentialsFromEnv({only: 'x'}),
            throwsA(isA<CredentialsConfigException>().having(
                (e) => e.message, 'message', contains('needs both'))));
      }
    });

    test('federation outside a job that may request a token is an error', () {
      final env = Map.of(_federationEnv)
        ..remove('ACTIONS_ID_TOKEN_REQUEST_TOKEN');
      expect(
          () => anthropicCredentialsFromEnv(env),
          throwsA(isA<CredentialsConfigException>().having(
              (e) => e.message, 'message', contains('id-token: write'))));
    });

    test('empty optional identifiers are left out of the exchange', () async {
      // Unset repository variables arrive as empty strings too.
      final fake = _Fake();
      final c = anthropicCredentialsFromEnv({
        ..._federationEnv,
        'ANTHROPIC_SERVICE_ACCOUNT_ID': '',
        'ANTHROPIC_WORKSPACE_ID': '',
      }, client: fake.client)!;
      await c.headers();
      expect(fake.exchanges.single.keys,
          isNot(anyOf(contains('service_account_id'), contains('workspace_id'))));
    });
  });

  group('FederatedCredentials', () {
    test('exchanges the GitHub identity token for a bearer token', () async {
      final fake = _Fake();
      final c = anthropicCredentialsFromEnv({
        ..._federationEnv,
        'ANTHROPIC_SERVICE_ACCOUNT_ID': 'svac_test',
        'ANTHROPIC_WORKSPACE_ID': 'wrkspc_test',
      }, client: fake.client)!;

      final headers = await c.headers();

      expect(headers['Authorization'], 'Bearer access-1');
      expect(headers['anthropic-beta'], kOAuthBetaHeader);
      expect(headers.containsKey('x-api-key'), isFalse);
      // GitHub is asked with the job's request token, for our audience.
      expect(fake.githubRequests.single, contains('api-version=2&audience='));
      expect(fake.githubRequests.single,
          contains(Uri.encodeQueryComponent(kAnthropicOidcAudience)));
      expect(fake.githubRequests.single, endsWith('Bearer gh-request-token'));
      expect(fake.exchanges.single, {
        'grant_type': 'urn:ietf:params:oauth:grant-type:jwt-bearer',
        'assertion': 'jwt-1',
        'federation_rule_id': 'fdrl_test',
        'organization_id': '00000000-0000-0000-0000-000000000000',
        'service_account_id': 'svac_test',
        'workspace_id': 'wrkspc_test',
      });
    });

    test('reuses the token until shortly before it expires', () async {
      final fake = _Fake()..expiresIn = 600;
      var now = DateTime.utc(2026, 11, 30, 12);
      final c = FederatedCredentials(
        federationRuleId: 'fdrl_test',
        organizationId: 'org',
        identityToken: () async => 'jwt-${++fake.identityTokens}',
        client: fake.client,
        now: () => now,
      );

      await c.headers();
      now = now.add(const Duration(seconds: 470)); // 130 s left
      expect((await c.headers())['Authorization'], 'Bearer access-1');
      expect(fake.exchanges, hasLength(1));

      now = now.add(const Duration(seconds: 20)); // 110 s left: refresh
      expect((await c.headers())['Authorization'], 'Bearer access-2');
      expect(fake.exchanges, hasLength(2));
    });

    test('every exchange presents a new identity token', () async {
      final fake = _Fake()..expiresIn = 1; // always stale
      final c = anthropicCredentialsFromEnv(_federationEnv,
          client: fake.client)!;
      await c.headers();
      await c.headers();
      await c.headers();
      expect([for (final e in fake.exchanges) e['assertion']],
          ['jwt-1', 'jwt-2', 'jwt-3']);
    });

    test('concurrent callers share one exchange', () async {
      final fake = _Fake()..holdExchange = Completer<void>();
      final c = anthropicCredentialsFromEnv(_federationEnv,
          client: fake.client)!;

      final calls = [for (var i = 0; i < 6; i++) c.headers()];
      await pumpEventQueue();
      fake.holdExchange!.complete();
      final results = await Future.wait(calls);

      expect(fake.exchanges, hasLength(1));
      expect(fake.identityTokens, 1);
      expect({for (final h in results) h['Authorization']}, {'Bearer access-1'});
    });

    test('a late 401 for an old token keeps the newer one', () async {
      // Six games in flight: one call's 401 arrives after another call has
      // already replaced the token. It must not throw the new one away.
      final fake = _Fake();
      final c = anthropicCredentialsFromEnv(_federationEnv,
          client: fake.client)!;
      final first = await c.headers();
      expect(c.invalidate(first), isTrue);
      final second = await c.headers();
      expect(second['Authorization'], 'Bearer access-2');

      expect(c.invalidate(first), isTrue, reason: 'still worth one retry');
      expect((await c.headers())['Authorization'], 'Bearer access-2');
      expect(fake.exchanges, hasLength(2));
    });

    test('a failed refresh falls back on a token that is still good', () async {
      final fake = _Fake()..expiresIn = 600;
      var now = DateTime.utc(2026, 11, 30, 12);
      final c = FederatedCredentials(
        federationRuleId: 'fdrl_test',
        organizationId: 'org',
        identityToken: () async => 'jwt-${++fake.identityTokens}',
        client: fake.client,
        now: () => now,
      );
      await c.headers();

      fake.exchangeStatus = 503;
      now = now.add(const Duration(seconds: 500)); // 100 s left
      expect((await c.headers())['Authorization'], 'Bearer access-1');

      now = now.add(const Duration(seconds: 80)); // 20 s left: too close
      await expectLater(c.headers(), throwsA(isA<LlmException>()));
    });

    test('a refused exchange names the rule and leaks nothing', () async {
      final fake = _Fake()..exchangeStatus = 401;
      final c = anthropicCredentialsFromEnv(_federationEnv,
          client: fake.client)!;
      try {
        await c.headers();
        fail('expected a refusal');
      } on LlmException catch (e) {
        expect(e.statusCode, 401);
        expect(e.message, contains('fdrl_test'));
        expect(e.toString(), isNot(contains('jwt-1')));
        expect(e.toString(), isNot(contains('gh-request-token')));
      }
    });

    test('a GitHub refusal says what the job is missing', () async {
      final c = FederatedCredentials(
        federationRuleId: 'fdrl_test',
        organizationId: 'org',
        identityToken: githubIdentityToken(
          requestUrl: 'https://oidc.test/token',
          requestToken: 'gh-request-token',
          client: MockClient((_) async => http.Response('nope', 403)),
        ),
        client: MockClient((_) async => fail('must not exchange')),
      );
      try {
        await c.headers();
        fail('expected a refusal');
      } on LlmException catch (e) {
        expect(e.statusCode, 403);
        expect(e.message, contains('id-token: write'));
        expect(e.toString(), isNot(contains('gh-request-token')));
      }
    });

    test('a transport failure does not quote the request', () async {
      final c = FederatedCredentials(
        federationRuleId: 'fdrl_test',
        organizationId: 'org',
        identityToken: () async => 'jwt-secret',
        client: MockClient(
            (req) async => throw http.ClientException('boom ${req.body}')),
      );
      try {
        await c.headers();
        fail('expected a failure');
      } on LlmException catch (e) {
        expect(e.statusCode, isNull, reason: 'transient: the provider retries');
        expect(e.toString(), isNot(contains('jwt-secret')));
      }
    });
  });

  group('EvalAnthropicProvider with federation', () {
    EvalAnthropicProvider provider(_Fake fake, {int maxRetries = 2}) =>
        EvalAnthropicProvider(
          config: _config,
          credentials: anthropicCredentialsFromEnv(_federationEnv,
              client: fake.client),
          maxRetries: maxRetries,
          client: fake.client,
        );

    test('sends the bearer token, and no API key', () async {
      final fake = _Fake();
      final r = await provider(fake).complete([const ChatMessage.user('hi')]);
      expect(r.content, 'ok');
      final sent = fake.messages.single.headers;
      expect(sent['Authorization'], 'Bearer access-1');
      expect(sent['anthropic-beta'], kOAuthBetaHeader);
      expect(sent['anthropic-version'], '2023-06-01');
      expect(sent.containsKey('x-api-key'), isFalse);
    });

    test('a 401 gets one new token and one more try', () async {
      final fake = _Fake()..messageStatuses.add(401);
      final r = await provider(fake).complete([const ChatMessage.user('hi')]);
      expect(r.content, 'ok');
      expect([for (final m in fake.messages) m.headers['Authorization']],
          ['Bearer access-1', 'Bearer access-2']);
    });

    test('a second 401 is a real refusal', () async {
      final fake = _Fake()..messageStatuses.addAll([401, 401, 401]);
      await expectLater(
          provider(fake).complete([const ChatMessage.user('hi')]),
          throwsA(isA<LlmException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              // An API failure, never the model's fault: the game is voided,
              // not lost.
              .having((e) => e.modelFault, 'modelFault', isNull)));
      expect(fake.messages, hasLength(2));
      expect(fake.exchanges, hasLength(2));
    });

    test('a refused exchange fails the call without a Messages request',
        () async {
      final fake = _Fake()..exchangeStatus = 401;
      await expectLater(
          provider(fake).complete([const ChatMessage.user('hi')]),
          throwsA(isA<LlmException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.modelFault, 'modelFault', isNull)));
      expect(fake.messages, isEmpty);
      expect(fake.exchanges, hasLength(1), reason: 'a refusal is not retried');
    });

    test('an API key provider is unchanged', () async {
      final fake = _Fake();
      await EvalAnthropicProvider(
              config: _config, apiKey: 'k', maxRetries: 0, client: fake.client)
          .complete([const ChatMessage.user('hi')]);
      final sent = fake.messages.single.headers;
      expect(sent['x-api-key'], 'k');
      expect(sent.containsKey('Authorization'), isFalse);
      expect(sent.containsKey('anthropic-beta'), isFalse);
      expect(fake.exchanges, isEmpty);
    });
  });

  group('providerForConfig', () {
    test('no credentials at all names the variable to set', () {
      expect(
          () => providerForConfig(_config, const {}),
          throwsA(isA<MissingKeyException>().having((e) => e.toString(),
              'text', 'ANTHROPIC_API_KEY is not set (needed for sonnet-high).')));
    });

    test('federation set up in part says what is wrong', () {
      expect(
          () => providerForConfig(
              _config, const {'ANTHROPIC_FEDERATION_RULE_ID': 'fdrl_test'}),
          throwsA(isA<MissingKeyException>().having((e) => e.toString(), 'text',
              allOf(contains('needs both'), contains('sonnet-high')))));
    });

    test('nothing to sign in to is not a problem', () async {
      expect(await anthropicSignInProblem(const {}), isNull);
      // An API key is not checked up front: it makes no sign-in call.
      final env = {'ANTHROPIC_API_KEY': 'k'};
      providerForConfig(_config, env);
      expect(await anthropicSignInProblem(env), isNull);
    });

    test('anthropicSignInProblem reports a refusal and leaks nothing',
        () async {
      final fake = _Fake()..exchangeStatus = 401;
      final env = Map.of(_federationEnv);
      useCredentialsForTesting(
          env, anthropicCredentialsFromEnv(env, client: fake.client)!);
      final problem = await anthropicSignInProblem(env);
      expect(problem, startsWith('Claude API sign-in failed: '));
      expect(problem, contains('fdrl_test'));
      expect(problem, isNot(contains('jwt-1')));
      expect(fake.messages, isEmpty);
    });

    test('a good sign-in is reused by the run', () async {
      final fake = _Fake();
      final env = Map.of(_federationEnv);
      useCredentialsForTesting(
          env, anthropicCredentialsFromEnv(env, client: fake.client)!);
      expect(await anthropicSignInProblem(env), isNull);
      final provider = providerForConfig(_config, env) as EvalAnthropicProvider;
      expect((await provider.credentials.headers())['Authorization'],
          'Bearer access-1');
      expect(fake.exchanges, hasLength(1));
    });

    test('configs in one run share one set of credentials', () {
      final env = Map.of(_federationEnv);
      final a = providerForConfig(_config, env) as EvalAnthropicProvider;
      final b = providerForConfig(_config, env) as EvalAnthropicProvider;
      expect(identical(a.credentials, b.credentials), isTrue);
    });
  });
}
