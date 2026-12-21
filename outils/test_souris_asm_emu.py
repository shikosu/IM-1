#!/usr/bin/env python3
"""Irchystem, rapport 01 §4 : exemples/souris.asm dans l'émulateur (carte graphique émulée, souris et touches simulées).

Chaque scénario joue des rapports USB (IM1.souris, IM1.touche) image par image, puis compare la SDRAM de la carte (1280 × 720)
à une image REFAITE À PART : fond, traits de Bresenham, pointeur tiré de maquettes/bureau.py d'Irchystem recopié ici en clair.
Vérifie : aucune traînée, bords de l'écran, clic court, trait continu, effacement, valeurs hexadécimales affichées, message
« pas de souris », temps passé par image, aucun mot perdu, retour au moniteur (Échap et UART), carte graphique absente ou en 480p.
Lancer : python3 outils/test_souris_asm_emu.py      (dernière ligne : « ECHECS : 0 »)
"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..')
sys.path.insert(0, HERE)
import numpy as np
import asmpp
import gfx_model as gm
import mkimx
from im1asm import Asm, expand_includes
from im1emu import Session
from gfx_card import GfxCard

os.chdir(ROOT)
SRC = os.path.join('exemples', 'souris.asm')
fails = 0


def check(nom, cond, info=''):
    global fails
    print(('OK    ' if cond else 'ECHEC '), nom, '' if cond else info)
    fails += not cond


data, ORG, _ = mkimx.build(SRC)
WORDS = [int.from_bytes(data[i:i + 2], 'big') for i in range(2, len(data), 2)]
asm = Asm(asmpp.expand(expand_includes(open(SRC, encoding='utf-8').read(), 'exemples')))
asm.assemble()
LAB = asm.labels
W, H, FOND = 1280, 720, 0x4518
POINTEUR = ['X           ', 'XX          ', 'X.X         ', 'X..X        ', 'X...X       ', 'X....X      ', 'X.....X     ',
            'X......X    ', 'X.......X   ', 'X........X  ', 'X.....XXXXX ', 'X..X..X     ', 'X.X X..X    ', 'XX  X..X    ',
            'X    X..X   ', '     X..X   ', '      XX    ']


class Image:
    """L'image attendue, sans rien reprendre du programme."""

    def __init__(self):
        self.mem = np.zeros(1 << 22, dtype=np.uint16)
        self.m = gm.Moteur(self.mem)
        self.m.execute([0x0100, 0, 0, W, H])
        self.effacer()

    def effacer(self):
        self.mem[:W * H] = FOND

    def trait(self, x0, y0, x1, y1):
        self.m.execute([0x0400, x0, y0, x1, y1, 0xFFFF])

    def avec(self, px, py):
        im = self.mem[:W * H].reshape(H, W).copy()
        for j, l in enumerate(POINTEUR):
            for i, c in enumerate(l):
                if c != ' ' and px + i < W and py + j < H:
                    im[py + j, px + i] = 0xFFFF if c == 'X' else 0
        return im


def lance(gfx, scenario, max_instr=60_000_000):
    """scenario(n, cpu) est appelé au début de chaque image n (étiquette « boucle ») ; rend (texte UART, cpu, cycles par image)."""
    s = Session('monitor_uart.hex', None, gfx=gfx)
    cpu = s.cpu
    for i, w in enumerate(WORDS):
        cpu.mem[ORG + i] = w
    cpu.uart_rx.extend(b'g 1100\r')
    deb = len(cpu.uart_tx)
    st = dict(n=0, last=deb, t=None, travail=[])

    def hook():
        pc = cpu.pc
        if pc == LAB['boucle']:
            if st['t'] is not None:
                st['travail'].append(cpu.cycles - st['t'])
            scenario(st['n'], cpu)
            st['n'] += 1
        elif pc == LAB['b_vf']:
            nv = gfx.next_vblank(cpu.cycles)              # saute l'attente
            if nv - cpu.cycles > 800:
                cpu.cycles = nv - 400
        elif pc == LAB['b_img']:
            st['t'] = cpu.cycles
        if len(cpu.uart_tx) != st['last']:
            st['last'] = len(cpu.uart_tx)
            return bytes(cpu.uart_tx[-2:]) == b'> '
        return False
    try:
        s.run(hook, max_instr)
        out = bytes(cpu.uart_tx[deb:]).decode('latin-1')
    except TimeoutError as e:
        out = 'TROP LONG ' + str(e)[:200]
    return out, cpu, st


def surface(gfx, cpu):
    gfx.settle()
    return np.array(gfx.sdram_read(0, W * H), dtype=np.uint16).reshape(H, W)


def ligne(gfx, y):
    return ''.join(chr(v & 0xFF) for v in gfx.vram[80 * y:80 * y + 80])


# ---- 1. un parcours complet : (dx, dy, boutons) par image ----
PAS = [(0, 0, 0), (5, 3, 0), (-20, 40, 0), (100, -7, 1), (30, 30, 1), (-60, 90, 1), (10, 10, 0), (127, 127, 0), (-128, -128, 0)]
PAS += [(127, 0, 0)] * 6 + [(0, 127, 0)] * 4 + [(3, 3, 1)] + [(0, 0, 0)] + [(-128, -128, 0)] * 12 + [(-5, -5, 1), (12, 9, 1), (4, 0, 0)]
att, pos, vu, prec = Image(), [640, 360], [], dict(b=0, x=640, y=360, sx=0, sy=0)
carte = GfxCard()
CLIC = 40                                      # image du clic court (appui et relâchement entre deux lectures)
EFF = 44                                       # image de l'effacement (bouton droit)


def controle(n, cpu, nom):
    im = surface(carte, cpu)
    d = np.argwhere(im != att.avec(*pos))
    if len(d):
        vu.append(f'image {n} ({nom}) : {len(d)} pixels faux, premier (y, x) = {tuple(d[0])}')


def bouge(cpu, dx, dy, b):
    cpu.souris(dx, dy, b)
    prec['sx'] = (prec['sx'] + dx) & 0xFFFF
    prec['sy'] = (prec['sy'] + dy) & 0xFFFF
    x, y = min(max(pos[0] + dx, 0), W - 1), min(max(pos[1] + dy, 0), H - 1)
    if b & 1:
        att.trait(*(pos if prec['b'] & 1 else (x, y)), x, y)
    pos[:] = x, y
    prec['b'] = b


etat = {}


def scen(n, cpu):
    if n == 1:
        etat['sans'] = ligne(carte, 4)
        etat['regs0'] = ligne(carte, 27)
    if n >= 2:
        controle(n, cpu, 'avant')
    if 2 <= n < 2 + len(PAS):
        bouge(cpu, *PAS[n - 2])
    if n == 4:
        etat['avec'] = ligne(carte, 4)
    if n == CLIC:                              # appui et relâchement sans bouger : un point
        cpu.souris(0, 0, 1)
        cpu.souris(0, 0, 0)
        att.trait(*pos, *pos)
    if n == EFF:
        cpu.souris(0, 0, 2)
        att.effacer()
    if n == EFF + 1:
        cpu.souris(0, 0, 0)
        cpu.touche(0x04, True); cpu.touche(0x1D, True); cpu.touche(0xE1, True)
    if n == EFF + 3:
        etat['regs'], etat['touches'] = ligne(carte, 27), ligne(carte, 28)
        carte.save_png(os.path.join('build', 'souris', 'demo.png'))
        cpu.touche(0x04, False); cpu.touche(0x1D, False); cpu.touche(0xE1, False)
    if n == EFF + 5:
        etat['touches0'] = ligne(carte, 28)
        cpu.touche(0x29, True)                 # Échap


os.makedirs(os.path.join('build', 'souris'), exist_ok=True)
out, cpu, st = lance(carte, scen)
check('le programme rend la main au moniteur après Échap', out.rstrip().endswith('>') and st['n'] == EFF + 6, (out[-300:], st['n']))
check(f'{st["n"] - 2} images identiques, pixel par pixel, à l\'image attendue (pointeur sans traînée, bords, trait, clic court, effacement)',
      not vu, ' | '.join(vu[:4]))
check('message « Pas de souris » puis « Souris prete »', 'Pas de souris' in etat.get('sans', '') and etat.get('avec', '').strip() == 'Souris prete.', etat)
check('SOU_ETAT, SOU_X, SOU_Y affichés = valeurs attendues', etat['regs'].strip().startswith('SOU_ETAT 0100  SOU_X %04X  SOU_Y %04X' % (prec['sx'], prec['sy'])), etat['regs'])
check('TOUCHES affichées : A (0x04), Z (0x1D), Maj gauche', etat['touches'].split()[1:] == ['0010', '2000', '0000', '0000', '0000', '0000', '0000', '0002'], etat['touches'])
check('TOUCHES à 0 quand tout est relâché', etat['touches0'].split()[1:] == ['0000'] * 8, etat['touches0'])
check('aucun mot de commande perdu, aucune commande inconnue', carte.model is not None and carte.model.compteurs['cerr'] == 0 and cpu.mem is not None and getattr(carte, 'lost', 0) == 0)
pire = max(st['travail']) / 25200
check(f'travail du CPU par image : {pire:.2f} ms au pire (moins de 2 ms)', pire < 2)
check('sortie : la carte est revenue en mode texte (GFX_DISP = 0, 640 × 360)', carte.display_state(cpu.cycles + 1_000_000)[0] & 3 == 0)

# ---- 2. sortie par l'UART, sans clavier ni souris ----
g2 = GfxCard()
out, cpu, st = lance(g2, lambda n, c: c.uart_rx.append(ord('q')) if n == 3 else None)
check('un octet reçu par l\'UART rend la main au moniteur', out.rstrip().endswith('>') and st['n'] == 4, (out[-200:], st['n']))

# ---- 3. pas de carte graphique, carte en 480p ----
for nom, g, mot in (('carte absente', GfxCard(present=False), 'carte graphique absente'), ('carte en 480p', GfxCard(p720=False), 'il faut le 720p')):
    out, cpu, st = lance(g, lambda n, c: None)
    check(f'{nom} : message et retour, rien ne se bloque', mot in out and out.rstrip().endswith('>') and st['n'] == 0, out[-200:])

print(f'ECHECS : {fails}')
sys.exit(1 if fails else 0)
