from ov import *
N=1024
SH={s['key']:(z,s) for z in A['zones'] for s in z['sheets']}
def load(k):
    z,s=SH[k];p=R+k+'.png'
    im=cv2.imread(p,-1) if os.path.exists(p) and s['source']=='upscale' else thumb(s)
    im=cv2.resize(im,(N,N),interpolation=cv2.INTER_AREA if im.shape[0]>N else cv2.INTER_CUBIC)
    return im[:,:,:3],(im[:,:,3] if im.shape[2]==4 else np.full((N,N),255,np.uint8))
def bgmodel():
    f=B+'out/bg.npy'
    if os.path.exists(f):return np.load(f)
    L=[]
    for k,(z,s) in SH.items():
        if s['overview'] and s['source']!='mesh':
            lab=cv2.cvtColor(load(k)[0],cv2.COLOR_BGR2LAB).astype(np.float32)
            c=lab[100:900,100:900].reshape(-1,3); lab-=np.median(c,0); L.append(lab.astype(np.float16))
    L=np.stack(L);print(L.shape)
    b=np.zeros((N,N,3),np.float32)
    for i in range(0,N,64):b[i:i+64]=np.median(L[:,i:i+64].astype(np.float32),0)
    np.save(f,b);return b
BG=bgmodel()
def diff(k):
    im,al=load(k);lab=cv2.cvtColor(im,cv2.COLOR_BGR2LAB).astype(np.float32)
    lab-=np.median(lab[100:900,100:900].reshape(-1,3),0)
    # robust gain of the texture, per channel
    B=BG[60:-60,60:-60];D=lab[60:-60,60:-60];out=np.zeros_like(lab)
    b0=cv2.GaussianBlur(B[...,0],(0,0),6);d0=cv2.GaussianBlur(D[...,0],(0,0),6);m0=np.abs(d0-b0)<12
    same=(b0[m0]*d0[m0]).sum()/max((b0[m0]**2).sum(),1)>.6   # else a pale map without the parchment texture
    for c in range(3):
        b=cv2.GaussianBlur(B[...,c],(0,0),6);d=cv2.GaussianBlur(D[...,c],(0,0),6)
        m=np.abs(d-b)<12; g=float((b[m]*d[m]).sum()/max((b[m]**2).sum(),1)); g=min(max(g,0),1.4) if same else 0
        r=lab[...,c]-g*BG[...,c]; out[...,c]=r-np.median(r[100:900,100:900])
    diff.pale=not same
    return out,im,al
