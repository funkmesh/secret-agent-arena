// How the eval harness signs a request to the Claude API.
//
// Two ways, picked from the environment by [anthropicCredentialsFromEnv]:
//
//   * An API key (`ANTHROPIC_API_KEY`), sent as `x-api-key`. This is what a
//     run on your own machine uses. A non-empty key always wins.
//
//   * Workload identity federation, for GitHub Actions. No key is stored
//     anywhere. The job asks GitHub for a signed identity token (a JWT that
//     says "this is repository X, on branch Y"), and exchanges it at
//     `POST /v1/oauth/token` for a Claude API access token that lives about
//     ten minutes. A federation rule in the Claude Console decides which
//     repositories and branches may do that.
//     https://platform.claude.com/docs/en/manage-claude/wif-providers/github-actions
//
// Three properties of the federated path shape this file:
//
//   * The access token is short-lived (at most twice the remaining life of
//     the GitHub token, which is about five minutes), and a run lasts far
//     longer. So the token is refreshed in-process, shortly before it expires.
//   * A GitHub identity token can be exchanged ONCE. Every exchange fetches a
//     new one; none is ever cached or retried.
//   * Games run concurrently. Refresh is single-flight: callers that find the
//     token stale all wait on the same exchange.
//
// NOTHING SECRET MAY LEAVE THIS FILE EXCEPT IN A REQUEST HEADER. Game records
// are published, and a failed call's message ends up in them. No exception
// thrown here contains a token, a JWT or a response body.

import 'dart:async';
import 'dart:convert';

import 'package:secret_agent_arena/ai/provider.dart';
import 'package:http/http.dart' as http;

/// Signs requests to the Claude API.
abstract class AnthropicCredentials {
  /// The headers that authenticate one request. Throws [LlmException] when no
  /// credential can be obtained.
  Future<Map<String, String>> headers();

  /// Tells the credentials the API just rejected the [rejected] headers
  /// (HTTP 401). Returns true when a fresh credential may succeed, so the
  /// caller should try the request once more.
  bool invalidate(Map<String, String> rejected);
}

/// A long-lived API key.
class ApiKeyCredentials implements AnthropicCredentials {
  final String _apiKey;
  const ApiKeyCredentials(String apiKey) : _apiKey = apiKey;

  @override
  Future<Map<String, String>> headers() async => {'x-api-key': _apiKey};

  /// A rejected key stays rejected.
  @override
  bool invalidate(Map<String, String> rejected) => false;
}

/// The audience asked for on the GitHub identity token. The federation rule
/// matches on it, so a token minted for another service cannot be replayed
/// here.
const String kAnthropicOidcAudience = 'https://api.anthropic.com';

/// Sent with a federated access token. Access tokens are OAuth tokens, and
/// Anthropic's notes on OAuth tokens say the Messages API takes them only with
/// this flag. Its GitHub Actions guide shows a request without it, at a newer
/// API version than this harness pins. NOT YET SETTLED BY A REAL CALL: if the
/// first federated run is rejected for this header, remove it here.
const String kOAuthBetaHeader = 'oauth-2025-04-20';

/// Fetches a new GitHub Actions identity token on every call.
///
/// GitHub gives a job that has `id-token: write` a request URL and a request
/// token, both valid for the whole job. Each call returns a new JWT that
/// lives about five minutes.
Future<String> Function() githubIdentityToken({
  required String requestUrl,
  required String requestToken,
  String audience = kAnthropicOidcAudience,
  http.Client? client,
  Duration timeout = const Duration(seconds: 30),
}) {
  final c = client ?? http.Client();
  return () async {
    final sep = requestUrl.contains('?') ? '&' : '?';
    final uri = Uri.parse(
        '$requestUrl${sep}audience=${Uri.encodeQueryComponent(audience)}');
    http.Response res;
    try {
      res = await c.get(uri, headers: {
        'Authorization': 'Bearer $requestToken',
        'Accept': 'application/json',
      }).timeout(timeout);
    } catch (e) {
      // The exception's text can quote the request; say only its type.
      throw LlmException(
          'Could not reach GitHub for an identity token (${e.runtimeType}).');
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw LlmException(
          'GitHub refused to issue an identity token. Does the job have '
          '`id-token: write`?',
          statusCode: res.statusCode);
    }
    Object? value;
    try {
      value = (jsonDecode(res.body) as Map)['value'];
    } catch (_) {
      value = null;
    }
    if (value is! String || value.isEmpty) {
      throw LlmException('GitHub returned no identity token.');
    }
    return value;
  };
}

/// Exchanges an identity token for a short-lived Claude API access token, and
/// keeps that token fresh.
class FederatedCredentials implements AnthropicCredentials {
  /// The federation rule to evaluate (`fdrl_...`).
  final String federationRuleId;

  /// The Anthropic organization's UUID.
  final String organizationId;

  /// The rule's target service account (`svac_...`). Optional: the rule, not
  /// this field, decides which account the token acts as.
  final String? serviceAccountId;

  /// The workspace to scope the token to (`wrkspc_...`). Needed only when the
  /// rule covers more than one workspace.
  final String? workspaceId;

  /// Returns a NEW identity token on every call. See the file header.
  final Future<String> Function() identityToken;

  final String baseUrl;
  final Duration timeout;

  /// Refresh this long before the token expires. A request that starts with a
  /// token about to expire can be rejected halfway through its retries.
  final Duration refreshBefore;

  /// A refresh that fails may fall back on the token in hand while it has at
  /// least this long to live.
  final Duration usableFor;

  final http.Client _client;
  final DateTime Function() _now;

  String? _token;
  DateTime? _expiresAt;
  Future<String>? _inFlight;

  /// How many exchanges have been made. For tests and run summaries.
  int exchanges = 0;

  FederatedCredentials({
    required this.federationRuleId,
    required this.organizationId,
    required this.identityToken,
    this.serviceAccountId,
    this.workspaceId,
    this.baseUrl = 'https://api.anthropic.com',
    this.timeout = const Duration(seconds: 30),
    this.refreshBefore = const Duration(seconds: 120),
    this.usableFor = const Duration(seconds: 30),
    http.Client? client,
    DateTime Function()? now,
  })  : _client = client ?? http.Client(),
        _now = now ?? DateTime.now;

  @override
  Future<Map<String, String>> headers() async => {
        'Authorization': 'Bearer ${await _accessToken()}',
        'anthropic-beta': kOAuthBetaHeader,
      };

  @override
  bool invalidate(Map<String, String> rejected) {
    // Forget the token only if it is the one that was rejected. With several
    // games in flight, a slower call's 401 must not throw away the token a
    // faster call has just obtained.
    if (_token != null && rejected['Authorization'] == 'Bearer $_token') {
      _token = null;
      _expiresAt = null;
    }
    return true;
  }

  Duration? get _remaining => _expiresAt?.difference(_now());

  Future<String> _accessToken() async {
    final token = _token;
    final left = _remaining;
    if (token != null && left != null && left > refreshBefore) return token;
    try {
      // Single-flight: every caller that arrives while an exchange is running
      // waits on that one. A second exchange would need a second identity
      // token and buy nothing.
      return await (_inFlight ??=
          _exchange().whenComplete(() => _inFlight = null));
    } on LlmException {
      // The token in hand is still good for a little while; use it and let
      // the next call try the refresh again.
      final stillLeft = _remaining;
      if (_token != null && stillLeft != null && stillLeft > usableFor) {
        return _token!;
      }
      rethrow;
    }
  }

  Future<String> _exchange() async {
    final jwt = await identityToken();
    final uri = Uri.parse('${_trim(baseUrl)}/v1/oauth/token');
    http.Response res;
    try {
      res = await _client
          .post(uri,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'grant_type': 'urn:ietf:params:oauth:grant-type:jwt-bearer',
                'assertion': jwt,
                'federation_rule_id': federationRuleId,
                'organization_id': organizationId,
                if (serviceAccountId != null)
                  'service_account_id': serviceAccountId,
                if (workspaceId != null) 'workspace_id': workspaceId,
              }))
          .timeout(timeout);
    } catch (e) {
      throw LlmException(
          'Could not reach the Claude API to exchange the identity token '
          '(${e.runtimeType}).');
    }
    exchanges++;
    if (res.statusCode < 200 || res.statusCode >= 300) {
      // A refused exchange answers with the same opaque 401 whichever check
      // failed. The reason is in the Claude Console, under Workload identity,
      // Authentication history.
      throw LlmException(
          'The Claude API refused the identity token exchange for federation '
          'rule $federationRuleId. The reason is in the Claude Console under '
          'Workload identity, Authentication history.',
          statusCode: res.statusCode);
    }
    Object? token;
    Object? expiresIn;
    try {
      final body = jsonDecode(res.body) as Map;
      token = body['access_token'];
      expiresIn = body['expires_in'];
    } catch (_) {
      token = null;
    }
    if (token is! String || token.isEmpty) {
      throw LlmException(
          'The Claude API token exchange returned no access token.');
    }
    final seconds = expiresIn is num ? expiresIn.toInt() : 60;
    _token = token;
    _expiresAt = _now().add(Duration(seconds: seconds));
    return token;
  }

  static String _trim(String url) =>
      url.endsWith('/') ? url.substring(0, url.length - 1) : url;
}

/// Federation is set up only in part, so no credential can be built.
class CredentialsConfigException implements Exception {
  final String message;
  const CredentialsConfigException(this.message);
  @override
  String toString() => message;
}

/// The credentials the environment describes, or null when it describes none.
///
/// A non-empty `ANTHROPIC_API_KEY` wins. An empty one counts as unset: an
/// unset repository secret reaches a workflow step as an empty string.
/// Otherwise, `ANTHROPIC_FEDERATION_RULE_ID` and `ANTHROPIC_ORGANIZATION_ID`
/// together turn on federation, which needs the two variables GitHub Actions
/// gives a job that has `id-token: write`.
///
/// Throws [CredentialsConfigException] when federation is asked for but
/// cannot work, so the run stops before it plays a game.
AnthropicCredentials? anthropicCredentialsFromEnv(
  Map<String, String> env, {
  http.Client? client,
}) {
  String v(String name) => (env[name] ?? '').trim();

  final apiKey = env['ANTHROPIC_API_KEY'] ?? '';
  if (apiKey.trim().isNotEmpty) return ApiKeyCredentials(apiKey);

  final rule = v('ANTHROPIC_FEDERATION_RULE_ID');
  final org = v('ANTHROPIC_ORGANIZATION_ID');
  if (rule.isEmpty && org.isEmpty) return null;
  if (rule.isEmpty || org.isEmpty) {
    throw const CredentialsConfigException(
        'Claude API federation needs both ANTHROPIC_FEDERATION_RULE_ID and '
        'ANTHROPIC_ORGANIZATION_ID.');
  }
  final requestUrl = v('ACTIONS_ID_TOKEN_REQUEST_URL');
  final requestToken = v('ACTIONS_ID_TOKEN_REQUEST_TOKEN');
  if (requestUrl.isEmpty || requestToken.isEmpty) {
    throw const CredentialsConfigException(
        'Claude API federation is configured, but this is not a GitHub '
        'Actions job that may request an identity token. Give the job '
        '`permissions: id-token: write`, or set ANTHROPIC_API_KEY.');
  }
  final account = v('ANTHROPIC_SERVICE_ACCOUNT_ID');
  final workspace = v('ANTHROPIC_WORKSPACE_ID');
  return FederatedCredentials(
    federationRuleId: rule,
    organizationId: org,
    serviceAccountId: account.isEmpty ? null : account,
    workspaceId: workspace.isEmpty ? null : workspace,
    identityToken: githubIdentityToken(
      requestUrl: requestUrl,
      requestToken: requestToken,
      client: client,
    ),
    client: client,
  );
}
