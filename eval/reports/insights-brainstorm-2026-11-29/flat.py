import json,glob,re,collections,sys,pickle
D=sys.argv[1]
idx=json.load(open(D+'/index.json'))
meta={g['gameId']:g for g in idx['games']}
clues=[];games=[]
for f in glob.glob(D+'/traces/*.json'):
    t=json.load(open(f)); m=meta[t['gameId']]
    if not m['inScope'] or m['unranked'] or m['otherHarness'] or t.get('outcome')!='win': continue
    words=t['board']['words'];kinds=dict(zip(words,t['board']['kinds']))
    lab={c:v['label'] for c,v in t['configs'].items()}
    team={'red':t['red'],'blue':t['blue']}
    revealed=set(); seq=[]
    ev=t['events']; i=0
    pending=None
    for e in ev:
        if e['role']=='spymaster':
            pending=dict(game=t['gameId'],board=t['boardId'],turn=e['turn'],team=e['team'],
              spy=lab.get(e['configId']),op=lab.get(team[e['team']]['operative']),
              ok=e['ok'],word=(e.get('clue') or {}).get('word'),n=(e.get('clue') or {}).get('count'),
              reason=e.get('statedReasoning') or '',spyOut=e.get('outputTokens',0),
              spyLat=sum(c.get('latencyMs',0) for c in e.get('calls',[])),
              unrevealedOwn=[w for w in words if kinds[w]==e['team']+'Agent' and w not in revealed],
              unrevealedAll=[w for w in words if w not in revealed],
              winner=t['winner'],starter=t['startingTeam'],endKind=t['endKind'],kinds=kinds,
              revealedBefore=set(revealed))
            clues.append(pending)
        else:
            g=e.get('guesses') or []
            if pending and pending['team']==e['team']:
                pending['guesses']=g; pending['opOut']=e.get('outputTokens',0); pending['opOk']=e['ok']
            for x in g: revealed.add(x['word'])
    games.append(dict(id=t['gameId'],board=t['boardId'],red=lab[t['red']['spymaster']],blue=lab[t['blue']['spymaster']],
       redTeam=t['red']['teamId'],blueTeam=t['blue']['teamId'],winner=t['winner'],starter=t['startingTeam'],endKind=t['endKind'],turns=t['turns'],run=t['runId']))
pickle.dump((clues,games),open(sys.argv[2],'wb'))
print(len(clues),len(games))
