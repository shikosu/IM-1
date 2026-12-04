#!/usr/bin/env python3
"""Test de exemples/cube_mv.asm dans l'émulateur : à chaque image, l'écran (VRAM) doit être identique, case par case,
à celui d'un modèle Python de la même arithmétique (angles 16 bits, vitesses, friction, touches UART et USB) ;
le terminal virtuel doit montrer ce que le programme croit avoir envoyé ; puis Échap rend la main au moniteur."""
import os, sys, math
sys.path.insert(0, os.path.dirname(__file__))
from fs_test_util import *
from vi_test_util import VTerm
import asmpp
from im1asm import Asm
from test_cube_emu_model import VERTS, EDGES, draw_lines

FX, ZOFF = 60, 224
INC, SPMAX, SPY0 = 120, 4000, 500
sint = [round(256 * math.sin(2 * math.pi * i / 256)) for i in range(256)]
rtab = [round(FX * 256 / z) for z in range(96, 353)]
HELP = "fleches: X/Y   w/s: Z   espace: stop   r: raz   q ou Echap: quitter"

def s16(v):
    v &= 0xFFFF
    return v - 65536 if v & 0x8000 else v

def trig(a):
    i = (a & 0xFFFF) >> 8
    return sint[(i + 64) & 255], sint[i]

def rot(a, b, c, s):
    return (a * c - b * s) >> 8, (a * s + b * c) >> 8

def model(ang):
    cx, sx = trig(ang[0]); cy, sy = trig(ang[1]); cz, sz = trig(ang[2])
    pts = []
    for x, y, z in VERTS:
        x, y = rot(x, y, cz, sz)
        x, z = rot(x, z, cy, sy)
        y, z = rot(y, z, cx, sx)
        r = rtab[min(max(z + ZOFF - 96, 0), 256)]
        pts.append((((x * r) >> 8) + 40, ((y * r) >> 9) + 15))
    grid = [[0x0F20] * 80 for _ in range(30)]
    for k, ch in enumerate(HELP): grid[29][k] = 0x0F00 | ord(ch)
    draw_lines(grid, pts, 29)
    return grid

def friction(v):
    if 0 <= ((v + 16) & 0xFFFF) < 32: return 0
    return s16(v - ((v >> 6) + (v >> 8)))

def act(sp, ang, a):
    if 1 <= a <= 6:
        ax = (a - 1) // 2
        sp[ax] = max(-SPMAX, min(SPMAX, sp[ax] + (INC if a % 2 else -INC)))
    elif a == 7:
        sp[:] = [0, 0, 0]; ang[:] = [0, 0, 0]
    elif a == 8:
        sp[:] = [0, 0, 0]

# touches injectées pendant l'attente de l'image n (traitées par « keys » de l'image n+1) : (UART octets) ou (USB codes)
SCHEDULE = {
    2: ('uart', b'\x1b[A\x1b[A'),            # flèche haut x2 : X +
    4: ('uart', b'wss'),                      # w : Z +   s s : Z -
    6: ('uart', b'\x1b[D'),                   # flèche gauche : Y -
    8: ('usb',  [0x52, 0x4F, 0x4B]),          # USB : haut X+, droite Y+, PgUp Z+
    10: ('usb', [0x51, 0x4E]),                # USB : bas X-, PgDn Z-
    13: ('uart', b' '),                       # espace : arrêt des vitesses
    15: ('uart', b'\x1b[B\x1b[B\x1b[B'),      # flèche bas x3
    17: ('uart', b'r'),                       # remise à zéro totale
}
UART_ACT = {ord('w'): 5, ord('s'): 6, ord('r'): 7, ord(' '): 8}
HID_ACT = {0x52: 1, 0x51: 2, 0x4F: 3, 0x50: 4, 0x4B: 5, 0x4E: 6}
def actions(kind, data):
    out = []
    if kind == 'usb':
        return [HID_ACT[c] for c in data]
    i = 0
    while i < len(data):
        if data[i] == 27:
            out.append(ord(data[i + 2:i + 3]) - 0x40); i += 3
        else:
            out.append(UART_ACT[data[i]]); i += 1
    return out

NFR = 20
state_ang, state_sp = [0, 0, 0], [0, SPY0, 0]
expected = []
pending = []
for f in range(NFR):
    # keys de l'image f : touches injectées pendant l'attente de l'image f-1 (appliquées APRÈS le dessin)
    for k in range(3):
        state_ang[k] = (state_ang[k] + state_sp[k]) & 0xFFFF
    for k in range(3):
        state_sp[k] = friction(state_sp[k])
    img = model(state_ang)
    for a in pending: act(state_sp, state_ang, a)     # « keys » passe après le dessin : les angles lus à waitf l'ont déjà subi
    expected.append((state_ang[:], img))
    pending = []
    if f in SCHEDULE: pending = actions(*SCHEDULE[f])

FAIL = 0
def check(name, cond, info=''):
    global FAIL
    print(('OK    ' if cond else 'ECHEC '), name, '' if cond else info)
    if not cond: FAIL += 1

src = asmpp.expand(open(os.path.join(os.path.dirname(__file__), '..', 'exemples', 'cube_mv.asm'), encoding='utf-8').read())
asm = Asm(src); mem = asm.assemble()
labels = asm.labels if hasattr(asm, 'labels') else asm.symbols
sess, card = new_session(None)
cpu = sess.cpu
cpu.uart_byte_cycles = 2190
for a, w in mem.items(): cpu.mem[a] = w & 0xFFFF
cpu.uart_rx.extend(b'g 1000\r')
sess.run(lambda: not cpu.uart_rx, 5_000_000)
WAITF, SNAP = labels['waitf'], labels['pu_snap']
ANG = 0x3020 - 9
seen = []
vt = VTerm(); upos = len(cpu.uart_tx); started = False
SHAD = 0x43C0
passes = []
n = 0
last_pc_wait = False
while len(seen) < NFR and n < 400_000_000:
    cpu.step(); n += 1
    if cpu.pc == WAITF:
        f = len(seen)
        ang = [cpu.mem[ANG + k] for k in range(3)]
        seen.append((ang, [[cpu.vram[y * 80 + x] for x in range(80)] for y in range(30)]))
        if f in SCHEDULE:
            kind, data = SCHEDULE[f]
            if kind == 'uart': cpu.uart_rx.extend(data)
            else: cpu.kbd.extend(data)
    if cpu.pc == SNAP:
        new = bytes(cpu.uart_tx[upos:]); upos = len(cpu.uart_tx)
        if not started:
            k = new.find(b'\x1b[0m'); new = new[k:]; started = True
        vt.feed(new)
        want = [''.join(chr(cpu.mem[SHAD + y * 80 + x] & 0xFF) if (y * 80 + x) != 2399 else ' ' for x in range(80)).rstrip() for y in range(30)]
        passes.append((vt.text() == want, sum(len(r) for r in want), vt.bad[:3]))
check(f'{NFR} images calculées', len(seen) == NFR, str(len(seen)))
bad_ang = [f for f in range(len(seen)) if seen[f][0] != expected[f][0]]
check('angles (X, Y, Z) = modèle à chaque image', not bad_ang, str([(f, seen[f][0], expected[f][0]) for f in bad_ang[:3]]))
for f in range(len(seen)):
    m = expected[f][1]
    diff = [(x, y) for y in range(30) for x in range(80) if m[y][x] != seen[f][1][y][x]]
    if diff or f % 4 == 0:
        check(f'image {f:2d} angles {expected[f][0]} : écran = modèle ({sum(1 for r in m for c in r if c != 0x0F20)} cases)', not diff, str(diff[:5]))
check('terminal : plusieurs clichés envoyés', len(passes) >= 3, str(len(passes)))
for k, (ok, nchar, bad) in enumerate(passes[:6]):
    check(f'terminal : cliché {k} = ce que le terminal affiche ({nchar} caractères)', ok and not bad, str(bad))
# l'image doit avoir changé (rotation) puis être revenue au cube de départ après « r »
check('la rotation de départ fait tourner le cube', seen[0][1] != seen[3][1])
check('« r » : angles à zéro', seen[NFR - 1][0] == [0, 0, 0] or expected[NFR - 1][0] == seen[NFR - 1][0], str(seen[NFR - 1][0]))
# fin par Échap seul
cpu.uart_rx.extend(b'\x1b')
sess.run(sess.at_prompt, 80_000_000)
check('Échap : retour au moniteur (invite)', sess.at_prompt())
vt2 = sess.vram_text()
check('écran propre après la fin', all(l == '' for l in vt2[1:]) and vt2[0].startswith('>'), vt2[:3])
print('ECHECS :', FAIL)
sys.exit(1 if FAIL else 0)
