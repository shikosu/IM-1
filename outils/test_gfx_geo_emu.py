#!/usr/bin/env python3
"""Rapport 16, étape 7 : la GÉOMÉTRIE (SET_MATRIX, SET_VIEW, VERTEX, TRI ; §10.3, §11.1, §11.2) dans le modèle (outils/gfx_model.py,
Moteur(geo=True)), dans la carte émulée (outils/gfx_card.py, GfxCard(etape=7)) et dans le programme exemples/gfx_cube.asm.

  (a) valeurs au reset (§6.2) ; les codes 0x11-0x14 sont SAUTÉS tant que geo=False ; geo=True ne change rien aux listes 2D et TRI_2D ;
  (b) cas calculés à la main (commentaires : les chiffres) : identité, translation, rotation de 90°, arrondi du décalage de 14 bits,
      arrondi de la division (demi vers l'éloigné de zéro), projection d'un point connu, zs (1/z, saturation), plan proche, saturations sat16 ;
  (c) un test par règle de rejet du §11.2 et de R22-R26 : sommet derrière le plan proche (ze ≤ NEAR : bord exact), hors format S12.4 (bord
      exact, 4 côtés), entrée du cache jamais écrite, D = 0, face arrière ; ce qui n'est PAS un rejet ; un seul GFX_REJ par triangle ;
      rien n'est lu ni écrit pour un triangle rejeté par le cache ;
  (d) le cache (R21) : un nouveau SET_MATRIX ne change pas les sommets déjà rangés, un VERTEX écrase l'entrée, SET_VIEW (bits ignorés) ;
  (e) la division : div_sequentielle (diviseur séquentiel du matériel) = division entière sur des centaines de milliers de cas, largeurs de
      bits annoncées au RTL (29 bits de quotient, 16 pas pour zs) ;
  (f) comparaison avec une géométrie INDÉPENDANTE : (1) fractions exactes (arrondi « au plus proche » écrit autrement) : mêmes entiers ;
      (2) flottants (matrice de rotation réelle, projection réelle) : écart borné et expliqué (xe, ye, ze sont des entiers : ± 0,5 unité,
      coefficients Q2.14 : ± 2^-15 par coefficient) ;
  (g) des scènes aléatoires (gfx_model.scene_aleatoire) : le modèle (geo=True) = un rastériseur de référence alimenté par une géométrie
      écrite autrement (fractions) et par le Moteur de l'étape 6 (TRI_2D) : même SDRAM, mêmes GFX_REJ, GFX_PIX ;
  (h) le CUBE : faces arrière éliminées (le nombre de TRI dessinés = 2 × les faces qui regardent la caméra, calculé en flottants), faces
      avant sans trou ni doublon (chaque pixel du contour du cube écrit EXACTEMENT une fois, aucun hors du contour), et avec les faces
      arrière gardées les pixels sont écrits 2 fois au plus ;
  (i) la carte émulée : les 4 commandes par la FIFO, GFX_REJ (remis à 0 à la lecture), GFX_PIX, coût en temps (VERTEX…), étapes 5 et 6
      inchangées (codes 0x11-0x14 sautés), reset du bus ;
  (j) mutants du modèle : chacun doit être vu par (a)-(d), (f), (g) ;
  (k) exemples/gfx_cube.asm : outils/test_gfx_cube_emu.py (fichier à part).
Lancer : python3 outils/test_gfx_geo_emu.py      (dernière ligne : « ECHECS : 0 »)
Il faut numpy (PATH du venv).
"""
import math
import os
import random
import sys
import time
import types
from fractions import Fraction

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import numpy as np
import gfx_model as gm
from gfx_card import (GfxCard, CORE_PER_CPU, COST_CMD, COST_TRI_SETUP, COST_TRI_PIXEL, COST_TRI_REJ, COST_VTX, COST_VTX_NEAR, COST_TRI_CACHE, COST_GEO_WORD,
                      R_REJ, R_PIX, R_CERR, R_FREE, R_STAT)

fails = 0
QUIET = False
T0 = time.time()


def check(name, cond, info=''):
    global fails
    if not cond:
        fails += 1
    if QUIET:
        return
    print(('OK    ' if cond else 'ECHEC '), name, '' if cond else info)


def H(code, p=0):
    return (code << 8) | p


def st(sel, base, w, h):
    return [H(1, sel), (base >> 16) & 0xFFFF, base & 0xFFFF, w, h]


def sstate(e):
    return [H(9), e]


def clear(c, z=0, p=3):
    return [H(2, p), c, z]


ZB = 0x4000                     # base du plan Z des tests (loin de la couleur)
ID = [16384, 0, 0, 0, 16384, 0, 0, 0, 16384]     # matrice identité Q2.14
SM = gm.set_matrix_mots
SV = gm.set_view_mots
VX = gm.vertex_mots
TR = gm.tri_mots


class MemTrace:
    """Mémoire numpy qui note les adresses lues et le nombre d'écritures de chaque adresse."""

    def __init__(self, arr):
        self.a = arr
        self.w = {}
        self.r = set()

    def __getitem__(self, k):
        if isinstance(k, slice):
            self.r.update(range(k.start, k.stop))
        else:
            self.r.add(int(k))
        return self.a[k]

    def __setitem__(self, k, v):
        if isinstance(k, slice):
            for i in range(k.start, k.stop):
                self.w[i] = self.w.get(i, 0) + 1
        else:
            self.w[int(k)] = self.w.get(int(k), 0) + 1
        self.a[k] = v


def mk(G, W=16, H_=12, etat=0x0F, trace=False, base=0, zbase=ZB, geo=True, vue=None):
    """Un moteur avec cible couleur (base, W, H_), plan Z (zbase), SET_STATE etat, SET_VIEW vue (None : valeurs du reset)."""
    arr = np.zeros(1 << 22, dtype=np.uint16)
    mem = MemTrace(arr) if trace else arr
    m = G.Moteur(mem, tri_2d=True, geo=geo)
    m.execute(st(0, base, W, H_) + st(1, zbase, W, H_) + sstate(etat) + (SV(*vue) if vue else []))
    return arr, mem, m


def cache(m, n):
    return m.cache[n]


# =====================================================================================================================
#  Géométrie INDÉPENDANTE (fractions exactes : « arrondi au plus proche, demi vers le haut » écrit avec floor(x + 1/2), pas avec des décalages)
# =====================================================================================================================
def ref_vertex(m, t, x, y, z, vue):
    """(xs, ys, zs) ou None (derrière) ; vue = (cx, cy, f, K, near). Fractions : floor(Σ m·v / 16384 + 1/2) + t, saturé ; puis
    xs = cx + sgn · floor(|xe·f|·16 / ze + 1/2), etc."""
    def comp(r, tt):
        v = math.floor(Fraction(m[r] * x + m[r + 1] * y + m[r + 2] * z, 16384) + Fraction(1, 2)) + tt
        return max(-32768, min(32767, v))
    xe, ye, ze = comp(0, t[0]), comp(3, t[1]), comp(6, t[2])
    cx, cy, f, K, near = vue
    if ze <= near:
        return None
    def q(n):
        v = math.floor(Fraction(abs(n) * 16, ze) + Fraction(1, 2))
        return v if n > 0 else (-v if n < 0 else 0)
    return cx + q(xe * f), cy - q(ye * f), min(65535, math.floor(Fraction(K * 65536, ze))), (xe, ye, ze)


def signe16(v):
    v &= 0xFFFF
    return v - 0x10000 if v & 0x8000 else v


CAUSES = {'invalide': 0, 'derriere': 0, 'hors': 0}      # statistique : pourquoi les TRI sont rejetés par le cache (pour vérifier que le générateur couvre tout)


def reference_scene(G, words, W, H_):
    """Rejoue une liste de commandes avec une géométrie écrite autrement (fractions) : les commandes 2D et TRI_2D passent telles quelles à un
    Moteur de l'étape 6 (TRI_2D) ; SET_MATRIX, SET_VIEW, VERTEX, TRI sont remplacés par leur effet (cache tenu ici). Rend (mem, rej_geo,
    moteur) ; rej_geo = triangles rejetés par le cache ; le total des rejets = rej_geo + moteur.compteurs['rej']."""
    m, t = list(ID), [0, 0, 0]
    vue = (0, 0, 256, 256, 1)
    cache_r = {}                    # n -> (xs, ys, zs, c) ou 'derriere' ou 'hors'
    out = []
    rej = 0
    i = 0
    while i < len(words):
        code, p = words[i] >> 8, words[i] & 0xFF
        n = gm.LONGUEURS.get(code, 1)
        a = words[i + 1:i + n]
        if code == 0x11:
            m, t = [signe16(w) for w in a[:9]], [signe16(w) for w in a[9:12]]
        elif code == 0x12:
            vue = (signe16(a[0]), signe16(a[1]), a[2] & 0x3FF, a[3], a[4] & 0x7FFF)
        elif code == 0x13:
            r = ref_vertex(m, t, signe16(a[0]), signe16(a[1]), signe16(a[2]), vue)
            if r is None:
                cache_r[p] = 'derriere'
            elif not (-32768 <= r[0] <= 32767 and -32768 <= r[1] <= 32767):
                cache_r[p] = 'hors'
            else:
                cache_r[p] = (r[0], r[1], r[2], a[3])
        elif code == 0x14:
            e = [cache_r.get(k, 'invalide') for k in (p, a[0] >> 8, a[0] & 0xFF)]
            if any(isinstance(x, str) for x in e):
                rej += 1
                for cause in ('invalide', 'derriere', 'hors'):
                    if cause in e:
                        CAUSES[cause] += 1
                        break
            else:
                out += gm.tri_2d_mots(*e)
        else:
            out += words[i:i + n]
        i += n
    arr = np.zeros(1 << 22, dtype=np.uint16)
    mo = G.Moteur(arr, tri_2d=True)
    mo.execute(out)
    return arr, rej, mo


def lire_mem(arr, base, w, h):
    return arr[base:base + w * h].reshape(h, w)


# =====================================================================================================================
#  La suite (a)-(g) : elle prend le MODULE du modèle en paramètre pour pouvoir être rejouée sur des mutants
# =====================================================================================================================
def suite(G, complet=True):
    # ------------------------------------------------------------------ (a) valeurs au reset
    arr, _, m = mk(G)
    check('(a) reset : matrice identité (m00 = m11 = m22 = 16 384, le reste 0), t = (0, 0, 0)', m.m == ID and m.t == [0, 0, 0])
    check('(a) reset : vue cx = cy = 0, f = 256, K = 256, NEAR = 1', (m.cx, m.cy, m.f, m.K, m.near) == (0, 0, 256, 256, 1))
    check('(a) reset : les 256 entrées du cache sont invalides (comportent comme « derrière », R22)',
          len(m.cache) == 256 and all(e[4] == G.FLAG_DERRIERE for e in m.cache))
    m.execute(SM([9, 8, 7, 6, 5, 4, 3, 2, 1], [1, 2, 3]) + SV(1, 2, 3, 4, 5) + VX(7, 1, 2, 3, 0x1234))
    m.reset()
    check('(a) reset() remet tout (matrice, vue, cache)', m.m == ID and (m.cx, m.cy, m.f, m.K, m.near) == (0, 0, 256, 256, 1)
          and m.cache[7][4] == G.FLAG_DERRIERE and m.acces['vtx'] == 0)
    # les 4 codes sont sautés avec geo = False (étape 6), avec leur longueur
    arr2, _, m2 = mk(G, geo=False)
    ext = SM(ID, [0, 0, 0]) + SV(0, 0, 256, 256, 1) + VX(0, 1, 2, 3, 4) + TR(0, 1, 2) + rect(0, 0, 4, 4, 0x1234)
    m2.execute(ext)
    check('(a) geo=False : SET_MATRIX, SET_VIEW, VERTEX, TRI sautés avec leur longueur (13, 6, 5, 2 mots), sans effet ni GFX_CERR ; le FILL_RECT suivant est exécuté',
          m2.compteurs['cerr'] == 0 and m2.compteurs['rej'] == 0 and not hasattr(m2, 'cache') and arr2[3 * 16 + 3] == 0x1234 and arr2[4 * 16] == 0)
    # geo = True ne change rien à une liste 2D + TRI_2D (même mémoire, mêmes compteurs et accès)
    if complet:
        for seed in range(6):
            surfs = [(0, 64, 40), (0x2000, 64, 40), (0x4000, 32, 32), (0x6000, 48, 24)]
            words = G.liste_aleatoire(random.Random(seed), 80, surfs, avec_3d=False) + G.liste_triangles(random.Random(seed), 20, 64, 40, base=0, zbase=0x4000)
            res = []
            for geo in (False, True):
                mm = np.zeros(1 << 22, dtype=np.uint16)
                mo = G.Moteur(mm, tri_2d=True, geo=geo)
                mo.execute(words)
                res.append((mm.tobytes(), mo.compteurs, {k: mo.acces[k] for k in ('rafales', 'mots', 'pas', 'tri', 'tri_court', 'boite')}))
            check(f'(a) liste 2D + TRI_2D aléatoire n° {seed} : geo=True = geo=False (mémoire, compteurs, accès)', res[0] == res[1])

    # ------------------------------------------------------------------ (b) cas calculés à la main
    # 1. reset : identité, f = 256, cx = cy = 0, K = 256. Sommet (100, 50, 512) : xe = 100, ye = 50, ze = 512.
    #    qx = 100·256·16 / 512 = 800 (exact), qy = 50·256·16 / 512 = 400 ; xs = 0 + 800, ys = 0 − 400 ; zs = 256·65 536 / 512 = 32 768.
    arr, _, m = mk(G)
    m.execute(VX(0, 100, 50, 512, 0xF800))
    check('(b) identité : (100, 50, 512) → xs = 800, ys = −400, zs = 32 768 (cx = cy = 0, f = 256, K = 256)', cache(m, 0) == (800, -400, 32768, 0xF800, G.FLAG_OK), str(cache(m, 0)))
    # 2. translation (10, −20, 100) : sommet (0, 0, 412) → xe = 10, ye = −20, ze = 512 : qx = 10·256·16/512 = 80, qy = −20·256·16/512 = −160
    arr, _, m = mk(G)
    m.execute(SM(ID, [10, -20, 100]) + VX(1, 0, 0, 412, 1))
    check('(b) translation (10, −20, 100) : (0, 0, 412) → xs = 80, ys = +160 (ye négatif = vers le bas), zs = 32 768', cache(m, 1)[:3] == (80, 160, 32768), str(cache(m, 1)))
    # 3. rotation de 90° autour de y : m = [0 0 1 / 0 1 0 / −1 0 0] ; tz = 612
    #    (100, 0, 0) → xe = 0, ye = 0, ze = (−16 384·100 + 8 192) >> 14 = −100 (−99,5 arrondi vers le haut = −99 ? non : −1 630 208 >> 14 = −100 car −99,5 plancher = −100) + 612 = 512
    #    (0, 0, 100) → xe = (16 384·100 + 8 192) >> 14 = 100 (100,5 → 100), ze = 612 : qx = (100·256·16 + 306) / 612 = 409 906 / 612 = 669,8 → 669
    R90 = [0, 0, 16384, 0, 16384, 0, -16384, 0, 0]
    arr, _, m = mk(G)
    m.execute(SM(R90, [0, 0, 612]) + VX(2, 100, 0, 0, 2) + VX(3, 0, 0, 100, 3))
    check('(b) rotation 90° (y) : (100, 0, 0) → xe = 0, ze = 512 : xs = 0, ys = 0, zs = 32 768', cache(m, 2)[:3] == (0, 0, 32768), str(cache(m, 2)))
    check('(b) rotation 90° (y) : (0, 0, 100) → xe = 100, ze = 612 : xs = 669, ys = 0', cache(m, 3)[:2] == (669, 0), str(cache(m, 3)))
    # 4. arrondi du décalage : m00 = 0,5 (8 192) : x = 3 → 1,5 → 2 ; x = −3 → −1,5 → −1 ; x = 1 → 0,5 → 1 ; x = −1 → −0,5 → 0 (demi vers le haut)
    #    on lit xe par la projection : f = 1 000, ze = 16 (tz = 16) : xs = xe·1 000·16/16 = 1 000·xe
    arr, _, m = mk(G, vue=(0, 0, 1000, 256, 1))
    m.execute(SM([8192, 0, 0, 0, 16384, 0, 0, 0, 16384], [0, 0, 16]) + VX(0, 3, 0, 0, 0) + VX(1, -3, 0, 0, 0) + VX(2, 1, 0, 0, 0) + VX(3, -1, 0, 0, 0))
    check('(b) arrondi du >> 14 : 1,5 → 2 ; −1,5 → −1 ; 0,5 → 1 ; −0,5 → 0 (xs = 1 000·xe : 2 000, −1 000, 1 000, 0)',
          [cache(m, k)[0] for k in range(4)] == [2000, -1000, 1000, 0], str([cache(m, k)[0] for k in range(4)]))
    # 5. arrondi de la division : f = 1, ze = 32, xe = 1 : 16/32 = 0,5 → 1 ; xe = −1 : −0,5 → −1 (demi vers l'éloigné de zéro) ;
    #    xe = 2, ze = 3 : 32/3 = 10,67 → 11 ; xe = −2 : −11 ; xe = 5, ze = 3 : 80/3 = 26,67 → 27 ; xe = 4, ze = 3 : 64/3 = 21,33 → 21
    arr, _, m = mk(G, vue=(0, 0, 1, 256, 1))
    m.execute(VX(0, 1, 0, 32, 0) + VX(1, -1, 0, 32, 0) + VX(2, 2, 0, 3, 0) + VX(3, -2, 0, 3, 0) + VX(4, 5, 0, 3, 0) + VX(5, 4, 0, 3, 0))
    check('(b) arrondi de la division : 0,5 → +1 et −0,5 → −1 (demi vers l\'éloigné de zéro), 10,67 → 11, −10,67 → −11, 26,67 → 27, 21,33 → 21',
          [cache(m, k)[0] for k in range(6)] == [1, -1, 11, -11, 27, 21], str([cache(m, k)[0] for k in range(6)]))
    # 6. projection d'un point connu : cx = 5 120 (320 px), cy = 2 880 (180 px), f = 400, K = 320 : (150, 150, 700) → qx = (150·400·16 + 350) / 700
    #    = 960 350 / 700 = 1 371,9 → 1 371 ; xs = 6 491 ; ys = 2 880 − 1 371 = 1 509 ; zs = 320·65 536 / 700 = 29 959,3 → 29 959
    arr, _, m = mk(G, W=640, H_=360, vue=(5120, 2880, 400, 320, 1))
    m.execute(VX(9, 150, 150, 700, 0x07E0) + VX(10, -150, -150, 700, 0x001F))
    check('(b) projection (cx = 5 120, cy = 2 880, f = 400, K = 320) : (150, 150, 700) → xs = 6 491, ys = 1 509, zs = 29 959',
          cache(m, 9) == (6491, 1509, 29959, 0x07E0, G.FLAG_OK), str(cache(m, 9)))
    check('(b) projection symétrique : (−150, −150, 700) → xs = 5 120 − 1 371 = 3 749, ys = 2 880 + 1 371 = 4 251 (la projection est symétrique autour du centre)',
          cache(m, 10)[:2] == (3749, 4251), str(cache(m, 10)))
    # 7. zs : K = 256 ; ze = 1 024 → 16 384 ; ze = 3 000 → 5 592 ; ze = 256 → K ≥ ze : 65 535 ; ze = 2 → 65 535 (saturé) ; ze = 257 → 65 280
    arr, _, m = mk(G)
    m.execute(VX(0, 0, 0, 1024, 0) + VX(1, 0, 0, 3000, 0) + VX(2, 0, 0, 256, 0) + VX(3, 0, 0, 2, 0) + VX(4, 0, 0, 257, 0))
    zs = [cache(m, k)[2] for k in range(5)]
    check('(b) zs = min(65 535, K·65 536 / ze) : 1 024 → 16 384 ; 3 000 → 5 592 ; 256 → 65 535 ; 2 → 65 535 ; 257 → 65 280', zs == [16384, 5592, 65535, 65535, 65280], str(zs))
    # 8. plan proche : NEAR = 1 (reset) : ze = 1 est derrière, ze = 2 est dessiné ; NEAR = 100 : 100 derrière, 101 dessiné ; NEAR = 0 : 0 derrière, 1 dessiné
    arr, _, m = mk(G)
    m.execute(VX(0, 0, 0, 1, 0) + VX(1, 0, 0, 2, 0) + SV(0, 0, 256, 256, 100) + VX(2, 0, 0, 100, 0) + VX(3, 0, 0, 101, 0)
              + SV(0, 0, 256, 256, 0) + VX(4, 0, 0, 0, 0) + VX(5, 0, 0, 1, 0) + VX(6, 0, 0, -1, 0))
    fl = [cache(m, k)[4] for k in range(7)]
    D_, O_ = G.FLAG_DERRIERE, G.FLAG_OK
    check('(b) plan proche : ze ≤ NEAR est derrière (NEAR = 1 : ze 1 derrière, 2 dessiné ; NEAR = 100 : 100 / 101 ; NEAR = 0 : 0 derrière, 1 dessiné, −1 derrière)',
          fl == [D_, O_, D_, O_, D_, O_, D_], str(fl))
    check('(b) sommet derrière : xs, ys, zs non définis (None, R25), la couleur est gardée ; ze = 1 avec NEAR = 0 : division par 1, zs = 65 535',
          cache(m, 4)[:3] == (None, None, None) and cache(m, 5)[2] == 65535)
    arr, _, m = mk(G)
    m.execute(SV(0, 0, 256, 256, 32767) + VX(0, 0, 0, 32767, 0xABCD))
    check('(b) NEAR = 32 767 : tout sommet est derrière (ze ≤ 32 767), la couleur est quand même rangée', cache(m, 0)[4] == D_ and cache(m, 0)[3] == 0xABCD)
    # 9. hors format S12.4 : cx = 32 767, f = 1, ze = 16 : xe = 0 → xs = 32 767 (dedans) ; xe = 1 → qx = (16 + 8)/16 = 1 → xs = 32 768 (hors)
    arr, _, m = mk(G, vue=(32767, 0, 1, 256, 1))
    m.execute(VX(0, 0, 0, 16, 0) + VX(1, 1, 0, 16, 0))
    check('(b) hors format, bord droit : xs = 32 767 dedans, xs = 32 768 (= 2 048 pixels) hors', (cache(m, 0)[4], cache(m, 0)[0], cache(m, 1)[4], cache(m, 1)[0]) == (O_, 32767, G.FLAG_HORS, 32768), str((cache(m, 0), cache(m, 1))))
    arr, _, m = mk(G, vue=(-32768, 0, 1, 256, 1))
    m.execute(VX(0, 0, 0, 16, 0) + VX(1, -1, 0, 16, 0))
    check('(b) hors format, bord gauche : xs = −32 768 dedans, xs = −32 769 hors', (cache(m, 0)[4], cache(m, 1)[4], cache(m, 1)[0]) == (O_, G.FLAG_HORS, -32769), str((cache(m, 0), cache(m, 1))))
    arr, _, m = mk(G, vue=(0, -32768, 1, 256, 1))
    m.execute(VX(0, 0, 0, 16, 0) + VX(1, 0, 1, 16, 0))
    check('(b) hors format, bord haut : ys = −32 768 dedans, ye = 1 → qy = 1 → ys = cy − 1 = −32 769 hors', (cache(m, 0)[4], cache(m, 1)[4], cache(m, 1)[1]) == (O_, G.FLAG_HORS, -32769), str((cache(m, 0), cache(m, 1))))
    arr, _, m = mk(G, vue=(0, 32767, 1, 256, 1))
    m.execute(VX(0, 0, 0, 16, 0) + VX(1, 0, -1, 16, 0))
    check('(b) hors format, bord bas : ys = 32 767 dedans, ye = −1 → ys = 32 768 hors', (cache(m, 0)[4], cache(m, 1)[4], cache(m, 1)[1]) == (O_, G.FLAG_HORS, 32768), str((cache(m, 0), cache(m, 1))))
    # 10. sat16 : xe = ((32 767·32 767 + 8 192) >> 14) + 0 = 65 531 → saturé à 32 767 ; xe + tx : 30 000 + 30 000 → 32 767 ; ze = −40 000 → −32 768 (derrière)
    arr, _, m = mk(G, vue=(0, 0, 1, 256, 1))
    m.execute(SM([32767, 0, 0, 0, 16384, 0, 0, 0, 16384], [0, 0, 32767]) + VX(0, 32767, 0, 0, 0) + SM(ID, [30000, 0, 5000]) + VX(1, 30000, 0, 0, 0)
              + SM(ID, [0, 0, -30000]) + VX(2, 0, 0, -30000, 0))
    # (32 767, 0, 0) : xe = 32 767 (sat), ze = 32 767 (tz) ; xs = (32 767·16 + 16 383) / 32 767 = 16 (qx = 16,5 → 16 : 524 272 + 16 383 = 540 655 / 32 767 = 16,5 → 16)
    # (30 000, 0, 0) avec t = (30 000, 0, 5 000) : xe = 60 000 → 32 767 (saturé), ze = 5 000 : qx = (32 767·16 + 2 500) / 5 000 = 526 772 / 5 000 = 105,35 → 105
    check('(b) sat16 de xe : 65 531 → 32 767 (xs = 16 pour ze = 32 767) ; 60 000 → 32 767 (xs = 105 pour ze = 5 000) ; ze = −60 000 → −32 768 : derrière',
          cache(m, 0)[0] == 16 and cache(m, 1)[0] == 105 and cache(m, 2)[4] == D_, str((cache(m, 0), cache(m, 1), cache(m, 2))))

    # ------------------------------------------------------------------ (c) les rejets
    vue_c = (16 * 8, 16 * 6, 256, 256, 1)                # centre d'une cible de 16 × 12
    # un triangle bien visible dans une cible de 16 × 12 : sommets 0, 1, 2 ; ze = 512 → 1 pixel = 2 unités
    def tri_visible(m, i0=0, i1=1, i2=2, ze=512):
        m.execute(VX(0, -10, -8, ze, 0xF800) + VX(1, 10, -8, ze, 0x07E0) + VX(2, 0, 10, ze, 0x001F) + TR(i0, i1, i2))
    # cible 16 × 12, cx = 128, cy = 96, f = 256, ze = 512 : 1 unité = 8 (1/16 de pixel) ; sommets (−10, −8), (10, −8), (0, 10) :
    #   V0 = (48, 160), V1 = (208, 160), V2 = (128, 16) en S12.4 = pixels (3, 10), (13, 10), (8, 1) ;
    #   D(0, 1, 2) = (208 − 48)·(16 − 160) − (128 − 48)·(160 − 160) = 160·(−144) = −23 040 < 0 : face arrière ; D(0, 2, 1) = +23 040 : face avant
    #   aire = 23 040 / 2 / 256 = 45 pixels carrés ; zs = 256·65 536 / 512 = 32 768 aux trois sommets (Z constant)
    arr, _, m = mk(G, vue=vue_c, etat=0x0F)
    tri_visible(m, 0, 1, 2)
    check('(c) face arrière : D(0, 1, 2) = −23 040 < 0 avec SET_STATE[3] = 1 : GFX_REJ = 1, rien d\'écrit', m.compteurs['rej'] == 1 and not arr[:16 * 12].any(), str(m.compteurs))
    arr, _, m = mk(G, vue=vue_c, etat=0x0F)
    tri_visible(m, 0, 2, 1)
    cov = (arr[:16 * 12] != 0).sum()
    zz = arr[ZB:ZB + 16 * 12][arr[:16 * 12] != 0]
    check(f'(c) face avant : D(0, 2, 1) = +23 040 > 0 : dessiné, aucun rejet, aire 45 pixels carrés ({cov} pixels), Z = 32 768 partout (zs aux 3 sommets), GFX_PIX = couleur + Z',
          m.compteurs['rej'] == 0 and 40 <= cov <= 50 and (zz == 32768).all() and m.compteurs['pix'] == 2 * cov, str((m.compteurs, cov)))
    img = arr[:16 * 12].reshape(12, 16)
    def dom(x, y):
        v = int(img[y, x])
        return int(np.argmax([(v >> 11) & 31, (v >> 5) & 63, v & 31]))
    # Gouraud : sommet 0 rouge (0xF800), sommet 1 vert (0x07E0), sommet 2 bleu (0x001F) ; près du sommet 0 → rouge, près du 1 → vert, près du 2 → bleu
    check('(c) Gouraud : près du sommet 0 (4, 9) la couleur est dominée par le rouge, près du sommet 1 (12, 9) par le vert, près du sommet 2 (8, 3) par le bleu : '
          'les 3 couleurs du cache vont aux bons sommets (i0, i1, i2)', (dom(4, 9), dom(12, 9), dom(8, 3)) == (0, 1, 2), str((dom(4, 9), dom(12, 9), dom(8, 3))))
    sens_ok = (0, 2, 1)
    rej_normal = 0
    # sans élimination des faces arrière, les deux sens sont dessinés (échange des sommets)
    arr_a, _, ma = mk(G, vue=vue_c, etat=0x07)
    tri_visible(ma, *sens_ok)
    arr_b, _, mb = mk(G, vue=vue_c, etat=0x07)
    tri_visible(mb, sens_ok[0], sens_ok[2], sens_ok[1])
    check('(c) D < 0 sans élimination (SET_STATE[3] = 0) n\'est PAS un rejet : GFX_REJ = 0, et la même couverture dans les deux sens',
          ma.compteurs['rej'] == 0 and mb.compteurs['rej'] == 0 and ((arr_a != 0) == (arr_b != 0)).all() and (arr_a != 0).sum() > 20)
    # derrière : un sommet avec ze = NEAR (1) → rejet, rien d'écrit ni lu
    for ze_bad, nom in ((1, 'ze = NEAR = 1'), (0, 'ze = 0'), (-5, 'ze < 0')):
        arr, mem, m = mk(G, vue=vue_c, trace=True)
        mem.w.clear()
        mem.r.clear()
        m.execute(VX(0, -10, -8, 512, 1) + VX(1, 10, -8, 512, 1) + VX(2, 0, 10, ze_bad, 1) + TR(*sens_ok))
        check(f'(c) un sommet derrière le plan proche ({nom}) : triangle rejeté, GFX_REJ = 1, rien lu ni écrit en SDRAM',
              m.compteurs['rej'] == 1 and not mem.w and not mem.r and m.compteurs['pix'] == 0, f'{m.compteurs} {len(mem.w)} {len(mem.r)}')
    arr, _, m = mk(G, vue=vue_c)
    m.execute(VX(0, -10, -8, 512, 1) + VX(1, 10, -8, 512, 1) + VX(2, 0, 10, 2, 1) + TR(*sens_ok))
    check('(c) ze = NEAR + 1 = 2 : le sommet est devant, aucun rejet par le cache (le triangle énorme est découpé à la cible)', m.compteurs['rej'] == 0 and (arr[:16 * 12] != 0).sum() > 0)
    # hors format
    for cx_, nom in ((32767, 'xs = 32 768'), (-32768, 'xs = −32 769')):
        arr, mem, m = mk(G, vue=(cx_, 96, 1, 256, 1), trace=True)
        mem.w.clear()
        dx = 1 if cx_ > 0 else -1
        m.execute(VX(0, 0, 0, 16, 1) + VX(1, 0, 8, 16, 1) + VX(2, dx, 0, 16, 1) + TR(0, 1, 2) + TR(0, 2, 1))
        check(f'(c) un sommet hors format S12.4 ({nom}) : les deux triangles sont rejetés (GFX_REJ = 2), rien d\'écrit', m.compteurs['rej'] == 2 and not mem.w, f'{m.compteurs}')
    for cy_, ye_, nom in ((-32768, 1, 'ys = −32 769'), (32767, -1, 'ys = 32 768')):
        arr, mem, m = mk(G, vue=(96, cy_, 1, 256, 1), trace=True)
        mem.w.clear()
        m.execute(VX(0, 0, 0, 16, 1) + VX(1, 8, 0, 16, 1) + VX(2, 0, ye_, 16, 1) + TR(0, 1, 2) + TR(0, 2, 1))
        check(f'(c) un sommet hors format S12.4 ({nom}) : les deux triangles sont rejetés (GFX_REJ = 2), rien d\'écrit', m.compteurs['rej'] == 2 and not mem.w, f'{m.compteurs}')
    # un sommet à la limite (xs = 32 767) n'est pas rejeté par le cache (le triangle est dessiné ou pas selon D, mais pas de rejet de géométrie)
    arr, _, m = mk(G, vue=(32767, 96, 1, 256, 1))
    m.execute(VX(0, 0, 0, 16, 1) + VX(1, 0, 8, 16, 1) + VX(2, 0, 4, 16, 1) + TR(0, 1, 2))
    check('(c) xs = 32 767 (limite, dedans) : pas de rejet de géométrie ; ici D = 0 (3 points alignés) : un seul rejet', m.compteurs['rej'] == 1, str(m.compteurs))
    # entrée de cache jamais écrite
    arr, mem, m = mk(G, vue=vue_c, trace=True)
    mem.w.clear()
    mem.r.clear()
    m.execute(VX(0, -10, -8, 512, 1) + VX(1, 10, -8, 512, 1) + TR(0, 1, 77) + TR(77, 0, 1) + TR(200, 201, 202))
    check('(c) entrée de cache jamais écrite (R22) : les 3 TRI sont rejetés, GFX_REJ = 3, rien lu ni écrit', m.compteurs['rej'] == 3 and not mem.w and not mem.r, str(m.compteurs))
    # D = 0
    arr, mem, m = mk(G, vue=vue_c, trace=True)
    mem.w.clear()
    m.execute(VX(0, -10, -8, 512, 1) + VX(1, 0, 0, 512, 1) + VX(2, 10, 8, 512, 1) + TR(0, 1, 2) + TR(0, 0, 1) + TR(2, 1, 1) + TR(1, 1, 1))
    check('(c) D = 0 : 3 sommets alignés, indices égaux (i0 = i1, i1 = i2) : 4 TRI, GFX_REJ = 4, rien d\'écrit', m.compteurs['rej'] == 4 and not mem.w, str(m.compteurs))
    # un seul rejet par triangle même avec plusieurs raisons (derrière ET hors format ET D = 0)
    arr, _, m = mk(G, vue=(32767, 96, 1, 256, 1))
    m.execute(VX(0, 0, 0, 1, 1) + VX(1, 5, 0, 16, 1) + VX(2, 0, 0, 1, 1) + TR(0, 1, 2) + TR(0, 0, 0))
    check('(c) un seul GFX_REJ par triangle même avec plusieurs raisons (derrière + hors format + D = 0)', m.compteurs['rej'] == 2, str(m.compteurs))
    # boîte vide : triangle entièrement hors de la cible : PAS un rejet
    arr, _, m = mk(G, vue=(16 * 100, 16 * 100, 256, 256, 1))
    m.execute(VX(0, -10, -8, 512, 1) + VX(1, 10, -8, 512, 1) + VX(2, 0, 10, 512, 1) + TR(0, 1, 2) + TR(0, 2, 1))
    check('(c) triangle entièrement hors de la cible : pas un rejet (§11.2 : la boîte est découpée), GFX_REJ = 0 (SET_STATE avec faces arrière : 1 des 2 sens)', m.compteurs['rej'] in (0, 1) and not arr[:16 * 12].any())
    # un VERTEX derrière ne rend pas le triangle invalide pour toujours : il suffit de renvoyer le sommet
    arr, _, m = mk(G, vue=vue_c)
    m.execute(VX(0, -10, -8, 512, 1) + VX(1, 10, -8, 512, 1) + VX(2, 0, 10, 0, 1) + TR(*sens_ok))
    r1 = m.compteurs['rej']
    m.execute(VX(2, 0, 10, 512, 1) + TR(*sens_ok))
    check('(c) un VERTEX n écrase l\'entrée n : après un sommet derrière, un nouveau VERTEX devant rend le triangle dessinable (GFX_REJ + 0)', r1 == 1 and m.compteurs['rej'] == 1 and (arr[:16 * 12] != 0).sum() > 20)

    # ------------------------------------------------------------------ (d) le cache et les registres
    # R21 : SET_MATRIX après VERTEX ne change pas les sommets rangés ; le TRI utilise l'ancienne projection
    arr, _, m = mk(G, vue=vue_c)
    m.execute(VX(0, -10, -8, 512, 1) + VX(1, 10, -8, 512, 1) + VX(2, 0, 10, 512, 1))
    avant = [cache(m, k) for k in range(3)]
    m.execute(SM([0] * 9, [0, 0, 0]) + SV(0, 0, 999, 9, 9))
    check('(d) R21 : SET_MATRIX et SET_VIEW ne changent pas les sommets déjà dans le cache', [cache(m, k) for k in range(3)] == avant)
    m.execute(TR(*sens_ok))
    check('(d) R21 : un TRI après une matrice nulle dessine encore avec les anciennes projections (GFX_REJ = 0)', m.compteurs['rej'] == 0 and (arr[:16 * 12] != 0).sum() > 20)
    # la matrice nulle fait un sommet à ze = tz
    arr, _, m = mk(G)
    m.execute(SM([0] * 9, [7, 8, 600]) + VX(0, 123, -456, 789, 1))
    check('(d) matrice nulle : xe = tx, ye = ty, ze = tz (xs = 7·4 096/600 = 48, ys = −8·4 096/600 = −55)', cache(m, 0)[:2] == (48, -55), str(cache(m, 0)))
    # bits ignorés de SET_VIEW (R23) et de l'en-tête
    arr, _, m = mk(G)
    m.execute([H(0x12, 0x5A), 0x0010, 0x0020, 0xFC00 | 300, 0xFFFF, 0x8000 | 77])
    check('(d) SET_VIEW : f = bits [9:0] (0xFD2C → 300), NEAR = bits [14:0] (0x804D → 77), K = 65 535, cx = 16, cy = 32 ; p ignoré',
          (m.cx, m.cy, m.f, m.K, m.near) == (16, 32, 300, 65535, 77), str((m.cx, m.cy, m.f, m.K, m.near)))
    m.execute([H(0x12), 0xFFFF, 0x8000, 1023, 0, 0])
    check('(d) SET_VIEW : cx = 0xFFFF → −1, cy = 0x8000 → −32 768 (signés), f = 1 023, K = 0, NEAR = 0', (m.cx, m.cy, m.f, m.K, m.near) == (-1, -32768, 1023, 0, 0))
    m.execute([H(0x11, 0xA5)] + [0x8000, 0x7FFF, 0xFFFF, 1, 2, 3, 4, 5, 6] + [0xFFFF, 0x8000, 0x7FFF])
    check('(d) SET_MATRIX : coefficients et translation signés 16 bits (−32 768, 32 767, −1…) ; p ignoré', m.m == [-32768, 32767, -1, 1, 2, 3, 4, 5, 6] and m.t == [-1, -32768, 32767], str((m.m, m.t)))
    # VERTEX : x, y, z signés ; p = n ; TRI : p = i0, mot = {i1, i2}
    arr, _, m = mk(G)
    m.execute(VX(255, -1, -2, 600, 0x1234) + VX(0, 0xFFFF & -3, 0, 600, 5))
    # (−1, −2, 600) : xe = −1, ye = −2, ze = 600, f = 256 : qx = −((16 · 256 + 300) / 600) = −7 (4 396 / 600 = 7,3), qy = −14 → xs = −7, ys = +14
    check('(d) VERTEX 255 et VERTEX 0 : numéros 0-255 ; x signé (0xFFFD = −3) ; (−1, −2, 600) → xs = −7, ys = 14', cache(m, 255)[:2] == (-7, 14) and cache(m, 255)[3] == 0x1234 and cache(m, 0)[0] < 0, str((cache(m, 255), cache(m, 0))))
    # troncature d'une commande incomplète : les mots attendent la suite (R10/R29)
    arr, _, m = mk(G)
    w = VX(3, 100, 50, 512, 7)
    m.execute(w[:3])
    check('(d) VERTEX incomplet (3 mots sur 5) : attend la suite', len(m.pendant) == 3 and cache(m, 3)[4] == G.FLAG_DERRIERE)
    m.execute(w[3:])
    check('(d) VERTEX complété : exécuté', not m.pendant and cache(m, 3)[:3] == (800, -400, 32768))

    # ------------------------------------------------------------------ (f)(1) géométrie indépendante exacte (fractions)
    rng = random.Random(7)
    n_ok = n_der = n_hors = 0
    mauvais = None
    nb = 4000 if complet else 700
    arr, _, m = mk(G)
    for it in range(nb):
        rot = (rng.uniform(-180, 180), rng.uniform(-180, 180), rng.uniform(-180, 180))
        if rng.random() < 0.15:
            mat = [rng.choice((-32768, 32767, 0, rng.randrange(-32768, 32768))) for _ in range(9)]
        else:
            mat = gm.matrice_rotation(*rot, rng.choice((1.0, 0.5, 1.9, rng.uniform(0.1, 1.9))))
        tt = [rng.choice((rng.randrange(-2000, 2000), rng.randrange(-32768, 32768), 0)) for _ in range(3)]
        tt[2] = rng.choice((tt[2], rng.randrange(0, 1500), rng.randrange(0, 4)))
        vue = (rng.choice((0, 5120, rng.randrange(-32768, 32768))), rng.choice((0, 2880, rng.randrange(-32768, 32768))),
               rng.choice((256, rng.randrange(1024), 1023, 0)), rng.choice((256, rng.randrange(65536), 320)), rng.choice((1, 0, 5, 300, 32767, rng.randrange(0, 2000))))
        x, y, z = (rng.choice((rng.randrange(-300, 301), rng.randrange(-32768, 32768), 32767, -32768)) for _ in range(3))
        m.execute(SM(mat, tt) + SV(*vue) + VX(it & 255, x, y, z, 0))
        r = ref_vertex(mat, tt, x, y, z, vue)
        e = cache(m, it & 255)
        if r is None:
            ok = e[4] == G.FLAG_DERRIERE
            n_der += 1
        else:
            hors = not (-32768 <= r[0] <= 32767 and -32768 <= r[1] <= 32767)
            ok = e[:3] == r[:3] and e[4] == (G.FLAG_HORS if hors else G.FLAG_OK)
            n_hors += hors
            n_ok += not hors
        if not ok and mauvais is None:
            mauvais = (mat, tt, vue, (x, y, z), r, e)
    check(f'(f) {nb} VERTEX aléatoires (matrices, translations, vues, coordonnées aux bornes) : le modèle = la géométrie en fractions exactes (xs, ys, zs, drapeau) '
          f'[{n_ok} dedans, {n_hors} hors format, {n_der} derrière]', mauvais is None and n_ok > nb // 10 and n_hors > nb // 50 and n_der > nb // 10, str(mauvais))

    # ------------------------------------------------------------------ (g) scènes aléatoires : modèle = référence indépendante
    if complet:
        ns = 25
        stats = {'cube': 0, 'drawn': 0, 'rej': 0}
        mauvais = []
        W, H_ = 64, 48
        tot_rej_geo = 0
        for seed in range(ns):
            words = G.scene_aleatoire(random.Random(1000 + seed), n=7, w=W, h=H_, base=0, zbase=ZB)
            mem = np.zeros(1 << 22, dtype=np.uint16)
            mo = G.Moteur(mem, geo=True)
            mo.execute(words)
            ref, rej_geo, mr = reference_scene(G, words, W, H_)
            tot_rej_geo += rej_geo
            same = (mem[:2 * ZB] == ref[:2 * ZB]).all() and (mem[ZB:ZB + W * H_] == ref[ZB:ZB + W * H_]).all()
            if not (same and mo.compteurs['rej'] == rej_geo + mr.compteurs['rej'] and mo.compteurs['pix'] == mr.compteurs['pix'] and not mo.pendant and mo.compteurs['cerr'] == 0):
                mauvais.append((seed, bool(same), mo.compteurs, rej_geo, mr.compteurs))
            stats['drawn'] += mo.acces['tri']
            stats['rej'] += mo.compteurs['rej']
        check(f'(g) {ns} scènes aléatoires 64 × 48 (gfx_model.scene_aleatoire) : SDRAM, GFX_REJ et GFX_PIX = ceux d\'une géométrie en fractions + le Moteur de l\'étape 6 '
              f'[{stats["drawn"]} triangles dessinés, {stats["rej"]} rejetés dont {tot_rej_geo} par le cache]',
              not mauvais and stats['drawn'] > 300 and tot_rej_geo > 150, str(mauvais[:2]))
        check(f'(g) le générateur couvre les trois causes de rejet par le cache : entrée jamais écrite {CAUSES["invalide"]}, sommet derrière {CAUSES["derriere"]}, hors format {CAUSES["hors"]} (chacune ≥ 10)',
              all(v >= 10 for v in CAUSES.values()), str(CAUSES))


def rect(x, y, w, h, c):
    return [H(3), x & 0xFFFF, y & 0xFFFF, w & 0xFFFF, h & 0xFFFF, c]


# =====================================================================================================================
#  (e) la division séquentielle et les largeurs de bits
# =====================================================================================================================
def test_division():
    rng = random.Random(11)
    bad = None
    n = 0
    cas = [(0, 1), (1, 1), ((1 << 29) - 1, 1), (536363007, 1), (536363007, 32767), (536363007, 2), (1, 32767), (32767, 32767), (32766, 32767)]
    cas += [(rng.randrange(1 << 29), rng.choice((1, 2, 3, 7, 32767, 32766, rng.randrange(1, 32768)))) for _ in range(60000)]
    for (a, d) in cas:
        q, r = gm.div_sequentielle(a, d, 29)
        n += 1
        if (q, r) != (a // d, a % d) or r >= d:
            bad = (a, d, q, r)
            break
    check(f'(e) div_sequentielle (29 pas : qx, qy) = division entière, quotient ET reste, sur {n} cas dont les bornes (n < 2^29, ze de 1 à 32 767)', bad is None, str(bad))
    bad = None
    cas = [(0, 1), (0, 2), (1, 2), (255, 256), (256, 257), (65535, 65536 - 1), (256, 32767), (65535, 32767), (320, 700), (1, 1)]
    cas += [(rng.randrange(65536), rng.randrange(1, 32768)) for _ in range(60000)]
    for (K, ze) in cas:
        if gm.geo_zs_sequentiel(K, ze) != min(65535, (K * 65536) // ze):
            bad = (K, ze)
            break
    check('(e) geo_zs_sequentiel (K ≥ ze → 65 535, sinon 16 pas depuis r = K) = min(65 535, K·65 536 // ze) sur 60 000 cas aléatoires et les bornes', bad is None, str(bad))
    # largeurs
    nmax = 32768 * 1023 * 16 + 32767 // 2
    check(f'(e) largeurs : le numérateur de qx, qy est au plus {nmax:,} < 2^29 = {1 << 29:,} (29 bits), le quotient aussi ; xs = cx + qx tient sur 31 bits signés ; '
          f'xe·f sur 26 bits signés ; somme de 3 produits Q2.14 × S16 + 8 192 sur 34 bits signés',
          nmax < (1 << 29) and abs(-32768 * 1023) < (1 << 25) and 3 * 32768 * 32768 + 8192 < (1 << 33) and (nmax // 1 + 32768) < (1 << 30))
    # une division « une fois sur 3 » : tous les couples de bits extrêmes d'un VERTEX sont dans la tolérance
    arr = np.zeros(1 << 22, dtype=np.uint16)
    m = gm.Moteur(arr, geo=True)
    m.execute(SV(-32768, 32767, 1023, 65535, 0) + SM([-32768] * 9, [0, 0, 0]) + VX(0, -32768, -32768, -32768, 0) + VX(1, 32767, 32767, 32767, 0)
              + SM(ID, [0, 0, 1]) + VX(2, 32767, -32768, 0, 0))
    e0, e1, e2 = m.cache[0], m.cache[1], m.cache[2]
    # (−32 768, −32 768, −32 768) avec m = −32 768 partout : xe = ye = ze = 3·(−32 768)·(−32 768) / 16 384 → saturés à 32 767 (f = 1 023, K = 65 535, NEAR = 0)
    # (32 767, 32 767, 32 767) : somme = −3·32 768·32 767/16 384 → −196 602 → saturés à −32 768 : derrière
    # (32 767, −32 768, 0) avec m = −32 768 et t = (0, 0, 1) : xe = (−32 768·32 767 + 32 768·32 768)/16 384 ≈ 2 → ze = 1 + 0 : division par 1
    check('(e) bornes d\'un VERTEX : somme saturée à +32 767 (ze = 32 767) sans débordement ; saturée à −32 768 (derrière) ; ze = 1 (NEAR = 0) : quotient de 29 bits',
          e0[4] != gm.FLAG_DERRIERE and e1[4] == gm.FLAG_DERRIERE and e2[4] != gm.FLAG_DERRIERE, str((e0, e1, e2)))
    ref = [ref_vertex([-32768] * 9, [0, 0, 0], -32768, -32768, -32768, (-32768, 32767, 1023, 65535, 0)),
           ref_vertex([-32768] * 9, [0, 0, 0], 32767, 32767, 32767, (-32768, 32767, 1023, 65535, 0))]
    check('(e) ces bornes = la géométrie en fractions', ref[0] is not None and ref[0][:3] == e0[:3] and ref[1] is None, str((ref, e0)))


# =====================================================================================================================
#  (f)(2) géométrie en FLOTTANTS : écart borné et expliqué
# =====================================================================================================================
def test_flottants():
    rng = random.Random(21)
    worst = {'xy': 0.0, 'z': 0.0}
    n = 0
    arr = np.zeros(1 << 22, dtype=np.uint16)
    m = gm.Moteur(arr, geo=True)
    viol = None
    for it in range(3000):
        rot = (rng.uniform(-180, 180), rng.uniform(-180, 180), rng.uniform(-180, 180))
        ech = rng.uniform(0.2, 1.9)
        mat = gm.matrice_rotation(*rot, ech)
        R = gm.rot_flottant(*rot, ech)
        cx, cy = rng.randrange(0, 16 * 640), rng.randrange(0, 16 * 360)
        f = rng.randrange(100, 1024)
        K = rng.randrange(100, 2000)
        t = [rng.randrange(-300, 300), rng.randrange(-300, 300), rng.randrange(400, 3000)]
        v = [rng.randrange(-300, 301) for _ in range(3)]
        m.execute(SM(mat, t) + SV(cx, cy, f, K, 1) + VX(it & 255, *v, 0))
        e = m.cache[it & 255]
        Xe = [sum(R[i][j] * v[j] for j in range(3)) + t[i] for i in range(3)]
        if Xe[2] < 3 or e[4] != gm.FLAG_OK:
            continue
        # erreurs sur xe, ye, ze (entiers) : arrondi ± 0,5 ; coefficients Q2.14 : ± 2^-15 chacun
        eps = 0.5 + sum(abs(c) for c in v) * 2.0 ** -15
        ze = Xe[2]
        # projection : xs/16 = cx/16 + f·Xe/Ze (pixels) ; en 1/16 de pixel : 16 f Xe/Ze ; dérivée : 16 f (dXe/Ze + Xe dZe/Ze²) ; + 1/2 d'arrondi
        bx = 0.5 + 16 * f * (eps / (ze - eps) + abs(Xe[0]) * eps / ((ze - eps) * ze))
        by = 0.5 + 16 * f * (eps / (ze - eps) + abs(Xe[1]) * eps / ((ze - eps) * ze))
        fx = cx + 16 * f * Xe[0] / ze
        fy = cy - 16 * f * Xe[1] / ze
        fz = K * 65536 / ze
        bz = 1.0 + K * 65536 * eps / ((ze - eps) * ze)
        dx, dy, dz = abs(e[0] - fx), abs(e[1] - fy), abs(e[2] - min(65535, fz))
        if fz < 65535:
            worst['z'] = max(worst['z'], dz / bz)
        worst['xy'] = max(worst['xy'], dx / bx, dy / by)
        n += 1
        if (dx > bx or dy > by or (fz < 65535 and dz > bz)) and viol is None:
            viol = (rot, ech, f, K, t, v, e, (fx, fy, fz), (bx, by, bz))
    check(f'(f) {n} sommets aléatoires, géométrie réelle en flottants (rotation exacte, projection exacte) : écart du modèle ≤ borne théorique '
          f'0,5 + 16·f·(ε/ze + |xe|·ε/ze²) (xs, ys en 1/16 de pixel) et 1 + K·65 536·ε/ze² (zs), ε = 0,5 + 2^-15·Σ|coordonnées| ; plus grand rapport mesuré xy {worst["xy"]:.2f}, z {worst["z"]:.2f}',
          viol is None and n > 2000, str(viol))
    print('      (écart typique expliqué : xe, ye, ze sont des ENTIERS (unité de l\'objet), donc ± 0,5 unité sur la caméra : à f = 400 et ze = 700 cela fait '
          '± 0,29 pixel ; les coefficients Q2.14 ajoutent ≤ 2^-15 × 3 × 300 unités ≈ 0,03 ; la division arrondie ajoute ± 1/32 pixel)')


# =====================================================================================================================
#  (h) le cube : faces arrière éliminées, faces avant sans trou ni doublon
# =====================================================================================================================
def enveloppe(pts):
    """Enveloppe convexe (chaîne monotone) d'une liste de points entiers, dans le sens trigonométrique du repère (x, y)."""
    pts = sorted(set(pts))
    def cross(o, a, b):
        return (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0])
    lo, up = [], []
    for p in pts:
        while len(lo) >= 2 and cross(lo[-2], lo[-1], p) <= 0:
            lo.pop()
        lo.append(p)
    for p in reversed(pts):
        while len(up) >= 2 and cross(up[-2], up[-1], p) <= 0:
            up.pop()
        up.append(p)
    return lo[:-1] + up[:-1]


def faces_visibles(angle, taille, echelle, centre, axes):
    """Nombre de faces du cube qui regardent la caméra (placée à l'origine), en FLOTTANTS : n·P < 0 (n = normale sortante dans le repère de la
    caméra, P = centre de la face) ; None si une face est presque de profil (|n·P| / |P| < 0,03 : le sens dépend de l'arrondi)."""
    R = gm.rot_flottant(axes[0] * angle, axes[1] * angle, axes[2] * angle, 1.0)
    nv = 0
    for a in range(3):
        for sg in (-1, 1):
            n_obj = [0, 0, 0]
            n_obj[a] = sg
            n = [sum(R[i][j] * n_obj[j] for j in range(3)) for i in range(3)]
            P = [sum(R[i][j] * n_obj[j] * taille * echelle for j in range(3)) + centre[i] for i in range(3)]
            d = sum(n[i] * P[i] for i in range(3)) / math.sqrt(sum(p * p for p in P))
            if abs(d) < 0.03:
                return None
            nv += d < 0
    return nv


def test_cube():
    W, H_ = 160, 120
    vue = gm.vue_ecran(W, H_, f=200, K=150, near=1)
    taille, centre = 40, (0, 0, 300)
    n_ang = n_ok = 0
    bad = []
    vis_vus = set()
    for axes in ((1.0, 2.0, 0.0), (0.0, 1.0, 0.0), (1.0, 0.0, 1.0), (3.0, 1.0, 2.0)):
        for angle in range(0, 360, 11):
            for (ctr, ech) in ((centre, 1.0), ((60, -30, 260), 0.8), ((-70, 40, 520), 1.5)):
                nv = faces_visibles(angle, taille, ech, ctr, axes)
                if nv is None:
                    continue
                arr = np.zeros(1 << 22, dtype=np.uint16)
                mem = MemTrace(arr)
                m = gm.Moteur(mem, geo=True)
                m.execute(st(0, 0, W, H_) + st(1, ZB, W, H_) + sstate(0x0F) + clear(0, 0) + vue)
                mem.w.clear()
                m.execute(sstate(0x0C) + gm.cube(angle, taille, ech, ctr, axes))                 # Gouraud + faces arrière, ni test Z ni écriture Z
                vis_vus.add(nv)
                n_ang += 1
                dessines = m.acces['tri']
                rej = m.compteurs['rej']
                ok = (dessines == 2 * nv and rej == 12 - 2 * nv)
                # la couverture : chaque pixel dont le centre est strictement dans l'enveloppe des 8 sommets est écrit EXACTEMENT une fois,
                # strictement dehors jamais, sur le bord au plus une fois
                pts = [(e[0], e[1]) for e in m.cache[:8]]
                hull = enveloppe(pts)
                ecrits = {a: c for a, c in mem.w.items() if a < W * H_}
                if ok and all(c == 1 for c in ecrits.values()):
                    ys, xs = np.mgrid[0:H_, 0:W]
                    sx, sy = 16 * xs + 8, 16 * ys + 8
                    mn = None
                    for i in range(len(hull)):
                        a, b = hull[i], hull[(i + 1) % len(hull)]
                        cr = (b[0] - a[0]) * (sy - a[1]) - (b[1] - a[1]) * (sx - a[0])
                        mn = cr if mn is None else np.minimum(mn, cr)
                    ecrit = np.zeros((H_, W), dtype=np.int64)
                    for a_, c in ecrits.items():
                        ecrit[a_ // W, a_ % W] = c
                    ok = bool(((ecrit == 1) == (mn > 0)).all() or (((mn > 0) <= (ecrit == 1)) & ((ecrit == 1) <= (mn >= 0))).all())
                    ok = ok and (ecrit[mn > 0] == 1).all() and (ecrit[mn < 0] == 0).all()
                else:
                    ok = False
                n_ok += ok
                if not ok and len(bad) < 3:
                    bad.append((axes, angle, ctr, ech, nv, dessines, rej, max(ecrits.values()) if ecrits else 0))
    check(f'(h) cube : {n_ang} poses (angles, axes, positions, échelles) : TRI dessinés = 2 × les faces tournées vers la caméra (calculées en flottants), les autres sont des faces '
          f'arrière rejetées (GFX_REJ) ; chaque pixel du contour écrit EXACTEMENT une fois (aucun trou, aucun doublon), aucun hors du contour',
          n_ok == n_ang and n_ang > 150 and vis_vus >= {1, 2, 3}, str(bad))
    # faces arrière gardées (SET_STATE[3] = 0) : les 12 triangles sont dessinés, un pixel est écrit au plus 2 fois (face avant + face arrière), et jamais plus
    arr = np.zeros(1 << 22, dtype=np.uint16)
    mem = MemTrace(arr)
    m = gm.Moteur(mem, geo=True)
    m.execute(st(0, 0, W, H_) + st(1, ZB, W, H_) + vue)
    mem.w.clear()
    m.execute(sstate(0x04) + gm.cube(30, taille, 1.0, centre, (1.0, 2.0, 0.0)))
    cnt = [c for a, c in mem.w.items() if a < W * H_]
    check('(h) cube, faces arrière gardées (SET_STATE = 0x04) : 12 triangles dessinés, aucun rejet, pixels écrits 2 fois à l\'intérieur (face avant + face arrière), jamais plus',
          m.acces['tri'] == 12 and m.compteurs['rej'] == 0 and max(cnt) == 2 and cnt.count(2) > 100, f'{m.acces} {m.compteurs} {max(cnt)}')
    # cube avec test Z : l'image est la même que sans faces arrière (les faces arrière sont cachées par les avant)
    res = []
    for etat in (0x0F, 0x07):
        arr = np.zeros(1 << 22, dtype=np.uint16)
        mo = gm.Moteur(arr, geo=True)
        mo.execute(st(0, 0, W, H_) + st(1, ZB, W, H_) + sstate(etat) + clear(0, 0) + vue + gm.cube(30, taille, 1.0, centre, (1.0, 2.0, 0.0)))
        res.append(arr[:W * H_].copy())
    check('(h) cube avec test Z : l\'image avec faces arrière gardées (0x07) = l\'image avec faces arrière éliminées (0x0F) (les faces arrière sont derrière les faces avant)',
          (res[0] == res[1]).all() and (res[0] != 0).sum() > 1000)
    # deux cubes, l'un derrière l'autre : le test Z donne le même résultat quel que soit l'ordre
    imgs = []
    for ordre in (0, 1):
        arr = np.zeros(1 << 22, dtype=np.uint16)
        mo = gm.Moteur(arr, geo=True)
        mo.execute(st(0, 0, W, H_) + st(1, ZB, W, H_) + sstate(0x0F) + clear(0, 0) + vue)
        cs = [gm.cube(20, 30, 1.0, (10, 0, 280), n0=0), gm.cube(50, 40, 1.0, (-10, 10, 380), n0=8)]
        for c in (cs if ordre == 0 else cs[::-1]):
            mo.execute(c)
        imgs.append(arr[:W * H_].copy())
    check('(h) deux cubes qui se recouvrent : le test Z donne la même image quel que soit l\'ordre de dessin (le plus proche gagne)', (imgs[0] == imgs[1]).all() and (imgs[0] != 0).sum() > 1000)


# =====================================================================================================================
#  (i) la carte émulée
# =====================================================================================================================
def push(g, words, t0=1000, dt=10):
    """Écrit des mots dans GFX_CMD au rythme d'un mot toutes les dt cycles CPU ; rend le cycle de la fin."""
    t = t0
    for w in words:
        g.now = t
        g.arrive = t
        g.reg_write(3, w)
        t += dt
    return t


def test_carte():
    # étape 7 : la géométrie par la FIFO
    g = GfxCard(etape=7)
    prog = st(0, 0, 16, 12) + st(1, ZB, 16, 12) + sstate(0x0F) + clear(0, 0) + SV(16 * 8, 16 * 6, 256, 256, 1) + VX(0, -10, -8, 512, 1) + VX(1, 10, -8, 512, 1) + VX(2, 0, 10, 512, 1) + TR(0, 1, 2) + TR(0, 2, 1)
    t = push(g, prog)
    t_fin = g.settle()
    g.now = t_fin + 10
    check('(i) GfxCard(etape=7) : TRI rendu par la FIFO ; GFX_REJ = 1 (l\'autre sens est une face arrière) puis remis à 0 par la lecture',
          g.reg_read(R_REJ) == 1 and g.reg_read(R_REJ) == 0, '')
    check('(i) GFX_CERR = 0 (les 4 commandes sont connues), GFX_PIX > 0 (pixels couleur + Z écrits ÷ 256 : un petit triangle donne 0 : on vérifie le modèle)', g.reg_read(R_CERR) == 0 and g.model.compteurs['pix'] > 20)
    # même SDRAM que le modèle seul
    mem = np.zeros(1 << 22, dtype=np.uint16)
    mo = gm.Moteur(mem, geo=True)
    mo.execute(prog)
    same = (np.array(g.sdram_read(0, 16 * 12), dtype=np.uint16) == mem[:16 * 12]).all() and (np.array(g.sdram_read(ZB, 16 * 12), dtype=np.uint16) == mem[ZB:ZB + 16 * 12]).all()
    check('(i) la SDRAM de la carte = le modèle (couleur et Z)', same)
    # coût en temps (chiffres mesurés sur le RTL, étape 7) : 3 + 3 cycles par mot, puis le calcul de la géométrie : VERTEX projeté 94, derrière 14,
    # TRI rejeté par le cache 4 (voir outils/gfx_card.py)
    cg = lambda n: COST_CMD + COST_GEO_WORD * n            # décodage + n mots d'une commande 3D
    def duree(words, etape=7):
        gg = GfxCard(etape=etape)
        gg.now = 1000
        tt = push(gg, st(0, 0, 16, 12) + st(1, ZB, 16, 12) + sstate(0x0F) + SV(16 * 8, 16 * 6, 256, 256, 1), 1000, 3)
        gg.settle()
        t0 = max(gg.eng_t, tt)
        tt = push(gg, words, t0 + 5, 1)
        return gg.settle() - (tt - 1)             # fin de la commande - arrivée de son dernier mot
    # commande seule : fin - arrivée du dernier mot ; on compare aux cycles attendus convertis en cycles CPU
    d_vtx = duree(VX(0, 0, 0, 512, 1))
    d_vtx_n = duree(VX(0, 0, 0, 0, 1))
    d_mat = duree(SM(ID, [0, 0, 0]))
    d_view = duree(SV(0, 0, 256, 256, 1))
    cpu = lambda core: core / CORE_PER_CPU
    check(f'(i) coût : SET_MATRIX = {cg(13)} cycles de clk_core, SET_VIEW = {cg(6)}, VERTEX projeté = {cg(5) + COST_VTX}, VERTEX derrière = {cg(5) + COST_VTX_NEAR} '
          f'(mesuré en cycles CPU depuis le dernier mot : {d_mat:.1f}, {d_view:.1f}, {d_vtx:.1f}, {d_vtx_n:.1f})',
          abs(d_mat - cpu(cg(13))) < 1e-6 and abs(d_view - cpu(cg(6))) < 1e-6 and abs(d_vtx - cpu(cg(5) + COST_VTX)) < 1e-6 and abs(d_vtx_n - cpu(cg(5) + COST_VTX_NEAR)) < 1e-6)
    gg = GfxCard(etape=7)
    tt = push(gg, st(0, 0, 16, 12) + st(1, ZB, 16, 12) + sstate(0x0F) + SV(16 * 8, 16 * 6, 256, 256, 1) + SM(ID, [0, 0, 300]), 1000, 3)
    gg.settle()
    t0 = max(gg.eng_t, tt) + 5
    push(gg, gm.cube_vertex_mots(40, 0), t0, 0)                      # les 40 mots arrivent ensemble : le moteur n'attend que lui-même
    d8 = gg.settle() - t0
    check(f'(i) coût : les 8 VERTEX d\'un cube = {8 * (cg(5) + COST_VTX)} cycles de clk_core = {8 * (cg(5) + COST_VTX) / 74.25:.1f} µs (mesuré : {d8 * CORE_PER_CPU:.0f} cycles de clk_core)',
          abs(d8 - cpu(8 * (cg(5) + COST_VTX))) < 1e-6, str(d8))
    d_tri_rej = duree(TR(0, 1, 2))                       # entrées invalides : rejeté par le cache
    check(f'(i) coût : TRI rejeté par le cache = {cg(2) + COST_TRI_CACHE} cycles de clk_core ({d_tri_rej:.2f} cycles CPU)', abs(d_tri_rej - cpu(cg(2) + COST_TRI_CACHE)) < 1e-6, str(d_tri_rej))
    # étape 6 : les codes 0x11-0x14 sont sautés ; étape 5 aussi ; GFX_REJ lit 0
    for et in (5, 6):
        g = GfxCard(etape=et)
        push(g, prog)
        g.settle()
        g.now += 1000
        check(f'(i) GfxCard(etape={et}) : SET_MATRIX, SET_VIEW, VERTEX, TRI sautés (rien de dessiné, GFX_REJ = 0, GFX_CERR = 0)',
              g.reg_read(R_REJ) == 0 and g.reg_read(R_CERR) == 0 and not any(g.sdram_read(0, 16 * 12)))
    # reset du bus : matrice, vue, cache remis à leurs valeurs
    g = GfxCard(etape=7)
    t = push(g, SM([1] * 9, [5, 5, 5]) + SV(1, 2, 3, 4, 5) + VX(9, 1, 2, 3, 4))
    g.settle()
    g.reset(t + 100)
    mm = g.model
    check('(i) reset du bus : matrice identité, vue (0, 0, 256, 256, 1), cache invalide, compteurs à 0',
          mm.m == ID and (mm.cx, mm.cy, mm.f, mm.K, mm.near) == (0, 0, 256, 256, 1) and mm.cache[9][4] == gm.FLAG_DERRIERE and g.rej == 0)
    # une scène aléatoire par la carte = le modèle (SDRAM et GFX_REJ)
    words = gm.scene_aleatoire(random.Random(5), n=5, w=64, h=48, zbase=ZB)
    g = GfxCard(etape=7)
    for i in range(0, len(words), 500):
        t = push(g, words[i:i + 500], 1000 + 60000 * (i // 500), 4)
        g.settle()
    mem = np.zeros(1 << 22, dtype=np.uint16)
    mo = gm.Moteur(mem, geo=True)
    mo.execute(words)
    same = (np.array(g.sdram_read(0, 64 * 48), dtype=np.uint16) == mem[:64 * 48]).all() and (np.array(g.sdram_read(ZB, 64 * 48), dtype=np.uint16) == mem[ZB:ZB + 64 * 48]).all()
    g.now = g.settle() + 10
    check(f'(i) scène aléatoire par la FIFO de la carte (etape=7, {len(words)} mots) : SDRAM = modèle, GFX_REJ = {mo.compteurs["rej"]}', same and g.reg_read(R_REJ) == mo.compteurs['rej'] & 0xFFFF and g.lost == 0)


# =====================================================================================================================
#  Lancement
# =====================================================================================================================
print('=== (a)-(d), (f)(1), (g) : modèle ===')
suite(gm, complet=True)
print('=== (e) division séquentielle et largeurs ===')
test_division()
print('=== (f)(2) flottants ===')
test_flottants()
print('=== (h) cube ===')
test_cube()
print('=== (i) carte émulée ===')
test_carte()

# ---------------------------------------------------------------------------------------------------------------------
#  (j) mutants
# ---------------------------------------------------------------------------------------------------------------------
print('=== (j) mutants du modèle ===')
SRC = open(os.path.join(HERE, 'gfx_model.py'), encoding='utf-8').read()
MUTANTS = [
    ('décalage de 14 sans l\'arrondi (+ 8 192)', 'm[0] * x + m[1] * y + m[2] * z + 8192', 'm[0] * x + m[1] * y + m[2] * z'),
    ('ye avec m[5] remplacé par m[4]', 'm[3] * x + m[4] * y + m[5] * z + 8192', 'm[3] * x + m[4] * y + m[4] * z + 8192'),
    ('ze sans sat16 (translation)', "sat16(((m[6] * x + m[7] * y + m[8] * z + 8192) >> 14) + t[2])", "(((m[6] * x + m[7] * y + m[8] * z + 8192) >> 14) + t[2])"),
    ('sat16 supprimée', 'return -32768 if v < -32768 else (32767 if v > 32767 else v)', 'return v'),
    ('derrière : ze < NEAR au lieu de ze ≤ NEAR', 'if ze <= near:', 'if ze < near:'),
    ('division sans l\'arrondi (ze >> 1)', '(abs(nx) * 16 + (ze >> 1)) // ze', '(abs(nx) * 16) // ze'),
    ('qy sans l\'arrondi (ze >> 1)', '(abs(ny) * 16 + (ze >> 1)) // ze', '(abs(ny) * 16) // ze'),
    ('arrondi sur le nombre signé (vers −∞) au lieu de la valeur absolue',
     'qx = ((abs(nx) * 16 + (ze >> 1)) // ze) * (1 if nx > 0 else -1 if nx < 0 else 0)', 'qx = (nx * 16 + (ze >> 1)) // ze'),
    ('ys = cy + qy', 'xs, ys = cx + qx, cy - qy', 'xs, ys = cx + qx, cy + qy'),
    ('zs non saturé à 65 535', 'zs = 65535 if K >= ze else (K * 65536) // ze', 'zs = (K * 65536) // ze'),
    ('zs = K·65 535 / ze', '(K * 65536) // ze', '(K * 65535) // ze'),
    ('hors format : bornes décalées (32 768 permis)', '-32768 <= xs <= 32767 and', '-32768 <= xs <= 32768 and'),
    ('hors format : ys non testé', 'and -32768 <= ys <= 32767', 'and True'),
    ('cache invalide = sommet valide à (0, 0)', 'CACHE_INVALIDE = (None, None, None, 0, FLAG_DERRIERE)', 'CACHE_INVALIDE = (0, 0, 0, 0, FLAG_OK)'),
    ('TRI : seul le drapeau « derrière » rejette', 'if any(en[4] != FLAG_OK for en in e):', 'if any(en[4] == FLAG_DERRIERE for en in e):'),
    ('TRI : seul le drapeau « hors format » rejette', 'if any(en[4] != FLAG_OK for en in e):', 'if any(en[4] == FLAG_HORS for en in e):'),
    ('rejet par le cache non compté', "self.compteurs['rej'] += 1\n            self.acces['tri_court'] += 1\n            return\n        self._tri_v(", "self.acces['tri_court'] += 1\n            return\n        self._tri_v("),
    ('rejet par le cache compté deux fois', "self.compteurs['rej'] += 1\n            self.acces['tri_court'] += 1\n            return\n        self._tri_v(", "self.compteurs['rej'] += 2\n            self.acces['tri_court'] += 1\n            return\n        self._tri_v("),
    ('couleur du VERTEX perdue', 'self.cache[n] = (xs, ys, zs, c, flag)', 'self.cache[n] = (xs, ys, zs, 0, flag)'),
    ('TRI : i1 et i2 échangés', 'self._tri_cache(p, (a[0] >> 8) & 0xFF, a[0] & 0xFF)', 'self._tri_cache(p, a[0] & 0xFF, (a[0] >> 8) & 0xFF)'),
    ('TRI : i0 pris dans le mot au lieu de p', 'self._tri_cache(p, (a[0] >> 8) & 0xFF, a[0] & 0xFF)', 'self._tri_cache((a[0] >> 8) & 0xFF, p, a[0] & 0xFF)'),
    ('VERTEX : x et y échangés', 'self._vertex(p, _s16(a[0]), _s16(a[1]), _s16(a[2]), a[3] & 0xFFFF)', 'self._vertex(p, _s16(a[1]), _s16(a[0]), _s16(a[2]), a[3] & 0xFFFF)'),
    ('VERTEX : numéro sur 7 bits', 'self._vertex(p, ', 'self._vertex(p & 0x7F, '),
    ('SET_MATRIX : matrice transposée', 'self.m = [_s16(w) for w in a[:9]]', 'self.m = [_s16(a[3 * (j % 3) + j // 3]) for j in range(9)]'),
    ('SET_MATRIX : translation non signée', 'self.t = [_s16(w) for w in a[9:12]]', 'self.t = [w for w in a[9:12]]'),
    ('SET_MATRIX : coefficients non signés', 'self.m = [_s16(w) for w in a[:9]]', 'self.m = [w for w in a[:9]]'),
    ('SET_VIEW : cx et cy échangés', 'self.cx, self.cy = _s16(a[0]), _s16(a[1])', 'self.cx, self.cy = _s16(a[1]), _s16(a[0])'),
    ('SET_VIEW : f sur 16 bits', 'self.f, self.K, self.near = a[2] & 0x3FF, a[3] & 0xFFFF, a[4] & 0x7FFF', 'self.f, self.K, self.near = a[2] & 0xFFFF, a[3] & 0xFFFF, a[4] & 0x7FFF'),
    ('SET_VIEW : NEAR sur 16 bits', 'a[4] & 0x7FFF', 'a[4] & 0xFFFF'),
    ('SET_VIEW : K et NEAR échangés', 'self.f, self.K, self.near = a[2] & 0x3FF, a[3] & 0xFFFF, a[4] & 0x7FFF', 'self.f, self.near, self.K = a[2] & 0x3FF, a[3] & 0x7FFF, a[4] & 0xFFFF'),
    ('reset : f = 255', 'self.f = 256', 'self.f = 255'),
    ('reset : NEAR = 0', 'self.near = 1', 'self.near = 0'),
    ('reset : K = 255', 'self.K = 256', 'self.K = 255'),
    ('reset : matrice avec m11 = 0', 'self.m = [16384, 0, 0, 0, 16384, 0, 0, 0, 16384]', 'self.m = [16384, 0, 0, 0, 0, 0, 0, 0, 16384]'),
    ('sommet hors format : le TRI n\'est pas rejeté (drapeau remplacé par OK)', 'flag = FLAG_HORS if not (-32768 <= xs <= 32767 and -32768 <= ys <= 32767) else FLAG_OK', 'flag = FLAG_OK'),
    ('sommet derrière : le TRI n\'est pas rejeté (drapeau remplacé)', "return None, None, None, FLAG_DERRIERE", "return 0, 0, 0, FLAG_OK"),
    ('TRI : le cache n\'est pas passé au rastériseur dans l\'ordre (i0 ↔ i2)', '(en[0], en[1], en[2], en[3]) + (self.uv[k] if tex else ()) for en, k in zip(e, (i0, i1, i2))]', '(en[0], en[1], en[2], en[3]) + (self.uv[k] if tex else ()) for en, k in zip(e[::-1], (i0, i1, i2))]'),
    ('TRI : z du cache remplacé par la couleur', '(en[0], en[1], en[2], en[3]) + (self.uv[k] if tex else ()) for en, k in zip(e, (i0, i1, i2))]', '(en[0], en[1], en[3], en[3]) + (self.uv[k] if tex else ()) for en, k in zip(e, (i0, i1, i2))]'),
]
QUIET = True
nmut_ok = 0
fails_avant_mut = fails
for nom, old, new in MUTANTS:
    n_occ = SRC.count(old)
    if n_occ == 0:
        QUIET = False
        check(f'mutant « {nom} » : la chaîne à muter existe dans gfx_model.py', False, old)
        QUIET = True
        continue
    mod = types.ModuleType('gfx_model_mut')
    mod.__file__ = os.path.join(HERE, 'gfx_model.py')
    avant = fails
    try:
        exec(compile(SRC.replace(old, new), 'gfx_model_mut', 'exec'), mod.__dict__)
        suite(mod, complet=False)
        vu = fails > avant
    except Exception:                                                 # un plantage compte comme « vu »
        vu = True
    nouveaux = fails - avant
    fails = avant                                                     # les échecs des mutants ne sont pas des échecs du test
    QUIET = False
    check(f'mutant « {nom} » : détecté' + (f' ({nouveaux} contrôles en échec)' if nouveaux else ' (plantage)'), vu)
    nmut_ok += vu
    QUIET = True
QUIET = False
check(f'{nmut_ok} mutants sur {len(MUTANTS)} détectés', nmut_ok == len(MUTANTS))

print(f'[{time.time() - T0:.0f} s]')
print(f'ECHECS : {fails}')
sys.exit(1 if fails else 0)
