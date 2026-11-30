// Arena versions: which harness is played on which eval sets.
//
// A rating is scoped to one harness AND one eval set. A version ties the two
// together so the pairing is never chosen by hand: naming a set picks its
// harness, and the site shows each version on its own tab. Changing how games
// are played, or which boards they are played on, means adding a version here
// — the earlier ones stay exactly as they were.

import 'harness.dart';

class ArenaVersion {
  /// Short id, used in URLs: `v1`.
  final String id;
  final String title;

  /// One sentence for the site: what is distinctive about this version.
  final String summary;
  final Harness harness;

  /// Eval sets rated under [harness], smallest first.
  final List<String> setIds;

  const ArenaVersion({
    required this.id,
    required this.title,
    required this.summary,
    required this.harness,
    required this.setIds,
  });
}

/// Newest first: that is the order the site's tabs are shown in.
const List<ArenaVersion> kArenaVersions = [
  ArenaVersion(
    id: 'v2',
    title: 'v2',
    summary: 'One card at a time: the operative sees each reveal before '
        'deciding whether to go on. Both roles see every earlier clue and '
        'reveal, and boards are screened so neither colour starts ahead.',
    harness: kHarnessV2,
    setIds: ['small-v2'],
  ),
  ArenaVersion(
    id: 'v1',
    title: 'v1',
    summary: 'The original arena: the operative commits its whole list of '
        'guesses in one move.',
    harness: kHarnessV1,
    setIds: ['small-v1', 'medium-v1', 'large-v1'],
  ),
];

/// The version an eval set belongs to, or null for an unknown set.
ArenaVersion? versionForSet(String setId) {
  for (final v in kArenaVersions) {
    if (v.setIds.contains(setId)) return v;
  }
  return null;
}

ArenaVersion? versionById(String id) {
  for (final v in kArenaVersions) {
    if (v.id == id) return v;
  }
  return null;
}
