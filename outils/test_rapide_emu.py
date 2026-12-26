#!/usr/bin/env python3
"""Le cœur rapide en C (outils/im1rapide.py + im1rapide.c) contre l'émulateur de référence (outils/im1emu.py, inchangé).

Tout est comparé À L'IDENTIQUE : registres, drapeaux, PC, cycles, nombre d'instructions, 64 derniers PC, mémoire de travail, VRAM, attributs,
SDRAM, texte envoyé à l'UART, état de la carte graphique (paquets, moteur, SDRAM de la carte, image à l'écran).

  1. 600 programmes aléatoires de pur calcul, instruction par instruction (« actuel » = 3 cycles, puis « nouveau » du rapport 03 §1 contre
     un modèle de référence écrit ici, puis « nouveau » avec saut pris à 2 cycles), puis par blocs de longueur et de limite de cycles quelconques
  2. 400 programmes aléatoires avec E/S, fenêtres SDRAM, ROM d'extension, VRAM, UART occupé, surveillance d'adresses (watch), Halt
  3. 150 programmes avec la carte graphique (GfxCard contre GfxCardRapide) : listes de commandes 2D, FIFO, fenêtre, miroir, lectures de GFX_*
  4. 250 boucles d'attente (TIMER_MS, VID_FRAME, UART, SD, GFX_STAT/FREE/VFRAME, plusieurs registres, corps qui changent) : sauts de tours
     sans changer ce que le programme voit
  5. les listes de commandes 2D (liste_aleatoire) : SDRAM, GFX_PIX, compteurs, temps estimé du moteur identiques à gfx_model.Moteur
  6. des programmes réels : le moniteur (ls, run), cube.asm, gfx_2d.asm, souris.asm (souris et touches jouées image par image)
  7. l'interface : history, watch, halted, Halt, timing, limites de run(), step() contre run(1)
  9. ISA v1.2 (LWX, SWX, SLLI, SRLI, SRAI), modèle des deux caches, code exécuté depuis la SDRAM : durées calculées à la main, puis im1emu.IM1(timing='nouveau')
     contre IM1Rapide sur des programmes aléatoires (réglages isa12, cache, exec_sdram, cache_miss, sdram_wait quelconques) : étiquettes des caches comprises
Lancer : python3 outils/test_rapide_emu.py      (dernière ligne : « ECHECS : 0 »)   ; avec un argument entier : le nombre de programmes par série
"""
import os, random, sys, time
from array import array
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..'))
sys.path.insert(0, HERE)
import numpy as np
import asmpp
import gfx_model as gm
import mkimx
import im1emu
from im1asm import Asm, expand_includes
from im1emu import IM1, Session, Halt, SDCard, DiskKey
from gfx_card import GfxCard
import im1rapide as R
from im1rapide import IM1Rapide, SessionRapide, GfxCardRapide, TIMINGS

os.chdir(ROOT)
BUILD = os.path.join(ROOT, 'build', 'emu')
os.makedirs(BUILD, exist_ok=True)
fails = 0
T0 = time.time()
ECH = int(sys.argv[1]) if len(sys.argv) > 1 else None
SERIES = set(sys.argv[2].split(',')) if len(sys.argv) > 2 else None      # ex. « 100 4,5 » : seulement les séries 4 et 5 (numéros des titres)


def veut(k):
    return SERIES is None or str(k) in SERIES


def check(name, cond, info=''):
    global fails
    print(('OK    ' if cond else 'ECHEC '), name, '' if cond else info)
    fails += not cond


def n_(defaut):
    return defaut if ECH is None else max(1, ECH * defaut // 100)


# ---------------------------------------------------------------------------------------------------------------------------------
#  La référence avec les durées du « nouveau » cœur (rapport 03 §1), écrite ICI, sans rien du C : on corrige les cycles autour de IM1.step
# ---------------------------------------------------------------------------------------------------------------------------------
class RefDurees(IM1):
    def __init__(self, tm, *a, **k):
        super().__init__(*a, **k)
        self.tm = dict(TIMINGS[tm] if isinstance(tm, str) else tm)

    def step(self):
        if self.halted:
            raise Halt(f'HALT à {self.pc:04X}')
        t = self.tm
        pc = self.pc
        ir = self.mem[pc] if pc < 0x8000 else (self.ext[pc - 0x9000] if 0x9000 <= pc < 0xA000 else self.mem[pc & 0x7FFF])
        op, rd, rs1, rs2, fn = ir >> 12, (ir >> 9) & 7, (ir >> 6) & 7, (ir >> 3) & 7, ir & 7
        post = 0
        take = False
        # correctifs 2 et 3 de la carte CPU : un LW ou un SW juste après un SW écrit en BSRAM (0x0F00-0x8FFF) attend sw_mem cycles
        attente = t.get('sw_mem', 0) if getattr(self, 'sw_bsram', False) and op in (2, 3) else 0
        self.sw_bsram = op == 3 and 0x0F00 <= ((self.r[rs1] + ((ir & 0x3F) | (0xFFC0 if ir & 0x20 else 0))) & 0xFFFF) < 0x9000
        if op <= 1:
            pre = t['alu']
        elif op == 2:
            pre, post = t['lw_pre'], t['lw_post'] - 2
        elif op == 3:
            pre = t['sw']
        elif op in (4, 5):
            pre = t['lli']
        elif op == 6:
            pre = t['br']
            Z, N, C, V = self.Z, self.N, self.C, self.V
            take = [True, Z, not Z, N ^ V, not (N ^ V), C, not C, (not Z) and not (N ^ V)][rd]
        elif op == 7:
            pre = t['jal']
        elif op == 8:
            pre = t['jalr']
        elif op == 10 and fn != 3:
            if fn >= 4:
                pre = (t['div'] - 17) if self.r[rs2] else t['div0']
            else:
                pre = t['mul']
        else:
            pre = t['alu']
        self.cycles += pre - 3 + attente
        IM1.step(self)
        self.cycles += post
        if op == 6 and take:
            self.cycles += t['br_taken'] - t['br']


# ---------------------------------------------------------------------------------------------------------------------------------
#  Comparaison
# ---------------------------------------------------------------------------------------------------------------------------------
def etat(c):
    return (c.pc, tuple(c.r), c.Z, c.N, c.C, c.V, c.cycles, c.instr, bool(c.halted), tuple(c.history), tuple(c.bank))


def octets(m):
    return bytes(m) if not isinstance(m, (list, array)) else array('H', m).tobytes()


def memoire(a, b, sdram=False):
    """Liste des zones différentes entre deux processeurs."""
    d = []
    for nom in ('mem', 'vram', 'attr', 'ext'):
        if octets(getattr(a, nom)) != octets(getattr(b, nom)):
            d.append(nom)
    if sdram:
        sa = a.sdram if a.sdram is not None else array('H', [a.sdram_fill]) * im1emu.SDRAM_WORDS
        sb = b.sdram if b.sdram is not None else array('H', [b.sdram_fill]) * im1emu.SDRAM_WORDS
        if octets(sa) != octets(sb):
            d.append('sdram')
    if bytes(a.uart_tx) != bytes(b.uart_tx):
        d.append('uart_tx')
    if a.uart_rx != b.uart_rx:
        d.append('uart_rx')
    for nom in ('leds', 'cursor', 'cursor_ctrl', 'gfx_mode', 'gfx_attr', 'gfx_fb4', 'pal_en', 'pal_addr', 'pal', 'sd_cs', 'sd_fast', 'sd_rx',
                'sd_busy_until', 'uart_busy_until', 'aud_fifo', 'aud_play', 'aud_next', 'kbd', 'touches', 'fb_log', 'fb_show', 'sd_word'):
        if getattr(a, nom) != getattr(b, nom):
            d.append(nom)
    return d


def etat_gfx(g):
    """Tout ce que la carte graphique expose (hors SDRAM)."""
    m = g.model
    return (g.cnt, g.sent, g.now, g.last_act, g.err, g.timeout, g.flushed, g.arrive, g.eng_t, g.cur_end, len(g.cmds), tuple(g.cmds)[:3], g.pix, g.cerr,
            g.rej, g.lost, g.lost_flag, g.base_h, g.base_l, g.disp, g.disp_w, g.disp_h, g.gwin_bank, g.sdcal, g.leds_reg, g.test, g._pixfrac,
            tuple(g._fifo), g._dead_until, g.swap_t, tuple(g.vreg), tuple(g.pal), g.n_mirror, tuple(g.bank),
            tuple(g.vram), tuple(g.attr), g.fifo_max, tuple(g.swap_log), g.selftests, g.st_inv, g.st_start, g.st_end, g.st_err,
            tuple(g.hist[-8:]), len(g.hist),
            None if m is None else (dict(m.compteurs), dict(m.acces), m.cible, m.source, m.zbase, m.key, m.etat, tuple(m.swaps), m.vbl))


def ecran(g, cycles=None):
    return np.asarray(g.screen(cycles))


def sdram_gfx(g, n=1 << 22):
    return np.array(g.sdram_read(0, n), dtype=np.uint16)


def meme_gfx(ra, rb, complet=False):
    """Compare deux cartes graphiques ; rend la liste des différences."""
    d = []
    ea, eb = etat_gfx(ra), etat_gfx(rb)
    if ea != eb:
        d.append('état carte : ' + ', '.join(str(i) for i, (x, y) in enumerate(zip(ea, eb)) if x != y))
    if complet and not (sdram_gfx(ra) == sdram_gfx(rb)).all():
        d.append('SDRAM de la carte')
    return d


def ref_run(c, max_instr=1 << 60, until=1 << 62):
    """Ce que doit faire run() : une boucle de step()."""
    lim = c.instr + max_instr
    while c.instr < lim and c.cycles < until:
        c.step()


def pas(c, f, *a):
    """Appelle f ; rend (None, ) ou l'exception attrapée (type, texte)."""
    try:
        f(*a)
        return None
    except Exception as e:                       # noqa
        return (type(e).__name__, str(e))


# ---------------------------------------------------------------------------------------------------------------------------------
#  Générateur de programmes
# ---------------------------------------------------------------------------------------------------------------------------------
def alu(rd, a, b, fn):
    return (rd << 9) | (a << 6) | (b << 3) | fn


def addi(rd, a, imm):
    return (1 << 12) | (rd << 9) | (a << 6) | (imm & 0x3F)


def lw(rd, a, off):
    return (2 << 12) | (rd << 9) | (a << 6) | (off & 0x3F)


def sw(rs, a, off):
    return (3 << 12) | (rs << 9) | (a << 6) | (off & 0x3F)


def lli(rd, v):
    return (4 << 12) | (rd << 9) | (v & 0xFF)


def lui(rd, v):
    return (5 << 12) | (rd << 9) | (v & 0xFF)


def bcc(c, off):
    return (6 << 12) | (c << 9) | (off & 0x1FF)


def jal(off):
    return (7 << 12) | (off & 0xFFF)


def jalr(rd, a, off):
    return (8 << 12) | (rd << 9) | (a << 6) | (off & 0x3F)


def muldiv(rd, a, b, fn):
    return (10 << 12) | (rd << 9) | (a << 6) | (b << 3) | fn


def li(rd, v):
    return [lli(rd, v & 0xFF), lui(rd, (v >> 8) & 0xFF)]


HALT_W = 0xF000
IO_LISTE = [0x00, 0x01, 0x03, 0x04, 0x05, 0x08, 0x0B, 0x0F, 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x20, 0x30, 0x40, 0x41, 0x50, 0x51,
            0x52, 0x53, 0x55, 0x60, 0x61, 0x62, 0x70, 0x72, 0x80, 0x81, 0x85, 0x8A, 0x90, 0xFF]
GFX_LISTE = [0xA0 + i for i in range(0x20)] + [0xF0]
GFX_SANS_CMD = [a for a in GFX_LISTE if a != 0xA3]


def adresse(rng, gfx=False):
    r = rng.random()
    if r < 0.28:
        return rng.randrange(0x1000, 0x8000)
    if r < 0.33:
        return rng.randrange(0, 0x1000)
    if r < 0.40:
        return 0x8000 + rng.randrange(0x0C00)
    if r < 0.43:
        return 0x8C00 + rng.randrange(0x180)
    if r < 0.45:
        return 0x8D80 + rng.randrange(0x280)
    if r < 0.50:
        return 0x9000 + rng.randrange(0x1000)
    if r < 0.66:
        return 0xA000 + rng.randrange(0x4000)
    if r < 0.72:
        return 0xE000 + rng.randrange(0x1000) if gfx else 0xE000 + rng.randrange(0x1000)
    if r < 0.88:
        return 0xF000 | rng.choice(GFX_SANS_CMD if gfx else IO_LISTE)
    if r < 0.93:
        return 0xF100 + rng.randrange(0xEF00)
    return rng.choice([0x7FFF, 0x8000, 0x8BFF, 0x8D7F, 0x8D80, 0x8FFF, 0x9000, 0x9FFF, 0xA000, 0xBFFF, 0xC000, 0xDFFF, 0xE000, 0xEFFF, 0xF000, 0xF0FF,
                       0xFFFF, 0x0EFF, 0x0F00])


def programme(rng, n, es=True, gfx=False, muldiv_p=0.08):
    """n instructions aléatoires. R1-R4 : pointeurs sur des zones intéressantes ; R5-R6 : données ; R7 : lien."""
    w = []
    for r in (1, 2, 3, 4):
        w += li(r, adresse(rng, gfx) if es else rng.randrange(0x1000, 0x7000))
    for r in (5, 6):
        w += li(r, rng.randrange(65536))
    while len(w) < n:
        k = rng.random()
        rd, a, b = rng.randrange(8), rng.randrange(8), rng.randrange(8)
        if k < 0.25:
            w.append(alu(rd, a, b, rng.randrange(8)))
        elif k < 0.36:
            w.append(addi(rd, a, rng.choice((rng.randrange(64), rng.randrange(-3, 4)))))
        elif k < 0.50:
            p = rng.randrange(1, 5) if rng.random() < 0.85 else a
            w.append(lw(rd, p, rng.choice((0, 0, 1, rng.randrange(-32, 32)))))
        elif k < 0.64:
            p = rng.randrange(1, 5) if rng.random() < 0.85 else a
            w.append(sw(rng.randrange(8), p, rng.choice((0, 0, 1, rng.randrange(-32, 32)))))
        elif k < 0.70:
            w.append(lli(rd, rng.randrange(256)))
        elif k < 0.74:
            w.append(lui(rd, rng.randrange(256)))
        elif k < 0.74 + muldiv_p:
            w.append(muldiv(rd, a, b, rng.choice((0, 1, 2, 4, 5, 6, 7))))
        elif k < 0.88:
            w.append(bcc(rng.randrange(8), rng.randrange(-8, 9)))
        elif k < 0.90:
            w.append(jal(rng.randrange(-10, 11)))
        elif k < 0.92:
            w.append(jalr(rd, a, rng.randrange(-6, 7)))
        elif k < 0.95 and es:
            w += li(rng.randrange(1, 5), adresse(rng, gfx))             # change de pointeur
        elif k < 0.975:
            w.append(rng.randrange(65536))                              # un mot quelconque (souvent une instruction réservée)
        else:
            w.append(alu(rd, a, b, rng.randrange(8)))
    return w


def termine(rng, w):
    """Fin du programme : le plus souvent un saut en arrière (le programme tourne tant qu'on le laisse), parfois un Halt."""
    if rng.random() < 0.75 and len(w) < 250:
        return w + [bcc(0, -(len(w) + 1))]
    return w + [HALT_W]


def charge(c, w, org=0x1000):
    for i, x in enumerate(w):
        c.mem[org + i] = x & 0xFFFF
    c.pc = org


def registres(c, rng):
    """Mêmes valeurs aléatoires dans R1-R7 (cas limites compris)."""
    for r in range(1, 8):
        c.r[r] = rng.choice((0, 1, 0xFFFF, 0x8000, 0x7FFF, rng.randrange(65536), rng.randrange(65536)))
    c.Z, c.N, c.C, c.V = rng.randrange(2), rng.randrange(2), rng.randrange(2), rng.randrange(2)


# ---------------------------------------------------------------------------------------------------------------------------------
#  1. pur calcul
# ---------------------------------------------------------------------------------------------------------------------------------
def paire(timing, **kw):
    if timing == 'actuel':
        ref = IM1(**kw)
    else:
        ref = RefDurees(timing, **kw)
    # un dict = les durées seules (ni ISA v1.2, ni caches, ni code en SDRAM) : c'est ce que modélise RefDurees
    return ref, IM1Rapide(timing=dict(TIMINGS[timing]) if timing != 'actuel' else timing, **kw)


def serie_calcul(timing, n_prog, graine0):
    mauvais = []
    halt = steps = 0
    for s in range(n_prog):
        rng = random.Random(graine0 + s)
        ref, rap = paire(timing)
        w = termine(rng, programme(rng, rng.randrange(20, 90), es=False))
        rr = random.Random(graine0 * 7 + s)
        for c in (ref, rap):
            charge(c, w)
            registres(c, random.Random(graine0 * 7 + s))
        # mémoire de données identique
        for i in range(0x2000, 0x2000 + 0x200):
            v = rng.randrange(65536)
            ref.mem[i] = rap.mem[i] = v
        for k in range(300):
            ea, eb = pas(ref, ref.step), pas(rap, rap.step)
            steps += 1
            if ea != eb or etat(ref) != etat(rap):
                mauvais.append((timing, s, k, ea, eb, etat(ref), etat(rap)))
                break
            if ea:
                halt += 1
                break
        else:
            pass
        if not mauvais or mauvais[-1][1] != s:
            m = memoire(ref, rap)
            if m:
                mauvais.append((timing, s, 'mémoire', m))
    return mauvais, halt, steps


def serie_blocs(timing, n_prog, graine0):
    """Les mêmes programmes par blocs : run(max_instr, until_cycle) contre la boucle de step()."""
    mauvais = []
    for s in range(n_prog):
        rng = random.Random(graine0 + s)
        ref, rap = paire(timing)
        w = termine(rng, programme(rng, rng.randrange(20, 90), es=False))
        for c in (ref, rap):
            charge(c, w)
            registres(c, random.Random(graine0 * 3 + s))
        for k in range(8):
            mi = rng.choice((1, 2, 7, 50, 400, 3000))
            uc = ref.cycles + rng.choice((1, 2, 5, 30, 500, 10 ** 6, 1 << 40))
            ea = pas(ref, ref_run, ref, mi, uc)
            eb = pas(rap, rap.run, mi, uc)
            if ea != eb or etat(ref) != etat(rap) or memoire(ref, rap):
                mauvais.append((timing, s, k, mi, uc, ea, eb, memoire(ref, rap)))
                break
            if ea:
                break
    return mauvais


for tm, g0 in ((('actuel', 1000), ('nouveau', 2000), ('nouveau_saut2', 3000)) if veut(1) else ()):
    n = n_(200)
    mauvais, halt, steps = serie_calcul(tm, n, g0)
    check(f'1. calcul, instruction par instruction, durées « {tm} » : {n} programmes, {steps} instructions ({halt} finissent sur Halt), tout identique',
          not mauvais, str(mauvais[:2])[:600])
    mauvais = serie_blocs(tm, n_(100), g0 + 500)
    check(f'1. calcul, par blocs (run(max_instr, until_cycle)), durées « {tm} » : {n_(100)} programmes', not mauvais, str(mauvais[:2])[:600])

# ---------------------------------------------------------------------------------------------------------------------------------
#  2. E/S, fenêtres SDRAM, extension, watch, UART occupé
# ---------------------------------------------------------------------------------------------------------------------------------
def serie_es(n_prog, graine0):
    mauvais = []
    compte = dict(halt=0, exc=0, uart=0, sdram=0, watch=0, instr=0)
    for s in range(n_prog):
        rng = random.Random(graine0 + s)
        tm = rng.choice(('actuel', 'actuel', 'nouveau', 'nouveau_saut2'))
        kw = dict(sdram_wait=rng.choice((None, None, 0, 3)), sdram_fill=rng.choice((0, 0, 0xA5A5)),
                  sd_timing=rng.random() < 0.3)
        ref, rap = paire(tm, **kw)
        ubc = rng.choice((0, 0, 2190, 50))
        ref.uart_byte_cycles = rap.uart_byte_cycles = ubc
        w = termine(rng, programme(rng, rng.randrange(30, 120), es=True))
        for c in (ref, rap):
            charge(c, w)
            registres(c, random.Random(graine0 * 5 + s))
            for i in range(0x2000, 0x2000 + 400):
                c.mem[i] = (i * 2654435761) & 0xFFFF
        for i in range(0, 8):
            for c in (ref, rap):
                c.ext[i] = (i * 40503 + 17) & 0xFFFF
        if rng.random() < 0.5:
            c1 = rng.randrange(0x8000, 0x10000) if rng.random() < 0.4 else rng.randrange(0x1000, 0x8000)
            logs = ([], [])
            for c, lg in zip((ref, rap), logs):
                c.watch[c1] = lg.append
            compte['watch'] += 1
        else:
            logs = None
        if rng.random() < 0.3:                                    # des octets reçus et des touches
            for c in (ref, rap):
                c.uart_rx.extend(b'ab')
                c.touche(0x04, True)
                c.souris(3, -2, 1)
        blocs = rng.choice(([400], [1, 1, 1, 400], [37, 100, 250], [2000]))
        err = None
        for k, bl in enumerate(blocs):
            lim = bl if rng.random() < 0.7 else bl
            ea = pas(ref, ref_run, ref, lim)
            eb = pas(rap, rap.run, lim)
            if ea != eb or etat(ref) != etat(rap) or memoire(ref, rap) or (logs and logs[0] != logs[1]):
                err = (s, tm, k, ea, eb, [x for x in zip(etat(ref), etat(rap)) if x[0] != x[1]][:4], memoire(ref, rap), bool(logs))
                break
            if ea:
                compte['exc' if not ea[0] == 'Halt' else 'halt'] += 1
                break
        if err is None and memoire(ref, rap, sdram=True):
            err = (s, tm, 'sdram', memoire(ref, rap, sdram=True))
        if err:
            mauvais.append(err)
        compte['instr'] += ref.instr
        compte['uart'] += len(ref.uart_tx) > 0
        compte['sdram'] += ref.sdram is not None
    return mauvais, compte


n = n_(400)
mauvais, compte = serie_es(n, 5000) if veut(2) else ([], dict(halt=0, exc=0, uart=0, sdram=0, watch=0, instr=0))
check(f'2. E/S, fenêtres SDRAM, extension, watch, UART occupé : {n} programmes, {compte["instr"]} instructions (Halt : {compte["halt"]}, exception : {compte["exc"]}, '
      f'UART utilisé : {compte["uart"]}, SDRAM touchée : {compte["sdram"]}, watch : {compte["watch"]}), tout identique', not mauvais, str(mauvais[:2])[:700])


# ---------------------------------------------------------------------------------------------------------------------------------
#  3. carte graphique
# ---------------------------------------------------------------------------------------------------------------------------------
SURF = [(0, 64, 48), (0x1000, 64, 48), (0x4000, 80, 60), (0x8000, 128, 32)]
PUSH = [lw(4, 1, 0), sw(4, 2, 0), addi(1, 1, 1), addi(3, 3, -1), bcc(2, -5)]       # R1 : table, R2 : GFX_CMD, R3 : nombre de mots


def cartes(rng):
    kw = dict(etape=rng.choice((5, 6, 8, 9)), p720=rng.random() < 0.8, present=rng.random() < 0.9, vf_phase=rng.choice((0, 0, 1234)),
              rd_wait=rng.choice((12, 12, 5)), fifo_d=rng.choice((8, 8, 2)))
    if rng.random() < 0.15:
        kw['mirror'] = rng.randrange(8)
    if rng.random() < 0.1:
        kw['win'] = rng.random() < 0.5
    if rng.random() < 0.08:
        kw['mute'] = True
    if rng.random() < 0.08:
        kw['bad_every'] = rng.randrange(3, 9)
    if rng.random() < 0.06:
        kw['ad_stuck'] = {rng.randrange(8): rng.randrange(2)}
    if rng.random() < 0.06:
        kw['sd_dq_stuck'] = {rng.randrange(32): rng.randrange(2)}
    if rng.random() < 0.05:
        kw['sd_alias'] = 1 << rng.randrange(8, 22)
    if rng.random() < 0.1:
        kw['log'] = True
    return GfxCard(**kw), GfxCardRapide(**kw), kw


def serie_gfx(n_prog, graine0):
    mauvais = []
    compte = dict(cmd=0, instr=0, sautees=0, sent=0)
    for s in range(n_prog):
        rng = random.Random(graine0 + s)
        ga, gb, kw = cartes(rng)
        tm = rng.choice(('actuel', 'actuel', 'nouveau'))
        ref, rap = paire(tm)
        ref.gfx, rap.gfx = ga, gb
        mots = gm.liste_aleatoire(random.Random(graine0 * 3 + s), rng.randrange(8, 40), SURF, avec_swap=rng.random() < 0.3, avec_vbl=rng.random() < 0.3,
                                  avec_3d=rng.random() < 0.3, extremes=0, transp=kw['etape'] >= 9)
        bruit = programme(rng, rng.randrange(20, 70), es=True, gfx=True)
        cmds = (li(1, 0x2000) + li(2, 0xF0A3) + li(3, len(mots)) + PUSH) if rng.random() < 0.8 else []
        w = termine(rng, bruit[:10] + cmds + bruit[10:])
        for c in (ref, rap):
            charge(c, w)
            registres(c, random.Random(graine0 * 5 + s))
            for i, x in enumerate(mots):
                c.mem[0x2000 + i] = x
        err = None
        blocs = rng.choice(([3000], [1, 1, 1, 3000], [51, 500, 900, 2000]))
        for k, bl in enumerate(blocs):
            ea = pas(ref, ref_run, ref, bl)
            eb = pas(rap, rap.run, bl)
            d = meme_gfx(ga, gb)
            if ea != eb or etat(ref) != etat(rap) or memoire(ref, rap) or d or (ga.log or []) != (gb.log or []):
                err = (s, tm, k, ea, eb, [x for x in zip(etat(ref), etat(rap)) if x[0] != x[1]][:4], memoire(ref, rap), d, kw)
                break
            if ea:
                break
        if err is None:
            ga.settle(); gb.settle()
            d = meme_gfx(ga, gb, complet=True)
            if d or not np.array_equal(ecran(ga), ecran(gb)):
                err = (s, 'fin', d, kw)
        if err:
            mauvais.append(err)
        compte['cmd'] += ga.sent
        compte['instr'] += ref.instr
        compte['sautees'] += rap.instr_sautees
    return mauvais, compte


n = n_(150)
mauvais, compte = serie_gfx(n, 9000) if veut(3) else ([], dict(cmd=0, instr=0, sautees=0, sent=0))
check(f'3. carte graphique : {n} programmes, {compte["instr"]} instructions, {compte["cmd"]} paquets, {compte["sautees"]} instructions sautées par l\'attente, '
      'état de la carte, SDRAM de la carte et image identiques', not mauvais, str(mauvais[:2])[:900])


def serie_regs(n_prog, graine0):
    """Lectures de GFX_ID, STAT, FREE, VFRAME, CNT, au milieu de commandes (parfois coupées), moteur occupé ou non : valeurs et cycles identiques."""
    mauvais = []
    for s in range(n_prog):
        rng = random.Random(graine0 + s)
        kw = dict(etape=rng.choice((2, 4, 5, 8, 9)), vf_phase=rng.choice((0, 5000)), p720=rng.random() < 0.8)
        ga, gb = GfxCard(**kw), GfxCardRapide(**kw)
        mots = gm.liste_aleatoire(random.Random(graine0 + 7 * s), rng.randrange(3, 30), SURF, avec_swap=rng.random() < 0.5, avec_vbl=rng.random() < 0.3,
                                  avec_3d=False, extremes=0)
        lignes = ['.org 0x1000', ' LI R1, 0x2000', ' LI R2, 0xF0A3', ' LI R5, 0xF0A0', ' LI R4, 0x2800']
        pos, k = 0, 0
        while pos < len(mots) and k < 12:
            nm = rng.choice((1, 2, 3, 5, 9, 40))
            nm = min(nm, len(mots) - pos)
            lignes += [f' LI R3, {nm}', f'p{k}: LW R6, 0(R1)', ' SW R6, 0(R2)', ' ADDI R1, R1, 1', ' ADDI R3, R3, -1', f' BNE p{k}']
            for reg in rng.sample((0, 1, 2, 4, 6, 1, 2), rng.randrange(1, 5)):
                lignes += [f' LW R6, {reg}(R5)', f' SW R6, {reg}(R4)']
            lignes += [' ADDI R4, R4, 8']
            if rng.random() < 0.4:
                lignes += [' LI R3, %d' % rng.choice((3, 50, 800)), f'd{k}: ADDI R3, R3, -1', f' BNE d{k}']
            pos += nm
            k += 1
        lignes += [' .word 0xF000']
        mem = Asm('\n'.join(lignes)).assemble()
        tm = rng.choice(('actuel', 'nouveau'))
        ref, rap = paire(tm)
        ref.gfx, rap.gfx = ga, gb
        for c in (ref, rap):
            for a, w in mem.items():
                c.mem[a] = w
            for i, w in enumerate(mots):
                c.mem[0x2000 + i] = w
            c.pc = 0x1000
        t0 = rng.choice((0, 300_000))
        ref.cycles = rap.cycles = t0
        ea, eb = pas(ref, ref_run, ref), pas(rap, rap.run)
        d = meme_gfx(ga, gb)
        if ea != eb or etat(ref) != etat(rap) or memoire(ref, rap) or d:
            mauvais.append((s, kw, ea, eb, [x for x in zip(etat(ref), etat(rap)) if x[0] != x[1]][:3], memoire(ref, rap), d))
    return mauvais


n = n_(60)
mauvais = serie_regs(n, 31000) if veut(3) else []
check(f'3. lectures de GFX_ID / STAT / FREE / VFRAME / CNT entre des commandes (moteur occupé ou non, étapes 2 à 9) : {n} programmes, valeurs et cycles identiques',
      not mauvais, str(mauvais[:2])[:800])


# ---------------------------------------------------------------------------------------------------------------------------------
#  4. boucles d'attente
# ---------------------------------------------------------------------------------------------------------------------------------
def boucle_attente(rng):
    """Une petite source assembleur qui attend, rend (source, besoin_gfx)."""
    kind = rng.choice(['timer_chg', 'timer_ge', 'vf_chg', 'uart_rdy', 'uart_tx', 'sd_busy', 'deux', 'corps', 'cste', 'compteur', 'gfx_free', 'gfx_busy',
                       'gfx_vf', 'gfx_stat6', 'gfx_base', 'timer_corps2', 'clavier', 'dsk'])
    c = rng.choice((0, 0, 1, 2, 3))
    nop = '\n  NOP' * c
    pre = ''
    gfx = False
    if kind == 'timer_chg':
        corps = f'''  LI R5, 0xF020
  LW R1, 0(R5)
w: LW R2, 0(R5){nop}
  SUB R0, R2, R1
  BEQ w'''
    elif kind == 'timer_ge':
        t = rng.randrange(1, 4)
        corps = f'''  LI R5, 0xF020
  LW R1, 0(R5)
  ADDI R1, R1, {t}
w: LW R2, 0(R5){nop}
  SUB R0, R2, R1
  BLTU w'''
    elif kind == 'vf_chg':
        corps = f'''  LI R5, 0xF014
  LW R1, 0(R5)
w: LW R2, 0(R5){nop}
  SUB R0, R2, R1
  BEQ w'''
    elif kind == 'uart_rdy':
        corps = f'''  LI R5, 0xF040
  LI R6, 0xF041
  LLI R3, 0x41
  SW R3, 0(R6)
  LLI R4, 2
w: LW R2, 0(R5){nop}
  AND R0, R2, R4
  BEQ w
  SW R3, 0(R6)
w2: LW R2, 0(R5)
  AND R0, R2, R4
  BEQ w2'''
        pre = 'uart'
    elif kind == 'uart_tx':
        corps = '''  LI R5, 0xF040
  LI R6, 0xF041
  LLI R3, 0x30
  LLI R4, 2
  LLI R7, 6
n1: SW R3, 0(R6)
w: LW R2, 0(R5)
  AND R0, R2, R4
  BEQ w
  ADDI R3, R3, 1
  ADDI R7, R7, -1
  BNE n1'''
        pre = 'uart'
    elif kind == 'sd_busy':
        corps = f'''  LI R5, 0xF052
  LI R6, 0xF051
  LLI R3, 0xFF
  SW R3, 0(R6)
w: LW R2, 0(R5){nop}
  ADD R0, R2, R0
  BNE w'''
        pre = 'sd'
    elif kind == 'deux':
        corps = f'''  LI R5, 0xF020
  LI R6, 0xF014
  LW R1, 0(R5)
  LW R3, 0(R6)
w: LW R2, 0(R5)
  LW R4, 0(R6){nop}
  SUB R0, R2, R1
  BNE out
  SUB R0, R4, R3
  BEQ w
out: NOP'''
    elif kind == 'corps':
        corps = f'''  LI R5, 0xF020
  LLI R6, 0
  LW R1, 0(R5)
w: LW R2, 0(R5)
  ADD R6, R6, R6
  SLL R4, R6, R6{nop}
  SUB R0, R2, R1
  BEQ w'''
    elif kind == 'cste':
        corps = f'''  LI R5, 0xF062
  LI R6, 0xF060
  LLI R3, 3
  SW R3, 0(R6)
  LLI R4, 200
w: LW R2, 0(R5){nop}
  LW R1, 0(R6)
  ADDI R4, R4, -1
  BNE w'''
    elif kind == 'compteur':
        corps = f'''  LI R5, 0xF020
  LW R1, 0(R5)
  LI R6, 3000
w: LW R2, 0(R5)
  ADDI R6, R6, -1
  BEQ out
  SUB R0, R2, R1
  BEQ w
out: NOP'''
    elif kind == 'clavier':
        corps = f'''  LI R5, 0xF000
  LI R6, 0xF020
  LW R1, 0(R6)
  ADDI R1, R1, 2
w: LW R2, 0(R5){nop}
  LW R3, 0(R6)
  SUB R0, R3, R1
  BLTU w'''
    elif kind == 'dsk':
        corps = f'''  LI R5, 0xF081
  LI R6, 0xF020
  LW R1, 0(R6)
  ADDI R1, R1, 2
w: LW R2, 0(R5){nop}
  LW R3, 0(R6)
  SUB R0, R3, R1
  BLTU w'''
        pre = 'dsk'
    elif kind == 'timer_corps2':
        corps = f'''  LI R5, 0xF020
  LW R1, 0(R5)
  LLI R6, 0
w: LW R2, 0(R5)
  SW R6, 0x10(R5)
  SUB R0, R2, R1
  BEQ w'''
    else:
        gfx = True
        if kind == 'gfx_free':
            corps = f'''  LI R5, 0xF0A2
  LI R6, 1024
w: LW R2, 0(R5){nop}
  SUB R0, R2, R6
  BNE w'''
        elif kind == 'gfx_busy':
            corps = f'''  LI R5, 0xF0A1
w: LW R2, 0(R5){nop}
  LLI R3, 6
  AND R0, R2, R3
  BNE w'''
        elif kind == 'gfx_vf':
            corps = f'''  LI R5, 0xF0A4
  LW R1, 0(R5)
w: LW R2, 0(R5){nop}
  SUB R0, R2, R1
  BEQ w'''
        elif kind == 'gfx_stat6':
            corps = f'''  LI R5, 0xF0A1
  LLI R3, 0x40
w: LW R2, 0(R5){nop}
  AND R0, R2, R3
  BEQ w
w2: LW R2, 0(R5)
  AND R0, R2, R3
  BNE w2'''
        else:
            corps = f'''  LI R5, 0xF0AA
  LW R1, 0(R5)
w: LW R2, 0(R5){nop}
  SUB R0, R2, R1
  BEQ w'''
    if gfx:
        corps = '''  LI R1, 0x2000
  LI R2, 0xF0A3
  LI R3, NMOTS
p: LW R4, 0(R1)
  SW R4, 0(R2)
  ADDI R1, R1, 1
  ADDI R3, R3, -1
  BNE p
''' + corps
    src = '.org 0x1000\n' + corps + '\n  LI R7, 0x2F00\n  SW R5, 0(R7)\n  SW R2, 1(R7)\n  SW R1, 2(R7)\n  .word 0xF000\n'
    return src, gfx, pre


def serie_attente(n_prog, graine0):
    mauvais = []
    compte = dict(sautees=0, instr=0, avec_saut=0)
    modeles = {}
    for s in range(n_prog):
        rng = random.Random(graine0 + s)
        src, gfx, pre = boucle_attente(rng)
        tm = rng.choice(('actuel', 'actuel', 'nouveau', 'nouveau_saut2'))
        ref, rap = paire(tm)
        mots = []
        if gfx:
            ga, gb, kw = None, None, None
            kw = dict(etape=rng.choice((5, 8, 9)), vf_phase=rng.choice((0, 777)), p720=rng.random() < 0.85)
            if rng.random() < 0.1:
                kw['moteur'] = False
            ga, gb = GfxCard(**kw), GfxCardRapide(**kw)
            ref.gfx, rap.gfx = ga, gb
            mots = gm.liste_aleatoire(random.Random(graine0 * 3 + s), rng.randrange(3, 14), SURF, avec_swap=rng.random() < 0.5, avec_vbl=rng.random() < 0.4,
                                      avec_3d=False, extremes=0)
            src = src.replace('NMOTS', str(len(mots)))
        mem = Asm(src).assemble()
        for c in (ref, rap):
            for a, x in mem.items():
                c.mem[a] = x
            c.pc = 0x1000
            for i, x in enumerate(mots):
                c.mem[0x2000 + i] = x
            if pre == 'uart':
                c.uart_byte_cycles = rng.choice((2190, 219, 40_000)) if c is ref else c.uart_byte_cycles
        if pre == 'uart':
            rap.uart_byte_cycles = ref.uart_byte_cycles
        if pre == 'sd':
            ref.sd_timing = rap.sd_timing = True
            ref.sd_fast = rap.sd_fast = 0
        if pre == 'dsk':
            img = bytearray(512 * 64)
            ref.key, rap.key = DiskKey(img, latency=rng.choice((3000, 100_000))), DiskKey(img, latency=rng.choice((3000, 100_000)))
            ref.key.latency = rap.key.latency
        if rng.random() < 0.3:
            ref.clk_hz = rap.clk_hz = 25_200_000 + rng.choice((0, 1000, 12345))
        # d'abord ce que le moniteur ferait d'un temps déjà écoulé
        t0 = rng.choice((0, 0, 100, 380_000, 1_000_000))
        ref.cycles = rap.cycles = t0
        budget = rng.choice((200_000, 3_000_000))
        err = None
        for k in range(rng.choice((1, 3))):
            lim = rng.choice((budget, 50_000, 777))
            uc = ref.cycles + rng.choice((1 << 40, 100_000, 3_000_000, 12345))
            ea = pas(ref, ref_run, ref, lim, uc)
            eb = pas(rap, rap.run, lim, uc)
            d = meme_gfx(ga, gb) if gfx else []
            if ea != eb or etat(ref) != etat(rap) or memoire(ref, rap) or d:
                err = (s, tm, k, src.split('\n')[1:6], ea, eb, [x for x in zip(etat(ref), etat(rap)) if x[0] != x[1]][:4], memoire(ref, rap), d)
                break
            if ea:
                break
        if err is None and gfx:
            ga.settle(); gb.settle()
            d = meme_gfx(ga, gb, complet=False)
            if d:
                err = (s, 'fin', d)
        if err:
            mauvais.append(err)
        compte['sautees'] += rap.instr_sautees
        compte['instr'] += ref.instr
        compte['avec_saut'] += rap.instr_sautees > 0
    return mauvais, compte


n = n_(150)
mauvais, compte = serie_attente(n, 20000)
check(f'4. boucles d\'attente : {n} programmes, {compte["instr"]} instructions dont {compte["sautees"]} sautées d\'un coup ({compte["avec_saut"]} programmes ont sauté), '
      'tout identique à l\'exécution tour par tour', not mauvais, str(mauvais[:2])[:1200])
check('4. les attentes sont bien sautées (au moins 40 % des programmes et 90 % des instructions)', n < 20 or (compte['avec_saut'] >= 0.4 * n and compte['sautees'] > 0.9 * compte['instr']),
      str(compte))


def serie_fin_fractionnaire(n):
    """Attendre une place dans la FIFO (GFX_FREE, comme place() d'Irchystem) avec tous les décalages : une commande de la carte finit entre deux
    cycles du CPU (cur_end = 6574981,88) et la lecture tombe parfois sur le cycle d'avant (6574981). Ce changement tout proche ne doit pas être oublié."""
    mauvais, sautees = [], 0
    for s in range(n):
        src = '.org 0x1000\n' + 'ADDI R1,R1,1\n' * (s % 40) + 'LI R5,0xF0A0\nLLI R4,%d\nLLI R3,0\n' % (3 + s // 40 % 5)
        src += 'env: LI R2,0x0400\nSW R2,3(R5)\nSW R3,3(R5)\nSW R3,3(R5)\nLI R2,%d\nSW R2,3(R5)\nSW R4,3(R5)\nSW R4,3(R5)\n' % (600 + s % 7)
        src += 'ADDI R4,R4,-1\nBNE env\nLI R4,1024\natt: LW R2,2(R5)\nCMP R2,R4\nBNE att\nHALT\n'
        ref, rap = paire('nouveau')
        ref.gfx, rap.gfx = GfxCard(etape=9), GfxCardRapide(etape=9)
        for c in (ref, rap):
            for a, x in Asm(src).assemble().items():
                c.mem[a] = x
            c.pc = 0x1000
            c.cycles = 1_000_000
        ea, eb = pas(ref, ref_run, ref, 60_000), pas(rap, rap.run, 60_000)
        sautees += rap.instr_sautees
        if ea != eb or not ea or etat(ref) != etat(rap):
            mauvais.append((s, ea, eb, ref.cycles, rap.cycles))
    return mauvais, sautees


n = n_(200)
mauvais, sautees = serie_fin_fractionnaire(n)
check(f'4. attente de GFX_FREE, fin de commande entre deux cycles : {n} décalages, {sautees} instructions sautées, tout identique', not mauvais and sautees > 0,
      f'{len(mauvais)} faux : {mauvais[:3]}')


# ---------------------------------------------------------------------------------------------------------------------------------
#  5. les listes de commandes 2D
# ---------------------------------------------------------------------------------------------------------------------------------
def serie_2d(n_listes, graine0):
    mauvais = []
    pix = 0
    for s in range(n_listes):
        rng = random.Random(graine0 + s)
        ext = 0.04 if s % 12 == 0 else 0
        mots = gm.liste_aleatoire(rng, rng.randrange(10, 60), SURF, avec_swap=False, avec_vbl=False, avec_3d=(s % 3 == 0), extremes=ext, transp=(s % 2 == 0))
        kw = dict(etape=9 if s % 2 == 0 else 6)
        a, b = GfxCard(**kw), GfxCardRapide(**kw)
        t = 1000
        for i in range(0, len(mots), 400):
            for w in mots[i:i + 400]:
                for c in (a, b):
                    c.arrive = t
                    c.cmd_push(w)
                t += rng.choice((1, 3, 40))
            a.settle()
            b.settle()
        n = (1 << 22) if ext else 0xA000
        ma, mb = sdram_gfx(a, n), sdram_gfx(b, n)
        ok = ((ma == mb).all() and a.model.compteurs == b.model.compteurs and a.model.acces == b.model.acces and a.eng_t == b.eng_t and a.cur_end == b.cur_end
              and a.pix == b.pix and a._pixfrac == b._pixfrac and a.cerr == b.cerr and a.lost == b.lost)
        pix += a.model.compteurs['pix']
        if not ok:
            mauvais.append((s, int((ma != mb).sum()), a.model.compteurs, b.model.compteurs, a.eng_t, b.eng_t))
    return mauvais, pix


n = n_(60)
mauvais, pix = serie_2d(n, 40000)
check(f'5. commandes 2D en C (CLEAR, FILL_RECT, LINE, BLIT, KEY, moyenne 50 %) : {n} listes, {pix} mots de pixels écrits, SDRAM, GFX_PIX, compteurs, temps estimé identiques '
      'à gfx_model.Moteur', not mauvais, str(mauvais[:2])[:600])

# la carte rapide sans défaut : même SDRAM de départ que la carte de référence (motif de l'auto-test), partout
ga, gb = GfxCard(), GfxCardRapide()
ok = True
for pg in random.Random(5).sample(range(1024), 40):
    ok = ok and ga.sdram_read(pg * 4096, 4096) == gb.sdram_read(pg * 4096, 4096)
check('5. le motif de l\'auto-test dans la SDRAM plate = celui de la référence (40 pages), et après un nouvel auto-test (motif inversé)',
      ok and (lambda: (ga.selftest(), gb.selftest(), all(ga.sdram_read(pg * 4096, 4096) == gb.sdram_read(pg * 4096, 4096) for pg in (0, 1, 777, 1023)))[-1])())

# ---------------------------------------------------------------------------------------------------------------------------------
#  6. les programmes réels
# ---------------------------------------------------------------------------------------------------------------------------------
def comparer(ref, rap, nom, gfx=None, sdram=False):
    d = []
    if etat(ref) != etat(rap):
        d.append([x for x in zip(etat(ref), etat(rap)) if x[0] != x[1]][:4])
    m = memoire(ref, rap, sdram)
    if m:
        d.append(m)
    if gfx:
        d += meme_gfx(*gfx)
    return d


# ---- le moniteur : ls, run MULDIV.IMX ----
import fs_test_util as F
img = os.path.join(BUILD, 'rapide.img')
F.make_image(img, 40, 1, {n_: open(os.path.join('exemples', n_), 'rb').read() for n_ in ('MULDIV.IMX', 'CUBE.IMX')})
sec = F.load_card(img)
for tm in ('actuel', 'nouveau'):
    cr, cp = SDCard(sec), SDCard(sec)
    if tm == 'actuel':
        sa = Session('monitor_uart.hex', cr)
    else:
        sa = Session.__new__(Session)
        sa.cpu = RefDurees(tm, cr)
        sa.card, sa.symbols = cr, {}
        sa.cpu.load_hex('monitor_uart.hex')
        sa.cpu.load_ext_hex('monitor_ext.hex')
        sa.wait_prompt()
    sb = SessionRapide('monitor_uart.hex', cp, timing=dict(TIMINGS[tm]) if tm != 'actuel' else tm)
    d = comparer(sa.cpu, sb.cpu, 'démarrage')
    oa = [sa.line('ls'), sa.line('run MULDIV.IMX')]
    ob = [sb.line('ls'), sb.line('run MULDIV.IMX')]
    d += comparer(sa.cpu, sb.cpu, 'moniteur')
    check(f'6. moniteur « ls » puis « run MULDIV.IMX » (durées « {tm} », {sa.cpu.instr} instructions, {sa.cpu.cycles} cycles) : même texte, mêmes cycles, mêmes registres',
          oa == ob and not d and 'RESULTAT : OK' in oa[1], str((d, oa[1][-100:], ob[1][-100:])))
    check('6. la carte SD vue par les deux : mêmes secteurs lus', cr.log == cp.log, str((len(cr.log), len(cp.log))))

# ---- cube.asm (UART à 115 200 bauds : attentes de l'UART) ----
cube = Asm(asmpp.expand(open('exemples/cube.asm', encoding='utf-8').read())).assemble()
for tm in ('actuel', 'nouveau'):
    sa = Session('monitor_uart.hex', None) if tm == 'actuel' else None
    if tm != 'actuel':
        sa = Session.__new__(Session)
        sa.cpu = RefDurees(tm)
        sa.card, sa.symbols = None, {}
        sa.cpu.load_hex('monitor_uart.hex')
        sa.cpu.load_ext_hex('monitor_ext.hex')
        sa.wait_prompt()
    sb = SessionRapide('monitor_uart.hex', None, timing=dict(TIMINGS[tm]) if tm != 'actuel' else tm)
    for s_ in (sa, sb):
        c = s_.cpu
        c.uart_byte_cycles = 2190
        for a, w in cube.items():
            c.mem[a] = w & 0xFFFF
        c.uart_rx.extend(b'g 1000\r')
    d = []
    for k in range(6):
        ref_run(sa.cpu, 400_000)
        sb.cpu.run(400_000)
        d += comparer(sa.cpu, sb.cpu, f'cube bloc {k}', sdram=False)
        if d:
            break
    check(f'6. cube.asm sous le moniteur (durées « {tm} », UART à 115 200 bauds) : 2,4 M instructions, état identique après chaque bloc ({sb.cpu.instr_sautees} instructions sautées)',
          not d, str(d)[:400])

# ---- gfx_2d.asm ----
import re
txt = open('exemples/gfx_2d.asm', encoding='utf-8').read()
court = re.sub(r'^\.equ NFR,\s+300 ', '.equ NFR,     6 ', txt, flags=re.M)
court = re.sub(r'^\.equ TSHOW,\s+120 ', '.equ TSHOW,   2 ', court, flags=re.M)
SRC2 = os.path.join(BUILD, 'rapide_gfx_2d.asm')
open(SRC2, 'w', encoding='utf-8').write(court)
d2, ORG2, _ = mkimx.build(SRC2)
W2 = [int.from_bytes(d2[i:i + 2], 'big') for i in range(2, len(d2), 2)]
for p720 in (True, False):
    ga, gb = GfxCard(p720=p720), GfxCardRapide(p720=p720)
    sa, sb = Session('monitor_uart.hex', None, gfx=ga), SessionRapide('monitor_uart.hex', None, gfx=gb)
    for s_ in (sa, sb):
        for i, w in enumerate(W2):
            s_.cpu.mem[ORG2 + i] = w
        s_.cpu.uart_rx.extend(b'g 1100\r')
    d = []
    t_ref = time.time()
    for k in range(40):
        ref_run(sa.cpu, 250_000)
        t_ref2 = time.time()
        sb.cpu.run(250_000)
        d += comparer(sa.cpu, sb.cpu, 'gfx_2d', gfx=(ga, gb))
        if d or bytes(sa.cpu.uart_tx).endswith(b'> ') and k > 2:
            break
        if k == 12:
            for s_ in (sa, sb):
                s_.cpu.uart_rx.append(ord('x'))
    ga.settle(); gb.settle()
    d += meme_gfx(ga, gb, complet=True)
    ok_img = np.array_equal(ecran(ga, sa.cpu.cycles), ecran(gb, sb.cpu.cycles))
    check(f'6. gfx_2d.asm ({"720p" if p720 else "480p"}) sur la carte graphique : état, SDRAM de la carte, image de l\'écran identiques ({sa.cpu.instr} instructions, '
          f'{sb.cpu.instr_sautees} sautées)', not d and ok_img and b'RESULTAT' in bytes(sa.cpu.uart_tx), str((d, bytes(sa.cpu.uart_tx)[-200:])[:500]))

# ---- souris.asm : souris et touches jouées à des cycles donnés ----
SRC3 = os.path.join('exemples', 'souris.asm')
d3, ORG3, _ = mkimx.build(SRC3)
W3 = [int.from_bytes(d3[i:i + 2], 'big') for i in range(2, len(d3), 2)]
ga, gb = GfxCard(), GfxCardRapide()
sa, sb = Session('monitor_uart.hex', None, gfx=ga), SessionRapide('monitor_uart.hex', None, gfx=gb)
for s_ in (sa, sb):
    for i, w in enumerate(W3):
        s_.cpu.mem[ORG3 + i] = w
    s_.cpu.uart_rx.extend(b'g 1100\r')
PAS3 = [(5, 3, 0), (-20, 40, 0), (100, -7, 1), (30, 30, 1), (-60, 90, 1), (10, 10, 0), (127, 127, 0), (-128, -128, 0), (0, 0, 2), (3, 3, 0)]
d = []
rng = random.Random(77)
t = sa.cpu.cycles
fin = False
for k in range(60):
    t += rng.choice((90_000, 420_000, 420_000, 1_000_000))
    ref_run(sa.cpu, 1 << 60, t)
    sb.cpu.run(1 << 60, t)
    d += comparer(sa.cpu, sb.cpu, f'souris {k}', gfx=(ga, gb))
    if d:
        break
    for s_ in (sa, sb):
        c = s_.cpu
        if k < len(PAS3):
            c.souris(*PAS3[k])
        if k == 20:
            c.touche(0x04, True); c.touche(0xE1, True)
        if k == 25:
            c.touche(0x04, False)
        if k == 58:
            c.touche(0x29, True)
ga.settle(); gb.settle()
d += meme_gfx(ga, gb, complet=True)
check(f'6. souris.asm (souris et touches jouées à des cycles quelconques) : {sa.cpu.instr} instructions, {sb.cpu.instr_sautees} sautées, état et SDRAM de la carte identiques après chaque pas, '
      'écran identique', not d and np.array_equal(ecran(ga, sa.cpu.cycles), ecran(gb, sb.cpu.cycles)), str(d)[:500])

# ---------------------------------------------------------------------------------------------------------------------------------
#  7. l'interface
# ---------------------------------------------------------------------------------------------------------------------------------
c = IM1Rapide()
charge(c, [alu(1, 0, 0, 0), HALT_W])
c.step()
check('7. history, instr, cycles, pc : comme IM1 après un pas', c.history == [0x1000] and c.instr == 1 and c.cycles == 3 and c.pc == 0x1001)
e = pas(c, c.step)
check('7. instruction réservée : Halt « HALT/instruction réservée F000 à 1001 », halted, cycles + 3, puis Halt « HALT à 1001 »',
      e == ('Halt', 'HALT/instruction réservée F000 à 1001') and c.halted and c.instr == 2 and c.cycles == 6 and pas(c, c.step) == ('Halt', 'HALT à 1001'), str(e))
c = IM1Rapide()
log = []
c.watch[0x1800] = log.append
charge(c, li(1, 0x1800) + li(2, 0x1234) + [sw(2, 1, 0), HALT_W])
pas(c, c.run)
check('7. watch : le rappel reçoit la valeur, l\'écriture a lieu, del retire la surveillance', log == [0x1234] and c.mem[0x1800] == 0x1234, str(log))
del c.watch[0x1800]
check('7. watch : table vide après del', not c.watch and not any(c._watch_tab))
c = IM1Rapide()
charge(c, [addi(1, 1, 1), bcc(0, -2)])
c.run(10)
check('7. run(10) : exactement 10 instructions', c.instr == 10 and c.cycles == 30)
c.run(1 << 60, 1000)
check('7. run(…, until_cycle) : s\'arrête à la première instruction qui atteint la limite', c.cycles >= 1000 and c.cycles - 3 < 1000, str(c.cycles))
c.timing = 'nouveau'
c0 = c.cycles
c.run(10)
check('7. changer de timing en cours de route : « nouveau » 1 cycle par instruction ALU et branche', c.cycles - c0 == 10, str(c.cycles - c0))
try:
    c.timing = dict(alu=0)
    check('7. durée de 0 cycle refusée', False)
except ValueError:
    check('7. durée de 0 cycle refusée', True)
c = IM1Rapide()
c.r = [0, 1, 2, 3, 4, 5, 6, 7]
c.bank = [5, 6]
check('7. r et bank : affectation par liste, lecture par index et tranche', list(c.r) == [0, 1, 2, 3, 4, 5, 6, 7] and c.r[1:3] == [1, 2] and list(c.bank) == [5, 6])
# step() contre run(1) : l'attente active ne saute rien en pas à pas
src = '.org 0x1000\n LI R5, 0xF020\n LW R1, 0(R5)\nw: LW R2, 0(R5)\n SUB R0, R2, R1\n BEQ w\n .word 0xF000\n'
mem = Asm(src).assemble()
a, b = IM1Rapide(), IM1Rapide()
for x in (a, b):
    for ad, w in mem.items():
        x.mem[ad] = w
    x.pc = 0x1000
for _ in range(3000):
    a.step()
b.run(3000)
check('7. step() ×3000 = run(3000) (cycles, instructions, registres) et aucune attente sautée au pas à pas', etat(a) == etat(b) and a.instr_sautees == 0, str((etat(a), etat(b))))
e = pas(b, b.run, 50_000)
check('7. run() saute les tours de la boucle d\'attente du TIMER_MS (instr_sautees > 0), la boucle finit à la milliseconde suivante puis Halt',
      e and e[0] == 'Halt' and b.instr_sautees > 1000 and b.cycles >= 25200, str((e, b.instr_sautees, b.cycles)))
c1, c2 = IM1Rapide(), IM1Rapide()
for x in (c1, c2):
    for ad, w in mem.items():
        x.mem[ad] = w
    x.pc = 0x1000
c2.idle_actif = False
pas(c1, c1.run, 50_000)
pas(c2, c2.run, 50_000)
check('7. idle_actif = False : aucun saut, et même résultat final qu\'avec les sauts', c2.instr_sautees == 0 and etat(c1) == etat(c2), str((etat(c1), etat(c2))))


# la SDRAM vaut None tant que rien n'y est écrit ; == avec une liste ; une carte « mutante » (méthode de GfxCard remplacée) n'est pas contournée par le C
c = IM1Rapide(sdram_fill=0x1234)
check('7. sdram : None avant toute écriture (comme IM1), lecture = sdram_fill, puis la zone de 4 M mots', c.sdram is None and c.sdram_get(77) == 0x1234)
c.sdram_set(5, 9)
check('7. sdram : allouée par la première écriture, contenu gardé', c.sdram is not None and c.sdram[5] == 9 and c.sdram[6] == 0x1234 and len(c.sdram) == 1 << 22)
check('7. mem, vram, attr, ext : == avec une liste, len, tranches', c.mem == [0] * 0x8000 and c.mem != [1] * 0x8000 and len(c.vram) == 0xC00 and c.attr[0:2] == [0, 0])


class SansCnt:
    def _card_read(self, a):
        self.cnt = (self.cnt - 1) & 0xFFFF
        return super()._card_read(a)


class CarteMutanteRef(SansCnt, GfxCard):
    pass


class CarteMutanteRapide(SansCnt, GfxCardRapide):
    pass


prog_cnt = Asm('''.org 0x1000
 LI R5, 0xF0A6
 LLI R3, 20
l: LW R1, 0(R5)
 LW R2, 0(R5)
 ADDI R3, R3, -1
 BNE l
 LI R4, 0x2000
 SW R1, 0(R4)
 SW R2, 1(R4)
 .word 0xF000
''').assemble()
res = []
for cl, cp in ((GfxCard, IM1), (CarteMutanteRef, IM1), (GfxCardRapide, IM1Rapide), (CarteMutanteRapide, IM1Rapide)):
    c = cp()
    c.gfx = cl()
    for ad, w in prog_cnt.items():
        c.mem[ad] = w
    c.pc = 0x1000
    pas(c, ref_run if cp is IM1 else c.run, *((c,) if cp is IM1 else ()))
    res.append((c.mem[0x2000], c.mem[0x2001], c.cycles, c.gfx.cnt))
check('7. carte « mutante » (_card_read remplacée) : le cœur en C ne la contourne pas, mêmes valeurs lues que la référence', res[0] == res[2] and res[1] == res[3] and res[0] != res[1], str(res))

# ---------------------------------------------------------------------------------------------------------------------------------
#  8. la fenêtre : le cœur en C par défaut, --reference pour l'ancien ; mêmes images (le texte par-dessus est fait en C d'un côté, en numpy de l'autre)
# ---------------------------------------------------------------------------------------------------------------------------------
import im1fenetre as FEN
mr, mc = FEN.Machine('exemples/souris.asm', reference=True), FEN.Machine('exemples/souris.asm')
check('8. Machine : le cœur en C par défaut, la carte rapide avec ; reference=True : im1emu.IM1 et GfxCard',
      isinstance(mc.cpu, IM1Rapide) and isinstance(mc.gfx, GfxCardRapide) and type(mr.cpu) is IM1 and type(mr.gfx) is GfxCard)
diff = []
horloge = mc.c0
for k, (dx, dy, b) in enumerate([(0, 0, 0), (50, 20, 0), (30, 10, 1), (-10, 40, 1), (5, 5, 0), (0, 0, 2), (100, 100, 0)]):
    horloge += 25_200_000 // 20
    for m in (mr, mc):
        m.avancer_jusqu_a(horloge)
        m.cpu.souris(dx, dy, b)
        if k == 3:
            m.cpu.touche(0x04, True)
    for m in (mr, mc):
        m.avancer_jusqu_a(horloge + 25_200_000 // 20 - 1000)
    ia, ib = FEN.image_ecran(mr.gfx, mr.cpu.cycles), FEN.image_ecran(mc.gfx, mc.cpu.cycles)
    if mr.cpu.cycles != mc.cpu.cycles or not np.array_equal(ia.rvb(), ib.rvb()):
        diff.append((k, mr.cpu.cycles, mc.cpu.cycles, ia.fmt, ib.fmt))
        break
check('8. souris.asm dans la fenêtre : mêmes cycles et mêmes images (RVB 1280 × 720, texte par-dessus) avec --reference et par défaut', not diff, str(diff))
# le texte par-dessus en C contre numpy, curseur allumé/éteint, palette programmable
ok = True
g = mr.gfx
rng = random.Random(3)
for k in range(6):
    vram = [rng.randrange(65536) for _ in range(2400)]
    vreg = [rng.choice((0, 5, 79, 2399)), rng.choice((0, 1, 3)), rng.choice((0, 8)), 0, 0, 0, 0, 0]
    pal = [rng.randrange(4096) for _ in range(16)]
    cyc = rng.randrange(10 ** 7)
    g.vram[:] = vram
    masque, encre = FEN.texte_par_dessus(g, cyc, vreg, pal)
    out = np.random.default_rng(k).integers(0, 65536, (720, 1280), dtype=np.uint16)
    attendu = np.where(masque[:, :, None], encre, FEN.lut565()[out])
    cc = vreg[1]
    cur = bool(cc & 1 and (not cc & 2 or (g.frame(cyc) >> 5) & 1) and vreg[0] < 2400)
    pal24 = np.array([((c >> 16) & 255, (c >> 8) & 255, c & 255) for c in gm.palette24((vreg[2] >> 3) & 1, pal)], dtype=np.uint8)
    ok = ok and np.array_equal(attendu, R.compose(out, vram, g.font, pal24, cur, vreg[0]))
check('8. R.compose (texte par-dessus en C) = texte_par_dessus + lut565 (numpy), 6 tirages avec curseur et palettes', ok)

# ---------------------------------------------------------------------------------------------------------------------------------
#  9. ISA v1.2 (LWX, SWX, SLLI, SRLI, SRAI), caches, code dans la SDRAM : im1emu.IM1(timing='nouveau') contre IM1Rapide(timing='nouveau')
# ---------------------------------------------------------------------------------------------------------------------------------
def lwx(rd, a, b):
    return (0xD << 12) | (rd << 9) | (a << 6) | (b << 3) | 0


def swx(rs, a, b):
    return (0xD << 12) | (rs << 9) | (a << 6) | (b << 3) | 1


def decal(rd, a, fn, n):
    return (0xE << 12) | (rd << 9) | (a << 6) | (fn << 4) | (n & 15)


def slli(rd, a, n):
    return decal(rd, a, 0, n)


def srli(rd, a, n):
    return decal(rd, a, 1, n)


def srai(rd, a, n):
    return decal(rd, a, 2, n)


def etat9(c):
    return etat(c) + (tuple(c.ic_tag), tuple(c.dc_tag), c.wb_until)


def adresse9(rng):
    r = rng.random()
    if r < 0.30:
        return 0xA000 + rng.randrange(80)                      # peu de lignes : les lectures reviennent sur les mêmes
    if r < 0.45:
        return 0xC000 + rng.randrange(80)
    if r < 0.60:
        return rng.choice((0xA000, 0xC000)) + rng.randrange(0, 0x2000, 8) + rng.randrange(3)   # des lignes qui se disputent la même place
    if r < 0.68:
        return 0xA000 + rng.randrange(0x4000)
    if r < 0.88:
        return rng.randrange(0x1800, 0x7000)
    if r < 0.93:
        return 0xF060 + rng.randrange(2)                       # BANK0, BANK1 : le programme change de banque
    if r < 0.96:
        return rng.choice((0xFFFF, 0xFFF0, 0x9FF0, 0xDFFF, 0xDFF8, 0xBFFF))
    return 0xE000 + rng.randrange(0x1000)                       # fenêtre de la carte graphique : pas de cache


def programme9(rng, n, org_sdram):
    w = []
    for r in (1, 2, 3, 4):
        w += li(r, adresse9(rng))
    for r in (5, 6):
        w += li(r, rng.randrange(65536))
    while len(w) < n:
        k = rng.random()
        rd, a, b = rng.randrange(8), rng.randrange(8), rng.randrange(8)
        p = rng.randrange(1, 5)
        if k < 0.12:
            w.append(alu(rd, a, b, rng.randrange(8)))
        elif k < 0.19:
            w.append(addi(rd, a, rng.choice((rng.randrange(64), rng.randrange(-3, 4)))))
        elif k < 0.30:
            w.append(lw(rd, p, rng.choice((0, 0, 1, rng.randrange(-32, 32)))))
        elif k < 0.39:
            w.append(sw(rng.randrange(8), p, rng.choice((0, 0, 1, rng.randrange(-32, 32)))))
        elif k < 0.50:
            w.append(lwx(rd, rng.choice((p, a)), rng.choice((5, 6, rng.randrange(8)))))
        elif k < 0.58:
            w.append(swx(rng.randrange(8), rng.choice((p, a)), rng.choice((5, 6, rng.randrange(8)))))
        elif k < 0.69:
            w.append(decal(rd, a, rng.randrange(3) if rng.random() < 0.99 else 3, rng.randrange(16)))
        elif k < 0.74:
            w.append(lli(rd, rng.randrange(256)))
        elif k < 0.76:
            w.append(lui(rd, rng.randrange(256)))
        elif k < 0.80:
            w.append(muldiv(rd, a, b, rng.choice((0, 1, 2, 4, 5, 6, 7))))
        elif k < 0.89:
            w.append(bcc(rng.randrange(8), rng.randrange(-8, 9)))
        elif k < 0.91:
            w.append(jal(rng.randrange(-10, 11)))
        elif k < 0.93:
            w.append(jalr(rd, a, rng.randrange(-6, 7)))
        elif k < 0.96:
            w += li(rng.randrange(1, 5), adresse9(rng))
        elif k < 0.965:
            w.append(rng.choice((rng.randrange(65536), (0xD << 12) | rng.randrange(2, 8), (0xE << 12) | (3 << 4) | rng.randrange(16))))
        else:
            w.append(alu(rd, a, b, rng.randrange(8)))
    return w


def serie_isa_cache(n_prog, graine0):
    mauvais = []
    compte = dict(halt=0, exc=0, sdram_code=0, ic=0, dc=0, instr=0, v12=0, attente=0)
    for s in range(n_prog):
        rng = random.Random(graine0 + s)
        tm = rng.choice(('nouveau', 'nouveau', 'nouveau_saut2'))
        kw = dict(sdram_wait=rng.choice((None, None, 0, 3, 12)), sdram_fill=rng.choice((0, 0, 0xA5A5)),
                  cache=rng.choice((None, None, None, False)), isa12=rng.choice((None, None, None, False)),
                  exec_sdram=rng.choice((None, None, None, False)), cache_miss=rng.choice((None, None, 1, 4, 25)))
        ref, rap = IM1(timing=tm, **kw), IM1Rapide(timing=tm, **kw)
        b = [rng.choice((0, 1, 2, 3)), rng.choice((1, 1, 2, 3, 4))]
        code_sdram = rng.random() < 0.45
        w = programme9(rng, rng.randrange(30, 150), code_sdram)
        w = termine(rng, w)
        for c in (ref, rap):
            c.bank[0], c.bank[1] = b
            for i in range(0x2000, 0x2400):
                c.mem[i] = (i * 2654435761) & 0xFFFF
            if code_sdram:
                for i, x in enumerate(w):
                    c.sdram_set((b[1] << 13) + i, x)
                c.pc = 0xC000
            else:
                charge(c, w)
            for i in range(0, 0x4000, 7):                       # des données dans la SDRAM, sous les deux fenêtres
                c.sdram_set(i, (i * 40503 + 7) & 0xFFFF)
                c.sdram_set((b[0] << 13) + i // 2, (i * 31 + 5) & 0xFFFF)
            registres(c, random.Random(graine0 * 5 + s))
        blocs = rng.choice(([400], [1, 1, 1, 400], [37, 100, 250], [2000], [5000]))
        err = None
        for k, bl in enumerate(blocs):
            ea = pas(ref, ref_run, ref, bl)
            eb = pas(rap, rap.run, bl)
            if ea != eb or etat9(ref) != etat9(rap) or memoire(ref, rap):
                err = (s, tm, kw, code_sdram, k, ea, eb, [x for x in zip(etat9(ref), etat9(rap)) if x[0] != x[1]][:4], memoire(ref, rap))
                break
            if ea:
                compte['exc' if ea[0] != 'Halt' else 'halt'] += 1
                break
        if err is None and memoire(ref, rap, sdram=True):
            err = (s, tm, kw, 'sdram', memoire(ref, rap, sdram=True))
        if err:
            mauvais.append(err)
        compte['instr'] += ref.instr
        compte['sdram_code'] += code_sdram and kw['exec_sdram'] is not False
        compte['ic'] += any(t != -1 for t in ref.ic_tag)
        compte['dc'] += any(t != -1 for t in ref.dc_tag)
        compte['attente'] += ref.wb_until > 0
    return mauvais, compte


def mesure(cls, mots, regs=None, org=0x1000, n=None, sdram=None, **kw):
    """Cœur `cls` (nouveau, tout en service sauf réglage) : lance `mots` à `org`, rend (cycles après chaque instruction, c)."""
    c = cls(timing=kw.pop('timing', 'nouveau'), **kw)
    for i, x in enumerate(mots):
        if org < 0xC000:
            c.mem[org + i] = x
    c.pc = org
    for r, v in (regs or {}).items():
        c.r[r] = v
    if sdram:
        for a, v in sdram.items():
            c.sdram_set(a, v)
    out = []
    for _ in range(n or len(mots)):
        c.step()
        out.append(c.cycles)
    return out, c


def mes2(nom, attendu, mots, **kw):
    """Même mesure sur les deux cœurs, comparée à un nombre de cycles calculé À LA MAIN (dernier cycle ou liste complète)."""
    res = []
    for cls in (IM1, IM1Rapide):
        out, c = mesure(cls, mots, **kw)
        res.append(out)
    ok = res[0] == res[1] and (res[0][-1] == attendu if isinstance(attendu, int) else res[0] == attendu)
    check(f'9. à la main : {nom}', ok, f'attendu {attendu}, référence {res[0]}, C {res[1]}')


if veut(9):
    # -- durées calculées à la main (sdram_wait 7 en lecture, 5 en écriture par défaut ; ligne absente : 10 ; LW = 1 + 2, SW = 1) --
    R2 = {2: 0xA000}
    mes2('LW : ligne absente 3 + 10, même mot 3, même ligne 3, ligne suivante 3 + 10 (13 + 3 + 3 + 13 = 32)', [13, 16, 19, 32],
         [lw(1, 2, 0), lw(1, 2, 0), lw(1, 2, 7), lw(1, 2, 8)], regs=R2)
    mes2('LW sans cache : 3 + 7 (attente de la fenêtre) à chaque fois', [10, 20], [lw(1, 2, 0), lw(1, 2, 0)], regs=R2, cache=False)
    mes2('LW avec cache_miss = 4 : 3 + 4', 7, [lw(1, 2, 0)], regs=R2, cache_miss=4)
    mes2('SW dans la SDRAM : 1 cycle (écriture en attente) ; 2 SW de suite : la 2e attend la fin de la 1re (5) : 1 puis 6', [1, 6],
         [sw(1, 2, 0), sw(1, 2, 1)], regs=R2)
    mes2('SW sans cache : 1 + 5 attente de la fenêtre, deux fois : 6 puis 12', [6, 12], [sw(1, 2, 0), sw(1, 2, 1)], regs=R2, cache=False)
    mes2('SW puis LW d\'une ligne absente : le LW attend l\'écriture (1 + 1 → 6, + 10 + 2 = 18)', [1, 18], [sw(1, 2, 0), lw(3, 2, 16)], regs=R2)
    mes2('SW puis 5 instructions puis LW d\'une ligne absente : plus d\'attente (1 + 5 + 13 = 19)', 19,
         [sw(1, 2, 0)] + [alu(0, 0, 0, 0)] * 5 + [lw(3, 2, 16)], regs=R2)
    mes2('LW (ligne chargée) puis SW puis LW du même mot : le LW trouvé ne coûte rien de plus (13 + 1 + 3 = 17)', [13, 14, 17],
         [lw(1, 2, 0), sw(1, 2, 0), lw(3, 2, 0)], regs=R2)
    mes2('LWX (A000 + 8) ligne absente : 13, SWX : 14', [13, 14], [lwx(1, 2, 3), swx(1, 2, 3)], regs={2: 0xA000, 3: 8})
    mes2('instructions de décalage : 1 cycle chacune', [1, 2, 3], [slli(1, 2, 4), srli(1, 2, 4), srai(1, 2, 4)])
    # BANK1 = BANK0 : la même ligne réelle ; puis BANK1 changée
    for cls in (IM1, IM1Rapide):
        c = cls(timing='nouveau')
        c.bank[1] = 0
        for i, x in enumerate([lw(1, 2, 0), lw(1, 3, 0)]):
            c.mem[0x1000 + i] = x
        c.pc = 0x1000
        c.r[2], c.r[3] = 0xA000, 0xC000
        c.step(); c.step()
        c1 = c.cycles
        c.bank[1] = 16
        c.mem[0x1002] = lw(1, 3, 0)
        c.mem[0x1003] = lw(1, 2, 0)
        c.step(); c.step()
        check(f'9. à la main : {cls.__name__} : BANK1 = BANK0 → le 2e LW trouvé (13 + 3), puis BANK1 = 16 : ligne absente, qui chasse celle de A000 (+ 13 + 13)',
              (c1, c.cycles) == (16, 42), str((c1, c.cycles)))
    # -- code dans la SDRAM : 7 NOP + un saut en arrière dans une seule ligne --
    for cls in (IM1, IM1Rapide):
        c = cls(timing='nouveau')
        c.bank[1] = 2
        for i in range(7):
            c.sdram_set((2 << 13) + i, 0)
        c.sdram_set((2 << 13) + 7, bcc(0, -8))
        c.pc = 0xC000
        res = []
        for tour in range(3):
            for _ in range(8):
                c.step()
            res.append(c.cycles)
        check(f'9. à la main : {cls.__name__} : boucle de 8 instructions dans la SDRAM (une ligne) : 18 cycles au premier tour (10 pour la ligne), puis 8',
              res == [18, 26, 34] and c.pc == 0xC000, str((res, hex(c.pc))))
        # la même sans cache : chaque instruction attend la fenêtre (1 + 7)
        c = cls(timing='nouveau', cache=False)
        c.bank[1] = 2
        c.pc = 0xC000
        c.step()
        check(f'9. à la main : {cls.__name__} : code dans la SDRAM sans cache : 1 + 7 par instruction', c.cycles == 8, str(c.cycles))
        # exec_sdram=False : comme l'ancien cœur, mem[pc & 0x7FFF]
        c = cls(timing='nouveau', exec_sdram=False)
        c.mem[0x4000] = li(1, 0x1234)[0]
        c.pc = 0xC000
        c.step()
        check(f'9. à la main : {cls.__name__} : exec_sdram=False : 0xC000 lit mem[0x4000] (comportement d\'avant), 1 cycle', c.r[1] == 0x34 and c.cycles == 1,
              str((c.r[1], c.cycles)))
        # SW dans la ligne de code que le programme exécute : la ligne d'instructions est oubliée
        c = cls(timing='nouveau')
        c.bank[1] = 2
        c.sdram_set(2 << 13, sw(0, 2, 6))
        c.sdram_set((2 << 13) + 7, bcc(0, -8))
        c.r[2] = 0xC000
        c.pc = 0xC000
        res = []
        for tour in range(2):
            for _ in range(8):
                c.step()
            res.append(c.cycles)
        check(f'9. à la main : {cls.__name__} : un SW dans la ligne de code qui s\'exécute la fait oublier : 33 puis 56 cycles',
              res == [33, 56], str(res))
    # -- sémantique --
    for cls in (IM1, IM1Rapide):
        c = cls(timing='nouveau')
        c.r[1] = 0xFFFF; c.r[2] = 2; c.r[5] = 0x8001; c.r[6] = 0x8000
        c.mem[0x0001 + 0x2000] = 0x7777
        c.mem[1] = 0x4321                       # LWX R3, R1 + R2 = 0x0001 : mem[1] (zone protégée en lecture seule : lecture seule)
        mots = [lwx(3, 1, 2), slli(4, 5, 4), srli(7, 6, 15), srai(2, 6, 3), srai(1, 6, 15), slli(4, 5, 0), srai(3, 0, 5)]
        for i, x in enumerate(mots):
            c.mem[0x1000 + i] = x
        c.pc = 0x1000
        c.C = c.V = 1
        res = []
        for _ in mots:
            c.step()
            res.append((list(c.r), c.Z, c.N, c.C, c.V))
        ok = (res[0][0][3] == 0x4321 and res[1][0][4] == 0x0010 and res[2][0][7] == 1 and res[3][0][2] == 0xF000 and res[4][0][1] == 0xFFFF
              and res[5][0][4] == 0x8001 and res[3][2] == 1 and res[2][2] == 0 and res[2][1] == 0 and res[3][4] == 0 and res[6][1] == 1)
        check(f'9. {cls.__name__} : LWX mod 65536, SLLI/SRLI/SRAI (valeurs, Z et N, C = V = 0)', ok, str(res))
        c = cls(timing='nouveau')
        c.r[1], c.r[2], c.r[3] = 0xFFF0, 0x1020, 0xBEEF
        c.mem[0x1000] = swx(3, 1, 2)            # adresse 0xFFF0 + 0x1020 = 0x1010 (mod 65536)
        c.pc = 0x1000
        c.step()
        check(f'9. {cls.__name__} : SWX écrit à (rs1 + rs2) mod 65536', c.mem[0x1010] == 0xBEEF, hex(c.mem[0x1010]))
        # codes réservés : HALT (1 cycle) ; ISA v1.2 éteinte ou ancien cœur : 0xD et 0xE sont des HALT
        for mot, kwc, nom in ((0xD002, {}, 'LWX fn=2'), (0xD007, {}, 'LWX fn=7'), (0xE030, {}, 'décalage fn=3'), (0xE03F, {}, 'décalage fn=3, n=15'),
                              (0xD000, dict(isa12=False), 'LWX avec isa12=False'), (0xE000, dict(isa12=False), 'SLLI avec isa12=False'),
                              (0xD000, dict(timing=dict(alu=1)), 'LWX avec timing en dictionnaire (durées seules)'),
                              (0xE000, dict(timing='actuel'), 'SLLI avec l\'ancien cœur')):
            c = cls(**kwc) if 'timing' in kwc else cls(timing='nouveau', **kwc)
            c.mem[0x1000] = mot
            c.pc = 0x1000
            e = pas(c, c.step)
            attendu = 3 if kwc.get('timing') == 'actuel' else 1
            check(f'9. {cls.__name__} : {nom} → Halt « instruction réservée », {attendu} cycle(s), halted', e is not None and e[0] == 'Halt' and 'réservée' in e[1]
                  and c.halted and c.cycles == attendu and c.pc == 0x1000, str((e, c.cycles, c.halted)))
        try:
            cls(timing='actuel', cache=True)
            check(f'9. {cls.__name__} : cache=True avec l\'ancien cœur refusé', False)
        except ValueError:
            check(f'9. {cls.__name__} : cache=True avec l\'ancien cœur refusé', True)
        c = cls(timing='nouveau')
        check(f'9. {cls.__name__} : réglages par défaut du nouveau cœur : isa12, cache, exec_sdram en service, 10 cycles par ligne absente ; ancien cœur : rien',
              c.isa12 and c.cache_on and c.exec_sdram and c.cache_miss == 10 and not cls().isa12 and not cls().cache_on and not cls().exec_sdram
              and not cls(timing=dict(alu=1)).isa12)
        c = cls(timing='nouveau')
        c.r[2] = 0xA000
        c.mem[0x1000], c.mem[0x1001] = lw(1, 2, 0), lw(1, 2, 0)
        c.pc = 0x1000
        c.step()
        c.vider_caches()
        c.step()
        check(f'9. {cls.__name__} : vider_caches : la 2e lecture est de nouveau absente (13 + 13)', c.cycles == 26, str(c.cycles))
    n = n_(300)
    mauvais, compte = serie_isa_cache(n, 9000)
    check(f'9. ISA v1.2, caches, code dans la SDRAM, réglages quelconques : {n} programmes, {compte["instr"]} instructions (Halt : {compte["halt"]}, exception : {compte["exc"]}, '
          f'code exécuté depuis la SDRAM : {compte["sdram_code"]}, cache d\'instructions utilisé : {compte["ic"]}, de données : {compte["dc"]}, écriture en attente : {compte["attente"]}), '
          f'états, cycles, étiquettes des caches et mémoire identiques', not mauvais, str(mauvais[:2])[:900])
    check('9. la série exerce bien les caches (code en SDRAM, les deux caches, des écritures en attente)',
          compte['sdram_code'] >= n // 10 and compte['ic'] >= n // 10 and compte['dc'] >= n // 4 and compte['attente'] >= n // 5, str(compte))

print(f'durée : {time.time() - T0:.0f} s')
print(f'ECHECS : {fails}')
sys.exit(1 if fails else 0)
