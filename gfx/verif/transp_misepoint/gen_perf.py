#!/usr/bin/env python3
# Étape 9e, mesure des débits : un cas (build/trperf/gtri_ale_0.*) : triangles rectangles de jambe L (TRI_2D plat / Gouraud / TRI_TEX, avec ou
# sans Z, opaques et transparents) puis des BLIT de 100 x 60 (p = 0, 1, 2, 3, bases paires / impaires). tb_perf.v affiche une ligne PERF par commande.
import os, random, sys
import numpy as np
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))
sys.path.insert(0, os.path.join(ROOT, 'outils')); sys.path.insert(0, os.path.join(ROOT, 'gfx', 'verif')); sys.path.insert(0, HERE)
import gfx_model as G, gen_tri as T
import gen_tr as R
R.OUT = os.path.join(ROOT, 'build', 'trperf')
W, H = 160, 90
cb, zb, tb, sb = 0x010000, 0x010000 + 0x040200, 0x100000, 0x180000
mots = T.set_target(0, cb, W, H) + T.set_target(1, zb, W, H) + T.set_state(0x3) + T.clear(3, 0, 0)
mots += G.load_tex_mots(64, 64, tb)
n = 0
for L in (10, 30, 100):
    for (nom, st, tx) in (('2D plat sans Z', 0x0, 0), ('2D plat Z', 0x3, 0), ('2D Gouraud Z', 0x7, 0), ('TEX Gouraud Z tramage', 0x17, 1)):
        for tr in (0, 32):
            mots += T.set_state(st | tr)
            x0, y0 = 16 * 4, 16 * 4
            l = 16 * L
            z = 1000 + 600 * n
            n += 1
            c = [0xF800, 0x07E0, 0x001F]
            if tx:
                mots += G.tri_tex_mots((x0, y0, z, c[0], 0, 0), (x0 + l, y0, z, c[1], 256 * 63, 0), (x0, y0 + l, z, c[2], 0, 256 * 63))
            else:
                mots += G.tri_2d_mots((x0, y0, z, c[0]), (x0 + l, y0, z, c[1]), (x0, y0 + l, z, c[2]))
# BLIT : source 100 x 60 dans sb, cible cb (160 x 90) ; dx pair / impair, sx pair / impair ; même surface recouvrante
mots += T.set_target(2, sb, 100, 60)
for p in (0, 1, 2, 3):
    for (sx, dx) in ((0, 0), (1, 0), (0, 1), (1, 1)):
        mots += R.blit(sx, 0, 99, 60, dx, 5, p)
mots += T.set_target(2, cb, W, H)
for p in (0, 2):
    mots += R.blit(0, 0, 100, 60, 3, 2, p)
cas = T.Cas('perf', mots, [(cb, W * H), (zb, W * H), (tb, 4096), (sb, 6000)], graine=5, W=W)
R.exec_cas(cas)
for t in T.ecrire('ale', [cas], R.OUT): print(t)
