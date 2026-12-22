#!/usr/bin/env python3
"""Rapport 16, étape 9e : transparence 50 % (§15.3) dans le modèle (outils/gfx_model.py, Moteur(transp=True), règles R43-R46) et dans la
carte émulée (outils/gfx_card.py, GfxCard(etape=9)).

  moy(a, b) = ((a & 0xF7DE) >> 1) + ((b & 0xF7DE) >> 1) ; triangles : SET_STATE[5] ; BLIT : p[1].

  (a) moy sur des couleurs choisies À LA MAIN (blanc/noir, bit de poids faible perdu de chaque composante, pas de retenue entre champs),
      par la fonction, par un triangle plat et par un BLIT p[1] ;
  (b) triangles : bit 5 avec et sans test Z, avec et sans écriture de Z (le Z des pixels qui échouent n'est pas touché, la couleur non plus),
      Gouraud, tramage (calculé AVANT la moyenne), texture, GFX_PIX inchangé, le bit 5 se change par SET_STATE ;
  (c) BLIT p[1] : surfaces séparées, avec et sans KEY, recouvrement dans les 4 sens (et en ligne) : comme si source ET destination étaient
      lues avant toute écriture, rafales de plus ;
  (d) comparaison INDÉPENDANTE sur des centaines de cas :
        - triangles (TRI_2D plats et Gouraud, TRI_TEX avec et sans tramage, TRI de la géométrie) : chaque triangle est rejoué sur deux
          moteurs SANS transparence, cible couleur à 0 puis à 0xFFFF ; un pixel est écrit ssi les deux résultats sont égaux, et la couleur
          attendue est une moyenne par composantes écrite autrement (champs R, V, B séparés, (c >> 1) + (c' >> 1)) ; le Z doit être celui
          du moteur sans transparence, GFX_PIX aussi, et le nombre de travées ('trav') celui des lignes écrites (sans test Z) ;
        - BLIT : un calcul pixel par pixel sur une copie de la mémoire (lecture avant toute écriture) ;
        - listes aléatoires (liste_aleatoire(transp=True, avec_tex=True)) : voie rapide (numpy) = voie lente ;
  (e) bit 5 / p[1] à 0 : rien ne change (même mémoire, mêmes compteurs que sans transparence) ; Moteur(transp=False) ignore le bit 5 et p[1] ;
  (f) la carte émulée : GfxCard(etape=9) (mémoire de la SDRAM, coût d'une travée et d'un BLIT p[1], FIFO, étape 8 sans transparence) ;
  (g) mutants du modèle (défauts injectés dans le texte de gfx_model.py) : chacun doit être vu par (a)-(e).
Lancer : python3 outils/test_gfx_transp_emu.py      (dernière ligne : « ECHECS : 0 »)
Il faut numpy (PATH du venv).
"""
import os
import random
import sys
import time
import types

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import numpy as np
import gfx_model as gm
from gfx_card import (GfxCard, CORE_PER_CPU, COST_CMD, COST_BURST, COST_PIXEL, COST_TRANSP_TRAV, COST_TRANSP_BOX, COST_BLIT_TRANSP_BURST, R_REJ, R_PIX, R_CERR)

fails = 0
QUIET = False
T0 = time.time()
TB = 0x10000                    # base de la texture dans la SDRAM des tests
ZB = 0x4000                     # base du plan Z des tests
SB = 0x1000                     # base de la surface source des tests de BLIT
NPAL = (0x0000, 0xFFFF, 0xF800, 0x07E0, 0x001F, 0xFFE0, 0x07FF, 0xF81F, 0x0841, 0x8410, 0x1234, 0xBEEF)


def check(name, cond, info=''):
    global fails
    if not cond:
        fails += 1
    if QUIET:
        return
    print(('OK    ' if cond else 'ECHEC '), name, '' if cond else info)


def moy_i(a, b):
    """Moyenne à 50 % écrite AUTREMENT que dans le modèle : on sépare les trois champs, chaque composante c donne c >> 1, on additionne."""
    ra, ga, ba = a >> 11, (a >> 5) & 63, a & 31
    rb, gb, bb = b >> 11, (b >> 5) & 63, b & 31
    return (((ra >> 1) + (rb >> 1)) << 11) | (((ga >> 1) + (gb >> 1)) << 5) | ((ba >> 1) + (bb >> 1))


def moy_np(c, d):
    """Idem sur des tableaux numpy (int64)."""
    c, d = c.astype(np.int64), d.astype(np.int64)
    r = ((c >> 11) >> 1) + ((d >> 11) >> 1)
    g = (((c >> 5) & 63) >> 1) + (((d >> 5) & 63) >> 1)
    b = ((c & 31) >> 1) + ((d & 31) >> 1)
    return (r << 11) | (g << 5) | b


def H(code, p=0):
    return (code << 8) | p


def st(sel, base, w, h):
    return [H(1, sel), (base >> 16) & 0xFFFF, base & 0xFFFF, w, h]


def sstate(e):
    return [H(9), e]


def blit(p, sx, sy, w, h, dx, dy):
    return [H(5, p), sx & 0xFFFF, sy & 0xFFFF, w & 0xFFFF, h & 0xFFFF, dx & 0xFFFF, dy & 0xFFFF]


def quad2(gmx, x0, y0, x1, y1, c, z=100):
    """Rectangle [x0, x1) × [y0, y1) en deux TRI_2D plats de couleur c (sens D > 0, diagonale partagée : chaque pixel est écrit une seule fois)."""
    return (gmx.tri_2d_mots((x0 * 16, y0 * 16, z, c), (x1 * 16, y0 * 16, z, c), (x0 * 16, y1 * 16, z, c))
            + gmx.tri_2d_mots((x1 * 16, y0 * 16, z, c), (x1 * 16, y1 * 16, z, c), (x0 * 16, y1 * 16, z, c)))


def quad_tex(gmx, x0, y0, x1, y1, f):
    P = lambda x, y: (x * 16, y * 16) + tuple(f(x, y))
    A, B, C, D = P(x0, y0), P(x1, y0), P(x1, y1), P(x0, y1)
    return gmx.tri_tex_mots(A, B, D) + gmx.tri_tex_mots(B, C, D)


def tfun(tu, tv):
    return (((tu * 3 + tv * 5 + 1) & 31) << 11) | (((tu * 7 + tv * 13 + 2) & 63) << 5) | ((tu ^ (3 * tv) ^ 1) & 31) | 0x0021


def dfun(x, y):
    """Couleur de fond de test : variée, jamais la même d'un pixel à l'autre."""
    return (x * 4099 + y * 1021 + 0x1357) & 0xFFFF


def mkm(gmx, W=8, H_=8, etat=0x20, transp=True, rapide=True):
    """Moteur sur une mémoire neuve : cible couleur 0 (W × H_), plan Z ZB, SET_STATE etat (aucune texture chargée)."""
    arr = np.zeros(1 << 22, dtype=np.uint16)
    m = gmx.Moteur(arr, tri_2d=True, geo=True, tex=True, transp=transp)
    m.rapide = m.rapide and rapide
    m.execute(st(0, 0, W, H_) + st(1, ZB, W, H_) + sstate(etat))
    return arr, m


def img(arr, W, H_, base=0):
    return [[int(arr[base + y * W + x]) for x in range(W)] for y in range(H_)]


def hexes(rows):
    return ' / '.join(' '.join(f'{v:04X}' for v in r) for r in rows)


def split(words):
    """Découpe une liste de mots en commandes [(code, mots)] avec les longueurs de l'étape 9."""
    out, i = [], 0
    while i < len(words):
        c = words[i] >> 8
        n = gm.LONGUEURS_TEX.get(c, 1)
        out.append((c, words[i:i + n]))
        i += n
    return out


def bits_etat(words, rng, p5=0.6, p4=0.0, strip=False):
    """Recopie la liste en changeant les SET_STATE : ajoute le bit 5 (probabilité p5) et le bit 4 (p4) ; strip : retire les bits 5 de SET_STATE
    et p[1] de BLIT (liste « sans transparence »)."""
    out = []
    for c, ws in split(words):
        if c == 9 and len(ws) == 2:
            e = ws[1]
            if strip:
                e &= 0x1F
            else:
                e |= (32 if rng.random() < p5 else 0) | (16 if rng.random() < p4 else 0)
            ws = [ws[0], e]
        elif c == 5 and strip:
            ws = [ws[0] & ~2] + ws[1:]
        out += ws
    return out


def blit_oracle(mem, src, cib, key, p, sx, sy, w, h, dx, dy):
    """BLIT écrit pixel par pixel sur une COPIE de la mémoire (lecture avant toute écriture) ; rend {adresse : valeur}."""
    sbase, sW, sH = src
    tbase, tW, tH = cib
    out = {}
    for j in range(max(h, 0)):
        for i in range(max(w, 0)):
            xs, ys, xd, yd = sx + i, sy + j, dx + i, dy + j
            if 0 <= xs < sW and 0 <= ys < sH and 0 <= xd < tW and 0 <= yd < tH:
                s = int(mem[sbase + ys * sW + xs])
                if (p & 1) and s == key:
                    continue
                d = int(mem[tbase + yd * tW + xd])
                out[tbase + yd * tW + xd] = moy_i(s, d) if p & 2 else s
    return out


# =====================================================================================================================
def suite(gmx, rapide=True, n_indep=100, seed=9500):
    """(a)-(e) avec le module de modèle gmx (le vrai ou un mutant). rapide : voie numpy (True) ou voie lente (False) des triangles."""
    mk = lambda *a, **k: mkm(gmx, *a, rapide=rapide, **k)
    # ------------------------------------------------------------------------------------------------------------------
    print('=== (a) moy(a, b) sur des couleurs choisies (§15.3) ===') if not QUIET else None
    # (source, destination, attendu) : attendus CALCULÉS À LA MAIN composante par composante : (R5 >> 1, V6 >> 1, B5 >> 1) additionnés
    PAIRES = [
        (0xFFFF, 0x0000, 0x7BEF),       # blanc / noir : R 15, V 31, B 15
        (0x0000, 0xFFFF, 0x7BEF),
        (0xFFFF, 0xFFFF, 0xF7DE),       # blanc / blanc : R 30, V 62, B 30 (31 >> 1 = 15, deux fois) : le bit de poids faible est perdu
        (0x0000, 0x0000, 0x0000),
        (0x0001, 0x0001, 0x0000),       # B 1 + B 1 : (1 >> 1) × 2 = 0
        (0x0001, 0x0003, 0x0001),       # B 1 et 3 : 0 + 1
        (0x0800, 0x0800, 0x0000),       # R 1 (bit 11) : perdu
        (0x0020, 0x0020, 0x0000),       # V 1 (bit 5) : perdu ; pas de retenue vers le champ voisin
        (0x0841, 0x0841, 0x0040),       # R 1, V 2, B 1 : 0, 2 (1 + 1), 0
        (0xF800, 0xF800, 0xF000),       # rouge / rouge : 15 + 15 = 30
        (0xF800, 0x0000, 0x7800),       # rouge / noir : R 15
        (0x07E0, 0x0000, 0x03E0),       # vert / noir : V 31
        (0x07E0, 0x07E0, 0x07C0),       # vert / vert : 62
        (0x001F, 0x0000, 0x000F),
        (0x001F, 0x001F, 0x001E),
        (0xF81F, 0x07E0, 0x7BEF),       # magenta / vert : R 15, V 31, B 15
        (0x8410, 0x8410, 0x8410),       # R 16, V 32, B 16 : tous pairs, donc égal à lui-même
        (0xFFFF, 0x0841, 0x7C0F),       # R 15 + 0, V 31 + 1 = 32, B 15 + 0
        (0xFFE0, 0x001F, 0x7BEF),       # jaune / bleu : R 15, V 31, B 15
        (0x1234, 0xBEEF, 0x6471),       # 0x1234 = R 2, V 17, B 20 ; 0xBEEF = R 23, V 55, B 15 : (1 + 11, 8 + 27, 10 + 7) = (12, 35, 17)
    ]
    ok_f = ok_t = ok_b = ok_k = ok_i = True
    info = ''
    for s, d, e in PAIRES:
        for a, b in ((s, d), (d, s)):
            ok_f &= gmx.moy565(a, b) == e
            ok_i &= moy_i(a, b) == e
        arr, m = mk(4, 4, 0x20)                                         # triangle plat, pas de test Z, pas d'écriture de Z, bit 5
        arr[0:16] = d
        m.execute(quad2(gmx, 0, 0, 4, 4, s))
        got = {int(v) for v in arr[0:16]}
        ok_t &= got == {e}
        if got != {e}:
            info = f'{s:04X} sur {d:04X} : {sorted(got)} au lieu de {e:04X}'
        arr, m = mk(4, 4, 0x00)                                         # BLIT p[1] : source (SB, 4 × 4) = s, cible = d
        m.execute(st(2, SB, 4, 4))
        arr[SB:SB + 16] = s
        arr[0:16] = d
        m.execute(blit(2, 0, 0, 4, 4, 0, 0))
        ok_b &= {int(v) for v in arr[0:16]} == {e} and m.compteurs['pix'] == 16
        arr[0:16] = d
        m.execute([H(6), s] + blit(3, 0, 0, 4, 4, 0, 0))                # p = 3, KEY = s : tous les pixels sont la clé : la cible ne change pas
        ok_k &= {int(v) for v in arr[0:16]} == {d}
        arr[0:16] = d
        m.execute([H(6), s ^ 1] + blit(3, 0, 0, 4, 4, 0, 0))            # KEY ≠ s : même résultat que p = 2
        ok_k &= {int(v) for v in arr[0:16]} == {e}
    check(f'(a1) moy565 sur {len(PAIRES)} paires de couleurs choisies, dans les deux ordres = valeurs calculées à la main', ok_f)
    check('(a2) moy_i (la moyenne écrite autrement du banc) donne les mêmes valeurs à la main', ok_i)
    check(f'(a3) un triangle plat avec SET_STATE[5] sur une cible uniforme : moy(couleur du triangle, fond) pour {len(PAIRES)} paires', ok_t, info)
    check(f'(a4) BLIT p = 2 sur une cible uniforme : moy(source, fond), 16 mots comptés', ok_b)
    check('(a5) BLIT p = 3 : un pixel dont la SOURCE vaut KEY n\'est pas écrit (la cible garde sa valeur) ; KEY différente : moyenne', ok_k)
    rs = np.random.RandomState(seed)
    aa, bb = rs.randint(0, 65536, 6000), rs.randint(0, 65536, 6000)
    check('(a6) moy565 = moy_i sur 6 000 paires aléatoires ; jamais plus grand que 0xF7DE', all(gmx.moy565(int(a), int(b)) == moy_i(int(a), int(b)) <= 0xF7DE for a, b in zip(aa, bb)))

    # ------------------------------------------------------------------------------------------------------------------
    print('=== (b) triangles et SET_STATE[5] ===') if not QUIET else None
    # (b1) test Z et écriture de Z : colonnes 0-1 : Z du tampon = 200 (échec du test : z = 100 n'est pas > 200) ; colonnes 2-3 : Z du tampon = 0 (réussite)
    def scene_z(etat):
        arr, m = mk(4, 4, etat)
        for y in range(4):
            for x in range(4):
                arr[y * 4 + x] = dfun(x, y)
                arr[ZB + y * 4 + x] = 200 if x < 2 else 0
        m.execute(quad2(gmx, 0, 0, 4, 4, 0xFFFF, 100))
        return arr, m
    for etat, test_z, ecrit_z in ((0x23, True, True), (0x21, True, False), (0x22, False, True), (0x20, False, False)):
        arr, m = scene_z(etat)
        arr0, m0 = scene_z(etat & 0x1F)                                 # le même sans bit 5 (opaque)
        att, attz = [], []
        for y in range(4):
            for x in range(4):
                z0 = 200 if x < 2 else 0
                passe = (not test_z) or 100 > z0
                att.append(moy_i(0xFFFF, dfun(x, y)) if passe else dfun(x, y))
                attz.append(100 if (passe and ecrit_z) else z0)
        check(f'(b1) SET_STATE = {etat:#04x} (bit 5, test Z {int(test_z)}, écriture Z {int(ecrit_z)}) : couleur = moyenne seulement aux pixels qui passent le test Z, '
              f'Z écrit comme d\'habitude', [int(v) for v in arr[:16]] == att and [int(v) for v in arr[ZB:ZB + 16]] == attz, hexes(img(arr, 4, 4)))
        check(f'(b1) SET_STATE = {etat:#04x} : GFX_PIX comme sans le bit 5 ; Z identique à celui du triangle opaque', m.compteurs['pix'] == m0.compteurs['pix']
              and [int(v) for v in arr[ZB:ZB + 16]] == [int(v) for v in arr0[ZB:ZB + 16]])
    # (b2) Gouraud : couleur constante : le résultat du Gouraud est la couleur elle-même ; 0xF800 sur 0x07E0 : R 15 + 0, V 0 + 31 = 0x7BE0
    arr, m = mk(8, 8, 0x26)
    arr[0:64] = 0x07E0
    m.execute(quad2(gmx, 0, 0, 8, 8, 0xF800))
    check('(b2) Gouraud (0x26 : Gouraud, écriture Z, bit 5), rouge sur vert : 0x7BE0 partout', all(v == 0x7BE0 for v in arr[0:64]), hexes(img(arr, 8, 8)))
    # (b3) tramage AVANT la moyenne : c = 0x4A29 (R 9, V 17, B 9) donne en 8 bits (74, 69, 74) ; avec d ≥ 12 le pixel monte à 0x5249 (10, 18, 10) ;
    # fond 0 : moy(0x5249, 0) = (5, 9, 5) = 0x2925 ; sinon moy(0x4A29, 0) = (4, 8, 4) = 0x2104 ; d ≥ 12 ssi py impair et px pair
    arr, m = mk(8, 8, 0x36)
    m.execute(quad2(gmx, 0, 0, 8, 8, 0x4A29))
    att = [[0x2925 if (y & 1 and not x & 1) else 0x2104 for x in range(8)] for y in range(8)]
    check('(b3) tramage (bit 4) + transparence (bit 5), Gouraud 0x4A29 sur fond 0 : le tramage est fait AVANT la moyenne (0x2925 aux pixels montés, 0x2104 ailleurs)',
          img(arr, 8, 8) == att, hexes(img(arr, 8, 8)))
    # (b4) texture : texel exact (couleur 0xFFFF) sur fond dfun : moy(texel, fond) ; une texture 8 × 8
    arr, m = mk(8, 8, 0x22)
    for tv in range(8):
        for tu in range(8):
            arr[TB + tv * 8 + tu] = tfun(tu, tv)
    m.execute(gmx.load_tex_mots(8, 8, TB))
    for y in range(8):
        for x in range(8):
            arr[y * 8 + x] = dfun(x, y)
    m.execute(quad_tex(gmx, 0, 0, 8, 8, lambda x, y: (100, 0xFFFF, 256 * x, 256 * y)))
    att = [[moy_i(tfun(x, y), dfun(x, y)) for x in range(8)] for y in range(8)]
    check('(b4) TRI_TEX (texel exact) avec le bit 5 : moy(texel, fond) à chaque pixel de 8 × 8', img(arr, 8, 8) == att, hexes(img(arr, 8, 8)))
    # (b5) le bit 5 se change par SET_STATE ; deux triangles dans la même liste : le premier (bit 5) moyenne, le second (sans) écrase
    arr, m = mk(8, 4, 0x20)
    arr[0:32] = 0x0000
    m.execute(quad2(gmx, 0, 0, 4, 4, 0xFFFF) + sstate(0x00) + quad2(gmx, 4, 0, 8, 4, 0xFFFF))
    att = [[0x7BEF if x < 4 else 0xFFFF for x in range(8)] for y in range(4)]
    check('(b5) SET_STATE 0x20 puis 0x00 : le triangle de gauche est moyenné (0x7BEF), celui de droite opaque (0xFFFF)', img(arr, 8, 4) == att, hexes(img(arr, 8, 4)))
    # (b6) ni FILL_RECT, ni LINE, ni CLEAR ne sont transparents (R4)
    arr, m = mk(8, 4, 0x23)
    arr[0:32] = 0x0000
    m.execute([H(3), 0, 0, 2, 2, 0xFFFF, H(4), 4, 0, 7, 3, 0xF800, H(2, 2), 0, 5])
    check('(b6) SET_STATE[5] = 1 : FILL_RECT et LINE restent opaques (0xFFFF, 0xF800) ; CLEAR Z (p = 2) aussi (Z = 5)',
          arr[0] == 0xFFFF and arr[1 * 8 + 1] == 0xFFFF and arr[4] == 0xF800 and arr[1 * 8 + 5] == 0xF800 and arr[ZB] == 5 and arr[ZB + 31] == 5)

    # ------------------------------------------------------------------------------------------------------------------
    print('=== (c) BLIT p[1] ===') if not QUIET else None
    # (c1) deux surfaces séparées, avec fonction de la position
    sfun = lambda x, y: (x * 7919 + y * 523 + 0x0F0F) & 0xFFFF
    def scene_b(p, key=None, W=8, H_=8):
        arr, m = mk(W, H_, 0x00)
        m.execute(st(2, SB, W, H_))
        for y in range(H_):
            for x in range(W):
                arr[SB + y * W + x] = sfun(x, y)
                arr[y * W + x] = dfun(x, y)
        m.execute(([H(6), key] if key is not None else []) + blit(p, 0, 0, W, H_, 0, 0))
        return arr, m
    arr, m = scene_b(2)
    att = [[moy_i(sfun(x, y), dfun(x, y)) for x in range(8)] for y in range(8)]
    check('(c1) BLIT p = 2, 8 × 8 entre deux surfaces : moy(source, destination) à chaque pixel, 64 mots comptés', img(arr, 8, 8) == att and m.compteurs['pix'] == 64, hexes(img(arr, 8, 8)))
    arr, m = scene_b(0)
    check('(c1) p = 0 : copie comme avant', img(arr, 8, 8) == [[sfun(x, y) for x in range(8)] for y in range(8)])
    key = sfun(3, 4)
    arr, m = scene_b(3, key)
    nk = sum(1 for y in range(8) for x in range(8) if sfun(x, y) == key)
    att = [[dfun(x, y) if sfun(x, y) == key else moy_i(sfun(x, y), dfun(x, y)) for x in range(8)] for y in range(8)]
    check('(c2) BLIT p = 3 avec KEY = couleur de la source (3, 4) : ce pixel garde la destination, les autres sont moyennés', img(arr, 8, 8) == att and nk >= 1 and m.compteurs['pix'] == 64 - nk,
          hexes(img(arr, 8, 8)))
    arr, m = scene_b(1, key)
    check('(c2) p = 1 (KEY seule) : la copie transparente comme avant (pas de moyenne)', img(arr, 8, 8) == [[dfun(x, y) if sfun(x, y) == key else sfun(x, y) for x in range(8)] for y in range(8)])
    # (c3) recouvrement en ligne, à la main : ligne = [0, F, 0, F, 0] (F = 0xFFFF) ; BLIT (0,0) -> (1,0) w = 4 : [0, m, m, m, m] (m = 0x7BEF)
    for dx, sxx, att in ((1, 0, [0x0000, 0x7BEF, 0x7BEF, 0x7BEF, 0x7BEF]), (-1, 1, [0x7BEF, 0x7BEF, 0x7BEF, 0x7BEF, 0x0000])):
        arr, m = mk(5, 1, 0x00)
        m.execute(st(2, 0, 5, 1))
        arr[0:5] = [0x0000, 0xFFFF, 0x0000, 0xFFFF, 0x0000]
        m.execute(blit(2, sxx, 0, 4, 1, sxx + dx, 0))
        check(f'(c3) recouvrement d\'une ligne à la main, décalage {dx:+d}, p = 2 : {" ".join(f"{v:04X}" for v in att)} (source ET destination lues avant toute écriture)',
              [int(v) for v in arr[0:5]] == att, hexes(img(arr, 5, 1)))
    # (c4) même surface qui se recouvre dans les 4 sens et en ligne, contre un calcul pixel par pixel sur une copie
    ok4, info = True, ''
    for (dx, dy) in ((2, 2), (2, -2), (-2, 2), (-2, -2), (3, 0), (-3, 0), (0, 3), (0, -3), (1, 1), (-1, -1)):
        for p in (2, 3):
            arr, m = mk(12, 10, 0x00)
            m.execute(st(2, 0, 12, 10) + [H(6), sfun(4, 3)])
            for y in range(10):
                for x in range(12):
                    arr[y * 12 + x] = sfun(x // 2, y // 2) if (x + y) % 3 else sfun(4, 3)      # des pixels clé, répétés
            snap = arr[:200].copy()
            exp = blit_oracle(snap, (0, 12, 10), (0, 12, 10), sfun(4, 3), p, 3, 3, 7, 5, 3 + dx, 3 + dy)
            m.execute(blit(p, 3, 3, 7, 5, 3 + dx, 3 + dy))
            att = snap[:120].copy()
            for a, v in exp.items():
                att[a] = v
            good = np.array_equal(arr[:120], att) and m.compteurs['pix'] == len(exp)
            ok4 &= good
            if not good:
                info = f'dx {dx} dy {dy} p {p}'
    check('(c4) BLIT p = 2 et 3, même surface 12 × 10 qui se recouvre dans 10 sens (diagonales, horizontal, vertical, décalage 1 à 3) : = calcul sur une copie de la surface', ok4, info)
    # (c5) acces : une rafale et n mots de plus par ligne copiée (lecture de la destination), lignes alignées sur une page de 128 mots
    def acces_blit(p):
        arr, m = mk(128, 16, 0x00)
        m.execute(st(2, 0, 128, 16))
        a0 = dict(m.acces)
        m.execute(blit(p, 0, 0, 16, 8, 20, 4))
        return {k: m.acces[k] - a0[k] for k in a0}
    d0, d2 = acces_blit(0), acces_blit(2)
    check('(c5) acces d\'un BLIT p = 2 de 16 × 8 : 8 rafales et 128 mots de plus que p = 0', d2['rafales'] - d0['rafales'] == 8 and d2['mots'] - d0['mots'] == 128, f'{d0} {d2}')

    # ------------------------------------------------------------------------------------------------------------------
    print('=== (d) comparaison indépendante ===') if not QUIET else None
    rng = random.Random(seed)

    def oracle(words, W, H_, rng_init, tw, th):
        """Rejoue `words` sur un moteur transparent (T) et sur deux moteurs sans transparence (0 : cible 0 ; 1 : cible 0xFFFF) ; contrôle chaque triangle.
        Rend (nombre de triangles dessinés avec le bit 5, nombre d'échecs de contrôle, premier échec)."""
        n = W * H_
        rs = np.random.RandomState(rng_init)
        tex = rs.randint(0, 65536, 4096).astype(np.uint16)
        arrs, ms = [], []
        for tr in (True, False, False):
            a = np.zeros(1 << 22, dtype=np.uint16)
            a[TB:TB + 4096] = tex
            mm = gmx.Moteur(a, tri_2d=True, geo=True, tex=True, transp=tr)
            mm.rapide = mm.rapide and rapide
            arrs.append(a)
            ms.append(mm)
        aT, a0, a1 = arrs
        mT, m0, m1 = ms
        aT[:n] = np.asarray([rs.choice(NPAL) if rs.random_sample() < 0.5 else rs.randint(0, 65536) for _ in range(n)], dtype=np.uint16)   # fond varié
        aT[ZB:ZB + n] = rs.randint(0, 65536, n).astype(np.uint16) * (rs.random_sample(n) < 0.5)
        ntr = nbad = 0
        first = ''
        for code, ws in split(words):
            if code in (0x10, 0x14, 0x16):
                transp = bool(m0.etat & 32)
                D = aT[:n].copy()
                Z = aT[ZB:ZB + n].copy()
                a0[:n] = 0
                a1[:n] = 0xFFFF
                a0[ZB:ZB + n] = Z
                a1[ZB:ZB + n] = Z
                tr0 = mT.acces.get('trav', 0)
                px0, px1 = mT.compteurs['pix'], m0.compteurs['pix']
                for mm in ms:
                    mm.execute(ws)
                c0, c1 = a0[:n], a1[:n]
                ecrit = c0 == c1                                     # écrit ssi même résultat pour les deux fonds
                att = np.where(ecrit, moy_np(c0, D) if transp else c0, D)
                bad = []
                if not np.array_equal(aT[:n], att.astype(np.uint16)):
                    bad.append('couleur')
                if not np.array_equal(aT[ZB:ZB + n], a0[ZB:ZB + n]) or not np.array_equal(a0[ZB:ZB + n], a1[ZB:ZB + n]):
                    bad.append('Z')
                if mT.compteurs['pix'] - px0 != m0.compteurs['pix'] - px1:
                    bad.append('GFX_PIX')
                if transp:
                    ntr += int(ecrit.any())
                    trav = mT.acces['trav'] - tr0
                    lignes = int(ecrit.reshape(H_, W).any(axis=1).sum())
                    if (m0.etat & 1) == 0 and trav != lignes:
                        bad.append(f'travées {trav} au lieu de {lignes}')
                    if trav < lignes:
                        bad.append(f'travées {trav} < lignes écrites {lignes}')
                elif mT.acces['trav'] != tr0:
                    bad.append('trav sans bit 5')
                if bad:
                    nbad += 1
                    first = first or f'{code:#x} : {bad}'
            else:
                for mm in ms:
                    mm.execute(ws)
        return ntr, nbad, first

    W1, H1 = 40, 30
    base = st(0, 0, W1, H1) + st(1, ZB, W1, H1)
    # (d1) TRI_TEX (avec et sans tramage, plat et Gouraud) : textures de 32 × 16
    nt = nb = 0
    prem = ''
    for k in range(max(1, n_indep // 25)):
        words = base + gmx.load_tex_mots(32, 16, TB) + gmx.triangles_tex_aleatoires(random.Random(seed + k), 25, W1, H1, 32, 16, avec_transp=True, extremes=0.05)
        a, b, c = oracle(words, W1, H1, k, 32, 16)
        nt += a
        nb += b
        prem = prem or c
    check(f'(d1) TRI_TEX : {nt} triangles transparents (plats ou Gouraud, tramés ou non, test Z ou non) : couleur = moyenne indépendante, Z, GFX_PIX et travées conformes ; {nb} écarts', nb == 0 and nt > 0, prem)
    # (d2) TRI_2D plats et Gouraud (avec tramage : sans effet sur le plat, appliqué au Gouraud)
    nt = nb = 0
    prem = ''
    for k in range(max(1, n_indep // 25)):
        r2 = random.Random(seed + 100 + k)
        words = base + bits_etat(gmx.triangles_aleatoires(r2, 25, W1, H1, extremes=0.05), r2, 0.6, 0.5)
        a, b, c = oracle(words, W1, H1, 50 + k, 32, 16)
        nt += a
        nb += b
        prem = prem or c
    check(f'(d2) TRI_2D plats et Gouraud : {nt} triangles transparents : couleur, Z, GFX_PIX, travées conformes ; {nb} écarts', nb == 0 and nt > 0, prem)
    # (d3) TRI de la géométrie (scènes aléatoires) : mêmes contrôles sur les triangles 0x14
    nt = nb = 0
    prem = ''
    for k in range(max(1, n_indep // 50)):
        r3 = random.Random(seed + 200 + k)
        words = bits_etat([w for c, ws in split(gmx.scene_aleatoire(r3, n=5, w=64, h=48, base=0, zbase=ZB)) if c != 2 for w in ws], r3, 0.6, 0.3)     # sans CLEAR : fond varié
        a, b, c = oracle(words, 64, 48, 70 + k, 32, 16)
        nt += a
        nb += b
        prem = prem or c
    check(f'(d3) scènes 3D (SET_MATRIX, VERTEX, TRI) : {nt} triangles transparents : couleur, Z, GFX_PIX, travées conformes ; {nb} écarts', nb == 0, prem)
    # (d4) BLIT : surfaces A (0, 12 × 10) et B (SB, 9 × 7), même surface ou non, KEY dans une palette, coordonnées dehors et dedans, p = 0-3
    SA, SBB = (0, 12, 10), (SB, 9, 7)
    nbad, first = 0, ''
    nb2 = 0
    for k in range(n_indep * 2):
        r4 = random.Random(seed + 300 + k)
        arr, m = mk(12, 10, 0x00)
        cib = r4.choice((SA, SBB))
        src = cib if r4.random() < 0.6 else (SBB if cib is SA else SA)
        key = r4.choice(NPAL)
        arr[:200] = [r4.choice(NPAL[:6] + (key,)) if r4.random() < 0.7 else r4.randrange(65536) for _ in range(200)]
        arr[SB:SB + 70] = [r4.choice(NPAL[:6] + (key,)) if r4.random() < 0.7 else r4.randrange(65536) for _ in range(70)]
        p = r4.randrange(4)
        sx, sy = r4.randrange(-4, 14), r4.randrange(-4, 12)
        w, h = r4.randrange(-1, 15), r4.randrange(-1, 13)
        dx = sx + r4.randrange(-3, 4) if src is cib and r4.random() < 0.6 else r4.randrange(-4, 14)
        dy = sy + r4.randrange(-3, 4) if src is cib and r4.random() < 0.6 else r4.randrange(-4, 12)
        m.execute(st(0, cib[0], cib[1], cib[2]) + st(2, src[0], src[1], src[2]) + [H(6), key])
        snap = arr[:SB + 70].copy()
        exp = blit_oracle(snap, src, cib, key, p, sx, sy, w, h, dx, dy)
        m.execute(blit(p, sx, sy, w, h, dx, dy))
        att = snap.copy()
        for a, v in exp.items():
            att[a] = v
        nb2 += 1 if p & 2 else 0
        if not (np.array_equal(arr[:SB + 70], att) and m.compteurs['pix'] == len(exp)):
            nbad += 1
            first = first or f'cas {k} : p {p} src {src} cib {cib} ({sx},{sy},{w},{h}) -> ({dx},{dy})'
    check(f'(d4) {n_indep * 2} BLIT aléatoires ({nb2} avec p[1]) : mémoire et GFX_PIX = calcul pixel par pixel sur une copie ; {nbad} écarts', nbad == 0, first)
    # (d5) listes aléatoires de commandes : voie rapide = voie lente (mémoire entière, compteurs, accès)
    surf = [(0, 40, 30), (0x2000, 40, 30), (0x4800, 24, 20)]
    nbad, first, nbl, nbp = 0, '', 0, 0
    for k in range(max(1, n_indep // 25)):
        words = gmx.liste_aleatoire(random.Random(seed + 400 + k), 150, surf, avec_tex=True, transp=True, avec_swap=False, avec_vbl=False, extremes=0.01)
        nbl += sum(1 for c, ws in split(words) if c == 5 and ws[0] & 2)
        nbp += sum(1 for c, ws in split(words) if c == 9 and len(ws) == 2 and ws[1] & 32)
        res = []
        for rap in (True, False):
            a = np.zeros(1 << 22, dtype=np.uint16)
            rs = np.random.RandomState(k)
            a[:0x5000] = rs.randint(0, 65536, 0x5000).astype(np.uint16)
            a[TB:TB + 4096] = rs.randint(0, 65536, 4096).astype(np.uint16)
            mm = gmx.Moteur(a, tri_2d=True, geo=True, tex=True, transp=True)
            mm.rapide = mm.rapide and rap
            mm.execute(words)
            res.append((a, mm))
        (a1_, m1_), (a2_, m2_) = res
        if not (np.array_equal(a1_, a2_) and m1_.compteurs == m2_.compteurs and m1_.acces == m2_.acces):
            nbad += 1
            first = first or f'liste {k}'
    check(f'(d5) {max(1, n_indep // 25)} listes aléatoires (liste_aleatoire(transp=True, avec_tex=True) : {nbl} BLIT p[1], {nbp} SET_STATE avec le bit 5) : voie rapide = voie lente', nbad == 0 and nbl > 0 and nbp > 0, first)

    # ------------------------------------------------------------------------------------------------------------------
    print('=== (e) bit 5 et p[1] à 0 : rien ne change ===') if not QUIET else None
    nbad, first = 0, ''
    for k in range(max(1, n_indep // 25)):
        w_sans = gmx.liste_aleatoire(random.Random(seed + 500 + k), 150, surf, avec_tex=True, avec_swap=False, avec_vbl=False, extremes=0.01)    # SET_STATE à 5 bits, p ∈ {0, 1}
        w_avec = gmx.liste_aleatoire(random.Random(seed + 400 + k), 150, surf, avec_tex=True, transp=True, avec_swap=False, avec_vbl=False, extremes=0.01)
        w_strip = bits_etat(w_avec, None, strip=True)
        runs = []
        for ws, tr in ((w_sans, True), (w_sans, False), (w_avec, False), (w_strip, True)):
            a = np.zeros(1 << 22, dtype=np.uint16)
            rs = np.random.RandomState(k)
            a[:0x5000] = rs.randint(0, 65536, 0x5000).astype(np.uint16)
            a[TB:TB + 4096] = rs.randint(0, 65536, 4096).astype(np.uint16)
            mm = gmx.Moteur(a, tri_2d=True, geo=True, tex=True, transp=tr)
            mm.rapide = mm.rapide and rapide
            mm.execute(ws)
            runs.append((a, mm))
        comm = lambda m: {kk: v for kk, v in m.acces.items() if kk not in ('trav', 'liste', 'glyph') and not kk.startswith('v2_')}
        (aA, mA), (aB, mB), (aC, mC), (aD, mD) = runs
        ok1 = np.array_equal(aA, aB) and mA.compteurs == mB.compteurs and comm(mA) == mB.acces and mA.acces.get('trav', 0) == 0
        # transp=False : la liste avec bits 5 / p[1] se comporte comme la même liste sans eux, et comme transp=True sur la liste sans eux
        ok2 = np.array_equal(aC, aD) and mC.compteurs == mD.compteurs and comm(mD) == mC.acces and mD.acces.get('trav', 0) == 0
        if not (ok1 and ok2):
            nbad += 1
            first = first or f'liste {k} : {ok1} {ok2}'
    check('(e1) listes sans bit 5 ni p[1] : Moteur(transp=True) = Moteur(transp=False) (mémoire, compteurs, accès, trav = 0) ; Moteur(transp=False) ignore le bit 5 et p[1] '
          '(= la même liste sans eux sur Moteur(transp=True))', nbad == 0, first)
    check('(e2) Moteur(transp=False) : acces sans la clé \'trav\' ; transp=True : avec', 'trav' not in gmx.Moteur(np.zeros(1 << 22, dtype=np.uint16), transp=False).acces
          and 'trav' in gmx.Moteur(np.zeros(1 << 22, dtype=np.uint16), transp=True).acces)
    # (e3) triangle et BLIT à la main sur un Moteur(transp=False) : le bit 5 et p[1] ne changent rien
    arr, m = mkm(gmx, 4, 4, 0x20, transp=False, rapide=rapide)
    arr[0:16] = 0x1234
    m.execute(quad2(gmx, 0, 0, 4, 4, 0xFFFF))
    ok = {int(v) for v in arr[0:16]} == {0xFFFF}
    m.execute(st(2, SB, 4, 4))
    arr[SB:SB + 16] = 0x00FF
    m.execute(blit(2, 0, 0, 4, 4, 0, 0))
    ok &= {int(v) for v in arr[0:16]} == {0x00FF}
    check('(e3) Moteur(transp=False) : SET_STATE = 0x20 et BLIT p = 2 : le triangle écrase (0xFFFF), le BLIT copie (0x00FF)', ok)


# =====================================================================================================================
suite(gm, n_indep=800)
suite(gm, rapide=False, n_indep=150)

# =====================================================================================================================
#  (f) la carte émulée
# =====================================================================================================================
print('=== (f) la carte émulée (GfxCard(etape=9)) ===')


def push(g, words, t, step=15):
    for w in words:
        t += step
        g.arrive = g.now = t
        g.reg_write(3, w)
    return t


def carte(etape, W=64, H_=48, dest=True):
    """Carte avec une cible W × H_ (SDRAM : fond dfun sur 8 × 8 pixels en haut à gauche), plan Z ZB ; commandes consommées."""
    g = GfxCard(etape=etape)
    if dest:
        for y in range(8):
            for x in range(8):
                g.sdram_set(y * W + x, dfun(x, y))
    push(g, st(0, 0, W, H_) + st(1, ZB, W, H_), 1000)
    g.settle()
    return g


def sd(g, W, h=8, w=8):
    return [[g.sdram_get(y * W + x) for x in range(w)] for y in range(h)]


g = GfxCard(etape=9)
check('GfxCard(etape=9) : moteur transp=True (et tex=True) ; étapes 5 à 8 : transp=False', g.model.transp is True and g.model.tex is True
      and all(GfxCard(etape=e).model.transp is False for e in (5, 6, 7, 8)))
# triangle transparent par la FIFO : résultat dans la SDRAM, coût : + COST_TRANSP_TRAV par travée et COST_TRANSP_BOX par pixel de la boîte
fin = {}
for nom, etat in (('opaque', 0x00), ('transparent', 0x20)):
    g = carte(9)
    t = push(g, sstate(etat), int(g.eng_t) + 3000)
    g.settle()
    t = push(g, quad2(gm, 0, 0, 8, 8, 0xFFFF, 100), int(g.eng_t) + 5000, step=1)      # mots serrés : le moteur est le goulot (aucun coût absorbé)
    fin[nom] = (g, g.settle() - g.arrive)
gO, dO = fin['opaque']
gT, dT = fin['transparent']
att = [[moy_i(0xFFFF, dfun(x, y)) for x in range(8)] for y in range(8)]
check('GfxCard(etape=9) : deux TRI_2D 8 × 8 plats avec SET_STATE[5] par la FIFO : SDRAM = moy(0xFFFF, fond) ; sans le bit : 0xFFFF', sd(gT, 64) == att and all(v == 0xFFFF for r in sd(gO, 64) for v in r),
      hexes(sd(gT, 64)))
trav = gT.model.acces['trav']
check(f'les deux triangles 8 × 8 comptent {trav} travées (une par ligne et par triangle : entre 12 et 16)', 12 <= trav <= 16, f'trav = {trav}')
boite = gT.model.acces['boite']
attendu = trav * COST_TRANSP_TRAV + boite * COST_TRANSP_BOX
check(f'coût : (durée des deux triangles transparents − durée des mêmes opaques) × CORE_PER_CPU = trav × COST_TRANSP_TRAV ({COST_TRANSP_TRAV}) + boîte × COST_TRANSP_BOX ({COST_TRANSP_BOX}) ; GFX_PIX identique',
      abs((dT - dO) * CORE_PER_CPU - attendu) < 1e-6 and gT.pix == gO.pix and gT.rej == gO.rej == 0, f'{(dT - dO) * CORE_PER_CPU} {attendu}')
# BLIT p[1] par la FIFO ; surface 128 de large (lignes alignées sur une page : une rafale par ligne)
res = {}
for p in (0, 2):
    g = GfxCard(etape=9)
    for y in range(16):
        for x in range(128):
            g.sdram_set(y * 128 + x, (x * 31 + y * 17 + 5) & 0xFFFF)
    push(g, st(0, 0, 128, 16) + st(2, 0, 128, 16), 1000)
    g.settle()
    push(g, blit(p, 0, 0, 16, 8, 4, 3), int(g.eng_t) + 5000)
    res[p] = (g, g.settle() - g.arrive)
g0, d0 = res[0]
g2, d2 = res[2]
snap = np.zeros(128 * 16, dtype=np.uint16)
for y in range(16):
    for x in range(128):
        snap[y * 128 + x] = (x * 31 + y * 17 + 5) & 0xFFFF
ok = True
for p_, gg in ((0, g0), (2, g2)):
    exp = blit_oracle(snap, (0, 128, 16), (0, 128, 16), 0, p_, 0, 0, 16, 8, 4, 3)
    att = snap.copy()
    for a, v in exp.items():
        att[a] = v
    ok &= all(gg.sdram_get(a) == int(att[a]) for a in range(128 * 16))
check('GfxCard(etape=9) : BLIT p = 2 par la FIFO (même surface qui se recouvre) : SDRAM = moy(source, destination d\'avant) ; p = 0 : copie', ok)
check('coût d\'un BLIT p[1] de 16 × 8 : 8 × (COST_BURST + 16 × COST_PIXEL + COST_BLIT_TRANSP_BURST) cycles de clk_core de plus (lecture de la destination)',
      abs((d2 - d0) * CORE_PER_CPU - 8 * (COST_BURST + 16 * COST_PIXEL + COST_BLIT_TRANSP_BURST)) < 1e-6,
      f'{(d2 - d0) * CORE_PER_CPU} {8 * (COST_BURST + 16 * COST_PIXEL + COST_BLIT_TRANSP_BURST)}')
# étape 8 : sans transparence
g8 = carte(8)
push(g8, sstate(0x20) + quad2(gm, 0, 0, 8, 8, 0xFFFF, 100) + st(2, 0, 64, 48) + blit(2, 0, 0, 4, 4, 8, 0), int(g8.eng_t) + 3000)
g8.settle()
check('étape 8 : SET_STATE[5] et BLIT p[1] sans effet (triangle opaque 0xFFFF, BLIT = copie)', all(v == 0xFFFF for r in sd(g8, 64) for v in r[:8]) and g8.reg_read(R_CERR) == 0
      and all(g8.sdram_get(y * 64 + 8 + x) == 0xFFFF for y in range(4) for x in range(4)) and g8.model.transp is False and 'trav' not in g8.model.acces)
# une liste aléatoire par la FIFO = rejeu du modèle
okc, nwc = True, 0
surf = [(0, 40, 30), (0x2000, 40, 30), (0x4800, 24, 20)]
for seed in range(3):
    words = (gm.liste_aleatoire(random.Random(7000 + seed), 150, surf, avec_tex=True, transp=True, avec_swap=False, avec_vbl=False, extremes=0.0))
    nwc += len(words)
    arr = np.zeros(1 << 22, dtype=np.uint16)
    c2 = GfxCard(etape=9)
    rs = np.random.RandomState(seed)
    init = rs.randint(0, 65536, 0x4A00).astype(np.uint16)
    arr[:0x4A00] = init
    for i in range(0, 0x4A00):
        c2.sdram_set(i, int(init[i]))
    mm = gm.Moteur(arr, tri_2d=True, geo=True, tex=True, transp=True)
    mm.execute(words)
    t = 0
    for wd in words:
        t += 60
        c2.arrive = c2.now = t
        while c2.free() == 0:
            t += 20_000
            c2.arrive = c2.now = t
        c2.reg_write(3, wd)
    c2.settle()
    okc &= (np.array_equal(np.array(c2.sdram_read(0, 0x4A00), dtype=np.uint16), arr[:0x4A00]) and c2.lost == 0 and c2.rej == mm.compteurs['rej']
            and c2.pix == mm.compteurs['pix'] >> 8 and c2.cerr == mm.compteurs['cerr'])
check(f'3 listes aléatoires avec transparence ({nwc} mots) poussées dans la FIFO de la carte : SDRAM = rejeu du modèle, GFX_REJ, GFX_PIX, GFX_CERR = ceux du modèle, aucun mot perdu', okc)

# ---------------------------------------------------------------------------------------------------------------
#  (g) mutants du modèle : chacun doit être vu par (a)-(e)
# ---------------------------------------------------------------------------------------------------------------
print('=== (g) mutants du modèle ===')
SRC = open(os.path.join(HERE, 'gfx_model.py'), encoding='utf-8').read()
LENT = 'transp = self.transp and bool(etat & 32)                      # R43'
RAPI = 'transp = self.transp and bool(etat & 32)\n        trav = 0'
MOYF = 'return ((a & 0xF7DE) >> 1) + ((b & 0xF7DE) >> 1)'
# (nom, texte à remplacer, remplacement, voie rapide ?)
MUTANTS = [
    ('moy : masque 0xFFFF (le bit de poids faible n\'est pas perdu)', MOYF, 'return ((a & 0xFFFF) >> 1) + ((b & 0xFFFF) >> 1)', False),
    ('moy : (a + b) >> 1 (vraie moyenne arrondie)', MOYF, 'return (a + b) >> 1', False),
    ('moy : seul a est masqué', MOYF, 'return ((a & 0xF7DE) >> 1) + (b >> 1)', False),
    ('moy : masque 0xF7FE (le bit de poids faible de V passe dans B)', MOYF, 'return ((a & 0xF7FE) >> 1) + ((b & 0xF7FE) >> 1)', False),
    ('moy : masque 0xFFDE (le bit de poids faible de R passe dans V)', MOYF, 'return ((a & 0xFFDE) >> 1) + ((b & 0xFFDE) >> 1)', False),
    ('triangle (voie rapide) : (c + d) >> 1', 'col = _melange_np(col, dst, (etat >> 7) & 3 if self.v2 else 0)', 'col = (col + dst) >> 1', True),
    ('triangle (voie rapide) : masque 0xFFFF', 'col = _melange_np(col, dst, (etat >> 7) & 3 if self.v2 else 0)', 'col = ((col & 0xFFFF) >> 1) + ((dst & 0xFFFF) >> 1)', True),
    ('triangle (voie lente) : la moyenne se fait avec le Z de la cible', 'col = melange565(col, int(mem[ac]), ', 'col = melange565(col, int(mem[za]), ', False),
    ('triangle (voie rapide) : la moyenne se fait avec le Z de la cible', 'dst = _np.asarray(self._lire(a_col, i1 - i0), dtype=i64)', 'dst = _np.asarray(self._lire(a_z, i1 - i0), dtype=i64)', True),
    ('triangle (voie rapide) : cible lue un mot trop loin', 'dst = _np.asarray(self._lire(a_col, i1 - i0), dtype=i64)', 'dst = _np.asarray(self._lire(a_col + 1, i1 - i0), dtype=i64)', True),
    ('triangle (voie lente) : bit 4 au lieu du bit 5', LENT, 'transp = self.transp and bool(etat & 16)                      # R43', False),
    ('triangle (voie rapide) : bit 4 au lieu du bit 5', RAPI, 'transp = self.transp and bool(etat & 16)\n        trav = 0', True),
    ('triangle (voie lente) : le bit 5 agit même sans transp=True', LENT, 'transp = bool(etat & 32)                      # R43', False),
    ('triangle (voie rapide) : le bit 5 agit même sans transp=True', RAPI, 'transp = bool(etat & 32)\n        trav = 0', True),
    ('triangle (voie lente) : seulement les triangles en Gouraud ou texturés', '                if transp:                                            # §15.3 / R44', '                if transp and coul:                                   # §15.3 / R44', False),
    ('triangle (voie rapide) : seulement les triangles en Gouraud ou texturés', '            if transp:                                                # §15.3 : moy', '            if transp and coul:                                       # §15.3 : moy', True),
    ('triangle (voie lente) : travées non comptées', '                    trav += transp\n', '                    trav += 0\n', False),
    ('triangle (voie rapide) : travées non comptées', '            trav += transp                                            # R46', '            trav += 0                                                 # R46', True),
    ('BLIT : p[1] lu comme p[0]', 'if self.transp and p & 2:', 'if self.transp and p & 1:', False),
    ('BLIT : p[1] agit même sans transp=True', 'if self.transp and p & 2:', 'if p & 2:', False),
    ('BLIT : p[1] seulement quand p[0] = 0', 'if self.transp and p & 2:', 'if self.transp and (p & 3) == 2:', False),
    ('BLIT : la destination est lue un mot trop loin', 'self._lire(ad, n) if moy else None', 'self._lire(ad + 1, n) if moy else None', False),
    ('BLIT : KEY testée sur le résultat moyenné', 'if vals[k] == key:\n                    k += 1\n                    continue\n                k2 = k\n                while k2 < n and vals[k2] != key:',
     'if sortie[k] == key:\n                    k += 1\n                    continue\n                k2 = k\n                while k2 < n and sortie[k2] != key:', False),
    ('BLIT : avec p[1], KEY ignorée', 'if not transp:\n                self._ecrire(ad, sortie)', 'if not transp or moy:\n                self._ecrire(ad, sortie)', False),
    ('BLIT : lecture de la destination non comptée (rafales)', '                if moy:\n                    self._rafales(ad, n)', '                if False:\n                    self._rafales(ad, n)', False),
    ('BLIT : p[1] recopie la source (pas de moyenne)', 'sortie = [moy565(v, d) for v, d in zip(vals, dest)]', 'sortie = list(vals)', False),
]
QUIET = True
nmut_ok = 0
for nom, old, new, voie in MUTANTS:
    if SRC.count(old) == 0:
        QUIET = False
        check(f'mutant « {nom} » : la chaîne à muter existe dans gfx_model.py', False, old)
        QUIET = True
        continue
    avant = fails
    mod = types.ModuleType('gfx_model_mut')
    mod.__file__ = os.path.join(HERE, 'gfx_model.py')
    try:
        exec(compile(SRC.replace(old, new), 'gfx_model_mut', 'exec'), mod.__dict__)
        suite(mod, rapide=voie, n_indep=25)
        vu = fails > avant
    except Exception:                                                # un plantage compte comme « vu »
        vu = True
    nouveaux = fails - avant
    fails = avant                                                    # les échecs des mutants ne sont pas des échecs du test
    QUIET = False
    check(f'mutant « {nom} » : détecté par (a)-(e)' + (f' ({nouveaux} contrôles en échec)' if nouveaux else ' (plantage ou aucun écart)'), vu)
    nmut_ok += vu
    QUIET = True
QUIET = False
check(f'{nmut_ok} mutants sur {len(MUTANTS)} détectés', nmut_ok == len(MUTANTS))

print(f'[{time.time() - T0:.0f} s]')
print(f'ECHECS : {fails}')
sys.exit(1 if fails else 0)
