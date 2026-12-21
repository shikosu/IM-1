import sys, random
sys.path.insert(0,'/Users/shikosu/Documents/IM-1-gfx6/outils')
import gfx_model as G
out=sys.argv[1]; rng=random.Random(5)
W,H=640,360
w = G._set_target(0,(0x200000,W,H))+G._set_target(1,(0x300000,W,H))+[G._hdr(G.C_SET_STATE),7]
for k in range(16):
    L = rng.choice([260,200,30,12,6]) ; 
    x=rng.randrange(0,16*(W-L-1)); y=rng.randrange(0,16*(H-L-1)); l=16*L; z=100+3000*k
    w += G.tri_2d_mots((x,y,z,0xF800),(x+l,y,z,0x07E0),(x,y+l,z,0x001F))
    if k==8: w += [G._hdr(G.C_SET_STATE),5]
open(out+'/cmds.hex','w').write(''.join('%04x\n'%x for x in w))
print(len(w))
