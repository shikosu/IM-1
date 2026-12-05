#!/usr/bin/env python3
"""Test de MUL/DIV (ISA v1.1, rapport 08 §3.5) : assembleur, émulateur et un 2e calcul Python indépendant.

Trois choses sont vérifiées pour chaque vecteur (fn, a, b) :
  1. l'assembleur produit le bon mot de 16 bits ;
  2. l'émulateur (im1emu.py) donne le même résultat qu'un calcul fait AUTREMENT (ici : division en flottants
     puis troncature vers 0, alors que l'émulateur divise les valeurs absolues) ;
  3. la durée en cycles est celle du matériel (3 cycles, +17 pour une vraie division).
Il écrit aussi build/md_vectors.hex (4 mots par vecteur : fn, a, b, résultat) : le banc Verilog tb_cpu_ref.v
(section T22) fait exécuter les mêmes vecteurs par le CPU et compare avec ce fichier. Verilog, émulateur et
Python doivent donc donner tous les trois les mêmes résultats.
Lancer : python3 outils/test_muldiv_emu.py   (dernière ligne : « ECHECS : 0 »)
"""
import os, random, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from im1asm import Asm
from im1emu import IM1, Halt

NAMES = {0: 'MUL', 1: 'MULHU', 2: 'MULH', 4: 'DIVU', 5: 'REMU', 6: 'DIV', 7: 'REM'}
HARD = [0x0000, 0x0001, 0x0002, 0x0003, 0x0007, 0x7FFF, 0x8000, 0x8001,
        0xFFFF, 0xFFFE, 0x00FF, 0x0100, 0x5555, 0xAAAA, 0x1234, 0xFF01]


def signed(x):
    return x - 0x10000 if x & 0x8000 else x


def ref(fn, a, b):
    """Deuxième calcul, indépendant de im1emu.muldiv : flottants + troncature vers 0."""
    sa, sb = signed(a), signed(b)
    if fn == 0:
        return (sa * sb) & 0xFFFF                    # le même mot de poids faible, signé ou non
    if fn == 1:
        return (a * b) >> 16
    if fn == 2:
        return ((sa * sb) >> 16) & 0xFFFF
    if b == 0:
        return 0xFFFF if fn in (4, 6) else a
    if fn in (4, 5):
        q = int(a / b)                               # flottant exact sur 16 bits, troncature = arrondi vers 0
        return q if fn == 4 else (a - q * b) & 0xFFFF
    q = int(sa / sb)
    return q & 0xFFFF if fn == 6 else (sa - q * sb) & 0xFFFF


def vectors():
    v = [(fn, a, b) for fn in NAMES for a in HARD for b in HARD]
    rnd = random.Random(20261205)
    for n in range(3000):
        a, b = rnd.getrandbits(16), rnd.getrandbits(16)
        if n % 4 == 1:
            b &= 0x00FF
        elif n % 4 == 2:
            b &= 0x000F
        elif n % 4 == 3:
            a = (0xFF00 if a & 0x80 else 0) | (a & 0xFF)
        v.append((rnd.choice(list(NAMES)), a, b))
    return v


def main():
    fails = 0
    def bad(msg):
        nonlocal fails
        fails += 1
        if fails <= 10:
            print('ECHEC', msg)

    # 1. encodage : l'exemple du rapport 08 et les 7 mnémoniques
    for fn, name in NAMES.items():
        asm = Asm(f'{name} R1, R2, R3\n')
        asm.assemble()
        want = 0xA000 | 1 << 9 | 2 << 6 | 3 << 3 | fn
        if asm.mem[0] != want:
            bad(f'encodage {name} : {asm.mem[0]:04X} au lieu de {want:04X}')
    asm = Asm('MUL R1, R2, R3\n'); asm.assemble()
    if asm.mem[0] != 0xA298:
        bad('MUL R1, R2, R3 devrait valoir 0xA298')

    # 2 et 3. émulateur contre le calcul indépendant, durée
    vec = vectors()
    out = []
    for fn, a, b in vec:
        asm = Asm(f'LI R1, {a}\nLI R2, {b}\n{NAMES[fn]} R3, R1, R2\nHALT\n'); asm.assemble()
        m = IM1()
        for ad, w in asm.mem.items():
            m.mem[ad] = w
        try:
            while True:
                m.step()
        except Halt:
            pass
        want = ref(fn, a, b)
        if m.r[3] != want:
            bad(f'{NAMES[fn]} {a:04X}, {b:04X} : emulateur {m.r[3]:04X}, calcul independant {want:04X}')
        cyc = 6 * 3 + (17 if fn >= 4 and b != 0 else 0)
        if m.cycles != cyc:
            bad(f'{NAMES[fn]} {a:04X}, {b:04X} : {m.cycles} cycles au lieu de {cyc}')
        if (m.Z, m.N, m.C, m.V) != (0, 0, 0, 0):
            bad(f'{NAMES[fn]} {a:04X}, {b:04X} : les drapeaux ont change')
        out.append((fn, a, b, want))

    # cas connus à la main
    known = [(6, 0x8000, 0xFFFF, 0x8000), (7, 0x8000, 0xFFFF, 0x0000), (6, 0xFFF7, 2, 0xFFFC), (7, 0xFFF7, 2, 0xFFFF),
             (4, 7, 0, 0xFFFF), (5, 7, 0, 7), (6, 7, 0, 0xFFFF), (7, 0x8005, 0, 0x8005), (1, 0xFFFF, 0xFFFF, 0xFFFE),
             (2, 0xFFFF, 0xFFFF, 0x0000), (2, 0x8000, 0x8000, 0x4000), (0, 0xFFFF, 0xFFFF, 0x0001)]
    for fn, a, b, want in known:
        if ref(fn, a, b) != want:
            bad(f'calcul independant, cas connu {NAMES[fn]} {a:04X}, {b:04X} : {ref(fn, a, b):04X} au lieu de {want:04X}')

    os.makedirs('build', exist_ok=True)
    with open('build/md_vectors.hex', 'w') as f:
        for fn, a, b, y in out:
            f.write(f'{fn:04x} {a:04x} {b:04x} {y:04x}\n')
    print(f'{len(vec)} vecteurs (toutes les paires difficiles x 7 operations + 3000 au hasard)')
    print(f'ECHECS : {fails}')
    return fails


if __name__ == '__main__':
    sys.exit(1 if main() else 0)
