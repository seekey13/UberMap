import json,cv2,numpy as np,os
# the site's data: data/atlas.json, data/outlines.json and thumb/ as published (see README.md)
HERE=os.path.dirname(os.path.abspath(__file__));B=HERE+'/build/'
S=B+'site/';R=HERE+'/../../assets/zones/'
os.makedirs(B+'out',exist_ok=True)
A=json.load(open(S+'data/atlas.json'));O=json.load(open(S+'data/outlines.json'))
T={}
def thumb(sh):
    t=sh['thumb']; 
    if t['src'] not in T:T[t['src']]=cv2.imread(S+t['src'],-1)
    return T[t['src']][t['y']:t['y']+t['h'],t['x']:t['x']+t['w']]
def px(sh,poly,n): 
    k=sh['ppy']*n/sh['w']; p=np.array(poly,float); return np.stack([(p[:,0]-sh['x0'])*k,(sh['z0']-p[:,1])*k],1)
