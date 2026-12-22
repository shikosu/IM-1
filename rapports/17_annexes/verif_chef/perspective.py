# Verifications de Q-4 (16 couples distincts) et Q-1 (perspective par table, 300 000 pixels)
import random,math
# Q-4 : 16 couples distincts ?
s=set()
for y in range(4):
  for x in range(4):
    x0,y0,x1,y1=x&1,y&1,x>>1,y>>1
    s.add((((x0^y0)<<1)|y0, ((x1^y1)<<1)|y1))
print("Q4 couples distincts",len(s), [sorted((((x&1)^(y&1))<<1|(y&1),((x>>1)^(y>>1))<<1|(y>>1)) for x in (a,a+1) for y in (b,b+1)) for a in(0,2) for b in(0,2)])
# Q-1 : erreur de la perspective par table
T=[2**28//(2049+2*m) for m in range(1024)]
print("T min max",min(T),max(T))
def persp(Z,U):
    e=Z.bit_length()-1; m=((Z<<(31-e))>>21)&1023; A=min((U<<(31-e))>>15,2**17-1)
    return min(65535,(A*T[m])>>17)
random.seed(1); worst=0; worst_z={}
for K_over in (1,):
  for _ in range(300000):
    K=random.randint(64,4000); ze=[random.randint(K+1,min(32767,16*K)) for _ in range(3)]
    u=[random.randint(0,16383) for _ in range(3)]
    z=[min(65535,K*65536//w) for w in ze]; Us=[(a*b)>>16 for a,b in zip(u,z)]
    a=random.random();b=random.random()*(1-a);c=1-a-b
    Z=int((a*z[0]+b*z[1]+c*z[2])*65536); U=int((a*Us[0]+b*Us[1]+c*Us[2])*65536)
    Z=max(65536,min(Z,2**32-1))
    ex=(a*u[0]/ze[0]+b*u[1]/ze[1]+c*u[2]/ze[2])/(a/ze[0]+b/ze[1]+c/ze[2])
    worst=max(worst,abs(persp(Z,U)-ex))
print("Q1 erreur max (1/256 texel), u<=64 texels, ze<=16K :",worst, "=",worst/256,"texel")
for r in (1.5,2): print("affine r",r,(0.5-1/(1+r))*64)
