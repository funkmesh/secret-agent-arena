// Prompt construction + robust JSON extraction for the AI agents. Pure Dart.

import 'dart:convert';

import '../game/models.dart';
import 'provider.dart';

/// The wording a pair of agents plays with: both role prompts plus the names
/// their structured-output schemas are sent under.
///
/// Agents take one of these instead of calling [Prompts] directly so that a
/// caller who needs the wording to NEVER change — the eval arena, where a
/// rating is only comparable while the prompt under it is constant — can pin
/// its own frozen copy, while the app keeps evolving [DefaultPromptSet].
abstract class PromptSet {
  const PromptSet();

  /// Stable identifier recorded alongside results, e.g. `app` or `arena-v1`.
  String get id;

  List<ChatMessage> spymaster(GameState state, Team team);
  List<ChatMessage> operative(GameState state, Team team, Clue clue);

  /// Sent as the JSON-schema name to providers that do constrained decoding.
  String get clueSchemaName;
  String get guessSchemaName;

  /// Structured-output schemas. The wording and the shape it asks for are one
  /// contract, so a prompt set that narrows the rules (e.g. a smaller legal
  /// range for the clue number) narrows the schema with it.
  Map<String, dynamic> get clueSchema => Prompts.clueSchema;
  Map<String, dynamic> guessSchema(List<String> hiddenWords) =>
      Prompts.guessSchema(hiddenWords);

  /// Reads the clue number out of the model's JSON. Return null to REJECT the
  /// reply (the model is then shown [countRejection] and asked to repair it).
  ///
  /// The default is the app's forgiving reading — a missing or garbled number
  /// becomes 1 so a casual game keeps moving. A prompt set that promises a
  /// strict range must override this: enforced client-side, the rule is then
  /// identical whether or not a provider honours the schema.
  int? parseCount(Object? raw) => Prompts.lenientCount(raw);

  /// Why [raw] was rejected by [parseCount]. Model-facing.
  String countRejection(Object? raw) => 'The clue number "$raw" is not valid.';

  // Agent-level rejection reasons. These reach the model through the repair
  // turn, so they are part of the wording and live here, not in the agents.
  String get noJsonReason => 'Model did not return parseable JSON.';
  String get noGuessListReason => 'Response had no "guesses" list.';
  String get noValidGuessesReason => 'No valid board words among the guesses.';

  /// Whether a JSON answer found in the model's REASONING text may be played
  /// when the answer text has none. The app allows it: some local reasoning
  /// models put their whole reply there. A caller that must never mistake a
  /// clue the model merely floated while thinking for its decision turns it off.
  bool get answerMayComeFromReasoning => true;

  /// Why a reply that never arrived is being rejected (see [ModelFault]).
  String modelFaultReason(ModelFault fault) => switch (fault) {
        ModelFault.truncated =>
          'Your reply ran out of output tokens before giving an answer. '
              'Think more briefly, then answer.',
        ModelFault.refused => 'You declined to answer.',
        ModelFault.empty => 'Your reply was empty.',
      };

  /// An explicitly EMPTY guess list. Same text as [noValidGuessesReason] by
  /// default; a prompt set whose rules require a guess can say so plainly.
  String get emptyGuessesReason => noValidGuessesReason;

  /// The retry conversation after a rejected reply: the base prompt plus the
  /// model's own rejected reply and the reason, so the retry is a *repair*
  /// (the model sees exactly what it got wrong) rather than a blind re-sample.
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
}

/// The app's live prompts ([Prompts]). Free to change between releases.
class DefaultPromptSet extends PromptSet {
  const DefaultPromptSet();

  @override
  String get id => 'app';

  @override
  List<ChatMessage> spymaster(GameState state, Team team) =>
      Prompts.spymaster(state, team);

  @override
  List<ChatMessage> operative(GameState state, Team team, Clue clue) =>
      Prompts.operative(state, team, clue);

  @override
  String get clueSchemaName => 'codenames_clue';

  @override
  String get guessSchemaName => 'codenames_guesses';
}

class Prompts {
  /// Builds the spymaster conversation: it must produce one clue word + count.
  static List<ChatMessage> spymaster(GameState state, Team team) {
    final own = _hiddenWordsOf(state, CardKind.agentFor(team));
    final opponent = _hiddenWordsOf(state, CardKind.agentFor(team.other));
    final bystanders = _hiddenWordsOf(state, CardKind.bystander);
    final assassin = _hiddenWordsOf(state, CardKind.assassin);
    final behind = own.length > opponent.length; // more words still to find

    final system = '''
You are a world-class Spymaster in the word-association game Codenames, playing for
the ${team.label} team. You can see every card's hidden identity. Each turn you give your
Operatives ONE clue word and ONE number. Your goal is to make them reveal all of YOUR
agents before the opposing team reveals theirs — without ever steering them into the
ASSASSIN, which makes your team lose instantly.

=== LEGAL-CLUE RULES (a clue that breaks these is rejected and you must redo it) ===
1. The clue is EXACTLY ONE word: letters only. No spaces, no hyphens, no compound or
   made-up words, no digits, no punctuation, no proper nouns used as tricks.
2. The clue must relate to the MEANING of the words, never their spelling, sound,
   position on the table, rhyme, or number of letters.
3. The clue word may NOT be, contain, be contained by, or share a root with ANY word
   still on the board (yours or anyone's). E.g. with "STORY" on the board you may not
   say "story", "stories", or "storybook".
4. The NUMBER tells your team how many board words your clue points to. Conventions:
   - A positive number N (1..9): exactly N of YOUR words relate to the clue. Your team
     may then make up to N+1 guesses (one bonus guess for words missed earlier).
   - 0 ("zero"): the clue relates to NONE of your remaining words — a negative
     constraint ("avoid anything like this"). It grants UNLIMITED guesses, so only use
     it deliberately.
   - -1 means "unlimited": your team may keep guessing as long as they are right. Use it
     to cash in words left over from earlier clues. Powerful but risky.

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
${opponent.length}. You are ${behind ? 'BEHIND or tied — consider tempo' : 'AHEAD or even — favour safe clues'}.

Think it through carefully first: weigh several candidate clues, and for each
check it against the assassin and opponent words before settling. Do that
thinking in your own reasoning; then output ONLY a JSON object, no prose, where
"reasoning" is a CONCISE final justification (one or two sentences naming the
words you target and confirming it avoids the assassin/opponent — not your full
deliberation):
{"reasoning": "<concise final justification>", "word": "<the clue you settled on>", "count": <integer>}''';

    final user = '''
YOUR agents — make them guess ALL of these: ${_fmt(own)}
OPPONENT agents — never point here: ${_fmt(opponent)}
BYSTANDERS — a guess here ends your turn: ${_fmt(bystanders)}
ASSASSIN — pointing here loses the game instantly: ${_fmt(assassin)}

Give your single best, safe, high-coverage clue now as JSON.''';

    return [ChatMessage.system(system), ChatMessage.user(user)];
  }

  /// Builds the operative conversation: pick which hidden words to guess.
  static List<ChatMessage> operative(GameState state, Team team, Clue clue) {
    final hidden = state.hiddenWords;
    final maxGuesses = state.maxGuessesThisTurn;
    final ownLeft = state.remainingAgents(team);
    final oppLeft = state.remainingAgents(team.other);
    final numberText = _operativeNumberText(clue, maxGuesses);

    final system = '''
You are a world-class Field Operative in Codenames, playing for the ${team.label} team.
Your Spymaster — who can see the hidden colours — gave ONE clue word and ONE number that
together point at some of the remaining board words. You CANNOT see the colours; you must
deduce which words your Spymaster means and reveal them, in a safe order.

=== HOW GUESSING WORKS ===
- The number is a CEILING, not a quota. It is the MOST guesses that could be right — you may
  make up to that many (plus one bonus for words hinted at on earlier turns). You are NEVER
  required to use them all, and most turns you should not.
- $numberText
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
safest first, and include only words you genuinely want to guess (the list may be shorter
than the max — stopping early is often correct).''';

    final user = '''
Clue: "${clue.word}"   Number: ${_clueNumberLabel(clue)}
Remaining words on the board: ${_fmt(hidden)}

Which words do you guess, in safest-first order? Respond as JSON.''';

    return [ChatMessage.system(system), ChatMessage.user(user)];
  }

  /// The app's forgiving reading of a clue number: the "zero" clue (0) and
  /// the "unlimited"/"infinity" clue (the -1 sentinel) are kept rather than
  /// coerced to 1; anything below -1 is clamped to -1; unparseable input
  /// defaults to a safe 1.
  static int lenientCount(Object? v) {
    int clamp(int n) => n < -1 ? -1 : n;
    if (v is num) return clamp(v.toInt());
    if (v is String) {
      final s = v.trim().toLowerCase();
      if (s == 'unlimited' || s == 'infinity' || s == 'infinite' ||
          s == '∞' || s == 'inf') {
        return -1;
      }
      final parsed = int.tryParse(s);
      if (parsed != null) return clamp(parsed);
    }
    return 1;
  }

  /// Human-readable label for a clue's number, surfacing 0/unlimited.
  static String _clueNumberLabel(Clue clue) {
    if (clue.count < 0) return 'unlimited';
    if (clue.count == 0) return '0 (zero)';
    return '${clue.count}';
  }

  /// Operative-facing explanation of what the clue number permits this turn.
  static String _operativeNumberText(Clue clue, int maxGuesses) {
    if (clue.count < 0) {
      return 'The number is UNLIMITED: you may keep guessing as long as each guess is '
          'correct, but you should stop the instant you are unsure.';
    }
    if (clue.count == 0) {
      return 'The number is 0 ("zero"): the clue describes what your words are NOT, yet '
          'you may keep guessing words you are confident about from earlier clues — and '
          'must stop the moment you are unsure.';
    }
    return 'The number is ${clue.count}, so the clue points to ${clue.count} word(s); '
        'you may guess up to $maxGuesses including the bonus guess.';
  }

  /// JSON Schema for a spymaster clue.
  ///
  /// `reasoning` is listed FIRST so that, with constrained decoding (which emits
  /// fields in schema order), the model states its justification just before the
  /// word/count it commits to. The model's deep deliberation happens earlier in
  /// its native reasoning channel; this field is the concise recap. `count` is
  /// constrained to 0..9 so a model can never emit a nonsense number.
  static const Map<String, dynamic> clueSchema = {
    'type': 'object',
    'properties': {
      // The model does its full deliberation in its native reasoning channel
      // (captured separately for debug); this field is the CONCISE final
      // justification shown to the user — no dead ends or filler. Bounded so it
      // stays a summary, not a transcript.
      'reasoning': {'type': 'string', 'maxLength': 350},
      // Letters only: with grammar-constrained decoding (LM Studio et al.)
      // this makes a multi-word or hyphenated clue *unrepresentable*, which
      // small local models otherwise produce constantly — each one used to
      // cost a rules rejection. Providers that ignore the schema still get
      // the same rule via the prompt + GameEngine.validateClue.
      'word': {'type': 'string', 'pattern': r'^[A-Za-z]+$', 'maxLength': 30},
      'count': {
        'type': 'integer',
        'enum': [0, 1, 2, 3, 4, 5, 6, 7, 8, 9],
      },
    },
    'required': ['reasoning', 'word', 'count'],
    'additionalProperties': false,
  };

  /// JSON Schema for operative guesses. `reasoning` is generated first (see
  /// [clueSchema]); the guess words are constrained to the actual remaining
  /// board words ([hiddenWords]), so the model can only ever pick a real,
  /// unrevealed card.
  static Map<String, dynamic> guessSchema(List<String> hiddenWords) => {
        'type': 'object',
        'properties': {
          // Concise final justification (see clueSchema); full deliberation
          // lives in the model's native reasoning channel.
          'reasoning': {'type': 'string', 'maxLength': 350},
          'guesses': {
            'type': 'array',
            'items': {
              'type': 'string',
              'enum': hiddenWords,
            },
          },
        },
        'required': ['reasoning', 'guesses'],
        'additionalProperties': false,
      };

  static List<String> _hiddenWordsOf(GameState state, CardKind kind) => state
      .cards
      .where((c) => c.kind == kind && !c.revealed)
      .map((c) => c.word)
      .toList();

  static String _fmt(List<String> words) =>
      words.isEmpty ? '(none)' : words.join(', ');

  /// Extracts a JSON object from arbitrary model output. Handles code fences,
  /// `<think>…</think>` reasoning blocks, leading/trailing prose, and minor
  /// noise. Returns null on failure.
  ///
  /// When [preferLast] is true, returns the LAST balanced JSON object rather
  /// than the first — useful when scanning a model's chain-of-thought, where it
  /// may float several candidate answers before settling on the final one.
  static Map<String, dynamic>? extractJson(String raw, {bool preferLast = false}) {
    var text = stripThinkBlocks(raw).trim();
    // Strip a ```json ... ``` or ``` ... ``` fence if present.
    final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```', caseSensitive: false);
    final fenceMatch = fence.firstMatch(text);
    if (fenceMatch != null) {
      final fenced = _tryParse(fenceMatch.group(1)!.trim());
      if (fenced != null && !preferLast) return fenced;
    }

    // Fast path: the whole string is JSON.
    if (!preferLast) {
      final direct = _tryParse(text);
      if (direct != null) return direct;
    }

    // Scan for balanced {...} blocks; keep the first (or last) that parses.
    Map<String, dynamic>? found;
    var i = 0;
    while (i < text.length) {
      if (text[i] != '{') {
        i++;
        continue;
      }
      final end = _matchBrace(text, i);
      if (end < 0) break;
      final parsed = _tryParse(text.substring(i, end + 1));
      if (parsed != null) {
        if (!preferLast) return parsed;
        found = parsed;
      }
      i = end + 1;
    }
    return found;
  }

  /// Removes `<think>…</think>` / `<thinking>…</thinking>` blocks that some
  /// reasoning models inline into their answer text.
  static String stripThinkBlocks(String raw) => raw.replaceAll(
        RegExp(r'<think(?:ing)?>[\s\S]*?</think(?:ing)?>', caseSensitive: false),
        ' ',
      );

  /// Returns the index of the `}` that closes the `{` at [start], or -1 if the
  /// braces never balance (respecting strings and escapes).
  static int _matchBrace(String text, int start) {
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = start; i < text.length; i++) {
      final ch = text[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          inString = false;
        }
        continue;
      }
      if (ch == '"') {
        inString = true;
      } else if (ch == '{') {
        depth++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0) return i;
      }
    }
    return -1;
  }

  static Map<String, dynamic>? _tryParse(String s) {
    try {
      final decoded = jsonDecode(s);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }
}
