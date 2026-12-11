// Pure-Dart game engine. The single source of truth for the rules.
//
// Every state transition goes through these functions. AI output is never
// trusted to enforce rules — it is always applied here.

import 'dart:math';

import 'models.dart';

/// Thrown when an illegal action is attempted against the engine.
class GameRuleException implements Exception {
  final String message;
  GameRuleException(this.message);
  @override
  String toString() => 'GameRuleException: $message';
}

class GameEngine {
  /// Builds a fresh 5x5 game from a pool of [words].
  ///
  /// The starting team (random unless [forcedStartingTeam] is given) gets 9
  /// agents, the other 8, plus 7 bystanders and 1 assassin (25 total).
  static GameState newGame(
    List<String> words, {
    Random? random,
    Team? forcedStartingTeam,
  }) {
    final rng = random ?? Random();
    if (words.length < 25) {
      throw GameRuleException(
          'Need at least 25 words to start a game, got ${words.length}.');
    }

    // Pick 25 distinct words (case-insensitive de-dupe), then shuffle.
    final seen = <String>{};
    final pool = <String>[];
    for (final w in words) {
      final norm = w.trim();
      if (norm.isEmpty) continue;
      if (seen.add(norm.toLowerCase())) pool.add(norm);
    }
    if (pool.length < 25) {
      throw GameRuleException(
          'Need at least 25 distinct words, got ${pool.length}.');
    }
    pool.shuffle(rng);
    final chosen = pool.take(25).toList();

    final startingTeam =
        forcedStartingTeam ?? (rng.nextBool() ? Team.red : Team.blue);

    // Build the key: 9 starting, 8 other, 7 bystanders, 1 assassin.
    final kinds = <CardKind>[
      ...List.filled(9, CardKind.agentFor(startingTeam)),
      ...List.filled(8, CardKind.agentFor(startingTeam.other)),
      ...List.filled(7, CardKind.bystander),
      CardKind.assassin,
    ];
    kinds.shuffle(rng);

    final cards = <BoardCard>[
      for (var i = 0; i < 25; i++)
        BoardCard(word: chosen[i], kind: kinds[i]),
    ];

    return GameState(
      cards: cards,
      startingTeam: startingTeam,
      currentTeam: startingTeam,
      phase: Phase.awaitingClue,
      log: [
        LogEntry(startingTeam, '${startingTeam.label} team starts.',
            isSystem: true),
      ],
    );
  }

  /// Records a spymaster's clue and moves to the guessing phase.
  ///
  /// Validates: correct phase, non-empty single word, count in range, and that
  /// the clue word does not appear on the board (case-insensitive, and not a
  /// sub/superstring of any unrevealed word — the standard restriction).
  ///
  /// [wordRuleApplied]: the caller has already applied its own rule for which
  /// clue words are legal beside the board (arena harness v2 does, from a
  /// table of forms and compounds), so only the clue's shape and number are
  /// checked here, not its spelling against the board.
  static GameState giveClue(GameState state, Clue clue,
      {bool wordRuleApplied = false}) {
    if (state.phase != Phase.awaitingClue) {
      throw GameRuleException('Not waiting for a clue.');
    }
    final validation =
        wordRuleApplied ? validateClueShape(clue) : validateClue(state, clue);
    if (validation != null) {
      throw GameRuleException(validation);
    }

    final normalizedClue = Clue(word: clue.word.trim(), count: clue.count, reasoning: clue.reasoning);
    return state.copyWith(
      phase: Phase.awaitingGuess,
      currentClue: normalizedClue,
      guessesMade: 0,
      log: [
        ...state.log,
        LogEntry(state.currentTeam,
            'gives clue "${normalizedClue.word}" ${_clueCountLabel(normalizedClue)}'),
      ],
    );
  }

  /// The part of [validateClue] that does not look at the board: one word of
  /// letters, and a legal number.
  static String? validateClueShape(Clue clue) {
    final word = clue.word.trim();
    if (word.isEmpty) return 'Clue word cannot be empty.';
    // A single token of letters only: rejects spaces, hyphenated compounds,
    // digits, and punctuation in one check.
    if (!RegExp(r'^[A-Za-z]+$').hasMatch(word)) {
      return 'Clue must be a single word with letters only '
          '(no spaces, hyphens, digits, or punctuation).';
    }
    // -1 is the "unlimited" sentinel; 0 is the legal "zero" clue.
    if (clue.count < -1) {
      return 'Clue number is invalid (use -1 for unlimited, 0 for zero).';
    }
    if (clue.count > 9) return 'Clue number is unreasonably large.';
    return null;
  }

  /// Returns an error string if [clue] is illegal, or null if it is legal.
  ///
  /// Enforces the official Codenames clue restrictions as far as is mechanically
  /// checkable:
  /// - exactly one word, letters only (no spaces, hyphens, digits, or
  ///   punctuation — rules out compound/hyphenated/proper-noun tricks);
  /// - the [Clue.count] must be a legal number. Sentinel `-1` means "unlimited",
  ///   `0` means the "zero" clue (a negative constraint that also grants
  ///   unlimited guesses); both are legal. Positive counts are 1..9 (a team
  ///   never has more than 9 agents);
  /// - the clue word may not be, contain, be contained by, or share a word stem
  ///   with any UNREVEALED board word. This covers the spelling restriction
  ///   ("BUGS" for "BUG") and shared-root collisions ("STORIES" for "STORY").
  static String? validateClue(GameState state, Clue clue) {
    final shape = validateClueShape(clue);
    if (shape != null) return shape;
    final word = clue.word.trim();
    final lower = word.toLowerCase();
    final clueStem = _stem(lower);
    for (final card in state.cards) {
      if (card.revealed) continue;
      final cw = card.word.toLowerCase();
      if (cw == lower) {
        return 'Clue "$word" is a word on the board.';
      }
      // Spelling restriction: clue may not contain or be contained by an
      // unrevealed board word (e.g. "BUGS" for "BUG").
      if (cw.contains(lower) || lower.contains(cw)) {
        return 'Clue "$word" is too close to board word "${card.word}".';
      }
      // Shared-root restriction: a clue derived from the same stem as a board
      // word (e.g. "STORIES" for "STORY", "RUNNING" for "RUN") is illegal.
      if (clueStem.length >= 3 && clueStem == _stem(cw)) {
        return 'Clue "$word" shares a root with board word "${card.word}".';
      }
    }
    return null;
  }

  /// Very small inflectional stemmer: strips common English suffixes so that
  /// clearly-derived forms collapse to a shared stem. Deliberately conservative
  /// — it only needs to catch obvious same-root collisions, not be linguistically
  /// perfect.
  static String _stem(String w) {
    if (w.length <= 3) return w;
    if (w.endsWith('ies') && w.length > 4) {
      return '${w.substring(0, w.length - 3)}y';
    }
    for (final suffix in const ['ing', 'edly', 'est', 'ied', 'ies']) {
      if (w.endsWith(suffix) && w.length - suffix.length >= 3) {
        return w.substring(0, w.length - suffix.length);
      }
    }
    for (final suffix in const ['ed', 'er', 'es', 's']) {
      if (w.endsWith(suffix) && w.length - suffix.length >= 3) {
        return w.substring(0, w.length - suffix.length);
      }
    }
    return w;
  }

  /// Reveals the card at [index] as the current team's guess.
  ///
  /// Applies all turn-ending and win/loss rules. Throws if the guess is not
  /// currently allowed.
  static GameState guess(GameState state, int index) {
    if (state.phase != Phase.awaitingGuess) {
      throw GameRuleException('Not waiting for a guess.');
    }
    if (index < 0 || index >= state.cards.length) {
      throw GameRuleException('Card index out of range.');
    }
    final card = state.cards[index];
    if (card.revealed) {
      throw GameRuleException('That card is already revealed.');
    }
    if (state.guessesRemaining <= 0) {
      throw GameRuleException('No guesses remaining this turn.');
    }

    final team = state.currentTeam;
    final revealedCards = [
      for (var i = 0; i < state.cards.length; i++)
        if (i == index) state.cards[i].copyWith(revealed: true) else state.cards[i]
    ];
    final guessesMade = state.guessesMade + 1;
    final log = [
      ...state.log,
      LogEntry(team, 'guesses "${card.word}" → ${_kindLabel(card.kind)}'),
    ];

    var next = state.copyWith(
      cards: revealedCards,
      guessesMade: guessesMade,
      log: log,
    );

    // 1. Assassin → guessing team loses immediately.
    if (card.kind == CardKind.assassin) {
      return _endGame(next, winner: team.other,
          reason: '${team.label} revealed the assassin.');
    }

    // 2. Check for a win: did either team just clear all their agents?
    if (next.remainingAgents(team) == 0) {
      return _endGame(next, winner: team,
          reason: '${team.label} found all their agents.');
    }
    if (next.remainingAgents(team.other) == 0) {
      // Possible if a guess revealed the opponent's last agent.
      return _endGame(next, winner: team.other,
          reason:
              '${team.label} revealed ${team.other.label}\'s final agent.');
    }

    final correct = card.kind.team == team;
    if (!correct) {
      // Bystander or opponent agent → turn ends.
      return _endTurn(next);
    }

    // Correct guess. End turn automatically if no guesses remain.
    if (next.guessesRemaining <= 0) {
      return _endTurn(next);
    }
    return next; // stay in awaitingGuess; operative may guess again or stop.
  }

  /// Forfeits the current team's turn: play passes to the other team without
  /// a card being revealed. Legal in either in-turn phase.
  ///
  /// Used by the eval harness when an AI cannot produce a usable action after
  /// its retries — the failing team loses the turn (recorded as a fallback)
  /// but the game goes on, so weak models still produce decisive games
  /// instead of aborting every match they stumble in.
  static GameState forfeitTurn(GameState state) {
    if (state.phase != Phase.awaitingClue && state.phase != Phase.awaitingGuess) {
      throw GameRuleException('No turn to forfeit.');
    }
    final log = [
      ...state.log,
      LogEntry(state.currentTeam, 'forfeits the turn.', isSystem: true),
    ];
    return _endTurn(state.copyWith(log: log));
  }

  /// The operative voluntarily stops guessing (allowed after ≥1 guess).
  static GameState stopGuessing(GameState state) {
    if (state.phase != Phase.awaitingGuess) {
      throw GameRuleException('Not waiting for a guess.');
    }
    if (state.guessesMade < 1) {
      throw GameRuleException('Must make at least one guess before stopping.');
    }
    final log = [
      ...state.log,
      LogEntry(state.currentTeam, 'stops guessing.'),
    ];
    return _endTurn(state.copyWith(log: log));
  }

  static GameState _endTurn(GameState state) {
    return state.copyWith(
      currentTeam: state.currentTeam.other,
      phase: Phase.awaitingClue,
      clearClue: true,
      guessesMade: 0,
    );
  }

  static GameState _endGame(GameState state,
      {required Team winner, required String reason}) {
    return state.copyWith(
      phase: Phase.gameOver,
      winner: winner,
      endReason: reason,
      clearClue: true,
      log: [
        ...state.log,
        LogEntry(winner, '$reason ${winner.label} wins!', isSystem: true),
      ],
    );
  }

  static String _kindLabel(CardKind kind) {
    switch (kind) {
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

  static String _clueCountLabel(Clue clue) {
    if (clue.count == 0) return 'for 0 (zero)';
    if (clue.count < 0) return 'for ∞ (unlimited)';
    return 'for ${clue.count}';
  }
}
