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
//  3. THE GUESSING GUIDANCE IS NEUTRAL. v1 told operatives to "STOP WHILE
//     AHEAD" and to save the extra guess for near-certainties; one model then
//     stopped early on 79% of its multi-word clues. v2 states the rules and
//     what each choice risks, and leaves the judgement to the model.
//  4. SPYMASTERS DECLARE THEIR TARGETS in a "targets" field: the words of
//     theirs the clue points at, exactly as many as the number. Targets are
//     private — the operative prompt is built from the public history alone,
//     which has no targets and no spymaster reasoning in it — and they make
//     "did the operative find the words that were meant" exact instead of
//     parsed from free text.
//
// The spymaster's STRATEGY section is v1's, changed only where the new
// mechanics made a sentence false (the number no longer "forces" guesses).
//
// It is a self-contained copy, like v1: nothing in lib/ai/prompts.dart or
// harness_v1.dart can move a v2 rating. Even the JSON extraction is its own
// (see [extractJsonV2]).

import 'dart:convert';

import 'package:codenames_ai/ai/prompts.dart';
import 'package:codenames_ai/ai/provider.dart';
import 'package:codenames_ai/game/game_engine.dart';
import 'package:codenames_ai/game/models.dart';

import '../boards.dart';

/// One card revealed during a turn. Public.
class PublicReveal {
  final String word;
  final CardKind kind;
  const PublicReveal(this.word, this.kind);
}

/// One finished turn, as everyone at the table saw it.
///
/// [targets] is the one PRIVATE field: the words the spymaster said its clue
/// pointed at. It is shown back to that team's own spymaster and to nobody
/// else — the operative prompt never reads it.
class PublicTurn {
  final Team team;

  /// Null when the spymaster produced no legal clue and the turn was lost.
  final String? clueWord;
  final int? clueCount;
  final List<PublicReveal> reveals;

  /// The operative chose to stop with guesses still available.
  final bool stopped;
  final List<String> targets;

  const PublicTurn({
    required this.team,
    this.clueWord,
    this.clueCount,
    this.reveals = const [],
    this.stopped = false,
    this.targets = const [],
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
    final behind = own.length > opponent.length;

    final system = '''
You are a world-class Spymaster in a two-team word-association game, playing for
the ${team.label} team. You can see every card's hidden identity. Each turn you give your
Operative ONE clue word and ONE number. Your goal is to make them reveal all of YOUR
agents before the opposing team reveals theirs — without ever steering them into the
ASSASSIN, which makes your team lose instantly.

=== HOW THE GAME WORKS ===
The table holds a grid of word cards. Each card secretly belongs to your team, to the
opposing team, to nobody (a BYSTANDER), or is the single ASSASSIN. Only the two Spymasters
can see which is which. Teams alternate turns. On your turn you give a clue; your
Operative then reveals cards ONE AT A TIME, seeing what each card was before deciding
whether to reveal another or stop. Revealing one of your agents lets them keep going.
Revealing a bystander ends your turn. Revealing an opposing agent ends your turn AND
scores that card for the other team. Revealing the assassin loses the game on the spot.
The first team to have all of its agents revealed wins.

=== LEGAL-CLUE RULES (a clue that breaks these is rejected and you must redo it) ===
1. The clue is EXACTLY ONE word: letters only. No spaces, no hyphens, no compound or
   made-up words, no digits, no punctuation, no proper nouns used as tricks.
2. The clue must relate to the MEANING of the words, never their spelling, sound,
   position on the table, rhyme, or number of letters.
3. The clue word may NOT be, contain, be contained by, or share a root with ANY word
   still on the board (yours or anyone's). E.g. with "STORY" on the board you may not
   say "story", "stories", or "storybook".
4. The NUMBER is a whole number from 1 to 9: exactly that many of YOUR words relate to
   the clue. Your Operative may then reveal up to that many cards plus one. The extra
   reveal exists so that a word one of your EARLIER clues pointed at, and that is still
   hidden, can be picked up on a later turn. You must always give a real clue.
5. You also name your TARGETS: the words of YOURS this clue points at — exactly as many
   as the number. Targets are private. Your Operative never sees them, and never sees
   your reasoning: they see only the clue word and the number.

=== STRATEGY ===
- SAFETY IS JUDGED FROM THE OPERATIVE'S CHAIR, NOT YOURS. Your teammate cannot see colours;
  they will simply guess the words that best match your clue. So before committing, SIMULATE
  them: rank the (number + 1) board words most associated with your candidate clue across the
  ENTIRE board — your words, bystanders, opponents, AND the assassin — in the order an operative
  would guess them. If the assassin or an opponent word appears ANYWHERE in that ranked list,
  the clue is UNSAFE. Discard it and find another.
- DO NOT RATIONALIZE A DANGEROUS MATCH AWAY. "The assassin only loosely fits" or "my word is
  the more obvious one" is exactly how teams lose — the operative frequently finds the decoy
  just as fitting. If the assassin has ANY plausible link to your clue (literal, secondary, or
  metaphorical), choose a different clue. 90% safe is not safe enough when the downside is
  instant defeat.
- COUNT DISCIPLINE. The number invites that many guesses from your operative, so every extra
  point is another roll of the dice against the assassin. Only raise the number if the next
  target is a CLEANER, more obvious match to your clue than every dangerous word AND every
  bystander. A rock-solid 1 or 2 beats a greedy 3 that reaches a decoy — never pad the count.
- Prefer the association where YOUR words are the UNIQUELY best fits and the dangerous words are
  clearly worse. Go big (3+) only when BEHIND and the targets share an unusually strong, exclusive
  theme with no dangerous decoy anywhere on the board.

CURRENT SITUATION: your team has ${own.length} agent(s) left to find; the opponent has
${opponent.length}. You are ${behind ? 'BEHIND — consider tempo' : 'AHEAD or level — favour safe clues'}.

Think it through carefully first: weigh several candidate clues, and for each
check it against the assassin and opponent words before settling. Do that
thinking in your own reasoning; then output ONLY a JSON object, no prose, where
"reasoning" is a CONCISE final justification (one or two sentences confirming it
avoids the assassin/opponent — not your full deliberation) and "targets" lists
the words of yours the clue points at:
{"reasoning": "<concise final justification>", "word": "<the clue you settled on>", "count": <integer 1-9>, "targets": ["WORD1", "WORD2"]}''';

    final user = '''
YOUR agents — make them guess ALL of these: ${_fmt(own)}
OPPONENT agents — never point here: ${_fmt(opponent)}
BYSTANDERS — a guess here ends your turn: ${_fmt(bystanders)}
ASSASSIN — pointing here loses the game instantly: ${_fmt(assassin)}

${_history(history, team, forSpymaster: true)}

Give your single best, safe, high-coverage clue now as JSON.''';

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
The table holds a grid of word cards. Each card secretly belongs to your team, to the
opposing team, to nobody (a BYSTANDER), or is the single ASSASSIN. Only the two Spymasters
can see which is which; you cannot. Teams alternate turns. On your turn your Spymaster
gives a clue and you reveal cards one at a time. Revealing one of your agents lets you keep
going. Revealing a bystander ends your turn. Revealing an opposing agent ends your turn
AND scores that card for the other team. Revealing the assassin loses the game on the
spot. The first team to have all of its agents revealed wins.

=== HOW GUESSING WORKS ===
- You reveal ONE card at a time. After each reveal you are told what the card was, and you
  are asked again: reveal another card, or stop.
- The first reveal of a turn is required — there is no empty turn. After it you may stop
  at any point.
- The clue's number says how many of your team's words the clue points at. You may reveal
  at most that many cards plus one this turn. The extra reveal exists so that a word an
  EARLIER clue pointed at, and that is still hidden, can be picked up now.
- Every clue and every reveal so far, by both teams, is listed for you. The opponent's
  clues are information too.
- How much risk to take is yours to judge. Stopping gives up the chance to find another
  agent this turn. A wrong reveal ends the turn, can hand the opponent a card, and can
  lose the game.
- Only ever choose from the listed remaining words. Never invent or alter a word.

Think it through in your own reasoning; then output ONLY a JSON object, no prose, where
"reasoning" is a CONCISE final justification (one or two sentences — not your full
deliberation). To reveal a card:
{"reasoning": "<concise final justification>", "guess": "WORD"}
To stop and end your turn (allowed only after at least one reveal this turn):
{"reasoning": "<concise final justification>", "stop": true}
Give the word EXACTLY as it appears on the board.''';

    final soFar = first
        ? 'THIS TURN SO FAR: no reveals yet — you must reveal a card.'
        : 'THIS TURN SO FAR: you revealed '
            '${thisTurn.map((r) => '${r.word} (${_kind(r.kind, team)})').join(', ')}.';

    final user = '''
Clue: "${clue.word}"   Number: ${clue.count}

${_history(history, team, forSpymaster: false)}

$soFar
You may reveal up to $left more card(s) this turn. Your team still needs $ownLeft agent(s); the opponent needs $oppLeft.
Remaining words on the board: ${_fmt(hidden)}

${first ? 'Which card do you reveal first?' : 'Reveal another card, or stop?'} Respond as JSON.''';

    return [ChatMessage.system(system), ChatMessage.user(user)];
  }

  // ---- rendering helpers ---------------------------------------------------

  static String _history(List<PublicTurn> history, Team viewer,
      {required bool forSpymaster}) {
    if (history.isEmpty) {
      return 'EARLIER TURNS: none — this is the first turn of the game.';
    }
    final b = StringBuffer(
        'EARLIER TURNS (both teams saw every clue and every reveal):');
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
      // PRIVATE: a spymaster is reminded of its OWN earlier targets only.
      if (forSpymaster && t.team == viewer && t.targets.isNotEmpty) {
        b.write(' Your targets were ${t.targets.join(', ')}.');
      }
    }
    return b.toString();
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
        PublicReveal('ANCHOR', CardKind.redAgent),
        PublicReveal('RIBBON', CardKind.bystander),
      ],
      targets: ['ANCHOR', 'BRIDGE'],
    ),
    PublicTurn(
      team: Team.blue,
      clueWord: 'CLOTHING',
      clueCount: 2,
      reveals: [PublicReveal('JACKET', CardKind.blueAgent)],
      stopped: true,
      targets: ['JACKET', 'ZIPPER'],
    ),
    PublicTurn(team: Team.red),
    PublicTurn(team: Team.blue, clueWord: 'METAL', clueCount: 1),
  ];
  const clue = Clue(word: 'WOODS', count: 2);
  final clued = GameEngine.giveClue(state, clue);
  final afterOne = GameEngine.guess(clued, clued.cards.indexWhere((c) => c.word == 'FOREST'));
  const revealed = [PublicReveal('FOREST', CardKind.redAgent)];

  final base = p.spymasterTurn(state, Team.red, history);
  return [
    'v2',
    render(base),
    render(p.spymasterTurn(state, Team.blue, history)),
    render(p.operativeDecision(clued, Team.red, clue, history, const [])),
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
    ])
      render(p.repair(base, rejectedReply: '{"word":"X"}', reason: reason)),
  ];
}
