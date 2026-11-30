// Google Gemini provider (generateContent REST API).

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../provider.dart';

class GoogleProvider implements LlmProvider {
  final String baseUrl;
  final String apiKey;
  final String model;
  final http.Client _client;

  GoogleProvider({
    required this.apiKey,
    required this.model,
    String? baseUrl,
    http.Client? client,
  })  : baseUrl = baseUrl ?? 'https://generativelanguage.googleapis.com/v1beta',
        _client = client ?? http.Client();

  @override
  String get displayName => 'Google · $model';

  @override
  Future<LlmResponse> complete(
    List<ChatMessage> messages, {
    double? temperature,
    int? maxTokens,
    Map<String, dynamic>? jsonSchema,
    String schemaName = 'response',
  }) async {
    final systemParts = messages
        .where((m) => m.role == ChatRole.system)
        .map((m) => m.content)
        .toList();
    final contents = [
      for (final m in messages.where((m) => m.role != ChatRole.system))
        {
          'role': m.role == ChatRole.assistant ? 'model' : 'user',
          'parts': [
            {'text': m.content}
          ],
        }
    ];

    final uri = Uri.parse(
        '${_trim(baseUrl)}/models/$model:generateContent?key=$apiKey');
    final body = <String, dynamic>{
      'contents': contents,
      if (systemParts.isNotEmpty)
        'systemInstruction': {
          'parts': [
            {'text': systemParts.join('\n\n')}
          ]
        },
      'generationConfig': {
        'temperature': ?temperature,
        'maxOutputTokens': ?maxTokens,
        // JSON mode keeps Gemini's output a single parseable object.
        if (jsonSchema != null) 'responseMimeType': 'application/json',
      },
    };

    http.Response res;
    try {
      res = await _client
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 90));
    } catch (e) {
      throw LlmException('Request to Gemini failed: $e');
    }

    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw LlmException(_errorMessage(res.body), statusCode: res.statusCode);
    }

    try {
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final candidates = json['candidates'] as List?;
      if (candidates == null || candidates.isEmpty) {
        final feedback = json['promptFeedback'];
        throw LlmException(
            'No candidates in response${feedback != null ? ' (blocked: $feedback)' : ''}.');
      }
      final parts =
          candidates.first['content']?['parts'] as List? ?? const [];
      final text = StringBuffer();
      final thinking = StringBuffer();
      for (final p in parts) {
        if (p is Map && p['text'] != null) {
          // Gemini marks chain-of-thought parts with `thought: true`.
          if (p['thought'] == true) {
            thinking.write(p['text']);
          } else {
            text.write(p['text']);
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
      throw LlmException('Failed to parse Gemini response: $e');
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
