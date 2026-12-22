import 'package:secret_agent_arena/ai/ai_log.dart';
import 'package:secret_agent_arena/ai/provider.dart';
import 'package:secret_agent_arena/game/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  AiTurnRecord record({bool failed = false}) => AiTurnRecord(
        index: 1,
        time: DateTime(2026, 1, 1, 12),
        role: Role.redSpymaster,
        kind: AiActionKind.clue,
        providerName: 'LM Studio · gemma',
        prompt: const [
          ChatMessage.system('You are a spymaster.'),
          ChatMessage.user('YOUR words: OCEAN, WAVE.'),
        ],
        thinking: 'OCEAN and WAVE are both water.',
        rawResponse: '{"word":"SEA","count":2}',
        outcome: '"SEA" (2)',
        statedReasoning: 'water theme',
        failed: failed,
        error: failed ? 'boom' : null,
      );

  test('headline summarises the turn', () {
    expect(record().headline,
        '#1 Red Spymaster · CLUE · "SEA" (2)');
  });

  test('failed headline is marked', () {
    expect(record(failed: true).headline, contains('(failed)'));
  });

  test('toLogText includes prompt, thinking, response, and outcome', () {
    final text = record().toLogText();
    expect(text, contains('You are a spymaster.'));
    expect(text, contains('YOUR words: OCEAN, WAVE.'));
    expect(text, contains('OCEAN and WAVE are both water.'));
    expect(text, contains('{"word":"SEA","count":2}'));
    expect(text, contains('"SEA" (2)'));
  });

  test('failed turn records the error in the log text', () {
    expect(record(failed: true).toLogText(), contains('FAILED: boom'));
  });

  test('formatTranscript headers the document with a turn count', () {
    final t = formatTranscript([record(), record()]);
    expect(t, contains('turns: 2'));
    expect(t, contains('Secret Agent Arena — debug transcript'));
  });
}
