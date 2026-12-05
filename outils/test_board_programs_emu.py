#!/usr/bin/env python3
"""Vérifie dans l'émulateur les programmes de test destinés à la VRAIE carte : muldiv.asm, couleurs.asm, clavier.asm.

Pour muldiv, on vérifie aussi que le test SAIT détecter une panne : on casse volontairement la division dans
l'émulateur et le programme doit répondre ECHEC en nommant l'opération fautive.
Lancer : python3 outils/test_board_programs_emu.py     (dernière ligne : « ECHECS : 0 »)
"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..')
sys.path.insert(0, HERE)
import mkimx
import im1emu
from im1emu import Session

fails = 0


def check(c, m):
    global fails
    if not c:
        fails += 1
        print('ECHEC', m)


def start(src):
    data, org, n = mkimx.build(os.path.join(ROOT, 'exemples', src))
    words = [int.from_bytes(data[i:i + 2], 'big') for i in range(0, len(data), 2)][1:]
    s = Session(os.path.join(ROOT, 'monitor_uart.hex'))
    for i, w in enumerate(words):
        s.cpu.mem[org + i] = w
    return s, org


def run_to_prompt(s, org, limit=40_000_000):
    s.cpu.uart_rx.extend(b'g %04X\r' % org)
    s.run(s.at_prompt, limit)
    return bytes(s.cpu.uart_tx).decode('latin-1')


# ---------------------------------------------------------------- muldiv : tout juste
s, org = start('muldiv.asm')
out = run_to_prompt(s, org)
check('RESULTAT : OK' in out, 'muldiv : verdict OK attendu\n' + out[-300:])
check('ERREUR' not in out, 'muldiv : aucune erreur attendue')
for n in ('MUL   :', 'MULHU :', 'MULH  :', 'DIVU  :', 'REMU  :', 'DIV   :', 'REM   :'):
    check(n in out, 'muldiv : ligne ' + n)
print('muldiv (processeur juste) :', [l for l in out.splitlines() if 'RESULTAT' in l or 'REM ' in l][-2:])

# ---------------------------------------------------------------- muldiv : une panne doit être vue
real = im1emu.muldiv


def broken(fn, a, b):
    r = real(fn, a, b)
    return r ^ 1 if fn == 6 and a == 0x8000 else r


im1emu.muldiv = broken
try:
    s, org = start('muldiv.asm')
    out = run_to_prompt(s, org)
finally:
    im1emu.muldiv = real
check('RESULTAT : ECHEC' in out, 'muldiv : la panne de DIV doit donner ECHEC')
check('ERREUR DIV' in out, 'muldiv : la ligne ERREUR doit nommer DIV')
check('ERREUR MUL ' not in out and 'ERREUR REM' not in out, 'muldiv : seules les divisions sont fautives')
print('muldiv (DIV cassée)       :', [l for l in out.splitlines() if 'ERREUR' in l][:1], [l for l in out.splitlines() if 'RESULTAT' in l])

# ---------------------------------------------------------------- couleurs
s, org = start('couleurs.asm')
cpu = s.cpu
polls = [0]
_io_read = cpu.io_read


def counting_io_read(r):
    if r == 0x00:
        polls[0] += 1
    return _io_read(r)


cpu.io_read = counting_io_read
cpu.uart_rx.extend(b'g %04X\r' % org)


def wait_screen(limit=20_000_000):
    """Attend que le programme ait fini de dessiner et interroge le clavier (waitkey)."""
    polls[0] = 0
    s.run(lambda: polls[0] >= 300, limit)


wait_screen()
col = cpu.screen_colors()
check(cpu.gfx_mode == 1 and cpu.gfx_attr == 1, 'couleurs : mode graphique + couleur par case')
bad = 0
for fond in range(16):
    for encre in range(16):
        cx, cy = 8 + encre, 4 + fond
        for y in range(cy * 8, cy * 8 + 8):
            row = col[y]
            if any(row[x] != encre for x in range(cx * 8, cx * 8 + 4)) or any(row[x] != fond for x in range(cx * 8 + 4, cx * 8 + 8)):
                bad += 1
check(bad == 0, f'couleurs écran 1 : {bad} lignes de case fausses')
check(col[0][0] == 15 and col[0][4] == 0 and col[191][0] == 15, 'couleurs écran 1 : cases hors grille = blanc (gauche) sur noir (droite)')
cpu.kbd.append(0x0004)
wait_screen()
col = cpu.screen_colors()
check(all(col[y][x] == x // 16 for y in range(192) for x in range(256)), 'couleurs écran 2 : 16 barres, couleur k aux colonnes 16k à 16k+15')
cpu.kbd.append(0x0004)
wait_screen()
bm = cpu.screen_bitmap()
cadre = (all(bm[0][x] and bm[191][x] for x in range(256)) and all(bm[y][0] and bm[y][255] for y in range(192))
         and all(not bm[y][x] for y in range(1, 191) for x in range(1, 255)))
check(cadre, "couleurs écran 3 : cadre d'un point sur les 4 bords, rien au milieu")
cpu.kbd.append(0x0004)
s.run(s.at_prompt, 20_000_000)
check(cpu.gfx_mode == 0, 'couleurs : retour au mode texte')
print('couleurs : 3 écrans vérifiés, retour au moniteur')

# ---------------------------------------------------------------- clavier
s, org = start('clavier.asm')
cpu = s.cpu
cpu.uart_rx.extend(b'g %04X\r' % org)
s.run(lambda: b'---' in bytes(cpu.uart_tx), 5_000_000)
txt0 = len(cpu.uart_tx)
cpu.kbd.append(0x0204)       # Maj + A (code HID 04)
cpu.kbd.append(0x0028)       # Entrée (code HID 28)
s.run(lambda: bytes(cpu.uart_tx[txt0:]).count(b'evenement') >= 2 and bytes(cpu.uart_tx).endswith(b'\r'), 5_000_000)
shown = bytes(cpu.uart_tx[txt0:]).decode('latin-1')
check('0204' in shown and '0028' in shown, 'clavier : événements 0204 et 0028 affichés : ' + repr(shown))
cpu.kbd.append(0x0029)       # Échap = fin
s.run(s.at_prompt, 5_000_000)
print('clavier : événements affichés :', repr(shown.strip()))

print('ECHECS :', fails)
sys.exit(1 if fails else 0)
