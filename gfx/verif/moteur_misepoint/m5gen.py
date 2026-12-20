import sys, os, random
sys.path.insert(0, '/Users/shikosu/Documents/IM-1-gfx5/outils')
import numpy as np
import gfx_model as G
def main():
    out = sys.argv[1]; seed = int(sys.argv[2]); n = int(sys.argv[3])
    kw = {}
    for a in sys.argv[4:]:
        k, v = a.split('='); kw[k] = v
    os.makedirs(out, exist_ok=True)
    rng = random.Random(seed)
    sets = {'a': [(0x0000, 64, 40), (0x1000, 50, 30), (0x2100, 30, 20), (0x3000, 128, 64), (0x56F6, 96, 20)],
            'wide': [(0x0000, 1100, 6), (0x4000, 1100, 6), (0x6000, 1030, 4)],
            'odd': [(0x0000, 33, 20), (0x1000, 17, 30), (0x2000, 5, 7)]}
    surfaces = sets[kw.get('set', 'a')]
    ZN = 0x7800
    mem = np.zeros(1 << 22, dtype=np.uint16)
    init = np.array([rng.randrange(65536) for _ in range(ZN)], dtype=np.uint16)
    mem[:ZN] = init
    mot = G.Moteur(mem)
    ext = float(kw.get('ext', '0'))
    sw = kw.get('swap', '0') == '1'
    words = G.liste_aleatoire(rng, n, surfaces, avec_swap=sw, avec_vbl=sw, avec_3d=True, avec_inconnus=True, extremes=ext)
    mot.execute(words)
    with open(out + '/cmds.hex', 'w') as f:
        for w in words: f.write('%04x\n' % w)
    with open(out + '/init.hex', 'w') as f:
        for w in init: f.write('%04x\n' % int(w))
    with open(out + '/exp.hex', 'w') as f:
        for w in mem[:ZN]: f.write('%04x\n' % int(w))
    pix = mot.compteurs['pix'] >> 8
    last = mot.swaps[-1][0] if mot.swaps else 0xFFFFFFFF
    with open(out + '/meta.hex', 'w') as f:
        f.write('%08x\n%08x\n%08x\n%08x\n%08x\n' % (len(words), ZN, mot.compteurs['cerr'], pix & 0xFFFF, last))
    print('cmds', len(words), 'cerr', mot.compteurs['cerr'], 'pix', mot.compteurs['pix'], 'pend', len(mot.pendant))
main()
