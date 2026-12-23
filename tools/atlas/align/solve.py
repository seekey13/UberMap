"""place every present and past zone on the world map at one true scale

The world map is drawn at Y yalms to its pixel in the Middle Lands and YE in the Near East, scales
found by matching the coasts the zone maps draw to the world's coast (fitscale.py, review.py).
The coastal maps whose shore fits without doubt are held where their shore lies (anchors.json:
zone id -> [x, y in map px, degrees clockwise, Y]); every other zone is laid out round them by its
zone lines, its ground and the world-map labels. A gap at a zone line costs more than its length,
so a chain of zones between two anchors shares out the walk instead of leaving it at one border."""
import sys,os,time,cv2,json,re
from multiprocessing import Pool
sys.path[:0]=['../align','..']
from compose import *
from pts import P
from world import mask
cv2.setNumThreads(1)
Y=float(os.environ.get('ATLAS_Y',10));Q=8   # yalms per 5504 px in the Middle Lands; raster cell in 5504 px
YE_ALL=float(os.environ.get('ATLAS_YE',4.5)) # ... in the Near East, which the world map draws larger
PAST=lambda x,y:(.75606*x+.3,.756*y-11)
def landmask():
    s=cv2.GaussianBlur(mask('present'),(0,0),1);m=(s>132).astype(np.uint8);m[:,1500:]=(s[:,1500:]>158);m[:210]*=(np.arange(2752)[None]>2300)|(np.arange(210)[:,None]>205)
    o=cv2.morphologyEx(m,cv2.MORPH_OPEN,cv2.getStructuringElement(cv2.MORPH_ELLIPSE,(7,7)))
    n,l,st,_=cv2.connectedComponentsWithStats(o);k=st[:,4]>120;k[0]=False;o=k[l].astype(np.uint8)
    n,l,st,_=cv2.connectedComponentsWithStats(1-o);big=st[:,4]>60000;big[0]=False;o=1-big[l].astype(np.uint8);o[:,1500:]=np.load('out/east.npy');return o
f='out/land.npy'
LAND=np.load(f) if 0 else landmask()
H8,W8=3072//Q,5504//Q
land8=cv2.resize(LAND.astype(np.float32),(W8,H8),interpolation=cv2.INTER_AREA)
di=cv2.distanceTransform(LAND,cv2.DIST_L2,5)-cv2.distanceTransform(1-LAND,cv2.DIST_L2,5)
SG=cv2.resize(np.tanh(di/9).astype(np.float32),(W8,H8),interpolation=cv2.INTER_AREA)
FAR=np.clip(-cv2.resize(di.astype(np.float32),(W8,H8),interpolation=cv2.INTER_AREA)/60,0,1)*1.  # how far out to sea
n_=lambda s:re.sub(r'[^a-z0-9]','',s.lower().replace('the ',''))
ALIAS={'Windurst Waters':(2088,1940),'Heavens Tower':(2132,1975),"Lower Delkfutt's Tower":(1820,954),"Middle Delkfutt's Tower":(1835,940),"Upper Delkfutt's Tower":(1850,925),'Waughroon Shrine':(1434,1690),"Qu'Bia Arena":(1538,711),'Cloister of Flames':(2668,2290),'Temenos':(2680,470),'Empyreal Paradox':(2480,440),'The Colosseum':(4790,1900)}
LAB={}
for z in Z.values():
    if z['layer']=='other-realms':continue
    c=[(p[1],p[2]) for p in P if n_(p[0])==n_(z['name']) and p[3]==z['layer']]
    LAB[z['id']]=np.array(PAST(*c[0]) if c and z['layer']=='past' else c[0] if c else ALIAS[z['name']],float)
IDS=sorted(LAB)
LN={l['id']:l for l in A['lines']}
CON={i:[] for i in IDS}
STREET=4.   # a street between two parts of one city holds harder than a gate out of it
FIELDS=1.   # weight of a zone line between open lands (3 lets the game's joins beat the world map's land; moves Tavnazia, Xarcabard, Windurst: unchecked)
def fixed(i,f,p):   # a line on a sheet placed on its own (compose.SHEETS) stays where that sheet puts it
    sh=DET.get((i,f));return None if sh is None else s2w(sh)@np.array([p[0],p[1],1.])
def link(a,pa,b,pb,w,fa=None,fb=None):
    qa,qb=fixed(a,fa,pa),fixed(b,fb,pb)
    if qa is not None or qb is not None:   # b=None in CON: a fixed point in world px
        if qa is None and a in CON:CON[a].append((np.array(pa,float),None,qb,w))
        if qb is None and b in CON:CON[b].append((np.array(pb,float),None,qa,w))
        return
    if a in CON and b in CON and a!=b and Z[a]['layer']==Z[b]['layer']:
        if Z[a]['kind']=='city' and Z[b]['kind']=='city':w*=STREET
        elif {Z[a]['kind'],Z[b]['kind']}<={'field','city'}:w*=FIELDS
        CON[a].append((np.array(pa,float),b,np.array(pb,float),w));CON[b].append((np.array(pb,float),a,np.array(pa,float),w))
for k in A['connections']:
    a,b=LN[k['a']],LN[k['b']];link(a['zone'],(a['x'],a['z']),b['zone'],(b['x'],b['z']),.35 if k['loose'] else 1,a['floor'],b['floor'])
for w in A['ways']:
    if w['kind']=='door':link(w['a']['zone'],(w['a']['x'],w['a']['z']),w['b']['zone'],(w['b']['x'],w['b']['z']),1,w['a']['floor'],w['b']['floor'])
EAST={'West Aht Urhgan','Mamool Ja Savagelands','Halvung Territory','Arrapago Islands','Ruins of Alzadaal'}
YE={}
def YZ(i):return YE.get(Z[i]['region'],YE_ALL) if Z[i]['region'] in EAST else Y
# a past zone keeps its present self's coordinates: tie them so the two layers coincide
for i in IDS:
    if Z[i]['layer']=='past':
        q=[j for j in IDS if Z[j]['layer']=='present' and Z[j]['name']+' [S]'==Z[i]['name']]
        if q:
            j=q[0];c=np.array(Z[j]['center'])
            for d in(-400,400):
                P_=c+d;CON[i].append((P_,j,P_,2.));CON[j].append((P_,i,P_,.6))
def pagepx(i,r):   # zone (x,z)-> offsets in px about the zone centre
    M=z2w(Z[i],(0,0,YZ(i),r));return lambda p:np.asarray(p)@M[:,:2].T+M[:,2]
ROTS=range(-14,15,1)
CORE={};COAST={}
def rast(i):
    z=Z[i];out={}
    for r in ROTS:
        M=z2w(z,(0,0,YZ(i),r));q=[p for p in ringpts(z,M,'core')]
        if not q:
            e=z['extent'];q=[np.array([[e[0],e[1]],[e[2],e[1]],[e[2],e[3]],[e[0],e[3]]])@M[:,:2].T+M[:,2]]
        a=np.vstack(q);o=np.floor(a.min(0)/Q).astype(int)-1;wh=np.ceil(a.max(0)/Q).astype(int)+2-o
        m=np.zeros((wh[1]*4,wh[0]*4),np.uint8);cv2.fillPoly(m,[np.round((p/Q-o)*4*8).astype(np.int32) for p in q],255,cv2.LINE_8,3)
        core=cv2.resize(m,tuple(int(v) for v in wh),interpolation=cv2.INTER_AREA).astype(np.float32)/255
        best=None
        for sh in z['sheets']:
            f=f'out/t_{sh["key"]}.npy'
            if not sh['overview'] or sh['key'] in SHEETS or not os.path.exists(f):continue
            t=np.load(f)[0].astype(np.float32)
            if (t>0).sum()<1500 or (t<0).sum()<1500:continue
            k=sh['w']/1024/sh['ppy'];G=np.vstack([M,[0,0,1]])@np.array([[k,0,sh['x0']],[0,-k,sh['z0']],[0,0,1]])/1.
            cr=np.array([[0,0,1],[1024,0,1],[0,1024,1],[1024,1024,1]])@G[:2].T;to=np.floor(cr.min(0)/Q).astype(int);tw=np.ceil(cr.max(0)/Q).astype(int)-to+1
            S=np.array([[4/Q,0,-to[0]*4],[0,4/Q,-to[1]*4],[0,0,1]])@G
            tt=cv2.resize(cv2.warpAffine(t,S[:2],(int(tw[0]*4),int(tw[1]*4))),tuple(int(v) for v in tw),interpolation=cv2.INTER_AREA)
            if best is None:best=[]
            best.append((to,tt,np.abs(tt).sum()))
        out[r]=(o,core,core.sum(),best)
    return i,out
import os
def crop(a,x,y,w,h,fillv=0):
    X0,Y0=max(x,0),max(y,0);X1,Y1=min(x+w,W8),min(y+h,H8)
    if X0==x and Y0==y and X1==x+w and Y1==y+h:return a[y:y+h,x:x+w]
    r=np.full((h,w),fillv,np.float32)
    if X1>X0 and Y1>Y0:r[Y0-y:Y1-y,X0-x:X1-x]=a[Y0:Y1,X0:X1]
    return r
def hub(d,s):return d*d/(2*s) if d<s else d-s/2
SKY={33,34,35,36,37,130,177,178,180,181}
BRIDGE={243,244,245,246}   # Jeuno stands on its bridge over the strait: no cost for lying over sea
FIX={33:(2576,500),130:(2031,784)}
ANCHOR={int(k):v for k,v in json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)),'anchors.json'))).items()}
CONN_S,CONN_K=20.,.05   # px a zone line may sit off its pair nearly free; weight of the part that grows with the square
def conn(d):return hub(d,CONN_S)/CONN_S+CONN_K*(max(d-CONN_S,0.)/CONN_S)**2
COAST_W=30.   # pull of an unanchored map's shore to the world's coast
FREE=set(int(v) for v in os.environ['ATLAS_FREE'].split(',')) if os.environ.get('ATLAS_FREE') else None   # only these move (a local re-solve)
LABEL_W,LABEL_FREE=.28,80.   # the world-map labels only guide: a zone strays this far (px) from its label for free
DLAY={'present':np.zeros((H8,W8),np.float32),'past':np.zeros((H8,W8),np.float32)}
for (i,f),sh in DET.items():   # their ground is there for good: others keep off it
    m=np.zeros((H8*4,W8*4),np.uint8);M=s2w(sh)
    q=[np.round((np.array(r).reshape(-1,2)@M[:,:2].T+M[:,2])/Q*4*8).astype(np.int32) for r in (SHP.get(sh['key']) or {}).get('core',[])]
    if q:cv2.fillPoly(m,q,255,cv2.LINE_8,3)
    DLAY[Z[i]['layer']]+=cv2.resize(m,(W8,H8),interpolation=cv2.INTER_AREA).astype(np.float32)/255
def solve(args):
    seed,R,init,steps,T0=args;rng=np.random.default_rng(seed)
    pos={i:np.array(init[i][:2],float) for i in IDS};rot={i:int(init[i][2]) for i in IDS}
    for i,a in ANCHOR.items():
        if i in pos:pos[i]=np.array(a[:2],float);rot[i]=int(a[2])
    lays={'present':np.zeros((H8,W8),np.float32),'past':np.zeros((H8,W8),np.float32)}
    kind={i:Z[i]['kind'] for i in IDS};surf=[i for i in IDS if kind[i] in('field','city')]
    def stamp(i,s):
        if i in surfs:
            o,c,_,_=R[i][rot[i]];x,y=np.round(pos[i]/Q).astype(int)+o;h,w=c.shape;X0,Y0=max(x,0),max(y,0);X1,Y1=min(x+w,W8),min(y+h,H8)
            lays[Z[i]['layer']][Y0:Y1,X0:X1]+=s*c[Y0-y:Y1-y,X0-x:X1-x]
    surfs=set(surf)
    for i in IDS:stamp(i,1)
    for k_ in lays:lays[k_]+=DLAY[k_]
    RM={(i,r):z2w(Z[i],(0,0,YZ(i),r)) for i in IDS for r in ROTS}
    def lp(i,p,po,r):M=RM[i,r];return M[:,:2]@p+M[:,2]+po
    def E(i,po,r):
        e=LABEL_W*hub(max(np.hypot(*(po-LAB[i]))-LABEL_FREE,0.),40.)/40*(2 if kind[i] in('arena','field') else 1)+(r/5)**2*.5
        if i in FIX:e+=np.hypot(*(po-FIX[i]))/(8 if i in SKY else 3)
        for pa,b,pb,w in CON[i]:
            d=np.hypot(*(lp(i,pa,po,r)-(pb if b is None else lp(b,pb,pos[b],rot[b]))));e+=w*1.3*conn(d)
        o,c,a,co=R[i][r];x,y=np.round(po/Q).astype(int)+o;h,w=c.shape
        if i in surfs and i not in SKY and i not in BRIDGE:
            e+=22*float((crop(1-land8,x,y,w,h,1)*c).sum())/a+14*float((crop(FAR,x,y,w,h,1)*c).sum())/a
        if kind[i]=='dungeon' and i not in SKY and Z[i]['region']!='Ruins of Alzadaal' and 'Riverne' not in Z[i]['name']:e+=9*float((crop(1-land8,x,y,w,h,1)*c).sum())/a
        if i in surfs:e+=(24 if kind[i]=='field' else 8)*float((np.minimum(crop(lays[Z[i]['layer']],x,y,w,h),1)*c).sum())/a
        if co:
            for to,t,n in co:
                xx,yy=np.round(po/Q).astype(int)+to;e-=COAST_W/len(co)*float((crop(SG,xx,yy,t.shape[1],t.shape[0],-1)*t).sum())/n
        return e
    order=[i for i in IDS if i not in ANCHOR and (FREE is None or i in FREE)]   # anchors hold their shore
    for k in range(steps):
        T=T0*(1-k/steps)**1.5+.02;sig=70*(1-k/steps)+4
        rng.shuffle(order)
        for i in order:
            stamp(i,-1);e0=E(i,pos[i],rot[i])
            for _ in range(3):
                po=pos[i]+rng.normal(0,sig if rng.random()<.8 else sig*3,2);r=rot[i]
                if rng.random()<.3:r=int(np.clip(r+rng.choice([-2,-1,1,2]),-14,14))
                # sometimes jump so that a zone line meets
                if CON[i] and rng.random()<.15:
                    pa,b,pb,_=CON[i][rng.integers(len(CON[i]))];po=pos[i]+(pb if b is None else lp(b,pb,pos[b],rot[b]))-lp(i,pa,pos[i],rot[i])
                e1=E(i,po,r)
                if e1<e0 or rng.random()<np.exp((e0-e1)/T):pos[i],rot[i],e0=po,r,e1
            stamp(i,1)
    tot=0
    for i in IDS:stamp(i,-1);tot+=E(i,pos[i],rot[i]);stamp(i,1)
    return tot,{i:(float(pos[i][0]),float(pos[i][1]),rot[i],YZ(i)) for i in IDS}
if __name__=='__main__':
    t=time.time();steps=int(sys.argv[1])
    with Pool(4) as p:
        R=dict(p.map(rast,IDS));print('rast',time.time()-t)
        init={i:(*(ANCHOR[i][:2] if i in ANCHOR else LAB[i]),ANCHOR[i][2] if i in ANCHOR else 0) for i in IDS}
        if os.environ.get('ATLAS_INIT'):   # start from a placement: with ATLAS_FREE, everything else stays put
            P0={int(k):v for k,v in json.load(open(os.environ['ATLAS_INIT'])).items()}
            init={i:(*(ANCHOR[i][:2] if i in ANCHOR else P0.get(i,init[i])[:2]),ANCHOR[i][2] if i in ANCHOR else P0.get(i,init[i])[2]) for i in IDS}
        res=sorted(p.map(solve,[(s,R,init,steps,2.) for s in range(4)]),key=lambda q:q[0])
    print([round(r[0],1) for r in res],time.time()-t);json.dump(res[0][1],open('out/place.json','w'))
    a,b=res[0][1],res[1][1];print('differ',[(Z[i]['name'],round(np.hypot(a[i][0]-b[i][0],a[i][1]-b[i][1]))) for i in IDS if np.hypot(a[i][0]-b[i][0],a[i][1]-b[i][1])>60])
