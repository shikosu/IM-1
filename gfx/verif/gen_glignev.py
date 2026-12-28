#!/usr/bin/env python3
# =============================================================================
#  IM-1, carte graphique, H3 : génération des cas des bancs de LINE_V (0x1F), d'après le contrat rapports/04_lignes_3d.md §2 seul
# =============================================================================
#  Écrit les fichiers lus par tb_glignev.v (dossier build/verif/, ou celui donné par -o) : un jeu de fichiers par ENSEMBLE de cas
#    cas  tb_glignev       cas écrits à la main, un par règle du contrat (voir les noms : python3 gen_glignev.py --liste)
#    ale  tb_glignev_ale   listes aléatoires : LINE_V + VERTEX + TRI + 2D + SET_MATRIX/SET_VIEW + BLIT + SWAP + inconnus ;
#                          listes de gfx_model.liste_aleatoire(ligne_v=True)
#    rst  tb_glignev_rst   reset du bus pendant un LINE_V (1er mot seul, ou complet), FIFO pleine de LINE_V, sondes de GFX_STAT
#    mix  tb_glignev54     un choix des trois ensembles avec clk_core = 54 MHz
#    sta  tb_glignev_stat  GFX_STAT[12] lu pendant un LINE_V, le balayage, après des resets (+ un cas simple)
#  Fichiers : glv_ENS_meta.hex, glv_ENS_<k>.cmd.hex / .ini.hex / .exp.hex, glv_ENS_cases.txt (mêmes formats que gfx/verif/gen_geo.py).
#
#  L'attendu est calculé DEUX fois, sans que l'un lise le code de l'autre :
#   (1) outils/gfx_model.py : Moteur(mem, tri_2d, geo, tex, transp, ligne_v=True) exécute la liste telle quelle ;
#   (2) MiniLV (ci-dessous, écrit d'après le contrat seul) : la géométrie exacte de gen_geo.MiniGeo (fractions) puis, pour chaque ligne de
#       LINE_V, « le pixel qui contient le sommet : xs >> 4, ys >> 4 », puis un LINE ordinaire (couleur de i0 ou de i1) ; la liste ainsi
#       traduite est exécutée par Moteur(…, ligne_v=False, geo=False) qui ne connaît ni LINE_V ni la géométrie.
#  Mémoire, GFX_CERR, GFX_PIX, GFX_REJ doivent être identiques. De plus des ASSERTIONS écrites à la main d'après le contrat (pixels exacts des
#  lignes horizontales / verticales, couleurs, « ne trace rien », GFX_REJ ligne par ligne, GFX_PIX exact, GFX_CERR exact).
#
#  Options : -o dossier ; --liste ; --n N (listes aléatoires, défaut 12) ; --controle : écrit des fichiers où chaque LINE_V est REMPLACÉ par les
#            LINE de MiniLV (même image attendue, GFX_REJ sans les lignes de LINE_V) : le banc doit alors passer sur une carte SANS LINE_V
#            (avec -DGLV_SANS_LV12 pour ne pas exiger GFX_STAT[12]) ; --mutant NOM : exécute le modèle fautif NOM (voir MUTANTS) et dit s'il est
#            détecté ; --mutants : tous.
#  Sans numpy : mémoire de 1 Mmot (les zones restent sous 0x100000).
# =============================================================================
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, "gfx", "verif"))
sys.path.insert(0, os.path.join(ROOT, "outils"))
import gen_geo as G          # constructeurs de commandes, Case/Zone/new_case, MiniGeo (géométrie exacte, fractions)
import gfx_model as GM

MEM = 1 << 20
RED, GRN, BLU, YEL, MAG, CYA, WHT, GRY = 0xF800, 0x07E0, 0x001F, 0xFFE0, 0xF81F, 0x07FF, 0xFFFF, 0x8410
BG = 0x1234
LEN2 = dict(G.LEN)
LEN2[0x1F] = 2


def LINE_V(i0, i1, i2):
    return [0x1F00 | (i0 & 0xFF), ((i1 & 0xFF) << 8) | (i2 & 0xFF)]


assert LINE_V(1, 2, 3) == GM.line_v_mots(1, 2, 3) and GM.C_LINE_V == 0x1F, "gfx_model.py : LINE_V n'est pas en 0x1F"


def BLIT(p, sx, sy, w, h, dx, dy):
    return [0x0500 | p] + [G.u16(v) for v in (sx, sy, w, h, dx, dy)]


def SET_KEY(c):
    return [0x0600, G.u16(c)]


def SWAP(p, base):
    return [0x0700 | p, (base >> 16) & 0x3F, base & 0xFFFF]


def SET_TARGET2(p, base, w, h):
    return G.SET_TARGET(p, base, w, h)


# ----------------------------------------------------------------------------------------------------------------------
#  Calcul n° 2 : MiniLV
# ----------------------------------------------------------------------------------------------------------------------
class MiniLV(G.MiniGeo):
    def __init__(self):
        super().__init__()
        self.rej_lv = 0

    def une_commande(self, words, remplacer=True):
        """words = UNE commande complète. Rend les mots traduits (remplacer) ou les mots d'origine (sinon, l'état seul est mis à jour)."""
        h = words[0]
        code, p = h >> 8, h & 0xFF
        if code == 0x1F:
            i1, i2 = words[1] >> 8, words[1] & 0xFF
            segs = [(p, i1)] if i2 == i1 else [(p, i1), (i1, i2)]
            out = []
            for (u, v) in segs:
                eu, ev = self.cache.get(u), self.cache.get(v)
                if eu is None or ev is None or eu[0] != 'ok' or ev[0] != 'ok':
                    self.rej_lv += 1
                    self.rej += 1
                    continue
                out += G.LINE(eu[1] >> 4, eu[2] >> 4, ev[1] >> 4, ev[2] >> 4, eu[4])     # le pixel qui contient le sommet ; couleur de i0 / de i1
            return out
        r = G.MiniGeo.traduire(self, words)
        return r if remplacer else list(words)

    def traduire(self, words):
        """toute la liste : LINE_V -> LINE ; géométrie -> TRI_2D (sortie de MiniGeo) ; le reste inchangé"""
        out, i = [], 0
        while i < len(words):
            code = words[i] >> 8
            n = LEN2.get(code)
            if n is None:
                out.append(words[i])
                i += 1
                continue
            assert i + n <= len(words), "liste incomplète"
            out += self.une_commande(words[i:i + n])
            i += n
        return out


# ----------------------------------------------------------------------------------------------------------------------
#  Les cas
# ----------------------------------------------------------------------------------------------------------------------
def attrs(c):
    c.valid = {}                 # n -> vrai si le sommet n est valide (tenu à la main par vtx)
    c.hrej = 0                   # GFX_REJ attendu, compté à la main, ligne par ligne
    c.hcerr = None               # GFX_CERR attendu à la main (None = pas d'assertion)
    c.px = []                    # (x, y, couleur) attendus dans la cible
    c.absent = []                # couleurs qui ne doivent pas figurer dans la cible
    c.hpix = None                # mots de pixels écrits (exact), à la main
    c.min_pix = 0
    c.W = c.S.W
    c.H = c.S.H
    c.nlv = 0
    return c


def new_c(name, zbase, W=64, H=48, sets=("cas",), **kw):
    return attrs(G.new_case(name, zbase, W, H, sets=sets, **kw))


def view(c, cx=8, cy=8, f=256, K=200, near=10, tx=0, ty=0, tz=256):
    c.add(G.SET_VIEW(cx, cy, f, K, near))
    c.add(G.SET_MATRIX(G.IDENT, (tx, ty, tz)))


def vtx(c, n, px, py, col, ok=True, z=0):
    """VERTEX n au pixel (px, py) : avec SET_VIEW(cx, cy, 256, ...) et SET_MATRIX(identité, tz = 256), xs = cx + 16 x, ys = cy - 16 y, ze = z + 256"""
    c.add(G.VERTEX(n, px, -py, z, col))
    c.valid[n] = ok


def lv(c, i0, i1, i2):
    c.add(LINE_V(i0, i1, i2))
    c.nlv += 1
    segs = [(i0, i1)] if i2 == i1 else [(i0, i1), (i1, i2)]
    for (a, b) in segs:
        if not (c.valid.get(a, False) and c.valid.get(b, False)):
            c.hrej += 1


def hand_cases(zb0):
    cases = []
    zb = [zb0]

    def mk(name, **kw):
        c = new_c(name, zb[0], **kw)
        zb[0] += (c.zn + 0xFFF) & ~0xFFF
        cases.append(c)
        return c

    # L01 : carré de 4 sommets, 4 couleurs : LINE_V(0,1,2) = deux côtés, LINE_V(2,3,0) = deux côtés ; l'ordre de dessin se lit aux coins
    c = mk("L01 carre : 2 LINE_V de 2 cotes, couleur de i0 puis de i1, l'ordre de dessin se lit aux coins")
    view(c)
    vtx(c, 0, 10, 10, RED); vtx(c, 1, 50, 10, GRN); vtx(c, 2, 50, 40, BLU); vtx(c, 3, 10, 40, YEL)
    lv(c, 0, 1, 2)
    lv(c, 2, 3, 0)
    c.px = [(10, 10, YEL), (11, 10, RED), (30, 10, RED), (49, 10, RED), (50, 10, GRN), (50, 11, GRN), (50, 25, GRN), (50, 39, GRN),
            (50, 40, BLU), (49, 40, BLU), (30, 40, BLU), (11, 40, BLU), (10, 40, YEL), (10, 39, YEL), (10, 25, YEL), (10, 11, YEL),
            (30, 25, BG), (9, 10, BG), (51, 10, BG), (30, 9, BG), (30, 41, BG)]
    c.hrej = 0
    c.must_draw = True

    # L02 : i2 = i1 : une seule ligne
    c = mk("L02 i2 = i1 : une seule ligne (couleur de i0), pas de 2e ligne, la couleur de i2 ne paraît jamais")
    view(c)
    vtx(c, 0, 8, 8, RED); vtx(c, 1, 40, 8, GRN); vtx(c, 2, 40, 30, BLU)
    lv(c, 0, 1, 1)
    lv(c, 1, 2, 2)
    c.px = [(8, 8, RED), (20, 8, RED), (39, 8, RED), (40, 8, GRN), (40, 9, GRN), (40, 20, GRN), (40, 29, GRN), (40, 30, GRN), (20, 30, BG), (8, 20, BG)]
    c.absent = [BLU]
    c.must_draw = True

    # L03 : i0 = i1, i0 = i2, i0 = i1 = i2 : points et allers-retours
    c = mk("L03 i0 = i1 (un point puis i1 -> i2), i0 = i1 = i2 (un pixel), i0 = i2 (aller-retour : la 2e couleur recouvre)")
    view(c)
    vtx(c, 0, 8, 8, RED); vtx(c, 1, 40, 8, GRN); vtx(c, 2, 40, 30, BLU); vtx(c, 3, 8, 30, YEL)
    lv(c, 0, 0, 1)             # point (8,8) puis ligne 0 -> 1, de la couleur de i1 = sommet 0 : rouge
    lv(c, 2, 2, 2)             # un pixel bleu en (40,30)
    lv(c, 3, 3, 0)             # point (8,30), puis ligne 3 -> 0 jaune (colonne x = 8)
    lv(c, 0, 1, 0)             # aller rouge puis retour vert : la ligne 8 devient entièrement verte
    c.px = [(8, 8, GRN), (20, 8, GRN), (40, 8, GRN), (40, 30, BLU), (8, 30, YEL), (8, 20, YEL), (8, 9, YEL), (40, 29, BG), (39, 30, BG), (20, 20, BG)]
    c.must_draw = True

    # L04a : de l'intérieur vers l'extérieur, par chacun des quatre bords, puis d'un côté à l'autre
    c = mk("L04a lignes coupees par les quatre bords de la cible (de l'interieur vers l'exterieur, de l'exterieur vers l'interieur, de part en part)")
    view(c)
    vtx(c, 0, 32, 24, RED)
    vtx(c, 1, -30, 24, GRN); vtx(c, 2, 100, 24, BLU); vtx(c, 3, 32, -30, YEL); vtx(c, 4, 32, 90, CYA)
    vtx(c, 5, -20, -20, MAG); vtx(c, 6, 80, 60, WHT); vtx(c, 7, 80, -20, GRY); vtx(c, 8, -20, 60, 0xAAAA)
    lv(c, 0, 1, 1); lv(c, 0, 2, 2); lv(c, 0, 3, 3); lv(c, 0, 4, 4)
    lv(c, 1, 2, 2); lv(c, 3, 4, 4)
    lv(c, 5, 6, 6); lv(c, 7, 8, 8); lv(c, 5, 0, 6); lv(c, 4, 0, 3)
    # la ligne 24 est entièrement verte (lv(1,2,2) dessinée après les lignes rouges), la colonne 32 : cyan de y = 90 à 24 puis rouge de 24 à -30
    c.px = [(0, 24, GRN), (31, 24, GRN), (63, 24, GRN), (32, 24, RED), (32, 0, RED), (32, 23, RED), (32, 25, CYA), (32, 47, CYA)]
    c.must_draw = True

    # L04b : le cadre exact de la cible (4 côtés), puis des lignes d'un pixel hors de la cible (rien ne doit apparaître)
    c = mk("L04b cadre exact de la cible (lignes sur les bords), puis des lignes a 1 pixel hors de la cible : rien de visible")
    view(c)
    vtx(c, 10, -1, 0, MAG); vtx(c, 11, -1, 47, MAG); vtx(c, 12, 64, 0, MAG); vtx(c, 13, 64, 47, MAG)
    vtx(c, 14, 0, -1, MAG); vtx(c, 15, 63, -1, MAG); vtx(c, 16, 0, 48, MAG); vtx(c, 17, 63, 48, MAG)
    lv(c, 10, 11, 11); lv(c, 12, 13, 13); lv(c, 14, 15, 15); lv(c, 16, 17, 17)
    lv(c, 10, 14, 15); lv(c, 13, 17, 16)                                     # des côtés obliques autour de la cible : le coin (-1,0) -> (0,-1)
    vtx(c, 0, 0, 0, RED); vtx(c, 1, 63, 0, GRN); vtx(c, 2, 63, 47, BLU); vtx(c, 3, 0, 47, YEL)
    lv(c, 0, 1, 2)
    lv(c, 2, 3, 0)
    c.px = [(0, 0, YEL), (63, 0, GRN), (63, 47, BLU), (0, 47, YEL), (30, 0, RED), (63, 20, GRN), (30, 47, BLU), (0, 20, YEL), (1, 1, BG), (62, 46, BG)]
    c.absent = [MAG]
    c.must_draw = True

    # L04c : lignes longues, très inclinées, presque horizontales ou verticales, qui traversent la cible, et coins
    c = mk("L04c lignes inclinees, presque horizontales / verticales, diagonales aux coins : decoupage = LINE")
    view(c)
    pts = [(-40, 5), (110, 40), (-40, 40), (110, 5), (5, -40), (40, 90), (60, -40), (3, 90), (-5, 10), (10, -5), (58, 52), (70, 40), (-1, 47), (64, 46)]
    cols = [RED, GRN, BLU, YEL, CYA, MAG, WHT, GRY, 0x4208, 0xAAAA, 0xC618, 0x07FF, 0xF800, 0x001F]
    for n, ((x, y), col) in enumerate(zip(pts, cols)):
        vtx(c, n, x, y, col)
    lv(c, 0, 1, 2); lv(c, 3, 4, 5); lv(c, 6, 7, 8); lv(c, 9, 10, 11); lv(c, 12, 13, 12); lv(c, 8, 9, 8); lv(c, 4, 7, 7)
    c.must_draw = True

    # L05 : sommets aux bornes du format (xs, ys de -32768 à 32767 : pixels -2048 à 2047), lignes immenses
    c = mk("L05 sommets aux bornes du format S12.4 (pixels -2048 et 2047), lignes immenses qui traversent la cible ; 2048 hors format")
    view(c, 15, 15)
    vtx(c, 0, 2047, 2047, RED); vtx(c, 1, 2047, -2048, GRN); vtx(c, 20, 2048, 0, MAG, ok=False); vtx(c, 21, 0, 2048, MAG, ok=False)
    view(c, 0, 0)
    vtx(c, 2, -2048, -2048, BLU); vtx(c, 3, -2048, 2047, YEL); vtx(c, 22, -2049, 0, MAG, ok=False); vtx(c, 23, 0, -2049, MAG, ok=False)
    # la valeur SET_VIEW compte au moment du VERTEX : les 4 premiers sommets sont décalés de +15/16 de pixel, les 4 suivants non
    lv(c, 2, 0, 0)               # diagonale -2048,-2048 -> 2047,2047 : passe par la cible (pixels (k, k))
    lv(c, 3, 1, 1)               # anti-diagonale
    lv(c, 2, 3, 0); lv(c, 1, 0, 3)
    lv(c, 0, 20, 21); lv(c, 22, 2, 23)
    lv(c, 0, 2, 20)
    c.must_draw = True

    # L05b : arrondi : cx, cy = -1, 0, 7, 8, 15 : le pixel est xs >> 4 (décalage arithmétique : -1 >> 4 = -1, pas 0)
    c = mk("L05b pixel du sommet = xs >> 4 (arithmetique) : decalages cx, cy de -1, 0, 7, 8, 15, 16, -16, -17")
    for k, off in enumerate([-1, 0, 7, 8, 15, 16, -16, -17, 31, 32]):
        view(c, off, off)
        vtx(c, 2 * k, 0, 0, [RED, GRN, BLU, YEL, CYA, MAG, WHT, GRY, 0xAAAA, 0x4208][k])
        vtx(c, 2 * k + 1, 20, 12, [RED, GRN, BLU, YEL, CYA, MAG, WHT, GRY, 0xAAAA, 0x4208][k])
        lv(c, 2 * k, 2 * k + 1, 2 * k + 1)
    c.must_draw = True

    # L06 : cibles minuscules
    c = mk("L06 cible de 1 x 1 pixel : lignes qui passent par le pixel, qui le manquent, point sur le pixel", W=1, H=1)
    view(c, 8, 8)
    vtx(c, 0, -5, -5, RED); vtx(c, 1, 5, 5, GRN); vtx(c, 2, 5, -5, BLU); vtx(c, 3, -5, 5, YEL); vtx(c, 4, 0, 0, CYA); vtx(c, 5, 3, 0, MAG)
    lv(c, 0, 1, 1)                                       # (-5,-5) -> (5,5) passe par (0,0), de la couleur de i0 : rouge
    lv(c, 5, 3, 3)                                       # (3,0) -> (-5,5) : le modèle dit s'il passe par (0,0)
    lv(c, 4, 4, 4)
    c.px = [(0, 0, CYA)]
    c.must_draw = True
    c = mk("L06b cible de 3 x 2 pixels : lignes de tous les cotes", W=3, H=2)
    view(c, 8, 8)
    vtx(c, 0, -3, -3, RED); vtx(c, 1, 5, 4, GRN); vtx(c, 2, 5, -3, BLU); vtx(c, 3, -3, 4, YEL); vtx(c, 4, 1, 1, CYA); vtx(c, 5, 2, 0, MAG)
    lv(c, 0, 1, 2); lv(c, 3, 4, 5); lv(c, 5, 3, 2); lv(c, 4, 4, 4)
    c.must_draw = True

    # L07 : rejets ligne par ligne
    c = mk("L07 rejets ligne par ligne : jamais ecrit, derriere (ze = NEAR, ze < NEAR), hors format ; l'autre ligne est tracee ; GFX_REJ exact")
    view(c, 8, 8, near=10)
    vtx(c, 0, 10, 10, RED); vtx(c, 1, 50, 10, GRN); vtx(c, 2, 30, 40, BLU)
    vtx(c, 10, 20, 20, MAG, ok=False, z=-300)            # ze = -44 : derrière
    vtx(c, 11, 5, 5, MAG, ok=False, z=-246)              # ze = 10 = NEAR : derrière
    vtx(c, 12, 2048, 0, MAG, ok=False)                   # hors format (xs = 32776)
    vtx(c, 13, 5, 2048, MAG, ok=False)                   # hors format (ys)
    vtx(c, 15, 0, 0, CYA, ok=True, z=-245)               # ze = 11 = NEAR + 1 : devant, au pixel (0,0)
    # 200 : jamais écrit
    lv(c, 0, 1, 1)                                       # 0 rejet
    lv(c, 0, 10, 10); lv(c, 10, 0, 0); lv(c, 10, 10, 10)    # 3 rejets
    lv(c, 10, 11, 12)                                    # 2 rejets (i0 et i1 mauvais)
    lv(c, 0, 1, 10)                                      # 1ère ligne tracée, 2e rejetée (1)
    lv(c, 10, 0, 1)                                      # 1ère rejetée (1), 2e tracée
    lv(c, 0, 10, 1)                                      # i1 mauvais : les deux rejetées (2)
    lv(c, 0, 200, 200); lv(c, 200, 0, 1); lv(c, 200, 200, 200)
    lv(c, 0, 12, 2); lv(c, 13, 0, 13); lv(c, 1, 2, 12)
    lv(c, 0, 15, 15); lv(c, 15, 2, 1)                    # ze = NEAR + 1 : tracées
    lv(c, 2, 11, 2)                                      # 2 rejets
    c.must_draw = True

    c = mk("L07b que des rejets : rien n'est trace, GFX_REJ = nombre de lignes, GFX_PIX = 0, GFX_CERR = 0", clear=0)
    view(c, 8, 8, near=10)
    vtx(c, 0, 10, 10, RED); vtx(c, 10, 20, 20, MAG, ok=False, z=-300); vtx(c, 12, 2048, 0, MAG, ok=False)
    for (a, b, d) in [(0, 10, 0), (10, 12, 10), (12, 0, 12), (200, 201, 202), (0, 255, 0), (10, 10, 10), (0, 12, 12), (255, 255, 255)]:
        lv(c, a, b, d)
    c.must_draw = False
    c.hpix = 0
    c.hcerr = 0

    c = mk("L07c un sommet reecrit (valide, puis derriere, puis valide ailleurs) : la ligne suit l'entree du cache")
    view(c, 8, 8, near=10)
    vtx(c, 0, 10, 10, RED); vtx(c, 14, 10, 40, GRN)
    lv(c, 0, 14, 14)                                     # colonne x = 10
    vtx(c, 14, 10, 40, GRN, ok=False, z=-400)            # derrière
    lv(c, 0, 14, 14); lv(c, 14, 0, 0)                    # 2 rejets
    vtx(c, 14, 50, 10, GRN)                              # valide ailleurs
    lv(c, 0, 14, 14)                                     # ligne horizontale y = 10
    c.px = [(10, 25, RED), (10, 39, RED), (30, 10, RED), (49, 10, RED), (50, 10, RED), (51, 10, BG), (30, 25, BG)]
    c.must_draw = True

    c = mk("L07d les entrees du cache gardent les positions : SET_VIEW / SET_MATRIX apres les VERTEX ne les bougent pas")
    view(c, 8, 8)
    vtx(c, 0, 10, 10, RED); vtx(c, 1, 50, 10, GRN); vtx(c, 2, 10, 30, BLU)
    view(c, 8 + 16 * 5, 8 + 16 * 7, f=300, K=100, near=50, tx=400, ty=-300, tz=1000)       # tout change
    c.add(G.SET_MATRIX(G.rot(30, 40, 50, 1.0), (7, 8, 9)))
    lv(c, 0, 1, 1)
    c.px = [(10, 10, RED), (30, 10, RED), (49, 10, RED), (50, 10, RED), (30, 11, BG), (10, 20, BG)]
    c.must_draw = True

    # L08 : indices 0 et 255 et autres
    c = mk("L08 indices 0, 1, 127, 128, 254, 255 : tous les triplets (i0, i1, i2) d'un sous-ensemble")
    view(c, 8, 8)
    idx = [0, 1, 127, 128, 254, 255]
    ring = [(8, 8), (55, 8), (55, 38), (8, 38), (32, 4), (32, 42)]
    for k, n in enumerate(idx):
        vtx(c, n, ring[k][0], ring[k][1], [RED, GRN, BLU, YEL, CYA, MAG][k])
    rng = random.Random(808)
    trip = [(a, b, d) for a in idx for b in idx for d in idx]
    rng.shuffle(trip)
    for (a, b, d) in trip[:90]:
        lv(c, a, b, d)
    for (a, b, d) in [(255, 0, 255), (0, 255, 0), (255, 255, 0), (0, 0, 255), (255, 0, 0), (0, 255, 255), (128, 127, 128), (127, 128, 127), (1, 254, 1), (254, 1, 254)]:
        lv(c, a, b, d)
    c.hrej = 0
    c.must_draw = True

    # L09 : le 2e mot {i1, i2} n'est jamais lu comme une commande ; 0x1F n'est plus un code inconnu (0x17 : reserve a CALL par la refonte, jamais utilise comme code inconnu)
    c = mk("L09 2e mot {i1,i2} jamais lu comme une commande (i1 = codes 0x00-0x14, 0x17, 0x18, 0x1E, 0x1F...) ; GFX_CERR ne bouge pas (seuls 4 vrais codes inconnus)")
    view(c, 8, 8)
    codes = [0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0F, 0x10, 0x11, 0x12, 0x13, 0x14, 0x17, 0x18, 0x1E, 0x1F, 0x20, 0x7F, 0xFF]
    base = 20
    for k, cd in enumerate(codes):
        vtx(c, cd, 6 + 2 * k, 6 + (k % 7) * 5, [RED, GRN, BLU, YEL, CYA, MAG, WHT][k % 7])
    vtx(c, 30, 30, 20, RED)
    for cd in codes:
        lv(c, 30, cd, 30)              # {i1 = code, i2 = 30}
        lv(c, cd, 30, cd)              # i0 = code (dans l'en-tête), {30, code}
        lv(c, 30, cd, cd)              # {code, code}
    c.add(G.UNKNOWN(0x0D, 5)); c.add(G.UNKNOWN(0x0E, 0)); c.add(G.UNKNOWN(0xFF, 7)); c.add(G.UNKNOWN(0x20, 0x1F))
    lv(c, 30, 0x1F, 0x1F)
    c.hcerr = 4
    c.hrej = 0
    c.must_draw = True

    # L10 : GFX_PIX (mots de pixels écrits / 256) : lignes horizontales qui débordent des deux côtés
    c = mk("L10 GFX_PIX : 20 lignes horizontales de 128 pixels visibles (debordent des deux cotes) + 3 lignes rejetees = 2 560 mots, GFX_PIX = 10",
           W=128, H=96, clear=0)
    view(c, 8, 8)
    for y in range(20):
        vtx(c, 2 * y, -300, y, RED if y % 2 == 0 else GRN)
        vtx(c, 2 * y + 1, 400, y, BLU)
    vtx(c, 100, 5, 5, MAG, ok=False, z=-500)
    for y in range(20):
        lv(c, 2 * y, 2 * y + 1, 2 * y + 1)
    lv(c, 100, 0, 100); lv(c, 1, 100, 100)
    c.hpix = 2560
    c.hcerr = 0
    c.px = [(0, 0, RED), (127, 0, RED), (64, 1, GRN), (0, 19, GRN), (127, 19, GRN), (50, 20, None)]       # None : « inchangé », vérifié par l'égalité aux deux calculs
    c.px = [p for p in c.px if p[2] is not None]
    c.must_draw = True

    c = mk("L10b GFX_PIX : lignes en diagonale en grande cible : seuls les pixels dans la cible comptent (plus de 256 mots)", W=128, H=96, clear=0)
    view(c, 8, 8)
    pts = [(-50, -30), (180, 130), (-20, 120), (160, -40), (64, -200), (64, 300), (-300, 48), (400, 48)]
    for n, (x, y) in enumerate(pts):
        vtx(c, n, x, y, [RED, GRN, BLU, YEL, CYA, MAG, WHT, GRY][n])
    lv(c, 0, 1, 2); lv(c, 3, 2, 3); lv(c, 4, 5, 5); lv(c, 6, 7, 7)
    c.min_pix = 256
    c.must_draw = True

    # L11 : SET_STATE (toutes valeurs) ignoré, pas de test Z, pas de tramage, pas de transparence
    c = mk("L11 SET_STATE ignore : 12 etats (Z, ecriture Z, Gouraud, faces arriere, tramage, transparence) entre des LINE_V ; pas de test Z ; le plan Z intact",
           state=0x0007, zclear=0x1234)
    states = [0x0000, 0x0001, 0x0002, 0x0004, 0x0008, 0x000F, 0x0010, 0x0020, 0x0030, 0x003F, 0x0007, 0x0003]
    view(c, 8, 8)
    for k, st in enumerate(states):
        vtx(c, 2 * k, 8, 4 * k + 2, RED if k % 2 == 0 else GRN)
        vtx(c, 2 * k + 1, 56, 4 * k + 2, BLU)
    c.add(G.VERTEX(100, 20, -2, 0, YEL)); c.valid[100] = True
    for k, st in enumerate(states):
        c.add(G.SET_STATE(st))
        lv(c, 2 * k, 2 * k + 1, 2 * k + 1)
        c.px.append((30, 4 * k + 2, RED if k % 2 == 0 else GRN))
        c.px.append((30, 4 * k + 3, BG))
    c.must_draw = True

    # L12 : mélange avec les autres commandes
    c = mk("L12 melange : LINE_V entre FILL, LINE, TRI_2D, TRI, BLIT, SET_KEY, SET_TARGET, CLEAR, SWAP, WAIT_VBL, NOP, inconnus, SET_MATRIX / SET_VIEW",
           W=64, H=48, free=True, state=0x0007)
    z = c.S
    view(c, 8, 8)
    vtx(c, 0, 10, 10, RED); vtx(c, 1, 50, 10, GRN); vtx(c, 2, 50, 40, BLU); vtx(c, 3, 10, 40, YEL)
    c.add(G.FILL(5, 5, 20, 10, WHT))
    lv(c, 0, 1, 2)
    c.add(G.LINE(0, 0, 63, 47, MAG))
    lv(c, 3, 2, 1)
    c.add(G.TRI_2D((20 * 16, 5 * 16, 1000, CYA), (60 * 16, 20 * 16, 1000, CYA), (30 * 16, 45 * 16, 1000, CYA)))
    lv(c, 0, 2, 3)
    c.add(G.TRI(0, 1, 2))
    lv(c, 1, 3, 1)
    c.add(SET_TARGET2(2, z.F, z.Fw, z.Fh))
    c.add(G.SET_TARGET(0, z.F, z.Fw, z.Fh))
    c.add(G.CLEAR(1, 0x0F0F, 0))
    lv(c, 0, 1, 0)
    c.add(G.SET_TARGET(0, z.S, z.W, z.H))
    c.add(BLIT(0, 0, 0, 32, 24, 20, 12))
    lv(c, 2, 0, 3)
    c.add(SET_KEY(0x0F0F))
    c.add(BLIT(1, 0, 0, 32, 24, 4, 4))
    c.add([0x0000]); c.add([0x0077])
    c.add(SWAP(0, z.S))
    lv(c, 3, 1, 2)
    c.add(G.UNKNOWN(0x0D, 3)); c.add(G.UNKNOWN(0x0E, 0))
    c.add([0x0800])
    lv(c, 1, 0, 1)
    c.add(SWAP(1, z.S))
    c.add(G.SET_STATE(0x000F))
    c.add(G.TRI(3, 2, 1))
    c.add(G.FILL(40, 30, 10, 10, YEL))
    lv(c, 2, 1, 0)
    c.add(G.SET_MATRIX(G.rot(10, 20, 30, 1.0), (3, 4, 300))).add(G.SET_VIEW(8 * 16, 8 * 16, 256, 100, 10))
    c.add(G.VERTEX(0, 20, 10, 0, RED))
    lv(c, 0, 1, 2)
    c.hcerr = 2
    c.must_draw = True

    # L13 : TRI_2D / TRI puis LINE_V par-dessus avec Z : LINE_V ne teste pas Z
    c = mk("L13 LINE_V par-dessus un triangle (Z actif, Gouraud) : pas de test Z, ecrase la couleur, le plan Z est intact", state=0x0007, zclear=0)
    view(c, 8, 8)
    for n, (x, y) in enumerate([(1, -2), (36, -6), (18, -27)]):               # triangle plus proche (ze = 156) que les lignes (ze = 256)
        c.add(G.VERTEX(n, x, y, -100, WHT)); c.valid[n] = True
    c.add(G.TRI(0, 1, 2))
    vtx(c, 3, 0, 24, RED); vtx(c, 4, 63, 24, RED); vtx(c, 5, 30, 0, BLU); vtx(c, 6, 30, 47, BLU)
    lv(c, 3, 4, 4); lv(c, 5, 6, 6)
    c.px = [(10, 24, RED), (30, 24, BLU), (31, 24, RED), (30, 10, BLU), (30, 30, BLU), (0, 24, RED), (63, 24, RED), (30, 0, BLU), (30, 47, BLU)]
    c.must_draw = True

    # L14 : après le reset du bus, le cache est invalide : ce cas (comme tous) commence par un reset ; deux LINE_V sur du jamais écrit
    c = mk("L14 cache invalide apres reset : LINE_V (0,1,2) sur des sommets jamais ecrits = 2 rejets, puis 255 et 0 ecrits : tracee")
    view(c, 8, 8)
    lv(c, 0, 1, 2)
    lv(c, 255, 255, 255)
    vtx(c, 255, 10, 10, RED); vtx(c, 0, 50, 30, GRN)
    lv(c, 255, 0, 0)
    lv(c, 0, 255, 1)
    c.must_draw = True
    return cases


def reg_case(name, zbase, partial, delay, sets=("rst",), imm=None, ctrl_partial=False):
    """A : état non identité, VERTEX, dessin dans F (zone non comparée), puis la commande interrompue ; reset ; B : cache invalide
    (LINE_V sur les indices de A : rejetés), puis dessin normal avec LINE_V"""
    c = attrs(G.new_case(name, zbase, 64, 48, sets=sets, free=True, clear=0))
    z = c.S
    c.kind = 1 if imm is None else 4
    c.imm = 0 if imm is None else imm
    c.add(z.ftarget())
    c.add(G.CLEAR(3, 0x7777, 0))
    c.add(G.SET_STATE(0x000F))
    c.add(G.SET_MATRIX(G.rot(15, 20, 25, 1.3), (11, -7, 300)))
    c.add(G.SET_VIEW(16 * 16, 16 * 12, 400, 150, 20))
    xs = [(-20, -15, 0), (22, -10, 5), (0, 18, -5), (-8, -20, 9), (16, 15, 3), (-22, 8, 7), (9, 0, 2)]
    for n, (x, y, zz) in zip([0, 1, 2, 127, 128, 254, 255], xs):
        c.add(G.VERTEX(n, x, y, zz, G.CB[n % 8]))
    c.add(LINE_V(0, 1, 2)).add(LINE_V(255, 254, 128))
    c.add(partial)
    c.nA = len(c.cmds)
    c.delay = delay
    inv = LINE_V(0, 1, 2) + LINE_V(127, 128, 254) + LINE_V(254, 255, 0) + LINE_V(255, 255, 255) + LINE_V(1, 2, 127)
    if imm is not None:
        c.add(inv)
    c.add(z.target()).add(z.ztarget()).add(G.CLEAR(3, 0x3C3C, 0)).add(G.SET_STATE(0x0007))
    if imm is None:
        c.add(inv)
    # 1 + 1 + 2 + 1 + 2 lignes = 7 rejets au plus : LINE_V(i0, i1, i2) avec i2 != i1 = 2 lignes, tous les sommets invalides
    c.hrej = 2 + 2 + 2 + 1 + 2
    c.add(G.SET_VIEW(16 * 32, 16 * 24, 256, 100, 10))
    c.add(G.SET_MATRIX(G.IDENT, (0, 0, 256)))
    c.add(G.VERTEX(0, 10, -10, 0, RED)).add(G.VERTEX(1, -20, 10, 0, GRN)).add(G.VERTEX(2, 25, 20, 0, BLU))
    c.add(LINE_V(0, 1, 2))                              # dessinée : 2 lignes
    c.add(G.VERTEX(255, 0, 0, 0, YEL)).add(G.VERTEX(254, 24, -15, 0, CYA)).add(G.VERTEX(128, -24, -15, 0, MAG))
    c.add(LINE_V(255, 254, 128)).add(LINE_V(0, 1, 200))  # la 2e : 200 jamais écrit : 1re ligne tracée, 2e rejetée
    c.hrej += 1
    c.must_draw = True
    c.ctrl_partial = ctrl_partial
    return c


def rst_cases(zb):
    cases = []
    k = 0

    def add(c):
        nonlocal k
        cases.append(c)
        k += 1
    full = LINE_V(7, 8, 9)
    for d in (0, 5, 12, 20, 30, 45, 90):
        add(reg_case("R01 reset du bus %d cycles apres un LINE_V complet" % d, zb + 0x2000 * k, full, d, ("rst", "mix") if d == 12 else ("rst",)))
    add(reg_case("R02 reset du bus apres le 1er mot seul d'un LINE_V (le 2e mot manque)", zb + 0x2000 * k, full[:1], 10, ("rst", "mix"), ctrl_partial=True))
    add(reg_case("R02b reset du bus apres le 1er mot seul, delai 0", zb + 0x2000 * k, full[:1], 0, ("rst",), ctrl_partial=True))
    add(reg_case("R02c reset du bus apres le 1er mot seul, delai 40", zb + 0x2000 * k, full[:1], 40, ("rst",), ctrl_partial=True))
    for im in (25, 40, 60):
        add(reg_case("R03 reset du bus, puis LINE_V envoyes %d cycles apres le reset, pendant le balayage du cache" % im, zb + 0x2000 * k, full[:1], 10, ("rst",), imm=im, ctrl_partial=True))
    # FIFO pleine de LINE_V (4 WAIT_VBL retiennent le moteur) puis sondes de GFX_STAT juste après chaque LINE_V
    c = attrs(G.new_case("R04 FIFO pleine de LINE_V derriere 4 WAIT_VBL (controle de flux par GFX_FREE) ; ensuite 560 LINE_V", zb + 0x2000 * k, 64, 48, sets=("rst", "mix"), state=0x0007))
    c.kind = 2
    view(c, 8, 8)
    for n in range(8):
        vtx(c, n, [8, 55, 55, 8, 32, 32, 20, 45][n], [8, 8, 38, 38, 4, 42, 20, 20][n], G.CB[n])
    for _ in range(4):
        c.add([0x0800])
    rng = random.Random(4141)
    for _ in range(560):
        lv(c, rng.randrange(8), rng.randrange(8), rng.randrange(8))
    c.must_draw = True
    add(c)
    c = attrs(G.new_case("R05 GFX_STAT[12] et GFX_STAT[1] : 30 LINE_V suivis chacun d'une lecture de GFX_STAT", zb + 0x2000 * k, 64, 48, sets=("rst", "sta"), state=0x0007))
    c.kind = 3
    view(c, 8, 8)
    for n in range(8):
        vtx(c, n, [8, 55, 55, 8, 32, 32, 20, 45][n], [8, 8, 38, 38, 4, 42, 20, 20][n], G.CB[n])
    for _ in range(30):
        lv(c, rng.randrange(8), rng.randrange(8), rng.randrange(8))
        c.cmds[-1] = (c.cmds[-1][0], c.cmds[-1][1] | G.F_STAT)
    c.min_busy = 0
    c.must_draw = True
    add(c)
    return cases


def rand_lv_case(rng, k, ncmd, zbase, sets):
    W, H = rng.choice([(32, 24), (48, 32), (64, 48), (40, 40), (24, 56), (16, 16)])
    c = attrs(G.new_case("A%02d aleatoire : LINE_V + geometrie + 2D (graine %d, cible %dx%d, %d commandes)" % (k, k, W, H, ncmd), zbase, W, H, sets=sets,
                         free=True, clear=rng.choice([3, 3, 1]), bg=rng.getrandbits(16),
                         state=rng.choice([0x0003, 0x0007, 0x000F, 0x000B, 0x0001, 0x0002, 0x0005, 0x0000, 0x0013, 0x0027]), zclear=rng.choice([0, 0, 0x1000])))
    z = c.S
    c.hrej = None
    written = []
    c.add(G.SET_TARGET(2, z.F, z.Fw, z.Fh))
    c.add(G.SET_VIEW(16 * (W // 2) + rng.randrange(-40, 41), 16 * (H // 2) + rng.randrange(-40, 41), rng.choice([128, 200, 256, 256, 400, 700, 1023]),
                     rng.choice([100, 200, 500, 65535]), rng.choice([0, 1, 10, 50, 200])))
    c.add(G.SET_MATRIX(G.rot(rng.uniform(-40, 40), rng.uniform(-40, 40), rng.uniform(-40, 40)), (rng.randrange(-30, 31), rng.randrange(-30, 31), rng.randrange(150, 450))))
    pool = [0, 255, 128, 127] + [rng.randrange(256) for _ in range(6)] + list(range(8))

    def pick():
        r = rng.random()
        if written and r < 0.85:
            return rng.choice(written)
        return rng.choice(pool) if r < 0.95 else rng.randrange(256)

    def vert():
        n = rng.choice(pool) if rng.random() < 0.8 else rng.randrange(256)
        x, y, zz = G.rand_vertex_xyz(rng)
        if rng.random() < 0.7:
            x, y = rng.randrange(-W, W + 1), rng.randrange(-H, H + 1)          # près de la cible
        c.add(G.VERTEX(n, x, y, zz, rng.getrandbits(16) if rng.random() < 0.5 else rng.choice(G.CB)))
        written.append(n)
    for _ in range(6):
        vert()
    for _ in range(ncmd):
        r = rng.random()
        if r < 0.38:
            i1 = pick()
            q = rng.random()
            i2 = i1 if q < 0.22 else (pick() if q < 0.85 else i1 ^ 0x01)
            i0 = i1 if rng.random() < 0.06 else pick()
            c.add(LINE_V(i0, i1, i2))
        elif r < 0.60:
            vert()
        elif r < 0.65:
            c.add(G.SET_MATRIX(G.rot(rng.uniform(-90, 90), rng.uniform(-90, 90), rng.uniform(-90, 90), rng.choice([1.0, 1.0, 0.7, 1.4])) if rng.random() < 0.8 else G.rand_matrix(rng),
                               (rng.randrange(-60, 61), rng.randrange(-60, 61), rng.choice([rng.randrange(100, 500), rng.randrange(-100, 100), 0]))))
        elif r < 0.70:
            c.add(G.SET_VIEW(16 * (W // 2) + rng.randrange(-300, 301), 16 * (H // 2) + rng.randrange(-300, 301),
                             rng.choice([0, 1, 100, 256, 256, 500, 1023]), rng.choice([0, 1, 100, 256, 800, 65535]), rng.choice([0, 1, 2, 100, 255, 1000])))
        elif r < 0.74:
            c.add(G.SET_STATE(rng.choice([0x0003, 0x0007, 0x000F, 0x000B, 0x0001, 0x0002, 0x0004, 0x0008, 0, 0x000D, 0x0010, 0x0020, 0x001F, 0x003F])))
        elif r < 0.80:
            c.add(G.TRI(pick(), pick(), pick()))
        elif r < 0.83:
            c.add(G.FILL(rng.randrange(-5, W), rng.randrange(-5, H), rng.randrange(-2, 20), rng.randrange(-2, 20), rng.getrandbits(16)))
        elif r < 0.86:
            c.add(G.LINE(rng.randrange(-8, W + 8), rng.randrange(-8, H + 8), rng.randrange(-8, W + 8), rng.randrange(-8, H + 8), rng.getrandbits(16)))
        elif r < 0.89:
            def xy(w):
                return rng.randrange(-8 * 16, (w + 8) * 16)
            c.add(G.TRI_2D(*[(xy(W), xy(H), rng.getrandbits(16), rng.getrandbits(16)) for _ in range(3)]))
        elif r < 0.91:
            c.add(G.CLEAR(rng.choice([1, 2, 3]), rng.getrandbits(16), rng.choice([0, rng.getrandbits(16)])))
        elif r < 0.94:
            c.add(BLIT(rng.randrange(4), rng.randrange(-4, 30), rng.randrange(-4, 22), rng.randrange(-1, 30), rng.randrange(-1, 22), rng.randrange(-8, W), rng.randrange(-8, H)))
        elif r < 0.955:
            c.add(SET_KEY(rng.choice(G.POOL)))
        elif r < 0.965:
            c.add(SWAP(rng.randrange(1), z.S))
        elif r < 0.98:
            c.add(G.UNKNOWN(rng.choice([0x0D, 0x0E, 0x0F, 0x20, 0xFF]), rng.getrandbits(8)))
        else:
            c.add(G.NOP(rng.getrandbits(8)))
    return c


def model_list_case(k, zbase, sets, avec_swap):
    """une liste de gfx_model.liste_aleatoire(ligne_v=True) (le générateur du modèle) : 3 surfaces de 32 x 24"""
    rng = random.Random(9100 + k)
    W, H = 32, 24
    gap = 16
    surfs = []
    pos = gap
    for _ in range(3):
        surfs.append((zbase + pos, W, H))
        pos += W * H + gap
    c = attrs(G.new_case("M%02d liste de gfx_model.liste_aleatoire(ligne_v=True), 3 surfaces de %dx%d%s" % (k, W, H, ", avec SWAP et WAIT_VBL" if avec_swap else ""),
                         zbase, W, H, sets=sets, clear=0))
    # new_case a posé sa propre zone : on la REMPLACE par celle des 3 surfaces
    c.zn = pos
    c.ini = [rng.getrandbits(16) for _ in range(pos)]
    c.cmds = []
    c.S = G.Zone(zbase, W, H)
    c.S.S = zbase + gap
    c.skip = (0, 0)
    words = GM.liste_aleatoire(rng, 70, surfs, avec_swap=avec_swap, avec_vbl=avec_swap, avec_3d=True, avec_inconnus=True, extremes=0.0, tex=True, transp=True,
                               ligne_v=True)
    c.add(words)
    c.model_list = True
    c.hrej = None
    return c


def ale_cases(zb, nrand):
    cases = []
    for k in range(nrand):
        rng = random.Random(8800 + k)
        sets = ("ale", "mix") if k in (1, 6) else ("ale",)
        cases.append(rand_lv_case(rng, k, rng.choice([70, 90, 110, 130, 150]), zb + 0x2000 * k, sets))
    zb2 = zb + 0x2000 * nrand
    for k in range(4):
        cases.append(model_list_case(k, zb2 + 0x2000 * k, ("ale", "mix") if k == 2 else ("ale",), avec_swap=(k >= 2)))
    return cases


def sta_cases(zb):
    cases = []
    c = attrs(G.new_case("S01 un LINE_V simple (carre) : le banc lit GFX_STAT avant, pendant et apres", zb, 64, 48, sets=("sta",)))
    view(c, 8, 8)
    vtx(c, 0, 10, 10, RED); vtx(c, 1, 50, 10, GRN); vtx(c, 2, 50, 40, BLU); vtx(c, 3, 10, 40, YEL)
    lv(c, 0, 1, 2)
    c.cmds[-1] = (c.cmds[-1][0], c.cmds[-1][1] | G.F_STAT)
    lv(c, 2, 3, 0)
    c.cmds[-1] = (c.cmds[-1][0], c.cmds[-1][1] | G.F_STAT)
    c.must_draw = True
    c.kind = 3
    cases.append(c)
    return cases


# ----------------------------------------------------------------------------------------------------------------------
#  Exécution des deux calculs
# ----------------------------------------------------------------------------------------------------------------------
def moteur(mem, avec_lv):
    if avec_lv:
        return GM.Moteur(mem, tri_2d=True, geo=True, tex=True, transp=True, ligne_v=True)
    return GM.Moteur(mem, tri_2d=True, geo=False, tex=True, transp=True, ligne_v=False)


def run_zone(c, words, avec_lv, mini=None):
    np = G.np
    mem = np.zeros(MEM, dtype=np.uint16) if np is not None else [0] * MEM       # avec numpy le modele prend les voies rapides (comme gen_geo.py)
    z0, zn = c.zbase, c.zn
    mem[z0:z0 + zn] = c.ini
    if mini is not None:
        words = mini.traduire(words)
    eng = moteur(mem, avec_lv)
    eng.execute(words)
    out = [int(v) for v in mem[z0:z0 + zn]]
    if np is not None:
        mem[z0:z0 + zn] = 0
        nz = np.flatnonzero(mem)
        stray = int(nz[0]) if nz.size else None
    else:
        mem[z0:z0 + zn] = [0] * zn
        stray = next((i for i, v in enumerate(mem) if v), None)
    return out, eng, stray


def finish(c, problems, golden=None):
    allw = c.words()
    w_b = allw[c.nA:] if c.kind in (1, 4) else allw
    out1, e1, st1 = run_zone(c, w_b, True)
    mg = MiniLV()
    out2, e2, st2 = run_zone(c, w_b, False, mg)
    for tag, st in (("modele", st1), ("MiniLV + modele sans LINE_V", st2)):
        if st is not None:
            problems.append("%s : %s ecrit hors de la zone (A16 %06X)" % (c.name, tag, st))
    if out1 != out2:
        bad = [i for i in range(c.zn) if out1[i] != out2[i]]
        problems.append("%s : les deux calculs different sur %d mots (le 1er : A16 %06X : %04X contre %04X)" % (c.name, len(bad), c.zbase + bad[0], out1[bad[0]], out2[bad[0]]))
    rej1, rej2 = e1.compteurs['rej'], e2.compteurs['rej'] + mg.rej
    if rej1 != rej2:
        problems.append("%s : GFX_REJ modele = %d, MiniLV + modele sans LINE_V = %d" % (c.name, rej1, rej2))
    if e1.compteurs['cerr'] != e2.compteurs['cerr']:
        problems.append("%s : GFX_CERR %d contre %d" % (c.name, e1.compteurs['cerr'], e2.compteurs['cerr']))
    if e1.compteurs['pix'] != e2.compteurs['pix']:
        problems.append("%s : GFX_PIX %d contre %d" % (c.name, e1.compteurs['pix'], e2.compteurs['pix']))
    c.exp = out1
    c.cerr = e1.compteurs['cerr']
    c.rej = rej1
    c.pixels = e1.compteurs['pix']
    c.pix = (e1.compteurs['pix'] >> 8) & 0xFFFF
    c.rej_lv = mg.rej_lv
    c.lv_lignes = e1.acces.get('lv', 0)
    c.lv_rej = e1.acces.get('lv_court', 0)
    if c.rej_lv != c.lv_rej:
        problems.append("%s : lignes de LINE_V rejetees : MiniLV %d, modele %d" % (c.name, c.rej_lv, c.lv_rej))
    # assertions écrites à la main
    if c.hrej is not None and c.hrej != c.lv_rej:
        problems.append("%s : lignes de LINE_V rejetees : %d (compte a la main d'apres le contrat), le modele en compte %d" % (c.name, c.hrej, c.lv_rej))
    if c.hcerr is not None and c.hcerr != c.cerr:
        problems.append("%s : GFX_CERR %d a la main, %d dans le modele" % (c.name, c.hcerr, c.cerr))
    if c.hpix is not None and c.hpix != c.pixels:
        problems.append("%s : mots de pixels ecrits %d a la main, %d dans le modele" % (c.name, c.hpix, c.pixels))
    if c.min_pix and c.pixels < c.min_pix:
        problems.append("%s : %d mots de pixels ecrits seulement (au moins %d attendus)" % (c.name, c.pixels, c.min_pix))
    if c.must_draw is True and c.pixels == 0:
        problems.append("%s : ce cas devrait dessiner et ne dessine rien" % c.name)
    if c.must_draw is False and c.pixels != 0:
        problems.append("%s : ce cas ne devrait rien dessiner et ecrit %d mots" % (c.name, c.pixels))
    S0 = c.S.S - c.zbase
    for (x, y, col) in c.px:
        v = out1[S0 + y * c.W + x]
        if v != col:
            problems.append("%s : pixel (%d, %d) = %04X, attendu %04X (d'apres le contrat, a la main)" % (c.name, x, y, v, col))
    for col in c.absent:
        n = sum(1 for yy in range(c.H) for xx in range(c.W) if out1[S0 + yy * c.W + xx] == col)
        if n:
            problems.append("%s : la couleur %04X apparait %d fois dans la cible (elle ne devrait jamais etre tracee)" % (c.name, col, n))
    if c.nlv and c.lv_lignes + c.lv_rej == 0:
        problems.append("%s : aucune ligne de LINE_V comptee par le modele" % c.name)


# ----------------------------------------------------------------------------------------------------------------------
#  Fichiers
# ----------------------------------------------------------------------------------------------------------------------
def ctrl_cmds(c):
    """mode --controle : chaque LINE_V devient les LINE de MiniLV ; rend (cmds, nA, rej attendu)"""
    out = []
    segs = [(0, len(c.cmds))] if c.kind not in (1, 4) else [(0, c.nA), (c.nA, len(c.cmds))]
    nA = 0
    lv_rej_b = 0
    for si, (lo, hi) in enumerate(segs):
        mg = MiniLV()
        i = lo
        while i < hi:
            w, fl = c.cmds[i]
            code = w >> 8
            n = LEN2.get(code)
            if n is None:
                out.append((w, fl)); i += 1; continue
            if i + n > hi:                                  # commande incomplète en fin de A : reset juste après
                for k in range(i, hi):
                    w2, f2 = c.cmds[k]
                    if code == 0x1F and k == i:
                        w2 = 0x0400                         # un LINE sans la suite : même situation qu'un LINE_V coupé
                    out.append((w2, f2))
                i = hi
                break
            words = [c.cmds[k][0] for k in range(i, i + n)]
            f_first, f_last = c.cmds[i][1], c.cmds[i + n - 1][1]
            if code == 0x1F:
                tr = mg.une_commande(words)
                if not tr:
                    tr = [0x0000]                           # un NOP porte les drapeaux
                for j, tw in enumerate(tr):
                    fl2 = (f_first if j == 0 else 0) | (f_last if j == len(tr) - 1 else 0)
                    out.append((tw, fl2))
            else:
                mg.une_commande(words, remplacer=False)
                for k in range(i, i + n):
                    out.append(c.cmds[k])
            i += n
        if si == 0 and len(segs) == 2:
            nA = len(out)
        if si == len(segs) - 1:
            lv_rej_b = mg.rej_lv
    return out, nA, c.rej - lv_rej_b


def write_case(outdir, ens, k, c, controle):
    cmds, nA, rej = (c.cmds, c.nA, c.rej)
    if controle:
        cmds, nA, rej = ctrl_cmds(c)
    with open(os.path.join(outdir, "glv_%s_%d.cmd.hex" % (ens, k)), "w") as f:
        for (w, fl) in cmds:
            f.write("%05x\n" % (fl | w))
    with open(os.path.join(outdir, "glv_%s_%d.ini.hex" % (ens, k)), "w") as f:
        f.writelines("%04x\n" % v for v in c.ini)
    with open(os.path.join(outdir, "glv_%s_%d.exp.hex" % (ens, k)), "w") as f:
        f.writelines("%04x\n" % v for v in c.exp)
    return [c.zbase, c.zn, len(cmds), c.cerr, c.pix, rej, c.kind, nA, c.delay, c.skip[0], c.skip[1], c.min_busy, c.imm, 0, 0, 0]


def build_all(nrand):
    cases = []
    cases += hand_cases(0x040000)
    cases += rst_cases(0x0A0000)
    cases += ale_cases(0x0C8000, nrand)
    cases += sta_cases(0x0F0000)
    return cases


def check_zones(cases, problems):
    zs = sorted((c.zbase, c.zbase + c.zn, c.name) for c in cases)
    for (a0, a1, n0), (b0, b1, n1) in zip(zs, zs[1:]):
        if b0 < a1:
            problems.append("zones qui se recouvrent : %s et %s" % (n0, n1))
    for c in cases:
        if c.zbase + c.zn > MEM or c.zn > 655360:
            problems.append("%s : zone trop grande ou hors de la memoire de %d mots (fin %06X)" % (c.name, MEM, c.zbase + c.zn))


# ----------------------------------------------------------------------------------------------------------------------
#  Mutants : fautes injectées dans le MODÈLE (jamais dans le Verilog)
# ----------------------------------------------------------------------------------------------------------------------
def _lv_generique(self, i0, i1, i2, couleur1='i0', second_couleur='i1', decal=4, compter='ligne', ordre='normal', trunc=False, double=False, second=True,
                  verif='ab', idx_mask=0xFF, toutrej=False, pix_off=False, inconnu=False):
    if inconnu:                                  # 0x1F resterait un code inconnu : sauté, GFX_CERR + 1
        self.compteurs['cerr'] += 1
        return
    pix0 = self.compteurs['pix']
    i0 &= idx_mask
    segs = [(i0, i1)] if (i2 == i1 and not double) else [(i0, i1), (i1, i2)]
    if not second:
        segs = segs[:1]
    ents = [(self.cache[a], self.cache[b]) for a, b in segs]
    bad = [not ((('a' not in verif) or ea[4] == GM.FLAG_OK) and (('b' not in verif) or eb[4] == GM.FLAG_OK)) for ea, eb in ents]
    if toutrej and any(bad):
        bad = [True] * len(segs)
    nrej = sum(bad)
    if compter == 'ligne':
        self.compteurs['rej'] += nrej
    elif compter == 'commande':
        self.compteurs['rej'] += 1 if nrej else 0
    self.acces['lv_court'] += nrej
    sh = (lambda v: int(v / (1 << decal))) if trunc else (lambda v: v >> decal)
    nz = lambda v: 0 if v is None else v
    for j, ((a, b), (ea, eb)) in enumerate(zip(segs, ents)):
        if bad[j]:
            continue
        self.acces['lv'] += 1
        col = ea[3]
        if j == 0 and couleur1 == 'i1':
            col = eb[3]
        if j == 1:
            col = ea[3] if second_couleur == 'i1' else self.cache[i0][3] if second_couleur == 'i0' else eb[3]
        x0, y0, x1, y1 = sh(nz(ea[0])), sh(nz(ea[1])), sh(nz(eb[0])), sh(nz(eb[1]))
        if ordre == 'inverse':
            x0, y0, x1, y1 = x1, y1, x0, y0
        self._line(x0, y0, x1, y1, col)
    if pix_off:
        self.compteurs['pix'] = pix0


MUTANTS = {
    "identite_temoin": dict(),
    "couleur_i1": dict(couleur1='i1'),
    "couleur2_i0": dict(second_couleur='i0'),
    "couleur2_i2": dict(second_couleur='i2'),
    "rejette_les_deux": dict(toutrej=True),
    "rejet_compte_une_fois": dict(compter='commande'),
    "xs_decal3": dict(decal=3),
    "xs_decal5": dict(decal=5),
    "xs_tronque_vers_0": dict(trunc=True),
    "rej_non_compte": dict(compter='aucun'),
    "i2_egal_i1_retrace": dict(double=True),
    "pas_de_2e_ligne": dict(second=False),
    "seul_i0_verifie": dict(verif='a'),
    "seul_i1_verifie": dict(verif='b'),
    "indice_7_bits": dict(idx_mask=0x7F),
    "ligne_a_l_envers": dict(ordre='inverse'),
    "pix_non_compte": dict(pix_off=True),
    "code_inconnu": dict(inconnu=True),
}


def mutant_model(nom):
    kw = MUTANTS[nom]

    def f(self, i0, i1, i2):
        _lv_generique(self, i0, i1, i2, **kw)
    return f


def lire_golden(cases):
    """attendu du vrai modèle pour chaque cas : (exp, rej, pix, cerr)"""
    return {c.name: (list(c.exp), c.rej, c.pixels, c.cerr) for c in cases}


def essai_mutant(nom, nrand):
    vrai = GM.Moteur._line_v
    cases = build_all(nrand)
    pb0 = []
    for c in cases:
        finish(c, pb0)
    gold = lire_golden(cases)
    GM.Moteur._line_v = mutant_model(nom)
    try:
        pb = []
        cases2 = build_all(nrand)
        for c in cases2:
            finish(c, pb)
    finally:
        GM.Moteur._line_v = vrai
    differents = [c.name[:4] for c in cases2 if (c.exp, c.rej, c.pixels, c.cerr) != gold[c.name]]
    return pb, differents


# ----------------------------------------------------------------------------------------------------------------------
def main():
    args = sys.argv[1:]
    outdir = os.path.join(ROOT, "build", "verif")
    liste, nrand, controle, mutants = False, 12, False, None
    i = 0
    while i < len(args):
        a = args[i]
        if a == "-o":
            outdir = args[i + 1]; i += 1
        elif a == "--liste":
            liste = True
        elif a == "--n":
            nrand = int(args[i + 1]); i += 1
        elif a == "--controle":
            controle = True
        elif a == "--mutant":
            mutants = [args[i + 1]]; i += 1
        elif a == "--mutants":
            mutants = list(MUTANTS)
        elif a == "--ecrire-mutant":              # écrit les fichiers (dans -o) avec l'attendu d'un modèle FAUTIF : le banc doit alors échouer sur une bonne carte
            GM.Moteur._line_v = mutant_model(args[i + 1]); i += 1
        i += 1
    if mutants:
        tout = True
        for nom in mutants:
            pb, diff = essai_mutant(nom, nrand)
            det = bool(pb)
            print("mutant %-24s : generateur %s (%d ecart(s)) ; donnees attendues differentes de celles du vrai modele dans %d cas%s" %
                  (nom, "DETECTE" if det else "non detecte", len(pb), len(diff), " : " + ",".join(diff[:8]) if diff else ""))
            if pb:
                print("      1er ecart : " + pb[0][:200])
            if nom == "identite_temoin":
                tout = tout and not det and not diff
                print("      (temoin : la reecriture sans faute ne doit rien detecter)")
            else:
                tout = tout and (det or bool(diff))
        print(("OK" if tout else "ECHEC") + " gen_glignev --mutants")
        return 0 if tout else 1
    cases = build_all(nrand)
    if liste:
        for k, c in enumerate(cases):
            print("%2d %-7s %s" % (k, ",".join(sorted(c.sets)), c.name))
        return 0
    problems = []
    for c in cases:
        finish(c, problems)
    check_zones(cases, problems)
    os.makedirs(outdir, exist_ok=True)
    for ens in ("cas", "ale", "rst", "mix", "sta"):
        sel = [c for c in cases if ens in c.sets]
        meta = [len(sel)]
        with open(os.path.join(outdir, "glv_%s_cases.txt" % ens), "w") as ft:
            for k, c in enumerate(sel):
                meta += write_case(outdir, ens, k, c, controle)
                ft.write("%d\t%s\t%d mots\tGFX_CERR %d\tGFX_PIX %d\tGFX_REJ %d\n" % (k, c.name, len(c.cmds), c.cerr, c.pix, c.rej))
        assert len(meta) <= 16 * 80 + 1
        meta += [0] * (16 * 80 + 1 - len(meta))
        with open(os.path.join(outdir, "glv_%s_meta.hex" % ens), "w") as f:
            f.writelines("%08x\n" % v for v in meta)
        print("  ensemble %-4s : %2d cas" % (ens, len(sel)))
    for c in cases:
        print("  %-120s %4d mots  lignes LINE_V %3d (+%2d rejetees)  REJ %2d  PIX %3d  mots dessines %6d" % (c.name[:120], len(c.cmds), c.lv_lignes, c.lv_rej, c.rej, c.pix, c.pixels))
    if problems:
        for p in problems:
            print("ECART : " + p)
        print("ECHEC gen_glignev : %d ecart(s) / assertion(s) non tenue(s)" % len(problems))
        return 1
    print("OK gen_glignev : %d cas%s, deux calculs independants identiques (gfx_model ligne_v=True / MiniLV + gfx_model sans LINE_V), assertions a la main tenues ; dossier %s" %
          (len(cases), " (MODE CONTROLE : LINE_V remplaces par des LINE)" if controle else "", outdir))
    return 0


if __name__ == "__main__":
    sys.exit(main())
