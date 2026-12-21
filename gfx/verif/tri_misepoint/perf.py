import sys, random
from mk import *
# perf.py dir L state n : n triangles rectangles-droits de jambe L (pixels), z croissant
def perf(d, L, state, n, W=160, H=90, seed=3):
    rng = random.Random(seed)
    w = setup(W, H, state=state, zbase=0x4000)
    for k in range(n):
        x = rng.randrange(0, int(16 * (W - L - 1))); y = rng.randrange(0, int(16 * (H - L - 1)))
        l = int(16 * L)
        z = 100 + 600 * k
        c = [0xF800, 0x07E0, 0x001F]
        w += G.tri_2d_mots((x, y, z, c[0]), (x + l, y, z, c[1]), (x, y + l, z, c[2]))
    m = build(d, w, ZN=0x6000, rnd=False)
    clr = W * H * 2
    npx = (m.compteurs['pix'] - clr) // (2 if state & 2 else 1)
    print(d, 'L', L, 'state', state, 'px/tri', npx / n, 'pix', m.compteurs['pix'], 'boite', m.acces['boite'] / n)
if __name__ == '__main__':
    perf(sys.argv[1], float(sys.argv[2]), int(sys.argv[3], 0), int(sys.argv[4]))
