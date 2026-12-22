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

const specOf = (t) => {
  const effort = effortOf(t);
  return `${t.provider}:${t.model}${effort ? `@${effort}` : ''}`;
};

/** Hosted single-model teams of `version` whose tokens and cost are known. */
function measuredTeams(version) {
  const board = version.leaderboards[version.evalSets[0]?.id];
  const usage = new Map((version.spend?.configs || []).map((c) => [c.config, c]));
  return (board?.teams || []).flatMap((t) => {
    const team = version.teams[t.team], config = version.configs[team?.spymaster];
    if (!config || team.mixed || config.selfHosted || config.ranked === false) return [];
    const used = usage.get(team.spymaster);
    if (t.costPerGame == null || !t.outputTokensPerGame || !used?.games) return [];
    return [{
      id: t.team, label: t.label, elo: t.elo, costPerGame: t.costPerGame,
      // Records from before the registry carry no `provider` but Anthropic's.
      provider: config.provider || 'anthropic', model: config.model,
      effort: config.effort || config.reasoningEffort || null,
      maxTokens: config.maxTokens,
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
  if (pool.length < 2) { pool = measured; basis = 'all'; }
  if (!pool.length) return null;
  const input = median(pool.map((m) => m.input)), outs = pool.map(scaled);
  return { cost: at(input, median(outs)), low: at(input, Math.min(...outs)), high: at(input, Math.max(...outs)), basis };
}

/**
 * The whole run: every model meets every opponent on every board, twice.
 * `unknown` lists teams with no price; the totals leave their side out.
 */
function runCost({ models, opponents, boards }, measured, priceOf) {
  const rows = [
    ...models.map((t) => ({ team: t, games: opponents.length * boards * 2 })),
    ...opponents.map((t) => ({ team: t, games: models.length * boards * 2, opponent: true })),
  ].map((r) => ({ ...r, spec: specOf(r.team), side: sideCost(r.team, measured, priceOf(r.team)) }));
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
    const entry = { input, output, efforts: m.reasoning.supported_efforts || ['low', 'medium', 'high'], unverifiedPrice: true };
    const [maker, name] = m.id.split('/');
    const direct = {
      openai: name, google: name,
      // OpenRouter writes claude-opus-5.6 where Anthropic writes claude-opus-5-6.
      anthropic: name?.replace(/\./g, '-'),
    }[maker];
    return [{ provider: 'openrouter', model: m.id, ...entry },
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

Object.assign(SAA, { measuredTeams, sideCost, runCost, costText, costCap, capText, fromOpenRouter, mergeModels, specOf });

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

const BASIS = {
  measured: 'measured: this team’s own average',
  effort: 'estimated from this model at another effort',
  provider: 'estimated from other models of this provider',
  all: 'estimated from all teams',
};

/** The issue form, filled in. Field names are the ids in team-request.yml. */
function issueUrl(plan, total) {
  const q = new URLSearchParams({
    template: 'team-request.yml',
    title: `[run]: ${plan.models.map((m) => m.model).join(', ')}`,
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
  const chosen = new Set(opponents.filter((o) => suggested.has(specOf(o))).map(specOf));
  if (!chosen.size && opponents.length) chosen.add(specOf(opponents[0]));

  const rows = [];
  const modelBox = h('div', { class: 'req-models' });
  const addBtn = h('button', { class: 'plain', type: 'button', onclick: () => { addModel(); update(); } }, 'Add another model');

  function addModel() {
    const n = rows.length + 1, listId = `req-list-${Date.now()}-${n}`;
    const provider = h('select', null, catalog.providers.map((p) => h('option', { value: p.id }, p.name)));
    const model = h('input', { type: 'text', list: listId, autocomplete: 'off', autocapitalize: 'off', spellcheck: 'false', maxlength: 100, placeholder: 'Search or type a model id' });
    const effort = h('select');
    const list = h('datalist', { id: listId });
    const row = { get value() { return { provider: provider.value, model: model.value.trim(), effort: effort.value || null }; } };
    row.fill = () => {
      list.replaceChildren(...[...models.values()].filter((m) => m.provider === provider.value)
        .sort((a, b) => a.model.localeCompare(b.model))
        .map((m) => h('option', { value: m.model }, `$${+m.input.toFixed(3)} in / $${+m.output.toFixed(3)} out per million tokens`)));
    };
    row.efforts = () => {
      const v = row.value, known = priceOf(v)?.efforts;
      const allowed = noEffort(v.provider, v.model) ? []
        : catalog.providers.find((p) => p.id === v.provider).efforts.filter((e) => !known || known.includes(e));
      const keep = allowed.includes(effort.value) ? effort.value
        : ['medium', 'high'].find((e) => allowed.includes(e)) ?? allowed[0];
      effort.replaceChildren(...(allowed.length ? allowed.map((e) => h('option', { value: e, selected: e === keep }, e)) : [h('option', { value: '' }, 'no setting')]));
      effort.disabled = !allowed.length;
    };
    const el = h('div', { class: 'req-row' },
      h('label', null, 'Provider', provider), h('label', { class: 'grow' }, 'Model', model, list), h('label', null, 'Effort', effort),
      n > 1 && h('button', { class: 'plain', type: 'button', 'aria-label': 'Remove this model',
        onclick: () => { rows.splice(rows.indexOf(row), 1); el.remove(); update(); } }, 'Remove'));
    provider.addEventListener('change', () => { model.value = ''; row.fill(); update(); });
    model.addEventListener('input', update);
    effort.addEventListener('change', update);
    rows.push(row);
    modelBox.append(el);
    row.fill();
  }

  const boards = h('select', { onchange: () => update() },
    [[1, 'first look'], [Math.ceil(boardsInSet / 2), 'provisional rating'], [boardsInSet, 'full rating']]
      .map(([n, what]) => h('option', { value: n, selected: n === boardsInSet }, `${n} board${n > 1 ? 's' : ''}: ${what}`)));

  // Runs on the visitor's own keys, when a server is there to play them.
  const ownKeys = SAA.ownKeysPanel?.({ measured, priceOf, evalSet: catalog.evalSet });
  const result = h('div', { class: 'card req-result', 'aria-live': 'polite' });
  const actions = h('div');

  function update() {
    for (const r of rows) r.efforts();
    addBtn.hidden = rows.length >= MAX_MODELS;
    const seen = new Set();
    const plan = {
      models: rows.map((r) => r.value).filter((m) => m.model && !seen.has(specOf(m)) && seen.add(specOf(m))),
      opponents: opponents.filter((o) => chosen.has(specOf(o)) && !seen.has(specOf(o))),
      boards: Number(boards.value),
    };
    const bad = plan.models.find((m) => !/^[A-Za-z0-9][A-Za-z0-9._/:-]{0,99}$/.test(m.model));
    const problem = bad ? 'A model id may use only letters, digits and . _ / : -'
      : !plan.models.length ? 'Pick a model to see what it would cost.'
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
      h('div', { class: 'table-wrap' }, h('table', null,
        h('thead', null, h('tr', null, h('th', null, 'Team'), h('th', { class: 'num' }, 'Games'), h('th', { class: 'num' }, '$/game'), h('th', { class: 'num' }, 'Cost'), h('th', null, 'Based on'))),
        h('tbody', null, total.rows.map((r) => h('tr', null,
          h('td', { class: 'mono' }, r.spec), h('td', { class: 'num' }, r.games),
          h('td', { class: 'num' }, r.side ? money(r.side.cost) : '—'),
          h('td', { class: 'num' }, r.side ? about(r.side.cost * r.games) : '—'),
          h('td', { class: 'small muted' }, r.side ? BASIS[r.side.basis] : 'no known price')))))),
      h('p', { class: 'muted small' }, 'List prices for both teams’ tokens. How long a model thinks varies a lot, so a model that has never played can land anywhere in the range.')].filter(Boolean));
    actions.replaceChildren(
      h('p', null, h('a', { class: 'button', href: issueUrl(plan, total), rel: 'noopener' }, 'Request this run on GitHub')),
      h('p', { class: 'muted small' }, 'Opens an issue with these details filled in, for you to review and submit. The maintainer decides which runs to play.'),
      h('details', null, h('summary', null, 'Play it yourself'),
        h('p', { class: 'small' }, 'With a checkout of ', h('a', { href: REPO, rel: 'noopener' }, 'the repository'), ' and your own API keys in the environment, this plays the same games on your machine. The results are yours to keep; only games the arena runs itself appear on this site.'),
        h('pre', { class: 'mono small' }, command(plan, catalog.evalSet, costCap(total)))));
  }

  addModel();
  update();
  // The page works at once; the longer list arrives behind it.
  openRouterModels().then((extra) => {
    models = mergeModels(catalog.models, extra);
    for (const r of rows) r.fill();
    update();
  });

  return h('div', { class: 'request' },
    h('h1', null, 'Request a run', h('span', { class: 'badge' }, 'Beta')),
    h('p', { class: 'muted' }, 'This feature is in beta: costs are estimates, and a request may not be played.'),
    h('p', null, 'Choose a model and who it should play, and see what the games would cost.'),
    h('h2', null, 'Models'), modelBox, addBtn,
    h('h2', null, 'Opponents'),
    h('p', { class: 'muted small' }, `Teams already on the ${version.title} leaderboard. A new model needs at least one opponent to get a rating, and a second makes it much more reliable.`),
    h('div', { class: 'req-opponents' }, opponents.map((o) => {
      const spec = specOf(o);
      return h('label', null, h('input', { type: 'checkbox', checked: chosen.has(spec),
        onchange: (e) => { e.target.checked ? chosen.add(spec) : chosen.delete(spec); update(); } }),
        ` ${o.label} `, h('span', { class: 'muted small' }, `${SAA.fmt.elo(o.elo)} Elo, ${money(o.costPerGame)}/game`));
    })),
    h('h2', null, 'Boards'), h('label', null, 'Each board is played twice, sides swapped. ', boards),
    h('h2', null, 'Expected cost'), result, actions, ownKeys?.el,
    h('p', { class: 'muted small' }, 'Model suggestions and some prices are loaded from OpenRouter’s public list when you open this page.'));
};
})();
