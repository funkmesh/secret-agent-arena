// Game viewer: replay a game move by move, and open the full trace behind any
// move. The trace (prompts, answers, reasoning) is a separate, larger file and
// is fetched only when someone asks for it.
'use strict';

(function () {
  const { h, fmt, getJson } = window.SAA;

  const FIDELITY = {
    full: 'The model’s own reasoning, as returned by the provider.',
    summarized: 'A provider-written SUMMARY of the model’s reasoning — this provider never returns the raw text.',
    none: 'This provider returns no reasoning for this model.',
  };

  /** Indices of cards revealed after the first `upto` events. */
  function revealedAfter(game, upto) {
    const words = game.board.words.map((w) => w.toUpperCase());
    const seen = new Map();
    game.events.slice(0, upto).forEach((e, i) => {
      for (const g of e.guesses || []) seen.set(words.indexOf(g.word.toUpperCase()), i);
    });
    return seen;
  }

  /** How many ordinary letters wide a word is: M and W are wider, I is narrow. */
  const letters = (word) => [...word.toUpperCase()]
    .reduce((n, c) => n + ('MW'.includes(c) ? 1.3 : c === 'I' ? 0.5 : 1), 0);

  function board(game, upto) {
    const seen = revealedAfter(game, upto);
    return h('div', { class: 'board', role: 'grid', 'aria-label': 'Board' },
      game.board.words.map((w, i) => {
        const revealed = seen.has(i);
        const just = revealed && seen.get(i) === upto - 1;
        const cell = h('div', {
          class: `cell ${game.board.kinds[i]}${revealed ? '' : ' hidden-now'}${just ? ' just' : ''}`,
          title: `${game.board.kinds[i]}${revealed ? ' — revealed' : ' — not yet revealed'}`,
        }, w);
        // On a narrow screen a long word is set smaller, so that it fits (styles.css).
        cell.style.setProperty('--letters', letters(w));
        return cell;
      }));
  }

  function callBlock(call, n, fidelity) {
    const last = call.messages[call.messages.length - 1];
    return h('div', { class: 'call' },
      h('div', { class: 'small muted' },
        (call.step == null ? '' : `Decision ${call.step + 1} · `) +
        `Call ${n} · ${(call.latencyMs / 1000).toFixed(1)}s · ` +
          (call.outputTokens == null ? '' : `${(call.inputTokens ?? 0).toLocaleString()} tokens in, ${call.outputTokens.toLocaleString()} out · `) +
          `limit ${call.maxTokens.toLocaleString()} output tokens`,
        call.fault && h('span', { class: 'badge warn' }, `model fault: ${call.fault}`),
        call.error && !call.fault && h('span', { class: 'badge warn' }, 'provider error')),
      call.error && h('p', { class: 'failed small' }, call.error),
      h('div', { class: 'label' }, 'Answer'),
      h('pre', null, call.answer || '(no answer text)'),
      h('div', { class: 'label' }, 'Reasoning'),
      h('p', { class: 'muted small' }, FIDELITY[fidelity] || ''),
      call.thinking ? h('pre', null, call.thinking) : h('p', { class: 'muted small' }, '(none returned)'),
      h('details', null,
        h('summary', null, `Exactly what was sent (${call.messages.length} messages)`),
        call.messages.map((m) => [h('div', { class: 'label' }, m.role), h('pre', null, m.content)])),
      last && last.role === 'user' && call.messages.length > 2 &&
        h('p', { class: 'muted small' }, 'This was a repair turn: the model was shown its rejected reply and the reason.'));
  }

  function eventCard(game, e, i, state) {
    const fidelity = game.configs?.[e.configId]?.thinkingFidelity;
    const traceBox = h('div', null);
    const showTrace = async (btn) => {
      btn.disabled = true;
      btn.textContent = 'Loading trace…';
      try {
        state.trace ??= await getJson(`${SAA.site.traceBase || '/data/traces/'}${encodeURIComponent(game.gameId)}.json`);
        const full = state.trace.events.find((x) => x.seq === e.seq);
        traceBox.replaceChildren(...(full?.calls || []).map((c, n) => callBlock(c, n + 1, fidelity)));
        btn.remove();
      } catch (err) {
        btn.disabled = false;
        btn.textContent = `Could not load the trace (${err.message}) — retry`;
      }
    };

    // Harness v2 onward: why the guessing ended.
    const STOP = {
      pass: 'chose to stop', limit: 'used every guess', failed: 'gave no legal decision — turn ended',
    };
    const body = e.role === 'spymaster'
      ? (e.ok
          ? h('span', null, h('span', { class: 'clue-word' }, e.clue.word.toUpperCase()), ` for ${e.clue.count}`)
          : h('span', { class: 'failed' }, 'No legal clue — turn forfeited'))
      : (e.ok
          ? h('span', null, (e.guesses || []).map((g) =>
              h('span', { class: `guess ${g.correct ? 'ok' : 'bad'}`, title: g.kind }, `${g.correct ? '✓' : '✗'} ${g.word}`)),
              STOP[e.stop] && h('span', { class: 'muted small' }, ` · ${STOP[e.stop]}`))
          : h('span', { class: 'failed' }, 'No legal guess — turn forfeited'));
    // The spymaster's declared targets were private during the game.
    const found = new Set((game.events[i + 1]?.turn === e.turn ? game.events[i + 1].guesses || [] : []).map((g) => g.word));
    const targets = e.targets && h('div', { class: 'small muted' },
      'Meant (hidden from the operative): ',
      e.targets.map((t) => h('span', { class: `guess ${found.has(t) ? 'ok' : 'bad'}` }, `${found.has(t) ? '✓' : '·'} ${t}`)));
    const reasons = (e.guesses || []).filter((g) => g.reasoning).map((g) =>
      h('div', { class: 'reason' }, h('span', { class: 'mono small' }, `${g.word}: `), `“${g.reasoning}”`));

    return h('div', { class: `card turn ${e.team}${state.upto - 1 === i ? ' current' : ''}`, id: `ev-${e.seq}` },
      h('div', { class: 'head' },
        h('span', { class: `pill ${e.team}` }, `Turn ${e.turn} · ${e.team} ${e.role}`),
        body,
        h('span', { class: 'muted small' }, `${e.callCount} call${e.callCount === 1 ? '' : 's'}`)),
      targets,
      reasons,
      e.statedReasoning && h('div', { class: 'reason' },
        e.role === 'operative' && e.stop === 'pass' && h('span', { class: 'mono small' }, 'stop: '),
        `“${e.statedReasoning}”`),
      (e.rejections || []).map((r) => h('p', { class: 'small failed' }, `Rejected reply: ${r}`)),
      e.error && !e.ok && h('p', { class: 'small failed' }, e.error),
      e.callCount > 0 && h('button', { class: 'plain small', onclick: (ev) => showTrace(ev.currentTarget) },
        'Show full trace — prompts, answer, reasoning'),
      traceBox);
  }

  window.SAA.views.game = async (_params, [gameId]) => {
    const game = await getJson(`/data/games/${encodeURIComponent(gameId)}.json`);
    const state = { upto: game.events.length, trace: null };
    const label = (side) => {
      const t = game[side], c = game.configs || {};
      // The index names teams the same way on every page; the game's own copy
      // is the label its config had when it was played.
      const name = (fp) => window.SAA.index.configs?.[fp]?.label ?? c[fp]?.label ?? fp;
      return t.spymaster === t.operative ? name(t.spymaster)
        : `${name(t.spymaster)} (clues) + ${name(t.operative)} (guesses)`;
    };
    const sideCard = (side) => {
      const t = game[side], c = game.configs?.[t.spymaster] || {};
      return h('div', { class: `card side ${side}${game.winner === side ? ' won' : ''}` },
        h('div', { class: `pill ${side}` }, side.toUpperCase(), game.startingTeam === side && h('span', { class: 'badge' }, 'moved first')),
        h('div', { class: 'who' }, label(side)),
        h('div', { class: 'muted small mono' }, `${c.model ?? ''}${c.effort ? ` · effort ${c.effort}` : ''}${c.maxTokens ? ` · ${c.maxTokens.toLocaleString()} max tokens` : ''}`),
        [...new Set([t.spymaster, t.operative])].map((fp) => buildNote(game.configs?.[fp])));
    };
    // A self-hosted config: say exactly what was loaded.
    const buildNote = (cfg) => {
      const b = cfg?.selfHosted && cfg.build;
      if (!b) return null;
      const sampling = Object.entries(b.sampling || {}).map(([k, v]) => `${k} ${v}`).join(', ');
      return h('div', { class: 'muted small build' },
        h('span', { class: 'badge' }, 'self-hosted'),
        h('div', { class: 'mono' }, `${b.weightsSource} · ${b.quantization} ${b.format}`),
        h('div', { class: 'mono' }, `sha256 ${b.weightsSha256}`),
        h('div', null, `${b.runtime} ${b.runtimeVersion} · ${b.engine} · context ${Number(b.contextLength).toLocaleString()} · reasoning ${b.reasoning}`),
        h('div', null, `sampling: ${sampling}`),
        b.hardware && h('div', null, b.hardware),
        b.notes && h('div', null, b.notes));
    };

    const boardBox = h('div', null), turnsBox = h('div', null), caption = h('span', { class: 'muted small' });
    const paint = () => {
      boardBox.replaceChildren(board(game, state.upto));
      caption.textContent = state.upto === 0 ? 'Start of game'
        : `After move ${state.upto} of ${game.events.length}`;
      turnsBox.querySelectorAll('.turn').forEach((el, i) => el.classList.toggle('current', i === state.upto - 1));
    };
    const slider = h('input', {
      type: 'range', min: 0, max: game.events.length, value: state.upto, 'aria-label': 'Replay position',
      oninput: (e) => { state.upto = Number(e.target.value); paint(); },
    });
    turnsBox.replaceChildren(...game.events.map((e, i) => eventCard(game, e, i, state)));
    paint();

    return h('div', null,
      h('p', { class: 'small' }, h('a', { href: window.SAA.href('/games') }, '← All games')),
      h('h1', null, `Board ${game.boardId}`),
      h('p', { class: 'muted' }, window.SAA.outcomeText(game), ` · ${game.turns} turns · ${game.endReason}`),
      game.origin && h('p', { class: 'muted small' }, 'Asked for by: ', window.SAA.askedBy(game.origin)),
      h('div', { class: 'game-head' }, sideCard('red'), sideCard('blue')),
      h('div', { class: 'scrub' }, slider, caption),
      boardBox,
      h('p', { class: 'muted small' }, 'Faded cards have not been revealed yet at this point in the replay. Colours show the hidden key, which only the spymasters could see.'),
      h('h2', null, 'Move by move'),
      turnsBox,
      h('p', { class: 'muted small mono' },
        `${game.gameId} · ${game.evalSet} · replay ${game.replay} · ${fmt.date(game.startedAt)} · harness ${game.harness.id} ${game.harness.fingerprint.slice(0, 12)}`));
  };
})();
