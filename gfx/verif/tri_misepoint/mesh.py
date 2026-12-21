import sys, random
from mk import *
# maillage sans trou ni doublon : rectangle [X0, X0+W] x [Y0, Y0+H] (pixels), nx x ny cellules, sommets intérieurs jitterés (1/16 px)
def mesh(seed, W=40, H=30, nx=6, ny=5, X0=3, Y0=2, state=0, gour=False):
    rng = random.Random(seed)
    xs = [[16 * (X0 + (W * i) // nx) for i in range(nx + 1)] for _ in range(ny + 1)]
    ys = [[16 * (Y0 + (H * j) // ny) for i in range(nx + 1)] for j in range(ny + 1)]
    cw, ch = 16 * W // nx, 16 * H // ny
    vx = [[xs[j][i] for i in range(nx + 1)] for j in range(ny + 1)]
    vy = [[ys[j][i] for i in range(nx + 1)] for j in range(ny + 1)]
    for j in range(1, ny):
        for i in range(1, nx):
            vx[j][i] += rng.randrange(-cw // 3, cw // 3 + 1); vy[j][i] += rng.randrange(-ch // 3, ch // 3 + 1)
    zc = lambda: rng.randrange(65536)
    col = lambda: rng.randrange(1, 65536)
    tris = []
    for j in range(ny):
        for i in range(nx):
            a, b, c, d = (i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)
            ts = [(a, b, c), (a, c, d)] if rng.random() < .5 else [(a, b, d), (b, c, d)]
            for t in ts:
                t = list(t)
                k = rng.randrange(3); t = t[k:] + t[:k]
                if rng.random() < .5: t = [t[0], t[2], t[1]]
                tris.append([(vx[p[1]][p[0]], vy[p[1]][p[0]], zc(), col()) for p in t])
    rng.shuffle(tris)
    w = []
    for t in tris: w += G.tri_2d_mots(*t)
    return setup(48, 36, state=state) + [G._hdr(G.C_SET_STATE), state] + w, W * H, len(tris)
if __name__ == '__main__':
    seed = int(sys.argv[1]); st = int(sys.argv[2], 0)
    words, area, nt = mesh(seed, state=st)
    m = build('mesh_%d_%d' % (seed, st), words, ZN=0x6000, rnd=False)
    # attendu : couleur = W*H mots écrits (état sans Z) en plus du CLEAR
    clr = 48 * 36 * 2
    print('mesh', seed, st, 'tri', nt, 'pix', m.compteurs['pix'], 'attendu', clr + area * (2 if st & 2 else 1), 'rej', m.compteurs['rej'])
