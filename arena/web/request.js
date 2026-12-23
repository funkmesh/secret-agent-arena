// "Request a run": pick a team and who it plays, see the expected cost, then ask
// for it on GitHub or play it yourself.
//
// The cost arithmetic (SAA.runCost and what it uses) is pure and is tested by
// test/arena_request_page_test.dart. Prices come from the published catalog
// (eval/src/arena/run_catalog.dart), then from OpenRouter's public model list.
'use strict';

(() => {
const { h, money } = SAA;
const REPO = 'https://github.com/funkmesh/secret-agent-arena';
const SPONSOR = 'https://github.com/sponsors/funkmesh';
const OPENROUTER_MODELS = 'https://openrouter.ai/api/v1/models';
const EFFORTS = ['none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'];
const MAX_OPPONENTS = 3;

// ----------------------------------------------------------------- estimates

/** Models that take no effort setting (registryConfig in providers.dart). */
const noEffort = (provider, model) => provider === 'anthropic' && /^claude-(haiku-4|3)/.test(model);

/** Mirrors registryConfig: an unnamed Claude effort is sent as `high`. */
function effortOf(team) {
  if (noEffort(team.provider, team.model)) return null;
  return team.effort || (team.provider === 'anthropic' ? 'high' : null);
}

const configSpec = (t) => {
  const effort = effortOf(t);
  return `${t.provider}:${t.model}${effort ? `@${effort}` : ''}`;
};

/**
 * A team is one model, {provider, model, effort}, or two: {spymaster,
 * operative}, each of that shape. rolesOf gives [clues, guesses] for both.
 */
const rolesOf = (t) => (t.operative ? [t.spymaster, t.operative] : [t, t]);
const teamOf = (clues, guesses) =>
  (configSpec(clues) === configSpec(guesses) ? clues : { spymaster: clues, operative: guesses });

/** As arena_run names it: `config`, or `cluegiver+guesser`. */
const specOf = (t) => [...new Set(rolesOf(t).map(configSpec))].join('+');

/** For people: "x · high", or "x · high (clues) + y · low (guesses)". */
const modelName = (m) => [m.model, effortOf(m)].filter(Boolean).join(' · ');
const teamName = (t) => (t.operative ? `${modelName(t.spymaster)} (clues) + ${modelName(t.operative)} (guesses)` : modelName(t));

/**
 * What is wrong with the teams as picked. `problem` stops a run, `warning`
 * does not. Null teams are not complete yet; `isRated` says who is on the board.
 */
function checkTeams(team, opponents, isRated) {
  if (!team) return { problem: 'Pick a spymaster and an operative for your team.' };
  const names = opponents.map((_, i) => (opponents.length > 1 ? `Opponent ${i + 1}` : 'The opponent'));
  const missing = opponents.indexOf(null);
  if (missing >= 0) return { problem: `${names[missing]} needs a spymaster and an operative.` };
  const specs = opponents.map(specOf);
  if (specs.includes(specOf(team))) return { problem: `${names[specs.indexOf(specOf(team))]} is the same as your team. Change one of them.` };
  const twice = specs.findIndex((s, i) => specs.indexOf(s) !== i);
  if (twice >= 0) return { problem: `${names[twice]} is the same as ${names[specs.indexOf(specs[twice])]}. Change or remove one.` };
  if (![team, ...opponents].some(isRated)) {
    return { warning: 'None of these teams is on the leaderboard yet, so these games cannot place them on it. Add an opponent that has a rating.' };
  }
  return {};
}

/** Hosted teams of `version` whose tokens and cost are known. */
function measuredTeams(version) {
  const board = version.leaderboards[version.evalSets[0]?.id];
  const usage = new Map((version.spend?.configs || []).map((c) => [c.config, c]));
  return (board?.teams || []).flatMap((t) => {
    const team = version.teams[t.team], config = version.configs[team?.spymaster];
    const hosted = (c) => c && !c.selfHosted && c.ranked !== false;
    if (!hosted(config)) return [];
    if (team.mixed) {
      const other = version.configs[team.operative];
      if (t.costPerGame == null || !hosted(other)) return [];
      const role = (c) => ({ provider: c.provider || 'anthropic', model: c.model, effort: c.effort || c.reasoningEffort || null });
      return [{
        id: t.team, label: t.label, elo: t.elo, costPerGame: t.costPerGame, spymaster: role(config), operative: role(other),
        maxTokens: config.maxTokens === other.maxTokens ? config.maxTokens : null,
      }];
    }
    const used = usage.get(team.spymaster);
    if (t.costPerGame == null || !t.outputTokensPerGame || !used?.games) return [];
    return [{
      id: t.team, label: t.label, elo: t.elo, costPerGame: t.costPerGame,
      // Records from before the registry carry no `provider` but Anthropic's.
      provider: config.provider || 'anthropic', model: config.model,
      effort: config.effort || config.reasoningEffort || null,
      maxTokens: config.maxTokens, clueShare: used.clueShare,
      input: used.inputTokens / used.games, output: t.outputTokensPerGame,
    }];
  });
}

const median = (values) => {
  const v = [...values].sort((a, b) => a - b), m = v.length >> 1;
  return v.length % 2 ? v[m] : (v[m - 1] + v[m]) / 2;
};

/**
 * Output tokens grow with effort. Where one model has played v2 at both medium
 * and high, high used 1.3 to 2.9 times as many, so a step is taken as 2x.
 */
const STEP = 2;
const steps = (from, to) => EFFORTS.indexOf(to ?? 'high') - EFFORTS.indexOf(from ?? 'high');

/**
 * What one side of one game costs `team`: {cost, low, high, basis}, or null
 * when the model's price is unknown. In order of preference:
 *   measured  this very team has played, so its own average is used;
 *   effort    the model has played at another effort;
 *   provider  other models from the same provider have played;
 *   all       every measured team.
 */
function sideCost(team, measured, price) {
  const effort = effortOf(team);
  const same = measured.filter((m) => m.provider === team.provider && m.model === team.model);
  const exact = same.find((m) => m.effort === effort);
  if (exact) return { cost: exact.costPerGame, low: exact.costPerGame, high: exact.costPerGame, basis: 'measured' };
  if (!price) return null;
  const at = (input, output) => (input * price.input + output * price.output) / 1e6;
  const scaled = (m) => m.output * STEP ** steps(m.effort, effort);
  if (same.length) {
    // The nearest effort says the most.
    const near = [...same].sort((a, b) => Math.abs(steps(a.effort, effort)) - Math.abs(steps(b.effort, effort)))[0];
    const out = scaled(near);
    return { cost: at(near.input, out), low: at(near.input, out / STEP), high: at(near.input, out * STEP), basis: 'effort' };
  }
  let pool = measured.filter((m) => m.provider === team.provider), basis = 'provider';
  if (pool.length < 2) { pool = measured.filter((m) => !m.operative); basis = 'all'; }
  if (!pool.length) return null;
  const input = median(pool.map((m) => m.input)), outs = pool.map(scaled);
  return { cost: at(input, median(outs)), low: at(input, Math.min(...outs)), high: at(input, Math.max(...outs)), basis };
}

/**
 * How much of a team's cost is clue-giving. It differs a lot between models
 * (0.3 to 0.7 on v2), so it comes from the same games as the cost: this
 * model's, else its provider's, else everyone's.
 */
function clueShare(team, measured) {
  const known = measured.filter((m) => m.clueShare > 0);
  const same = known.filter((m) => m.provider === team.provider && m.model === team.model)
    .sort((a, b) => Math.abs(steps(a.effort, effortOf(team))) - Math.abs(steps(b.effort, effortOf(team))));
  if (same.length) return same[0].clueShare;
  const near = known.filter((m) => m.provider === team.provider);
  const pool = near.length > 1 ? near : known;
  return pool.length ? median(pool.map((m) => m.clueShare)) : 0.5;
}

/**
 * sideCost for any team. A mixed team that has not played is priced as each
 * model's cost for the role it takes: `clues` and `guesses`.
 */
function teamCost(team, measured, priceOf) {
  if (!team.operative) return sideCost(team, measured, priceOf(team));
  const played = measured.find((m) => m.operative && specOf(m) === specOf(team));
  if (played) return { cost: played.costPerGame, low: played.costPerGame, high: played.costPerGame, basis: 'measured' };
  const [a, b] = rolesOf(team).map((t) => sideCost(t, measured, priceOf(t)));
  if (!a || !b) return null;
  const share = clueShare(team.spymaster, measured), rest = 1 - clueShare(team.operative, measured);
  const sum = (key) => a[key] * share + b[key] * rest;
  return { cost: sum('cost'), low: sum('low'), high: sum('high'), basis: 'mixed', clues: a.cost * share, guesses: b.cost * rest };
}

/**
 * The whole run: every model meets every opponent on every board, twice.
 * `unknown` lists teams with no price; the totals leave their side out.
 */
function runCost({ models, opponents, boards }, measured, priceOf) {
  const rows = [
    ...models.map((t) => ({ team: t, games: opponents.length * boards * 2 })),
    ...opponents.map((t) => ({ team: t, games: models.length * boards * 2, opponent: true })),
  ].map((r) => ({ ...r, spec: specOf(r.team), side: teamCost(r.team, measured, priceOf) }));
  const sum = (key) => rows.reduce((a, r) => a + (r.side ? r.side[key] * r.games : 0), 0);
  return {
    rows,
    games: models.length * opponents.length * boards * 2,
    cost: sum('cost'), low: sum('low'), high: sum('high'),
    unknown: rows.filter((r) => !r.side).map((r) => r.spec),
  };
}

/** Dollars, to a precision an estimate deserves: "$0.13", "$10", "$1,234". */
const about = (v) => (v < 10 ? `$${Math.max(v, 0.01).toFixed(2)}` : `$${Math.round(v).toLocaleString('en-US')}`);

/** "about $12 (could be $4.10 to $30)", or null when nothing is priced. */
function costText(total) {
  if (total.unknown.length === total.rows.length) return null;
  const range = total.high > total.low * 1.05 ? ` (could be ${about(total.low)} to ${about(total.high)})` : '';
  return `${total.unknown.length ? 'at least ' : ''}about ${about(total.cost)}${range}`;
}

/**
 * The most a run may cost: the expected cost of all its games plus half as
 * much again, rounded up. Set before the run starts; arena_run adds up the
 * list price after every game and stops starting games when another could pass
 * it (eval/src/arena/cost_cap.dart). Null when a price is unknown.
 */
const CAP_MARGIN = 1.5;
function costCap(total) {
  if (total.unknown.length || !(total.cost > 0)) return null;
  const cap = total.cost * CAP_MARGIN, step = cap < 1 ? 100 : cap < 10 ? 10 : 1;
  return Math.ceil(cap * step - 1e-9) / step;
}
/** "$15", "$2.40" */
const capText = (cap) => (Number.isInteger(cap) ? `$${cap}` : `$${cap.toFixed(2)}`);

// -------------------------------------------------------------------- models

/** OpenRouter's public list as catalog entries, for it and the direct APIs. */
function fromOpenRouter(list) {
  return list.flatMap((m) => {
    const input = Number(m.pricing?.prompt) * 1e6, output = Number(m.pricing?.completion) * 1e6;
    // Left out: variants (`:free`, `:batch`), aliases (`~x-latest`), routers
    // (a negative price), and models that write no text or take no effort,
    // which the arena always sends.
    if (/[:~]/.test(m.id) || !(input > 0) || !(output > 0) || !m.reasoning ||
        String(m.architecture?.output_modalities) !== 'text') return [];
    const entry = { input, output, created: m.created, efforts: m.reasoning.supported_efforts || ['low', 'medium', 'high'], unverifiedPrice: true };
    const [maker, name] = m.id.split('/');
    // Open weights: the maker's own API does not serve them.
    const direct = !/^(gpt-oss|gemma)/.test(name) && {
      openai: name, google: name,
      // OpenRouter writes claude-opus-5.6 where Anthropic writes claude-opus-5-6.
      anthropic: name?.replace(/\./g, '-'),
    }[maker];
    return [{ provider: 'openrouter', model: m.id, direct: Boolean(direct), ...entry },
      ...(direct ? [{ provider: maker, model: direct, ...entry }] : [])];
  });
}

/** The arena's own prices win; OpenRouter adds efforts and missing models. */
function mergeModels(own, listed) {
  const key = (m) => `${m.provider}|${m.model}`;
  const all = new Map(listed.map((m) => [key(m), m]));
  for (const m of own) all.set(key(m), { ...all.get(key(m)), ...m });
  return all;
}

Object.assign(SAA, { measuredTeams, sideCost, teamCost, teamOf, rolesOf, runCost, costText, costCap, capText, fromOpenRouter, mergeModels, specOf, teamName, checkTeams });

let listed = null; // OpenRouter's list, fetched once and only for this page
async function openRouterModels() {
  if (listed) return listed;
  try {
    const res = await fetch(OPENROUTER_MODELS, { credentials: 'omit' });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    listed = fromOpenRouter((await res.json()).data);
  } catch {
    return []; // the arena's own list still works
  }
  return listed;
}

// ---------------------------------------------------------------------- page

// The choices, kept for this tab: signing in to use your own keys leaves the
// page and comes back. Never the keys.
const CHOICES = 'saa.request';
function remember(choices) {
  try { sessionStorage.setItem(CHOICES, JSON.stringify(choices)); } catch { /* private mode */ }
}
function recall() {
  try {
    const c = JSON.parse(sessionStorage.getItem(CHOICES));
    return c.team && Array.isArray(c.opponents) && c.opponents.length ? c : null;
  } catch { return null; }
}

const BASIS = {
  measured: 'measured: this team’s own average',
  effort: 'estimated from this model at another effort',
  provider: 'estimated from other models of this provider',
  all: 'estimated from all teams',
  mixed: 'estimated from what each model costs in its role',
};

/** The issue form, filled in. Field names are the ids in team-request.yml. */
function issueUrl(plan, total) {
  const q = new URLSearchParams({
    template: 'team-request.yml',
    title: `[run]: ${plan.models.map((t) => [...new Set(rolesOf(t).map((m) => m.model))].join(' + ')).join(', ')}`,
    models: plan.models.map(specOf).join('\n'),
    opponents: plan.opponents.map(specOf).join('\n'),
    boards: String(plan.boards),
    estimate: `${total.games} games, ${costText(total) ?? 'cost unknown'}${total.unknown.length ? `; no price for ${total.unknown.join(', ')}` : ''}`,
    cap: costCap(total) ? capText(costCap(total)) : '',
  });
  return `${REPO}/issues/new?${q}`;
}

const command = (plan, evalSet, cap) =>
  `dart run eval/bin/arena_run.dart --set ${evalSet} --teams ${plan.models.map(specOf).join(',')} ` +
  `--versus ${plan.opponents.map(specOf).join(',')} --max-boards ${plan.boards}${cap ? ` --max-cost ${cap}` : ''}`;

SAA.views.request = async () => {
  const catalog = SAA.site.catalog;
  if (!catalog) {
    return h('div', { class: 'prose' }, h('h1', null, 'Request a run'),
      h('p', null, 'Cost estimates are not available yet. You can still ',
        h('a', { href: `${REPO}/issues/new?template=team-request.yml`, rel: 'noopener' }, 'ask for a model on GitHub'), '.'));
  }
  const version = SAA.site.versions.find((v) => v.id === catalog.version);
  const measured = measuredTeams(version);
  const boardsInSet = version.evalSets.find((s) => s.id === catalog.evalSet)?.boards ?? 10;
  let models = mergeModels(catalog.models, []);
  const priceOf = (t) => models.get(`${t.provider}|${t.model}`);

  // Rated teams, best first. One with a token limit of its own is another team
  // than the same model and effort picked here, so it is left out.
  const board = [...measured].sort((a, b) => b.elo - a.elo).filter((m) => m.maxTokens === 128000);
  const ratedTeam = (t) => board.find((m) => specOf(m) === specOf(t));
  const ratedModel = (m) => board.filter((o) => !o.operative && o.provider === m.provider && o.model === m.model);
  const providerName = (id) => catalog.providers.find((p) => p.id === id)?.name ?? id;

  /** One spot in a team: a model and its effort. */
  function spot(role, does, start, changed) {
    let want = start?.effort, touched = Boolean(start), last = null;
    const effort = h('select', { 'aria-label': `${role}: effort`, onchange: () => { touched = true; changed(); } });
    const picker = SAA.modelPicker({
      providers: catalog.providers, entries: () => [...models.values()],
      rating: (m) => ratedModel(m)[0]?.elo, onPick: () => changed(),
    });
    if (start) picker.set(start);
    const says = h('p', { class: 'small muted req-says' });
    return {
      picker,
      get value() { return picker.value && { ...picker.value, effort: effort.value || null }; },
      copy(m) { picker.set(m); want = m?.effort; },
      /** Offers the efforts this model takes, and says where it is served. */
      refresh() {
        const v = picker.value, entry = v && priceOf(v), rated = v ? ratedModel(v) : [];
        const allowed = !v || noEffort(v.provider, v.model) ? []
          : catalog.providers.find((p) => p.id === v.provider).efforts.filter((e) => !entry?.efforts || entry.efforts.includes(e));
        const key = v && `${v.provider}|${v.model}`;
        // Until an effort is chosen by hand: medium, or the one that is rated.
        const usual = !rated.length || rated.some((r) => r.effort === 'medium') ? 'medium' : rated[0].effort;
        const wanted = want ?? (touched || key === last ? effort.value : usual);
        if (v) { want = null; last = key; }
        const keep = [wanted, 'medium', 'high'].find((e) => allowed.includes(e)) ?? allowed[0];
        effort.replaceChildren(...(allowed.length ? allowed.map((e) => {
          const r = rated.find((x) => x.effort === e);
          return h('option', { value: e, selected: e === keep }, r ? `${e} (rated ${SAA.fmt.elo(r.elo)})` : e);
        }) : [h('option', { value: '' }, v ? 'no setting' : '—')]));
        effort.disabled = !allowed.length;
        const lost = !v && picker.text;
        says.classList.toggle('failed', Boolean(lost || (v && !entry)));
        says.textContent = lost ? 'Choose a model from the list.' : !v ? ''
          : !entry ? `${providerName(v.provider)} · no known price. Check the model id.`
          : `${providerName(v.provider)} · $${+entry.input.toFixed(3)} in / $${+entry.output.toFixed(3)} out per million tokens`;
      },
      el: (...more) => h('div', { class: 'req-spot' },
        h('div', { class: 'req-role' }, h('label', { for: picker.input.id }, h('strong', null, role), h('span', { class: 'muted small' }, ` ${does}`)), ...more),
        h('div', { class: 'req-row' }, h('div', { class: 'grow' }, picker.field), h('label', null, h('span', null, 'Effort'), effort)), says),
    };
  }

  /** A team's card: two spots. The operative follows the spymaster until told otherwise. */
  function teamCard(start, remove) {
    let same = !start?.guesses;
    const clues = spot('Spymaster', 'gives the clues', start?.clues, () => update());
    const guesses = spot('Operative', 'makes the guesses', start?.guesses, () => { same = false; update(); });
    const tick = h('input', { type: 'checkbox', onchange: () => {
      same = tick.checked;
      update();
      if (!same) guesses.picker.input.click();
    } });
    const title = h('h3'), kind = h('span', { class: 'badge' }), cost = h('p', { class: 'small req-cost' });
    const card = {
      get value() { return clues.value && guesses.value && teamOf(clues.value, guesses.value); },
      get kept() { return { clues: clues.value, guesses: same ? null : guesses.value }; },
      focus: () => clues.picker.input.focus(),
      relist: () => { clues.picker.refresh(); guesses.picker.refresh(); },
      refresh(name) {
        title.textContent = name;
        clues.refresh();
        if (same) guesses.copy(clues.value);
        guesses.refresh();
        tick.checked = same;
        guesses.picker.input.placeholder = same ? 'Same as the spymaster' : 'Choose a model, or type to search';
        const v = card.value;
        kind.hidden = !v;
        kind.classList.toggle('mixed', Boolean(v?.operative));
        kind.textContent = !v ? '' : !v.operative ? 'One model, both roles'
          : v.spymaster.model === v.operative.model && v.spymaster.provider === v.operative.provider ? 'Mixed team: one model, two efforts' : 'Mixed team: two models';
        const side = v && teamCost(v, measured, priceOf), rated = v && ratedTeam(v);
        cost.replaceChildren(...(!v ? [] : [
          h('strong', null, rated ? `Rated ${SAA.fmt.elo(rated.elo)}` : 'Not rated yet'),
          side ? ` · about ${money(side.cost)} a game, ${BASIS[side.basis]}` : ' · cost unknown']));
      },
    };
    const el = card.el = h('section', { class: 'card req-team' },
      h('div', { class: 'req-title' }, title, kind,
        remove && h('button', { class: 'plain small', type: 'button', onclick: () => remove(card) }, 'Remove')),
      clues.el(), guesses.el(h('label', { class: 'small' }, tick, ' Same model as the spymaster')), cost);
    el.setAttribute('role', 'group');
    title.id = `team-${clues.picker.input.id}`;
    el.setAttribute('aria-labelledby', title.id);
    return card;
  }

  const kept = recall();
  const rival = [...catalog.suggestedOpponents.map((s) => board.find((m) => specOf(m) === s)), board[0]].find(Boolean);
  const asPicked = (t) => t && { clues: rolesOf(t)[0], guesses: t.operative || null };
  const mine = teamCard(kept?.team);
  const rivals = [];
  const rivalBox = h('div', { class: 'req-rivals' });
  function addRival(start) {
    rivals.push(teamCard(start, (card) => {
      rivals.splice(rivals.indexOf(card), 1);
      update();
      addBtn.focus();
    }));
  }
  const addBtn = h('button', { class: 'plain', type: 'button', onclick: () => { addRival(); update(); rivals.at(-1).focus(); } }, 'Add another opponent');
  const addSays = h('span', { class: 'muted small' }, 'Your team would play it in a separate match. That makes the rating more reliable, and costs more.');

  const boards = h('select', { id: 'req-boards', onchange: () => update() },
    [[boardsInSet, 'full rating'], [Math.ceil(boardsInSet / 2), 'provisional rating'], [1, 'a first look']]
      .map(([n, what]) => h('option', { value: n }, `${n * 2} games: ${what}`)));
  const boardsSay = h('span', { class: 'muted small' });

  // Runs on the visitor's own keys, when a server is there to play them.
  const ownKeys = SAA.ownKeysPanel?.({ measured, priceOf, evalSet: catalog.evalSet, onReady: (signingIn) => {
    canRunNow = true;
    if (signingIn) way = 'own';
    showWay();
  } });
  const headline = h('p', { class: 'req-total', 'aria-live': 'polite' });
  const result = h('div');

  // Two ways to run it, one or the other: only the chosen one shows its details.
  let way = kept?.way ?? null, canRunNow = false;
  const ask = h('div'), offline = h('details', { class: 'small' });
  const option = (id, title, ...facts) => h('label', { class: 'card req-way' },
    h('input', { type: 'radio', name: 'req-way', value: id, onchange: () => { way = id; showWay(); save(); } }),
    h('span', null, h('strong', null, title), facts.map((f) => h('span', { class: 'small' }, f))));
  const waysTitle = h('h2', { id: 'req-ways' });
  const options = h('div', { class: 'req-match req-options', role: 'radiogroup', 'aria-labelledby': 'req-ways' },
    option('ask', 'Ask the maintainer to run it', 'You pay nothing.', 'The maintainer decides whether and when to play it.', 'Needs a GitHub account.'),
    h('div', { class: 'req-vs' }, 'or'),
    option('own', 'Run it now with your own keys', 'You pay: your providers bill you.', 'It starts right away.', 'Needs a GitHub account and your API keys.'));
  const chosen = h('div', { class: 'card req-chosen' }, ask, ownKeys?.el);
  const ways = h('div', null, waysTitle, options, chosen, offline);
  function showWay() {
    const now = canRunNow ? way : 'ask';
    waysTitle.textContent = canRunNow ? '4. Choose one way to run it' : '4. Ask the maintainer to run it';
    options.hidden = !canRunNow;
    for (const r of options.querySelectorAll('input')) r.checked = r.value === now;
    chosen.hidden = !now;
    ask.hidden = now !== 'ask';
    if (ownKeys) ownKeys.el.hidden = now !== 'own';
  }
  const save = () => remember({ team: mine.kept, opponents: rivals.map((r) => r.kept), boards: Number(boards.value), way });

  function update() {
    mine.refresh('Your team');
    rivals.forEach((r, i) => r.refresh(rivals.length > 1 ? `Opponent ${i + 1}` : 'Opponent'));
    // Redrawn only when a card comes or goes: moving a field drops its focus.
    const cards = rivals.flatMap((r, i) => (i ? [h('p', { class: 'req-then' }, 'and, in a separate match,'), r.el] : [r.el]));
    if (rivalBox.childElementCount !== cards.length || rivals.some((r) => r.el.parentNode !== rivalBox)) rivalBox.replaceChildren(...cards);
    for (const r of rivals) r.el.querySelector('.req-title button').hidden = rivals.length < 2;
    addBtn.hidden = addSays.hidden = rivals.length >= MAX_OPPONENTS || rivals.some((r) => !r.value);

    save();
    const n = Number(boards.value);
    boardsSay.textContent = `${rivals.length > 1 ? 'Against each opponent. ' : ''}${n > 1 ? `${n} boards, each` : 'One board,'} played twice, so that both teams get each side.`;
    const team = mine.value, against = rivals.map((r) => r.value);
    const { problem, warning } = checkTeams(team, against, ratedTeam);
    ways.hidden = Boolean(problem);
    if (problem) {
      headline.textContent = problem;
      result.replaceChildren();
      ownKeys?.update(null);
      return;
    }
    const plan = { models: [team], opponents: against, boards: n };
    ownKeys?.update(plan);
    const total = runCost(plan, measured, priceOf), text = costText(total), cap = costCap(total);
    headline.replaceChildren(h('strong', null, text ? text[0].toUpperCase() + text.slice(1) : 'Cost unknown'), ` for ${total.games} games`);
    result.replaceChildren(...[
      h('ul', { class: 'req-matches' }, against.map((o) => h('li', null,
        h('span', { class: 'mono' }, teamName(team)), h('strong', null, ' vs '), h('span', { class: 'mono' }, teamName(o)), h('span', { class: 'muted small' }, ` ${n * 2} games`)))),
      warning && h('p', { class: 'req-warn' }, warning),
      total.unknown.length > 0 && h('p', { class: 'failed' }, `No price is known for ${total.unknown.join(', ')}, so ${total.unknown.length > 1 ? 'their' : 'its'} side is not counted. Check the model id.`),
      cap && h('p', null, `The run stops before it costs more than ${capText(cap)}: the list price is added up after every game, and only games already under way are finished.`),
      h('details', null, h('summary', null, 'Cost by team'), h('div', { class: 'table-wrap' }, h('table', null,
        h('thead', null, h('tr', null, h('th', null, 'Team'), h('th', { class: 'num' }, 'Games'), h('th', { class: 'num' }, '$/game'), h('th', { class: 'num' }, 'Cost'), h('th', null, 'Based on'))),
        h('tbody', null, total.rows.map((r) => h('tr', null,
          h('td', { class: 'mono' }, teamName(r.team)), h('td', { class: 'num' }, r.games),
          h('td', { class: 'num' }, r.side ? money(r.side.cost) : '—'),
          h('td', { class: 'num' }, r.side ? about(r.side.cost * r.games) : '—'),
          h('td', { class: 'small muted' }, r.side ? BASIS[r.side.basis] : 'no known price')))))),
        h('p', { class: 'muted small' }, 'List prices for both teams’ tokens. How long a model thinks varies a lot, so a model that has never played can land anywhere in the range.'))].filter(Boolean));
    ask.replaceChildren(
      h('p', null, 'This opens a GitHub issue with the details filled in, for you to check and submit. You are told there if it is played, and how it went.'),
      h('p', null, h('a', { class: 'button', href: issueUrl(plan, total), rel: 'noopener' }, 'Request this run on GitHub')),
      h('p', { class: 'small' }, 'Want to help pay for it? Submit the request first, then ',
        h('a', { href: SPONSOR, rel: 'noopener' }, 'sponsor the arena on GitHub'),
        text ? ` with a one-time amount (this run is ${text})` : ' with a one-time amount', ' and comment on your issue to say so.'));
    offline.replaceChildren(h('summary', null, 'Only want the results for yourself? Play it on your own computer'),
      h('p', { class: 'small' }, 'With a checkout of ', h('a', { href: REPO, rel: 'noopener' }, 'the repository'), ' and your own API keys in the environment, this plays the same games. Only games the arena runs itself appear on this site.'),
      h('pre', { class: 'mono small' }, command(plan, catalog.evalSet, cap)));
  }

  for (const o of kept?.opponents.slice(0, MAX_OPPONENTS) ?? [asPicked(rival)]) addRival(o);
  if (kept) boards.value = String(kept.boards);
  if (!boards.value) boards.value = String(boardsInSet);
  showWay();
  update();
  // The page works at once; the longer list arrives behind it.
  openRouterModels().then((extra) => {
    models = mergeModels(catalog.models, extra);
    for (const card of [mine, ...rivals]) card.relist();
    update();
  });

  return h('div', { class: 'request' },
    h('h1', null, 'Request a run', h('span', { class: 'badge' }, 'Beta')),
    h('p', { class: 'muted' }, 'This feature is in beta: costs are estimates, and a request may not be played.'),
    h('h2', null, '1. Pick the teams'),
    h('p', null, 'Every game is one team against another. In each team a spymaster gives the clues and an operative guesses. They can be the same model or two different ones.'),
    h('div', { class: 'req-match' }, mine.el, h('div', { class: 'req-vs', 'aria-hidden': 'true' }, 'vs'),
      h('div', null, rivalBox, h('p', { class: 'req-add' }, addBtn, ' ', addSays))),
    h('h2', null, h('label', { for: 'req-boards' }, '2. Pick how many games')),
    h('p', null, boards, ' ', boardsSay),
    h('h2', null, '3. Check the cost'),
    h('div', { class: 'card req-result' }, headline, result),
    ways,
    h('p', { class: 'muted small' }, 'Some models and prices are loaded from OpenRouter’s public list when you open this page.'));
};
})();
