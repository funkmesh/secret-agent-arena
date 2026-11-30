// Pure-Dart game model. No Flutter imports — keep this layer portable and testable.

/// The two teams in a game.
enum Team {
  red,
  blue;

  Team get other => this == Team.red ? Team.blue : Team.red;

  String get label => this == Team.red ? 'Red' : 'Blue';
}

/// The four roles a player can occupy.
enum Role {
  redSpymaster,
  redOperative,
  blueSpymaster,
  blueOperative;

  Team get team =>
      (this == Role.redSpymaster || this == Role.redOperative)
          ? Team.red
          : Team.blue;

  bool get isSpymaster =>
      this == Role.redSpymaster || this == Role.blueSpymaster;

  bool get isOperative => !isSpymaster;

  String get label {
    switch (this) {
      case Role.redSpymaster:
        return 'Red Spymaster';
      case Role.redOperative:
        return 'Red Operative';
      case Role.blueSpymaster:
        return 'Blue Spymaster';
      case Role.blueOperative:
        return 'Blue Operative';
    }
  }

  static Role of(Team team, {required bool spymaster}) {
    if (team == Team.red) {
      return spymaster ? Role.redSpymaster : Role.redOperative;
    }
    return spymaster ? Role.blueSpymaster : Role.blueOperative;
  }
}

/// The hidden identity of a board card (the "key").
enum CardKind {
  redAgent,
  blueAgent,
  bystander,
  assassin;

  bool get isAgent => this == CardKind.redAgent || this == CardKind.blueAgent;

  /// The team this card belongs to, or null for bystander/assassin.
  Team? get team {
    switch (this) {
      case CardKind.redAgent:
        return Team.red;
      case CardKind.blueAgent:
        return Team.blue;
      case CardKind.bystander:
      case CardKind.assassin:
        return null;
    }
  }

  static CardKind agentFor(Team team) =>
      team == Team.red ? CardKind.redAgent : CardKind.blueAgent;
}

/// A single card on the 5x5 board.
class BoardCard {
  final String word;
  final CardKind kind;
  final bool revealed;

  const BoardCard({
    required this.word,
    required this.kind,
    this.revealed = false,
  });

  BoardCard copyWith({bool? revealed}) => BoardCard(
        word: word,
        kind: kind,
        revealed: revealed ?? this.revealed,
      );
}

/// A spymaster's clue: a single word and a count.
///
/// [count] is the literal number announced. Use [maxGuesses] for how many
/// guesses the operative may make (count + 1, the bonus guess). Special values:
/// 0 ("zero", clue unrelated) and -1 (treated as "unlimited") both allow
/// guessing until wrong, capped by the number of remaining cards.
class Clue {
  final String word;
  final int count;
  final String? reasoning;

  const Clue({required this.word, required this.count, this.reasoning});

  /// Whether this is one of the "guess until wrong" advanced clues (0 / ∞).
  bool get isUnlimited => count <= 0;

  Map<String, dynamic> toJson() => {
        'word': word,
        'count': count,
        if (reasoning != null) 'reasoning': reasoning,
      };

  @override
  String toString() => '$word $count';
}

/// Whose turn it is, and what we're waiting on.
enum Phase {
  /// Waiting for the current team's spymaster to give a clue.
  awaitingClue,

  /// Waiting for the current team's operative to guess (or stop).
  awaitingGuess,

  /// Game over.
  gameOver,
}

/// A single entry in the human-readable game log.
class LogEntry {
  final Team team;
  final String message;
  final bool isSystem;

  const LogEntry(this.team, this.message, {this.isSystem = false});
}

/// Immutable snapshot of the full game.
class GameState {
  final List<BoardCard> cards;
  final Team startingTeam;
  final Team currentTeam;
  final Phase phase;

  /// The clue currently in play (during [Phase.awaitingGuess]).
  final Clue? currentClue;

  /// Guesses already made this turn under [currentClue].
  final int guessesMade;

  /// Winner, if the game is over.
  final Team? winner;

  /// Why the game ended (e.g. "Red revealed the assassin").
  final String? endReason;

  final List<LogEntry> log;

  const GameState({
    required this.cards,
    required this.startingTeam,
    required this.currentTeam,
    required this.phase,
    this.currentClue,
    this.guessesMade = 0,
    this.winner,
    this.endReason,
    this.log = const [],
  });

  bool get isOver => phase == Phase.gameOver;

  /// Cards still hidden.
  Iterable<BoardCard> get hidden => cards.where((c) => !c.revealed);

  /// Words still hidden (useful for prompts and validation).
  List<String> get hiddenWords => hidden.map((c) => c.word).toList();

  /// All words on the board, hidden or not.
  List<String> get allWords => cards.map((c) => c.word).toList();

  /// Count of a team's agents still hidden.
  int remainingAgents(Team team) => cards
      .where((c) => c.kind.team == team && !c.revealed)
      .length;

  /// Total agents a team started with (9 for starting team, 8 for the other).
  int totalAgents(Team team) =>
      cards.where((c) => c.kind.team == team).length;

  /// Max guesses allowed this turn given [currentClue] (count + 1 bonus),
  /// or remaining hidden cards for unlimited clues.
  int get maxGuessesThisTurn {
    final clue = currentClue;
    if (clue == null) return 0;
    if (clue.isUnlimited) return hidden.length;
    return clue.count + 1;
  }

  /// Guesses still permitted this turn.
  int get guessesRemaining => maxGuessesThisTurn - guessesMade;

  GameState copyWith({
    List<BoardCard>? cards,
    Team? currentTeam,
    Phase? phase,
    Clue? currentClue,
    bool clearClue = false,
    int? guessesMade,
    Team? winner,
    String? endReason,
    List<LogEntry>? log,
  }) {
    return GameState(
      cards: cards ?? this.cards,
      startingTeam: startingTeam,
      currentTeam: currentTeam ?? this.currentTeam,
      phase: phase ?? this.phase,
      currentClue: clearClue ? null : (currentClue ?? this.currentClue),
      guessesMade: guessesMade ?? this.guessesMade,
      winner: winner ?? this.winner,
      endReason: endReason ?? this.endReason,
      log: log ?? this.log,
    );
  }
}
