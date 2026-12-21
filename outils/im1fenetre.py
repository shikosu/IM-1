#!/usr/bin/env python3
"""im1fenetre.py : lance un programme dans l'émulateur IM-1 avec la carte graphique émulée (outils/gfx_card.py),
montre l'écran dans une vraie fenêtre du Mac et lui transmet la souris et le clavier (rapport Irchystem 01 : SOU_ETAT, SOU_X, SOU_Y, TOUCHES).

Usage :
    python3 outils/im1fenetre.py exemples/souris.asm                       (ou un .hex, ou un .IMX)
    python3 outils/im1fenetre.py programme.imx --sd carte.img              carte SD facultative (image de disque, lue à la demande ; rien n'y est écrit)
    python3 outils/im1fenetre.py exemples/souris.asm --script essai.txt --capture ecran.png      sans fenêtre (voir plus bas)

Quel programme, comment : un programme dont la première adresse est ≥ 0x1000 (cas des .IMX et de la plupart des .asm) est lancé PAR LE
MONITEUR (monitor_uart.hex, comme « g ADRESSE » depuis la ligne de commande : à la fin du programme, le moniteur reprend la main) ; un
programme qui commence plus bas (un .hex de moniteur, un .asm en .org 0) est lancé seul, au reset, sans moniteur.
Options : --sd IMAGE, --moniteur FICHIER.hex, --etape N (étape de la carte graphique, 9 par défaut), --480 (carte en 480p), --direct (jamais de
moniteur), --sans-souris (la souris n'est « prête » qu'au premier mouvement), --uart (affiche ce que le programme envoie à l'UART),
--vitesse X (1 = temps réel, 0 = aussi vite que possible), --reference (l'émulateur de référence en Python, outils/im1emu.py, ≈ 1 M instr/s ;
par défaut : le cœur en C, outils/im1rapide.py, plus de 100 M instr/s en calcul), --timing actuel|nouveau|nouveau_saut2 (durées des instructions
du cœur en C ; « actuel » = celles de im1emu.py).

La fenêtre (outils/fenetre/main.swift, compilée au premier lancement par swiftc dans build/emu/im1fenetre ; rien à installer) :
  - l'écran fait 1280 × 720 ; un clic dans la fenêtre CAPTURE le pointeur (souris relative : dx, dy, boutons, comme une vraie), Ctrl + Alt le libère ;
    le titre le rappelle ;
  - les touches du Mac sont traduites en codes HID par POSITION PHYSIQUE (keyCode), modificateurs compris (Ctrl, Maj, Alt, Cmd, gauche et droite) ;
  - l'émulateur suit le temps réel : il ralentit s'il va trop vite ; s'il est trop lent, le titre affiche la vitesse atteinte en %.
  - une image n'est envoyée à la fenêtre que si elle a changé.

Sans fenêtre, pour les tests : --script FICHIER rejoue des événements à des instants de l'ÉMULATION (secondes depuis le début du programme,
pas de temps réel : le résultat est toujours le même) et --capture FICHIER.png enregistre l'écran à la fin. Un fichier de script, une action par
ligne (« # » commence un commentaire) :
    DATE souris DX DY [BOUTONS]      un rapport de souris ; BOUTONS = lettres g d m (gauche, droit, milieu) ou un nombre 0-7 ; défaut : aucun
    DATE clic [g|d|m]                appui puis relâchement sans rien entre les deux (bouton gauche par défaut)
    DATE touche CODE 1|0             touche enfoncée (1) ou relâchée (0), CODE = code HID (4-0x6F, 0xE0-0xE7), ex. « 0.5 touche 0x29 1 »
    DATE mac CODE 1|0                idem avec le keyCode d'une touche du Mac (la traduction de la fenêtre), ex. « 0.5 mac 53 1 » = Échap
    DATE capture FICHIER.png         l'écran à cet instant
    DATE fin                         arrête (sinon : à la date de la dernière action ; --duree S impose la fin)
"""
import argparse
import os
import queue
import subprocess
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..'))
sys.path.insert(0, HERE)
import numpy as np
import asmpp
import gfx_model as gm
from gfx_card import GfxCard, SDRAM_WORDS
from im1asm import Asm, AsmError, expand_includes
from im1emu import IM1, SDCard, Session, Halt
import im1rapide

L_ECRAN, H_ECRAN = 1280, 720
SWIFT_SRC = os.path.join(HERE, 'fenetre', 'main.swift')
SWIFT_BIN = os.path.join(ROOT, 'build', 'emu', 'im1fenetre')


# ----------------------------------------------------------------------------------------------
#  Traduction des touches : keyCode de macOS (position physique) -> code HID d'usage clavier
# ----------------------------------------------------------------------------------------------
# Les keyCode sont ceux de HIToolbox/Events.h (kVK_…), les codes HID ceux de la table « Keyboard/Keypad » de l'USB HID (IOHIDUsageTables.h).
# Un keyCode désigne la touche, pas le caractère : un clavier AZERTY donne la touche « A » de QWERTY (kVK_ANSI_A) à la place du Q, etc.
# Les touches sans code HID 0x04-0x6F (Fn, volume, touches japonaises) ne sont pas dans la table : elles sont ignorées.
MAC_VERS_HID = {
    0x00: 0x04, 0x0B: 0x05, 0x08: 0x06, 0x02: 0x07, 0x0E: 0x08, 0x03: 0x09, 0x05: 0x0A, 0x04: 0x0B,           # A B C D E F G H
    0x22: 0x0C, 0x26: 0x0D, 0x28: 0x0E, 0x25: 0x0F, 0x2E: 0x10, 0x2D: 0x11, 0x1F: 0x12, 0x23: 0x13,           # I J K L M N O P
    0x0C: 0x14, 0x0F: 0x15, 0x01: 0x16, 0x11: 0x17, 0x20: 0x18, 0x09: 0x19, 0x0D: 0x1A, 0x07: 0x1B,           # Q R S T U V W X
    0x10: 0x1C, 0x06: 0x1D,                                                                                   # Y Z
    0x12: 0x1E, 0x13: 0x1F, 0x14: 0x20, 0x15: 0x21, 0x17: 0x22, 0x16: 0x23, 0x1A: 0x24, 0x1C: 0x25,           # 1 2 3 4 5 6 7 8
    0x19: 0x26, 0x1D: 0x27,                                                                                   # 9 0
    0x24: 0x28, 0x35: 0x29, 0x33: 0x2A, 0x30: 0x2B, 0x31: 0x2C,                                              # Entrée, Échap, Retour arrière, Tab, Espace
    0x1B: 0x2D, 0x18: 0x2E, 0x21: 0x2F, 0x1E: 0x30, 0x2A: 0x31, 0x29: 0x33, 0x27: 0x34, 0x32: 0x35,           # - = [ ] \ ; ' `
    0x2B: 0x36, 0x2F: 0x37, 0x2C: 0x38, 0x0A: 0x64,                                                          # , . / et la touche « < > » des claviers ISO
    0x39: 0x39,                                                                                               # Verr. Maj
    0x7A: 0x3A, 0x78: 0x3B, 0x63: 0x3C, 0x76: 0x3D, 0x60: 0x3E, 0x61: 0x3F, 0x62: 0x40, 0x64: 0x41,           # F1 … F8
    0x65: 0x42, 0x6D: 0x43, 0x67: 0x44, 0x6F: 0x45,                                                           # F9 … F12
    0x72: 0x49, 0x73: 0x4A, 0x74: 0x4B, 0x75: 0x4C, 0x77: 0x4D, 0x79: 0x4E,                                  # Insert (« Help »), Origine, Page ↑, Suppr, Fin, Page ↓
    0x7C: 0x4F, 0x7B: 0x50, 0x7D: 0x51, 0x7E: 0x52,                                                           # → ← ↓ ↑
    0x47: 0x53, 0x4B: 0x54, 0x43: 0x55, 0x4E: 0x56, 0x45: 0x57, 0x4C: 0x58,                                  # pavé : Verr. Num, / * - + Entrée
    0x53: 0x59, 0x54: 0x5A, 0x55: 0x5B, 0x56: 0x5C, 0x57: 0x5D, 0x58: 0x5E, 0x59: 0x5F, 0x5B: 0x60, 0x5C: 0x61,  # pavé 1 … 9
    0x52: 0x62, 0x41: 0x63, 0x51: 0x67,                                                                       # pavé 0, ., =
    0x6E: 0x65,                                                                                               # menu contextuel
    0x69: 0x68, 0x6B: 0x69, 0x71: 0x6A, 0x6A: 0x6B, 0x40: 0x6C, 0x4F: 0x6D, 0x50: 0x6E, 0x5A: 0x6F,           # F13 … F20
    0x3B: 0xE0, 0x38: 0xE1, 0x3A: 0xE2, 0x37: 0xE3, 0x3E: 0xE4, 0x3C: 0xE5, 0x3D: 0xE6, 0x36: 0xE7,           # Ctrl, Maj, Alt, Cmd (gauche) puis Ctrl, Maj, Alt (AltGr), Cmd (droite)
}


def mac_vers_hid(code):
    """Code HID de la touche du Mac de keyCode `code`, ou None si l'IM-1 ne la connaît pas."""
    return MAC_VERS_HID.get(code)


def touche_mac(cpu, code, enfoncee):
    """Transmet à l'émulateur une touche du Mac (keyCode) : IM1.touche. Rend le code HID, ou None si la touche est ignorée."""
    hid = mac_vers_hid(code)
    if hid is None:
        return None
    if enfoncee and len(cpu.kbd) >= 64:        # personne ne lit KBD_DATA : on ne garde que les plus récents
        del cpu.kbd[0]
    cpu.touche(hid, bool(enfoncee))
    return hid


def souris_relative(cpu, dx, dy, boutons):
    """Un déplacement (dx, dy) quelconque et l'état des boutons : autant de rapports USB (−128 à 127) que nécessaire, au moins un."""
    while True:
        sx = max(-127, min(127, dx))
        sy = max(-127, min(127, dy))
        cpu.souris(sx, sy, boutons)
        dx -= sx
        dy -= sy
        if dx == 0 and dy == 0:
            return


# ----------------------------------------------------------------------------------------------
#  Charger un programme, construire la machine
# ----------------------------------------------------------------------------------------------
def charger_programme(chemin):
    """{adresse : mot} d'un .asm (assemblé, avec .include et macros), d'un .hex (format de IM1.load_hex) ou d'un .IMX (1er mot = adresse)."""
    ext = os.path.splitext(chemin)[1].lower()
    if ext == '.asm':
        texte = open(chemin, encoding='utf-8').read()
        return Asm(asmpp.expand(expand_includes(texte, os.path.dirname(os.path.abspath(chemin))))).assemble()
    if ext == '.hex':
        mem, a = {}, 0
        for ligne in open(chemin, encoding='utf-8', errors='replace'):
            for tok in ligne.split('//', 1)[0].split():
                if tok.startswith('@'):
                    a = int(tok[1:], 16)
                else:
                    mem[a] = int(tok, 16) & 0xFFFF
                    a += 1
        return mem
    if ext == '.imx':
        d = open(chemin, 'rb').read()
        if len(d) < 4 or len(d) % 2:
            raise SystemExit(f'{chemin} : pas un fichier .IMX (nombre d\'octets impair ou trop court)')
        mots = [int.from_bytes(d[i:i + 2], 'big') for i in range(0, len(d), 2)]
        return {mots[0] + i: w for i, w in enumerate(mots[1:])}
    raise SystemExit(f'{chemin} : extension inconnue (.asm, .hex ou .IMX attendu)')


class Machine:
    """Le processeur, la carte graphique et ce qu'il faut pour les piloter."""

    def __init__(self, programme, sd=None, moniteur=None, etape=9, p720=True, direct=False, souris_prete=True, reference=False, timing='actuel'):
        mem = charger_programme(programme)
        if not mem:
            raise SystemExit(f'{programme} : programme vide')
        if max(mem) >= 0x8000:
            raise SystemExit(f'{programme} : le programme déborde de la mémoire (adresse 0x{max(mem):04X}, 0x7FFF au plus)')
        self.nom = os.path.basename(programme)
        self.reference = reference                 # True : l'émulateur de référence en Python (im1emu.py) ; sinon le cœur en C (im1rapide.py)
        self.gfx = GfxCard(etape=etape, p720=p720) if reference else im1rapide.GfxCardRapide(etape=etape, p720=p720)
        carte = SDCard.from_image(sd) if sd else None
        debut = min(mem)
        self.avec_moniteur = debut >= 0x1000 and not direct
        if self.avec_moniteur:
            moniteur = moniteur or os.path.join(ROOT, 'monitor_uart.hex')
            if reference:
                self.cpu = Session(moniteur, carte, gfx=self.gfx, timing=timing).cpu      # démarre le moniteur jusqu'à son invite
            else:
                self.cpu = im1rapide.SessionRapide(moniteur, carte, gfx=self.gfx, timing=timing).cpu
            for a, w in mem.items():
                self.cpu.mem[a] = w & 0xFFFF
            self.cpu.uart_rx.extend(f'g {debut:X}\r'.encode())
        else:
            self.cpu = IM1(carte, timing=timing) if reference else im1rapide.IM1Rapide(carte, timing=timing)
            self.cpu.gfx = self.gfx
            for a, w in mem.items():
                self.cpu.mem[a] = w & 0xFFFF
            ext = os.path.join(os.path.dirname(os.path.abspath(programme)), 'monitor_ext.hex')
            if os.path.basename(programme) == 'monitor_uart.hex' and os.path.exists(ext):
                self.cpu.load_ext_hex(ext)
        if souris_prete:
            self.cpu.souris(0, 0, 0)               # « souris branchée » : prête sans attendre le premier mouvement
        self.c0 = self.cpu.cycles                  # le temps de l'émulation compte à partir d'ici
        self.uart_vu = len(self.cpu.uart_tx)

    @property
    def t(self):
        """Temps émulé en secondes depuis le début du programme."""
        return (self.cpu.cycles - self.c0) / self.cpu.clk_hz

    def tranche(self, n):
        """Exécute n instructions ; False si le processeur s'est arrêté (HALT)."""
        try:
            if self.reference:
                step = self.cpu.step
                for _ in range(n):
                    step()
            else:                                          # le C : au plus n instructions, et jamais plus de 5 ms émulées d'un coup (souris, image, rythme)
                self.cpu.run(n, self.cpu.cycles + self.cpu.clk_hz // 200)
        except Halt:
            return False
        return True

    def avancer_jusqu_a(self, cycles):
        """Exécute jusqu'au cycle `cycles` (± une instruction) ; arrêté par HALT, le temps passe quand même."""
        cpu = self.cpu
        if not self.reference:
            try:
                cpu.run(1 << 60, cycles)
            except Halt:
                cpu.cycles = max(cpu.cycles, cycles)
            return
        while cpu.cycles < cycles:
            if cpu.halted or not self.tranche(max(1, (cycles - cpu.cycles) // 40)):
                cpu.cycles = max(cpu.cycles, cycles)

    def uart_nouveau(self):
        """Octets envoyés à l'UART depuis le dernier appel, en texte."""
        t = bytes(self.cpu.uart_tx[self.uart_vu:])
        self.uart_vu += len(t)
        return t.decode('latin-1')


# ----------------------------------------------------------------------------------------------
#  L'écran : une image, au chemin le plus court
# ----------------------------------------------------------------------------------------------
_LUT565 = []


def lut565():
    """Table RGB565 -> 3 octets (R8 = {R5, R5[4:2]}, V8 = {V6, V6[5:4]}, B8 = {B5, B5[4:2]}, rapport 16 §7.2) : 65 536 × 3."""
    if not _LUT565:
        m = np.arange(65536, dtype=np.uint32)
        r, v, b = (m >> 11) & 31, (m >> 5) & 63, m & 31
        _LUT565.append(np.stack([(r << 3) | (r >> 2), (v << 2) | (v >> 4), (b << 3) | (b >> 2)], axis=-1).astype(np.uint8))
    return _LUT565[0]


class Image:
    """Ce qu'on envoie à la fenêtre : fmt 'F' (RGB565, uint16 petit-boutiste, tableau h × l) ou 'R' (RVB 24 bits, tableau h × l × 3 uint8)."""

    def __init__(self, fmt, a):
        self.fmt, self.a = fmt, a

    @property
    def h(self):
        return self.a.shape[0]

    @property
    def l(self):
        return self.a.shape[1]

    def octets(self):
        a = np.ascontiguousarray(self.a.astype('<u2', copy=False) if self.fmt == 'F' else self.a)
        return memoryview(a).cast('B')

    def rvb(self):
        """Tableau h × l × 3 uint8."""
        return lut565()[self.a] if self.fmt == 'F' else self.a

    def egale(self, autre):
        return autre is not None and self.fmt == autre.fmt and self.a.shape == autre.a.shape and np.array_equal(self.a, autre.a)

    def png(self, chemin):
        from PIL import Image as PILImage
        PILImage.fromarray(np.ascontiguousarray(self.rvb()), 'RGB').save(chemin)


_GLYPHES = {}


def glyphes_720(font):
    """Masque de chaque caractère en 720p (règles de gfx_model.text) : tableau 256 × 24 × 16 de booléens, et les lignes 0-23 de la case où se
    dessine le curseur. La ligne k de la case vaut police[⌊2k/3⌋] OU police[⌊(2k+1)/3⌋] ; chaque pixel de police est doublé en largeur."""
    cle = id(font)
    if cle not in _GLYPHES:
        f = np.array(font[:4096], dtype=np.uint8).reshape(256, 16)
        k = np.arange(24)
        la, lb = (2 * k) // 3, (2 * k + 1) // 3
        bits = f[:, la] | f[:, lb]
        px = ((bits[:, :, None] >> (7 - np.arange(8))) & 1).astype(bool)
        _GLYPHES[cle] = (np.repeat(px, 2, axis=2), lb >= 14)
    return _GLYPHES[cle]


def texte_par_dessus(gfx, cycles, vreg, pal):
    """Le texte hérité 80 × 30 en 720p, calculé avec numpy : (masque 720 × 1280 des pixels allumés, couleur d'encre RVB 720 × 1280 × 3).
    Même résultat que gfx_model.text(overlay=True) (contrôlé dans test_fenetre_emu.py), mais en quelques ms au lieu de 50."""
    glyphes, lignes_curseur = glyphes_720(gfx.font)
    vram = np.array(gfx.vram[:2400], dtype=np.uint16)
    chars, attr = (vram & 0xFF).reshape(30, 80), ((vram >> 8) & 15).reshape(30, 80)
    masque = glyphes[chars].transpose(0, 2, 1, 3).reshape(720, 1280)
    cursor_pos, cursor_ctrl = vreg[0], vreg[1]
    if cursor_ctrl & 1 and (not cursor_ctrl & 2 or (gfx.frame(cycles) >> 5) & 1) and cursor_pos < 2400:
        y, x = divmod(cursor_pos, 80)
        bloc = masque[y * 24:(y + 1) * 24, x * 16:(x + 1) * 16]
        bloc[lignes_curseur, :] = True
    couleurs = np.array([((c >> 16) & 255, (c >> 8) & 255, c & 255) for c in gm.palette24((vreg[2] >> 3) & 1, pal)], dtype=np.uint8)
    encre = np.repeat(np.repeat(couleurs[attr], 24, axis=0), 16, axis=1)
    return masque, encre


def f16_plein_ecran(gfx, cycles):
    """Chemin rapide du cas « image F16 1280 × 720 ×1 » (GFX_DISP[1:0] = 1, DISP_W = 1280, DISP_H = 720, pas de ×2) : les mots de la SDRAM de
    la carte, tels quels (RGB565), avec le texte hérité par-dessus (GFX_DISP[3]) s'il y en a. None si l'écran est autre chose ; il faut alors
    passer par gfx.screen()."""
    if gfx.etape < 4 or gfx.fmt != '720' or gfx.mire_force or gfx.sd_alias:
        return None
    disp, bh, bl, w, h, vreg, pal = gfx.display_state(cycles)
    if disp & 3 != 1 or disp & 4 or (w & ~1) != L_ECRAN or h != H_ECRAN:
        return None
    n = L_ECRAN * H_ECRAN
    a = ((bh << 16) | bl) & (SDRAM_WORDS - 1)
    texte = bool(disp & 8 and not vreg[2] & 1)
    if hasattr(gfx, 'pixels_f16'):                         # carte rapide : SDRAM plate, sans copie ; le texte par-dessus est fait en C
        out = gfx.pixels_f16(a, n).reshape(H_ECRAN, L_ECRAN)
        if not texte:
            return Image('F', out.copy())
        cc = vreg[1]
        cur = bool(cc & 1 and (not cc & 2 or (gfx.frame(cycles) >> 5) & 1) and vreg[0] < 2400)
        pal24 = np.array([((c >> 16) & 255, (c >> 8) & 255, c & 255) for c in gm.palette24((vreg[2] >> 3) & 1, pal)], dtype=np.uint8)
        return Image('R', im1rapide.compose(out, gfx.vram, gfx.font, pal24, cur, vreg[0]))
    out = np.empty(n, dtype=np.uint16)
    i = 0
    while i < n:
        off = a & 0xFFF
        k = min(n - i, 0x1000 - off)
        out[i:i + k] = np.frombuffer(gfx._page(a >> 12), dtype=np.uint16, count=k, offset=2 * off)
        i += k
        a = (a + k) & (SDRAM_WORDS - 1)
    out = out.reshape(H_ECRAN, L_ECRAN)
    if not texte:                                          # pas de texte par-dessus : l'image seule, en RGB565
        return Image('F', out)
    masque, encre = texte_par_dessus(gfx, cycles, vreg, pal)
    return Image('R', np.where(masque[:, :, None], encre, lut565()[out]))


def image_ecran(gfx, cycles):
    """L'écran de la carte graphique au cycle `cycles` : chemin rapide pour l'image F16 1280 × 720 ×1, gfx_model (gfx.screen) pour le reste."""
    gfx._engine(cycles)                                    # les commandes dues sont exécutées d'abord, comme dans GfxCard.screen
    rapide = f16_plein_ecran(gfx, cycles)
    if rapide is not None:
        return rapide
    px = np.array(gfx.screen(cycles), dtype=np.uint32)
    return Image('R', np.stack([(px >> 16) & 255, (px >> 8) & 255, px & 255], axis=-1).astype(np.uint8))


# ----------------------------------------------------------------------------------------------
#  Le script de test
# ----------------------------------------------------------------------------------------------
def boutons_depuis(txt):
    if txt in ('', '-'):
        return 0
    if txt.isdigit():
        return int(txt) & 7
    return sum({'g': 1, 'd': 2, 'm': 4}[c] for c in txt.lower())


def lire_script(chemin):
    """Liste triée de (date en secondes, n° de ligne, action, arguments)."""
    ev = []
    for n, ligne in enumerate(open(chemin, encoding='utf-8'), 1):
        mots = ligne.split('#', 1)[0].split()
        if not mots:
            continue
        try:
            date, act, arg = float(mots[0]), mots[1].lower(), mots[2:]
            if act == 'souris':
                a = (int(arg[0]), int(arg[1]), boutons_depuis(arg[2] if len(arg) > 2 else ''))
            elif act == 'clic':
                a = (boutons_depuis(arg[0] if arg else 'g'),)
            elif act in ('touche', 'mac'):
                a = (int(arg[0], 0), int(arg[1]))
            elif act == 'capture':
                a = (arg[0],)
            elif act == 'fin':
                a = ()
            else:
                raise ValueError(f'action inconnue « {act} »')
        except (IndexError, KeyError, ValueError) as e:
            raise SystemExit(f'{chemin}, ligne {n} : {e if isinstance(e, ValueError) else "arguments manquants ou faux"}')
        ev.append((date, n, act, a))
    return sorted(ev, key=lambda e: (e[0], e[1]))


def jouer_script(m, evenements, duree=None, capture=None, ecrire=print):
    """Rejoue le script sur la machine m (sans fenêtre, sans temps réel), puis enregistre `capture` (PNG) si demandé. Rend la liste des captures."""
    cpu, clk = m.cpu, m.cpu.clk_hz
    dates_fin = [e[0] for e in evenements if e[2] == 'fin']
    if duree is not None:
        fin = duree
    elif dates_fin:
        fin = min(dates_fin)
    else:
        fin = max((e[0] for e in evenements), default=1.0)
    faites = []
    for date, n, act, a in evenements:
        if act == 'fin' or date > fin:
            continue
        m.avancer_jusqu_a(m.c0 + int(date * clk))
        if act == 'souris':
            souris_relative(cpu, *a)
        elif act == 'clic':
            cpu.souris(0, 0, a[0])
            cpu.souris(0, 0, 0)
        elif act == 'touche':
            cpu.touche(a[0], bool(a[1]))
        elif act == 'mac':
            touche_mac(cpu, a[0], a[1])
        elif act == 'capture':
            image_ecran(m.gfx, cpu.cycles).png(a[0])
            faites.append(a[0])
    m.avancer_jusqu_a(m.c0 + int(fin * clk))
    if capture:
        image_ecran(m.gfx, cpu.cycles).png(capture)
        faites.append(capture)
    return faites


# ----------------------------------------------------------------------------------------------
#  La fenêtre (programme Swift)
# ----------------------------------------------------------------------------------------------
def compiler_fenetre():
    """Chemin du programme de la fenêtre ; le compile avec swiftc s'il manque ou si main.swift est plus récent."""
    if os.path.exists(SWIFT_BIN) and os.path.getmtime(SWIFT_BIN) >= os.path.getmtime(SWIFT_SRC):
        return SWIFT_BIN
    os.makedirs(os.path.dirname(SWIFT_BIN), exist_ok=True)
    print('compilation de la fenêtre (swiftc, une seule fois)…', file=sys.stderr)
    try:
        r = subprocess.run(['swiftc', '-O', '-swift-version', '5', SWIFT_SRC, '-o', SWIFT_BIN], capture_output=True, text=True)
    except FileNotFoundError:
        raise SystemExit('swiftc est introuvable : installer les outils en ligne de commande de Xcode (xcode-select --install)')
    if r.returncode:
        raise SystemExit('la compilation de la fenêtre a échoué :\n' + r.stderr)
    return SWIFT_BIN


class Fenetre:
    """Le programme Swift et ses tubes. Les événements (souris, touches, capture du pointeur, fermeture) arrivent dans self.evenements."""

    def __init__(self, sans_fenetre=False):
        cmd = [compiler_fenetre()] + (['--sans-fenetre'] if sans_fenetre else [])
        self.p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0)
        self.evenements = queue.SimpleQueue()
        self.reponses = queue.SimpleQueue()
        self.ferme = False
        threading.Thread(target=self._lire, daemon=True).start()
        self.attendre('P', 20)

    def _lire(self):
        for brut in iter(self.p.stdout.readline, b''):
            ligne = brut.decode('utf-8', errors='replace').rstrip('\n')
            (self.evenements if ligne[:1] in ('M', 'K', 'G', 'X') else self.reponses).put(ligne)
        self.evenements.put('X')

    def attendre(self, debut, delai=10):
        """Attend la réponse de la fenêtre qui commence par `debut` ; la rend."""
        fin = time.monotonic() + delai
        while True:
            try:
                r = self.reponses.get(timeout=max(0.01, fin - time.monotonic()))
            except queue.Empty:
                raise TimeoutError(f'la fenêtre n\'a pas répondu « {debut} »')
            if r.startswith(debut):
                return r

    def _ecrire(self, *morceaux):
        try:
            fd = self.p.stdin.fileno()
            for x in morceaux:
                x = memoryview(x).cast('B')
                while len(x):                                   # une écriture dans un tube peut n'être que partielle
                    x = x[os.write(fd, x):]
            return True
        except (BrokenPipeError, OSError, ValueError):
            self.ferme = True
            return False

    def image(self, img):
        buf = img.octets()
        return self._ecrire(f'I {img.fmt} {img.l} {img.h} {buf.nbytes}\n'.encode(), buf)

    def titre(self, t):
        return self._ecrire(f'T {t}\n'.encode('utf-8'))

    def capturer(self, chemin, vue=False):
        self._ecrire(f'{"V" if vue else "C"} {chemin}\n'.encode('utf-8'))
        return self.attendre('V' if vue else 'C', 20)

    def fermer(self):
        self._ecrire(b'Q\n')
        try:
            self.p.stdin.close()
        except OSError:
            pass
        try:
            self.p.wait(timeout=3)
        except subprocess.TimeoutExpired:
            self.p.kill()


def titre_fenetre(nom, capturee, vitesse, arret):
    aide = 'Ctrl + Alt : libérer la souris' if capturee else 'clic : capturer la souris'
    v = f' — {vitesse:.0f} %' if vitesse is not None and vitesse < 97 else ''
    return f'IM-1 — {nom} — {aide}{v}' + (' — HALT' if arret else '')


class Rythme:
    """Le temps réel. `vitesse` : 1 = temps réel, 2 = deux fois plus vite, 0 = sans limite. regler() dit combien dormir quand l'émulation va trop vite ;
    quand elle va trop lentement elle ne rattrape pas plus de RETARD_MAX secondes de retard (sinon, après un blocage, elle courrait à toute vitesse) ;
    mesure() rend la vitesse atteinte en % de la vitesse demandée, une fois par seconde."""
    RETARD_MAX = 0.25

    def __init__(self, clk, vitesse, cycles, now):
        self.clk, self.vitesse = clk, vitesse
        self.c0, self.t0 = cycles, now
        self.mes_c, self.mes_t = cycles, now

    def regler(self, cycles, now):
        if self.vitesse <= 0:
            return 0.0
        avance = (cycles - self.c0) / self.clk / self.vitesse - (now - self.t0)
        if avance < -self.RETARD_MAX:
            self.t0 = now - (cycles - self.c0) / self.clk / self.vitesse - self.RETARD_MAX
        return max(0.0, avance)

    def mesure(self, cycles, now):
        if now - self.mes_t < 1.0:
            return None
        pct = 100.0 * (cycles - self.mes_c) / self.clk / ((now - self.mes_t) * (self.vitesse if self.vitesse > 0 else 1))
        self.mes_c, self.mes_t = cycles, now
        return pct


def boucle_fenetre(m, vitesse=1.0, uart=False, ecrire=print):
    """La fenêtre, jusqu'à sa fermeture : exécute, ralentit si on va trop vite, transmet souris et clavier, envoie l'image si elle a changé."""
    cpu, clk = m.cpu, m.cpu.clk_hz
    win = Fenetre()
    capturee, derniere, titre_envoye = False, None, None
    t0, c0 = time.monotonic(), cpu.cycles
    rythme, vit = Rythme(clk, vitesse, c0, t0), None
    prochaine_image, arret = 0.0, False
    boutons = 0
    debut_total, instr0, envoyees, calculees = t0, cpu.instr, 0, 0
    try:
        while not win.ferme:
            if not arret and not m.tranche(3000 if m.reference else 1_000_000):
                arret = True
                ecrire(f'HALT : {cpu.dump_state()}')
            # ce que la fenêtre a à dire : souris et touches du Mac
            while True:
                try:
                    e = win.evenements.get_nowait()
                except queue.Empty:
                    break
                p = e.split()
                if p[0] == 'M':
                    boutons = int(p[3])
                    souris_relative(cpu, int(p[1]), int(p[2]), boutons)
                elif p[0] == 'K':
                    touche_mac(cpu, int(p[1]), int(p[2]))
                elif p[0] == 'G':
                    capturee = p[1] == '1'
                elif p[0] == 'X':
                    return
            now = time.monotonic()
            # temps réel : trop vite = on dort ; trop lent = on le dit dans le titre
            pause = rythme.regler(cpu.cycles, now)
            if pause > 0.001:
                time.sleep(min(pause, 0.01))
            if arret:
                time.sleep(0.02)
            pct = rythme.mesure(cpu.cycles, now)
            if pct is not None:
                vit = None if arret else pct
            if uart:
                txt = m.uart_nouveau()
                if txt:
                    sys.stdout.write(txt)
                    sys.stdout.flush()
            if now >= prochaine_image:
                debut = time.monotonic()
                img = image_ecran(m.gfx, cpu.cycles)
                calculees += 1
                if not img.egale(derniere):                 # rien n'est envoyé si l'écran n'a pas changé
                    win.image(img)
                    derniere = img
                    envoyees += 1
                cout = time.monotonic() - debut
                prochaine_image = now + max(1 / 60, 6 * cout)      # au plus ~15 % du temps passé à l image
            t = titre_fenetre(m.nom, capturee, vit, arret)
            if t != titre_envoye:
                win.titre(t)
                titre_envoye = t
    except KeyboardInterrupt:
        pass
    finally:
        win.fermer()
        d = max(time.monotonic() - debut_total, 1e-9)
        ecrire(f'{cpu.instr - instr0} instructions en {d:.1f} s ({(cpu.instr - instr0) / d:,.0f} /s), {(cpu.cycles - c0) / clk / d * 100:.0f} % du temps réel, '
               f'{calculees} écrans calculés, {envoyees} envoyés à la fenêtre', file=sys.stderr) if ecrire is print else ecrire(f'{envoyees} images')


# ----------------------------------------------------------------------------------------------
def main(argv=None):
    ap = argparse.ArgumentParser(description='Lance un programme IM-1 (.asm, .hex, .IMX) dans une fenêtre du Mac (écran 1280 × 720, souris, clavier).')
    ap.add_argument('programme')
    ap.add_argument('--sd', help='image de carte SD (disque entier ; lue à la demande, jamais modifiée)')
    ap.add_argument('--moniteur', help='moniteur à démarrer (défaut : monitor_uart.hex de la racine)')
    ap.add_argument('--etape', type=int, default=9, help='étape de la carte graphique (défaut 9 : tout)')
    ap.add_argument('--480', dest='p480', action='store_true', help='carte graphique en 480p au lieu de 720p')
    ap.add_argument('--direct', action='store_true', help='ne jamais passer par le moniteur : le programme démarre au reset (PC = 0)')
    ap.add_argument('--sans-souris', action='store_true', help='souris pas « prête » avant le premier mouvement')
    ap.add_argument('--uart', action='store_true', help='affiche sur la sortie standard ce que le programme envoie à l\'UART')
    ap.add_argument('--reference', action='store_true', help='l\'émulateur de référence en Python (im1emu.py, ≈ 1 M instr/s) au lieu du cœur en C')
    ap.add_argument('--timing', default='actuel', choices=sorted(im1rapide.TIMINGS), help='durées des instructions du cœur en C (défaut : actuel)')
    ap.add_argument('--vitesse', type=float, default=1.0, help='1 = temps réel (défaut), 2 = deux fois plus vite, 0 = sans limite')
    ap.add_argument('--script', help='sans fenêtre : rejoue ce fichier d\'événements (voir l\'en-tête de ce programme)')
    ap.add_argument('--capture', metavar='PNG', help='sans fenêtre : enregistre l\'écran dans ce PNG à la fin')
    ap.add_argument('--duree', type=float, help='sans fenêtre : durée émulée en secondes (défaut : date de la dernière action du script, ou 1 s)')
    a = ap.parse_args(argv)
    if not os.path.exists(a.programme):
        raise SystemExit(f'{a.programme} : fichier introuvable')
    if a.sd and not os.path.exists(a.sd):
        raise SystemExit(f'{a.sd} : image de carte SD introuvable')
    try:
        m = Machine(a.programme, sd=a.sd, moniteur=a.moniteur, etape=a.etape, p720=not a.p480, direct=a.direct, souris_prete=not a.sans_souris,
                    reference=a.reference, timing=a.timing)
    except AsmError as e:
        raise SystemExit(f"erreur d'assemblage : {e}")
    if a.script or a.capture or a.duree is not None:
        ev = lire_script(a.script) if a.script else []
        faites = jouer_script(m, ev, a.duree, a.capture)
        if a.uart:
            sys.stdout.write(m.uart_nouveau())
        print(f'{m.cpu.instr} instructions, {m.t:.3f} s émulées' + (', écrit : ' + ', '.join(faites) if faites else ''))
        return 0
    boucle_fenetre(m, a.vitesse, a.uart)
    return 0


if __name__ == '__main__':
    sys.exit(main())
