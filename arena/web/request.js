// "Request a run": pick models and opponents, see the expected cost, then ask
// for it on GitHub or play it yourself.
//
// The cost arithmetic (SAA.runCost and what it uses) is pure and is tested by
// test/arena_request_page_test.dart. Prices come from the published catalog
// (eval/src/arena/run_catalog.dart), then from OpenRouter's public model list.
'use strict';

(() => {
const { h, money } = SAA;
const REPO = 'https://github.com/funkmesh/secret-agent-arena';
const OPENROUTER_MODELS = 'https://openrouter.ai/api/v1/models';
const EFFORTS = ['none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'];
const MAX_MODELS = 3;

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

Object.assign(SAA, { measuredTeams, sideCost, teamCost, teamOf, rolesOf, runCost, costText, costCap, capText, fromOpenRouter, mergeModels, specOf });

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
    return Array.isArray(c.models) && Array.isArray(c.opponents) ? c : null;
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

  // Opponents: hosted teams already on the board, best first.
  const suggested = new Set(catalog.suggestedOpponents);
  const opponents = [...measured].sort((a, b) => b.elo - a.elo)
    // A team with a token limit of its own cannot be named by effort alone.
    .filter((m) => m.maxTokens === 128000);
  const kept = recall();
  const chosen = new Set(opponents.map(specOf).filter((s) => (kept ? kept.opponents.includes(s) : suggested.has(s))));
  if (!kept && !chosen.size && opponents.length) chosen.add(specOf(opponents[0]));

  const rows = [];
  const modelBox = h('div', { class: 'req-models' });
  const addBtn = h('button', { class: 'plain', type: 'button', onclick: () => { addModel(); update(); rows.at(-1).focus(); } }, 'Add another team');
  const against = h('span');

  const elo = new Map();
  for (const m of opponents.filter((o) => !o.operative)) elo.set(`${m.provider}|${m.model}`, [...(elo.get(`${m.provider}|${m.model}`) || []), m]);
  /** "rated 1936 at high" */
  const played = (m) => {
    const best = elo.get(`${m.provider}|${m.model}`)?.[0];
    return best && `rated ${SAA.fmt.elo(best.elo)}${best.effort ? ` at ${best.effort}` : ''}`;
  };

  /** One model and its effort: a whole team, or one role of a mixed one. */
  function modelField(start) {
    const effort = h('select');
    const picker = SAA.modelPicker({
      providers: catalog.providers, entries: () => [...models.values()], note: played, onPick: () => update(),
    });
    const label = h('label', { for: picker.input.id });
    let want = start?.effort;
    if (start) picker.set(start);
    effort.addEventListener('change', () => update());
    return {
      picker, label,
      get value() { return picker.value && { ...picker.value, effort: effort.value || null }; },
      efforts() {
        const v = picker.value, known = v && priceOf(v)?.efforts;
        const allowed = !v || noEffort(v.provider, v.model) ? []
          : catalog.providers.find((p) => p.id === v.provider).efforts.filter((e) => !known || known.includes(e));
        const wanted = want ?? effort.value;
        if (v) want = null;
        const keep = allowed.includes(wanted) ? wanted : ['medium', 'high'].find((e) => allowed.includes(e)) ?? allowed[0];
        effort.replaceChildren(...(allowed.length ? allowed.map((e) => h('option', { value: e, selected: e === keep }, e)) : [h('option', { value: '' }, v ? 'no setting' : '—')]));
        effort.disabled = !allowed.length;
      },
      el: h('div', { class: 'req-row' },
        h('div', { class: 'grow' }, label, picker.field), h('label', null, 'Provider', picker.provider), h('label', null, 'Effort', effort)),
    };
  }

  function addModel(start) {
    const clues = modelField(start?.spymaster ?? start), guesses = modelField(start?.operative);
    const says = h('p', { class: 'small muted req-says' });
    const split = h('input', { type: 'checkbox', checked: Boolean(start?.operative), onchange: () => {
      update();
      if (split.checked && !guesses.picker.value) guesses.picker.input.focus();
    } });
    const row = {
      focus: () => clues.picker.input.focus(),
      refresh: () => { clues.picker.refresh(); guesses.picker.refresh(); },
      /** Null until every model the team needs is chosen. */
      get value() {
        const a = clues.value, b = split.checked ? guesses.value : a;
        return a && b && teamOf(a, b);
      },
    };
    row.efforts = () => {
      clues.efforts();
      guesses.efforts();
      guesses.el.hidden = !split.checked;
      clues.label.textContent = split.checked ? 'Model giving clues' : 'Model';
      guesses.label.textContent = 'Model guessing';
    };
    // What this choice costs, right where it was made.
    row.explain = () => {
      const v = row.value, side = v && teamCost(v, measured, priceOf);
      says.classList.toggle('failed', Boolean(v && !side));
      says.classList.toggle('muted', !(v && !side));
      const about1 = (m) => {
        const price = priceOf(m);
        return [catalog.providers.find((p) => p.id === m.provider).name,
          price && `$${+price.input.toFixed(3)} in / $${+price.output.toFixed(3)} out per million tokens`].filter(Boolean).join(' · ');
      };
      const typed = clues.picker.text || (split.checked && guesses.picker.text);
      says.textContent = !v ? (!typed ? '' : split.checked && clues.value ? 'Choose the model that guesses.' : 'Choose a model from the list.')
        : !side ? 'No price is known for this team, so a run cannot be costed. Check the model id.'
        : [v.operative ? `Clues: ${about1(v.spymaster)}. Guesses: ${about1(v.operative)}` : about1(v),
          `about ${money(side.cost)} a game${side.clues ? ` (clues ${money(side.clues)}, guesses ${money(side.guesses)})` : ''}, ${BASIS[side.basis]}`].join(' · ');
    };
    if (rows.length > 0) {
      clues.el.append(h('button', { class: 'plain', type: 'button', 'aria-label': 'Remove this team',
        onclick: () => { rows.splice(rows.indexOf(row), 1); el.remove(); update(); } }, 'Remove'));
    }
    const el = h('div', { class: 'req-model' }, clues.el, guesses.el,
      h('label', { class: 'small req-split' }, split, ' Use a different model for guessing'), says);
    rows.push(row);
    modelBox.append(el);
  }

  const boards = h('select', { onchange: () => update() },
    [[1, 'first look'], [Math.ceil(boardsInSet / 2), 'provisional rating'], [boardsInSet, 'full rating']]
      .map(([n, what]) => h('option', { value: n, selected: n === boardsInSet }, `${n} board${n > 1 ? 's' : ''}: ${what}`)));

  // Runs on the visitor's own keys, when a server is there to play them.
  const ownKeys = SAA.ownKeysPanel?.({ measured, priceOf, evalSet: catalog.evalSet });
  const result = h('div', { class: 'card req-result', 'aria-live': 'polite' });
  const actions = h('div');

  function update() {
    for (const r of rows) { r.efforts(); r.explain(); }
    addBtn.hidden = rows.length >= MAX_MODELS || !rows.at(-1).value;
    const seen = new Set();
    const plan = {
      models: rows.map((r) => r.value).filter((m) => m && !seen.has(specOf(m)) && seen.add(specOf(m))),
      opponents: opponents.filter((o) => chosen.has(specOf(o)) && !seen.has(specOf(o))),
      boards: Number(boards.value),
    };
    remember({ models: plan.models, opponents: [...chosen], boards: plan.boards });
    against.textContent = plan.opponents.map((o) => o.label).join(', ') || 'nobody yet';
    const problem = !plan.models.length ? 'Pick a model to see what it would cost.'
      : !plan.opponents.length ? 'Pick at least one opponent.' : null;
    if (problem) {
      result.replaceChildren(h('p', { class: 'muted' }, problem));
      actions.replaceChildren();
      ownKeys?.update(null);
      return;
    }
    ownKeys?.update(plan);
    const total = runCost(plan, measured, priceOf);
    const text = costText(total);
    result.replaceChildren(...[
      h('p', { class: 'req-total' }, h('strong', null, text ? text[0].toUpperCase() + text.slice(1) : 'Cost unknown'), ` for ${total.games} games`),
      costCap(total) && h('p', null, h('strong', null, `Capped at ${capText(costCap(total))}. `),
        'The cost is added up after every game, at list price, and no new game starts if it could pass the cap. Games under way finish.'),
      ...(total.unknown.length ? [h('p', { class: 'failed' }, `No price is known for ${total.unknown.join(', ')}, so ${total.unknown.length > 1 ? 'their' : 'its'} side is not counted. Check the model id.`)] : []),
      h('details', null, h('summary', null, 'Cost by team'), h('div', { class: 'table-wrap' }, h('table', null,
        h('thead', null, h('tr', null, h('th', null, 'Team'), h('th', { class: 'num' }, 'Games'), h('th', { class: 'num' }, '$/game'), h('th', { class: 'num' }, 'Cost'), h('th', null, 'Based on'))),
        h('tbody', null, total.rows.map((r) => h('tr', null,
          h('td', { class: 'mono' }, r.spec), h('td', { class: 'num' }, r.games),
          h('td', { class: 'num' }, r.side ? money(r.side.cost) : '—'),
          h('td', { class: 'num' }, r.side ? about(r.side.cost * r.games) : '—'),
          h('td', { class: 'small muted' }, r.side ? BASIS[r.side.basis] : 'no known price')))))),
        h('p', { class: 'muted small' }, 'List prices for both teams’ tokens. How long a model thinks varies a lot, so a model that has never played can land anywhere in the range.'))].filter(Boolean));
    actions.replaceChildren(
      h('p', null, h('a', { class: 'button', href: issueUrl(plan, total), rel: 'noopener' }, 'Request this run on GitHub')),
      h('p', { class: 'muted small' }, 'Opens an issue with these details filled in, for you to review and submit. The maintainer decides which runs to play.'),
      h('details', null, h('summary', null, 'Play it yourself'),
        h('p', { class: 'small' }, 'With a checkout of ', h('a', { href: REPO, rel: 'noopener' }, 'the repository'), ' and your own API keys in the environment, this plays the same games on your machine. The results are yours to keep; only games the arena runs itself appear on this site.'),
        h('pre', { class: 'mono small' }, command(plan, catalog.evalSet, costCap(total)))));
  }

  for (const m of kept?.models.length ? kept.models : [null]) addModel(m);
  if (kept) boards.value = String(kept.boards);
  if (!boards.value) boards.value = String(boardsInSet);
  update();
  // The page works at once; the longer list arrives behind it.
  openRouterModels().then((extra) => {
    models = mergeModels(catalog.models, extra);
    for (const r of rows) r.refresh();
    update();
  });

  return h('div', { class: 'request' },
    h('h1', null, 'Request a run', h('span', { class: 'badge' }, 'Beta')),
    h('p', { class: 'muted' }, 'This feature is in beta: costs are estimates, and a request may not be played.'),
    modelBox, h('p', null, addBtn),
    h('div', { class: 'req-against' }, h('strong', null, 'Plays against '), against,
      h('details', null, h('summary', null, 'Change opponents'),
        h('p', { class: 'muted small' }, `Teams already on the ${version.title} leaderboard. One gives a new model a rating; a second makes it much more reliable.`),
        h('div', { class: 'req-opponents' }, opponents.map((o) => {
          const spec = specOf(o);
          return h('label', null, h('input', { type: 'checkbox', checked: chosen.has(spec),
            onchange: (e) => { e.target.checked ? chosen.add(spec) : chosen.delete(spec); update(); } }),
            ` ${o.label} `, h('span', { class: 'muted small' }, `${SAA.fmt.elo(o.elo)} Elo, ${money(o.costPerGame)}/game`));
        })))),
    h('p', null, h('label', null, h('strong', null, 'On '), boards), h('span', { class: 'muted small' }, ' Each board is played twice, sides swapped.')),
    result, actions, ownKeys?.el,
    h('p', { class: 'muted small' }, 'Model suggestions and some prices are loaded from OpenRouter’s public list when you open this page.'));
};
})();
