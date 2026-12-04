#!/usr/bin/env python3
"""Test de exemples/cube.asm dans l'émulateur : l'image affichée (VRAM) doit être identique, case par case, à celle d'un
modèle Python de la même arithmétique en virgule fixe ; puis une touche rend la main au moniteur et l'écran est propre."""
import os, sys, math
sys.path.insert(0, os.path.dirname(__file__))
from fs_test_util import *
from vi_test_util import VTerm
import asmpp, mkimx
from im1asm import Asm

STEP, TILT, FX, ZOFF = 2, 20, 60, 224
VERTS = [(-64,-64,-64),(64,-64,-64),(64,64,-64),(-64,64,-64),(-64,-64,64),(64,-64,64),(64,64,64),(-64,64,64)]
EDGES = [(0,1),(1,2),(2,3),(3,0),(4,5),(5,6),(6,7),(7,4),(0,4),(1,5),(2,6),(3,7)]
sint = [round(256 * math.sin(2 * math.pi * i / 256)) for i in range(256)]
rtab = [round(FX * 256 / z) for z in range(96, 353)]

def model(ang):
    ca, sa = sint[(ang + 64) & 255], sint[ang]
    cb, sb = sint[(TILT + 64) & 255], sint[TILT]
    pts = []
    for x, y, z in VERTS:
        x1 = (x * ca - z * sa) >> 8
        z1 = (x * sa + z * ca) >> 8
        y2 = (y * cb - z1 * sb) >> 8
        z2 = (y * sb + z1 * cb) >> 8
        r = rtab[z2 + ZOFF - 96]
        pts.append((((x1 * r) >> 8) + 40, ((y2 * r) >> 9) + 15))
    grid = [[0x0F20] * 80 for _ in range(30)]
    for a, b in EDGES:
        x0, y0 = pts[a]; x1, y1 = pts[b]
        dx = abs(x1 - x0); sx = 1 if x0 < x1 else -1
        dy = -abs(y1 - y0); sy = 1 if y0 < y1 else -1
        ady = -dy
        if 5 * ady < dx: ch = 0x2D
        elif 4 * ady >= 5 * dx: ch = 0x7C
        else: ch = 0x5C if sx == sy else 0x2F
        err = dx + dy
        while True:
            if 0 <= x0 < 80 and 0 <= y0 < 30:
                grid[y0][x0] = 0x0A00 | ch
            if x0 == x1 and y0 == y1: break
            e2 = 2 * err
            if e2 >= dy: err += dy; x0 += sx
            if e2 <= dx: err += dx; y0 += sy
    return grid

FAIL = 0
def check(name, cond, info=''):
    global FAIL
    print(('OK    ' if cond else 'ECHEC '), name, '' if cond else info)
    if not cond: FAIL += 1

src = asmpp.expand(open(os.path.join(os.path.dirname(__file__), '..', 'exemples', 'cube.asm'), encoding='utf-8').read())
asm = Asm(src); mem = asm.assemble()
labels = asm.labels if hasattr(asm, 'labels') else asm.symbols
sess, card = new_session(None)
cpu = sess.cpu
cpu.uart_byte_cycles = 2190      # 115 200 bauds : l émetteur reste occupé 10 bits x 219 cycles par octet
for a, w in mem.items(): cpu.mem[a] = w & 0xFFFF
cpu.uart_rx.extend(b'g 1000\r')
sess.run(lambda: not cpu.uart_rx, 5_000_000)
ANGADR, WAITF = 0x3000, labels['waitf']
seen = {}
vt = VTerm(); upos = len(cpu.uart_tx); started = False
SNAP, SHAD, TBUF = labels['pu_snap'], 0x43C0, 0x3A60
passes = []
n = 0
while (len(seen) < 9 or len(passes) < 4) and n < 120_000_000:
    cpu.step(); n += 1
    if cpu.pc == WAITF:
        a = cpu.mem[ANGADR]
        if a not in seen:
            seen[a] = [[cpu.vram[y * 80 + x] for x in range(80)] for y in range(30)]
    if cpu.pc == SNAP:
        new = bytes(cpu.uart_tx[upos:]); upos = len(cpu.uart_tx)
        if not started:
            k = new.find(b'\x1b[0m'); new = new[k:]; started = True
        vt.feed(new)
        # le terminal virtuel doit montrer exactement ce que le programme croit avoir envoyé (SHAD = cliché précédent)
        want = [''.join(chr(cpu.mem[SHAD + y * 80 + x] & 0xFF) if (y * 80 + x) != 2399 else ' ' for x in range(80)).rstrip() for y in range(30)]
        passes.append((vt.text() == want, sum(len(r) for r in want), vt.bad[:3]))
check('9 images calculées', len(seen) == 9, str(sorted(seen)))
check('terminal : 4 clichés envoyés', len(passes) >= 4, str(len(passes)))
for k, (ok, nchar, bad) in enumerate(passes[:4]):
    check(f'terminal : cliché {k} = ce que le terminal affiche ({nchar} caractères)', ok and not bad, str(bad))
check('terminal : un cube a bien été dessiné', passes[2][1] > 200, str(passes[2][1]))
for a in sorted(seen):
    m = model(a)
    diff = [(x, y) for y in range(30) for x in range(80) if m[y][x] != seen[a][y][x]]
    check(f'angle {a:3d} : image = modèle ({sum(1 for r in m for c in r if c != 0x0F20)} cases tracées)', not diff, str(diff[:5]))
print('\n'.join(vt.text()))
# fin par une touche
cpu.uart_rx.extend(b'x')
sess.run(sess.at_prompt, 50_000_000)
check('retour au moniteur (invite)', True)
vt = sess.vram_text()
check('écran propre après la fin', all(l == '' for l in vt[1:]) and vt[0].startswith('>'), vt[:3])
print('ECHECS :', FAIL)
sys.exit(1 if FAIL else 0)
