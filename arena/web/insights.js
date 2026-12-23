// Overall insights: what every rated game says, across all runs.
'use strict';

(function () {
  const { h, boardLink, linkIds } = window.SAA;
  const num = (v, d = 2) => (v == null ? '—' : Number(v).toFixed(d));
  const pct = (v) => (v == null ? '—' : `${Math.round(v * 100)}%`);
  const signed = (v) => `${v >= 0 ? '+' : '−'}${Math.abs(Math.round(v))}`;

  const table = (head, rows) =>
    h('div', { class: 'table-wrap' },
      h('table', null,
        h('thead', null, h('tr', null, head.map(([t, n]) => h('th', { class: n ? 'num' : null }, t)))),
        h('tbody', null, rows)));

  const KINDS = {
    strengths: 'What each model is good at',
    clues: 'Giving clues',
    guessing: 'Guessing',
    game: 'How games are won',
    teamwork: 'Same model vs a different partner',
    boards: 'Boards',
    caution: 'How much to trust this',
  };

  // Clue-giving and guessing rated apart. Shown only for models whose split
  // rests on mixed-team games; for the rest it would be an assumption.
  const rolesSection = (roles) => {
    if (!roles) return null;
    const rows = roles.configs.filter((c) => c.separated);
    const span = (v, lo, hi) => [signed(v), h('span', { class: 'muted small' }, ` (${signed(lo)} to ${signed(hi)})`)];
    return [
      h('h2', null, 'Clue-giving and guessing, rated apart'),
      h('p', { class: 'muted small' },
        'A team rating cannot say whether a model wins by its clues or by its guesses. ',
        h('strong', null, 'Mixed teams'), ' (one model’s clues, another’s guesses) can: they show how models differ as clue-givers and how they differ as guessers. ',
        'Read each column on its own. Points are Elo-scaled and relative to the average of the models listed in the same group; a model’s two columns are not comparable with each other. ',
        `A model needs ${roles.minMixedGames} mixed-team games to be listed.`),
      rows.length === 0
        ? h('p', { class: 'muted' }, `No model has played ${roles.minMixedGames} mixed-team games yet, so nothing can be separated.`)
        : table(
            [['Model'], ['Clue-giving', 1], ['Guessing', 1], ['Mixed-team games', 1]],
            [...rows].sort((a, b) => a.group - b.group || b.clue - a.clue).map((c) => h('tr', null,
              h('td', { class: 'team' }, c.label,
                new Set(rows.map((r) => r.group)).size > 1 && h('span', { class: 'badge' }, `group ${c.group + 1}`)),
              h('td', { class: 'num' }, span(c.clue, c.clueLow, c.clueHigh)),
              h('td', { class: 'num' }, span(c.guess, c.guessLow, c.guessHigh)),
              h('td', { class: 'num' }, c.mixedGames)))),
    ];
  };

  // What the declared targets and the reveals themselves show. Only records
  // that carry each clue's targets (v2 onward) feed these, so on an older
  // version every list is empty and nothing is drawn.
  const frac = (a, b) => (b ? `${a} of ${b}` : '—');
  const per100 = (a, b) => (b ? (100 * a / b).toFixed(1) : '—');
  const traceSections = (o) => {
    const reading = (o.reading || []).filter((m) => m.turns >= 40);
    const openings = (o.openings || []).filter((b) => b.clues.length > 0);
    const thinking = o.thinkingLength || [];
    return [
      reading.length > 0 && [
        h('h2', null, 'Reading the clue'),
        h('p', { class: 'muted small' },
          'Each spymaster declares the words its clue is meant for, so every wrong reveal can be sorted. A ',
          h('strong', null, 'misread'), ' is a wrong reveal made while a meant word was still hidden; an ',
          h('strong', null, 'over-reach'), ' is one made after all of them were found. Both are per 100 guessing turns. ',
          '“Catch-ups taken” counts turns where the clue was delivered in full and a word from an earlier clue was still hidden: how often the operative used its extra reveal on such a word. ',
          '“Other extra reveals” are the ones aimed anywhere else. ',
          '“Last turn” is the model as spymaster with the opponent one agent from winning and 2 or 3 of its own left: how often it asked for all of them. ',
          'Models with at least 40 guessing turns.'),
        table(
          [['Model'], ['Guessing turns', 1], ['Misreads / 100', 1], ['Over-reaches / 100', 1], ['Assassin: misread', 1], ['Assassin: over-reach', 1],
           ['Catch-ups taken', 1], ['Other extra reveals right', 1], ['Last turn: asked for all', 1]],
          reading.map((m) => h('tr', null,
            h('td', { class: 'team' }, m.label),
            h('td', { class: 'num' }, m.turns),
            h('td', { class: 'num' }, per100(m.misreads, m.turns)),
            h('td', { class: 'num' }, per100(m.overreaches, m.turns)),
            h('td', { class: 'num' }, m.assassinMisreads),
            h('td', { class: 'num' }, m.assassinOverreaches),
            h('td', { class: 'num' }, frac(m.catchUps, m.catchUpChances)),
            h('td', { class: 'num' }, frac(m.gamblesRight, m.gambles)),
            h('td', { class: 'num' }, frac(m.askedAll, m.lastChance))))),
      ],
      (o.gameState || []).length > 0 && [
        h('h2', null, 'Behind, level, ahead'),
        h('p', { class: 'muted small' },
          'Clues from the third turn on, by how many agents the team giving the clue was behind or ahead when it gave it. ',
          '“Wrong card” is the share of those turns in which the operative revealed a card that was not its team’s.'),
        table(
          [['Team giving the clue is'], ['Clues', 1], ['Asks for', 1], ['Agents found', 1], ['Turn hit a wrong card', 1]],
          o.gameState.map((s) => h('tr', null,
            h('td', null, s.state),
            h('td', { class: 'num' }, s.clues),
            h('td', { class: 'num' }, num(s.asked)),
            h('td', { class: 'num' }, num(s.found)),
            h('td', { class: 'num' }, pct(s.wrongTurnRate))))),
      ],
      openings.length > 0 && [
        h('h2', null, 'Opening clues'),
        h('p', { class: 'muted small' },
          'Every game on a board starts from the same position, so the first clue is a like-for-like comparison across models. ',
          'The three most common openings on each board: how many times each was given, by how many different models, and how often the operative found every word it was meant for. ',
          'When many operatives take the same wrong word, the clue is at fault rather than the guesser.'),
        table(
          [['Board'], ['Opening clue'], ['Given', 1], ['Models', 1], ['Delivered in full', 1], ['Taken instead']],
          openings.flatMap((b) => b.clues.map((c, i) => h('tr', null,
            h('td', { class: 'mono' }, i === 0 && boardLink(b.board)),
            h('td', { class: 'mono' }, c.word),
            h('td', { class: 'num' }, `${c.clues} of ${b.openings}`),
            h('td', { class: 'num' }, c.models),
            h('td', { class: 'num' }, pct(c.deliveredInFull / c.clues)),
            h('td', { class: 'mono' }, c.takenInstead.map((w) => `${w.word} ×${w.times}`).join(', ') || h('span', { class: 'muted' }, '—')))))),
      ],
      thinking.length > 0 && [
        h('h2', null, 'Thinking before a reveal'),
        h('p', { class: 'muted small' },
          'Each model’s second and later reveals of a turn, split into thirds by how many tokens it wrote (reasoning included) before the reveal. ',
          'A long think marks a reveal the model is unsure of; it makes the reveal anyway. First reveals are left out: they are almost never wrong.'),
        table(
          [['Model'], ['Reveals', 1], ['Wrong when it thought least', 1], ['Wrong when it thought most', 1]],
          thinking.map((t) => h('tr', null,
            h('td', { class: 'team' }, t.label),
            h('td', { class: 'num' }, t.guesses),
            h('td', { class: 'num', title: `Up to ${t.shortTokens} output tokens` }, pct(t.shortWrong)),
            h('td', { class: 'num', title: `Over ${t.longTokens} output tokens` }, pct(t.longWrong))))),
      ],
    ];
  };

  // Clue quality on the position bank: one table per comparable group of
  // runs (same bank, same positions, same guessing panel).
  const positionsSection = (runs) => {
    if (!runs || runs.length === 0) return null;
    const groups = new Map();
    for (const r of runs) {
      // The newest run of a config stands for it.
      const g = groups.get(r.group) || groups.set(r.group, new Map()).get(r.group);
      if (!g.has(r.config.id)) g.set(r.config.id, r);
    }
    return [
      h('h2', null, 'Clue quality on fixed positions'),
      h('p', { class: 'muted small' },
        'Every model here was asked for a clue from the same frozen mid-game positions, and the same panel of models guessed each clue. ',
        'Only the clue-giver differs between rows, so this isolates clue quality in a way whole games cannot. It says nothing about guessing or about winning games. ',
        'A clue is scored on the guesses made under it — as many reveals as its number. “Net” is own agents found minus opponent agents handed over. ',
        'The panel may then take the one extra guess the rules allow, for a word an earlier clue pointed at; that is shown apart and counts for nothing else.'),
      [...groups.values()].map((g) => {
        const rows = [...g.values()].sort((a, b) => (b.summary.netPerClue ?? -9) - (a.summary.netPerClue ?? -9));
        const first = rows[0];
        return [
          h('p', { class: 'muted small' },
            `Bank ${first.bank.id}: ${first.bank.positions}${first.bank.positions < first.bank.of ? ` of ${first.bank.of}` : ''} positions. `,
            `Guessing panel: ${first.panel.map((p) => p.label).join(' and ')}.`),
          table(
            [['Clue-giver'], ['Asks for', 1], ['Found per clue', 1], ['Net per clue', 1], ['Delivered in full', 1],
             ['Targets found', 1], ['Bad turns', 1], ['Assassin', 1], ['No legal clue', 1], ['Panel took the extra guess', 1]],
            rows.map((r) => h('tr', null,
              h('td', { class: 'team' }, r.config.label),
              h('td', { class: 'num' }, num(r.summary.askedPerClue)),
              h('td', { class: 'num' }, num(r.summary.foundPerClue)),
              h('td', { class: 'num' }, num(r.summary.netPerClue)),
              h('td', { class: 'num' }, pct(r.summary.deliveredInFull)),
              h('td', { class: 'num' }, pct(r.summary.targetsFound)),
              h('td', { class: 'num', title: 'Guessing turns that revealed an opponent agent or the assassin' }, pct(r.summary.badTurnRate)),
              h('td', { class: 'num' }, pct(r.summary.assassinRate)),
              h('td', { class: 'num' }, r.summary.noClue),
              h('td', { class: 'num', title: 'Not part of the clue’s score' }, pct(r.summary.extraGuessRate))))),
        ];
      }),
    ];
  };

  // One model at two settings, as one table. Whether a gap is settled is a
  // property of the two intervals, so it is said once above the table.
  const thinkingSection = (effort) => {
    const rows = (effort || []).filter((e) => e.higher && e.lower);
    if (rows.length === 0) return null;
    const settled = rows.filter((e) => e.settled).length;
    const setting = (s) => [
      h('td', { class: 'team' }, s.label),
      h('td', { class: 'num', title: `95% interval ${Math.round(s.ciLow)} to ${Math.round(s.ciHigh)}` }, Math.round(s.elo)),
      h('td', { class: 'num' }, s.games, s.games < 20 && h('span', { class: 'badge warn' }, 'early')),
    ];
    return [
      h('h2', null, 'What more thinking buys'),
      h('p', { class: 'muted small' },
        'The same model at two settings, the higher-rated one first. “Output tokens” is how many times more the higher-rated setting writes per game, reasoning included. ',
        'A gap is settled only when the two settings’ 95% intervals do not overlap: ',
        h('strong', null, settled === 0 ? `none of these ${rows.length} are` : settled === rows.length ? `all ${rows.length} are` : `${settled} of these ${rows.length} are`),
        settled < rows.length ? ', so more games could shrink or reverse the others.' : '.'),
      h('div', { class: 'table-wrap' },
        h('table', null,
          h('thead', null, h('tr', null,
            [['Higher-rated setting'], ['Elo', 1], ['Games', 1], ['Lower-rated setting'], ['Elo', 1], ['Games', 1],
             ['Elo gap', 1], ['Output tokens', 1], ['Settled']].map(([t, n]) => h('th', { class: n ? 'num' : null }, t)))),
          h('tbody', null, rows.map((e) => h('tr', null,
            setting(e.higher),
            setting(e.lower),
            h('td', { class: 'num elo' }, signed(e.gap)),
            h('td', { class: 'num' }, e.tokenRatio == null ? '—' : `${num(e.tokenRatio, 1)}×`),
            h('td', null, e.settled ? 'yes' : h('span', { class: 'muted' }, 'no'))))))),
    ];
  };

  window.SAA.views.insights = () => {
    const o = window.SAA.index.overall;
    if (!o || o.ratedGames === 0) {
      return h('div', null, h('h1', null, 'Insights'), h('p', { class: 'muted' }, 'No rated games yet.'));
    }
    const groups = Object.keys(KINDS)
      .map((k) => [k, o.findings.filter((f) => f.kind === k)])
      .filter(([, list]) => list.length);

    return h('div', null,
      h('h1', null, 'Insights'),
      h('p', { class: 'muted' },
        `What all ${o.ratedGames} rated games say — across every run, not just the latest. `,
        `Updated on days that bring new games; last updated ${o.asOf}.`),

      groups.map(([kind, list]) => [
        h('h2', null, KINDS[kind]),
        h('div', { class: 'insights' }, list.map((f) => h('div', { class: 'card insight' }, linkIds(f.text)))),
      ]),

      thinkingSection(o.effort),

      h('h2', null, 'By role'),
      h('p', { class: 'muted small' },
        'A model that gives sharp clues is not necessarily one that guesses well. ',
        '“Agents per clue” is what a spymaster’s clues actually delivered; compare it with what they asked for. ',
        '“Guesses on target” is the share of its team’s guesses that hit a word the spymaster named in its reasoning ',
        '(same-model teams, clues whose named words match the number). “Stops early” is the share of clues for 2 or more ',
        'where the operative stopped with every guess right and guesses unused.'),
      table(
        [['Model'], ['Clues', 1], ['Asks for', 1], ['Agents per clue', 1], ['Guesses', 1],
         ['Guesses on target', 1], ['Guess accuracy', 1], ['First guess right', 1], ['Stops early', 1],
         ['Assassin reveals', 1], ['Agents handed to opponent', 1], ['Forfeited turns', 1]],
        o.models.map((m) => h('tr', null,
          h('td', { class: 'team' }, m.label),
          h('td', { class: 'num' }, m.asSpymaster.clues),
          h('td', { class: 'num' }, num(m.asSpymaster.avgClueNumber)),
          h('td', { class: 'num' }, num(m.asSpymaster.agentsPerClue)),
          h('td', { class: 'num' }, m.asOperative.guesses),
          h('td', { class: 'num' }, pct(m.asSpymaster.onTarget)),
          h('td', { class: 'num' }, pct(m.asOperative.accuracy)),
          h('td', { class: 'num' }, pct(m.asOperative.firstGuessAccuracy)),
          h('td', { class: 'num' }, pct(m.asOperative.stopsEarly)),
          h('td', { class: 'num' }, m.asOperative.assassinReveals),
          h('td', { class: 'num' }, m.asOperative.agentsGivenToOpponent),
          h('td', { class: 'num' }, m.asSpymaster.forfeits + m.asOperative.forfeits)))),

      (o.clueSizes || []).length > 0 && [
        h('h2', null, 'Clue size'),
        h('p', { class: 'muted small' }, 'What a clue for each number actually delivered, across every model.'),
        table(
          [['Number'], ['Clues', 1], ['Agents found per clue', 1], ['Delivered in full', 1], ['Turn ended on a wrong guess', 1]],
          o.clueSizes.map((c) => h('tr', null,
            h('td', null, `${c.number}${c.orMore ? '+' : ''}`),
            h('td', { class: 'num' }, c.clues),
            h('td', { class: 'num' }, num(c.foundPerClue)),
            h('td', { class: 'num' }, pct(c.deliveredInFull)),
            h('td', { class: 'num' }, pct(c.endedOnMiss))))),
      ],

      traceSections(o),

      rolesSection(window.SAA.index.roles),
      positionsSection(window.SAA.index.positions),

      h('h2', null, 'Mixed teams'),
      o.teamwork.length === 0
        ? h('p', { class: 'muted' }, 'No mixed team has been rated alongside both of its same-model counterparts yet.')
        : [
            h('p', { class: 'muted small' },
              'Synergy is a mixed team’s Elo minus the average of the two same-model teams it is built from. ',
              'Positive means the pair is better than its parts. “Within error” means the mixed team’s ',
              'interval still contains that average. Clue figures describe the pair: a clue only counts for what its operative found.'),
            table(
              [['Clues from'], ['Guesses from'], ['Team Elo', 1], ['Clue-giver alone', 1], ['Guesser alone', 1], ['Synergy', 1], ['Games', 1]],
              o.teamwork.map((t) => h('tr', null,
                h('td', { class: 'team' }, t.spymaster),
                h('td', { class: 'team' }, t.operative),
                h('td', { class: 'num elo' }, Math.round(t.elo)),
                h('td', { class: 'num' }, Math.round(t.spymasterAloneElo)),
                h('td', { class: 'num' }, Math.round(t.operativeAloneElo)),
                h('td', { class: 'num' }, signed(t.synergy),
                  t.settled === false && h('span', { class: 'badge warn' }, 'within error')),
                h('td', { class: 'num' }, t.games, t.early && h('span', { class: 'badge warn' }, 'early'))))),
          ],

      h('h2', null, 'Boards'),
      h('p', { class: 'muted small' },
        'Colour skew is the share of decisive games won by the more successful colour. Teams swap colours in every pairing, ',
        'so a value far above 50% means the board — not the players — is deciding.'),
      table(
        [['Board'], ['Games', 1], ['Ended on the assassin', 1], ['Avg turns', 1], ['Colour skew', 1], ['First mover won', 1]],
        o.boards.map((b) => h('tr', null,
          h('td', null, boardLink(b.board)),
          h('td', { class: 'num' }, b.games),
          h('td', { class: 'num' }, pct(b.assassinRate)),
          h('td', { class: 'num' }, num(b.avgTurns, 1)),
          h('td', { class: 'num' }, pct(b.colourSkew)),
          h('td', { class: 'num' }, `${b.starterWins}/${b.red + b.blue}`)))));
  };
})();
