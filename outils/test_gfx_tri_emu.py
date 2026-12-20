#!/usr/bin/env python3
"""Rapport 16, étape 6 : TRI_2D (triangle en coordonnées d'écran, §10.3, §11) dans le modèle (outils/gfx_model.py, Moteur(tri_2d=True))
et dans la carte émulée (outils/gfx_card.py, GfxCard(etape=6)).

  (a) un test par règle de rejet du §11.2 : D = 0 (3 points alignés, sommets confondus, un seul point), face arrière (D < 0 avec
      SET_STATE[3] = 1) ; ce qui N'EST PAS un rejet (hors cible, boîte vide, coordonnées extrêmes, D < 0 sans élimination) ; GFX_REJ
      compté une fois par triangle ; rien n'est lu ni écrit pour un rejeté ; la commande suivante est bien exécutée (13 mots consommés) ;
  (b) « voisins sans trou ni doublon » (§11.5) : carré coupé en 2, éventails (avec des triangles d'aire nulle), grilles de triangles
      aléatoires couvrant un rectangle (coordonnées 1/16 de pixel) ; chaque pixel du rectangle est écrit EXACTEMENT UNE fois (écritures
      comptées sur la mémoire), aucun hors du rectangle ; dans les deux sens de rotation, et avec élimination des faces arrière ;
  (c) cas écrits à la main (pixels calculés dans les commentaires) : règle haut-gauche, setup (D, A, B), boîte, le Z le plus proche gagne
      quel que soit l'ordre, test strict, SET_STATE, Z interpolé, Gouraud (couleur aux sommets, valeurs au centre), échange des
      sommets 1 et 2, découpage à la cible, GFX_PIX ;
  (d) comparaisons INDÉPENDANTES : un rastériseur écrit autrement (flottants exacts, règle « arête gauche ou haute » déduite du 3e sommet, boucle
      sur toute la cible, sans largeurs de bits) doit donner EXACTEMENT la même couverture sur des centaines de triangles (sommets S12.4) ;
      sur des triangles à coordonnées réelles (arrondies au 1/16) les écarts ne sont que des pixels à moins de √2/32 pixel d'une arête
      (précision S12.4) ; Z et Gouraud = interpolation exacte (fractions) à ± (|Δx| + |Δy| + 4)/65 536 près (arrondi des gradients ; Δ = distance en pixels du centre au sommet 0) ;
      la formule directe du §11.3 (avec wrap48) donne les mêmes valeurs que le modèle ; voie rapide = voie lente ;
  (e) la carte émulée : TRI_2D par la FIFO, GFX_REJ (remis à 0 à la lecture), GFX_PIX, coût en temps, étape 5 inchangée, reset du bus ;
  (f) mutants du modèle (défauts injectés dans le texte de gfx_model.py) : chacun doit être vu par (a)-(c).
Lancer : python3 outils/test_gfx_tri_emu.py      (dernière ligne : « ECHECS : 0 »)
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
from gfx_card import GfxCard, CORE_PER_CPU, COST_CMD, COST_TRI_SETUP, COST_TRI_PIXEL, COST_TRI_REJ, R_REJ, R_PIX, R_CERR, R_FREE, R_STAT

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


def clear(c, z=0, p=1):
    return [H(2, p), c, z]


def rect(x, y, w, h, c):
    return [H(3), x & 0xFFFF, y & 0xFFFF, w & 0xFFFF, h & 0xFFFF, c]


def sstate(e):
    return [H(9), e]


def sv(x, y, z=100, c=0xFFFF):
    """Un sommet : x, y en S12.4 (entiers, 1/16 de pixel)."""
    return (x, y, z, c)


def tri(a, b, c):
    return gm.tri_2d_mots(a, b, c)


ZB = 0x4000                     # base du plan Z des tests (loin de la couleur)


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


VOIE_RAPIDE = True              # False : toute la suite avec la voie lente (pixel par pixel)


def mk(gmx, W=8, H_=6, etat=3, trace=False, base=0, zbase=ZB, tri_2d=True):
    arr = np.zeros(1 << 22, dtype=np.uint16)
    mem = MemTrace(arr) if trace else arr
    m = gmx.Moteur(mem, tri_2d=tri_2d)
    m.rapide = m.rapide and VOIE_RAPIDE
    m.execute(st(0, base, W, H_) + st(1, zbase, W, H_) + sstate(etat))
    return arr, mem, m


def pic(arr, W, H_, base=0, chars=None):
    out = []
    for y in range(H_):
        row = ''
        for x in range(W):
            v = int(arr[base + y * W + x])
            row += '.' if v == 0 else (chars.get(v, '?') if chars else '#')
        out.append(row)
    return out


def show(p):
    return ' / '.join(p)


# =====================================================================================================================
#  Un rastériseur INDÉPENDANT (flottants ; règle haut-gauche déduite du 3e sommet, pas des formules A, B du modèle)
# =====================================================================================================================
def couverture_indep(P, W, H_):
    """P = [(x, y)] × 3 en PIXELS (flottants : pour des sommets S12.4 divisés par 16 les calculs sont exacts en binaire).
    Rend l'ensemble des pixels (px, py) de la cible dont le centre (px + 0,5, py + 0,5) est dans le triangle, avec la règle du §11.3 :
    un centre exactement sur une arête compte seulement si l'arête est une arête GAUCHE (le triangle est à sa droite) ou HAUTE (le
    triangle est en dessous d'une arête horizontale) ; boucle sur toute la zone utile de la cible (pas de boîte à la façon du modèle)."""
    (ax, ay), (bx, by), (cx, cy) = P
    if (bx - ax) * (cy - ay) - (cx - ax) * (by - ay) == 0:
        return set()
    out = set()
    xmin, xmax = min(ax, bx, cx), max(ax, bx, cx)
    ymin, ymax = min(ay, by, cy), max(ay, by, cy)
    aretes = [((ax, ay), (bx, by), (cx, cy)), ((bx, by), (cx, cy), (ax, ay)), ((cx, cy), (ax, ay), (bx, by))]
    for py in range(max(0, int(math.floor(ymin)) - 1), min(H_, int(math.ceil(ymax)) + 1)):
        for px in range(max(0, int(math.floor(xmin)) - 1), min(W, int(math.ceil(xmax)) + 1)):
            qx, qy = px + 0.5, py + 0.5
            ok = True
            for (p0, p1, p2) in aretes:
                dx, dy = p1[0] - p0[0], p1[1] - p0[1]
                sp = dx * (qy - p0[1]) - dy * (qx - p0[0])       # côté du centre par rapport à la droite p0 p1
                sc = dx * (p2[1] - p0[1]) - dy * (p2[0] - p0[0])  # côté du 3e sommet
                if sp * sc > 0:
                    continue
                if sp != 0:
                    ok = False
                    break
                s = 1 if sc > 0 else -1                           # le centre est SUR la droite : la normale vers le triangle ?
                nx, ny = -dy * s, dx * s
                if not (nx > 0 or (nx == 0 and ny > 0)):
                    ok = False
                    break
            if ok:
                out.add((px, py))
    return out


def dist_seg(p, a, b):
    ax, ay, bx, by, px, py = a[0], a[1], b[0], b[1], p[0], p[1]
    dx, dy = bx - ax, by - ay
    L = dx * dx + dy * dy
    t = 0.0 if L == 0 else max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / L))
    return math.hypot(px - (ax + t * dx), py - (ay + t * dy))


def dist_bord(p, P):
    return min(dist_seg(p, P[i], P[(i + 1) % 3]) for i in range(3))


def rendre_couverture(gmx, v, W, H_, etat=0):
    """Dessine UN triangle (sommets v, couleur 0xFFFF) sur une cible vide ; rend l'ensemble des pixels écrits."""
    arr, mem, m = mk(gmx, W, H_, etat)
    m.execute(tri(*[(x, y, z, 0xFFFF) for (x, y, z, _) in v]))
    return {(i % W, i // W) for i in np.flatnonzero(arr[:W * H_])}, m


# =====================================================================================================================
def formule_directe(v, W, H_, gouraud):
    """§11.3 transcrit littéralement (formule DIRECTE, wrap48 compris, sans l'incrémental) : {(px, py): (z, (r8, v8, b8) ou None)}, ou None si rejet."""
    (x0, y0, z0, c0), (x1, y1, z1, c1), (x2, y2, z2, c2) = v
    D = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)
    if D == 0:
        return None
    if D < 0:
        (x1, y1, z1, c1), (x2, y2, z2, c2) = (x2, y2, z2, c2), (x1, y1, z1, c1)
        D = -D
    X, Y = (x0, x1, x2), (y0, y1, y2)
    Ai = [Y[(i + 1) % 3] - Y[(i + 2) % 3] for i in range(3)]
    Bi = [X[(i + 2) % 3] - X[(i + 1) % 3] for i in range(3)]
    tl = [Ai[i] > 0 or (Ai[i] == 0 and Bi[i] > 0) for i in range(3)]
    pmin = max(0, (min(X) - 8 + 15) >> 4)
    pmax = min(W - 1, (max(X) - 8) >> 4)
    qmin = max(0, (min(Y) - 8 + 15) >> 4)
    qmax = min(H_ - 1, (max(Y) - 8) >> 4)
    wrap = lambda t: (t + 2 ** 47) % 2 ** 48 - 2 ** 47
    attrs = [(z0, z1, z2)]
    if gouraud:
        e = [gm.rgb565_8(c) for c in (c0, c1, c2)]
        attrs += [tuple(e[k][m] for k in range(3)) for m in range(3)]
    par = []
    for (u0, u1, u2) in attrs:
        gx = wrap(((u1 - u0) * Ai[1] + (u2 - u0) * Ai[2]) * 16 * 65536 // D)
        gy = wrap(((u1 - u0) * Bi[1] + (u2 - u0) * Bi[2]) * 16 * 65536 // D)
        o = wrap(u0 * 65536 + ((gx * (16 * pmin + 8 - x0) + gy * (16 * qmin + 8 - y0)) >> 4))
        par.append((o, gx, gy))
    out = {}
    for py in range(qmin, qmax + 1):
        for px in range(pmin, pmax + 1):
            sx, sy = 16 * px + 8, 16 * py + 8
            if all((Ai[i] * (sx - X[(i + 1) % 3]) + Bi[i] * (sy - Y[(i + 1) % 3]) > 0) or (Ai[i] * (sx - X[(i + 1) % 3]) + Bi[i] * (sy - Y[(i + 1) % 3]) == 0 and tl[i]) for i in range(3)):
                vals = [wrap(o + (px - pmin) * gx + (py - qmin) * gy) >> 16 for (o, gx, gy) in par]
                out[(px, py)] = (min(max(vals[0], 0), 65535), tuple(min(max(t, 0), 255) for t in vals[1:]) if gouraud else None)
    return out


# =====================================================================================================================
def suite_abc(gmx, rapide_seulement=False):
    """(a) rejets, (b) voisins, (c) cas écrits à la main : avec le module de modèle gmx (le vrai ou un mutant)."""
    ge = gmx.Moteur

    # ----------------------------------------------------------------------------------------------------------
    #  (a) les rejets du §11.2
    # ----------------------------------------------------------------------------------------------------------
    F = (sv(8, 8, 100, 0x0001), sv(72, 8, 100, 0x0001), sv(8, 72, 100, 0x0001))          # D = +4096 (face avant)
    FR = (F[0], F[2], F[1])                                                                 # sens inverse : D = −4096

    def une(tr, etat=3, W=8, H_=6):
        arr, mem, m = mk(gmx, W, H_, etat)
        m.execute(tri(*tr))
        return arr, m

    arr, m = une(F)
    check('rejet : un triangle normal (D = +4096) n\'est pas rejeté : GFX_REJ = 0, 10 pixels', m.compteurs['rej'] == 0 and (arr[:48] == 1).sum() == 10)
    arr, m = une((sv(8, 8), sv(40, 40), sv(72, 72)))
    check('§11.2 D = 0 : 3 sommets distincts alignés (diagonale) → rejet : GFX_REJ = 1, rien écrit (couleur ni Z), pix = 0',
          m.compteurs['rej'] == 1 and not arr.any() and m.compteurs['pix'] == 0 and m.acces['tri'] == 0)
    arr, m = une((sv(8, 8), sv(40, 8), sv(100, 8)))
    check('§11.2 D = 0 : 3 sommets alignés sur une ligne horizontale → rejet', m.compteurs['rej'] == 1 and not arr.any())
    arr, m = une((sv(40, 8), sv(40, 56), sv(40, 100)))
    check('§11.2 D = 0 : 3 sommets alignés sur une verticale → rejet', m.compteurs['rej'] == 1 and not arr.any())
    arr, m = une((sv(8, 8), sv(8, 8), sv(8, 8)))
    check('§11.2 D = 0 : un seul point (3 sommets confondus) → rejet', m.compteurs['rej'] == 1 and not arr.any())
    arr, m = une((sv(8, 8), sv(8, 8), sv(70, 40)))
    check('§11.2 D = 0 : deux sommets confondus → rejet', m.compteurs['rej'] == 1 and not arr.any())
    arr, m = une((sv(8, 8), sv(70, 40), sv(8, 8)))
    check('§11.2 D = 0 : sommets 0 et 2 confondus → rejet', m.compteurs['rej'] == 1 and not arr.any())
    arr, m = une((sv(9, 9), sv(10, 9), sv(9, 10)))
    check('D = +1 (le plus petit triangle non nul, 1/16 de pixel) sans centre de pixel : PAS un rejet, boîte vide, rien d\'écrit',
          m.compteurs['rej'] == 0 and not arr.any() and m.acces['tri_court'] == 1)
    arr, m = une((sv(8, 8), sv(9, 8), sv(8, 9)))
    check('D = +1 avec le sommet 0 exactement au centre du pixel (0, 0) : arêtes gauche et haute en ce point, E0 = 1 > 0 : le pixel (0, 0) est écrit (1 pixel)',
          m.compteurs['rej'] == 0 and (arr[:48] != 0).sum() == 1 and arr[0] != 0)
    arr, m = une(FR, 3 | 8)
    check('§11.2 face arrière : D = −4096 avec SET_STATE[3] = 1 → rejet : GFX_REJ = 1, rien écrit', m.compteurs['rej'] == 1 and not arr.any() and m.compteurs['pix'] == 0)
    arr, m = une(F, 3 | 8)
    check('… le même triangle dans l\'autre sens (D = +4096) avec SET_STATE[3] = 1 : dessiné (10 pixels), GFX_REJ = 0',
          m.compteurs['rej'] == 0 and (arr[:48] == 1).sum() == 10)
    arr, m = une(FR, 3)
    arr2, m2 = une(F, 3)
    check('D < 0 SANS élimination (SET_STATE[3] = 0) : PAS un rejet, échange des sommets 1 et 2, même image que l\'autre sens',
          m.compteurs['rej'] == 0 and (arr[:48] == arr2[:48]).all() and (arr[:48] == 1).sum() == 10 and m.compteurs['pix'] == m2.compteurs['pix'] == 20)
    arr, m = une((sv(8, 8), sv(40, 40), sv(72, 72)), 3 | 8)
    check('D = 0 avec les faces arrière éliminées : UN SEUL rejet (pas deux)', m.compteurs['rej'] == 1)
    # plusieurs rejets de suite, mélangés à des triangles dessinés : GFX_REJ compte les triangles, pas les pixels
    arr, mem, m = mk(gmx, 8, 6, 3 | 8)
    m.execute(tri(*FR) + tri(*F) + tri(sv(8, 8), sv(8, 8), sv(8, 8)) + tri(*FR) + tri(sv(0, 0), sv(16, 16), sv(32, 32)))
    check('5 triangles : 4 rejetés (2 faces arrière + 2 D = 0), 1 dessiné : GFX_REJ = 4, pix = 20',
          m.compteurs['rej'] == 4 and m.compteurs['pix'] == 20 and (arr[:48] == 1).sum() == 10)
    check('… acces : 1 triangle dessiné (setup), 4 « courts » (rejetés)', (m.acces['tri'], m.acces['tri_court']) == (1, 4))
    # un rejeté ne lit ni n'écrit rien et ne change pas l'état ; les 13 mots sont consommés
    arr, mem, m = mk(gmx, 8, 6, 3 | 8, trace=True)
    m.execute(tri(*FR) + rect(0, 0, 2, 1, 7))
    check('un triangle rejeté ne touche pas la mémoire (aucune lecture, aucune écriture) ; la commande suivante (FILL_RECT) est bien exécutée',
          not mem.r and sorted(mem.w) == [0, 1] and arr[0] == 7 and arr[1] == 7 and not m.pendant and m.etat == 11)
    # ce qui n'est PAS un rejet : hors cible, boîte vide, coordonnées extrêmes
    cas = {'à gauche': (sv(-300, 8), sv(-200, 8), sv(-300, 80)), 'à droite': (sv(1000, 8), sv(1100, 8), sv(1000, 80)),
           'au-dessus': (sv(8, -300), sv(80, -300), sv(8, -200)), 'en dessous': (sv(8, 1000), sv(80, 1000), sv(8, 1100))}
    ok = True
    for nom, tr in cas.items():
        arr, m = une(tr)
        ok &= m.compteurs['rej'] == 0 and not arr.any() and m.acces['tri_court'] == 1 and m.acces['tri'] == 0 and m.compteurs['pix'] == 0
    check('entièrement hors de la cible (4 côtés) : PAS un rejet (§11.2 : la boîte est découpée), rien écrit, GFX_REJ = 0', ok)
    arr, m = une((sv(9, 9), sv(13, 9), sv(9, 13)))
    check('boîte vide après arrondi (x, y dans [9, 13] : aucun centre de pixel 16 px + 8 possible) : pas un rejet, rien d\'écrit',
          m.compteurs['rej'] == 0 and m.acces['tri_court'] == 1 and not arr.any())
    arr, m = une((sv(-32768, -32768), sv(32767, -32768), sv(32767, 32767)))
    check('coordonnées extrêmes −32 768 / 32 767 : « hors format » n\'existe pas pour TRI_2D (16 bits signés) : pas de rejet, la cible est découpée',
          m.compteurs['rej'] == 0 and (arr[:48] != 0).sum() > 0)
    arr, m = une((sv(32767, 32767), sv(-32768, -32768), sv(-32768, 32767)))
    check('… et dans l\'autre sens (D < 0) avec x, y aux extrêmes : échangé, dessiné (la partie py > px de la cible)',
          m.compteurs['rej'] == 0 and (arr[:48] != 0).sum() > 0)

    # ----------------------------------------------------------------------------------------------------------
    #  (c) cas écrits à la main
    # ----------------------------------------------------------------------------------------------------------
    # Triangle F : v0 = (8, 8), v1 = (72, 8), v2 = (8, 72) en 1/16 de pixel = (0,5 ; 0,5), (4,5 ; 0,5), (0,5 ; 4,5) pixels.
    #   D = (72−8)·(72−8) − (8−8)·(8−8) = 4096.
    #   arête 0 = v1 v2 : A0 = y1 − y2 = −64, B0 = x2 − x1 = −64 (pas haut-gauche : A < 0)
    #   arête 1 = v2 v0 : A1 = y2 − y0 = +64, B1 = x0 − x2 = 0   (haut-gauche : A > 0, c'est l'arête GAUCHE x = 8)
    #   arête 2 = v0 v1 : A2 = y0 − y1 = 0,   B2 = x1 − x0 = +64 (haut-gauche : A = 0 et B > 0, c'est l'arête HAUTE y = 8)
    #   boîte : px_min = (8 − 8 + 15) >> 4 = 0 ; px_max = (72 − 8) >> 4 = 4 ; idem y : 5 × 5 = 25 pixels testés (cible 8 × 6).
    # Centre (px, py) = (16 px + 8, 16 py + 8). E0 = −64·(Sx − 72) − 64·(Sy − 8) = −64·(Sx + Sy − 80) > 0 ⇔ 16 (px + py) + 16 < 80 ⇔ px + py ≤ 3
    #   (px + py = 4 : E0 = 0, arête pas haut-gauche : EXCLU) ; E1 = 64 (Sx − 8) = 1024 px ≥ 0 : px = 0 est sur l'arête gauche, INCLUS ;
    #   E2 = 64 (Sy − 8) : py = 0 est sur l'arête haute, INCLUS. Pixels : (0..3, 0), (0..2, 1), (0..1, 2), (0, 3) = 10.
    s = gmx.tri_preparer([F[0], F[1], F[2]], False, 8, 6, False)
    check('setup à la main de F : D = 4096, A = [−64, 64, 0], B = [−64, 0, 64], haut-gauche = [non, oui, oui], boîte 0..4 × 0..4',
          (s.D, s.A, s.B, s.tl, s.px_min, s.px_max, s.py_min, s.py_max) == (4096, [-64, 64, 0], [-64, 0, 64], [False, True, True], 0, 4, 0, 4))
    arr, mem, m = mk(gmx, 8, 6, 0)
    m.execute(tri(sv(8, 8, 100, 1), sv(72, 8, 100, 1), sv(8, 72, 100, 1)))
    p = pic(arr, 8, 6)
    check('F : 10 pixels (arête gauche et arête haute incluses, hypoténuse exclue)',
          p == ['####....', '###.....', '##......', '#.......', '........', '........'], show(p))
    check('F : boîte testée = 25 pixels, GFX_PIX = 10 (SET_STATE = 0 : ni test Z ni écriture Z)', m.acces['boite'] == 25 and m.compteurs['pix'] == 10 and not arr[ZB:ZB + 48].any())
    # triangle G : v0 = (0, 0), v1 = (64, 0), v2 = (0, 64) : les centres sont à (16 px + 8) : E0 > 0 ⇔ Sx + Sy < 64 ⇔ px + py ≤ 2 (px + py = 3 : E0 = 0,
    #   exclu) ; E1 = 64 Sx > 0 toujours ; E2 = 64 Sy > 0 : (0..2, 0), (0..1, 1), (0, 2) = 6 pixels. Boîte : (0 − 8 + 15) >> 4 = 0 à (64 − 8) >> 4 = 3 : 16 pixels.
    arr, mem, m = mk(gmx, 8, 6, 0)
    m.execute(tri(sv(0, 0, 100, 1), sv(64, 0, 100, 1), sv(0, 64, 100, 1)))
    p = pic(arr, 8, 6)
    check('G (sommets sur les coins de pixels) : 6 pixels, boîte 16', p == ['###.....', '##......', '#.......', '........', '........', '........'] and m.acces['boite'] == 16, show(p))
    # un seul centre : (0, 0), (32, 0), (0, 32) : Sx + Sy < 32 ⇒ seul le pixel (0, 0) (centre (8, 8) : 16 < 32) ; (24, 8) : 32 : exclu
    arr, mem, m = mk(gmx, 8, 6, 0)
    m.execute(tri(sv(0, 0, 100, 1), sv(32, 0, 100, 1), sv(0, 32, 100, 1)))
    check('un petit triangle (0,0)-(2,0)-(0,2) pixels : exactement 1 pixel, le (0, 0)', pic(arr, 8, 6)[0] == '#.......' and (arr[:48] != 0).sum() == 1)
    arr, mem, m = mk(gmx, 8, 6, 0)
    m.execute(tri(sv(0, 0, 100, 1), sv(14, 0, 100, 1), sv(0, 14, 100, 1)))
    check('un triangle qui ne contient aucun centre (0,0)-(14,0)-(0,14) : boîte de 1 pixel testée, 0 pixel écrit, pas un rejet',
          not arr.any() and m.acces['boite'] == 1 and m.acces['tri'] == 1 and m.compteurs['rej'] == 0)
    # GFX_PIX selon SET_STATE (F : 10 pixels) : bit 0 test, bit 1 écriture Z
    res = {}
    for e in (0, 1, 2, 3):
        arr, mem, m = mk(gmx, 8, 6, e)
        m.execute(tri(*F))
        res[e] = (m.compteurs['pix'], int((arr[ZB:ZB + 48] != 0).sum()), int((arr[:48] != 0).sum()))
    check('GFX_PIX (couleur + Z écrit) : SET_STATE 0 → 10 ; 1 (test seul) → 10 ; 2 (écriture Z seule) → 20 ; 3 → 20. Z écrit (100) seulement si bit 1',
          res == {0: (10, 0, 10), 1: (10, 0, 10), 2: (20, 10, 10), 3: (20, 10, 10)}, str(res))

    # --- le Z le plus proche gagne, quel que soit l'ordre (§11.4 : z_pixel > Z_tampon, strict ; CLEAR Z = 0 = infini) ---
    def fusion(ordre, zs=(100, 200), e=3, cols=(1, 2), shapes=None):
        arr, mem, m = mk(gmx, 8, 6, e)
        m.execute(clear(0, 0, 3))
        for k in ordre:
            sh = shapes[k]
            m.execute(tri(*[(x, y, zs[k], cols[k]) for (x, y) in sh]))
        return arr, m
    shA = [(8, 8), (72, 8), (8, 72)]              # F
    shB = [(40, 8), (104, 8), (40, 72)]           # F décalé de 2 pixels vers la droite : recouvrement sur les pixels (2..3, 0), (2, 1)
    # A seul : (0..3,0) (0..2,1) (0..1,2) (0,3). B seul : (2..5,0) (2..4,1) (2..3,2) (2,3). Recouvrement : (2,0) (3,0) (2,1)
    shapes = [shA, shB]
    a1, _ = fusion((0, 1), shapes=shapes)
    a2, _ = fusion((1, 0), shapes=shapes)
    pp = pic(a1, 8, 6, chars={1: 'a', 2: 'b'})
    check('Z : A (z = 100) puis B (z = 200, plus proche) = B puis A : même image ; au recouvrement (2,0) (3,0) (2,1) c\'est B',
          (a1[:48] == a2[:48]).all() and pp[:4] == ['aabbbb..', 'aabbb...', 'aabb....', 'a.b.....'], show(pp))
    check('Z : le plan Z contient le maximum des z des deux triangles (100 ou 200) et rien ailleurs', (a1[ZB:ZB + 48] == a2[ZB:ZB + 48]).all()
          and set(np.unique(a1[ZB:ZB + 48]).tolist()) == {0, 100, 200})
    a3, _ = fusion((0, 1), zs=(200, 200), shapes=shapes)
    pp = pic(a3, 8, 6, chars={1: 'a', 2: 'b'})
    check('Z : à z égal le test est STRICT : le premier dessiné garde le recouvrement (A puis B : (2,0) (3,0) (2,1) restent a)', pp[0][2:4] == 'aa' and pp[1][2] == 'a', show(pp))
    a4, _ = fusion((0, 1), e=0, shapes=shapes)
    pp = pic(a4, 8, 6, chars={1: 'a', 2: 'b'})
    check('SET_STATE = 0 (ni test ni écriture Z) : le dernier dessiné gagne (B sur le recouvrement), le plan Z reste à 0', pp[0][2:4] == 'bb' and not a4[ZB:ZB + 48].any(), show(pp))
    a5, _ = fusion((0, 1, 0), e=1, shapes=shapes)
    pp = pic(a5, 8, 6, chars={1: 'a', 2: 'b'})
    check('test Z SANS écriture Z (SET_STATE = 1) : le plan Z reste 0, tout passe : le dernier gagne (A, B puis A : A sur le recouvrement)', pp[0][2:4] == 'aa' and not a5[ZB:ZB + 48].any(), show(pp))
    a6, _ = fusion((0, 1), e=2, zs=(200, 100), shapes=shapes)
    pp = pic(a6, 8, 6, chars={1: 'a', 2: 'b'})
    check('écriture Z SANS test (SET_STATE = 2) : le dernier gagne (B, z = 100, sur le recouvrement) et Z = 100 là', pp[0][2:4] == 'bb' and a6[ZB + 2] == 100 and a6[ZB + 0] == 200, show(pp))
    a7, m7 = fusion((0,), zs=(0, 0), shapes=shapes)
    check('z = 0 ne passe jamais le test strict contre un Z effacé à 0 (z_pixel > 0 faux) : rien d\'écrit, GFX_REJ = 0', not a7.any() and m7.compteurs['rej'] == 0)
    arr, mem, m = mk(gmx, 8, 6, 3)
    m.execute(clear(0, 65535, 3) + tri(*[(x, y, 65535, 1) for (x, y) in shA]))
    check('z = 65 535 (le plus proche) contre un Z effacé à 65 535 : égal, ne passe pas', not (arr[:48] != 0).any())
    # plus de 2 triangles, ordre aléatoire = même image que « le plus proche gagne » calculé avec le rastériseur indépendant
    ok = True
    for seed in range(12 if not rapide_seulement else 4):
        rng = random.Random(seed)
        Wc, Hc = 24, 16
        trs = []
        for k in range(4):
            vs = [(rng.randrange(-40, 16 * Wc + 40), rng.randrange(-40, 16 * Hc + 40)) for _ in range(3)]
            trs.append((vs, 1000 * (k + 1), 1 + k))             # z constants distincts, couleur 1-4
        pred = {}
        for vs, z, c in trs:
            for (px, py) in couverture_indep([(x / 16, y / 16) for (x, y) in vs], Wc, Hc):
                if pred.get((px, py), (0, 0))[0] < z:
                    pred[(px, py)] = (z, c)
        for ordre in range(3):
            o = list(range(4))
            rng.shuffle(o)
            arr, mem, m = mk(gmx, Wc, Hc, 3)
            for k in o:
                vs, z, c = trs[k]
                m.execute(tri(*[(x, y, z, c) for (x, y) in vs]))
            got = {(i % Wc, i // Wc): int(arr[i]) for i in np.flatnonzero(arr[:Wc * Hc])}
            ok &= got == {k: v[1] for k, v in pred.items()}
    check('4 triangles à z constants distincts dans 3 ordres aléatoires (12 scènes) : image = « z le plus grand gagne » du rastériseur indépendant', ok)

    # --- interpolation de z et Gouraud : triangle K = (8, 8), (136, 8), (8, 136) (jambes de 8 pixels) ---
    #   D = 128 · 128 = 16 384 ; A1 = y2 − y0 = 128, A2 = y0 − y1 = 0 ; B1 = x0 − x2 = 0, B2 = x1 − x0 = 128.
    #   gx_u = 2^20 · (u1 − u0) · 128 / 16 384 = 8 192 · (u1 − u0) ; gy_u = 8 192 · (u2 − u0) (divisions exactes : aucun arrondi)
    #   z (z0, z1, z2) = (0, 800, 1 600) : gx = 6 553 600 = 100 · 65 536, gy = 200 · 65 536 ; origine px_min = py_min = 0 : le centre du pixel (0, 0)
    #   est le sommet 0 (16·0 + 8 − 8 = 0) → o = 0. z(px, py) = 100 px + 200 py : z(3, 2) = 700, z(7, 0) = 700 ; (px + py ≤ 7 : hypoténuse exclue).
    K = [(8, 8), (136, 8), (8, 136)]
    arr, mem, m = mk(gmx, 16, 12, 2)
    m.execute(tri((8, 8, 0, 0xF800), (136, 8, 800, 0x07E0), (8, 136, 1600, 0x001F)))
    zz = lambda x, y: int(arr[ZB + y * 16 + x])
    check('z interpolé : z(px, py) = 100 px + 200 py : (3,2) = 700, (7,0) = 700, (0,7) = 1400, (1,1) = 300 ; (0,0) = 0 (sommet 0) ; (4,4) hors triangle',
          (zz(3, 2), zz(7, 0), zz(0, 7), zz(1, 1), zz(0, 0)) == (700, 700, 1400, 300, 0) and arr[4 * 16 + 4] == 0 and arr[ZB + 4 * 16 + 4] == 0 and arr[7] != 0)
    # ombrage plat (SET_STATE[2] = 0) : tous les pixels = c0 = 0xF800
    check('ombrage plat : couleur = c0 (0xF800) partout, 36 pixels', set(np.unique(arr[:16 * 12]).tolist()) == {0, 0xF800} and (arr[:16 * 12] == 0xF800).sum() == 36)
    #   Gouraud : c0 = 0xF800 (R8 = 255, V8 = 0, B8 = 0), c1 = 0x07E0 (V6 = 63 → V8 = {111111, 11} = 255), c2 = 0x001F (B8 = 255).
    #   R(px, py) = 255 − 255 (px + py)/8, V = 255 px/8, B = 255 py/8 (exact) ; (2, 2) : R = 127,5 → 127 → R5 = 15 ; V = 63,75 → 63 → V6 = 15 ; B = 63,75 → 63 → B5 = 7
    #   → 0b01111 001111 00111 = 0x79E7. (7, 0) : R = 31,875 → 31 → R5 = 3 ; V = 223,125 → 223 → V6 = 55 ; B = 0 → 0x1EE0. (0, 0) = c0 = 0xF800 (le sommet 0).
    arr, mem, m = mk(gmx, 16, 12, 4)
    m.execute(tri((8, 8, 0, 0xF800), (136, 8, 800, 0x07E0), (8, 136, 1600, 0x001F)))
    cg = lambda x, y: int(arr[y * 16 + x])
    check('Gouraud : (0,0) = couleur du sommet 0 (0xF800) ; (2,2) = 0x79E7 ; (7,0) = 0x1EE0 ; (0,7) : R = 31, V = 0, B = 223 → 0x181B ; Z non écrit (SET_STATE = 4)',
          cg(0, 0) == 0xF800 and cg(2, 2) == 0x79E7 and cg(7, 0) == 0x1EE0 and cg(0, 7) == 0x181B and not arr[ZB:ZB + 16 * 12].any(),
          f'{cg(0, 0):04X} {cg(2, 2):04X} {cg(7, 0):04X} {cg(0, 7):04X}')
    # arrondi des gradients : floor (vers −∞), pas « au plus proche ». Triangle (8,8), (104,8), (8,104) (jambes de 6 pixels), z = (0, 100, 0) :
    #   D = 96 · 96 = 9 216, A1 = 96, A2 = 0 ; gx = floor(2^20 · 100 · 96 / 9 216) = floor(1 092 266,67) = 1 092 266 (ni 1 092 267) ;
    #   pixel (3, 0) : u = 3 · 1 092 266 = 3 276 798 = 49,99997 · 65 536 → z = 49 (la valeur exacte serait 50 : c'est l'effet du floor, voulu par le §11.3).
    arr, mem, m = mk(gmx, 16, 12, 2)
    m.execute(tri((8, 8, 0, 1), (104, 8, 100, 1), (8, 104, 0, 1)))
    check('gradient arrondi vers −∞ (floor) : z(3, 0) = 49 (exact : 50), z(1, 0) = 16, z(5, 0) = 83 ; (6, 0) hors triangle',
          (int(arr[ZB + 3]), int(arr[ZB + 1]), int(arr[ZB + 5]), int(arr[ZB + 6])) == (49, 16, 83, 0), str([int(arr[ZB + i]) for i in range(8)]))
    # wrap48 du gradient et saturation de z : deux triangles très longs et très fins (D = 2) dont l'arête (v0, v1) passe par le centre du pixel visé.
    #   Le numérateur 2^20 · 65 535 · A1 ≈ 2^50 dépasse 2^47 : wrap48 (§11.3). Valeurs obtenues en appliquant les formules du §11.3 (transcrites dans
    #   formule_directe, pas à la main) : valeur brute u >> 16 = −2 147 450 881 → z = 0 (saturation en bas) ; 805 339 135 → z = 65 535 (saturation en haut).
    #   Sans wrap48 du gradient on trouverait 0 puis 32 767 ; sans saturation, un modulo 2^16.
    for vs, (qx, qy), zatt in ((((3245, 3797, 0, 1), (-2653, -3621, 65535, 2), (-3852, -5129, 0, 3)), (18, 5), 0),
                               (((5195, 4307, 0, 1), (-4571, -4195, 65535, 2), (-8071, -7242, 0, 3)), (19, 3), 65535)):
        arr, mem, m = mk(gmx, 32, 24, 2, trace=True)
        m.execute(tri(*vs))
        ecrits = sorted(a for a in mem.w if a < ZB)
        check(f'wrap48 du gradient + saturation : triangle fin D = 2 : un seul pixel écrit, ({qx}, {qy}), z = {zatt}',
              ecrits == [qy * 32 + qx] and int(arr[ZB + qy * 32 + qx]) == zatt and (formule_directe(vs, 32, 24, False)[(qx, qy)][0] == zatt), f'{ecrits} {int(arr[ZB + qy * 32 + qx])}')
    # trois couleurs identiques : chaque pixel = cette couleur (gradients nuls)
    ok = True
    for seed in range(20):
        rng = random.Random(100 + seed)
        c = rng.randrange(65536)
        arr, mem, m = mk(gmx, 16, 12, 4)
        m.execute(tri(*[(rng.randrange(-30, 16 * 16 + 30), rng.randrange(-30, 16 * 12 + 30), rng.randrange(65536), c) for _ in range(3)]))
        v = np.unique(arr[:192])
        ok &= set(v.tolist()) <= {0, c}
    check('Gouraud avec 3 sommets de la MÊME couleur : tous les pixels dessinés ont cette couleur (20 triangles)', ok)
    # le sommet dessiné a la couleur du sommet (au plus 1 d'écart par composante sauf le sommet 0 : arrondi du gradient)
    ok = True
    n_v = 0
    for seed in range(60):
        rng = random.Random(200 + seed)
        Wc, Hc = 20, 16
        px = [(rng.randrange(0, Wc), rng.randrange(0, Hc)) for _ in range(3)]
        cs = [rng.randrange(65536) for _ in range(3)]
        vs = [(16 * a + 8, 16 * b + 8, 1000, c) for (a, b), c in zip(px, cs)]
        arr, mem, m = mk(gmx, Wc, Hc, 4)
        m.execute(tri(*vs))
        s2 = gmx.tri_preparer(vs, False, Wc, Hc, True)
        if isinstance(s2, str):
            continue
        for (xx, yy, _, c) in s2.v:
            a, b = (xx - 8) // 16, (yy - 8) // 16
            got = int(arr[b * Wc + a])
            if got == 0 and c != 0:
                continue                                        # sommet non dessiné (arête non haut-gauche)
            n_v += 1
            r1, v1, b1 = (got >> 11) & 31, (got >> 5) & 63, got & 31
            r2, v2, b2 = (c >> 11) & 31, (c >> 5) & 63, c & 31
            ok &= abs(r1 - r2) <= 1 and abs(v1 - v2) <= 1 and abs(b1 - b2) <= 1
    check(f'Gouraud : aux sommets placés sur des centres de pixel, la couleur écrite = celle du sommet à ±1 par composante près ({n_v} sommets dessinés sur 60 triangles)', ok and n_v > 20)
    # échange des sommets 1 et 2 : l'attribut z et la couleur suivent le sommet (même image qu'avec les sommets dans l'ordre de D > 0)
    ok = True
    for seed in range(30):
        rng = random.Random(300 + seed)
        vs = [(rng.randrange(-20, 16 * 16 + 20), rng.randrange(-20, 16 * 12 + 20), rng.randrange(65536), rng.randrange(1, 65536)) for _ in range(3)]
        D = (vs[1][0] - vs[0][0]) * (vs[2][1] - vs[0][1]) - (vs[2][0] - vs[0][0]) * (vs[1][1] - vs[0][1])
        if D == 0:
            continue
        a1, mem, m1 = mk(gmx, 16, 12, 6)
        m1.execute(tri(*vs))
        a2, mem, m2 = mk(gmx, 16, 12, 6)
        m2.execute(tri(vs[0], vs[2], vs[1]))
        ok &= (a1[:192] == a2[:192]).all() and (a1[ZB:ZB + 192] == a2[ZB:ZB + 192]).all() and m1.compteurs == m2.compteurs
    check('échange des sommets 1 et 2 (D < 0, sans élimination) : z et couleur des sommets suivent : même image et même plan Z que le triangle donné dans l\'autre sens (Gouraud + écriture Z, 30)', ok)

    # --- découpage à la cible ---
    # triangle H : (−24, −24), (104, −24), (−24, 104) = (−1,5 ; −1,5), (6,5 ; −1,5), (−1,5 ; 6,5) pixels, D = 128 · 128 :
    #   E0 > 0 ⇔ (Sx + 24) + (Sy + 24) < 128 ⇔ 16 (px + py) + 16 < 80 ⇔ px + py ≤ 3 ; E1 : Sx > −24, E2 : Sy > −24 toujours : MÊMES 10 pixels que F.
    #   boîte (cible 8 × 6) : px_min = max(0, (−24 − 8 + 15) >> 4 = −2) = 0 ; px_max = min(7, (104 − 8) >> 4 = 6) = 6 ; idem y avec py_max = min(5, 6) = 5 :
    #   7 × 6 = 42 pixels testés.
    arr, mem, m = mk(gmx, 8, 6, 0)
    m.execute(tri(sv(-24, -24, 100, 1), sv(104, -24, 100, 1), sv(-24, 104, 100, 1)))
    p = pic(arr, 8, 6)
    check('triangle dépassant en haut et à gauche : image = F (10 pixels), boîte découpée de 7 × 6 = 42 pixels (py_max = min(5, 6))',
          p == ['####....', '###.....', '##......', '#.......', '........', '........'] and m.acces['boite'] == 42, f'{show(p)} {m.acces["boite"]}')
    # cible 4 × 3 (mémoire 0-11), triangle immense (0, 0), (256, 0), (0, 256) = jambes de 16 pixels : tous les 12 pixels dedans, rien au-delà
    arr, mem, m = mk(gmx, 4, 3, 3, trace=True)
    m.execute(tri(sv(0, 0, 100, 1), sv(256, 0, 100, 1), sv(0, 256, 100, 1)))
    wr_c = sorted(a for a in mem.w if a < ZB)
    wr_z = sorted(a for a in mem.w if a >= ZB)
    check('triangle plus grand que la cible (4 × 3) : 12 pixels écrits, aucune écriture hors de [0, 12) ni hors du plan Z [ZB, ZB + 12), aucune lecture hors du plan Z',
          wr_c == list(range(12)) and wr_z == list(range(ZB, ZB + 12)) and all(ZB <= a < ZB + 12 for a in mem.r) and m.compteurs['pix'] == 24
          and all(c == 1 for c in mem.w.values()), f'{wr_c} {wr_z}')
    # découpage : même triangle sur une grande cible et sur une petite = même image dans la petite cible (aléatoire, 40 triangles)
    ok = True
    for seed in range(40 if not rapide_seulement else 10):
        rng = random.Random(400 + seed)
        w_big, h_big, w_s, h_s = 40, 30, rng.randrange(1, 25), rng.randrange(1, 20)
        vs = [(rng.randrange(-300, 16 * 45), rng.randrange(-300, 16 * 35), rng.randrange(1, 65536), rng.randrange(1, 65536)) for _ in range(3)]
        ab, mem, mb = mk(gmx, w_big, h_big, 6 | 4)
        mb.execute(tri(*vs))
        a_s, mem, ms = mk(gmx, w_s, h_s, 6 | 4, trace=True)
        ms.execute(tri(*vs))
        a_s = mem.a
        okk = True
        for y in range(h_s):
            for x in range(w_s):
                okk &= a_s[y * w_s + x] == ab[y * w_big + x] and a_s[ZB + y * w_s + x] == ab[ZB + y * w_big + x]
        okk &= all(a < w_s * h_s or ZB <= a < ZB + w_s * h_s for a in mem.w) and all(a < w_s * h_s or ZB <= a < ZB + w_s * h_s for a in mem.r)
        ok &= okk
    check('découpage à la cible : un triangle quelconque sur une cible de w × h donne la même image que sur une cible plus grande, aucun accès hors de [0, w·h) (couleur) et du plan Z (40)', ok)
    # adresses : la cible couleur et le plan Z utilisent la largeur W de la cible couleur ; retour à 0 après 0x3FFFFF
    arr, mem, m = mk(gmx, 4, 2, 3, base=0x3FFFFE, zbase=0x3FFFF0)
    m.execute(tri(sv(0, 0, 100, 1), sv(128, 0, 100, 1), sv(0, 128, 100, 1)))
    check('adresses A16 sur 22 bits : cible 4 × 2 à 0x3FFFFE : les 8 pixels sont aux adresses 0x3FFFFE, 0x3FFFFF, 0, 1, 2, 3, 4, 5 (retour à 0) ; Z à 0x3FFFF0 = 100 (8 mots)',
          all(arr[a] == 1 for a in (0x3FFFFE, 0x3FFFFF, 0, 1, 2, 3, 4, 5)) and arr[6] == 0 and all(arr[0x3FFFF0 + i] == 100 for i in range(8)) and m.compteurs['pix'] == 16, f'{arr[0x3FFFFE]} {arr[0]}')
    # R17 : plan Z = plan couleur (recouvrement) : voie lente, ordre « lecture Z, écriture couleur, écriture Z » pixel par pixel : le Z (100) reste
    arr, mem, m = mk(gmx, 8, 6, 3, zbase=0)
    m.execute(tri(sv(8, 8, 100, 1), sv(72, 8, 100, 1), sv(8, 72, 100, 1)))
    check('R17 : plan Z = plan couleur : voie lente, chaque pixel lit son ancien mot (0 : passe), écrit la couleur puis le Z : 10 mots à 100, pix = 20', (arr[:48] == 100).sum() == 10 and m.compteurs['pix'] == 20)
    # la formule directe du §11.3 (avec wrap48) et le modèle donnent les mêmes z et couleurs Gouraud
    okd = True
    npx = 0
    for seed in range(25 if not rapide_seulement else 8):
        rng = random.Random(7000 + seed)
        words = gm.triangles_aleatoires(rng, 1, 32, 24, avec_etat=False)
        for i in range(0, len(words), 13):
            cmd = words[i:i + 13]
            v = [(gm._s16(cmd[1 + 4 * k]), gm._s16(cmd[2 + 4 * k]), cmd[3 + 4 * k], cmd[4 + 4 * k]) for k in range(3)]
            d = formule_directe(v, 32, 24, True)
            arr, mem, m = mk(gmx, 32, 24, 0b0110, trace=True)
            m.execute(cmd)
            if d is None:
                okd &= m.compteurs['rej'] == 1 and not mem.w
                continue
            ecrits = {(a % 32, a // 32) for a in mem.w if a < ZB}
            okd &= ecrits == set(d)
            for (px_, py_), (z, (r8, g8, b8)) in d.items():
                col = ((r8 >> 3) << 11) | ((g8 >> 2) << 5) | (b8 >> 3)
                okd &= int(arr[py_ * 32 + px_]) == col and int(arr[ZB + py_ * 32 + px_]) == z
            npx += len(d)
    check(f'formule directe du §11.3 (wrap48 compris, écrite à part) = modèle : pixels, z et couleur Gouraud ({npx} pixels)', okd and npx > 100)

    # ----------------------------------------------------------------------------------------------------------
    #  (b) voisins sans trou ni doublon
    # ----------------------------------------------------------------------------------------------------------
    Wc, Hc = 48, 40

    def predicat(X0, X1, Y0, Y1):
        return {(px, py) for py in range(Hc) for px in range(Wc) if X0 <= 16 * px + 8 < X1 and Y0 <= 16 * py + 8 < Y1}

    def executer_maillage(tris, sens, etat=0):
        """tris : liste de triangles (3 sommets (x, y)) ; sens : 'a' tel quel, 'i' chacun inversé, 'm' mélangé au hasard par triangle.
        Rend (compte des écritures par pixel, GFX_REJ, GFX_PIX)."""
        arr, mem, m = mk(gmx, Wc, Hc, etat, trace=True)
        for k, t in enumerate(tris):
            t = list(t)
            if sens == 'i' or (sens == 'm' and (k * 2654435761 >> 7) & 1):
                t[1], t[2] = t[2], t[1]
            if (k % 3) == 1:                                    # et le départ du triangle varie
                t = t[1:] + t[:1]
            m.execute(tri(*[(x, y, 100, 1 + k % 60) for (x, y) in t]))
        cnt = {}
        for a, c in mem.w.items():
            if a < Wc * Hc:
                cnt[(a % Wc, a // Wc)] = c
        return cnt, m.compteurs['rej'], m.compteurs['pix'], arr

    def verifier(tris, X0, X1, Y0, Y1, sens, nom):
        cnt, rej, pix, arr = executer_maillage(tris, sens)
        att = predicat(X0, X1, Y0, Y1)
        ok = set(cnt) == att and all(c == 1 for c in cnt.values())
        if not ok:
            doubles = [k for k, c in cnt.items() if c > 1]
            trous = sorted(att - set(cnt))[:5]
            dehors = sorted(set(cnt) - att)[:5]
            check(nom, False, f'doublons {doubles[:5]} trous {trous} dehors {dehors}')
        return ok

    nb_ok = nb = 0
    rng = random.Random(1234)
    # 1. carré coupé en 2 (les deux diagonales), rectangles aux coordonnées au 1/16 de pixel
    for k in range(60 if not rapide_seulement else 15):
        X0, Y0 = rng.randrange(-40, 16 * 30), rng.randrange(-40, 16 * 25)
        X1, Y1 = X0 + rng.randrange(1, 16 * 30), Y0 + rng.randrange(1, 16 * 25)
        P = [(X0, Y0), (X1, Y0), (X1, Y1), (X0, Y1)]
        diag = [[P[0], P[1], P[2], P[0], P[2], P[3]], [P[0], P[1], P[3], P[1], P[2], P[3]]][k & 1]
        tr = [diag[:3], diag[3:]]
        for sens in 'aim':
            nb += 1
            nb_ok += verifier(tr, X0, X1, Y0, Y1, sens, f'carré coupé en 2 #{k} sens {sens}')
    check(f'carré coupé en 2 (rectangles aléatoires au 1/16 de pixel, 2 diagonales, 3 sens de rotation) : chaque pixel du rectangle écrit exactement 1 fois ({nb_ok}/{nb})', nb_ok == nb)
    # 2. éventails autour d'un point (4 coins ; + des points sur les côtés ; point sur un côté ou sur un coin = triangles d'aire nulle rejetés)
    nb_ok = nb = 0
    for k in range(60 if not rapide_seulement else 15):
        X0, Y0 = rng.randrange(-20, 16 * 20), rng.randrange(-20, 16 * 15)
        X1, Y1 = X0 + rng.randrange(32, 16 * 28), Y0 + rng.randrange(32, 16 * 24)
        contour = [(X0, Y0)]
        for (ax, ay, bx, by) in ((X0, Y0, X1, Y0), (X1, Y0, X1, Y1), (X1, Y1, X0, Y1), (X0, Y1, X0, Y0)):
            for t in sorted(rng.random() for _ in range(rng.randrange(0, 3))):      # sommets supplémentaires sur le côté, dans l'ordre
                contour.append((int(ax + (bx - ax) * t), int(ay + (by - ay) * t)))
            contour.append((bx, by))
        contour = contour[:-1]                                   # le dernier point est le premier
        pts = [contour[0]]                                       # sans doublons consécutifs
        for q in contour[1:]:
            if q != pts[-1]:
                pts.append(q)
        mode = k % 3
        if mode == 0:
            P = (rng.randrange(X0 + 1, X1), rng.randrange(Y0 + 1, Y1))      # point strictement dedans
        elif mode == 1:
            P = (rng.randrange(X0, X1 + 1), Y0)                              # sur un côté : triangles d'aire nulle avec les points de ce côté
        else:
            P = (X1, Y1)                                                     # sur un coin
        tr = [(P, pts[i], pts[(i + 1) % len(pts)]) for i in range(len(pts))]
        for sens in 'aim':
            nb += 1
            nb_ok += verifier(tr, X0, X1, Y0, Y1, sens, f'éventail #{k} sens {sens}')
    check(f'éventails autour d\'un point intérieur, sur un côté ou sur un coin (triangles d\'aire nulle rejetés), sommets en plus sur les côtés : chaque pixel du rectangle exactement 1 fois ({nb_ok}/{nb})', nb_ok == nb)
    # 3. grilles de triangles aléatoires couvrant un rectangle
    nb_ok = nb = 0
    for k in range(40 if not rapide_seulement else 10):
        X0, Y0 = rng.randrange(-30, 16 * 18), rng.randrange(-30, 16 * 14)
        nx, ny = rng.randrange(1, 8), rng.randrange(1, 8)
        cw, ch = rng.randrange(20, 16 * 8), rng.randrange(20, 16 * 7)
        X1, Y1 = X0 + nx * cw, Y0 + ny * ch
        jx, jy = cw // 4, ch // 4
        gridp = {}
        for j in range(ny + 1):
            for i in range(nx + 1):
                x, y = X0 + i * cw, Y0 + j * ch
                if 0 < i < nx:                                    # un sommet intérieur bouge dans les deux sens ; un sommet du bord seulement le long du bord
                    x += rng.randrange(-jx, jx + 1)
                if 0 < j < ny:
                    y += rng.randrange(-jy, jy + 1)
                gridp[(i, j)] = (x, y)
        tr = []
        for j in range(ny):
            for i in range(nx):
                a, b, c, d = gridp[(i, j)], gridp[(i + 1, j)], gridp[(i + 1, j + 1)], gridp[(i, j + 1)]
                tr += [(a, b, c), (a, c, d)] if rng.random() < 0.5 else [(a, b, d), (b, c, d)]
        rng.shuffle(tr)
        aire = sum(abs((t[1][0] - t[0][0]) * (t[2][1] - t[0][1]) - (t[2][0] - t[0][0]) * (t[1][1] - t[0][1])) for t in tr)
        if aire != 2 * (X1 - X0) * (Y1 - Y0):
            continue                                              # maillage replié : pas un pavage (ne devrait pas arriver, jitter < cellule / 4)
        for sens in 'aim':
            nb += 1
            nb_ok += verifier(tr, X0, X1, Y0, Y1, sens, f'grille #{k} {nx}×{ny} sens {sens}')
    check(f'grilles aléatoires de triangles (jusqu\'à 7 × 7 cases, 98 triangles, sommets au 1/16 de pixel, ordre mélangé, 3 sens) : chaque pixel du rectangle exactement 1 fois ({nb_ok}/{nb})', nb_ok == nb and nb >= 90 * (1 if not rapide_seulement else 0.2))
    # 4. élimination des faces arrière : un maillage dans un sens est dessiné (1 fois), dans l'autre il est entièrement rejeté
    X0, Y0, X1, Y1 = 20, 36, 20 + 16 * 20 + 5, 36 + 16 * 14 + 3
    P = [(X0, Y0), (X1, Y0), (X1, Y1), (X0, Y1)]
    tr = [(P[0], P[1], P[2]), (P[0], P[2], P[3])]            # D > 0 pour les deux
    cnt, rej, pix, arr = executer_maillage(tr, 'a', 8)
    cnt2, rej2, pix2, arr2 = executer_maillage(tr, 'i', 8)
    att = predicat(X0, X1, Y0, Y1)
    check('faces arrière éliminées : le carré coupé en 2 dans le sens avant : dessiné 1 fois par pixel, GFX_REJ = 0 ; dans le sens arrière : rien, GFX_REJ = 2',
          set(cnt) == att and all(c == 1 for c in cnt.values()) and rej == 0 and not cnt2 and rej2 == 2 and not arr2[:Wc * Hc].any(), f'{rej} {rej2} {len(cnt2)}')
    # gaps avec le test Z : un maillage plat (z constant) avec test Z + écriture Z couvre aussi chaque pixel
    cnt, rej, pix, arr = executer_maillage(tr, 'a', 3)
    check('maillage avec test Z et écriture Z (SET_STATE = 3) : aucun trou (les 2 triangles remplissent le rectangle, GFX_PIX = 2 × pixels)', {(i % Wc, i // Wc) for i in np.flatnonzero(arr[:Wc * Hc])} == att and pix == 2 * len(att))
    return


# =====================================================================================================================
#  Lancement : le vrai modèle
# =====================================================================================================================
print('=== (a) rejets, (b) voisins, (c) cas écrits à la main ===')
suite_abc(gm)
print(f'    [{time.time() - T0:.1f} s]')

# ---------------------------------------------------------------------------------------------------------------
#  (d) comparaisons indépendantes
# ---------------------------------------------------------------------------------------------------------------
print('=== (d) comparaisons indépendantes ===')

# d0. le générateur
w1 = gm.triangles_aleatoires(random.Random(5), 60, 64, 48)
w2 = gm.triangles_aleatoires(random.Random(5), 60, 64, 48)
w3 = gm.triangles_aleatoires(random.Random(5), 60, 64, 48, avec_etat=False, avec_rejets=False)
check('triangles_aleatoires : déterministe (même graine, même liste) ; mots sur 16 bits ; ≥ n triangles de 13 mots (+ des SET_STATE de 2 mots) ; sans état : que des TRI_2D',
      w1 == w2 and all(0 <= w < 65536 for w in w1) and len(w3) % 13 == 0 and len(w3) >= 60 * 13 and all(w3[i] == 0x1000 for i in range(0, len(w3), 13))
      and any(w1[i] == 0x0900 for i in range(len(w1))))
lt = gm.liste_triangles(random.Random(7), 30, 40, 30, base=0x100, zbase=0x2000)
mem = np.zeros(1 << 22, dtype=np.uint16)
mt = gm.Moteur(mem, tri_2d=True)
mt.execute(lt)
check('liste_triangles : SET_TARGET (couleur, Z), SET_STATE, CLEAR p = 3, puis les triangles : la liste s\'exécute en entier (rien en attente), la cible est à 0x100',
      not mt.pendant and mt.cible == (0x100, 40, 30) and mt.zbase == 0x2000 and mt.compteurs['pix'] > 2 * 1200 and lt == gm.liste_triangles(random.Random(7), 30, 40, 30, base=0x100, zbase=0x2000))
nrej0 = nrej = ntri = nvide = nrev = npix = 0
for seed in range(40):
    arr, mem, m = mk(gm, 64, 48, 3)
    m.execute(gm.triangles_aleatoires(random.Random(seed), 100, 64, 48, avec_etat=False))
    ntri += m.acces['tri'] + m.acces['tri_court']
    nrej += m.compteurs['rej']
    nvide += m.acces['tri_court'] - m.compteurs['rej']
    npix += m.compteurs['pix']
check(f'le générateur couvre : sur {ntri} triangles, {nrej} rejetés (D = 0), {nvide} de boîte vide, {npix} mots écrits : tous les cas se produisent', nrej > 100 and nvide > 100 and npix > 100000)
nrev = 0
for seed in range(40):
    arr, mem, m = mk(gm, 64, 48, 3 | 8)
    m.execute(gm.triangles_aleatoires(random.Random(seed), 100, 64, 48, avec_etat=False))
    nrev += m.compteurs['rej']
check(f'… avec SET_STATE[3] = 1 le nombre de rejets augmente (faces arrière) : {nrev} > {nrej}', nrev > 2 * nrej)

# d1. voie rapide (numpy, ligne par ligne) = voie lente (pixel par pixel) = liste Python = SDRAM de la carte
okr = oks = okl = True
nw = 0
for seed in range(16):
    words = gm.triangles_aleatoires(random.Random(1000 + seed), 40, 40, 30, extremes=0.1)
    nw += len(words)
    res = []
    for rap in (True, False):
        arr, mem, m = mk(gm, 40, 30, 3 | 0)
        m.rapide = rap
        m.execute(words)
        res.append((arr.copy(), dict(m.compteurs), dict(m.acces)))
    okr &= (res[0][0] == res[1][0]).all() and res[0][1] == res[1][1] and res[0][2] == res[1][2]
    if seed < 4:                                                  # mémoire = liste Python
        lm = [0] * (1 << 22)
        ml = gm.Moteur(lm, tri_2d=True)
        ml.execute(st(0, 0, 40, 30) + st(1, ZB, 40, 30) + sstate(3) + words)
        okl &= np.array_equal(np.array(lm, dtype=np.uint16), res[0][0]) and ml.compteurs == res[0][1]
    if seed < 3:                                                  # mémoire = SDRAM de la carte (qui contient le motif de l'auto-test)
        from gfx_card import SdramVue
        card = GfxCard()
        init = np.array(card.sdram_read(0, ZB + 1200), dtype=np.uint16)
        mem2 = np.zeros(1 << 22, dtype=np.uint16)
        mem2[:ZB + 1200] = init
        m2 = gm.Moteur(mem2, tri_2d=True)
        m2.execute(st(0, 0, 40, 30) + st(1, ZB, 40, 30) + sstate(3) + words)
        mv = gm.Moteur(SdramVue(card), tri_2d=True)
        mv.execute(st(0, 0, 40, 30) + st(1, ZB, 40, 30) + sstate(3) + words)
        oks &= np.array_equal(np.array(card.sdram_read(0, ZB + 1200), dtype=np.uint16), mem2[:ZB + 1200]) and mv.compteurs == m2.compteurs
check(f'listes aléatoires de TRI_2D ({nw} mots, 16 graines) : voie numpy ligne par ligne = voie lente pixel par pixel (mémoire, compteurs, acces)', okr)
check('… et la voie rapide donne le même résultat sur une liste Python (4 graines) et sur la SDRAM de la carte émulée (3 graines)', okl and oks)

# d2. même sommets S12.4 : couverture identique au rastériseur indépendant (flottants exacts)
ntot = nd = 0
npix_tot = 0
for seed in range(450):
    rng = random.Random(5000 + seed)
    Wc, Hc = rng.choice((16, 40, 64)), rng.choice((12, 24, 48))
    words = gm.triangles_aleatoires(rng, 1, Wc, Hc, avec_etat=False)
    for i in range(0, len(words), 13):
        cmd = words[i:i + 13]
        v = [(gm._s16(cmd[1 + 4 * k]), gm._s16(cmd[2 + 4 * k]), cmd[3 + 4 * k], 0xFFFF) for k in range(3)]
        got, m = rendre_couverture(gm, v, Wc, Hc, 0)
        exp = couverture_indep([(x / 16, y / 16) for (x, y, _, _) in v], Wc, Hc)
        ntot += 1
        npix_tot += len(exp)
        if got != exp:
            nd += 1
            if nd <= 3:
                print('   différence', v, sorted(got ^ exp)[:6])
check(f'couverture = rastériseur indépendant (mêmes sommets S12.4, flottants exacts, règle gauche/haute déduite du 3e sommet, boucle sur toute la cible) : {ntot} triangles, {npix_tot} pixels, {nd} différences',
      nd == 0 and ntot >= 450 and npix_tot > 10000)

# d3. sommets RÉELS (arrondis au 1/16) : les écarts sont des pixels à moins de √2/32 pixel d'une arête
EPS = math.sqrt(2) / 32
ntri = nd = 0
npix_tot = 0
dmax = 0.0
nrej_q = 0
for seed in range(350):
    rng = random.Random(9000 + seed)
    Wc, Hc = 40, 30
    taille = rng.choice((0.7, 2, 6, 15, 30, 60))
    cx, cy = rng.uniform(0, Wc), rng.uniform(0, Hc)
    P = [(cx + rng.uniform(-taille, taille), cy + rng.uniform(-taille, taille)) for _ in range(3)]
    Q = [(round(x * 16), round(y * 16)) for (x, y) in P]
    v = [(qx, qy, 100, 0xFFFF) for (qx, qy) in Q]
    got, m = rendre_couverture(gm, v, Wc, Hc, 0)
    exp = couverture_indep(P, Wc, Hc)
    Qf = [(qx / 16, qy / 16) for (qx, qy) in Q]
    ntri += 1
    npix_tot += len(exp)
    nrej_q += m.compteurs['rej']
    for (px, py) in got ^ exp:
        c = (px + 0.5, py + 0.5)
        d = dist_bord(c, Qf) if (px, py) in exp else dist_bord(c, P)    # exp \ got : près du bord du triangle arrondi ; got \ exp : près du vrai bord
        dmax = max(dmax, d)
        nd += 1
        if d > EPS + 1e-9:
            print('   écart NON expliqué', P, (px, py), d)
check(f'sommets réels arrondis au 1/16 : {ntri} triangles, {npix_tot} pixels de référence, {nd} pixels différents, tous à ≤ {dmax:.4f} px d\'une arête (borne √2/32 = {EPS:.4f}) : écarts = précision S12.4',
      dmax <= EPS + 1e-9 and ntri == 350)
print(f'    (écarts : {nd} pixels sur {npix_tot}, soit {100 * nd / max(1, npix_tot):.2f} % ; distance maximale à l\'arête {dmax:.4f} pixel ; {nrej_q} triangles devenus d\'aire nulle par l\'arrondi)')


# d4. Z et Gouraud = interpolation exacte (fractions) à l'erreur d'arrondi des gradients près ; formule directe du §11.3
Fr = Fraction
ntri = npx = nbad = 0
nskip_wrap = 0
for seed in range(150):
    rng = random.Random(8000 + seed)
    Wc, Hc = 32, 24
    words = gm.triangles_aleatoires(rng, 1, Wc, Hc, avec_etat=False)
    for i in range(0, len(words), 13):
        cmd = words[i:i + 13]
        v = [(gm._s16(cmd[1 + 4 * k]), gm._s16(cmd[2 + 4 * k]), cmd[3 + 4 * k], cmd[4 + 4 * k]) for k in range(3)]
        D = (v[1][0] - v[0][0]) * (v[2][1] - v[0][1]) - (v[2][0] - v[0][0]) * (v[1][1] - v[0][1])
        if D == 0:
            continue
        sv_ = gm.tri_preparer(v, False, Wc, Hc, True)
        if sv_.px_min > sv_.px_max or sv_.py_min > sv_.py_max:
            continue
        # gradients qui débordent de 48 bits : le modèle applique wrap48 au gradient AVANT l'origine (§11.3) : on ne compare pas (on les compte)
        if any(abs(g) >= 1 << 47 for a in [sv_.az] + sv_.ac for g in (a[1], a[2])):
            nskip_wrap += 1
            continue
        arr, mem, m = mk(gm, Wc, Hc, 0b0110)
        m.execute(cmd)
        w = sv_.v
        for py in range(Hc):
            for px in range(Wc):
                if not sv_.dedans(16 * px + 8, 16 * py + 8):
                    continue
                S = (Fr(16 * px + 8), Fr(16 * py + 8))
                (xa, ya, za, ca), (xb, yb, zb, cb), (xc, yc, zc, cc) = w
                l1 = Fr((S[0] - xa) * (yc - ya) - (S[1] - ya) * (xc - xa), sv_.D)      # poids des sommets 1 et 2 (coordonnées barycentriques exactes)
                l2 = Fr((xb - xa) * (S[1] - ya) - (yb - ya) * (S[0] - xa), sv_.D)
                l0 = 1 - l1 - l2
                # erreur d'arrondi : chaque gradient est floor(…) (erreur < 1/65 536 par pixel) et l'origine part du SOMMET 0 : distance (en pixels)
                # du centre du pixel au sommet 0 en x et en y + 3 unités (floor de l'origine, >> 4, floor final)
                eps = Fr(abs(S[0] - xa) // 16 + abs(S[1] - ya) // 16 + 4, 65536)
                ex = [l0 * a + l1 * b + l2 * c for (a, b, c) in [(za, zb, zc)] + [tuple(gm.rgb565_8(c)[k] for c in (ca, cb, cc)) for k in range(3)]]
                idx = py * Wc + px
                got = [int(arr[ZB + idx])] + [None] * 3
                col = int(arr[idx])
                got[1], got[2], got[3] = (col >> 11) & 31, (col >> 5) & 63, col & 31
                npx += 1
                lim = [(0, 65535, 0), (0, 255, 3), (0, 255, 2), (0, 255, 3)]
                for k in range(4):
                    lo = min(max(math.floor(ex[k] - eps), 0), lim[k][1])
                    hi = min(max(math.floor(ex[k] + eps), 0), lim[k][1])
                    if k == 0:
                        okk = lo <= got[0] <= hi
                    else:
                        okk = (lo >> lim[k][2]) <= got[k] <= (hi >> lim[k][2])
                    if not okk:
                        nbad += 1
                        if nbad <= 3:
                            print('   interpolation hors tolérance', v, (px, py), k, float(ex[k]), got[k])
        ntri += 1
check(f'z et Gouraud = interpolation exacte (fractions) à ± (|Δx| + |Δy| + 4)/65 536 près (Δ : distance au sommet 0, en pixels) : {ntri} triangles, {npx} pixels, {nbad} hors tolérance ({nskip_wrap} triangles aux gradients > 2^47 laissés de côté : wrap48)',
      nbad == 0 and npx > 3000)

# ---------------------------------------------------------------------------------------------------------------
#  (e) la carte émulée
# ---------------------------------------------------------------------------------------------------------------
print('=== (e) la carte émulée (GfxCard(etape=6)) ===')


def push(g, words, t, step=15):
    for w in words:
        t += step
        g.arrive = g.now = t
        g.reg_write(3, w)
    return t


ZBC = 0x4000
g = GfxCard(etape=6)
t = push(g, st(0, 0, 64, 48) + st(1, ZBC, 64, 48) + clear(0, 0, 3) + sstate(3), 1000)
g.settle()
g.reg_read(R_PIX)                                              # (le CLEAR a compté 6 144 mots ÷ 256 = 24 : on remet à 0)
FT = tri(sv(8, 8, 100, 0x1234), sv(72, 8, 100, 0x1234), sv(8, 72, 100, 0x1234))
t = push(g, FT, int(g.eng_t) + 5000)
end = g.settle()
sT = gm.tri_preparer([(8, 8, 100, 0x1234), (72, 8, 100, 0x1234), (8, 72, 100, 0x1234)], False, 64, 48, False)
boite = (sT.px_max - sT.px_min + 1) * (sT.py_max - sT.py_min + 1)
exp_end = g.arrive + (COST_CMD + 13 + COST_TRI_SETUP + COST_TRI_PIXEL * boite) / CORE_PER_CPU
check(f'carte étape 6 : TRI_2D dessiné (10 pixels) : image dans la SDRAM, fin de la commande = arrivée du dernier mot + (3 + 13 + 40 + 2,2 × {boite} pixels de boîte) / {CORE_PER_CPU:.3f} cycles CPU',
      all(g.sdram_get(y * 64 + x) == 0x1234 for (x, y) in [(0, 0), (3, 0), (2, 1), (0, 3)]) and g.sdram_get(4) == 0 and abs(end - exp_end) < 1e-6 and g.model.compteurs['rej'] == 0,
      f'{end} {exp_end}')
g.now = end - 50
check('… occupé 50 cycles avant la fin, au repos 50 cycles après', (g.stat() >> 1) & 1 == 1)
g.now = end + 50
check('… (au repos)', (g.stat() >> 1) & 1 == 0 and g.free() == 1024)
check('GFX_PIX : 20 mots écrits (10 couleurs + 10 Z) ÷ 256 = 0 (la fraction est gardée) ; GFX_REJ = 0 ; GFX_CERR = 0', (g.reg_read(R_PIX), g.reg_read(R_REJ), g.reg_read(R_CERR)) == (0, 0, 0))
# rejets : GFX_REJ, remis à 0 par la lecture, coût d'un rejeté
bad = tri(sv(8, 8), sv(40, 40), sv(72, 72))
t = push(g, bad + bad + tri(sv(8, 8), sv(8, 8), sv(8, 8)) + FT, g.now)
end = g.settle()
g.now = end + 100
check('GFX_REJ : 3 triangles D = 0 rejetés, 1 dessiné : GFX_REJ = 3, puis 0 (remis à 0 par la lecture)', (g.reg_read(R_REJ), g.reg_read(R_REJ)) == (3, 0))
gc = GfxCard(etape=6)
push(gc, st(0, 0, 64, 48) + st(1, ZBC, 64, 48), 1000)
gc.settle()
t = push(gc, bad, int(gc.eng_t) + 5000)
end = gc.settle()
check('coût d\'un triangle rejeté : arrivée du dernier mot + (3 + 13 + 8) cycles de clk_core', abs(end - (gc.arrive + (COST_CMD + 13 + COST_TRI_REJ) / CORE_PER_CPU)) < 1e-6)
# faces arrière par la carte
gc = GfxCard(etape=6)
t = push(gc, st(0, 0, 64, 48) + st(1, ZBC, 64, 48) + clear(0, 0, 3) + sstate(3 | 8) + tri(sv(8, 8, 100, 5), sv(8, 72, 100, 5), sv(72, 8, 100, 5)), 1000)
gc.settle()
gc.now = gc.eng_t + 10
check('faces arrière par la carte (SET_STATE = 0x000B, D < 0) : rien dessiné, GFX_REJ = 1', gc.sdram_get(0) == 0 and gc.reg_read(R_REJ) == 1)
# étape 5 : TRI_2D sauté (comme avant)
g5 = GfxCard(etape=5)
t = push(g5, st(0, 0, 64, 48) + st(1, ZBC, 64, 48) + FT + rect(0, 0, 2, 1, 7), 1000)
g5.settle()
g5.now = g5.eng_t + 10
check('étape 5 : TRI_2D sauté avec ses 13 mots (rien dessiné, GFX_REJ lit 0, GFX_CERR = 0), FILL_RECT suivant exécuté', g5.sdram_get(0) == 7 and g5.sdram_get(3) == GfxCard(etape=5).sdram_get(3) and g5.reg_read(R_REJ) == 0 and g5.reg_read(R_CERR) == 0 and g5.model.tri_2d is False)
g6 = GfxCard(etape=6)
check('l\'étape par défaut reste 5 (le défaut ne change pas) ; etape=6 demande tri_2d=True au moteur', GfxCard().etape == 5 and g6.model.tri_2d is True)
# reset du bus
t = push(g6, st(0, 0, 64, 48) + bad, 1000)
g6.settle()
g6.reset(g6.eng_t + 100)
g6.now = g6.eng_t + 200
check('reset du bus : GFX_REJ remis à 0 (et le moteur : compteur rej = 0)', g6.reg_read(R_REJ) == 0 and g6.model.compteurs['rej'] == 0)
# listes aléatoires par la FIFO de la carte = rejeu par le modèle
okc = True
nwc = 0
for seed in range(5):
    words = st(0, 0, 40, 30) + st(1, ZBC, 40, 30) + clear(0, 0, 3) + gm.triangles_aleatoires(random.Random(2000 + seed), 40, 40, 30, extremes=0.08)
    nwc += len(words)
    mem = np.zeros(1 << 22, dtype=np.uint16)
    mm = gm.Moteur(mem, tri_2d=True)
    mm.execute(words)
    c2 = GfxCard(etape=6)
    t = 0
    for wd in words:
        t += 60
        c2.arrive = c2.now = t
        while c2.free() == 0:
            t += 20_000
            c2.arrive = c2.now = t
        c2.reg_write(3, wd)
    c2.settle()
    okc &= np.array_equal(np.array(c2.sdram_read(0, 1200) + c2.sdram_read(ZBC, 1200), dtype=np.uint16), np.concatenate((mem[:1200], mem[ZBC:ZBC + 1200]))) and c2.lost == 0 and c2.rej == mm.compteurs['rej'] and c2.pix == mm.compteurs['pix'] >> 8
check(f'5 listes aléatoires de TRI_2D ({nwc} mots) poussées dans la FIFO de la carte : SDRAM = rejeu du modèle, GFX_REJ et GFX_PIX = ceux du modèle, aucun mot perdu', okc)

# ---------------------------------------------------------------------------------------------------------------
#  l'étape 5 est inchangée quand tri_2d = False
# ---------------------------------------------------------------------------------------------------------------
mem = np.zeros(1 << 22, dtype=np.uint16)
m5 = gm.Moteur(mem)
m5.execute(st(0, 0, 8, 6) + FT + rect(0, 0, 2, 1, 7))
check('Moteur(mem) sans tri_2d : comportement de l\'étape 5 : TRI_2D sauté (13 mots), compteurs = {cerr, pix} seulement, pas de clé \'rej\'', not (mem[8:48] != 0).any() and mem[0] == 7 and m5.compteurs == {'cerr': 0, 'pix': 2}
      and set(m5.acces) == {'rafales', 'mots', 'pas'} and not m5.pendant)

# ---------------------------------------------------------------------------------------------------------------
#  (f) mutants du modèle : chacun doit être vu par (a)-(c)
# ---------------------------------------------------------------------------------------------------------------
print('=== (f) mutants du modèle ===')
# la suite (a)-(c) avec la voie LENTE du vrai modèle (pixel par pixel) : mêmes résultats
VOIE_RAPIDE = False
QUIET = True
avant = fails
suite_abc(gm, rapide_seulement=True)
nl = fails - avant
QUIET = False
check('suite (a)-(c) refaite avec la voie lente (pixel par pixel) du vrai modèle : 0 échec', nl == 0, f'{nl} échecs')
VOIE_RAPIDE = True

SRC = open(os.path.join(HERE, 'gfx_model.py'), encoding='utf-8').read()
# (nom, texte à remplacer, remplacement, voie : True = numpy ligne par ligne, False = voie lente)
MUTANTS = [
    ('haut-gauche toujours faux (trous entre voisins)', 'st.tl.append(A > 0 or (A == 0 and B > 0))', 'st.tl.append(False)', True),
    ('haut-gauche toujours vrai (pixels écrits deux fois)', 'st.tl.append(A > 0 or (A == 0 and B > 0))', 'st.tl.append(True)', True),
    ('haut-gauche inversé (bas-droite)', 'st.tl.append(A > 0 or (A == 0 and B > 0))', 'st.tl.append(A < 0 or (A == 0 and B < 0))', True),
    ('test Z non strict (≥), voie lente', 'if not zp > int(mem[za]):', 'if zp < int(mem[za]):', False),
    ('test Z non strict (≥), voie rapide', 'ok = ok & (zp > zt)', 'ok = ok & (zp >= zt)', True),
    ('Z « le plus petit gagne »', 'ok = ok & (zp > zt)', 'ok = ok & (zp < zt)', True),
    ('faces arrière jamais éliminées', "if cull:\n            return 'dos'", "if False:\n            return 'dos'", True),
    ('D = 0 non rejeté', "if D == 0:\n        return 'D0'", "if D == 12345678901:\n        return 'D0'", True),
    ('échange des sommets 1 et 2 sans z ni couleur', 'v = [v[0], v[2], v[1]]', 'v = [v[0], (v[2][0], v[2][1], v[1][2], v[1][3]), (v[1][0], v[1][1], v[2][2], v[2][3])]', True),
    ('boîte trop courte à droite', 'st.px_max = min(W - 1, (max(xs) - 8) >> 4)', 'st.px_max = min(W - 1, (max(xs) - 9) >> 4)', True),
    ('boîte trop courte en haut', 'st.py_min = max(0, (min(ys) - 8 + 15) >> 4)', 'st.py_min = max(0, (min(ys) - 8 + 16) >> 4)', True),
    ('boîte non découpée à droite', 'st.px_max = min(W - 1, (max(xs) - 8) >> 4)', 'st.px_max = (max(xs) - 8) >> 4', True),
    ('écriture Z sans regarder SET_STATE[1] (voie rapide)', "if etat & 2:\n                    self._ecrire(a_z + r0", "if True:\n                    self._ecrire(a_z + r0", True),
    ('écriture Z sans regarder SET_STATE[1] (voie lente)', "if etat & 2:\n                    mem[za] = zp", "if True:\n                    mem[za] = zp", False),
    ('rejets comptés deux fois', "self.compteurs['rej'] += 1", "self.compteurs['rej'] += 2", True),
    ('gradient arrondi vers +∞ (au lieu de −∞)', 'return n // d', 'return -((-n) // d)', True),
    ('ombrage plat = couleur c1 au lieu de c0', 'flat = None if gouraud else st.v[0][3]', 'flat = None if gouraud else st.v[1][3]', True),
    ('test Z : Z du tampon non lu (toujours 0)', 'zt = _np.asarray(self._lire(a_z, i1 - i0), dtype=i64)', 'zt = _np.zeros(i1 - i0, dtype=i64)', True),
    ('z non saturé à 65 535 (modulo 2^16)', '_np.clip(att(st.az, iy)[i0:i1] >> 16, 0, 65535)', '(att(st.az, iy)[i0:i1] >> 16) & 0xFFFF', True),
    ('pas de wrap48 sur les gradients', 'w48(floor_div(', '(floor_div(', True),
]
QUIET = True
nmut_ok = 0
for nom, old, new, voie in MUTANTS:
    if SRC.count(old) == 0:
        QUIET = False
        check(f'mutant « {nom} » : la chaîne à muter existe dans gfx_model.py', False, old)
        QUIET = True
        continue
    mod = types.ModuleType('gfx_model_mut')
    mod.__file__ = os.path.join(HERE, 'gfx_model.py')
    avant = fails
    VOIE_RAPIDE = voie
    try:
        exec(compile(SRC.replace(old, new), 'gfx_model_mut', 'exec'), mod.__dict__)
        suite_abc(mod, rapide_seulement=True)
        vu = fails > avant
    except Exception:                                                # un plantage compte comme « vu »
        vu = True
    nouveaux = fails - avant
    fails = avant                                                    # les échecs des mutants ne sont pas des échecs du test
    QUIET = False
    check(f'mutant « {nom} » : détecté par (a)-(c)' + (f' ({nouveaux} contrôles en échec)' if nouveaux else ' (plantage)'), vu)
    nmut_ok += vu
    QUIET = True
QUIET = False
VOIE_RAPIDE = True
check(f'{nmut_ok} mutants sur {len(MUTANTS)} détectés', nmut_ok == len(MUTANTS))

print(f'[{time.time() - T0:.0f} s]')
print(f'ECHECS : {fails}')
sys.exit(1 if fails else 0)
