// Sign-in with GitHub, for runs on a visitor's own keys.
//
// The page sends the visitor to GitHub, which sends them back with a code. The
// code is worth nothing without this server's client secret and the page's
// own `verifier` (PKCE), so one lifted from an address bar cannot be used.
//
// It asks GitHub for no permissions: the token can read a public profile and
// nothing else. It is used once, to ask who they are, and then dropped.

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'byok.dart';

class GitHubSignIn implements SignIn {
  final String clientId;
  final String clientSecret;

  /// Where GitHub sends visitors back to: must match the OAuth app's setting.
  final String redirectUri;
  final http.Client _client;
  GitHubSignIn({
    required this.clientId,
    required this.clientSecret,
    required this.redirectUri,
    http.Client? client,
  }) : _client = client ?? http.Client();

  static const _refused = ByokRejection('GitHub did not confirm that sign-in. Try again.');

  @override
  Future<VerifiedUser> verify({required String code, required String verifier}) async {
    try {
      final granted = await _json(_client.post(
        Uri.https('github.com', '/login/oauth/access_token'),
        headers: {'accept': 'application/json', 'user-agent': 'secret-agent-arena'},
        body: {
          'client_id': clientId,
          'client_secret': clientSecret,
          'code': code,
          'redirect_uri': redirectUri,
          'code_verifier': verifier,
        },
      ));
      final token = granted['access_token']; // absent when GitHub refuses
      if (token is! String) throw _refused;
      final user = await _json(_client.get(Uri.https('api.github.com', '/user'), headers: {
        'authorization': 'Bearer $token',
        'accept': 'application/vnd.github+json',
        'user-agent': 'secret-agent-arena',
      }));
      final id = user['id'], login = user['login'];
      // The login is written into a public issue as a mention.
      if (id is! int || login is! String || !RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(login)) {
        throw _refused;
      }
      return VerifiedUser(subject: 'github:$id', login: login);
    } catch (_) {
      throw _refused; // never the reason: it could quote the request
    }
  }

  Future<Map<String, dynamic>> _json(Future<http.Response> sent) async {
    final res = await sent.timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) throw _refused;
    return jsonDecode(res.body) as Map<String, dynamic>;
  }
}
