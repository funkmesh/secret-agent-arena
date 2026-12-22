// Covers the eval reporting pipeline: metric enrichment (metrics.dart), the
// Markdown report (report.dart), and the HTML dashboard (dashboard.dart),
// driven through Aggregate exactly as run_eval.dart drives them.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import '../eval/src/aggregate.dart';
import '../eval/src/dashboard.dart';
import '../eval/src/eval_anthropic_provider.dart';
import '../eval/src/eval_config.dart';
import '../eval/src/game_runner.dart';
import '../eval/src/metrics.dart';
import '../eval/src/report.dart';

const _alpha = EvalConfig(
  id: 'alpha-medium',
  label: 'Alpha · medium',
  model: 'claude-haiku-4-5',
  effortTier: 'medium',
  effortParam: null,
  thinking: ThinkingMode.none,
  budgetTokens: null,
  maxTokens: 2000,
  inputPricePerMTok: 1.0,
  outputPricePerMTok: 5.0,
);

const _alphaMax = EvalConfig(
  id: 'alpha-max',
  label: 'Alpha · max',
  model: 'claude-haiku-4-5',
  effortTier: 'max',
  effortParam: null,
  thinking: ThinkingMode.enabled,
  budgetTokens: 6000,
  maxTokens: 10000,
  inputPricePerMTok: 1.0,
  outputPricePerMTok: 5.0,
);

TurnRecord _turn({
  required String team,
  required String configId,
  String clueWord = 'RIVER',
  int clueCount = 2,
  List<GuessRecord>? guesses,
  bool clueFallback = false,
  String? clueErrorKind,
  int clueInvalidOutputs = 0,
  int guessInvalidOutputs = 0,
}) {
  return TurnRecord(
    team: team,
    configId: configId,
    clueWord: clueFallback ? '(no clue)' : clueWord,
    clueCount: clueFallback ? 0 : clueCount,
    clueFallback: clueFallback,
    clueError: clueFallback ? 'unparseable' : null,
    clueErrorKind: clueErrorKind,
    clueInvalidOutputs: clueInvalidOutputs,
    guessInvalidOutputs: guessInvalidOutputs,
    guessFallback: false,
    guessError: null,
    guesses: guesses ?? const [],
  );
}

GameResult _game({
  required String boardId,
  required String red,
  required String blue,
  String? winnerTeam,
  bool assassin = false,
  int turns = 4,
  int redFallbacks = 0,
  int blueFallbacks = 0,
  List<TurnRecord>? log,
}) {
  final winnerConfigId =
      winnerTeam == null ? null : (winnerTeam == 'red' ? red : blue);
  return GameResult(
    boardId: boardId,
    redConfigId: red,
    blueConfigId: blue,
    startingTeam: 'red',
    winnerTeam: winnerTeam,
    winnerConfigId: winnerConfigId,
    endReason: assassin
        ? 'assassin revealed'
        : (winnerTeam == null ? 'turn limit reached' : 'all agents found'),
    assassinTriggered: assassin,
    assassinTeam:
        assassin && winnerTeam != null ? (winnerTeam == 'red' ? 'blue' : 'red') : null,
    turns: turns,
    redFallbacks: redFallbacks,
    blueFallbacks: blueFallbacks,
    errored: winnerTeam == null,
    durationMs: 60000,
    log: log ?? const [],
  );
}

Aggregate _fixture() {
  // alpha-max wins 2 (one by alpha-medium hitting the assassin), loses 1,
  // plus one undecided game. Turn logs are small and hand-countable.
  final games = [
    _game(
      boardId: 'b1',
      red: 'alpha-max',
      blue: 'alpha-medium',
      winnerTeam: 'red',
      log: [
        _turn(team: 'red', configId: 'alpha-max', clueCount: 3, guesses: [
          GuessRecord('OCEAN', 'redAgent', true),
          GuessRecord('WAVE', 'redAgent', true),
          GuessRecord('BANK', 'neutral', false),
        ]),
        _turn(team: 'blue', configId: 'alpha-medium', clueCount: 1, guesses: [
          GuessRecord('MOON', 'blueAgent', true),
        ]),
      ],
    ),
    _game(
      boardId: 'b2',
      red: 'alpha-medium',
      blue: 'alpha-max',
      winnerTeam: 'blue',
      assassin: true,
      log: [
        _turn(team: 'red', configId: 'alpha-medium', clueCount: 2, guesses: [
          GuessRecord('SPY', 'assassin', false),
        ]),
      ],
    ),
    _game(
      boardId: 'b3',
      red: 'alpha-medium',
      blue: 'alpha-max',
      winnerTeam: 'red',
      log: [
        _turn(team: 'red', configId: 'alpha-medium', clueCount: 2, guesses: [
          GuessRecord('STAR', 'redAgent', true),
          GuessRecord('NIGHT', 'redAgent', true),
        ]),
      ],
    ),
    _game(boardId: 'b4', red: 'alpha-max', blue: 'alpha-medium', redFallbacks: 1, log: [
      _turn(team: 'red', configId: 'alpha-max', clueFallback: true),
    ]),
  ];

  final usage = {
    'alpha-medium': UsageTotals()
      ..calls = 10
      ..inputTokens = 1000000
      ..outputTokens = 200000, // $1 input + $1 output = $2
    'alpha-max': UsageTotals()
      ..calls = 12
      ..inputTokens = 2000000
      ..outputTokens = 400000, // $2 input + $2 output = $4
  };

  return Aggregate(
    configs: const [_alpha, _alphaMax],
    results: games,
    usageByConfig: usage,
  );
}

void main() {
  group('enrichResults', () {
    late Map<String, dynamic> json;

    setUp(() => json = _fixture().toJson());

    test('standings carry base and derived metrics', () {
      final standings = (json['standings'] as List).cast<Map>();
      expect(standings, hasLength(2));

      // alpha-max: 2 wins, 1 loss over 3 decisive games.
      final max = standings.firstWhere((s) => s['id'] == 'alpha-max');
      expect(max['wins'], 2);
      expect(max['losses'], 1);
      expect(max['undecided'], 1);
      expect(max['winRate'], closeTo(2 / 3, 1e-9));
      // 1 real clue (count 3) + 1 clue fallback.
      expect(max['cluesGiven'], 1);
      expect(max['avgClueCount'], closeTo(3.0, 1e-9));
      expect(max['fallbackTurns'], 1);
      // 3 guesses, 2 correct; first guess correct.
      expect(max['guessAccuracy'], closeTo(2 / 3, 1e-9));
      expect(max['firstGuessAccuracy'], 1.0);
      expect(max['guessesPerClue'], closeTo(3.0, 1e-9));
      // $4 usage over 4 games / 2 wins.
      expect(max['costUsd'], closeTo(4.0, 1e-9));
      expect(max['costPerGame'], closeTo(1.0, 1e-9));
      expect(max['costPerWin'], closeTo(2.0, 1e-9));

      final medium = standings.firstWhere((s) => s['id'] == 'alpha-medium');
      expect(medium['assassinLosses'], 1);
      // 3 clues of counts 1, 2, 2.
      expect(medium['cluesGiven'], 3);
      expect(medium['avgClueCount'], closeTo(5 / 3, 1e-9));
      // Guesses: MOON✓, SPY✗, STAR✓, NIGHT✓.
      expect(medium['guessAccuracy'], closeTo(3 / 4, 1e-9));
      expect(medium['firstGuessAccuracy'], closeTo(2 / 3, 1e-9));

      // Ranked: alpha-max (66.7%) above alpha-medium (33.3%).
      expect(standings.first['id'], 'alpha-max');
    });

    test('summary totals the run', () {
      final summary = json['summary'] as Map;
      expect(summary['games'], 4);
      expect(summary['decisiveGames'], 3);
      expect(summary['assassinGames'], 1);
      expect(summary['apiCalls'], 22);
      expect(summary['totalCostUsd'], closeTo(6.0, 1e-9));
    });

    test('insights cover leader, effort, assassin, fallbacks and cost', () {
      final insights = (json['insights'] as List).cast<String>();
      expect(insights, isNotEmpty);
      expect(insights.first, contains('Alpha · max'));
      expect(insights.join('\n'), contains('assassin'));
      expect(insights.join('\n'), contains('fallback'));
      expect(insights.join('\n'), contains('per win'));
      // Both tiers of the same model present -> effort-effect insight.
      expect(insights.join('\n'), contains('effort'));
    });

    test('is idempotent', () {
      final again = enrichResults(json);
      expect(jsonEncode(again['standings']), jsonEncode(json['standings']));
      expect(jsonEncode(again['summary']), jsonEncode(json['summary']));
      expect(again['insights'], json['insights']);
    });

    // Regression for the Jul 10 run: 18 quota-exhaustion errors were reported
    // as "Opus 4.8 · high needed 18 fallback turn(s) (unparseable output)".
    // Fallback causes must be reported by their recorded kind, and API-only
    // fallbacks must never read as a formatting problem.
    group('fallback cause classification', () {
      Map<String, dynamic> resultsWithFallback(String? kind) {
        final games = [
          _game(
            boardId: 'b1',
            red: 'alpha-max',
            blue: 'alpha-medium',
            winnerTeam: 'blue',
            redFallbacks: 1,
            log: [
              _turn(
                  team: 'red',
                  configId: 'alpha-max',
                  clueFallback: true,
                  clueErrorKind: kind),
              _turn(team: 'blue', configId: 'alpha-medium', guesses: [
                GuessRecord('MOON', 'blueAgent', true),
              ]),
            ],
          ),
        ];
        return Aggregate(
          configs: const [_alpha, _alphaMax],
          results: games,
          usageByConfig: {
            'alpha-medium': UsageTotals(),
            'alpha-max': UsageTotals()
          },
        ).toJson();
      }

      test('API-error fallbacks are counted and never called unparseable', () {
        final enriched = resultsWithFallback('api');
        final max = (enriched['standings'] as List)
            .cast<Map>()
            .firstWhere((s) => s['id'] == 'alpha-max');
        expect(max['apiErrorTurns'], 1);
        expect(max['badOutputTurns'], 0);
        final text = (enriched['insights'] as List).join('\n');
        expect(text, contains('API/provider error'));
        expect(text, isNot(contains('unparseable output)')));
        expect(text, contains('formatting reliability cannot be judged'));
      });

      test('output fallbacks are attributed to the model', () {
        final enriched = resultsWithFallback('output');
        final max = (enriched['standings'] as List)
            .cast<Map>()
            .firstWhere((s) => s['id'] == 'alpha-max');
        expect(max['apiErrorTurns'], 0);
        expect(max['badOutputTurns'], 1);
        final text = (enriched['insights'] as List).join('\n');
        expect(text, contains('unparseable or illegal output'));
      });

      test('older results without a recorded kind stay honest', () {
        final enriched = resultsWithFallback(null);
        final text = (enriched['insights'] as List).join('\n');
        expect(text, contains('causes not recorded'));
        expect(text, isNot(contains('unparseable output)')));
      });
    });

    // Attempt-level accounting: a rejected response must be counted and
    // attributed even when a repair retry recovered the turn (i.e. no
    // fallback happened) — invisible invalid output is the bug this guards.
    group('invalid-output accounting', () {
      Map<String, dynamic> resultsWithInvalidOutputs() {
        final games = [
          _game(
            boardId: 'b1',
            red: 'alpha-max',
            blue: 'alpha-medium',
            winnerTeam: 'red',
            log: [
              // alpha-max needed 2 repairs on the clue and 1 on the guess,
              // but the turn ultimately SUCCEEDED — zero fallbacks.
              _turn(
                  team: 'red',
                  configId: 'alpha-max',
                  clueInvalidOutputs: 2,
                  guessInvalidOutputs: 1,
                  guesses: [GuessRecord('OCEAN', 'redAgent', true)]),
              _turn(team: 'blue', configId: 'alpha-medium', guesses: [
                GuessRecord('MOON', 'blueAgent', true),
              ]),
            ],
          ),
        ];
        return Aggregate(
          configs: const [_alpha, _alphaMax],
          results: games,
          usageByConfig: {
            'alpha-medium': UsageTotals()..calls = 2,
            'alpha-max': UsageTotals()..calls = 6, // 3 clue + 3 guess calls
          },
        ).toJson();
      }

      test('counts and attributes invalid outputs despite zero fallbacks', () {
        final enriched = resultsWithInvalidOutputs();
        final standings = (enriched['standings'] as List).cast<Map>();
        final max = standings.firstWhere((s) => s['id'] == 'alpha-max');
        expect(max['fallbackTurns'], 0); // the turn was repaired…
        expect(max['invalidOutputCount'], 3); // …but nothing was hidden
        expect(max['invalidOutputRate'], closeTo(3 / 6, 1e-9));
        final medium =
            standings.firstWhere((s) => s['id'] == 'alpha-medium');
        expect(medium['invalidOutputCount'], 0);
        expect(medium['invalidOutputRate'], 0.0);
      });

      test('the insight names the offender and the rate', () {
        final text =
            (resultsWithInvalidOutputs()['insights'] as List).join('\n');
        expect(text, contains('invalid output'));
        expect(text, contains('Alpha · max'));
        expect(text, contains('50%'));
      });

      test('the Markdown report carries the column and the legend', () {
        final md = buildMarkdownReport(resultsWithInvalidOutputs());
        expect(md, contains('Invalid outputs'));
        expect(md, contains('3 (50.0%)'));
        expect(md, contains('Output constraint'));
        // The Anthropic-path fixture configs are prompt-only — say so.
        expect(md, contains('prompt-only (no schema sent)'));
      });
    });
  });

  group('buildMarkdownReport', () {
    test('contains every section with real values', () {
      final md = buildMarkdownReport(_fixture().toJson());
      expect(md, contains('# Secret Agent Arena model eval'));
      expect(md, contains('## Insights'));
      expect(md, contains('## Standings'));
      expect(md, contains('## Clue & guess quality'));
      expect(md, contains('## Head-to-head'));
      expect(md, contains('## Tokens, model time & estimated cost'));
      expect(md, contains('## Config legend'));
      expect(md, contains('Alpha · max'));
      expect(md, contains('66.7%'));
      expect(md, contains(r'$4.0000')); // usage table cost
      expect(md, contains('extended thinking, budget_tokens=6000'));
    });
  });

  group('buildDashboardHtml', () {
    test('is a self-contained page embedding the enriched payload', () {
      final html = buildDashboardHtml(_fixture().toJson());
      expect(html, startsWith('<!DOCTYPE html>'));
      expect(html, contains('<title>Secret Agent Arena model eval</title>'));
      // No external fetches — self-contained by construction.
      expect(html, isNot(contains('https://cdn')));
      expect(html, isNot(contains('src="http')));
      expect(html, contains('id="payload"'));
      expect(html, contains('id="standings"'));
      expect(html, contains('id="h2h"'));
      expect(html, contains('id="scatter"'));
      expect(html, contains('id="games"'));
      expect(html, contains('prefers-color-scheme: dark'));

      // The payload parses back and carries the derived metrics + games.
      final start = html.indexOf('type="application/json">') +
          'type="application/json">'.length;
      final end = html.indexOf('</script>', start);
      final payload = jsonDecode(html.substring(start, end).replaceAll(r'<\/', '</'))
          as Map<String, dynamic>;
      expect((payload['standings'] as List).first['costPerGame'], isNotNull);
      expect((payload['games'] as List), hasLength(4));
      expect((payload['insights'] as List), isNotEmpty);
    });

    test('accepts a pre-enrichment (older) results.json shape', () {
      // Simulate an old file: strip the enrichment fields.
      final old = _fixture().toJson();
      old.remove('summary');
      old.remove('insights');
      for (final s in (old['standings'] as List).cast<Map>()) {
        s.removeWhere((k, _) =>
            !const {
              'id', 'label', 'games', 'wins', 'losses', 'undecided',
              'winRate', 'assassinLosses', 'fallbackTurns', 'avgTurns',
            }.contains(k));
      }
      final html = buildDashboardHtml(Map<String, dynamic>.from(old));
      expect(html, contains('id="payload"'));
      expect(html, contains('Alpha · max'));
    });

    test('script-closing sequences in game data cannot break the page', () {
      final agg = Aggregate(
        configs: const [_alpha, _alphaMax],
        results: [
          _game(
            boardId: 'b1',
            red: 'alpha-max',
            blue: 'alpha-medium',
            winnerTeam: 'red',
            log: [
              _turn(
                  team: 'red',
                  configId: 'alpha-max',
                  clueWord: '</script><script>alert(1)',
                  guesses: [GuessRecord('OCEAN', 'redAgent', true)]),
            ],
          ),
        ],
        usageByConfig: {
          'alpha-medium': UsageTotals(),
          'alpha-max': UsageTotals(),
        },
      );
      final html = buildDashboardHtml(agg.toJson());
      final payloadStart = html.indexOf('type="application/json">');
      final payloadZone = html.substring(payloadStart);
      // The raw close tag must not appear inside the embedded JSON before the
      // real closing tag position.
      expect(payloadZone.indexOf('</script><script>alert'), -1);
    });
  });
}
