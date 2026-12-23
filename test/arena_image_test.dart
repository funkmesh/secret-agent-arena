// The server's key check, and the image it is deployed as.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../eval/src/arena/key_check.dart';

void main() {
  test('only a plain "not valid" refuses a key, and each goes to its own provider', () async {
    final sent = <String, String>{};
    Future<List<String>> check(Map<String, String> keys, http.Response Function(String host) answer) =>
        httpKeyChecker(client: MockClient((q) async {
          sent[q.url.host] = '${q.headers}';
          expect('${q.url}', isNot(contains('KEY-')), reason: 'a key in a URL is logged');
          return answer(q.url.host);
        }))(keys);
    const keys = {'anthropic': 'KEY-A', 'openai': 'KEY-O', 'google': 'KEY-G', 'openrouter': 'KEY-R', 'deepseek': 'KEY-D'};
    expect(await check(keys, (_) => http.Response('{}', 200)), isEmpty);
    sent.forEach((host, headers) {
      final own = {'api.anthropic.com': 'KEY-A', 'api.openai.com': 'KEY-O',
        'generativelanguage.googleapis.com': 'KEY-G', 'openrouter.ai': 'KEY-R'}[host]!;
      expect(RegExp('KEY-.').allMatches(headers).map((m) => m[0]).toSet(), {own});
    });
    expect(sent, hasLength(4));
    expect(await check(keys, (h) => http.Response('{}', h.contains('openai') ? 401 : 200)), ['openai']);
    expect(await check(keys, (h) => http.Response('{"reason":"API_KEY_INVALID"}', h.contains('google') ? 400 : 200)), ['google']);
    // May not list models, or is having a bad day: the run will tell.
    expect(await check(keys, (_) => http.Response('{}', 403)), isEmpty);
    expect(await check(keys, (_) => throw const SocketException('down')), isEmpty);
  });

  test('the image uses the package versions that are tested', () {
    final lock = File('pubspec.lock').readAsStringSync();
    final image = File('arena/server/pubspec.yaml').readAsStringSync();
    for (final name in ['crypto', 'http']) {
      final tested = RegExp('\\n  $name:\\n(?:    .*\\n)*?    version: "(.*)"').firstMatch(lock)![1];
      expect(image, contains('\n  $name: $tested\n'));
    }
  });
}
