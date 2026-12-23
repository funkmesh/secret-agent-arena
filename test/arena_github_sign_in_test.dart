// Sign-in with GitHub, against a stand-in for GitHub.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../eval/src/arena/byok.dart';
import '../eval/src/arena/github_sign_in.dart';

void main() {
  late List<http.Request> sent;
  Future<VerifiedUser> signIn({Object token = const {'access_token': 'TOKEN'}, Object user = const {'id': 7, 'login': 'some-visitor'}, int status = 200}) {
    sent = [];
    return GitHubSignIn(
      clientId: 'id', clientSecret: 'SECRET', redirectUri: 'https://arena.example/',
      client: MockClient((q) async {
        sent.add(q);
        return q.url.host == 'github.com'
            ? http.Response(jsonEncode(token), 200)
            : http.Response(jsonEncode(user), status);
      }),
    ).verify(code: 'CODE', verifier: 'VERIFIER');
  }

  test('a code becomes a user, by the id that never changes', () async {
    final user = await signIn();
    expect((user.subject, user.login), ('github:7', 'some-visitor'));
    expect(sent.first.bodyFields, {
      'client_id': 'id', 'client_secret': 'SECRET', 'code': 'CODE',
      'redirect_uri': 'https://arena.example/', 'code_verifier': 'VERIFIER',
    });
    expect(sent.last.url.toString(), 'https://api.github.com/user');
    // Addresses end up in logs.
    for (final q in sent) {
      expect('${q.url}', isNot(matches('SECRET|CODE|TOKEN')));
    }
  });

  test('anything else is refused, without saying why', () async {
    for (final attempt in [
      () => signIn(token: {'error': 'bad_verification_code'}), // GitHub sends this with a 200
      () => signIn(status: 401),
      () => signIn(user: {'login': 'no-id'}),
      () => signIn(user: {'id': 7, 'login': 'a b @everyone'}), // goes into a public issue
      () => signIn(user: []),
    ]) {
      await expectLater(attempt(), throwsA(isA<ByokRejection>()
          .having((e) => e.message, 'message', isNot(matches('SECRET|CODE|TOKEN|bad_')))));
    }
  });
}
