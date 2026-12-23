// The maintainer's list of runs. Private: see eval/src/arena/admin_runs.dart.
//
// The page can only read. Withdrawing a run changes the public results, so it
// is done by the publish workflow, under the maintainer's own GitHub sign-in;
// this page writes the command.
'use strict';

(() => {
const REPO = 'funkmesh/secret-agent-arena';
const STATES = {
  published: 'Published', waiting: 'Waiting to publish', held: 'Held for review', withdrawn: 'Withdrawn',
};
const SOURCES = { maintainer: 'Maintainer', request: 'GitHub request', 'own-keys': 'Own keys' };

/** Everything reaches the page as text, never as markup. */
function h(tag, attrs, ...children) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v == null || v === false) continue;
    if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else el.setAttribute(k, v === true ? '' : String(v));
  }
  el.append(...children.flat(Infinity).filter((c) => c != null && c !== false));
  return el;
}
const date = (iso) => (Number.isNaN(Date.parse(iso)) ? '' : new Date(iso).toISOString().slice(0, 16).replace('T', ' '));
const source = (r) => r.origin?.kind || 'maintainer';
const person = (r) => (r.requester?.login && `@${r.requester.login}`) || r.requester?.subject || r.origin?.by || (source(r) === 'maintainer' ? 'Maintainer' : 'Unknown');
const quote = (s) => `'${s.replace(/'/g, `'\\''`)}'`;

const root = document.getElementById('admin');
const view = { text: '', state: '', source: '', picked: new Set(), reason: '' };
let data;

function command(action, ids) {
  return `gh workflow run arena-publish.yml -R ${REPO} --ref main -f ${action}=${ids.join(',')}` +
    (action === 'withdraw' && view.reason.trim() ? ` -f reason=${quote(view.reason.trim())}` : '');
}

function select(label, key, options) {
  return h('select', { 'aria-label': label, onchange: (e) => { view[key] = e.target.value; draw(); } },
    h('option', { value: '' }, label),
    Object.entries(options).map(([v, name]) => h('option', { value: v, selected: view[key] === v }, name)));
}

function actionCard(action, title, ids, note) {
  const pre = h('pre', { class: 'mono' }, command(action, ids));
  const copy = h('button', { class: 'plain', type: 'button', onclick: async () => {
    try {
      await navigator.clipboard.writeText(pre.textContent);
      copy.textContent = 'Copied';
    } catch { copy.textContent = 'Select the text to copy it'; }
  } }, 'Copy command');
  return h('div', { class: 'card admin-act' },
    h('strong', null, title), h('p', { class: 'small muted' }, note),
    action === 'withdraw' && h('label', { class: 'small' }, 'Reason (shown publicly on the site)',
      h('input', { type: 'text', maxlength: 300, value: view.reason, oninput: (e) => { view.reason = e.target.value; pre.textContent = command(action, ids); } })),
    pre, copy);
}

const list = h('div');
function draw() {
  const words = view.text.trim().toLowerCase();
  const rows = data.runs.filter((r) =>
    (!view.state || r.state === view.state) && (!view.source || source(r) === view.source) &&
    (!words || [r.runId, person(r), ...(r.teams || [])].join(' ').toLowerCase().includes(words)));
  // Only what is on screen can be acted on: a filter must not hide a pick.
  const picked = rows.filter((r) => view.picked.has(r.runId));
  const ids = (states) => picked.filter((r) => states.includes(r.state)).map((r) => r.runId);
  const live = ids(['published']), gone = ids(['withdrawn']);
  const canPick = rows.filter((r) => ['published', 'withdrawn'].includes(r.state));
  const pick = (r, on) => (on ? view.picked.add(r.runId) : view.picked.delete(r.runId));

  const cost = (r) => (r.cost == null ? '—' : `${r.costPartial ? '≥ ' : ''}$${r.cost.toFixed(2)}`);
  // Redrawing replaces the box just ticked; keep the keyboard where it was.
  const focused = document.activeElement?.getAttribute('aria-label');
  list.replaceChildren(...[
    h('p', { class: 'muted small' }, `${rows.length} of ${data.runs.length} runs.`),
    live.length > 0 && actionCard('withdraw', `Withdraw ${live.length} run(s)`, live,
      'Takes them out of every result. Nothing is deleted, and they can be restored.'),
    gone.length > 0 && actionCard('restore', `Restore ${gone.length} run(s)`, gone, 'Puts them back exactly as they were.'),
    h('div', { class: 'table-wrap' }, h('table', null,
      h('thead', null, h('tr', null,
        h('th', null, h('input', { type: 'checkbox', 'aria-label': 'Select every run shown', checked: canPick.length > 0 && canPick.every((r) => view.picked.has(r.runId)),
          onchange: (e) => { canPick.forEach((r) => pick(r, e.target.checked)); draw(); } })),
        ['Run', 'Started (UTC)', 'Requested by', 'Source', 'State'].map((t) => h('th', null, t)),
        ['Games', 'List cost', 'Cap'].map((t) => h('th', { class: 'num' }, t)), h('th', null, 'Teams'))),
      h('tbody', null, rows.map((r) => h('tr', null,
        h('td', null, canPick.includes(r) && h('input', { type: 'checkbox', 'aria-label': `Select ${r.runId}`, checked: view.picked.has(r.runId),
          onchange: (e) => { pick(r, e.target.checked); draw(); } })),
        h('td', { class: 'mono' }, r.state === 'published' && !r.positions
          ? h('a', { href: `/#/${encodeURIComponent(r.version)}/games?run=${encodeURIComponent(r.runId)}` }, r.runId) : r.runId),
        h('td', { class: 'small muted' }, date(r.startedAt)),
        h('td', null, h('button', { class: 'link', type: 'button', title: 'Show only this person’s runs',
          onclick: () => { view.text = person(r); search.value = view.text; draw(); } }, person(r))),
        h('td', null, r.origin?.issue
          ? h('a', { href: `https://github.com/${REPO}/issues/${r.origin.issue}`, rel: 'noopener' }, `${SOURCES[source(r)]} #${r.origin.issue}`) : SOURCES[source(r)]),
        h('td', null, h('span', { class: `badge${['held', 'withdrawn'].includes(r.state) ? ' warn' : ''}` }, STATES[r.state]),
          r.why && h('div', { class: 'small muted' }, r.why)),
        h('td', { class: 'num' }, r.positions ? 'positions' : r.games ?? '—'), h('td', { class: 'num' }, cost(r)),
        h('td', { class: 'num' }, r.maxCost == null ? '—' : `$${Number(r.maxCost).toFixed(2)}`),
        h('td', { class: 'small teams' }, (r.teams || []).join(' · '))))))),
  ].filter(Boolean));
  if (focused && !document.activeElement?.closest('.filters')) {
    list.querySelector(`[aria-label="${CSS.escape(focused)}"]`)?.focus();
  }
}

const search = h('input', { type: 'search', placeholder: 'Run, person or team', 'aria-label': 'Search runs',
  oninput: (e) => { view.text = e.target.value; draw(); } });

(async () => {
  try {
    const res = await fetch('/admin/runs.json', { cache: 'no-store' });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    data = await res.json();
  } catch (e) {
    root.replaceChildren(h('h1', null, 'Runs'), h('p', { class: 'failed' }, `Could not load the list (${e.message}). `,
      h('a', { href: '/.auth/login/github?post_login_redirect_uri=/admin/' }, 'Sign in again')));
    return;
  }
  const people = new Set(data.runs.filter((r) => source(r) !== 'maintainer').map(person));
  root.replaceChildren(
    h('div', { class: 'admin-top' }, h('h1', null, 'Runs'),
      h('span', { class: 'small' }, h('a', { href: '/' }, 'Public site'), ' · ', h('a', { href: '/.auth/logout?post_logout_redirect_uri=/' }, 'Sign out'))),
    h('p', { class: 'muted small' }, `Private: this page shows who asked for each run. Built ${date(data.generatedAt)} UTC, at the last publish. ` +
      `${data.runs.filter((r) => source(r) !== 'maintainer').length} run(s) asked for by ${people.size} other people.`),
    h('div', { class: 'filters' }, search, select('All states', 'state', STATES), select('All sources', 'source', SOURCES)),
    list);
  draw();
})();
})();
