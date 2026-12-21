#!/usr/bin/env python3
import sys, pickle
log = sys.argv[1]
exp = pickle.load(open('exp.pkl', 'rb'))
got = []
ws = []
skip = False
for line in open(log):
    t = line.split()
    if not t: continue
    if t[0] == 'A': skip = True; ws = []; continue
    if t[0] == 'RST':
        skip = False; ws = []; got.append(('RST',)); continue
    if skip: continue
    if t[0] == 'W':
        ws.append(int(t[2], 16))
        if len(ws) == 13:
            got.append(('T', ws)); ws = []
    elif t[0] == 'R': got.append(('R',))
    elif t[0] == 'V':
        n = int(t[1]); xs, ys, zs, c = (int(x, 16) if 'x' not in x else -1 for x in t[2:6]); fl = int(t[6])
        got.append(('V', n, xs, ys, zs, c, fl))
    elif t[0] == 'TIMEOUT': print('ECHEC TIMEOUT'); sys.exit(1)
def norm(e):
    if e[0] == 'V':
        _, n, xs, ys, zs, c, fl = e
        if fl == 1:   # derriere : seulement c et le drapeau
            return ('V', n, c, fl)
        return ('V', n, xs & 0xFFFF, ys & 0xFFFF, zs & 0xFFFF, c, fl)
    return e
# attendu : les evenements du modele d'un TRI abandonne sont a ignorer : le modele ne l'a pas execute (marqueur) donc rien
exp2 = [norm(e) for e in exp]
got2 = [norm(e) for e in got]
nv = sum(1 for e in exp2 if e[0] == 'V'); nt = sum(1 for e in exp2 if e[0] == 'T'); nr = sum(1 for e in exp2 if e[0] == 'R')
if exp2 == got2:
    print('OK : %d evenements identiques (V %d, TRI_2D %d, rejets cache %d)' % (len(exp2), nv, nt, nr))
else:
    for i, (a, b) in enumerate(zip(exp2, got2)):
        if a != b:
            print('ECHEC evenement', i, '\n attendu', a, '\n obtenu ', b); break
    else:
        print('ECHEC longueurs', len(exp2), len(got2))
    sys.exit(1)
