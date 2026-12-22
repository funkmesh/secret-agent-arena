// What happens to the clue-word rule's verdicts after a game (clue_rule_v2.dart).
//
// Two uses of the same data, the `clueChecks` a v2 game records:
//
//  - REPLAY. The table of forms and compounds may change after the harness is
//    frozen only if every clue word checked in every rated game still gets the
//    verdict it got. Rated games' checks are kept in a ledger in the repo
//    (eval/sets/clue-checks-v2.jsonl) and a test replays it.
//
//  - REVIEW. A refused clue word costs the spymaster an attempt, so a refusal
//    the game's rule does not support is unfair to that team. After a run every
//    refusal is listed, and a model can be asked which look wrong. The model
//    only flags: a person decides, corrects the table, and the game and its
//    side-swapped partner are voided and played again.

import 'dart:convert';

import 'package:secret_agent_arena/ai/provider.dart';

import 'clue_rule_v2.dart';
import 'harness_v2.dart';

/// One recorded check, with the board words that were hidden when it was made.
class LedgerEntry {
  final String gameId;
  final String word;
  final String? blockedBy;
  final List<String> hidden;
  const LedgerEntry({
    required this.gameId,
    required this.word,
    required this.blockedBy,
    required this.hidden,
  });

  /// The clue word was refused for being a form or compound of a board word
  /// (not for being the board word itself, which needs no review).
  bool get refusedAsRelated =>
      blockedBy != null && blockedBy!.toUpperCase() != word.toUpperCase();

  /// What the current table says, when it differs from what was recorded.
  String? get mismatch {
    final now = ClueRuleV2.blockedBy(word, hidden);
    // Refused or allowed is the verdict. Which of two hidden words is named
    // first may change as the table grows, and changes nothing in play.
    if ((now == null) == (blockedBy == null)) return null;
    String show(String? b) => b == null ? 'allowed' : 'refused for $b';
    return '$gameId: "$word" was ${show(blockedBy)}, is now ${show(now)}';
  }

  Map<String, dynamic> toJson() => {
        'gameId': gameId,
        'word': word,
        if (blockedBy != null) 'blockedBy': blockedBy,
        'hidden': hidden,
      };

  factory LedgerEntry.fromJson(Map<String, dynamic> j) => LedgerEntry(
        gameId: j['gameId'] as String,
        word: j['word'] as String,
        blockedBy: j['blockedBy'] as String?,
        hidden: [for (final w in j['hidden'] as List) w as String],
      );
}

/// The clue checks of one game record (the JSON a run writes), each with the
/// words hidden at that point. Empty for a v1 record, which has none.
List<LedgerEntry> checksOf(Map<String, dynamic> record) {
  final hidden = [for (final w in (record['board'] as Map)['words'] as List) w as String];
  final out = <LedgerEntry>[];
  for (final e in record['events'] as List) {
    final event = e as Map<String, dynamic>;
    for (final c in (event['clueChecks'] as List?) ?? const []) {
      out.add(LedgerEntry(
        gameId: record['gameId'] as String,
        word: (c as Map)['word'] as String,
        blockedBy: c['blockedBy'] as String?,
        hidden: List.of(hidden),
      ));
    }
    for (final g in (event['guesses'] as List?) ?? const []) {
      hidden.remove((g as Map)['word']);
    }
  }
  return out;
}

/// A voided game is not rated, so its checks bind nothing.
bool isRated(Map<String, dynamic> record) => record['outcome'] != 'voided';

List<LedgerEntry> parseLedger(String text) => [
      for (final line in const LineSplitter().convert(text))
        if (line.trim().isNotEmpty)
          LedgerEntry.fromJson(jsonDecode(line) as Map<String, dynamic>),
    ];

/// The question put to the reviewing model about one refusal.
List<ChatMessage> reviewPrompt(LedgerEntry e) => [
      ChatMessage.system(
          'You review one ruling in a word-association board game. A clue '
          'giver may not say a word that is on the table, any form of one '
          '(BUGS or BUGGED for BUG), part of a compound word on the table, or '
          'a compound made with a table word or one of its parts (HORSE, SHOE '
          'or SNOWSHOE for HORSESHOE). Two words that only share letters are '
          'unrelated (PLANET and PLANE, CARPET and CAR) and the clue is '
          'legal. Judge only whether the two words are related in that way, '
          'by their origin and make-up. Reply with ONLY a JSON object: '
          '{"related": true or false, "why": "one sentence"}.'),
      ChatMessage.user('Clue word: ${e.word}\nTable word: ${e.blockedBy}'),
    ];

/// A refusal the reviewing model thinks was wrong, or could not judge.
class ReviewFlag {
  final LedgerEntry entry;
  final String why;
  const ReviewFlag(this.entry, this.why);
}

/// Asks [reviewer] about each distinct refused pair in [entries]. Returns the
/// refusals it did not confirm — including any it gave no usable answer on,
/// so a silent reviewer never reads as "all fine".
Future<List<ReviewFlag>> reviewRefusals(
    LlmProvider reviewer, Iterable<LedgerEntry> entries) async {
  final flags = <ReviewFlag>[];
  final seen = <String>{};
  for (final e in entries.where((e) => e.refusedAsRelated)) {
    if (!seen.add('${e.word}|${e.blockedBy}')) continue;
    try {
      final reply = await reviewer.complete(reviewPrompt(e));
      final json = extractJsonV2(reply.content);
      final related = json?['related'];
      if (related == true) continue;
      flags.add(ReviewFlag(
          e,
          related == false
              ? (json?['why']?.toString() ?? 'judged unrelated')
              : 'no usable answer from the reviewer'));
    } on LlmException catch (x) {
      flags.add(ReviewFlag(e, 'reviewer call failed: ${x.message}'));
    }
  }
  return flags;
}
