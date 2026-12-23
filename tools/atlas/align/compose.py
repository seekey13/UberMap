"""draw zones on the world map from a placement dict: key zone id -> (x,y of zone centre in 5504 px, yalms per 5504 px, clockwise deg)"""
import json,sys,cv2,numpy as np
from ov import A,thumb
SHP=json.load(open('site/data/shapes.json'));Z={z['id']:z for z in A['zones']}
MAPS={}
def base(t):
    if t not in MAPS:MAPS[t]=cv2.imread('../../../assets/'+('Past' if t=='past' else 'Present')+'_Map.jpg')
    return MAPS[t]
def z2w(z,pl):
    """zone (x,z) -> world px 2x3 matrix; pl=(px,py,ypp,deg)"""
    c=z['center'];k=1/pl[2];a=np.radians(pl[3]);C,S=np.cos(a)*k,np.sin(a)*k
    # image frame: u=x, v=-z, rotated clockwise by deg
    M=np.array([[C,S,0],[S,-C,0]],float);M[:,2]=np.array(pl[:2])-M[:,:2]@np.array(c);return M
# A sheet that draws a place apart from the rest of its zone (Purgonorgo Isle on Bibiki Bay's map 2,
# Bhaflau's far shore on its map 2) is placed on its own: sheets.json, key -> [x, y of the sheet's
# centre in 5504 px, degrees clockwise, yalms per px]. Its zone lines follow it, by floor.
import os
SHEETS=json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)),'sheets.json')))
def sheet_c(sh):return [sh['x0']+sh['w']/sh['ppy']/2,sh['z0']-sh['h']/sh['ppy']/2]
def s2w(sh,sp=None):
    """zone (x,z) -> world px for a sheet placed on its own; sp=[x,y,deg,ypp] (default: sheets.json)"""
    sp=sp or SHEETS[sh['key']];return z2w({'center':sheet_c(sh)},(sp[0],sp[1],sp[3],sp[2]))
DET={(z['id'],sh['floor']):sh for z in A['zones'] for sh in z['sheets'] if sh['key'] in SHEETS}
def ringpts(z,M,name):
    out=[]
    for sh in z['sheets']:
        if sh['key'] in SHEETS:continue
        for r in (SHP.get(sh['key']) or {}).get(name,[]) if sh['overview'] else []:
            p=np.array(r).reshape(-1,2);out.append(p@M[:,:2].T+M[:,2])
    return out
RANK={'field':0,'city':1,'dungeon':2,'arena':3}
def render(place,box,out,W=1500,layer='present',labels=True,core=True,alpha=1):
    x0,y0,x1,y1=box;f=W/(x1-x0);H=int((y1-y0)*f)
    V=np.array([[f,0,-x0*f],[0,f,-y0*f],[0,0,1]]);im=cv2.warpAffine(base(layer),V[:2],(W,H),flags=cv2.INTER_AREA if f<1 else cv2.INTER_LINEAR);b0=im.copy()
    zs=sorted([Z[i] for i in place if Z[i]['layer']==layer],key=lambda z:(RANK[z['kind']],-(z['extent'][2]-z['extent'][0])))
    T=lambda q:[np.round((p*f-[x0*f,y0*f])*16).astype(np.int32) for p in q]
    for z in zs:
        M0=z2w(z,place[z['id']])
        for sh in z['sheets']:
            s=SHP.get(sh['key']);M=s2w(sh) if sh['key'] in SHEETS else M0
            if not sh['overview']:continue
            t=thumb(sh);k=sh['w']/t.shape[1]/sh['ppy'];P=np.array([[k,0,sh['x0']],[0,-k,sh['z0']],[0,0,1]])
            G=V@np.vstack([M,[0,0,1]])@P;a=cv2.warpAffine(t[:,:,:3],G[:2],(W,H),flags=cv2.INTER_AREA)
            m=np.zeros((H,W),np.uint8)
            if s:cv2.fillPoly(m,T([np.array(r).reshape(-1,2)@M[:,:2].T+M[:,2] for r in s['core']]),255,cv2.LINE_AA,4)
            elif t.shape[2]==4:m=cv2.warpAffine(t[:,:,3],G[:2],(W,H))
            m=m[...,None]/255.;im=(im*(1-m)+a*m).astype(np.uint8)
    im=(im*alpha+b0*(1-alpha)).astype(np.uint8)
    if labels:
        for z in zs:
            p=place[z['id']];cv2.putText(im,z['name'][:22],(int((p[0]-x0)*f)-40,int((p[1]-y0)*f)),0,.42,(0,0,160),1,cv2.LINE_AA)
    cv2.imwrite(out,im)
