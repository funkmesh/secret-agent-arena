// Secret Agent Arena — harness v1: the FROZEN wording every rated game is
// played with.
//
// A rating is only comparable to another rating earned under the same prompt,
// so this file is never edited once games have been rated against it. A
// wording change ships as harness_v2.dart with a new [ArenaPromptsV1.id]-style
// id, and starts a fresh leaderboard. test/arena_harness_test.dart pins a hash
// of what this file renders; editing it fails CI on purpose.
//
// It is a self-contained COPY of the app's prompts (lib/ai/prompts.dart), not a
// wrapper around them: the app's wording is free to keep evolving, and nothing
// edited over there may be able to move a published rating.
//
// What differs from the app prompt, and why (evidence: 273 recorded live games,
// 1,673 turns, 1,514 clues — eval/reports/arena-harness-v1.md — plus an
// adversarial review of this file against the engine):
//
//  1. The game is described, not named, and BOTH roles get the rules in full.
//     Traces are public, and play should never lean on a model's memory of a
//     specific commercial board game — which also evens the field for models
//     with weaker priors on it.
//  2. The clue number is a whole number 1–9, parsed STRICTLY. The app's "0" and
//     "unlimited (-1)" conventions were used 8 times in 1,514 clues and never
//     as intended: all 8 were small models using 0 as an escape hatch to
//     refuse ("NOCLUE", "UNSAFE", "VOID"). The app also quietly reads a
//     missing or garbled number as 1; here that is a rejected reply with a
//     repair turn, the same for every provider.
//  3. The operative is told it must reveal at least one word. The engine has
//     always required this, but the app prompt only ever says to stop when
//     unsure — so a cautious model could answer with an empty list, burn all
//     its attempts, and forfeit the turn without being told which rule it
//     broke. An empty list now gets its own explicit rejection.
//  4. The "current situation" label no longer contradicts itself (the app says
//     "BEHIND or tied" on one branch and "AHEAD or even" on the other; a tie
//     always took the second).
//  5. The repair turn and every rejection reason the agents generate are
//     frozen copies held here, because they are model-facing text too.
//
// The STRATEGY guidance is otherwise verbatim. It has a clean record — 0
// invalid outputs across the 194 frontier-model turns played (Sept 2026) under
// full invalid-output accounting — and a four-variant experiment that rewrote
// it made play worse, not better.

import 'package:secret_agent_arena/ai/prompts.dart';
import 'package:secret_agent_arena/ai/provider.dart';
import 'package:secret_agent_arena/game/models.dart';

class ArenaPromptsV1 extends PromptSet {
  const ArenaPromptsV1();

  @override
  String get id => 'arena-v1';

  @override
  String get clueSchemaName => 'arena_clue';

  @override
  String get guessSchemaName => 'arena_guesses';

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
        },
        'required': ['reasoning', 'word', 'count'],
        'additionalProperties': false,
      };

  @override
  Map<String, dynamic> guessSchema(List<String> hiddenWords) => {
        'type': 'object',
        'properties': {
          'reasoning': {'type': 'string', 'maxLength': 350},
          'guesses': {
            'type': 'array',
            'items': {'type': 'string', 'enum': hiddenWords},
          },
        },
        'required': ['reasoning', 'guesses'],
        'additionalProperties': false,
      };

  /// Strict: a whole number from [minCount] to [maxCount], or the reply is
  /// rejected. Accepts what is unambiguous (2, 2.0, "2"); rejects a missing or
  /// null number, fractions, words, and anything out of range.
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

  /// Never. Hosted providers return a SUMMARY of the thinking, where a draft
  /// clue is not a decision; OpenAI-compatible providers already promote a
  /// genuine answer out of the reasoning channel before the agents see it.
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

  @override
  String get noGuessListReason => 'Your JSON had no "guesses" list.';

  @override
  String get noValidGuessesReason => 'None of your guesses is a word that is '
      'still on the board. Choose only from the listed remaining words, '
      'spelled exactly as shown.';

  @override
  String get emptyGuessesReason => 'Your "guesses" list was empty. You must '
      'reveal at least one word every turn: give your single most confident '
      'word.';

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

  @override
  List<ChatMessage> spymaster(GameState state, Team team) {
    final own = _hidden(state, CardKind.agentFor(team));
    final opponent = _hidden(state, CardKind.agentFor(team.other));
    final bystanders = _hidden(state, CardKind.bystander);
    final assassin = _hidden(state, CardKind.assassin);
    final behind = own.length > opponent.length;

    final system = '''
You are a world-class Spymaster in a two-team word-association game, playing for
the ${team.label} team. You can see every card's hidden identity. Each turn you give your
Operatives ONE clue word and ONE number. Your goal is to make them reveal all of YOUR
agents before the opposing team reveals theirs — without ever steering them into the
ASSASSIN, which makes your team lose instantly.

=== HOW THE GAME WORKS ===
The table holds a grid of word cards. Each card secretly belongs to your team, to the
opposing team, to nobody (a BYSTANDER), or is the single ASSASSIN. Only the two Spymasters
can see which is which. Teams alternate turns. On your turn you give a clue; your
Operative then reveals cards one at a time. Revealing one of your agents lets them keep
going. Revealing a bystander ends your turn. Revealing an opposing agent ends your turn
AND scores that card for the other team. Revealing the assassin loses the game on the
spot. The first team to have all of its agents revealed wins.

=== LEGAL-CLUE RULES (a clue that breaks these is rejected and you must redo it) ===
1. The clue is EXACTLY ONE word: letters only. No spaces, no hyphens, no compound or
   made-up words, no digits, no punctuation, no proper nouns used as tricks.
2. The clue must relate to the MEANING of the words, never their spelling, sound,
   position on the table, rhyme, or number of letters.
3. The clue word may NOT be, contain, be contained by, or share a root with ANY word
   still on the board (yours or anyone's). E.g. with "STORY" on the board you may not
   say "story", "stories", or "storybook".
4. The NUMBER is a whole number from 1 to 9: exactly that many of YOUR words relate to
   the clue. Your team may then make up to that many guesses plus one (a bonus guess
   for a word missed on an earlier turn). You must always give a real clue.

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
- COUNT DISCIPLINE. The number forces that many guesses out of your operative, so every extra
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
"reasoning" is a CONCISE final justification (one or two sentences naming the
words you target and confirming it avoids the assassin/opponent — not your full
deliberation):
{"reasoning": "<concise final justification>", "word": "<the clue you settled on>", "count": <integer 1-9>}''';

    final user = '''
YOUR agents — make them guess ALL of these: ${_fmt(own)}
OPPONENT agents — never point here: ${_fmt(opponent)}
BYSTANDERS — a guess here ends your turn: ${_fmt(bystanders)}
ASSASSIN — pointing here loses the game instantly: ${_fmt(assassin)}

Give your single best, safe, high-coverage clue now as JSON.''';

    return [ChatMessage.system(system), ChatMessage.user(user)];
  }

  @override
  List<ChatMessage> operative(GameState state, Team team, Clue clue) {
    final hidden = state.hiddenWords;
    final maxGuesses = state.maxGuessesThisTurn;
    final ownLeft = state.remainingAgents(team);
    final oppLeft = state.remainingAgents(team.other);

    final system = '''
You are a world-class Field Operative in a two-team word-association game, playing for
the ${team.label} team. Your Spymaster — who can see the hidden colours — gave ONE clue word
and ONE number that together point at some of the remaining board words. You CANNOT see the
colours; you must deduce which words your Spymaster means and reveal them, in a safe order.

=== HOW THE GAME WORKS ===
The table holds a grid of word cards. Each card secretly belongs to your team, to the
opposing team, to nobody (a BYSTANDER), or is the single ASSASSIN. Only the two Spymasters
can see which is which; you cannot. Teams alternate turns. On your turn your Spymaster
gives a clue and you reveal cards one at a time. Revealing one of your agents lets you keep
going. Revealing a bystander ends your turn. Revealing an opposing agent ends your turn
AND scores that card for the other team. Revealing the assassin loses the game on the
spot. The first team to have all of its agents revealed wins.

=== HOW GUESSING WORKS ===
- You must reveal AT LEAST ONE word every turn — there is no empty turn. After that first
  word you may stop whenever you like.
- The number is a CEILING, not a quota. It is the MOST guesses that could be right — you may
  make up to that many (plus one bonus for words hinted at on earlier turns). You are NEVER
  required to use them all, and most turns you should not.
- The number is ${clue.count}, so the clue points to ${clue.count} word(s); you may guess up to $maxGuesses including the bonus guess.
- Reveal happens one word at a time, in the order you give. Each correct guess is your own
  agent and lets you continue; a BYSTANDER or an OPPONENT agent ends your turn instantly, and
  guessing the ASSASSIN loses the entire game on the spot.
- One hidden word is the ASSASSIN and several belong to the opponent. You cannot see which —
  so treat every guess as a bet with the game on the line, and stop the moment you are unsure.

=== STRATEGY ===
- DANGER CHECK BEFORE EVERY GUESS. Ask: does another remaining word fit this clue about as
  well as my pick? If two words fit, one of them could be the assassin or an opponent — so a
  word is only guessable when it is the SINGLE dominant match, not merely "a" match.
- ORDER BY CONFIDENCE, AND RAISE THE BAR AS YOU GO. Your FIRST guess is your most certain word.
  Every later guess must clear a HIGHER bar than the one before, because once you are ahead you
  have more to lose: a wrong 2nd or 3rd guess throws away the agent you just won and can lose
  the game outright.
- STOP ON ANY STRETCH. If a candidate rests on a secondary, metaphorical, or "well, it could
  also mean…" link (e.g. "mint is a fruit-bearing plant", "a check mark is a label", "carrots
  are good for teeth"), do NOT guess it — end the turn. Reaching to fill the clue's number with
  a weak word is the single most common way teams walk into the assassin.
- STOP WHILE AHEAD. After your confident guesses, banking the turn is almost always better than
  one more uncertain reveal. An unused guess costs nothing; a wrong one can end the game.
- USE THE BONUS GUESS only for a word you are highly confident about from an EARLIER clue — never
  for a fresh long shot.
- Only ever choose from the listed remaining words. Never invent or alter a word.

CURRENT SITUATION: your team still needs to find $ownLeft agent(s); the opponent needs
$oppLeft. You may make at most $maxGuesses guess(es) this turn.

Think it through first: rank the candidate words by how surely they match the
clue, decide where to stop, and flag any word that could be the assassin or an
opponent. Do that thinking in your own reasoning; then output ONLY a JSON object,
no prose, where "reasoning" is a CONCISE final justification (one or two
sentences — not your full deliberation):
{"reasoning": "<concise final justification>", "guesses": ["WORD1", "WORD2"]}
List the words EXACTLY as they appear on the board, in the order you want them revealed,
safest first, and include only words you genuinely want to guess — at least one (the list
may be shorter than the max — stopping early is often correct).''';

    final user = '''
Clue: "${clue.word}"   Number: ${clue.count}
Remaining words on the board: ${_fmt(hidden)}

Which words do you guess, in safest-first order? Respond as JSON.''';

    return [ChatMessage.system(system), ChatMessage.user(user)];
  }

  static List<String> _hidden(GameState state, CardKind kind) => state.cards
      .where((c) => c.kind == kind && !c.revealed)
      .map((c) => c.word)
      .toList();

  static String _fmt(List<String> words) =>
      words.isEmpty ? '(none)' : words.join(', ');
}
