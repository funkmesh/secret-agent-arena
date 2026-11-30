// Self-hosted teams: an open-weight model the operator serves themselves may
// be rated once its exact build is declared. Pinned here: what a manifest must
// contain, that the build is part of the team's identity, that a bare `local:`
// endpoint is still never rated, and that the site marks self-hosted teams.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../eval/src/arena/byok.dart';
import '../eval/src/arena/eval_sets.dart';
import '../eval/src/arena/harness.dart';
import '../eval/src/arena/providers.dart';
import '../eval/src/arena/record_validation.dart';
import '../eval/src/arena/server.dart';
import '../eval/src/arena/site_builder.dart';
import '../eval/src/arena/teams.dart';
import '../eval/src/eval_config.dart';
import '../eval/src/self_hosted_build.dart';

Map<String, dynamic> _manifest([Map<String, dynamic> over = const {}]) => {
      'model': 'some/model',
      'weightsSource': 'owner/repo/model-Q4_K_M.gguf',
      'weightsSha256': 'ab' * 32,
      'format': 'gguf',
      'quantization': 'Q4_K_M',
      'runtime': 'Test Server',
      'runtimeVersion': '1.2.3',
      'engine': 'llama.cpp 9.9',
      'contextLength': 32768,
      'sampling': {'temperature': 1.0, 'top_p': 0.95},
      'reasoning': 'on',
      'hardware': 'Test box',
      ...over,
    };

EvalConfig _selfHosted(String spec, [Map<String, dynamic> over = const {}]) =>
    withSelfHostedBuild(
        adHocLocalConfig(spec)!, SelfHostedBuild.fromJson(_manifest(over)));

void main() {
  group('build manifest', () {
    test('a complete manifest parses and round-trips', () {
      final b = SelfHostedBuild.fromJson(_manifest());
      expect(b.model, 'some/model');
      expect(b.contextLength, 32768);
      expect(SelfHostedBuild.fromJson(b.toJson()).identity(), b.identity());
    });

    test('every identity field is required', () {
      for (final key in SelfHostedBuild.fromJson(_manifest()).identity().keys) {
        final m = _manifest()..remove(key);
        expect(() => SelfHostedBuild.fromJson(m), throwsFormatException,
            reason: key);
      }
      expect(() => SelfHostedBuild.fromJson(_manifest()..remove('model')),
          throwsFormatException);
    });

    test('hardware and notes are optional', () {
      final b = SelfHostedBuild.fromJson(_manifest()..remove('hardware'));
      expect(b.hardware, isNull);
      expect(b.toJson().containsKey('hardware'), isFalse);
    });

    test('bad values and mistyped fields are refused', () {
      for (final over in <Map<String, dynamic>>[
        {'weightsSha256': 'ABCD'},
        {'weightsSha256': 'AB' * 32}, // upper case
        {'format': 'onnx'},
        {'contextLength': 0},
        {'contextLength': '32768'},
        {'sampling': <String, dynamic>{}},
        {'sampling': {'top_p': 0.9}}, // no temperature
        {'sampling': {'temperature': 'hot'}},
        {'sampling': {'temperature': 1, 'Top P': 0.9}},
        {'reasoning': 'maybe'},
        {'quantization': ''},
        {'runtime': 'x' * 201},
        {'engine': 'two\nlines'},
        {'quantisation': 'Q4_K_M'}, // unknown key
      ]) {
        expect(() => SelfHostedBuild.fromJson(_manifest(over)),
            throwsFormatException,
            reason: '$over');
      }
      expect(() => SelfHostedBuild.fromJson('nope'), throwsFormatException);
    });

    test('load reports a missing or malformed file', () {
      final dir = Directory.systemTemp.createTempSync('saa-build');
      addTearDown(() => dir.deleteSync(recursive: true));
      expect(() => SelfHostedBuild.load('${dir.path}/absent.json'),
          throwsFormatException);
      final bad = File('${dir.path}/bad.json')..writeAsStringSync('{');
      expect(() => SelfHostedBuild.load(bad.path), throwsFormatException);
      final good = File('${dir.path}/good.json')
        ..writeAsStringSync(jsonEncode(_manifest()));
      expect(SelfHostedBuild.load(good.path).quantization, 'Q4_K_M');
    });
  });

  group('weights digest', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('saa-weights'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('a file hashes to its plain SHA-256', () async {
      final f = File('${dir.path}/m.gguf')..writeAsStringSync('weights');
      expect(await weightsDigest(f.path),
          sha256.convert(utf8.encode('weights')).toString());
    });

    test('a directory hashes its sorted file listing, skipping hidden files',
        () async {
      File('${dir.path}/b.safetensors').writeAsStringSync('bbb');
      Directory('${dir.path}/sub').createSync();
      File('${dir.path}/sub/a.json').writeAsStringSync('aaa');
      String h(String s) => sha256.convert(utf8.encode(s)).toString();
      final expected = sha256
          .convert(utf8.encode(
              '${h('bbb')}  b.safetensors\n${h('aaa')}  sub/a.json\n'))
          .toString();
      expect(await weightsDigest(dir.path), expected);

      // Caches and Finder droppings must not change the digest…
      File('${dir.path}/.DS_Store').writeAsStringSync('x');
      Directory('${dir.path}/.cache').createSync();
      File('${dir.path}/.cache/blob').writeAsStringSync('y');
      expect(await weightsDigest(dir.path), expected);
      // …a trailing slash must not either…
      expect(await weightsDigest('${dir.path}/'), expected);
      // …but any change to a real file must.
      File('${dir.path}/sub/a.json').writeAsStringSync('aab');
      expect(await weightsDigest(dir.path), isNot(expected));
    });

    test('nothing to hash is an error', () {
      expect(weightsDigest(dir.path), throwsA(isA<FileSystemException>()));
      expect(weightsDigest('${dir.path}/absent'),
          throwsA(isA<FileSystemException>()));
    });
  });

  group('identity and ranking', () {
    test('a declared build is ranked; a bare local endpoint is not', () {
      expect(isRanked(adHocLocalConfig('local:some/model')!), isFalse);
      final c = _selfHosted('local:some/model@tok16000');
      expect(isRanked(c), isTrue);
      final d = describeConfig(c);
      expect(d['ranked'], isTrue);
      expect(d['selfHosted'], isTrue);
      expect((d['build'] as Map)['weightsSha256'], 'ab' * 32);
      expect((d['build'] as Map)['hardware'], 'Test box');
      expect(d['label'], 'some/model · Q4_K_M gguf');
      expect(describeConfig(adHocLocalConfig('local:some/model')!)
          .containsKey('selfHosted'), isFalse);
    });

    test('the effort is part of the label', () {
      expect(_selfHosted('local:some/model@low').label,
          'some/model · Q4_K_M gguf · low');
    });

    test('attaching a build never moves an existing local fingerprint', () {
      // Pinned literal: local: games published before self-hosted builds
      // existed must keep their team ids.
      final bare = adHocLocalConfig('local:some/model@tok16000')!;
      expect(configIdentity(bare).containsKey('build'), isFalse);
      expect(configFingerprint(bare), '3e243114a50b');
      expect(configFingerprint(bare),
          isNot(configFingerprint(_selfHosted('local:some/model@tok16000'))));
    });

    test('every identity field of the build changes the team', () {
      final base = configFingerprint(_selfHosted('local:some/model'));
      for (final over in <Map<String, dynamic>>[
        {'weightsSource': 'other/repo/file.gguf'},
        {'weightsSha256': 'cd' * 32},
        {'format': 'mlx'},
        {'quantization': 'Q8_0'},
        {'runtime': 'Other Server'},
        {'runtimeVersion': '1.2.4'},
        {'engine': 'llama.cpp 10.0'},
        {'contextLength': 16384},
        {'sampling': {'temperature': 0.6, 'top_p': 0.95}},
        {'sampling': {'temperature': 1.0, 'top_p': 0.95, 'top_k': 64}},
        {'reasoning': 'off'},
      ]) {
        expect(configFingerprint(_selfHosted('local:some/model', over)),
            isNot(base),
            reason: '$over');
      }
    });

    test('hardware, notes and sampling key order do not change the team', () {
      final base = configFingerprint(_selfHosted('local:some/model'));
      for (final over in <Map<String, dynamic>>[
        {'hardware': 'Another machine'},
        {'notes': 'second run'},
        {'sampling': {'top_p': 0.95, 'temperature': 1.0}},
      ]) {
        expect(configFingerprint(_selfHosted('local:some/model', over)), base,
            reason: '$over');
      }
    });

    test('a build only binds to the local config it was written for', () {
      final build = SelfHostedBuild.fromJson(_manifest());
      expect(
          () => withSelfHostedBuild(adHocLocalConfig('local:other/model')!, build),
          throwsArgumentError);
      expect(
          () => withSelfHostedBuild(registryConfig('openai:gpt-x')!, build),
          throwsArgumentError);
      expect(() => withSelfHostedBuild(configById('haiku-medium')!, build),
          throwsArgumentError);
    });
  });

  group('site', () {
    final sets = [for (final id in listEvalSetIds()) loadEvalSet(id)];
    final hosted = describeConfig(registryConfig('openai:gpt-x@high')!);
    final self = describeConfig(_selfHosted('local:some/model@tok16000'));
    final bare = describeConfig(adHocLocalConfig('local:some/model')!);
    Map<String, dynamic> game(String id, Map<String, dynamic> blue) => {
          'schema': 'saa.game.v1',
          'gameId': id,
          'runId': 'r',
          'evalSet': 'small-v1',
          'boardId': 'sa-001',
          'replay': 0,
          'harness': {'id': 'arena-v1', 'fingerprint': kHarnessV1.fingerprint()},
          'red': {
            'teamId': hosted['id'],
            'spymaster': hosted['id'],
            'operative': hosted['id']
          },
          'blue': {
            'teamId': blue['id'],
            'spymaster': blue['id'],
            'operative': blue['id']
          },
          'configs': {hosted['id'] as String: hosted, blue['id'] as String: blue},
          'board': {
            'words': List.generate(25, (i) => 'W$i'),
            'kinds': List.filled(25, 'bystander'),
          },
          'startingTeam': 'red',
          'outcome': 'win',
          'winner': 'blue',
          'endKind': 'agents',
          'endReason': '',
          'turns': 8,
          'startedAt': '2026-11-22T00:00:00.000Z',
          'events': const [],
        };
    Map<String, dynamic> index(List<Map<String, dynamic>> r) => buildSiteIndex(
          records: r,
          sets: sets,
          harness: kHarnessV1,
          now: DateTime.utc(2026, 11, 22),
        ).json;

    test('a self-hosted team is rated and badged', () {
      final idx = index([game('g', self)]);
      final board = (idx['leaderboards'] as Map)['small-v1'] as Map;
      expect(board['games'], 1);
      expect((board['teams'] as List).map((t) => (t as Map)['team']),
          containsAll([hosted['id'], self['id']]));
      expect(((idx['teams'] as Map)[self['id']] as Map)['selfHosted'], isTrue);
      expect(((idx['teams'] as Map)[hosted['id']] as Map)
          .containsKey('selfHosted'), isFalse);
      final listed = (idx['games'] as List).single as Map;
      expect(listed['selfHosted'], isTrue);
      expect(listed['unranked'], isFalse);
      expect(listed['inScope'], isTrue);
      expect((idx['totals'] as Map)['selfHosted'], 1);
      // The published config carries the whole build.
      expect((((idx['configs'] as Map)[self['id']] as Map)['build']
          as Map)['engine'], 'llama.cpp 9.9');
    });

    test('a bare local endpoint is still listed but never rated', () {
      final idx = index([game('g', bare)]);
      expect(((idx['leaderboards'] as Map)['small-v1'] as Map)['teams'], isEmpty);
      final listed = (idx['games'] as List).single as Map;
      expect(listed['unranked'], isTrue);
      expect(listed.containsKey('selfHosted'), isFalse);
      expect((idx['totals'] as Map)['selfHosted'], 0);
    });

    test('a community run can never publish a self-hosted team', () {
      final out = Directory.systemTemp.createTempSync('saa-community');
      addTearDown(() => out.deleteSync(recursive: true));
      final file = File('${out.path}/games/g.json')
        ..createSync(recursive: true);

      final other = describeConfig(registryConfig('deepseek:model-x')!);
      file.writeAsStringSync(jsonEncode(game('g', other)));
      requireIntactRecords(out); // registry teams only: publishable

      file.writeAsStringSync(jsonEncode(game('g', self)));
      expect(
          () => requireIntactRecords(out),
          throwsA(isA<StateError>().having((e) => e.message, 'message',
              contains('self-hosted'))));
    });

    test('a community run cannot ask for a local team, with or without a build',
        () {
      for (final spec in ['local:some/model', 'local:some/model@tok16000']) {
        expect(
            () => planByokRun(
                ByokRequest(
                  teams: [spec, 'deepseek:model-x'],
                  evalSet: 'small-v1',
                  boards: 1,
                  credentials: {'deepseek': 'k' * 32},
                ),
                const ByokPolicy(referenceTeam: null),
                boardsInSet: 10),
            throwsA(isA<ByokRejection>()),
            reason: spec);
      }
    });

    test('a record may not claim the badge without a valid build', () {
      expect(validateGameRecord(game('g', self)), isNull);
      for (final broken in <Object?>[
        null,
        'x',
        <String, dynamic>{},
        {...(self['build'] as Map), 'weightsSha256': 'nope'},
      ]) {
        final forged = {...self, 'build': broken};
        expect(validateGameRecord(game('g', forged)),
            contains('self-hosted config has a bad build'),
            reason: '$broken');
      }
    });
  });
}
