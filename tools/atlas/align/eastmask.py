import cv2,numpy as np
im=cv2.imread('../../../assets/Present_Map.jpg')[:,3000:]
im=cv2.resize(im,None,fx=.5,fy=.5,interpolation=cv2.INTER_AREA)
lab=cv2.cvtColor(im,cv2.COLOR_BGR2LAB).astype(np.float32)
bg=cv2.GaussianBlur(lab,(0,0),1.2);hat=cv2.morphologyEx(bg[...,0],cv2.MORPH_BLACKHAT,np.ones((13,13)))
line=(hat>16).astype(np.uint8);b=lab[...,2]
n,l=cv2.connectedComponents(1-line,connectivity=4)
cnt=np.bincount(l.ravel(),minlength=n);mean=np.bincount(l.ravel(),b.ravel(),n)/cnt;mL=np.bincount(l.ravel(),lab[...,0].ravel(),n)/cnt
s=cv2.GaussianBlur(b,(0,0),4)
land=(s>169.5).astype(np.uint8)
o=cv2.morphologyEx(cv2.morphologyEx(land,cv2.MORPH_CLOSE,np.ones((7,7))),cv2.MORPH_OPEN,cv2.getStructuringElement(cv2.MORPH_ELLIPSE,(9,9)))
n,l,st,_=cv2.connectedComponentsWithStats(1-o)
for i in range(1,n):
    if st[i,4]<700:o[l==i]=1
np.save('out/east.npy',o)
c,_=cv2.findContours(o,cv2.RETR_LIST,cv2.CHAIN_APPROX_NONE);v=im.copy();cv2.drawContours(v,c,-1,(255,0,0),2);cv2.imwrite('out/em.png',v[150:1350,100:1100])
