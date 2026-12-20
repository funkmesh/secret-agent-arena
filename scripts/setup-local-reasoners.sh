#!/usr/bin/env bash
#
# Download, load and smoke-test local reasoning models for the Secret Agent
# Arena on an Apple Silicon Mac, one model at a time, through LM Studio.
#
# For each model it:
#   1. downloads the MLX build with `lms get` (skipped if already present),
#   2. loads it alone on the GPU at a fixed context length,
#   3. probes the server once the way the arena calls it (no JSON schema:
#      harness v1 never sends one) to show whether reasoning comes back
#      separated from the answer. The probe board is a toy; a clean probe does
#      not mean the model finishes on real arena prompts — the games decide,
#   4. plays a short arena run against bot:careful (1 board x 2 orientations
#      = 2 games), and
#   5. prints a per-model summary (outcome, faults, latency, tokens, whether
#      the traces carry reasoning).
#
# Usage:
#   scripts/setup-local-reasoners.sh [--models a,b,c] [--tok N] [--context N]
#                                    [--boards N] [--no-download] [--probe-only]
#
# Options:
#   --models a,b,c   LM Studio catalog keys (default: the two below)
#   --tok N          max_tokens per call, sent as local:<model>@tokN (default 16000)
#   --context N      Context length to load each model with (default 32768)
#   --boards N       Boards to play per model; each is played twice (default 1)
#   --port PORT      LM Studio server port (default 1234)
#   --no-download    Fail instead of downloading a missing model
#   --probe-only     Download, load and probe; skip the arena games
#
# Default models (each fits alone in 64 GB):
#   qwen/qwen3.6-27b       Qwen3.6 27B dense, hybrid thinking,   ~16.1 GB
#   google/gemma-4-31b     Gemma 4 31B dense, thinking mode,     ~19-20 GB
# (Size depends on the build `lms get` resolves: MLX 4/6-bit or GGUF.)
# These are the two that finished real spymaster prompts. Qwen3.6-35B-A3B,
# GLM-4.7-Flash and Gemma 4 26B-A4B did not (pass them with --models to
# retry); see eval/reports/local-reasoners-smoke-2026-09-27.md and
# eval/reports/local-qwen3.6-27b-smoke-2026-11-24.md.
#
# Results land in eval/results/local-smoke-<timestamp>/<model>/ and a combined
# summary in eval/results/local-smoke-<timestamp>/SUMMARY.md.
#
set -euo pipefail

MODELS="qwen/qwen3.6-27b,google/gemma-4-31b"
TOK=16000
CONTEXT=32768
BOARDS=1
PORT=1234
DOWNLOAD=1
PROBE_ONLY=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --models)      MODELS="$2";  shift 2 ;;
    --tok)         TOK="$2";     shift 2 ;;
    --context)     CONTEXT="$2"; shift 2 ;;
    --boards)      BOARDS="$2";  shift 2 ;;
    --port)        PORT="$2";    shift 2 ;;
    --no-download) DOWNLOAD=0;   shift ;;
    --probe-only)  PROBE_ONLY=1; shift ;;
    -h|--help) awk 'NR==1{next} /^#/{sub(/^# ?/,"");print;next}{exit}' "$0"; exit 0 ;;
    *) echo "Unknown option: $1 (try --help)" >&2; exit 1 ;;
  esac
done

cd "$(dirname "$0")/.."
BASE="http://127.0.0.1:${PORT}/v1"
STAMP="$(date -u +%Y%m%d-%H%M%S)"
OUT_ROOT="eval/results/local-smoke-${STAMP}"

die() { echo "Error: $*" >&2; exit 1; }
step() { printf '\n==> %s\n' "$*"; }

# --- Preflight ---------------------------------------------------------------

[[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]] ||
  echo "Warning: not an Apple Silicon Mac; MLX builds will not load here." >&2
command -v lms >/dev/null 2>&1 ||
  die "'lms' not found. Install LM Studio (https://lmstudio.ai), open it once, then run: ~/.lmstudio/bin/lms bootstrap"
command -v python3 >/dev/null 2>&1 || die "python3 not found (install Xcode Command Line Tools)."
if [[ $PROBE_ONLY -eq 0 ]]; then
  command -v dart >/dev/null 2>&1 || die "'dart' not found. Install Flutter 3.44.3 (it bundles Dart) and run: flutter pub get"
  [[ -d .dart_tool ]] || { step "flutter pub get"; flutter pub get; }
fi

free_gb=$(df -g . 2>/dev/null | awk 'NR==2{print $4}' || echo "")
if [[ -n "$free_gb" && "$free_gb" -lt 70 ]]; then
  echo "Warning: ${free_gb} GB free; the default models need ~40 GB." >&2
fi

step "Starting LM Studio server on port ${PORT}"
lms server start --cors --port "$PORT" >/dev/null || true  # fine if already running
curl -fsS "${BASE}/models" >/dev/null || die "LM Studio server is not answering at ${BASE}."

mkdir -p "$OUT_ROOT"
# A dense thinking model runs ~10 tok/s on an M4 Max (Gemma 4 31B), so a full
# 16k-token call is ~27 min. Keep the timeout above max_tokens / 10 tok/s.
export EVAL_LOCAL_TIMEOUT_SEC="${EVAL_LOCAL_TIMEOUT_SEC:-2400}"
export EVAL_LOCAL_BASE_URL="$BASE"

have_model() { lms ls 2>/dev/null | grep -qiF "$1"; }

# --- Per model ---------------------------------------------------------------

IFS=',' read -r -a MODEL_LIST <<< "$MODELS"
for key in "${MODEL_LIST[@]}"; do
  short="$(basename "$key")"
  dir="${OUT_ROOT}/${short}"
  mkdir -p "$dir"

  if ! have_model "$key"; then
    [[ $DOWNLOAD -eq 1 ]] || die "$key is not downloaded (and --no-download was given)."
    step "Downloading $key (MLX)"
    lms get "$key" --mlx -y || {
      echo "No MLX build picked for $key; falling back to LM Studio's default build." >&2
      lms get "$key" -y
    }
  fi

  step "Loading $key alone (context ${CONTEXT})"
  lms unload --all >/dev/null 2>&1 || true
  # --parallel 1: one request slot decodes fastest (Gemma 4 31B MLX: 22.3 vs 21.1 tok/s).
  if ! lms load "$key" --context-length "$CONTEXT" --parallel 1 --identifier "$key" -y; then
    echo "Warning: could not load $key; skipping it." >&2
    continue
  fi

  step "Probing $key"
  python3 - "$BASE" "$key" "$TOK" "$dir/probe.json" <<'PY'
import json, sys, time, urllib.request

base, model, tok, out = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
schema = {
    "type": "object",
    "additionalProperties": False,
    "required": ["reasoning", "word", "count"],
    "properties": {
        "reasoning": {"type": "string", "maxLength": 350},
        "word": {"type": "string"},
        "count": {"type": "integer"},
    },
}
prompt = (
    "You are the spymaster in a word-association game. Your words: OCEAN, WHALE, SHIP. Avoid: "
    "BANK, PIANO. Assassin: NEEDLE. Think it through, then output ONLY a JSON "
    'object {"reasoning": "<short>", "word": "<one word>", "count": <int>}.'
)

def call(with_schema):
    body = {
        "model": model,
        "messages": [{"role": "user", "content": prompt}],
        "max_tokens": tok,
    }
    if with_schema:
        body["response_format"] = {
            "type": "json_schema",
            "json_schema": {"name": "clue", "strict": True, "schema": schema},
        }
    req = urllib.request.Request(
        base + "/chat/completions",
        data=json.dumps(body).encode(),
        headers={"Content-Type": "application/json"},
    )
    t = time.time()
    with urllib.request.urlopen(req, timeout=3600) as r:
        res = json.load(r)
    secs = time.time() - t
    choice = res["choices"][0]
    msg = choice.get("message") or {}
    content = msg.get("content") or ""
    reasoning = msg.get("reasoning_content") or msg.get("reasoning") or ""
    out_tok = (res.get("usage") or {}).get("completion_tokens")
    return {
        "schema": with_schema,
        "seconds": round(secs, 1),
        "finish": choice.get("finish_reason"),
        "outputTokens": out_tok,
        "tokPerSec": round(out_tok / secs, 1) if out_tok and secs else None,
        "reasoningChars": len(reasoning),
        "thinkTagInContent": "<think>" in content or "</think>" in content,
        "content": content[-400:],
    }

results = []
for with_schema in (False,):  # the arena never sends a schema
    try:
        results.append(call(with_schema))
    except Exception as e:  # report and keep going; the arena run will say more
        results.append({"schema": with_schema, "error": str(e)})
json.dump(results, open(out, "w"), indent=2)
for r in results:
    tag = "schema on " if r["schema"] else "schema off"
    if "error" in r:
        print(f"  {tag}: ERROR {r['error']}")
        continue
    print(
        f"  {tag}: {r['seconds']}s, {r['outputTokens']} out tok "
        f"({r['tokPerSec']} tok/s), finish={r['finish']}, "
        f"reasoning={r['reasoningChars']} chars"
        + (", <think> LEAKED into content" if r["thinkTagInContent"] else "")
    )
    print(f"    content: {r['content'].strip()[:200]}")
PY

  if [[ $PROBE_ONLY -eq 1 ]]; then continue; fi

  step "Arena smoke run: local:${key}@tok${TOK} vs bot:careful (${BOARDS} board(s) x 2)"
  set +e
  dart run eval/bin/arena_run.dart --set small-v1 \
    --teams "local:${key}@tok${TOK}" --versus bot:careful \
    --max-boards "$BOARDS" --concurrency 1 \
    --run-id "local-smoke-${short}-${STAMP}" --out "$dir/arena" \
    2>&1 | tee "$dir/arena.log"
  status=${PIPESTATUS[0]}
  set -e
  [[ $status -eq 0 ]] || echo "Warning: arena run for $key exited $status (see $dir/arena.log)." >&2
done

lms unload --all >/dev/null 2>&1 || true

# --- Summary -----------------------------------------------------------------

step "Summary"
python3 - "$OUT_ROOT" <<'PY'
import glob, json, os, sys

root = sys.argv[1]
rows = []
for model_dir in sorted(glob.glob(os.path.join(root, "*/"))):
    name = os.path.basename(model_dir.rstrip("/"))
    probe = []
    if os.path.exists(os.path.join(model_dir, "probe.json")):
        probe = json.load(open(os.path.join(model_dir, "probe.json")))
    games = sorted(glob.glob(os.path.join(model_dir, "arena", "games", "*.json")))
    calls, results, forfeits, rejections, faults = [], [], 0, 0, {}
    for g in games:
        rec = json.load(open(g))
        # Team ids are config fingerprints; the bot is the side whose config
        # is provider "bot".
        red_cfg = rec["configs"].get(rec["red"]["spymaster"], {})
        side = "blue" if red_cfg.get("provider") == "bot" else "red"
        res = "voided" if rec["outcome"] == "voided" else (
            "draw" if rec["outcome"] == "draw" else
            ("W" if rec["winner"] == side else "L"))
        results.append(f"{res}({rec['endKind']})")
        for ev in rec["events"]:
            if ev["team"] != side:
                continue
            if not ev["ok"]:
                forfeits += 1
            rejections += len(ev.get("rejections", []))
            for c in ev.get("calls", []):
                calls.append(c)
                if c.get("fault") or c.get("error"):
                    k = c.get("fault") or "provider"
                    faults[k] = faults.get(k, 0) + 1
    n = len(calls)
    avg = lambda xs: sum(xs) / len(xs) if xs else 0
    lat = avg([c["latencyMs"] / 1000 for c in calls])
    out = avg([c["outputTokens"] for c in calls if c.get("outputTokens") is not None])
    think = sum(1 for c in calls if (c.get("thinking") or "").strip())
    p_off = next((p for p in probe if not p.get("schema")), {})
    rows.append((
        name,
        " ".join(results) or "-",
        str(n),
        f"{lat:.1f}",
        f"{out:.0f}",
        f"{think}/{n}" if n else "-",
        str(forfeits),
        str(rejections),
        ", ".join(f"{k}:{v}" for k, v in faults.items()) or "none",
        f"{p_off.get('reasoningChars', '?')} ({p_off.get('finish', '?')})",
        str(p_off.get("tokPerSec", "?")),
    ))

head = ("Model", "Games", "Calls", "Sec/call", "Out tok/call", "Calls w/ reasoning",
        "Forfeited turns", "Rejected outputs", "Faults",
        "Probe reasoning chars (finish)", "Probe tok/s")
lines = ["| " + " | ".join(head) + " |", "|" + "---|" * len(head)]
lines += ["| " + " | ".join(r) + " |" for r in rows]
md = "\n".join(lines)
open(os.path.join(root, "SUMMARY.md"), "w").write(md + "\n")
print(md)
print(f"\nWrote {os.path.join(root, 'SUMMARY.md')}")
PY
