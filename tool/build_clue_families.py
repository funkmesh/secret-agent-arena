#!/usr/bin/env python3
"""Builds eval/src/arena/clue_families.dart: for every deck word, the words a
spymaster may not say while that card is hidden.

The published rule bans (a) any form of a visible word and (b) any part of a
compound word on the table, or a compound made with one. Neither can be told
from spelling alone (CARPOOL is a compound of CAR, CARPET is not), so the
check is a lookup in this table and nothing else: a word that is not listed is
allowed.

Sources, per deck word:
  1. its regular forms, generated here (plural, -ed, -ing);
  2. irregular forms from the headword line of its English Wiktionary entry;
  3. single-word entries of that entry's "Derived terms" lists that are the
     deck word joined to another word or an affix, and their plurals (the
     other word is checked against /usr/share/dict/words); names of places,
     people and brands are left out;
  4. tool/clue_families_extra.txt: hand additions (the parts of compound
     cards, bases of derived cards) and hand removals.

Wiktionary text is CC BY-SA 4.0; see eval/src/arena/CLUE_FAMILIES_LICENSE.md.

Usage: python3 tool/build_clue_families.py [--cache DIR]
The cache holds the fetched pages, so a rebuild needs no network.
"""
import hashlib
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DECK = os.path.join(ROOT, 'assets', 'words', 'codenames_words.txt')
EXTRA = os.path.join(ROOT, 'tool', 'clue_families_extra.txt')
OUT = os.path.join(ROOT, 'eval', 'src', 'arena', 'clue_families.dart')
API = 'https://en.wiktionary.org/w/api.php'
VOWELS = 'aeiou'


def cache_path(cache, title):
    # 'shoe' and 'Shoe' are different pages, and must be different files on a
    # file system that ignores case.
    case = 'u' if title[:1].isupper() else 'l'
    return os.path.join(cache, f"{case}_{urllib.parse.quote(title.lower(), safe='')}.wiki")


def fetch(titles, cache):
    """Wikitext of each title (missing pages map to '')."""
    out, need = {}, []
    for t in titles:
        p = cache_path(cache, t)
        if os.path.exists(p):
            out[t] = open(p, encoding='utf-8').read()
        else:
            need.append(t)
    def get(batch):
        """One request; a batch whose reply keeps arriving cut off is split."""
        q = urllib.parse.urlencode({
            'action': 'query', 'prop': 'revisions', 'rvprop': 'content',
            'rvslots': 'main', 'format': 'json', 'titles': '|'.join(batch),
        })
        req = urllib.request.Request(f'{API}?{q}',
                                     headers={'User-Agent': 'clue-families-builder/1.0'})
        for attempt in range(3):
            try:
                with urllib.request.urlopen(req, timeout=60) as r:
                    data = json.load(r)
                break
            except urllib.error.HTTPError:  # asked too fast: wait
                time.sleep(30 * (attempt + 1))
            except Exception:
                time.sleep(3)
        else:
            if len(batch) == 1:
                raise RuntimeError(f'cannot fetch {batch[0]}')
            half = len(batch) // 2
            return {**get(batch[:half]), **get(batch[half:])}
        time.sleep(3)
        got = {}
        for page in data['query']['pages'].values():
            revs = page.get('revisions')
            got[page['title']] = revs[0]['slots']['main']['*'] if revs else ''
        return got

    for i in range(0, len(need), 20):
        batch = need[i:i + 20]
        got = get(batch)
        for t in batch:
            text = got.get(t, '')
            out[t] = text
            with open(cache_path(cache, t), 'w', encoding='utf-8') as f:
                f.write(text)
        print(f'fetched {min(i + 20, len(need))}/{len(need)}', flush=True)
    return out


def english(text):
    m = re.search(r'^==English==\s*$', text, re.M)
    if not m:
        return ''
    rest = text[m.end():]
    n = re.search(r'^==[^=].*==\s*$', rest, re.M)
    return rest[:n.start()] if n else rest


def derived_sections(eng):
    """The text under every 'Derived terms' heading of the English entry."""
    parts = re.split(r'^(=+)\s*([^=\n]+?)\s*=+\s*$', eng, flags=re.M)
    # parts: [pre, eq, title, body, eq, title, body, ...]
    return [parts[i + 2] for i in range(1, len(parts) - 2, 3)
            if parts[i + 1].strip().lower() == 'derived terms']


def tokens(text):
    text = re.sub(r'<[^>]*>', '', text)
    return {t for t in re.split(r'[^A-Za-z\-\' ]+', text)
            if re.fullmatch(r'[A-Za-z]+', t.strip())
            for t in [t.strip()]}


def headword_forms(eng, lemma):
    """Irregular forms named on the headword lines ({{en-noun|mice}} ...)."""
    out = set()
    for m in re.finditer(r'\{\{en-(?:noun|verb|adj|proper noun|plural noun)\|([^{}]*)\}\}', eng):
        for arg in m.group(1).split('|'):
            if '=' in arg:
                arg = arg.split('=', 1)[1]
            for piece in re.sub(r'<[^>]*>', '', arg).split(','):
                piece = piece.strip().replace('~', lemma)
                if (re.fullmatch(r'[a-z]{3,}', piece) and piece not in
                        ('more', 'most', 'further', 'furthest', 'ing', 'est', 'ies')):
                    out.add(piece)
    return out


def plural(w):
    if re.search(r'(s|x|z|ch|sh)$', w):
        return w + 'es'
    if w.endswith('y') and len(w) > 1 and w[-2] not in VOWELS:
        return w[:-1] + 'ies'
    return w + 's'


def regular_forms(w):
    """Plural, -ed and -ing, the way English spells them from this word on."""
    out = {plural(w)}
    if w.endswith('ie'):
        out |= {w + 'd', w[:-2] + 'ying'}
    elif w.endswith('e'):
        out |= {w + 'd', w[:-1] + 'ing'}
    elif w.endswith('y') and w[-2] not in VOWELS:
        out |= {w[:-1] + 'ied', w + 'ing'}
    else:
        groups = len(re.findall(r'[aeiouy]+', w))
        cvc = (len(w) >= 3 and w[-1] not in VOWELS + 'wxy' and w[-2] in VOWELS
               and w[-3] not in VOWELS)
        if cvc and groups == 1:
            out |= {w + w[-1] + 'ed', w + w[-1] + 'ing'}
        else:
            out |= {w + 'ed', w + 'ing'}
            if cvc:  # MODELLED beside MODELED
                out |= {w + w[-1] + 'ed', w + w[-1] + 'ing'}
    return out


PREFIXES = set('a anti be bi co counter de dis en ex fore in inter mega micro mid mini mis multi '
               'non out over post pre re semi sub super trans tri ultra un under up'.split())
SUFFIXES = set('able age al dom ed en er ers es est ess ful hood ier iest ily ing ings ish ism ist '
               'ists less let like ling ly man men ness or ous s ship ster ward wards wise woman '
               'women y'.split())


# Slurs and obscenities in the dictionary's lists are left out of the table.
CRUDE = re.compile('nigg|negro|fuck|shit|cunt|whore|gasm|slut|bitch|jewman|rapeplay|raceplay|cumsock')


def spellings(w):
    """How the deck word can appear inside a longer word: whole, with its last
    consonant doubled (STARRY), without its final e (ICY), with y as i."""
    out = {w}
    if w.endswith('e') and len(w) > 3:
        out.add(w[:-1])
    if w.endswith('y') and len(w) > 2:
        out.add(w[:-1] + 'i')
    if len(w) >= 3 and w[-1] not in VOWELS + 'wxy' and w[-2] in VOWELS and w[-3] not in VOWELS:
        out.add(w + w[-1])
    return out


def built_from(term, w, common):
    """True when [term], which the dictionary lists as derived from [w], is
    visibly [w] joined to other words or affixes: SNOWSHOE, UNHORSED, ICY.
    A derived term that only contains the letters (CAPTION under CAP) is left
    out, so that nothing unrelated can be refused."""
    def part(x, affixes):
        if x == '' or x in affixes or (len(x) >= 3 and x in common):
            return True
        return any(x.endswith(e) and len(x) - len(e) >= 3 and x[:-len(e)] in common
                   for e in ('s', 'es', 'er', 'ers', 'ed', 'ing'))
    for sp in spellings(w):
        at = term.find(sp)
        while at >= 0:
            left, right = term[:at], term[at + len(sp):]
            if (left or right) and part(left, PREFIXES) and part(right, SUFFIXES):
                # A shortened spelling must be followed by an ending (ICY),
                # not stand at the end of the word.
                if sp == w or right:
                    return True
            at = term.find(sp, at + 1)
    return False


def read_extra():
    add, drop = {}, {}
    for raw in open(EXTRA, encoding='utf-8'):
        line = raw.split('#', 1)[0].strip()
        if not line:
            continue
        m = re.fullmatch(r'([A-Z]+)\s*([+\-!])\s*(.*)', line)
        if not m:
            sys.exit(f'bad line in {EXTRA}: {raw!r}')
        word, op, rest = m.group(1), m.group(2), m.group(3).lower().split()
        (add if op in '+!' else drop).setdefault(word, []).extend(
            (op, r) for r in rest)
    return add, drop


def main():
    cache = os.path.join(ROOT, 'build', 'clue_families_cache')
    if '--cache' in sys.argv:
        cache = sys.argv[sys.argv.index('--cache') + 1]
    os.makedirs(cache, exist_ok=True)

    deck = sorted(open(DECK).read().split())
    add, drop = read_extra()
    # '+' adds one word and its regular forms; '!' adds a PART of a compound
    # card: the part, its forms and everything derived from the part.
    parts = sorted({w for ops in add.values() for op, w in ops if op == '!'})
    lemmas = sorted({w.lower() for w in deck} | set(parts))

    titles = set()
    for w in lemmas:
        titles |= {w, w.capitalize()}
    pages = fetch(sorted(titles), cache)
    sub = sorted(t + '/derived terms' for t in titles
                 if 'derived terms' in pages[t].lower() and
                 re.search(r'\{\{see derivation subpage', pages[t]))
    pages.update(fetch(sub, cache))

    common = {x.strip().lower() for x in open('/usr/share/dict/words')}
    family = {}
    for w in lemmas:
        fam = {w} | regular_forms(w)
        derived = set()
        # The capitalised page is another word (Ham the name, not ham) unless
        # the deck word is itself a proper noun with no lower-case entry.
        t = w if english(pages.get(w, '')) else w.capitalize()
        eng = english(pages.get(t, ''))
        fam |= headword_forms(eng, w)
        for sec in derived_sections(eng):
            derived |= tokens(sec)
        derived |= tokens(english(pages.get(t + '/derived terms', ''))
                          or pages.get(t + '/derived terms', ''))
        # A term the dictionary writes only with a capital is a name: a place
        # (PLYMOUTH under MOUTH), a surname (NEWMAN under MAN), a brand. Names
        # are left out, unless the deck word is itself a name (AMERICA).
        lower = {d for d in derived if d.islower()}
        if t == w:
            derived = lower
        derived = {d.lower() for d in derived}
        for d in derived:
            if built_from(d, w, common) and not CRUDE.search(d):
                fam |= {d, plural(d)}
        family[w] = fam

    table = {}
    for card in deck:
        fam = set(family[card.lower()])
        for op, w in add.get(card, []):
            fam |= family[w] if op == '!' else {w} | regular_forms(w)
        gone = {w for _, w in drop.get(card, [])}
        fam -= gone | {plural(w) for w in gone}
        fam.discard(card.lower())
        table[card] = sorted(fam)

    body = '\n'.join(f"  '{k}': '{' '.join(v)}'," for k, v in table.items())
    version = hashlib.sha256(
        '\n'.join(f'{k}:{" ".join(v)}' for k, v in table.items()).encode()
    ).hexdigest()[:16]
    with open(OUT, 'w', encoding='utf-8') as f:
        f.write(f"""// GENERATED by tool/build_clue_families.py — do not edit by hand. Change
// tool/clue_families_extra.txt and rebuild.
//
// For each deck word: the words a spymaster may not say while that card is
// hidden — its forms, and the compounds made with it. A word that is not
// listed here is allowed. Lower case, space separated.
//
// Derived in part from English Wiktionary (CC BY-SA 4.0); see
// CLUE_FAMILIES_LICENSE.md beside this file.

/// Identifies this exact table: the first 16 hex digits of the SHA-256 of
/// its contents. Written into every v2 game record.
const String kClueFamiliesVersion = '{version}';

const Map<String, String> kClueFamilies = {{
{body}
}};
""")
    n = sum(len(v) for v in table.values())
    print(f'{len(table)} deck words, {n} entries, version {version}')


if __name__ == '__main__':
    main()
