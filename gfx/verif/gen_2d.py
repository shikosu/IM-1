#!/usr/bin/env python3
# =============================================================================
#  IM-1, carte graphique, étape 5 : génération des listes de commandes 2D, de la mémoire initiale et du résultat attendu
#  (vérificateur, d'après le rapport 16 §6.2, §7, §10.1, §10.2, §10.3)
# =============================================================================
#  Écrit les fichiers lus par tb_g2d.v (dossier build/verif/, ou celui donné par -o) :
#    g2d_meta.hex       1re ligne = nombre de cas N ; puis 8 mots de 32 bits par cas :
#                         0 base A16 de la zone, 1 longueur de la zone (mots de 16 bits), 2 nombre de mots de commande,
#                         3 GFX_CERR attendu, 4 GFX_PIX attendu (pixels / 256), 5 1 = la liste contient SWAP,
#                         6 base du dernier SWAP, 7 réservé
#    g2d_<k>.cmd.hex    mots de commande, 5 chiffres hexa : bit 16 = « attendre le moteur au repos avant ce mot »
#    g2d_<k>.ini.hex    contenu initial de la zone (un mot de 16 bits par ligne)
#    g2d_<k>.exp.hex    contenu attendu de la zone après les commandes
#    g2d_cases.txt      noms des cas (pour les messages)
#    g2d720.*           le cas du banc tb_g2d720 (même format, un seul cas, k = « 720 »)
#  Seules les zones utiles de la SDRAM sont écrites (quelques milliers de mots par cas).
#
#  Le résultat attendu vient de outils/gfx_model.py : classe Moteur(mem), execute(words), compteurs {'cerr', 'pix'}, swaps
#  [(base, attend)], vbl. Un 2e modèle, INDÉPENDANT, plus petit (classe Mini ci-dessous, écrit d'après le rapport seul)
#  tourne sur les mêmes listes : tout écart (mémoire, GFX_CERR) entre les deux est un défaut du modèle ou de ce script, et
#  fait échouer le script (code 1). Les pixels comptés (GFX_PIX) sont comparés aussi : voir « HYPOTHÈSES ».
#
#  Graines fixes : le même résultat à chaque lancement. Options :
#    -o dossier        dossier de sortie (défaut build/verif)
#    --mini            n'utilise que le modèle Mini (tant que outils/gfx_model.py n'a pas la classe Moteur)
#    --liste           affiche les noms des cas et s'arrête
#    --n N             nombre de listes aléatoires (défaut 14)
#
#  HYPOTHÈSES (le rapport ne les écrit pas) :
#   G1  GFX_PIX = (nombre de mots de pixels écrits par le moteur depuis le reset du bus) >> 8, lu une fois à la fin du cas
#       (les cas commencent par un reset du bus, compteurs à 0). Un CLEAR p = 3 écrit deux plans : on compte les deux (Mini).
#       Un pixel transparent d'un BLIT, un pixel hors de la cible ne sont pas des écritures.
#   G2  les surfaces d'un même cas ne se recouvrent pas en mémoire ; la source et la cible d'un BLIT sont soit la même
#       surface (même base, W, H : recouvrement permis), soit deux surfaces disjointes.
#   G3  coordonnées de 16 bits signés, sommes (x + w, y + h) calculées en entiers sans débordement ; e2 = 2 × err de
#       LINE sans débordement (pas de limite de 16 bits sur les termes internes).
#   G4  SET_TARGET p = 1 (plan Z) : W et H sont ignorés ; p = 3 n'est pas utilisé ; les bases sont paires.
#   G6  SWAP / SET_TARGET : le bit 0 de base_l est forcé à 0 (comme DISP_BASE_L au §6.2).
#   G5  le plan Z a les dimensions de la cible couleur au moment du CLEAR p[1] (adresse zbase + y × W + x).
# =============================================================================
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, "outils"))

LEN = {0x00: 1, 0x01: 5, 0x02: 3, 0x03: 6, 0x04: 6, 0x05: 7, 0x06: 2, 0x07: 3, 0x08: 1, 0x09: 2,
       0x10: 13, 0x11: 13, 0x12: 6, 0x13: 5, 0x14: 2}              # §10.2, §10.3 : longueurs fixes
MEMSIZE = 1 << 22


def s16(v):
    v &= 0xFFFF
    return v - 65536 if v & 0x8000 else v


# ----------------------------------------------------------------------------------------------------------------------
#  Écriture des commandes (§10.2)
# ----------------------------------------------------------------------------------------------------------------------
def NOP(p=0): return [p & 0xFF]
def SET_TARGET(p, base, w, h): return [0x0100 | p, (base >> 16) & 0xFFFF, base & 0xFFFF, w & 0xFFFF, h & 0xFFFF]
def CLEAR(p, color=0, z=0): return [0x0200 | p, color & 0xFFFF, z & 0xFFFF]
def FILL(x, y, w, h, c): return [0x0300, x & 0xFFFF, y & 0xFFFF, w & 0xFFFF, h & 0xFFFF, c & 0xFFFF]
def LINE(x0, y0, x1, y1, c): return [0x0400, x0 & 0xFFFF, y0 & 0xFFFF, x1 & 0xFFFF, y1 & 0xFFFF, c & 0xFFFF]
def BLIT(p, sx, sy, w, h, dx, dy): return [0x0500 | p] + [v & 0xFFFF for v in (sx, sy, w, h, dx, dy)]
def SET_KEY(c): return [0x0600, c & 0xFFFF]
def SWAP(p, base): return [0x0700 | p, (base >> 16) & 0xFFFF, base & 0xFFFF]
def WAIT_VBL(): return [0x0800]
def SET_STATE(s): return [0x0900, s & 0xFFFF]
def UNKNOWN(code, p=0): return [(code << 8) | p]
# Étape 6 (rapport 16 §25) : TRI_2D (0x10) est dessiné par le moteur et vérifié par tb_gtri ; étape 7 : les codes 0x11-0x14
# (géométrie 3D) sont exécutés par im1gfx_geo et vérifiés par leurs propres bancs. Ce banc 2D ne génère donc plus aucune commande
# 3D : la liste des codes « encore sautés » est VIDE (elle resservira si une étape future ajoute un code sauté).
SAUTES_3D = []

def SKIP3D(code, rng, p=0):
    """une commande 3D avec ses mots de paramètres : des en-têtes qui ressemblent à des commandes valides (un saut trop court
    les exécuterait : écriture dans la SDRAM ou GFX_CERR + 1)"""
    n = LEN[code]
    body = []
    for _ in range(n - 1):
        body.append(rng.choice([0x0300, 0x0200, 0x0400, 0x0500, 0x0123, 0x7F00, 0x0100, 0x0005, 0xFFFF]))
    return [(code << 8) | p] + body


# ----------------------------------------------------------------------------------------------------------------------
#  Modèle indépendant (petit) : Mini
# ----------------------------------------------------------------------------------------------------------------------
class Mini:
    """Le moteur 2D du §10.2, écrit d'après le rapport seul. Même interface que gfx_model.Moteur."""

    def __init__(self, mem):
        self.mem = mem
        self.t = (0, 0, 0)          # cible couleur (base, W, H)
        self.z = 0                  # base du plan Z
        self.s = (0, 0, 0)          # source
        self.key = 0
        self.compteurs = {'cerr': 0, 'pix': 0}
        self.swaps = []
        self.vbl = 0

    def put(self, base, w, x, y, c):
        self.mem[(base + y * w + x) & (MEMSIZE - 1)] = c & 0xFFFF
        self.compteurs['pix'] += 1

    def get(self, base, w, x, y):
        return self.mem[(base + y * w + x) & (MEMSIZE - 1)]

    def execute(self, words):
        i, n = 0, len(words)
        while i < n:
            h = words[i]
            c, p = h >> 8, h & 0xFF
            ln = LEN.get(c)
            if ln is None:
                self.compteurs['cerr'] += 1
                i += 1
                continue
            a = [v & 0xFFFF for v in words[i + 1:i + ln]]
            i += ln
            if c == 0x01:
                base = ((a[0] & 0x3F) << 16) | (a[1] & 0xFFFE)
                k = p & 3
                if k == 0:
                    self.t = (base, a[2], a[3])
                elif k == 1:
                    self.z = base
                elif k == 2:
                    self.s = (base, a[2], a[3])
            elif c == 0x02:
                base, w, hh = self.t
                if p & 1:
                    for y in range(hh):
                        for x in range(w):
                            self.put(base, w, x, y, a[0])
                if p & 2:
                    for y in range(hh):
                        for x in range(w):
                            self.put(self.z, w, x, y, a[1])
            elif c == 0x03:
                x, y, w, hh, col = s16(a[0]), s16(a[1]), s16(a[2]), s16(a[3]), a[4]
                base, tw, th = self.t
                if w > 0 and hh > 0:
                    for yy in range(max(y, 0), min(y + hh, th)):
                        for xx in range(max(x, 0), min(x + w, tw)):
                            self.put(base, tw, xx, yy, col)
            elif c == 0x04:
                x0, y0, x1, y1, col = s16(a[0]), s16(a[1]), s16(a[2]), s16(a[3]), a[4]
                base, tw, th = self.t
                dx = abs(x1 - x0); sx = 1 if x0 < x1 else -1
                dy = -abs(y1 - y0); sy = 1 if y0 < y1 else -1
                err = dx + dy
                while True:
                    if 0 <= x0 < tw and 0 <= y0 < th:
                        self.put(base, tw, x0, y0, col)
                    if x0 == x1 and y0 == y1:
                        break
                    e2 = 2 * err
                    if e2 >= dy:
                        err += dy; x0 += sx
                    if e2 <= dx:
                        err += dx; y0 += sy
            elif c == 0x05:
                sx, sy, w, hh, dx, dy = [s16(v) for v in a]
                sb, sw, sh = self.s
                tb, tw, th = self.t
                if w > 0 and hh > 0:
                    i0 = max(0, -sx, -dx); i1 = min(w, sw - sx, tw - dx)
                    j0 = max(0, -sy, -dy); j1 = min(hh, sh - sy, th - dy)
                    # tout lire avant d'écrire (nécessaire seulement pour la même surface ; sans effet sinon)
                    vals = [(ii, jj, self.get(sb, sw, sx + ii, sy + jj)) for jj in range(j0, j1) for ii in range(i0, i1)]
                    for ii, jj, v in vals:
                        if (p & 1) and v == self.key:
                            continue
                        self.put(tb, tw, dx + ii, dy + jj, v)
            elif c == 0x06:
                self.key = a[0]
            elif c == 0x07:
                self.swaps.append((((a[0] & 0x3F) << 16) | (a[1] & 0xFFFE), p & 1))
            elif c == 0x08:
                self.vbl += 1
            # NOP, SET_STATE, 3D : rien (les 3D sont sautées avec leur longueur complète, sans GFX_CERR : décision de l'étape 5)


# ----------------------------------------------------------------------------------------------------------------------
#  Cas
# ----------------------------------------------------------------------------------------------------------------------
class Case:
    def __init__(self, name, zbase, zn):
        self.name = name
        self.zbase = zbase
        self.zn = zn
        self.ini = [0] * zn
        self.cmds = []                   # liste de (mot, drain)
        self.exp = None
        self.cerr = 0
        self.pix = 0
        self.swap = 0
        self.swapbase = 0

    def add(self, words, drain=False):
        for k, w in enumerate(words):
            self.cmds.append((w & 0xFFFF, bool(drain and k == 0)))


def get_engines(mini_only):
    engines = [("Mini", Mini)]
    if not mini_only:
        try:
            import gfx_model
            if hasattr(gfx_model, "Moteur"):
                engines.insert(0, ("gfx_model.Moteur", gfx_model.Moteur))
            else:
                print("ATTENTION : outils/gfx_model.py n'a pas de classe Moteur (utiliser --mini pour s'en passer)")
                sys.exit(2)
        except ImportError as e:
            print("ATTENTION : import de gfx_model impossible :", e)
            sys.exit(2)
    return engines


BIG = None


def run_case(case, engines, mem_store):
    """Exécute la liste avec chaque moteur sur une mémoire où seule la zone est remplie ; rend la liste des écarts."""
    words = [w for (w, _) in case.cmds]
    res = []
    for name, cls in engines:
        mem = mem_store[name]
        mem[case.zbase:case.zbase + case.zn] = case.ini
        eng = cls(mem)
        eng.execute(words)
        out = mem[case.zbase:case.zbase + case.zn]
        # la mémoire hors de la zone ne doit pas avoir bougé : on le vérifie sur la mémoire entière (elle est à 0 hors zone)
        res.append((name, eng, list(out)))
        # remise à 0 de la zone, et de tout ce que le moteur a pu écrire ailleurs (détecté par balayage de la zone, voir plus bas)
        mem[case.zbase:case.zbase + case.zn] = [0] * case.zn
    return res


def finish(case, engines, mem_store, problems):
    words = [w for (w, _) in case.cmds]
    outs = []
    for name, cls in engines:
        mem = mem_store[name]
        mem[case.zbase:case.zbase + case.zn] = case.ini
        eng = cls(mem)
        eng.execute(words)
        out = mem[case.zbase:case.zbase + case.zn]
        mem[case.zbase:case.zbase + case.zn] = [0] * case.zn
        # une écriture hors de la zone laisserait des mots non nuls ailleurs : balayage rapide
        stray = [i for i, v in enumerate(mem) if v and not (case.zbase <= i < case.zbase + case.zn)]
        if stray:
            problems.append("%s : le modèle %s écrit hors de la zone (A16 %06X…)" % (case.name, name, stray[0]))
            for i in stray:
                mem[i] = 0
        outs.append((name, eng, out))
    ref = outs[0]
    for name, eng, out in outs[1:]:
        if out != ref[2]:
            bad = [i for i in range(case.zn) if out[i] != ref[2][i]]
            problems.append("%s : %s et %s diffèrent sur %d mots (le 1er : A16 %06X : %04X contre %04X)" %
                            (case.name, ref[0], name, len(bad), case.zbase + bad[0], ref[2][bad[0]], out[bad[0]]))
        if eng.compteurs['cerr'] != ref[1].compteurs['cerr']:
            problems.append("%s : GFX_CERR %s = %d, %s = %d" % (case.name, ref[0], ref[1].compteurs['cerr'], name, eng.compteurs['cerr']))
        if (eng.compteurs['pix'] >> 8) != (ref[1].compteurs['pix'] >> 8):
            problems.append("%s : GFX_PIX %s = %d pixels, %s = %d pixels (divisés par 256 : %d contre %d)" %
                            (case.name, ref[0], ref[1].compteurs['pix'], name, eng.compteurs['pix'],
                             ref[1].compteurs['pix'] >> 8, eng.compteurs['pix'] >> 8))
        if [b for (b, _) in eng.swaps] != [b for (b, _) in ref[1].swaps]:
            problems.append("%s : bases de SWAP différentes (%s contre %s)" % (case.name, ref[1].swaps, eng.swaps))
    case.exp = ref[2]
    case.cerr = ref[1].compteurs['cerr']
    case.pix = (ref[1].compteurs['pix'] >> 8) & 0xFFFF
    sw = ref[1].swaps
    case.swap = 1 if sw else 0
    case.swapbase = sw[-1][0] if sw else 0


# ----------------------------------------------------------------------------------------------------------------------
#  Cas écrits à la main
# ----------------------------------------------------------------------------------------------------------------------
POOL = [0x0000, 0xFFFF, 0xF800, 0x07E0, 0x001F, 0x1234]


def init_random(rng, n, pool_share=0.4):
    out = []
    for _ in range(n):
        out.append(rng.choice(POOL) if rng.random() < pool_share else rng.getrandbits(16))
    return out


class Lay:
    """Une zone avec des surfaces rangées l'une après l'autre (bases paires) : S[0..], plus un plan Z."""

    def __init__(self, zbase, dims, zdims=None, gap=16):
        self.zbase = zbase
        self.S = []
        pos = gap
        for (w, h) in dims:
            self.S.append((zbase + pos, w, h))
            pos += w * h + gap
        zw, zh = zdims if zdims else (max(w for w, h in dims), max(h for w, h in dims))
        self.Z = (zbase + pos, zw, zh)
        pos += zw * zh + gap
        self.n = pos

    def target(self, k=0):
        b, w, h = self.S[k]
        return SET_TARGET(0, b, w, h)

    def source(self, k=1):
        b, w, h = self.S[k]
        return SET_TARGET(2, b, w, h)

    def ztarget(self, junk_w=7, junk_h=9):
        return SET_TARGET(1, self.Z[0], junk_w, junk_h)


def hand_cases(rng):
    cases = []

    def mk(name, zbase, dims, zdims=None, init_seed=None):
        lay = Lay(zbase, dims, zdims)
        c = Case(name, zbase, lay.n)
        c.ini = init_random(random.Random(hash_name(name)), lay.n)
        return c, lay

    # --- CLEAR ---
    c, L = mk("H01 CLEAR : couleur, Z, les deux, ni l'un ni l'autre", 0x004000, [(64, 40), (32, 24)])
    c.add(L.target(0)); c.add(L.ztarget())
    c.add(CLEAR(1, 0xA5A5, 0x1111), True)
    c.add(CLEAR(2, 0x2222, 0xBEEF), True)
    c.add(L.target(1))
    c.add(CLEAR(3, 0xC0DE, 0x0F0F), True)
    c.add(CLEAR(0, 0x7777, 0x7777), True)
    cases.append(c)

    # --- FILL_RECT : à l'intérieur, sur les bords, débordements, rien ---
    c, L = mk("H02 FILL_RECT : intérieur, coins, 1x1, plein, bords", 0x010100, [(64, 40)])
    c.add(L.target(0))
    for r in [(10, 5, 20, 10, 0xF800), (0, 0, 1, 1, 0x07E0), (63, 39, 1, 1, 0x001F), (0, 0, 64, 40, 0x1111),
              (5, 5, 1, 30, 0x2222), (20, 20, 40, 1, 0x3333), (62, 38, 2, 2, 0x4444)]:
        c.add(FILL(*r))
    cases.append(c)

    c, L = mk("H03 FILL_RECT : découpage (gauche, haut, droite, bas, 4 côtés)", 0x020300, [(64, 40)])
    c.add(L.target(0))
    for r in [(-5, 10, 15, 6, 0xAAAA), (10, -4, 6, 12, 0xBBBB), (55, 20, 20, 8, 0xCCCC), (30, 33, 8, 20, 0xDDDD),
              (-10, -10, 100, 100, 0xEEEE), (-3, -3, 7, 7, 0x1357), (60, 36, 10, 10, 0x2468)]:
        c.add(FILL(*r))
    cases.append(c)

    c, L = mk("H04 FILL_RECT : entièrement dehors, w ou h <= 0 (aucun effet)", 0x030500, [(64, 40)])
    c.add(L.target(0))
    for r in [(-20, 5, 10, 10, 0x1111), (64, 5, 10, 10, 0x2222), (5, -20, 10, 10, 0x3333), (5, 40, 10, 10, 0x4444),
              (-1, 5, 1, 10, 0x5555), (5, 5, 0, 10, 0x6666), (5, 5, 10, 0, 0x7777), (5, 5, -3, 10, 0x8888),
              (5, 5, 10, -3, 0x9999), (5, 5, -10, -10, 0xAAAA), (30, 20, 0, 0, 0xBBBB), (10, 10, -32768, 5, 0xCCCC),
              (10, 10, 5, -32768, 0xDDDD), (63, 39, -1, -1, 0xEEEE)]:
        c.add(FILL(*r))
    c.add(FILL(0, 0, 3, 3, 0xFEDC))          # preuve que la cible est toujours valide
    cases.append(c)

    c, L = mk("H05 FILL_RECT : coordonnées extrêmes (hypothèse G3)", 0x040700, [(64, 40)])
    c.add(L.target(0))
    for r in [(-100, -100, 32767, 32767, 0x1234), (-32768, 5, 32767, 3, 0xAAAA), (-32768, -32768, 32767, 32767, 0xBBBB),
              (32767, 5, 1, 3, 0xCCCC), (5, 32767, 3, 32767, 0xDDDD), (-1, -1, 3, 3, 0xEEEE), (-32768, -32768, 100, 100, 0x4321)]:
        c.add(FILL(*r))
    cases.append(c)

    # --- LINE ---
    c, L = mk("H06 LINE : 8 octants depuis le centre", 0x050900, [(64, 41)])
    c.add(L.target(0))
    cx, cy = 32, 20
    for k, (dx, dy) in enumerate([(30, 3), (30, 12), (12, 18), (3, 19), (-3, 19), (-12, 18), (-30, 12), (-30, 3),
                                  (-30, -3), (-30, -12), (-12, -18), (-3, -19), (3, -19), (12, -18), (30, -12), (30, -3)]):
        c.add(LINE(cx, cy, cx + dx, cy + dy, 0x1000 + 0x111 * k))
    cases.append(c)

    c, L = mk("H07 LINE : axes, diagonales, point, sens inverse, 1 pixel d'écart", 0x060B00, [(64, 40)])
    c.add(L.target(0))
    for r in [(0, 0, 63, 0, 0x1111), (0, 39, 63, 39, 0x2222), (0, 0, 0, 39, 0x3333), (63, 0, 63, 39, 0x4444),
              (0, 0, 39, 39, 0x5555), (63, 0, 24, 39, 0x6666), (10, 10, 10, 10, 0x7777), (50, 5, 8, 33, 0x8888),
              (8, 33, 50, 5, 0x9999), (20, 20, 21, 20, 0xAAAA), (20, 22, 21, 23, 0xBBBB), (22, 22, 22, 23, 0xCCCC),
              (5, 30, 60, 31, 0xDDDD), (60, 8, 5, 9, 0xEEEE)]:
        c.add(LINE(*r))
    cases.append(c)

    c, L = mk("H08 LINE : découpage (départ dehors, arrivée dehors, traversée, tout dehors)", 0x070D00, [(64, 40)])
    c.add(L.target(0))
    for r in [(-20, 10, 20, 30, 0x1111), (30, 10, 90, 35, 0x2222), (-30, -10, 100, 60, 0x3333), (-10, -5, -2, 70, 0x4444),
              (70, 5, 100, 30, 0x5555), (5, -30, 20, -2, 0x6666), (-5, 39, 70, 39, 0x7777), (0, 45, 63, 45, 0x8888),
              (-3000, -2000, 3000, 2500, 0x9999), (-40, 20, 100, 20, 0xAAAA), (32, -50, 32, 90, 0xBBBB)]:
        c.add(LINE(*r))
    cases.append(c)

    c, L = mk("H09 LINE : coordonnées extrêmes (une ligne de 65 535 pas) (hypothèse G3)", 0x080F00, [(64, 40)])
    c.add(L.target(0))
    for r in [(-32768, -32768, 32767, 32767, 0x1234), (-32768, 20, -32700, 20, 0x4321), (32767, 39, 32700, -10, 0x5A5A),
              (-32768, 5, -32760, 40, 0x7777)]:
        c.add(LINE(*r))
    cases.append(c)

    # --- BLIT, deux surfaces ---
    c, L = mk("H10 BLIT : deux surfaces, copie, décalages, découpage source et cible", 0x091100, [(64, 40), (48, 32)])
    c.add(L.target(0)); c.add(L.source(1))
    for r in [(0, 0, 48, 32, 5, 4), (4, 4, 20, 10, 40, 30), (-5, -5, 20, 20, 10, 10), (30, 20, 40, 40, 0, 0),
              (0, 0, 10, 10, -4, -4), (0, 0, 48, 32, 40, 20), (10, 10, 100, 100, 10, 5), (0, 0, 1, 1, 63, 39),
              (47, 31, 1, 1, 0, 0), (48, 5, 5, 5, 3, 3), (5, 32, 5, 5, 3, 3), (0, 0, 0, 5, 1, 1), (0, 0, 5, 0, 1, 1),
              (0, 0, -4, 5, 1, 1), (-100, -100, 300, 300, -60, -30)]:
        c.add(BLIT(0, *r))
    cases.append(c)

    c, L = mk("H11 BLIT transparent : KEY = pixel de la source, SET_KEY, p[0] = 0 copie aussi la couleur clé", 0x0A1300, [(64, 40), (48, 32)])
    c.ini[L.S[1][0] - L.zbase:L.S[1][0] - L.zbase + 48 * 32] = [rng.choice([0x0000, 0xF800, 0x07E0, 0x001F]) for _ in range(48 * 32)]
    c.add(L.target(0)); c.add(L.source(1))
    c.add(CLEAR(1, 0x5555, 0))
    c.add(BLIT(1, 0, 0, 20, 20, 0, 0), True)             # KEY = 0 au reset du bus : les pixels 0x0000 ne sont pas copiés
    c.add(SET_KEY(0xF800))
    c.add(BLIT(1, 10, 6, 30, 20, 20, 15))
    c.add(BLIT(0, 0, 0, 20, 12, 40, 28))                 # p[0] = 0 : tout est copié, clé comprise
    c.add(SET_KEY(0x07E0))
    c.add(BLIT(1, 0, 0, 48, 32, 8, 4))                   # la clé a changé
    c.add(SET_KEY(0x1234))
    c.add(BLIT(1, 0, 0, 48, 32, 8, 4))                   # clé absente de la source : tout est copié
    cases.append(c)

    # --- BLIT dans la même surface : 8 directions de recouvrement (comme si toute la source était lue avant d'écrire) ---
    for k, (dx, dy) in enumerate([(3, 0), (-3, 0), (0, 2), (0, -2), (2, 2), (-2, -2), (2, -2), (-2, 2), (1, 0), (0, 1)]):
        c, L = mk("H12.%d BLIT même surface (dx %d, dy %d) : recouvrement" % (k, dx, dy), 0x0B1500 + 0x1000 * k, [(40, 24)])
        c.add(L.target(0)); c.add(L.source(0))
        c.add(BLIT(0, 4, 3, 24, 14, 4 + dx, 3 + dy))
        c.add(BLIT(0, 0, 0, 40, 24, dx, dy))             # toute la surface
        c.add(SET_KEY(0x07E0))
        c.add(BLIT(1, 2, 2, 30, 18, 2 + 2 * dx, 2 + 2 * dy))
        cases.append(c)

    c, L = mk("H13 BLIT même surface : décalage de 1 pixel dans une ligne longue, recouvrement presque total", 0x0C2000, [(64, 8)])
    c.add(L.target(0)); c.add(L.source(0))
    c.add(BLIT(0, 0, 0, 63, 8, 1, 0))
    c.add(BLIT(0, 1, 0, 63, 8, 0, 0))
    c.add(BLIT(0, 0, 0, 64, 7, 0, 1))
    c.add(BLIT(0, 0, 1, 64, 7, 0, 0))
    cases.append(c)

    # --- commandes inconnues, 3D sautées, NOP, SET_STATE ---
    c, L = mk("H14 codes inconnus (en-tête seul sauté, GFX_CERR) puis commandes valides", 0x0D2300, [(64, 40)])
    c.add(L.target(0))
    c.add(UNKNOWN(0x0A, 0x55)); c.add(FILL(1, 1, 5, 5, 0x1111)); c.add(UNKNOWN(0x0F)); c.add(UNKNOWN(0x17, 0x01))
    c.add(UNKNOWN(0x20)); c.add(UNKNOWN(0x42, 0xFF)); c.add(UNKNOWN(0xFF, 0xFF)); c.add(FILL(10, 10, 5, 5, 0x2222))
    c.add(UNKNOWN(0x0B)); c.add(UNKNOWN(0x0C)); c.add(UNKNOWN(0x0D)); c.add(UNKNOWN(0x0E))
    c.add([0x0300, 0x0300, 0x0301, 0x0001, 0x0001, 0x7777])          # des mots qui n'ont de sens qu'en en-tête : 0x0300 puis 0x0300...
    # 0x21 et plus 0x1F : 0x1F est LINE_V depuis l'étape 10 (Irchystem, rapport 04 ; même règle qu'à l'étape 9 pour 0x15 et 0x16)
    c.add(UNKNOWN(0x80)); c.add(UNKNOWN(0x18)); c.add(UNKNOWN(0x21)); c.add(UNKNOWN(0x09 + 0x7F, 0))
    cases.append(c)

    c, L = mk("H15 commandes inconnues sautées (en-tête seul) entre des FILL_RECT ; plus aucun code 3D sauté depuis l'étape 7", 0x0E2500, [(64, 40)])
    r3 = random.Random(77)
    c.add(L.target(0))
    c.add(FILL(0, 0, 4, 4, 0x1111))
    for code in SAUTES_3D:
        c.add(SKIP3D(code, r3, 0x00), code == 0x12)
        c.add(FILL(5 * (code - 0x0F), 10, 4, 4, 0x2000 + code))
    if SAUTES_3D:
        c.add(SKIP3D(0x11, r3, 0xFF)); c.add(SKIP3D(0x14, r3, 0x07)); c.add(SKIP3D(0x13, r3, 0x80)); c.add(SKIP3D(0x12, r3, 0x01))
    c.add(UNKNOWN(0x19)); c.add(UNKNOWN(0x0A))
    c.add(FILL(0, 30, 10, 3, 0x3333))
    cases.append(c)

    c, L = mk("H16 NOP (paramètre non nul), SET_STATE, WAIT_VBL, SWAP p0 = 0 : aucun effet sur les pixels", 0x0F2700, [(64, 40)])
    c.add(L.target(0))
    c.add(NOP(0x00)); c.add(NOP(0xFF)); c.add(SET_STATE(0x0003)); c.add(SET_STATE(0xFFFF)); c.add(SET_STATE(0))
    c.add(FILL(3, 3, 10, 10, 0x4321))
    c.add(SWAP(0, 0x012468)); c.add(NOP(0x12))
    c.add(FILL(20, 20, 10, 10, 0x1234))
    c.add(SWAP(0, 0x0A3F11), True)                      # base impaire : le bit 0 est forcé à 0 (comme DISP_BASE_L, hypothèse G6)
    c.add(FILL(40, 5, 10, 10, 0x5678))
    cases.append(c)

    c, L = mk("H17 SET_TARGET : bits de poids fort de base_h ignorés, plan Z (W, H ignorés), source", 0x102900, [(64, 40), (32, 20)])
    b0, w0, h0 = L.S[0]; b1, w1, h1 = L.S[1]
    c.add([0x0100, 0xFFC0 | ((b0 >> 16) & 0x3F), b0 & 0xFFFF, w0, h0])
    c.add([0x0102, 0xFF80 | ((b1 >> 16) & 0x3F), b1 & 0xFFFF, w1, h1])
    c.add(SET_TARGET(1, L.Z[0], 0, 0))
    c.add(CLEAR(2, 0, 0x9999))
    c.add(SET_TARGET(1, L.Z[0], 3, 3))
    c.add(CLEAR(3, 0x5A5A, 0xA5A5))
    c.add(BLIT(0, 0, 0, 40, 30, 10, 5))
    cases.append(c)

    # --- emplacements : fin de la SDRAM, passages de pages et de banques ---
    c, L = mk("H18 zone à la toute fin de la SDRAM (jusqu'à 0x3FFFFF)", 0x400000 - 4000, [(40, 32), (20, 18)], zdims=(40, 32))
    L = Lay(0x400000 - 1, [(40, 32)], gap=0)
    zb = 0x400000 - (16 + 40 * 32 + 16 + 40 * 32 + 16 + 20 * 18)
    zb &= ~1
    L = Lay(zb, [(40, 32), (20, 18)], zdims=(40, 32))
    c = Case("H18 zone à la toute fin de la SDRAM (jusqu'à 0x3FFFFF)", zb, L.n)
    c.ini = init_random(random.Random(18), L.n)
    # la dernière surface se termine exactement à la fin de la SDRAM : on la cale
    end = zb + L.n
    if end > 0x400000:
        zb -= (end - 0x400000 + 1) & ~1
        L = Lay(zb, [(40, 32), (20, 18)], zdims=(40, 32))
        c = Case("H18 zone à la toute fin de la SDRAM (jusqu'à 0x3FFFFF)", zb, L.n)
        c.ini = init_random(random.Random(18), L.n)
    assert zb + L.n <= 0x400000
    c.add(L.target(0)); c.add(L.source(1)); c.add(L.ztarget())
    c.add(CLEAR(3, 0x1357, 0x2468))
    c.add(FILL(5, 5, 30, 20, 0xAAAA)); c.add(LINE(0, 0, 39, 31, 0xBBBB)); c.add(BLIT(0, 0, 0, 20, 18, 10, 8))
    c.add(L.target(1)); c.add(L.source(0)); c.add(BLIT(0, 0, 0, 40, 32, 0, 0))
    cases.append(c)

    c, L = mk("H19 lignes qui traversent des pages de 512 pixels et des banques (W = 640, 4 lignes)", 0x000100, [(640, 4)])
    c.add(L.target(0))
    c.add(FILL(0, 0, 640, 1, 0x1111)); c.add(FILL(100, 1, 500, 2, 0x2222)); c.add(LINE(0, 0, 639, 3, 0x3333))
    c.add(FILL(250, 0, 4, 4, 0x4444)); c.add(FILL(508, 0, 8, 4, 0x5555)); c.add(FILL(636, 0, 20, 4, 0x6666))
    cases.append(c)

    c, L = mk("H20 petites surfaces : W = 2 et H = 1, colonne de 2 pixels de large", 0x112B00, [(2, 1), (2, 40), (4, 3)], zdims=(4, 40))
    c.add(L.target(1)); c.add(L.source(1))
    c.add(FILL(0, 0, 2, 40, 0x1111)); c.add(LINE(0, 0, 1, 39, 0x2222)); c.add(FILL(-1, 5, 3, 3, 0x3333))
    c.add(L.target(0)); c.add(CLEAR(1, 0x4444, 0)); c.add(FILL(1, 0, 5, 5, 0x5555))
    c.add(L.target(2)); c.add(L.source(1)); c.add(BLIT(0, 0, 0, 2, 40, 1, 1)); c.add(LINE(0, 0, 3, 2, 0x7777))
    cases.append(c)

    c, L = mk("H22 BLIT même surface, ligne plus large que le tampon du moteur (1 100 pixels) : plusieurs segments", 0x132F00, [(1100, 3)])
    c.add(L.target(0)); c.add(L.source(0))
    c.add(BLIT(0, 0, 0, 1090, 3, 7, 0))                   # vers la droite : les segments se parcourent de droite à gauche
    c.add(BLIT(0, 9, 0, 1090, 3, 1, 0))                   # vers la gauche
    c.add(BLIT(0, 0, 0, 1099, 2, 1, 1))                   # diagonale : bas-droite
    c.add(BLIT(0, 3, 1, 1090, 2, 0, 0))                   # diagonale : haut-gauche
    cases.append(c)

    c, L = mk("H21 reprise : CLEAR plein d'une grande cible (160x90), FILL_RECT, BLIT, LINE à la suite", 0x122D00, [(160, 90), (100, 60)])
    c.add(L.target(0)); c.add(L.source(1))
    c.add(CLEAR(1, 0x0000, 0))
    c.add(FILL(10, 10, 140, 70, 0x07E0)); c.add(BLIT(0, 0, 0, 100, 60, 30, 15)); c.add(LINE(0, 0, 159, 89, 0xFFFF))
    c.add(FILL(0, 0, 160, 1, 0xF800)); c.add(FILL(159, 0, 1, 90, 0x001F))
    cases.append(c)
    return cases


def hash_name(s):
    h = 1469598103
    for ch in s:
        h = (h * 16777619 + ord(ch)) & 0xFFFFFFFF
    return h


# ----------------------------------------------------------------------------------------------------------------------
#  Listes aléatoires
# ----------------------------------------------------------------------------------------------------------------------
def rc(rng, mx):
    """une coordonnée : surtout dans la surface, parfois juste dehors, parfois très loin, parfois aux extrêmes"""
    r = rng.random()
    if r < 0.50:
        return rng.randrange(0, max(mx, 1))
    if r < 0.85:
        return rng.randrange(-6, mx + 7)
    if r < 0.93:
        return rng.randrange(-3000, 3000)
    return rng.choice([-32768, 32767, -32767, 32766, -1, mx, mx - 1])


def rsize(rng, mx):
    r = rng.random()
    if r < 0.80:
        return rng.randrange(-2, mx + 4)
    if r < 0.93:
        return rng.randrange(1, 40)
    return rng.choice([32767, -32768, 0, 1, 2])


def random_case(rng, k, ncmd, zbase):
    nsurf = rng.choice([2, 3, 4])
    dims = []
    for _ in range(nsurf):
        dims.append((2 * rng.randrange(1, 33), rng.randrange(1, 41)))
    lay = Lay(zbase, dims, gap=2 * rng.randrange(0, 20))
    c = Case("R%02d aléatoire (graine %d, %d surfaces, zone 0x%06X + %d)" % (k, k, nsurf, zbase, lay.n), zbase, lay.n)
    c.ini = init_random(rng, lay.n, rng.choice([0.2, 0.5, 0.8]))
    ti, si = 0, 1
    c.add(lay.target(ti)); c.add(lay.ztarget(rng.randrange(0, 90), rng.randrange(0, 90))); c.add(lay.source(si))
    budget = 40000                                   # pixels écrits au plus (temps de simulation)
    used_vbl = False
    for _ in range(ncmd):
        r = rng.random()
        drain = rng.random() < 0.03
        b, w, h = lay.S[ti]
        sb, sw, sh = lay.S[si]
        if budget <= 0:
            break
        if r < 0.25:
            ww, hh = rsize(rng, w), rsize(rng, h)
            col = rng.choice(POOL) if rng.random() < 0.3 else rng.getrandbits(16)
            c.add(FILL(rc(rng, w), rc(rng, h), ww, hh, col), drain)
            budget -= max(ww, 0) * max(hh, 0) if ww > 0 and hh > 0 and ww * hh < 100000 else 3000
        elif r < 0.42:
            # pas d'extrêmes ±32768 dans les LINE aléatoires : 65 535 pas = 3,5 ms de simulation (le cas H09 s'en charge)
            if rng.random() < 0.9:
                x0, y0, x1, y1 = [rng.randrange(0, max(m, 1)) if rng.random() < 0.55 else rng.randrange(-6, m + 7)
                                  for m in (w, h, w, h)]
                if rng.random() < 0.04:
                    x0, y0 = rng.randrange(-1500, 1500), rng.randrange(-1500, 1500)
            else:
                x0, y0, x1, y1 = rng.randrange(-100, w + 100), rng.randrange(-100, h + 100), rng.randrange(-100, w + 100), rng.randrange(-100, h + 100)
            col = rng.getrandbits(16)
            c.add(LINE(x0, y0, x1, y1, col), drain)
            budget -= min(max(abs(x1 - x0), abs(y1 - y0)) + 1, 70000) // 4
        elif r < 0.60:
            p = rng.choice([0, 1, 1])
            ww, hh = rsize(rng, min(w, sw)), rsize(rng, min(h, sh))
            c.add(BLIT(p, rc(rng, sw), rc(rng, sh), ww, hh, rc(rng, w), rc(rng, h)), drain)
            budget -= (ww * hh) if (0 < ww and 0 < hh and ww * hh < 100000) else 3000
        elif r < 0.66:
            p = rng.choice([1, 1, 1, 2, 3, 0])
            c.add(CLEAR(p, rng.choice(POOL) if rng.random() < 0.5 else rng.getrandbits(16), rng.getrandbits(16)), drain)
            budget -= (w * h) * (2 if p == 3 else 1)
        elif r < 0.74:
            if rng.random() < 0.5:
                ti = rng.randrange(len(lay.S))
                c.add(lay.target(ti), drain)
            else:
                si = rng.randrange(len(lay.S))
                c.add(lay.source(si), drain)
        elif r < 0.80:
            c.add(SET_KEY(rng.choice(POOL) if rng.random() < 0.8 else rng.getrandbits(16)), drain)
        elif r < 0.83:
            c.add(rng.choice([NOP(rng.getrandbits(8)), SET_STATE(rng.getrandbits(16))]), drain)
        elif r < 0.88:
            code = rng.choice([0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x17, 0x18, 0x20, 0x7F, 0x80, 0xFE, 0xFF])
            c.add(UNKNOWN(code, rng.getrandbits(8)), drain)
        elif r < 0.91:
            if SAUTES_3D:
                c.add(SKIP3D(rng.choice(SAUTES_3D), rng, rng.getrandbits(8)), drain)
            else:                                           # étape 7 : plus de 3D sauté ; un code inconnu à la place (même tirage)
                c.add(UNKNOWN(rng.choice([0x17, 0x18, 0x19, 0x1A, 0x20]), rng.getrandbits(8)), drain)
        elif r < 0.93:
            c.add(SWAP(0, 2 * rng.randrange(0, 0x1FFFFF)), drain)
        elif r < 0.935 and not used_vbl:
            used_vbl = True
            c.add(WAIT_VBL(), drain)
        else:
            c.add(lay.ztarget(rng.randrange(0, 90), rng.randrange(0, 90)), drain)
    return c


# ----------------------------------------------------------------------------------------------------------------------
#  Sorties
# ----------------------------------------------------------------------------------------------------------------------
def write_case(outdir, tag, c):
    with open(os.path.join(outdir, "g2d_%s.cmd.hex" % tag), "w") as f:
        for (w, d) in c.cmds:
            f.write("%05x\n" % ((0x10000 if d else 0) | w))
    with open(os.path.join(outdir, "g2d_%s.ini.hex" % tag), "w") as f:
        f.writelines("%04x\n" % v for v in c.ini)
    with open(os.path.join(outdir, "g2d_%s.exp.hex" % tag), "w") as f:
        f.writelines("%04x\n" % v for v in c.exp)


def meta_words(c):
    return [c.zbase, c.zn, len(c.cmds), c.cerr, c.pix, c.swap, c.swapbase, 0]


def model_case(k, zbase, n, avec_swap, extremes):
    """une liste tirée par gfx_model.liste_aleatoire (générateur du modèle, autre que le mien) sur 4 surfaces ; la zone a une marge
    de la taille de la plus grande surface (le plan Z prend la base de n'importe quelle surface)"""
    import gfx_model
    rng = random.Random(5000 + k)
    dims = [(2 * rng.randrange(2, 33), rng.randrange(2, 41)) for _ in range(4)]
    lay = Lay(zbase, dims, zdims=(2, 1), gap=2 * rng.randrange(0, 12))
    mx = max(w * h for w, h in dims)
    c = Case("L%02d liste de gfx_model.liste_aleatoire (graine %d, swap %s, extrêmes %.2f)" % (k, 5000 + k, avec_swap, extremes),
             zbase, lay.n + mx)
    c.ini = init_random(rng, c.zn, 0.4)
    words = gfx_model.liste_aleatoire(rng, n, list(lay.S), avec_swap=avec_swap, avec_vbl=False, extremes=extremes,
                                    avec_3d=bool(SAUTES_3D), codes_3d=SAUTES_3D or (0x11,))   # (inutilisé si SAUTES_3D est vide)
    c.add(words)
    return c


def case_720(rng):
    """tb_g2d720 : un gros travail du moteur (CLEAR plein, FILL_RECT, BLIT, LINE) dans une zone loin de l'image affichée
    (0x000A56...) et de la zone martelée par le CPU (0x100000-0x1FFFFF) : 640x360 et 480x300."""
    zbase = 0x280000
    lay = Lay(zbase, [(640, 360), (480, 300)], gap=2)
    c = Case("720 : travail du moteur pendant l'affichage 1280x720", zbase, lay.n)
    c.ini = init_random(rng, lay.n, 0.3)
    c.add(lay.target(0)); c.add(lay.source(1)); c.add(SET_KEY(0x07E0))
    for rep in range(2):
        c.add(CLEAR(1, 0x1111 * (rep + 1), 0))
        c.add(FILL(20 + 7 * rep, 10, 600 - 20 * rep, 340, 0xF800 >> rep))
        c.add(BLIT(1, 0, 0, 480, 300, 100 + 10 * rep, 30))
        c.add(BLIT(0, 40, 0, 400, 280, 0, 20 + rep))                       # même surface ? non : source = surface 1, cible = 0
        for j in range(8):
            c.add(LINE(rng.randrange(-20, 660), rng.randrange(-20, 380), rng.randrange(-20, 660), rng.randrange(-20, 380), rng.getrandbits(16)))
        for j in range(20):
            c.add(FILL(rng.randrange(0, 600), rng.randrange(0, 340), rng.randrange(1, 60), rng.randrange(1, 30), rng.getrandbits(16)))
    c.add(SET_TARGET(2, lay.S[0][0], 640, 360))                           # la source devient la cible : même surface
    c.add(BLIT(1, 0, 0, 600, 300, 3, 5))                                  # recouvrement dans la même surface, transparent
    c.add(BLIT(0, 10, 10, 600, 340, 0, 0))
    return c


def main():
    args = sys.argv[1:]
    outdir = os.path.join(ROOT, "build", "verif")
    mini_only, nrand, liste = False, 14, False
    i = 0
    while i < len(args):
        a = args[i]
        if a == "-o":
            outdir = args[i + 1]; i += 2; continue
        if a == "--mini":
            mini_only = True
        elif a == "--liste":
            liste = True
        elif a == "--n":
            nrand = int(args[i + 1]); i += 1
        i += 1
    rng = random.Random(20261220)
    cases = hand_cases(rng)
    slot = 0x2F000
    for k in range(nrand):
        zbase = (0x200000 + 0x10000 * k + 2 * rng.randrange(0, 0x400)) & ~1
        if k == nrand - 1:                                          # une liste aléatoire dans la dernière page de la SDRAM
            zbase = 0x3F0000 + 2 * rng.randrange(0, 0x100)
        cases.append(random_case(random.Random(1000 + k), k, rng.choice([60, 100, 150, 220]), zbase))
    if not mini_only:
        for k in range(4):
            cases.append(model_case(k, 0x300000 + 0x10000 * k, 120, k % 2 == 0, 0.0 if k < 2 else 0.02))
    if liste:
        for k, c in enumerate(cases):
            print("%2d %s" % (k, c.name))
        return 0
    os.makedirs(outdir, exist_ok=True)
    engines = get_engines(mini_only)
    mem_store = {name: [0] * MEMSIZE for name, _ in engines}
    problems = []
    for c in cases:
        finish(c, engines, mem_store, problems)
    # zones disjointes (le banc vérifie que tout le reste de la SDRAM est intact)
    zs = sorted((c.zbase, c.zbase + c.zn, c.name) for c in cases)
    for (a0, a1, n0), (b0, b1, n1) in zip(zs, zs[1:]):
        if b0 < a1:
            problems.append("zones qui se recouvrent : %s et %s" % (n0, n1))
    for c in cases:
        if c.zbase + c.zn > MEMSIZE:
            problems.append("%s : la zone dépasse la SDRAM" % c.name)
    meta = [len(cases)]
    for k, c in enumerate(cases):
        write_case(outdir, str(k), c)
        meta += meta_words(c)
    assert len(meta) <= 513, "trop de cas (tb_g2d.v : meta[0:512])"
    meta += [0] * (513 - len(meta))                   # complété pour que $readmemh ne se plaigne pas
    with open(os.path.join(outdir, "g2d_meta.hex"), "w") as f:
        f.writelines("%08x\n" % v for v in meta)
    with open(os.path.join(outdir, "g2d_cases.txt"), "w") as f:
        for k, c in enumerate(cases):
            f.write("%d\t%s\t%d mots de commande\tGFX_CERR %d\tGFX_PIX %d\n" % (k, c.name, len(c.cmds), c.cerr, c.pix))
    # le cas de tb_g2d720
    c720 = case_720(random.Random(720))
    finish(c720, engines, mem_store, problems)
    write_case(outdir, "720", c720)
    with open(os.path.join(outdir, "g2d_720.meta.hex"), "w") as f:
        f.writelines("%08x\n" % v for v in meta_words(c720))
    tot = sum(len(c.cmds) for c in cases)
    print("gen_2d : %d cas (%d mots de commande), modèle(s) : %s ; cas 720 : %d mots, GFX_PIX attendu %d, zone %d mots ; dossier %s" %
          (len(cases), tot, ", ".join(n for n, _ in engines), len(c720.cmds), c720.pix, c720.zn, outdir))
    if problems:
        for p in problems:
            print("ECART : " + p)
        print("ECHEC gen_2d : %d écart(s) entre les modèles" % len(problems))
        return 1
    print("OK gen_2d : %d cas, les %d modèle(s) donnent le même résultat" % (len(cases) + 1, len(engines)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
