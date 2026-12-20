from mk import *
v=[(105,9,65535,0x50aa),(193,13,63079,0xffff),(56,-12,44984,0)]
w=setup(48,32)+G.tri_2d_mots(*v)
m=build('d1',w,rnd=False); print(m.compteurs)
