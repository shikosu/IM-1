#!/usr/bin/env python3
"""Banc rtl7 : fabrique cmds.hex (flux de commandes 0x11-0x14 + marqueurs) et calcule les evenements attendus avec le modele."""
import os, sys, random
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..', 'outils'))
import gfx_model as gm

MARK_RESET, MARK_ABORT = 0x10000, 0x10002
LEN = {0x11: 13, 0x12: 6, 0x13: 5, 0x14: 2}


def geo_only(words):
    """Garde les commandes 0x11-0x14 d'une liste complete de commandes."""
    out, i = [], 0
    while i < len(words):
        h = words[i]; code = h >> 8
        n = gm.LONGUEURS.get(code, 1)
        if code in LEN:
            out += words[i:i + n]
        i += n
    return out


class Rec(gm.Moteur):
    def __init__(self):
        super().__init__(None, tri_2d=True, geo=True)
        self.ev = []

    def _tri_v(self, v):
        self.ev.append(('T', gm.tri_2d_mots(*v)))

    def _tri_cache(self, i0, i1, i2):
        r0 = self.compteurs['rej']
        super()._tri_cache(i0, i1, i2)
        if self.compteurs['rej'] > r0:
            self.ev.append(('R',))


def attendu(words, dump):
    """Evenements attendus : ('T', 13 mots) | ('R',) | ('V', n, xs, ys, zs, c, flag) (dump) ; marqueurs : reset du modele."""
    m = Rec()
    i = 0
    nv = nt = nr = 0
    while i < len(words):
        w = words[i]
        if w >= 0x10000:
            if w == MARK_ABORT:
                i += 1 + LEN[words[i + 1] >> 8] - 1 + 1
                m.reset(); m.ev.append(('RST',))
                continue
            m.reset(); m.ev.append(('RST',))
            i += 1
            continue
        code = w >> 8
        n = LEN[code]
        m.execute(words[i:i + n])
        if code == 0x13 and dump:
            e = m.cache[w & 0xFF]
            xs, ys, zs, c, fl = e
            m.ev.append(('V', w & 0xFF, xs, ys, zs, c, fl))
        i += n
    return m.ev


def write_cmds(words, path='cmds.hex'):
    with open(path, 'w') as f:
        for w in words:
            f.write('%05x\n' % w)


def vue_dirigee(rng, w=640, h=360):
    return gm.set_view_mots(rng.choice((16 * (w // 2), 0, -32768, 32767, rng.randrange(-32768, 32768))),
                            rng.choice((16 * (h // 2), 0, -32768, 32767, rng.randrange(-32768, 32768))),
                            rng.choice((1, 255, 256, 400, 1023, rng.randrange(0, 1024))),
                            rng.choice((0, 1, 255, 256, 257, 320, 65535, 32767, 32768, rng.randrange(65536))),
                            rng.choice((0, 1, 2, 32767, 100, rng.randrange(0, 32768))))


def hors_format(rng, nb):
    """Sommets dont xs ou ys tombe a +-1 d'un bord de [-32768, 32767] (4 bords) : identite, ze petit."""
    words = gm.set_matrix_mots([16384, 0, 0, 0, 16384, 0, 0, 0, 16384], (0, 0, 0))
    idx = 0
    tris = []
    for _ in range(nb):
        f = rng.choice((1, 3, 400, 1023))
        ze = rng.choice((1, 2, 7, 100, 1000, 32767))
        near = rng.choice((0, 0, 1, ze - 1 if ze > 1 else 0))
        x = rng.randrange(-32768, 32768); y = rng.randrange(-32768, 32768)
        # centre tel que xs vise un bord
        _, _, _, _ = gm.geo_projeter(x, y, ze, 0, 0, f, 1000, near)
        nx, ny = x * f, y * f
        qx = ((abs(nx) * 16 + (ze >> 1)) // ze) * (1 if nx > 0 else -1 if nx < 0 else 0)
        qy = ((abs(ny) * 16 + (ze >> 1)) // ze) * (1 if ny > 0 else -1 if ny < 0 else 0)
        cible_x = rng.choice((32765, 32766, 32767, 32768, 32769, -32769, -32768, -32767, -32766, -32770))
        cible_y = rng.choice((32765, 32766, 32767, 32768, 32769, -32769, -32768, -32767, -32766, -32770))
        cx = cible_x - qx; cy = cible_y + qy
        if not (-32768 <= cx <= 32767 and -32768 <= cy <= 32767):
            cx = max(-32768, min(32767, cx)); cy = max(-32768, min(32767, cy))
        words += gm.set_view_mots(cx, cy, f, rng.choice((1000, 65535, 0, ze, ze, ze - 1, ze + 1, rng.randrange(65536))) & 0xFFFF, near)
        words += gm.vertex_mots(idx % 256, x, y, ze, rng.randrange(65536))
        idx += 1
        if idx % 3 == 0:
            words += gm.tri_mots(idx - 3, idx - 2, idx - 1)
    return words


def aleatoire_dirige(rng, nv):
    """VERTEX/TRI/SET_MATRIX/SET_VIEW tres varies, valeurs extremes ; TRI sur des indices parfois jamais ecrits."""
    words = []
    pool = list(range(rng.choice((8, 20, 256))))
    for _ in range(nv):
        r = rng.random()
        if r < 0.06:
            words += gm.set_matrix_mots([rng.choice((16384, -16384, 0, 32767, -32768, 8192, -8192, 4096, 12288, -12288, 1, -1, rng.randrange(-32768, 32768))) for _ in range(9)],
                                        [rng.choice((0, 500, -500, 32767, -32768, rng.randrange(-32768, 32768))) for _ in range(3)])
        elif r < 0.10:
            words += vue_dirigee(rng)
        elif r < 0.62:
            ex = rng.random() < 0.3
            c = (lambda: rng.choice((0, 1, -1, 32767, -32768, 32766, -32767, rng.randrange(-32768, 32768)))) if ex else (lambda: rng.randrange(-600, 601))
            words += gm.vertex_mots(rng.choice(pool), c(), c(), c(), rng.randrange(65536))
        else:
            words += gm.tri_mots(*[rng.choice(pool) if rng.random() < 0.97 else rng.randrange(256) for _ in range(3)])
    return words


def stream(kind, seed, size=0):
    rng = random.Random(seed)
    w = []
    if kind == 'cube':
        w += geo_only(gm.set_view_mots(16 * 320, 16 * 180, 400, 320, 1))
        for a in range(0, 360, 15):
            w += geo_only(gm.cube(a, 150, 1.0, (0, 0, 700 + 10 * (a % 5))))
        w += geo_only(gm.cube(10, 150, 1.0, (0, 0, 20)))      # tres pres
        w += geo_only(gm.cube(10, 150, 1.0, (0, 0, -300)))    # derriere
    elif kind == 'scene':
        for s in range(size):
            w += geo_only(gm.scene_aleatoire(random.Random(seed * 1000 + s), n=rng.choice((4, 8, 12))))
            if s % 7 == 3:
                w.append(MARK_RESET)
    elif kind == 'cout':
        w += geo_only(gm.set_view_mots(16 * 320, 16 * 180, 400, 320, 1))
        for s in range(size):
            w += geo_only(gm.scene_aleatoire(random.Random(seed * 1000 + s), n=rng.choice((4, 8, 12))))
        w += geo_only(gm.cube(20)) * 3
    elif kind == 'dirige':
        for s in range(size):
            w += aleatoire_dirige(rng, 200)
            if s % 5 == 1:
                w.append(MARK_RESET)
            if s % 9 == 4:
                w.append(MARK_ABORT); w += aleatoire_dirige(rng, 1)[:0] or gm.vertex_mots(5, 100, 100, 300, 1)
    elif kind == 'inval':
        # remplit les 256 entrees, reset, puis TRI sur toutes sortes d'indices (dont 0, 127, 128, 254, 255) : tout doit etre rejete
        for rep in range(size):
            w += geo_only(gm.set_view_mots(16 * 320, 16 * 180, 400, 320, 1))
            w += geo_only(gm.set_matrix_mots([16384, 0, 0, 0, 16384, 0, 0, 0, 16384], (0, 0, 500)))
            for i in range(256):
                w += gm.vertex_mots(i, rng.randrange(-200, 200), rng.randrange(-200, 200), rng.randrange(0, 50), rng.randrange(65536))
            w += gm.tri_mots(255, 254, 253) + gm.tri_mots(0, 1, 2) + gm.tri_mots(128, 127, 129)   # acceptes (ou D = 0)
            w.append(MARK_RESET)
            for _ in range(60):
                w += gm.tri_mots(*[rng.choice((0, 1, 127, 128, 254, 255, rng.randrange(256))) for _ in range(3)])
            w += gm.vertex_mots(255, 10, 10, 10, 5) + gm.vertex_mots(254, 100, 10, 10, 5) + gm.vertex_mots(0, 10, 100, 10, 5)
            w += gm.tri_mots(255, 254, 0) + gm.tri_mots(255, 254, 1) + gm.tri_mots(255, 254, 253)
    elif kind == 'hors':
        for s in range(size):
            w += hors_format(rng, 90)
    elif kind == 'abort':
        for s in range(size):
            for _ in range(rng.randrange(1, 6)):
                w += aleatoire_dirige(rng, rng.randrange(1, 12))
            w.append(MARK_ABORT)
            w += rng.choice((gm.vertex_mots(rng.randrange(256), 100, 50, 300, 7), gm.set_matrix_mots([16384] * 9, (1, 2, 3)),
                             gm.tri_mots(0, 1, 2), gm.set_view_mots(1, 2, 3, 4, 5), gm.cube(30)[:13]))
            if rng.random() < 0.7:
                w += geo_only(gm.set_view_mots(16 * 320, 16 * 180, 400, 320, 1)) + geo_only(gm.cube(rng.randrange(360)))
                if rng.random() < 0.5:                   # des sommets du cube sans reset avant les TRI : l'ancien cache ne doit pas survivre
                    w += geo_only(gm.cube_tri_mots(0))
    return w


if __name__ == '__main__':
    kind, seed, size = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
    dump = int(sys.argv[4]) if len(sys.argv) > 4 else 0
    words = stream(kind, seed, size)
    write_cmds(words)
    import pickle
    ev = attendu(words, dump)
    pickle.dump(ev, open('exp.pkl', 'wb'))
    nv = nt = 0
    i = 0
    while i < len(words):
        if words[i] >= 0x10000: i += 1; continue
        c = words[i] >> 8
        nv += c == 0x13; nt += c == 0x14
        i += LEN[c]
    print('NVT', nv, nt)
    print('mots', len(words), 'evenements', len(ev), 'T', sum(1 for e in ev if e[0] == 'T'), 'R', sum(1 for e in ev if e[0] == 'R'))
