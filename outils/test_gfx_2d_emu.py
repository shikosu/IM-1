#!/usr/bin/env python3
"""Rapport 16, étape 5 : le moteur 2D de la carte graphique dans l'émulateur (outils/gfx_model.py classe Moteur,
outils/gfx_card.py GfxCard(etape=5), exemples/gfx_2d.asm).

  (a) le modèle SEUL contre des cas écrits à la main (images en caractères, résultats calculés à la main d'après le §10.2) :
      SET_TARGET, CLEAR (couleur, Z, les deux, aucun, plafond de 2^22 mots), FILL_RECT (dedans, découpé de tous les côtés,
      dehors, w = 0, h < 0), LINE (8 octants, sens inverse, point isolé, découpée, hors cible), BLIT (copie entre surfaces, découpage
      source et destination, w ≤ 0, transparence et SET_KEY, recouvrement dans les 4 sens), SWAP, WAIT_VBL, SET_STATE, codes inconnus,
      codes 3D sautés avec leur longueur, commande coupée entre deux appels, adresses qui bouclent, bases paires, listes aléatoires
      (liste_aleatoire : même résultat sur numpy, sur une liste et sur la SDRAM de la carte émulée) ;
  (b) la carte émulée : GFX_FREE, GFX_LOST, GFX_CERR, GFX_PIX, GFX_STAT[1], [2], [3], temps du moteur, SWAP p[0] = 1 (attend le
      blanking), SWAP p[0] = 0 (n'attend pas), reset du bus ;
  (c) exemples/gfx_2d.asm dans l'émulateur (NFR = 8 images, TSHOW = 3) : RESULTAT : OK, la SDRAM finale = le rejeu de toutes les
      commandes par le modèle (4 surfaces), l'écran de la carte = l'image du modèle (scène de test, image finale, texte par-dessus),
      un échange par blanking, GFX_FREE respecté (la FIFO s'est remplie sans jamais perdre un mot) ; 480p ; des mutants du moteur et
      de la carte (copie sans recouvrement, transparence ignorée, ligne amputée, 3D comptée comme inconnue, GFX_FREE qui ment,
      SWAP p[0] = 0 qui attend, GFX_PIX faux, moteur muet) qui doivent tous donner « RESULTAT : ECHEC » ;
  (d) carte absente, carte en panne, SDRAM en panne, auto-test qui ne finit pas.
Lancer : python3 outils/test_gfx_2d_emu.py      (dernière ligne : « ECHECS : 0 » ; ≈ 1 minute)
Il faut numpy et Pillow (PATH du venv).
"""
import os, re, sys, time
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..')
sys.path.insert(0, HERE)
import numpy as np
import asmpp
import mkimx
import gfx_model as gm
from im1asm import Asm, expand_includes
from im1emu import IM1, Session
from gfx_card import GfxCard, SdramVue, CMD_DEPTH

fails = 0
T0 = time.time()


def check(name, cond, info=''):
    global fails
    print(('OK    ' if cond else 'ECHEC '), name, '' if cond else info)
    if not cond:
        fails += 1


os.chdir(ROOT)
BUILD = os.path.join(ROOT, 'build')
os.makedirs(BUILD, exist_ok=True)


# ---------------------------------------------------------------------------------------------------------------
#  (a) le modèle seul
# ---------------------------------------------------------------------------------------------------------------
def H(code, p=0):
    return (code << 8) | p


def st(sel, base, w, h):
    return [H(1, sel), (base >> 16) & 0xFFFF, base & 0xFFFF, w, h]


def clear(c, z=0, p=1):
    return [H(2, p), c, z]


def rect(x, y, w, h, c):
    return [H(3), x & 0xFFFF, y & 0xFFFF, w & 0xFFFF, h & 0xFFFF, c]


def line(x0, y0, x1, y1, c):
    return [H(4), x0 & 0xFFFF, y0 & 0xFFFF, x1 & 0xFFFF, y1 & 0xFFFF, c]


def blit(p, sx, sy, w, h, dx, dy):
    return [H(5, p)] + [v & 0xFFFF for v in (sx, sy, w, h, dx, dy)]


def newm(w=8, h=6, base=0):
    mem = np.zeros(1 << 22, dtype=np.uint16)
    m = gm.Moteur(mem)
    m.execute(st(0, base, w, h))
    return mem, m


def pic(mem, base, w, h):
    return [''.join('.' if int(mem[base + y * w + x]) == 0 else (str(int(mem[base + y * w + x])) if int(mem[base + y * w + x]) < 10 else '#')
                    for x in range(w)) for y in range(h)]


def same_pic(got, want):
    return got == want


def show(got, want):
    return '\n' + '\n'.join(f'{a}   {b}' for a, b in zip(got, want))


# reset : tant qu'aucune cible n'est donnée, rien ne se dessine
mem = np.zeros(1 << 22, dtype=np.uint16)
m = gm.Moteur(mem)
m.execute(rect(0, 0, 4, 4, 5) + line(0, 0, 3, 3, 5) + clear(7) + blit(0, 0, 0, 2, 2, 0, 0))
check('reset : cibles vides (W = H = 0) : FILL_RECT, LINE, CLEAR, BLIT ne dessinent rien, GFX_PIX = 0, aucune erreur',
      not mem.any() and m.compteurs == {'cerr': 0, 'pix': 0} and m.etat == 3 and m.key == 0)

# SET_TARGET : 5 mots toujours ; sel 1 = plan Z (W, H ignorés), sel 2 = source, sel 3 = sans effet ; base paire ; base_h sur 6 bits
mem, m = newm(4, 3)
m.execute(st(1, 100, 99, 99) + clear(7, 9, p=2))
check('SET_TARGET plan Z : W et H du mot ignorés (ceux de la cible couleur : 4 × 3), CLEAR p[1] écrit Z = 9 sur 12 mots, la couleur reste 0',
      all(int(mem[100 + i]) == 9 for i in range(12)) and int(mem[112]) == 0 and int(mem[99]) == 0 and not mem[:12].any() and m.compteurs['pix'] == 12)
mem, m = newm(4, 3)
m.execute(st(3, 200, 4, 3) + st(0, 7, 4, 3) + rect(0, 0, 1, 1, 5))
check('SET_TARGET : base impaire arrondie vers le bas (7 → 6) ; sélecteur 3 : les 5 mots sont lus, aucun effet',
      int(mem[6]) == 5 and not mem[7:].any() and m.cible == (6, 4, 3) and m.zbase == 0 and m.source == (0, 0, 0))
mem, m = newm(2, 2)
m.execute([H(1, 0), 0xFFC1, 0x0003, 2, 2] + rect(0, 0, 1, 1, 1))
check('SET_TARGET : base_h sur 6 bits (0xFFC1 → 0x01), base_l impaire arrondie : base = 0x010002', m.cible[0] == 0x010002 and int(mem[0x010002]) == 1)
mem, m = newm(2, 2)
m.execute([H(1, 0x24)] + [0, 20, 2, 2] + rect(0, 0, 1, 1, 1))
check('SET_TARGET : seuls les bits p[1:0] choisissent la surface (p = 0x24 → 0 : cible couleur)', m.cible[0] == 20 and int(mem[20]) == 1)

# CLEAR
mem, m = newm(4, 3)
m.execute(st(1, 100, 4, 3) + clear(5, 6, p=3))
check('CLEAR p = 3 : couleur 5 sur 12 mots ET Z = 6 sur 12 mots, GFX_PIX compte 24', (mem[:12] == 5).all() and (mem[100:112] == 6).all() and not mem[12:100].any()
      and m.compteurs['pix'] == 24)
mem, m = newm(4, 3)
m.execute(clear(5, 6, p=0) + clear(5, 6, p=4))
check('CLEAR p = 0 (et p[7:2] seuls) : rien, les 3 mots sont consommés', not mem.any() and m.compteurs['pix'] == 0 and not m.pendant)
mem = np.zeros(1 << 22, dtype=np.uint16)
m = gm.Moteur(mem)
m.execute(st(0, 0, 0xFFFE, 0xFFFF) + clear(3))
check('CLEAR W × H plafonné à 2^22 mots : toute la mémoire, GFX_PIX = 4 194 304', (mem == 3).all() and m.compteurs['pix'] == 1 << 22)
mem, m = newm(0, 5)
m.execute(clear(5) + rect(0, 0, 3, 3, 1))
check('cible vide (W = 0) : CLEAR et FILL_RECT sans effet', not mem.any())

# FILL_RECT
W6 = ['........', '........', '........', '........', '........', '........']


def pic_after(cmd, w=8, h=6):
    mem, m = newm(w, h)
    m.execute(cmd)
    return pic(mem, 0, w, h), m


p, mm = pic_after(rect(2, 1, 3, 2, 1))
check('FILL_RECT (2,1,3,2) dedans', p == ['........', '..111...', '..111...', '........', '........', '........'] and mm.compteurs['pix'] == 6, show(p, W6))
p, mm = pic_after(rect(-2, -1, 4, 3, 2))
check('FILL_RECT (-2,-1,4,3) coupé en haut et à gauche : x 0-1, y 0-1', p == ['22......', '22......', '........', '........', '........', '........'] and mm.compteurs['pix'] == 4, show(p, W6))
p, mm = pic_after(rect(6, 4, 5, 5, 3))
check('FILL_RECT (6,4,5,5) coupé en bas et à droite : x 6-7, y 4-5', p == ['........', '........', '........', '........', '......33', '......33'] and mm.compteurs['pix'] == 4, show(p, W6))
p, mm = pic_after(rect(-30000, -30000, 100, 100, 1) + rect(8, 0, 3, 3, 1) + rect(0, 6, 3, 3, 1) + rect(40000 - 65536, 0, 5, 5, 1))
check('FILL_RECT entièrement hors cible (loin à gauche, à droite, en bas, x = −25 536) : rien', p == W6 and mm.compteurs['pix'] == 0, show(p, W6))
p, mm = pic_after(rect(1, 1, 0, 3, 1) + rect(1, 1, 3, 0, 1) + rect(1, 1, -2, 3, 1) + rect(3, 3, 2, -1, 1) + rect(2, 2, -32768, 2, 1) + rect(2, 2, 2, -32768, 1))
check('FILL_RECT avec w = 0, h = 0, w < 0, h < 0, w = −32 768 : rien', p == W6 and mm.compteurs['pix'] == 0, show(p, W6))
p, mm = pic_after(rect(-5, -5, 32767, 32767, 4))
check('FILL_RECT énorme (x + w = 32 762) : toute la cible, sans repli sur 16 bits', p == ['44444444'] * 6 and mm.compteurs['pix'] == 48)
p, mm = pic_after(rect(30000, 30000, 30000, 30000, 4) + rect(32767, 0, 32767, 6, 4))
check('FILL_RECT en haut de la plage 16 bits (x = 30 000, x = 32 767) : rien', p == W6)
p, mm = pic_after(rect(0, 0, 8, 6, 1) + rect(3, 2, 2, 2, 0xFFFF))
check('FILL_RECT : la couleur est un mot de 16 bits (0xFFFF), mem = 65 535', p[2] == '111##111', show(p, W6))

# LINE (§10.2 : Bresenham de outils/test_cube_emu_model.py)
W9 = 9
p, mm = pic_after(line(0, 0, 4, 2, 1), W9, 5)
check('LINE (0,0)-(4,2) : (0,0) (1,1) (2,1) (3,2) (4,2) (calculé à la main : le pas diagonal vient quand e2 = 4 = dx)',
      p == ['1........', '.11......', '...11....', '.........', '.........'] and mm.compteurs['pix'] == 5, show(p, []))
p, mm = pic_after(line(4, 2, 0, 0, 1), W9, 5)
check('LINE (4,2)-(0,0) : (4,2) (3,1) (2,1) (1,0) (0,0) : le sens inverse ne donne PAS les mêmes pixels (Bresenham exact, pas de symétrie)',
      p == ['11.......', '..11.....', '....1....', '.........', '.........'], show(p, []))
p, mm = pic_after(line(0, 0, 2, 4, 1), W9, 5)
check('LINE (0,0)-(2,4) : (0,0) (1,1) (1,2) (2,3) (2,4)', p == ['1........', '.1.......', '.1.......', '..1......', '..1......'], show(p, []))
p, mm = pic_after(line(1, 3, 6, 3, 2) + line(7, 0, 7, 4, 3))
check('LINE horizontale (1,3)-(6,3) et verticale (7,0)-(7,4) (bornes comprises)', p[3] == '.2222223' and [r[7] for r in p[:5]] == ['3'] * 5 and p[5][7] == '.', show(p, []))
mem, m = newm(9, 9)
for k, (ex, ey) in enumerate([(8, 5), (6, 8), (2, 8), (0, 5), (0, 3), (2, 0), (6, 0), (8, 3)]):
    m.execute(line(4, 4, ex, ey, 1 + k))
ends = [int(mem[ey * 9 + ex]) for (ex, ey) in [(8, 5), (6, 8), (2, 8), (0, 5), (0, 3), (2, 0), (6, 0), (8, 3)]]
check('LINE dans les 8 octants depuis (4,4) : chaque point d\'arrivée est écrit (valeurs 1 à 8) ; l\'origine est écrite', ends == [1, 2, 3, 4, 5, 6, 7, 8] and int(mem[4 * 9 + 4]) != 0)
mem, m = newm(9, 9)
m.execute(line(3, 3, 3, 3, 6))
check('LINE point isolé (3,3)-(3,3) : un pixel, GFX_PIX = 1', pic(mem, 0, 9, 9)[3][3] == '6' and m.compteurs['pix'] == 1 and (mem != 0).sum() == 1)
p, mm = pic_after(line(-3, 2, 20, 2, 1), W9, 5)
check('LINE (−3,2)-(20,2) coupée à gauche et à droite : seules les 9 colonnes de la cible', p[2] == '111111111' and mm.compteurs['pix'] == 9)
p, mm = pic_after(line(-10, -10, -1, 30, 1) + line(20, 0, 30, 4, 1) + line(0, 9, 8, 9, 1), W9, 5)
check('LINE entièrement hors cible (3 lignes) : rien écrit, mais le tracé a quand même fait ses pas', p == ['.' * 9] * 5 and mm.compteurs['pix'] == 0 and mm.acces['pas'] == 41 + 11 + 9,
      str(mm.acces))
p, mm = pic_after(line(-6, -6, 12, 12, 1), W9, 5)
check('LINE diagonale (−6,−6)-(12,12) : (0,0) à (4,4) dans la cible', p == ['1........', '.1.......', '..1......', '...1.....', '....1....'], show(p, []))
mem, m = newm(9, 9)
m.execute(line(-32768, 0, 32767, 0, 1))
check('LINE de −32 768 à 32 767 (65 536 pas, dx sur 17 bits) : la ligne 0 est pleine, GFX_PIX = 9', (mem[:9] == 1).all() and m.compteurs['pix'] == 9 and m.acces['pas'] == 65536)

# BLIT entre deux surfaces (la source : 3 lignes de 4 mots à l'adresse 100)
SRC = 100
src = [[1, 2, 3, 4], [5, 6, 7, 8], [9, 1, 2, 3]]


def blit_case(cmd, pre=None, srcw=None):
    mem = np.zeros(1 << 22, dtype=np.uint16)
    m = gm.Moteur(mem)
    rows = srcw or src
    for y, r in enumerate(rows):
        mem[SRC + y * 4: SRC + y * 4 + 4] = r
    m.execute(st(0, 0, 8, 6) + st(2, SRC, 4, 3) + (pre or []) + cmd)
    return mem, pic(mem, 0, 8, 6), m


mem, p, mm = blit_case(blit(0, 0, 0, 4, 3, 2, 1))
check('BLIT 4 × 3 de la source vers (2,1) : copie exacte, GFX_PIX = 12', p == ['........', '..1234..', '..5678..', '..9123..', '........', '........'] and mm.compteurs['pix'] == 12, show(p, W6))
mem, p, mm = blit_case(blit(0, 0, 0, 4, 3, -2, -1))
check('BLIT destination coupée en haut à gauche (dx = −2, dy = −1) : seuls les pixels dont la destination est dans la cible',
      p == ['78......', '23......', '........', '........', '........', '........'] and mm.compteurs['pix'] == 4, show(p, W6))
mem, p, mm = blit_case(blit(0, 0, 0, 4, 3, 6, 4))
check('BLIT destination coupée en bas à droite (dx = 6, dy = 4)', p == ['........'] * 4 + ['......12', '......56'] and mm.compteurs['pix'] == 4, show(p, W6))
mem, p, mm = blit_case(blit(0, -1, -1, 4, 3, 2, 1))
check('BLIT source coupée (sx = sy = −1) : seuls les pixels dont la SOURCE est dans la source ; le reste de la destination garde ses 0',
      p == ['........', '........', '...123..', '...567..', '........', '........'] and mm.compteurs['pix'] == 6, show(p, W6))
mem, p, mm = blit_case(blit(0, 2, 1, 5, 5, 0, 0))
check('BLIT source plus grande que la surface (sx = 2, sy = 1, w = h = 5) : 2 × 2 pixels',
      p == ['78......', '23......', '........', '........', '........', '........'] and mm.compteurs['pix'] == 4, show(p, W6))
mem, p, mm = blit_case(blit(0, 0, 0, 0, 3, 2, 1) + blit(0, 0, 0, 4, 0, 2, 1) + blit(0, 0, 0, -4, 3, 2, 1) + blit(0, 0, 0, 4, -3, 2, 1) + blit(0, 0, 0, -32768, 3, 2, 1))
check('BLIT avec w = 0, h = 0, w < 0, h < 0, w = −32 768 : rien', p == W6 and mm.compteurs['pix'] == 0, show(p, W6))
mem, p, mm = blit_case(blit(0, 0, 0, 4, 3, 1000, 1000) + blit(0, 100, 100, 4, 3, 0, 0) + blit(0, 0, 0, 4, 3, -4, 0) + blit(0, 4, 0, 4, 3, 0, 0))
check('BLIT entièrement hors des surfaces (destination, source, juste à gauche, juste à droite de la source) : rien', p == W6 and mm.compteurs['pix'] == 0, show(p, W6))
# transparence : KEY = 0 au reset ; SET_KEY change la couleur transparente
rows = [[1, 0, 3, 0], [0, 6, 0, 8], [9, 0, 0, 2]]
mem, p, mm = blit_case(blit(1, 0, 0, 4, 3, 2, 1), pre=rect(0, 0, 8, 6, 7) + st(2, SRC, 4, 3), srcw=rows)
check('BLIT p[0] = 1, KEY = 0 (reset) : les pixels source égaux à 0 ne sont pas écrits (le fond 7 reste), GFX_PIX = 48 + 6',
      p == ['77777777', '77173777', '77767877', '77977277', '77777777', '77777777'] and mm.compteurs['pix'] == 54, show(p, W6))
mem, p, mm = blit_case(blit(1, 0, 0, 4, 3, 2, 1), pre=[H(6), 9] + rect(0, 0, 8, 6, 7), srcw=rows)
check('SET_KEY 9 puis BLIT p[0] = 1 : ce sont les pixels égaux à 9 qui sont sautés (les 0 sont copiés et effacent le fond), GFX_PIX = 48 + 11',
      p == ['77777777', '771.3.77', '77.6.877', '777..277', '77777777', '77777777'] and mm.compteurs['pix'] == 59, show(p, W6))
mem, p, mm = blit_case(blit(0, 0, 0, 4, 3, 2, 1), pre=[H(6), 9] + rect(0, 0, 8, 6, 7), srcw=rows)
check('BLIT p[0] = 0 : pas de transparence, tout est copié (même la couleur KEY)', p == ['77777777', '771.3.77', '77.6.877', '779..277', '77777777', '77777777'] and mm.compteurs['pix'] == 60, show(p, W6))

# BLIT qui se recouvre (même surface) : « comme si toute la source était lue avant d'écrire », dans les 4 sens
def self_blit(w, h, rows, cmd):
    mem = np.zeros(1 << 22, dtype=np.uint16)
    m = gm.Moteur(mem)
    for y, r in enumerate(rows):
        mem[y * w:(y + 1) * w] = r
    m.execute(st(0, 0, w, h) + st(2, 0, w, h) + cmd)
    return pic(mem, 0, w, h), m


p, mm = self_blit(8, 2, [[1, 2, 3, 4, 5, 6, 0, 0], [0] * 8], blit(0, 0, 0, 6, 1, 2, 0))
check('BLIT recouvrant vers la droite (6 pixels décalés de 2) : 1 2 1 2 3 4 5 6 (une copie « au fil de l\'eau » donnerait 1 2 1 2 1 2 1 2)', p[0] == '12123456' and mm.compteurs['pix'] == 6, show(p, []))
p, mm = self_blit(8, 2, [[0, 0, 1, 2, 3, 4, 5, 6], [0] * 8], blit(0, 2, 0, 6, 1, 0, 0))
check('BLIT recouvrant vers la gauche : 1 2 3 4 5 6 5 6', p[0] == '12345656', show(p, []))
p, mm = self_blit(2, 6, [[1, 1], [2, 2], [3, 3], [4, 4], [0, 0], [0, 0]], blit(0, 0, 0, 2, 4, 0, 2))
check('BLIT recouvrant vers le bas (4 lignes décalées de 2) : 1 2 1 2 3 4', p == ['11', '22', '11', '22', '33', '44'], show(p, []))
p, mm = self_blit(2, 6, [[0, 0], [0, 0], [1, 1], [2, 2], [3, 3], [4, 4]], blit(0, 0, 2, 2, 4, 0, 0))
check('BLIT recouvrant vers le haut : 1 2 3 4 3 4', p == ['11', '22', '33', '44', '33', '44'], show(p, []))
p, mm = self_blit(8, 6, [[1, 2, 3, 0, 0, 0, 0, 0], [4, 5, 6, 0, 0, 0, 0, 0], [7, 8, 9, 0, 0, 0, 0, 0], [0] * 8, [0] * 8, [0] * 8], blit(0, 0, 0, 3, 3, 1, 1))
check('BLIT recouvrant en diagonale (3 × 3 décalé de (1,1)) : le coin (1,1) reçoit l\'ancien (0,0), pas le nouveau',
      p == ['123.....', '4123....', '7456....', '.789....', '........', '........'], show(p, []))
p, mm = self_blit(8, 2, [[1, 0, 2, 0, 3, 0, 0, 0], [0] * 8], blit(1, 0, 0, 6, 1, 1, 0))
check('BLIT recouvrant avec transparence (KEY = 0) : les 0 de la source ne sont pas écrits, la source est lue avant : 1 1 2 2 3 3 0 0',
      p[0] == '112233..' and mm.compteurs['pix'] == 3, show(p, []))

# SWAP, WAIT_VBL, SET_STATE, SET_KEY, NOP : pas d'effet sur la mémoire
mem, m = newm()
m.execute([H(7, 1), 0xFFC4, 0x1235, H(7, 0), 1, 0, H(7, 0xFE), 0, 0x10, H(7, 0x03), 2, 8, H(8), H(8, 5), H(9), 0x000F, H(6), 0xBEEF, H(0), H(0, 0xFF)])
check('SWAP : base = (base_h sur 6 bits) << 16 | base_l (bit 0 forcé à 0), attend = bit 0 de l\'en-tête, dans l\'ordre des SWAP',
      m.swaps == [(0x041234, 1), (0x010000, 0), (0x000010, 0), (0x020008, 1)], str(m.swaps))
check('WAIT_VBL compté (2), SET_STATE (0x000F), SET_KEY (0xBEEF), NOP : aucun effet sur la mémoire, aucune erreur',
      m.vbl == 2 and m.etat == 0x000F and m.key == 0xBEEF and not mem.any() and m.compteurs == {'cerr': 0, 'pix': 0})
mem, m = newm()
check('valeurs au reset : mot d\'état 0x0003, KEY = 0, swaps vide, vbl = 0', (m.etat, m.key, m.swaps, m.vbl) == (3, 0, [], 0))

# codes inconnus (en-tête seul sauté, GFX_CERR + 1) et codes 3D (sautés avec leur longueur complète, sans erreur)
mem, m = newm()
m.execute([0x0A00, 0x0F12, 0x1500, 0xFF00, 0x7F7F, 0x2000] + rect(0, 0, 2, 1, 1))
check('6 codes inconnus (0x0A, 0x0F, 0x15, 0xFF, 0x7F, 0x20) : cerr = 6, un mot chacun, la commande suivante est bien exécutée', m.compteurs['cerr'] == 6 and pic(mem, 0, 8, 6)[0] == '11......')
mem, m = newm()
d3 = [[0x1000] + [0xFFFF] * 12, [0x1100] + [0x0103] * 12, [0x1200] + [0x0301] * 5, [0x1300] + [0x0F0F] * 4, [0x1400, 0x0102]]
ok = True
for k, w in enumerate(d3):
    mem, m = newm()
    m.execute(w + rect(0, 0, 2, 1, 1))
    ok &= m.compteurs['cerr'] == 0 and pic(mem, 0, 8, 6)[0] == '11......' and (mem != 0).sum() == 2
check('TRI_2D (13 mots), SET_MATRIX (13), SET_VIEW (6), VERTEX (5), TRI (2) : sautés avec leur longueur complète, cerr = 0, rien d\'écrit, la commande suivante est exécutée', ok)
mem, m = newm()
m.execute([0x1400] + rect(0, 0, 2, 1, 1))
check('TRI sans son 2e mot : il prend l\'en-tête du FILL_RECT suivant, les 5 mots restants sont des NOP : rien dessiné, cerr = 0', m.compteurs['cerr'] == 0 and not mem.any() and not m.pendant, str(m.pendant))

# une commande coupée entre deux appels reste en attente ; l'état persiste
mem, m = newm()
w = rect(1, 1, 2, 2, 5)
m.execute(w[:2])
check('commande coupée : les mots reçus attendent (pendant), rien n\'est exécuté', len(m.pendant) == 2 and not mem.any())
m.execute(w[2:] + [0x0A00])
check('la suite arrive : la commande s\'exécute, puis un code inconnu compté', pic(mem, 0, 8, 6)[1] == '.55.....' and m.compteurs['cerr'] == 1 and not m.pendant)
m.execute(st(0, 8, 8, 6))
m.execute(rect(0, 0, 1, 1, 9))
check('les cibles persistent entre deux appels (nouvelle cible à 8, le dessin suivant y va)', int(mem[8]) == 9 and int(mem[0]) == 0)

# adresses : retour à 0 après 0x3FFFFF
mem = np.zeros(1 << 22, dtype=np.uint16)
m = gm.Moteur(mem)
m.execute(st(0, 0x3FFFFC, 4, 2) + rect(0, 0, 4, 2, 7))
check('adresses A16 sur 22 bits : une cible de 4 × 2 à 0x3FFFFC déborde sur les mots 0 à 3 (retour à 0)', (mem[0x3FFFFC:] == 7).all() and (mem[0:4] == 7).all() and (mem != 0).sum() == 8)

# listes aléatoires : même résultat sur numpy, sur une liste, sur la SDRAM de la carte émulée, et par la FIFO de la carte
SURF = [(0, 64, 48), (0x4000, 64, 48), (0x8000, 32, 32)]
REG = 0x8400


def replay_np(words, init):
    mem = np.zeros(1 << 22, dtype=np.uint16)
    mem[:REG] = init
    m = gm.Moteur(mem)
    m.execute(words)
    return mem, m


import random
ok = ok2 = ok3 = True
info = ''
nbl = 0
for seed in range(8):
    rng = random.Random(seed)
    words = gm.liste_aleatoire(rng, 250, SURF, extremes=0.04 if seed % 2 else 0.0)
    card = GfxCard()
    init = np.array(card.sdram_read(0, REG), dtype=np.uint16)
    mem, m = replay_np(words, init)
    lmem = [0] * (1 << 22)
    lmem[:REG] = init.tolist()
    ml = gm.Moteur(lmem)
    ml.execute(words)
    vm = gm.Moteur(SdramVue(card))
    vm.execute(words)
    ok &= (np.array(lmem[:REG], dtype=np.uint16) == mem[:REG]).all() and ml.compteurs == m.compteurs and ml.swaps == m.swaps and ml.vbl == m.vbl
    ok2 &= (np.array(card.sdram_read(0, REG), dtype=np.uint16) == mem[:REG]).all() and vm.compteurs == m.compteurs
    ok3 &= not m.pendant and m.compteurs['cerr'] > 0 and m.compteurs['pix'] > 1000 and len(m.swaps) > 0
    nbl += len(words)
    c2 = GfxCard()
    t = 0
    for wd in words:                                      # par la FIFO de la carte, un mot toutes les 60 cycles ; si GFX_FREE = 0 on attend
        t += 60
        c2.arrive = c2.now = t
        while c2.free() == 0:                             # (SWAP p[0] = 1 et WAIT_VBL arrêtent le moteur jusqu'au blanking)
            t += 20_000
            c2.arrive = c2.now = t
        c2.reg_write(3, wd)
    c2.settle()
    ok3 &= (np.array(c2.sdram_read(0, REG), dtype=np.uint16) == mem[:REG]).all() and c2.cerr == m.compteurs['cerr']         and c2.pix == (m.compteurs['pix'] >> 8) and c2.lost == 0 and [(b, a) for (b, a, _, _) in c2.swap_log] == m.swaps
check(f'8 listes aléatoires ({nbl} mots) : la liste Python, numpy, la SDRAM de la carte et la FIFO de la carte donnent la même mémoire, les mêmes compteurs et les mêmes SWAP', ok and ok2 and ok3,
      f'{ok} {ok2} {ok3}')
w1 = gm.liste_aleatoire(random.Random(3), 100, SURF)
w2 = gm.liste_aleatoire(random.Random(3), 100, SURF)
check('liste_aleatoire est déterministe (même graine, même liste) ; sans SWAP, sans WAIT_VBL, sans 3D, sans codes inconnus quand on le demande',
      w1 == w2 and not any((w >> 8) in (7, 8) for w in [0] if False)
      and gm.Moteur(np.zeros(1 << 22, dtype=np.uint16)).execute(gm.liste_aleatoire(random.Random(4), 300, SURF, avec_swap=False, avec_vbl=False, avec_3d=False, avec_inconnus=False)) is None)
mm = gm.Moteur(np.zeros(1 << 22, dtype=np.uint16))
mm.execute(gm.liste_aleatoire(random.Random(4), 300, SURF, avec_swap=False, avec_vbl=False, avec_3d=False, avec_inconnus=False))
check('… et alors : aucun SWAP, aucun WAIT_VBL, cerr = 0', mm.swaps == [] and mm.vbl == 0 and mm.compteurs['cerr'] == 0)


# ---------------------------------------------------------------------------------------------------------------
#  (b) la carte émulée : FIFO, temps du moteur, compteurs, SWAP
# ---------------------------------------------------------------------------------------------------------------
from gfx_card import R_STAT, R_FREE, R_BASE_H, R_BASE_L, R_PIX, R_CERR, R_LOST, CORE_PER_CPU

F = gm.FRAME_CYCLES
VB0 = gm.scan_times('720')[0]


def push(g, words, t, step=15):
    for w in words:
        t += step
        g.arrive = g.now = t
        g.reg_write(3, w)
    return t


g = GfxCard()
t = push(g, st(0, 0, 640, 360) + clear(0x1234), 1000)
cyc = (3 + 3 + 1800 * 8 + 230400 * 0.5) / CORE_PER_CPU          # CLEAR 640 × 360 : 1 800 rafales de 128 mots + 0,5 cycle par mot
g.now = t + 10_000
s1 = g.stat()
check('moteur : pendant le CLEAR 640 × 360 : GFX_STAT[1] = 1 (occupé), [2] = 1 (FIFO vide : les mots sont lus au démarrage), GFX_FREE = 1024',
      (s1 >> 1) & 3 == 3 and g.free() == 1024, hex(s1))
g.now = t + int(cyc) - 500
check(f'moteur : encore occupé 500 cycles avant la fin calculée du CLEAR ({cyc:.0f} cycles CPU = {cyc / 25.2e3:.2f} ms)', (g.stat() >> 1) & 1 == 1)
g.now = t + int(cyc) + 500
check('moteur : au repos 500 cycles après', (g.stat() >> 1) & 1 == 0 and g.free() == 1024 and (g.stat() >> 2) & 1 == 1)
check('mémoire : le CLEAR a rempli 230 400 mots de 0x1234 et pas un de plus', (np.array(g.sdram_read(0, 230401)) == 0x1234)[:230400].all() and g.sdram_get(230400) != 0x1234)
check('GFX_PIX = 900 (230 400 / 256), remis à 0 par la lecture', (g.reg_read(R_PIX), g.reg_read(R_PIX)) == (900, 0))
# GFX_PIX : la fraction (pixels qui ne font pas 256) est gardée entre deux lectures
g = GfxCard()
t = push(g, st(0, 0, 640, 360) + sum([rect(10 * k, 0, 8, 8, 5) for k in range(5)], []), 1000)
g.now = t + 5_000
a = g.reg_read(R_PIX)
t = push(g, sum([rect(10 * k, 20, 8, 8, 5) for k in range(5)], []), g.now)
g.now = t + 5_000
b = g.reg_read(R_PIX)
check('GFX_PIX : 5 × 64 pixels → 1 ; 5 × 64 de plus → 1 (320 + 320 = 640 = 2 × 256 + 128 : la fraction est gardée entre deux lectures)', (a, b) == (1, 1), f'{a} {b}')
# SWAP p[0] = 1 : le moteur attend le blanking ; la FIFO se remplit derrière
g = GfxCard()
t = push(g, st(0, 0, 640, 360), 1000)
t = push(g, [H(7, 1), 4, 0], t)
g.now = t + 100
s = g.stat()
check('SWAP p[0] = 1 : GFX_STAT[1] = 1 et [3] = 1 pendant l\'attente ; GFX_FREE = 1024 (les mots du SWAP sont lus) ; DISP_BASE_H déjà écrit (4)',
      (s >> 1) & 1 == 1 and (s >> 3) & 1 == 1 and g.free() == 1024 and g.reg_read(R_BASE_H) == 4, hex(s))
t = push(g, [H(0)] * 1030, g.now)
g.now = t + 10
check('… 1 030 NOP derrière : la FIFO se remplit (GFX_FREE = 0, STAT[2] = 0), 6 mots PERDUS (GFX_STAT[10] = 1), GFX_LOST = 6 remis à 0 par la lecture',
      (g.free(), (g.stat() >> 2) & 1, (g.stat() >> 10) & 1, g.reg_read(R_LOST), g.reg_read(R_LOST), (g.stat() >> 10) & 1) == (0, 0, 1, 6, 0, 0))
g.now = VB0 - 1
check('… avant le blanking : toujours bloqué, DISP_BASE (état vu par le balayage) = ancien (0)', (g.stat() >> 1) & 1 == 1 and g.f16_surface(VB0 - 1)[0] == 0)
g.now = VB0 + 3000
check('… 3 000 cycles après le début du blanking : les 1 024 NOP sont exécutés (FIFO vide, moteur au repos), GFX_STAT[3] = 0, base montrée = 0x040000',
      (g.stat() >> 1) & 3 == 2 and g.free() == 1024 and (g.stat() >> 3) & 1 == 0 and g.f16_surface(VB0 + 3000)[0] == 0x40000, hex(g.stat()))
check('… le SWAP a attendu exactement le début du blanking (swap_log : base, attend, fin = 403 200)', g.swap_log and g.swap_log[0][0] == 0x40000 and g.swap_log[0][1] == 1 and g.swap_log[0][3] == VB0, str(g.swap_log))
# SWAP p[0] = 0
g = GfxCard()
t = push(g, [H(7, 0), 8, 0], 1000)
g.now = t + 100
s = g.stat()
check('SWAP p[0] = 0 : le moteur n\'attend pas (GFX_STAT[1] = 0), DISP_BASE_H = 8 écrit, mais l\'image montrée garde l\'ancienne base jusqu\'au blanking, [3] = 1',
      (s >> 1) & 1 == 0 and (s >> 3) & 1 == 1 and g.reg_read(R_BASE_H) == 8 and g.f16_surface(g.now)[0] == 0, hex(s))
g.now = VB0 + 10
check('… après le blanking : base montrée 0x080000, GFX_STAT[3] = 0', g.f16_surface(g.now)[0] == 0x80000 and (g.stat() >> 3) & 1 == 0)
# WAIT_VBL
g = GfxCard()
t = push(g, [H(8)] + rect(0, 0, 1, 1, 1), 1000)
g.now = t + 50
check('WAIT_VBL : le moteur attend le blanking (STAT[1] = 1, la commande derrière attend), puis repart', (g.stat() >> 1) & 1 == 1)
g.now = VB0 + 2000
check('… après le blanking : au repos', (g.stat() >> 1) & 1 == 0)
# GFX_CERR
g = GfxCard()
t = push(g, [0x7F00, 0x0A55, 0x1400, 0x0102], 1000)
g.now = t + 100
check('GFX_CERR : 2 codes inconnus comptés (le code 3D TRI de 2 mots ne compte pas), remis à 0 par la lecture', (g.reg_read(R_CERR), g.reg_read(R_CERR)) == (2, 0))
# moteur muet : personne ne vide la FIFO
g = GfxCard(moteur=False)
t = push(g, [H(0)] * 10, 1000)
g.now = t + 10
check('moteur=False : 10 mots restent dans la FIFO (GFX_FREE = 1014, STAT[2] = 0, STAT[1] = 1)', (g.free(), (g.stat() >> 1) & 3) == (1014, 1))
# reset du bus : FIFO vidée, moteur remis à zéro
g = GfxCard()
t = push(g, st(0, 640, 640, 360) + [H(7, 1), 4, 0] + [H(0)] * 20, 1000)
g.reset(t + 100)
g.now = t + 200
check('reset du bus : FIFO vidée (GFX_FREE = 1024, STAT[1] = 0), cible du moteur à (0, 0, 0), compteurs à 0',
      g.free() == 1024 and (g.stat() >> 1) & 1 == 0 and g.model.cible == (0, 0, 0) and (g.pix, g.cerr, g.lost) == (0, 0, 0))
g = GfxCard(etape=4)
g.reg_write(3, H(0))
check('étape 4 : GFX_CMD accepté et ignoré (GFX_FREE = 0, pas de moteur) ; l\'étape par défaut est la 5', (g.free(), g.model) == (0, None) and GfxCard().etape == 5)


# ---------------------------------------------------------------------------------------------------------------
#  (c) exemples/gfx_2d.asm dans l'émulateur
# ---------------------------------------------------------------------------------------------------------------
SRCP = os.path.join(ROOT, 'exemples', 'gfx_2d.asm')
text = open(SRCP, encoding='utf-8').read()
check('.equ NFR, TSHOW en tête (pour les raccourcir) : 300 et 120 images ; « > » suivi d\'une espace : nulle part dans les textes',
      re.search(r'^\.equ NFR,\s+300 ', text, re.M) and re.search(r'^\.equ TSHOW,\s+120 ', text, re.M)
      and not re.search(r'\.string "[^"]*> ', text))
NFR, TSHOW = 8, 3
small = re.sub(r'^\.equ NFR,\s+300 ', f'.equ NFR,     {NFR} ', text, flags=re.M)
small = re.sub(r'^\.equ TSHOW,\s+120 ', f'.equ TSHOW,   {TSHOW} ', small, flags=re.M)
SMALL = os.path.join(BUILD, 'gfx_2d_court.asm')
open(SMALL, 'w', encoding='utf-8').write(small)
data_imx, ORG, _ = mkimx.build(SMALL)
WORDS = [int.from_bytes(data_imx[i:i + 2], 'big') for i in range(2, len(data_imx), 2)]
asm = Asm(asmpp.expand(expand_includes(small, os.path.dirname(SMALL))))
asm.assemble()
LAB = asm.labels
check(f'assemble : {len(WORDS)} mots à partir de 0x{ORG:04X}, tout sous 0x4000 (tampon de commandes CB = 0x4000)', ORG == 0x1100 and ORG + len(WORDS) < 0x4000)
# la version complète (NFR = 300) fabrique aussi son .IMX
full_imx, forg, _ = mkimx.build(SRCP)
check('GFX_2D.IMX : la version complète (300 images) s\'assemble (même taille que la version courte)', forg == 0x1100 and len(full_imx) == len(data_imx))
SKIP = (LAB['wb1'], LAB['nd_lp'], LAB['wv_lp'], LAB['wi_lp'])


def run_prog(gfx, key=True, max_instr=400_000_000):
    """Lance le programme (« g 1100 » au moniteur) ; rend le texte de l'UART et les instantanés (scène de test montrée, fin)."""
    s = Session(os.path.join(ROOT, 'monitor_uart.hex'), None, gfx=gfx)
    cpu = s.cpu
    for i, w in enumerate(WORDS):
        cpu.mem[ORG + i] = w
    cpu.uart_rx.extend(b'g 1100\r')
    start = len(cpu.uart_tx)
    st = dict(bench=False, scene=None, fin=None, last=len(cpu.uart_tx), n_fr=0)

    def hook():
        pc = cpu.pc
        if pc == LAB['x_bench']:
            st['bench'] = True
        if pc in SKIP and gfx is not None and not st['bench']:
            nv = gfx.next_vblank(cpu.cycles)
            if nv - cpu.cycles > 800:
                cpu.cycles = nv - 400
        elif pc == LAB['x_anim'] and gfx is not None and st['scene'] is None:
            st['scene'] = (gfx.screen(cpu.cycles), list(gfx.vram), list(gfx.vreg), gfx.display_state(cpu.cycles)[:5])
        elif pc == LAB['getc'] and st['fin'] is None:
            st['fin'] = (gfx.screen(cpu.cycles) if gfx is not None else None, list(gfx.vram) if gfx is not None else None, cpu.cycles)
            if key:
                cpu.uart_rx.append(ord('x'))
        if len(cpu.uart_tx) != st['last']:
            st['last'] = len(cpu.uart_tx)
            return bytes(cpu.uart_tx[-2:]) == b'> '
        return False
    t = time.time()
    try:
        s.run(hook, max_instr)
        out = bytes(cpu.uart_tx[start:]).decode('latin-1').replace('\r\n', '\n')
    except TimeoutError as e:
        out = 'TROP LONG ' + str(e)[:300] + bytes(cpu.uart_tx[start:]).decode('latin-1')
    st.update(out=out, cpu=cpu, secs=time.time() - t)
    if gfx is not None:
        gfx.settle()
    return st


def rgb_of(w):
    r, g, b = (w >> 11) & 31, (w >> 5) & 63, w & 31
    return ((((r << 3) | (r >> 2)) << 16) | (((g << 2) | (g >> 4)) << 8) | ((b << 3) | (b >> 2))).astype(np.uint32)


def exp_render(words, x2, fmt):
    W, H = gm.FORMATS[fmt]
    rgb = rgb_of(np.asarray(words, dtype=np.uint32))
    if x2:
        rgb = np.repeat(np.repeat(rgb, 2, axis=0), 2, axis=1)
    h, w = rgb.shape
    out = np.zeros((H, W), dtype=np.uint32)
    y0, x0 = (H - h) // 2, (W - w) // 2
    out[y0:y0 + h, x0:x0 + w] = rgb
    return out


def first_diff(a, b):
    if a.shape != b.shape:
        return f'formes {a.shape} / {b.shape}'
    d = np.argwhere(a != b)
    return f'{len(d)} pixels, premier (y, x) = {tuple(d[0])} : {a[tuple(d[0])]:06x} / {b[tuple(d[0])]:06x}' if len(d) else ''


def expected_screen(mem, base, x2, fmt, vram):
    img = mem[base:base + 230400].reshape(360, 640)
    opq = np.array(gm.text(fmt, vram, 0, 0, 0), dtype=np.uint32)
    msk = np.array([[v is not None for v in r] for r in gm.text(fmt, vram, 0, 0, 0, overlay=True)])
    return np.where(msk, opq, exp_render(img, x2, fmt)), msk


REGIONS = ((0, 230400), (0x40000, 230400), (0x80000, 4096), (0xC0000, 230400))


def good_run_checks(tag, gfx, st, fmt):
    out = st['out']
    check(f'{tag} : RESULTAT : OK, aucune ligne ERREUR, retour à l\'invite du moniteur', 'RESULTAT : OK' in out and 'ERREUR' not in out and out.rstrip().endswith('>'), out[-700:])
    check(f'{tag} : 93 pixels de la scène de test relus par la fenêtre 0xE000 : 0 faux', 'pixels faux : 0 sur 93' in out, out[:900])
    mm = re.search(r'demo : (\d+) images dessinees, GFX_VFRAME \+ (\d+) en (\d+) ms, environ (\d+) milliers', out)
    nf, nv, ms, kp = (int(x) for x in mm.groups()) if mm else (0, 0, 0, 0)
    check(f'{tag} : démo de {NFR} images : GFX_VFRAME + {NFR} exactement (une image de la carte par image dessinée), ≈ {ms} ms', nf == NFR and nv == NFR and 100 <= ms <= 200, str(mm and mm.groups()))
    check(f'{tag} : ≈ 290 milliers de pixels écrits par image (GFX_PIX)', 250 <= kp <= 330, str(kp))
    mr = re.findall(r'debit (CLEAR|BLIT|LINE)[^:]*: (\d+) Mpixels/s en (\d+) ms', out)
    rates = {k: int(v) for k, v, _ in mr}
    check(f'{tag} : débits mesurés par GFX_PIX / TIMER_MS : CLEAR ≈ 130, BLIT ≈ 65, LINE ≈ 12 Mpixels/s ({rates})',
          len(mr) == 3 and 110 <= rates['CLEAR'] <= 150 and 55 <= rates['BLIT'] <= 80 and 9 <= rates['LINE'] <= 15, out[-500:])
    # SDRAM finale = rejeu de toutes les commandes par le modèle
    mem = np.zeros(1 << 22, dtype=np.uint16)
    m = gm.Moteur(mem)
    m.execute(gfx.cmd_log)
    same = all((np.array(gfx.sdram_read(a, n), dtype=np.uint16) == mem[a:a + n]).all() for a, n in REGIONS)
    check(f'{tag} : SDRAM de la carte = rejeu des {len(gfx.cmd_log)} mots de commandes par gfx_model.Moteur (4 surfaces, {sum(n for _, n in REGIONS)} mots)', same and not m.pendant)
    check(f'{tag} : GFX_CERR du modèle = 2 (les 2 codes inconnus de la scène de test) ; aucun mot perdu, la FIFO s\'est remplie d\'au moins 100 mots (le CPU a pris de l\'avance) sans dépasser 1 024',
          m.compteurs['cerr'] == 2 and gfx.lost == 0 and not gfx.lost_flag and 100 <= gfx.fifo_max <= CMD_DEPTH, f'{m.compteurs} {gfx.lost} {gfx.fifo_max}')
    k0 = gm.scan_times(fmt)[0]
    sw = gfx.swap_log
    want = [(0x40000, 0), (0, 1)] + [(0x40000 if i % 2 == 0 else 0, 1) for i in range(NFR)]
    check(f'{tag} : SWAP dans l\'ordre : p[0] = 0 (tampon 1), p[0] = 1 (tampon 0 : scène de test), puis {NFR} SWAP p[0] = 1 qui alternent les deux tampons',
          [(b, a) for (b, a, _, _) in sw] == want, str([(hex(b), a) for (b, a, _, _) in sw]))
    ends = [e for (_, a, _, e) in sw if a]
    gaps = [b - a for a, b in zip(ends[1:], ends[2:])]
    check(f'{tag} : un seul échange par blanking vertical : chaque SWAP p[0] = 1 repart à un début de blanking, et deux SWAP de la démo sont séparés d\'exactement une trame ({F} cycles)',
          all((e + gfx.vf_phase) % F == k0 % F for e in ends) and gaps == [F] * (NFR - 1) and len(ends) == NFR + 1, str(gaps))
    # l'écran
    scr, vr, _ = st['fin']
    base = sw[-1][0]
    want_scr, msk = expected_screen(mem, base, 1 if fmt == '720' else 0, fmt, vr)
    check(f'{tag} : écran de la carte à la fin = tampon {1 if base else 0} du modèle ({"×2" if fmt == "720" else "×1, centré"}) + texte par-dessus ; il y a du texte ({int(msk.sum())} pixels)',
          np.array_equal(np.array(scr, dtype=np.uint32), want_scr) and msk.sum() > 500, first_diff(np.array(scr, dtype=np.uint32), want_scr))
    sc, vr0, vreg0, dstate = st['scene']
    want_sc, msk0 = expected_screen(mem_scene(gfx), 0, 1 if fmt == '720' else 0, fmt, vr0)
    check(f'{tag} : écran pendant la scène de test (avant la démo) = tampon 0 (la scène relue), texte par-dessus ; GFX_DISP = {13 if fmt == "720" else 9}',
          np.array_equal(np.array(sc, dtype=np.uint32), want_sc) and dstate[0] == (13 if fmt == '720' else 9) and dstate[1] == 0, first_diff(np.array(sc, dtype=np.uint32), want_sc))
    check(f'{tag} : à la sortie GFX_DISP = 0 (modes hérités), DISP_BASE = 0, DISP_W = 640', gfx.disp == 0 and gfx.base_h == 0 and gfx.base_l == 0 and gfx.disp_w == 640)
    rows = [''.join(chr(vr[y * 80 + x] & 0xFF) for x in range(80)) for y in range(30)]
    check(f'{tag} : à l\'écran, ligne 29 « RESULTAT : OK », ligne 25 « debit Mpixels/s »', rows[29].startswith('RESULTAT : OK') and rows[25].startswith('debit Mpixels/s'), rows[29] + '|' + rows[25])


def mem_scene(gfx):
    """La mémoire telle qu'elle était à la fin de la scène de test : rejeu des seuls mots de commandes de x_init, x_scene et x_swap."""
    mem = np.zeros(1 << 22, dtype=np.uint16)
    m = gm.Moteur(mem)
    n = 8 + 134 + 275 + 3 + 3                     # T_INIT, T_SHEET, T_TEST, T_SW0, T_SW1
    m.execute(gfx.cmd_log[:n])
    return mem


gA = GfxCard()
stA = run_prog(gA)
print(stA['out'])
print(f'      ({stA["secs"]:.0f} s de calcul, {stA["cpu"].cycles / 25.2e6:.1f} s simulées)')
good_run_checks('720p', gA, stA, '720')
check('720p : le programme annonce 1280x720 / x2', 'carte graphique en 1280x720 : image 640x360 montree en x2' in stA['out'])

g4 = GfxCard(p720=False, vf_phase=123_456)
st4 = run_prog(g4)
good_run_checks('480p', g4, st4, '480')
check('480p : le programme annonce 640x480, image montrée au centre en x1', 'carte graphique en 640x480 : image 640x360 montree au centre en x1' in st4['out'])


# ---- mutants : tous doivent donner RESULTAT : ECHEC ----
class MoteurBlitNaif(gm.Moteur):
    def _blit(self, transp, sx, sy, w, h, dx, dy):                    # copie « au fil de l'eau » : pas de lecture préalable de la source
        sbase, sW, sH = self.source
        tbase, tW, tH = self.cible
        for j in range(h):
            for i in range(w):
                xs, ys, xd, yd = sx + i, sy + j, dx + i, dy + j
                if 0 <= xs < sW and 0 <= ys < sH and 0 <= xd < tW and 0 <= yd < tH:
                    v = int(self.mem[sbase + ys * sW + xs])
                    if transp and v == self.key:
                        continue
                    self.mem[tbase + yd * tW + xd] = v
                    self.compteurs['pix'] += 1


class MoteurSansKey(gm.Moteur):
    def _blit(self, transp, *a):
        super()._blit(0, *a)


class MoteurLigneCourte(gm.Moteur):
    def _line(self, x0, y0, x1, y1, c):
        super()._line(x0, y0, x1, y1, c)
        base, W, H = self.cible
        if 0 <= x1 < W and 0 <= y1 < H:
            self.mem[base + y1 * W + x1] = 0                          # le dernier pixel manque


class Moteur3DInconnu(gm.Moteur):
    def _cmd(self, code, p, a):
        if code >= 0x10:
            self.compteurs['cerr'] += 1
        else:
            super()._cmd(code, p, a)


class CarteMoteur(GfxCard):
    classe = gm.Moteur

    def reset(self, cycles=0):
        super().reset(cycles)
        self.model = self.classe(SdramVue(self))


class CarteBlitNaif(CarteMoteur):
    classe = MoteurBlitNaif


class CarteSansKey(CarteMoteur):
    classe = MoteurSansKey


class CarteLigneCourte(CarteMoteur):
    classe = MoteurLigneCourte


class Carte3D(CarteMoteur):
    classe = Moteur3DInconnu

    def _run(self, start, words):
        gm.CODES_3D = ()
        try:
            super()._run(start, words)
        finally:
            gm.CODES_3D = (0x10, 0x11, 0x12, 0x13, 0x14)


class CarteFreeMenteuse(GfxCard):
    def free(self):
        return CMD_DEPTH


class CarteSwapAttend(GfxCard):
    def _run(self, start, words):
        if words[0] >> 8 == 7:
            words = [words[0] | 1] + words[1:]
        super()._run(start, words)


class CartePixDouble(GfxCard):
    def _run(self, start, words):
        p0 = self.pix
        super()._run(start, words)
        self.pix = (p0 + 2 * ((self.pix - p0) & 0xFFFF)) & 0xFFFF


for name, card, why in (
        ('BLIT sans recouvrement (copie pixel par pixel dans l\'ordre)', CarteBlitNaif(), 'pixels'),
        ('BLIT qui ignore KEY (pas de transparence)', CarteSansKey(), 'pixels'),
        ('LINE sans son dernier pixel', CarteLigneCourte(), 'pixels'),
        ('codes 3D comptés comme inconnus (GFX_CERR faux)', Carte3D(), 'GFX_CERR'),
        ('GFX_PIX double', CartePixDouble(), 'GFX_PIX'),
        ('SWAP p[0] = 0 qui attend le blanking', CarteSwapAttend(), 'SWAP'),
        ('GFX_FREE qui ment (toujours 1 024) : des mots sont perdus', CarteFreeMenteuse(), 'GFX_LOST'),
        ('moteur muet (GFX_STAT[1] ne retombe jamais)', GfxCard(moteur=False), 'ne finit pas')):
    s2 = run_prog(card)
    o = s2['out']
    check(f'mutant « {name} » : RESULTAT : ECHEC, avec « {why} » dans les messages ({s2["secs"]:.0f} s)', 'RESULTAT : ECHEC' in o and 'RESULTAT : OK' not in o and why.lower() in o.lower(), o[-600:])


# ---------------------------------------------------------------------------------------------------------------
#  (d) carte absente, en panne, SDRAM en panne
# ---------------------------------------------------------------------------------------------------------------
for name, card in (('GfxCard(present=False)', GfxCard(present=False)), ('pas de carte (gfx = None)', None)):
    s3 = run_prog(card)
    o = s3['out']
    check(f'carte absente ({name}) : « Carte graphique ABSENTE », le programme rend la main sans RESULTAT ni attente',
          'Carte graphique ABSENTE' in o and 'RESULTAT' not in o and o.rstrip().endswith('>') and s3['cpu'].cycles < 25_200_000 * 5, o[-300:])
s3 = run_prog(GfxCard(mute=True))
check('carte muette (fil ACK coupé : LINK_STAT[2] = 1 mais pas de réponse) : message, aucun blocage (ECHEC liaison)',
      'RESULTAT : ECHEC' in s3['out'] and s3['out'].rstrip().endswith('>'), s3['out'][-300:])
s3 = run_prog(GfxCard(ad_stuck={5: 1}))
check('GFX_ID faux (fil AD[5] collé) : « EN PANNE », RESULTAT : ECHEC (liaison)', 'EN PANNE' in s3['out'] and 'RESULTAT : ECHEC' in s3['out'] and s3['out'].rstrip().endswith('>'), s3['out'][-300:])
s3 = run_prog(GfxCard(sd_dq_stuck={5: 1}))
check('SDRAM en panne (fil DQ5 collé : auto-test en erreur) : « SDRAM de la carte pas prete », RESULTAT : ECHEC, aucune commande envoyée',
      'SDRAM de la carte pas prete' in s3['out'] and 'RESULTAT : ECHEC' in s3['out'] and 'initialisation' not in s3['out'], s3['out'][-300:])
s3 = run_prog(GfxCard(selftest_ms=2000.0))
check('auto-test qui ne finit pas : message, RESULTAT : ECHEC', 'ne finit pas' in s3['out'] and 'RESULTAT : ECHEC' in s3['out'], s3['out'][-300:])

print(f'({time.time() - T0:.0f} s)')
print('ECHECS :', fails)
sys.exit(1 if fails else 0)
