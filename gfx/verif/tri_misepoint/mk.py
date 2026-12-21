import sys, os, random
sys.path.insert(0, '/Users/shikosu/Documents/IM-1-gfx6/outils')
import numpy as np
import gfx_model as G
def build(out, words, ZN=0x6000, seed=7, rnd=True):
    os.makedirs(out, exist_ok=True)
    rng = random.Random(seed)
    mem = np.zeros(1 << 22, dtype=np.uint16)
    init = np.array([rng.randrange(65536) if rnd else 0 for _ in range(ZN)], dtype=np.uint16)
    mem[:ZN] = init
    mot = G.Moteur(mem, tri_2d=True)
    mot.execute(words)
    with open(out + '/cmds.hex', 'w') as f:
        for x in words: f.write('%04x\n' % x)
    with open(out + '/init.hex', 'w') as f:
        for x in init: f.write('%04x\n' % int(x))
    with open(out + '/exp.hex', 'w') as f:
        for x in mem[:ZN]: f.write('%04x\n' % int(x))
    with open(out + '/meta.hex', 'w') as f:
        f.write('%08x\n%08x\n%08x\n%08x\n%08x\n%08x\n%08x\n%08x\n' % (len(words), ZN, mot.compteurs['cerr'], (mot.compteurs['pix'] >> 8) & 0xFFFF, mot.compteurs['rej'], 0, 0, 0))
    return mot
def setup(w, h, base=0, zbase=0x4000, state=3, zinit=0):
    return G._set_target(0, (base, w, h)) + G._set_target(1, (zbase, w, h)) + [G._hdr(G.C_SET_STATE), state] + [G._hdr(G.C_CLEAR, 3), 0, zinit]
