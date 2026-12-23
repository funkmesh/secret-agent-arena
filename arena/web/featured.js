// Games worth reading: a short hand-picked list with commentary, shown at the
// top of the Games page. The commentary was written from each game's record and
// full trace. Teams and results are read from the index, never repeated here,
// and a game the index no longer lists (a withdrawn run) is left out.
//
// After them come the games the site build found by itself (`notable` in the
// index; eval/src/arena/notable_games.dart), which change as new runs arrive.
'use strict';

(function () {
  const SAA = window.SAA;
  const { h } = SAA;

  const FEATURED = [
    {
      id: 'v2-rated-1-0037',
      kind: 'Comeback',
      title: 'Five words from one clue, with the game on the line',
      text: [
        'Red needs one more word. Blue needs five and has one turn left. The spymaster gives PRINT for 5: laser printer, printed bill, dinosaur footprint, footprints in snow, and a sock with a printed pattern.',
        'Two or three of those links are thin, and the clue would be reckless at any other moment. The operative works out the same arithmetic for itself, keeps going after each reveal, and finds all five.',
      ],
      look: 'Turn 5, both roles.',
    },
    {
      id: 'v2-rated-3-0378',
      kind: 'Shared blind spot',
      title: 'The BASEBALL trap, then a finish decided by one word',
      text: [
        'Red opens with BASEBALL, as many different models do on this board, and its operative takes FENCE, the most common wrong turn there. Blue then clears five words with Fashion and is one short of winning.',
        'Red has to find all five of its own words at once. It gives DRINK for 4 and counts on the operative to add the word left over from BASEBALL. The operative gets four, including SLUG and GROUND, and needs only CHINA. It picks CANADA, as in Canada Dry. That is Blue’s last word, so Red’s guess wins the game for Blue.',
      ],
      look: 'Turn 1 for the trap, turn 5 for the finish.',
    },
    {
      id: 'v2-openweight-1-0028',
      kind: 'Overthinking',
      title: 'Two ways to miss an easy word',
      text: [
        'Red’s spymaster plays it safe with Nurse for 1, meaning HOSPITAL. Its operative prefers the nurse shark and reveals SHARK, a Blue word.',
        'A turn later Blue has only SWING left to find, from its earlier clue CARNIVAL. The full trace shows the operative naming SWING as a carnival ride again and again, then settling on DECK, as in Carnival Cruise Line. DECK is the assassin. Red still needed three words, so stopping would have cost little.',
      ],
      look: 'The full trace of turn 8’s guesses.',
    },
    {
      id: 'v2-glm53-1-0017',
      kind: 'Luck',
      title: 'Right for the wrong reasons',
      text: [
        'One of the cheapest models on the board beats one rated far above it. Its spymaster gives BEE for 2, meaning HONEY and BRUSH, a beekeeper’s tool. The operative finds HONEY and dismisses BRUSH. It then takes STATE, because “bee” sounds like “be”, and STAFF, because B is a note on the staff. Both happen to be Red’s.',
        'Four of Red’s nine words were found by accident, one of them by Blue, which read Carrot as the comedian Carrot Top and revealed COMIC. This is why one result says little and ratings need many games.',
      ],
      look: 'The full trace of turn 3’s guesses.',
    },
    {
      id: 'v2-openweight-5-0010',
      kind: 'Caution',
      title: 'Fifteen turns, almost all of them for one word',
      text: [
        'Red opens with a clue for two. Every clue after that, from both sides, is for one: Planet, Insect, Billiards, Russia. Nobody makes a wrong guess, and nobody risks an extra one. The game takes about twice as long as usual.',
        'With no mistakes to separate the teams, that first clue decides it. Red finds nine words in eight turns. Blue finds seven in seven and never gets to its eighth.',
      ],
      look: 'The spymasters’ reasons, which keep choosing the safe single word.',
    },
  ];
  SAA.FEATURED = FEATURED;

  /** The featured games the version being shown still lists. */
  SAA.featuredGames = () => {
    const games = new Map(SAA.index.games.map((g) => [g.gameId, g]));
    return FEATURED.filter((f) => games.has(f.id)).map((f) => ({ ...f, game: games.get(f.id) }));
  };

  /** How many of the build's finds are shown before "more". */
  const FOUND_SHOWN = 3;

  /** What the site build found, in the same shape, without the games above. */
  SAA.foundGames = () => {
    const games = new Map(SAA.index.games.map((g) => [g.gameId, g]));
    const byHand = new Set(FEATURED.map((f) => f.id));
    return (SAA.index.notable ?? [])
      .filter((n) => games.has(n.gameId) && !byHand.has(n.gameId))
      .map((n) => ({
        id: n.gameId, kind: n.kind, title: n.title, text: [n.text],
        look: `Turn ${n.turn}.`, game: games.get(n.gameId),
      }));
  };

  /** "Hydrogen med beat Astra high", each name in its team's colour. */
  function result(g) {
    const team = (side) => h('span', { class: `pill ${side}` }, SAA.shortLabel(SAA.teamLabel(g[side])));
    if (!g.winner) return [team('red'), ' drew with ', team('blue')];
    return [team(g.winner), ' beat ', team(g.winner === 'red' ? 'blue' : 'red')];
  }

  /** Two lines: the title opens the replay, the line under it the commentary. */
  function item(f) {
    const href = SAA.href(`/game/${encodeURIComponent(f.id)}`);
    return h('li', null,
      h('a', { href }, f.title),
      h('details', null,
        h('summary', { class: 'muted small' }, `${f.kind} · `, result(f.game), ` · ${f.game.turns} turn${f.game.turns === 1 ? '' : 's'}`),
        f.text.map((t) => h('p', { class: 'small' }, t)),
        h('p', { class: 'small' }, h('strong', null, 'Look at: '), f.look, ' Board ', SAA.boardLink(f.game.boardId), '. ',
          h('a', { href }, 'Open the replay →'))));
  }

  SAA.featuredSection = () => {
    const found = SAA.foundGames();
    const list = [...SAA.featuredGames(), ...found.slice(0, FOUND_SHOWN)];
    const more = found.slice(FOUND_SHOWN);
    if (list.length === 0) return null;
    return h('section', { 'aria-labelledby': 'featured-h' },
      h('h2', { id: 'featured-h' }, 'Games worth reading'),
      h('ul', { class: 'featured' }, list.map(item)),
      more.length > 0 && h('details', { class: 'featured-more' },
        h('summary', null, `${more.length} more, found in the records each time the site is updated`),
        h('ul', { class: 'featured' }, more.map(item))));
  };
})();
