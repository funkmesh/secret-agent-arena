// The model field on the Request a run page: a searchable list that opens when
// the field is clicked, not only once something is typed. Keyboard and screen
// reader behaviour follow the ARIA combobox pattern.
'use strict';

(() => {
const { h } = SAA;
const MODEL_ID = /^[A-Za-z0-9][A-Za-z0-9._/:-]{0,99}$/;

const same = (a, b) => a.provider === b.provider && a.model === b.model;

/**
 * The entries to offer for what is typed. A model that can be reached directly
 * is not listed a second time through OpenRouter, unless that is asked for.
 * Rated models first, best first; then newest first (`created` is missing for
 * a few), then by name. `rating(m)`: its rating, or nothing.
 */
function searchModels(entries, text = '', rating = () => null) {
  const words = text.toLowerCase().split(/\s+/).filter(Boolean);
  const viaRouter = words.some((w) => w.includes('/') || 'openrouter'.startsWith(w) && w.length > 3);
  return entries
    .filter((m) => !m.direct || viaRouter || rating(m))
    .filter((m) => { const hay = `${m.provider} ${m.model}`.toLowerCase(); return words.every((w) => hay.includes(w)); })
    .sort((a, b) => (rating(b) || 0) - (rating(a) || 0) || (b.created || 0) - (a.created || 0) || a.model.localeCompare(b.model));
}

/** What an id that is not in the list could mean: one choice per provider. */
function typedModels(text, providers) {
  if (!MODEL_ID.test(text)) return [];
  // OpenRouter's ids are maker/model, and nobody else's are.
  return providers.filter((id) => (id === 'openrouter') === text.includes('/')).map((provider) => ({ provider, model: text }));
}

Object.assign(SAA, { searchModels, typedModels });

const perMillion = (m) => `$${+m.input.toFixed(3)} in / $${+m.output.toFixed(3)} out`;
let count = 0;

/**
 * `entries()` gives the models; `rating(m)` is a model's rating, if it has one;
 * `onPick(m | null)` is told of a change.
 */
SAA.modelPicker = ({ providers, entries, rating, onPick }) => {
  const id = `picker-${++count}`;
  const names = new Map(providers.map((p) => [p.id, p.name]));
  let picked = null, shown = [], rows = [], at = -1;

  const input = h('input', {
    id, type: 'text', role: 'combobox', 'aria-expanded': 'false', 'aria-controls': `${id}-list`,
    'aria-autocomplete': 'list', autocomplete: 'off', autocapitalize: 'off', spellcheck: 'false',
    maxlength: 100, placeholder: 'Choose a model, or type to search',
  });
  const list = h('ul', { id: `${id}-list`, role: 'listbox', class: 'picker-list', 'aria-label': 'Models', hidden: true });
  const isOpen = () => !list.hidden;

  function mark(i, scroll = true) {
    rows[at]?.setAttribute('aria-selected', 'false');
    at = i;
    const li = rows[i];
    if (!li) return input.removeAttribute('aria-activedescendant');
    li.setAttribute('aria-selected', 'true');
    input.setAttribute('aria-activedescendant', li.id);
    if (scroll) li.scrollIntoView({ block: 'nearest' });
  }

  /** `all`: show everything, as when the field already holds a choice. */
  function open(all) {
    const text = all ? '' : input.value.trim();
    shown = searchModels(entries(), text, rating);
    // Few matches: perhaps the model meant is too new to be listed.
    if (shown.length < 4 && !entries().some((m) => m.model === text)) {
      shown.push(...typedModels(text, [...names.keys()]).map((m) => ({ ...m, typed: true })));
    }
    const group = (m) => (m.typed ? 'Not in the list' : rating(m) ? 'On the leaderboard' : 'Not on the leaderboard yet');
    rows = shown.map((m, i) => h('li', {
      id: `${id}-${i}`, role: 'option', 'aria-selected': 'false',
      onclick: () => choose(m), onmousemove: () => { if (at !== i) mark(i, false); },
    },
    h('span', { class: 'picker-name' }, m.typed ? `Use “${m.model}” from ${names.get(m.provider)}` : m.model),
    !m.typed && h('span', { class: 'muted small' }, [names.get(m.provider), perMillion(m), rating(m) && `rated ${SAA.fmt.elo(rating(m))}`].filter(Boolean).join(' · '))));
    list.replaceChildren(...rows.flatMap((li, i) => (i && group(shown[i]) === group(shown[i - 1]) ? [li]
      : [h('li', { class: 'picker-group', role: 'presentation' }, group(shown[i])), li])));
    if (!shown.length) list.append(h('li', { class: 'muted small', role: 'presentation' }, 'No match.'));
    list.hidden = false;
    input.setAttribute('aria-expanded', 'true');
    mark(all && picked ? shown.findIndex((m) => same(m, picked)) : text && shown.length ? 0 : -1);
    if (at < 0) list.scrollTop = 0;
  }
  function close() {
    list.hidden = true;
    input.setAttribute('aria-expanded', 'false');
    input.removeAttribute('aria-activedescendant');
  }
  function set(m) {
    picked = m && { provider: m.provider, model: m.model };
    input.value = m ? m.model : '';
    input.title = input.value; // it may be too long for the field
  }
  function choose(m) { set(m); close(); onPick(picked); }

  input.addEventListener('click', () => { if (!isOpen()) { input.select(); open(Boolean(picked)); } });
  input.addEventListener('input', () => {
    if (picked) { picked = null; onPick(null); }
    open(false);
  });
  input.addEventListener('keydown', (e) => {
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      if (!isOpen()) return open(Boolean(picked));
      if (shown.length) mark((at + (e.key === 'ArrowDown' ? 1 : at < 0 ? 0 : -1) + shown.length) % shown.length);
    } else if (e.key === 'Enter' && isOpen() && shown[at]) {
      e.preventDefault();
      choose(shown[at]);
    } else if (e.key === 'Escape' && isOpen()) {
      e.preventDefault();
      close();
    }
  });
  // Keep the focus in the field while the list is clicked or scrolled.
  list.addEventListener('mousedown', (e) => e.preventDefault());
  input.addEventListener('blur', () => {
    close();
    if (picked || !input.value.trim()) return;
    // A whole id was typed and left there: take it, if it is clear whose it is.
    const text = input.value.trim();
    const exact = searchModels(entries(), text, rating).filter((m) => m.model === text);
    const could = exact.length ? exact : typedModels(text, [...names.keys()]);
    if (could.length === 1) choose(could[0]);
    else onPick(null);
  });

  return {
    input, set,
    field: h('div', { class: 'picker' }, input, list),
    get value() { return picked; },
    get text() { return input.value.trim(); },
    /** The entries have changed: redraw the list if it is open. */
    refresh() { if (isOpen()) open(Boolean(picked)); },
  };
};
})();
