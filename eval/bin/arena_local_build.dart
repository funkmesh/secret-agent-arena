// Writes the build manifest that turns a `local:` arena team into a rated,
// self-hosted one (see eval/src/self_hosted_build.dart).
//
//   dart run eval/bin/arena_local_build.dart \
//       --model google/gemma-4-31b \
//       --weights ~/.lmstudio/models/<publisher>/<repo>/<file>.gguf \
//       --source <publisher>/<repo>/<file>.gguf \
//       --format gguf --quantization Q4_K_M \
//       --runtime "LM Studio" --runtime-version <version> \
//       --engine "llama.cpp <version>" \
//       --context 32768 --sampling temperature=1,top_p=0.95,top_k=64 \
//       --reasoning on --hardware "Apple M4 Max, 64 GB" \
//       --out eval/local-builds/gemma-4-31b-q4km.json
//
// --weights is a file (GGUF) or a directory (an MLX build); it is hashed, which
// for a ~20 GB build takes a minute or two. Every other value is what you
// declare the server to be running: read them off the server, do not guess.
// --sampling is what the SERVER applies — the harness never sends any.
// --hardware and --notes are shown but are not part of the team's identity.
//
// Then: arena_run ... --teams local:<model>@tokN --local-build <the file>

import 'dart:convert';
import 'dart:io';

import '../src/self_hosted_build.dart';

const _required = [
  'model', 'weights', 'source', 'format', 'quantization', 'runtime',
  'runtime-version', 'engine', 'context', 'sampling', 'reasoning', 'out', //
];
const _optional = ['hardware', 'notes'];

Never _fail(String message) {
  stderr.writeln('arena_local_build: $message\n'
      'See the header of eval/bin/arena_local_build.dart for usage.');
  exit(2);
}

Future<void> main(List<String> args) async {
  final opts = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (!a.startsWith('--')) _fail('unexpected argument "$a".');
    final key = a.substring(2);
    if (!_required.contains(key) && !_optional.contains(key)) {
      _fail('unknown flag --$key.');
    }
    if (i + 1 >= args.length) _fail('--$key needs a value.');
    opts[key] = args[++i];
  }
  final missing = _required.where((k) => !opts.containsKey(k)).toList();
  if (missing.isNotEmpty) {
    _fail('missing ${missing.map((k) => '--$k').join(', ')}.');
  }

  final sampling = <String, num>{};
  for (final pair in opts['sampling']!.split(',')) {
    final eq = pair.indexOf('=');
    final value = eq < 0 ? null : num.tryParse(pair.substring(eq + 1).trim());
    if (value == null) {
      _fail('--sampling must look like temperature=1,top_p=0.95 '
          '(got "$pair").');
    }
    sampling[pair.substring(0, eq).trim()] = value;
  }
  final context = int.tryParse(opts['context']!);
  if (context == null) _fail('--context must be a whole number.');

  final String digest;
  try {
    digest = await weightsDigest(opts['weights']!);
  } on FileSystemException catch (e) {
    _fail('cannot hash --weights ${opts['weights']}: ${e.message}.');
  }

  final SelfHostedBuild build;
  try {
    build = SelfHostedBuild.fromJson(<String, dynamic>{
      'model': opts['model'],
      'weightsSource': opts['source'],
      'weightsSha256': digest,
      'format': opts['format'],
      'quantization': opts['quantization'],
      'runtime': opts['runtime'],
      'runtimeVersion': opts['runtime-version'],
      'engine': opts['engine'],
      'contextLength': context,
      'sampling': sampling,
      'reasoning': opts['reasoning'],
      if (opts['hardware'] != null) 'hardware': opts['hardware'],
      if (opts['notes'] != null) 'notes': opts['notes'],
    });
  } on FormatException catch (e) {
    _fail('${e.message}.');
  }

  final out = File(opts['out']!);
  out.parent.createSync(recursive: true);
  out.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(build.toJson())}\n');
  stdout.writeln('Wrote ${out.path}\n  weights sha256: $digest');
}
