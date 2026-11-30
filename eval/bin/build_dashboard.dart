// Rebuilds the HTML dashboard (and optionally the Markdown report) from a
// saved results.json — no API calls, no game replay.
//
//   dart run eval/bin/build_dashboard.dart [--in PATH] [--out PATH] [--report]
//
// Flags:
//   --in PATH    results.json to read (default: eval/results/results.json)
//   --out PATH   dashboard.html to write (default: next to the input file)
//   --report     also regenerate report.md next to the output

import 'dart:convert';
import 'dart:io';

import '../src/dashboard.dart';
import '../src/metrics.dart';
import '../src/report.dart';

void main(List<String> args) {
  String inPath = 'eval/results/results.json';
  String? outPath;
  var alsoReport = false;
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--in':
        inPath = args[++i];
        break;
      case '--out':
        outPath = args[++i];
        break;
      case '--report':
        alsoReport = true;
        break;
      case '--help':
      case '-h':
        stdout.writeln('Usage: dart run eval/bin/build_dashboard.dart '
            '[--in results.json] [--out dashboard.html] [--report]');
        return;
      default:
        stderr.writeln('Unknown flag: ${args[i]} (see --help)');
        exit(2);
    }
  }

  final inFile = File(inPath);
  if (!inFile.existsSync()) {
    stderr.writeln('Results file not found: $inPath\n'
        'Run the eval first: dart run eval/bin/run_eval.dart');
    exit(1);
  }

  final results = jsonDecode(inFile.readAsStringSync());
  if (results is! Map<String, dynamic>) {
    stderr.writeln('$inPath does not contain a JSON object.');
    exit(1);
  }

  final dir = inFile.parent.path;
  final htmlPath = outPath ?? '$dir/dashboard.html';
  final enriched = enrichResults(results);
  File(htmlPath).writeAsStringSync(buildDashboardHtml(enriched));
  stdout.writeln('Wrote $htmlPath');

  if (alsoReport) {
    final reportPath = '${File(htmlPath).parent.path}/report.md';
    File(reportPath).writeAsStringSync(buildMarkdownReport(enriched));
    stdout.writeln('Wrote $reportPath');
  }
}
