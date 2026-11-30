import pickle,re,collections as C
clues,games=pickle.load(open(__import__('sys').argv[1],'rb'))
def short(l): return l
# 1. Intent: targets named in spymaster reasoning (own unrevealed words mentioned)
print("== intent recovery (spymaster names targets; operative picks them) ==")
agg=C.defaultdict(lambda:[0,0,0,0,0])  # clues parsed, intended, intended found, guesses on non-intended own agents, exact set match
for c in clues:
    if not c['ok'] or 'guesses' not in c or not c['n']: continue
    up=set(re.findall(r"[A-Z][A-Z\-']{1,}",c['reason']))
    tg=[w for w in c['unrevealedOwn'] if w in up]
    if len(tg)!=c['n']: continue
    a=agg[c['spy']]; a[0]+=1; a[1]+=len(tg)
    gw=[x['word'] for x in c['guesses']]
    a[2]+=sum(1 for w in gw if w in tg)
    a[3]+=sum(1 for x in c['guesses'] if x['correct'] and x['word'] not in tg)
    a[4]+= set(gw[:len(tg)])==set(tg)
for k,a in sorted(agg.items(),key=lambda kv:-kv[1][2]/max(1,kv[1][1])):
    if a[0]<40: continue
    print(f"{k:28s} parsed {a[0]:4d}  intended found {a[2]/a[1]:.0%}  lucky own (unintended) {a[3]/a[0]:.2f}/clue  exact read {a[4]/a[0]:.0%}")
# 2. risk curve by count
print("\n== accuracy & yield by clue number ==")
r=C.defaultdict(lambda:[0,0,0,0])
for c in clues:
    if not c['ok'] or 'guesses' not in c or not c['n']: continue
    n=min(c['n'],4); g=c['guesses']
    first_wrong=next((i for i,x in enumerate(g) if not x['correct']),None)
    found=sum(1 for x in g if x['correct'])
    a=r[n]; a[0]+=1; a[1]+=found; a[2]+= found>=c['n']; a[3]+= first_wrong is not None
for n in sorted(r):
    a=r[n]; print(f"n={n}{'+' if n==4 else ' '} clues {a[0]:5d}  found/clue {a[1]/a[0]:.2f}  delivered in full {a[2]/a[0]:.0%}  ended on a miss {a[3]/a[0]:.0%}")
# per model share of 3+ clues and full-delivery of 3+
print("\n== per model: share of clues >=3 and how often those deliver ==")
pm=C.defaultdict(lambda:[0,0,0,0])
for c in clues:
    if not c['ok'] or 'guesses' not in c or not c['n']: continue
    a=pm[c['spy']]; a[0]+=1
    if c['n']>=3:
        a[1]+=1; f=sum(1 for x in c['guesses'] if x['correct']); a[2]+= f>=c['n']; a[3]+=f
for k,a in sorted(pm.items(),key=lambda kv:-kv[1][1]/kv[1][0]):
    if a[0]<100: continue
    print(f"{k:28s} 3+ share {a[1]/a[0]:.0%}  of those delivered {a[2]/max(1,a[1]):.0%}  found per 3+ clue {a[3]/max(1,a[1]):.2f}")
