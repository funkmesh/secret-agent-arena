import pickle,re,json,collections as C,statistics as st,random,itertools
clues,games=pickle.load(open(__import__('sys').argv[1],'rb'))
idx=json.load(open(__import__('sys').argv[2]))
G={g['id']:g for g in games}
byg=C.defaultdict(list)
for c in clues: byg[c['game']].append(c)
# n=1 raw
one=[c for c in clues if c['n']==1 and 'guesses' in c]
print("n=1:",len(one),"with a wrong guess:",sum(any(not x['correct'] for x in c['guesses']) for c in one),"zero guesses:",sum(len(c['guesses'])==0 for c in one), "n=0 clues:",sum(1 for c in clues if c['n']==0))
print("failed op turns:",sum(1 for c in clues if c.get('opOk') is False),"op empty guesses on multi:",sum(1 for c in clues if c['n'] and c['n']>=2 and 'guesses' in c and not c['guesses']))
# stop short excluding failed/empty
a=C.defaultdict(lambda:[0,0])
for k in clues:
    if not k['n'] or k['n']<2 or not k.get('guesses') or k.get('opOk') is False: continue
    if k['spy']!=k['op']: continue
    gs=k['guesses']; a[k['op']][0]+=1; a[k['op']][1]+= all(x['correct'] for x in gs) and len(gs)<k['n']
print("stop-short clean:",{m:f"{v[1]/v[0]:.0%}/{v[0]}" for m,v in a.items()})
# intent: spy==op, precision of guesses made
agg=C.defaultdict(lambda:[0,0,0,0]); mix=C.defaultdict(lambda:[0,0,0])
for c in clues:
    if not c['ok'] or not c.get('guesses') or not c['n']: continue
    up=set(re.findall(r"[A-Z][A-Z\-']{1,}",c['reason'])); tg=[w for w in c['unrevealedOwn'] if w in up]
    if len(tg)!=c['n']: continue
    gw=[x['word'] for x in c['guesses']]
    if c['spy']==c['op']:
        a=agg[c['spy']]; a[0]+=1; a[1]+=len(gw); a[2]+=sum(w in tg for w in gw); a[3]+=len(tg)
    else:
        m=mix[(c['spy'],c['op'])]; m[0]+=1; m[1]+=len(gw); m[2]+=sum(w in tg for w in gw)
print("\nintent precision (share of guesses made on intended words), recall:")
for k,a in sorted(agg.items(),key=lambda kv:-kv[1][2]/kv[1][1]):
    if a[0]>=40: print(f"  {k:26s} n={a[0]:4d} precision {a[2]/a[1]:.0%} recall {a[2]/a[3]:.0%}")
print("mixed:",{k:f"{m[2]/m[1]:.0%} of {m[1]} guesses/{m[0]} clues" for k,m in mix.items()})
# pairwise first-clue match
print("\npairwise same-opening first-clue match (two random games of same model):")
fc=C.defaultdict(lambda:C.defaultdict(list))
for gid,cs in byg.items():
    c=cs[0]
    if c['ok'] and c['word']: fc[c['spy']][(c['board'],c['team'])].append(c['word'].upper())
for m,d in fc.items():
    p=t=0
    for ws in d.values():
        for a_,b_ in itertools.combinations(ws,2): t+=1; p+= a_==b_
    if t>=20: print(f"  {m:26s} {p/t:.0%} of {t} pairs")
# second team's first clue yield by board
print("\nboard: opener yield (starter) vs reply yield (2nd mover's first clue), starter wins")
bd=C.defaultdict(lambda:[0,0,0,0])
for gid,cs in byg.items():
    g=G[gid]
    s=next((c for c in cs if c['team']==g['starter']),None); r=next((c for c in cs if c['team']!=g['starter']),None)
    if not s or not r or 'guesses' not in s or 'guesses' not in r: continue
    a=bd[g['board']]; a[0]+=1; a[1]+=sum(x['correct'] for x in s['guesses']); a[2]+=sum(x['correct'] for x in r['guesses']); a[3]+=g['winner']==g['starter']
for b,a in sorted(bd.items(),key=lambda kv:-(kv[1][1]-kv[1][2])):
    print(f"  {b} opener {a[1]/a[0]:.2f} reply {a[2]/a[0]:.2f} diff {(a[1]-a[2])/a[0]:+.2f} starter wins {a[3]/a[0]:.0%}")
# thinking stratified by own words left
print("\nthinking: long-vs-short half within (model, own-left bucket), found per clue diff")
bym=C.defaultdict(lambda:C.defaultdict(list))
for c in clues:
    if c['ok'] and c.get('guesses') is not None and c['n'] and c['spyOut']:
        L=len(c['unrevealedOwn']); b='1-2' if L<=2 else '3-4' if L<=4 else '5-6' if L<=6 else '7+'
        bym[c['spy']][b].append((c['spyOut'],sum(x['correct'] for x in c['guesses'])))
for m,d in sorted(bym.items()):
    diffs=[];w=0
    for b,v in d.items():
        if len(v)<20: continue
        v.sort(); h=len(v)//2
        diffs.append((st.mean(x[1] for x in v[h:])-st.mean(x[1] for x in v[:h]),len(v)))
    if diffs:
        tot=sum(n for _,n in diffs); print(f"  {m:26s} weighted diff {sum(d_*n for d_,n in diffs)/tot:+.2f} found/clue ({tot} clues)")
# leader after round 2 with 3+ lead: was leader higher-rated?
lb=idx['leaderboards']
print(type(lb), (list(lb.keys()) if isinstance(lb,dict) else len(lb)))
