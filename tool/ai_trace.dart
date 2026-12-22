// Headless AI-vs-AI game trace harness.
//
// Plays a full game with every role driven by one OpenAI-compatible
// endpoint (e.g. a local LM Studio server) using the SAME agents, prompts, and
// engine the app uses, and writes a complete debug transcript to a log file:
// every prompt, the model's chain-of-thought, its raw response, the parsed
// clue/guesses, and the board state after each turn.
//
// This deliberately avoids Flutter and the browser (no CORS), so it is the
// authoritative way to inspect and tune real model behaviour.
//
// Usage:
//   dart run tool/ai_trace.dart \
//     --base-url http://127.0.0.1:1234/v1 \
//     --model google/gemma-4-12b \
//     [--api-key KEY] [--seed 7] [--max-turns 60] [--temp 0.6] \
//     [--out build/ai_trace.log]

import 'dart:io';
import 'dart:math';

import 'package:secret_agent_arena/ai/agents.dart';
import 'package:secret_agent_arena/ai/ai_log.dart';
import 'package:secret_agent_arena/ai/providers/openai_compatible.dart';
import 'package:secret_agent_arena/game/game_engine.dart';
import 'package:secret_agent_arena/game/models.dart';
import 'package:secret_agent_arena/game/word_lists.dart';

Future<void> main(List<String> args) async {
  final opts = _parseArgs(args);
  final baseUrl = opts['base-url'] ?? 'http://127.0.0.1:1234/v1';
  final model = opts['model'] ?? 'google/gemma-4-12b';
  final apiKey = opts['api-key'];
  final seed = int.tryParse(opts['seed'] ?? '') ?? 7;
  final maxTurns = int.tryParse(opts['max-turns'] ?? '') ?? 80;
  final temp = double.tryParse(opts['temp'] ?? '') ?? 0.6;
  final contextTokens = int.tryParse(opts['context'] ?? '') ?? 8192;
  final outPath = opts['out'] ??
      'build/ai_trace_${DateTime.now().millisecondsSinceEpoch}.log';

  final provider = OpenAiCompatibleProvider(
    baseUrl: baseUrl,
    model: model,
    apiKey: apiKey,
    contextTokens: contextTokens,
    label: 'LM Studio',
  );
  final rng = Random(seed);
  final spymaster = SpymasterAgent(provider, temperature: temp);
  final operative = OperativeAgent(provider, temperature: temp);

  final out = File(outPath);
  out.parent.createSync(recursive: true);
  final buf = StringBuffer();
  void log(String s) {
    stdout.writeln(s);
    buf.writeln(s);
    // Rewrite the file synchronously each line so a long run stays readable even
    // if it's interrupted by a timeout.
    out.writeAsStringSync(buf.toString());
  }

  log('Secret Agent Arena — headless trace');
  log('provider: ${provider.displayName}   baseUrl: $baseUrl');
  log('seed: $seed   maxTurns: $maxTurns   temp: $temp   '
      'maxTokens: $kAiMaxTokens   contextTokens: $contextTokens');
  log('started: ${DateTime.now().toIso8601String()}');
  log('');

  var state = GameEngine.newGame(kDefaultWords, random: rng);
  log('Starting team: ${state.startingTeam.label}');
  log(_boardWithKey(state));
  log('');

  final records = <AiTurnRecord>[];
  var turnNo = 0;
  final sw = Stopwatch()..start();

  try {
    while (!state.isOver && turnNo < maxTurns) {
      turnNo++;
      final team = state.currentTeam;

      if (state.phase == Phase.awaitingClue) {
        final role = Role.of(team, spymaster: true);
        final callStart = sw.elapsed;
        final result = await spymaster.generateClue(state, team);
        final elapsed = sw.elapsed - callStart;
        final clue = result.clue;
        final record = AiTurnRecord(
          index: records.length + 1,
          time: DateTime.now(),
          role: role,
          kind: AiActionKind.clue,
          providerName: result.trace?.providerName ?? provider.displayName,
          prompt: result.trace?.prompt ?? const [],
          thinking: result.trace?.thinking,
          rawResponse: result.trace?.rawResponse,
          outcome: clue == null
              ? '(no clue — failed)'
              : '"${clue.word}" (${_clueCount(clue)})',
          statedReasoning: clue?.reasoning,
          failed: result.failed,
          error: result.error,
        );
        records.add(record);
        log('▶ TURN $turnNo — ${role.label}  [${_secs(elapsed)}]');
        log(record.toLogText());
        if (clue == null) {
          log('!! Spymaster failed to produce a clue — stopping.');
          break;
        }
        state = GameEngine.giveClue(state, clue);
        log('board now: ${state.remainingAgents(Team.red)}R / '
            '${state.remainingAgents(Team.blue)}B agents left');
        log('');
      } else if (state.phase == Phase.awaitingGuess) {
        final role = Role.of(team, spymaster: false);
        final clue = state.currentClue!;
        final callStart = sw.elapsed;
        final result = await operative.chooseGuesses(state, team, clue);
        final elapsed = sw.elapsed - callStart;
        final outcomes = <String>[];
        for (final word in result.guesses) {
          if (state.phase != Phase.awaitingGuess) break;
          final idx = _indexOfHidden(state, word);
          if (idx < 0) break;
          final kind = state.cards[idx].kind;
          state = GameEngine.guess(state, idx);
          outcomes.add('$word → ${_kindLabel(kind)}');
          if (state.phase != Phase.awaitingGuess) break;
        }
        final record = AiTurnRecord(
          index: records.length + 1,
          time: DateTime.now(),
          role: role,
          kind: AiActionKind.guess,
          providerName: result.trace?.providerName ?? provider.displayName,
          prompt: result.trace?.prompt ?? const [],
          thinking: result.trace?.thinking,
          rawResponse: result.trace?.rawResponse,
          outcome: outcomes.isEmpty ? '(no valid guesses)' : outcomes.join(', '),
          statedReasoning: result.reasoning,
          failed: result.failed,
          error: result.error,
        );
        records.add(record);
        log('▶ TURN $turnNo — ${role.label}  (clue "${clue.word}" '
            '${_clueCount(clue)})  [${_secs(elapsed)}]');
        log(record.toLogText());
        if (result.failed) {
          log('!! Operative failed to choose a guess — stopping.');
          break;
        }
        log('board now: ${state.remainingAgents(Team.red)}R / '
            '${state.remainingAgents(Team.blue)}B agents left');
        log('');
      }
    }
  } catch (e, st) {
    log('!! Harness error: $e');
    log('$st');
  }

  log('═══════════════════════════════════════════════════════════');
  if (state.isOver) {
    log('GAME OVER — ${state.winner?.label} wins. ${state.endReason ?? ''}');
  } else {
    log('STOPPED after $turnNo turns (maxTurns reached or error).');
  }
  final fallbacks = records.where((r) => r.failed).length;
  log('AI actions: ${records.length}   failures: $fallbacks   '
      'wall time: ${_secs(sw.elapsed)}');
  log(_boardWithKey(state));

  stdout.writeln('\nTranscript written to: ${out.absolute.path}');
}

// ---- helpers ----

Map<String, String> _parseArgs(List<String> args) {
  final map = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (a.startsWith('--')) {
      final key = a.substring(2);
      final val = (i + 1 < args.length && !args[i + 1].startsWith('--'))
          ? args[++i]
          : 'true';
      map[key] = val;
    }
  }
  return map;
}

int _indexOfHidden(GameState s, String word) {
  final target = word.toUpperCase();
  for (var i = 0; i < s.cards.length; i++) {
    if (!s.cards[i].revealed && s.cards[i].word.toUpperCase() == target) {
      return i;
    }
  }
  return -1;
}

String _clueCount(Clue c) =>
    c.count < 0 ? '∞' : (c.count == 0 ? '0' : '${c.count}');

String _kindLabel(CardKind k) {
  switch (k) {
    case CardKind.redAgent:
      return 'Red agent';
    case CardKind.blueAgent:
      return 'Blue agent';
    case CardKind.bystander:
      return 'bystander';
    case CardKind.assassin:
      return 'ASSASSIN';
  }
}

String _secs(Duration d) => '${(d.inMilliseconds / 1000).toStringAsFixed(1)}s';

/// Renders the board with the hidden key (R/B/·/X) and reveal state, for the log.
String _boardWithKey(GameState s) {
  final b = StringBuffer('Board (key — R=red B=blue ·=bystander X=assassin, '
      '[x] = revealed):\n');
  for (var i = 0; i < s.cards.length; i++) {
    final c = s.cards[i];
    final tag = switch (c.kind) {
      CardKind.redAgent => 'R',
      CardKind.blueAgent => 'B',
      CardKind.bystander => '·',
      CardKind.assassin => 'X',
    };
    final mark = c.revealed ? 'x' : ' ';
    b.write('  [$mark]$tag ${c.word.padRight(12)}');
    if ((i + 1) % 5 == 0) b.write('\n');
  }
  return b.toString();
}
