import 'dart:convert';

import 'package:secret_agent_arena/ai/provider.dart';
import 'package:secret_agent_arena/ai/providers/openai_compatible.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('OpenAiCompatibleProvider.modelsUrl', () {
    test('resolves /v1/models from any base URL form', () {
      expect(OpenAiCompatibleProvider.modelsUrl('http://127.0.0.1:1234'),
          'http://127.0.0.1:1234/v1/models');
      expect(OpenAiCompatibleProvider.modelsUrl('http://127.0.0.1:1234/v1'),
          'http://127.0.0.1:1234/v1/models');
      expect(
          OpenAiCompatibleProvider.modelsUrl(
              'http://127.0.0.1:1234/v1/chat/completions'),
          'http://127.0.0.1:1234/v1/models');
    });
  });

  group('OpenAiCompatibleProvider.fetchModels', () {
    test('parses and sorts model ids from the data array', () async {
      Uri? hit;
      final client = MockClient((req) async {
        hit = req.url;
        return http.Response(
          jsonEncode({
            'data': [
              {'id': 'google/gemma-4-12b'},
              {'id': 'llama-3.2-3b-instruct'},
            ]
          }),
          200,
        );
      });
      final models = await OpenAiCompatibleProvider.fetchModels(
          baseUrl: 'http://127.0.0.1:1234', client: client);
      expect(hit.toString(), 'http://127.0.0.1:1234/v1/models');
      expect(models, ['google/gemma-4-12b', 'llama-3.2-3b-instruct']);
    });

    test('throws a clear error on a non-JSON / wrong endpoint response', () async {
      final client =
          MockClient((req) async => http.Response('<html>not json</html>', 200));
      expect(
        () => OpenAiCompatibleProvider.fetchModels(
            baseUrl: 'http://127.0.0.1:1234', client: client),
        throwsA(isA<LlmException>()),
      );
    });
  });

  group('OpenAiCompatibleProvider.fetchModelInfos', () {
    test('uses the LM Studio native API for context length + loaded state',
        () async {
      final client = MockClient((req) async {
        expect(req.url.path, '/api/v0/models'); // native endpoint, not /v1
        return http.Response(
          jsonEncode({
            'data': [
              {
                'id': 'google/gemma-4-12b',
                'type': 'llm',
                'state': 'loaded',
                'max_context_length': 131072,
                'loaded_context_length': 8192,
              },
              {
                'id': 'text-embedding',
                'type': 'embeddings',
                'state': 'not-loaded',
              },
            ]
          }),
          200,
        );
      });
      final models = await OpenAiCompatibleProvider.fetchModelInfos(
          baseUrl: 'http://127.0.0.1:1234',
          tryLmStudioApi: true,
          client: client);
      // The embedding model is filtered out.
      expect(models.length, 1);
      expect(models.single.id, 'google/gemma-4-12b');
      expect(models.single.loaded, true);
      expect(models.single.contextLength, 8192); // prefers loaded length
    });

    test('falls back to /v1/models when the native API is unavailable',
        () async {
      final client = MockClient((req) async {
        if (req.url.path == '/api/v0/models') {
          return http.Response('not found', 404);
        }
        return http.Response(
            jsonEncode({
              'data': [
                {'id': 'llama3.1'}
              ]
            }),
            200);
      });
      final models = await OpenAiCompatibleProvider.fetchModelInfos(
          baseUrl: 'http://127.0.0.1:11434',
          tryLmStudioApi: true,
          client: client);
      expect(models.single.id, 'llama3.1');
      expect(models.single.contextLength, isNull);
    });
  });

  group('OpenAiCompatibleProvider.chatCompletionsUrl', () {
    String url(String base) => OpenAiCompatibleProvider.chatCompletionsUrl(base);

    test('adds /v1 for a bare host (the common LM Studio mistake)', () {
      expect(url('http://127.0.0.1:1234'),
          'http://127.0.0.1:1234/v1/chat/completions');
      expect(url('http://127.0.0.1:1234/'),
          'http://127.0.0.1:1234/v1/chat/completions');
    });

    test('respects an explicit /v1 base', () {
      expect(url('http://127.0.0.1:1234/v1'),
          'http://127.0.0.1:1234/v1/chat/completions');
      expect(url('https://api.openai.com/v1'),
          'https://api.openai.com/v1/chat/completions');
    });

    test('uses a full endpoint as given', () {
      expect(url('http://127.0.0.1:1234/v1/chat/completions'),
          'http://127.0.0.1:1234/v1/chat/completions');
    });

    test('respects a custom non-empty path', () {
      expect(url('https://proxy.example.com/openai/v1'),
          'https://proxy.example.com/openai/v1/chat/completions');
    });
  });

  group('fitMaxTokens', () {
    final shortPrompt = [const ChatMessage.user('hello there')];

    test('returns the request unchanged when no context limit is set', () {
      expect(fitMaxTokens(shortPrompt, 2048, null), 2048);
    });

    test('returns the request when it comfortably fits the window', () {
      expect(fitMaxTokens(shortPrompt, 2048, 8192), 2048);
    });

    test('caps the completion so prompt + completion fit the window', () {
      // Big prompt, small window: completion must shrink.
      final bigPrompt = [ChatMessage.user('word ' * 1000)]; // ~5000 chars
      final capped = fitMaxTokens(bigPrompt, 2048, 2048);
      expect(capped, isNotNull);
      expect(capped! < 2048, true);
    });

    test('never returns below the floor even with a tiny window', () {
      final bigPrompt = [ChatMessage.user('word ' * 2000)];
      expect(fitMaxTokens(bigPrompt, 2048, 1024), 256);
    });
  });
}
