// Harness v2's clue-word rule: a lookup in a table of each deck word's forms
// and compounds, and nothing else. What is not listed is allowed.

import 'dart:convert';
import 'dart:io';

import 'package:codenames_ai/ai/provider.dart';
import 'package:codenames_ai/game/word_lists.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/clue_audit.dart';
import '../eval/src/arena/clue_families.dart';
import '../eval/src/arena/clue_rule_v2.dart';

class _Scripted implements LlmProvider {
  final String? Function(String user) reply;
  _Scripted(this.reply);
  @override
  String get displayName => 'reviewer';
  @override
  Future<LlmResponse> complete(List<ChatMessage> messages,
      {double? temperature,
      int? maxTokens,
      Map<String, dynamic>? jsonSchema,
      String schemaName = 'response'}) async {
    final r = reply(messages.last.content);
    if (r == null) throw LlmException('down');
    return LlmResponse(content: r);
  }
}

void main() {
  String? check(String clue, String card) => ClueRuleV2.blockedBy(clue, [card]);

  group('the table', () {
    test('covers exactly the deck, in lower-case words', () {
      expect(kClueFamilies.keys.toSet(), kDefaultWords.toSet());
      for (final e in kClueFamilies.entries) {
        expect(RegExp(r'^[a-z]+( [a-z]+)*$').hasMatch(e.value), isTrue, reason: e.key);
        expect(e.value.split(' '), isNot(contains(e.key.toLowerCase())));
      }
    });

    test('knows every word on every v2 board', () {
      // A board word outside the table would be matched only against itself.
      final sets = Directory('eval/sets')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('-v2.json'));
      expect(sets, isNotEmpty);
      for (final f in sets) {
        final boards = (jsonDecode(f.readAsStringSync()) as Map)['boards'] as List;
        for (final b in boards) {
          for (final w in (b as Map)['words'] as List) {
            expect(kClueFamilies.containsKey(w), isTrue, reason: '$w in ${f.path}');
          }
        }
      }
    });

    test('its version is the hash of its contents', () {
      final text = [
        for (final e in kClueFamilies.entries) '${e.key}:${e.value}',
      ].join('\n');
      expect(kClueFamiliesVersion,
          sha256.convert(utf8.encode(text)).toString().substring(0, 16));
    });
  });

  group('what is refused', () {
    test('the board word itself, in any case', () {
      expect(check('apple', 'APPLE'), 'APPLE');
      expect(check('Apple', 'APPLE'), 'APPLE');
    });

    test('a form of a board word, regular or not', () {
      for (final (clue, card) in const [
        ('BUGS', 'BUG'), ('BUGGED', 'BUG'), ('ROSES', 'ROSE'),
        ('DANCING', 'DANCE'), ('MINED', 'MINE'), ('FLIES', 'FLY'),
        ('MICE', 'MOUSE'), ('FEET', 'FOOT'), ('TEETH', 'TOOTH'),
        ('KNIVES', 'KNIFE'), ('STARRING', 'STAR'), ('ICY', 'ICE'),
        ('LOCHS', 'LOCH'), ('CZECHS', 'CZECH'), ('BEACHES', 'BEACH'),
        ('THEATRE', 'THEATER'), ('VETERINARIAN', 'VET'), ('GREEK', 'GREECE'),
        ('LABORATORY', 'LAB'), ('DATES', 'DATE'), ('TEETHING', 'TOOTH'),
        ('FIGHT', 'FIGHTER'), ('TEACH', 'TEACHER'), ('AFRICAN', 'AFRICA'),
      ]) {
        expect(check(clue, card), card, reason: '$clue for $card');
      }
    });

    test('a compound made with a board word', () {
      for (final (clue, card) in const [
        ('SNOWSHOE', 'SHOE'), ('CARPOOL', 'CAR'), ('WILDCAT', 'CAT'),
        ('COASTLINE', 'LINE'), ('SNOWSHOES', 'SHOE'), ('BATMAN', 'BAT'),
      ]) {
        expect(check(clue, card), card, reason: '$clue for $card');
      }
    });

    test('a part of a compound board word, and a compound sharing a part', () {
      for (final clue in const ['HORSE', 'SHOE', 'SNOWSHOE', 'UNHORSED', 'HORSES']) {
        expect(check(clue, 'HORSESHOE'), 'HORSESHOE', reason: clue);
      }
      expect(check('SNOW', 'SNOWMAN'), 'SNOWMAN');
      expect(check('FIREMAN', 'SNOWMAN'), 'SNOWMAN');
    });
  });

  group('what is allowed', () {
    test('a name, and a common word with a meaning of its own', () {
      for (final (clue, card) in const [
        ('PLYMOUTH', 'MOUTH'), ('SPRINGFIELD', 'FIELD'), ('NEWPORT', 'PORT'),
        ('PORTLAND', 'PORT'), ('GREENLAND', 'GREEN'), ('NEWMAN', 'SNOWMAN'),
        ('UPDATE', 'DATE'), ('STATEMENT', 'STATE'), ('STOCKING', 'STOCK'),
        ('CHICKEN', 'CHICK'), ('NOTABLE', 'NOTE'), ('FORECAST', 'CAST'),
        ('PODCAST', 'CAST'), ('ONLINE', 'LINE'), ('SUITABLE', 'SUIT'),
        ('HORSEPOWER', 'HORSESHOE'), ('PASSPORT', 'PORT'),
      ]) {
        expect(check(clue, card), isNull, reason: '$clue for $card');
      }
      // The words beside them that are the card thing are still refused.
      for (final (clue, card) in const [
        ('WATERY', 'WATER'), ('SNOWBALL', 'SNOW'), ('AIRPORT', 'PORT'),
        ('AMERICAN', 'AMERICA'), ('STATED', 'STATE'), ('BATTLEFIELD', 'FIELD'),
      ]) {
        expect(check(clue, card), card, reason: '$clue for $card');
      }
    });

    test('a word that only shares letters with a board word', () {
      // Every one of these was refused by the spelling test v1 uses.
      for (final (clue, card) in const [
        ('FELINE', 'LINE'), ('COMBAT', 'BAT'), ('PLANET', 'PLANE'),
        ('CARPET', 'CAR'), ('CATER', 'CAT'), ('CAPER', 'CAP'),
        ('BATTER', 'BAT'), ('DISCOVER', 'COVER'), ('PORTER', 'PORT'),
        ('PANTING', 'PANTS'), ('WHIPPET', 'WHIP'), ('TELEPORT', 'PORT'),
        ('STARING', 'STAR'), ('PINES', 'PIN'), ('HAMMER', 'HAM'),
        ('COP', 'HELICOPTER'), ('ARCH', 'MARCH'), ('PARTY', 'PART'),
        ('MANDATE', 'SNOWMAN'), ('STARBOARD', 'STAR'), ('RECOVER', 'COVER'),
        ('BORE', 'BEAR'), ('WOUND', 'WIND'), ('IRONY', 'IRON'),
      ]) {
        expect(check(clue, card), isNull, reason: '$clue for $card');
      }
    });

    test('anything, beside a board word the table does not know', () {
      expect(check('STORIES', 'STORY'), isNull);
      expect(check('STORY', 'STORY'), 'STORY');
    });

    test('names the first hidden word that rules the clue out', () {
      expect(ClueRuleV2.blockedBy('snowshoe', ['PLANE', 'SNOW', 'SHOE']), 'SNOW');
      expect(ClueRuleV2.blockedBy('planet', ['PLANE', 'SNOW', 'SHOE']), isNull);
    });
  });

  group('replay', () {
    final record = <String, dynamic>{
      'gameId': 'g1',
      'outcome': 'win',
      'board': {
        'words': ['PLANE', 'SHOE', 'BUG', 'CAR'],
      },
      'events': [
        {
          'role': 'spymaster',
          'clueChecks': [
            {'word': 'SNOWSHOE', 'blockedBy': 'SHOE'},
            {'word': 'PLANET'},
          ],
        },
        {
          'role': 'operative',
          'guesses': [
            {'word': 'SHOE'},
          ],
        },
        {
          'role': 'spymaster',
          'clueChecks': [
            {'word': 'SNOWSHOE'},
          ],
        },
      ],
    };

    test('a record yields each check with the words hidden at the time', () {
      final checks = checksOf(record);
      expect([for (final c in checks) c.word], ['SNOWSHOE', 'PLANET', 'SNOWSHOE']);
      expect(checks.first.hidden, ['PLANE', 'SHOE', 'BUG', 'CAR']);
      expect(checks.last.hidden, ['PLANE', 'BUG', 'CAR']);
      // SHOE was revealed, so SNOWSHOE became legal — and still is.
      expect([for (final c in checks) c.mismatch], everyElement(isNull));
      expect(checks.where((c) => c.refusedAsRelated).length, 1);
    });

    test('a verdict the table no longer gives is reported', () {
      const was = LedgerEntry(
          gameId: 'g9', word: 'PLANET', blockedBy: 'PLANE', hidden: ['PLANE']);
      expect(was.mismatch, contains('"PLANET" was refused for PLANE, is now allowed'));
      const now = LedgerEntry(
          gameId: 'g9', word: 'BUGS', blockedBy: null, hidden: ['BUG']);
      expect(now.mismatch, contains('was allowed, is now refused for BUG'));
    });

    test('a ledger line round-trips', () {
      final e = checksOf(record).first;
      final back = parseLedger('${jsonEncode(e.toJson())}\n\n').single;
      expect(back.toJson(), e.toJson());
    });

    test('a voided game binds nothing', () {
      expect(isRated(record), isTrue);
      expect(isRated({...record, 'outcome': 'voided'}), isFalse);
    });

    // The condition under which the table may change after the freeze: every
    // clue word checked in a rated game keeps the verdict it was given.
    test('every check in the ledger of rated games still gets its verdict', () {
      final ledger = parseLedger(
          File('eval/sets/clue-checks-v2.jsonl').readAsStringSync());
      expect([for (final e in ledger) e.mismatch].whereType<String>(), isEmpty);
    });
  });

  group('review of refusals', () {
    const refused = [
      LedgerEntry(gameId: 'g1', word: 'SNOWSHOE', blockedBy: 'SHOE', hidden: ['SHOE']),
      LedgerEntry(gameId: 'g1', word: 'CARPET', blockedBy: 'CAR', hidden: ['CAR']),
      LedgerEntry(gameId: 'g2', word: 'CARPET', blockedBy: 'CAR', hidden: ['CAR']),
      LedgerEntry(gameId: 'g2', word: 'CAR', blockedBy: 'CAR', hidden: ['CAR']),
      LedgerEntry(gameId: 'g2', word: 'ZEBRA', blockedBy: null, hidden: ['CAR']),
    ];

    test('flags only what the reviewer does not confirm, each pair once', () async {
      final asked = <String>[];
      final flags = await reviewRefusals(_Scripted((user) {
        asked.add(user);
        return user.contains('CARPET')
            ? '{"related": false, "why": "carpet is not made from car"}'
            : '{"related": true, "why": "snow + shoe"}';
      }), refused);
      expect(asked.length, 2); // not the same word, not the allowed clue
      expect(flags.single.entry.word, 'CARPET');
      expect(flags.single.why, contains('not made from car'));
    });

    test('a reviewer that fails or says nothing usable flags the refusal', () async {
      final silent = await reviewRefusals(_Scripted((_) => 'hmm'), refused);
      expect([for (final f in silent) f.why],
          everyElement(contains('no usable answer')));
      expect(silent.length, 2);
      final down = await reviewRefusals(_Scripted((_) => null), refused);
      expect(down.length, 2);
      expect(down.first.why, contains('reviewer call failed'));
    });
  });
}
