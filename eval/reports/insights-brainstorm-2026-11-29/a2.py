import pickle,collections as C,statistics as st
clues,games=pickle.load(open(__import__('sys').argv[1],'rb'))
byg=C.defaultdict(list)
for c in clues: byg[c['game']].append(c)
G={g['id']:g for g in games}
# own goals: agents of team X revealed by opponent's guesses
print("== gifts: share of the winner's agents revealed by the loser ==")
gift=[];giftdecided=0;assassin=0
for gid,cs in byg.items():
    g=G[gid]; w=g['winner']
    n=0
    for c in cs:
        for x in c.get('guesses',[]):
            if c['team']!=w and x['kind']==w+'Agent': n+=1
    gift.append(n)
    if g['endKind']=='assassin': assassin+=1
print(f"games {len(gift)}  mean gifts {st.mean(gift):.2f}  games with >=2 gifts {sum(1 for x in gift if x>=2)/len(gift):.0%}  ended on assassin {assassin}")
print(C.Counter(g['endKind'] for g in games))
# comeback: who leads after each full round (agents remaining)
print("\n== leads: P(win) for the team ahead after its k-th clue ==")
for k in (1,2,3,4):
    lead=tie=0;n=0;big=[0,0]
    for gid,cs in byg.items():
        g=G[gid]
        rem={'red':9 if g['starter']=='red' else 8,'blue':9 if g['starter']=='blue' else 8}
        count=C.Counter()
        done=False
        for c in cs:
            for x in c.get('guesses',[]):
                for t in ('red','blue'):
                    if x['kind']==t+'Agent': rem[t]-=1
            count[c['team']]+=1
            if count['red']>=k and count['blue']>=k:
                done=True;break
        if not done: continue
        n+=1
        if rem['red']==rem['blue']: tie+=1; continue
        leader='red' if rem['red']<rem['blue'] else 'blue'
        lead+= leader==g['winner']
        if abs(rem['red']-rem['blue'])>=3:
            big[0]+=1; big[1]+= leader==g['winner']
    print(f"after round {k}: games {n} ties {tie}  leader wins {lead/(n-tie):.0%}  3+ agent lead: {big[1]}/{big[0]} = {big[1]/max(1,big[0]):.0%}")
# first clue convergence: same board, same starting colour -> identical state
print("\n== first clue on identical opening boards ==")
fc=C.defaultdict(list)
for gid,cs in byg.items():
    c=cs[0]
    if c['ok'] and c['word']: fc[(c['board'],c['team'])].append((c['spy'],c['word'].upper(),c['n']))
tot=agree=0;examples=[]
for k,v in fc.items():
    models=C.defaultdict(set)
    for m,w,n in v: models[m].add(w)
    cnt=C.Counter(w for m,w,n in v)
    top,tn=cnt.most_common(1)[0]
    # how many distinct models gave the top clue at least once
    mods=[m for m in models if top in models[m]]
    examples.append((len(mods),len(models),k,top,cnt.most_common(4)))
    # within-model consistency
examples.sort(reverse=True)
for e in examples[:8]: print(e)
# within-model repeatability
rep=C.defaultdict(lambda:[0,0])
for k,v in fc.items():
    bym=C.defaultdict(list)
    for m,w,n in v: bym[m].append(w)
    for m,ws in bym.items():
        if len(ws)>=2:
            c=C.Counter(ws); rep[m][0]+=1; rep[m][1]+= c.most_common(1)[0][1]/len(ws)
print("\nsame model, same opening, how often it repeats its own modal first clue:")
for m,(n,s) in sorted(rep.items(),key=lambda kv:-kv[1][1]/kv[1][0]):
    if n>=5: print(f"  {m:28s} {s/n:.0%} over {n} openings")
