"""write the solved placement into site/data/atlas.json: pose {theta,tx,tz,cx,cz,s}, layers' world map, connection gaps"""
import json,math
A=json.load(open('site/data/atlas.json'));PL=json.load(open('out/place.json'));Y=5.8;W,H=5504,3072
Z={z['id']:z for z in A['zones']}
for i,(px,py,r,y) in PL.items():
    z=Z[int(i)];c=z['center'];X,Zz=(px-W/2)*Y,(H/2-py)*Y
    z['pose']={'theta':round(-math.radians(r),6),'tx':round(X-c[0],2),'tz':round(Zz-c[1],2),'cx':c[0],'cz':c[1],'s':round(Y/y,4)}
def w(zid,x,zz):
    p=Z[zid]['pose'];s=p.get('s',1);C,S=math.cos(p['theta'])*s,math.sin(p['theta'])*s;dx,dz=x-p['cx'],zz-p['cz'];return C*dx-S*dz+p['cx']+p['tx'],S*dx+C*dz+p['cz']+p['tz']
L={l['id']:l for l in A['lines']}
for c in A['connections']:
    a,b=L[c['a']],L[c['b']];c['gap']=round(math.dist(w(a['zone'],a['x'],a['z']),w(b['zone'],b['x'],b['z'])),1)
R=lambda x,y,ww,hh:{'x0':round((x-W/2)*Y,1),'z0':round((H/2-y)*Y,1),'w':round(ww*Y,1),'h':round(hh*Y,1)}
for l in A['layers']:
    if l['id']=='present':l['world']=dict(img='world/present.webp',**R(0,0,W,H))
    if l['id']=='past':l['world']=dict(img='world/past.webp',**R(.3,-11,4096*.75603,4096*.75603))
json.dump(A,open('site/data/atlas.json','w'),separators=(',',':'),ensure_ascii=False)
g=sorted(c['gap'] for c in A['connections']);print('gap median',g[len(g)//2],'p90',g[len(g)*9//10])
