#!/usr/bin/env python3
# Dichotomie : python3 bis.py <graine> <n_mots> : le cas 'ale <graine>' tronqué à n_mots (frontière de commande), écrit dans build/tr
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
mots = R.ramener_load_tex(mots, 0x3FF)[:n]
c = T.Cas('bis %d %d' % (g, n), mots, [(b, R.ZONE) for b, w, h in surf], graine=g, W=surf[0][1])
R.exec_cas(c, palette=True)
for t in T.ecrire('ale', [c], R.OUT): print(t)
