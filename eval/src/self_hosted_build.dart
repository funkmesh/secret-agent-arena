// The published identity of a model the arena operator serves themselves.
//
// A `local:` config names only a model id, and one id can behave very
// differently depending on what is actually loaded: the same Gemma 4 31B
// reasons as one build and answers in 67 tokens as another, and the harness
// sends no sampling settings, so the server's own defaults decide those. A
// self-hosted build pins all of that. It is written down in a manifest file,
// becomes part of the config's fingerprint, and is published with every game,
// so a reader can see exactly what played and someone with the same build can
// re-run it.
//
// A manifest is a DECLARATION by whoever ran the games: nothing here can prove
// the server really loaded these weights. That is the same trust the public
// store already rests on (only the operator's own runs are published — see
// record_validation.dart), which is why a declared build may be rated while a
// bare `local:` endpoint may not.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// Weight formats a manifest may name.
const Set<String> kBuildFormats = {'gguf', 'mlx', 'safetensors'};

final RegExp _sha256Hex = RegExp(r'^[0-9a-f]{64}$');
final RegExp _samplingKey = RegExp(r'^[a-z][a-z0-9_]{0,39}$');
const int _maxText = 200;

class SelfHostedBuild {
  /// The model id the server exposes — what a `local:<model>` spec names.
  final String model;

  /// Where the weights came from, e.g. `owner/repo/file.gguf` on Hugging Face.
  final String weightsSource;

  /// SHA-256 of the weights (see [weightsDigest]), lower-case hex.
  final String weightsSha256;

  /// One of [kBuildFormats].
  final String format;

  /// e.g. `Q4_K_M`, `4bit`.
  final String quantization;

  /// The serving program and its version, e.g. `LM Studio` / `0.4.2`.
  final String runtime;
  final String runtimeVersion;

  /// The inference engine inside the runtime, with its version, e.g.
  /// `llama.cpp 1.52.1`. Engines differ in what they honour (one ignored
  /// `presence_penalty` where another applied it), so it is part of identity.
  final String engine;

  /// Context length the model was loaded with.
  final int contextLength;

  /// Sampling settings in force on the server. The harness never sends any, so
  /// these are whatever the server applies. Must include `temperature`.
  final Map<String, num> sampling;

  /// Whether the model's reasoning is switched on: `on` or `off`.
  final String reasoning;

  /// Shown, but NOT part of identity: the same build on another machine is the
  /// same team.
  final String? hardware;
  final String? notes;

  const SelfHostedBuild({
    required this.model,
    required this.weightsSource,
    required this.weightsSha256,
    required this.format,
    required this.quantization,
    required this.runtime,
    required this.runtimeVersion,
    required this.engine,
    required this.contextLength,
    required this.sampling,
    required this.reasoning,
    this.hardware,
    this.notes,
  });

  /// What the build contributes to a config fingerprint. Keys are emitted in
  /// a fixed order, and sampling keys sorted, so the encoding is stable.
  Map<String, dynamic> identity() => {
        'weightsSource': weightsSource,
        'weightsSha256': weightsSha256,
        'format': format,
        'quantization': quantization,
        'runtime': runtime,
        'runtimeVersion': runtimeVersion,
        'engine': engine,
        'contextLength': contextLength,
        'sampling': {
          for (final k in sampling.keys.toList()..sort()) k: sampling[k],
        },
        'reasoning': reasoning,
      };

  /// The manifest as written to disk and published with each game.
  Map<String, dynamic> toJson() => {
        'model': model,
        ...identity(),
        if (hardware != null) 'hardware': hardware,
        if (notes != null) 'notes': notes,
      };

  /// Parses a manifest. Throws [FormatException] naming the first problem.
  /// Unknown keys are refused: a mistyped field must not silently drop out of
  /// the identity.
  factory SelfHostedBuild.fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('a build manifest must be a JSON object');
    }
    const known = {
      'model', 'weightsSource', 'weightsSha256', 'format', 'quantization',
      'runtime', 'runtimeVersion', 'engine', 'contextLength', 'sampling',
      'reasoning', 'hardware', 'notes', //
    };
    for (final k in json.keys) {
      if (!known.contains(k)) throw FormatException('unknown field "$k"');
    }
    String text(String key, {bool required = true}) {
      final v = json[key];
      if (v == null && !required) return '';
      if (v is! String || v.trim().isEmpty) {
        throw FormatException('"$key" must be a non-empty string');
      }
      if (v.length > _maxText || v.contains(RegExp(r'[\x00-\x1f]'))) {
        throw FormatException(
            '"$key" must be one line of at most $_maxText characters');
      }
      return v.trim();
    }

    final sha = text('weightsSha256');
    if (!_sha256Hex.hasMatch(sha)) {
      throw const FormatException(
          '"weightsSha256" must be 64 lower-case hex characters');
    }
    final format = text('format');
    if (!kBuildFormats.contains(format)) {
      throw FormatException(
          '"format" must be one of ${kBuildFormats.join(', ')}');
    }
    final context = json['contextLength'];
    if (context is! int || context < 1) {
      throw const FormatException(
          '"contextLength" must be a whole number of at least 1');
    }
    final rawSampling = json['sampling'];
    if (rawSampling is! Map<String, dynamic> ||
        rawSampling['temperature'] is! num) {
      throw const FormatException(
          '"sampling" must be an object with a numeric "temperature"');
    }
    final sampling = <String, num>{};
    for (final e in rawSampling.entries) {
      if (!_samplingKey.hasMatch(e.key) || e.value is! num) {
        throw FormatException(
            'sampling "${e.key}" must be a lower_snake_case name with a number');
      }
      sampling[e.key] = e.value as num;
    }
    final reasoning = text('reasoning');
    if (reasoning != 'on' && reasoning != 'off') {
      throw const FormatException('"reasoning" must be "on" or "off"');
    }
    final hardware = text('hardware', required: false);
    final notes = text('notes', required: false);
    return SelfHostedBuild(
      model: text('model'),
      weightsSource: text('weightsSource'),
      weightsSha256: sha,
      format: format,
      quantization: text('quantization'),
      runtime: text('runtime'),
      runtimeVersion: text('runtimeVersion'),
      engine: text('engine'),
      contextLength: context,
      sampling: sampling,
      reasoning: reasoning,
      hardware: hardware.isEmpty ? null : hardware,
      notes: notes.isEmpty ? null : notes,
    );
  }

  /// Reads and parses the manifest at [path].
  static SelfHostedBuild load(String path) {
    final file = File(path);
    if (!file.existsSync()) throw FormatException('no such file');
    final Object? json;
    try {
      json = jsonDecode(file.readAsStringSync());
    } on FormatException catch (e) {
      throw FormatException('not valid JSON (${e.message})');
    }
    return SelfHostedBuild.fromJson(json);
  }
}

/// SHA-256 of a model's weights, as lower-case hex.
///
/// * A FILE (a single GGUF): the SHA-256 of its bytes — the same value
///   `shasum -a 256 file` prints, and the one Hugging Face shows for the file.
/// * A DIRECTORY (an MLX build is several files): the SHA-256 of a listing
///   with one line per regular file, `<file sha256>  <relative path>\n`, sorted
///   by path. Hidden files and directories (names starting with `.`) are
///   skipped, so download caches and `.DS_Store` do not change the digest.
Future<String> weightsDigest(String path) async {
  Future<String> ofFile(File f) async =>
      (await sha256.bind(f.openRead()).first).toString();

  final type = FileSystemEntity.typeSync(path);
  if (type == FileSystemEntityType.file) return ofFile(File(path));
  if (type != FileSystemEntityType.directory) {
    throw FileSystemException('not a file or directory', path);
  }
  final root = Directory(path).absolute.path;
  final prefix = root.endsWith(Platform.pathSeparator)
      ? root
      : '$root${Platform.pathSeparator}';
  final files = <String, File>{};
  for (final e in Directory(root).listSync(recursive: true)) {
    if (e is! File) continue;
    final relative = e.path
        .substring(prefix.length)
        .replaceAll(Platform.pathSeparator, '/');
    if (relative.split('/').any((part) => part.startsWith('.'))) continue;
    files[relative] = e;
  }
  if (files.isEmpty) throw FileSystemException('no files to hash', path);
  final listing = StringBuffer();
  for (final relative in files.keys.toList()..sort()) {
    listing.write('${await ofFile(files[relative]!)}  $relative\n');
  }
  return sha256.convert(utf8.encode(listing.toString())).toString();
}
