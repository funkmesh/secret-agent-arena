// Secret Agent Arena — static viewer. No framework, no build step.
//
// SECURITY: game traces contain raw model output. Every piece of data reaches
// the page through textContent (see `h`) — never innerHTML — and the page's CSP
// forbids inline script, so a model cannot inject markup into a viewer's browser.
'use strict';

// SAA.site is the whole published index (every arena version). SAA.index is
// the ONE version being shown — each version has the same shape, so the views
// never need to know which one they are drawing.
const SAA = (window.SAA = { site: null, index: null, views: {} });

/** In-site link to `path` ('/games?team=x') inside the version being shown. */
SAA.href = (path, version) => {
  const v = version || SAA.index?.id;
  const many = (SAA.site?.versions.length ?? 0) > 1;
  return `#${many && v ? `/${v}` : ''}${path}`;
};
SAA.go = (path) => (location.hash = SAA.href(path));

/** h('div', {class:'x', onclick: fn}, child, 'text', [more]) -> Element */
function h(tag, attrs, ...children) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v == null || v === false) continue;
    if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else el.setAttribute(k, v === true ? '' : String(v));
  }
  for (const c of children.flat(Infinity)) {
    if (c == null || c === false) continue;
    el.append(c instanceof Node ? c : document.createTextNode(String(c)));
  }
  return el;
}
const svg = (tag, attrs) => {
  const el = document.createElementNS('http://www.w3.org/2000/svg', tag);
  for (const [k, v] of Object.entries(attrs || {})) el.setAttribute(k, String(v));
  return el;
};
SAA.h = h;
const REPO = 'https://github.com/funkmesh/secret-agent-arena';

const fmt = {
  elo: (v) => Math.round(v).toString(),
  pct: (v) => `${Math.round(v * 100)}%`,
  // toISOString() THROWS on an invalid date; one bad record must not take the
  // Games and Runs pages down for everyone.
  date: (iso) => {
    const t = Date.parse(iso);
    return Number.isNaN(t) ? '' : new Date(t).toISOString().slice(0, 16).replace('T', ' ') + ' UTC';
  },
  cost: (t) => (t.costPerGame == null ? '—'
    : (t.costVerified === false ? '~' : '') + '$' + (t.costPerGame < 0.1 ? t.costPerGame.toFixed(3) : t.costPerGame.toFixed(2))),
  wld: (t) => {
    const w = Math.round(t.wins - t.draws / 2), l = Math.round(t.losses - t.draws / 2);
    return `${w}–${l}–${t.draws}`;
  },
};
SAA.fmt = fmt;
/** "1 game", "1,548 games" */
const gameCount = (n) => `${n.toLocaleString('en-US')} game${n === 1 ? '' : 's'}`;
SAA.teamLabel = (id) => SAA.index.teams[id]?.label ?? id;

async function getJson(path) {
  const res = await fetch(path, { cache: 'no-cache' });
  if (!res.ok) throw new Error(`${path}: HTTP ${res.status}`);
  return res.json();
}
SAA.getJson = getJson;

/** A board's id, linked to the games played on it. */
SAA.boardLink = (id) => h('a', { class: 'mono', href: SAA.href(`/games?board=${encodeURIComponent(id)}`) }, id);

/** `text` with every board and game id of this version in it made a link. */
SAA.linkIds = (text) => {
  const boards = new Set(SAA.index.games.map((g) => g.boardId));
  const games = new Set(SAA.index.games.map((g) => g.gameId));
  return String(text).split(/([A-Za-z0-9]+(?:-[A-Za-z0-9]+)*-\d+)/).map((part) =>
    boards.has(part) ? SAA.boardLink(part)
      : games.has(part) ? h('a', { class: 'mono', href: SAA.href(`/game/${encodeURIComponent(part)}`) }, part)
      : part);
};

// ---------------------------------------------------------------- leaderboard

function ciBar(team, lo, hi) {
  const W = 108, H = 18, pad = 6;
  const x = (v) => pad + ((v - lo) / Math.max(1, hi - lo)) * (W - 2 * pad);
  const el = svg('svg', { class: 'ci', viewBox: `0 0 ${W} ${H}`, role: 'img' });
  // An SVG <title> must live in the SVG namespace or the tooltip never shows.
  const title = svg('title');
  title.textContent = `${fmt.elo(team.ciLow)} to ${fmt.elo(team.ciHigh)} (95%)`;
  el.append(title);
  el.append(svg('line', { class: 'axis', x1: pad, x2: W - pad, y1: H / 2, y2: H / 2 }));
  el.append(svg('line', { class: 'range', x1: x(team.ciLow), x2: x(team.ciHigh), y1: H / 2, y2: H / 2 }));
  el.append(svg('circle', { class: 'dot', cx: x(team.elo), cy: H / 2, r: 4 }));
  return el;
}

const SELF_HOSTED_TITLE = 'Served by the arena operator on their own hardware, not by a hosted API. The exact build is published with each game.';

/** True if either of a team's configs uses a provider no game has verified. */
function untested(teamId) {
  const t = SAA.index.teams[teamId];
  if (!t) return false;
  return [t.spymaster, t.operative].some((fp) => SAA.index.configs?.[fp]?.verifiedProvider === false);
}

/**
 * Leaderboard columns. `short` is the header as shown; `title` spells it out
 * on hover, so a header can be as narrow as the values under it.
 */
const LB_COLUMNS = [
  { key: 'rank', short: '#', title: 'Rank by Elo', sort: (t) => t.rank, asc: true },
  { key: 'team', short: 'Team', sort: (t) => t.label.toLowerCase(), asc: true },
  { key: 'elo', short: 'Elo', num: true, sort: (t) => t.elo },
  { key: 'ci', short: '95% interval', title: 'The range the Elo is 95% likely to lie in, on one scale for every team. Sorts by how wide the range is.', sort: (t) => t.ciHigh - t.ciLow, asc: true },
  { key: 'games', short: 'Games', num: true, title: 'Rated games', sort: (t) => t.games },
  { key: 'wld', short: 'W–L–D', title: 'Wins, losses and draws. Sorts by wins.', sort: (t) => t.wins },
  { key: 'win', short: 'Win', num: true, title: 'Share of rated games won', sort: (t) => t.winRate },
  { key: 'assassin', short: 'Assn.', num: true, title: 'Assassin losses: games lost by revealing the assassin', sort: (t) => t.assassinLosses },
  { key: 'forfeit', short: 'Forf.', num: true, title: 'Forfeits: games lost by failing to make a legal move 3 turns running', sort: (t) => t.forfeitLosses },
  { key: 'turns', short: 'Turns', num: true, title: 'Average turns per game', sort: (t) => t.avgTurns },
  { key: 'tokens', short: 'Tok/game', num: true, title: 'Output tokens per game, in thousands, reasoning included. — means the provider did not report usage.', sort: (t) => t.outputTokensPerGame },
  { key: 'cost', short: '$/game', num: true, sort: (t) => t.costPerGame },
  { key: 'boards', short: 'Boards', num: true, title: 'Boards of this set the team has played', sort: (t) => t.boardsPlayed },
];

/** 54652 -> "54.7k", 715 -> "0.7k". */
const kilo = (n) => (n == null ? '—' : `${(n / 1000).toFixed(1)}k`);

/**
 * Rows in the order a click on [column] asks for. A missing value (a team
 * with no price, say) goes last whichever way the column is sorted, and ties
 * fall back to Elo rank.
 */
function sortTeams(teams, column, descending) {
  const missing = (v) => v == null || (typeof v === 'number' && Number.isNaN(v));
  return [...teams].sort((a, b) => {
    const x = column.sort(a), y = column.sort(b);
    if (missing(x) || missing(y)) return missing(x) - missing(y) || a.rank - b.rank;
    const d = typeof x === 'string' ? x.localeCompare(y) : x - y;
    return (descending ? -d : d) || a.rank - b.rank;
  });
}
SAA.sortTeams = sortTeams;

// The sort survives a re-render (a tab change, say) but not a reload.
const lbSort = { key: 'rank', descending: false };

function leaderboardTable(board) {
  // `rank` is always the Elo rank, so it still means something when the
  // table is sorted another way.
  const teams = board.teams.map((t, i) => ({ ...t, rank: i + 1 }));
  const lo = Math.min(...teams.map((t) => t.ciLow)), hi = Math.max(...teams.map((t) => t.ciHigh));
  const row = (t) =>
    h('tr', { class: 'clickable', onclick: () => SAA.go(`/games?team=${encodeURIComponent(t.team)}`) },
      h('td', { class: 'rank' }, t.rank),
      // The inner block is what a phone-width rule narrows: a table cell
      // itself cannot be held to a maximum width.
      h('td', { class: 'team' }, h('div', { class: 'team-name' }, t.label,
        SAA.index.teams[t.team]?.mixed && h('span', { class: 'badge' }, 'mixed team'),
        SAA.index.teams[t.team]?.selfHosted && h('span', { class: 'badge', title: SELF_HOSTED_TITLE }, 'self-hosted'),
        untested(t.team) && h('span', { class: 'badge warn', title: 'This provider’s settings come from its documentation and have not been checked against a real game yet' }, 'untested provider'),
        t.provisional && h('span', { class: 'badge warn', title: 'Has played under half of this set’s boards' }, 'provisional'))),
      h('td', { class: 'num elo' }, fmt.elo(t.elo)),
      h('td', null, ciBar(t, lo, hi)),
      h('td', { class: 'num' }, t.games),
      h('td', null, fmt.wld(t)),
      h('td', { class: 'num' }, fmt.pct(t.winRate)),
      h('td', { class: 'num' }, t.assassinLosses),
      h('td', { class: 'num' }, t.forfeitLosses),
      h('td', { class: 'num' }, t.avgTurns.toFixed(1)),
      h('td', { class: 'num', title: t.outputTokensPerGame == null ? 'The provider did not report usage' : `${t.outputTokensPerGame.toLocaleString()} output tokens per game` }, kilo(t.outputTokensPerGame)),
      h('td', { class: 'num', title: COST_TITLE }, fmt.cost(t)),
      h('td', { class: 'num' }, `${t.boardsPlayed}/${board.boards}`));

  const tbody = h('tbody');
  const headers = new Map();
  const draw = () => {
    const column = LB_COLUMNS.find((c) => c.key === lbSort.key) || LB_COLUMNS[0];
    tbody.replaceChildren(...sortTeams(teams, column, lbSort.descending).map(row));
    for (const [key, th] of headers) {
      const on = key === column.key;
      th.setAttribute('aria-sort', on ? (lbSort.descending ? 'descending' : 'ascending') : 'none');
      th.querySelector('.arrow').textContent = on ? (lbSort.descending ? '▼' : '▲') : '';
    }
  };
  const sortBy = (c) => {
    // A first click sorts the way that puts the interesting end on top
    // (highest for a count, A to Z for a name); a second click reverses.
    lbSort.descending = lbSort.key === c.key ? !lbSort.descending : !c.asc;
    lbSort.key = c.key;
    draw();
  };
  const head = h('tr', null, LB_COLUMNS.map((c) => {
    const title = c.key === 'cost' ? COST_TITLE : c.title;
    const th = h('th', { class: c.num ? 'num' : null, 'aria-sort': 'none' },
      h('button', { class: 'sort', type: 'button', title: `${title ? `${title}. ` : ''}Click to sort.`, onclick: () => sortBy(c) },
        c.short, h('span', { class: 'arrow', 'aria-hidden': 'true' })));
    headers.set(c.key, th);
    return th;
  }));
  draw();
  const table = h('table', { class: 'lb pinned' }, h('thead', null, head), tbody);
  const wrap = h('div', { class: 'table-wrap' }, table);
  // Rank, team and Elo stay at the left edge while the rest scrolls under
  // them. Each pinned column sits where the ones before it end, and those
  // widths depend on the names, so they are measured rather than assumed.
  const pin = () => {
    const cells = head.children;
    if (!cells[0].offsetWidth) return; // not laid out yet
    table.style.setProperty('--pin-team', `${cells[0].offsetWidth}px`);
    table.style.setProperty('--pin-elo', `${cells[0].offsetWidth + cells[1].offsetWidth}px`);
    wrap.classList.toggle('scrolls', wrap.scrollWidth > wrap.clientWidth + 1);
  };
  if (typeof ResizeObserver === 'function') new ResizeObserver(pin).observe(wrap);
  return wrap;
}

const COST_TITLE = 'Both roles, input and output tokens, at list prices. ~ marks a price taken from a third-party page; open models run locally are priced as an estimate at their OpenRouter price. — means a price or a token count is missing.';

/** A short name for a chart label: "gemini-4-neon · high" -> "Neon high". */
const EFFORT_SHORT = { minimal: 'min', low: 'low', medium: 'med', high: 'high', xhigh: 'xhigh', max: 'max', none: 'none' };
function shortLabel(label) {
  const parts = String(label).split(' · ');
  let m = parts[0].replace(/^.*\//, '').replace(/^claude-/, '');
  const cap = (w) => w.charAt(0).toUpperCase() + w.slice(1);
  let r;
  if ((r = m.match(/^(opus|sonnet|haiku|fable|mythos)-(\d+)(?:-(\d+))?$/i))) m = `${cap(r[1])} ${r[2]}${r[3] ? '.' + r[3] : ''}`;
  else if ((r = m.match(/^gemini-([\d.]+)-(\w+)$/))) m = cap(r[2]);
  else if ((r = m.match(/^gpt-([\d.]+)-(astra|sol|luna)$/))) m = r[1].includes('.') ? `${cap(r[2])} ${r[1]}` : cap(r[2]);
  else if ((r = m.match(/^gemma-(\d+)-(\w+?)(?:-it)?(?:-mlx|-qat)?$/))) m = `Gemma ${r[1]} ${r[2].toUpperCase()}`;
  else if ((r = m.match(/^qwen([\d.]+)-(\w+)$/))) m = `Qwen${r[1]} ${r[2].toUpperCase()}`;
  else if ((r = m.match(/^qwen(\d+)-(\d+b)-a\d+b$/))) m = `Qwen${r[1]} ${r[2].toUpperCase()}`;
  else if ((r = m.match(/^deepseek-v([\d.]+)-(\w+?)(?:-\d{4})?$/))) m = `DeepSeek ${r[1]} ${cap(r[2])}`;
  else if ((r = m.match(/^(nemotron|kimi|minimax)-(\w[\d.]*)-(\w+)(?:-\d+b-a\d+b)?$/))) m = `${cap(r[1])} ${cap(r[2])} ${cap(r[3])}`;
  else if ((r = m.match(/^glm-([\d.]+)(?:-(\w+))?$/))) m = `GLM ${r[1]}${r[2] ? ' ' + cap(r[2]) : ''}`;
  const effort = parts.slice(1).map((q) => EFFORT_SHORT[q.trim()]).find(Boolean);
  // Present only where the token limit is what tells two teams apart.
  const limit = parts.slice(1).map((q) => q.match(/^(\d+k?) tokens$/)?.[1]).find(Boolean);
  return [m, effort, limit].filter(Boolean).join(' ');
}
SAA.shortLabel = shortLabel;

/**
 * Value for money. Elo has no true zero, so Elo per dollar means nothing:
 * instead fit the trend of Elo against log cost across the priced teams, and
 * rank each team by how far it sits above (+) or below (−) that trend.
 */
function valueFit(board) {
  const pts = board.teams.map((t, i) => ({ ...t, rank: i + 1 })).filter((t) => t.costPerGame > 0);
  if (pts.length < 3) return null;
  const xs = pts.map((p) => Math.log10(p.costPerGame)), ys = pts.map((p) => p.elo);
  const mx = xs.reduce((a, b) => a + b) / xs.length, my = ys.reduce((a, b) => a + b) / ys.length;
  const sxx = xs.reduce((a, v) => a + (v - mx) ** 2, 0);
  if (sxx === 0) return null;
  const slope = xs.reduce((a, v, i) => a + (v - mx) * (ys[i] - my), 0) / sxx;
  const at = (cost) => my + slope * (Math.log10(cost) - mx);
  const ranked = pts.map((p) => ({ ...p, vsTrend: p.elo - at(p.costPerGame) }))
    .sort((a, b) => b.vsTrend - a.vsTrend);
  return { slope, at, ranked };
}

function valueTable(board) {
  const fit = valueFit(board);
  if (!fit) return null;
  const n = Math.min(4, Math.floor(fit.ranked.length / 2));
  const signed = (v) => (v >= 0 ? '+' : '−') + Math.abs(Math.round(v));
  const rows = (list) => list.map((p) =>
    h('tr', null,
      h('td', { title: `#${p.rank} ${p.label}` }, shortLabel(p.label),
        p.provisional ? h('span', { class: 'muted', title: 'Provisional: under half of this set’s boards' }, '*') : null),
      h('td', { class: 'num' }, signed(p.vsTrend)),
      h('td', { class: 'num muted' }, fmt.cost(p))));
  const block = (title, list) => [
    h('tr', null, h('th', { colspan: 3, class: 'group' }, title)),
    ...rows(list)];
  return h('div', { class: 'table-wrap value-table' },
    h('table', null,
      h('thead', null, h('tr', null, h('th', null, 'Team'),
        h('th', { class: 'num', title: 'Elo above (+) or below (−) the trend line for a team at this cost' }, 'vs trend'),
        h('th', { class: 'num' }, '$/game'))),
      h('tbody', null,
        block('Most strength for the price', fit.ranked.slice(0, n)),
        block('Least strength for the price', fit.ranked.slice(-n).reverse()))));
}

/** "$1,234" above a hundred dollars, "$12.30" below, "$0.004" for cents. */
const money = (v) => (v == null ? '—'
  : v >= 100 ? '$' + Math.round(v).toLocaleString('en-US')
  : v >= 0.1 ? '$' + v.toFixed(2) : '$' + v.toFixed(3));
SAA.money = money;

/** What the games of this version have cost at list price, in total. */
function spendSection(spend) {
  if (!spend || !spend.games) return null;
  const all = SAA.site.totals?.spend;
  const floor = spend.unpricedEvents > 0;
  return h('section', { 'aria-labelledby': 'spend-h' },
    h('h2', { id: 'spend-h' }, 'What it has cost'),
    h('p', null,
      h('strong', null, (floor ? 'At least ' : '') + money(spend.total)),
      ' at list price for all ' + spend.games.toLocaleString('en-US') + ' games of arena ' + SAA.index.title,
      SAA.site.versions.length > 1 && all != null ? '; ' + money(all) + ' across every version.' : '.'),
    h('p', { class: 'muted small' },
      'Voided and unrated games are counted too. ',
      'This is list price as of ' + spend.pricesAsOf + ', not the bill: games sent on a discounted tier and cached input cost less. ',
      spend.estimatedLocal > 0 && 'Models run locally are left out; they would have cost about ' + money(spend.estimatedLocal) + ' at hosted rates. ',
      floor && spend.unpricedEvents.toLocaleString('en-US') + ' turns reported no token counts (mostly failed calls) and are not in the total.'));
}

/** Elo against list-price cost per game (log scale), with the cost frontier. */
function costChart(board) {
  const pts = board.teams.map((t, i) => ({ ...t, rank: i + 1 })).filter((t) => t.costPerGame > 0);
  if (pts.length < 2) return null;
  // A phone gets a chart drawn for its width: a wide one shrunk to fit would
  // shrink its labels too. The extra height makes room to place them.
  const narrow = window.matchMedia?.('(max-width: 600px)').matches;
  const [W, H] = narrow ? [360, 520] : [640, 340];
  const L = narrow ? 36 : 52, R = narrow ? 6 : 16, T = 14, B = 40;
  const lx = (v) => Math.log10(v);
  const x0 = Math.floor(lx(Math.min(...pts.map((p) => p.costPerGame))) * 2) / 2;
  const x1 = Math.ceil(lx(Math.max(...pts.map((p) => p.costPerGame))) * 2) / 2;
  const y0 = Math.floor(Math.min(...pts.map((p) => p.elo)) / 100) * 100;
  const y1 = Math.ceil(Math.max(...pts.map((p) => p.elo)) / 100) * 100;
  const x = (v) => L + ((lx(v) - x0) / Math.max(0.5, x1 - x0)) * (W - L - R);
  const y = (v) => T + (1 - (v - y0) / Math.max(100, y1 - y0)) * (H - T - B);
  const el = svg('svg', { class: 'cost-chart', viewBox: `0 0 ${W} ${H}`, role: 'img',
    'aria-label': 'Elo against cost per game' });
  const text = (cls, tx, ty, s, anchor) => {
    const t = svg('text', { class: cls, x: tx, y: ty, 'text-anchor': anchor || 'middle' });
    t.textContent = s;
    return t;
  };
  for (let v = y0; v <= y1; v += 100) {
    el.append(svg('line', { class: 'grid', x1: L, x2: W - R, y1: y(v), y2: y(v) }));
    el.append(text('tick', L - 6, y(v) + 4, String(v), 'end'));
  }
  for (const d of [0.01, 0.02, 0.05, 0.1, 0.2, 0.5, 1, 2, 5]) {
    if (lx(d) < x0 - 1e-9 || lx(d) > x1 + 1e-9) continue;
    el.append(svg('line', { class: 'grid', x1: x(d), x2: x(d), y1: T, y2: H - B }));
    el.append(text('tick', x(d), H - B + 16, '$' + d));
  }
  el.append(text('axis-label', (L + W - R) / 2, H - 6, 'List-price cost per game (log scale)'));
  // The trend the value table measures against.
  const fit = valueFit(board);
  if (fit) {
    const c0 = 10 ** x0, c1 = 10 ** Math.max(x1, x0 + 0.5);
    el.append(svg('line', { class: 'trend', x1: x(c0), y1: y(fit.at(c0)), x2: x(c1), y2: y(fit.at(c1)) }));
  }
  // The frontier, cheapest first: each step up in cost buys a higher rating.
  const frontier = pts.filter((p) => p.costFrontier).sort((a, b) => a.costPerGame - b.costPerGame);
  if (frontier.length > 1) {
    el.append(svg('polyline', { class: 'frontier',
      points: frontier.map((p) => `${x(p.costPerGame)},${y(p.elo)}`).join(' ') }));
  }
  // Labels: try spots right next to each point first (right, left, above,
  // below, then the diagonals), then the same directions farther out with a
  // thin leader line back to the point. Take the first spot that stays inside
  // the plot and clears every point, the lines and every placed label; failing
  // that, one that crosses a line but no point or label.
  // Text width is estimated for 11px type, which is close enough.
  const boxes = pts.map((p) => ({ x0: x(p.costPerGame) - 6, x1: x(p.costPerGame) + 6,
    y0: y(p.elo) - 6, y1: y(p.elo) + 6 }));
  const lines = [];
  const along = (ax, ay, bx, by, r) => {
    const n = Math.ceil(Math.hypot(bx - ax, by - ay) / 4);
    for (let k = 0; k <= n; k++) {
      const cx = ax + ((bx - ax) * k) / n, cy = ay + ((by - ay) * k) / n;
      lines.push({ x0: cx - r, x1: cx + r, y0: cy - r, y1: cy + r });
    }
  };
  for (let i = 1; i < frontier.length; i++) {
    const ax = x(frontier[i - 1].costPerGame), ay = y(frontier[i - 1].elo);
    along(ax, ay, x(frontier[i].costPerGame), y(frontier[i].elo), 1.5);
  }
  if (fit) {
    const c0 = 10 ** x0, c1 = 10 ** Math.max(x1, x0 + 0.5);
    along(x(c0), y(fit.at(c0)), x(c1), y(fit.at(c1)), 1);
  }
  const meets = (b, list) => list.some((o) => b.x0 < o.x1 && o.x0 < b.x1 && b.y0 < o.y1 && o.y0 < b.y1);
  const hits = (b) => meets(b, boxes) || meets(b, lines);
  const inside = (b) => b.x0 >= L && b.x1 <= W - R && b.y0 >= 0 && b.y1 <= H - B;
  // A label right next to its point must sit closer to that point than to
  // any other, or a reader pairs it with the wrong one.
  const gap = (b, qx, qy) => Math.hypot(Math.max(b.x0 - qx, 0, qx - b.x1), Math.max(b.y0 - qy, 0, qy - b.y1));
  const nearestIsOwn = (b, p) => pts.every((q) => q === p ||
    gap(b, x(q.costPerGame), y(q.elo)) > gap(b, x(p.costPerGame), y(p.elo)) + 4);
  const DIRS = [[1, 0], [-1, 0], [0, -1], [0, 1], [1, -1], [1, 1], [-1, -1], [-1, 1],
    [1, -0.5], [1, 0.5], [-1, -0.5], [-1, 0.5]];
  const leaders = [], labels = [];
  const place = (p, near) => {
    const px = x(p.costPerGame), py = y(p.elo);
    const s = shortLabel(p.label);
    const w = s.length * 6.2, hgt = 12;
    const spots = [];
    for (const d of [0, 16, 30, 46, 64, 84, 108]) {
      for (const [dx, dy] of DIRS) {
        const ox = px + dx * (8 + d), oy = py + dy * (d ? d * 0.7 + 8 : 9);
        const anchor = dx > 0 ? 'start' : dx < 0 ? 'end' : 'middle';
        const ty = dy < 0 ? oy : dy > 0 ? oy + 9 : oy + 4;
        spots.push({ tx: ox, ty, anchor, ox, oy, far: d > 0 });
      }
    }
    const box = (sp) => {
      const x0 = sp.anchor === 'start' ? sp.tx : sp.anchor === 'end' ? sp.tx - w : sp.tx - w / 2;
      return { x0: x0 - 1, x1: x0 + w + 1, y0: sp.ty - hgt + 2, y1: sp.ty + 3 };
    };
    // A leader must not pass close to another point either.
    const segGap = (ax, ay, bx, by, qx, qy) => {
      const t = Math.max(0, Math.min(1, ((qx - ax) * (bx - ax) + (qy - ay) * (by - ay)) / ((bx - ax) ** 2 + (by - ay) ** 2 || 1)));
      return Math.hypot(ax + t * (bx - ax) - qx, ay + t * (by - ay) - qy);
    };
    const leaderClear = (sp) => pts.every((q) => q === p ||
      segGap(px, py, sp.ox, sp.oy, x(q.costPerGame), y(q.elo)) > 8);
    const clear = (sp) => inside(box(sp)) && !hits(box(sp)) &&
      (sp.far ? leaderClear(sp) : nearestIsOwn(box(sp), p));
    const spot = near ? spots.find((sp) => !sp.far && clear(sp)) : spots.find(clear) || spots.find((sp) => inside(box(sp)) && !hits(box(sp))) ||
      spots.find((sp) => inside(box(sp)) && !meets(box(sp), boxes)) ||
      spots.find((sp) => inside(box(sp))) || spots[0];
    if (!spot) return false;
    boxes.push(box(spot));
    if (spot.far) {
      // The leader runs from the dot's edge to the label's near side.
      along(px, py, spot.ox, spot.oy, 1);
      const ang = Math.atan2(spot.oy - py, spot.ox - px);
      leaders.push(svg('line', { class: 'leader', x1: px + 6 * Math.cos(ang), y1: py + 6 * Math.sin(ang),
        x2: spot.ox - 2 * Math.cos(ang), y2: spot.oy - 2 * Math.sin(ang) }));
    }
    labels.push(text('pt-label', spot.tx, spot.ty, s, spot.anchor));
    return true;
  };
  // Labels that fit right next to their point go first, so that none loses its
  // place to one that needs a leader anyway. The highest-rated are placed first,
  // so the top of the board reads cleanly.
  [...pts].sort((a, b) => b.elo - a.elo)
    .filter((p) => !place(p, true)).forEach((p) => place(p, false));
  el.append(...leaders, ...labels);
  for (const p of pts) {
    const dot = svg('circle', { class: p.costFrontier ? 'pt on' : 'pt', cx: x(p.costPerGame), cy: y(p.elo), r: 5 });
    const title = svg('title');
    title.textContent = `#${p.rank} ${p.label}: ${fmt.elo(p.elo)} Elo, ${fmt.cost(p)} per game`;
    dot.append(title);
    el.append(dot);
  }
  return el;
}

/**
 * The grid holds only teams that have met at least two opponents: a team with
 * one opponent would add a whole row and column to show a single result. Those
 * teams are listed under the grid instead, one line per pairing. Rank numbers
 * are the leaderboard's, so they skip where a team is listed below.
 */
function headToHead(board) {
  const ids = board.teams.map((t) => t.team);
  const rank = new Map(ids.map((id, i) => [id, i + 1]));
  const rec = (a, b) => board.headToHead?.[a]?.[b];
  const text = (c) => `${c.w}–${c.l}${c.d ? `–${c.d}` : ''}`;
  const met = (a, among) => among.filter((b) => b !== a && rec(a, b));
  let grid = ids.filter((a) => met(a, ids).length >= 2);
  // Dropping a team can leave another with nobody left in the grid.
  for (let before = -1; before !== grid.length;) {
    before = grid.length;
    grid = grid.filter((a) => met(a, grid).length > 0);
  }
  const inGrid = new Set(grid);
  const name = (id) => `#${rank.get(id)} ${SAA.teamLabel(id)}`;
  const cell = (a, b) => {
    if (a === b) return h('td', { class: 'self' }, '—');
    const c = rec(a, b);
    return h('td', { title: `${SAA.teamLabel(a)} vs ${SAA.teamLabel(b)}` }, c ? text(c) : '·');
  };
  const rest = ids.filter((a) => !inGrid.has(a))
    .flatMap((a) => met(a, ids).map((b) => [a, b]));
  return [
    grid.length > 0 && h('div', { class: 'table-wrap' },
      h('table', { class: 'h2h' },
        h('thead', null, h('tr', null, h('th', null, 'Row’s record vs column'),
          grid.map((b) => h('th', { title: SAA.teamLabel(b) }, `#${rank.get(b)}`)))),
        h('tbody', null, grid.map((a) =>
          h('tr', null, h('th', { class: 'rowhead' }, name(a)), grid.map((b) => cell(a, b))))))),
    rest.length > 0 && [
      h('p', { class: 'muted small' }, grid.length > 0
        ? 'Teams that have met only one opponent are listed here rather than in the grid.'
        : 'No team has met two opponents yet, so each pairing is listed.'),
      h('div', { class: 'table-wrap h2h-rest' },
        h('table', null,
          h('thead', null, h('tr', null, h('th', null, 'Team'), h('th', { class: 'num' }, 'Record'), h('th', null, 'Against'))),
          h('tbody', null, rest.map(([a, b]) =>
            h('tr', null, h('td', null, name(a)), h('td', { class: 'num' }, text(rec(a, b))), h('td', null, name(b))))))),
    ],
  ];
}

SAA.views.leaderboard = (params) => {
  const idx = SAA.index;
  const setId = params.get('set') || idx.evalSets[0]?.id;
  const set = idx.evalSets.find((s) => s.id === setId) || idx.evalSets[0];
  if (!set) {
    return h('div', null, h('h1', null, 'Leaderboard'),
      h('p', { class: 'muted' }, `Arena ${idx.title} has no eval set yet.`));
  }
  const board = idx.leaderboards[set.id];
  const insights = idx.insights[set.id] || [];

  const tabs = h('div', { class: 'tabs', role: 'tablist' }, idx.evalSets.map((s) =>
    h('button', { class: 'tab', role: 'tab', 'aria-selected': String(s.id === set.id),
      onclick: () => SAA.go(`/?set=${encodeURIComponent(s.id)}`) }, `${s.title} · ${s.boards} boards`)));

  const body = board.teams.length === 0
    ? h('p', { class: 'muted' }, 'No rated games on this set yet.')
    : [
        !board.converged && h('p', { class: 'failed' }, 'Warning: the rating fit did not converge — treat these numbers with suspicion.'),
        leaderboardTable(board),
        h('p', { class: 'muted small' },
          `${board.games} rated games. Elo from a Bradley–Terry fit over every game in scope; 400 points ≈ 10:1 odds. `,
          `Intervals are bootstrap 95%. Click a team to see its games. `,
          'Assn. is games lost by revealing the assassin, Forf. games lost by forfeit, Tok/game output tokens per game in thousands. Click a header to sort by it; # is always the rank by Elo.'),
        insights.length > 0 && h('section', { class: 'set-insights', 'aria-labelledby': 'set-insights-h' },
          h('h2', { id: 'set-insights-h' }, 'Insights'),
          h('p', { class: 'muted small' }, `From the rated games on this set. `,
            h('a', { href: SAA.href('/insights') }, 'See what every run says →')),
          h('div', { class: 'insights' }, insights.map((i) =>
            h('div', { class: 'card insight' }, h('div', { class: 'kind' }, i.kind), h('div', null, i.text))))),
        costChart(board) && h('section', { 'aria-labelledby': 'cost-h' },
          h('h2', { id: 'cost-h' }, 'Strength for the money'),
          h('div', { class: 'cost-row' }, costChart(board), valueTable(board)),
          h('p', { class: 'muted small' },
            'Each point is a team; hover a point for its full name, rank, rating and cost. Filled points are on the cost frontier: no other team is rated at least as high for less. ',
            'The grey line is the trend of Elo against log cost across these teams; the table ranks teams by how far above or below it they sit (Elo has no true zero, so Elo per dollar would mislead). * marks a provisional team. ',
            `Cost is both roles’ tokens at list prices as of ${idx.pricesAsOf}; ~ in the table marks a price taken from a third-party page; open models run locally are estimated at their OpenRouter price.`)),
        spendSection(idx.spend),
        h('h2', null, 'Head to head'),
        headToHead(board),
      ];

  return h('div', null,
    h('section', { class: 'intro', 'aria-label': 'About this site' },
      h('p', { class: 'intro-lede' }, 'AI models play a word-guessing spy game against each other. This is the scoreboard.'),
      h('p', null,
        'On each team a spymaster gives a one-word clue for the team’s own words, one that must also steer clear of the other team’s words and a hidden “assassin” that loses the game outright. An operative then guesses which words it means. ',
        'Teams meet head to head, so every game has a winner and no human judges are needed. ',
        h('a', { href: SAA.href('/about') }, 'How it works →'),
        SAA.featuredGames().length > 0 && [' · ', h('a', { href: SAA.href('/games') }, 'Games worth reading →')])),
    h('h1', null, 'Leaderboard'),
    SAA.site.versions.length > 1 && h('p', { class: 'muted small' }, `Arena ${idx.title}. ${idx.summary} Ratings are never compared across versions.`),
    idx.evalSets.length > 1 && tabs,
    h('p', { class: 'muted small' }, set.description),
    body);
};

// ---------------------------------------------------------------------- games

function outcomeText(g) {
  if (g.outcome === 'voided') return h('span', { class: 'muted' }, 'voided (provider failure)');
  if (g.outcome === 'draw') return h('span', null, 'draw (turn cap)');
  return h('span', { class: `pill ${g.winner}` }, `${g.winner} wins`, h('span', { class: 'muted' }, ` · ${g.endKind}`));
}

const COMMUNITY_TITLE = 'A visitor started this run and paid for it with their own API keys. The arena played the games.';
SAA.communityBadge = () => h('span', { class: 'badge', title: COMMUNITY_TITLE }, 'community run');

/** Who asked for a run: someone on GitHub, a visitor, or the maintainer. */
function askedBy(origin) {
  const issue = (label) => h('a', { href: `${REPO}/issues/${origin.issue}`, onclick: (e) => e.stopPropagation() }, label);
  if (origin?.kind === 'own-keys') {
    return origin.issue ? h('span', null, SAA.communityBadge(), ' ', issue(`issue #${origin.issue}`)) : SAA.communityBadge();
  }
  if (origin?.kind === 'request') {
    return h('span', null, `${origin.by}, `, issue(`request #${origin.issue}`));
  }
  return h('span', { class: 'muted' }, 'maintainer');
}
SAA.askedBy = askedBy;

SAA.views.games = (params) => {
  const idx = SAA.index;
  const team = params.get('team') || '', run = params.get('run') || '', onBoard = params.get('board') || '';
  const boards = [...new Set(idx.games.map((g) => g.boardId))].sort();
  const rows = idx.games.filter((g) => (!team || g.red === team || g.blue === team) && (!run || g.runId === run) &&
    (!onBoard || g.boardId === onBoard));
  const go = (k, v) => {
    const p = new URLSearchParams(params); v ? p.set(k, v) : p.delete(k);
    SAA.go(`/games${p.toString() ? `?${p}` : ''}`);
  };
  const select = (key, current, options, all) =>
    h('select', { 'aria-label': all, onchange: (e) => go(key, e.target.value) },
      h('option', { value: '' }, all),
      options.map(([v, label]) => h('option', { value: v, selected: v === current }, label)));

  const shown = rows.slice(0, 300);
  return h('div', null,
    h('h1', null, 'Games'),
    // Only on the whole list: someone who has filtered is looking for something else.
    !team && !run && !onBoard && SAA.featuredGames().length + SAA.foundGames().length > 0 && [SAA.featuredSection(), h('h2', null, 'All games')],
    h('div', { class: 'filters' },
      select('team', team, Object.values(idx.teams).map((t) => [t.id, t.label]), 'All teams'),
      select('run', run, idx.runs.map((r) => [r.runId, `${r.runId} · ${gameCount(r.games)}`]), 'All runs'),
      select('board', onBoard, boards.map((b) => [b, b]), 'All boards')),
    h('p', { class: 'muted small' }, `${gameCount(rows.length)}${rows.length > shown.length ? ` — showing the latest ${shown.length}` : ''}.`),
    h('div', { class: 'table-wrap' },
      h('table', null,
        h('thead', null, h('tr', null, ['Board', 'Red', 'Blue', 'Result', 'Turns', 'Played'].map((t) => h('th', null, t)))),
        h('tbody', null, shown.map((g) =>
          h('tr', { class: 'clickable', onclick: () => SAA.go(`/game/${encodeURIComponent(g.gameId)}`) },
            h('td', { class: 'mono' }, g.boardId, g.replay > 0 && h('span', { class: 'badge' }, `replay ${g.replay}`),
              g.otherHarness && h('span', { class: 'badge warn', title: 'Played under a different harness; not rated here' }, 'other harness'),
              g.unranked && h('span', { class: 'badge warn', title: 'Involves a test bot or a local endpoint with no declared build; listed but never rated' }, 'unranked'),
              g.selfHosted && h('span', { class: 'badge', title: SELF_HOSTED_TITLE }, 'self-hosted'),
              g.community && SAA.communityBadge()),
            h('td', { class: 'wrap' }, h('span', { class: 'pill red' }, SAA.teamLabel(g.red)), g.startingTeam === 'red' && h('span', { class: 'badge' }, 'moved first')),
            h('td', { class: 'wrap' }, h('span', { class: 'pill blue' }, SAA.teamLabel(g.blue)), g.startingTeam === 'blue' && h('span', { class: 'badge' }, 'moved first')),
            h('td', null, outcomeText(g)),
            h('td', { class: 'num' }, g.turns),
            h('td', { class: 'muted small' }, fmt.date(g.startedAt))))))));
};
SAA.outcomeText = outcomeText;

// ----------------------------------------------------------------------- runs

/** A run's teams, one to a line; a long list is folded away behind its count. */
function teamList(ids) {
  const list = h('ul', { class: 'teams' }, ids.map((id) => h('li', null, SAA.teamLabel(id))));
  return ids.length <= 3 ? list
    : h('details', { onclick: (e) => e.stopPropagation() }, h('summary', null, `${ids.length} teams`), list);
}

SAA.views.runs = () => {
  const runs = SAA.index.runs;
  const withdrawn = (SAA.site.withdrawn || []).filter((w) => w.version === SAA.index.id);
  return h('div', null,
    h('h1', null, 'Runs'),
    h('p', { class: 'muted' }, 'Each run is one batch of games. Boards are replayed across runs — models are not deterministic, so every replay is another rated game.'),
    SAA.site.totals?.spend != null && h('p', { class: 'muted small' }, 'List cost is what a run’s hosted models cost at list price, both teams together. Arena ' + SAA.index.title + ': ' + money(SAA.index.spend?.total) + ' so far; every version: ' + money(SAA.site.totals.spend) + '.'),
    runs.length === 0 ? h('p', { class: 'muted' }, 'No runs yet.') :
    h('div', { class: 'table-wrap' },
      h('table', null,
        h('thead', null, h('tr', null, ['Run', 'Started', 'Asked for by', 'Eval set', 'Games', 'Rated', 'Voided', 'List cost', 'Teams'].map((t) => h('th', { class: ['Games', 'Rated', 'Voided', 'List cost'].includes(t) ? 'num' : null }, t)))),
        h('tbody', null, runs.map((r) =>
          h('tr', { class: 'clickable', onclick: () => SAA.go(`/games?run=${encodeURIComponent(r.runId)}`) },
            h('td', { class: 'mono' }, r.runId, !r.inScope && h('span', { class: 'badge warn' }, 'other harness')),
            h('td', { class: 'muted small' }, fmt.date(r.startedAt)),
            h('td', null, askedBy(r.origin)),
            h('td', null, r.evalSet),
            h('td', { class: 'num' }, r.games), h('td', { class: 'num' }, r.rated), h('td', { class: 'num' }, r.voided),
            h('td', { class: 'num', title: r.costPartial ? 'At least this much: some turns reported no token counts' : 'Hosted models at list price' }, r.cost == null ? '—' : (r.costPartial ? '≥ ' : '') + money(r.cost)),
            h('td', { class: 'run-teams' }, teamList(r.teams))))))),
    withdrawn.length > 0 && h('div', null,
      h('h2', null, 'Withdrawn runs'),
      h('p', { class: 'muted' }, 'Taken out of the results by the maintainer. None of their games count anywhere on this site.'),
      h('ul', null, withdrawn.map((w) => h('li', null,
        h('span', { class: 'mono' }, w.runId), ` · ${gameCount(w.gameIds.length)} · `, askedBy(w.origin),
        ` · withdrawn ${fmt.date(w.at)}${w.reason ? `: ${w.reason}` : ''}`)))));
};

// ---------------------------------------------------------------------- about

// A made-up board for the worked example. r/b = Red's/Blue's agents,
// n = bystander, a = the assassin.
const DEMO_BOARD = [
  ['APPLE', 'r'], ['FISH', 'b'], ['BOAT', 'r'], ['KNIGHT', 'n'], ['CLOCK', 'b'],
  ['SHEET', 'n'], ['MOON', 'r'], ['BANK', 'b'], ['STORM', 'a'], ['PIANO', 'r'],
  ['CROWN', 'b'], ['GARDEN', 'n'], ['WIND', 'r'], ['TRAIN', 'r'], ['HONEY', 'b'],
  ['TOWER', 'n'], ['LION', 'r'], ['PAPER', 'b'], ['GLASS', 'r'], ['DOCTOR', 'n'],
  ['SNOW', 'b'], ['CASTLE', 'r'], ['RING', 'n'], ['BRIDGE', 'b'], ['PEN', 'n'],
];
const DEMO_KIND = { r: 'redAgent', b: 'blueAgent', n: 'bystander', a: 'assassin' };
const DEMO_STEPS = [
  { view: 'key', who: 'Spymaster',
    text: 'The spymaster sees the secret key: Red’s 9 agents, Blue’s 8, 7 bystanders (beige) and 1 assassin (black).' },
  { view: 'key', who: 'Spymaster', target: ['BOAT', 'WIND'], avoid: ['STORM', 'FISH', 'SHEET'],
    text: 'Red wants BOAT and WIND (green). The clue has to point at those and away from everything else, above all the dashed ones: STORM, the assassin; FISH, one of Blue’s; and SHEET, a bystander with a sailing ring to it.' },
  { view: 'words', who: 'Spymaster', clue: true,
    text: 'Clue: SAIL, for 2 words. Now the operative takes over. It sees only the words, never the key.' },
  { view: 'words', who: 'Operative', clue: true, revealed: ['BOAT'],
    text: 'It reveals BOAT: one of Red’s agents. A correct guess earns another.' },
  { view: 'words', who: 'Operative', clue: true, revealed: ['BOAT', 'WIND'],
    text: 'WIND: another of Red’s. Both words found. It may stop now, or try one more (up to the number plus one).' },
  { view: 'words', who: 'Operative', clue: true, revealed: ['BOAT', 'WIND', 'SHEET'],
    text: 'It pushes its luck with SHEET: a bystander. No points lost, but Red’s turn is over and Blue plays.' },
  { view: 'words', who: 'What if…', clue: true, revealed: ['BOAT', 'WIND', 'STORM'],
    text: 'Had it guessed STORM instead, it would have revealed the assassin, and Red would lose on the spot.' },
];

/** The worked example: one turn, stepped through on a timer, with controls. */
function turnDemo() {
  const reduce = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;
  let step = 0, playing = !reduce, timer = null;
  const cells = new Map(DEMO_BOARD.map(([w]) => [w, h('div', { class: 'cell' }, w)]));
  const board = h('div', { class: 'board demo-board', role: 'img', 'aria-label': 'Example board' }, [...cells.values()]);
  const view = h('span', { class: 'badge' }), clue = h('div', { class: 'demo-clue' });
  const caption = h('p', { class: 'demo-caption', 'aria-live': 'polite' });
  const count = h('span', { class: 'muted small' });
  const playBtn = h('button', { class: 'plain', onclick: () => { playing = !playing; schedule(); paint(); } });
  const go = (d) => { step = (step + d + DEMO_STEPS.length) % DEMO_STEPS.length; schedule(); paint(); };

  function paint() {
    const s = DEMO_STEPS[step], revealed = s.revealed || [];
    for (const [w, k] of DEMO_BOARD) {
      const shown = s.view === 'key' || revealed.includes(w);
      const cls = ['cell'];
      if (shown) cls.push(DEMO_KIND[k]);
      if (s.view === 'key' && !s.target?.includes(w) && !s.avoid?.includes(w) && s.target) cls.push('dim');
      if (s.target?.includes(w)) cls.push('mark-target');
      if (s.avoid?.includes(w)) cls.push('mark-avoid');
      if (revealed.at(-1) === w) cls.push('just', 'flip');
      cells.get(w).className = cls.join(' ');
    }
    view.textContent = s.view === 'key' ? 'Spymaster’s view' : 'Operative’s view';
    clue.replaceChildren(s.clue
      ? h('span', null, 'Red’s clue ', h('span', { class: 'clue-word' }, 'SAIL'), h('span', { class: 'clue-num' }, '2'))
      : h('span', { class: 'muted' }, 'Red’s spymaster is thinking…'));
    caption.replaceChildren(h('strong', null, s.who.endsWith('…') ? `${s.who} ` : `${s.who}. `), s.text);
    count.textContent = `Step ${step + 1} of ${DEMO_STEPS.length}`;
    playBtn.textContent = playing ? 'Pause' : 'Play';
  }
  function schedule() {
    clearTimeout(timer);
    if (!playing) return;
    timer = setTimeout(() => {
      // The page was navigated away from: stop for good.
      if (!root.isConnected) return;
      go(1);
    }, step === DEMO_STEPS.length - 1 ? 6000 : 4200);
  }
  const root = h('figure', { class: 'demo card' },
    h('div', { class: 'demo-top' }, view, clue),
    board,
    caption,
    h('div', { class: 'demo-controls' },
      h('button', { class: 'plain', 'aria-label': 'Previous step', onclick: () => go(-1) }, '←'),
      playBtn,
      h('button', { class: 'plain', 'aria-label': 'Next step', onclick: () => go(1) }, '→'),
      count));
  paint();
  // Start once it is on the page.
  setTimeout(schedule, 0);
  return root;
}

/** The ways a game can end, as a row of small cards. */
function endingsDiagram(hz) {
  const end = (tile, tileText, title, text) => h('div', { class: 'ending card' },
    h('div', { class: `cell ${tile}` }, tileText), h('div', null, h('strong', null, title), h('div', { class: 'small muted' }, text)));
  return h('div', { class: 'endings' },
    end('redAgent', 'LAST AGENT', 'Rated win', 'A team’s last agent is revealed.'),
    end('assassin', 'ASSASSIN', 'Rated loss', 'A team reveals the assassin, and loses on the spot.'),
    end('forfeit', '✕ ✕ ✕', 'Loss by forfeit', `A team cannot produce a legal move ${hz.forfeitLossStreak} turns in a row. Running out of output tokens counts: the budget is part of the team’s settings.`),
    end('bystander', `${hz.maxTurns} TURNS`, 'Rated draw', `${hz.maxTurns} turns pass with no winner.`),
    end('voided', 'OUTAGE', 'Voided', 'A provider fails (outage, rate limit, quota). The game is never rated: it says nothing about either team.'));
}

/** Every pairing plays each board twice, sides swapped. */
function swapDiagram() {
  const game = (n, red, blue) => h('div', { class: 'swap-game card' },
    h('div', { class: 'small muted' }, `Game ${n} · board 17`),
    h('div', null, h('span', { class: 'pill red' }, red), h('span', { class: 'badge' }, 'moves first')),
    h('div', null, h('span', { class: 'pill blue' }, blue)));
  return h('div', { class: 'swap', role: 'img', 'aria-label': 'Team A and Team B play board 17 twice, swapping colours' },
    game(1, 'Team A', 'Team B'), h('div', { class: 'swap-arrow', 'aria-hidden': 'true' }, '⇄', h('div', { class: 'small muted' }, 'sides swapped')),
    game(2, 'Team B', 'Team A'));
}

SAA.views.about = () => {
  const hz = SAA.index.harness;
  const li = (...c) => h('li', null, ...c);
  return h('div', { class: 'prose' },
    h('h1', null, 'How it works'),
    h('p', null, 'Two teams race to find their own agents on a 5×5 grid of words. Each team is a pair of models: a ', h('strong', null, 'spymaster'), ', who sees the hidden key and gives a one-word clue with a number, and an ', h('strong', null, 'operative'), ', who sees only the words and decides which cards to reveal. A good clue points at the team’s own words and away from the rest: the other team’s agents, the bystanders, and the assassin. Reveal the assassin and you lose on the spot.'),
    h('p', { class: 'muted small' }, 'The game is based on ', h('em', null, 'Codenames'), ' by Vlaada Chvátil. The arena is an independent project, not affiliated with or endorsed by its publisher.'),
    h('h2', null, 'An example turn'),
    turnDemo(),
    hz.guessing !== 'oneAtATime' && h('p', { class: 'muted small' }, 'The example shows later versions, where the operative reveals one card at a time. In this version it commits its whole list of guesses at once.'),
    hz.guessing === 'oneAtATime'
      ? [h('h2', null, `How a turn is played (arena ${SAA.index.title})`),
         h('ul', null,
           li(h('strong', null, 'One card at a time. '), 'The operative reveals a card, is told what it was, and is asked again: another card, or stop. It may reveal up to the clue’s number plus one.'),
           li(h('strong', null, 'Everyone sees the table. '), 'Both roles are shown every earlier clue, number and reveal by both teams, so a word an earlier clue pointed at can still be picked up later.'),
           li(h('strong', null, 'Declared targets. '), 'With each clue the spymaster names the words it means. The operative never sees them, nor the spymaster’s reasoning; they are published with the game.'),
           li(h('strong', null, 'Rules, not strategy. '), 'Both prompts state the rules in full and what each choice can cost. Neither gives advice: how bold a clue to give, and when to stop guessing, are the model’s own call.'))]
      : SAA.site.versions.length > 1 && [h('h2', null, `How a turn is played (arena ${SAA.index.title})`),
         h('p', null, 'The operative commits its whole list of guesses in one move, in the order it wants them revealed, and sees only the current clue. Later versions play one card at a time.')],
    h('h2', null, 'How a game ends'),
    endingsDiagram(hz),
    h('h2', null, 'Why it is a hard test'),
    h('p', null, 'The rules fit on a page, and the words are ordinary. What makes the game hard is that every move is a judgement about another mind, made through a channel one word wide.'),
    h('ul', null,
      li(h('strong', null, 'The clue has to work for the partner, not the clue-giver. '), 'A spymaster that knows the key can find a word that links its cards; the hard part is predicting what an operative ', h('em', null, 'without'), ' the key will read into it. “Mercury” may mean planet to one reader and thermometer to the next. Good clues come from modelling the partner, not from knowing the answer.'),
      li(h('strong', null, 'Every clue is a search with traps. '), 'One word has to pull towards several of your cards and away from the other team’s, the bystanders and the assassin, all on the same 25-card board. The more cards a clue reaches for, the looser it gets, and the more likely it is to drag in a wrong one.'),
      li(h('strong', null, 'Risk is the model’s own call. '), 'A clue for three wins faster than a clue for one, if the operative gets it. The operative chooses when to stop: one guess too many can hand the other team a card or end the game. The game measures calibration — knowing how sure you are — as much as knowledge.'),
      li(h('strong', null, 'The board keeps changing. '), 'Each reveal changes what is left on the board, so a clue that was safe last turn may not be safe now, and a word reads differently once its neighbours are gone. Every move has to be judged against the board as it stands.'),
      li(h('strong', null, 'There is no answer key to learn. '), 'No clue is the right one; a clue is good if this partner gets it on this board. Results come from games, not from matching reference answers, so there is nothing to memorise from the internet and no grader to please.'),
      li(h('strong', null, 'It does not saturate. '), 'Teams are rated against each other, not against a fixed score. When models improve, they meet stronger opponents, so the top of the board stays contested instead of bunching at 100%.')),
    h('h2', null, 'Why the numbers are comparable'),
    h('ul', null,
      li(h('strong', null, 'Frozen boards. '), 'Every leaderboard is scoped to one eval set whose boards never change. The sets nest — small ⊂ medium ⊂ large — so a game on a shared board counts toward every set containing it.'),
      li(h('strong', null, 'A frozen harness. '), 'The prompts, retry policy and outcome rules are pinned by a fingerprint. Games played under any other harness are listed but never rated alongside these.'),
      li(h('strong', null, 'The same request for every provider. '), 'No server-side schema and no temperature, because no such feature behaves the same everywhere. Models answer in JSON; replies are validated, and a rejected reply gets a repair turn.'),
      li(h('strong', null, 'Hosted, or self-hosted with a published build. '), 'Most teams play through a provider’s own API. A team marked ', h('strong', null, 'self-hosted'), ' is an open-weight model the arena operator ran on their own hardware: its weights hash, quantization, runtime, context length and sampling settings are part of the team’s identity and shown on each of its games, so anyone with the same build can re-run it. For now only the operator can add self-hosted teams.'),
      li(h('strong', null, 'Both sides of every board. '), 'Each pairing plays each board twice with the sides swapped, which cancels the first-move edge and any board that favours a colour.')),
    swapDiagram(),
    h('h2', null, 'Ratings'),
    h('p', null, 'Elo comes from a Bradley–Terry fit over every game in scope, so the leaderboard does not depend on the order games were played. 400 points is roughly 10:1 odds. Intervals are 95% bootstrap intervals. Teams that have played under half of a set’s boards are marked provisional.'),
    h('h2', null, 'Traces'),
    h('p', null, 'Every game records each actor’s move and every model call behind it — the exact messages sent and the answer. Reasoning is shown when the provider returns it, and labelled honestly: some providers return the model’s full reasoning, some only a summary, some nothing.'),
    h('h2', null, 'Feedback'),
    h('p', null, 'Want a model added? ', h('a', { href: SAA.href('/request') }, 'Request a run'), ' and see what it would cost. ',
      'Spotted a bug, or have a question about a result? ',
      h('a', { href: `${REPO}/issues/new/choose`, rel: 'noopener' }, 'Open an issue'),
      ' or ', h('a', { href: `${REPO}/discussions`, rel: 'noopener' }, 'start a discussion'),
      ' on GitHub. Security problems: please ', h('a', { href: `${REPO}/security/advisories/new`, rel: 'noopener' }, 'report them privately'), '.'),
    h('p', { class: 'muted small mono' }, `harness ${hz.id} · ${hz.fingerprint}`));
};

// --------------------------------------------------------------------- router

/** Tabs for the arena versions, and nav links that stay inside the shown one. */
function paintChrome(name) {
  const site = SAA.site, idx = SAA.index;
  const section = { leaderboard: '/', game: '/games' }[name] ?? `/${name}`;
  const box = document.getElementById('versions');
  box.hidden = site.versions.length < 2;
  box.replaceChildren(...site.versions.map((v) =>
    h('a', { class: 'version', href: SAA.href(section, v.id), title: v.summary,
      'aria-current': v.id === idx.id ? 'true' : null }, v.title)));
  document.querySelectorAll('nav a').forEach((a) => {
    a.setAttribute('href', SAA.href(a.dataset.path));
    a.classList.toggle('active', a.dataset.nav === (name === 'game' ? 'games' : name));
  });
  document.querySelector('a.brand').setAttribute('href', SAA.href('/'));
  document.getElementById('footer-meta').textContent =
    `${site.totals.games} games recorded · updated ${fmt.date(site.generatedAt)} · harness ${idx.harness.id}`;
}

/** "Insights · Secret Agent Arena"; a game is named by its two teams. */
function pageTitle(name, parts, node) {
  const idx = SAA.index, site = SAA.site;
  const game = name === 'game' && idx.games.find((g) => g.gameId === parts[1]);
  const page = game ? `${SAA.teamLabel(game.red)} vs ${SAA.teamLabel(game.blue)}, board ${game.boardId}`
    // The heading's own words, without a badge that follows them.
    : name === 'leaderboard' ? null : node.querySelector('h1')?.firstChild?.textContent;
  const old = idx.id === (site.defaultVersion ?? idx.id) ? '' : ` ${idx.title}`;
  return `${page ? `${page} · ` : ''}Secret Agent Arena${old}`;
}

async function render() {
  const app = document.getElementById('app');
  const [path, query = ''] = location.hash.replace(/^#/, '').split('?');
  const params = new URLSearchParams(query);
  const parts = path.split('/').filter(Boolean);
  const site = SAA.site;
  // A leading version id picks the tab. Links without one (every link shared
  // before versions existed) open the default version — except a game link,
  // which opens whichever version holds that game.
  let version = site.versions.find((v) => v.id === parts[0]);
  if (version) parts.shift();
  if (!version && parts[0] === 'game' && parts[1]) {
    const id = decodeURIComponent(parts[1]);
    version = site.versions.find((v) => v.games.some((g) => g.gameId === id));
  }
  SAA.index = version || site.versions.find((v) => v.id === site.defaultVersion) || site.versions[0];
  const name = parts[0] === 'game' ? 'game' : (parts[0] || 'leaderboard');
  paintChrome(name);
  try {
    const view = SAA.views[name];
    const node = view
      ? await view(params, parts.slice(1).map(decodeURIComponent))
      : h('div', { class: 'prose' },
          h('h1', null, 'Page not found'),
          h('p', null, 'There is no page at this address. ',
            h('a', { href: SAA.href('/') }, 'Go to the leaderboard →')));
    app.replaceChildren(node);
    document.title = pageTitle(name, parts.map(decodeURIComponent), node);
  } catch (e) {
    document.title = 'Secret Agent Arena';
    app.replaceChildren(h('p', { class: 'failed' }, `Could not show this page: ${e.message}`));
  }
  window.scrollTo(0, 0);
}

(async function start() {
  // One address only: the runs server and GitHub's sign-in know the site by its
  // main domain, so a page opened on www. moves there, keeping its place.
  if (location.hostname.startsWith('www.')) {
    location.replace(location.href.replace('//www.', '//'));
    return;
  }
  // Back from GitHub's sign-in page (own-keys.js) with a one-time code. Take it
  // out of the address bar and the history before anything else.
  const reply = new URLSearchParams(location.search);
  if (location.pathname === '/' && reply.has('state') && (reply.has('code') || reply.has('error'))) {
    SAA.signInReply = reply;
    history.replaceState(null, '', '/#/request');
  }
  // Pages live after the "#". An address typed without it (/about) is served
  // this same page by the host's fallback, so send it to the page it names.
  if (!location.hash && !/^\/(index\.html)?$/.test(location.pathname)) {
    location.replace('/#' + location.pathname + location.search);
    return;
  }
  try {
    const data = await getJson('/data/index.json');
    // An index written before versions existed is one version: v1.
    SAA.site = data.versions ? data : {
      generatedAt: data.generatedAt, notice: data.notice, defaultVersion: 'v1',
      versions: [{ id: 'v1', title: 'v1', summary: '', ...data }],
      totals: { games: data.totals.games },
    };
    if (!SAA.site.versions.length) throw new Error('the index lists no arena version');
  } catch (e) {
    document.getElementById('app').replaceChildren(
      h('p', { class: 'failed' }, `Could not load the arena data: ${e.message}`));
    return;
  }
  if (SAA.site.notice) {
    document.querySelector('.site-header').after(h('div', { class: 'notice', role: 'status' }, SAA.site.notice));
  }
  window.addEventListener('hashchange', render);
  render();
})();
