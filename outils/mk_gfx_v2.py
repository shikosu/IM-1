#!/usr/bin/env python3
"""mk_gfx_v2.py : fabrique exemples/gfx_v2.asm, la démo de la VERSION 2 du moteur graphique (rapport 18).

    python3 outils/mk_gfx_v2.py            # écrit exemples/gfx_v2.asm
    python3 outils/mk_gfx_v2.py --check    # vérifie qu'il est à jour (« OK … » / « PAS A JOUR … »)

Ce que montre la démo (640 × 360, 60 images par seconde) :
  - un sol carrelé (texture 64 × 64, bloc 0) avec la correction de PERSPECTIVE et le FILTRAGE par tramage ;
  - un cube texturé (texture 32 × 32, bloc 8 : les deux textures restent chargées, SET_TEX choisit) ; VERTEX_TEX et TRI3_TEX ;
  - un panneau translucide (mélange à 25 %) et un halo additif ;
  - du TEXTE dessiné par la carte (SET_TEXT, GLYPH : un mot par caractère), avec le numéro de l'image ;
  - tout ce qui ne change pas d'une image à l'autre est dans 3 LISTES en SDRAM, exécutées par CALL : le CPU n'envoie que NMOTS mots par image.
Ne pas modifier exemples/gfx_v2.asm à la main.
"""
import math
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gfx_model as gm

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CIBLE = os.path.join(ROOT, 'exemples', 'gfx_v2.asm')
NA = 90                                   # images par tour (4° par image)
NFR = 360                                 # images de la démo
W, Hh = 640, 360
BUF = (0x000000, 0x040000)
ZP = 0x080200
LISTES = 0x100000                         # les 3 listes, à la suite
TEX1, TEX2 = 0x110000, 0x111000
CIEL = 0x2A74
NEAR, K, F = 330, 320, 400


def H(c, p=0):
    return (c << 8) | p


def tex1(x, y):
    """dalles 32 × 32 en damier, avec un joint sombre"""
    if x & 31 == 0 or y & 31 == 0:
        return 0x3186
    return 0xC618 if (x ^ y) & 32 else 0x7BCF


def tex2(x, y):
    """anneaux carrés colorés"""
    d = max(abs(2 * x - 31), abs(2 * y - 31)) >> 2                    # 0 à 7
    return (0xFFE0, 0xFD20, 0xF800, 0xF81F, 0x001F, 0x07FF, 0x07E0, 0xFFFF)[d]


T1 = [tex1(x, y) for y in range(64) for x in range(64)]
T2 = [tex2(x, y) for y in range(32) for x in range(32)]

IDENT = [16384, 0, 0, 0, 16384, 0, 0, 0, 16384]


def liste_sol():
    """matrice identité, texture 0, état : Z, perspective, filtrage, tramage ; 2 × 2 dalles de sol"""
    w = [H(9), 0x0253] + gm.set_tex_mots(0, 64, 64) + gm.set_matrix_mots(IDENT, (0, 0, 0))
    zs, xs = (340, 700, 1900), (-1000, 0, 1000)
    n = 32
    for j, z in enumerate(zs):
        for i, x in enumerate(xs):
            w += gm.vertex_tex_mots(n, x, -190, z, 0xFFFF if j < 2 else 0x9CF3, 12000 * i, (0, 6000, 26000)[j])
            n += 1
    for j in range(2):
        for i in range(2):
            a = 32 + 3 * j + i                                       # a, a+1 : devant ; a+3, a+4 : derrière
            w += gm.tri3_tex_mots(a, a + 3, a + 4) + gm.tri3_tex_mots(a, a + 4, a + 1)
    return w


def liste_cube(t=130):
    """texture du bloc 8, état : Z, Gouraud (les couleurs des sommets font l'éclairage), faces arrière, perspective, filtrage, tramage"""
    w = [H(9), 0x025F] + gm.set_tex_mots(8, 32, 32)
    uv = ((0, 0), (8160, 0), (8160, 8160), (0, 8160))
    for f in range(6):
        a, sg = f // 2, 1 if f & 1 else -1
        u, v = [i for i in range(3) if i != a]
        coins = []
        for (cu, cv) in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
            p = [0, 0, 0]
            p[a], p[u], p[v] = sg * t, cu * t, cv * t
            coins.append(p)
        lum = (0xFFFF, 0xBDF7, 0xDEFB, 0xFFFF, 0xCE79, 0xEF7D)[f]
        for k in range(4):
            w += gm.vertex_tex_mots(4 * f + k, *coins[k], lum if k != 2 else 0x8410, *uv[k])
        # sens : la normale (b − a) × (c − a) doit sortir du cube (faces avant : D > 0 à l'écran, comme gfx_model._cube_init)
        P = coins
        d1, d2 = [P[1][i] - P[0][i] for i in range(3)], [P[2][i] - P[0][i] for i in range(3)]
        nn = (d1[1] * d2[2] - d1[2] * d2[1], d1[2] * d2[0] - d1[0] * d2[2], d1[0] * d2[1] - d1[1] * d2[0])
        o = (0, 1, 2, 3) if nn[a] * sg > 0 else (0, 3, 2, 1)
        w += gm.tri3_tex_mots(4 * f + o[0], 4 * f + o[1], 4 * f + o[2]) + gm.tri3_tex_mots(4 * f + o[0], 4 * f + o[2], 4 * f + o[3])
    return w


def rect2(x0, y0, x1, y1, c, z=1):
    a, b, d, e = [(16 * x, 16 * y, z, c) for (x, y) in ((x0, y0), (x1, y0), (x0, y1), (x1, y1))]
    return gm.tri_2d_mots(a, b, d) + gm.tri_2d_mots(b, e, d)


def liste_texte():
    """halo additif (Gouraud, noir au bord), panneau (75 % de la couleur du panneau), textes ; finit par SET_TEXT à la place du numéro d'image"""
    w = [H(9), 0x01B4]
    cx, cy, r = 16 * 520, 16 * 80, 16 * 66
    pts = [(int(cx + r * math.cos(math.pi * k / 4)), int(cy + r * math.sin(math.pi * k / 4))) for k in range(9)]
    for k in range(8):
        w += gm.tri_2d_mots((cx, cy, 1, 0xFF92), (*pts[k], 1, 0), (*pts[k + 1], 1, 0))
    w += [H(9), 0x0120] + rect2(16, 16, 296, 84, 0x000B)
    w += gm.texte_mots(24, 22, 'IM-1  CARTE GRAPHIQUE VERSION 2', 0xFFE0, 0, True)
    w += gm.texte_mots(24, 42, 'perspective, listes, texte', 0xFFFF, 0, True)
    w += gm.texte_mots(24, 62, 'image', 0x07FF, 0, True) + gm.texte_mots(72, 62, '', 0x07FF, 0, True)
    return w


LA, LB, LC = liste_sol(), liste_cube(), liste_texte()
AA, AB, AC = LISTES, LISTES + len(LA), LISTES + len(LA) + len(LB)
INIT = ([H(1, 0), 0, 0, W, Hh, H(1, 1), ZP >> 16, ZP & 0xFFFF, 0, 0] + gm.vue_ecran(W, Hh, F, K, NEAR)
        + gm.set_tex_mots(0, 64, 64) + gm.load_tex_mots(64, 64, TEX1) + gm.set_tex_mots(8, 32, 32) + gm.load_tex_mots(32, 32, TEX2))


def matrice(i):
    a = 4.0 * i
    return gm.set_matrix_mots(gm.matrice_rotation(a, 2 * a, 0), (0, 20 + round(40 * math.sin(math.radians(a))), 760))


def image(i, base):
    """les mots envoyés par le CPU pour l'image n° i"""
    return ([H(1, 0), base >> 16, base & 0xFFFF, W, Hh, H(2, 3), CIEL, 0] + gm.call_mots(AA, len(LA)) + matrice(i % NA) + gm.call_mots(AB, len(LB))
            + gm.call_mots(AC, len(LC)) + [H(0x0B, ord(c)) for c in f'{i:04d}'] + [H(7, 1), base >> 16, base & 0xFFFF])


NMOTS = len(image(0, 0))


def charger(mem):
    for a, t in ((TEX1, T1), (TEX2, T2), (AA, LA), (AB, LB), (AC, LC)):
        mem[a:a + len(t)] = t


def calcul(nfr):
    """le modèle : (mémoire, moteur) après nfr images"""
    import numpy as np
    mem = np.zeros(1 << 22, dtype=np.uint16)
    charger(mem)
    m = gm.Moteur(mem, tri_2d=True, geo=True, tex=True, transp=True, v2=True)
    m.execute(INIT)
    for i in range(nfr):
        m.execute(image(i, BUF[(i + 1) & 1]))
    return mem, m


def points(mem, base, n=64):
    """n points de contrôle (page, adresse dans la fenêtre, valeur) du tampon `base`"""
    r, x = [], 12345
    for _ in range(n):
        x = (x * 25173 + 13849) & 0xFFFF
        a = base + (x * 7) % (W * Hh)
        r.append((a >> 12, 0xE000 + (a & 0xFFF), int(mem[a])))
    return r


def mots(nom, v):
    L = [f'{nom}:']
    for i in range(0, len(v), 10):
        L.append('        .word ' + ', '.join(f'0x{x & 0xFFFF:04X}' for x in v[i:i + 10]))
    return '\n'.join(L)


GABARIT = open(os.path.join(ROOT, 'outils', 'gfx_v2.tpl'), encoding='utf-8').read()


def source(nfr=NFR):
    # le contrôle : la dernière image, dans le tampon (nfr & 1) ; les rejets ne dépendent que de l'angle
    mem, m = calcul(nfr)
    pts = points(mem, BUF[nfr & 1])
    equ = '\n'.join(f'.equ {n},{" " * (8 - len(n))}{v:<8d}; {c}' for n, v, c in (
        ('NFR', nfr, 'images de la demo'), ('NA', NA, 'images par tour'), ('NCHK', len(pts), 'points de controle de la derniere image'),
        ('REJV', m.compteurs['rej'] & 0xFFFF, 'GFX_REJ attendu a la fin (faces arriere), modulo 65 536'),
        ('PLIST', LISTES >> 12, 'page GWIN_BANK des listes'), ('PTEX1', TEX1 >> 12, 'page de la texture 64 x 64'), ('PTEX2', TEX2 >> 12, 'page de la texture 32 x 32'),
        ('NLIST', len(LA) + len(LB) + len(LC), 'mots des 3 listes')))
    data = '\n'.join([mots('T_INIT', INIT), 'T_INITE:', mots('T_LIST', LA + LB + LC),
                      mots('T_DEB', [W, Hh, H(2, 3), CIEL, 0] + gm.call_mots(AA, len(LA))), 'T_DEBE:',
                      mots('T_FIN', gm.call_mots(AB, len(LB)) + gm.call_mots(AC, len(LC))), 'T_FINE:',
                      mots('T_ANN', [tex2(x, 16) for x in range(16, 32, 2)]),
                      mots('T_MAT', sum((matrice(i) for i in range(NA)), [])),
                      mots('T_CHK', [v for p in pts for v in p])])
    s = GABARIT.replace(';@@EQU@@', equ).replace(';@@DATA@@', data).replace('@@NMOTS@@', str(NMOTS))
    assert '@@' not in s
    return s


if __name__ == '__main__':
    s = source()
    if '--check' in sys.argv:
        ok = os.path.exists(CIBLE) and open(CIBLE, encoding='utf-8').read() == s
        print('OK : exemples/gfx_v2.asm est à jour' if ok else 'PAS A JOUR : relancer python3 outils/mk_gfx_v2.py')
        sys.exit(0 if ok else 1)
    open(CIBLE, 'w', encoding='utf-8').write(s)
    print(f'exemples/gfx_v2.asm : {len(LA)} + {len(LB)} + {len(LC)} mots de listes, {NMOTS} mots par image envoyés par le CPU')
