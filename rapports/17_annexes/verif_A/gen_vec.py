import random
from rdiv_model import *
random.seed(7); Dmax=65535*65535
dens=[1,2,3,Dmax,1<<31,(1<<31)-1,65536,255]+[random.randint(1,(1<<random.randint(1,32))-1) for _ in range(1500)]
with open('vec.hex','w') as f:
    for D in dens:
        Ns=[0,1,-1,D if D<(1<<32) else 0,-D,(1<<32)-1,-(1<<32)]+[random.randint(-(1<<32),(1<<32)-1) for _ in range(5)]
        for N in Ns:                                   # 12 quotients par denominateur
            neg=N<0; mag=(~N if neg else N)
            f.write('%08x %d %08x %010x\n'%(D,neg,mag,exact(N,D)))
