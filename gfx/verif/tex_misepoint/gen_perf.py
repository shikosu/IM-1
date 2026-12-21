#!/usr/bin/env python3
# Étape 9, mesure des débits : un cas (build/perf/gtri_ale_0.*) avec LOAD_TEX 64x64 et des triangles rectangles de jambe L (TRI_2D plat /
# Gouraud, TRI_TEX plat / Gouraud, avec ou sans Z, avec ou sans tramage). tb_perf.v (copie de tb_gtri.v + moniteur) affiche une ligne PERF par commande.
import os, random, sys
import numpy as np
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))
sys.path.insert(0, os.path.join(ROOT, 'outils')); sys.path.insert(0, os.path.join(ROOT, 'gfx', 'verif'))
import gfx_model as G, gen_tri as T
import gen_mp as M
M.OUT = os.path.join(ROOT, 'build', 'perf')
W, H = 160, 90
cb, zb, tb = 0x010000, 0x010000 + 0x040200, 0x100000
mots = T.set_target(0, cb, W, H) + T.set_target(1, zb, W, H) + T.set_state(0x3) + T.clear(3, 0, 0)
mots += G.load_tex_mots(64, 64, tb)
mots += G.load_tex_mots(32, 32, tb + 0x2000)
mots += G.load_tex_mots(64, 64, tb)
n = 0
for L in (10, 30, 100):
    for (nom, st, tx) in (('2D plat sans Z', 0x0, 0), ('2D plat Z', 0x3, 0), ('2D Gouraud Z', 0x7, 0), ('2D Gouraud Z tramage', 0x17, 0),
                          ('TEX plat sans Z', 0x0, 1), ('TEX plat Z', 0x3, 1), ('TEX Gouraud Z', 0x7, 1), ('TEX Gouraud Z tramage', 0x17, 1)):
        mots += T.set_state(st)
        x0, y0 = 16 * 4, 16 * 4
        l = 16 * L
        z = 1000 + 600 * n
        n += 1
        c = [0xF800, 0x07E0, 0x001F]
        if tx:
            mots += G.tri_tex_mots((x0, y0, z, c[0], 0, 0), (x0 + l, y0, z, c[1], 256 * 63, 0), (x0, y0 + l, z, c[2], 0, 256 * 63))
        else:
            mots += G.tri_2d_mots((x0, y0, z, c[0]), (x0 + l, y0, z, c[1]), (x0, y0 + l, z, c[2]))
cas = T.Cas('perf', mots, [(cb, W * H), (zb, W * H), (tb, 4096), (tb + 0x2000, 1024)], graine=5, W=W)
M.exec_cas(cas)
for t in T.ecrire('ale', [cas], M.OUT): print(t)
