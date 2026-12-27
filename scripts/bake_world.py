"""Bake the native world's height field, road and vegetation placements."""
from pathlib import Path
import json, math
import numpy as np
ROOT=Path(__file__).resolve().parent.parent
OUT=ROOT/'data'
OUT.mkdir(exist_ok=True)
N=513
EXTENT=576.0
t=np.arange(300)/300*math.tau
r=175+np.sin(t*2)*32+np.cos(t*3)*24+np.sin(t*5)*12
road=np.stack([np.cos(t)*r,np.sin(t*2+.5)*8.2+np.cos(t*3)*4.4,np.sin(t)*r],axis=1)
a=road[:,[0,2]]; b=np.roll(a,-1,axis=0); delta=b-a
den=np.sum(delta*delta,axis=1)
def smooth(v):
 v=np.clip(v,0,1);return v*v*(3-2*v)
def noise(x,z):
 ix=np.floor(x); iz=np.floor(z);u=smooth(x-ix);v=smooth(z-iz)
 def h(xx,zz):
  q=np.sin(xx*127.1+zz*311.7)*43758.5453
  return q-np.floor(q)
 return (h(ix,iz)*(1-u)+h(ix+1,iz)*u)*(1-v)+(h(ix,iz+1)*(1-u)+h(ix+1,iz+1)*u)*v
def nearest(x,z):
 dists=[];heights=[]
 for start in range(0,len(x),2048):
  q=np.stack([x[start:start+2048],z[start:start+2048]],axis=1)
  diff=q[:,None,:]-a[None,:,:]
  u=np.clip(np.sum(diff*delta[None,:,:],axis=2)/den[None,:],0,1)
  d=diff-u[:,:,None]*delta[None,:,:]
  ds=np.sum(d*d,axis=2);idx=np.argmin(ds,axis=1);row=np.arange(len(q))
  dists.extend(np.sqrt(ds[row,idx]))
  heights.extend(road[idx,1]+u[row,idx]*(np.roll(road[:,1],-1)[idx]-road[idx,1]))
 return np.array(dists),np.array(heights)
axis=np.linspace(-EXTENT,EXTENT,N)
xx,zz=np.meshgrid(axis,axis)
x=xx.ravel();z=zz.ravel()
d,y=nearest(x,z)
blend=smooth((d-7.4)/15);far=smooth((d-48)/155)
ridge=1-np.abs(2*noise(x*.009+21,z*.009-9)-1)
hills=8*noise(x*.035,z*.035)+4*noise(x*.095,z*.095)
mountains=far*(12+78*ridge*ridge+22*noise(x*.025,z*.025))
height=y-.27+blend*(hills-3+mountains)
height.astype('<f4').tofile(OUT/'height.bin')
(OUT/'road.json').write_text(json.dumps(road.round(5).tolist()))
rng=np.random.default_rng(9137)
trees=[]
for z0 in np.arange(-365,365,9):
 for x0 in np.arange(-365,365,9):
  px=x0+rng.uniform(-4.25,4.25);pz=z0+rng.uniform(-4.25,4.25)
  trees.append((px,pz))
p=np.array(trees);td,ty=nearest(p[:,0],p[:,1])
ix=np.clip(np.rint((p[:,0]+EXTENT)/(2*EXTENT)*(N-1)).astype(int),0,N-1)
iz=np.clip(np.rint((p[:,1]+EXTENT)/(2*EXTENT)*(N-1)).astype(int),0,N-1)
yy=height.reshape(N,N)[iz,ix]
result=[]
for i in range(len(p)):
 if td[i]<11 or yy[i]>54 or yy[i]<-10 or rng.random()<.14:continue
 result.append([round(float(p[i,0]),3),round(float(yy[i]-1.1),3),round(float(p[i,1]),3),round(float(rng.uniform(.65,1.4)),3),round(float(rng.uniform(0,math.tau)),3)])
(OUT/'trees.json').write_text(json.dumps(result,separators=(',',':')))
print('Baked',N,'height samples per side and',len(result),'trees')
