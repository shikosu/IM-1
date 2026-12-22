#!/usr/bin/env python3
# =============================================================================
#  IM-1, carte graphique, étape 7 : génération des listes de commandes de GÉOMÉTRIE (SET_MATRIX, SET_VIEW, VERTEX, TRI), de
#  la mémoire initiale et du résultat attendu (vérificateur, d'après le rapport 16 §6.2, §10.1, §10.3, §11.1-§11.3)
# =============================================================================
#  Écrit les fichiers lus par tb_ggeo.v (dossier build/verif/, ou celui donné par -o). Quatre ENSEMBLES de cas, un par banc :
#    cas  tb_ggeo         cas écrits à la main (un par règle du rapport : défauts du reset, matrices, saturation, plan proche,
#                         hors format S12.4, cache invalide, face arrière, D = 0, K >= ze, indices du cache, mots en retard)
#    ale  tb_ggeo_ale     cubes (12 triangles, plusieurs images, faces arrière activées ou non) et listes aléatoires qui mélangent 2D,
#                         TRI_2D et géométrie
#    rst  tb_ggeo_rst     reset du bus pendant une commande de géométrie (puis cache invalide, balayage de 256 cycles), FIFO pleine
#                         pendant des VERTEX, GFX_STAT[1] pendant un calcul
#    mix  tb_ggeo54       un choix des trois ensembles, avec clk_core = 54 MHz
#  Fichiers (« ENS » = cas / ale / rst / mix, « k » = numéro du cas dans l'ensemble) :
#    ggeo_ENS_meta.hex      1re ligne = nombre de cas N ; puis 16 mots de 32 bits par cas :
#                             0 base A16 de la zone, 1 longueur de la zone, 2 nombre de mots de commande, 3 GFX_CERR attendu,
#                             4 GFX_PIX attendu (pixels / 256), 5 GFX_REJ attendu, 6 genre (0 normal, 1 reset au milieu,
#                             2 FIFO pleine exigée, 3 sondes GFX_STAT, 4 reset au milieu puis mots de B poussés tout de suite), 7 nA (genre 1 : mots poussés avant le reset),
#                             8 délai du reset (cycles de l'horloge du CPU après le dernier mot de A), 9 début de la zone
#                             NON comparée (dessins de A, genre 1), 10 sa longueur, 11 nombre minimal de sondes « occupé »
#                             (GFX_STAT[1] = 1, genre 3), 12 genre 4 : délai (cycles du CPU) entre la fin du reset et le 1er mot de B, 13..15 réservés
#    ggeo_ENS_<k>.cmd.hex   mots de commande, 5 chiffres hexa : bit 16 = « attendre le moteur au repos avant ce mot »,
#                           bit 17 = « lire GFX_STAT tout de suite après ce mot », bit 18 = « faire une pause avant ce mot »
#    ggeo_ENS_<k>.ini.hex   contenu initial de la zone ; ggeo_ENS_<k>.exp.hex contenu attendu
#    ggeo_ENS_cases.txt     noms des cas
#
#  DEUX CALCULS INDÉPENDANTS du résultat de chaque cas :
#   (1) outils/gfx_model.py : Moteur(mem, tri_2d=True, geo=True) exécute la liste telle quelle ;
#   (2) MiniGeo (ci-dessous, écrit d'après le rapport seul, avec des fractions exactes et sans lire la géométrie du modèle) lit la même
#       liste, tient la matrice, la vue, le cache et GFX_REJ de la géométrie, et la TRADUIT en une liste sans géométrie (chaque TRI
#       accepté devient un TRI_2D de 13 mots) ; cette liste est exécutée par Moteur(mem, tri_2d=True, geo=False), qui n'a jamais vu
#       les codes 0x11-0x14 (sauf pour les sauter). Mémoire, GFX_CERR, GFX_PIX et GFX_REJ (rejets de MiniGeo + rejets du moteur) doivent
#       être identiques. Un écart = un défaut du modèle, de MiniGeo ou de ce script : le script rend 1.
#  De plus, des ASSERTIONS écrites à la main d'après le rapport (GFX_REJ de chaque cas écrit à la main ; « ce cas dessine » / « ce cas ne
#  dessine rien ») vérifient que les cas sont bien sensibles (un cas qui ne dessine rien ne détecte rien).
#
#  Options :  -o dossier   dossier de sortie (défaut build/verif)    --liste   noms des cas, puis arrêt
#             --n N        nombre de listes aléatoires (défaut 10)
#
#  HYPOTHÈSES (le rapport ne les écrit pas ; voir aussi gfx/verif/gen_2d.py G1-G6, et R21-R31 de la docstring de Moteur) :
#   H1  GFX_PIX = (mots de pixels écrits depuis le reset du bus) / 256 (G1) ; un TRI rejeté ne compte rien.
#   H2  reset du bus au milieu : le rapport dit « matrice identité, vue, ..., compteurs à 0 » (§6.2) et « le cache » seulement par
#       R22 : on suppose que le reset du bus invalide aussi le cache (R22 : « cache au reset : 256 entrées invalides »).
#   H4  un mot écrit moins de ≈ 20 cycles de l'horloge du CPU après la fin du reset du bus peut être perdu (mesuré avec l'original : 0 et 8 cycles
#       perdent des mots, 25 cycles non) ; le rapport (§4.3) ne dit rien : [À VÉRIFIER]. Le genre 4 attend donc au moins 25 cycles.
#   H3  une cible de dessin d'avant le reset ne survit pas : chaque liste commence par SET_TARGET (T3).
# =============================================================================
import math
import os
import random
import sys
from fractions import Fraction

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, "outils"))

try:
    import numpy as np
except ImportError:
    np = None

LEN = {0x00: 1, 0x01: 5, 0x02: 3, 0x03: 6, 0x04: 6, 0x05: 7, 0x06: 2, 0x07: 3, 0x08: 1, 0x09: 2,
       0x10: 13, 0x11: 13, 0x12: 6, 0x13: 5, 0x14: 2}                  # §10.2, §10.3 : longueurs fixes
MEMSIZE = 1 << 22
F_DRAIN, F_STAT, F_PAUSE = 0x10000, 0x20000, 0x40000                  # drapeaux d'un mot de commande (fichier .cmd.hex)


def s16(v):
    v &= 0xFFFF
    return v - 65536 if v & 0x8000 else v


def u16(v):
    return v & 0xFFFF


# ----------------------------------------------------------------------------------------------------------------------
#  Écriture des commandes (§10.2, §10.3)
# ----------------------------------------------------------------------------------------------------------------------
def SET_TARGET(p, base, w, h): return [0x0100 | p, (base >> 16) & 0xFFFF, base & 0xFFFF, u16(w), u16(h)]
def CLEAR(p, color=0, z=0): return [0x0200 | p, u16(color), u16(z)]
def FILL(x, y, w, h, c): return [0x0300, u16(x), u16(y), u16(w), u16(h), u16(c)]
def LINE(x0, y0, x1, y1, c): return [0x0400, u16(x0), u16(y0), u16(x1), u16(y1), u16(c)]
def SET_STATE(s): return [0x0900, u16(s)]
def NOP(p=0): return [p & 0xFF]
def UNKNOWN(code, p=0): return [(code << 8) | (p & 0xFF)]
def TRI_2D(v0, v1, v2):
    w = [0x1000]
    for (x, y, z, c) in (v0, v1, v2):
        w += [u16(x), u16(y), u16(z), u16(c)]
    return w
def SET_MATRIX(m, t, p=0): return [0x1100 | p] + [u16(v) for v in m] + [u16(v) for v in t]
def SET_VIEW(cx, cy, f, K, near, p=0): return [0x1200 | p, u16(cx), u16(cy), u16(f), u16(K), u16(near)]
def VERTEX(n, x, y, z, c): return [0x1300 | (n & 0xFF), u16(x), u16(y), u16(z), u16(c)]
def TRI(i0, i1, i2): return [0x1400 | (i0 & 0xFF), ((i1 & 0xFF) << 8) | (i2 & 0xFF)]

IDENT = [16384, 0, 0, 0, 16384, 0, 0, 0, 16384]


def q14(v):
    return max(-32768, min(32767, int(round(v * 16384))))


def rot(rx=0.0, ry=0.0, rz=0.0, k=1.0):
    """matrice Q2.14 (9 entiers, ligne par ligne) = k · Rz · Ry · Rx (angles en degrés ; référence flottante, sans le modèle)"""
    a, b, c = (math.radians(v) for v in (rx, ry, rz))
    ca, sa, cb, sb, cc, sc = math.cos(a), math.sin(a), math.cos(b), math.sin(b), math.cos(c), math.sin(c)
    Rx = [[1, 0, 0], [0, ca, -sa], [0, sa, ca]]
    Ry = [[cb, 0, sb], [0, 1, 0], [-sb, 0, cb]]
    Rz = [[cc, -sc, 0], [sc, cc, 0], [0, 0, 1]]
    mul = lambda A, B: [[sum(A[i][j] * B[j][l] for j in range(3)) for l in range(3)] for i in range(3)]
    R = mul(Rz, mul(Ry, Rx))
    return [q14(k * R[i][j]) for i in range(3) for j in range(3)]


# ----------------------------------------------------------------------------------------------------------------------
#  Calcul n° 2 : MiniGeo, la géométrie du rapport §11.1-§11.2 refaite avec des fractions exactes
# ----------------------------------------------------------------------------------------------------------------------
def mini_sat(v):
    return min(32767, max(-32768, v))


def mini_vertex(m, t, cx, cy, f, K, near, x, y, z):
    """Rend (drapeau, xs, ys, zs) : drapeau 'ok', 'derriere' ou 'hors'. §11.1 : xe = sat16(((Σ m·x + 8192) >> 14) + tx), etc."""
    e = []
    for r in range(3):
        s = m[3 * r] * x + m[3 * r + 1] * y + m[3 * r + 2] * z + 8192
        e.append(mini_sat(s // 16384 + t[r]))                           # // sur des entiers de Python = décalage arithmétique
    xe, ye, ze = e
    if ze <= near:
        return 'derriere', None, None, None

    def arrondi(a):                                                     # signe(a) · ⌊|a|·16 / ze + 1/2⌋ (arrondi au plus proche, demi vers le haut)
        q = math.floor(Fraction(abs(a) * 16, ze) + Fraction(1, 2))
        return -q if a < 0 else q
    qx, qy = arrondi(xe * f), arrondi(ye * f)
    xs, ys = cx + qx, cy - qy
    zs = min(65535, (K * 65536) // ze)
    hors = not (-32768 <= xs <= 32767 and -32768 <= ys <= 32767)
    return ('hors' if hors else 'ok'), xs, ys, zs


class MiniGeo:
    """Lit une liste de commandes complète et la traduit : les commandes 0x11-0x14 disparaissent ; chaque TRI accepté par le cache devient un
    TRI_2D. self.rej = nombre de TRI rejetés par le cache (invalide, derrière, hors format). Ne regarde pas D ni les faces arrière."""

    def __init__(self):
        self.m, self.t = list(IDENT), [0, 0, 0]
        self.cx = self.cy = 0
        self.f, self.K, self.near = 256, 256, 1
        self.cache = {}                                                 # n -> (drapeau, xs, ys, zs, c) ; absent = jamais écrit
        self.rej = 0

    def traduire(self, words):
        out, i = [], 0
        while i < len(words):
            h = words[i]
            code, p = h >> 8, h & 0xFF
            n = LEN.get(code)
            if n is None:
                out.append(h)
                i += 1
                continue
            a = words[i + 1:i + n]
            assert len(a) == n - 1, "liste incomplète"
            i += n
            if code == 0x11:
                self.m = [s16(v) for v in a[:9]]
                self.t = [s16(v) for v in a[9:12]]
            elif code == 0x12:
                self.cx, self.cy = s16(a[0]), s16(a[1])
                self.f, self.K, self.near = a[2] & 0x3FF, a[3], a[4] & 0x7FFF
            elif code == 0x13:
                fl, xs, ys, zs = mini_vertex(self.m, self.t, self.cx, self.cy, self.f, self.K, self.near,
                                             s16(a[0]), s16(a[1]), s16(a[2]))
                self.cache[p] = (fl, xs, ys, zs, a[3])
            elif code == 0x14:
                ent = [self.cache.get(p), self.cache.get(a[0] >> 8), self.cache.get(a[0] & 0xFF)]
                if any(e is None or e[0] != 'ok' for e in ent):
                    self.rej += 1
                else:
                    out += TRI_2D(*[(e[1], e[2], e[3], e[4]) for e in ent])
            else:
                out += [h] + list(a)
        return out


# ----------------------------------------------------------------------------------------------------------------------
#  Cas
# ----------------------------------------------------------------------------------------------------------------------
POOL = [0x0000, 0xFFFF, 0xF800, 0x07E0, 0x001F, 0x1234]


def hash_name(s):
    h = 1469598103
    for ch in s:
        h = (h * 16777619 + ord(ch)) & 0xFFFFFFFF
    return h


class Case:
    def __init__(self, name, zbase, zn, sets):
        self.name = name
        self.zbase, self.zn = zbase, zn
        self.sets = set(sets)
        self.ini = [0] * zn
        self.cmds = []                       # (mot, drapeaux)
        self.exp = None
        self.cerr = self.pix = self.rej = 0
        self.kind = 0
        self.nA = 0
        self.delay = 0
        self.skip = (0, 0)
        self.min_busy = 0
        self.imm = 0
        self.expect_rej = None               # assertion : GFX_REJ écrit à la main d'après le rapport
        self.must_draw = None                # assertion : True = dessine au moins un pixel, False = rien
        self.mixed = False
        self.S = None

    def add(self, words, flag0=0):
        for k, w in enumerate(words):
            self.cmds.append((u16(w), flag0 if k == 0 else 0))
        return self

    def words(self, lo=0, hi=None):
        return [w for (w, _) in self.cmds[lo:hi]]


class Zone:
    """une zone : surface de couleur S (W × H), plan Z, et si free : une 2e surface F (couleur + Z) hors comparaison (dessins avant reset)"""

    def __init__(self, zbase, W, H, free=False, gap=16):
        self.zbase, self.W, self.H = zbase, W, H
        pos = gap
        self.S = zbase + pos
        pos += W * H + gap
        self.SZ = zbase + pos
        pos += W * H + gap
        self.free = free
        self.Fw, self.Fh = 32, 24
        self.skip = (0, 0)
        if free:
            skip0 = pos
            self.F = zbase + pos
            pos += self.Fw * self.Fh + gap
            self.FZ = zbase + pos
            pos += self.Fw * self.Fh + gap
            self.skip = (skip0, pos - skip0 - gap)
        self.n = pos

    def target(self):
        return SET_TARGET(0, self.S, self.W, self.H)

    def ztarget(self):
        return SET_TARGET(1, self.SZ, 7, 9)                       # W, H du plan Z : ignorés

    def ftarget(self):
        return SET_TARGET(0, self.F, self.Fw, self.Fh) + SET_TARGET(1, self.FZ, 3, 3)


def new_case(name, zbase, W=64, H=48, sets=("cas",), free=False, clear=3, bg=0x1234, state=0x0003, zclear=0):
    z = Zone(zbase, W, H, free)
    c = Case(name, zbase, z.n, sets)
    rng = random.Random(hash_name(name))
    c.ini = [rng.choice(POOL) if rng.random() < 0.4 else rng.getrandbits(16) for _ in range(z.n)]
    c.S = z
    c.skip = z.skip
    c.add(z.target()).add(z.ztarget())
    if clear:
        c.add(CLEAR(clear, bg, zclear))
    if state != 0x0003:
        c.add(SET_STATE(state))
    return c


# vue et matrice « standard » des cas : centre de l'image au milieu de la cible, f = 256, ze = z + 256 ; avec f = ze = 256 l'abscisse
# de l'écran vaut (à l'arrondi près) l'abscisse de l'objet : on lit les coordonnées « en pixels »
def std_view(c, K=200, near=10, f=256):
    z = c.S
    return SET_VIEW(16 * (z.W // 2), 16 * (z.H // 2), f, K, near)


def std_matrix(tz=256, k=1.0, rx=0.0, ry=0.0, rz=0.0, tx=0, ty=0):
    return SET_MATRIX(rot(rx, ry, rz, k), (tx, ty, tz))


# ----------------------------------------------------------------------------------------------------------------------
#  Les deux calculs
# ----------------------------------------------------------------------------------------------------------------------
def get_model():
    try:
        import gfx_model
    except ImportError as e:
        print("ATTENTION : import de gfx_model impossible :", e)
        sys.exit(2)
    if not hasattr(gfx_model, "Moteur"):
        print("ATTENTION : outils/gfx_model.py n'a pas de classe Moteur")
        sys.exit(2)
    return gfx_model


def new_mem():
    return np.zeros(MEMSIZE, dtype=np.uint16) if np is not None else [0] * MEMSIZE


def exec_model(gm, mem, words, **kw):
    eng = gm.Moteur(mem, **kw)
    eng.execute(words)
    return eng


def run_one(gm, mem, case, words, mini):
    """exécute `words` sur la zone du cas (mémoire remise à 0 ensuite) : rend (zone, moteur, rej mini éventuel, stray)"""
    z0, zn = case.zbase, case.zn
    mem[z0:z0 + zn] = case.ini
    rej_mini = 0
    if mini:
        mg = MiniGeo()
        tr = mg.traduire(words)
        eng = exec_model(gm, mem, tr, tri_2d=True, geo=False)
        rej_mini = mg.rej
    else:
        eng = exec_model(gm, mem, words, tri_2d=True, geo=True)
    out = [int(v) for v in mem[z0:z0 + zn]]
    mem[z0:z0 + zn] = 0
    if np is not None:
        nz = np.flatnonzero(mem)
        stray = int(nz[0]) if nz.size else None
        if nz.size:
            mem[:] = 0
    else:
        nz = [i for i, v in enumerate(mem) if v]
        stray = nz[0] if nz else None
        for i in nz:
            mem[i] = 0
    return out, eng, rej_mini, stray


def finish(c, gm, mem, problems):
    """calcule l'attendu par les deux méthodes, les compare, vérifie les assertions du cas"""
    allw = c.words()
    if c.kind in (1, 4):                      # reset au milieu : seulement B compte (A est annulée par le reset, H2)
        w_b = allw[c.nA:]
    else:
        w_b = allw
    r1 = run_one(gm, mem, c, w_b, False)
    r2 = run_one(gm, mem, c, w_b, True)
    out1, e1, _, st1 = r1
    out2, e2, rm, st2 = r2
    for tag, st in (("modèle", st1), ("MiniGeo + modèle sans géométrie", st2)):
        if st is not None:
            problems.append("%s : %s écrit hors de la zone (A16 %06X…)" % (c.name, tag, st))
    if out1 != out2:
        bad = [i for i in range(c.zn) if out1[i] != out2[i]]
        problems.append("%s : les deux calculs diffèrent sur %d mots (le 1er : A16 %06X : %04X contre %04X)" %
                        (c.name, len(bad), c.zbase + bad[0], out1[bad[0]], out2[bad[0]]))
    rej1, rej2 = e1.compteurs['rej'], e2.compteurs['rej'] + rm
    if rej1 != rej2:
        problems.append("%s : GFX_REJ modèle = %d, MiniGeo + modèle sans géométrie = %d" % (c.name, rej1, rej2))
    if e1.compteurs['cerr'] != e2.compteurs['cerr']:
        problems.append("%s : GFX_CERR %d contre %d" % (c.name, e1.compteurs['cerr'], e2.compteurs['cerr']))
    if (e1.compteurs['pix'] >> 8) != (e2.compteurs['pix'] >> 8) or e1.compteurs['pix'] != e2.compteurs['pix']:
        problems.append("%s : GFX_PIX %d contre %d" % (c.name, e1.compteurs['pix'], e2.compteurs['pix']))
    c.exp = out1
    c.cerr = e1.compteurs['cerr']
    c.rej = rej1
    c.pixels = e1.compteurs['pix']
    c.pix = (e1.compteurs['pix'] >> 8) & 0xFFFF
    if c.expect_rej is not None and c.expect_rej != c.rej:
        problems.append("%s : GFX_REJ attendu %d (d'après le rapport, écrit à la main), le modèle donne %d" % (c.name, c.expect_rej, c.rej))
    if c.must_draw is True and c.pixels == 0:
        problems.append("%s : ce cas devrait dessiner des pixels et n'en dessine aucun" % c.name)
    if c.must_draw is False and c.pixels != 0:
        problems.append("%s : ce cas ne devrait rien dessiner et dessine %d mots" % (c.name, c.pixels))
    if c.kind != 1:
        changed = sum(1 for i in range(c.zn) if c.exp[i] != c.ini[i])
        c.changed = changed
    else:
        c.changed = sum(1 for i in range(c.zn) if c.exp[i] != c.ini[i])


# ----------------------------------------------------------------------------------------------------------------------
#  Cas écrits à la main (ensemble « cas »)
# ----------------------------------------------------------------------------------------------------------------------
CB = [0xF800, 0x07E0, 0x001F, 0xFFE0, 0x07FF, 0xF81F, 0xFFFF, 0x8410]    # couleurs de sommets


def tri_visible(c, pts, colors=None, base=0, st=None, K=None):
    """envoie VERTEX n0..n0+2 aux points (x, y, z) et un TRI"""
    for k, (x, y, z) in enumerate(pts):
        c.add(VERTEX(base + k, x, y, z, (colors or CB)[k % len(CB)]))
    c.add(TRI(base, base + 1, base + 2))


def hand_cases(zb0):
    cases = []
    zb = [zb0]

    def mk(name, **kw):
        c = new_case(name, zb[0], **kw)
        zb[0] += 0x4000
        cases.append(c)
        return c

    # G01 : valeurs de reset du §6.2 : matrice identité, cx = cy = 0, f = 256, K = 256, NEAR = 1 (ni SET_MATRIX ni SET_VIEW)
    c = mk("G01 valeurs de reset (identité, cx = cy = 0, f = 256, K = 256, NEAR = 1), sans SET_MATRIX ni SET_VIEW", state=0x0007)
    tri_visible(c, [(40, -10, 400), (120, -20, 500), (60, -60, 300)])               # z = ze : x_ecran = 256 x / z, y_ecran = -256 y / z
    tri_visible(c, [(10, -5, 256), (30, -40, 255), (90, -10, 700)], base=3)          # ze = 256 = K, puis 255 < K : zs = 65 535
    c.must_draw = True
    c.expect_rej = 0

    # G02 : SET_MATRIX identité explicite + SET_VIEW standard, Gouraud + Z ; deux triangles qui se coupent (le plus proche gagne)
    c = mk("G02 identité + translation tz, SET_VIEW standard : deux triangles de profondeurs différentes (test Z)", state=0x0007)
    c.add(SET_MATRIX(IDENT, (0, 0, 0))).add(std_view(c))
    c.add(VERTEX(0, -20, -15, 256, 0xF800)).add(VERTEX(1, 22, -10, 256, 0x07E0)).add(VERTEX(2, 0, 18, 256, 0x001F)).add(TRI(0, 1, 2))
    c.add(VERTEX(3, -20, 12, 200, 0xFFE0)).add(VERTEX(4, 24, 14, 300, 0x07FF)).add(VERTEX(5, 3, -20, 280, 0xF81F)).add(TRI(3, 4, 5))
    c.add(TRI(1, 0, 2))                                                            # même triangle, sens inverse (D < 0, échange)
    c.must_draw = True
    c.expect_rej = 0

    # G03 : rotations exactes de 90° autour de chaque axe, et 180°
    c = mk("G03 matrices : rotations de 90 et 180 degres autour de x, y, z (coefficients 0 et +-16384)", state=0x0007)
    c.add(std_view(c))
    pts = [(-18, -12, 10), (20, -8, -30), (2, 16, 40)]
    for k, (rx, ry, rz) in enumerate([(0, 0, 0), (90, 0, 0), (0, 90, 0), (0, 0, 90), (180, 0, 0), (0, 180, 0), (0, 0, 180), (90, 90, 0)]):
        c.add(std_matrix(256, 1.0, rx, ry, rz))
        for j, (x, y, z) in enumerate(pts):
            c.add(VERTEX(3 * (k % 2) + j, x, y, z, CB[(k + j) % 8]))
        c.add(TRI(3 * (k % 2), 3 * (k % 2) + 1, 3 * (k % 2) + 2))
    c.must_draw = True

    # G04 : angles quelconques et échelles (0,5 ; 1,5 ; -2,0 = -32768 ; 1,99994 = 32767 ; 0)
    c = mk("G04 matrices : rotations de 30, 45, 60 degres, echelles 0,5 / 1,5 / -2,0 / 1,99994 / 0", state=0x0007)
    c.add(std_view(c, K=180))
    pts = [(-16, -10, 20), (18, -14, -20), (4, 20, 0)]
    for k, (a, b, g, s) in enumerate([(30, 0, 0, 1.0), (0, 45, 0, 1.0), (0, 0, 60, 1.0), (30, 45, 60, 1.0), (20, 10, 5, 0.5),
                                      (10, 20, 30, 1.5), (0, 0, 0, -2.0), (0, 0, 0, 1.99994), (0, 0, 0, 0.0)]):
        m = rot(a, b, g, s)
        c.add(SET_MATRIX(m, (3 * k - 12, -2 * k + 5, 256 + 5 * k)))
        for j, (x, y, z) in enumerate(pts):
            c.add(VERTEX(j, x, y, z, CB[(2 * k + j) % 8]))
        c.add(TRI(0, 1, 2))
    c.must_draw = True

    # G05 : saturation sat16 (R24) de xe, ye, ze (produit, somme, + t) : un repli (wrap) changerait ou rejetterait le sommet
    c = mk("G05 saturation R24 : xe, ye, ze et la somme avec t ramenes a +-32767/32768 sans repli", state=0x0007)
    c.add(SET_VIEW(16 * 32, 16 * 24, 256, 16000, 100))
    big = [32767, 0, 0, 0, 32767, 0, 0, 0, 32767]                                    # 1,99994
    c.add(SET_MATRIX(big, (0, 0, 0)))
    c.add(VERTEX(0, 30000, 0, 30000, 0xF800))                                        # ze = 60 000 -> 32 767 (sans repli : -5 536, derriere)
    c.add(VERTEX(1, -30000, 0, 30000, 0x07E0))                                       # xe = -60 000 -> -32 768 ; ze sature aussi
    c.add(VERTEX(2, 0, 30000, 30000, 0x001F))
    c.add(TRI(0, 1, 2))                                                              # sommet 0, 1, 2 : xe, ye sont saturés
    c.add(SET_MATRIX(IDENT, (20000, -20000, 20000)))                                 # somme avec t : 30 000 + 20 000 -> 32 767 ; -30 000 - 20 000 -> -32 768
    c.add(VERTEX(3, 30000, 0, 30000, 0xFFE0)).add(VERTEX(4, -30000, -30000, 30000, 0x07FF)).add(VERTEX(5, 0, 30000, -30000, 0xF81F))
    c.add(TRI(3, 4, 5))                                                              # le sommet 5 (ze = -10 000 < NEAR) : derrière
    c.add(SET_MATRIX([32767, 0, 0, 0, 32767, 0, 0, 0, 16384], (0, 0, 256)))
    c.add(VERTEX(6, 30000, 0, 0, 0xF800)).add(VERTEX(7, -30000, -2, 0, 0x07E0))      # xe = ±32767 / 32768 saturé, ze = 256 : hors format
    c.add(TRI(6, 7, 6))
    # un triangle qui traverse la cible grâce à un xe saturé (ze très grand : f x ze^-1 petit)
    c.add(SET_VIEW(16 * 32, 16 * 24, 256, 65535, 100))
    c.add(SET_MATRIX([32767, 0, 0, 0, 16384, 0, 0, 0, 16384], (0, 0, 20000)))
    c.add(VERTEX(10, 30000, 0, 0, 0xF800)).add(VERTEX(11, -5, -4000, 0, 0x07E0)).add(VERTEX(12, -5, 3000, 0, 0x001F))
    c.add(TRI(10, 11, 12)).add(TRI(10, 12, 11))
    # produits extrêmes : (-32768)² = 2^30 trois fois (somme de 3 produits sur 34 bits, R24) puis saturation de +196 608 à 32 767
    c.add(SET_VIEW(16 * 32, 16 * 24, 256, 65535, 100))
    c.add(SET_MATRIX([-32768, -32768, -32768, -32768, -32768, -32768, 32767, 32767, 32767], (0, 0, -20000)))
    c.add(VERTEX(13, -32768, -32768, -32768, 0xF800))              # xe = ye = sat(196 608) = 32 767 ; ze = sat(-98 301 - 20 000) = -32 768 : derriere
    c.add(VERTEX(14, 32767, -32768, -32768, 0x07E0))
    c.add(TRI(13, 14, 12)).add(TRI(10, 13, 11))
    c.add(SET_MATRIX([-32768, -32768, -32768, -32768, -32768, -32768, -32768, -32768, -32768], (0, 0, 0)))
    c.add(VERTEX(15, -32768, -32768, -32768, 0xFFE0)).add(VERTEX(16, -32768, 32767, -32768, 0x07FF))     # xe = ye = ze = 32 767 (somme = +3 x 2^30)
    c.add(TRI(15, 16, 11))
    c.must_draw = True

    # G06 : plan proche : ze = NEAR - 1, NEAR, NEAR + 1 (NEAR = 100) ; ze = 0, ze < 0 ; NEAR = 0 : ze = 1 devant, ze = 0 derrière
    c = mk("G06 plan proche : ze = NEAR-1, NEAR, NEAR+1, ze <= 0, NEAR = 0, NEAR = 32767", state=0x0007)
    c.add(SET_MATRIX(IDENT, (0, 0, 0)))
    c.add(SET_VIEW(16 * 32, 16 * 24, 256, 65535, 100))
    c.add(VERTEX(0, -10, -10, 101, 0xF800)).add(VERTEX(1, 14, -8, 101, 0x07E0)).add(VERTEX(2, 3, 16, 101, 0x001F))     # ze = NEAR + 1
    c.add(VERTEX(3, -10, -10, 100, 0xF800)).add(VERTEX(4, -10, -10, 99, 0xF800)).add(VERTEX(5, -10, -10, 0, 0xF800))
    c.add(VERTEX(6, -10, -10, -7, 0xF800)).add(VERTEX(7, -10, -10, -32768, 0xF800))
    c.add(TRI(0, 1, 2))                                  # dessiné
    c.add(TRI(3, 1, 2)).add(TRI(0, 4, 2)).add(TRI(0, 1, 5)).add(TRI(6, 1, 2)).add(TRI(0, 7, 2))        # 5 rejets (ze = NEAR, NEAR-1, 0, -7, -32768)
    c.add(SET_VIEW(16 * 32, 16 * 24, 256, 65535, 0))                                 # NEAR = 0
    c.add(VERTEX(0, 0, 0, 1, 0xFFE0)).add(VERTEX(1, 0, 0, 0, 0x07FF))                # ze = 1 : devant (x = y = 0 : pas de problème de format) ; ze = 0 : derrière
    c.add(VERTEX(2, 10, 5, 100, 0xF81F)).add(VERTEX(3, -12, 7, 80, 0xFFFF))
    c.add(TRI(0, 2, 3))                                  # dessiné (ze = 1, zs = 65 535)
    c.add(TRI(1, 2, 3))                                  # rejeté (ze = 0 <= NEAR = 0)
    c.add(SET_VIEW(16 * 32, 16 * 24, 256, 65535, 32766))                             # NEAR = 32 766 : ze = 32 766 derrière, 32 767 devant
    c.add(VERTEX(4, 100, 100, 32766, 0xF800)).add(VERTEX(5, -8000, -8000, 32767, 0x07E0)).add(VERTEX(6, 12000, -9000, 32767, 0x001F))
    c.add(VERTEX(7, 0, 12000, 32767, 0xFFE0))
    c.add(TRI(4, 5, 6))                                  # rejeté (ze = NEAR)
    c.add(TRI(5, 6, 7))                                  # dessiné (ze = 32 767 = maximum, devant)
    c.add(TRI(5, 6, 5))                                  # D = 0 (rejeté, mais pas par le cache)
    c.expect_rej = 5 + 1 + 1 + 1
    c.must_draw = True

    # G07 : hors format S12.4 : bornes exactes de xs et de ys (f = 256, ze = 256 : xs = cx + 16 xe)
    c = mk("G07 hors format S12.4 : xs, ys = +-32767/32768 aux bornes, TRI avec un sommet hors format rejete", state=0x0007)
    c.add(SET_MATRIX(IDENT, (0, 0, 256)))
    c.add(SET_VIEW(0, 0, 256, 65535, 1))
    for n, (x, y, ok) in enumerate([(2047, -2047, 1), (2048, 0, 0), (-2048, 2047, 1), (-2049, 0, 0), (0, -2048, 0), (0, 2048, 1),
                                    (2047, 2047, 1), (-2048, -2047, 1), (0, 2049, 1), (0, -2049, 0)]):
        c.add(VERTEX(n, x, y, 0, CB[n % 8]))               # n = 0..9 : y de l'écran = -16 y
    # triangles : grands (ils recouvrent la cible), un sommet à la borne
    c.add(VERTEX(20, 2, -2, 0, 0xF800)).add(VERTEX(21, 40, -9, 0, 0x07E0)).add(VERTEX(22, 8, -30, 0, 0x001F))
    c.add(VERTEX(23, 0, 0, 0, 0xFFFF))
    # (ys = -16 y : -2047 -> 32752 ; 2047 -> -32752 : tous deux dans le format ; y = -2048 -> 32768 hors ; y = 2048 -> -32768 dans le format)
    c.add(TRI(20, 21, 0))                  # xs(0) = 32752, ys(0) = 32752 : dans le format -> dessiné (énorme)
    c.add(TRI(20, 21, 1))                  # xs = 32768 : rejeté
    c.add(TRI(20, 21, 3))                  # xs = -32784 : rejeté
    c.add(TRI(20, 21, 4))                  # ys = 32768 : rejeté
    c.add(TRI(20, 21, 5))                  # ys = -32768 : dedans (borne) -> dessiné
    c.add(TRI(20, 22, 2))                  # xs = -32768 : dedans, ys = -32752 -> dessiné
    c.add(TRI(20, 21, 8))                  # ys = -32784 : rejeté
    c.add(TRI(20, 21, 9))                  # ys = 32784 : rejeté
    c.add(TRI(20, 21, 22))                 # un petit triangle normal
    c.expect_rej = 5
    c.must_draw = True

    # G08 : la translation et les points de vue avec un centre cx, cy décalé / négatif et f variés (0, 1, 1023, mot avec bits hauts)
    c = mk("G08 SET_VIEW : f = 0, 1, 1023, bits hauts ignores (f, NEAR), cx cy negatifs, p de SET_VIEW et SET_MATRIX ignore", state=0x0007)
    pts = [(-16, -10, 20), (18, -14, -20), (4, 20, 0)]
    for k, (cx, cy, f, K, near, pp) in enumerate([(16 * 40, 16 * 30, 1023, 200, 10, 0xFF), (16 * 20, 16 * 10, 0xFC00 | 300, 150, 0x8000 | 20, 0x55),
                                                  (16 * 32, 16 * 24, 1, 65535, 1, 0x01), (-16 * 5, -16 * 5, 700, 100, 10, 0xFF),
                                                  (16 * 30, 16 * 20, 0, 100, 10, 0), (16 * 50, 16 * 40, 256, 0, 10, 0)]):
        c.add(SET_MATRIX(IDENT, (0, 0, 256), p=pp))
        c.add(SET_VIEW(cx, cy, f, K, near, p=pp))
        for j, (x, y, z) in enumerate(pts):
            c.add(VERTEX(j, x, y, z, CB[(k + j) % 8]))
        c.add(TRI(0, 1, 2))
    c.must_draw = True

    # G09 : cache jamais écrit après le reset (R22)
    c = mk("G09 cache invalide : TRI sur des entrees jamais ecrites apres le reset (R22), une seule invalide parmi trois", state=0x0007)
    c.add(std_view(c))
    c.add(TRI(0, 1, 2)).add(TRI(255, 255, 255)).add(TRI(7, 7, 7))
    c.add(VERTEX(0, -20, -15, 256, 0xF800)).add(VERTEX(1, 22, -10, 256, 0x07E0))
    c.add(TRI(0, 1, 2))                                                            # 2 est invalide
    c.add(TRI(2, 0, 1)).add(TRI(0, 2, 1)).add(TRI(0, 1, 255))                      # idem
    c.add(VERTEX(2, 0, 18, 256, 0x001F))
    c.add(TRI(0, 1, 2))                                                            # maintenant valide
    c.add(TRI(0, 1, 0))                                                            # indices égaux : D = 0 (rejeté, pas par le cache)
    c.add(TRI(255, 0, 1))                                                          # 255 jamais écrit
    # recompte à la main : (0,1,2) (255,255,255) (7,7,7) = 3 ; après VERTEX 0, 1 : (0,1,2) (2,0,1) (0,2,1) (0,1,255) = 4 ; (0,1,0) = D = 0 : 1 ;
    # (255,0,1) : 1  -> 9
    c.expect_rej = 3 + 4 + 1 + 1
    c.must_draw = True

    # G10 : un VERTEX remplace l'entrée tout entière ; SET_MATRIX / SET_VIEW ne touchent pas au cache (R21)
    c = mk("G10 VERTEX remplace l'entree (derriere <-> devant, couleur) ; SET_MATRIX / SET_VIEW n'invalident pas le cache (R21)", state=0x0007)
    c.add(SET_MATRIX(IDENT, (0, 0, 256))).add(std_view(c))
    c.add(VERTEX(0, -20, -15, 0, 0xF800)).add(VERTEX(1, 22, -10, 0, 0x07E0)).add(VERTEX(2, 0, 18, 0, 0x001F))
    c.add(TRI(0, 1, 2))                                                            # dessiné
    c.add(SET_MATRIX(rot(0, 0, 45), (30, -5, 256)))                                # la matrice change : le cache garde l'ancienne projection
    c.add(SET_VIEW(16 * 10, 16 * 10, 128, 300, 10))
    c.add(TRI(0, 1, 2))                                                            # même image (couleur identique), z identique
    c.add(VERTEX(1, 22, -10, -300, 0x07E0))                                        # ze = -44 : derrière : remplace l'entrée 1
    c.add(TRI(0, 1, 2))                                                            # rejeté
    c.add(SET_MATRIX(IDENT, (0, 0, 256))).add(std_view(c))
    c.add(TRI(0, 1, 2))                                                            # toujours rejeté (le cache n'a pas été recalculé)
    c.add(VERTEX(1, 22, -10, 0, 0x07E0))                                           # redevient valide, même couleur
    c.add(TRI(0, 1, 2))                                                            # dessiné de nouveau
    c.add(VERTEX(1, 22, -10, 0, 0xFFFF)).add(TRI(0, 1, 2))                         # couleur remplacée (Gouraud : le dégradé change)
    c.expect_rej = 2
    c.must_draw = True

    # G11 : faces arrière (SET_STATE[3]) : R31, un triangle et son image miroir
    c = mk("G11 faces arriere : SET_STATE[3] = 1 rejette D < 0 ; = 0 echange les sommets 1 et 2 (deux sens du meme triangle)", state=0x0007)
    c.add(SET_MATRIX(IDENT, (0, 0, 256))).add(std_view(c))
    c.add(VERTEX(0, -20, -15, 0, 0xF800)).add(VERTEX(1, 22, -10, 0, 0x07E0)).add(VERTEX(2, 0, 18, 0, 0x001F))
    c.add(TRI(0, 1, 2)).add(TRI(0, 2, 1))                                          # sans élimination : les deux sont dessinés
    c.add(SET_STATE(0x000F))                                                       # élimination des faces arrière + Gouraud + Z
    c.add(CLEAR(3, 0x4321, 0))
    c.add(TRI(0, 1, 2))                                                            # un seul des deux sens passe
    c.add(CLEAR(3, 0x4321, 0))
    c.add(TRI(0, 2, 1))
    c.add(SET_STATE(0x0003))                                                       # désactivée
    c.add(TRI(2, 1, 0)).add(TRI(1, 0, 2))
    c.expect_rej = 1                                                               # (0,1,2) et (0,2,1) : exactement un des deux est une face arrière
    c.must_draw = True

    # G12 : D = 0 : points alignés à l'écran, sommets confondus, indices égaux
    c = mk("G12 D = 0 : sommets alignes / confondus a l'ecran (deux points d'un meme rayon), indices egaux", state=0x0007)
    c.add(SET_MATRIX(IDENT, (0, 0, 256))).add(std_view(c))
    c.add(VERTEX(0, -20, -15, 0, 0xF800)).add(VERTEX(1, 22, -10, 0, 0x07E0)).add(VERTEX(2, 0, 18, 0, 0x001F))
    c.add(VERTEX(3, 10, 8, 0, 0xFFE0))                                             # milieu approximatif
    c.add(VERTEX(4, -20, -15, 0, 0x0000))                                          # confondu avec 0
    c.add(VERTEX(5, -40, -30, 256, 0xFFFF))                                        # ze = 512 : x_ecran = -20, même rayon que 0 : confondu à l'arrondi près
    c.add(VERTEX(6, 0, 0, 0, 0xF800)).add(VERTEX(7, 16, 16, 0, 0x07E0)).add(VERTEX(8, 32, 32, 0, 0x001F))   # alignés exactement (diagonale)
    c.add(TRI(0, 0, 1)).add(TRI(0, 1, 0)).add(TRI(1, 0, 0)).add(TRI(2, 2, 2))      # indices égaux : 4 rejets
    c.add(TRI(0, 4, 1)).add(TRI(4, 1, 0))                                          # sommets confondus : 2 rejets
    c.add(TRI(6, 7, 8)).add(TRI(8, 7, 6))                                          # alignés : 2 rejets
    c.add(TRI(0, 5, 1))                                                            # 0 et 5 confondus : rejet
    c.add(TRI(0, 1, 2)).add(TRI(0, 3, 2))                                          # deux triangles normaux (3 dans le 0-1-2 ou presque)
    c.expect_rej = 4 + 2 + 2 + 1
    c.must_draw = True

    # G13 : K >= ze : zs = 65 535 ; K = ze - 1 ; K = 0 (zs = 0 : jamais dessiné avec le test Z strict)
    c = mk("G13 zs : K >= ze donne 65535, K = ze - 1, K = 0 (zs = 0), K = 65535", state=0x0007)
    c.add(SET_MATRIX(IDENT, (0, 0, 0)))
    for k, K in enumerate([300, 299, 257, 256, 255, 1000, 65535, 128, 32768, 32769, 40000]):
        c.add(CLEAR(3, 0x1111 * (k % 7 + 1), 0))                                   # chaque K sur un plan Z vide (sinon un Z déjà haut masque le suivant)
        c.add(SET_VIEW(16 * 32, 16 * 24, 256, K, 1))
        c.add(VERTEX(0, -20, -15, 300, 0xF800)).add(VERTEX(1, 22, -10, 300, 0x07E0)).add(VERTEX(2, 0, 18, 200 + 25 * k, 0x001F))
        c.add(TRI(0, 1, 2))
    c.add(CLEAR(3, 0x2222, 0))
    c.add(SET_VIEW(16 * 32, 16 * 24, 256, 0, 1))                                   # K = 0 : zs = 0
    c.add(VERTEX(0, -20, -15, 300, 0xF800)).add(VERTEX(1, 22, -10, 300, 0x07E0)).add(VERTEX(2, 0, 18, 200, 0x001F)).add(TRI(0, 1, 2))
    c.add(SET_STATE(0x0004))                                                       # sans test Z, sans écriture Z : dessiné quand même
    c.add(TRI(0, 1, 2))
    c.add(SET_STATE(0x0006))                                                       # écriture Z sans test : le plan Z reçoit zs = 0
    c.add(TRI(0, 1, 2))
    c.must_draw = True
    c.expect_rej = 0

    # G14 : numéros 0, 1, 127, 128, 254, 255 et mots de TRI avec i1, i2 en 0x00, 0x80, 0xFF
    c = mk("G14 indices du cache : 0, 1, 127, 128, 254, 255 (i0 dans p, i1 et i2 dans le mot)", state=0x0007)
    c.add(SET_MATRIX(IDENT, (0, 0, 256))).add(std_view(c))
    idx = [0, 1, 127, 128, 254, 255, 2, 64, 129, 253]
    pos = [(-20, -15), (22, -10), (0, 18), (-8, -20), (16, 15), (-22, 8), (9, 0), (-3, 4), (5, -14), (12, 12)]
    for n, (x, y) in zip(idx, pos):
        c.add(VERTEX(n, x, y, 20 * (n % 7), CB[n % 8]))
    for (a, b, d) in [(0, 1, 255), (255, 254, 128), (127, 128, 254), (128, 127, 1), (1, 0, 127), (254, 255, 0), (64, 129, 253),
                      (255, 255, 254), (253, 129, 2)]:
        c.add(TRI(a, b, d))
    c.must_draw = True

    # G15 : mots d'une commande qui arrivent en retard (R10/R29) : pause au milieu de SET_MATRIX, SET_VIEW, VERTEX, TRI
    c = mk("G15 commandes de geometrie dont les mots arrivent en retard (pause au milieu de chacune)", state=0x0007)
    c.add(SET_MATRIX(rot(0, 20, 0), (0, 0, 256)))
    mm = SET_VIEW(16 * 32, 16 * 24, 256, 200, 10)
    c.cmds[-6] = (c.cmds[-6][0], c.cmds[-6][1] | F_PAUSE)                          # pause avant le 8e mot de SET_MATRIX
    c.add(mm)
    c.cmds[-3] = (c.cmds[-3][0], c.cmds[-3][1] | F_PAUSE)
    for n, (x, y, z) in enumerate([(-20, -15, 0), (22, -10, 10), (0, 18, -10)]):
        c.add(VERTEX(n, x, y, z, CB[n]))
        c.cmds[-3] = (c.cmds[-3][0], c.cmds[-3][1] | F_PAUSE)
    c.add(TRI(0, 1, 2))
    c.cmds[-1] = (c.cmds[-1][0], c.cmds[-1][1] | F_PAUSE)
    c.add(TRI(2, 1, 0))
    c.cmds[-2] = (c.cmds[-2][0], c.cmds[-2][1] | F_PAUSE)
    c.must_draw = True

    # G16 : commandes de géométrie parmi les 2D et TRI_2D, codes inconnus voisins (0x27, 0x2A ; 0x15 et 0x16 sont connus depuis l'étape 9) : GFX_CERR exact
    c = mk("G16 geometrie entre des commandes 2D et TRI_2D ; codes 0x2A et 0x27 inconnus (GFX_CERR)", state=0x0007)
    c.add(SET_MATRIX(IDENT, (0, 0, 256))).add(std_view(c))
    c.add(FILL(2, 2, 10, 8, 0x4444))
    c.add(VERTEX(0, -20, -15, 0, 0xF800)).add(UNKNOWN(0x2A, 1)).add(VERTEX(1, 22, -10, 0, 0x07E0))
    c.add(LINE(0, 0, 63, 47, 0xFFFF))
    c.add(VERTEX(2, 0, 18, 0, 0x001F)).add(UNKNOWN(0x27, 0)).add(TRI(0, 1, 2))
    c.add(TRI_2D((40 * 16, 5 * 16, 30000, 0xF800), (60 * 16, 30 * 16, 40000, 0x07E0), (20 * 16, 44 * 16, 50000, 0x001F)))
    c.add(VERTEX(3, 5, 5, 0, 0xFFE0)).add(NOP(0x11)).add(NOP(0x14)).add(TRI(3, 1, 2))
    c.add(UNKNOWN(0x28, 0x13))
    c.must_draw = True

    # G17 : numérateurs de 29 bits : f = 1 023, xe = ±32 768, ze = 1 à 3 (quotients jusqu'à 2^29) : xs hors format, jamais replié
    c = mk("G17 divisions extremes : f = 1023, xe = +-32768, ze = 1 (quotient de 29 bits, hors format), ze = 32767", state=0x0007)
    c.add(SET_MATRIX(IDENT, (0, 0, 0)))
    c.add(SET_VIEW(16 * 32, 16 * 24, 1023, 65535, 0))
    c.add(VERTEX(0, -32768, 0, 1, 0xF800)).add(VERTEX(1, 32767, 5, 1, 0x07E0))            # |xe f 16| = 536 346 624 : xs = cx - 536 M : hors
    c.add(VERTEX(2, -32768, 3, 32767, 0x001F))                                           # xs = cx - 16 368 = -1023 pixels : dans le format
    c.add(VERTEX(3, 0, 0, 2, 0xFFE0)).add(VERTEX(4, 1, -1, 1, 0x07FF))                   # (0, 0) et (1 023 px, 1 023 px)
    c.add(VERTEX(5, 3, -5, 32767, 0xF81F)).add(VERTEX(6, 20, -3, 40, 0xFFFF)).add(VERTEX(7, -30, 2, 33, 0x8410))
    c.add(TRI(0, 3, 4)).add(TRI(1, 3, 4)).add(TRI(3, 4, 0))                              # 3 rejets (hors format)
    c.add(TRI(2, 3, 4)).add(TRI(3, 4, 2)).add(TRI(5, 6, 7)).add(TRI(2, 6, 7))
    c.expect_rej = 3
    c.must_draw = True

    # G18 : arrondi au plus proche, demi vers le haut sur la valeur ABSOLUE (R24, §11.1) : des xe·f·16 / ze exactement égaux à n + 1/2, positifs et négatifs
    c = mk("G18 arrondi de la division : quotients exactement a n + 1/2, positifs et negatifs (arrondi sur la valeur absolue)", state=0x0007)
    c.add(SET_VIEW(16 * 32, 16 * 24, 3, 65535, 1))
    rng = random.Random(1818)
    n_v = 0
    for ze in (32, 96, 96, 160, 224, 96):
        c.add(SET_MATRIX(IDENT, (0, 0, ze)))
        half = [v for v in range(-300, 301) if (abs(v) * 3 * 16) % ze == ze // 2]
        pts = [(rng.choice(half), rng.choice(half)) for _ in range(3)]
        for j, (xe, ye) in enumerate(pts):
            c.add(VERTEX(n_v % 8, xe, ye, 0, CB[(n_v + j) % 8]))
            n_v += 1
        c.add(TRI((n_v - 3) % 8, (n_v - 2) % 8, (n_v - 1) % 8))
    c.must_draw = True

    return cases


# ----------------------------------------------------------------------------------------------------------------------
#  Cubes (ensemble « ale »)
# ----------------------------------------------------------------------------------------------------------------------
def cube_tris():
    """12 triangles (indices 0-7 : bits 4x + 2y + z) dont la normale N = (P1 - P0) x (P2 - P0) pointe vers l'EXTÉRIEUR (R31)"""
    def sommet(k):
        return ((1 if k & 4 else -1), (1 if k & 2 else -1), (1 if k & 1 else -1))
    out = []
    for a in range(3):
        for sg in (-1, 1):
            u, v = [i for i in range(3) if i != a]
            coins = []
            for (cu, cv) in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
                p = [0, 0, 0]
                p[a], p[u], p[v] = sg, cu, cv
                coins.append(4 * (p[0] > 0) + 2 * (p[1] > 0) + (p[2] > 0))
            for t in ((coins[0], coins[1], coins[2]), (coins[0], coins[2], coins[3])):
                P = [sommet(k) for k in t]
                d1 = [P[1][i] - P[0][i] for i in range(3)]
                d2 = [P[2][i] - P[0][i] for i in range(3)]
                N = (d1[1] * d2[2] - d1[2] * d2[1], d1[2] * d2[0] - d1[0] * d2[2], d1[0] * d2[1] - d1[1] * d2[0])
                out.append(t if N[a] * sg > 0 else (t[0], t[2], t[1]))
    return out


CUBE_TRIS = cube_tris()


def cube_cases(zb):
    cases = []
    for k, (name, cull, rx, ry, rz, size, tz, W, H) in enumerate([
            ("G20 cube complet (12 triangles), faces arriere dessinees (SET_STATE = 0x0007)", False, 25, 35, 0, 40, 200, 64, 48),
            ("G21 le meme cube, faces arriere eliminees (SET_STATE[3] = 1)", True, 25, 35, 0, 40, 200, 64, 48),
            ("G22 cube tourne de 3 angles, z-buffer : 3 images a la suite dans la meme cible", True, 0, 0, 0, 36, 190, 64, 48)]):
        c = new_case(name, zb + 0x4000 * k, W, H, sets=("ale", "mix") if k == 1 else ("ale",), state=(0x000F if cull else 0x0007))
        z = c.S
        c.add(std_view(c, K=140, near=20))
        angles = [(rx, ry, rz)] if k < 2 else [(10, 20, 5), (35, 50, 15), (60, 80, 40)]
        for fr, (ax, ay, az) in enumerate(angles):
            if fr:
                c.add(CLEAR(3, 0x0821 * fr, 0))
            c.add(SET_MATRIX(rot(ax, ay, az, 1.0), (0, 0, tz)))
            for n in range(8):
                x, y, zz = [(size if (n & b) else -size) for b in (4, 2, 1)]
                c.add(VERTEX(n, x, y, zz, [0xF800, 0x07E0, 0x001F, 0xFFE0, 0x07FF, 0xF81F, 0xFFFF, 0x8410][n]))
            for (i, j, l) in CUBE_TRIS:
                c.add(TRI(i, j, l))
        c.must_draw = True
        if k == 0:
            c.expect_rej = 0
        cases.append(c)
    return cases


# ----------------------------------------------------------------------------------------------------------------------
#  Listes aléatoires (ensemble « ale ») : géométrie + 2D + TRI_2D
# ----------------------------------------------------------------------------------------------------------------------
def rand_matrix(rng):
    r = rng.random()
    if r < 0.50:
        return rot(rng.uniform(-180, 180), rng.uniform(-180, 180), rng.uniform(-180, 180), rng.choice([1.0, 1.0, 0.5, 1.5, 1.9, -1.0, 0.25]))
    if r < 0.60:
        return list(IDENT)
    if r < 0.75:
        return [rng.choice([0, 0, 16384, -16384, 8192, 32767, -32768, 4096]) for _ in range(9)]
    if r < 0.82:
        return [0] * 9
    return [rng.randrange(-32768, 32768) for _ in range(9)]


def rand_vertex_xyz(rng):
    r = rng.random()
    if r < 0.80:
        return rng.randrange(-60, 61), rng.randrange(-60, 61), rng.randrange(-60, 61)
    if r < 0.90:
        return rng.randrange(-400, 401), rng.randrange(-400, 401), rng.randrange(-400, 401)
    return rng.choice([-32768, 32767, 0, -1, 1, 20000, -20000]), rng.choice([-32768, 32767, 0, 5, -9, 16000]), \
        rng.choice([-32768, 32767, 0, 300, -300, 16000])


def rand_geo_case(rng, k, ncmd, zbase, sets):
    W, H = rng.choice([(32, 24), (48, 32), (64, 48), (40, 40), (24, 56)])
    c = new_case("R%02d aleatoire : geometrie + 2D + TRI_2D (graine %d, cible %dx%d, %d commandes)" % (k, k, W, H, ncmd), zbase, W, H,
                 sets=sets, clear=rng.choice([3, 3, 1]), bg=rng.getrandbits(16), state=rng.choice([0x0003, 0x0007, 0x000F, 0x000B, 0x0001, 0x0002, 0x0005]),
                 zclear=rng.choice([0, 0, 0x1000]))
    z = c.S
    written = []
    c.add(SET_VIEW(16 * (W // 2) + rng.randrange(-40, 41), 16 * (H // 2) + rng.randrange(-40, 41), rng.choice([128, 200, 256, 256, 400, 700, 1023]),
                   rng.choice([0, 100, 200, 300, 500, 5000, 65535]), rng.choice([0, 1, 10, 50, 200, 5000])))
    c.add(SET_MATRIX(rand_matrix(rng) if rng.random() < 0.3 else rot(rng.uniform(-60, 60), rng.uniform(-60, 60), rng.uniform(-60, 60)),
                     (rng.randrange(-40, 41), rng.randrange(-40, 41), rng.randrange(150, 450))))
    for _ in range(ncmd):
        r = rng.random()
        if r < 0.33:
            n = rng.choice([rng.randrange(0, 12)] * 4 + [rng.randrange(0, 256), 255, 0, 127, 128])
            x, y, zz = rand_vertex_xyz(rng)
            c.add(VERTEX(n, x, y, zz, rng.getrandbits(16) if rng.random() < 0.5 else rng.choice(CB)))
            written.append(n)
        elif r < 0.62:
            def pick():
                return rng.choice(written) if written and rng.random() < 0.88 else rng.randrange(256)
            c.add(TRI(pick(), pick(), pick()))
        elif r < 0.70:
            c.add(SET_MATRIX(rot(rng.uniform(-90, 90), rng.uniform(-90, 90), rng.uniform(-90, 90), rng.choice([1.0, 1.0, 0.7, 1.4])) if rng.random() < 0.8
                             else rand_matrix(rng),
                             (rng.randrange(-60, 61), rng.randrange(-60, 61), rng.choice([rng.randrange(100, 500), rng.randrange(-100, 100), 0]))),
                  rng.choice([0, 0, 0, F_DRAIN]))
        elif r < 0.75:
            c.add(SET_VIEW(16 * (W // 2) + rng.randrange(-300, 301), 16 * (H // 2) + rng.randrange(-300, 301),
                           rng.choice([0, 1, 100, 256, 256, 500, 1023, 0xFC00 | 300]), rng.choice([0, 1, 100, 255, 256, 257, 800, 65535, 40000]),
                           rng.choice([0, 1, 2, 100, 255, 256, 1000, 0x8000 | 5])), rng.choice([0, 0, 0, F_DRAIN]))
        elif r < 0.80:
            c.add(SET_STATE(rng.choice([0x0003, 0x0007, 0x000F, 0x000B, 0x0001, 0x0002, 0x0004, 0x0008, 0, 0x000D])))
        elif r < 0.84:
            c.add(FILL(rng.randrange(-5, W), rng.randrange(-5, H), rng.randrange(-2, 20), rng.randrange(-2, 20), rng.getrandbits(16)))
        elif r < 0.87:
            c.add(LINE(rng.randrange(-8, W + 8), rng.randrange(-8, H + 8), rng.randrange(-8, W + 8), rng.randrange(-8, H + 8), rng.getrandbits(16)))
        elif r < 0.93:
            def xy(w, extreme=0.03):
                if rng.random() < extreme:
                    return rng.choice([-32768, 32767, -20000])
                return rng.randrange(-8 * 16, (w + 8) * 16)
            c.add(TRI_2D(*[(xy(W), xy(H), rng.getrandbits(16), rng.getrandbits(16)) for _ in range(3)]))
        elif r < 0.95:
            c.add(CLEAR(rng.choice([1, 2, 3]), rng.getrandbits(16), rng.choice([0, rng.getrandbits(16)])))
        elif r < 0.97:
            c.add(UNKNOWN(rng.choice([0x2A, 0x0F, 0x27, 0x20, 0xFF]), rng.getrandbits(8)))
        else:
            c.add(NOP(rng.getrandbits(8)))
    return c


# ----------------------------------------------------------------------------------------------------------------------
#  Cas « rst » : reset du bus pendant une commande de géométrie, FIFO pleine, sondes de GFX_STAT
# ----------------------------------------------------------------------------------------------------------------------
def reset_case(name, zbase, partial, delay, sets=("rst",), imm=None):
    """A : état non identité, VERTEX d'indices variés, un TRI dessiné dans F, puis la commande interrompue (partial : liste des mots
    de la commande poussés) ; reset après `delay` cycles ; B : cache invalide (TRI sur les indices de A), valeurs du reset (vue, matrice),
    puis dessin normal"""
    c = new_case(name, zbase, 64, 48, sets=sets, free=True, clear=0)
    z = c.S
    c.kind = 1 if imm is None else 4
    c.imm = 0 if imm is None else imm
    # --- A : tout dans F (zone non comparée)
    c.add(z.ftarget())
    c.add(CLEAR(3, 0x7777, 0))
    c.add(SET_STATE(0x000F))
    c.add(SET_MATRIX(rot(15, 20, 25, 1.3), (11, -7, 300)))
    c.add(SET_VIEW(16 * 16, 16 * 12, 400, 150, 20))
    xs = [(-20, -15, 0), (22, -10, 5), (0, 18, -5), (-8, -20, 9), (16, 15, 3), (-22, 8, 7), (9, 0, 2)]
    for n, (x, y, zz), in zip([0, 1, 2, 127, 128, 254, 255], xs):
        c.add(VERTEX(n, x, y, zz, CB[n % 8]))
    c.add(TRI(0, 1, 2)).add(TRI(255, 254, 128)).add(TRI(127, 128, 254))
    c.add(partial)                                                         # la commande interrompue (poussée en tout ou en partie)
    c.nA = len(c.cmds)
    c.delay = delay
    # --- B : après le reset
    tris_inv = TRI(0, 1, 2) + TRI(127, 128, 254) + TRI(254, 255, 0) + TRI(255, 255, 255) + TRI(1, 2, 127)          # 5 rejets : cache invalide
    if imm is not None:                 # genre 4 : ces TRI sont les premiers mots poussés, tout de suite après le reset (pendant le balayage du cache)
        c.add(tris_inv)
    c.add(z.target()).add(z.ztarget()).add(CLEAR(3, 0x3C3C, 0)).add(SET_STATE(0x0007))
    if imm is None:
        c.add(tris_inv)
    c.add(VERTEX(0, 60, -20, 400, 0xF800)).add(VERTEX(1, 150, -60, 500, 0x07E0)).add(VERTEX(2, 40, -80, 350, 0x001F))   # valeurs du reset de la vue : f = 256, cx = cy = 0
    c.add(TRI(0, 1, 2))                                                    # dessiné
    c.add(VERTEX(255, 100, -50, 450, 0xFFE0)).add(VERTEX(254, 40, -120, 380, 0x07FF)).add(VERTEX(128, 10, -20, 300, 0xF81F))
    c.add(TRI(255, 254, 128)).add(TRI(0, 1, 200))                           # le 2e : 200 jamais écrit : rejeté
    c.add(VERTEX(127, 300, -30, 700, 0xFFFF)).add(TRI(127, 128, 254))
    c.expect_rej = 5 + 1
    c.must_draw = True
    return c


def fifo_case(zbase, sets=("rst",)):
    """4 WAIT_VBL retiennent le moteur ; 230 VERTEX + TRI arrivent : la FIFO (1 024 mots) se remplit pendant que le module de géométrie calcule"""
    c = new_case("G40 FIFO pleine pendant des VERTEX : 230 VERTEX + 40 TRI derriere 4 WAIT_VBL (flux controle par GFX_FREE)", zbase, 64, 48, sets=sets, state=0x0007)
    c.kind = 2
    c.add(std_view(c, K=150, near=10))
    c.add(SET_MATRIX(rot(10, 25, 5, 1.0), (0, 0, 256)))
    for _ in range(4):
        c.add([0x0800])
    rng = random.Random(4040)
    n_in = 0
    for v in range(230):
        c.add(VERTEX(v % 256, rng.randrange(-30, 31), rng.randrange(-30, 31), rng.randrange(-30, 31), rng.choice(CB)))
        if v % 6 == 5 and v >= 11:
            base = v - 10
            c.add(TRI((base % 256), ((base + 3) % 256), ((base + 7) % 256)))
            n_in += 1
    for t in range(40):
        c.add(TRI(rng.randrange(0, 230), rng.randrange(0, 230), rng.randrange(0, 230)))
    c.must_draw = True
    return c


def stat_case(zbase, sets=("rst",)):
    """VERTEX projetés (99 cycles) suivis chacun d'une lecture de GFX_STAT juste après leur dernier mot : GFX_STAT[1] doit être 1 (commande en cours
    ou mots encore dans la FIFO, §6.2) ; au moins la moitié des sondes (min_busy = 12 sur 24)"""
    c = new_case("G41 GFX_STAT[1] = 1 juste apres le dernier mot d'un VERTEX (24 sondes, au moins 12 attendues)", zbase, 64, 48, sets=sets, state=0x0007)
    c.kind = 3
    c.add(std_view(c, K=150, near=10)).add(SET_MATRIX(rot(5, 15, 0), (0, 0, 256)))
    rng = random.Random(4141)
    for v in range(24):
        w = VERTEX(v % 3, rng.randrange(-30, 31), rng.randrange(-30, 31), rng.randrange(-30, 31), rng.choice(CB))
        c.add(w)
        c.cmds[-1] = (c.cmds[-1][0], c.cmds[-1][1] | F_STAT)
        if v % 3 == 2:
            c.add(TRI(0, 1, 2))
    c.min_busy = 12
    c.must_draw = True
    return c


def rst_cases(zb):
    cases = []
    delays = [0, 6, 12, 20, 30, 45]
    k = 0

    def add(c):
        nonlocal k
        cases.append(c)
        k += 1
    z = Zone(0, 64, 48, True)
    tri_a = TRI(0, 1, 2)
    mat = SET_MATRIX(rot(30, 40, 50, 1.0), (5, 5, 5))
    vtx = VERTEX(77, 12, -8, 30, 0xF800)
    tri2 = TRI(255, 254, 128)
    view = SET_VIEW(16 * 5, 16 * 5, 100, 100, 5)
    for d in delays:
        add(reset_case("G42 reset du bus %d cycles apres un SET_MATRIX complet" % d, zb + 0x4000 * k, mat, d, ("rst", "mix") if d == 12 else ("rst",)))
    for n in (1, 5, 8, 12):
        add(reset_case("G43 reset du bus pendant la reception de SET_MATRIX (%d mots sur 13)" % n, zb + 0x4000 * k, mat[:n], 10))
    for n in (1, 3, 5):
        add(reset_case("G44 reset du bus pendant la reception de SET_VIEW (%d mots sur 6)" % n, zb + 0x4000 * k, view[:n], 10))
    for d in (0, 5, 10, 20, 30):
        add(reset_case("G45 reset du bus %d cycles apres un VERTEX projete complet" % d, zb + 0x4000 * k, vtx, d, ("rst", "mix") if d == 10 else ("rst",)))
    for n in (1, 2, 4):
        add(reset_case("G46 reset du bus pendant la reception d'un VERTEX (%d mots sur 5)" % n, zb + 0x4000 * k, vtx[:n], 10))
    add(reset_case("G47 reset du bus apres un VERTEX derriere le plan proche", zb + 0x4000 * k, VERTEX(78, 3, 3, -900, 0x07E0), 10))
    for d in (0, 4, 8, 14, 20, 30, 50, 90):
        add(reset_case("G48 reset du bus %d cycles apres un TRI (emission de TRI_2D, dessin)" % d, zb + 0x4000 * k, tri2 + [], d,
                       ("rst", "mix") if d == 14 else ("rst",)))
    add(reset_case("G49 reset du bus apres l'en-tete d'un TRI seul", zb + 0x4000 * k, tri_a[:1], 10))
    for im in (25, 40, 60):
        add(reset_case("G4B reset du bus, puis TRI envoyes %d cycles apres le reset, pendant le balayage du cache" % im, zb + 0x4000 * k, mat, 10, ("rst",), imm=im))
    add(reset_case("G4A reset du bus pendant un TRI_2D (8 mots sur 13)", zb + 0x4000 * k, TRI_2D((10, 10, 100, 1), (400, 40, 200, 2), (100, 300, 300, 3))[:8], 10))
    return cases


# ----------------------------------------------------------------------------------------------------------------------
#  Sorties
# ----------------------------------------------------------------------------------------------------------------------
def write_case(outdir, ens, k, c):
    with open(os.path.join(outdir, "ggeo_%s_%d.cmd.hex" % (ens, k)), "w") as f:
        for (w, fl) in c.cmds:
            f.write("%05x\n" % (fl | w))
    with open(os.path.join(outdir, "ggeo_%s_%d.ini.hex" % (ens, k)), "w") as f:
        f.writelines("%04x\n" % v for v in c.ini)
    with open(os.path.join(outdir, "ggeo_%s_%d.exp.hex" % (ens, k)), "w") as f:
        f.writelines("%04x\n" % v for v in c.exp)


def meta_words(c):
    return [c.zbase, c.zn, len(c.cmds), c.cerr, c.pix, c.rej, c.kind, c.nA, c.delay, c.skip[0], c.skip[1], c.min_busy, c.imm, 0, 0, 0]


def build_all(nrand):
    cases = []
    cases += hand_cases(0x040000)
    cases += cube_cases(0x0A0000)
    for k in range(nrand):
        rng = random.Random(7000 + k)
        sets = ("ale", "mix") if k in (1, 6) else ("ale",)
        cases.append(rand_geo_case(rng, k, rng.choice([70, 90, 110, 130]), 0x0C0000 + 0x4000 * k, sets))
    cases += rst_cases(0x100000)
    cases.append(fifo_case(0x1C0000, ("rst", "mix")))
    cases.append(stat_case(0x1C8000))
    # le 54 MHz reprend aussi quelques cas à la main
    for c in cases:
        if c.name[:3] in ("G01", "G05", "G09", "G15"):
            c.sets.add("mix")
    return cases


def main():
    args = sys.argv[1:]
    outdir = os.path.join(ROOT, "build", "verif")
    liste, nrand = False, 10
    i = 0
    while i < len(args):
        a = args[i]
        if a == "-o":
            outdir = args[i + 1]; i += 2; continue
        if a == "--liste":
            liste = True
        elif a == "--n":
            nrand = int(args[i + 1]); i += 1
        i += 1
    cases = build_all(nrand)
    if liste:
        for k, c in enumerate(cases):
            print("%2d %-5s %s" % (k, ",".join(sorted(c.sets)), c.name))
        return 0
    gm = get_model()
    mem = new_mem()
    problems = []
    for c in cases:
        finish(c, gm, mem, problems)
    # zones disjointes
    zs = sorted((c.zbase, c.zbase + c.zn, c.name) for c in cases)
    for (a0, a1, n0), (b0, b1, n1) in zip(zs, zs[1:]):
        if b0 < a1:
            problems.append("zones qui se recouvrent : %s et %s" % (n0, n1))
    for c in cases:
        if c.zbase + c.zn > MEMSIZE or c.zn > 655360:
            problems.append("%s : la zone est trop grande" % c.name)
    os.makedirs(outdir, exist_ok=True)
    tot = 0
    for ens in ("cas", "ale", "rst", "mix"):
        sel = [c for c in cases if ens in c.sets]
        meta = [len(sel)]
        with open(os.path.join(outdir, "ggeo_%s_cases.txt" % ens), "w") as ft:
            for k, c in enumerate(sel):
                write_case(outdir, ens, k, c)
                meta += meta_words(c)
                ft.write("%d\t%s\t%d mots\tGFX_CERR %d\tGFX_PIX %d\tGFX_REJ %d\n" % (k, c.name, len(c.cmds), c.cerr, c.pix, c.rej))
                tot += len(c.cmds)
        assert len(meta) <= 16 * 80 + 1, "trop de cas pour tb_ggeo.v (meta : 1 + 16 x 80 mots)"
        meta += [0] * (16 * 80 + 1 - len(meta))
        with open(os.path.join(outdir, "ggeo_%s_meta.hex" % ens), "w") as f:
            f.writelines("%08x\n" % v for v in meta)
        print("  ensemble %-4s : %2d cas" % (ens, len(sel)))
    for c in cases:
        print("  %-110s %4d mots  REJ %2d  PIX %4d  mots dessines %6d" % (c.name[:110], len(c.cmds), c.rej, c.pix, c.pixels))
    if problems:
        for p in problems:
            print("ECART : " + p)
        print("ECHEC gen_geo : %d écart(s) / assertion(s) non tenue(s)" % len(problems))
        return 1
    print("OK gen_geo : %d cas, deux calculs independants (gfx_model geo=True / MiniGeo + gfx_model sans geometrie) identiques, assertions tenues ; dossier %s" %
          (len(cases), outdir))
    return 0


if __name__ == "__main__":
    sys.exit(main())
