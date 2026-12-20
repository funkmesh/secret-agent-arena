import 'dart:math';

import 'package:secret_agent_arena/game/game_engine.dart';
import 'package:secret_agent_arena/game/models.dart';
import 'package:secret_agent_arena/game/word_lists.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('newGame', () {
    test('builds 25 cards with the correct key composition', () {
      final state = GameEngine.newGame(kDefaultWords,
          random: Random(1), forcedStartingTeam: Team.red);
      expect(state.cards.length, 25);
      expect(state.cards.where((c) => c.kind == CardKind.redAgent).length, 9);
      expect(state.cards.where((c) => c.kind == CardKind.blueAgent).length, 8);
      expect(state.cards.where((c) => c.kind == CardKind.bystander).length, 7);
      expect(state.cards.where((c) => c.kind == CardKind.assassin).length, 1);
      expect(state.startingTeam, Team.red);
      expect(state.currentTeam, Team.red);
      expect(state.phase, Phase.awaitingClue);
    });

    test('starting team has one more agent than the other', () {
      final state = GameEngine.newGame(kDefaultWords,
          random: Random(2), forcedStartingTeam: Team.blue);
      expect(state.totalAgents(Team.blue), 9);
      expect(state.totalAgents(Team.red), 8);
    });

    test('words are distinct', () {
      final state = GameEngine.newGame(kDefaultWords, random: Random(3));
      final words = state.cards.map((c) => c.word.toLowerCase()).toSet();
      expect(words.length, 25);
    });

    test('throws with too few words', () {
      expect(() => GameEngine.newGame(['a', 'b', 'c']),
          throwsA(isA<GameRuleException>()));
    });
  });

  group('giveClue validation', () {
    late GameState state;
    setUp(() {
      state = GameEngine.newGame(kDefaultWords,
          random: Random(4), forcedStartingTeam: Team.red);
    });

    test('accepts a legal clue and moves to guessing', () {
      final next = GameEngine.giveClue(
          state, const Clue(word: 'OCEAN', count: 2));
      expect(next.phase, Phase.awaitingGuess);
      expect(next.currentClue!.word, 'OCEAN');
      expect(next.maxGuessesThisTurn, 3); // count + 1
    });

    test('rejects a multi-word clue', () {
      expect(GameEngine.validateClue(state, const Clue(word: 'two words', count: 1)),
          isNotNull);
    });

    test('trims whitespace from clue word when storing and logging', () {
      // Use a hand-built minimal board so the clue word is guaranteed safe.
      final minimal = GameState(
        cards: const [
          BoardCard(word: 'ALPHA', kind: CardKind.redAgent),
          BoardCard(word: 'BETA', kind: CardKind.blueAgent),
        ],
        startingTeam: Team.red,
        currentTeam: Team.red,
        phase: Phase.awaitingClue,
      );
      final next = GameEngine.giveClue(
          minimal, const Clue(word: ' planet ', count: 1));
      expect(next.currentClue!.word, 'planet');
      expect(next.log.last.message, contains('"planet"'));
      expect(next.log.last.message, isNot(contains('" planet "')));
    });

    test('preserves reasoning through normalization', () {
      final minimal = GameState(
        cards: const [
          BoardCard(word: 'ALPHA', kind: CardKind.redAgent),
          BoardCard(word: 'BETA', kind: CardKind.blueAgent),
        ],
        startingTeam: Team.red,
        currentTeam: Team.red,
        phase: Phase.awaitingClue,
      );
      final next = GameEngine.giveClue(
          minimal, const Clue(word: 'ocean', count: 2, reasoning: 'water words'));
      expect(next.currentClue!.reasoning, 'water words');
    });

    test('rejects a clue that is a board word', () {
      final boardWord = state.cards.first.word;
      expect(
          GameEngine.validateClue(state, Clue(word: boardWord, count: 1)),
          isNotNull);
    });

    test('rejects a clue that is a substring of a board word', () {
      // Find a board word and use a fragment of it.
      final long =
          state.cards.firstWhere((c) => c.word.length >= 5).word;
      final fragment = long.substring(0, 4);
      expect(GameEngine.validateClue(state, Clue(word: fragment, count: 1)),
          isNotNull);
    });
  });

  group('validateClue legality (hand-built board)', () {
    GameState boardWith(List<String> words) => GameState(
          cards: [
            for (final w in words) BoardCard(word: w, kind: CardKind.bystander),
          ],
          startingTeam: Team.red,
          currentTeam: Team.red,
          phase: Phase.awaitingClue,
        );

    test('rejects a hyphenated clue', () {
      final s = boardWith(['APPLE', 'TABLE']);
      expect(GameEngine.validateClue(s, const Clue(word: 'co-op', count: 1)),
          isNotNull);
    });

    test('rejects a clue containing a digit', () {
      final s = boardWith(['APPLE', 'TABLE']);
      expect(GameEngine.validateClue(s, const Clue(word: 'route66', count: 1)),
          isNotNull);
    });

    test('rejects a clue that shares a root with a board word (plural)', () {
      final s = boardWith(['STORY', 'TABLE']);
      // "STORIES" is not a substring of "STORY", but shares the stem.
      expect(GameEngine.validateClue(s, const Clue(word: 'STORIES', count: 1)),
          isNotNull);
    });

    test('rejects a clue that shares a root with a board word (-ing)', () {
      final s = boardWith(['RUN', 'TABLE']);
      // "RUN" is a substring of "RUNNING" so this is caught regardless, but
      // confirm a derived form is rejected.
      expect(GameEngine.validateClue(s, const Clue(word: 'RUNNER', count: 1)),
          isNotNull);
    });

    test('accepts an unrelated clue with a normal count', () {
      final s = boardWith(['STORY', 'TABLE', 'OCEAN']);
      expect(GameEngine.validateClue(s, const Clue(word: 'PLANET', count: 2)),
          isNull);
    });

    test('accepts the "zero" clue (count 0)', () {
      final s = boardWith(['STORY', 'TABLE']);
      expect(GameEngine.validateClue(s, const Clue(word: 'PLANET', count: 0)),
          isNull);
    });

    test('accepts the "unlimited" clue (count -1)', () {
      final s = boardWith(['STORY', 'TABLE']);
      final clue = const Clue(word: 'PLANET', count: -1);
      expect(GameEngine.validateClue(s, clue), isNull);
      expect(clue.isUnlimited, true);
    });

    test('rejects a count below the -1 sentinel', () {
      final s = boardWith(['STORY', 'TABLE']);
      expect(GameEngine.validateClue(s, const Clue(word: 'PLANET', count: -2)),
          isNotNull);
    });

    test('rejects an unreasonably large count', () {
      final s = boardWith(['STORY', 'TABLE']);
      expect(GameEngine.validateClue(s, const Clue(word: 'PLANET', count: 10)),
          isNotNull);
    });
  });

  group('unlimited clue guessing', () {
    test('maxGuessesThisTurn for an unlimited clue is the remaining cards', () {
      final cards = <BoardCard>[
        const BoardCard(word: 'RED1', kind: CardKind.redAgent),
        const BoardCard(word: 'RED2', kind: CardKind.redAgent),
        const BoardCard(word: 'BLUE1', kind: CardKind.blueAgent),
        const BoardCard(word: 'KILL', kind: CardKind.assassin),
      ];
      final s = GameState(
        cards: cards,
        startingTeam: Team.red,
        currentTeam: Team.red,
        phase: Phase.awaitingGuess,
        currentClue: const Clue(word: 'HINT', count: -1),
      );
      expect(s.maxGuessesThisTurn, 4); // all 4 still hidden
    });
  });

  group('guessing', () {
    // Build a deterministic state by hand for precise control.
    GameState handBuilt() {
      final cards = <BoardCard>[
        const BoardCard(word: 'RED1', kind: CardKind.redAgent),
        const BoardCard(word: 'RED2', kind: CardKind.redAgent),
        const BoardCard(word: 'BLUE1', kind: CardKind.blueAgent),
        const BoardCard(word: 'GREY1', kind: CardKind.bystander),
        const BoardCard(word: 'KILL', kind: CardKind.assassin),
        // A second blue agent so revealing BLUE1 ends the turn rather than
        // winning the game for blue (which would happen on their last agent).
        const BoardCard(word: 'BLUE2', kind: CardKind.blueAgent),
      ];
      return GameState(
        cards: cards,
        startingTeam: Team.red,
        currentTeam: Team.red,
        phase: Phase.awaitingGuess,
        currentClue: const Clue(word: 'HINT', count: 2),
      );
    }

    test('correct guess keeps the turn and reveals the card', () {
      final next = GameEngine.guess(handBuilt(), 0);
      expect(next.cards[0].revealed, true);
      expect(next.phase, Phase.awaitingGuess);
      expect(next.currentTeam, Team.red);
      expect(next.guessesMade, 1);
    });

    test('bystander ends the turn', () {
      final next = GameEngine.guess(handBuilt(), 3);
      expect(next.phase, Phase.awaitingClue);
      expect(next.currentTeam, Team.blue);
      expect(next.currentClue, isNull);
    });

    test('opponent agent ends the turn and is revealed for them', () {
      final next = GameEngine.guess(handBuilt(), 2);
      expect(next.cards[2].revealed, true);
      expect(next.currentTeam, Team.blue);
      expect(next.phase, Phase.awaitingClue);
    });

    test('assassin loses the game immediately', () {
      final next = GameEngine.guess(handBuilt(), 4);
      expect(next.phase, Phase.gameOver);
      expect(next.winner, Team.blue);
      expect(next.endReason, contains('assassin'));
    });

    test('revealing all own agents wins', () {
      var s = handBuilt();
      s = GameEngine.guess(s, 0); // RED1 correct, still red's turn
      s = GameEngine.guess(s, 1); // RED2 correct -> all red agents found
      expect(s.phase, Phase.gameOver);
      expect(s.winner, Team.red);
    });

    test('running out of guesses ends the turn (without winning)', () {
      // Board with 3 red agents so finding 2 does not win.
      final cards = <BoardCard>[
        const BoardCard(word: 'RED1', kind: CardKind.redAgent),
        const BoardCard(word: 'RED2', kind: CardKind.redAgent),
        const BoardCard(word: 'RED3', kind: CardKind.redAgent),
        const BoardCard(word: 'BLUE1', kind: CardKind.blueAgent),
        const BoardCard(word: 'KILL', kind: CardKind.assassin),
      ];
      var s = GameState(
        cards: cards,
        startingTeam: Team.red,
        currentTeam: Team.red,
        phase: Phase.awaitingGuess,
        currentClue: const Clue(word: 'H', count: 1), // max 2 guesses
      );
      s = GameEngine.guess(s, 0); // 1st correct, 1 guess left
      expect(s.phase, Phase.awaitingGuess);
      s = GameEngine.guess(s, 1); // 2nd correct, guesses exhausted
      expect(s.phase, Phase.awaitingClue);
      expect(s.currentTeam, Team.blue);
    });

    test('stopGuessing requires at least one guess', () {
      expect(() => GameEngine.stopGuessing(handBuilt()),
          throwsA(isA<GameRuleException>()));
    });

    test('stopGuessing after a guess passes the turn', () {
      var s = GameEngine.guess(handBuilt(), 0);
      s = GameEngine.stopGuessing(s);
      expect(s.currentTeam, Team.blue);
      expect(s.phase, Phase.awaitingClue);
    });

    test('cannot guess a revealed card', () {
      final s = GameEngine.guess(handBuilt(), 0);
      expect(() => GameEngine.guess(s, 0),
          throwsA(isA<GameRuleException>()));
    });

    test('forfeitTurn passes play without revealing a card', () {
      // From the guessing phase (e.g. the operative produced no usable guess).
      var s = GameEngine.forfeitTurn(handBuilt());
      expect(s.currentTeam, Team.blue);
      expect(s.phase, Phase.awaitingClue);
      expect(s.cards.where((c) => c.revealed), isEmpty);
      // And from the clue phase too (spymaster produced no usable clue).
      s = GameEngine.forfeitTurn(s);
      expect(s.currentTeam, Team.red);
      expect(s.phase, Phase.awaitingClue);
    });

    test('forfeitTurn is illegal once the game is over', () {
      var s = GameEngine.guess(handBuilt(), 4); // assassin — game over
      expect(s.phase, Phase.gameOver);
      expect(() => GameEngine.forfeitTurn(s),
          throwsA(isA<GameRuleException>()));
    });
  });
}
