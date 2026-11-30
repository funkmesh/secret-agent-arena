import pickle,collections as C,statistics as st
clues,games=pickle.load(open(__import__('sys').argv[1],'rb'))
byg=C.defaultdict(list)
for c in clues: byg[c['game']].append(c)
G={g['id']:g for g in games}
# thinking length vs result within model (spymaster), quartiles
print("== within a model: longest-thought clues vs shortest (spymaster output tokens) ==")
bym=C.defaultdict(list)
for c in clues:
    if c['ok'] and 'guesses' in c and c['n'] and c['spyOut']:
        bym[c['spy']].append((c['spyOut'],sum(x['correct'] for x in c['guesses']),c['n'],any(not x['correct'] for x in c['guesses']), len(c['unrevealedOwn'])))
for m,v in sorted(bym.items()):
    if len(v)<150: continue
    v.sort(); q=len(v)//4; lo=v[:q]; hi=v[-q:]
    f=lambda s:(st.mean(x[1] for x in s),st.mean(x[2] for x in s),st.mean(x[3] for x in s),st.mean(x[4] for x in s),st.median(x[0] for x in s))
    a=f(lo);b=f(hi)
    print(f"{m:26s} short q: {a[4]:6.0f} tok found {a[0]:.2f} asked {a[1]:.2f} miss {a[2]:.0%} ownleft {a[3]:.1f} | long q: {b[4]:6.0f} tok found {b[0]:.2f} asked {b[1]:.2f} miss {b[2]:.0%} ownleft {b[3]:.1f}")
# opening clue per board vs starter win rate
print("\n== opening clue yield vs first-mover win rate by board ==")
bd=C.defaultdict(lambda:[0,0,0])
for gid,cs in byg.items():
    g=G[gid]; c=cs[0]
    if 'guesses' not in c: continue
    a=bd[g['board']]; a[0]+=1; a[1]+=sum(x['correct'] for x in c['guesses']); a[2]+= g['winner']==g['starter']
for b,a in sorted(bd.items(),key=lambda kv:-kv[1][1]/kv[1][0]):
    print(f"{b} games {a[0]:3d} opening found {a[1]/a[0]:.2f}  first mover wins {a[2]/a[0]:.0%}")
# overall starter
print("first mover overall", sum(g['winner']==g['starter'] for g in games)/len(games))
# wrong-guess breakdown per operative
print("\n== wrong guesses: what they hit ==")
w=C.defaultdict(C.Counter)
for c in clues:
    for x in c.get('guesses',[]):
        if not x['correct']:
            k=x['kind']; k='opponent' if k.endswith('Agent') else k
            w[c['op']][k]+=1
for m,cn in sorted(w.items(),key=lambda kv:-sum(kv[1].values())):
    t=sum(cn.values()); print(f"{m:26s} wrong {t:4d}  bystander {cn['bystander']/t:.0%} opponent {cn['opponent']/t:.0%} assassin {cn['assassin']}")
# leftover / bonus guesses beyond clue count
print("\n== guesses beyond the clue number (bonus guesses) ==")
bb=C.defaultdict(lambda:[0,0,0])
for c in clues:
    if not c['n'] or 'guesses' not in c: continue
    g=c['guesses']
    extra=g[c['n']:]
    bb[c['op']][0]+=1; bb[c['op']][1]+= len(extra)>0; bb[c['op']][2]+= sum(x['correct'] for x in extra)
for m,a in sorted(bb.items(),key=lambda kv:-kv[1][1]/kv[1][0]):
    if a[0]>100: print(f"{m:26s} takes a bonus guess {a[1]/a[0]:.1%} ({a[1]}), right on {a[2]}/{a[1]}")
