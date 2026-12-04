#!/usr/bin/env python3
"""Convertit un .hex annoté (commentaires, repères @adresse) en .hex BRUT pour Gowin.
Le $readmemh de Gowin est fragile : il tronque les adresses @xxx à la largeur de la donnée et
n'aime pas forcément les commentaires. Sortie : N mots hexa consécutifs de 4 chiffres, un par
ligne, de l'adresse 0 à N-1 (les trous sont remplis de 0000). Les adresses ≥ N sont à 0.
Usage : densehex.py annote.hex brut.hex [N=4096]
"""
import sys
src, dst = sys.argv[1], sys.argv[2]
n = int(sys.argv[3]) if len(sys.argv) > 3 else 4096
mem, a = [0] * n, 0
for line in open(src):
    t = line.split('//')[0].strip()
    if not t: continue
    if t[0] == '@': a = int(t[1:], 16); continue
    assert a < n, f'adresse 0x{a:X} au-dela de {n}'
    mem[a] = int(t, 16); a += 1
open(dst, 'w').write('\n'.join(f'{w:04X}' for w in mem) + '\n')
print(f'{dst} : {n} mots, {sum(1 for w in mem if w)} non nuls')
