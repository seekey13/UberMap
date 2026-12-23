import sys
from multiprocessing import Pool
from bg import *
G=lambda a,s:cv2.GaussianBlur(a,(0,0),s)
def el(r):return cv2.getStructuringElement(cv2.MORPH_ELLIPSE,(2*r+1,2*r+1))
dil=lambda m,r:cv2.dilate(m,el(r)); ero=lambda m,r:cv2.erode(m,el(r))
clo=lambda m,r:cv2.morphologyEx(cv2.copyMakeBorder(m,r,r,r,r,cv2.BORDER_CONSTANT),cv2.MORPH_CLOSE,el(r))[r:-r,r:-r]
opn=lambda m,r:cv2.morphologyEx(m,cv2.MORPH_OPEN,el(r))
U=lambda b:b.astype(np.uint8)
def comps(m):
    n,l,s,_=cv2.connectedComponentsWithStats(m,connectivity=8);return n,l,s
def polym(s,polys):
    m=np.zeros((N,N),np.uint8)
    for p in polys:
        q=np.zeros_like(m);cv2.fillPoly(q,[np.round(px(s,p,N)).astype(np.int32)],1);m^=q
    return m
def fill(m):
    f=cv2.copyMakeBorder(m,1,1,1,1,cv2.BORDER_CONSTANT);cv2.floodFill(f,None,(0,0),2);return U(f!=2)[1:-1,1:-1]
def keepover(m,seed,minin=1):
    n,l,s=comps(m);h=np.bincount(l[seed>0],minlength=n);k=h>=minin;k[0]=False;return U(k[l])
COAST_CITY={'240_0','248_0','249_0','250_0','50_0'}
AS_FIELD={'96_1'}
WHOLE_LAND={'24_0','25_0','52_1','52_2','79_1','79_2','79_3','79_4','61_0','89_0','51_0','96_1'}
PROM={'16_0','18_0','20_0','22_0'}
PEAKS={'5_0','7_0','121_0'}
AS_DUNGEON={'53_0','85_1','2_2'}|{f'54_{i}' for i in range(1,12)}
SOLID={'33_0','4_2'}
STRONG_GRID={'113_0'}
GRID=np.zeros((N,N),np.uint8)
for _p in range(32,N,64):
    for _q in range(-3,4):GRID[(_p+_q)%N]=1;GRID[:,(_p+_q)%N]=1
# lettering and title-ribbon scraps that touch a passage: x0,y0,x1,y1 in the 1024 px page
ERASE={'239_0':[(270,40,830,152)],'62_1':[(845,290,935,324),(378,418,505,454),(82,642,213,680),(608,802,770,838)],
 '96_2':[(318,237,420,266),(716,370,822,402),(158,500,250,526),(716,623,826,654),(318,760,424,793)],
 '174_2':[(395,142,448,160),(482,142,690,160),(395,95,446,112),(490,114,550,144)],
 '175_2':[(425,424,515,454),(552,516,640,548)],'176_1':[(820,132,945,194)],
 '193_15':[(335,138,682,166),(714,162,815,198)],'195_16':[(326,424,515,456),(450,514,643,550)],
 '178_1':[(203,257,308,294)],'177_1':[(802,195,912,228)],'212_1':[(604,352,760,388)],
 '192_1':[(418,386,580,418)],'68_7':[(260,584,390,616)],'149_0':[(194,426,268,456)],
 '85_1':[(194,426,268,456)],'65_1':[(826,578,900,610)]}
def drop_words(g,lit):
    '''names, arrows and specks: small pieces with little lit floor in them'''
    n,l,st=comps(g)
    if n<3:return g
    f=np.bincount(l[lit>0],minlength=n);a=st[:,4];top=a[1:].max()
    ok=((f>=160)&(f>=.38*a))|(a>=.22*top);ok[0]=False;return U(ok)[l]
def network(wall,near,lit):
    """wall-line components that are art of the zone, not lettering, title ribbon or compass"""
    n,l,st=comps(wall);touch=np.bincount(l[near>0],minlength=n);hit=np.bincount(l[dil(lit,3)>0],minlength=n)
    ok=np.zeros(n,bool)
    for i in range(1,n):
        x,y,w,h,ar=st[i];cy=y+h/2;cx=x+w/2
        if w>300 and h<130 and w>3*h and (cy<230 or cy>800):continue
        if 120<w<215 and 120<h<235 and cy>780 and (cx<240 or cx>780):continue
        if x<34 or y<34 or x+w>N-34 or y+h>N-34:continue
        big=max(w,h)>=44
        ok[i]=(big and (touch[i]>0 or hit[i]>.3*ar)) or (hit[i]>.5*ar and ar>25)
    return U(ok)[l]
def big_only(m,a):
    n,l,s=comps(m);return U((s[:,4]>a)&(np.arange(n)>0))[l]
def bigclose(m,R):
    q=cv2.resize(m,(N//4,N//4),interpolation=cv2.INTER_AREA);q=cv2.resize(m*255,(N//4,N//4),interpolation=cv2.INTER_AREA);q=U(q>20)
    return U(cv2.resize(clo(q,R//4)*255,(N,N),interpolation=cv2.INTER_LINEAR)>127)
SEA={}
def shape(k):
    z,s=SH[k];kind='dungeon' if k in AS_DUNGEON else 'field' if k in AS_FIELD else z['kind']
    im,al=load(k)
    if s['source']=='mesh':return U(al>60),None,im
    d,_,_=diff(k)
    mesh=polym(s,O.get(k,[])); clip=polym(s,s['clip']) if s['clip'] else dil(mesh,20)
    near=dil(clip,10)
    page=np.zeros((N,N),np.uint8);page[52:-52,52:-52]=1
    L,a,b=[G(d[...,i],1.6) for i in range(3)]
    L3,a3,b3=[G(d[...,i],3.5) for i in range(3)]
    line=U(G(d[...,0],.7)<-5)&page
    line&=1-(GRID&U(G(d[...,0],.7)>(-45 if diff.pale or k in STRONG_GRID else -13)))
    blue=U((b3<-2.6)&(a3<1.5)&(a3-b3>1.5)&(L3<0.5))&page
    band=big_only(U((b3<-4.2)&(L3<-2)&(a3<2))&page,900)
    lake=U((a<-2.6)&(b>-1.2))&page
    core=U((b>2.4)&(a>.6)&(L<1.5)&(a<7))&page
    light=U((L>2.4)&(b<1.5))&page
    if kind=='field':
        sea=big_only(opn(clo(blue,6),5),2500)
        wet=band.sum()>3500
        if not wet:sea[:]=0
        SEA[k]=(sea|band) if wet else sea
        if k in SOLID:
            g=fill(clo((sea|core|lake|line)&near|sea,5));g=big_only(opn(g,4),900);return g,None,im
        col=opn(core|lake,2)&(1-sea)
        if k in PEAKS:col|=clo(network(clo(line,1),near,col),13)&dil(near,25)
        body=clo(col|(network(clo(line,1),near,col)&dil(col,6)),3)
        body=keepover(body,dil(mesh,3),60)
        c=opn(clo(fill(body),5),2);c=big_only(c&(1-opn(sea,4)),350)
        art=None
        if k=='113_0' or (c&mesh).sum()<.5*mesh.sum():   # little drawn ground found: lean on the walkable mesh for the coast
            if wet or k=='127_0':
                edge=opn(U((b3>1.2)&(L3<-2.2))&page&near,2)   # shaded cliff
                art=big_only(opn(fill(clo((col&dil(mesh,8))|edge|c,5)),2),350)
            c=big_only(opn(clo(fill(c|mesh&(1-sea)),4),3),350)
        land=None
        if wet:
            stop=clo(sea|band,2)
            near_shore=band&bigclose(band|c,150)
            reach=bigclose(near_shore|c,400 if k=='61_0' else 170)
            land=opn(U((reach&(1-stop)|c)>0),6);land=keepover(land,c,300)
            land=opn(clo(land,4),4)|c;land=fill(land) if land.sum()<1.2*c.sum() else land
            if k in WHOLE_LAND:c=land
            elif art is not None:c=art&land
        if k=='127_0':c=fill(art)
        return c,land,im
    if kind=='city':
        lit=opn(U((L>3)&(b<1.5))&page|lake|core,3)
        lit=big_only(lit,400);red=dil(U(a3>4)&page,4);lit&=1-red
        w=network(clo(line,1),near,lit)
        n,l,st=comps(w);w=U((np.maximum(st[:,2],st[:,3])>70)&(np.arange(n)>0))[l]
        body=fill(clo(lit&near|w,3))
        for x0,y0,x1,y1 in ERASE.get(k,[]):body[y0:y1,x0:x1]=0
        if k in COAST_CITY:body&=1-big_only(opn(clo(blue,6),6),3000)
        body=opn(body,7);body=fill(clo(body,8));body=opn(body,5)
        n,l,st=comps(body);h=np.bincount(l[dil(mesh,4)>0],minlength=n)
        kp=((h>.25*st[:,4])&(st[:,4]>900))|(st[:,4]>=.4*st[1:,4].max(initial=0));kp[0]=False
        return U(kp)[l],None,im
    if k in PROM:
        g=big_only(clo(opn(U(L3<-3.2)&page&near,3),4),700);return g,None,im
    lit=opn(light,1)|opn(lake|core,2)
    w=network(clo(line,1),near,opn(light,3))
    lit=keepover(clo(lit,1),near,10)
    lit=keepover(opn(lit,2),dil(w,2),6)
    # corridors: ground between two drawn walls
    hall=clo(w,7)
    g=(lit|w|hall)
    g=clo(g,2)
    good=(L3[(lit>0)].mean() if lit.any() else 0)>2 and lit.sum()>.25*fill(w).sum()
    enc=fill(g);n,l,st=comps(enc&(1-g))
    for i in range(1,n):
        x,y,ww,h,ar=st[i];m=l[y:y+h,x:x+ww]==i
        if ar<240 or L3[y:y+h,x:x+ww][m].mean()>1.3 or not good:g[y:y+h,x:x+ww][m]=1
    for x0,y0,x1,y1 in ERASE.get(k,[]):g[y0:y1,x0:x1]=0
    g=opn(g,2);g=drop_words(big_only(keepover(g,near,20),220),lit)
    return g,None,im
def view(k,n=256):
    c,land,im=shape(k);o=np.full((N,N,3),(238,227,191),np.uint8)
    if land is not None:o[land>0]=(140,205,232)
    o[c>0]=im[c>0]
    o=cv2.resize(o,(n,n),interpolation=3)
    cv2.putText(o,k,(3,12),0,.42,(0,0,200),1);o[-1]=o[:,-1]=180;return o
KEYS=[k for k,(z,s) in SH.items() if s['overview'] and s['source']!='mesh']
if __name__=='__main__':
    ks=sys.argv[2:]
    if ks[0] in('field','city','dungeon'):ks=[k for k in KEYS if SH[k][0]['kind']==ks[0]]
    cols=8 if len(ks)>16 else 4;n=240 if cols==8 else 480
    with Pool(4) as p:V=p.starmap(view,[(k,n) for k in ks],chunksize=4)
    V+=[np.zeros_like(V[0])]*(-len(V)%cols);rows=[np.hstack(V[i:i+cols]) for i in range(0,len(V),cols)]
    for j in range(0,len(rows),8):cv2.imwrite(B+f'out/{sys.argv[1]}{j//8}.png',np.vstack(rows[j:j+8]))
