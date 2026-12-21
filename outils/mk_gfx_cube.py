#!/usr/bin/env python3
"""mk_gfx_cube.py : fabrique exemples/gfx_cube.asm (démo 3D de la carte graphique, rapport 16 étape 7).

    python3 outils/mk_gfx_cube.py            # écrit exemples/gfx_cube.asm à partir de outils/gfx_cube.tpl
    python3 outils/mk_gfx_cube.py --check    # vérifie que exemples/gfx_cube.asm est à jour (« OK … » / « PAS A JOUR … »)

Le programme est écrit à la main dans le gabarit outils/gfx_cube.tpl ; ce script remplace les lignes « ;@@EQU@@ » et « ;@@DATA@@ »
par des constantes et des tables calculées par le modèle de référence outils/gfx_model.py (matrices de rotation en Q2.14, sommets,
triangles, nombre de faces arrière rejetées par image, points de contrôle de la scène de test). Ne pas modifier exemples/gfx_cube.asm à
la main : modifier le gabarit ou ce script, puis relancer. Il faut numpy.

Ce que le programme dessine (surface de 640 × 360, SET_VIEW f = 400, K = 256, NEAR = 1, cx = 320, cy = 180) :
  objet 1 : un cube de 300 unités d'arête (taille 150), au centre (0, 0, 700), qui tourne de 6°, 9° et 3° par image autour de x, y et z ;
  objet 2 : un petit cube (arête 105 : échelle 0,35) qui tourne plus vite (9°, 6°, 3° par image autour de x, y, z) en tournant autour du
            gros cube (cercle de 330 unités dans le plan x-z, 2 tours par cycle, avec une oscillation verticale de 110 unités) : il passe
            devant, derrière et à côté (test Z, faces arrière éliminées) ; il utilise les sommets 8 à 15 du cache (couleurs R ↔ B échangées) ;
  120 images par cycle (3° de rotation de base par image) : les angles se rebouclent exactement (tous les multiplicateurs sont entiers).
"""
import math
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
import gfx_model as gm

# ----------------------------------------------------------------------------------------------------------------------
#  Paramètres de la démo (le gabarit et le test les connaissent par ces noms)
# ----------------------------------------------------------------------------------------------------------------------
NA = 120                        # images par cycle (angle de base = 3° × numéro d'image)
IT = 25                         # image de la scène de test (contrôle des pixels) et des mesures de débit
W, Hh = 640, 360
B0, B1, B2 = 0x000000, 0x040000, 0x0C0000        # tampons couleur (B2 : surface cachée des mesures de débit)
ZP = 0x080200                   # plan Z (§7.2 : décalé d'une banque par rapport aux plans couleur)
BG, BLK = 0x0010, 0x0000        # fond de la démo, noir
VUE = dict(f=400, K=256, near=1)
TAILLE = 150
CTR1 = (0, 0, 700)
ECH2 = 0.35
PAS = 3.0                       # degrés par image
AX1 = (2.0, 3.0, 1.0)           # objet 1 : tourne de AX1 × angle autour de x, y, z
AX2 = (3.0, 2.0, 1.0)           # objet 2
ECH_PETIT = 0.1                 # mesure C : cubes minuscules (≈ 9 pixels) : la géométrie domine
NCHK = 96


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


def rb(c):
    """Échange le rouge et le bleu d'une couleur RGB565 (le 2e objet n'a pas les couleurs du 1er) : R5 ↔ B5, V6 inchangé."""
    r, g, b = (c >> 11) & 31, (c >> 5) & 63, c & 31
    return (b << 11) | (g << 5) | r


def centre2(i):
    phi = math.radians(2 * PAS * i)
    return (round(330 * math.cos(phi)), round(110 * math.sin(2 * phi)), round(700 + 330 * math.sin(phi)))


VIEW = gm.vue_ecran(W, Hh, **VUE)
V1 = gm.cube_vertex_mots(TAILLE, 0)
V2 = []
for k in range(8):
    V2 += gm.vertex_mots(8 + k, *gm.cube_sommet(k, TAILLE), rb(gm.CUBE_COULEURS[k]))
TRI1 = gm.cube_tri_mots(0)
TRI2 = gm.cube_tri_mots(8)
M1 = [gm.cube_matrice(PAS * i, 1.0, CTR1, AX1) for i in range(NA)]
M2 = [gm.cube_matrice(PAS * i, ECH2, centre2(i), AX2) for i in range(NA)]
MT = gm.cube_matrice(30.0, ECH_PETIT, CTR1, AX1)
T_CLR = clear(BG)


def objets(i):
    """Les deux cubes de l'image i : SET_MATRIX, 8 VERTEX, 12 TRI chacun (2 × 77 mots)."""
    return M1[i % NA] + V1 + TRI1 + M2[i % NA] + V2 + TRI2


def image(i, bk):
    """Une image de la démo : cible couleur, CLEAR couleur + Z, les deux cubes, SWAP p[0] = 1 (165 mots)."""
    return st(0, bk, W, Hh) + T_CLR + objets(i) + swap(1, bk)


# ---- les mots d'initialisation et de la scène de test ----
T_INIT = st(0, B1, W, Hh) + st(1, ZP, W, Hh) + sstate(0x000F) + VIEW + clear(BLK)
EXTRA = (gm.set_matrix_mots([16384, 0, 0, 0, 16384, 0, 0, 0, 16384], [0, 0, 0])
         + gm.vertex_mots(16, 0, 0, -50, 0xFFFF) + gm.vertex_mots(17, 0, 0, 100, 0xF800) + gm.vertex_mots(18, 100, 0, 100, 0x07E0)
         + gm.vertex_mots(19, 2000, 0, 2, 0x001F) + gm.vertex_mots(20, 0, 0, 1, 0xFFE0)
         + gm.vertex_mots(21, 20, 0, 100, 0xF81F) + gm.vertex_mots(22, 0, 30, 100, 0x07FF)
         + gm.tri_mots(16, 17, 18)            # un sommet derriere le plan proche (ze = -50)
         + gm.tri_mots(17, 18, 19)            # un sommet hors format S12.4 (xs = 5 120 + 6 400 000)
         + gm.tri_mots(17, 17, 18)            # D = 0 (deux sommets confondus)
         + gm.tri_mots(20, 21, 22) + gm.tri_mots(20, 22, 21))   # le sommet 20 est pile sur le plan proche (ze = NEAR = 1) : rejet, dans les deux sens
T_TEST = st(0, B0, W, Hh) + clear(BG) + objets(IT) + EXTRA
T_SW0 = swap(0, B0)
T_BSET = st(0, B2, W, Hh)
T_ST0C = sstate(0x000C)          # Gouraud + faces arrière, ni test Z ni écriture Z (les mesures B et C répètent les mêmes images)
T_ST0F = sstate(0x000F)
FA = T_CLR + objets(IT)          # un tour de la mesure A (CLEAR + 2 cubes)
FB = objets(IT)                  # un tour de la mesure B
FC = MT + V1 + TRI1              # un tour de la mesure C (1 petit cube)


def flux(nfr, nba, nbb, nbc):
    """TOUS les mots que le programme écrit dans GFX_CMD, dans l'ordre (le test les compare à GfxCard.cmd_log)."""
    w = T_INIT + T_TEST + T_SW0
    bk = 4 << 16
    for f in range(nfr):
        w += image(f % NA, bk)
        bk ^= 4 << 16
    w += T_BSET + FA * nba + T_ST0C + FB * nbb + FC * nbc + T_ST0F
    return w


# ---- ce que le modèle calcule : faces arrière rejetées, pixels, points de contrôle ----
def rejets(words, avant=()):
    """GFX_REJ du modèle pour `words` exécutés après `avant` (mémoire neuve)."""
    mem = np.zeros(1 << 22, dtype=np.uint16)
    m = gm.Moteur(mem, geo=True)
    m.execute(list(avant))
    r0, p0 = m.compteurs['rej'], m.compteurs['pix']
    m.execute(list(words))
    return m.compteurs['rej'] - r0, m.compteurs['pix'] - p0, p0, mem


RJT, PIXT, P0, MEMT = rejets(T_TEST, T_INIT)
EXPPIX = PIXT // 256          # le plus petit résultat possible ; EXPPIX + 1 si le reste laissé par les pixels d'avant (GFX_PIX le garde) fait franchir un multiple de 256
PREF = T_INIT + st(0, B2, W, Hh)
RJA = rejets(FA, PREF)[0]
RJB = rejets(FB, PREF + T_ST0C)[0]
RJC = rejets(FC, PREF + T_ST0C)[0]
T_REJ = [rejets(objets(i), PREF)[0] for i in range(NA)]
assert T_REJ[IT] == RJB == RJA, (T_REJ[IT], RJA, RJB)


def points_de_controle():
    """NCHK pixels de la scène de test (tampon 0 du modèle) : au cœur des cubes, sur le fond, sur des contours, aux coins de l'image."""
    img = MEMT[B0:B0 + W * Hh].reshape(Hh, W)
    rng = random.Random(7)
    pts = [(0, 0), (W - 1, 0), (0, Hh - 1), (W - 1, Hh - 1), (W // 2, Hh // 2)]
    plein = np.argwhere(img != BG)
    fond = np.argwhere(img == BG)
    cont = np.argwhere((img != np.roll(img, 1, axis=1)) & (np.arange(W)[None, :] > 0))
    vus = set(pts)
    for lst, n in ((plein, 52), (fond, 12), (cont, 27)):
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
NAMES = {0: 'NOP', 1: 'SET_TARGET', 2: 'CLEAR', 3: 'FILL_RECT', 4: 'LINE', 5: 'BLIT', 6: 'SET_KEY', 7: 'SWAP', 8: 'WAIT_VBL', 9: 'SET_STATE',
         0x10: 'TRI_2D', 0x11: 'SET_MATRIX', 0x12: 'SET_VIEW', 0x13: 'VERTEX', 0x14: 'TRI'}


def cmdlines(words):
    out = []
    i = 0
    while i < len(words):
        code = words[i] >> 8
        n = gm.LONGUEURS.get(code, 1)
        seg = words[i:i + n]
        txt = ', '.join(('0x%04X' % seg[0],) + tuple(str(v) if v < 10 else '0x%04X' % v for v in seg[1:]))
        com = NAMES.get(code, 'code inconnu 0x%02X' % code)
        if code == 0x13:
            com += ' %d' % (seg[0] & 255)
        elif code == 0x14:
            com += ' %d %d %d' % (seg[0] & 255, seg[1] >> 8, seg[1] & 255)
        out.append('        .word %-52s ; %s' % (txt, com))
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
        '; constantes calculees par outils/mk_gfx_cube.py (valeurs du modele gfx_model.py)',
        '.equ NA,     %d              ; images par cycle de rotation (3 degres par image)' % NA,
        '.equ IT,     %d               ; image de la scene de test et des mesures' % IT,
        '.equ NCHK,   %d               ; points de controle de la scene de test' % NCHK,
        '.equ EXPPIX, %d              ; GFX_PIX attendu apres la scene de test (pixels ecrits / 256)' % EXPPIX,
        '.equ RJT,    %d               ; GFX_REJ attendu apres la scene de test (faces arriere + 5 triangles rejetes expres)' % RJT,
        '.equ RJA,    %d               ; GFX_REJ attendu par tour de la mesure A (= image IT)' % RJA,
        '.equ RJC,    %d               ; GFX_REJ attendu par tour de la mesure C (1 petit cube)' % RJC,
        '.equ WA,     %d              ; mots d\'un tour de la mesure A (CLEAR + 2 cubes)' % len(FA),
        '.equ WB,     %d              ; mots d\'un tour de la mesure B (2 cubes)' % len(FB),
        '.equ WC,     %d               ; mots d\'un tour de la mesure C (1 petit cube)' % len(FC),
    ])


def data_block():
    o = []
    o.append('; ---- commandes (mots de GFX_CMD) : chaque ligne = une commande complete (rapport 16 §10.2, §10.3) ----')
    o.append(table('T_INIT', T_INIT))
    o.append(table('T_TEST', T_TEST))
    o.append(table('T_SW0', T_SW0))
    o.append(table('T_CLR', T_CLR))
    o.append(table('T_BSET', T_BSET))
    o.append(table('T_ST0C', T_ST0C))
    o.append(table('T_ST0F', T_ST0F))
    o.append('; ---- les deux cubes : 8 sommets de chaque (couleurs differentes) et les 12 triangles (le meme maillage, sommets n0 .. n0 + 7) ----')
    o.append(table('T_V1', V1))
    o.append(table('T_V2', V2))
    o.append(table('T_TRI1', TRI1))
    o.append(table('T_TRI2', TRI2))
    o.append('; ---- un petit cube (mesure C) ----')
    o.append(table('T_MT', MT))
    o.append('; ---- faces arriere et triangles rejetes par image du cycle (GFX_REJ attendu, calcule par le modele) ----')
    o.append(raw('T_REJ', T_REJ, 12, '%d images' % NA))
    o.append('; ---- SET_MATRIX de chaque image du cycle : cube 1 (rotation seule), puis cube 2 (rotation, echelle 0,35, position sur le cercle) ----')
    for nom, tab in (('T_M1', M1), ('T_M2', M2)):
        o.append('%s:' % nom)
        for i, m in enumerate(tab):
            o.append('        .word ' + ', '.join('0x%04X' % (v & 0xFFFF) for v in m) + '   ; image %d' % i)
        o.append('%sE:' % nom)
    o.append('; ---- points de controle de la scene de test : x, y, couleur attendue (valeurs de gfx_model.py ; verifiees a la main dans test_gfx_geo_emu.py) ----')
    o.append(raw('CHK', [v for (x, y, e) in CHK for v in (x, y, e)], 6))
    return '\n'.join(o)


def main():
    ici = os.path.dirname(os.path.abspath(__file__))
    tpl = open(os.path.join(ici, 'gfx_cube.tpl'), encoding='utf-8').read()
    texte = tpl.replace(';@@EQU@@', equ_block()).replace(';@@DATA@@', data_block())
    cible = os.path.join(os.path.dirname(ici), 'exemples', 'gfx_cube.asm')
    if '--check' in sys.argv[1:]:
        ok = os.path.exists(cible) and open(cible, encoding='utf-8').read() == texte
        print('OK : exemples/gfx_cube.asm a jour' if ok else 'PAS A JOUR : exemples/gfx_cube.asm (relancer python3 outils/mk_gfx_cube.py)')
        sys.exit(0 if ok else 1)
    open(cible, 'w', encoding='utf-8').write(texte)
    print('exemples/gfx_cube.asm écrit : %d points de contrôle (%d couleurs), GFX_REJ attendu de la scène %d, du cycle %d..%d, EXPPIX %d'
          % (len(CHK), NCOL, RJT, min(T_REJ), max(T_REJ), EXPPIX))


if __name__ == '__main__':
    main()
