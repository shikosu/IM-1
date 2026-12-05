#!/usr/bin/env python3
"""mkimx.py : assemble un programme IM-1 et fabrique un fichier .IMX pour la commande RUN du moniteur.

Format .IMX : le 1er mot est l'adresse de chargement (et d'exécution), puis les mots du programme ;
chaque mot = 2 octets, octet haut d'abord. Le programme doit tenir en un seul bloc (un seul .org).
Les macros d'outils/asmpp.py (LDV, STV, BEQI…) sont acceptées.
Usage : python3 outils/mkimx.py programme.asm [sortie.imx]
"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import asmpp
from im1asm import Asm, AsmError, expand_includes


def build(path):
    text = asmpp.expand(expand_includes(open(path, encoding='utf-8').read(), os.path.dirname(os.path.abspath(path))))
    mem = Asm(text).assemble()
    adr = sorted(mem)
    if not adr:
        raise SystemExit('programme vide')
    if adr != list(range(adr[0], adr[-1] + 1)):
        raise SystemExit('le programme a des trous : un seul bloc .org est attendu')
    if adr[0] < 0x1000 or adr[-1] >= 0x7C00:
        raise SystemExit(f'le programme doit se trouver entre 0x1000 et 0x7BFF (là : {adr[0]:04X}-{adr[-1]:04X})')
    words = [adr[0]] + [mem[a] & 0xFFFF for a in adr]
    return b''.join(w.to_bytes(2, 'big') for w in words), adr[0], len(adr)


if __name__ == '__main__':
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    src = sys.argv[1]
    dst = sys.argv[2] if len(sys.argv) > 2 else os.path.splitext(src)[0] + '.imx'
    try:
        data, start, n = build(src)
    except AsmError as e:
        raise SystemExit(f"erreur d'assemblage : {e}")
    open(dst, 'wb').write(data)
    print(f'{dst} : {n} mots à partir de 0x{start:04X} ({len(data)} octets)')
