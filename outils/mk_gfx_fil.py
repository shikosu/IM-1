#!/usr/bin/env python3
"""mk_gfx_fil.py : fabrique exemples/gfx_fil.asm (démo « fil de fer » de la carte graphique : la commande LINE_V, rapport 04 §2 d'Irchystem).

    python3 outils/mk_gfx_fil.py            # écrit exemples/gfx_fil.asm à partir de outils/gfx_fil.tpl
    python3 outils/mk_gfx_fil.py --check    # vérifie que exemples/gfx_fil.asm est à jour (« OK … » / « PAS A JOUR … »)

Le programme est écrit à la main dans le gabarit outils/gfx_fil.tpl ; ce script remplace les lignes « ;@@EQU@@ » et « ;@@DATA@@ » par des constantes
et des tables : les matrices de rotation en Q2.14 (une par image et par objet), les sommets, les commandes LINE_V, la scène de contrôle et les pixels
de contrôle. Ne pas modifier exemples/gfx_fil.asm à la main : modifier le gabarit ou ce script, puis relancer. Il faut numpy.

Ce que le programme dessine (surface de 640 × 360, SET_VIEW f = 400, cx = 320, cy = 180, NEAR = 1) :
  un CUBE de 300 unités d'arête au centre (0, 0, 700), en fil de fer (12 arêtes = 6 LINE_V de deux côtés), qui tourne de 6°, 9° et 3° par image autour de
  x, y et z (sommets 0 à 7 du cache : 8 VERTEX par image) ;
  une GRILLE de 5 × 5 sommets (4 × 4 cases de 110 unités, plan y = 0 de l'objet), penchée de 20° vers l'avant puis qui tourne de 3° par image autour de la
  verticale, centrée en (0, −240, 800) (sommets 16 à 40 : 25 VERTEX par image ; 20 LINE_V = 40 côtés).
  120 images par cycle (3° de rotation de base par image) : les angles se rebouclent exactement.
Le CPU n'envoie QUE des SET_MATRIX, des VERTEX et des LINE_V (et, par image, SET_TARGET, CLEAR couleur et SWAP) : aucune projection, aucun pixel.

Ce fichier contient aussi la référence INDÉPENDANTE du dessin (projection en fractions exactes, tracé de Bresenham classique) : le test
outils/test_gfx_fil_emu.py compare l'image de la carte à celle-ci, pas à gfx_model.Moteur.
"""
import math
import os
import random
import sys
from fractions import Fraction

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
import gfx_model as gm

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..')

# ----------------------------------------------------------------------------------------------------------------------
#  Paramètres de la démo
# ----------------------------------------------------------------------------------------------------------------------
NA = 120                        # images par cycle
IT = 25                         # image de la scène de contrôle
W, Hh = 640, 360
B0, B1 = 0x000000, 0x040000     # tampons couleur (DISP_BASE_H 0 et 4)
BG, BLK = 0x0008, 0x0000        # fond de la démo, noir
CX, CY, F, K, NEAR = 320, 180, 400, 256, 1
TAILLE = 150
CTR_CUBE = (0, 0, 700)
PAS = 3.0                       # degrés par image
AX_CUBE = (2.0, 3.0, 1.0)       # le cube tourne de AX × angle autour de x, y, z
ESP = 110                       # grille : écart entre sommets
CTR_GRILLE = (0, -240, 800)
PENCHE = -20.0                  # degrés autour de x (la grille monte vers le fond)
COUL_GRILLE = (6 << 11) | (48 << 5) | 24
NCHK = 48
NLIGNES_IMAGE = 52              # lignes tracées par image : 20 LINE_V de la grille (40) + 6 du cube (12)
V_CUBE, V_GRILLE = 0, 16        # premier numéro de sommet du cache

# les 12 arêtes du cube en 6 LINE_V : anneau du bas 0-1-2-3, anneau du haut 4-5-6-7, verticales i ↔ i + 4 (numérotation « anneau » ; RING la traduit en
# numéros de gm.cube_sommet : bits 4·x + 2·y + z). (i0, i1, i2) dessine i0 → i1 puis i1 → i2.
RING = [0, 4, 5, 1, 2, 6, 7, 3]
CUBE_LV = [(3, 0, 4), (0, 1, 5), (1, 2, 6), (2, 3, 7), (4, 5, 6), (6, 7, 4)]
GRILLE_LV = ([(5 * r + 0, 5 * r + 1, 5 * r + 2) for r in range(5)] + [(5 * r + 2, 5 * r + 3, 5 * r + 4) for r in range(5)]
             + [(c, c + 5, c + 10) for c in range(5)] + [(c + 10, c + 15, c + 20) for c in range(5)])


def H(code, p=0):
    return (code << 8) | p


def st(sel, base, w, h):
    return [H(1, sel), (base >> 16) & 0x3F, base & 0xFFFF, w, h]


def clear(c, z=0, p=1):
    return [H(2, p), c, z]


def swap(p, base):
    return [H(7, p), (base >> 16) & 0x3F, base & 0xFFFF]


def aretes(lv):
    """Les arêtes (paires de numéros, sans l'ordre) que dessine une liste de LINE_V."""
    out = []
    for (a, b, c) in lv:
        out.append(frozenset((a, b)))
        if c != b:
            out.append(frozenset((b, c)))
    return out


# ----------------------------------------------------------------------------------------------------------------------
#  Les objets de chaque image : matrice (Q2.14), translation, sommets, LINE_V
# ----------------------------------------------------------------------------------------------------------------------
def mul3(A, B):
    return [[sum(A[i][k] * B[k][j] for k in range(3)) for j in range(3)] for i in range(3)]


def q214(R):
    return [max(-32768, min(32767, int(round(v * 16384)))) for row in R for v in row]


def mat_cube(i):
    return gm.matrice_rotation(AX_CUBE[0] * PAS * i, AX_CUBE[1] * PAS * i, AX_CUBE[2] * PAS * i, 1.0), CTR_CUBE


def mat_grille(i):
    R = mul3(gm.rot_flottant(rx=PENCHE), gm.rot_flottant(ry=PAS * i))        # d'abord le tour autour de la verticale, puis la bascule
    return q214(R), CTR_GRILLE


SOMMETS_CUBE = [(gm.cube_sommet(k, TAILLE), gm.CUBE_COULEURS[k]) for k in range(8)]
SOMMETS_GRILLE = [((ESP * (c - 2), 0, ESP * (r - 2)), COUL_GRILLE) for r in range(5) for c in range(5)]       # numéro 5 r + c
LV_CUBE = [tuple(V_CUBE + RING[i] for i in t) for t in CUBE_LV]
LV_GRILLE = [tuple(V_GRILLE + i for i in t) for t in GRILLE_LV]

# toutes les arêtes sont là, une fois chacune
_ar = aretes(CUBE_LV)
assert len(_ar) == 12 and len(set(_ar)) == 12
assert all(bin(RING[a] ^ RING[b]).count('1') == 1 for (a, b) in map(tuple, _ar)), 'un LINE_V du cube ne relie pas deux sommets voisins'
_ag = aretes(GRILLE_LV)
assert len(_ag) == 40 and len(set(_ag)) == 40
assert all(abs((a // 5 - b // 5)) + abs((a % 5 - b % 5)) == 1 for (a, b) in map(tuple, _ag))


def objet_mots(m, t, sommets, lv, n0):
    """SET_MATRIX + VERTEX n0… + LINE_V d'un objet."""
    w = gm.set_matrix_mots(m, t)
    for k, ((x, y, z), c) in enumerate(sommets):
        w += gm.vertex_mots(n0 + k, x, y, z, c)
    for (a, b, c) in lv:
        w += gm.line_v_mots(a, b, c)
    return w


def objets(i):
    """Les deux objets de l'image i : grille (13 + 125 + 40 mots) puis cube (13 + 40 + 12 mots)."""
    return (objet_mots(*mat_grille(i % NA), SOMMETS_GRILLE, LV_GRILLE, V_GRILLE) + objet_mots(*mat_cube(i % NA), SOMMETS_CUBE, LV_CUBE, V_CUBE))


VIEW = gm.set_view_mots(16 * CX, 16 * CY, F, K, NEAR)
T_CLR = clear(BG)
T_INIT = st(0, B1, W, Hh) + VIEW + clear(BLK)
T_SW0 = swap(0, B0)
# la scène de contrôle : l'image IT, puis quatre sommets de plus et trois LINE_V dont deux lignes rejetées exprès et une ligne tracée
EXTRA = (gm.set_matrix_mots([16384, 0, 0, 0, 16384, 0, 0, 0, 16384], [0, 0, 0])
         + gm.vertex_mots(100, -120, 100, 400, 0xFFFF) + gm.vertex_mots(101, 150, 100, 400, 0xFFE0)
         + gm.vertex_mots(102, 0, -100, -50, 0xF800)            # derrière la caméra
         + gm.vertex_mots(103, 30000, 0, 100, 0x07E0)           # hors format S12.4 (xs = 320 + 30000 × 4 · 16 > 32 767)
         + gm.line_v_mots(100, 101, 102)                        # 100 → 101 tracée, 101 → 102 rejetée
         + gm.line_v_mots(102, 100, 100)                        # rejetée
         + gm.line_v_mots(100, 103, 103))                       # rejetée
RJT = 3
T_TEST = st(0, B0, W, Hh) + clear(BG) + objets(IT) + EXTRA
IDX_TRACE = 0


def flux(nfr):
    """TOUS les mots que le programme écrit dans GFX_CMD, dans l'ordre (le test les compare à GfxCard.cmd_log)."""
    w = T_INIT + T_TEST + T_SW0
    bk = B1
    for f in range(nfr):
        w += image(f % NA, bk)
        bk = B0 if bk == B1 else B1
    return w


def image(i, bk):
    """Une image de la démo : cible couleur, CLEAR couleur, grille, cube, SWAP p[0] = 1 (254 mots)."""
    return st(0, bk, W, Hh) + T_CLR + objets(i) + swap(1, bk)


# ----------------------------------------------------------------------------------------------------------------------
#  La référence INDÉPENDANTE : projection en fractions exactes, tracé de Bresenham classique (rien de gfx_model.Moteur)
# ----------------------------------------------------------------------------------------------------------------------
def trait(x0, y0, x1, y1):
    """Pixels de (x0, y0) à (x1, y1) : Bresenham classique (erreur dx + dy ; on avance sur x puis sur y quand l'erreur double le permet)."""
    pts = []
    dx, dy = abs(x1 - x0), -abs(y1 - y0)
    sx, sy = (1 if x0 < x1 else -1), (1 if y0 < y1 else -1)
    err = dx + dy
    x, y = x0, y0
    while True:
        pts.append((x, y))
        if (x, y) == (x1, y1):
            return pts
        e2 = 2 * err
        if e2 >= dy:
            err += dy
            x += sx
        if e2 <= dx:
            err += dx
            y += sy


def projeter(m, t, v):
    """(xs, ys) en 1/16 de pixel, ou None (derrière la caméra, hors format S12.4) : arrondis « au plus proche, demi vers le haut » écrits avec floor(x + 1/2)."""
    def comp(r, tt):
        s = math.floor(Fraction(m[r] * v[0] + m[r + 1] * v[1] + m[r + 2] * v[2], 16384) + Fraction(1, 2)) + tt
        return max(-32768, min(32767, s))
    xe, ye, ze = comp(0, t[0]), comp(3, t[1]), comp(6, t[2])
    if ze <= NEAR:
        return None

    def q(n):
        a = math.floor(Fraction(abs(n) * 16, ze) + Fraction(1, 2))
        return a if n > 0 else (-a if n < 0 else 0)
    xs, ys = 16 * CX + q(xe * F), 16 * CY - q(ye * F)
    if not (-32768 <= xs <= 32767 and -32768 <= ys <= 32767):
        return None
    return xs, ys


def dessiner(img, m, t, sommets, lv, n0, cache):
    """Un objet dans l'image `img` (tableau h × w) : projette ses sommets (cache : numéro → (xs, ys, couleur) ou None), puis trace ses LINE_V.
    Rend (lignes tracées, lignes rejetées)."""
    for k, (v, c) in enumerate(sommets):
        p = projeter(m, t, v)
        cache[n0 + k] = None if p is None else (p[0], p[1], c)
    return lignes(img, lv, cache)


def lignes(img, lv, cache):
    nt = nr = 0
    for (a, b, c) in lv:
        for (p, q) in (((a, b),) if b == c else ((a, b), (b, c))):
            ea, eb = cache.get(p), cache.get(q)
            if ea is None or eb is None:
                nr += 1
                continue
            nt += 1
            for (x, y) in trait(ea[0] // 16, ea[1] // 16, eb[0] // 16, eb[1] // 16):      # ⌊xs / 16⌋ : le pixel qui contient le sommet
                if 0 <= x < W and 0 <= y < Hh:
                    img[y, x] = ea[2]
    return nt, nr


def image_ref(i, controle=False):
    """L'image i de la démo (tableau 360 × 640 de RGB565), ou la scène de contrôle (image IT + les trois LINE_V de EXTRA) ; rend (image, tracées, rejetées)."""
    img = np.full((Hh, W), BG, dtype=np.uint16)
    cache = {}
    nt1, nr1 = dessiner(img, *mat_grille(i % NA), SOMMETS_GRILLE, LV_GRILLE, V_GRILLE, cache)
    nt2, nr2 = dessiner(img, *mat_cube(i % NA), SOMMETS_CUBE, LV_CUBE, V_CUBE, cache)
    if controle:
        ident = [16384, 0, 0, 0, 16384, 0, 0, 0, 16384]
        for k, v, c in ((100, (-120, 100, 400), 0xFFFF), (101, (150, 100, 400), 0xFFE0), (102, (0, -100, -50), 0xF800), (103, (30000, 0, 100), 0x07E0)):
            p = projeter(ident, (0, 0, 0), v)
            cache[k] = None if p is None else (p[0], p[1], c)
        nt3, nr3 = lignes(img, [(100, 101, 102), (102, 100, 100), (100, 103, 103)], cache)
        nt1, nr1, nt2, nr2 = nt1 + nt3, nr1 + nr3, nt2, nr2
    return img, nt1 + nt2, nr1 + nr2


_IMG_T, _NT, _NR = image_ref(IT, controle=True)
assert _NR == RJT, _NR                              # la grille et le cube de l'image IT : aucune ligne rejetée
_RJ_DEMO = [image_ref(i)[2] for i in range(NA)]
assert not any(_RJ_DEMO), 'la démo doit rester tout entière devant la caméra et dans le format S12.4'
_NL = {image_ref(i)[1] for i in range(NA)}
assert _NL == {NLIGNES_IMAGE}, _NL                  # 52 lignes par image, toujours


def points_de_controle():
    """NCHK pixels de la scène de contrôle : sur les traits de couleurs différentes, sur le fond, aux coins de l'image."""
    img = _IMG_T
    rng = random.Random(11)
    pts = [(0, 0), (W - 1, 0), (0, Hh - 1), (W - 1, Hh - 1)]
    trait_px = np.argwhere(img != BG)
    fond = np.argwhere(img == BG)
    vus = set(pts)
    for lst, n in ((trait_px, 36), (fond, 8)):
        k = 0
        while k < n:
            y, x = lst[rng.randrange(len(lst))]
            if (int(x), int(y)) not in vus:
                vus.add((int(x), int(y)))
                pts.append((int(x), int(y)))
                k += 1
    assert len(pts) == NCHK
    return [(x, y, int(img[y, x])) for (x, y) in pts]


CHK = points_de_controle()
NCOL = len({v for (_, _, v) in CHK})


# ----------------------------------------------------------------------------------------------------------------------
#  Mise en forme du gabarit
# ----------------------------------------------------------------------------------------------------------------------
NAMES = {1: 'SET_TARGET', 2: 'CLEAR', 7: 'SWAP', 0x12: 'SET_VIEW', 0x11: 'SET_MATRIX', 0x13: 'VERTEX', 0x17: 'LINE_V'}
LONG = gm.LONGUEURS_LV


def cmdlines(words):
    out = []
    i = 0
    while i < len(words):
        code = words[i] >> 8
        n = LONG.get(code, 1)
        seg = words[i:i + n]
        txt = ', '.join(('0x%04X' % seg[0],) + tuple(str(v) if v < 10 else '0x%04X' % v for v in seg[1:]))
        com = NAMES.get(code, 'code 0x%02X' % code)
        if code == 0x13:
            com += ' %d' % (seg[0] & 255)
        elif code == 0x17:
            com += ' %d %d %d' % (seg[0] & 255, seg[1] >> 8, seg[1] & 255)
        out.append('        .word %-52s ; %s' % (txt, com))
        i += n
    return out


def tableau(nom, lignes_, com):
    return ['; ' + com, nom + ':'] + lignes_ + [nom + 'E:']


def equ_block():
    return '\n'.join([
        '.equ NA,      %d              ; images par cycle' % NA,
        '.equ IT,      %d               ; image de la scene de controle' % IT,
        '.equ NCHK,    %d               ; pixels de controle relus' % NCHK,
        '.equ RJT,     %d                ; GFX_REJ attendu apres la scene de controle (trois lignes rejetees expres)' % RJT])


def data_block():
    L = []
    L += tableau('T_INIT', cmdlines(T_INIT), 'init : SET_TARGET couleur (tampon 1), SET_VIEW, CLEAR couleur (noir)')
    L += tableau('T_CLR', cmdlines(T_CLR), 'CLEAR couleur de chaque image (fond de la demo)')
    L += tableau('T_SW0', cmdlines(T_SW0), 'SWAP p[0] = 0 : montre le tampon 0 (scene de controle)')
    L += tableau('T_TEST', cmdlines(T_TEST), 'scene de controle : image IT de la demo + 3 LINE_V (2 rejetees expres) dans le tampon 0')
    L.append('; sommets et LINE_V constants de la grille (25 VERTEX, 20 LINE_V) et du cube (8 VERTEX, 6 LINE_V)')
    vg = sum((gm.vertex_mots(V_GRILLE + k, *v, c) for k, (v, c) in enumerate(SOMMETS_GRILLE)), [])
    lg = sum((gm.line_v_mots(*t) for t in LV_GRILLE), [])
    vc = sum((gm.vertex_mots(V_CUBE + k, *v, c) for k, (v, c) in enumerate(SOMMETS_CUBE)), [])
    lc = sum((gm.line_v_mots(*t) for t in LV_CUBE), [])
    L += ['T_VG:'] + cmdlines(vg) + ['T_VGE:']
    L += ['T_LG:'] + cmdlines(lg) + ['T_LGE:']
    L += ['T_VC:'] + cmdlines(vc) + ['T_VCE:']
    L += ['T_LC:'] + cmdlines(lc) + ['T_LCE:']
    for nom, f, com in (('T_MG', mat_grille, 'SET_MATRIX de la grille, une ligne de 13 mots par image'), ('T_MC', mat_cube, 'SET_MATRIX du cube, une ligne de 13 mots par image')):
        L.append('; ' + com)
        L.append(nom + ':')
        for i in range(NA):
            m, t = f(i)
            w = gm.set_matrix_mots(m, t)
            L.append('        .word ' + ', '.join('0x%04X' % v for v in w) + '   ; image %d' % i)
    L.append('; pixels de controle : x, y, couleur attendue (rendu independant de outils/mk_gfx_fil.py)')
    L.append('CHK:')
    for (x, y, v) in CHK:
        L.append('        .word %d, %d, 0x%04X' % (x, y, v))
    return '\n'.join(L)


def fabrique():
    tpl = open(os.path.join(HERE, 'gfx_fil.tpl'), encoding='utf-8').read()
    return tpl.replace(';@@EQU@@', equ_block()).replace(';@@DATA@@', data_block())


if __name__ == '__main__':
    cible = os.path.join(ROOT, 'exemples', 'gfx_fil.asm')
    texte = fabrique()
    if '--check' in sys.argv:
        ok = os.path.exists(cible) and open(cible, encoding='utf-8').read() == texte
        print(('OK : ' if ok else 'PAS A JOUR : ') + cible)
        sys.exit(0 if ok else 1)
    open(cible, 'w', encoding='utf-8').write(texte)
    print('écrit', cible, len(texte.splitlines()), 'lignes ;', NCOL, 'couleurs de contrôle')
