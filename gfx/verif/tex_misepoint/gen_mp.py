#!/usr/bin/env python3
# =============================================================================
#  Étape 9 (RTL), banc de mise au point : listes TRI_2D tramées (9a) et LOAD_TEX + TRI_TEX (9b) comparées au modèle
#  gfx_model.Moteur(tex=True) par le banc tb_mp.v (copie de tb_gtri.v lisant build/mp/ au lieu de build/verif/).
#  Écrit build/mp/gtri_ale_*.hex (même format que gen_tri.py). Usage : python3 gen_mp.py [9a|9b|tout]
# =============================================================================
import os
import random
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))
sys.path.insert(0, os.path.join(ROOT, 'outils'))
sys.path.insert(0, os.path.join(ROOT, 'gfx', 'verif'))
import gfx_model as G
import gen_tri as T

OUT = os.path.join(ROOT, 'build', 'mp')
Z8 = 0x080200


def exec_cas(cas):
    mem = np.zeros(T.MEMSIZE, dtype=np.uint16)
    ini = []
    for i, (b, n) in enumerate(cas.zones):
        ini.append(np.random.RandomState(cas.graine * 131 + i).randint(0, 65536, n).astype(np.uint16))
        mem[b:b + n] = ini[-1]
    e = G.Moteur(mem, tex=True)
    e.execute(cas.mots)
    assert not e.pendant and not e.compteurs['cerr'], cas.nom
    cas.ini = ini
    cas.exp = [mem[b:b + n].copy() for b, n in cas.zones]
    cas.rej = e.compteurs['rej']
    cas.pix_mots = e.compteurs['pix']
    cas.pix = (cas.pix_mots >> 8) & 0xFFFF
    cas.acces = dict(e.acces)
    return cas


def tramer(mots, rng, p=0.6):
    """Met le bit 4 de SET_STATE au hasard (TRI_2D tramé : seul le Gouraud change)."""
    out, i = [], 0
    L = G.LONGUEURS_TEX
    while i < len(mots):
        c = mots[i] >> 8
        n = 1 + L[c] if c in L else 1
        w = list(mots[i:i + n])
        if c == G.C_SET_STATE:
            w[1] = (w[1] | 16) if rng.random() < p else (w[1] & 15)
        out += w
        i += n
    return out


def cas_9a(echelle):
    L = [('9a 64x48', 101, 64, 48, 40, 0x012468), ('9a 160x90', 102, 160, 90, 20, 0x0A3F10), ('9a 34x18', 103, 34, 18, 50, 0x2001FE),
         ('9a 17x9 peu de pixels', 104, 17, 9, 60, 0x050000), ('9a 320x8', 105, 320, 8, 30, 0x140000)]
    cas = []
    for nom, g, w, h, n, cb in L:
        rng = random.Random(g)
        mots = G.liste_triangles(rng, max(4, int(n * echelle)), w, h, base=cb, zbase=cb + Z8)
        mots = tramer(mots, rng)
        cas.append(T.Cas(nom, mots, [(cb, w * h), (cb + Z8, w * h)], graine=g, W=w))
    return cas


def cas_9b(echelle):
    # (nom, graine, w, h, n, cb, tw1, th1, tb1, tw2, th2, tb2)
    L = [('9b 64x48 tex 32x32', 201, 64, 48, 24, 0x012468, 32, 32, 0x100000, 8, 8, 0x110001),
         ('9b 64x48 tex 64x64 base impaire', 202, 64, 48, 24, 0x0A0000, 64, 64, 0x120001, 16, 64, 0x130000),
         ('9b 160x90 tex 64x16', 203, 160, 90, 14, 0x0B0000, 64, 16, 0x140000, 32, 8, 0x150003),
         ('9b 34x18 tex 8x64', 204, 34, 18, 40, 0x2001FE, 8, 64, 0x160000, 64, 8, 0x170000),
         ('9b 17x9 tex 16x16 base fin de page', 205, 17, 9, 40, 0x050000, 16, 16, 0x1800FF, 16, 32, 0x190000),
         ('9b 320x8 tex 32x32', 206, 320, 8, 30, 0x1A0000, 32, 32, 0x1B0000, 32, 16, 0x1C0000),
         ('9b 64x48 tex 64x64 en fin de SDRAM (retour a 0)', 207, 64, 48, 20, 0x0E0000, 64, 64, 0x3FF800, 16, 8, 0x1D0000)]
    cas = []
    for nom, g, w, h, n, cb, tw1, th1, tb1, tw2, th2, tb2 in L:
        rng = random.Random(g)
        zb = cb + Z8
        mots = (T.set_target(0, cb, w, h) + T.set_target(1, zb, w, h) + T.set_state(3) + T.clear(3, 0, 0))
        mots += G.load_tex_mots(tw1, th1, tb1)
        mots += G.triangles_tex_aleatoires(rng, max(2, int(n * echelle) // 2), w, h, tw=tw1, th=th1)
        mots += G.load_tex_mots(tw2, th2, tb2)
        mots += G.triangles_tex_aleatoires(rng, max(2, int(n * echelle) // 2), w, h, tw=tw2, th=th2)
        zones = [(cb, w * h), (zb, w * h), (tb1, tw1 * th1), (tb2, tw2 * th2)]
        if tb1 + tw1 * th1 > 0x400000:             # la 1re texture déborde la SDRAM : retour à 0 (R9) : deux zones
            nn = 0x400000 - tb1
            zones = [(cb, w * h), (zb, w * h), (tb1, nn), (0, tw1 * th1 - nn) , (tb2, tw2 * th2)]
        cas.append(T.Cas(nom, mots, zones, graine=g, W=w))
    return cas


def cas_camp(n):
    """n cas tirés au hasard : tailles de cible, de textures (16 combinaisons), bases paires et impaires, état 5 bits."""
    cas = []
    for k in range(n):
        g = 1000 + k
        rng = random.Random(g)
        w, h = rng.choice((8, 17, 34, 64, 100, 160)), rng.choice((6, 9, 18, 30, 48))
        cb = rng.randrange(0x1000, 0x80000) & ~1
        zb = cb + w * h + 0x400
        sizes = (8, 16, 32, 64)
        tw1, th1, tw2, th2 = [rng.choice(sizes) for _ in range(4)]
        tb1 = 0x100000 + rng.randrange(0, 0x10000)                  # pair ou impair
        tb2 = 0x120000 + rng.randrange(0, 0x10000)
        mots = (T.set_target(0, cb, w, h) + T.set_target(1, zb, w, h) + T.set_state(3) + T.clear(3, 0, 0))
        mots += G.load_tex_mots(tw1, th1, tb1, p_haut=rng.randrange(16))
        mots += G.triangles_tex_aleatoires(rng, rng.randrange(8, 24), w, h, tw=tw1, th=th1)
        mots += G.load_tex_mots(tw2, th2, tb2)
        mots += G.triangles_tex_aleatoires(rng, rng.randrange(8, 24), w, h, tw=tw2, th=th2)
        cas.append(T.Cas('camp %d' % k, mots, [(cb, w * h), (zb, w * h), (tb1, tw1 * th1), (tb2, tw2 * th2)], graine=g, W=w))
    return cas


def main():
    which = sys.argv[1] if len(sys.argv) > 1 else 'tout'
    cas = []
    if which in ('9a', 'tout'):
        cas += cas_9a(1)
    if which in ('9b', 'tout'):
        cas += cas_9b(1)
    if which.startswith('camp'):
        cas += cas_camp(int(which[4:] or 12))
    for c in cas:
        exec_cas(c)
    for t in T.ecrire('ale', cas, OUT):
        print(t)
    print('OK gen_mp :', len(cas), 'cas, dossier', OUT)


if __name__ == "__main__":
    main()
