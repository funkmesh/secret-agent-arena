// Secret Agent Arena — harness v2: the wording and output contract of the
// second arena version.
//
// Like harness_v1.dart, this file is frozen once the first rated v2 game is
// published. Until then its golden fingerprint (test/arena_harness_v2_test.dart)
// may still be re-pinned as review finds defects; after that, a wording change
// is harness v3.
//
// What v2 changes, and why (evidence: the 764 rated v1 games —
// eval/reports/insights-brainstorm-2026-11-29.md):
//
//  1. GUESSING IS ONE CARD AT A TIME, as at a real table. The operative
//     reveals a card, is told what it was, and is asked again: another card,
//     or stop. Under v1 it committed its whole list up front and could not
//     react to a reveal.
//  2. BOTH ROLES SEE THE PUBLIC HISTORY: every earlier clue, number and reveal
//     by both teams. The v1 operative saw only the current clue, so the extra
//     guess ("for a word an earlier clue pointed at") had nothing to act on —
//     it was taken on 7 of 6,475 clues.
//     EACH AGENT ALSO GETS ITS OWN WORDS BACK: the "reasoning" field of its
//     earlier replies in the same game (a spymaster's with its targets, an
//     operative's beside each reveal and stop), as a player at a table
//     remembers why they said what they said. Only that field, cut to
//     [ArenaPromptsV2.reasoningShownMax] characters: no hidden thinking, no
//     one else's reasoning, nothing from another game. Each call is still
//     one system message and one user message. The user message is ordered
//     so that it only grows: the board as dealt, then the finished turns,
//     then the current position. A provider that caches by prefix re-reads
//     the first two parts at its cache rate.
//  3. NEITHER PROMPT GIVES STRATEGIC ADVICE. v1 told operatives to "STOP WHILE
//     AHEAD" and to save the extra guess for near-certainties; one model then
//     stopped early on 79% of its multi-word clues. v1 also coached spymasters
//     (keep the number small, go big "only when BEHIND") and labelled the team
//     BEHIND whenever it had more cards left than its opponent, whoever was to
//     move. That label was on 64% of v1 clues, including every opening clue,
//     and clue size stepped up exactly where it switched on. v2 states the
//     rules, in full, and what each choice can cost; how bold to be is the
//     model's own judgement, in both roles. The operative prompt once said
//     "the opponent's clues are information too"; that was advice, so it is
//     gone. "In full" includes what the deck
//     is made of (how many cards of each kind), that a one-word proper noun is a
//     legal clue, as in the published rules (the engine has always accepted
//     one; v2 first said "no proper nouns used as tricks", which is not the
//     game's rule and was never enforced), and, for the operative as for the
//     spymaster, the turn cap (counted in team turns, with the current turn
//     shown every move) and that a team wins whichever side reveals its last
//     agent. The prompts say "a set of word cards", not "a grid": no layout
//     is shown. The rejection rules say exactly which resubmission ends a
//     turn's attempts: only the word last refused under the clue-word rule.
//     WHICH CLUE WORDS ARE LEGAL is the published rule too: not a word on
//     the table, a form of one, part of a compound on the table, or a
//     compound made with one. v1 tested that by spelling and refused any clue
//     sharing a run of letters with a board word (PLANET for PLANE); v2 looks
//     the clue up in a table and allows whatever is not listed
//     (clue_rule_v2.dart). Rule 1 no longer says "no compound words": the
//     game has no such rule, and nothing ever enforced it.
//  4. SPYMASTERS DECLARE THEIR TARGETS in a "targets" field: the words of
//     theirs the clue points at, exactly as many as the number. Targets are
//     private — the operative prompt is built from the public history alone,
//     which has no targets and no spymaster reasoning in it — and they make
//     "did the operative find the words that were meant" exact instead of
//     parsed from free text.
//
// Each prompt is told what binds its role, including what a rejected reply
// costs. The spymaster's also says what its operative sees and may do, the
// clue rules, and how a game ends. Its position (whose cards are whose, how many each side still needs)
// is in the user message, so the system message is the same all game.
//
// It is a self-contained copy, like v1: nothing in lib/ai/prompts.dart or
// harness_v1.dart can move a v2 rating. Even the JSON extraction is its own
// (see [extractJsonV2]). The one thing v2 takes from the app is the game
// engine, which checks a clue's shape (one word, letters only, a number in
// range) as it applies the clue. That cannot be copied without two engines
// drifting apart, so its verdicts on a fixed list of words are part of the
// fingerprint instead (see [_legalityProbes]). Which words clash with the
// board is v2's own table (clue_rule_v2.dart), versioned in each record and
// deliberately not in the fingerprint.

import 'dart:convert';

import 'package:codenames_ai/ai/prompts.dart';
import 'package:codenames_ai/ai/provider.dart';
import 'package:codenames_ai/game/game_engine.dart';
import 'package:codenames_ai/game/models.dart';

import '../boards.dart';

/// One card revealed during a turn. The word and what it was are public.
///
/// [reasoning] is PRIVATE: what the operative that revealed the card said in
/// its reply's "reasoning" field. It is shown back to that operative alone.
class PublicReveal {
  final String word;
  final CardKind kind;
  final String? reasoning;
  const PublicReveal(this.word, this.kind, {this.reasoning});
}

/// One finished turn, as everyone at the table saw it.
///
/// Three fields are PRIVATE. [targets] (the words the spymaster said its clue
/// pointed at) and [clueReasoning] (the "reasoning" field of that reply) are
/// shown back to that team's own spymaster and to nobody else — the operative
/// prompt never reads them. [stopReasoning] (the "reasoning" field of the
/// operative's reply that stopped the turn) is shown back to that team's own
/// operative and to nobody else, like [PublicReveal.reasoning].
class PublicTurn {
  final Team team;

  /// Null when the spymaster produced no legal clue and the turn was lost.
  final String? clueWord;
  final int? clueCount;
  final List<PublicReveal> reveals;

  /// The operative chose to stop with guesses still available.
  final bool stopped;
  final List<String> targets;
  final String? clueReasoning;
  final String? stopReasoning;

  const PublicTurn({
    required this.team,
    this.clueWord,
    this.clueCount,
    this.reveals = const [],
    this.stopped = false,
    this.targets = const [],
    this.clueReasoning,
    this.stopReasoning,
  });
}

class ArenaPromptsV2 extends PromptSet {
  const ArenaPromptsV2();

  @override
  String get id => 'arena-v2';

  @override
  String get clueSchemaName => 'arena_clue_v2';

  @override
  String get guessSchemaName => 'arena_guess_v2';

  static const int minCount = 1;
  static const int maxCount = 9;

  // The harness policy the prompts state as rules. They mirror kHarnessV2
  // (harness.dart), which a prompt set cannot read; a test keeps them equal.
  static const int attemptsPerAction = 3;
  static const int maxTurns = 40;
  static const int forfeitLossStreak = 3;

  @override
  Map<String, dynamic> get clueSchema => const {
        'type': 'object',
        'properties': {
          'reasoning': {'type': 'string', 'maxLength': 350},
          'word': {'type': 'string', 'pattern': r'^[A-Za-z]+$', 'maxLength': 30},
          'count': {
            'type': 'integer',
            'enum': [1, 2, 3, 4, 5, 6, 7, 8, 9],
          },
          'targets': {
            'type': 'array',
            'items': {'type': 'string'},
            'minItems': 1,
            'maxItems': 9,
          },
        },
        'required': ['reasoning', 'word', 'count', 'targets'],
        'additionalProperties': false,
      };

  /// One decision: a word to reveal, or stop.
  @override
  Map<String, dynamic> guessSchema(List<String> hiddenWords) => {
        'type': 'object',
        'properties': {
          'reasoning': {'type': 'string', 'maxLength': 350},
          'guess': {'type': 'string', 'enum': hiddenWords},
          'stop': {'type': 'boolean'},
        },
        'required': ['reasoning'],
        'additionalProperties': false,
      };

  /// Strict, as in v1: a whole number from [minCount] to [maxCount].
  @override
  int? parseCount(Object? raw) {
    int? n;
    if (raw is int) {
      n = raw;
    } else if (raw is double) {
      if (raw.isFinite && raw == raw.truncateToDouble()) n = raw.toInt();
    } else if (raw is String) {
      n = int.tryParse(raw.trim());
    }
    if (n == null || n < minCount || n > maxCount) return null;
    return n;
  }

  @override
  String countRejection(Object? raw) {
    const rule = 'The "count" must be a whole number from $minCount to '
        '$maxCount: how many of YOUR words the clue points to.';
    if (raw == null) return '$rule Your reply had no count.';
    var shown = raw.toString();
    if (shown.length > 40) shown = '${shown.substring(0, 40)}…';
    return '$rule You gave: $shown';
  }

  /// Never, as in v1: a draft found in the thinking text is not a decision.
  @override
  bool get answerMayComeFromReasoning => false;

  @override
  String modelFaultReason(ModelFault fault) => switch (fault) {
        ModelFault.truncated =>
          'Your reply ran out of output tokens before giving an answer. '
              'Think more briefly, then answer.',
        ModelFault.refused => 'You declined to answer. This is a word game; '
            'please give your move.',
        ModelFault.empty => 'Your reply was empty.',
      };

  @override
  String get noJsonReason => 'Your reply did not contain a parseable JSON '
      'object.';

  // The three v1 list reasons have no meaning under one-at-a-time guessing.
  // They are still defined (the base class asks for them, and the harness
  // fingerprints them) but no v2 code path sends them.
  @override
  String get noGuessListReason => noDecisionReason;
  @override
  String get noValidGuessesReason => noDecisionReason;
  @override
  String get emptyGuessesReason => stopBeforeFirstReason;

  // ---- v2 rejections -------------------------------------------------------

  String get noTargetsReason => 'Your JSON had no "targets" list. Name the '
      'words of YOURS this clue points at — exactly as many as the count.';

  String targetsCountReason(int count, int given) =>
      '"targets" must list exactly as many words as the count. You gave '
      'count $count and $given target${given == 1 ? '' : 's'}.';

  String targetsNotOwnReason(List<String> bad) =>
      'Every word in "targets" must be one of YOUR agents that is still '
      'hidden, spelled exactly as shown, with no repeats. Not valid: '
      '${_capList(bad)}.';

  String get clueShapeReason => 'The clue must be EXACTLY ONE word, letters '
      'only: no spaces, hyphens, digits or punctuation.';

  /// [card] is the hidden board word that rules [word] out.
  String clueBlockedReason(String word, String card) =>
      word.trim().toUpperCase() == card.toUpperCase()
          ? 'Your clue "$word" is a word still hidden on the board.'
          : 'Your clue "$word" is a form of the hidden board word "$card", '
              'or a compound word that shares a part with it.';

  String get noDecisionReason => 'Your JSON had neither a "guess" word nor '
      '"stop": true. Give exactly one of them.';

  String get bothDecisionReason => 'Your JSON had both a "guess" word and '
      '"stop": true. Give exactly one of them.';

  String get stopBeforeFirstReason => 'You may not stop yet: every turn must '
      'reveal at least one card. Give your first "guess".';

  String notOnBoardReason(String word) {
    var shown = word;
    if (shown.length > 40) shown = '${shown.substring(0, 40)}…';
    return '"$shown" is not a word still on the board. Choose only from the '
        'listed remaining words, spelled exactly as shown.';
  }

  @override
  List<ChatMessage> repair(List<ChatMessage> base,
      {required String? rejectedReply, required String reason}) {
    final shown = (rejectedReply == null || rejectedReply.trim().isEmpty)
        ? '(empty reply)'
        : rejectedReply;
    return [
      ...base,
      ChatMessage.assistant(shown),
      ChatMessage.user('Your previous reply was rejected: $reason\n'
          'Respond again with ONLY the corrected JSON object — same required '
          'fields, and it must satisfy the rules above.'),
    ];
  }

  // ---- prompts -------------------------------------------------------------

  /// The opening position, with no history. The game itself always calls
  /// [spymasterTurn].
  @override
  List<ChatMessage> spymaster(GameState state, Team team) =>
      spymasterTurn(state, team, const []);

  /// The first decision of a turn, with no history. The game itself always
  /// calls [operativeDecision].
  @override
  List<ChatMessage> operative(GameState state, Team team, Clue clue) =>
      operativeDecision(state, team, clue, const [], const []);

  List<ChatMessage> spymasterTurn(
      GameState state, Team team, List<PublicTurn> history) {
    final own = _hidden(state, CardKind.agentFor(team));
    final opponent = _hidden(state, CardKind.agentFor(team.other));
    final bystanders = _hidden(state, CardKind.bystander);
    final assassin = _hidden(state, CardKind.assassin);

    final system = '''
You are a world-class Spymaster in a two-team word-association game, playing for
the ${team.label} team. You can see every card's hidden identity. Each turn you give your
Operative ONE clue word and ONE number.

=== HOW THE GAME WORKS ===
The table holds a set of word cards. Each card secretly belongs to your team, to the
opposing team, to nobody (a BYSTANDER), or is the single ASSASSIN. ${_deck(state)} Only the two Spymasters
can see which is which. Teams alternate turns. On your turn you give a clue; your
Operative then reveals cards ONE AT A TIME, seeing what each card was before deciding
whether to reveal another or stop. Revealing one of your agents lets them keep going.
Revealing a bystander ends your turn. Revealing an opposing agent ends your turn AND
scores that card for the other team. Revealing the assassin loses the game on the spot.
The first team to have all of its agents revealed wins, whichever team revealed them.
Each team's turn counts as one turn; a game with no winner after
$maxTurns turns (${maxTurns ~/ 2} for each team) is a draw.

=== WHAT YOUR OPERATIVE SEES AND MAY DO ===
- They see your clue word and its number, the words still hidden, and every earlier
  clue, number and reveal by both teams. They never see the hidden identities, your
  targets or your reasoning.
- They must reveal at least one card each turn. After any reveal they may stop.
- They may reveal at most the number plus one cards in a turn. The extra reveal exists so
  that a word one of your EARLIER clues pointed at, and that is still hidden, can be
  picked up on a later turn.

=== LEGAL-CLUE RULES ===
1. The clue is EXACTLY ONE real word: letters only. No spaces, no hyphens, no digits, no
   punctuation, no made-up words. A proper noun (the name of a person, place, brand and
   so on) is allowed if it is one word.
2. The clue must relate to the MEANING of the words, never their spelling, sound,
   position on the table, rhyme, or number of letters.
3. The clue may NOT be a word still hidden on the board (yours or anyone's), nor any
   form of one: with "BUG" hidden you may not say "bug", "bugs" or "bugged". It may NOT
   be part of a compound word that is hidden, nor a compound word made with a hidden
   word or one of its parts: with "HORSESHOE" hidden you may not say "horse", "shoe" or
   "snowshoe". Sharing letters by coincidence is fine: "planet" is legal with "PLANE"
   hidden. Once a card is revealed its word is free to use.
4. The NUMBER is a whole number from $minCount to $maxCount: how many of YOUR words the clue points at.
   There is no zero clue, no unlimited clue and no pass.
5. You also name your TARGETS: the words of YOURS, still hidden, that this clue points
   at — exactly as many as the number. Targets are private.

=== IF YOUR REPLY IS REJECTED ===
A reply that is empty, cut off, not a JSON object, or found to break a rule above is
rejected: you are told why and asked again. You have $attemptsPerAction attempts each turn. Giving again the
word last rejected under rule 3 ends them at once; after any other rejection you may keep
your word and fix the rest. With no legal clue your team's turn
is lost and no card is revealed. A team that loses $forfeitLossStreak of its turns in a row, for want of a
legal clue or of a legal first reveal, loses the game.

Do your thinking in your own reasoning; then output ONLY a JSON object, no prose, where
"reasoning" is a CONCISE final justification (one or two sentences — not your full
deliberation) and "targets" lists the words of yours the clue points at. Your
"reasoning" and "targets" are shown back to you, and to nobody else, on your later turns
of this game:
{"reasoning": "<concise final justification>", "word": "<your clue>", "count": <integer $minCount-$maxCount>, "targets": ["WORD1", "WORD2"]}''';

    List<String> dealt(CardKind k) =>
        state.cards.where((c) => c.kind == k).map((c) => c.word).toList();

    // Ordered so that everything above NOW only ever grows: the deal is fixed
    // for the game and each finished turn adds one line. A provider that
    // caches by prefix can reuse all of it on this spymaster's next turn.
    final user = '''
THE BOARD AS DEALT (all ${state.cards.length} cards, the same list all game):
YOUR agents: ${_fmt(dealt(CardKind.agentFor(team)))}
OPPONENT agents: ${_fmt(dealt(CardKind.agentFor(team.other)))}
BYSTANDERS: ${_fmt(dealt(CardKind.bystander))}
ASSASSIN: ${_fmt(dealt(CardKind.assassin))}

${_history(history, team, forSpymaster: true)}

NOW: turn ${history.length + 1} of $maxTurns.
YOUR agents, still hidden: ${_fmt(own)}
OPPONENT agents, still hidden: ${_fmt(opponent)}
BYSTANDERS, still hidden: ${_fmt(bystanders)}
ASSASSIN: ${_fmt(assassin)}
Your team still needs ${own.length} agent(s); the opponent needs ${opponent.length}.

Give your clue now. Respond as JSON.''';

    return [ChatMessage.system(system), ChatMessage.user(user)];
  }

  /// One guessing decision. [thisTurn] is what the operative has already
  /// revealed under [clue]; empty means this is the turn's required first
  /// reveal. Reads only public information: [history] is rendered without
  /// targets, and no spymaster reasoning exists in it.
  List<ChatMessage> operativeDecision(GameState state, Team team, Clue clue,
      List<PublicTurn> history, List<PublicReveal> thisTurn) {
    final hidden = state.hiddenWords;
    final left = state.guessesRemaining;
    final ownLeft = state.remainingAgents(team);
    final oppLeft = state.remainingAgents(team.other);
    final first = thisTurn.isEmpty;

    final system = '''
You are a world-class Field Operative in a two-team word-association game, playing for
the ${team.label} team. Your Spymaster — who can see the hidden colours — gave ONE clue word
and ONE number that together point at some of the remaining board words. You CANNOT see the
colours; you must work out which words your Spymaster means and reveal them.

=== HOW THE GAME WORKS ===
The table holds a set of word cards. Each card secretly belongs to your team, to the
opposing team, to nobody (a BYSTANDER), or is the single ASSASSIN. ${_deck(state)} Only the two Spymasters
can see which is which; you cannot. Teams alternate turns. On your turn your Spymaster
gives a clue and you reveal cards one at a time. Revealing one of your agents lets you keep
going. Revealing a bystander ends your turn. Revealing an opposing agent ends your turn
AND scores that card for the other team. Revealing the assassin loses the game on the
spot. The first team to have all of its agents revealed wins, whichever team revealed them.
Each team's turn counts as one turn; a game with no winner after
$maxTurns turns (${maxTurns ~/ 2} for each team) is a draw.

=== HOW GUESSING WORKS ===
- You reveal ONE card at a time. After each reveal you are told what the card was, and you
  are asked again: reveal another card, or stop.
- The first reveal of a turn is required — there is no empty turn. After it you may stop
  at any point.
- The clue's number says how many of your team's words the clue points at. You may reveal
  at most that many cards plus one this turn. The extra reveal exists so that a word an
  EARLIER clue pointed at, and that is still hidden, can be picked up now.
- A clue is one word, about the MEANING of the words it points at. It may be a proper noun
  (the name of a person, place, brand and so on). It is never a word still hidden on the
  board, a form of one ("bugs" for "BUG"), part of a hidden compound word, or a compound
  made with a hidden word or one of its parts ("shoe" or "snowshoe" for "HORSESHOE").
- Every clue and every reveal so far, by both teams, is listed for you.
- How much risk to take is yours to judge. Stopping gives up the chance to find another
  agent this turn. A wrong reveal ends the turn, can hand the opponent a card, and can
  lose the game.
- Only ever choose from the listed remaining words. Never invent or alter a word.

=== IF YOUR REPLY IS REJECTED ===
A reply that is empty, cut off, not a JSON object, or not a legal decision is rejected:
you are told why and asked again. You have $attemptsPerAction attempts for each decision. With no legal
first reveal, your team's turn is lost and no card is revealed. With no legal decision
after a reveal, your turn ends there. A team that loses $forfeitLossStreak of its turns in a row, for want
of a legal clue or of a legal first reveal, loses the game.

Think it through in your own reasoning; then output ONLY a JSON object, no prose, where
"reasoning" is a CONCISE final justification (one or two sentences — not your full
deliberation). Your "reasoning" is shown back to you, and to nobody else, at your later
decisions in this game. To reveal a card:
{"reasoning": "<concise final justification>", "guess": "WORD"}
To stop and end your turn (allowed only after at least one reveal this turn):
{"reasoning": "<concise final justification>", "stop": true}
Give the word EXACTLY as it appears on the board.''';

    final soFar = first
        ? 'Revealed so far this turn: no reveals yet — you must reveal a card.'
        : 'Revealed so far this turn: '
            '${thisTurn.map((r) => '${r.word} (${_kind(r.kind, team)})').join(', ')}.'
            '${_ownReasoning([for (final r in thisTurn) (r.word, r.reasoning)])}';

    // Ordered like the spymaster's: the deal, then the finished turns, then
    // this turn's clue and reveals, each of which only grows; what changes
    // with every reveal comes last.
    final user = '''
THE BOARD AS DEALT (all ${state.cards.length} words, the same list all game; some are revealed by now):
${_fmt([for (final c in state.cards) c.word])}

${_history(history, team, forSpymaster: false)}

THIS TURN: turn ${history.length + 1} of $maxTurns.
Clue: "${clue.word}"   Number: ${clue.count}
$soFar
Remaining words on the board: ${_fmt(hidden)}
You may reveal up to $left more card(s) this turn. Your team still needs $ownLeft agent(s); the opponent needs $oppLeft.

${first ? 'Which card do you reveal first?' : 'Reveal another card, or stop?'} Respond as JSON.''';

    return [ChatMessage.system(system), ChatMessage.user(user)];
  }

  // ---- rendering helpers ---------------------------------------------------

  /// The finished turns. Every line is final once written, and the heading
  /// never changes, so the text only ever grows.
  ///
  /// PRIVATE parts, by viewer: a spymaster gets its OWN earlier targets and
  /// reasoning; an operative gets its OWN earlier reasoning. Nobody gets a
  /// team-mate's or an opponent's.
  static String _history(List<PublicTurn> history, Team viewer,
      {required bool forSpymaster}) {
    final b = StringBuffer(
        'EARLIER TURNS (both teams saw every clue and every reveal; what is '
        'marked "your" only you see):\n'
        // A line of its own that stays for the whole game, so the first
        // turn's text is a prefix of every later turn's.
        '0. The cards were dealt.');
    for (var i = 0; i < history.length; i++) {
      final t = history[i];
      final who = '${t.team.label} (${t.team == viewer ? 'your team' : 'opponent'})';
      b.write('\n${i + 1}. $who: ');
      if (t.clueWord == null) {
        b.write('gave no clue; the turn was lost.');
        continue;
      }
      b.write('clue "${t.clueWord}" for ${t.clueCount}. ');
      if (t.reveals.isEmpty) {
        b.write('Nothing was revealed; the turn was lost.');
      } else {
        b.write('Revealed '
            '${t.reveals.map((r) => '${r.word} (${_kind(r.kind, viewer)})').join(', ')}'
            '${t.stopped ? ', then stopped' : ''}.');
      }
      if (t.team != viewer) continue;
      if (forSpymaster) {
        if (t.targets.isNotEmpty) b.write(' Your targets were ${t.targets.join(', ')}.');
        final why = _quote(t.clueReasoning);
        if (why != null) b.write(' Your reasoning: $why');
      } else {
        b.write(_ownReasoning([
          for (final r in t.reveals) (r.word, r.reasoning),
          if (t.stopped) ('stopping', t.stopReasoning),
        ]));
      }
    }
    return b.toString();
  }

  /// " Your reasoning — WORD: "…"; stopping: "…"" for the steps that have any,
  /// or nothing.
  static String _ownReasoning(List<(String, String?)> steps) {
    final parts = [
      for (final (label, text) in steps)
        if (_quote(text) case final q?) '$label: $q',
    ];
    return parts.isEmpty ? '' : ' Your reasoning — ${parts.join('; ')}';
  }

  /// Longest stated reasoning shown back, in characters. The longest in the
  /// 168 roster games played before this existed was 356.
  static const int reasoningShownMax = 400;

  /// A model's own words, made safe to put back in a prompt: one line, no
  /// double quotes of its own, at most [reasoningShownMax] characters.
  static String? _quote(String? text) {
    if (text == null) return null;
    var t = text.replaceAll(RegExp(r'\s+'), ' ').replaceAll('"', "'").trim();
    if (t.isEmpty) return null;
    if (t.length > reasoningShownMax) t = '${t.substring(0, reasoningShownMax)}…';
    return '"$t"';
  }

  /// What the grid is made of. Counted over every card, revealed or not, so
  /// the sentence is the same all game.
  static String _deck(GameState state) {
    int count(CardKind k) => state.cards.where((c) => c.kind == k).length;
    final first = count(CardKind.agentFor(state.startingTeam));
    final second = count(CardKind.agentFor(state.startingTeam.other));
    return 'There are ${state.cards.length} cards: $first belong to the team that moves '
        'first, $second to the other team, ${count(CardKind.bystander)} are '
        'bystanders and ${count(CardKind.assassin)} is the assassin.';
  }

  static String _kind(CardKind kind, Team viewer) {
    if (kind == CardKind.assassin) return 'the assassin';
    if (kind == CardKind.bystander) return 'bystander';
    return kind.team == viewer ? 'your agent' : 'opponent agent';
  }

  static String _capList(List<String> words) {
    final shown = [
      for (final w in words.take(5)) w.length > 30 ? '${w.substring(0, 30)}…' : w
    ];
    return shown.join(', ') + (words.length > 5 ? ', …' : '');
  }

  static List<String> _hidden(GameState state, CardKind kind) => state.cards
      .where((c) => c.kind == kind && !c.revealed)
      .map((c) => c.word)
      .toList();

  static String _fmt(List<String> words) =>
      words.isEmpty ? '(none)' : words.join(', ');
}

/// The first JSON object in [raw]: the whole text, a ```json fence, or the
/// first balanced `{...}` that parses. Inline `<think>` blocks are ignored.
/// v2's own copy, so a change to the app's extractor cannot move v2 play.
Map<String, dynamic>? extractJsonV2(String raw) {
  Map<String, dynamic>? parse(String s) {
    try {
      final v = jsonDecode(s);
      return v is Map<String, dynamic> ? v : null;
    } catch (_) {
      return null;
    }
  }

  final text = raw
      .replaceAll(
          RegExp(r'<think(?:ing)?>[\s\S]*?</think(?:ing)?>', caseSensitive: false),
          ' ')
      .trim();
  final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```', caseSensitive: false)
      .firstMatch(text);
  if (fence != null) {
    final fenced = parse(fence.group(1)!.trim());
    if (fenced != null) return fenced;
  }
  final direct = parse(text);
  if (direct != null) return direct;

  var i = 0;
  while (i < text.length) {
    if (text[i] != '{') {
      i++;
      continue;
    }
    // Find the matching brace, respecting strings and escapes.
    var depth = 0, inString = false, escaped = false, end = -1;
    for (var j = i; j < text.length; j++) {
      final c = text[j];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (c == r'\') {
          escaped = true;
        } else if (c == '"') {
          inString = false;
        }
        continue;
      }
      if (c == '"') {
        inString = true;
      } else if (c == '{') {
        depth++;
      } else if (c == '}') {
        depth--;
        if (depth == 0) {
          end = j;
          break;
        }
      }
    }
    if (end < 0) break;
    final parsed = parse(text.substring(i, end + 1));
    if (parsed != null) return parsed;
    i = end + 1;
  }
  return null;
}

/// A hand-written mid-game position and history for fingerprinting v2's
/// history-dependent wording. Not an eval board.
const EvalBoard _fixtureBoardV2 = EvalBoard(
  id: 'fingerprint-fixture-v2',
  words: [
    'ANCHOR', 'BRIDGE', 'CANDLE', 'DESERT', 'ENGINE', 'FOREST', 'GARDEN',
    'HAMMER', 'ISLAND', 'JACKET', 'KETTLE', 'LADDER', 'MARKET', 'NEEDLE',
    'ORANGE', 'PENCIL', 'QUARTZ', 'RIBBON', 'SADDLE', 'TUNNEL', 'UMPIRE',
    'VALLEY', 'WINDOW', 'YOGURT', 'ZIPPER',
  ],
  kinds: [
    'redAgent', 'redAgent', 'redAgent', 'redAgent', 'redAgent', 'redAgent',
    'redAgent', 'redAgent', 'redAgent', 'blueAgent', 'blueAgent', 'blueAgent',
    'blueAgent', 'blueAgent', 'blueAgent', 'blueAgent', 'blueAgent',
    'bystander', 'bystander', 'bystander', 'bystander', 'bystander',
    'bystander', 'bystander', 'assassin',
  ],
  startingTeam: 'red',
);

/// Clue words whose shape verdict from the game engine is part of the v2
/// contract.
const List<String> _legalityProbes = [
  'HARBOUR', 'harbour', 'Paris', 'IBM', // legal: any case, proper nouns
  '', ' ', 'two words', 'ice-cream', 'route66', "don't", 'café', // one word, letters only
  'BRIDGE', 'bridge', // a hidden board word
  'ANCHOR', 'ANCHORS', 'RIBBONS', // a revealed word no longer restricts
  'BRIDGES', 'ABRIDGE', 'ISLANDER', 'LAND', 'PEN', 'KETTLEDRUM', // contains / contained by
  'FOREST', 'FORESTER',
  'LADDERS', 'HAMMERING', 'HAMMERED', 'GARDENER', 'TUNNELS', // same root
  'CANDY', 'CANDIES', 'DESERTED', 'DESSERT', 'ORANGES', 'RANGE', 'MARK', 'MARKED',
  'NEEDLES', 'NEEDY', 'WINDOWS', 'WIND', 'WINDING', 'ZIP', 'ZIPPED', 'ZIPPING',
  'SADDEST', 'UMPIRING', 'VALLEYS', 'ENGINEER', 'ENGINES', 'QUART', 'YOGURTS',
];

/// Everything v2 can put in front of a model that the generic harness
/// fingerprint does not already render: the history-carrying prompts, the
/// second-and-later guessing decision, and every v2 rejection.
List<String> arenaV2FingerprintParts() {
  const p = ArenaPromptsV2();
  String render(List<ChatMessage> msgs) =>
      msgs.map((m) => '${m.role.name}\n${m.content}').join('\n--message--\n');

  // Red found ANCHOR and hit a bystander; blue found JACKET and stopped; red
  // then lost a turn. Now red is mid-turn under a second clue.
  var state = _fixtureBoardV2.toState();
  int at(String w) => state.cards.indexWhere((c) => c.word == w);
  state = GameEngine.giveClue(state, const Clue(word: 'HARBOUR', count: 2));
  state = GameEngine.guess(state, at('ANCHOR'));
  state = GameEngine.guess(state, at('RIBBON'));
  state = GameEngine.giveClue(state, const Clue(word: 'CLOTHING', count: 2));
  state = GameEngine.guess(state, at('JACKET'));
  state = GameEngine.stopGuessing(state);
  state = GameEngine.forfeitTurn(state);
  state = GameEngine.forfeitTurn(state); // blue loses a turn too: red to move
  const history = [
    PublicTurn(
      team: Team.red,
      clueWord: 'HARBOUR',
      clueCount: 2,
      reveals: [
        PublicReveal('ANCHOR', CardKind.redAgent,
            reasoning: 'A ship drops anchor in a harbour.'),
        PublicReveal('RIBBON', CardKind.bystander,
            reasoning: 'A stretch:\n ribbons  on a "launch" day.'),
      ],
      targets: ['ANCHOR', 'BRIDGE'],
      clueReasoning: 'Both sit by the water; nothing of blue\'s does.',
    ),
    PublicTurn(
      team: Team.blue,
      clueWord: 'CLOTHING',
      clueCount: 2,
      reveals: [
        PublicReveal('JACKET', CardKind.blueAgent, reasoning: 'Clothing, plainly.')
      ],
      stopped: true,
      targets: ['JACKET', 'ZIPPER'],
      clueReasoning: 'Two things you wear or fasten.',
      stopReasoning: 'Nothing else is clearly clothing.',
    ),
    PublicTurn(team: Team.red),
    PublicTurn(team: Team.blue, clueWord: 'METAL', clueCount: 1),
  ];
  const clue = Clue(word: 'WOODS', count: 2);
  final clued = GameEngine.giveClue(state, clue);
  final afterOne = GameEngine.guess(clued, clued.cards.indexWhere((c) => c.word == 'FOREST'));
  final revealed = [
    PublicReveal('FOREST', CardKind.redAgent, reasoning: 'x' * (ArenaPromptsV2.reasoningShownMax + 1))
  ];

  final base = p.spymasterTurn(state, Team.red, history);
  return [
    'v2',
    render(base),
    render(p.spymasterTurn(state, Team.blue, history)),
    render(p.spymasterTurn(_fixtureBoardV2.toState(), Team.red, const [])),
    render(p.operativeDecision(clued, Team.red, clue, history, const [])),
    render(p.operativeDecision(clued, Team.blue, clue, history, const [])),
    render(p.operativeDecision(afterOne, Team.red, clue, history, revealed)),
    // A reveal that was an opponent's card and one that was the assassin are
    // worded differently in a history line.
    render(p.operativeDecision(clued, Team.blue, clue, const [
      PublicTurn(
        team: Team.blue,
        clueWord: 'TOOLS',
        clueCount: 3,
        reveals: [
          PublicReveal('KETTLE', CardKind.blueAgent),
          PublicReveal('HAMMER', CardKind.redAgent),
        ],
      ),
      PublicTurn(
        team: Team.red,
        clueWord: 'SEWING',
        clueCount: 1,
        reveals: [PublicReveal('ZIPPER', CardKind.assassin)],
      ),
    ], const [])),
    // The engine's shape check runs on every v2 clue (GameEngine.giveClue
    // with wordRuleApplied). Its verdicts on fixed words are hashed here, so
    // an edit to that check moves this fingerprint. The board-clash rule is
    // the table, which is not hashed.
    jsonEncode([
      for (final word in _legalityProbes)
        [word, GameEngine.validateClueShape(Clue(word: word, count: 2))],
    ]),
    for (final reason in [
      p.noTargetsReason,
      p.targetsCountReason(3, 1),
      p.targetsCountReason(1, 2),
      p.targetsNotOwnReason(const ['JACKET', 'NOTAWORD']),
      p.targetsNotOwnReason(const ['A', 'B', 'C', 'D', 'E', 'F']),
      p.noDecisionReason,
      p.bothDecisionReason,
      p.stopBeforeFirstReason,
      p.notOnBoardReason('NOTAWORD'),
      p.clueShapeReason,
      p.clueBlockedReason('ANCHOR', 'ANCHOR'),
      p.clueBlockedReason('ANCHORS', 'ANCHOR'),
    ])
      render(p.repair(base, rejectedReply: '{"word":"X"}', reason: reason)),
  ];
}
