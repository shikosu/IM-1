#!/usr/bin/env python3
# =============================================================================
#  Vecteurs des bancs tb_gv2 et tb_gv2_ale : la VERSION 2 du moteur (rapport 18)
# =============================================================================
#  Même méthode que gen_transp.py : le résultat ATTENDU vient de MiniV2, une référence lente écrite d'après le rapport 18 et SANS gfx_model.py
#  (plans calculés avec des fractions exactes, une boucle par pixel) ; gfx_model.Moteur(v2=True) tourne sur chaque cas et tout écart fait échouer
#  le script. Les cas à la main vérifient en plus des valeurs calculées à la main (px) et la perspective par rapport au calcul réel (check_persp).
#
#  Fichiers : build/verif/gtr_v2a_* (cas à la main), build/verif/gtr_v2b_* (listes aléatoires). Banc : tb_gtransp.v, modules tb_gv2 et tb_gv2_ale.
# =============================================================================
import os
import random
import sys
from fractions import Fraction as Fr
from math import floor

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_transp as GT       # MiniT, executer, ecrire, px, Cas
import gen_tex as GX
import gen_geo as GG
import gfx_model as G

H, u16, _s16, MASK22 = GX.H, GX.u16, GX._s16, GX.MASK22
Cas, px, faute = GT.Cas, GT.px, GT.faute
GX.LEN.update({0x0A: 5, 0x0B: 1, 0x17: 4, 0x18: 7, 0x19: 2, 0x1C: 2})
POLICE = [int(l, 16) for l in open(os.path.join(GT.ROOT, 'font_ref.hex')).read().split()]


def clamp(v, a, b):
    return a if v < a else b if v > b else v


class MiniV2(GT.MiniT):
    """MiniT + rapport 18. Le triangle est réécrit : chaque attribut est un plan évalué avec des fractions, au lieu d'accumulateurs."""

    def __init__(self, mem):
        super().__init__(mem)
        self.tex = [0] * 8192
        self.bloc = 0
        self.uv = {}
        self.txt = [0, 0, 0xFFFF, 0, 0]

    def execute(self, w):
        w = list(w)
        i = fin = 0                                       # fin : indice du 1er mot qui n'est plus dans la liste d'un CALL
        while i < len(w):
            code, p = w[i] >> 8, w[i] & 255
            n = GX.LEN.get(code)
            if n is None:
                self.cerr += 1
                i += 1
                continue
            a = w[i + 1:i + n]
            assert len(a) == n - 1, 'liste incomplète'
            dans_liste = i + n <= fin
            i += n
            if code == 0x17:
                if not dans_liste:
                    b = ((a[0] & 0x3F) << 16) | a[1]
                    w = w[i:]
                    w = [int(self.mem[(b + k) & MASK22]) for k in range(a[2])] + w
                    i, fin = 0, a[2]
                continue
            self.cmd(code, p, a)

    def cmd(self, code, p, a):
        if code == 0x0A:
            self.txt = [a[0], a[1], a[2], a[3], p & 1]
        elif code == 0x0B:
            x, y = _s16(self.txt[0]), _s16(self.txt[1])
            base, W, Ht = self.cb
            if 0 <= x <= W - 8 and 0 <= y <= Ht - 16:
                for k in range(128):
                    on = POLICE[p * 16 + k // 8] & (0x80 >> (k % 8))
                    if on or not self.txt[4]:
                        self.mem[(base + (y + k // 8) * W + x + k % 8) & MASK22] = self.txt[2] if on else self.txt[3]
                        self.pix += 1
            self.txt[0] = u16(self.txt[0] + 8)
        elif code == 0x1C:
            self.bloc = p & 15
            self.tw, self.th = 8 << (a[0] & 3), 8 << ((a[0] >> 2) & 3)
        elif code == 0x15:
            self.tw, self.th = 8 << (p & 3), 8 << ((p >> 2) & 3)
            base = ((a[0] & 0x3F) << 16) | a[1]
            for k in range(self.tw * self.th):
                self.tex[(512 * self.bloc) | k] = int(self.mem[(base + k) & MASK22])
            self.nloads += 1
        elif code == 0x18:
            super().cmd(0x13, p, a[:4])
            self.uv[p] = (a[4], a[5])
        elif code == 0x19:
            idx = (p, a[0] >> 8, a[0] & 0xFF)
            ent = [self.cache.get(k) for k in idx]
            if any(e is None or e[0] != 'ok' for e in ent):
                self.rej += 1
            else:
                self.tri([u16(v) for e, k in zip(ent, idx) for v in (e[1], e[2], e[3], e[4]) + self.uv.get(k, (0, 0))], True)
        else:
            super().cmd(code, p, a)

    def tri(self, a, textured):
        k = 6 if textured else 4
        S = [[_s16(a[k * i]), _s16(a[k * i + 1]), a[k * i + 2], a[k * i + 3]] + (a[k * i + 4:k * i + 6] if textured else [0, 0]) for i in range(3)]
        e = self.etat
        base, W, Ht = self.cb
        D = (S[1][0] - S[0][0]) * (S[2][1] - S[0][1]) - (S[2][0] - S[0][0]) * (S[1][1] - S[0][1])
        if D == 0 or (D < 0 and e & 8):
            self.rej += 1
            return
        if D < 0:
            S[1], S[2] = S[2], S[1]
            D = -D
        persp = textured and bool(e & 64)
        if persp:                                          # u·z et v·z sont interpolés
            for s in S:
                s[4], s[5] = s[4] * s[2] // 65536, s[5] * s[2] // 65536
        X, Y = [s[0] for s in S], [s[1] for s in S]
        x0, x1 = max(0, -((8 - min(X)) // 16)), min(W - 1, (max(X) - 8) // 16)
        y0, y1 = max(0, -((8 - min(Y)) // 16)), min(Ht - 1, (max(Y) - 8) // 16)
        if x0 > x1 or y0 > y1:
            return

        def plan(v):
            """(valeur au 1er pixel de la boîte, pas en x, pas en y), 16 bits de fraction, comme au §11.3"""
            gx = floor(Fr(((v[1] - v[0]) * (Y[2] - Y[0]) - (v[2] - v[0]) * (Y[1] - Y[0])) * 2**20, D))
            gy = floor(Fr(((v[2] - v[0]) * (X[1] - X[0]) - (v[1] - v[0]) * (X[2] - X[0])) * 2**20, D))
            return v[0] * 65536 + (gx * (16 * x0 + 8 - X[0]) + gy * (16 * y0 + 8 - Y[0])) // 16, gx, gy

        def en(q, xx, yy):
            return q[0] + (xx - x0) * q[1] + (yy - y0) * q[2]
        pz = plan([s[2] for s in S])
        pu, pv = plan([s[4] for s in S]), plan([s[5] for s in S])
        c8 = [GX.expand8(s[3]) for s in S]
        pc = [plan([c[m] for c in c8]) for m in range(3)]
        dessine = False
        for y in range(y0, y1 + 1):
            for x in range(x0, x1 + 1):
                ok = True
                for i in range(3):
                    j, l = (i + 1) % 3, (i + 2) % 3
                    A, B = Y[j] - Y[l], X[l] - X[j]
                    E = A * (16 * x + 8 - X[j]) + B * (16 * y + 8 - Y[j])
                    ok = ok and (E > 0 or (E == 0 and (A > 0 or (A == 0 and B > 0))))
                if not ok:
                    continue
                Z = en(pz, x, y)
                z = clamp(floor(Fr(Z, 65536)), 0, 65535)
                if e & 1024:                               # étiquette
                    z = z // 4 + 16384 * ((e >> 11) & 3)
                za = (self.zb + y * W + x) & MASK22
                if e & 1 and z <= int(self.mem[za]):
                    continue
                coul = tuple(clamp(floor(Fr(en(q, x, y), 65536)), 0, 255) for q in pc) if e & 4 else c8[0]
                ca = (base + y * W + x) & MASK22
                if textured:
                    uv = []
                    for q in (pu, pv):
                        A = en(q, x, y)
                        if persp:                          # rapport 18 : quotient par une table de 1 024 inverses
                            Zp, A = max(Z, 65536), max(A, 0)
                            dec = 0
                            while Zp * 2**dec < 2**31:
                                dec += 1
                            m = (Zp * 2**dec - 2**31) // 2**21
                            uv.append(min(131071, A * 2**dec // 32768) * (2**28 // (2049 + 2 * m)) // 131072)
                        else:
                            uv.append(clamp(floor(Fr(A, 65536)), 0, 65535))
                    if e & 512:                            # filtrage : 4 positions d'échantillon selon (x mod 2, y mod 2)
                        tab = {(0, 0): 0, (0, 1): 3, (1, 0): 2, (1, 1): 1}
                        uv[0] += -96 + 64 * tab[(x % 2, y % 2)]
                        uv[1] += -96 + 64 * tab[(x // 2 % 2, y // 2 % 2)]
                    t = self.tex[(512 * self.bloc) | ((uv[1] // 256 % self.th) * self.tw + uv[0] // 256 % self.tw)]
                    coul = tuple(tt * (cc + 1) // 256 for tt, cc in zip(GX.expand8(t), coul))
                if textured or e & 4:
                    r, g, b = GX.quant(*coul, bool(e & 16), x, y)
                    col = r * 2048 + g * 32 + b
                else:
                    col = S[0][3]
                if e & 32:
                    d = int(self.mem[ca])
                    mode = (e >> 7) & 3
                    champs = []
                    for dep, larg in ((11, 5), (5, 6), (0, 5)):
                        a1, d1 = (col >> dep) % 2**larg, (d >> dep) % 2**larg
                        demi = a1 // 2 + d1 // 2
                        champs.append((demi, demi // 2 + d1 // 2, demi // 2 + a1 // 2, min(2**larg - 1, a1 + d1))[mode] << dep)
                    col = sum(champs)
                self.mem[ca] = col
                self.pix += 1
                dessine = True
                if e & 2:
                    self.mem[za] = z
                    self.pix += 1
        self.ntri += dessine


GT.MiniT = MiniV2
executer = GT.executer


# ----------------------------------------------------------------------------------------------------------------------
def tex_num(w, h):
    """texture dont chaque texel vaut son numéro (R5 V6 B5 = numéro) : l'image dit quel texel a été lu"""
    return [(k * 0x0843 + 0x1041) & 0xFFFF for k in range(w * h)]


def quad3(x0, y0, x1, y1, uv, z, c=0xFFFF):
    P = [(x0, y0), (x1, y0), (x0, y1), (x1, y1)]
    V = [(P[i][0], P[i][1], z[i], c, uv[i][0], uv[i][1]) for i in range(4)]
    return GX.tri_tex(V[0], V[1], V[2]) + GX.tri_tex(V[1], V[3], V[2])


def ensemble_a():
    cas = []
    B = 0x100000

    def base(k):
        return B + 0x10000 * k

    def ajoute(nom, mots, zones, W, **kw):
        c = Cas(nom, mots, zones, graine=100 + len(cas), W=W, **kw)
        executer(c)
        GT.sensible(c, 0)
        cas.append(c)
        return c
    # ---- 1. perspective : sol en fuite, chaque texel a sa couleur ; comparaison avec le calcul réel ----
    W, Ht = 96, 60
    for k, (zh, zb_) in enumerate(((6000, 60000), (65535, 700), (30000, 30000))):
        cb, zb, tx = base(3 * k), base(3 * k + 1), base(3 * k + 2)
        uv = ((0, 0), (4096, 0), (0, 4096), (4096, 4096))
        t = tex_num(16, 16)
        mots = GX.entete(cb, W, Ht, 0x42, 0, zb, 0) + GX.load_tex(1, 1, tx) + quad3(0, 0, 16 * W, 16 * Ht, uv, (zh, zh, zb_, zb_))
        c = ajoute(f'perspective {zh} -> {zb_}', mots, [(cb, W * Ht), (zb, W * Ht), (tx, 256)], W, ini={2: t})
        # référence réelle, triangle par triangle : z, u·z et v·z sont linéaires à l'écran (coordonnées barycentriques exactes), u = (u·z) / z
        faux = 0
        for y in range(Ht):
            for x in range(W):
                sx, sy = Fr(2 * x + 1, 2 * W), Fr(2 * y + 1, 2 * Ht)
                if sx + sy == 1:
                    continue                                # sur la diagonale : l'un ou l'autre triangle
                if sx + sy < 1:
                    pds = ((1 - sx - sy, zh, 0, 0), (sx, zh, 16, 0), (sy, zb_, 0, 16))
                else:
                    pds = ((1 - sy, zh, 16, 0), (sx + sy - 1, zb_, 16, 16), (1 - sx, zb_, 0, 16))
                z = sum(p * zz for p, zz, _, _ in pds)
                u, v = sum(p * zz * uu for p, zz, uu, _ in pds) / z, sum(p * zz * vv for p, zz, _, vv in pds) / z
                n = ((int(c.exp[0][y * W + x]) - 0x1041) * pow(0x0843, -1, 65536)) % 65536
                for reel, lu in ((u, n % 16), (v, n // 16)):
                    d = abs(reel - lu - Fr(1, 2)) % 16
                    if min(d, 16 - d) > Fr(1, 2) + Fr(15, 100):
                        faux += 1
        if faux:
            faute(f'{c.nom} : {faux} pixels à plus de 0,15 texel de la position réelle')
        c.notes = 'texel lu à moins de 0,15 texel de la position réelle pour tous les pixels'
    # z plus petit que 1 : le diviseur est remplacé par 65 536 (z = 1)
    cb, tx = base(9), base(9) + 0x4000
    mots = GX.set_target(0, cb, 48, 32) + GX.set_state(0x40) + GX.load_tex(3, 3, tx) + GX.tri_tex((0, 0, 2, 0xFFFF, 65535, 40000), (16 * 48, 0, 0, 0xFFFF, 0, 0), (0, 16 * 32, 0, 0xFFFF, 0, 0))
    ajoute('perspective, z entre 0 et 2', mots, [(cb, 1536), (tx, 4096)], 48, ini={1: tex_num(64, 64)})
    # ---- 2. les 4 modes de mélange, valeurs à la main ----
    cb = base(10)
    mots = GX.set_target(0, cb, 32, 8) + GX.clear(1, 0x001F, 0)
    for m in range(4):
        mots += GX.set_state(0x20 | m << 7) + GX.tri_2d((16 * 8 * m, 0, 9, 0xF800), (16 * 8 * m + 16 * 16, 0, 9, 0), (16 * 8 * m, 16 * 16, 9, 0))[:0]
        for (a, b, c_) in (((0, 0), (1, 0), (0, 1)), ((1, 0), (1, 1), (0, 1))):
            mots += GX.tri_2d(*[(128 * (m + p[0]), 128 * p[1], 9, 0xF800) for p in (a, b, c_)])
    c = ajoute('4 mélanges de 0xF800 sur 0x001F', mots, [(cb, 256)], 32)
    for m, v in enumerate((0x780F, 0x3816, 0xB007, 0xF81F)):
        px(c, 0, 8 * m + 3, 3, v)
    # additif saturé : 0xFFFF + 0x8410
    mots = GX.set_target(0, base(11), 8, 8) + GX.clear(1, 0x8410, 0) + GX.set_state(0x1A0) + GX.tri_2d((0, 0, 1, 0x8C51), (512, 0, 1, 0), (0, 512, 1, 0))
    c = ajoute('additif saturé', mots, [(base(11), 64)], 8)
    px(c, 0, 1, 1, 0xFFFF)                                  # 17 + 16 -> 31 ; 34 + 32 -> 63 ; 17 + 16 -> 31
    # ---- 3. étiquette de Z : la 2e image (étiquette 1) passe devant la 1re sans CLEAR ; à étiquette égale, z décide ----
    cb, zb = base(12), base(13)
    plein = lambda z, col: GX.tri_2d((0, 0, z, col), (512, 0, z, col), (0, 512, z, col))
    mots = GX.entete(cb, 8, 8, 0x403, 0, zb, 0) + plein(60000, 0x1111) + GX.set_state(0x403 | 1 << 11) + plein(4, 0x2222) + plein(3, 0x3333) + plein(8, 0x4444)
    c = ajoute('étiquettes de Z', mots, [(cb, 64), (zb, 64)], 8)
    px(c, 0, 0, 0, 0x4444)
    px(c, 1, 0, 0, (1 << 14) | 2)
    # ---- 4. filtrage : moitié gauche / droite d'une texture 8 × 8, au milieu d'un texel : jamais de mélange ; près du bord : si ----
    cb, tx = base(14), base(15)
    t = [0xFFFF if (k % 8) < 4 else 0x0000 for k in range(64)]
    mots = GX.set_target(0, cb, 64, 16) + GX.set_state(0x200) + GX.load_tex(0, 0, tx) + quad3(0, 0, 1024, 256, ((0, 512), (2048, 512), (0, 1024), (2048, 1024)), (9, 9, 9, 9))
    c = ajoute('filtrage par tramage', mots, [(cb, 1024), (tx, 64)], 64, ini={1: t})
    px(c, 0, 20, 5, 0xFFFF)
    px(c, 0, 44, 5, 0x0000)
    bord = [int(c.exp[0][5 * 64 + x]) for x in range(28, 37)] + [int(c.exp[0][6 * 64 + x]) for x in range(28, 37)]
    if len(set(bord[1:8])) != 2 or len(set(bord)) != 2:
        faute(f'{c.nom} : pas de tramage au bord : {bord}')
    # ---- 5. SET_TEX : deux textures gardées en mémoire, chargées puis choisies sans rechargement ----
    cb, t1, t2 = base(16), base(17), base(18)
    mots = (GX.set_target(0, cb, 16, 8) + GX.set_state(0) + [H(0x1C, 1), 0] + GX.load_tex(0, 0, t1 + 1) + [H(0x1C, 8), 0] + GX.load_tex(3, 3, t2 + 1)
            + [H(0x1C, 1), 0] + quad3(0, 0, 128, 128, ((0, 0), (2048, 0), (0, 2048), (2048, 2048)), (5, 5, 5, 5))
            + [H(0x1C, 8), 0xF] + quad3(128, 0, 256, 128, ((0, 0), (2048, 0), (0, 2048), (2048, 2048)), (5, 5, 5, 5)))
    c = ajoute('SET_TEX : blocs 1 (8x8) et 8 (64x64), adresses impaires', mots, [(cb, 128), (t1, 66), (t2, 4100)], 16, ini={1: [7] + tex_num(8, 8) + [9], 2: [7] + tex_num(64, 64) + [9] * 3})
    for (x, y) in ((0, 0), (7, 7), (3, 5)):
        px(c, 0, x, y, tex_num(8, 8)[8 * y + x])
        px(c, 0, 8 + x, y, tex_num(64, 64)[64 * y + x])
    # ---- 6. VERTEX_TEX + TRI3_TEX = le TRI_TEX des sommets projetés ; VERTEX garde les u, v ; rejets ----
    cb, zb, tx = base(20), base(21), base(22)
    vue = [H(0x12), 16 * 40, 16 * 30, 100, 200, 10]
    vt = lambda n, x, y, z, col, u, v: [H(0x18, n), u16(x), u16(y), u16(z), col, u, v]
    mots = (GX.entete(cb, 80, 60, 0x47, 0x0841, zb, 0) + GX.load_tex(1, 1, tx) + vue + [H(0x11)] + [u16(v) for v in GG.IDENT] + [0, 0, 300]
            + vt(0, -90, 60, 100, 0xFFFF, 0, 0) + vt(1, 90, 60, 100, 0xFFFF, 4096, 0) + vt(2, 90, -60, -80, 0xFFFF, 4096, 4096) + vt(3, -90, -60, -80, 0xF800, 0, 4096)
            + [H(0x19, 0), 0x0102, H(0x19, 0), 0x0203, H(0x19, 0), 0x0109] + vt(4, 0, 0, -295, 1, 2, 3) + [H(0x19, 0), 0x0104]
            + [H(0x13, 3), u16(-60), u16(-40), 0, 0x07E0] + [H(0x19, 3), 0x0001] + [H(0x14, 3), 0x0102])
    ajoute('VERTEX_TEX, TRI3_TEX', mots, [(cb, 4800), (zb, 4800), (tx, 256)], 80, ini={2: tex_num(16, 16)}, rej=2)
    # ---- 7. CALL ----
    cb, li = base(24), base(25)
    rect = lambda x, y, c_: GX.fill_rect(x, y, 2, 2, c_)
    L1 = rect(0, 0, 1) + rect(2, 0, 2) + [H(0x17), 0, 0, 65535] + rect(4, 0, 3) + [H(0x55)] + rect(6, 0, 4)[:3]
    L2 = [H(0)] * 1200 + rect(0, 2, 5) + [H(0)] * 333 + rect(2, 2, 6)
    mots = (GX.set_target(0, cb, 16, 4) + GX.clear(1, 0, 0) + [H(0x17), li >> 16, li & 0xFFFF, len(L1)] + rect(6, 0, 4)[3:] + rect(8, 0, 7)
            + [H(0x17), li >> 16, (li & 0xFFFF) + 0x101, len(L2)] + rect(10, 0, 8) + [H(0x17), li >> 16, li & 0xFFFF, 0] + rect(12, 0, 9))
    c = ajoute('CALL : liste coupée au milieu, CALL dans une liste ignoré, liste de plus de 512 mots à une adresse impaire, liste vide', mots,
               [(cb, 64), (li, 0x101 + len(L2))], 16, ini={1: L1 + [0xFFFF] * (0x101 - len(L1)) + L2}, cerr=1)
    for k, (x, y) in enumerate(((0, 0), (2, 0), (4, 0), (6, 0), (0, 2), (2, 2), (8, 0), (10, 0), (12, 0))):
        px(c, 0, x, y, k + 1)
    # ---- 8. texte ----
    cb = base(26)
    mots = GX.set_target(0, cb, 41, 37) + [H(0x0A), 1, 3, 0xFFE0, 0x0010] + [H(0x0B, ord(ch)) for ch in 'IM-1!'] + [H(0x0A, 1), 4, 20, 0x07FF, 0x1234] + [
        H(0x0B, k) for k in (0x41, 0xDB, 0x20, 0x7E, 0x42)] + [H(0x0A, 0), u16(-8), 21, 0xAAAA, 0x5555, H(0x0B, 0x43), H(0x0B, 0x44), H(0x0A, 0), 8, 22, 1, 2, H(0x0B, 0x45)]
    c = ajoute('SET_TEXT, GLYPH : fond plein, fond transparent, hors de la cible (pas dessiné, x avance)', mots, [(cb, 41 * 37)], 41)
    for j in range(16):
        for i in range(8):
            px(c, 0, 1 + i, 3 + j, 0xFFE0 if POLICE[ord('I') * 16 + j] >> (7 - i) & 1 else 0x0010)
    px(c, 0, 0, 30, 0x5555 if not POLICE[0x44 * 16 + 9] >> 7 & 1 else 0xAAAA)       # x = −8 : 0x43 pas dessiné, 0x44 dessiné en x = 0
    # ---- 9. lignes horizontales (rafales) ----
    cb = base(28)
    mots = GX.set_target(0, cb, 300, 7) + GX.clear(1, 0, 0) + GX.line(-5, 0, 400, 0, 1) + GX.line(299, 1, 0, 1, 2) + GX.line(7, 2, 7, 2, 3) + GX.line(
        -32768, 3, 32767, 3, 4) + GX.line(0, 7, 9, 7, 5) + GX.line(3, -1, 9, -1, 6) + GX.line(32767, 4, 2, 4, 7) + GX.line(20, 5, 10, 5, 8) + GX.line(-9, 6, -2, 6, 9)
    ajoute('lignes horizontales', mots, [(cb, 2100)], 300, pix=2100 + 300 + 300 + 1 + 300 + 298 + 11)
    return cas


def ensemble_b(n=10):
    """listes aléatoires : toutes les commandes, SET_STATE sur 16 bits, listes par CALL"""
    cas = []
    for k in range(n):
        g = 7700 + k
        r = random.Random(g)
        W, Ht = r.choice([(40, 30), (64, 24), (33, 41), (80, 20), (17, 60)])
        cb, zb, tz, li = 0x100001 + 0x20000 * k & ~1, 0x108000 + 0x20000 * k, 0x110000 + 0x20000 * k, 0x118000 + 0x20000 * k

        def lot(nb, dans):
            L = []
            for _ in range(nb):
                q = r.random()
                pt = lambda: (r.randrange(-60, 16 * W + 60), r.randrange(-60, 16 * Ht + 60), r.choice((0, 65535, r.randrange(65536), r.randrange(65536))), r.randrange(65536),
                              r.randrange(65536), r.randrange(65536))
                if q < .25:
                    L += GX.set_state(r.randrange(65536) if r.random() < .7 else r.choice((3, 7, 0x47, 0x247)))
                elif q < .33:
                    L += [H(0x1C, r.randrange(16)), r.randrange(65536)]
                elif q < .38:
                    L += GX.load_tex(r.randrange(3), r.randrange(3), tz + r.randrange(3000))
                elif q < .55:
                    L += GX.tri_tex(pt(), pt(), pt())
                elif q < .60:
                    L += GX.tri_2d(pt()[:4], pt()[:4], pt()[:4])
                elif q < .78:
                    L += [H(r.choice((0x18, 0x18, 0x13)), r.randrange(6))] + [u16(r.randrange(-200, 200)) for _ in range(3)] + [r.randrange(65536)]
                    if L[-5] >> 8 == 0x18:
                        L += [r.randrange(65536), r.randrange(65536)]
                elif q < .90:
                    L += [H(r.choice((0x19, 0x19, 0x14)), r.randrange(6)), r.randrange(6) << 8 | r.randrange(6)]
                elif q < .93:
                    L += [H(0x0A, r.randrange(256)), u16(r.randrange(-9, W)), u16(r.randrange(-2, max(1, Ht - 10))), r.randrange(65536), r.randrange(65536)] + [H(0x0B, r.randrange(256)) for _ in range(r.randrange(5))]
                elif q < .96:
                    y = r.randrange(-1, Ht + 1)
                    L += GX.line(r.randrange(-9, W + 9), y, r.randrange(-9, W + 9), y, r.randrange(65536))
                elif q < .97:
                    L += [H(0x2A, 5)]
                elif q < .98 and dans:
                    L += [H(0x17, 3), 0x30, 5, 600]
                else:
                    L += GX.fill_rect(r.randrange(-9, W), r.randrange(-9, Ht), r.randrange(30), r.randrange(9), r.randrange(65536))
            return L
        zone_li = []
        # tout ce qui survit au cas précédent (texte, blocs de textures, u et v des sommets) est refait
        mots = [H(0x0A), 0, 0, 0xFFFF, 0, H(0x1C, 8), 0] + GX.load_tex(3, 3, tz) + [H(0x1C, 0), 0] + GX.load_tex(3, 3, tz)
        for j in range(6):
            mots += [H(0x18, j), 0, 0, 0, 0, r.randrange(65536), r.randrange(65536)]
        mots += GX.entete(cb, W, Ht, 7, 0x1082, zb, 0) + GX.load_tex(2, 2, tz) + [H(0x12), 8 * W, 8 * Ht, 60, r.choice((150, 400)), 20, H(0x11)] + [
            u16(v) for v in G.matrice_rotation(r.randrange(360), r.randrange(360), 0)] + [0, 0, 420]
        for _ in range(4):
            mots += lot(10, False)
            L = lot(14, True)
            a = li + len(zone_li)
            zone_li += L
            mots += [H(0x17), a >> 16, a & 0xFFFF, len(L)]
        c = Cas(f'liste aléatoire {g} sur {W}x{Ht}', mots, [(cb, W * Ht), (zb, W * Ht), (tz, 4096), (li, len(zone_li))], graine=g, W=W, ini={3: zone_li})
        executer(c)
        cas.append(c)
    return cas


def main():
    for ens, cas in (('v2a', ensemble_a()), ('v2b', ensemble_b())):
        for t in GT.ecrire(ens, cas, GT.OUT):
            print('   ', t)
    for e in GT.ecarts:
        print('  ECART modèle :', e)
    if GT.erreurs or GT.ecarts:
        for e in GT.erreurs:
            print('  ERREUR :', e)
        print(f'ECHEC du générateur : {len(GT.erreurs)} erreur(s), {len(GT.ecarts)} écart(s) avec le modèle')
        sys.exit(1)
    print('OK gen_v2')


if __name__ == '__main__':
    main()
