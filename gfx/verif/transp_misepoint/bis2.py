#!/usr/bin/env python3
# Réduction : python3 bis2.py <graine> <n_mots> <début:fin>[,<début:fin>...] retire les plages de mots données avant de tronquer à n_mots
import os, random, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import gen_tr as R
G, T = R.G, R.T
g, n = int(sys.argv[1]), int(sys.argv[2])
rng = random.Random(g)
surf = [(0x010000 + 0x20000 * i, 2 * (24 + 5 * i), 20 + 3 * i) for i in range(4)]
mots = G.liste_aleatoire(rng, 60, surf, avec_swap=False, avec_vbl=False, avec_3d=True, avec_inconnus=False, extremes=0.0, avec_tex=True, transp=True)
mots = G.load_tex_mots(16, 16, surf[0][0] + 0x40) + mots
mots = mots[:n]
if os.environ.get('MOD'):
    for kv in os.environ['MOD'].split(','):
        k, v = kv.split('=')
        mots[int(k)] = int(v, 0)
if len(sys.argv) > 3:
    for r in sorted((tuple(map(int, x.split(':'))) for x in sys.argv[3].split(',')), reverse=True):
        del mots[r[0]:r[1]]
c = T.Cas('bis %d %d' % (g, n), mots, [(b, max(w * h for _, w, h in surf)) for b, w, h in surf], graine=g, W=surf[0][1])
R.exec_cas(c, palette=True)
for t in T.ecrire('ale', [c], R.OUT): print(t)
