#!/usr/bin/env python3
import json,sys,re
if len(sys.argv)!=3: sys.exit('Usage: compare-state.py A/mysql-state.json B/mysql-state.json')
a,b=[json.load(open(p)) for p in sys.argv[1:]]
assert (a['server_id'],b['server_id'])==(1,2), 'Identités inversées'
assert a['uuid']!=b['uuid'], 'UUID dupliqué'
def parse(s):
    result={}
    for group in re.sub(r'\s','',s).split(','):
        if not group: continue
        uuid,*ranges=group.split(':')
        for r in ranges:
            x=r.split('-'); start=int(x[0]); end=int(x[-1]); assert start<=end
            result.setdefault(uuid,[]).append((start,end))
    return {k:merge(v) for k,v in result.items()}
def merge(v):
    out=[]
    for a,b in sorted(v):
        if out and a<=out[-1][1]+1: out[-1]=(out[-1][0],max(out[-1][1],b))
        else: out.append((a,b))
    return out
def subtract(x,y):
    out={}
    for k,intervals in x.items():
        for a,b in intervals:
            cur=a
            for c,d in y.get(k,[]):
                if d<cur: continue
                if c>b: break
                if c>cur: out.setdefault(k,[]).append((cur,min(c-1,b)))
                cur=max(cur,d+1)
                if cur>b: break
            if cur<=b: out.setdefault(k,[]).append((cur,b))
    return out
ag,bg=parse(a['gtid']),parse(b['gtid'])
print('GTID absents de B:',subtract(ag,bg) or 'aucun')
print('GTID propres à B:',subtract(bg,ag) or 'aucun')
print('Empreinte étudiants:', 'identique' if a['students_sha256']==b['students_sha256'] else 'DIFFÉRENTE')
print('RO A/B:',a['read_only'],b['read_only'],'SRO A/B:',a['super_read_only'],b['super_read_only'])
if subtract(ag,bg) or subtract(bg,ag) or a['students_sha256']!=b['students_sha256']: sys.exit(1)
