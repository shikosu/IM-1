#!/usr/bin/env python3
"""Test de l'édition de ligne du moniteur (readline) dans l'émulateur : curseur mobile, insertion, Suppr, Début/Fin,
historique (↑ ↓), flèches du terminal (ESC [ A..D) ET du clavier USB (codes HID). Le test appelle readline par la table de saut
(0x14) depuis un petit programme, puis compare : le tampon BUF, la longueur renvoyée et la ligne affichée à l'écran (HDMI).
Usage : python3 outils/test_readline_emu.py   (depuis le dossier ref/)"""
import os, sys
sys.path.insert(0, os.path.dirname(__file__))
from fs_test_util import *

UP, DOWN, RIGHT, LEFT = b'\x1b[A', b'\x1b[B', b'\x1b[C', b'\x1b[D'
HOME_, END_ = b'\x1b[H', b'\x1b[F'
DEL = b'\x04'
fails = 0

PROG = Asm('''
.org 0x1000
PUSH R7
LLI R5, 0x14
JALR R7, R5, 0
LI R2, 0x2000
SW R1, 0(R2)
POP R7
RET
''').assemble()


def start():
    sess, card = new_session(im1emu.SDCard(64) if False else load_card(make_blank()))
    for a, w in PROG.items():
        sess.cpu.mem[a] = w & 0xFFFF
    return sess


def make_blank():
    p = f'build/rl_{os.getpid()}.img'
    make_image(p, size_mb=40, spc=1, files={})
    return p


def edit(sess, keys, prefix=b''):
    """Lance le programme, tape prefix + keys + Entrée ; renvoie (BUF, longueur, ligne affichée)."""
    cpu = sess.cpu
    cpu.uart_rx.extend(b'g 1000\r' + prefix + keys + b'\r')
    sess.run(lambda: not cpu.uart_rx, 60_000_000)
    sess.wait_prompt(60_000_000)
    n = cpu.mem[0x2000]
    buf = ''.join(chr(cpu.mem[0x0F10 + i]) for i in range(n))
    lines = sess.vram_text()
    idx = max(i for i, l in enumerate(lines) if l.startswith('>'))
    return buf, n, lines[idx - 1]


def check(name, got, want):
    global fails
    ok = got == want
    print(('OK     ' if ok else 'ECHEC  ') + name + ('' if ok else f'  obtenu {got!r}, attendu {want!r}'))
    if not ok:
        fails += 1


def case(sess, name, keys, want, prefix=b''):
    buf, n, screen = edit(sess, keys, prefix)
    check(name + ' (tampon)', buf, want)
    check(name + ' (longueur)', n, len(want))
    check(name + ' (écran)', screen.lstrip(), want) if not prefix else check(name + ' (écran)', screen.rstrip().endswith(want), True)


s = start()
# --- édition simple ---
case(s, 'texte simple', b'abc', 'abc')
case(s, 'insertion au milieu', b'abc' + LEFT + LEFT + b'X', 'aXbc')
case(s, 'Début puis insertion', b'abcd' + HOME_ + b'Z', 'Zabcd')
case(s, 'Fin', b'abcd' + HOME_ + END_ + b'!', 'abcd!')
case(s, 'flèche gauche/droite', b'abcd' + LEFT + LEFT + LEFT + RIGHT + b'Q', 'abQcd')
case(s, 'retour arrière au milieu', b'abcd' + LEFT + LEFT + b'\x08', 'acd')
case(s, 'retour arrière en fin', b'abcd\x08\x08', 'ab')
case(s, 'Suppr', b'abcd' + HOME_ + RIGHT + DEL, 'acd')
case(s, 'Suppr en fin : rien', b'abc' + DEL, 'abc')
case(s, 'gauche au début : rien', b'ab' + HOME_ + LEFT + LEFT + b'X', 'Xab')
case(s, 'Ctrl-B/F/A/E', b'ab\x02\x02\x06X\x01Y\x05Z', 'YaXbZ')
case(s, 'ESC seul ignoré', b'a\x1bb', 'a')   # ESC suivi de b : la séquence n'est pas reconnue, on perd b
case(s, 'ligne pleine (79)', b'x' * 85, 'x' * 79)
case(s, 'effacer tout', b'abc\x08\x08\x08\x08\x08', '')
# --- historique : de bout en bout avec de vraies commandes « r adresse » du moniteur ---
def fresh():
    ss = start()
    for i in range(16):
        ss.cpu.mem[0x1F00 + i] = 0x1000 + i
    return ss

def cmd(ss, text):
    return ss.line(text)

def last(out):
    return [l for l in out.replace('\r', '\n').split('\n') if ':' in l][-1].strip().lstrip('> ').strip()

def hcase(name, got, want):
    check(name, last(got), want)

h = fresh()
for i in range(3):
    cmd(h, f'r 1F0{i}')
hcase('historique ↑', cmd(h, '\x1b[A'), '1F02: 1002')
h = fresh()
for i in range(4):
    cmd(h, f'r 1F0{i}')
hcase('↑ (dernière commande)', cmd(h, '\x1b[A'), '1F03: 1003')
h = fresh()
for i in range(4):
    cmd(h, f'r 1F0{i}')
hcase('↑↑', cmd(h, '\x1b[A\x1b[A'), '1F02: 1002')
h = fresh()
for i in range(4):
    cmd(h, f'r 1F0{i}')
hcase('↑↑↑', cmd(h, '\x1b[A' * 3), '1F01: 1001')
h = fresh()
for i in range(4):
    cmd(h, f'r 1F0{i}')
hcase('↑↑↑↓', cmd(h, '\x1b[A' * 3 + '\x1b[B'), '1F02: 1002')
h = fresh()
for i in range(4):
    cmd(h, f'r 1F0{i}')
hcase('↑ puis retour arrière + chiffre', cmd(h, '\x1b[A\x08' + '5'), '1F05: 1005')
h = fresh()
for i in range(4):
    cmd(h, f'r 1F0{i}')
hcase('↑ ← retour arrière + insertion au milieu (r 1F03 → r 1F73)', cmd(h, '\x1b[A\x1b[D' + '\x08' + '7'), '1F73: 0000')
h = fresh()
for i in range(6):
    cmd(h, f'r 1F0{i}')
hcase('4 lignes au plus (↑ x9)', cmd(h, '\x1b[A' * 9), '1F02: 1002')
h = fresh()
cmd(h, 'r 1F04')
cmd(h, 'r ' + 'f' * 40)        # trop longue (> 31) : n'est pas mémorisée
hcase('ligne longue non mémorisée', cmd(h, '\x1b[A'), '1F04: 1004')
cmd(h, '')                      # ligne vide : pas mémorisée non plus
hcase('ligne vide non mémorisée', cmd(h, '\x1b[A'), '1F04: 1004')
h = fresh()
cmd(h, 'r 1F09')
out = cmd(h, '\x1b[A\x1b[B')   # ↑ puis ↓ : ligne vide, rien n'est exécuté
check('↑ puis ↓ = ligne vide (aucune commande exécutée)', '1F09: 1009' in out, False)
# Ctrl-P / Ctrl-N comme ↑ ↓
hcase('Ctrl-P', cmd(h, '\x10'), '1F09: 1009')
# --- clavier USB : historique ---
S = 0x0200
def hid_line(text):
    m = {'r': 0x15, ' ': 0x2C, '1': 0x1E | S, '0': 0x27 | S, 'F': 0x09 | S, '3': 0x20 | S, '2': 0x1F | S}
    return [m[c] for c in text] + [0x28]
h = fresh()
cpu = h.cpu
start_n = len(cpu.uart_tx)
for t in ('r 1F02', 'r 1F03'):
    cpu.kbd.extend(hid_line(t))
    h.run(lambda: not cpu.kbd, 60_000_000)
    h.wait_prompt(60_000_000)
n0 = len(cpu.uart_tx)
cpu.kbd.extend([0x52, 0x52, 0x28])      # ↑ ↑ Entrée : rappelle « r 1F02 »
h.run(lambda: not cpu.kbd, 60_000_000)
h.wait_prompt(60_000_000)
tail = bytes(cpu.uart_tx[n0:]).decode('utf-8', 'replace')
check('USB ↑↑ Entrée relance r 1F02', '1F02: 1002' in tail, True)
print('ECHECS :', fails)
sys.exit(1 if fails else 0)
