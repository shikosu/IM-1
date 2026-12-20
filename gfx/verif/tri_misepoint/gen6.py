import sys, os, random
sys.path.insert(0, '/Users/shikosu/Documents/IM-1-gfx6/outils')
import numpy as np
import gfx_model as G
# usage: gen6.py dir seed ntri [w=160 h=90 zbase=... extremes=.. rejets=1 etat=1 mode=...]
out = sys.argv[1]; seed = int(sys.argv[2]); n = int(sys.argv[3])
kw = dict(a.split('=') for a in sys.argv[4:])
w = int(kw.get('w', 48)); h = int(kw.get('h', 32))
base = int(kw.get('base', '0'), 0); zbase = int(kw.get('zbase', '0x4000'), 0)
os.makedirs(out, exist_ok=True)
rng = random.Random(seed)
ZN = int(kw.get('zn', '0x6000'), 0)
mem = np.zeros(1 << 22, dtype=np.uint16)
init = np.array([rng.randrange(65536) for _ in range(ZN)], dtype=np.uint16)
zoff = int(kw.get('zoff', '0'), 0)
idx = (zoff + np.arange(ZN)) & 0x3FFFFF
mem[idx] = init
mot = G.Moteur(mem, tri_2d=True)
words = G.liste_triangles(rng, n, w, h, base=base, zbase=zbase, z_init=int(kw.get('zinit', '0'), 0),
                          avec_etat=kw.get('etat', '1') == '1', avec_rejets=kw.get('rejets', '1') == '1',
                          extremes=float(kw.get('ext', '0.03')))
mot.execute(words)
with open(out + '/cmds.hex', 'w') as f:
    for x in words: f.write('%04x\n' % x)
with open(out + '/init.hex', 'w') as f:
    for x in init: f.write('%04x\n' % int(x))
with open(out + '/exp.hex', 'w') as f:
    for x in mem[idx]: f.write('%04x\n' % int(x))
with open(out + '/meta.hex', 'w') as f:
    f.write('%08x\n%08x\n%08x\n%08x\n%08x\n%08x\n' % (len(words), ZN, mot.compteurs['cerr'], (mot.compteurs['pix'] >> 8) & 0xFFFF, mot.compteurs['rej'], zoff))
print('cmds', len(words), 'pix', mot.compteurs['pix'], 'rej', mot.compteurs['rej'], 'acces', mot.acces, 'pend', len(mot.pendant))
