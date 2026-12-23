import cv2,numpy as np,os
W0,H0=2752,1536
def mask(t='present'):
    f=f'out/w_{t}.png'
    if os.path.exists(f):return cv2.imread(f,0)
    im=cv2.imread('../../../assets/'+('Present' if t=='present' else 'Past')+'_Map.jpg')
    im=cv2.resize(im,None,fx=.5,fy=.5,interpolation=cv2.INTER_AREA)
    lab=cv2.cvtColor(im,cv2.COLOR_BGR2LAB).astype(np.float32)
    b=cv2.GaussianBlur(lab,(0,0),2)
    score=(b[...,2]-128)*1.0-(b[...,0])*.45
    np.save(f'out/ws_{t}.npy',score)
    s=np.clip((score-score.min())/(np.ptp(score))*255,0,255).astype(np.uint8)
    cv2.imwrite(f'out/wsc_{t}.png',cv2.resize(s,None,fx=.6,fy=.6));return s
if __name__=='__main__':
    for t in('present','past'):mask(t)
