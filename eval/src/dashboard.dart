// Renders an enriched results map (see metrics.dart) as a single-file HTML
// dashboard: stat tiles, insights, win-rate bars, a head-to-head heatmap, a
// cost-vs-strength scatter, clue-quality small multiples, and a per-game
// turn-by-turn explorer.
//
// The output is fully self-contained (inline CSS/JS, no CDN or network
// fetches) so it works as a downloaded CI artifact opened from disk, and it
// styles both light and dark via prefers-color-scheme. Every chart has a
// table-view twin so no value is readable only through color or hover.

import 'dart:convert';

import 'metrics.dart';

String buildDashboardHtml(Map<String, dynamic> results) {
  // Idempotent: recomputes derived fields from the raw game log, so this
  // accepts either a live Aggregate.toJson() or an old results.json file.
  final enriched = enrichResults(results);
  final payload = jsonEncode(enriched).replaceAll('</', r'<\/');
  return '$_htmlHead$_css$_bodyOpen'
      '<script id="payload" type="application/json">$payload</script>\n'
      '<script>\n$_js</script>\n</body>\n</html>\n';
}

const _htmlHead = '''
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Secret Agent Arena model eval</title>
''';

const _css = r'''
<style>
:root {
  --surface-1: #fcfcfb;
  --page: #f9f9f7;
  --ink: #0b0b0b;
  --ink-2: #52514e;
  --muted: #898781;
  --grid: #e1e0d9;
  --baseline: #c3c2b7;
  --border: rgba(11,11,11,0.10);
  --neutral-mid: #f0efec;
  --good: #0ca30c;
  --bad: #d03b3b;
  --s1: #2a78d6; --s2: #1baf7a; --s3: #eda100;
  --s4: #008300; --s5: #4a3aa7; --s6: #e34948;
  --heat-lo: #e34948; --heat-hi: #2a78d6;
}
@media (prefers-color-scheme: dark) {
  :root {
    --surface-1: #1a1a19;
    --page: #0d0d0d;
    --ink: #ffffff;
    --ink-2: #c3c2b7;
    --muted: #898781;
    --grid: #2c2c2a;
    --baseline: #383835;
    --border: rgba(255,255,255,0.10);
    --neutral-mid: #383835;
    --s1: #3987e5; --s2: #199e70; --s3: #c98500;
    --s4: #008300; --s5: #9085e9; --s6: #e66767;
    --heat-lo: #e66767; --heat-hi: #3987e5;
  }
}
* { box-sizing: border-box; }
body {
  margin: 0; background: var(--page); color: var(--ink);
  font: 14px/1.45 system-ui, -apple-system, "Segoe UI", sans-serif;
}
main { max-width: 1080px; margin: 0 auto; padding: 24px 20px 64px; }
h1 { font-size: 22px; font-weight: 650; margin: 0 0 2px; }
h2 { font-size: 15px; font-weight: 650; margin: 0 0 12px; }
.sub { color: var(--ink-2); margin: 0 0 20px; }
.card {
  background: var(--surface-1); border: 1px solid var(--border);
  border-radius: 10px; padding: 18px 20px; margin: 0 0 16px;
}
.kpis { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px,1fr)); gap: 12px; margin-bottom: 16px; }
.kpi { background: var(--surface-1); border: 1px solid var(--border); border-radius: 10px; padding: 14px 16px; }
.kpi .label { color: var(--ink-2); font-size: 12px; }
.kpi .value { font-size: 26px; font-weight: 600; margin-top: 2px; }
.kpi .note { color: var(--muted); font-size: 12px; margin-top: 2px; }
ul.insights { margin: 0; padding-left: 18px; }
ul.insights li { margin: 6px 0; }
.rowchart { display: grid; grid-template-columns: 170px 1fr; gap: 6px 10px; align-items: center; }
.rowchart .name { text-align: right; color: var(--ink-2); font-size: 13px;
  white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.rowchart .track { position: relative; height: 22px; }
.rowchart .bar {
  position: absolute; left: 0; top: 2px; height: 18px; min-width: 2px;
  border-radius: 0 4px 4px 0; background: var(--bar-hue, var(--s1));
}
.rowchart .val {
  position: absolute; top: 1px; font-size: 12.5px; color: var(--ink);
  white-space: nowrap; padding-left: 8px;
}
.rowchart .val .wl { color: var(--muted); }
.axisnote { color: var(--muted); font-size: 12px; margin-top: 10px; }
table { border-collapse: collapse; width: 100%; font-size: 13px; }
th, td { text-align: left; padding: 6px 10px; border-bottom: 1px solid var(--grid); }
th { color: var(--ink-2); font-weight: 600; }
td.num, th.num { text-align: right; font-variant-numeric: tabular-nums; }
details.tblview { margin-top: 12px; }
details.tblview > summary { cursor: pointer; color: var(--ink-2); font-size: 12.5px; }
details.tblview[open] > summary { margin-bottom: 8px; }
.scrollx { overflow-x: auto; }
.heat { border-collapse: separate; border-spacing: 2px; font-size: 12.5px; }
.heat th { border: none; color: var(--muted); font-weight: 500; padding: 4px 6px; }
.heat td {
  border: none; border-radius: 4px; text-align: center; padding: 8px 6px;
  min-width: 74px; font-variant-numeric: tabular-nums;
}
.heat td.self { background: var(--surface-1); color: var(--muted); }
.legendrow { display: flex; flex-wrap: wrap; gap: 6px 16px; margin: 0 0 10px; font-size: 12.5px; color: var(--ink-2); }
.legendrow .key { display: inline-flex; align-items: center; gap: 6px; }
.swatch { width: 10px; height: 10px; border-radius: 3px; display: inline-block; }
.duo { display: grid; grid-template-columns: 1fr 1fr; gap: 24px; }
@media (max-width: 760px) { .duo { grid-template-columns: 1fr; } }
svg text { font: 12px system-ui, -apple-system, "Segoe UI", sans-serif; fill: var(--ink-2); }
svg .tick { font-variant-numeric: tabular-nums; fill: var(--muted); font-size: 11px; }
svg .dot-label {
  fill: var(--ink); font-size: 12px;
  paint-order: stroke; stroke: var(--surface-1); stroke-width: 3px; stroke-linejoin: round;
}
.gamelist details { border-top: 1px solid var(--grid); }
.gamelist details:last-child { border-bottom: 1px solid var(--grid); }
.gamelist summary {
  cursor: pointer; padding: 8px 4px; display: grid; gap: 8px;
  grid-template-columns: 24px minmax(160px, 2fr) 1fr 1fr 60px; align-items: center;
  font-size: 13px;
}
.gamelist summary .end { color: var(--ink-2); }
.gamelist summary .muted { color: var(--muted); }
.turns { padding: 4px 8px 14px 32px; }
.turn { margin: 6px 0; font-size: 13px; }
.teamchip {
  display: inline-block; min-width: 42px; text-align: center; font-size: 11.5px;
  border-radius: 4px; padding: 1px 6px; margin-right: 8px; color: #fff;
}
.teamchip.red { background: #c0392b; } .teamchip.blue { background: #2a63b8; }
.clue { font-weight: 650; }
.guess { display: inline-block; margin-left: 8px; color: var(--ink-2); white-space: nowrap; }
.guess .ok { color: var(--good); font-weight: 700; }
.guess .miss { color: var(--bad); font-weight: 700; }
.guess .kind { color: var(--muted); font-size: 11.5px; }
.fallback { color: var(--bad); font-size: 12.5px; }
#tip {
  position: fixed; pointer-events: none; z-index: 10; display: none;
  background: var(--ink); color: var(--page); font-size: 12.5px;
  padding: 6px 9px; border-radius: 6px; max-width: 280px;
}
footer { color: var(--muted); font-size: 12px; margin-top: 24px; }
</style>
</head>
''';

const _bodyOpen = '''
<body>
<main>
  <h1>Secret Agent Arena model eval</h1>
  <p class="sub" id="runline"></p>
  <div class="kpis" id="kpis"></div>
  <div class="card" id="insightsCard" hidden>
    <h2>Insights</h2>
    <ul class="insights" id="insights"></ul>
  </div>
  <div class="card">
    <h2>Standings — win rate over decisive games</h2>
    <div class="rowchart" id="standings"></div>
    <p class="axisnote">Bar length = win rate. Labels show win rate and W–L record.</p>
    <details class="tblview"><summary>Table view</summary>
      <div class="scrollx"><table id="standingsTable"></table></div>
    </details>
  </div>
  <div class="card">
    <h2>Head-to-head — row's wins vs column</h2>
    <div class="scrollx"><table class="heat" id="h2h"></table></div>
    <p class="axisnote">Cell shows wins–losses for the row config against the
    column config; blue = row dominates, red = column dominates, gray = even.</p>
  </div>
  <div class="card">
    <h2>Cost vs strength</h2>
    <div class="legendrow" id="scatterLegend"></div>
    <div id="scatter"></div>
    <details class="tblview"><summary>Table view</summary>
      <div class="scrollx"><table id="scatterTable"></table></div>
    </details>
  </div>
  <div class="card">
    <h2>Clue &amp; guess quality</h2>
    <div class="duo">
      <div>
        <h2 style="color:var(--ink-2);font-weight:600">Avg clue count (ambition)</h2>
        <div class="rowchart" id="clueChart"></div>
      </div>
      <div>
        <h2 style="color:var(--ink-2);font-weight:600">Guess accuracy</h2>
        <div class="rowchart" id="accChart"></div>
      </div>
    </div>
    <details class="tblview"><summary>Table view</summary>
      <div class="scrollx"><table id="qualityTable"></table></div>
    </details>
  </div>
  <div class="card">
    <h2>Games — expand for the turn-by-turn log</h2>
    <div class="gamelist" id="games"></div>
  </div>
  <div class="card">
    <h2>Config legend</h2>
    <div class="scrollx"><table id="legendTable"></table></div>
    <p class="axisnote">Haiku 4.5 rejects <code>output_config.effort</code> and
    adaptive thinking, so its tiers differ by extended-thinking budget; Sonnet
    and Opus use <code>output_config.effort</code>. This asymmetry is intrinsic
    to the models.</p>
  </div>
  <footer id="foot"></footer>
</main>
<div id="tip" role="status"></div>
''';

const _js = r'''
"use strict";
const data = JSON.parse(document.getElementById("payload").textContent);
const configs = data.configs || [];
const standings = data.standings || [];
const games = data.games || [];
const usage = data.usage || {};
const summary = data.summary || {};
const h2h = data.headToHead || {};

const SLOTS = ["--s1","--s2","--s3","--s4","--s5","--s6"];
const slotOf = {};   // config id -> fixed categorical slot (by canonical order)
configs.forEach((c, i) => { slotOf[c.id] = SLOTS[i % SLOTS.length]; });
const labelOf = {};
configs.forEach(c => { labelOf[c.id] = c.label || c.id; });

const pct  = v => (100 * (v || 0)).toFixed(0) + "%";
const pct1 = v => (100 * (v || 0)).toFixed(1) + "%";
const usd  = v => "$" + (v || 0).toFixed(2);
const esc  = s => String(s).replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;").replace(/"/g,"&quot;");
const el   = (sel) => document.querySelector(sel);
const cssVar = name => getComputedStyle(document.documentElement).getPropertyValue(name).trim();

// ---- header + KPIs ----
el("#runline").textContent =
  `${summary.games || 0} games · ${configs.length} configs · generated ${data.generatedAt || "n/a"}`;
const mins = Math.round((summary.totalDurationMs || 0) / 60000);
const kpis = [
  ["Games played", summary.games || 0, `${summary.decisiveGames || 0} decisive`],
  ["Assassin endings", summary.assassinGames || 0,
   summary.games ? pct((summary.assassinGames || 0) / summary.games) + " of games" : ""],
  ["API calls", (summary.apiCalls || 0).toLocaleString("en-US"), ""],
  ["Est. cost", usd(summary.totalCostUsd), "all configs"],
  ["Model time", mins >= 90 ? (mins / 60).toFixed(1) + "h" : mins + "m", "summed game clocks"],
];
el("#kpis").innerHTML = kpis.map(([l, v, n]) =>
  `<div class="kpi"><div class="label">${esc(l)}</div><div class="value">${esc(v)}</div>` +
  (n ? `<div class="note">${esc(n)}</div>` : "") + `</div>`).join("");

// ---- insights ----
if ((data.insights || []).length) {
  el("#insightsCard").hidden = false;
  el("#insights").innerHTML = data.insights.map(i => `<li>${esc(i)}</li>`).join("");
}

// ---- standings bars (single measure -> single hue) ----
el("#standings").innerHTML = standings.map(s => {
  const w = Math.max(0, Math.min(1, s.winRate || 0));
  return `<div class="name" title="${esc(labelOf[s.id])}">${esc(labelOf[s.id])}</div>` +
    `<div class="track" data-tip="${esc(labelOf[s.id])}: ${pct1(s.winRate)} · ${s.wins}W–${s.losses}L` +
    `${s.undecided ? ` · ${s.undecided} undecided` : ""}${s.assassinLosses ? ` · ${s.assassinLosses} assassin loss(es)` : ""}">` +
    `<div class="bar" style="width:${(w * 82).toFixed(1)}%"></div>` +
    `<div class="val" style="left:${(w * 82).toFixed(1)}%">${pct(s.winRate)} <span class="wl">${s.wins}–${s.losses}</span></div>` +
    `</div>`;
}).join("");
el("#standingsTable").innerHTML =
  `<tr><th>Config</th><th class="num">Win rate</th><th class="num">W</th><th class="num">L</th>` +
  `<th class="num">Undecided</th><th class="num">Assassin losses</th><th class="num">Fallback turns</th>` +
  `<th class="num">Invalid outputs</th><th class="num">Avg turns</th></tr>` +
  standings.map(s => `<tr><td>${esc(labelOf[s.id])}</td><td class="num">${pct1(s.winRate)}</td>` +
    `<td class="num">${s.wins}</td><td class="num">${s.losses}</td><td class="num">${s.undecided}</td>` +
    `<td class="num">${s.assassinLosses}</td><td class="num">${s.fallbackTurns}</td>` +
    `<td class="num">${(s.invalidOutputCount || 0)}${(s.invalidOutputCount || 0) > 0 ? ` (${pct1(s.invalidOutputRate || 0)})` : ""}</td>` +
    `<td class="num">${(s.avgTurns || 0).toFixed(1)}</td></tr>`).join("");

// ---- head-to-head heatmap (diverging around an even 50% split) ----
function hexToRgb(h) {
  h = h.replace("#", "");
  return [parseInt(h.slice(0,2),16), parseInt(h.slice(2,4),16), parseInt(h.slice(4,6),16)];
}
function mix(a, b, t) { return a.map((v, i) => Math.round(v + (b[i] - v) * t)); }
function heatColor(share) {
  const lo = hexToRgb(cssVar("--heat-lo")), hi = hexToRgb(cssVar("--heat-hi"));
  const midHex = cssVar("--neutral-mid");
  const mid = hexToRgb(midHex.length === 7 ? midHex : "#f0efec");
  const c = share < 0.5 ? mix(mid, lo, (0.5 - share) * 2) : mix(mid, hi, (share - 0.5) * 2);
  return c;
}
function inkFor(rgb) {
  const lum = (0.299 * rgb[0] + 0.587 * rgb[1] + 0.114 * rgb[2]) / 255;
  return lum > 0.6 ? "#0b0b0b" : "#ffffff";
}
const shortId = id => id.replace("-medium", "·med").replace("-max", "·max");
{
  const ids = configs.map(c => c.id);
  let html = "<tr><th></th>" + ids.map(id => `<th>${esc(shortId(id))}</th>`).join("") + "</tr>";
  for (const a of ids) {
    html += `<tr><th style="text-align:right">${esc(shortId(a))}</th>`;
    for (const b of ids) {
      if (a === b) { html += `<td class="self">–</td>`; continue; }
      const w = (h2h[a] || {})[b] || 0, l = (h2h[b] || {})[a] || 0;
      if (w + l === 0) { html += `<td class="self">·</td>`; continue; }
      const rgb = heatColor(w / (w + l));
      html += `<td style="background:rgb(${rgb})" ` +
        `data-tip="${esc(labelOf[a])} beat ${esc(labelOf[b])} ${w} of ${w + l} game(s)">` +
        `<span style="color:${inkFor(rgb)}">${w}–${l}</span></td>`;
    }
    html += "</tr>";
  }
  el("#h2h").innerHTML = html;
}

// ---- cost vs strength scatter ----
{
  const pts = standings.filter(s => (s.wins + s.losses) > 0);
  const W = 640, H = 330, m = { l: 46, r: 120, t: 14, b: 40 };
  const maxX = Math.max(0.01, ...pts.map(p => p.costPerGame || 0)) * 1.15;
  const x = v => m.l + (v / maxX) * (W - m.l - m.r);
  const y = v => H - m.b - v * (H - m.t - m.b);
  let svg = `<svg viewBox="0 0 ${W} ${H}" style="width:100%;height:auto" role="img" aria-label="Cost per game vs win rate scatter">`;
  for (const g of [0, 0.25, 0.5, 0.75, 1]) {
    svg += `<line x1="${m.l}" y1="${y(g)}" x2="${W - m.r}" y2="${y(g)}" stroke="${g === 0 ? cssVar("--baseline") : cssVar("--grid")}" stroke-width="1"/>` +
           `<text class="tick" x="${m.l - 8}" y="${y(g) + 4}" text-anchor="end">${g * 100}%</text>`;
  }
  const xticks = 4;
  for (let i = 0; i <= xticks; i++) {
    const v = maxX * i / xticks;
    svg += `<text class="tick" x="${x(v)}" y="${H - m.b + 18}" text-anchor="middle">$${v.toFixed(2)}</text>`;
  }
  svg += `<text x="${(m.l + W - m.r) / 2}" y="${H - 4}" text-anchor="middle">est. cost per game (USD)</text>`;
  // Dots first, then direct labels (nudged apart, halo'd) so no dot ever
  // paints over a label.
  const placed = [];
  const sorted = [...pts].sort((a, b) => y(a.winRate) - y(b.winRate));
  let labels = "";
  for (const p of sorted) {
    const lx = x(p.costPerGame) + 11;
    const lw = shortId(p.id).length * 7.2;
    const hitsADot = ly => sorted.some(o => o !== p &&
      x(o.costPerGame) > lx - 10 && x(o.costPerGame) < lx + lw + 4 &&
      Math.abs(y(o.winRate) - (ly - 4)) < 12);
    let ly = Math.max(m.t + 10, y(p.winRate) + 4);
    for (const o of placed) { if (Math.abs(o - ly) < 14) ly = o + 14; }
    while (hitsADot(ly) && ly < H - m.b - 4) ly += 14;
    ly = Math.min(ly, H - m.b - 4);
    placed.push(ly);
    const color = cssVar(slotOf[p.id]) || "#2a78d6";
    svg += `<circle cx="${x(p.costPerGame)}" cy="${y(p.winRate)}" r="6" fill="${color}" ` +
      `stroke="${cssVar("--surface-1")}" stroke-width="2" data-tip="${esc(labelOf[p.id])}: ` +
      `${pct1(p.winRate)} win rate at ${usd(p.costPerGame)}/game"/>`;
    labels += `<text class="dot-label" x="${x(p.costPerGame) + 11}" y="${ly}">${esc(shortId(p.id))}</text>`;
  }
  svg += labels + "</svg>";
  el("#scatter").innerHTML = svg;
  el("#scatterLegend").innerHTML = pts.map(p =>
    `<span class="key"><span class="swatch" style="background:var(${slotOf[p.id]})"></span>${esc(labelOf[p.id])}</span>`).join("");
  el("#scatterTable").innerHTML =
    `<tr><th>Config</th><th class="num">Win rate</th><th class="num">Cost/game</th><th class="num">Cost/win</th><th class="num">Total cost</th></tr>` +
    standings.map(s => `<tr><td>${esc(labelOf[s.id])}</td><td class="num">${pct1(s.winRate)}</td>` +
      `<td class="num">${usd(s.costPerGame)}</td><td class="num">${s.wins ? usd(s.costPerWin) : "—"}</td>` +
      `<td class="num">${usd(s.costUsd)}</td></tr>`).join("");
}

// ---- clue & guess quality small multiples (each single-hue) ----
function barRows(container, rows, hueVar, fmtVal, max) {
  el(container).innerHTML = rows.map(([label, v, tip]) =>
    `<div class="name" title="${esc(label)}">${esc(label)}</div>` +
    `<div class="track" data-tip="${esc(tip)}">` +
    `<div class="bar" style="--bar-hue:var(${hueVar});width:${(Math.max(0, v) / max * 78).toFixed(1)}%"></div>` +
    `<div class="val" style="left:${(Math.max(0, v) / max * 78).toFixed(1)}%">${fmtVal(v)}</div></div>`).join("");
}
{
  const rows = standings.filter(s => s.cluesGiven > 0);
  const maxClue = Math.max(1, ...rows.map(s => s.avgClueCount || 0));
  barRows("#clueChart", rows.map(s => [labelOf[s.id], s.avgClueCount || 0,
    `${labelOf[s.id]}: avg clue targets ${(s.avgClueCount || 0).toFixed(2)} over ${s.cluesGiven} clues`]),
    "--s1", v => v.toFixed(1), maxClue);
  barRows("#accChart", rows.map(s => [labelOf[s.id], s.guessAccuracy || 0,
    `${labelOf[s.id]}: ${pct1(s.guessAccuracy)} of guesses correct`]),
    "--s2", pct, 1);
  el("#qualityTable").innerHTML =
    `<tr><th>Config</th><th class="num">Clues</th><th class="num">Avg clue count</th>` +
    `<th class="num">Guesses/clue</th><th class="num">Guess accuracy</th><th class="num">First-guess accuracy</th></tr>` +
    standings.map(s => `<tr><td>${esc(labelOf[s.id])}</td><td class="num">${s.cluesGiven || 0}</td>` +
      `<td class="num">${(s.avgClueCount || 0).toFixed(1)}</td><td class="num">${(s.guessesPerClue || 0).toFixed(1)}</td>` +
      `<td class="num">${pct1(s.guessAccuracy)}</td><td class="num">${pct1(s.firstGuessAccuracy)}</td></tr>`).join("");
}

// ---- games explorer ----
const kindName = k =>
  k === "assassin" ? "assassin" : k === "neutral" ? "neutral" : k + " agent";
el("#games").innerHTML = games.map((g, i) => {
  const winner = g.winnerConfigId ? labelOf[g.winnerConfigId] || g.winnerConfigId : "undecided";
  const turns = (g.log || []).map(t => {
    const guesses = (t.guesses || []).map(x =>
      `<span class="guess"><span class="${x.correct ? "ok" : "miss"}">${x.correct ? "✓" : "✗"}</span> ` +
      `${esc(x.word)} <span class="kind">(${esc(kindName(x.kind))})</span></span>`).join("");
    const fb = t.clueFallback
      ? `<span class="fallback">no clue — ${esc(t.clueError || "fallback")}</span>`
      : `<span class="clue">${esc(t.clueWord)} · ${t.clueCount}</span>` +
        (t.guessFallback ? ` <span class="fallback">(guess fallback)</span>` : "") + guesses;
    return `<div class="turn"><span class="teamchip ${t.team}">${t.team}</span>` +
      `<span class="kind" style="color:var(--muted)">${esc(shortId(t.configId))}</span> ${fb}</div>`;
  }).join("");
  return `<details><summary>` +
    `<span class="muted">${i + 1}</span>` +
    `<span>${esc(shortId(g.redConfigId))} <span class="muted">(red)</span> vs ` +
    `${esc(shortId(g.blueConfigId))} <span class="muted">(blue)</span></span>` +
    `<span>${g.winnerConfigId ? "🏆 " + esc(winner) : "— undecided"}</span>` +
    `<span class="end">${esc(g.endReason || "")}</span>` +
    `<span class="muted">${g.turns} turns</span>` +
    `</summary><div class="turns">` +
    `<div class="turn" style="color:var(--muted)">board ${esc(g.boardId)} · ` +
    `${esc(g.startingTeam)} starts · ${Math.round((g.durationMs || 0) / 1000)}s</div>` +
    turns + `</div></details>`;
}).join("");

// ---- config legend ----
el("#legendTable").innerHTML =
  `<tr><th>Config</th><th>Model</th><th>Effort</th><th>How effort is applied</th></tr>` +
  configs.map(c => `<tr><td><code>${esc(c.id)}</code></td><td>${esc(c.model)}</td>` +
    `<td>${esc(c.effortTier)}</td><td>${esc(c.effortMechanism || "")}</td></tr>`).join("");

el("#foot").textContent =
  "Generated by eval/bin/run_eval.dart · rebuild anytime with: dart run eval/bin/build_dashboard.dart --in results.json";

// ---- shared tooltip (enhances; every value is also in a table view) ----
const tip = el("#tip");
document.addEventListener("mousemove", e => {
  const t = e.target.closest("[data-tip]");
  if (!t) { tip.style.display = "none"; return; }
  tip.textContent = t.getAttribute("data-tip");
  tip.style.display = "block";
  const pad = 14;
  let tx = e.clientX + pad, ty = e.clientY + pad;
  const r = tip.getBoundingClientRect();
  if (tx + r.width > innerWidth - 8) tx = e.clientX - r.width - pad;
  if (ty + r.height > innerHeight - 8) ty = e.clientY - r.height - pad;
  tip.style.left = tx + "px"; tip.style.top = ty + "px";
});
''';
