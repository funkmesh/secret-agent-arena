// Harness v2's rule for which clue WORDS are legal, as the published game
// states it: not a word on the table, not a form of one (BUGS for BUG), and
// not part of a compound on the table or a compound made with one (SHOE or
// SNOWSHOE for HORSESHOE).
//
// v1 and the app test this by spelling (GameEngine.validateClue): any clue
// that contains, or is contained by, a board word is refused. That refuses
// FELINE for LINE and PLANET for PLANE, which the game allows. Spelling cannot
// tell CARPOOL (a compound of CAR) from CARPET (not one), so v2 looks the clue
// up in a table of each deck word's forms and compounds (clue_families.dart)
// and does nothing else. A clue that is not listed is allowed: the table can
// miss a real compound, it cannot refuse an unrelated word.
//
// The table may grow after the harness is frozen, under one condition, held
// by test/arena_clue_rule_replay_test.dart: every clue word checked in every
// recorded game must get the verdict it got when the game was played.

import 'package:secret_agent_arena/game/models.dart';

import 'clue_families.dart';

/// One clue word the harness checked, and what it decided. Recorded in the
/// game so a later table can be replayed against it, and so a refusal can be
/// reviewed after the run.
class ClueCheck {
  final String word;

  /// The hidden board word that made [word] illegal; null when it was legal.
  final String? blockedBy;
  const ClueCheck(this.word, this.blockedBy);

  Map<String, dynamic> toJson() => {
        'word': word,
        if (blockedBy != null) 'blockedBy': blockedBy,
      };
}

class ClueRuleV2 {
  static final Map<String, Set<String>> _families = {
    for (final e in kClueFamilies.entries) e.key: e.value.split(' ').toSet(),
  };

  /// Identifies the table the verdicts came from.
  static const String tableVersion = kClueFamiliesVersion;

  /// The first of [hiddenWords] that [clueWord] may not be said beside — the
  /// same word, a form of it, or a compound sharing a part — or null when the
  /// clue word is legal. A board word outside the table is matched only
  /// against itself.
  static String? blockedBy(String clueWord, Iterable<String> hiddenWords) {
    final lower = clueWord.trim().toLowerCase();
    final upper = lower.toUpperCase();
    for (final card in hiddenWords) {
      final key = card.toUpperCase();
      if (key == upper) return card;
      if (_families[key]?.contains(lower) ?? false) return card;
    }
    return null;
  }

  /// [blockedBy] against the cards still hidden in [state].
  static String? blockedIn(String clueWord, GameState state) => blockedBy(
      clueWord, [for (final c in state.cards) if (!c.revealed) c.word]);
}
