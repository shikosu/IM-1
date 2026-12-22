#!/usr/bin/env python3
"""Modele bit a bit du diviseur partage (rdiv.v) compare a floor(N*2^20/D) exact (rapport 16 §11.3).
   + preuve exhaustive de la borne « au plus UNE correction par chiffre »."""
import random, sys
M32 = (1 << 32) - 1
QW = 37
ROM = [(1 << 27) // (1025 + i) for i in range(1024)]        # 1024 x 17 bits : 1 BSRAM

def recip(D):
    s = 32 - D.bit_length(); Dn = D << s
    R0 = ROM[(Dn >> 21) & 1023]
    dh = (Dn >> 15) + 1                                     # 17 bits non signes (<= 2^17)
    E  = (1 << 33) - dh * R0
    assert 0 <= (E >> 6) < (1 << 18)
    R  = R0 + ((R0 * (E >> 6)) >> 27)
    assert R < (1 << 17) + 1 and R < (1 << 18)
    return s, Dn, R

stats = {0: 0, 1: 0}
def divide(N, D, ctx=None):
    s, Dn, R = ctx or recip(D)
    neg = N < 0
    mag = ~N if neg else N                                  # complement a 1
    assert 0 <= mag <= M32
    Y = ((mag << 20) | (0xFFFFF if neg else 0)) << s
    r = Y >> 52
    assert r < Dn
    q = 0
    for j in (3, 2, 1, 0):
        w  = (r << 13) | ((Y >> (13 * j)) & 0x1FFF)
        qh = ((r >> 15) * R) >> 20
        d  = w - qh * Dn
        c  = 1 if d >= Dn else 0
        if c: d -= Dn; qh += 1
        assert 0 <= d < Dn and qh < (1 << 13), (N, D, j, d, Dn)
        stats[c] += 1
        r, q = d, (q << 13) | qh
    if neg: q = ~q
    return q & ((1 << QW) - 1)

def exact(N, D): return ((N << 20) // D) & ((1 << QW) - 1)  # // de Python = floor

def prove():
    """Pour les 65 536 valeurs de dh : (1) R <= 2^48/Dn, (2) w/Dn - wh*R/2^20 < 1, pour TOUT Dn, r < Dn, b."""
    worst = 0.0
    for t in range(1 << 16, 1 << 17):                       # t = Dn >> 15
        lo, hi = t << 15, (t << 15) + 0x7FFF
        R0 = ROM[(lo >> 21) & 1023]; E = (1 << 33) - (t + 1) * R0
        assert E >= 0 and (E >> 6) < (1 << 18)
        R = R0 + ((R0 * (E >> 6)) >> 27)
        assert R * hi <= (1 << 48) and R < (1 << 18)
        # w = wh*2^28 + low, wh = r>>15 <= (Dn-1)>>15 = t
        err = t * ((1 << 28) / lo) * max(0.0, 1 - R * lo / 2**48) + ((1 << 28) - 1) / lo
        worst = max(worst, err)
    assert worst < 1
    return worst

if __name__ == "__main__":
    print("preuve exhaustive : erreur d'estimation d'un chiffre < %.4f (< 1)" % prove())
    n = 0
    Dmax = 65535 * 65535
    edgeD = [1, 2, 3, 5, 7, 255, 256, 65535, 65536, 65537, (1 << 31) - 1, 1 << 31, (1 << 31) + 1, Dmax - 1, Dmax, (1 << 32) - 1]
    edgeD += [1 << k for k in range(32)] + [(1 << k) - 1 for k in range(1, 33)]
    edgeN = [0, 1, -1, 2, -2, 255*65535, -255*65535, Dmax, -Dmax, (1 << 32) - 1, -(1 << 32), 1 << 31, -(1 << 31)]
    for D in edgeD:
        ctx = recip(D)
        for N in edgeN + [D, -D, D - 1, 1 - D]:
            assert divide(N, D, ctx) == exact(N, D), (N, D); n += 1
    print("cas limites :", n)
    random.seed(1)
    N_RAND = int(sys.argv[1]) if len(sys.argv) > 1 else 3_000_000
    for i in range(N_RAND):
        D = random.randint(1, (1 << random.randint(1, 32)) - 1)
        kind = i % 4
        if kind == 0:   N = random.randint(-(1 << 32), (1 << 32) - 1)
        elif kind == 1: N = random.randint(-(1 << 24), (1 << 24) - 1)
        elif kind == 2:                                     # N proche d'un multiple de D (pire cas du floor)
            N = D * random.randint(-(1 << 32) // D, ((1 << 32) - 1) // D) + random.randint(-1, 1)
            N = max(-(1 << 32), min((1 << 32) - 1, N))
        else:           N = random.randint(-(1 << random.randint(0, 32)), (1 << random.randint(0, 32)) - 1)
        if divide(N, D) != exact(N, D): print("ECHEC", N, D); sys.exit(1)
    print("cas aleatoires :", N_RAND, "tous egaux ; chiffres sans/avec correction :", stats)
