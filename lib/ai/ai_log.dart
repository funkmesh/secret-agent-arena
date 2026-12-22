// A structured, human-readable record of a single AI action (one clue or one
// set of guesses), capturing everything debug mode needs: the exact prompt the
// model was given, its chain-of-thought, its raw response, and the parsed
// outcome. Pure Dart so it is shared by the in-app debug panel and the headless
// trace harness (tool/ai_trace.dart).

import '../game/models.dart';
import 'provider.dart';

enum AiActionKind {
  clue,
  guess;

  String get label => this == AiActionKind.clue ? 'CLUE' : 'GUESS';
}

/// One AI turn's full provenance.
class AiTurnRecord {
  /// 1-based sequence number across the whole game.
  final int index;
  final DateTime time;
  final Role role;
  final AiActionKind kind;
  final String providerName;

  /// The messages sent to the model (system + user).
  final List<ChatMessage> prompt;

  /// The model's chain-of-thought, if it exposed one.
  final String? thinking;

  /// The model's raw answer text (the `content` channel).
  final String? rawResponse;

  /// One-line human summary of what the AI decided, e.g. `OCEAN (2)` or
  /// `WAVE → Red agent, SHIP → bystander`.
  final String outcome;

  /// The model's own stated reasoning (the JSON `reasoning` field), if any.
  final String? statedReasoning;

  /// True if the AI failed to produce a usable action this turn.
  final bool failed;

  /// Error detail, if [failed].
  final String? error;

  const AiTurnRecord({
    required this.index,
    required this.time,
    required this.role,
    required this.kind,
    required this.providerName,
    required this.prompt,
    required this.outcome,
    this.thinking,
    this.rawResponse,
    this.statedReasoning,
    this.failed = false,
    this.error,
  });

  /// A short label for lists: `#3 Red Spymaster · CLUE · OCEAN (2)`.
  String get headline =>
      '#$index ${role.label} · ${kind.label} · $outcome${failed ? '  (failed)' : ''}';

  /// Renders the full record as plain text for a log file or clipboard.
  String toLogText() {
    final b = StringBuffer();
    b.writeln('═══════════════════════════════════════════════════════════');
    b.writeln(headline);
    b.writeln('time: ${time.toIso8601String()}   provider: $providerName');
    if (failed) b.writeln('FAILED: ${error ?? 'unknown error'}');
    b.writeln('');
    b.writeln('── PROMPT ──');
    for (final m in prompt) {
      b.writeln('[${m.role.name}]');
      b.writeln(m.content.trim());
      b.writeln('');
    }
    b.writeln('── FULL THINKING (native chain-of-thought) ──');
    b.writeln((thinking == null || thinking!.trim().isEmpty)
        ? '(none)'
        : thinking!.trim());
    b.writeln('');
    b.writeln('── REASONING (concise — shown to player) ──');
    b.writeln((statedReasoning == null || statedReasoning!.trim().isEmpty)
        ? '(none)'
        : statedReasoning!.trim());
    b.writeln('');
    b.writeln('── RAW RESPONSE ──');
    b.writeln((rawResponse == null || rawResponse!.trim().isEmpty)
        ? '(empty)'
        : rawResponse!.trim());
    b.writeln('');
    b.writeln('── OUTCOME ──');
    b.writeln(outcome);
    b.writeln('');
    return b.toString();
  }
}

/// Formats a whole transcript for export to a debug log file.
String formatTranscript(List<AiTurnRecord> records, {String? title}) {
  final b = StringBuffer();
  b.writeln('Secret Agent Arena — debug transcript');
  if (title != null) b.writeln(title);
  b.writeln('generated: ${DateTime.now().toIso8601String()}');
  b.writeln('turns: ${records.length}');
  b.writeln('');
  for (final r in records) {
    b.write(r.toLogText());
  }
  return b.toString();
}
