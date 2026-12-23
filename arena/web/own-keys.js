// "Run it now with your own keys", on the Request a run page.
//
// Shown only when the index names a community-runs server (`runServer`) and
// that server says it is switched on. See eval/src/arena/server.dart.
//
// KEYS. They live in the password fields and in the one request that starts
// the run. They are never stored, logged or put in a URL, and the fields are
// emptied as soon as the request is sent.
//
// SIGN-IN is a redirect to Google and back, not Google's button script: a page
// that takes API keys runs no script but its own. The token stays in memory,
// so a reload signs the visitor out.
'use strict';

(() => {
const { h } = SAA;
const POLL_MS = 15000;
let signedIn = null; // {token, expires}

/** A Google ID token's claims, or null. The SERVER verifies the token. */
function claims(token) {
  try {
    return JSON.parse(atob(token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/')));
  } catch {
    return null;
  }
}

/**
 * Accepts Google's reply only if this browser asked for it: `state` and
 * `nonce` must be the ones kept in this tab. Returns {token, expires} or null.
 */
function acceptSignIn(reply, kept) {
  const token = reply?.get('id_token'), c = token && claims(token);
  if (!c || !kept?.state || reply.get('state') !== kept.state || c.nonce !== kept.nonce) return null;
  return { token, expires: c.exp * 1000 };
}

function signInUrl(clientId, origin, kept) {
  return `https://accounts.google.com/o/oauth2/v2/auth?${new URLSearchParams({
    client_id: clientId, redirect_uri: `${origin}/`, response_type: 'id_token',
    scope: 'openid email', state: kept.state, nonce: kept.nonce, prompt: 'select_account',
  })}`;
}

/** The plan the server will play: its reference opponent is always included. */
function serverPlan(plan, reference) {
  const specs = [...plan.models, ...plan.opponents].map(SAA.specOf);
  if (!reference || specs.includes(reference)) return plan;
  const [, provider, model, effort] = reference.match(/^([^:]+):([^@]+)(?:@(.+))?$/);
  return { ...plan, opponents: [...plan.opponents, { provider, model, effort: effort || null }] };
}

/** Every key a run needs: provider id -> the teams it pays for. */
function keysFor(plan) {
  const keys = new Map();
  for (const t of [...plan.models, ...plan.opponents]) {
    // A mixed team can need two keys; one whose models share a provider, one.
    for (const id of new Set(SAA.rolesOf(t).map((m) => m.provider))) keys.set(id, [...(keys.get(id) || []), t]);
  }
  return keys;
}
const teamName = (t) => t.label || [...new Set(SAA.rolesOf(t))].map((m) => [m.model, m.effort].filter(Boolean).join(' · ')).join(' + ');

Object.assign(SAA, { acceptSignIn, signInUrl, serverPlan, keysFor });

const KEPT = 'saa.signin';
function takeReply() {
  if (!SAA.signInReply) return;
  let kept = null;
  try { kept = JSON.parse(sessionStorage.getItem(KEPT)); } catch { /* no reply will match */ }
  sessionStorage.removeItem(KEPT);
  signedIn = acceptSignIn(SAA.signInReply, kept);
  SAA.signInReply = null;
}

SAA.ownKeysPanel = ({ measured, priceOf, evalSet }) => {
  const server = SAA.site.runServer;
  if (!server) return null;
  takeReply();
  const el = h('section', { hidden: true });
  const fields = new Map(); // provider id -> password input, kept across updates
  const status = h('p', { 'aria-live': 'polite' });
  const link = h('p'); // to the run's GitHub issue, once it has one
  let config = null, plan = null, busy = false;

  const names = () => new Map(config.providers.map((p) => [p.id, p.name]));
  const field = (id) => {
    if (!fields.has(id)) {
      fields.set(id, h('input', { type: 'password', autocomplete: 'off', spellcheck: 'false', maxlength: 512 }));
    }
    return fields.get(id);
  };

  function signIn() {
    const random = () => [...crypto.getRandomValues(new Uint8Array(16))].map((b) => b.toString(16).padStart(2, '0')).join('');
    const kept = { state: random(), nonce: random() };
    sessionStorage.setItem(KEPT, JSON.stringify(kept));
    location.assign(signInUrl(config.googleClientId, location.origin, kept));
  }

  async function follow(runId) {
    while (el.isConnected) {
      await new Promise((r) => setTimeout(r, POLL_MS));
      let run;
      try {
        const res = await fetch(`${server}/api/runs/${encodeURIComponent(runId)}`);
        if (res.status === 404) { status.textContent = `The server no longer knows run ${runId}.`; return; }
        run = await res.json();
      } catch { continue; } // a dropped connection does not stop the run
      if (run.status === 'running') continue;
      status.textContent = run.status === 'finished'
        ? `Run ${runId} is finished. Its games are checked, then published here, usually within a few hours.`
        : `Run ${runId} failed. Check that each key is valid, has credit, and can use the model you picked.`;
      return;
    }
  }

  async function start(full, needed, cap) {
    busy = true;
    const body = JSON.stringify({
      idToken: signedIn.token, evalSet, boards: full.boards, maxCost: cap,
      teams: full.models.map(SAA.specOf), opponents: full.opponents.map(SAA.specOf),
      credentials: Object.fromEntries(needed.map((id) => [id, field(id).value.trim()])),
    });
    for (const input of fields.values()) input.value = '';
    status.className = '';
    status.textContent = 'Starting…';
    link.replaceChildren();
    draw();
    try {
      const res = await fetch(`${server}/api/runs`, {
        method: 'POST', headers: { 'Content-Type': 'application/json' }, credentials: 'omit', body,
      });
      const reply = await res.json();
      if (!res.ok) throw new Error(reply.error || `HTTP ${res.status}`);
      const issue = /^https:\/\/github\.com\//.test(reply.issueUrl || '') && reply.issueUrl;
      link.replaceChildren(...(issue ? [
        h('a', { href: issue, target: '_blank', rel: 'noopener' }, 'Follow it on GitHub'),
        '. Progress and results are posted there. Keep the link, or subscribe on that page to get emails.'] : []));
      status.textContent = `Run ${reply.runId} has started: ${reply.games} games. You can close this page${issue ? '.' : '; keep the run id to ask about it later.'}`;
      follow(reply.runId);
    } catch (e) {
      status.className = 'failed';
      status.textContent = `The run did not start: ${e.message}`;
    }
    busy = false;
    draw();
  }

  function draw() {
    if (!config) return;
    const head = [h('h2', null, 'Run it now with your own keys'),
      h('p', { class: 'small' }, 'The arena plays the games on your API keys, and your providers bill you directly. The games are checked, then published here for everyone, marked as a community run.')];
    if (!plan) return el.replaceChildren(...head, h('p', { class: 'muted' }, 'Pick a model first.'), status, link);
    const full = serverPlan(plan, config.referenceTeam);
    const keys = keysFor(full), label = names();
    if (!signedIn || signedIn.expires < Date.now()) {
      return el.replaceChildren(...head,
        h('p', null, 'You will need an API key from ', h('strong', null, [...keys.keys()].map((id) => label.get(id) ?? id).join(', ')),
          keys.size > 1 ? ': one for every provider in the run, opponents included. To need fewer, change the opponents above.' : '.'),
        h('p', null, h('button', { class: 'plain', type: 'button', onclick: signIn }, 'Sign in with Google')),
        h('p', { class: 'muted small' }, `Signing in limits each person to ${config.runsPerDay} runs a day. Your choices above are kept.`), status, link);
    }
    const total = SAA.runCost(full, measured, priceOf);
    const problem = total.games > config.maxGames
      ? `That is ${total.games} games; a run may have at most ${config.maxGames}. Pick fewer opponents or boards.` : null;
    const cap = SAA.costCap(total);
    if (problem) return el.replaceChildren(...head, h('p', { class: 'failed' }, problem), status, link);

    if (!cap) {
      return el.replaceChildren(...head, h('p', { class: 'failed' },
        `No price is known for ${total.unknown.join(', ')}, so the cost cannot be capped. Check the model id.`), status, link);
    }
    const needed = [...keys.keys()];
    const agree = h('input', { type: 'checkbox' });
    const go = h('button', { class: 'plain', type: 'button', disabled: true, onclick: () => start(full, needed, cap) }, 'Start the run');
    const ready = () => { go.disabled = busy || !agree.checked || needed.some((id) => !field(id).value.trim()); };
    agree.addEventListener('change', ready);
    const cost = SAA.costText(total);
    el.replaceChildren(...head,
      ...(full === plan ? [] : [h('p', { class: 'small' }, `Every run also plays ${config.referenceTeam}, so that ratings stay comparable. It is included in the cost below.`)]),
      h('div', { class: 'req-row' }, needed.map((id) => {
        const input = field(id);
        input.oninput = ready;
        return h('label', { class: 'grow' }, `${label.get(id) ?? id} API key`, input,
          h('span', { class: 'small' }, `Pays for ${keys.get(id).map(teamName).join(', ')}`));
      })),
      h('p', { class: 'muted small' }, 'Every key is checked with its provider before anything is played. Make a new key with a spending limit, and delete it when the run is done. Your keys go to the arena’s server over HTTPS, are held in memory while the games are played, and are not stored. Your email address is kept with the run, where only the maintainer can see it. A public GitHub issue follows the run; it does not name you.'),
      h('p', null, h('label', null, agree, ` I expect to pay ${cost} for ${total.games} games, capped at ${SAA.capText(cap)} at list price. Games under way when the cap is reached still finish.`)),
      h('p', null, go), status, link);
    ready();
  }

  fetch(`${server}/api/config`, { credentials: 'omit' })
    .then((r) => (r.ok ? r.json() : Promise.reject(new Error(`HTTP ${r.status}`))))
    .then((c) => { if (c.enabled) { config = c; el.hidden = false; draw(); } })
    .catch(() => {}); // no server, no offer: the GitHub route is still there

  return { el, update(next) { plan = next; draw(); } };
};
})();
