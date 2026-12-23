"""Write build/site/data/shapes.json: per overview sheet, 'core' (drawn art) and 'land' (coast shape), flat [x,z,...] rings in zone yalms, even-odd."""
from shape import *
def rings(sh,m,eps,amin):
    m=cv2.resize(m*255,(2*N,2*N),interpolation=cv2.INTER_LINEAR);m=U(cv2.GaussianBlur(m,(0,0),3)>127)
    cs,h=cv2.findContours(m,cv2.RETR_CCOMP,cv2.CHAIN_APPROX_NONE);out=[];q=sh['w']/(2*N)/sh['ppy']
    for c in cs:
        if cv2.contourArea(c)<amin*4:continue
        c=cv2.approxPolyDP(c,eps*2,True)[:,0].astype(float)
        if len(c)<3:continue
        out.append([v for x,y in c for v in (round(sh['x0']+(x+.5)*q,1),round(sh['z0']-(y+.5)*q,1))])
    return out
def one(k):
    c,land,im=shape(k);s=SH[k][1];r={'core':rings(s,c,.55,60)}
    if land is not None and land.any():r['land']=rings(s,land,.7,300)
    return k,r
if __name__=='__main__':
    import sys
    ks=[k for k,(z,s) in SH.items() if s['overview'] and s['source']!='mesh']
    with Pool(4) as p:R_=dict(p.imap_unordered(one,ks,chunksize=4))
    R_={k:R_[k] for k in ks}
    json.dump(R_,open(S+'data/shapes.json','w'),separators=(',',':'))
    print(len(R_),'land',sum('land' in r for r in R_.values()),'empty',[k for k,r in R_.items() if not r['core']],os.path.getsize(S+'data/shapes.json'))
