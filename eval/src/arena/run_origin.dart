// Where a run came from. Stamped into every game record of a run that was not
// the maintainer's own idea, so the label travels with the data: rebuilds,
// backups and copies all keep it.
//
// Records are PUBLIC. An origin may name a GitHub issue and its author, which
// are public already. It never holds an email address or any other private
// detail: for a run on a visitor's own keys it says only that.

class RunOrigin {
  /// Asked for in a GitHub issue; the maintainer ran it.
  static const request = 'request';

  /// Started by a visitor, on their own API keys. A "community run".
  static const ownKeys = 'own-keys';

  static final _login = RegExp(r'^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})$');

  final String kind;
  final int? issue;
  final String? by;
  const RunOrigin._(this.kind, {this.issue, this.by});

  /// `own-keys`, or `request:<issue number>:<GitHub login>`.
  /// Throws [FormatException] for anything else.
  static RunOrigin parse(String text) {
    if (text == ownKeys) return const RunOrigin._(ownKeys);
    final parts = text.split(':');
    if (parts.length == 3 && parts[0] == request) {
      final json = {'kind': request, 'issue': int.tryParse(parts[1]), 'by': parts[2]};
      final wrong = problem(json);
      if (wrong != null) throw FormatException(wrong);
      return RunOrigin._(request, issue: json['issue'] as int, by: parts[2]);
    }
    throw FormatException(
        'expected "$ownKeys" or "$request:<issue>:<GitHub login>", got "$text"');
  }

  Map<String, dynamic> toJson() =>
      {'kind': kind, 'issue': ?issue, 'by': ?by};

  /// Why [origin], from a record, is not acceptable; null when it is.
  static String? problem(Object? origin) {
    if (origin is! Map) return 'origin must be an object';
    switch (origin['kind']) {
      case ownKeys:
        return origin.length == 1 ? null : 'an own-keys origin holds nothing else';
      case request:
        final issue = origin['issue'], by = origin['by'];
        if (issue is! int || issue < 1) return 'a request origin needs an issue number';
        if (by is! String || !_login.hasMatch(by)) {
          return 'a request origin needs a GitHub login';
        }
        return origin.length == 3 ? null : 'a request origin holds nothing else';
    }
    return 'origin kind is unknown';
  }
}
