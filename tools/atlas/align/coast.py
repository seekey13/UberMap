"""write the shore band of every map that draws a coast (+1 land side, -1 sea side) to out/t_<sheet>.npy, for solve.py"""
import sys
from multiprocessing import Pool
sys.path[:0]=['../align','..']
from shape import *
cv2.setNumThreads(1)
def tmpl(k):
    c,land,im=shape(k);sea=SEA.get(k);t=np.zeros((2,N,N),np.float32)
    if land is not None and sea is not None:
        L=land|c;sea=opn(sea&(1-L),3);nl=dil(L,22)&dil(sea,22);t[0][(L>0)&(nl>0)]=1;t[0][(sea>0)&(nl>0)]=-1;t[1]=L
    np.save(f'out/t_{k}.npy',t.astype(np.float16))
if __name__=='__main__':
    with Pool(4) as p:p.map(tmpl,[k for k in KEYS if SH[k][0]['kind']=='field' and SH[k][0]['layer']!='other-realms'],chunksize=1)
