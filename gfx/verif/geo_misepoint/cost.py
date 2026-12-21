import sys, collections
sys.path.insert(0,'.')
import gen, gfx_model as gm
words = [int(l,16) for l in open('cmds.hex')]
H = [int(l.split()[1]) for l in open('out.log') if l.startswith('H ')]
Wc = [(int(l.split()[1])) for l in open('out.log') if l.startswith('W ')]
# classer chaque commande avec le modele
m = gen.Rec()
cls = []
i = 0
while i < len(words):
    w = words[i]; code = w >> 8; n = gen.LEN[code]
    c = None
    if code == 0x11: c = 'SET_MATRIX'
    elif code == 0x12: c = 'SET_VIEW'
    elif code == 0x13:
        x, y, z = (gm._s16(v) for v in words[i+1:i+4])
        xe, ye, ze = gm.geo_transformer(m.m, m.t, x, y, z)
        if ze <= m.near: c = 'VERTEX derriere'
        else:
            xs, ys, zs, fl = gm.geo_projeter(xe, ye, ze, m.cx, m.cy, m.f, m.K, m.near)
            c = 'VERTEX projete (%s, %s)' % ('hors' if fl == 2 else 'dans', 'K>=ze' if m.K >= ze else 'K<ze')
    else:
        n0 = len(m.ev); r0 = m.compteurs['rej']
        m.execute(words[i:i+n])
        c = 'TRI accepte' if len(m.ev) > n0 and m.ev[-1][0] == 'T' else 'TRI rejete'
        i += n; cls.append(c); continue
    m.execute(words[i:i+n]); i += n; cls.append(c)
assert len(cls) == len(H), (len(cls), len(H))
stat = collections.defaultdict(list)
for k in range(len(H) - 1):
    stat[cls[k]].append(H[k+1] - H[k])
for k in sorted(stat):
    v = stat[k]
    print('%-34s n=%5d  min %3d  moy %6.1f  max %3d' % (k, len(v), min(v), sum(v)/len(v), max(v)))
