// "Run it now with your own keys", on the Request a run page.
//
// Shown only when the index names a community-runs server (`runServer`) and
// that server says it is switched on. See eval/src/arena/server.dart.
//
// KEYS. They live in the password fields and in the one request that starts
// the run. They are never stored, logged or put in a URL, and the fields are
// emptied as soon as the request is sent.
//
// SIGN-IN is a redirect to GitHub and back: a page that takes API keys runs no
// script but its own. The server turns GitHub's one-time code into a session,
// which stays in memory, so a reload signs the visitor out.
'use strict';

(() => {
const { h } = SAA;
const POLL_MS = 15000;
let signedIn = null; // {session, login, expires}
let reply = null; // {code, verifier}, back from GitHub and not yet used

/**
 * Accepts GitHub's reply only if this tab asked for it: `state` must be the
 * one kept here. Returns {code, verifier} or null.
 */
function acceptSignIn(answer, kept) {
  const code = answer?.get('code');
  if (!code || !kept?.state || answer.get('state') !== kept.state) return null;
  return { code, verifier: kept.verifier };
}

const base64url = (bytes) => btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

/** No `scope`: the public profile and nothing else. */
async function signInUrl(clientId, origin, kept) {
  const hash = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(kept.verifier));
  return `https://github.com/login/oauth/authorize?${new URLSearchParams({
    client_id: clientId, redirect_uri: `${origin}/`, state: kept.state,
    code_challenge: base64url(new Uint8Array(hash)), code_challenge_method: 'S256',
  })}`;
}

/** The plan the server will play: its reference opponent is always included. */
function serverPlan(plan, reference) {
  const specs = [...plan.models, ...plan.opponents].map(SAA.specOf);
  if (!reference || specs.includes(reference)) return plan;
  const [, provider, model, effort] = reference.match(/^([^:]+):([^@]+)(?:@(.+))?$/);
  return { ...plan, opponents: [...plan.opponents, { provider, model, effort: effort || null }] };
}

/** Every key a run needs: provider id -> what it pays for, in words. */
function keysFor(plan) {
  const keys = new Map();
  const add = (id, what) => keys.set(id, [...(keys.get(id) || []), what]);
  for (const t of [...plan.models, ...plan.opponents]) {
    const [clues, guesses] = SAA.rolesOf(t);
    if (clues.provider === guesses.provider) add(clues.provider, SAA.teamName(t));
    else {
      add(clues.provider, `${SAA.teamName(clues)} (clues)`);
      add(guesses.provider, `${SAA.teamName(guesses)} (guesses)`);
    }
  }
  return keys;
}

Object.assign(SAA, { acceptSignIn, signInUrl, serverPlan, keysFor });

const KEPT = 'saa.signin';
function takeReply() {
  if (!SAA.signInReply) return;
  let kept = null;
  try { kept = JSON.parse(sessionStorage.getItem(KEPT)); } catch { /* no reply will match */ }
  sessionStorage.removeItem(KEPT);
  reply = acceptSignIn(SAA.signInReply, kept);
  SAA.signInReply = null;
}

/** `onReady(signingIn)`: the server is on; is the visitor back from signing in? */
SAA.ownKeysPanel = ({ measured, priceOf, evalSet, onReady }) => {
  const server = SAA.site.runServer;
  if (!server) return null;
  takeReply();
  const el = h('div', { hidden: true });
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

  async function signIn() {
    const random = () => base64url(crypto.getRandomValues(new Uint8Array(32)));
    const kept = { state: random(), verifier: random() };
    sessionStorage.setItem(KEPT, JSON.stringify(kept));
    location.assign(await signInUrl(config.githubClientId, location.origin, kept));
  }

  const post = async (path, body) => {
    const res = await fetch(`${server}${path}`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, credentials: 'omit', body,
    });
    const answer = await res.json();
    if (res.status === 401) signedIn = null;
    if (!res.ok) throw new Error(answer.error || `HTTP ${res.status}`);
    return answer;
  };

  /** Back from GitHub: the code works once. */
  async function finishSignIn() {
    const body = JSON.stringify(reply);
    reply = null;
    status.textContent = 'Signing you in…';
    try {
      signedIn = await post('/api/session', body);
      status.textContent = '';
    } catch (e) {
      status.className = 'failed';
      status.textContent = `You are not signed in: ${e.message}`;
    }
    draw();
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
      session: signedIn.session, evalSet, boards: full.boards, maxCost: cap,
      teams: full.models.map(SAA.specOf), opponents: full.opponents.map(SAA.specOf),
      credentials: Object.fromEntries(needed.map((id) => [id, field(id).value.trim()])),
    });
    for (const input of fields.values()) input.value = '';
    status.className = '';
    status.textContent = 'Starting…';
    link.replaceChildren();
    draw();
    try {
      const run = await post('/api/runs', body);
      const issue = /^https:\/\/github\.com\//.test(run.issueUrl || '') && run.issueUrl;
      link.replaceChildren(...(issue ? [
        h('a', { href: issue, target: '_blank', rel: 'noopener' }, 'Follow it on GitHub'),
        '. Progress and results are posted there, and GitHub notifies you.'] : []));
      status.textContent = `Run ${run.runId} has started: ${run.games} games. You can close this page${issue ? '.' : '; keep the run id to ask about it later.'}`;
      follow(run.runId);
    } catch (e) {
      status.className = 'failed';
      status.textContent = `The run did not start: ${e.message}`;
    }
    busy = false;
    draw();
  }

  function draw() {
    if (!config) return;
    const head = [
      h('p', null, 'The arena plays the games on your API keys, and your providers bill you directly. The games are checked, then published here for everyone, marked as a community run.')];
    if (!plan) return el.replaceChildren(...head, h('p', { class: 'muted' }, 'Pick the teams first.'), status, link);
    const full = serverPlan(plan, config.referenceTeam);
    const keys = keysFor(full), label = names();
    if (!signedIn || signedIn.expires < Date.now()) {
      return el.replaceChildren(...head,
        h('p', null, 'You will need an API key from ', h('strong', null, [...keys.keys()].map((id) => label.get(id) ?? id).join(', ')),
          keys.size > 1 ? ': one for every provider in the run, opponents included. To need fewer, change the opponents above.' : '.'),
        h('p', null, h('button', { class: 'button', type: 'button', onclick: signIn }, 'Sign in with GitHub')),
        h('p', { class: 'muted small' }, `It shares only your public profile, and is how each person is kept to ${config.runsPerDay} runs a day. Your choices above are kept.`), status, link);
    }
    const total = SAA.runCost(full, measured, priceOf);
    const problem = total.games > config.maxGames
      ? `That is ${total.games} games; a run may have at most ${config.maxGames}. Pick fewer opponents or games.` : null;
    const cap = SAA.costCap(total);
    if (problem) return el.replaceChildren(...head, h('p', { class: 'failed' }, problem), status, link);

    if (!cap) {
      return el.replaceChildren(...head, h('p', { class: 'failed' },
        `No price is known for ${total.unknown.join(', ')}, so the cost cannot be capped. Check the model id.`), status, link);
    }
    const needed = [...keys.keys()];
    const agree = h('input', { type: 'checkbox' });
    const go = h('button', { class: 'button', type: 'button', disabled: true, onclick: () => start(full, needed, cap) }, 'Start the run');
    const ready = () => { go.disabled = busy || !agree.checked || needed.some((id) => !field(id).value.trim()); };
    agree.addEventListener('change', ready);
    const cost = SAA.costText(total);
    el.replaceChildren(...head,
      ...(full === plan ? [] : [h('p', { class: 'small' }, `Your team also plays ${SAA.teamName(full.opponents.at(-1))}, in a separate match. Every run here does, so that ratings stay comparable. It is included in the cost below.`)]),
      h('div', { class: 'req-row' }, needed.map((id) => {
        const input = field(id);
        input.oninput = ready;
        return h('label', { class: 'grow' }, `${label.get(id) ?? id} API key`, input,
          h('span', { class: 'small' }, `Pays for ${keys.get(id).join(', ')}`));
      })),
      h('p', { class: 'muted small' }, 'Every key is checked with its provider before anything is played. Make a new key with a spending limit, and delete it when the run is done. Your keys go to the arena’s server over HTTPS, are held in memory while the games are played, and are not stored. ' + (config.runIssues
        ? `A public GitHub issue follows the run and names you, @${signedIn.login}, so that GitHub can notify you.`
        : `Your GitHub username, @${signedIn.login}, is kept with the run, where only the maintainer can see it.`)),
      h('p', null, h('label', null, agree, ` I expect to pay ${cost} for ${total.games} games, capped at ${SAA.capText(cap)} at list price. Games under way when the cap is reached still finish.`)),
      h('p', null, go), status, link);
    ready();
  }

  fetch(`${server}/api/config`, { credentials: 'omit' })
    .then((r) => (r.ok ? r.json() : Promise.reject(new Error(`HTTP ${r.status}`))))
    .then((c) => { if (c.enabled) { config = c; onReady(Boolean(reply)); draw(); if (reply) finishSignIn(); } })
    .catch(() => {}); // no server, no offer: the GitHub route is still there

  return { el, update(next) { plan = next; draw(); } };
};
})();
