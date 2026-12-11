#!/usr/bin/env python3
import sys,re,yaml
images=set()
def add(s):
    if isinstance(s,str) and re.fullmatch(r'[\w./:-]+(?:@[\w:]+)?',s) and (':' in s or '@' in s): images.add(s)
def walk(x):
    if isinstance(x,dict):
        for k,v in x.items():
            if k=='image': add(v)
            walk(v)
    elif isinstance(x,list):
        for v in x: walk(v)
    elif isinstance(x,str):
        if x.startswith('--') and '=' in x and 'image' in x.split('=',1)[0]: add(x.split('=',1)[1])
for d in yaml.safe_load_all(open(sys.argv[1])): walk(d)
print('\n'.join(sorted(images)))
