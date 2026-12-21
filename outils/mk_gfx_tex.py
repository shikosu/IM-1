#!/usr/bin/env python3
"""mk_gfx_tex.py : fabrique exemples/gfx_tex.asm (démo de la carte graphique, rapport 16 étape 9 : textures et tramage).

    python3 outils/mk_gfx_tex.py            # écrit exemples/gfx_tex.asm à partir de outils/gfx_tex.tpl
    python3 outils/mk_gfx_tex.py --check    # vérifie que exemples/gfx_tex.asm est à jour (« OK … » / « PAS A JOUR … »)

Le programme est écrit à la main dans le gabarit outils/gfx_tex.tpl ; ce script remplace les lignes « ;@@EQU@@ » et « ;@@DATA@@ »
par des constantes et des tables calculées HORS LIGNE par le modèle de référence outils/gfx_model.py : la géométrie n'accepte pas
TRI_TEX (rapport 16 §15.2 : seul le rastériseur partage les attributs u, v), donc le CPU de la carte (celui d'IM-1) n'a plus
de matrice à envoyer : ce script projette un cube de 130 unités de demi-arête, au centre (0, 0, 1000), sur 48 images (7,5° de
rotation de base par image : 15°, 22,5° et 7,5° autour de x, y, z), garde les triangles dont la face regarde la caméra (D > 0 sur les
sommets S12.4), et en fait des TRI_TEX de 19 mots (x, y, z, couleur, u, v par sommet). Le programme n'a qu'à recopier une ligne de
la table par image, entre un CLEAR et un SWAP.

Ce que le programme dessine (surface de 640 × 360, SET_STATE = 0x17 : test Z, écriture Z, Gouraud, TRAMAGE) :
  une texture 32 × 32 (damier de cases 4 × 4 blanc / gris clair, avec trois marqueurs rouge, bleu et vert aux coins), dessinée DANS la SDRAM par
  des FILL_RECT (pas de table de 1 024 mots dans le programme), puis chargée par LOAD_TEX 32 × 32 ;
  un cube qui tourne dont chaque face (2 TRI_TEX) porte cette texture, modulée par la couleur de la face (Gouraud : de plus en plus
  sombre d'un coin à l'autre) ; le tramage de Bayer 4 × 4 adoucit les bandes du dégradé ;
  (9e, §15.3) un petit carré jaune TRANSPARENT à 50 % (SET_STATE = 0x21 : test Z + SET_STATE[5], 2 TRI_2D plats de z = 65 535) posé par-dessus
  le cube à chaque image : à travers lui on voit le cube moyenné avec le jaune ; SET_STATE revient à 0x17 ensuite.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
import gfx_model as gm

# ----------------------------------------------------------------------------------------------------------------------
#  Paramètres de la démo (le gabarit et le test les connaissent par ces noms)
# ----------------------------------------------------------------------------------------------------------------------
NA = 48                         # images par cycle (angle de base = PAS × numéro d'image)
PAS = 360.0 / NA                # degrés par image
IT = 7                          # image de la scène de test (contrôle des pixels)
W, Hh = 640, 360
B0, B1 = 0x000000, 0x040000     # tampons couleur
ZP = 0x080200                   # plan Z (§7.2 : décalé d'une banque par rapport aux plans couleur)
TEXB = 0x0C0000                 # la texture 32 × 32 est dessinée ici (32 mots par ligne), puis copiée par LOAD_TEX
BG, BLK = 0x0010, 0x0000        # fond de la démo, noir
TAILLE = 130                    # demi-arête du cube
CENTRE = (0, 0, 1000)
AXES = (2.0, 3.0, 1.0)          # le cube tourne de AXES × angle autour de x, y, z
VUE = dict(f=600, K=400, near=1)
CX, CY = 16 * (W // 2), 16 * (Hh // 2)
TU = TV = 32                    # taille de la texture (texels)
UMAX = TU * 256                 # u, v : 1/256 de texel : la texture entière (32 texels) = 8 192
ETAT = 0x0017                   # test Z, écriture Z, Gouraud, tramage (pas d'élimination des faces arrière : on n'envoie que les faces avant)
NCHK = 96
CARRE = (300, 170, 364, 234)    # 9e : carré transparent (pixels : x0, y0, x1, y1), couleur CARRE_COUL, par-dessus le cube (z = 65 535 : devant tout)
CARRE_COUL = 0xFFE0             # jaune
ETAT_T = 0x0021                 # test Z + transparence 50 % (SET_STATE[5]) ; pas d'écriture de Z, pas de Gouraud : couleur plate
FACE_COUL = ((255, 70, 70), (70, 255, 70), (80, 80, 255), (255, 255, 60), (255, 70, 255), (70, 255, 255))   # 6 faces (a, sg) = (0,-1), (0,+1), (1,-1) …
LUMI = (1.00, 0.80, 0.60, 0.80)                 # luminosité des 4 coins d'une face (Gouraud)


def H(code, p=0):
    return (code << 8) | p


def st(sel, base, w, h):
    return [H(1, sel), (base >> 16) & 0x3F, base & 0xFFFF, w, h]


def clear(c, z=0, p=3):
    return [H(2, p), c, z]


def swap(p, base):
    return [H(7, p), (base >> 16) & 0x3F, base & 0xFFFF]


def sstate(e):
    return [H(9), e]


def rect(x, y, w, h, c):
    return [H(3), x & 0xFFFF, y & 0xFFFF, w & 0xFFFF, h & 0xFFFF, c]


def rgb565(r, g, b):
    return ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)


# ---- la texture : dessinée dans la SDRAM par des FILL_RECT (surface TEXB, 32 × 32) ----
def texture_cmds():
    w = st(0, TEXB, TU, TV) + clear(0xFFFF, 0, 1)
    for cy in range(8):
        for cx in range(8):
            if (cx + cy) & 1:
                w += rect(4 * cx, 4 * cy, 4, 4, 0xAD55)
    w += rect(0, 0, 4, 4, 0xF800) + rect(28, 0, 4, 4, 0x001F) + rect(0, 28, 4, 4, 0x07E0)      # marqueurs : rouge (haut gauche), bleu (haut droit), vert (bas gauche)
    return w


def texture_attendue():
    t = [[0xFFFF if not ((x // 4 + y // 4) & 1) else 0xAD55 for x in range(TU)] for y in range(TV)]
    for (x0, y0, c) in ((0, 0, 0xF800), (28, 0, 0x001F), (0, 28, 0x07E0)):
        for y in range(y0, y0 + 4):
            for x in range(x0, x0 + 4):
                t[y][x] = c
    return t


def carre_cmds():
    """Le carré transparent : SET_STATE 0x21, 2 TRI_2D plats (z = 65 535), SET_STATE 0x17 ; les mots sont ajoutés à la fin de chaque image."""
    x0, y0, x1, y1 = (16 * v for v in CARRE)
    c = CARRE_COUL
    return (sstate(ETAT_T) + gm.tri_2d_mots((x0, y0, 65535, c), (x1, y0, 65535, c), (x0, y1, 65535, c))
            + gm.tri_2d_mots((x1, y0, 65535, c), (x1, y1, 65535, c), (x0, y1, 65535, c)) + sstate(ETAT))


T_CARRE = carre_cmds()
T_INIT = st(0, B1, W, Hh) + st(1, ZP, W, Hh) + sstate(ETAT) + clear(BLK)
T_TEX = texture_cmds() + gm.load_tex_mots(TU, TV, TEXB)
T_CLR = clear(BG)
T_SW0 = swap(0, B0)


# ---- les images : projection hors ligne par le modèle ----
def tri_faces():
    """Les 12 triangles du cube avec, pour chacun, la face (0 à 5) et les (u, v) de chaque sommet ; sens de rotation de gfx_model.CUBE_TRIS (D > 0 face à la caméra)."""
    out = []
    for f, (a, sg) in enumerate([(a, sg) for a in range(3) for sg in (-1, 1)]):
        for t in (gm.CUBE_TRIS[2 * f], gm.CUBE_TRIS[2 * f + 1]):
            u_ax, v_ax = [i for i in range(3) if i != a]
            vs = []
            for k in t:
                p = gm.cube_sommet(k, 1)
                vs.append((k, UMAX if p[u_ax] > 0 else 0, UMAX if p[v_ax] > 0 else 0))
            out.append((f, vs))
    return out


TRIS = tri_faces()


def coin(f, k):
    """Indice de coin (0 à 3) du sommet k dans la face f (pour la luminosité) : le rang du sommet parmi les 4 de la face, dans l'ordre de CUBE_TRIS."""
    a, sg = [(a, sg) for a in range(3) for sg in (-1, 1)][f]
    liste = []
    for t in (gm.CUBE_TRIS[2 * f], gm.CUBE_TRIS[2 * f + 1]):
        for kk in t:
            if kk not in liste:
                liste.append(kk)
    return liste.index(k)


def couleur(f, k):
    r, g, b = FACE_COUL[f]
    s = LUMI[coin(f, k)]
    return rgb565(int(r * s), int(g * s), int(b * s))


def image_tris(i):
    """Les TRI_TEX (mots) de l'image i : seulement les faces qui regardent la caméra (D > 0)."""
    m = gm.matrice_rotation(AXES[0] * PAS * i, AXES[1] * PAS * i, AXES[2] * PAS * i, 1.0)
    t = list(CENTRE)
    proj = []
    for k in range(8):
        x, y, z = gm.cube_sommet(k, TAILLE)
        xe, ye, ze = gm.geo_transformer(m, t, x, y, z)
        xs, ys, zs, flag = gm.geo_projeter(xe, ye, ze, CX, CY, VUE['f'], VUE['K'], VUE['near'])
        assert flag == gm.FLAG_OK
        proj.append((xs, ys, zs))
    mots, n = [], 0
    for f, vs in TRIS:
        P = [(proj[k][0], proj[k][1], proj[k][2], couleur(f, k), u, v) for (k, u, v) in vs]
        D = (P[1][0] - P[0][0]) * (P[2][1] - P[0][1]) - (P[2][0] - P[0][0]) * (P[1][1] - P[0][1])
        if D > 0:
            mots += gm.tri_tex_mots(*P)
            n += 1
    return mots + T_CARRE, n


FRAMES = [image_tris(i) for i in range(NA)]
T_TRIS, T_FRM = [], []
for mots, n in FRAMES:
    T_FRM += [len(T_TRIS), len(mots), n]
    T_TRIS += mots
assert all(2 <= n <= 6 for _, n in FRAMES)
assert all(len(mots) <= 6 * 19 + len(T_CARRE) for mots, _ in FRAMES)

# ---- la scène de test : l'image IT, puis deux triangles rejetés EXPRÈS (D = 0 ; face arrière avec SET_STATE[3]) ----
V0 = (100 * 16, 100 * 16, 30000, 0xFFFF, 0, 0)
V1_ = (110 * 16, 110 * 16, 30000, 0xFFFF, 4096, 4096)
V2_ = (120 * 16, 120 * 16, 30000, 0xFFFF, 8192, 8192)
EXTRA = (gm.tri_tex_mots(V0, V1_, V2_)                                                    # trois points alignés : D = 0
         + sstate(ETAT | 8) + gm.tri_tex_mots((300 * 16, 100 * 16, 30000, 0xFFFF, 0, 0), (300 * 16, 150 * 16, 30000, 0xFFFF, 0, 4096),
                                              (350 * 16, 100 * 16, 30000, 0xFFFF, 4096, 0))      # face arrière (D < 0) avec l'élimination active
         + sstate(ETAT))
T_TEST = st(0, B0, W, Hh) + T_CLR + FRAMES[IT][0] + EXTRA
IMG_IT = FRAMES[IT][0]


def flux(nfr):
    """TOUS les mots que le programme écrit dans GFX_CMD, dans l'ordre (le test les compare à GfxCard.cmd_log)."""
    w = T_INIT + T_TEX + T_TEST + T_SW0
    bk = 4 << 16
    for f in range(nfr):
        w += st(0, bk, W, Hh) + T_CLR + FRAMES[f % NA][0] + swap(1, bk)
        bk ^= 4 << 16
    return w


# ---- ce que le modèle calcule : pixels, rejets, points de contrôle ----
def rejouer():
    mem = np.zeros(1 << 22, dtype=np.uint16)
    m = gm.Moteur(mem, tri_2d=True, geo=True, tex=True, transp=True)
    m.execute(T_INIT + T_TEX)
    p0 = m.compteurs['pix']
    m.execute(T_TEST)
    return mem, m.compteurs['rej'], p0, m.compteurs['pix'] - p0


MEMT, RJT, P0, PIXT = rejouer()
EXPPIX = PIXT // 256          # le plus petit résultat possible ; EXPPIX + 1 si le reste laissé par les pixels d'avant (GFX_PIX le garde) fait franchir un multiple de 256
assert RJT == 2


def points_de_controle():
    """NCHK pixels de la scène de test (tampon 0 du modèle) : au cœur des faces, sur le fond, sur des contours, aux coins de l'image."""
    import random
    img = MEMT[B0:B0 + W * Hh].reshape(Hh, W)
    rng = random.Random(11)
    pts = [(0, 0), (W - 1, 0), (0, Hh - 1), (W - 1, Hh - 1), (W // 2, Hh // 2)]
    plein = np.argwhere(img != BG)
    fond = np.argwhere(img == BG)
    cont = np.argwhere((img != np.roll(img, 1, axis=1)) & (np.arange(W)[None, :] > 0))
    vus = set(pts)
    for lst, n in ((plein, 56), (fond, 10), (cont, 25)):
        k = 0
        while k < n:
            y, x = lst[rng.randrange(len(lst))]
            if (int(x), int(y)) not in vus:
                vus.add((int(x), int(y)))
                pts.append((int(x), int(y)))
                k += 1
    assert len(pts) == NCHK, len(pts)
    return [(x, y, int(img[y, x])) for (x, y) in pts]


CHK = points_de_controle()
NCOL = len({v for (_, _, v) in CHK})


# ----------------------------------------------------------------------------------------------------------------------
#  Mise en forme du gabarit
# ----------------------------------------------------------------------------------------------------------------------
NAMES = {0: 'NOP', 1: 'SET_TARGET', 2: 'CLEAR', 3: 'FILL_RECT', 7: 'SWAP', 9: 'SET_STATE', 0x10: 'TRI_2D', 0x15: 'LOAD_TEX', 0x16: 'TRI_TEX'}


def cmdlines(words):
    out = []
    i = 0
    while i < len(words):
        code = words[i] >> 8
        n = gm.LONGUEURS_TEX.get(code, 1)
        seg = words[i:i + n]
        txt = ', '.join(('0x%04X' % seg[0],) + tuple(str(v) if v < 10 else '0x%04X' % v for v in seg[1:]))
        out.append('        .word %-52s ; %s' % (txt, NAMES.get(code, 'code inconnu 0x%02X' % code)))
        i += n
    return out


def table(name, words):
    return '\n'.join(['%s:' % name] + cmdlines(words) + ['%sE:' % name])


def raw(name, words, per=8, comment=''):
    lines = ['%s:%s' % (name, ('   ; ' + comment) if comment else '')]
    for i in range(0, len(words), per):
        lines.append('        .word ' + ', '.join('0x%04X' % (v & 0xFFFF) for v in words[i:i + per]))
    lines.append('%sE:' % name)
    return '\n'.join(lines)


def equ_block():
    return '\n'.join([
        '; constantes calculees par outils/mk_gfx_tex.py (valeurs du modele gfx_model.py)',
        '.equ NA,     %d              ; images par cycle de rotation (%.1f degres par image)' % (NA, PAS),
        '.equ IT,     %d               ; image de la scene de test' % IT,
        '.equ NCHK,   %d               ; points de controle de la scene de test' % NCHK,
        '.equ EXPPIX, %d              ; GFX_PIX attendu apres la scene de test (pixels ecrits / 256)' % EXPPIX,
        '.equ RJT,    %d               ; GFX_REJ attendu apres la scene de test (2 TRI_TEX rejetes expres)' % RJT,
    ])


def data_block():
    o = []
    o.append('; ---- commandes (mots de GFX_CMD) : chaque ligne = une commande complete (rapport 16 §10.2, §15.2) ----')
    o.append(table('T_INIT', T_INIT))
    o.append('; ---- la texture 32 x 32 : dessinee dans la SDRAM (A16 0x0C0000, 32 mots par ligne) par des FILL_RECT, puis LOAD_TEX 32 x 32 ----')
    o.append(table('T_TEX', T_TEX))
    o.append(table('T_TEST', T_TEST))
    o.append(table('T_SW0', T_SW0))
    o.append(table('T_CLR', T_CLR))
    o.append('; ---- les images du cycle : par image 3 mots (decalage dans T_TRIS, nombre de mots, nombre de triangles), puis les TRI_TEX des faces avant ----')
    o.append(raw('T_FRM', T_FRM, 3, '%d images x 3 mots' % NA))
    o.append('T_TRIS:   ; %d mots : par image les TRI_TEX des faces avant (19 mots chacun : x, y, z, couleur, u, v par sommet) puis le carre transparent (SET_STATE 0x21, 2 TRI_2D, SET_STATE 0x17)' % len(T_TRIS))
    pos = 0
    for i, (mots, n) in enumerate(FRAMES):
        o.append('; image %d : %d triangles' % (i, n))
        o.append('\n'.join(cmdlines(mots)))
    o.append('T_TRISE:')
    o.append('; ---- points de controle de la scene de test : x, y, couleur attendue (valeurs de gfx_model.py) ----')
    o.append(raw('CHK', [v for (x, y, e) in CHK for v in (x, y, e)], 6))
    return '\n'.join(o)


def main():
    ici = os.path.dirname(os.path.abspath(__file__))
    tpl = open(os.path.join(ici, 'gfx_tex.tpl'), encoding='utf-8').read()
    texte = tpl.replace(';@@EQU@@', equ_block()).replace(';@@DATA@@', data_block())
    cible = os.path.join(os.path.dirname(ici), 'exemples', 'gfx_tex.asm')
    if '--check' in sys.argv[1:]:
        ok = os.path.exists(cible) and open(cible, encoding='utf-8').read() == texte
        print('OK : exemples/gfx_tex.asm a jour' if ok else 'PAS A JOUR : exemples/gfx_tex.asm (relancer python3 outils/mk_gfx_tex.py)')
        sys.exit(0 if ok else 1)
    open(cible, 'w', encoding='utf-8').write(texte)
    print('exemples/gfx_tex.asm écrit : %d points de contrôle (%d couleurs), GFX_REJ attendu de la scène %d, EXPPIX %d, %d mots de TRI_TEX'
          % (len(CHK), NCOL, RJT, EXPPIX, len(T_TRIS)))


if __name__ == '__main__':
    main()
