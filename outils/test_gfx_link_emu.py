#!/usr/bin/env python3
"""Rapport 16, étape 1 : la liaison avec la carte graphique dans l'émulateur.

  1. exemples/gfx_link_test.asm (raccourci à NOUT = 2, NIN = 3 comme le fait run_tests.sh pour link_test.asm), lancé
     par « g 1100 » au moniteur, contre la carte émulée (outils/gfx_card.py) :
       (a) carte juste : RESULTAT : OK, GFX_CNT juste (KPASS + 1 paquets par passe, aucun perdu) ; mutant « la carte ne compte
           pas les lectures » : l'erreur GFX_CNT est vue ;
       (b) carte absente (GfxCard(present=False) et pas de carte du tout) : message « ABSENTE », le programme rend la main ;
           carte muette (fil ACK coupé) : message, le programme rend la main ;
       (c) fil AD[5] collé à 1, fil AD[3] collé à 0, paquets mal formés : RESULTAT : ECHEC et le bon détail ;
  2. (d) les crochets de im1emu.py : registres, LINK_STAT, miroir (local ET carte), fenêtre 0xE000, coût en cycles, et
     « sans carte graphique, rien ne change » ;
  3. (e) les tests existants test_board_programs_emu.py et test_cube_emu.py passent toujours.
Lancer : python3 outils/test_gfx_link_emu.py      (dernière ligne : « ECHECS : 0 »)
"""
import os, re, subprocess, sys
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..')
sys.path.insert(0, HERE)
import asmpp
import mkimx
from im1asm import Asm
from im1emu import IM1, Session
from gfx_card import GfxCard

fails = 0


def check(name, cond, info=''):
    global fails
    print(('OK    ' if cond else 'ECHEC '), name, '' if cond else info)
    if not cond:
        fails += 1


# ---------------------------------------------------------------------------------------------------------------
#  1. le programme d'essai
# ---------------------------------------------------------------------------------------------------------------
SRC = os.path.join(ROOT, 'exemples', 'gfx_link_test.asm')
BUILD = os.path.join(ROOT, 'build')
os.makedirs(BUILD, exist_ok=True)
text = open(SRC, encoding='utf-8').read()
check('.equ NOUT et NIN en tête (pour le raccourcir par sed)',
      re.search(r'^\.equ NOUT,   16 ', text, re.M) and re.search(r'^\.equ NIN,    400 ', text, re.M))
small = re.sub(r'^\.equ NOUT,   16 ', '.equ NOUT,   2  ', text, flags=re.M)
small = re.sub(r'^\.equ NIN,    400 ', '.equ NIN,    3   ', small, flags=re.M)
SMALL = os.path.join(BUILD, 'gfx_link_test_court.asm')
open(SMALL, 'w', encoding='utf-8').write(small)
data, ORG, _ = mkimx.build(SMALL)
WORDS = [int.from_bytes(data[i:i + 2], 'big') for i in range(2, len(data), 2)]
asm = Asm(asmpp.expand(small))
asm.assemble()
LAB = asm.labels
NPASS = 2 * 3


def run_prog(gfx, limit=20_000_000, on_pc=None):
    """Moniteur + programme, carte graphique branchée (après le démarrage du moniteur) ; renvoie (texte affiché, cpu)."""
    s = Session(os.path.join(ROOT, 'monitor_uart.hex'))
    cpu = s.cpu
    for i, w in enumerate(WORDS):
        cpu.mem[ORG + i] = w
    cpu.gfx = gfx
    start = len(cpu.uart_tx)
    cpu.uart_rx.extend(b'g %04X\r' % ORG)
    s.run(lambda: not cpu.uart_rx, 1_000_000)
    n = 0
    while not s.at_prompt():                       # borne en instructions : un programme qui boucle est un échec
        if on_pc is not None:
            on_pc(cpu)
        cpu.step()
        n += 1
        if n > limit:
            return 'TROP LONG : ' + cpu.dump_state(), cpu
    return bytes(cpu.uart_tx[start:]).decode('latin-1').replace('\r\n', '\n'), cpu


def lines_with(out, word):
    return [l for l in out.splitlines() if word in l]


# ---- (a) carte juste ----
marks = []                                         # (début ou fin de passe, paquets envoyés jusque-là)


def mark(c):
    if c.pc in (LAB['pass'], LAB['pa_end']):
        marks.append((c.pc, c.gfx.sent))


card = GfxCard()
out, cpu = run_prog(card, on_pc=mark)
print(out)
check('(a) RESULTAT : OK', 'RESULTAT : OK' in out, out[-400:])
check('(a) aucune ligne ERREUR, erreurs : 0000', 'ERREUR' not in out and 'erreurs : 0000' in out)
check('(a) GFX_ID = 6F01, GFX_STAT = 0021 (720p), GFX_FREE = 0000 (étape 1)', 'GFX_ID = 6F01' in out
      and 'GFX_STAT = 0021 (1280x720)' in out and 'GFX_FREE = 0000' in out)
per = [b[1] - a[1] for a, b in zip(marks[0::2], marks[1::2])]
check(f'(a) {NPASS} passes', len(marks) == 2 * NPASS and all(a[0] == LAB['pass'] for a in marks[0::2]), str(marks))
check(f'(a) paquets d\'une passe = KPASS + 1 = {LAB["KPASS"] + 1} (aucun affichage pendant une passe)',
      len(per) == NPASS and all(p == LAB['KPASS'] + 1 for p in per), str(per))
check('(a) GFX_CNT de la carte = paquets envoyés par le pont (aucun perdu), GFX_ERR = 0', card.cnt == card.sent and card.err == 0,
      f'{card.cnt} {card.sent} {card.err}')
m = re.search(r'GFX_CNT = ([0-9A-F]{4})', out)
check('(a) GFX_CNT affiché ≤ GFX_CNT final et > KPASS × passes', m and LAB['KPASS'] * NPASS < int(m.group(1), 16) <= card.cnt,
      m.group(0) if m else out[-300:])
check('(a) LINK_STAT = 0004 au début et à la fin', out.count('LINK_STAT = 0004') == 2)
check('(a) LEDs de la carte : prise de main, les 6 allumées', card.leds_reg == 0x7F and card.leds() == 0x3F, hex(card.leds_reg))
check('(a) GWIN_BANK remis à 0, GFX_TEST écrit', card.gwin_bank == 0 and card.test != 0)
rows = [''.join(chr(card.vram[y * 80 + x] & 0xFF) for x in range(80)) for y in range(30)]
check('(a) le texte affiché est arrivé dans la VRAM miroir (ligne « RESULTAT : OK »)', any('RESULTAT : OK' in r for r in rows), str(card.n_mirror))
m = re.search(r'duree : ([0-9A-F]{4}) ms', out)
check('(a) durée affichée ≈ 0,39 ms par passe (lecture = 5 + 12 cycles)', m and 1 <= int(m.group(1), 16) <= 4, m.group(0) if m else '')


class CntSansLectures(GfxCard):
    """Mutant : la carte ne compte pas les lectures dans GFX_CNT."""
    def _card_read(self, a):
        self.cnt = (self.cnt - 1) & 0xFFFF
        return super()._card_read(a)


out, cpu = run_prog(CntSansLectures())
check('(a) mutant « GFX_CNT ne compte pas les lectures » : ECHEC', 'RESULTAT : ECHEC' in out, out[-300:])
check('(a) mutant : détail GFX_CNT attendu 00D5 lu 007C (124 écritures par passe)',
      '  ERREUR GFX_CNT paquets d\'une passe : attendu 00D5 lu 007C' in out, '\n'.join(lines_with(out, 'ERREUR')))

# ---- (b) carte absente, pas de carte du tout, carte muette ----
for name, g in (('GfxCard(present=False)', GfxCard(present=False)), ('pas de carte (gfx = None)', None)):
    out, cpu = run_prog(g, limit=2_000_000)
    check(f'(b) {name} : message « ABSENTE », le programme rend la main', 'ABSENTE' in out and 'fin du test' in out
          and 'TROP LONG' not in out, out[-300:])
    check(f'(b) {name} : LINK_STAT = 0000, GFX_ID = 0000, aucun RESULTAT', 'LINK_STAT = 0000  GFX_ID = 0000' in out
          and 'RESULTAT' not in out)
    if g is not None:
        check(f'(b) {name} : aucun paquet envoyé', g.sent == 0 and g.cnt == 0)
mute = GfxCard(mute=True)
out, cpu = run_prog(mute, limit=2_000_000)
check('(b) carte muette : « NE REPOND PAS », ECHEC, le programme rend la main', 'NE REPOND PAS' in out and 'RESULTAT : ECHEC' in out
      and 'TROP LONG' not in out, out[-300:])
check('(b) carte muette : LINK_STAT = 000C (délai dépassé)', 'LINK_STAT = 000C' in out)

# ---- (c) défauts ----
out, cpu = run_prog(GfxCard(ad_stuck={5: 1}))
err = lines_with(out, 'ERREUR')
check('(c) AD[5] collé à 1 : RESULTAT : ECHEC', 'RESULTAT : ECHEC' in out, out[-300:])
check('(c) AD[5] collé à 1 : GFX_ID lu 6F21', 'GFX_ID = 6F21 : ATTENDU 6F01' in out)
check('(c) AD[5] collé à 1 : détails = GFX_ID 6F01/6F21 puis bit 0 : attendu 0001 lu 2021',
      err[:2] == ['  ERREUR GFX_ID : attendu 6F01 lu 6F21', '  ERREUR GFX_TEST bits baladeurs : attendu 0001 lu 2021'], '\n'.join(err))
check('(c) 4 erreurs détaillées au plus', len(err) == 4, str(len(err)))
out, cpu = run_prog(GfxCard(ad_stuck={3: 0}))
err = lines_with(out, 'ERREUR')
check('(c) AD[3] collé à 0 : ECHEC, GFX_ID lu 6701, 1er mot faux du test : ~0x0001 = FFFE lu F7F6 (bits 3 et 11 à 0)',
      'RESULTAT : ECHEC' in out and err[:2] == ['  ERREUR GFX_ID : attendu 6F01 lu 6701',
                                                '  ERREUR GFX_TEST bits baladeurs : attendu FFFE lu F7F6'], '\n'.join(err))
bad = GfxCard(bad_every=97)
out, cpu = run_prog(bad)
check('(c) 1 paquet sur 97 mal formé : ECHEC, GFX_ERR a bougé, LINK_STAT = 000C à la fin', 'RESULTAT : ECHEC' in out
      and re.search(r'GFX_ERR = (?!0000)[0-9A-F]{4} \(au depart', out) and out.count('LINK_STAT = 000C') >= 1, out[-500:])
check('(c) paquets mal formés : GFX_ERR de la carte = paquets perdus', bad.err == bad.sent - bad.cnt and bad.err > 0)

# ---------------------------------------------------------------------------------------------------------------
#  2. (d) les crochets de l'émulateur
# ---------------------------------------------------------------------------------------------------------------
m0 = IM1()
m0.write(0xF0A5, 0x1234)
check('(d) sans carte (gfx = None) : 0xF0A5 lit 0, LINK_STAT lit 0, 0xE000 lit 0',
      (m0.read(0xF0A5), m0.read(0xF0A0), m0.read(0xF0F0), m0.read(0xE000)) == (0, 0, 0, 0))

m = IM1()
g = GfxCard(present=False)
m.gfx = g
m.write(0xF0A5, 0x1234)
m.write(0x8005, 0x0F41)
check('(d) carte absente : registres à 0, LINK_STAT = 0, écritures jetées (la VRAM locale est écrite)',
      (m.read(0xF0A5), m.read(0xF0A0), m.read(0xF0F0)) == (0, 0, 0) and m.vram[5] == 0x0F41 and g.vram[5] == 0 and g.sent == 0)

m = IM1()
g = GfxCard()
seen = []
real_mw = g.mirror_write
g.mirror_write = lambda a, v: (seen.append((a, v)), real_mw(a, v))
m.gfx = g
m.write(0x8123, 0x0F41)
check('(d) écriture VRAM : dans la mémoire locale ET reçue par mirror_write', m.vram[0x123] == 0x0F41 and g.vram[0x123] == 0x0F41
      and seen == [(0x8123, 0x0F41)], str(seen))
m.write(0x8BFF, 0x7777)
m.write(0x8C00, 0x1234)
check('(d) dernier mot de la VRAM miroir (0x8BFF) envoyé ; attributs 0x8C00 écrits en local seulement',
      g.vram[0xBFF] == 0x7777 and m.attr[0] == 0x1234 and seen[-1] == (0x8BFF, 0x7777))
m.write(0xF010, 0x0123)
m.write(0xF012, 0x000B)
m.write(0xF013, 0x0042)
m.write(0xF016, 3)
m.write(0xF017, 0x0ABC)
check('(d) registres vidéo 0xF010-0xF017 : locaux ET miroir (PAL_DATA : PAL_ADDR + 1 des deux côtés)',
      (m.cursor, m.gfx_mode, m.gfx_colors, m.pal[3], m.pal_addr) == (0x123, 1, 0x42, 0xABC, 4)
      and (g.vreg[0], g.vreg[2], g.vreg[3], g.pal[3], g.pal_addr) == (0x123, 0xB, 0x42, 0xABC, 4), str(g.vreg))
n = g.sent
m.write(0x1000, 1)
m.write(0x9000, 1)
m.write(0xA000, 1)
m.write(0xE000, 1)
m.write(0xF030, 1)
m.write(0xF018, 1)
check('(d) RAM, extension, fenêtres SDRAM, 0xE000 (win = False), LEDs, 0xF018 : rien envoyé', g.sent == n and g.sdram is None)
check('(d) 0xE000 lit 0 sans la fenêtre', m.read(0xE000) == 0)
check('(d) LINK_STAT = 0004 (carte prête)', m.read(0xF0F0) == 4)
m.write(0xF0A5, 0xBEEF)
check('(d) GFX_TEST : écriture puis relecture', m.read(0xF0A5) == 0xBEEF)
c1 = m.read(0xF0A6)
c2 = m.read(0xF0A6)
check('(d) GFX_CNT compte aussi la lecture qui le lit (comme LINK_CNT)', c2 == c1 + 1 and c1 == g.sent - 1, f'{c1} {c2} {g.sent}')
rv = {r: m.read(0xF0A0 + r) for r in range(32)}
check('(d) valeurs au reset (étape 1) : ID 6F01, STAT 0021, FREE 0, VFRAME 0, W 640, H 360, SDCAL 4, autres 0',
      (rv[0], rv[1], rv[2], rv[4], rv[12], rv[13], rv[14]) == (0x6F01, 0x21, 0, 0, 640, 360, 4)
      and all(rv[r] == 0 for r in (3, 7, 8, 9, 10, 11, 15, 16, 17, 18)) and all(rv[r] == 0 for r in range(0x13, 0x20)), str(rv))
for r, v, want in ((0x8, 0xFFFF, 0x3FF), (0x9, 0xFFFF, 0xF), (0xA, 0xFFFF, 0x3F), (0xB, 0xFFFF, 0xFFFE), (0xC, 1280, 1280),
                   (0xD, 720, 720), (0xE, 0x7FFB, 3), (0xF, 0xFFFF, 0x7F), (0x0, 0x1111, 0x6F01), (0x6, 0, None), (0x1F, 5, 0)):
    m.write(0xF0A0 + r, v)
    got = m.read(0xF0A0 + r)
    check(f'(d) registre 0xF0{0xA0 + r:02X} : écrit {v:04X}, lu {got:04X}', want is None or got == want, f'attendu {want}')
check('(d) GFX_SDCAL[15] = 0 : pas d\'auto-test', g.selftests == 0)
m.write(0xF0AE, 0x8004)
check('(d) GFX_SDCAL[15] = 1 : auto-test demandé (étape 3), [2:0] écrits', g.selftests == 1 and m.read(0xF0AE) == 4)
g.cerr, g.rej, g.pix = 3, 4, 5
check('(d) GFX_CERR, GFX_REJ, GFX_PIX remis à 0 par la lecture', (m.read(0xF0B2), m.read(0xF0B2), m.read(0xF0B0), m.read(0xF0B0),
                                                                 m.read(0xF0B1), m.read(0xF0B1)) == (3, 0, 4, 0, 5, 0))
m.write(0xF0A3, 0x0102)
m.write(0xF0A3, 0x0304)
check('(d) GFX_CMD : mots gardés (sans modèle), GFX_FREE = 0 à l\'étape 1', g.cmd_log == [0x0102, 0x0304] and m.read(0xF0A2) == 0)
g5 = GfxCard(etape=5)
g5.now = 3 * 420_000 + 5
check('(d) GfxCard(etape=5) : GFX_FREE = 1024 (FIFO vide), GFX_VFRAME compte les trames', (g5.reg_read(2), g5.reg_read(4)) == (1024, 3))
check('(d) GFX_STAT en 480p = 0001, DISP_H = 480', (GfxCard(p720=False).stat(), GfxCard(p720=False).disp_h) == (1, 480))

# fenêtre 0xE000 (étape 3) : seulement si GfxCard(win=True)
m = IM1()
g = GfxCard(win=True)
m.gfx = g
m.write(0xF0A8, 0x3FF)
m.write(0xE123, 0x5A5A)
m.write(0xF0A8, 0x001)
m.write(0xEFFF, 0x1234)
check('(d) fenêtre (win = True) : mot GWIN_BANK × 4096 + (A − 0xE000) de la SDRAM de la carte',
      g.sdram_get(0x3FF * 4096 + 0x123) == 0x5A5A and g.sdram_get(4096 + 0xFFF) == 0x1234)
m.write(0xF0A8, 0x3FF)
check('(d) fenêtre : relecture par le CPU', m.read(0xE123) == 0x5A5A and m.read(0xE000) == 0)


# coût en cycles : petits programmes exécutés par le CPU de l'émulateur
def cycles_of(prog, gfx):
    mm = IM1()
    mm.gfx = gfx
    mem = Asm('.org 0x1000\n' + prog + '\nHALT').assemble()
    for a, w in mem.items():
        mm.mem[a] = w
    mm.pc = 0x1000
    t = []
    try:
        while True:
            c = mm.cycles
            mm.step()
            t.append(mm.cycles - c)
    except Exception:
        pass
    return t


t = cycles_of('LI R4, 0xF0A0\nLW R1, 5(R4)\nLW R1, 0(R4)', None)
check('(d) sans carte : LW = 5 cycles (inchangé)', t[2:4] == [5, 5], str(t))
t = cycles_of('LI R4, 0xF0A0\nLW R1, 5(R4)\nLI R2, 0xF0F0\nLW R1, 0(R2)', GfxCard())
check('(d) LW vers la carte = 5 + 12 cycles ; LINK_STAT (local) = 5', t[2] == 17 and t[5] == 5, str(t))
t = cycles_of('LI R4, 0xF0A0\nLW R1, 5(R4)', GfxCard(present=False))
check('(d) carte absente : LW = 5 + 1 cycles (0 tout de suite)', t[2] == 6, str(t))
t = cycles_of('LI R4, 0xF0A0\n' + 'SW R1, 5(R4)\n' * 24 + 'LW R1, 5(R4)', GfxCard())
sw = t[2:26]
check('(d) écritures postées : 3 cycles tant que la FIFO de 8 n\'est pas pleine, puis une par 12 cycles de bus',
      sw[:8] == [3] * 8 and sw[-8:] == [12] * 8, str(sw))
check('(d) la lecture qui suit part après les 8 écritures de la FIFO (8 × 12 cycles de bus après la fin du dernier SW) : '
      'LW = 8 × 12 + 12 + 2 cycles', t[26] == 8 * 12 + 12 + 2, str(t[26]))
t = cycles_of('LI R4, 0xF0A0\n' + 'SW R1, 5(R4)\n' * 24, GfxCard(present=False))
check('(d) carte absente : écritures jetées sans attente (3 cycles)', t[2:26] == [3] * 24, str(t))


# miroir complet : carte branchée AVANT le démarrage du moniteur, puis quelques commandes : VRAM de la carte = VRAM locale
class GfxSession(Session):
    def __init__(self, gfx):
        self.cpu = IM1(None)
        self.cpu.gfx = gfx
        self.card = None
        self.cpu.load_hex(os.path.join(ROOT, 'monitor_uart.hex'))
        ext = os.path.join(ROOT, 'monitor_ext.hex')
        if os.path.exists(ext):
            self.cpu.load_ext_hex(ext)
        self.symbols = {}
        self.wait_prompt()


g = GfxCard()
s = GfxSession(g)
ref = Session(os.path.join(ROOT, 'monitor_uart.hex'))
for cmd in ('h', 'd 0100', 'w 1000 4142', 'r 1000'):
    a, b = s.line(cmd), ref.line(cmd)
check('(d) moniteur avec carte graphique : même affichage que sans carte', s.vram_text() == ref.vram_text() and a == b)
check('(d) moniteur : VRAM miroir de la carte = VRAM locale (3 072 mots), CURSOR_POS identique',
      g.vram == s.cpu.vram and g.vreg[0] == s.cpu.cursor, f'{sum(1 for x, y in zip(g.vram, s.cpu.vram) if x != y)} mots différents')
check('(d) moniteur : GFX_CNT = écritures miroir, aucun paquet perdu', g.cnt == g.sent == g.n_mirror and g.n_mirror > 1000, str(g.n_mirror))

# ---------------------------------------------------------------------------------------------------------------
#  3. (e) tests existants
# ---------------------------------------------------------------------------------------------------------------
for t in ('test_board_programs_emu.py', 'test_cube_emu.py'):
    r = subprocess.run([sys.executable, os.path.join(HERE, t)], capture_output=True, text=True, cwd=ROOT)
    last = (r.stdout.strip().splitlines() or [''])[-1]
    check(f'(e) {t} : {last}', last == 'ECHECS : 0' and r.returncode == 0, r.stderr[-300:])

print('ECHECS :', fails)
sys.exit(1 if fails else 0)
