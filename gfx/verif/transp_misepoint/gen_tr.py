#!/usr/bin/env python3
# =============================================================================
#  Étape 9e (RTL), banc de mise au point : transparence 50 % (rapport 16 §15.3) comparée au modèle gfx_model.Moteur(tex=True, geo=True,
#  transp=True) par le banc tb_tr.v (copie de tb_gtri.v lisant build/tr/). Écrit build/tr/gtri_ale_*.hex (même format que gen_tri.py).
#  Usage : python3 gen_tr.py [tri|tex|geo|blit|blitgros|ale|tout]  (défaut : tout)
#    tri   TRI_2D plats / Gouraud / tramés, avec et sans Z, bit 5 de SET_STATE au hasard
#    tex   LOAD_TEX + TRI_TEX avec transparence
#    geo   scènes 3D (SET_MATRIX, VERTEX, TRI) avec transparence
#    blit  BLIT p[1] : surfaces différentes, même surface recouvrante dans les 4 sens, KEY, parités, découpage à la cible
#    blitgros  BLIT plus larges que SEG_MAX (1020 pixels : plusieurs segments par ligne)
#    ale   liste_aleatoire(transp=True) du modèle (toutes les commandes, BLIT p[1], SET_STATE 6 bits)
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

OUT = os.path.join(ROOT, 'build', 'tr')
Z8 = 0x080200
PALETTE = [0x0000, 0xFFFF, 0xF800, 0x07E0, 0x001F, 0x7BEF, 0xF7DE, 0x8410]


def exec_cas(cas, palette=False):
    mem = np.zeros(T.MEMSIZE, dtype=np.uint16)
    ini = []
    for i, (b, n) in enumerate(cas.zones):
        rs = np.random.RandomState(cas.graine * 131 + i)
        if palette:                                     # peu de couleurs : KEY tombe souvent
            v = np.array(PALETTE, dtype=np.uint16)[rs.randint(0, len(PALETTE), n)]
            m = rs.randint(0, 8, n) == 0
            v[m] = rs.randint(0, 65536, int(m.sum())).astype(np.uint16)
        else:
            v = rs.randint(0, 65536, n).astype(np.uint16)
        ini.append(v)
        mem[b:b + n] = v
    e = G.Moteur(mem, tex=True, geo=True, transp=os.environ.get("GEN_TRANSP", "1") == "1")
    e.execute(cas.mots)
    assert not e.pendant and not e.compteurs['cerr'], cas.nom
    cas.ini = ini
    cas.exp = [mem[b:b + n].copy() for b, n in cas.zones]
    cas.rej = e.compteurs['rej']
    cas.pix_mots = e.compteurs['pix']
    cas.pix = (cas.pix_mots >> 8) & 0xFFFF
    cas.acces = dict(e.acces)
    return cas


def transpar(mots, rng, p=0.7):
    """Met le bit 5 de SET_STATE au hasard."""
    out, i = [], 0
    L = G.LONGUEURS_TEX
    while i < len(mots):
        c = mots[i] >> 8
        n = L[c] if c in L else 1
        w = list(mots[i:i + n])
        if c == G.C_SET_STATE:
            w[1] = (w[1] | 32) if rng.random() < p else (w[1] & 31)
        out += w
        i += n
    return out


def cas_tri(echelle):
    L = [('tri 64x48', 301, 64, 48, 40, 0x012468), ('tri 160x90', 302, 160, 90, 20, 0x0A3F10), ('tri 34x18', 303, 34, 18, 50, 0x2001FE),
         ('tri 17x9', 304, 17, 9, 60, 0x050000), ('tri 320x8', 305, 320, 8, 30, 0x140000), ('tri 63x31 base impaire de pixel', 306, 63, 31, 30, 0x0C0000)]
    cas = []
    for nom, g, w, h, n, cb in L:
        rng = random.Random(g)
        mots = G.liste_triangles(rng, max(4, int(n * echelle)), w, h, base=cb, zbase=cb + Z8)
        mots = transpar(mots, rng)
        cas.append(T.Cas(nom, mots, [(cb, w * h), (cb + Z8, w * h)], graine=g, W=w))
    return cas


def cas_tex(echelle):
    L = [('tex 64x48 tex 32x32', 401, 64, 48, 24, 0x012468, 32, 32, 0x100000),
         ('tex 64x48 tex 64x64', 402, 64, 48, 24, 0x0A0000, 64, 64, 0x120001),
         ('tex 160x90 tex 64x16', 403, 160, 90, 14, 0x0B0000, 64, 16, 0x140000),
         ('tex 34x18 tex 8x64', 404, 34, 18, 40, 0x2001FE, 8, 64, 0x160000)]
    cas = []
    for nom, g, w, h, n, cb, tw1, th1, tb1 in L:
        rng = random.Random(g)
        zb = cb + Z8
        mots = (T.set_target(0, cb, w, h) + T.set_target(1, zb, w, h) + T.set_state(3) + T.clear(3, 0, 0))
        mots += G.load_tex_mots(tw1, th1, tb1)
        mots += G.triangles_tex_aleatoires(rng, max(2, int(n * echelle)), w, h, tw=tw1, th=th1, avec_transp=True)
        cas.append(T.Cas(nom, mots, [(cb, w * h), (zb, w * h), (tb1, tw1 * th1)], graine=g, W=w))
    return cas


def cas_geo(echelle):
    cas = []
    for g, w, h in ((501, 64, 48), (502, 96, 64), (503, 160, 90)):
        rng = random.Random(g)
        cb = 0x012000 + 0x1000 * (g & 7)
        mots = G.scene_aleatoire(rng, max(2, int(6 * echelle)), w, h, base=cb, zbase=cb + Z8)
        mots = transpar(mots, rng)
        cas.append(T.Cas('geo %d %dx%d' % (g, w, h), mots, [(cb, w * h), (cb + Z8, w * h)], graine=g, W=w))
    return cas


def blit(sx, sy, w, h, dx, dy, p):
    return [G._hdr(G.C_BLIT, p)] + [v & 0xFFFF for v in (sx, sy, w, h, dx, dy)]


def cas_blit(echelle):
    cas = []
    # --- surfaces différentes : source (SET_TARGET 2) et cible, parités variées ---
    for k, (W, H, sW, sH, cb, sb) in enumerate([(40, 30, 36, 20, 0x012000, 0x020000), (41, 30, 33, 20, 0x012001 & ~1, 0x020002),
                                                (7, 9, 8, 6, 0x030000, 0x040000), (64, 48, 31, 17, 0x050000, 0x060000),
                                                (2, 2, 2, 2, 0x070000, 0x080000)]):
        rng = random.Random(600 + k)
        mots = T.set_target(0, cb, W, H) + T.set_target(2, sb, sW, sH) + T.set_state(0)
        mots += [G._hdr(G.C_SET_KEY), PALETTE[rng.randrange(len(PALETTE))]]
        for j in range(int(40 * echelle) + 4):
            sx = rng.randrange(-3, sW + 3)
            sy = rng.randrange(-3, sH + 3)
            w = rng.randrange(0, sW + 4)
            h = rng.randrange(0, sH + 3)
            dx = rng.randrange(-3, W + 3)
            dy = rng.randrange(-3, H + 3)
            if rng.random() < 0.15:
                mots += [G._hdr(G.C_SET_KEY), PALETTE[rng.randrange(len(PALETTE))]]
            mots += blit(sx, sy, w, h, dx, dy, rng.randrange(4))
        cas.append(T.Cas('blit diff %dx%d <- %dx%d' % (W, H, sW, sH), mots, [(cb, W * H), (sb, sW * sH)], graine=600 + k, W=W))
    # --- même surface qui se recouvre dans les 4 sens (source = cible : SET_TARGET 2 avec la même base) ---
    for k, (W, H, cb) in enumerate([(40, 30, 0x012000), (33, 25, 0x012200), (16, 16, 0x014000), (64, 12, 0x016000)]):
        rng = random.Random(700 + k)
        mots = T.set_target(0, cb, W, H) + T.set_target(2, cb, W, H) + T.set_state(0)
        mots += [G._hdr(G.C_SET_KEY), PALETTE[rng.randrange(len(PALETTE))]]
        for j in range(int(40 * echelle) + 4):
            w = rng.randrange(1, W)
            h = rng.randrange(1, H)
            sx = rng.randrange(0, W - w + 1)
            sy = rng.randrange(0, H - h + 1)
            sens = j % 6
            ddx = rng.choice((1, 2, 3, 5, 8))
            ddy = rng.choice((1, 2, 3, 5))
            if sens == 0:   dx, dy = sx + ddx, sy + ddy        # vers le bas et la droite
            elif sens == 1: dx, dy = sx - ddx, sy - ddy        # vers le haut et la gauche
            elif sens == 2: dx, dy = sx + ddx, sy - ddy        # vers le haut et la droite
            elif sens == 3: dx, dy = sx - ddx, sy + ddy        # vers le bas et la gauche
            elif sens == 4: dx, dy = sx + rng.choice((-2, -1, 1, 2)), sy       # même ligne
            else:           dx, dy = sx, sy + rng.choice((-2, -1, 1, 2))       # même colonne
            if rng.random() < 0.15:
                mots += [G._hdr(G.C_SET_KEY), PALETTE[rng.randrange(len(PALETTE))]]
            mots += blit(sx, sy, w, h, dx, dy, 2 | (j & 1))
        cas.append(T.Cas('blit recouvrant %dx%d' % (W, H), mots, [(cb, W * H)], graine=700 + k, W=W))
    return cas


def cas_blitgros(echelle):
    cas = []
    for k, (W, H, cb, dx, dy, sx, sy, w, h) in enumerate([(1400, 4, 0x012000, 3, 0, 0, 0, 1390, 4), (1400, 4, 0x012000, -3, 1, 5, 0, 1393, 3),
                                                          (1100, 3, 0x012001 & ~1, 1, -1, 0, 1, 1090, 2), (1300, 3, 0x012000, 0, 1, 1, 0, 1021, 2)]):
        rng = random.Random(800 + k)
        mots = T.set_target(0, cb, W, H) + T.set_target(2, cb, W, H) + T.set_state(0)
        mots += [G._hdr(G.C_SET_KEY), PALETTE[0]]
        mots += blit(sx, sy, w, h, sx + dx, sy + dy, 2) + blit(sx, sy, w, h, sx + dx, sy + dy, 3)
        cas.append(T.Cas('blit gros %dx%d' % (W, H), mots, [(cb, W * H)], graine=800 + k, W=W))
    return cas


ZONE = 0x1800


def ramener_load_tex(mots, masque):
    """Les LOAD_TEX tirés par liste_aleatoire lisent n'importe où dans les 64 Ko d'une surface : on ramène l'adresse (A16) dans les
    premiers `masque` + 1 mots de la surface, pour que la texture reste dans la zone comparée (la puce y a la mémoire initiale du banc,
    le modèle n'a ailleurs que des zéros)."""
    out, i = [], 0
    L = G.LONGUEURS_TEX
    while i < len(mots):
        c = mots[i] >> 8
        n = L.get(c, 1)
        w = list(mots[i:i + n])
        if c == G.C_LOAD_TEX:
            b = (w[1] << 16) | w[2]
            b = (((b - 0x10000) & ~0x1FFFF) + 0x10000) | (b & masque)      # surfaces en 0x10000 + 0x20000 k
            w[1], w[2] = b >> 16, b & 0xFFFF
        out += w
        i += n
    return out


def cas_ale(echelle):
    cas = []
    for k in range(6):
        g = 900 + k
        rng = random.Random(g)
        surf = [(0x010000 + 0x20000 * i, 2 * (24 + 5 * i), 20 + 3 * i) for i in range(4)]
        mots = G.liste_aleatoire(rng, int(60 * echelle), surf, avec_swap=False, avec_vbl=False, avec_3d=True, avec_inconnus=False,
                                 extremes=0.0, avec_tex=True, transp=True)
        mots = ramener_load_tex(mots, 0x3FF)
        zones = [(b, ZONE) for b, w, h in surf]         # le plan Z a la taille de la cible et LOAD_TEX lit jusqu'à 4 097 mots : tout reste dans la zone
        mots = G.load_tex_mots(16, 16, surf[0][0] + 0x40) + mots        # le contenu de la texture ne survit pas dans le modèle d'un cas à l'autre (R33) : toujours charger d'abord
        cas.append(T.Cas('ale %d' % g, mots, zones, graine=g, W=surf[0][1]))
    return cas


def main():
    which = sys.argv[1] if len(sys.argv) > 1 else 'tout'
    ech = float(sys.argv[2]) if len(sys.argv) > 2 else 1.0
    cas = []
    for nom, f, pal in (('tri', cas_tri, 0), ('tex', cas_tex, 0), ('geo', cas_geo, 0), ('blit', cas_blit, 1), ('blitgros', cas_blitgros, 1), ('ale', cas_ale, 1)):
        if which in (nom, 'tout'):
            for c in f(ech):
                exec_cas(c, palette=bool(pal))
                cas.append(c)
    for t in T.ecrire('ale', cas, OUT):
        print(t)
    print('OK gen_tr :', len(cas), 'cas, dossier', OUT)


if __name__ == "__main__":
    main()
