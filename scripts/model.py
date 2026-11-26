import json
# name, prospects, conv(conversation), prop(proposal|conv), win(signed|proposal), deal INR, budget INR, team-weeks, confidence
ideas={
 "Alumni & incubator warm intros":      dict(base=(40,.85,.70,.55,100000),stretch=(55,.90,.75,.62,115000),budget=70000,effort=8,conf=0.9,evidence="2025 warm intros: 8/8 brands confirmed (100%); shrunk to 55% close"),
 "Past-sponsor renewal + upsell":       dict(base=(24,.85,.80,.55,110000),stretch=(24,.95,.90,.68,130000),budget=40000,effort=4,conf=0.7,evidence="24 confirmed 2025 partners; renewal rate is an assumption (no renewal history)"),
 "Creator co-sponsor bundles":          dict(base=(45,.75,.55,.55,85000),stretch=(60,.80,.60,.60,95000),budget=100000,effort=8,conf=0.8,evidence="2025 creator referrals: 9/19 brands confirmed (47%)"),
 "Bengaluru startup inbound packages":  dict(base=(50,.75,.45,.50,70000),stretch=(70,.80,.50,.55,80000),budget=60000,effort=6,conf=0.7,evidence="2025 partner form: 7/17 brands confirmed (41%)"),
 "AI-personalised LinkedIn (test)":     dict(base=(120,.15,.40,.15,100000),stretch=(160,.20,.45,.22,110000),budget=25000,effort=4,conf=0.3,evidence="2025 LinkedIn: 0/37 brands confirmed; only a capped test"),
}
CASH_SHARE=0.92  # 2025: in-kind = 2.4L of 22.4L confirmed ~ 11%; assume 8% in-kind
COLLECT={'base':0.85,'stretch':0.92}
out={}
for case in ['base','stretch']:
    rows=[];T=dict(p=0,c=0,pr=0,s=0,v=0,cash=0)
    for n,d in ideas.items():
        p,c,pr,w,deal=d[case]; conv=p*c; prop=conv*pr; s=prop*w; v=s*deal; cash=v*CASH_SHARE*COLLECT[case]
        rows.append(dict(idea=n,prospects=p,conversations=round(conv,1),proposals=round(prop,1),signed=round(s,1),signed_value=round(v),cash=round(cash)))
        T['p']+=p;T['c']+=conv;T['pr']+=prop;T['s']+=s;T['v']+=v;T['cash']+=cash
    out[case]=dict(rows=rows,total={k:round(v,1) for k,v in T.items()})
for n,d in ideas.items():
    p,c,pr,w,deal=d['base']; ev=p*c*pr*w*deal
    d['rice']=round(ev*d['conf']/d['effort']); d['ev_base']=round(ev)
rank=sorted(ideas,key=lambda n:-ideas[n]['rice'])
for case in out:
    print(case); [print(' ',r) for r in out[case]['rows']]; print('  TOTAL',out[case]['total'])
print('budget',sum(d['budget'] for d in ideas.values()))
for i,n in enumerate(rank,1): print(i,n,ideas[n]['rice'],ideas[n]['ev_base'],ideas[n]['budget'])
json.dump(dict(out=out,ideas=ideas,rank=rank),open('model_output.json','w'),indent=1)
