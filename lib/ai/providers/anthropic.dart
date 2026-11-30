// Anthropic Messages API provider (https://api.anthropic.com/v1/messages).

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../provider.dart';

class AnthropicProvider implements LlmProvider {
  final String baseUrl;
  final String apiKey;
  final String model;
  final String apiVersion;
  final http.Client _client;

  AnthropicProvider({
    required this.apiKey,
    required this.model,
    String? baseUrl,
    this.apiVersion = '2023-06-01',
    http.Client? client,
  })  : baseUrl = baseUrl ?? 'https://api.anthropic.com',
        _client = client ?? http.Client();

  @override
  String get displayName => 'Anthropic · $model';

  @override
  Future<LlmResponse> complete(
    List<ChatMessage> messages, {
    double? temperature,
    int? maxTokens,
    Map<String, dynamic>? jsonSchema,
    String schemaName = 'response',
  }) async {
    // Anthropic models follow "respond only with JSON" prompt instructions
    // reliably, so [jsonSchema] is advisory here and not sent on the wire.
    // Anthropic takes the system prompt as a top-level field, not a message.
    final systemParts = messages
        .where((m) => m.role == ChatRole.system)
        .map((m) => m.content)
        .toList();
    final turns = [
      for (final m in messages.where((m) => m.role != ChatRole.system))
        {
          'role': m.role == ChatRole.assistant ? 'assistant' : 'user',
          'content': m.content,
        }
    ];

    final uri = Uri.parse('${_trim(baseUrl)}/v1/messages');
    final body = <String, dynamic>{
      'model': model,
      'max_tokens': maxTokens ?? 1024,
      'messages': turns,
      if (systemParts.isNotEmpty) 'system': systemParts.join('\n\n'),
      'temperature': ?temperature,
    };

    http.Response res;
    try {
      res = await _client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'x-api-key': apiKey,
              'anthropic-version': apiVersion,
              // Allow calls from a browser (Flutter web).
              'anthropic-dangerous-direct-browser-access': 'true',
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 90));
    } catch (e) {
      throw LlmException('Request to $uri failed: $e');
    }

    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw LlmException(_errorMessage(res.body), statusCode: res.statusCode);
    }

    try {
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final content = json['content'] as List?;
      if (content == null || content.isEmpty) {
        throw LlmException('Empty content in response.');
      }
      final text = StringBuffer();
      final thinking = StringBuffer();
      for (final block in content) {
        if (block is Map) {
          if (block['type'] == 'text') {
            text.write(block['text'] ?? '');
          } else if (block['type'] == 'thinking') {
            thinking.write(block['thinking'] ?? '');
          }
        }
      }
      return LlmResponse(
        content: text.toString(),
        reasoning: thinking.isEmpty ? null : thinking.toString(),
        raw: res.body,
      );
    } on LlmException {
      rethrow;
    } catch (e) {
      throw LlmException('Failed to parse response: $e');
    }
  }

  static String _trim(String url) =>
      url.endsWith('/') ? url.substring(0, url.length - 1) : url;

  static String _errorMessage(String body) {
    try {
      final json = jsonDecode(body);
      if (json is Map && json['error'] != null) {
        final err = json['error'];
        if (err is Map && err['message'] != null) return err['message'];
        return err.toString();
      }
    } catch (_) {}
    return body.isEmpty ? 'Request failed.' : body;
  }
}
