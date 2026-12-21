#!/usr/bin/env python3
# =============================================================================
#  IM-1, carte graphique, étape 9 : listes de commandes pour le TRAMAGE DE BAYER (SET_STATE[4], §15.1) et les TEXTURES
#  (LOAD_TEX 0x15, TRI_TEX 0x16, §15.2) : mémoire initiale et résultat attendu (vérificateur, d'après le rapport 16 §10, §11, §15, §25)
# =============================================================================
#  Écrit les fichiers lus par tb_gtex.v (dossier build/verif/, ou celui donné par -o). Quatre ENSEMBLES de cas, un par banc :
#    bay  tb_gtex_bayer   tramage seul : rampes (Gouraud avec et sans bit 4), saturation, matrice de Bayer complète (32 teintes R/B et
#                         64 teintes V uniformes), plat inchangé, bit 4 sans Gouraud, cible découpée, Z, listes aléatoires
#    tex  tb_gtex         LOAD_TEX (16 tailles, base non alignée, tour de 2^22, p[7:4] ignorés), TRI_TEX (texel exact, modulation,
#                         Gouraud + texture + tramage, répétition, échange des sommets, rejets, test Z, LOAD_TEX entre deux TRI_TEX,
#                         texture rendue puis rechargée, maillages de TRI_TEX voisins sans trou ni doublon)
#    ale  tb_gtex_ale     listes aléatoires mêlant 2D, TRI_2D, géométrie, LOAD_TEX, TRI_TEX, commandes inconnues
#    720  tb_gtex720      plusieurs centaines de TRI_TEX / TRI_2D (cible 640 x 360, Z) pendant le balayage 720p
#
#  Fichiers (k = numéro du cas dans l'ensemble, E = bay / tex / ale / 720) : mêmes formats que gen_tri.py, préfixe « gtex_ » :
#    gtex_E_meta.hex     1re ligne = nombre de cas N ; puis 24 mots de 32 bits par cas :
#                          0 nombre de mots de commande          1 nombre de zones (au plus 6)
#                          2 + 2 j, 3 + 2 j  base A16 et longueur (mots de 16 bits) de la zone j (j = 0 … 5)
#                          14 GFX_REJ attendu      15 GFX_PIX attendu (mots écrits / 256)
#                          16 les zones 0 … neq-1 doivent être IDENTIQUES entre elles (neq ≤ 1 : pas de test)
#                          17 couleur de fond du contrôle de couverture      18 largeur W de la cible (pour les messages)
#                          19 indice (dans la liste) où lire GFX_REJ en cours de route (0 : pas de coupure)
#                          20 GFX_REJ attendu à cette coupure      21 1 = un masque de couverture existe (gtex_E_k.msk.hex)
#                          22 GFX_CERR attendu (commandes inconnues sautées)
#    gtex_E_k.cmd.hex / .ini.hex / .exp.hex / .msk.hex, gtex_E_cases.txt
#
#  CALCUL DE RÉFÉRENCE INDÉPENDANT : la classe Mini (ci-dessous) est écrite ici d'après le rapport seul (§11.3, §15.1, §15.2) : entiers
#  Python, formule directe de chaque pixel (aucune voie numpy, aucune largeur de bits, aucun code de outils/gfx_model.py) ; la géométrie
#  (VERTEX / TRI) est traduite en TRI_2D par Mini lui-même, avec gen_geo.mini_vertex (fractions exactes) pour la projection. Le résultat de Mini est
#  CE QUE LE BANC ATTEND. Quand outils/gfx_model.py sait exécuter la texture (Moteur(..., tex=True)), il tourne sur les mêmes listes :
#  tout écart (mémoire, GFX_REJ, GFX_PIX, GFX_CERR) est affiché (« ECART modèle ») et fait échouer le script ; sans cette option du modèle,
#  la comparaison est sautée (« modèle sans texture : comparaison sautée »).
#  Chaque cas écrit à la main porte des ASSERTIONS sur ce qu'il doit produire (rejets, « ce cas dessine », pixels écrits…).
#
#  Graines fixes. Options : -o dossier ; --ens bay,tex,ale,720 ; --sans-modele (n'appelle pas gfx_model) ; --sans-mini720 (pas de Mini
#  pour l'ensemble 720, plus rapide : l'attendu vient alors du modèle seul) ; --n720 N ; --liste ; --echelle F.
#
#  HYPOTHÈSES (le rapport ne les écrit pas) :
#   X1  LOAD_TEX : base = {base_h[5:0], base_l} SANS forçage du bit 0 (le rapport dit « adresse A16 du texel (0, 0) » ; SET_TARGET force le
#       bit 0 à 0, pas LOAD_TEX) : les cas « base impaire » sont isolés dans l'ensemble tex ; BASE_PAIRE_SEULEMENT = True les retire des listes
#       aléatoires. [À VÉRIFIER avec modele9 / rtl9]
#   X2  avant le premier LOAD_TEX la texture est indéfinie : toute liste charge sa texture avant le premier TRI_TEX (les bancs commencent
#       par un reset du bus, qui ne vide pas la mémoire de texture).
#   X3  GFX_PIX = mots écrits (couleur et Z) comme à l'étape 6 ; LOAD_TEX ne compte rien (§15.2) ; GFX_REJ : un TRI_TEX rejeté compte 1.
#   X4  le tramage utilise (px, py) = coordonnées du pixel dans la CIBLE (pas dans l'écran, pas l'adresse mémoire).
#   X5  TRI_TEX plat (SET_STATE[2] = 0) : C8 = c0 APRÈS l'échange des sommets 1 et 2, recopié sur 8 bits ; Gouraud : C8 = R8, V8, B8 interpolés
#       (saturés à [0, 255]) ; texture + tramage : tramage appliqué à la composante modulée.
# =============================================================================
import math
import os
import random
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, 'outils'))
sys.path.insert(0, HERE)
import gfx_model as G
import gen_tri as T          # seulement des outils d'écriture de commandes et le masque d'un polygone
import gen_geo as GG         # seulement mini_vertex (géométrie en fractions exactes)

MEMSIZE = 1 << 22
MASK22 = MEMSIZE - 1
META = 24
BG = 0x18C3
OUT = os.path.join(ROOT, 'build', 'verif')
BASE_PAIRE_SEULEMENT = False
erreurs = []
ecarts = []
info_modele = {'ok': None}


def faute(msg):
    erreurs.append(msg)
    print('  ERREUR DU GENERATEUR :', msg)


# ----------------------------------------------------------------------------------------------------------------------
#  Écriture des commandes (§10.2, §10.3, §15.2)
# ----------------------------------------------------------------------------------------------------------------------
H = T.H
set_target = T.set_target
set_state = T.set_state
fill_rect = T.fill_rect
clear = T.clear
C = T.C
u16 = lambda v: v & 0xFFFF


def tri_2d(a, b, c):
    return T.tri_mots(a, b, c)


def tri_tex(a, b, c):
    """a, b, c = (x, y, z, couleur, u, v), x et y en S12.4 : 1 + 18 mots."""
    w = [H(0x16)]
    for (x, y, z, col, u, v) in (a, b, c):
        w += [u16(x), u16(y), u16(z), u16(col), u16(u), u16(v)]
    return w


def load_tex(wl, hl, base, p_haut=0, bh_haut=0):
    """p[1:0] = wl, p[3:2] = hl, p[7:4] = p_haut (ignoré) ; base_h = base[21:16] + bh_haut << 6 (bits 15:6 ignorés)."""
    return [H(0x15, (wl & 3) | ((hl & 3) << 2) | ((p_haut & 15) << 4)), ((base >> 16) & 0x3F) | ((bh_haut & 0x3FF) << 6), base & 0xFFFF]


def line(x0, y0, x1, y1, c):
    return [H(4), u16(x0), u16(y0), u16(x1), u16(y1), u16(c)]


def entete(cb, W, Ht, etat, bg=BG, zb=None, zinit=0):
    """SET_TARGET couleur (+ Z), SET_STATE, CLEAR : couleur bg (et Z zinit si zb)."""
    m = set_target(0, cb, W, Ht)
    if zb is not None:
        m += set_target(1, zb, W, Ht)
    m += set_state(etat)
    m += clear(3 if zb is not None else 1, bg, zinit)
    return m


def quad_tex(x0, y0, x1, y1, uv, z=1000, cols=0xFFFF, diag=0):
    """Deux TRI_TEX pour le rectangle (x0, y0)-(x1, y1) (S12.4). uv = ((uTL, vTL), (uTR, vTR), (uBL, vBL), (uBR, vBR)) ;
    z et cols : un nombre ou 4 valeurs (TL, TR, BL, BR). diag 0 : (TL, TR, BL) puis (TR, BR, BL) ; 1 : (TL, TR, BR) puis (TL, BR, BL)."""
    zz = z if isinstance(z, (tuple, list)) else (z,) * 4
    cc = cols if isinstance(cols, (tuple, list)) else (cols,) * 4
    pts = [(x0, y0), (x1, y0), (x0, y1), (x1, y1)]
    V = [(pts[i][0], pts[i][1], zz[i], cc[i], uv[i][0], uv[i][1]) for i in range(4)]
    TL, TR, BL, BR = V
    if diag == 0:
        return tri_tex(TL, TR, BL) + tri_tex(TR, BR, BL)
    return tri_tex(TL, TR, BR) + tri_tex(TL, BR, BL)


def quad_2d(x0, y0, x1, y1, z=1000, cols=0xFFFF, diag=0):
    zz = z if isinstance(z, (tuple, list)) else (z,) * 4
    cc = cols if isinstance(cols, (tuple, list)) else (cols,) * 4
    pts = [(x0, y0), (x1, y0), (x0, y1), (x1, y1)]
    TL, TR, BL, BR = [(pts[i][0], pts[i][1], zz[i], cc[i]) for i in range(4)]
    if diag == 0:
        return tri_2d(TL, TR, BL) + tri_2d(TR, BR, BL)
    return tri_2d(TL, TR, BR) + tri_2d(TL, BR, BL)


def c565(r, g, b):
    """Couleur RGB565 de composantes 8 bits (troncature)."""
    return ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)


# ----------------------------------------------------------------------------------------------------------------------
#  Calcul de référence indépendant : Mini
# ----------------------------------------------------------------------------------------------------------------------
BAYER = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]
LEN = {0x00: 1, 0x01: 5, 0x02: 3, 0x03: 6, 0x04: 6, 0x06: 2, 0x08: 1, 0x09: 2, 0x10: 13, 0x11: 13, 0x12: 6, 0x13: 5, 0x14: 2,
       0x15: 3, 0x16: 19}


def _w48(v):
    return ((v + (1 << 47)) & ((1 << 48) - 1)) - (1 << 47)


def _s16(v):
    v &= 0xFFFF
    return v - 65536 if v & 0x8000 else v


def expand8(c):
    r, g, b = (c >> 11) & 31, (c >> 5) & 63, c & 31
    return (r << 3) | (r >> 2), (g << 2) | (g >> 4), (b << 3) | (b >> 2)


def quant(r, g, b, dither, px, py):
    if dither:
        d = BAYER[py & 3][px & 3]
        return min(31, (r + (d >> 1)) >> 3), min(63, (g + (d >> 2)) >> 2), min(31, (b + (d >> 1)) >> 3)
    return r >> 3, g >> 2, b >> 3


class Mini:
    """Référence du vérificateur : SET_TARGET (p[1:0] 0 couleur, 1 Z), CLEAR, FILL_RECT, LINE, SET_STATE, NOP, TRI_2D, LOAD_TEX, TRI_TEX,
    géométrie (traduite en TRI_2D) ; tout autre code est « inconnu » (GFX_CERR + 1, l'en-tête seul est sauté). Pas de BLIT, SWAP, WAIT_VBL."""

    def __init__(self, mem):
        self.mem = mem
        self.cb = (0, 0, 0)
        self.zb = 0
        self.etat = 3
        self.rej = 0
        self.pix = 0
        self.cerr = 0
        self.tex = np.zeros(4096, dtype=np.uint16)
        self.tw, self.th = 8, 8
        self.nloads = 0
        self.ntri = 0              # triangles effectivement dessinés (au moins un pixel écrit)
        # géométrie
        self.m, self.t = list(GG.IDENT), [0, 0, 0]
        self.cx = self.cy = 0
        self.f, self.K, self.near = 256, 256, 1
        self.cache = {}

    def execute(self, w):
        i = 0
        while i < len(w):
            code, p = w[i] >> 8, w[i] & 255
            n = LEN.get(code)
            if n is None:
                self.cerr += 1
                i += 1
                continue
            a = w[i + 1:i + n]
            assert len(a) == n - 1, 'liste incomplète'
            self.cmd(code, p, a)
            i += n

    def cmd(self, code, p, a):
        if code == 1:
            base = (((a[0] & 0x3F) << 16) | a[1]) & ~1
            if p & 3 == 0:
                self.cb = (base, a[2], a[3])
            elif p & 3 == 1:
                self.zb = base
        elif code == 2:
            base, W, Ht = self.cb
            n = min(W * Ht, MEMSIZE)
            if p & 1:
                for k in range(n):
                    self.mem[(base + k) & MASK22] = a[0]
                self.pix += n
            if p & 2:
                for k in range(n):
                    self.mem[(self.zb + k) & MASK22] = a[1]
                self.pix += n
        elif code == 3:
            base, W, Ht = self.cb
            x, y, ww, hh = (_s16(v) for v in a[:4])
            if ww > 0 and hh > 0:
                for yy in range(max(y, 0), min(y + hh, Ht)):
                    for xx in range(max(x, 0), min(x + ww, W)):
                        self.mem[(base + yy * W + xx) & MASK22] = a[4]
                        self.pix += 1
        elif code == 4:
            self.line(*(_s16(v) for v in a[:4]), a[4])
        elif code == 9:
            self.etat = a[0]
        elif code == 0x10:
            self.tri(a, False)
        elif code == 0x16:
            self.tri(a, True)
        elif code == 0x15:
            wl, hl = p & 3, (p >> 2) & 3
            self.tw, self.th = 8 << wl, 8 << hl
            base = ((a[0] & 0x3F) << 16) | a[1]
            for k in range(self.tw * self.th):
                self.tex[k] = self.mem[(base + k) & MASK22]
            self.nloads += 1
        elif code == 0x11:
            self.m = [_s16(v) for v in a[:9]]
            self.t = [_s16(v) for v in a[9:12]]
        elif code == 0x12:
            self.cx, self.cy = _s16(a[0]), _s16(a[1])
            self.f, self.K, self.near = a[2] & 0x3FF, a[3], a[4] & 0x7FFF
        elif code == 0x13:
            fl, xs, ys, zs = GG.mini_vertex(self.m, self.t, self.cx, self.cy, self.f, self.K, self.near,
                                            _s16(a[0]), _s16(a[1]), _s16(a[2]))
            self.cache[p] = (fl, xs, ys, zs, a[3])
        elif code == 0x14:
            ent = [self.cache.get(p), self.cache.get(a[0] >> 8), self.cache.get(a[0] & 0xFF)]
            if any(e is None or e[0] != 'ok' for e in ent):
                self.rej += 1
            else:
                self.tri([u16(v) for e in ent for v in (e[1], e[2], e[3], e[4])], False)

    def line(self, x0, y0, x1, y1, c):
        base, W, Ht = self.cb
        dx, sx = abs(x1 - x0), (1 if x0 < x1 else -1)
        dy, sy = -abs(y1 - y0), (1 if y0 < y1 else -1)
        err = dx + dy
        while True:
            if 0 <= x0 < W and 0 <= y0 < Ht:
                self.mem[(base + y0 * W + x0) & MASK22] = c
                self.pix += 1
            if x0 == x1 and y0 == y1:
                break
            e2 = 2 * err
            if e2 >= dy:
                err += dy
                x0 += sx
            if e2 <= dx:
                err += dx
                y0 += sy

    def tri(self, a, textured):
        k = 6 if textured else 4
        v = [(_s16(a[k * i]), _s16(a[k * i + 1]), a[k * i + 2], a[k * i + 3]) + ((a[k * i + 4], a[k * i + 5]) if textured else (0, 0))
             for i in range(3)]
        base, W, Ht = self.cb
        (x0, y0), (x1, y1), (x2, y2) = [(p[0], p[1]) for p in v]
        D = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)
        if D == 0 or (D < 0 and self.etat & 8):
            self.rej += 1
            return
        if D < 0:
            v = [v[0], v[2], v[1]]                     # emporte x, y, z, couleur, u ET v
            D = -D
        X = [p[0] for p in v]
        Y = [p[1] for p in v]
        arete = []
        for i in range(3):
            j, k2 = (i + 1) % 3, (i + 2) % 3
            A, B = Y[j] - Y[k2], X[k2] - X[j]
            arete.append((X[j], Y[j], A, B, A > 0 or (A == 0 and B > 0)))
        pxmin, pxmax = max(0, (min(X) - 8 + 15) >> 4), min(W - 1, (max(X) - 8) >> 4)
        pymin, pymax = max(0, (min(Y) - 8 + 15) >> 4), min(Ht - 1, (max(Y) - 8) >> 4)
        if pxmin > pxmax or pymin > pymax:
            return
        A1, A2 = arete[1][2], arete[2][2]
        B1, B2 = arete[1][3], arete[2][3]
        gouraud = bool(self.etat & 4)
        dither = bool(self.etat & 16)

        def attr(u):
            gx = _w48(16 * 65536 * ((u[1] - u[0]) * A1 + (u[2] - u[0]) * A2) // D)
            gy = _w48(16 * 65536 * ((u[1] - u[0]) * B1 + (u[2] - u[0]) * B2) // D)
            o = _w48(u[0] * 65536 + ((gx * (16 * pxmin + 8 - X[0]) + gy * (16 * pymin + 8 - Y[0])) >> 4))
            return o, gx, gy

        def val(at, px, py, hi):
            return min(max(_w48(at[0] + (px - pxmin) * at[1] + (py - pymin) * at[2]) >> 16, 0), hi)
        az = attr([p[2] for p in v])
        if textured:
            au = attr([p[4] for p in v])
            av = attr([p[5] for p in v])
        c8 = [expand8(p[3]) for p in v]
        if gouraud:
            ac = [attr([c8[0][m], c8[1][m], c8[2][m]]) for m in range(3)]
        dessine = False
        for py in range(pymin, pymax + 1):
            for px in range(pxmin, pxmax + 1):
                sx, sy = 16 * px + 8, 16 * py + 8
                dedans = True
                for (xj, yj, A, B, tl) in arete:
                    e = A * (sx - xj) + B * (sy - yj)
                    if e < 0 or (e == 0 and not tl):
                        dedans = False
                        break
                if not dedans:
                    continue
                zp = val(az, px, py, 65535)
                za = (self.zb + py * W + px) & MASK22
                if self.etat & 1 and not zp > int(self.mem[za]):
                    continue
                if textured:
                    tu = (val(au, px, py, 65535) >> 8) & (self.tw - 1)
                    tv = (val(av, px, py, 65535) >> 8) & (self.th - 1)
                    tr8, tg8, tb8 = expand8(int(self.tex[tv * self.tw + tu]))
                    if gouraud:
                        cr, cg, cb_ = (val(at, px, py, 255) for at in ac)
                    else:
                        cr, cg, cb_ = c8[0]
                    r = (tr8 * (cr + 1)) >> 8
                    g = (tg8 * (cg + 1)) >> 8
                    b = (tb8 * (cb_ + 1)) >> 8
                    r5, g6, b5 = quant(r, g, b, dither, px, py)
                    col = (r5 << 11) | (g6 << 5) | b5
                elif gouraud:
                    r, g, b = (val(at, px, py, 255) for at in ac)
                    r5, g6, b5 = quant(r, g, b, dither, px, py)
                    col = (r5 << 11) | (g6 << 5) | b5
                else:
                    col = v[0][3]
                self.mem[(base + py * W + px) & MASK22] = col
                self.pix += 1
                dessine = True
                if self.etat & 2:
                    self.mem[za] = zp
                    self.pix += 1
        if dessine:
            self.ntri += 1


# ----------------------------------------------------------------------------------------------------------------------
#  Un cas
# ----------------------------------------------------------------------------------------------------------------------
class Cas:
    def __init__(self, nom, mots, zones, graine=1, neq=0, bg=0, W=0, masque=None, split=0, rej_split=0,
                 rej=None, pix=None, cerr=None, dessine=None, notes='', ini=None):
        self.nom, self.mots, self.zones, self.graine = nom, list(mots), zones, graine
        self.neq, self.bg, self.W, self.masque = neq, bg, W, masque
        self.split, self.rej_split = split, rej_split
        self.rej_voulu, self.pix_voulu, self.cerr_voulu, self.dessine_voulu = rej, pix, cerr, dessine
        self.notes = notes
        self.ini_fn = ini or {}
        self.exp = None


def executer(cas, mini=True, modele=True):
    """Attendu = Mini (le rapport) ; comparaison avec gfx_model.Moteur(tex=True) si le modèle sait la texture."""
    mem = np.zeros(MEMSIZE, dtype=np.uint16)
    ini = []
    zs = sorted((b, n) for b, n in cas.zones)
    for (b0, n0), (b1, n1) in zip(zs, zs[1:]):
        if b0 + n0 > b1:
            faute(f'{cas.nom} : zones qui se recouvrent {b0:#x}+{n0} et {b1:#x}')
    for i, (b, n) in enumerate(cas.zones):
        if b + n > MEMSIZE:
            faute(f'{cas.nom} : zone hors de la SDRAM {b:#x}+{n}')
        if i in cas.ini_fn:
            z = np.asarray(cas.ini_fn[i], dtype=np.uint16)
            assert len(z) == n
        else:
            z = np.random.RandomState(cas.graine * 131 + i).randint(0, 65536, n).astype(np.uint16)
        ini.append(z)
        mem[b:b + n] = z
    mem0 = mem.copy()
    cas.ini = ini
    if mini:
        m1 = mem0.copy()
        mi = Mini(m1)
        mi.execute(cas.mots)
        cas.rej, cas.cerr, cas.pix_mots, cas.ntri = mi.rej, mi.cerr, mi.pix, mi.ntri
        cas.exp = [m1[b:b + n].copy() for b, n in cas.zones]
        # garde-fou : rien n'est lu ni écrit hors des zones du cas (une 2e exécution avec un autre « fond » doit donner la même chose)
        m1b = np.full(MEMSIZE, 0x5AC3, dtype=np.uint16)
        for (b, n), z in zip(cas.zones, ini):
            m1b[b:b + n] = z
        mib = Mini(m1b)
        mib.execute(cas.mots)
        mask = np.ones(MEMSIZE, dtype=bool)
        for (b, n) in cas.zones:
            mask[b:b + n] = False
        if (m1[mask] != 0).any():
            faute(f'{cas.nom} : le cas écrit hors de ses zones (adresse {int(np.flatnonzero(mask & (m1 != 0))[0]):#x})')
        for (b, n), x in zip(cas.zones, cas.exp):
            if (m1b[b:b + n] != x).any():
                faute(f'{cas.nom} : le résultat dépend de la mémoire hors des zones du cas (lecture hors zone : plan Z non défini ? texture ?)')
                break
    if modele:
        m2 = mem0.copy()
        try:
            e = G.Moteur(m2, tri_2d=True, geo=True, tex=True)
        except TypeError:
            e = None
        if e is None:
            if info_modele['ok'] is None:
                print('  modèle sans texture (Moteur(..., tex=True) absent) : comparaison sautée')
            info_modele['ok'] = False
            if not mini:
                faute(f'{cas.nom} : ni Mini ni le modèle ne peuvent calculer ce cas')
        else:
            info_modele['ok'] = True
            e.execute(cas.mots)
            if mini:
                if e.compteurs['rej'] != cas.rej:
                    ecarts.append(f'{cas.nom} : GFX_REJ du modèle {e.compteurs["rej"]}, de Mini {cas.rej}')
                if e.compteurs['cerr'] != cas.cerr:
                    ecarts.append(f'{cas.nom} : GFX_CERR du modèle {e.compteurs["cerr"]}, de Mini {cas.cerr}')
                if e.compteurs['pix'] != cas.pix_mots:
                    ecarts.append(f'{cas.nom} : mots écrits du modèle {e.compteurs["pix"]}, de Mini {cas.pix_mots}')
                for (b, n), x in zip(cas.zones, cas.exp):
                    d = np.flatnonzero(m2[b:b + n] != x)
                    if d.size:
                        W = cas.W or 1
                        ecarts.append(f'{cas.nom} : zone {b:#x} : {d.size} mots différents entre Mini et le modèle, le premier à +{d[0]} '
                                      f'(pixel ({d[0] % W}, {d[0] // W})) : Mini {int(x[d[0]]):#06x}, modèle {int(m2[b + d[0]]):#06x}')
            else:
                cas.rej, cas.cerr, cas.pix_mots, cas.ntri = e.compteurs['rej'], e.compteurs['cerr'], e.compteurs['pix'], 0
                cas.exp = [m2[b:b + n].copy() for b, n in cas.zones]
    elif not mini:
        faute(f'{cas.nom} : aucun calcul')
    cas.pix = (cas.pix_mots >> 8) & 0xFFFF
    if cas.rej_voulu is not None and cas.rej != cas.rej_voulu:
        faute(f'{cas.nom} : {cas.rej} rejets, {cas.rej_voulu} voulus')
    if cas.pix_voulu is not None and cas.pix_mots != cas.pix_voulu:
        faute(f'{cas.nom} : {cas.pix_mots} mots écrits, {cas.pix_voulu} voulus')
    if cas.cerr_voulu is not None and cas.cerr != cas.cerr_voulu:
        faute(f'{cas.nom} : {cas.cerr} commandes inconnues, {cas.cerr_voulu} voulues')
    if cas.dessine_voulu is not None and mini and ((cas.ntri > 0) != cas.dessine_voulu):
        faute(f'{cas.nom} : {"aucun triangle dessiné" if cas.ntri == 0 else "des triangles dessinés"} (voulu : {"oui" if cas.dessine_voulu else "non"})')
    if cas.split:
        m3 = Mini(np.zeros(MEMSIZE, dtype=np.uint16))
        m3.execute(cas.mots[:cas.split])
        if m3.rej != cas.rej_split:
            faute(f'{cas.nom} : GFX_REJ à la coupure {m3.rej}, {cas.rej_split} voulus')
    return cas


def sensible(cas, *zone_idx):
    """Assertion : la zone `idx` attendue n'est pas restée comme au départ (le cas dessine vraiment)."""
    for j in zone_idx:
        if (cas.exp[j] == cas.ini[j]).all():
            faute(f'{cas.nom} : zone {j} inchangée : le cas ne dessine rien')


def ecrire(ens, cas_liste, out):
    os.makedirs(out, exist_ok=True)
    meta = [len(cas_liste)]
    txt = []
    for k, c in enumerate(cas_liste):
        with open(os.path.join(out, f'gtex_{ens}_{k}.cmd.hex'), 'w') as f:
            f.write(''.join(f'{w:04x}\n' for w in c.mots))
        with open(os.path.join(out, f'gtex_{ens}_{k}.ini.hex'), 'w') as f:
            for z in c.ini:
                f.write(''.join(f'{int(v):04x}\n' for v in z))
        with open(os.path.join(out, f'gtex_{ens}_{k}.exp.hex'), 'w') as f:
            for z in c.exp:
                f.write(''.join(f'{int(v):04x}\n' for v in z))
        if c.masque is not None:
            with open(os.path.join(out, f'gtex_{ens}_{k}.msk.hex'), 'w') as f:
                f.write(''.join(f'{int(v)}\n' for v in c.masque))
        rec = [0] * META
        rec[0], rec[1] = len(c.mots), len(c.zones)
        for j, (b, n) in enumerate(c.zones):
            rec[2 + 2 * j], rec[3 + 2 * j] = b, n
        rec[14], rec[15], rec[16], rec[17], rec[18] = c.rej - c.rej_split, c.pix, c.neq, c.bg, c.W
        rec[19], rec[20], rec[21], rec[22] = c.split, c.rej_split, 1 if c.masque is not None else 0, c.cerr
        meta += rec
        txt.append(f'{k:3d} {c.nom} : {len(c.mots)} mots, {c.ntri} dessinés, {c.rej} rejetés, {c.cerr} inconnues, '
                   f'{c.pix_mots} mots écrits (GFX_PIX {c.pix})  {c.notes}')
    with open(os.path.join(out, f'gtex_{ens}_meta.hex'), 'w') as f:
        f.write(''.join(f'{v:08x}\n' for v in meta))
    with open(os.path.join(out, f'gtex_{ens}_cases.txt'), 'w') as f:
        f.write('\n'.join(txt) + '\n')
    return txt


# ----------------------------------------------------------------------------------------------------------------------
#  Générateurs aléatoires de triangles (indépendants de gfx_model)
# ----------------------------------------------------------------------------------------------------------------------
def rnd_xy(rng, W, Ht, extreme=0.03, cx=None, cy=None, s=None):
    if rng.random() < extreme:
        return rng.choice([-32768, 32767, -20000, 20000, -3000]), rng.choice([-32768, 32767, -20000, 20000, 3000])
    if cx is None:
        cx, cy = rng.randrange(-16, W + 16), rng.randrange(-16, Ht + 16)
        s = rng.choice([3, 6, 12, 25, 40, 70])
    return 16 * cx + rng.randrange(-16 * s, 16 * s + 1), 16 * cy + rng.randrange(-16 * s, 16 * s + 1)


def rnd_tri2d(rng, W, Ht, extreme=0.03):
    cx, cy, s = rng.randrange(-16, W + 16), rng.randrange(-16, Ht + 16), rng.choice([3, 6, 12, 25, 40, 70])
    if rng.random() < 0.08:                       # alignés ou confondus : D = 0
        p = rnd_xy(rng, W, Ht, 0, cx, cy, s)
        q = (p[0] + 16 * rng.randrange(-5, 6), p[1] + 16 * rng.randrange(-5, 6))
        r = rng.choice([p, q, (2 * q[0] - p[0], 2 * q[1] - p[1])])
        pts = [p, q, r]
    else:
        pts = [rnd_xy(rng, W, Ht, extreme, cx, cy, s) for _ in range(3)]
    z0 = rng.randrange(0, 65536) if rng.random() < 0.4 else rng.randrange(1000, 60000)
    out = []
    for (x, y) in pts:
        z = min(65535, max(0, z0 + rng.randrange(-3000, 3001))) if rng.random() < 0.8 else rng.randrange(65536)
        col = rng.choice([0xFFFF, 0x0000, 0xF800, 0x07E0, 0x001F]) if rng.random() < 0.3 else rng.randrange(65536)
        out.append((x, y, z, col))
    return out


def rnd_uv(rng, tw, th):
    """(u, v) d'un sommet : plutôt dans quelques répétitions de la texture, parfois aux extrêmes."""
    r = rng.random()
    if r < 0.12:
        return rng.choice([0, 65535, 255, 256, 32768]), rng.choice([0, 65535, 255, 256, 32768])
    if r < 0.30:
        return rng.randrange(65536), rng.randrange(65536)
    return rng.randrange(0, min(65536, tw * 256 * rng.choice([1, 1, 2, 4]) + 1)), rng.randrange(0, min(65536, th * 256 * rng.choice([1, 1, 2, 4]) + 1))


def rnd_tritex(rng, W, Ht, tw, th, extreme=0.03):
    t = rnd_tri2d(rng, W, Ht, extreme)
    if rng.random() < 0.3:                        # deux sommets de même (u, v) ou u, v alignés sur les coordonnées
        uv = [rnd_uv(rng, tw, th)] * 3
    else:
        uv = [rnd_uv(rng, tw, th) for _ in range(3)]
    if rng.random() < 0.35:                       # mappage 1:1 (un texel par pixel) autour du centre
        x0, y0 = t[0][0], t[0][1]
        uv = [(u16(((p[0] - x0) * 16) + 256 * 5), u16(((p[1] - y0) * 16) + 256 * 3)) for p in t]
    if rng.random() < 0.5:                        # couleur : 0xFFFF aux sommets (texel exact en plat)
        t = [(p[0], p[1], p[2], 0xFFFF) for p in t]
    return [p + (uv[i][0], uv[i][1]) for i, p in enumerate(t)]


ETATS = [0x00, 0x03, 0x07, 0x0B, 0x0F, 0x10, 0x13, 0x17, 0x1B, 0x1F, 0x14, 0x11, 0x12, 0x15, 0x04, 0x01, 0x02]


def liste_aleatoire(rng, W, Ht, cb, zb, tz, tzn, ncmd, avec_geo=True, avec_tex=True, avec_2d=True, inconnus=True, etats=None,
                    tex_dans_cible=True):
    """Liste aléatoire (cible W x Ht en cb, plan Z zb, zone de textures [tz, tz + tzn) ). Charge toujours une texture avant le 1er TRI_TEX."""
    etats = etats or ETATS
    mots = entete(cb, W, Ht, rng.choice(etats), rng.randrange(65536), zb, rng.choice([0, 0, 0x1000]))
    tw = th = 8
    ncolor = W * Ht

    def charge():
        nonlocal tw, th
        wl, hl = rng.randrange(4), rng.randrange(4)
        if tex_dans_cible and rng.random() < 0.12:
            base = cb + rng.randrange(0, max(1, ncolor // 2))
            while (8 << wl) * (8 << hl) > cb + ncolor - base and (wl or hl):
                wl, hl = max(0, wl - 1), max(0, hl - 1)
            if (8 << wl) * (8 << hl) > cb + ncolor - base:
                base = tz
        else:
            base = tz + rng.randrange(0, tzn - 4096 + 1)
        if BASE_PAIRE_SEULEMENT:
            base &= ~1
        tw, th = 8 << wl, 8 << hl
        return load_tex(wl, hl, base, rng.randrange(16) if rng.random() < 0.3 else 0, rng.randrange(1024) if rng.random() < 0.2 else 0)
    if avec_tex:
        mots += charge()
    if avec_geo:
        mots += GG.SET_VIEW(16 * (W // 2) + rng.randrange(-40, 41), 16 * (Ht // 2) + rng.randrange(-40, 41),
                            rng.choice([128, 200, 256, 256, 400, 700, 1023]), rng.choice([0, 100, 200, 300, 500, 5000, 65535]),
                            rng.choice([0, 1, 10, 50, 200]))
        mots += GG.SET_MATRIX(GG.rot(rng.uniform(-60, 60), rng.uniform(-60, 60), rng.uniform(-60, 60)),
                              (rng.randrange(-40, 41), rng.randrange(-40, 41), rng.randrange(150, 450)))
    written = []
    for _ in range(ncmd):
        r = rng.random()
        if avec_tex and r < 0.20:
            mots += tri_tex(*rnd_tritex(rng, W, Ht, tw, th))
        elif avec_tex and r < 0.27:
            mots += charge()
        elif avec_2d and r < 0.39:
            mots += tri_2d(*rnd_tri2d(rng, W, Ht))
        elif r < 0.47:
            mots += set_state(rng.choice(etats))
        elif avec_2d and r < 0.51:
            mots += fill_rect(rng.randrange(-5, W), rng.randrange(-5, Ht), rng.randrange(-2, 20), rng.randrange(-2, 20), rng.randrange(65536))
        elif avec_2d and r < 0.54:
            mots += line(rng.randrange(-8, W + 8), rng.randrange(-8, Ht + 8), rng.randrange(-8, W + 8), rng.randrange(-8, Ht + 8), rng.randrange(65536))
        elif avec_2d and r < 0.555:
            mots += clear(rng.choice([1, 2, 3]), rng.randrange(65536), rng.choice([0, rng.randrange(65536)]))
        elif avec_geo and r < 0.72:
            n = rng.choice([rng.randrange(0, 12)] * 4 + [rng.randrange(0, 256), 255, 0])
            x, y, zz = GG.rand_vertex_xyz(rng)
            mots += GG.VERTEX(n, x, y, zz, rng.randrange(65536))
            written.append(n)
        elif avec_geo and r < 0.87:
            def pick():
                return rng.choice(written) if written and rng.random() < 0.88 else rng.randrange(256)
            mots += GG.TRI(pick(), pick(), pick())
        elif avec_geo and r < 0.89:
            mots += GG.SET_MATRIX(GG.rot(rng.uniform(-90, 90), rng.uniform(-90, 90), rng.uniform(-90, 90), rng.choice([1.0, 1.0, 0.7, 1.4])),
                                  (rng.randrange(-60, 61), rng.randrange(-60, 61), rng.choice([rng.randrange(100, 500), rng.randrange(-100, 100)])))
        elif avec_geo and r < 0.91:
            mots += GG.SET_VIEW(16 * (W // 2) + rng.randrange(-300, 301), 16 * (Ht // 2) + rng.randrange(-300, 301),
                                rng.choice([0, 1, 100, 256, 500, 1023]), rng.choice([0, 1, 100, 256, 800, 65535]), rng.choice([0, 1, 2, 100, 1000]))
        elif inconnus and r < 0.935:
            mots += [H(rng.choice([0x0A, 0x0F, 0x17, 0x18, 0x20, 0x7F, 0xFF]), rng.randrange(256))]
        elif r < 0.95:
            mots += [H(0, rng.randrange(256))]
        elif avec_tex:
            mots += tri_tex(*rnd_tritex(rng, W, Ht, tw, th))
        else:
            mots += tri_2d(*rnd_tri2d(rng, W, Ht))
    return mots


# ----------------------------------------------------------------------------------------------------------------------
#  Ensemble « bay » : tramage de Bayer seul (§15.1)
# ----------------------------------------------------------------------------------------------------------------------
def ensemble_bay(echelle):
    cas = []
    W, Ht = 64, 48
    cb = 0x012468

    def ajoute(nom, mots, zones, **kw):
        c = Cas(nom, mots, zones, graine=900 + len(cas), W=kw.pop('W', W), **kw)
        executer(c)
        cas.append(c)
        return c

    def rampe(y0, y1, ca, cb_, etat_mots):
        """rectangle plein [0, 64] x [y0, y1] en Gouraud : couleurs ca (gauche) et cb_ (droite), 8 bits (r, g, b)."""
        pa, pb = c565(*ca), c565(*cb_)
        return etat_mots + quad_2d(0, 16 * y0, 16 * 64, 16 * y1, 1000, (pa, pb, pa, pb))
    # 1 : rampes de gris, rouge, vert, bleu : sans puis avec tramage (rangées de 6 lignes)
    mots = entete(cb, W, Ht, 0x04, BG)
    for k, (ca, cb2) in enumerate((((0, 0, 0), (255, 255, 255)), ((255, 0, 0), (0, 0, 0)), ((0, 255, 0), (0, 0, 0)), ((0, 0, 255), (255, 255, 255)))):
        mots += rampe(12 * k, 12 * k + 6, ca, cb2, set_state(0x04))          # sans tramage
        mots += rampe(12 * k + 6, 12 * k + 12, ca, cb2, set_state(0x14))     # avec
    c = ajoute('rampes de gris, rouge, vert, bleu : sans (état 4) puis avec tramage (état 0x14), 8 rangées de 6 lignes', mots, [(cb, W * Ht)],
               dessine=True, rej=0)
    sensible(c, 0)
    # 2 : saturation : fins de rampe à 255, 0xFFFF uniforme (R8 = 255), rampes qui touchent 0
    mots = entete(cb, W, Ht, 0x14, BG)
    mots += rampe(0, 6, (200, 200, 200), (255, 255, 255), [])
    mots += rampe(6, 12, (255, 255, 255), (255, 255, 255), [])
    mots += rampe(12, 18, (0, 0, 0), (60, 60, 60), [])
    mots += rampe(18, 24, (250, 250, 250), (255, 240, 255), [])
    mots += rampe(24, 30, (255, 128, 0), (255, 128, 255), [])
    mots += rampe(30, 36, (0, 255, 128), (255, 255, 128), [])
    mots += rampe(36, 42, (252, 252, 252), (254, 254, 254), [])
    mots += rampe(42, 48, (0, 0, 0), (0, 0, 0), [])
    c = ajoute('saturation du tramage : couleurs proches de 255 (min 31 / 63), 0xFFFF uniforme, noir', mots, [(cb, W * Ht)], dessine=True, rej=0)
    sensible(c, 0)
    # 3 : matrice de Bayer complète : 32 teintes uniformes R = B = i, V = 63 - 2 i, deux grilles empilées (sans, avec tramage)
    W3, H3 = 64, 64
    mots = set_target(0, cb + 0x4000, W3, H3) + set_state(0x04) + clear(1, BG, 0)
    for g, etat in enumerate((0x04, 0x14)):
        mots += set_state(etat)
        for i in range(32):
            col = c565(0, 0, 0) | (i << 11) | ((63 - 2 * i) << 5) | i
            x0, y0 = 8 * (i % 8), 32 * g + 8 * (i // 8)
            mots += quad_2d(16 * x0, 16 * y0, 16 * (x0 + 8), 16 * (y0 + 8), 1000, col, diag=i & 1)
    c = ajoute('matrice de Bayer : 32 teintes uniformes (R5 = B5 = i, V6 = 63 - 2 i) en carrés de 8x8, sans puis avec tramage', mots,
               [(cb + 0x4000, W3 * H3)], W=W3, dessine=True, rej=0)
    sensible(c, 0)
    # 4 : 64 teintes de vert (V6 = 0..63, R5 = V6 >> 1, B5 = 31 - R5), grilles de 8 x 8 carrés de 8 x 8, sans puis avec
    W4, H4 = 64, 128
    mots = set_target(0, cb + 0x8000, W4, H4) + set_state(0x04) + clear(1, BG, 0)
    for g, etat in enumerate((0x04, 0x14)):
        mots += set_state(etat)
        for i in range(64):
            col = ((i >> 1) << 11) | (i << 5) | (31 - (i >> 1))
            x0, y0 = 8 * (i % 8), 64 * g + 8 * (i // 8)
            mots += quad_2d(16 * x0, 16 * y0, 16 * (x0 + 8), 16 * (y0 + 8), 1000, col, diag=(i >> 3) & 1)
    c = ajoute('matrice de Bayer : 64 teintes de vert uniformes (V6 = 0..63) en carrés de 8x8, sans puis avec tramage', mots,
               [(cb + 0x8000, W4 * H4)], W=W4, dessine=True, rej=0)
    sensible(c, 0)
    # 5 : plat non texturé : couleur inchangée avec le bit 4 (états 0x10, 0x18 sans Gouraud), puis Gouraud tramé, puis plat
    rng = random.Random(55)
    mots = entete(cb, W, Ht, 0x10, BG)
    for k, etat in enumerate((0x10, 0x18, 0x10, 0x18, 0x10, 0x18)):
        col = rng.randrange(65536)
        y0 = 8 * k
        mots += set_state(etat) + quad_2d(0, 16 * y0, 16 * 32, 16 * (y0 + 8), 1000, col, diag=k & 1)
    for k, etat in enumerate((0x14, 0x00)):                                   # moitié droite : Gouraud tramé puis plat sur la même couleur
        col = c565(100, 100, 100)
        mots += set_state(etat) + quad_2d(16 * 32, 16 * (24 * k), 16 * 64, 16 * (24 * k + 24), 1000, (col, col, col, col))
    c = ajoute('plat non texturé avec le bit 4 : c0 tel quel (6 couleurs aléatoires) ; Gouraud uniforme tramé (moitié droite haute) ; bit 4 sans Gouraud', mots,
               [(cb, W * Ht)], dessine=True, rej=0)
    sensible(c, 0)
    # 5b : le bit 4 reste jusqu'à un nouveau SET_STATE : Gouraud avec 0x14 (4 + 16), puis 0x04, puis 0x14 ; commandes 2D entre deux
    mots = entete(cb, W, Ht, 0x14, BG)
    cg = (c565(250, 10, 3), c565(7, 250, 10), c565(11, 9, 250), c565(120, 130, 140))
    mots += tri_2d((16 * 2, 16 * 2, 1000, cg[0]), (16 * 30, 16 * 3, 1000, cg[1]), (16 * 5, 16 * 22, 1000, cg[2]))
    mots += fill_rect(32, 0, 4, 4, 0x1234) + [H(0, 7)]
    mots += tri_2d((16 * 33, 16 * 2, 1000, cg[0]), (16 * 61, 16 * 3, 1000, cg[1]), (16 * 36, 16 * 22, 1000, cg[2]))
    mots += set_state(0x04)
    mots += tri_2d((16 * 2, 16 * 25, 1000, cg[0]), (16 * 30, 16 * 26, 1000, cg[1]), (16 * 5, 16 * 46, 1000, cg[2]))
    mots += set_state(0x14)
    mots += tri_2d((16 * 33, 16 * 25, 1000, cg[0]), (16 * 61, 16 * 26, 1000, cg[1]), (16 * 36, 16 * 46, 1000, cg[2]))
    c = ajoute('SET_STATE[4] persiste entre les commandes 2D et revient à 0 avec SET_STATE : 0x14, 0x14, 0x04, 0x14', mots, [(cb, W * Ht)], dessine=True, rej=0)
    sensible(c, 0)
    # 6 : coordonnées du pixel dans la CIBLE : base ≡ 2 mod 4, largeur 38, triangles qui débordent à gauche et en haut (boîte découpée)
    W6, H6 = 38, 27
    cb6 = 0x0C0102
    mots = entete(cb6, W6, H6, 0x14, BG)
    mots += tri_2d((-16 * 40 - 5, -16 * 30 - 3, 1000, 0xF800), (16 * 50 + 7, -16 * 9 + 1, 1000, 0x07E0), (-16 * 7 - 9, 16 * 60 + 11, 1000, 0x001F))
    mots += tri_2d((16 * 20 + 3, 16 * 5 + 1, 1000, 0xFFFF), (16 * 70, 16 * 30, 1000, 0x8410), (16 * 15 + 9, 16 * 40, 1000, 0x0000))
    c = ajoute('tramage selon (px, py) de la cible : base ≡ 2 mod 4, largeur 38, triangles très découpés à gauche et en haut', mots,
               [(cb6, W6 * H6)], W=W6, dessine=True, rej=0)
    sensible(c, 0)
    # 7 : tramage et test Z : Gouraud tramé devant et derrière un Gouraud tramé (test et écriture Z)
    zb = cb + 0x080200
    mots = entete(cb, W, Ht, 0x17 | 3, BG, zb, 0)
    mots += quad_2d(0, 0, 16 * 40, 16 * 40, 2000, (c565(255, 0, 0), c565(0, 255, 0), c565(0, 0, 255), c565(255, 255, 0)))
    mots += quad_2d(16 * 20, 16 * 8, 16 * 64, 16 * 48, 1000, (c565(255, 255, 255), c565(0, 0, 0), c565(80, 200, 120), c565(30, 30, 30)))
    mots += quad_2d(16 * 10, 16 * 20, 16 * 50, 16 * 44, 3000, (c565(200, 50, 50), c565(50, 200, 50), c565(50, 50, 200), c565(250, 250, 250)))
    c = ajoute('tramage avec test Z et écriture Z : trois quadrilatères Gouraud, le plus proche gagne', mots, [(cb, W * Ht), (zb, W * Ht)],
               dessine=True, rej=0)
    sensible(c, 0, 1)
    # 8 : bit 4 aux rejets : D = 0 et face arrière avec le bit 4 (GFX_REJ)
    mots = entete(cb, W, Ht, 0x14 | 8, BG)
    mots += tri_2d((16 * 5, 16 * 5, 100, 0xF800), (16 * 5, 16 * 30, 100, 0x07E0), (16 * 40, 16 * 5, 100, 0x001F))        # face arrière rejetée
    mots += tri_2d((16 * 5, 16 * 5, 100, 0xF800), (16 * 20, 16 * 20, 100, 0x07E0), (16 * 40, 16 * 40, 100, 0x001F))     # D = 0
    mots += tri_2d((16 * 5, 16 * 5, 100, 0xF800), (16 * 40, 16 * 5, 100, 0x07E0), (16 * 5, 16 * 30, 100, 0x001F))      # visible
    c = ajoute('tramage et rejets : face arrière, D = 0 ; le triangle visible est tramé', mots, [(cb, W * Ht)], rej=2, dessine=True)
    sensible(c, 0)
    # 9 : listes aléatoires de TRI_2D avec états aléatoires (bit 4 inclus)
    rng = random.Random(909)
    for k in range(max(6, int(8 * echelle))):
        W9, H9 = rng.choice([(64, 48), (40, 30), (33 + 1, 21), (96, 20), (20, 60), (160, 90), (16, 8)])
        cb9 = 0x100000 + 0x10000 * k + 2 * rng.randrange(0, 1000)
        zb9 = cb9 + 0x040200
        mots = entete(cb9, W9, H9, rng.choice(ETATS), rng.randrange(65536), zb9, rng.choice([0, 0x1000]))
        for _ in range(int(rng.randrange(25, 55) * echelle)):
            r = rng.random()
            if r < 0.14:
                mots += set_state(rng.choice(ETATS))
            else:
                mots += tri_2d(*rnd_tri2d(rng, W9, H9, 0.04))
        ajoute(f'liste aléatoire {k} de TRI_2D (états au hasard dont le bit 4) sur {W9}x{H9}', mots, [(cb9, W9 * H9), (zb9, W9 * H9)], W=W9)
    return cas


# ----------------------------------------------------------------------------------------------------------------------
#  Ensemble « tex » : LOAD_TEX et TRI_TEX (§15.2)
# ----------------------------------------------------------------------------------------------------------------------
def un_a_un(wt, ht, etat=0x00, cols=0xFFFF, z=1000, du=0, dv=0):
    """Rectangle [0, wt] x [0, ht] pixels, 1 texel = 1 pixel (au centre des pixels : u = (px + 1/2) * 256 + du)."""
    uv = ((du, dv), (du + 256 * wt, dv), (du, dv + 256 * ht), (du + 256 * wt, dv + 256 * ht))
    return quad_tex(0, 0, 16 * wt, 16 * ht, uv, z, cols)


def ensemble_tex(echelle):
    cas = []
    BGT = BG

    def ajoute(nom, mots, zones, **kw):
        c = Cas(nom, mots, zones, graine=1200 + len(cas), **kw)
        executer(c)
        cas.append(c)
        return c
    # ---- 16 tailles : le texte de la texture est reproduit tel quel (1 texel = 1 pixel) ----
    for hl in range(4):
        for wl in range(4):
            wt, ht = 8 << wl, 8 << hl
            idx = hl * 4 + wl
            tb = 0x0C0000 + 0x246 * idx
            cb = 0x020000 + 0x1000 * idx + 2 * idx
            mots = entete(cb, wt, ht, 0x00, BGT) + load_tex(wl, hl, tb) + un_a_un(wt, ht)
            c = ajoute(f'LOAD_TEX {wt}x{ht} (wl = {wl}, hl = {hl}), base A16 {tb:#x} : 1 texel = 1 pixel, couleur 0xFFFF = texel exact',
                       mots, [(cb, wt * ht), (tb, wt * ht)], W=wt, rej=0, pix=2 * wt * ht, dessine=True)
            if not (c.exp[0] == c.ini[1]).all():
                faute(f'{c.nom} : l\'image attendue n\'est pas la texture (Mini)')
    # ---- LOAD_TEX : bases non alignées, p[7:4] et base_h[15:6] ignorés, tour de 2^22 ----
    for k, (tb, nom) in enumerate(((0x0D0001, 'impaire (≡ 1 mod 4)'), (0x0D1003, 'impaire (≡ 3 mod 4)'), (0x0D2002, 'paire non multiple de 4 (≡ 2 mod 4)'),
                                   (0x0D3006, 'paire ≡ 2 mod 4, 32x16'))):
        wl, hl = (2, 1) if k == 3 else (3, 3)
        wt, ht = 8 << wl, 8 << hl
        cb = 0x030000 + 0x2000 * k
        mots = entete(cb, wt, ht, 0x00, BGT) + load_tex(wl, hl, tb) + un_a_un(wt, ht)
        c = ajoute(f'LOAD_TEX base non alignée : A16 {tb:#x} {nom}, {wt}x{ht}', mots, [(cb, wt * ht), (tb, wt * ht)], W=wt, rej=0, dessine=True,
                   notes='[À VÉRIFIER : bit 0 de la base] ' if tb & 1 else '')
        if not (c.exp[0] == c.ini[1]).all():
            faute(f'{c.nom} : l\'image attendue n\'est pas la texture (Mini)')
    # p[7:4] = 0xF et base_h[15:6] = 0x3FF
    wl, hl = 1, 2
    wt, ht = 16, 32
    tb, cb = 0x0E0400, 0x040000
    mots = entete(cb, wt, ht, 0x00, BGT) + load_tex(wl, hl, tb, p_haut=0xF, bh_haut=0x3FF) + un_a_un(wt, ht)
    c = ajoute('LOAD_TEX : p[7:4] = 0xF et base_h[15:6] = 0x3FF ignorés (16x32)', mots, [(cb, wt * ht), (tb, wt * ht)], W=wt, rej=0, dessine=True)
    if not (c.exp[0] == c.ini[1]).all():
        faute(f'{c.nom} : l\'image attendue n\'est pas la texture (Mini)')
    # tour de 2^22 : 64x64 à 0x3FFFC0 (64 mots en haut, 4032 en bas), 8x8 à 0x3FFFFE (2 mots en haut), 16x16 à 0x3FFFFF (1 mot)
    for k, (wl, hl, tb) in enumerate(((3, 3, 0x3FFFC0), (0, 0, 0x3FFFFE), (1, 1, 0x3FFF00))):
        wt, ht = 8 << wl, 8 << hl
        n = wt * ht
        cb = 0x050000 + 0x2000 * k
        haut = min(n, MEMSIZE - tb)
        zones = [(cb, n), (tb, haut)] + ([(0, n - haut)] if n > haut else [])
        mots = entete(cb, wt, ht, 0x00, BGT) + load_tex(wl, hl, tb) + un_a_un(wt, ht)
        c = Cas(f'LOAD_TEX qui fait le tour de 2^22 : {wt}x{ht} à A16 {tb:#x} ({haut} mots en haut, {n - haut} en bas)', mots, zones, graine=1300 + k, W=wt,
                rej=0, dessine=True)
        # mémoire du cas : texture = haut puis bas : l'image attendue est la concaténation
        executer(c)
        tex = np.concatenate([c.ini[1]] + ([c.ini[2]] if n > haut else []))
        if not (c.exp[0] == tex).all():
            faute(f'{c.nom} : l\'image attendue n\'est pas la texture (Mini)')
        cas.append(c)
    # ---- texel exact avec 0xFFFF (flat), décalé (u0 = 3 texels, v0 = 5 texels : le motif tourne) ----
    wl, hl, tb, cb = 2, 1, 0x0F0000, 0x060000
    wt, ht = 32, 16
    mots = entete(cb, 64, 40, 0x00, BGT) + load_tex(wl, hl, tb) + un_a_un(64, 40, du=3 * 256 + 100, dv=5 * 256 + 17)
    c = ajoute('texel exact (flat 0xFFFF) : texture 32x16 répétée sur 64x40, décalée de 3,4 et 5,07 texels', mots, [(cb, 64 * 40), (tb, wt * ht)], W=64,
               rej=0, dessine=True)
    # ---- modulation par une couleur plate : 32 couleurs en carrés de 8x8 sur une texture 8x8 ----
    cols = [0x0000, 0xFFFF, 0xF800, 0x07E0, 0x001F, 0x8410, 0x7BEF, 0x0821, 0x0841, 0xFFDF, 0xF7BE, 0x4208, 0x39E7, 0x0001, 0x0020, 0x0800,
            0x8000, 0x7FFF, 0xFFFE, 0xC618, 0xE71C, 0x1082, 0x2104, 0xF81F, 0x07FF, 0xFFE0, 0x5ACB, 0xA514, 0x3186, 0xDEFB, 0x6B4D, 0x9492]
    tb, cb = 0x070000, 0x080000
    mots = entete(cb, 64, 32, 0x00, BGT) + load_tex(0, 0, tb)
    for i, col in enumerate(cols):
        x0, y0 = 8 * (i % 8), 8 * (i // 8)
        mots += quad_tex(16 * x0, 16 * y0, 16 * (x0 + 8), 16 * (y0 + 8), ((0, 0), (8 * 256, 0), (0, 8 * 256), (8 * 256, 8 * 256)), 1000, col, diag=i & 1)
    c = ajoute('modulation par une couleur plate : 32 couleurs (0, blanc, primaires, bits de poids faible…) sur une texture 8x8', mots,
               [(cb, 64 * 32), (tb, 64)], W=64, rej=0, dessine=True)
    # modulation 0xFFFF = texel exact et avec tramage (bit 4) : pas exact
    tb, cb = 0x071000, 0x081000
    mots = entete(cb, 64, 16, 0x00, BGT) + load_tex(1, 0, tb) + un_a_un(16, 8, 0, 0xFFFF)
    mots += set_state(0x10) + quad_tex(16 * 16, 0, 16 * 32, 16 * 8, ((0, 0), (16 * 256, 0), (0, 8 * 256), (16 * 256, 8 * 256)), 1000, 0xFFFF)
    mots += set_state(0x10) + quad_tex(0, 16 * 8, 16 * 32, 16 * 16, ((0, 0), (32 * 256, 0), (0, 8 * 256), (32 * 256, 8 * 256)), 1000, 0xFFFF, diag=1)
    mots += set_state(0x00) + quad_tex(16 * 32, 0, 16 * 64, 16 * 16, ((0, 0), (32 * 256, 0), (0, 16 * 256), (32 * 256, 16 * 256)), 1000, 0x7BEF)
    c = ajoute('texture 16x8 : 0xFFFF sans tramage (exact) puis avec tramage (état 0x10, plat), puis 0x7BEF', mots, [(cb, 64 * 16), (tb, 128)], W=64,
               rej=0, dessine=True)
    # ---- Gouraud + texture, avec et sans tramage ----
    tb, cb = 0x072000, 0x082000
    rgbw = (c565(255, 0, 0), c565(0, 255, 0), c565(0, 0, 255), c565(255, 255, 255))
    gris = (0xFFFF, 0xFFFF, 0x0000, 0x8410)
    for k, (etat, cs, nom) in enumerate(((0x04, rgbw, 'Gouraud rouge/vert/bleu/blanc'), (0x14, rgbw, 'Gouraud + tramage (état 0x14)'),
                                         (0x04, gris, 'Gouraud blanc/noir/gris'), (0x14, gris, 'Gouraud blanc/noir/gris + tramage'),
                                         (0x04, (0xFFFF,) * 4, 'Gouraud tout blanc (C8 = 255 : texel exact)'),
                                         (0x14, (0xFFFF,) * 4, 'Gouraud tout blanc + tramage (saturation)'))):
        mots = entete(cb + 0x3000 * k, 64, 64, etat, BGT) + load_tex(3, 3, tb) + un_a_un(64, 64, 0, cs)
        c = ajoute(f'texture 64x64 + {nom}', mots, [(cb + 0x3000 * k, 4096), (tb, 4096)], W=64, rej=0, dessine=True)
    # ---- répétition de u et de v, pentes, tailles non carrées ----
    for k, (wl, hl, nom) in enumerate(((0, 3, '8x64'), (3, 0, '64x8'), (1, 2, '16x32'), (2, 0, '32x8'))):
        wt, ht = 8 << wl, 8 << hl
        tb, cb = 0x074000 + 0x2000 * k, 0x084000 + 0x2000 * k
        mots = entete(cb, 64, 48, 0x00, BGT) + load_tex(wl, hl, tb)
        # triangle large, u de 0 à 5 largeurs de texture (max 65535), v de 0 à 3 hauteurs
        umax = min(65535, 5 * wt * 256)
        vmax = min(65535, 3 * ht * 256)
        mots += tri_tex((0, 0, 1000, 0xFFFF, 0, 0), (16 * 64, 0, 1000, 0xFFFF, umax, 0), (0, 16 * 48, 1000, 0xFFFF, 0, vmax))
        mots += tri_tex((16 * 64, 16 * 48, 1000, 0xFFFF, umax, vmax), (0, 16 * 48, 1000, 0xFFFF, 0, vmax), (16 * 64, 0, 1000, 0xFFFF, umax, 0))
        c = ajoute(f'répétition de u et de v : texture {nom}, u jusqu\'à {umax}, v jusqu\'à {vmax}', mots, [(cb, 64 * 48), (tb, wt * ht)], W=64, rej=0, dessine=True)
    # pentes décroissantes, forte (4 texels par pixel), faible (1/3 texel par pixel), u et v croisés (u suit y, v suit x)
    tb, cb = 0x078000, 0x088000
    mots = entete(cb, 64, 48, 0x00, BGT) + load_tex(2, 2, tb)
    mots += tri_tex((0, 0, 1000, 0xFFFF, 65535, 0), (16 * 30, 0, 1000, 0xFFFF, 65535 - 30 * 1024, 30 * 600), (0, 16 * 22, 1000, 0xFFFF, 65535 - 22 * 100, 22 * 2000))
    mots += tri_tex((16 * 34, 0, 1000, 0xFFFF, 0, 0), (16 * 64, 0, 1000, 0xFFFF, 0, 30 * 85), (16 * 34, 16 * 22, 1000, 0xFFFF, 22 * 85, 0))
    mots += tri_tex((0, 16 * 26, 1000, 0xFFFF, 0, 0), (16 * 30, 16 * 26, 1000, 0xFFFF, 30 * 256 * 7 // 2, 0), (0, 16 * 48, 1000, 0xFFFF, 0, 22 * 256 * 3))
    mots += tri_tex((16 * 34, 16 * 26, 1000, 0xFFFF, 0, 0), (16 * 64, 16 * 26, 1000, 0xFFFF, 0, 30 * 256), (16 * 34, 16 * 48, 1000, 0xFFFF, 22 * 256, 0))
    c = ajoute('pentes de u et v : décroissantes, 4 texels par pixel, 1/3 de texel par pixel, u et v croisés (32x32)', mots, [(cb, 64 * 48), (tb, 1024)], W=64,
               rej=0, dessine=True)
    # u, v aux extrêmes 0 et 65535 sur un petit triangle (changement brusque) ; saturation de u en dessous de 0 par arrondi
    tb, cb = 0x07A000, 0x08A000
    mots = entete(cb, 32, 32, 0x00, BGT) + load_tex(2, 2, tb)
    mots += tri_tex((16 * 2, 16 * 2, 1000, 0xFFFF, 0, 65535), (16 * 30, 16 * 3, 1000, 0xFFFF, 65535, 0), (16 * 5, 16 * 29, 1000, 0xFFFF, 65535, 65535))
    mots += tri_tex((16 * 30, 16 * 30, 1000, 0xFFFF, 0, 0), (16 * 3, 16 * 28, 1000, 0xFFFF, 65535, 65535), (16 * 31, 16 * 2, 1000, 0xFFFF, 0, 65535))
    c = ajoute('u et v de 0 à 65535 sur un triangle de 28 pixels (pente de 2 340 par pixel)', mots, [(cb, 1024), (tb, 1024)], W=32, rej=0, dessine=True)
    # ---- échange des sommets 1 et 2 emporte u et v (deux passes identiques) ----
    tb, A, B = 0x07C000, 0x08C000, 0x08D000
    wt, ht = 32, 32
    tris = [((16 * 4 + 3, 16 * 3 + 5, 800, 0xF800, 3 * 256, 5 * 256 + 9), (16 * 58 + 7, 16 * 6 + 1, 2000, 0x07E0, 61 * 256, 9 * 256), (16 * 12, 16 * 42 + 3, 3000, 0x001F, 17 * 256 + 5, 77 * 256))]
    mots = load_tex(2, 2, tb)
    for tgt, sens in ((A, 'ccw'), (B, 'cw')):
        mots += entete(tgt, 64, 48, 0x04, BGT)
        for t in tris:
            mots += tri_tex(*(t if sens == 'ccw' else (t[0], t[2], t[1])))
    c = ajoute('échange des sommets 1 et 2 : Gouraud + texture, sens direct (A) et sens inverse (B) donnent la même image', mots,
               [(A, 64 * 48), (B, 64 * 48), (tb, 1024)], W=64, neq=2, bg=BGT, rej=0, dessine=True)
    # échange, plat : même couleur aux trois sommets
    mots = load_tex(2, 2, tb)
    cc = 0xB5A3
    for tgt, sens in ((A, 'ccw'), (B, 'cw')):
        mots += entete(tgt, 64, 48, 0x10, BGT)
        t = ((16 * 6, 16 * 4, 800, cc, 90, 4000), (16 * 55, 16 * 8, 800, cc, 50 * 256, 100), (16 * 20, 16 * 44, 800, cc, 7000, 60000))
        mots += tri_tex(*(t if sens == 'ccw' else (t[0], t[2], t[1])))
    c = ajoute('échange des sommets : plat + tramage, même couleur, deux sens', mots, [(A, 64 * 48), (B, 64 * 48), (tb, 1024)], W=64, neq=2, bg=BGT, rej=0, dessine=True)
    # ---- rejets : D = 0 (3 formes), face arrière avec élimination, TRI_TEX valide avant et après ----
    cb, tb = 0x090000, 0x091000
    W, Ht = 64, 48
    vis = tri_tex((16 * 4, 16 * 4, 100, 0xFFFF, 0, 0), (16 * 30, 16 * 4, 100, 0xFFFF, 8 * 256, 0), (16 * 4, 16 * 30, 100, 0xFFFF, 0, 8 * 256))
    vis2 = tri_tex((16 * 36, 16 * 20, 100, 0xFFFF, 0, 0), (16 * 60, 16 * 20, 100, 0xFFFF, 8 * 256, 0), (16 * 36, 16 * 40, 100, 0xFFFF, 0, 8 * 256))
    d0a = tri_tex((16 * 10, 16 * 10, 100, 0xFFFF, 0, 0), (16 * 10, 16 * 10, 100, 0xFFFF, 255, 255), (16 * 10, 16 * 10, 100, 0xFFFF, 9, 9))
    d0b = tri_tex((16 * 10, 16 * 10, 100, 0xFFFF, 0, 0), (16 * 30, 16 * 30, 100, 0xFFFF, 255, 255), (16 * 45, 16 * 45, 100, 0xFFFF, 9, 9))
    d0c = tri_tex((16 * 8, 16 * 30, 100, 0xFFFF, 0, 0), (16 * 30, 16 * 30, 100, 0xFFFF, 255, 255), (16 * 55, 16 * 30, 100, 0xFFFF, 9, 9))
    cw = tri_tex((16 * 8, 16 * 6, 100, 0xFFFF, 0, 0), (16 * 8, 16 * 30, 100, 0xFFFF, 0, 2048), (16 * 40, 16 * 6, 100, 0xFFFF, 2048, 0))
    mots = entete(cb, W, Ht, 0x00, BGT) + load_tex(0, 0, tb) + vis + d0a + d0b + d0c + vis2 + fill_rect(0, 46, 6, 2, 0xFFE0)
    c = ajoute('TRI_TEX D = 0 (points confondus, alignés en diagonale, alignés en ligne) : 3 rejets, les TRI_TEX valides autour sont dessinés', mots,
               [(cb, W * Ht), (tb, 64)], W=W, rej=3, dessine=True, bg=BGT)
    mots = entete(cb, W, Ht, 0x08, BGT) + load_tex(0, 0, tb) + vis + cw + vis2 + fill_rect(0, 46, 6, 2, 0xFFE0)
    c = ajoute('TRI_TEX face arrière avec élimination (état 8) : 1 rejet, rien d\'écrit', mots, [(cb, W * Ht), (tb, 64)], W=W, rej=1, dessine=True, bg=BGT)
    mots = entete(cb, W, Ht, 0x00, BGT) + load_tex(0, 0, tb) + cw + fill_rect(0, 46, 6, 2, 0xFFE0)
    c = ajoute('TRI_TEX face arrière sans élimination : dessinée (échange), aucun rejet', mots, [(cb, W * Ht), (tb, 64)], W=W, rej=0, dessine=True, bg=BGT)
    mots = entete(cb, W, Ht, 0x08, BGT) + load_tex(0, 0, tb) + d0b + cw + d0a + cw
    c = ajoute('TRI_TEX rejetés seuls (3 rejets, culs et D = 0) : ni couleur ni Z écrits, GFX_PIX = 0 hors CLEAR', mots, [(cb, W * Ht), (tb, 64)], W=W,
               rej=4, dessine=False, bg=BGT)
    # GFX_REJ lu en cours de route
    hdr = entete(cb, W, Ht, 0x08, BGT) + load_tex(0, 0, tb)
    p1 = d0a + cw + vis
    p2 = cw + vis2 + d0b
    c = ajoute('GFX_REJ lu en cours de route (TRI_TEX) : 2, puis 2', hdr + p1 + p2, [(cb, W * Ht), (tb, 64)], W=W, rej=4, bg=BGT, dessine=True,
               split=len(hdr) + len(p1), rej_split=2)
    # ---- hors cible, boîte vide : pas un rejet ----
    out = tri_tex((-16 * 60, 16 * 5, 100, 0xFFFF, 0, 0), (-16 * 30, 16 * 5, 100, 0xFFFF, 256, 0), (-16 * 60, 16 * 25, 100, 0xFFFF, 0, 256))
    out += tri_tex((16 * 200, 16 * 5, 100, 0xFFFF, 0, 0), (16 * 230, 16 * 5, 100, 0xFFFF, 256, 0), (16 * 200, 16 * 25, 100, 0xFFFF, 0, 256))
    out += tri_tex((16 * 10, 16 * 10, 100, 0xFFFF, 0, 0), (16 * 10 + 3, 16 * 10, 100, 0xFFFF, 256, 0), (16 * 10, 16 * 10 + 3, 100, 0xFFFF, 0, 256))
    out += tri_tex((-32768, -32768, 1, 0xFFFF, 0, 0), (-32768, -32000, 1, 0xFFFF, 100, 0), (-32000, -32768, 1, 0xFFFF, 0, 100))
    mots = entete(cb, W, Ht, 0x00, BGT) + load_tex(0, 0, tb) + vis + out + vis2
    c = ajoute('TRI_TEX hors cible, boîte vide, coordonnées extrêmes : aucun rejet, rien d\'écrit en dehors', mots, [(cb, W * Ht), (tb, 64)], W=W, rej=0,
               dessine=True, bg=BGT)
    # triangle qui déborde de la cible : u, v partent du coin de la boîte découpée (origine o_u)
    mots = entete(cb, W, Ht, 0x04, BGT) + load_tex(3, 3, tb + 0x1000)
    mots += tri_tex((-16 * 30 - 5, -16 * 20 - 3, 100, 0xF800, 0, 0), (16 * 90 + 7, -16 * 10 + 1, 100, 0x07E0, 64 * 256 * 2, 0), (-16 * 10 - 9, 16 * 70 + 11, 100, 0x001F, 0, 64 * 256 * 2))
    c = ajoute('TRI_TEX qui déborde à gauche et en haut : l\'origine de u et v est celle du sommet 0, pas du coin de la boîte', mots,
               [(cb, W * Ht), (tb + 0x1000, 4096)], W=W, rej=0, dessine=True, bg=BGT)
    # ---- test Z : deux ordres, des plans qui se croisent ; puis l'égalité stricte ----
    for s in range(1, 3000):
        rng = random.Random(7000 + s)
        A, B, ZA, ZB, tb = 0x0A0000, 0x0A1000, 0x0A2000, 0x0A3000, 0x0A4000
        coins = (-16 * 4, -16 * 4, 16 * 68, 16 * 52)
        trs = []
        for _ in range(3):
            z0, ax, ay = rng.randrange(2000, 60000), rng.randrange(-600, 600), rng.randrange(-600, 600)
            f = lambda x, y, z0=z0, ax=ax, ay=ay: z0 + ax * (x // 16) + ay * (y // 16)
            if not all(0 <= f(x, y) <= 65535 for x in (coins[0], coins[2]) for y in (coins[1], coins[3])):
                break
            tint = rng.randrange(1, 65535)
            uvk = rng.randrange(0, 3)
            sw = rng.randrange(2)
            x0, y0, x1, y1 = coins
            u = lambda x, y: (x * 16 * (uvk + 1) + 1000) & 0xFFFF
            uvc = tuple(((x * 256 // 16 * (uvk + 1)) & 0xFFFF, (y * 256 // 16) & 0xFFFF) for (x, y) in ((x0, y0), (x1, y0), (x0, y1), (x1, y1)))
            trs.append(quad_tex(x0, y0, x1, y1, uvc, tuple(f(x, y) for (x, y) in ((x0, y0), (x1, y0), (x0, y1), (x1, y1))), tint, diag=sw))
        else:
            mots = load_tex(2, 2, tb)
            for tgt, zt, ordre in ((A, ZA, trs), (B, ZB, trs[::-1])):
                mots += entete(tgt, 64, 48, 0x03, BGT, zt, 0)
                for t in ordre:
                    mots += t
            c = Cas('test Z : trois plans texturés qui se croisent (couleur plate au sommet), deux ordres donnent la même image', mots,
                    [(A, 64 * 48), (B, 64 * 48), (ZA, 64 * 48), (ZB, 64 * 48), (tb, 1024)], graine=1500, W=64, neq=2, bg=BGT, rej=0, dessine=True)
            executer(c)
            if (c.exp[0] == c.exp[1]).all():
                cas.append(c)
                break
    else:
        faute('test Z texturé : pas de tirage sans égalité')
    # égalité stricte : même z, deux textures différentes : la première reste ; puis z plus grand : passe
    A, ZA, tb1, tb2 = 0x0A8000, 0x0A9000, 0x0AA000, 0x0AB000
    sq = lambda col, z, uo: quad_tex(0, 0, 16 * 32, 16 * 32, ((uo, 0), (uo + 8192, 0), (uo, 8192), (uo + 8192, 8192)), z, col)
    mots = entete(A, 32, 32, 0x03, BGT, ZA, 0) + load_tex(2, 2, tb1) + sq(0xFFFF, 500, 0)
    mots += load_tex(2, 2, tb2) + sq(0xFFFF, 500, 0)                         # z égal : ne passe pas
    mots += sq(0xF81F, 501, 0)                                               # z + 1 : passe
    c = ajoute('Z strict avec TRI_TEX : z égal ne passe pas (deux textures chargées), z + 1 passe', mots, [(A, 1024), (ZA, 1024), (tb1, 1024), (tb2, 1024)],
               W=32, rej=0, dessine=True)
    # écriture Z sans test, test sans écriture avec TRI_TEX
    A, ZA, tb = 0x0AC000, 0x0AD000, 0x0AE000
    mots = entete(A, 32, 32, 0x02, BGT, ZA, 0x4000) + load_tex(2, 2, tb) + sq(0xFFFF, 100, 0) + set_state(0x01) + quad_tex(0, 0, 16 * 16, 16 * 32, ((0, 0), (4096, 0), (0, 8192), (4096, 8192)), 60000, 0xFFFF)
    mots += set_state(0x03) + quad_tex(16 * 8, 0, 16 * 32, 16 * 8, ((0, 0), (4096, 0), (0, 8192), (4096, 8192)), 20000, 0x07E0)
    c = ajoute('TRI_TEX : écriture Z sans test (état 2), test sans écriture (état 1), les deux (état 3)', mots, [(A, 1024), (ZA, 1024), (tb, 1024)],
               W=32, rej=0, dessine=True)
    # ---- LOAD_TEX entre deux TRI_TEX : textures différentes (W, H, base) ----
    cb, t1, t2, t3 = 0x0B0000, 0x0B2000, 0x0B3000, 0x0B5000
    mots = entete(cb, 64, 48, 0x00, BGT)
    mots += load_tex(0, 0, t1) + quad_tex(0, 0, 16 * 32, 16 * 24, ((0, 0), (8 * 256 * 4, 0), (0, 8 * 256 * 3), (8 * 256 * 4, 8 * 256 * 3)), 1000, 0xFFFF)
    mots += load_tex(3, 1, t2) + quad_tex(16 * 32, 0, 16 * 64, 16 * 24, ((0, 0), (64 * 256, 0), (0, 16 * 256 * 2), (64 * 256, 16 * 256 * 2)), 1000, 0xFFFF)
    mots += load_tex(1, 3, t3) + quad_tex(0, 16 * 24, 16 * 32, 16 * 48, ((0, 0), (16 * 256 * 2, 0), (0, 64 * 256), (16 * 256 * 2, 64 * 256)), 1000, 0xFFFF)
    mots += load_tex(0, 0, t1) + quad_tex(16 * 32, 16 * 24, 16 * 64, 16 * 48, ((0, 0), (8 * 256 * 4, 0), (0, 8 * 256 * 3), (8 * 256 * 4, 8 * 256 * 3)), 1000, 0xFFFF)
    c = ajoute('LOAD_TEX entre deux TRI_TEX : 8x8, 64x16, 16x64, puis de nouveau 8x8 ; W et H suivent', mots, [(cb, 64 * 48), (t1, 64), (t2, 1024), (t3, 1024)],
               W=64, rej=0, dessine=True)
    # une texture plus petite après une plus grande : pas de reste de l'ancienne
    cb, t1, t2 = 0x0B8000, 0x0BA000, 0x0BB000
    mots = entete(cb, 64, 64, 0x00, BGT) + load_tex(3, 3, t1) + un_a_un(64, 64) + load_tex(0, 0, t2)
    mots += quad_tex(16 * 24, 16 * 24, 16 * 56, 16 * 56, ((0, 0), (32 * 256, 0), (0, 32 * 256), (32 * 256, 32 * 256)), 1000, 0xFFFF)
    c = ajoute('texture 64x64 dessinée, puis LOAD_TEX 8x8 et un carré qui la répète 4 fois (rien de l\'ancienne texture ne reste)', mots,
               [(cb, 4096), (t1, 4096), (t2, 64)], W=64, rej=0, dessine=True)
    # texture rendue par le moteur lui-même : TRI_2D dans A puis LOAD_TEX depuis A (la SDRAM doit être à jour) puis TRI_TEX dans B
    A, B = 0x0C0000, 0x0C2000
    mots = entete(A, 32, 32, 0x04, BGT) + tri_2d((16 * 1, 16 * 1, 100, 0xF800), (16 * 31, 16 * 2, 100, 0x07E0), (16 * 3, 16 * 30, 100, 0x001F))
    mots += fill_rect(10, 10, 12, 9, 0xFFE0) + line(0, 31, 31, 0, 0x0000)
    mots += load_tex(2, 2, A) + entete(B, 64, 48, 0x14, BGT) + quad_tex(0, 0, 16 * 64, 16 * 48, ((0, 0), (64 * 128, 0), (0, 48 * 128), (64 * 128, 48 * 128)), 1000,
                                                                      (c565(255, 255, 255), c565(255, 128, 0), c565(0, 0, 0), c565(0, 128, 255)))
    c = ajoute('texture rendue : TRI_2D + FILL_RECT + LINE dans A (32x32), LOAD_TEX depuis A, TRI_TEX modulé et tramé dans B', mots, [(A, 1024), (B, 64 * 48)],
               W=32, rej=0, dessine=True)
    # TRI_TEX qui écrit dans la zone de la texture déjà chargée : la texture en BSRAM ne change pas
    A = 0x0C4000
    mots = entete(A, 32, 32, 0x00, BGT) + load_tex(2, 2, A) + quad_tex(0, 0, 16 * 32, 16 * 16, ((0, 0), (32 * 256, 0), (0, 16 * 256), (32 * 256, 16 * 256)), 1000, 0xFFFF)
    mots += quad_tex(0, 16 * 16, 16 * 32, 16 * 32, ((0, 0), (32 * 256, 0), (0, 16 * 256), (32 * 256, 16 * 256)), 1000, 0xFFFF)
    c = Cas('texture dans la cible : la texture chargée est une copie (BSRAM) : les écritures ultérieures dans la SDRAM ne la changent pas',
            [w for w in mots], [(A, 1024)], graine=1600, W=32, rej=0, dessine=True)
    # (entete(A) efface la cible AVANT le LOAD_TEX : la texture est le fond uni ; on réordonne pour que la texture soit du bruit)
    c.mots = set_target(0, A, 32, 32) + set_state(0x00) + load_tex(2, 2, A) + clear(1, BGT, 0) + quad_tex(0, 0, 16 * 32, 16 * 16, ((0, 0), (32 * 256, 0), (0, 16 * 256), (32 * 256, 16 * 256)), 1000, 0xFFFF) \
        + quad_tex(0, 16 * 16, 16 * 32, 16 * 32, ((0, 0), (32 * 256, 0), (0, 16 * 256), (32 * 256, 16 * 256)), 1000, 0xFFFF)
    executer(c)
    cas.append(c)
    # ---- l'état par défaut après un reset du bus : le cas précédent met le bit 4 ; celui-ci n'écrit pas SET_STATE (état 3, bit 4 = 0) ----
    cb, tb, zb = 0x0D8000, 0x0DA000, 0x0DB000
    mots = set_target(0, cb, 32, 32) + set_target(1, zb, 32, 32) + clear(3, BGT, 0) + load_tex(2, 2, tb) + un_a_un(32, 32, 0, 0xFFFF)
    c = ajoute('état par défaut après le reset du bus (0x0003, bit 4 = 0) : TRI_TEX plat blanc sans tramage = texel exact', mots, [(cb, 1024), (zb, 1024), (tb, 1024)],
               W=32, rej=0, dessine=True)
    if not (c.exp[0] == c.ini[2]).all():
        faute(f'{c.nom} : l\'image attendue n\'est pas la texture (Mini)')
    mots = set_target(0, cb, 32, 32) + set_target(1, zb, 32, 32) + set_state(0x1F) + clear(3, BGT, 0) + load_tex(2, 2, tb) + un_a_un(32, 32, 0, (0xFFFF,) * 4)
    cas.insert(len(cas) - 1, Cas('(précède le cas par défaut) état 0x1F : tramage, Gouraud, test et écriture Z', mots, [(cb, 1024), (zb, 1024), (tb, 1024)], graine=1700,
                                W=32, rej=0, dessine=True))
    executer(cas[-2])
    # ---- maillages de TRI_TEX voisins : sans trou ni doublon (deux ordres, une teinte plate par triangle) ----
    cas += ensemble_maille_tex()
    return cas


def maille_tex(nom, tris, poly, W, Ht, graine, etat, mode='mix'):
    """tris = liste de triangles ((x, y) × 3, S12.4) ; (u, v) = application affine des coordonnées (même pour tous les triangles) ; une teinte plate
    par triangle ; deux passes : A (ordre direct, zone 0) et B (inverse, zone 1) doivent être IDENTIQUES ; masque = polygone."""
    rng = random.Random(graine)
    wl, hl = rng.randrange(4), rng.randrange(4)
    ax, ay = rng.choice([4, 8, 16, 24, -16, 5]), rng.choice([0, 3, 8, 16, -7])
    bx, by = rng.choice([0, -3, 5, 9]), rng.choice([8, 16, 4, 20])
    uo, vo = rng.randrange(0, 2000), rng.randrange(0, 2000)

    def uv(x, y):
        return u16(uo + (ax * x + ay * y)), u16(vo + (bx * x + by * y))
    tints = T.couleurs_distinctes(len(tris), rng)
    tt = []
    for tri, c in zip(tris, tints):
        t = list(tri)
        k = rng.randrange(3)
        t = t[k:] + t[:k]
        flip = {'ccw': False, 'cw': True, 'mix': rng.random() < 0.5}[mode]
        if flip:
            t = [t[0], t[2], t[1]]
        tt.append(tuple((x, y, 1000, c) + uv(x, y) for (x, y) in t))
    n = W * Ht
    A, B = 0x0E0000, 0x0E0000 + 0x040000 + 0x2A0
    tb = 0x0F0000 + 0x400 * (graine % 7)
    tn = (8 << wl) * (8 << hl)
    masque = T.masque_polygone(poly, W, Ht) if poly is not None else None
    for bg in (BG, 0x2A5B, 0x5A3C, 0x73A1, 0x0C0D, 0xA5A5, 0x1357):          # un fond qui n'est jamais produit par la texture modulée
        mots = load_tex(wl, hl, tb)
        for tgt, ordre in ((A, tt), (B, tt[::-1])):
            mots += entete(tgt, W, Ht, etat, bg)
            for t in ordre:
                mots += tri_tex(*t)
        c = Cas(nom, mots, [(A, n), (B, n), (tb, tn)], graine=graine, neq=2, bg=bg, W=W, masque=masque, rej=0,
                notes=f'{len(tris)} triangles, état {etat:#x}, texture {8 << wl}x{8 << hl}, sens {mode}')
        executer(c, modele=False)
        a, b = c.exp[0], c.exp[1]
        if masque is None or ((a != bg) == (masque == 1)).all():
            break
    executer(c)
    a, b = c.exp[0], c.exp[1]
    if (a != b).any():
        faute(f'{nom} : Mini donne deux images différentes pour l\'ordre direct et inverse ({int((a != b).sum())} pixels)')
    if masque is not None:
        couv = a != c.bg
        if (couv != (masque == 1)).any():
            d = np.flatnonzero(couv != (masque == 1))
            faute(f'{nom} : Mini ne couvre pas le polygone : {d.size} pixels (le 1er : x={d[0] % W}, y={d[0] // W})')
    return c


def ensemble_maille_tex():
    W, Ht = 96, 64
    cfg = []
    Cc = T.C

    def rect_tris(x0, y0, x1, y1, diag):
        p00, p10, p11, p01 = (x0, y0), (x1, y0), (x1, y1), (x0, y1)
        return ([(p00, p10, p11), (p00, p11, p01)] if diag == 0 else [(p00, p10, p01), (p10, p11, p01)]), [p00, p10, p11, p01]
    for k, (diag, mode, etat) in enumerate(((0, 'ccw', 0x00), (1, 'cw', 0x10), (0, 'cw', 0x00), (1, 'ccw', 0x10))):
        t, poly = rect_tris(Cc(10), Cc(8), Cc(42), Cc(40), diag)
        cfg.append(maille_tex(f'maillage de TRI_TEX : carré 32x32 coins sur des centres, diagonale {"\\" if diag == 0 else "/"}, {mode}', t, poly, W, Ht, 2000 + k, etat, mode))
    rng = random.Random(177)
    for k in range(4):
        x0, y0 = rng.randrange(0, 16 * 30), rng.randrange(0, 16 * 20)
        x1, y1 = x0 + rng.randrange(16, 16 * 50), y0 + rng.randrange(16, 16 * 40)
        t, poly = rect_tris(x0, y0, x1, y1, rng.randrange(2))
        cfg.append(maille_tex(f'maillage de TRI_TEX : rectangle aléatoire {k} ({(x1 - x0) / 16:.2f} x {(y1 - y0) / 16:.2f} px)', t, poly, W, Ht, 2020 + k,
                              rng.choice((0x00, 0x10, 0x04)), 'mix'))

    def eventail(cx, cy, rx, ry, kk, ph):
        pts = [(cx + round(rx * math.cos(ph + 2 * math.pi * i / kk)), cy + round(ry * math.sin(ph + 2 * math.pi * i / kk))) for i in range(kk)]
        return [((cx, cy), pts[i], pts[(i + 1) % kk]) for i in range(kk)], pts
    for k, (cx, cy, rx, ry, nn, ph, etat, mode) in enumerate((
            (Cc(48), Cc(32), 16 * 22, 16 * 22, 8, 0.3, 0x00, 'mix'), (Cc(30), Cc(30), 16 * 25, 16 * 15, 12, 1.1, 0x10, 'mix'),
            (48 * 16 + 5, 32 * 16 + 11, 16 * 20, 16 * 28, 5, 0.0, 0x04, 'ccw'))):
        tr, poly = eventail(cx, cy, rx, ry, nn, ph)
        if not T.convexe(poly):
            faute(f'éventail {k} : polygone non convexe')
        cfg.append(maille_tex(f'maillage de TRI_TEX : éventail de {nn} triangles', tr, poly, W, Ht, 2040 + k, etat, mode))

    def grille(nx, ny, x0, y0, dx, dy, jit, rng, diag_mode):
        pt = [[(x0 + i * dx, y0 + j * dy) for i in range(nx + 1)] for j in range(ny + 1)]
        for j in range(1, ny):
            for i in range(1, nx):
                pt[j][i] = (pt[j][i][0] + rng.randint(-jit, jit), pt[j][i][1] + rng.randint(-jit, jit))
        tr = []
        for j in range(ny):
            for i in range(nx):
                p00, p10, p11, p01 = pt[j][i], pt[j][i + 1], pt[j + 1][i + 1], pt[j + 1][i]
                d = {'a': 0, 'alt': (i + j) & 1, 'rnd': rng.randrange(2)}[diag_mode]
                tr += [(p00, p10, p11), (p00, p11, p01)] if d == 0 else [(p00, p10, p01), (p10, p11, p01)]
        return tr, [pt[0][0], pt[0][nx], pt[ny][nx], pt[ny][0]]
    rng = random.Random(188)
    for k, (nx, ny, x0, y0, dx, dy, jit, dm, etat, mode) in enumerate((
            (6, 4, Cc(6), Cc(6), 16 * 12, 16 * 12, 0, 'alt', 0x00, 'mix'),
            (8, 6, 100, 60, 16 * 10 + 5, 16 * 9 + 3, 40, 'rnd', 0x10, 'mix'),
            (10, 8, Cc(2), Cc(2), 16 * 9, 16 * 7, 30, 'rnd', 0x04, 'cw'))):
        tr, poly = grille(nx, ny, x0, y0, dx, dy, jit, rng, dm)
        cfg.append(maille_tex(f'maillage de TRI_TEX : grille {nx}x{ny} ({len(tr)} triangles), sommets déplacés de ±{jit}/16 px', tr, poly, W, Ht, 2060 + k, etat, mode))
    # rangées de plus de 254 pixels
    t, poly = rect_tris(Cc(4), Cc(2), Cc(313), Cc(21), 0)
    cfg.append(maille_tex('maillage de TRI_TEX : rectangle de 309 px de large (rangées de plus de 254 pixels), cible 320x24', t, poly, 320, 24, 2080, 0x00, 'mix'))
    return cfg


# ----------------------------------------------------------------------------------------------------------------------
#  Ensemble « ale » : listes aléatoires mêlant tout
# ----------------------------------------------------------------------------------------------------------------------
def ensemble_ale(echelle):
    cas = []
    L = [(64, 48), (160, 90), (40, 30), (96, 20), (20, 60), (34, 18), (64, 48), (80, 45), (48, 40), (16, 8), (100, 50), (64, 32), (120, 40), (50, 30)]
    for k, (W, Ht) in enumerate(L):
        rng = random.Random(4200 + k)
        cb = 0x100000 + 0x20000 * k + 2 * rng.randrange(0, 500)
        zb = cb + 0x040200
        tz = cb + 0x0A0000
        mots = liste_aleatoire(rng, W, Ht, cb, zb, tz, 4096 + 700, int(rng.randrange(55, 95) * echelle))
        c = Cas(f'liste aléatoire {k} (2D, TRI_2D, géométrie, LOAD_TEX, TRI_TEX, inconnues) sur {W}x{Ht}', mots,
                [(cb, W * Ht), (zb, W * Ht), (tz, 4096 + 700)], graine=4200 + k, W=W)
        executer(c)
        cas.append(c)
    return cas


# ----------------------------------------------------------------------------------------------------------------------
#  Ensemble « 720 » : TRI_TEX / TRI_2D en nombre sur une cible 640 x 360 avec Z
# ----------------------------------------------------------------------------------------------------------------------
def ensemble_720(n_tri, avec_mini):
    W, Ht = 640, 360
    cb, zb = 0x200000, 0x280200
    tzs = [0x300000, 0x310000, 0x320000]
    rng = random.Random(720)
    mots = entete(cb, W, Ht, 0x03, 0x0000, zb, 0)
    etat = 0x03
    tw = th = 8
    mots += load_tex(2, 2, tzs[0])
    tw = th = 32
    for i in range(n_tri):
        if i % 17 == 0:
            etat = rng.choice((0x03, 0x03, 0x07, 0x13, 0x17, 0x0B, 0x1B, 0x01, 0x02, 0x10, 0x14))
            mots += set_state(etat)
        if i % 11 == 5:
            wl, hl = rng.randrange(4), rng.randrange(4)
            mots += load_tex(wl, hl, rng.choice(tzs) + 2 * rng.randrange(0, 20))
            tw, th = 8 << wl, 8 << hl
        s = rng.choice((14, 25, 40, 60, 60, 90))
        cx, cy = rng.randrange(-20, W + 20), rng.randrange(-20, Ht + 20)
        zc = rng.randrange(2000, 60000)
        verts = []
        for _ in range(3):
            x, y = 16 * cx + rng.randrange(-16 * s, 16 * s + 1), 16 * cy + rng.randrange(-16 * s, 16 * s + 1)
            verts.append((max(-32768, min(32767, x)), max(-32768, min(32767, y)), max(0, min(65535, zc + rng.randrange(-4000, 4001))),
                          rng.choice([0xFFFF, rng.randrange(65536), rng.randrange(65536)])))
        if rng.random() < 0.8:
            x0, y0 = verts[0][0], verts[0][1]
            sc = rng.choice([1, 2, 4])                     # 16 / sc texels... (x - x0) en 1/16 pixel → u en 1/256 texel : ×16 = 1 texel par pixel
            uvs = [(u16(256 * 3 + (p[0] - x0) * sc * 16 // 2), u16(256 * 5 + (p[1] - y0) * sc * 16 // 2)) for p in verts]
            mots += tri_tex(*[p + uvs[j] for j, p in enumerate(verts)])
        else:
            mots += tri_2d(*verts)
        if i % 70 == 35:                                   # un triangle large (travées coupées à 254 pixels)
            y = rng.randrange(10, Ht - 40)
            mots += set_state(rng.choice((0x03, 0x07, 0x17)))
            a = (16 * rng.randrange(-30, 30), 16 * y, rng.randrange(20000, 60000), rng.randrange(65536))
            b = (16 * rng.randrange(W - 40, W + 30), 16 * (y + rng.randrange(0, 6)), rng.randrange(20000, 60000), rng.randrange(65536))
            c = (16 * rng.randrange(100, 500), 16 * (y + rng.randrange(14, 30)), rng.randrange(20000, 60000), rng.randrange(65536))
            mots += tri_tex(*[p + (u16(rng.randrange(65536)), u16(rng.randrange(65536))) for p in (a, b, c)])
            mots += set_state(etat)
    c = Cas(f'{n_tri} TRI_TEX / TRI_2D avec Z et LOAD_TEX sur 640x360', mots, [(cb, W * Ht), (zb, W * Ht)] + [(tz, 4096 + 64) for tz in tzs], graine=720, bg=0, W=W)
    executer(c, mini=avec_mini)
    return [c]


# ----------------------------------------------------------------------------------------------------------------------
#  Ensemble « ctl » (mise au point du banc, pas un banc) : TRI_2D, FILL_RECT, commandes inconnues, sans texture ni tramage
# ----------------------------------------------------------------------------------------------------------------------
def ensemble_ctl():
    cb, zb, W, Ht = 0x012468, 0x012468 + 0x080200, 64, 48
    rng = random.Random(1)
    mots = entete(cb, W, Ht, 0x03, BG, zb, 0) + [H(0x17, 3), H(0x20, 1)]
    for _ in range(12):
        mots += tri_2d(*rnd_tri2d(rng, W, Ht))
    c = Cas('mise au point : TRI_2D et 2 commandes inconnues', mots, [(cb, W * Ht), (zb, W * Ht)], graine=3, W=W, cerr=2)
    executer(c)
    return [c]


ENS = {
    'bay': lambda a: ensemble_bay(a.echelle),
    'tex': lambda a: ensemble_tex(a.echelle),
    'ale': lambda a: ensemble_ale(a.echelle),
    '720': lambda a: ensemble_720(a.n720, not a.sans_mini720),
    'ctl': lambda a: ensemble_ctl(),
}


def main():
    import argparse
    ap = argparse.ArgumentParser()
    ap.add_argument('-o', default=OUT)
    ap.add_argument('--ens', default='bay,tex,ale,720')
    ap.add_argument('--sans-modele', action='store_true')
    ap.add_argument('--sans-mini720', action='store_true')
    ap.add_argument('--echelle', type=float, default=1.0)
    ap.add_argument('--n720', type=int, default=200)
    ap.add_argument('--liste', action='store_true')
    a = ap.parse_args()
    if a.sans_modele:
        _executer = executer

        def executer_sm(cas, mini=True, modele=True):
            return _executer(cas, mini, False)
        globals()['executer'] = executer_sm
    for ens in a.ens.split(','):
        cas = ENS[ens](a)
        if a.liste:
            for k, c in enumerate(cas):
                print(f'{ens} {k:3d} {c.nom}')
            continue
        txt = ecrire(ens, cas, a.o)
        print(f'{ens} : {len(cas)} cas')
        for t in txt:
            print('   ', t)
    for e in ecarts:
        print('  ECART modèle :', e)
    if erreurs or ecarts:
        print(f'ECHEC du générateur : {len(erreurs)} erreur(s), {len(ecarts)} écart(s) avec le modèle')
        sys.exit(1)
    if info_modele['ok'] is False:
        print('  (modèle sans texture : comparaison avec gfx_model.py sautée)')


if __name__ == '__main__':
    main()
