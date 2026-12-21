import os, sys, collections
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..', 'outils'))
import gen, gfx_model as gm
C = collections.Counter()
def run(words):
    m = gm.Moteur(None, tri_2d=True, geo=True)
    i = 0
    while i < len(words):
        w = words[i]
        if w >= 0x10000:
            m.reset(); i += 1 + (gen.LEN[words[i+1]>>8] if w == gen.MARK_ABORT else 0); continue
        code = w >> 8; n = gen.LEN[code]
        if code == 0x13:
            x, y, z = (gm._s16(v) for v in words[i+1:i+4])
            xe, ye, ze = gm.geo_transformer(m.m, m.t, x, y, z)
            raw = [(sum(m.m[3*r+c]*(x,y,z)[c] for c in range(3)) + 8192 >> 14) + m.t[r] for r in range(3)]
            for r in range(3):
                if raw[r] > 32767: C['sat+'] += 1
                if raw[r] < -32768: C['sat-'] += 1
            if ze <= m.near:
                C['derriere'] += 1
                if ze == m.near: C['ze==near'] += 1
                if ze < 0: C['ze<0'] += 1
                if ze == 0: C['ze==0'] += 1
            else:
                if ze == m.near + 1: C['ze==near+1'] += 1
                xs, ys, zs, fl = gm.geo_projeter(xe, ye, ze, m.cx, m.cy, m.f, m.K, m.near)
                C['K>=ze' if m.K >= ze else 'K<ze'] += 1
                if m.K == 0: C['K==0'] += 1
                if m.f == 0: C['f==0'] += 1
                if m.near == 0: C['near==0'] += 1
                if fl == 2:
                    C['hors'] += 1
                    if xs > 32767: C['xs>max'] += 1
                    if xs < -32768: C['xs<min'] += 1
                    if ys > 32767: C['ys>max'] += 1
                    if ys < -32768: C['ys<min'] += 1
                else:
                    C['ok'] += 1
                    for nm, v in (('xs', xs), ('ys', ys)):
                        if v in (32767, -32768): C[nm + ' bord exact'] += 1
                if xe < 0: C['xe<0'] += 1
                if ye < 0: C['ye<0'] += 1
                if xe*m.f == 0: C['xe*f==0'] += 1
            C['VERTEX'] += 1
        m.execute(words[i:i+n]); i += n
    return
for (k, s, z) in (('scene', 11, 40), ('dirige', 13, 40), ('hors', 15, 25), ('scene', 1, 6)):
    run(gen.stream(k, s, z))
for k, v in sorted(C.items()): print(k, v)
