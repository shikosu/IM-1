from mk import *
for k,(vs) in enumerate((((3245, 3797, 0, 1), (-2653, -3621, 65535, 2), (-3852, -5129, 0, 3)),((5195, 4307, 0, 1), (-4571, -4195, 65535, 2), (-8071, -7242, 0, 3)))):
    w=setup(32,24,state=2)+G.tri_2d_mots(*vs)
    m=build('w%d'%k,w,rnd=False); print(m.compteurs)
    w=setup(32,24,state=6)+G.tri_2d_mots(*vs)
    m=build('wg%d'%k,w,rnd=False); print(m.compteurs)
