import 'package:secret_agent_arena/ai/prompts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Prompts.extractJson', () {
    test('parses a plain JSON object', () {
      final j = Prompts.extractJson('{"word":"OCEAN","count":2}');
      expect(j, isNotNull);
      expect(j!['word'], 'OCEAN');
      expect(j['count'], 2);
    });

    test('parses JSON inside a code fence', () {
      final j = Prompts.extractJson('```json\n{"word":"SKY","count":1}\n```');
      expect(j!['word'], 'SKY');
    });

    test('parses JSON with surrounding prose', () {
      final j = Prompts.extractJson(
          'Sure! Here is my clue:\n{"word":"FIRE","count":3}\nGood luck.');
      expect(j!['word'], 'FIRE');
      expect(j['count'], 3);
    });

    test('parses nested objects and strings with braces', () {
      final j = Prompts.extractJson(
          '{"guesses":["A","B"],"reasoning":"contains { and } chars"}');
      expect(j!['guesses'], ['A', 'B']);
    });

    test('returns null on non-JSON', () {
      expect(Prompts.extractJson('no json here'), isNull);
    });

    test('strips <think> blocks before extracting', () {
      final j = Prompts.extractJson(
          '<think>I should say {"word":"DECOY"} maybe</think>\n{"word":"SKY","count":1}');
      expect(j!['word'], 'SKY');
    });

    test('preferLast returns the final JSON object in a reasoning stream', () {
      final j = Prompts.extractJson(
        'Maybe {"word":"FIRST","count":1}... no. '
        'Final answer: {"word":"LAST","count":2}',
        preferLast: true,
      );
      expect(j!['word'], 'LAST');
    });

    test('default (preferFirst) returns the first JSON object', () {
      final j = Prompts.extractJson(
          '{"word":"FIRST","count":1} then {"word":"LAST","count":2}');
      expect(j!['word'], 'FIRST');
    });
  });

  group('structured-output schemas', () {
    test('clue schema generates reasoning before the answer', () {
      // Order matters: with constrained decoding the model fills fields in this
      // order, so reasoning must come first (think-before-commit).
      final props =
          (Prompts.clueSchema['properties'] as Map).keys.toList();
      expect(props.first, 'reasoning');
      expect(props, containsAll(['reasoning', 'word', 'count']));
      final required = Prompts.clueSchema['required'] as List;
      expect(required.first, 'reasoning');
    });

    test('clue schema bounds count to 0..9', () {
      final count = Prompts.clueSchema['properties']['count'] as Map;
      expect(count['enum'], [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]);
    });

    test('guess schema constrains guesses to the given board words', () {
      final schema = Prompts.guessSchema(['OCEAN', 'WAVE', 'SHIP']);
      final props = (schema['properties'] as Map).keys.toList();
      expect(props.first, 'reasoning'); // reasoning generated first
      final items = schema['properties']['guesses']['items'] as Map;
      expect(items['enum'], ['OCEAN', 'WAVE', 'SHIP']);
    });
  });
}
