// The model field on the Request a run page: a searchable list that opens when
// the field is clicked, not only once something is typed. Keyboard and screen
// reader behaviour follow the ARIA combobox pattern.
'use strict';

(() => {
const { h } = SAA;
const MODEL_ID = /^[A-Za-z0-9][A-Za-z0-9._/:-]{0,99}$/;

const same = (a, b) => a.provider === b.provider && a.model === b.model;

/**
 * The entries to offer for what is typed. With no provider chosen, a model that
 * can be reached directly is not listed a second time through OpenRouter.
 * Newest first, then by name: `created` is missing for a few.
 */
function searchModels(entries, { provider = '', text = '' } = {}) {
  const words = text.toLowerCase().split(/\s+/).filter(Boolean);
  return entries
    .filter((m) => (provider ? m.provider === provider : !m.direct))
    .filter((m) => { const hay = `${m.provider} ${m.model}`.toLowerCase(); return words.every((w) => hay.includes(w)); })
    .sort((a, b) => (b.created || 0) - (a.created || 0) || a.model.localeCompare(b.model));
}

/** What an id that is not in the list means, or null when that is unclear. */
function typedModel(text, provider) {
  if (!MODEL_ID.test(text)) return null;
  const at = provider || (text.includes('/') ? 'openrouter' : '');
  return at ? { provider: at, model: text } : null;
}

Object.assign(SAA, { searchModels, typedModel });

const perMillion = (m) => `$${+m.input.toFixed(3)} in / $${+m.output.toFixed(3)} out`;
let count = 0;

/**
 * `entries()` gives the models; `providers` the choices for the filter;
 * `note(m)` an extra word about one; `onPick(m | null)` is told of a change.
 */
SAA.modelPicker = ({ providers, entries, note, onPick }) => {
  const id = `picker-${++count}`;
  const names = new Map(providers.map((p) => [p.id, p.name]));
  let picked = null, shown = [], at = -1;

  const provider = h('select', null, h('option', { value: '' }, 'All providers'),
    providers.map((p) => h('option', { value: p.id }, p.name)));
  const input = h('input', {
    id, type: 'text', role: 'combobox', 'aria-expanded': 'false', 'aria-controls': `${id}-list`,
    'aria-autocomplete': 'list', autocomplete: 'off', autocapitalize: 'off', spellcheck: 'false',
    maxlength: 100, placeholder: 'Choose a model, or type to search',
  });
  const list = h('ul', { id: `${id}-list`, role: 'listbox', class: 'picker-list', 'aria-label': 'Models', hidden: true });
  const isOpen = () => !list.hidden;

  function mark(i, scroll = true) {
    list.children[at]?.setAttribute('aria-selected', 'false');
    at = i;
    const li = shown[i] && list.children[i];
    if (!li) return input.removeAttribute('aria-activedescendant');
    li.setAttribute('aria-selected', 'true');
    input.setAttribute('aria-activedescendant', li.id);
    if (scroll) li.scrollIntoView({ block: 'nearest' });
  }

  /** `all`: show everything, as when the field already holds a choice. */
  function open(all) {
    const text = all ? '' : input.value.trim();
    shown = searchModels(entries(), { provider: provider.value, text });
    const typed = typedModel(text, provider.value);
    if (typed && !shown.some((m) => same(m, typed)) && !entries().some((m) => same(m, typed))) shown.push({ ...typed, typed: true });
    list.replaceChildren(...shown.map((m, i) => h('li', {
      id: `${id}-${i}`, role: 'option', 'aria-selected': 'false',
      onclick: () => choose(m), onmousemove: () => { if (at !== i) mark(i, false); },
    },
    h('span', { class: 'picker-name' }, m.typed ? `Use “${m.model}” as typed` : m.model),
    h('span', { class: 'muted small' }, [names.get(m.provider), m.typed ? 'not in the list' : perMillion(m), !m.typed && note(m)].filter(Boolean).join(' · ')))));
    if (!shown.length) {
      list.append(h('li', { class: 'muted small', role: 'presentation' },
        MODEL_ID.test(text) ? 'No match. To use this id as typed, pick its provider first.' : 'No match.'));
    }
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
    if (m && provider.value) provider.value = m.provider;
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
    const exact = searchModels(entries(), { provider: provider.value }).find((m) => m.model === text);
    const m = exact || typedModel(text, provider.value);
    if (m) choose(m);
  });
  provider.addEventListener('change', () => {
    if (picked && provider.value && picked.provider !== provider.value) { set(null); onPick(null); }
    input.focus();
    open(Boolean(picked));
  });

  return {
    provider, input, set,
    field: h('div', { class: 'picker' }, input, list),
    get value() { return picked; },
    get text() { return input.value.trim(); },
    /** The entries have changed: redraw the list if it is open. */
    refresh() { if (isOpen()) open(Boolean(picked)); },
  };
};
})();
