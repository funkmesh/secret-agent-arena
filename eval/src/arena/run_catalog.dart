// What a visitor may ask the arena to play, and at what list price: published
// in the site's index so the "Request a run" page can price a run before
// anyone asks for it.
//
// Only providers a real game has been played through are offered. The page adds
// OpenRouter's live model list to these; the arena's own prices win where both
// know a model, so an estimate agrees with the leaderboard's "$ / game".

import 'byok.dart';
import 'prices.dart';
import 'providers.dart';
import 'versions.dart';

/// Opponents a new team is measured against unless the requester picks others.
/// The first is the board's yardstick: the cheapest stable team, and the one
/// most teams have already met. It is noisy on its own (issue #55), so a
/// stronger team that is still cheap goes with it.
const List<String> kSuggestedOpponents = [
  kDefaultReferenceTeam,
  'openai:gpt-6.2-astra@medium',
];

Map<String, dynamic> buildRunCatalog() {
  final version = kArenaVersions.first;
  return {
    // New games are always asked for on the newest version.
    'version': version.id,
    'evalSet': version.setIds.first,
    'suggestedOpponents': kSuggestedOpponents,
    'pricesAsOf': kPricesAsOf,
    'providers': [
      for (final p in kProviders)
        if (p.verified)
          {
            'id': p.id,
            'name': p.name,
            'efforts': p.effortParam == null ? const [] : p.effortValues,
          },
    ],
    'models': [
      for (final (provider, model, price) in listedPrices())
        if (providerById(provider)?.verified ?? false)
          {
            'provider': provider,
            'model': model,
            'input': price.inputPerMTok,
            'output': price.outputPerMTok,
            if (!price.verified) 'unverifiedPrice': true,
          },
    ],
  };
}
