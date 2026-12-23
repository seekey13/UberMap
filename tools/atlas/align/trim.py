"""Trim painted land of field maps to the world map's coast (walkable ground always stays). In: shapes of tools/shape.py + placement."""
import json,math,sys
import cv2,numpy as np
sys.path[:0]=['../align','..']
import solve as S
from compose import SHEETS,sheet_c
A=json.load(open('site/data/atlas.json'));SH=json.load(open('out/shapes_full.json'));PL=json.load(open('out/place.json'))
LAND=cv2.resize(S.LAND.astype(np.uint8),(5504,3072),interpolation=cv2.INTER_NEAREST)
LAND=cv2.dilate(LAND,cv2.getStructuringElement(cv2.MORPH_ELLIPSE,(9,9)))
sm=(cv2.GaussianBlur(LAND.astype(np.float32),(0,0),3)>.5).astype(np.uint8)
OUT=json.load(open('site/data/outlines.json'));SKY={33,130};U=2. # yalms a raster px
def fill(polys,o,sz):
    m=np.zeros(sz,np.uint8)
    cv2.fillPoly(m,[np.round((np.array(p,float).reshape(-1,2)-o)/U).astype(np.int32) for p in polys],1);return m
for z in A['zones']:
    if z['kind']!='field' or str(z['id']) not in PL or z['id'] in SKY:continue
    for s in z['sheets']:
        px,py,r,y=SHEETS[s['key']] if s['key'] in SHEETS else PL[str(z['id'])];c=np.array(sheet_c(s) if s['key'] in SHEETS else z['center'])
        q=SH.get(s['key'],{})
        if not q.get('core') or not OUT.get(s['key']) or not q.get('land'):continue
        P=np.concatenate([np.array(p,float).reshape(-1,2) for p in q['core']]);o=P.min(0)-10;sz=tuple(np.ceil((P.max(0)+10-o)/U).astype(int)[::-1])
        core=fill(q['core'],o,sz);g=fill(OUT[s['key']],o,sz)
        g=cv2.dilate(g,cv2.getStructuringElement(cv2.MORPH_ELLIPSE,(21,21)))
        yy,xx=np.mgrid[:sz[0],:sz[1]];X=xx*U+o[0]-c[0];Zz=yy*U+o[1]-c[1];t=-math.radians(r)
        wx=(math.cos(t)*X-math.sin(t)*Zz)/y+px;wy=py-(math.sin(t)*X+math.cos(t)*Zz)/y
        coast=cv2.remap(sm,wx.astype(np.float32),wy.astype(np.float32),cv2.INTER_NEAREST)
        n=core&(coast|g);n=cv2.morphologyEx(n,cv2.MORPH_OPEN,np.ones((5,5)))|(core&g)
        cs,_=cv2.findContours(n,cv2.RETR_CCOMP,cv2.CHAIN_APPROX_NONE);out=[]
        for k in cs:
            if cv2.contourArea(k)*U*U<900:continue
            k=cv2.approxPolyDP(k,1,True)[:,0]
            if len(k)>2:out.append([round(float(v),1) for v in (k*U+o).ravel()])
        q['core']=out;print(z['name'],s['key'],'kept %.2f'%(n.sum()/core.sum()))
# ink burns in the game's own art: cut from the crop, still there on the full map
from PIL import Image
for z in A['zones']:
    for s in z['sheets']:
        if s['key'] not in('143_3','147_15'):continue
        t=s['thumb'];a=np.array(Image.open('site/'+t['src']).convert('RGB').crop((t['x'],t['y'],t['x']+t['w'],t['y']+t['h'])));k=s['ppy']*t['w']/s['w'];F=4
        q=SH[s['key']];m=np.zeros((t['h']*F,t['w']*F),np.uint8)
        cv2.fillPoly(m,[np.round([[(p[i]-s['x0'])*k*F,(s['z0']-p[i+1])*k*F] for i in range(0,len(p),2)]).astype(np.int32) for p in q['core']],1)
        d=(a.max(-1)<60).astype(np.uint8);yy,xx=np.nonzero(m[::F,::F]);box=np.zeros_like(d);box[yy.min():yy.max()+1,xx.min():xx.max()+1]=1
        d=cv2.morphologyEx(d*box,cv2.MORPH_OPEN,np.ones((3,3)));d=cv2.dilate(d,cv2.getStructuringElement(cv2.MORPH_ELLIPSE,(11,11) if s['key']=='143_3' else (5,5)))
        m[cv2.resize(d,None,fx=F,fy=F,interpolation=cv2.INTER_NEAREST)>0]=0
        cs,_=cv2.findContours(m,cv2.RETR_CCOMP,cv2.CHAIN_APPROX_NONE);out=[]
        for c in cs:
            if cv2.contourArea(c)<60*F:continue
            c=cv2.approxPolyDP(c,1,True)[:,0]/(k*F);out.append([round(float(v),1) for x,y in c for v in (x+s['x0'],s['z0']-y)])
        q['core']=out;print('burn cut',s['key'],len(out))
json.dump(SH,open('site/data/shapes.json','w'),separators=(',',':'))
