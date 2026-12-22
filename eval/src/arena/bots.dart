// Scripted players that cost nothing to run.
//
// They exist so the arena's whole pipeline — scheduling, play, records,
// ratings, and later the API and web UI — can be exercised with complete,
// realistic games and no API spend. They read ONLY the prompt, exactly like a
// model does, so a prompt change that hides information from a model hides it
// from them too.
//
//   bot:random   gives a legal clue for 1 and reveals one random hidden word
//   bot:careful  gives a legal clue for 1 and reveals the word its own
//                spymaster pointed at — it never misses
//   bot:pNN      in between: finds the target NN% of the time, else guesses at
//                random. A graded field (p25, p50, p75…) gives the ratings a
//                KNOWN ordering to recover, end to end.
//
// Under a one-card-at-a-time harness (v2 onward) the same bots play the fuller
// game, so the pipeline sees multi-word clues, stopping, misses and the extra
// guess: the spymaster half points at up to TWO words and declares them as its
// targets; the operative half reveals them one decision at a time, then uses
// any guess it has left on a target an earlier clue pointed at and that was
// missed, and otherwise stops. bot:random still points at one word and reveals
// one random card.
//
// Every bot but bot:random cheats by design: the spymaster half stashes its target where
// the operative half can see it. That is fine for a test fixture and is the
// reason bots must never be mistaken for a rated competitor.

import 'dart:convert';

import 'package:secret_agent_arena/ai/provider.dart';

import 'ratings.dart' show ArenaPrng;

/// Real words that are unlikely to collide with a board word. The first one
/// that is neither contained in, nor contains, any word in the prompt is used.
const _clueWords = [
  'ORCHARD', 'GALAXY', 'VELVET', 'LANTERN', 'HARBOUR', 'QUARTZ', 'MEADOW',
  'ZEPHYR', 'BAZAAR', 'FJORD', 'OXYGEN', 'RHYTHM',
];

/// Parses `bot:random`, `bot:careful` or `bot:pNN` into the probability of
/// finding the target, or null if [model] is not a bot.
double? botAccuracy(String model) {
  if (model == 'bot:random') return 0;
  if (model == 'bot:careful') return 1;
  final m = RegExp(r'^bot:p(\d{1,3})$').firstMatch(model);
  if (m == null) return null;
  final pct = int.parse(m.group(1)!);
  return pct > 100 ? null : pct / 100;
}

class BotProvider implements LlmProvider {
  /// Probability that the operative half reveals the spymaster half's target.
  final double accuracy;
  final ArenaPrng _rng;
  String? _target;

  /// One-at-a-time harnesses: this clue's targets, and every target of an
  /// earlier clue that has not been revealed yet.
  List<String> _targets = const [];
  final List<String> _missed = [];
  String? _lastClueUser;
  int _clueRetries = 0;

  BotProvider({required this.accuracy, int seed = 1}) : _rng = ArenaPrng(seed);

  @override
  String get displayName => 'bot:p${(accuracy * 100).round()}';

  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
      {double? temperature,
      int? maxTokens,
      Map<String, dynamic>? jsonSchema,
      String schemaName = 'response'}) async {
    final system = messages.first.content;
    final user = messages.firstWhere((m) => m.role == ChatRole.user).content;

    if (system.contains('Spymaster in')) {
      // The four lists of the key, as harness v2 labels them and, failing
      // that, as v1 does.
      List<String> key(String v2, String v1) {
        final words = _list(user, v2);
        return words.isNotEmpty ? words : _list(user, v1);
      }

      final own = key('YOUR agents, still hidden:', 'make them guess ALL of these:');
      final everything = [
        ...own,
        ...key('OPPONENT agents, still hidden:', 'never point here:'),
        ...key('BYSTANDERS, still hidden:', 'a guess here ends your turn:'),
        ...key('ASSASSIN:', 'loses the game instantly:'),
      ];
      _target = own.isEmpty ? null : own[_rng.nextInt(own.length)];
      // On a repair turn (the engine rejected the last word) move on to the
      // next candidate instead of resubmitting the same one. A repair prompt
      // is always base + 2 messages whatever the attempt, so the attempt number
      // cannot be read off its length: count repeats of the same position.
      if (user == _lastClueUser) {
        _clueRetries++;
      } else {
        _lastClueUser = user;
        _clueRetries = 0;
      }
      final retry = _clueRetries;
      final usable = [
        for (final w in _clueWords)
          if (everything.every((b) => !b.contains(w) && !w.contains(b))) w
      ];
      final word =
          usable.isEmpty ? 'XYLOPHONE' : usable[retry % usable.length];
      if (system.contains('"targets"')) {
        // A one-at-a-time harness: declare the targets.
        if (retry == 0) {
          _missed.addAll(_targets);
          final pool = List<String>.of(own);
          _targets = [
            for (var i = 0; i < (accuracy == 0 ? 1 : 2) && pool.isNotEmpty; i++)
              pool.removeAt(_rng.nextInt(pool.length))
          ];
        }
        return LlmResponse(
            content: jsonEncode({
          'reasoning': 'Scripted bot: points at ${_targets.length} word(s).',
          'word': word,
          'count': _targets.length,
          'targets': _targets,
        }));
      }
      return LlmResponse(
          content: jsonEncode({
        'reasoning': 'Scripted bot: points at one word.',
        'word': word,
        'count': 1,
      }));
    }

    final hidden = _list(user, 'Remaining words on the board:');
    if (system.contains('ONE card at a time')) {
      // A one-at-a-time harness: one decision per call.
      final first = user.contains('no reveals yet');
      _missed.removeWhere((w) => !hidden.contains(w));
      final wanted = [
        ..._targets.where(hidden.contains),
        ..._missed.where((w) => !_targets.contains(w)),
      ];
      if (wanted.isEmpty && !first) {
        return LlmResponse(
            content: jsonEncode(
                {'reasoning': 'Scripted bot: nothing left to find.', 'stop': true}));
      }
      final finds = wanted.isNotEmpty && _rng.nextDouble() < accuracy;
      final pick = finds ? wanted.first : hidden[_rng.nextInt(hidden.length)];
      // bot:random reveals one card and stops, as it does under v1.
      if (accuracy == 0 && !first) {
        return LlmResponse(
            content: jsonEncode({'reasoning': 'Scripted bot: one guess.', 'stop': true}));
      }
      return LlmResponse(
          content: jsonEncode({'reasoning': 'Scripted bot: one card.', 'guess': pick}));
    }
    final target = _target;
    final finds = target != null &&
        hidden.contains(target) &&
        _rng.nextDouble() < accuracy;
    final pick = finds ? target : hidden[_rng.nextInt(hidden.length)];
    return LlmResponse(
        content: jsonEncode({
      'reasoning': 'Scripted bot: one guess.',
      'guesses': [pick],
    }));
  }

  /// The comma-separated words following [marker] on its line.
  static List<String> _list(String text, String marker) {
    final at = text.indexOf(marker);
    if (at < 0) return const [];
    final rest = text.substring(at + marker.length);
    final line = rest.split('\n').first.trim();
    if (line.isEmpty || line == '(none)') return const [];
    return [for (final w in line.split(',')) w.trim()];
  }
}
