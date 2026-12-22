// Token usage has to survive the whole trip — provider -> response -> recorded
// call -> event summary -> leaderboard — and "the provider did not say" must
// stay null at every step rather than turning into a made-up zero.

import 'dart:convert';

import 'package:secret_agent_arena/ai/provider.dart';
import 'package:secret_agent_arena/ai/providers/openai_compatible.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../eval/src/arena/arena_runner.dart';
import '../eval/src/arena/eval_sets.dart';
import '../eval/src/arena/game_record.dart';
import '../eval/src/arena/harness.dart';
import '../eval/src/arena/site_builder.dart';
import '../eval/src/eval_anthropic_provider.dart';
import '../eval/src/eval_config.dart';

/// A bot-like player that reports (or withholds) usage on every reply.
class _Metered implements LlmProvider {
  final int? input, output;
  String? _target;
  _Metered({this.input, this.output});

  @override
  String get displayName => 'metered';

  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
      {double? temperature,
      int? maxTokens,
      Map<String, dynamic>? jsonSchema,
      String schemaName = 'response'}) async {
    final user = messages.firstWhere((m) => m.role == ChatRole.user).content;
    String reply;
    if (messages.first.content.contains('Spymaster in')) {
      _target = RegExp(r'make them guess ALL of these: ([A-Z]+)')
          .firstMatch(user)!
          .group(1);
      reply = '{"reasoning":"r","word":"ORCHARD","count":1}';
    } else {
      reply = '{"reasoning":"r","guesses":["$_target"]}';
    }
    return LlmResponse(
        content: reply, inputTokens: input, outputTokens: output);
  }
}

ArenaSide _side(String id, LlmProvider p) {
  final actor = ArenaActor(configId: id, provider: p, maxTokens: 1000);
  return ArenaSide(teamId: id, spymaster: actor, operative: actor);
}

void main() {
  test('OpenAI-compatible provider reports usage from the response body',
      () async {
    final p = OpenAiCompatibleProvider(
      baseUrl: 'http://test/v1',
      model: 'm',
      client: MockClient((req) async => http.Response(
          jsonEncode({
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {'content': '{}'}
              }
            ],
            'usage': {
              'prompt_tokens': 812,
              'completion_tokens': 2040,
              'prompt_tokens_details': {'cached_tokens': 500},
            },
            'model': 'm-2026-01-01',
          }),
          200)),
    );
    final r = await p.complete([const ChatMessage.user('hi')]);
    expect(r.inputTokens, 812);
    expect(r.outputTokens, 2040);
    expect(r.cachedInputTokens, 500);
    // What the alias `m` resolved to, as the provider reported it.
    expect(r.servedModel, 'm-2026-01-01');
  });

  test('a body with no usage block gives null, not zero', () async {
    final p = OpenAiCompatibleProvider(
      baseUrl: 'http://test/v1',
      model: 'm',
      client: MockClient((req) async => http.Response(
          jsonEncode({
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {'content': '{}'}
              }
            ]
          }),
          200)),
    );
    final r = await p.complete([const ChatMessage.user('hi')]);
    expect(r.inputTokens, isNull);
    expect(r.outputTokens, isNull);
    expect(r.servedModel, isNull);
  });

  test('Anthropic provider sums cached and uncached input tokens', () async {
    const config = EvalConfig(
      id: 'c',
      label: 'c',
      model: 'claude-opus-5',
      effortTier: 'high',
      effortParam: 'high',
      thinking: ThinkingMode.adaptive,
      budgetTokens: null,
      maxTokens: 64000,
      inputPricePerMTok: 5,
      outputPricePerMTok: 25,
    );
    final events = [
      {
        'type': 'message_start',
        'message': {
          'model': 'claude-opus-5-20260101',
          'usage': {
            'input_tokens': 100,
            'cache_read_input_tokens': 900,
            'cache_creation_input_tokens': 50,
          }
        }
      },
      {
        'type': 'content_block_delta',
        'delta': {'type': 'text_delta', 'text': '{"word":"X","count":1}'}
      },
      {
        'type': 'message_delta',
        'delta': {'stop_reason': 'end_turn'},
        'usage': {'output_tokens': 321}
      },
    ];
    final body = events.map((e) => 'data: ${jsonEncode(e)}\n\n').join();
    final p = EvalAnthropicProvider(
      config: config,
      apiKey: 'PLACEHOLDER',
      maxRetries: 0,
      client: MockClient.streaming((req, _) async =>
          http.StreamedResponse(Stream.value(utf8.encode(body)), 200)),
    );
    final r = await p.complete([const ChatMessage.user('hi')]);
    expect(r.inputTokens, 1050);
    expect(r.outputTokens, 321);
    // The cache counts are part of the 1050, kept so the bill can be worked out.
    expect(r.cachedInputTokens, 900);
    expect(r.cacheWriteTokens, 50);
    expect(r.servedModel, 'claude-opus-5-20260101');
  });

  test('a partly reported event gives NO total rather than an understated one',
      () {
    const call = ArenaCall(
        messages: [], maxTokens: 1, answer: '', thinking: '', latencyMs: 1);
    const metered = ArenaCall(
        messages: [],
        maxTokens: 1,
        answer: '',
        thinking: '',
        latencyMs: 1,
        inputTokens: 10,
        outputTokens: 500);
    ArenaEvent event(List<ArenaCall> calls) => ArenaEvent(
        seq: 1,
        turn: 1,
        team: 'red',
        role: 'spymaster',
        configId: 'c',
        ok: true,
        calls: calls);
    expect(event([metered, metered]).toJson(withCalls: false)['outputTokens'],
        1000);
    // One silent retry: 500 would be a lie.
    expect(
        event([metered, call])
            .toJson(withCalls: false)
            .containsKey('outputTokens'),
        isFalse);
  });

  test('a call keeps its cache counts and tier; an unmetered one adds no keys',
      () {
    const billed = ArenaCall(
        messages: [],
        maxTokens: 1,
        answer: '',
        thinking: '',
        latencyMs: 1,
        inputTokens: 1000,
        outputTokens: 5,
        cachedInputTokens: 900,
        cacheWriteTokens: 0,
        serviceTier: 'flex',
        servedModel: 'model-2026-01-01',
        sentTier: 'standard');
    final json = billed.atStep(2).toJson();
    expect(json['servedModel'], 'model-2026-01-01');
    expect(json['cachedInputTokens'], 900);
    expect(json['cacheWriteTokens'], 0);
    expect(json['serviceTier'], 'flex');
    expect(json['sentTier'], 'standard');
    const plain = ArenaCall(
        messages: [], maxTokens: 1, answer: '', thinking: '', latencyMs: 1);
    expect(
        plain.toJson().keys,
        isNot(anyOf(contains('cachedInputTokens'), contains('cacheWriteTokens'),
            contains('serviceTier'), contains('servedModel'),
            contains('sentTier'))));
  });

  group('through a game and onto the leaderboard', () {
    final set = loadEvalSet('small-v1');
    Future<Map<String, dynamic>> play(LlmProvider red, LlmProvider blue) async {
      final record = await playArenaGame(
        harness: kHarnessV1,
        gameId: 'g1',
        evalSetId: set.id,
        board: set.boards.first,
        red: _side('RED', red),
        blue: _side('BLUE', blue),
        runId: 'r',
      );
      final full = record.toJson();
      expect((full['events'] as List).first['calls'][0]['outputTokens'],
          anyOf(isNull, isA<int>()));
      return record.toJson(withCalls: false);
    }

    test('each call is recorded, summaries keep the totals, the board averages',
        () async {
      final summary = await play(
          _Metered(input: 1000, output: 200), _Metered(input: 10, output: 5));
      final events = (summary['events'] as List).cast<Map>();
      // Summaries drop the calls but must keep their totals.
      expect(events.every((e) => !e.containsKey('calls')), isTrue);
      final redEvents = events.where((e) => e['team'] == 'red');
      expect(redEvents.every((e) => e['outputTokens'] == 200), isTrue);
      expect(redEvents.every((e) => e['inputTokens'] == 1000), isTrue);

      final idx = buildSiteIndex(
        records: [summary],
        sets: [set],
        harness: kHarnessV1,
        now: DateTime.utc(2026, 9, 21),
      ).json;
      final teams =
          ((idx['leaderboards'] as Map)[set.id] as Map)['teams'] as List;
      Map team(String id) =>
          teams.cast<Map>().firstWhere((t) => t['team'] == id);
      expect(team('RED')['outputTokensPerGame'], 200 * redEvents.length);
      expect(team('BLUE')['outputTokensPerGame'],
          5 * events.where((e) => e['team'] == 'blue').length);
    });

    test('a provider that reports nothing stays null all the way up',
        () async {
      final summary = await play(_Metered(), _Metered(input: 10, output: 5));
      final events = (summary['events'] as List).cast<Map>();
      expect(
          events
              .where((e) => e['team'] == 'red')
              .every((e) => !e.containsKey('outputTokens')),
          isTrue);
      final idx = buildSiteIndex(
        records: [summary],
        sets: [set],
        harness: kHarnessV1,
        now: DateTime.utc(2026, 9, 21),
      ).json;
      final teams =
          ((idx['leaderboards'] as Map)[set.id] as Map)['teams'] as List;
      final red = teams.cast<Map>().firstWhere((t) => t['team'] == 'RED');
      expect(red['outputTokensPerGame'], isNull);
    });
  });
}
