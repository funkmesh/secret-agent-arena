// The names teams go by on the site.
//
// A record keeps the label its config had when the game was played, and those
// labels are neither consistent nor unique: the named Claude configs carry a
// hand-written one ("Opus 5.5 · high") where every other config is named by
// its model id, and none of them mentions the token limit, which can be all
// that tells two teams apart. Records never change, so the site names configs
// itself when it is built.

/// Each config in [configs] (config id -> description) with the label to show:
/// Claude models by model id, and the token limit added where two configs
/// would otherwise share a name.
Map<String, dynamic> withSiteLabels(Map<String, dynamic> configs) {
  final labels = {
    for (final e in configs.entries) e.key: siteLabel(e.value as Map) ?? e.key,
  };
  final byLabel = <String, List<String>>{};
  labels.forEach((id, label) => byLabel.putIfAbsent(label, () => []).add(id));
  for (final same in byLabel.entries.where((e) => e.value.length > 1)) {
    String limit(String id) => _tokens((configs[id] as Map)['maxTokens']);
    final distinct = {for (final id in same.value) limit(id)}.length == same.value.length;
    for (final id in same.value) {
      // Nothing readable tells them apart: the config id does.
      labels[id] = '${same.key} · ${distinct ? limit(id) : id}';
    }
  }
  return {
    for (final e in configs.entries)
      e.key: {...(e.value as Map).cast<String, dynamic>(), 'label': labels[e.key]},
  };
}

/// The label of one config on its own, or null if it has none.
String? siteLabel(Map config) {
  final label = config['label'] as String?;
  if (label == null || config['provider'] != 'anthropic' || config['model'] == null) {
    return label;
  }
  return [config['model'], ...label.split(' · ').skip(1)].join(' · ');
}

/// 64000 -> "64k tokens"
String _tokens(Object? limit) => limit is! int
    ? 'no token limit'
    : '${limit % 1000 == 0 ? '${limit ~/ 1000}k' : limit} tokens';
