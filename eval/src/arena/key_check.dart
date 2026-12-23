// Asks each provider whether a visitor's key is valid, before a run starts.
//
// Every team in a run needs a working key. Without this, one bad key was found
// out only by its games failing, after the other keys had paid for theirs.
//
// The calls are free (they list models, or describe the key) and go only to
// the provider the key belongs to. Only a plain "this key is not valid" stops
// a run: a key may be allowed to play and not to list models, and a provider
// that cannot be reached now may answer in a minute.

import 'dart:async';

import 'package:http/http.dart' as http;

/// Names from [credentials] (provider id to key) that their provider refuses.
typedef KeyChecker = Future<List<String>> Function(Map<String, String> credentials);

({Uri url, Map<String, String> headers})? _question(String provider, String key) =>
    switch (provider) {
      'anthropic' => (
          url: Uri.https('api.anthropic.com', '/v1/models', {'limit': '1'}),
          headers: {'x-api-key': key, 'anthropic-version': '2023-06-01'},
        ),
      'openai' => (
          url: Uri.https('api.openai.com', '/v1/models'),
          headers: {'authorization': 'Bearer $key'},
        ),
      // In a header: a key in a URL ends up in logs.
      'google' => (
          url: Uri.https('generativelanguage.googleapis.com', '/v1beta/models', {'pageSize': '1'}),
          headers: {'x-goog-api-key': key},
        ),
      // Its model list is public, so ask about the key itself.
      'openrouter' => (
          url: Uri.https('openrouter.ai', '/api/v1/key'),
          headers: {'authorization': 'Bearer $key'},
        ),
      _ => null, // not known how to ask: the run will tell
    };

KeyChecker httpKeyChecker({http.Client? client}) {
  final web = client ?? http.Client();
  return (credentials) async {
    final refused = await Future.wait(credentials.entries.map((e) async {
      final q = _question(e.key, e.value);
      if (q == null) return null;
      try {
        final res = await web
            .get(q.url, headers: q.headers)
            .timeout(const Duration(seconds: 10));
        final invalid = res.statusCode == 401 ||
            // Google's way of saying it.
            (res.statusCode == 400 && res.body.contains('API_KEY_INVALID'));
        return invalid ? e.key : null;
      } catch (_) {
        return null; // never logged: it could quote the request
      }
    }));
    return refused.nonNulls.toList();
  };
}
