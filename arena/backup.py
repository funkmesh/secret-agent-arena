"""Snapshot every published arena record from the storage account.

    python3 arena/backup.py OUT_DIR [STORAGE_WEB_ENDPOINT]

Since 2026-12-15 the storage account is the only live copy of the full game
traces (the Static Web App holds only the index and summaries), so this reads
from the storage account's public HTTPS endpoint, not from the site's domain.
No credentials: everything it reads is already public.

Writes OUT_DIR/data/index.json, data/traces/<id>.json for every game the index
lists, data/positions/<runId>.json for every position-bank run, the
same for withdrawn runs plus the list of them (data/withdrawn.json), and
MANIFEST.sha256. Exits non-zero if any file is missing or unreadable, so a
partial snapshot never looks like a good one. data/games/ is not copied: it is
derived from the traces and `arena_site` rebuilds it.
"""
import hashlib
import json
import os
import sys
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor

DEFAULT_ENDPOINT = 'https://saarenad6a00ca417.z13.web.core.windows.net'


def main():
    if len(sys.argv) not in (2, 3):
        sys.exit(__doc__)
    out = sys.argv[1]
    base = (sys.argv[2] if len(sys.argv) == 3 else DEFAULT_ENDPOINT).rstrip('/')

    def get(path):
        err = None
        for attempt in range(5):
            try:
                with urllib.request.urlopen(f'{base}/{path}', timeout=60) as r:
                    return r.read()
            except Exception as e:  # retried, then reported
                err = e
                time.sleep(2 ** attempt)
        raise RuntimeError(f'{path}: {err}')

    index_bytes = get('data/index.json')
    index = json.loads(index_bytes)
    versions = index.get('versions') or [index]
    game_ids = sorted({g['gameId'] for v in versions for g in v.get('games', [])})
    run_ids = sorted({p['runId'] for v in versions for p in v.get('positions', [])})
    # Withdrawn runs are on no leaderboard, but they are still records.
    withdrawn = index.get('withdrawn', [])
    game_ids = sorted({*game_ids, *(g for w in withdrawn for g in w['gameIds'])})
    run_ids = sorted({*run_ids, *(w['runId'] for w in withdrawn if w.get('positions'))})
    wanted = ([f'data/traces/{g}.json' for g in game_ids] +
              [f'data/positions/{r}.json' for r in run_ids] +
              (['data/withdrawn.json'] if withdrawn else []))

    for d in ('data/traces', 'data/positions'):
        os.makedirs(os.path.join(out, d), exist_ok=True)
    with open(os.path.join(out, 'data/index.json'), 'wb') as f:
        f.write(index_bytes)

    def fetch(path):
        b = get(path)
        json.loads(b)  # must parse
        with open(os.path.join(out, path), 'wb') as f:
            f.write(b)
        return path, len(b), hashlib.sha256(b).hexdigest()

    manifest, failures = [], []
    with ThreadPoolExecutor(16) as ex:
        futures = [(p, ex.submit(fetch, p)) for p in wanted]
        for p, fut in futures:
            try:
                manifest.append(fut.result())
            except Exception as e:
                failures.append(f'{p}: {e}')

    manifest.append(('data/index.json', len(index_bytes),
                     hashlib.sha256(index_bytes).hexdigest()))
    with open(os.path.join(out, 'MANIFEST.sha256'), 'w') as f:
        for p, _, h in sorted(manifest):
            f.write(f'{h}  {p}\n')

    total = sum(n for _, n, _ in manifest)
    print(f'{len(game_ids)} games, {len(run_ids)} position runs; '
          f'{len(manifest)} files, {total / 1e6:.1f} MB from {base}')
    if failures:
        print(f'FAILED: {len(failures)} file(s) could not be fetched:', file=sys.stderr)
        for x in failures[:20]:
            print(f'  {x}', file=sys.stderr)
        sys.exit(1)


if __name__ == '__main__':
    main()
