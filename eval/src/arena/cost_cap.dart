// A ceiling on what one run may cost, at list price.
//
// The cost so far is added up after every game. A game starts only if the
// spend, plus the games already under way, plus this one, stays within the
// cap, each unfinished game counted at the run's average so far (before any
// game has finished: at the cap divided by the games planned). Games under way
// always finish, because half a game is money spent for no result. So the
// total can pass the cap only if the last few games cost more than the run's
// average, and by no more than that difference.
//
// List price is the standard price of every token (run_usage.dart): discounts
// for flex and cached input are ignored, so the bill is normally lower.

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../eval_config.dart';
import 'prices.dart';
import 'run_usage.dart';

class CostCap {
  final double max;
  final int gamesPlanned;
  CostCap(this.max, {required this.gamesPlanned});

  double _spent = 0;
  int _done = 0, _underWay = 0;
  bool _stopped = false;
  Completer<void> _next = Completer();

  double get spent => _spent;

  /// True once a game was refused: the run ended early because of the cap.
  bool get stopped => _stopped;

  double get _perGame => _done == 0 ? max / gamesPlanned : _spent / _done;

  bool get _fits => _spent + (_underWay + 1) * _perGame <= max + 1e-9;

  /// Waits until it is known whether another game fits. True = play it, and
  /// call [finished] afterwards. False = start no more games in this run.
  Future<bool> admit() async {
    while (!_stopped) {
      if (_fits) {
        _underWay++;
        return true;
      }
      // Games under way may come in cheaper than reserved for.
      if (_underWay == 0) {
        _stopped = true;
        break;
      }
      await _next.future;
    }
    return false;
  }

  /// Gives back an admitted place that no game used.
  void release() {
    _underWay--;
    _wake();
  }

  void _wake() {
    final waiting = _next;
    _next = Completer();
    waiting.complete();
  }

  /// [cost] is the game's list cost, or null when it is not fully known (a
  /// call that reported no tokens, a game that crashed). It then counts as an
  /// average game, or as [atLeast] if that is more: never as free.
  void finished(double? cost, {double atLeast = 0}) {
    final average = _perGame;
    _spent += cost ?? (atLeast > average ? atLeast : average);
    _done++;
    _underWay--;
    _wake();
  }

  Map<String, dynamic> toJson() => {
        'maxUsd': max,
        'listCostUsd': double.parse(_spent.toStringAsFixed(4)),
        'stopped': _stopped,
      };
}

typedef PriceLookup = ModelPrice? Function(String? provider, String? model);

/// The list cost of one game record: exact, or null with a floor when a call
/// did not report its tokens.
({double? cost, double floor}) gameListCost(Map game, PriceLookup priceOf) {
  // Bots and self-hosted models may report no tokens, and bill nobody.
  final configs = (game['configs'] as Map?) ?? const {};
  final usage = RunUsage(priceOf: priceOf)
    ..addGame({
      ...game,
      'events': [
        for (final e in (game['events'] as List? ?? const []))
          if (!_free((configs[(e as Map)['configId']] as Map?)?['provider'])) e,
      ],
    });
  return (cost: usage.listCost, floor: usage.listCostFloor);
}

bool _free(Object? provider) => provider == 'bot' || provider == 'openaiCompatible';

/// Prices for a capped run: the arena's own table, then [extra]. Bots and
/// self-hosted models bill nobody, so they cost nothing here.
PriceLookup cappedPrices(Map<String, ModelPrice> extra) => (provider, model) =>
    _free(provider)
        ? const ModelPrice(0, 0)
        : priceFor(provider, model) ?? extra['$provider|$model'];

/// OpenRouter's public price list, for models the arena's table lacks. Also
/// gives OpenAI, Google and Anthropic models their price under the direct API,
/// as the Request a run page does (arena/web/request.js, fromOpenRouter).
Map<String, ModelPrice> parseOpenRouterPrices(String body) {
  final out = <String, ModelPrice>{};
  for (final m in (jsonDecode(body) as Map)['data'] as List) {
    if (m is! Map || m['id'] is! String || m['pricing'] is! Map) continue;
    final input = double.tryParse('${(m['pricing'] as Map)['prompt']}') ?? 0;
    final output = double.tryParse('${(m['pricing'] as Map)['completion']}') ?? 0;
    // Free variants and routers (a negative price) have no usable price.
    if (input <= 0 || output <= 0) continue;
    final id = m['id'] as String;
    final price = ModelPrice(input * 1e6, output * 1e6, verified: false);
    out['openrouter|$id'] = price;
    final slash = id.indexOf('/');
    if (slash < 0 || id.contains(':')) continue;
    final maker = id.substring(0, slash), name = id.substring(slash + 1);
    if (maker == 'openai' || maker == 'google') out['$maker|$name'] = price;
    if (maker == 'anthropic') out['anthropic|${name.replaceAll('.', '-')}'] = price;
  }
  return out;
}

Future<Map<String, ModelPrice>> fetchOpenRouterPrices({http.Client? client}) async {
  final c = client ?? http.Client();
  try {
    final res = await c
        .get(Uri.https('openrouter.ai', '/api/v1/models'))
        .timeout(const Duration(seconds: 20));
    return res.statusCode == 200 ? parseOpenRouterPrices(res.body) : const {};
  } catch (_) {
    return const {}; // the caller then refuses the models it cannot price
  } finally {
    if (client == null) c.close();
  }
}

/// Labels of [configs] with no list price: a cap over them could not be kept.
List<String> unpricedConfigs(
        Map<String, EvalConfig> configs, Map<String, Map<String, dynamic>> described,
        PriceLookup priceOf) =>
    [
      for (final e in configs.entries)
        if (priceOf(described[e.key]!['provider'] as String?,
                described[e.key]!['model'] as String?) ==
            null)
          e.value.label,
    ];
