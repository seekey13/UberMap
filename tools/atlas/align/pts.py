import re,json
P=[]
for l in open('../../../lib/points.lua'):
    m=re.search(r'x\s*=\s*(\d+), y\s*=\s*(\d+), label = "([^"]+)"',l)
    if m:
        t=re.search(r'time = "(\w+)"',l);g=re.search(r'group = "([^"]+)"',l)
        P.append((m[3],int(m[1]),int(m[2]),t and t[1],g and g[1]))
A=json.load(open('site/data/atlas.json'))
if __name__=='__main__':
    n=lambda s:re.sub(r'[^a-z0-9]','',s.lower().replace('[s]','').replace('the ',''))
    print(len(P))
    for t in('present','past'):
        z={n(z['name']):z for z in A['zones'] if z['layer']==t}
        pn={n(p[0]) for p in P if p[3]==t}
        print(t,'zones without point:',[v['name'] for k,v in z.items() if k not in pn]);print(' points without zone:',[p for p in P if p[3]==t and n(p[0]) not in z])
        print(' matched',[(p[0],p[1],p[2]) for p in P if p[3]==t and n(p[0]) in z])
