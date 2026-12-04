#!/usr/bin/env python3
"""Assemble un .asm IM-1 et affiche les lignes à TAPER dans le moniteur (commande E puis G).
Usage : python3 outils/asm2words.py exemples/alpha.asm
Le programme doit tenir dans un seul bloc (un seul .org, pas de trou)."""
import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from im1asm import Asm
a = Asm(open(sys.argv[1], encoding='utf-8').read())
mem = a.assemble()
adr = sorted(mem)
lo, hi = adr[0], adr[-1]
assert adr == list(range(lo, hi + 1)), 'le programme a des trous : un seul bloc .org est attendu'
print(f'e {lo:04X}')
for x in adr:
    print(f'{mem[x]:04X}')
print('                      <- ligne vide (juste Entree) pour finir la saisie')
print(f'g {lo:04X}')
