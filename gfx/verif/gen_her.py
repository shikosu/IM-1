#!/usr/bin/env python3
"""Generateur des bancs tb_gher* (rapport 16, etape 8 : modes graphiques herites de la carte graphique).

Pour chaque banc (tag) il ecrit dans build/gher/ :
  prog_<tag>.hex      le programme du CPU : la machine a script gfx/verif/her_vm.asm + le script + les donnees (VRAM, attributs,
                      deux images 4 bits en RAM, que le CPU recopie dans la VRAM, les attributs et les fenetres SDRAM : c'est donc
                      le MIROIR du CPU vers la carte graphique qui remplit la carte) ;
  exp_<tag>_<i>.hex   l'image attendue du cas i (un pixel RVB 24 bits par ligne, hexa 6 chiffres), calculee par outils/gfx_model.py
                      (screen -> legacy_graphics / text) : 480p ou 720p ;
  info_<tag>.hex      deux mots par cas : VID_MODE, VID_COLORS (pour les messages du banc) ;
  s_mir_*.hex         (tag s) la liste des ecritures de fenetre du test du miroir : adresse A16 attendue, valeur, envoyee ou non.

Tags : a480 (texte, 1 bit, couleur par case ; 480p = carte CPU = modele), b480 (image 4 bits n0 et n1, palettes, priorite ; 480p),
a720 / b720 (les memes en 720p = modele), s (GFX_STAT[7], miroir, reset ; carte SIM_PETIT), x (carte absente).
Usage : python3 gfx/verif/gen_her.py [tag ...]      (sans argument : tous)
"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
sys.path.insert(0, os.path.join(ROOT, 'outils'))
import numpy as np
import gfx_model as gm
from im1asm import Asm

OUT = os.path.join(ROOT, 'build', 'gher')
os.makedirs(OUT, exist_ok=True)
FONT = gm.load_font()
SCRIPT1, SCRIPT2, DATA0 = 0x1000, 0x1800, 0x2000
OP = dict(FIN=0, WR=1, CPY=2, SYNC=3, RD=4, STAT=5, FILL=6, DBL=7)
FB_BANK0 = 504

# registres video herites (0xF010-0xF017)
R_CPOS, R_CCTL, R_VMODE, R_VCOL, R_FBSHOW, R_PALA, R_PALD = 0xF010, 0xF011, 0xF012, 0xF013, 0xF015, 0xF016, 0xF017


class Plan:
    def __init__(self, tag, fmt, seed):
        self.tag, self.fmt = tag, fmt
        self.rng = np.random.RandomState(seed)
        self.s = [[], []]             # script 1 et script 2 : listes d'enregistrements [op, a, b, c]
        self.cur = 0
        self.mem = {}                 # RAM : donnees
        self.nxt = DATA0
        self.vram = [0] * 3072
        self.attr = [0] * 384
        self.fb = [[0] * 9216, [0] * 9216]
        self.reg = [0, 0, 0, 0x0F, 0, 0, 0, 0]
        self.pal = list(gm.CGA12)
        self.cases = []               # (vmode, vcol)
        self.sy = 0

    # ---- les ops ----
    def op(self, name, a=0, b=0, c=0):
        self.s[self.cur].append([OP[name], a & 0xFFFF, b & 0xFFFF, c & 0xFFFF])

    def wr(self, a, v): self.op('WR', a, v)
    def cpy(self, a, b, n): self.op('CPY', a, b, n)
    def sync(self, n): self.op('SYNC', n)
    def rd(self, a, cell): self.op('RD', a, cell)
    def stat(self, a): self.op('STAT', a)
    def dbl(self, a, b): self.op('DBL', a, b)

    def data(self, words):
        a = self.nxt
        for i, w in enumerate(words):
            self.mem[a + i] = int(w) & 0xFFFF
        self.nxt += len(words)
        assert self.nxt <= 0x7F00, 'RAM pleine'
        return a

    def rnd(self, n):
        return [int(x) for x in self.rng.randint(0, 65536, n)]

    # ---- chargement initial par le miroir ----
    def load_all(self, fb=True):
        self.vram = self.rnd(3072)
        self.attr = self.rnd(384)
        self.fb = [self.rnd(9216), self.rnd(9216)]
        a_v, a_a = self.data(self.vram), self.data(self.attr)
        self.cpy(0x8000, a_v, 3072)
        self.cpy(0x8C00, a_a, 384)
        if not fb:
            return                                        # banc sans image 4 bits : on ne charge pas les deux images (gain de temps)
        a_f0, a_f1 = self.data(self.fb[0]), self.data(self.fb[1])
        self.wr(0xF060, FB_BANK0)                         # image 0 : banques 504-505 par la fenetre 0 (0xA000)
        self.cpy(0xA000, a_f0, 8192)
        self.wr(0xF060, FB_BANK0 + 1)
        self.cpy(0xA000, a_f0 + 8192, 1024)
        self.wr(0xF061, FB_BANK0 + 2)                     # image 1 : banques 506-507 par la fenetre 1 (0xC000)
        self.cpy(0xC000, a_f1, 8192)
        self.wr(0xF061, FB_BANK0 + 3)
        self.cpy(0xC000, a_f1 + 8192, 1024)

    def update(self, nv, na):
        """nv mots de VRAM et na attributs reecrits (bords compris) : mises a jour ponctuelles par le miroir."""
        iv = [0, 3071, 1, 3070, 2047, 2048] + [int(x) for x in self.rng.randint(0, 3072, nv)]
        ia = [0, 383, 1, 382, 191, 192] + [int(x) for x in self.rng.randint(0, 384, na)]
        for i in iv:
            v = self.rnd(1)[0]
            self.vram[i] = v
            self.wr(0x8000 + i, v)
        for i in ia:
            v = self.rnd(1)[0]
            self.attr[i] = v
            self.wr(0x8C00 + i, v)

    def regs(self, cpos, cctl, vmode, vcol, fb, pal=None):
        if pal is not None:
            self.wr(R_PALA, 0)
            for e in pal:
                self.wr(R_PALD, e)
            self.pal = list(pal)
        self.wr(R_CPOS, cpos); self.wr(R_CCTL, cctl); self.wr(R_VCOL, vcol)
        self.wr(R_FBSHOW, fb); self.wr(R_VMODE, vmode)
        self.reg = [cpos, cctl, vmode, vcol, 0, fb, 0, 0]

    def case(self, vmode, vcol, fb=0, cpos=407, cctl=1, pal=None, upd=None, stat=None):
        """Un cas : registres (+ mises a jour), SYNC, image attendue. stat = (valeur de FB_SHOW) : sequence GFX_STAT[7] AVANT le cas."""
        if upd:
            self.update(*upd)
        i = len(self.cases) + 1
        if stat is not None:                              # FB_SHOW change par la sequence STAT (alignee par le banc au milieu d'une image)
            self.regs(cpos, cctl, vmode, vcol, self.reg[5], pal)
            self.sync(100 + i)                            # le banc aligne le CPU sur le milieu d'une image de la carte
            self.stat(fb)
            self.sync(200 + i)                            # le banc controle la sequence
            self.reg[5] = fb
        else:
            self.regs(cpos, cctl, vmode, vcol, fb, pal)
        self.cases.append((vmode, vcol))
        self.sync(i)
        w, h = gm.FORMATS[self.fmt]
        rows = gm.screen(self.fmt, 0, list(self.reg), self.vram, list(self.pal), 0, FONT, attr=list(self.attr),
                         fb4=list(self.fb[fb & 1]))
        arr = np.array(rows, dtype=np.uint32).reshape(-1)
        assert arr.size == w * h
        with open(os.path.join(OUT, f'exp_{self.tag}_{i}.hex'), 'w') as f:
            f.write('\n'.join('%06X' % v for v in arr) + '\n')

    # ---- fichiers ----
    def finish(self):
        self.cur = 0
        self.op('FIN')
        a = Asm(open(os.path.join(HERE, 'her_vm.asm'), encoding='utf-8').read(), HERE)
        mem = dict(a.assemble())
        for k, recs in enumerate(self.s):
            base = SCRIPT1 if k == 0 else SCRIPT2
            if k == 1 and not recs:
                recs = [[OP['FIN'], 0, 0, 0]]
            assert len(recs) * 4 <= 0x800, 'script trop long'
            for j, r in enumerate(recs):
                for m, w in enumerate(r):
                    mem[base + 4 * j + m] = w
        mem.update(self.mem)
        top = max(mem) + 1
        with open(os.path.join(OUT, f'prog_{self.tag}.hex'), 'w') as f:
            f.write(f'// banc tb_gher, tag {self.tag}\n')
            last = None
            for ad in sorted(mem):
                if last is None or ad != last + 1:
                    f.write('@%04X\n' % ad)
                f.write('%04X\n' % mem[ad])
                last = ad
        with open(os.path.join(OUT, f'info_{self.tag}.hex'), 'w') as f:
            for vm, vc in self.cases:
                f.write('%04X\n%04X\n' % (vm, vc))
        print(f'  {self.tag}: {len(self.cases)} cas, script 1 = {len(self.s[0])} enregistrements, donnees jusqu\'a 0x{self.nxt:04X}')


def pal_rand(rng):
    return [int(x) for x in rng.randint(0, 4096, 16)]


def plan_a(fmt, tag, seed):
    p = Plan(tag, fmt, seed)
    p.load_all(fb=False)
    if fmt == '480':
        p.case(0x0, 0x0F, cpos=407, cctl=1)                          # texte + curseur fixe, palette CGA (le texte 720p : tb_gtexte720)
        p.case(0x1, 0x2E)                                            # image 1 bit 256x192 (fond 2, encre E)
        p.case(0x3, 0x41, upd=(24, 24))                              # couleur par case (bordure = fond 4) apres des mises a jour ponctuelles (miroir)
        p.case(0x8, 0x0F, cpos=2399, cctl=1, pal=pal_rand(p.rng))    # texte + palette programmable, curseur en derniere case
    else:
        p.case(0x1, 0x2E)                                            # image 1 bit, x3 centree
        p.case(0xB, 0xC3, pal=pal_rand(p.rng))                       # couleur par case + palette programmable
    p.finish()


def plan_b(fmt, tag, seed):
    p = Plan(tag, fmt, seed)
    p.load_all()
    if fmt == '480':
        p.case(0x5, 0x35, fb=0)                                      # image 4 bits n0, bordure = fond 3
        p.case(0x5, 0x35, fb=1, stat=1)                              # image 4 bits n1, FB_SHOW change par la sequence GFX_STAT[7]
        p.case(0x7, 0x6C, fb=0)                                      # priorite : image 4 bits sur la couleur par case
        p.case(0xD, 0x35, fb=1, pal=pal_rand(p.rng))                 # image 4 bits n1 + palette programmable
    else:
        p.case(0x5, 0x35, fb=1)                                      # image 4 bits x5 plein ecran, n1
        p.case(0xF, 0x6C, fb=0, pal=pal_rand(p.rng))                 # tout : 1 bit + case + image 4 bits (priorite) + palette
    p.finish()


def sent_rule(bank9):
    return ((bank9 - FB_BANK0) & 0x1FF) < 4


def plan_mir(p, with_stat):
    """Le test du miroir (c0 / c1 = GFX_CNT, ecritures de fenetre, lectures locales) puis, si with_stat, GFX_STAT[7]."""
    rng = p.rng
    cell = 0x0F90                                      # cellules des lectures locales
    p.rd(0xF0A1, 0x0F80)                               # GFX_STAT juste apres le demarrage
    p.sync(1)
    p.rd(0xF0A6, 0x0F81)                               # c0 = GFX_CNT
    nsent = 0
    ent = []                                           # (a16, valeur, envoyee)
    lreads = []                                        # (cellule, valeur attendue)

    def w(a, v, sent):
        nonlocal nsent
        p.wr(a, v)
        nsent += 1 if sent else 0

    def v16(): return int(rng.randint(1, 65536))
    # VRAM / attributs : bords
    for a, sent in [(0x8000, 1), (0x8BFF, 1), (0x8C00, 1), (0x8D7F, 1), (0x8D80, 0), (0x8FFF, 0), (0x8BFE, 1), (0x8C01, 1)]:
        w(a, v16(), sent)
    # fenetres : paires (BANK0, BANK1)
    pairs = [(0, 1), (504, 100), (100, 506), (505, 507), (506, 503), (503, 508), (0xFFF8, 0xFFF9), (511, 0), (507, 504), (502, 509)]
    for k, (b0, b1) in enumerate(pairs):
        w(0xF060, b0, 1); w(0xF061, b1, 1)
        for win, base, bk in ((0, 0xA000, b0 & 0x1FF), (1, 0xC000, b1 & 0x1FF)):
            for off in ((0x0000 + k, 0x1FFF - k) if win == 0 else (0x1000 + k, 0x0FFF - k)):
                v = v16()
                sent = sent_rule(bk)
                w(base + off, v, sent)
                if sent:
                    ent.append(((bk << 13) | off, v, 1))
                else:
                    ent.append(((bk << 13) | off, v, 0))
                p.rd(base + off, cell)                   # lecture LOCALE : la valeur ecrite (jamais celle de la carte)
                lreads.append((cell, v))
                cell += 1
    # lecture locale de la VRAM et des attributs : valeur ecrite
    v = v16(); w(0x8010, v, 1); p.rd(0x8010, cell); lreads.append((cell, v)); cell += 1
    v = v16(); w(0x8C10, v, 1); p.rd(0x8C10, cell); lreads.append((cell, v)); cell += 1
    p.rd(0xF0A6, 0x0F82)                               # c1
    p.rd(0xF0A7, 0x0F83)                               # GFX_ERR
    p.sync(2)
    nsent_total = nsent + 1                            # c1 se compte lui-meme
    def wl(name, lines, n=256):
        lines = list(lines) + ['0'] * (n - len(lines))
        with open(os.path.join(OUT, f'{p.tag}_mir_{name}.hex'), 'w') as f:
            f.write('\n'.join(lines) + '\n')
    wl('a16', ['%06X' % a for a, _, _ in ent]); wl('val', ['%04X' % v for _, v, _ in ent])
    wl('sent', ['%X' % s for _, _, s in ent]); wl('lr', ['%04X' % c for c, _ in lreads])
    wl('lrv', ['%04X' % v for _, v in lreads])
    wl('n', ['%04X' % len(ent), '%04X' % len(lreads), '%04X' % nsent_total, '0'], 4)
    if not with_stat:
        return
    # ---- GFX_STAT[7] ----
    # mode texte (VID_MODE = 0) : FB_SHOW 0 -> 1
    p.sync(103); p.stat(1); p.sync(104)
    # meme valeur : STAT[7] reste a 1
    p.sync(105); p.stat(1); p.sync(106)
    # mode image 4 bits (VID_MODE = 5) : 1 -> 0
    p.wr(R_VMODE, 5)
    p.sync(107); p.stat(0); p.sync(108)
    # deux ecritures de suite 1 puis 0 : l'image affichee (0) = l'image demandee (0) -> 1 tout de suite
    p.sync(109); p.dbl(1, 0); p.sync(110)
    # 1 puis 1 : demandee 1, affichee 0 -> 0
    p.sync(111); p.dbl(1, 1); p.sync(112)
    # (le banc attend 2 blankings) 1 -> 0 (STAT avant = 1 puis 0)
    p.sync(113); p.stat(0); p.sync(114)
    # FB_SHOW = 1, puis remise a zero du systeme
    p.stat(1)
    p.sync(90)
    p.cur = 1                                            # script 2 : apres la remise a zero
    p.rd(0xF0A1, 0x0F80)
    p.sync(91)
    p.cur = 0


def plan_s():
    p = Plan('s', 'petit', 7)
    plan_mir(p, True)
    p.finish()


def plan_x():
    p = Plan('x', 'petit', 7)
    plan_mir(p, False)
    p.finish()


if __name__ == '__main__':
    want = sys.argv[1:] or ['a480', 'b480', 'a720', 'b720', 's', 'x']
    for t in want:
        print('tag', t)
        if t == 'a480': plan_a('480', 'a480', 11)
        elif t == 'b480': plan_b('480', 'b480', 12)
        elif t == 'a720': plan_a('720', 'a720', 13)
        elif t == 'b720': plan_b('720', 'b720', 14)
        elif t == 's': plan_s()
        elif t == 'x': plan_x()
        else: sys.exit('tag inconnu : ' + t)
