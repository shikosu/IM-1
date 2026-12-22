#!/usr/bin/env python3
"""§11.1 : xs, ys, zs et drapeau « hors format » par (a) division 16 pas avec pre-test, (b) le diviseur partage (rdiv_model),
compares a la formule exacte. Les coordonnees d'un sommet hors format ne sont jamais utilisees (en-tete de geo_gfx.v)."""
import random
from rdiv_model import divide, recip
def sgn(v): return -1 if v < 0 else 1
def sat(v): return max(-32768, min(32767, v))
def ref(xe, f, ze, c, sign):
    a = xe * f
    q = (abs(a) * 16 + (ze >> 1)) // ze
    s = c + sign * sgn(a) * q
    return (True, None) if not -32768 <= s <= 32767 else (False, s)
def pas16(num, ze):                                    # (a)
    if (num >> 16) >= ze: return None                  # q >= 2^16 : forcement hors format
    r, q = num >> 16, 0
    for i in range(15, -1, -1):
        r = (r << 1) | ((num >> i) & 1); b = r >= ze
        if b: r -= ze
        q = (q << 1) | b
    return q
def partage(num, ze, ctx):                             # (b) q = floor(floor(num*2^20/ze) / 2^20)
    if (num >> 17) >= ze: return None
    return divide(num, ze, ctx) >> 20
def vertex(xe, f, ze, c, sign, meth):
    a = xe * f; num = abs(a) * 16 + (ze >> 1); assert num < (1 << 29)
    q = meth(num, ze)
    if q is None: return (True, None)
    s = c + sign * sgn(a) * q
    return (True, None) if not -32768 <= s <= 32767 else (False, s)
random.seed(3); n = 0
def one(xe, f, ze, c, K):
    global n
    ctx = recip(ze)
    for sign in (1, -1):
        w = ref(xe, f, ze, c, sign)
        assert vertex(xe, f, ze, c, sign, pas16) == w, (xe, f, ze, c, sign)
        assert vertex(xe, f, ze, c, sign, lambda a, b: partage(a, b, ctx)) == w, (xe, f, ze, c, sign)
    zs = 65535 if K >= ze else (K << 16) // ze
    zb = 65535 if K >= ze else (divide(K, ze, ctx) >> 4)
    assert zs == zb, (K, ze)
    n += 1
for ze in [1, 2, 3, 255, 256, 32766, 32767]:
    for xe in [-32768, -32767, -1, 0, 1, 32767]:
        for f in [0, 1, 256, 1023]:
            for c in [-32768, -1, 0, 32767]:
                for K in [0, 1, max(0, ze - 1), ze, 65535]: one(xe, f, ze, c, K)
for i in range(1_000_000):
    ze = random.randint(1, (1 << random.randint(1, 15)) - 1)
    f = random.randint(0, 1023); c = random.randint(-32768, 32767); K = random.randint(0, 65535)
    if i % 2: xe = random.randint(-32768, 32767)
    else:                                              # vise la frontiere du format : |q| proche de 32768 - c ou 65536
        t = random.choice([32767 - c, 32768 + c, 65535, 65536, 32768]) + random.randint(-2, 2)
        xe = sat(random.choice([-1, 1]) * (t * ze) // (16 * max(f, 1)))
    one(xe, f, ze, c, K)
print("sommets verifies :", n, "(x2 signes) : tous egaux au §11.1")
