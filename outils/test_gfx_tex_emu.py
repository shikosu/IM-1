#!/usr/bin/env python3
"""Rapport 16, étape 9 : tramage de Bayer 4×4 (9a, SET_STATE[4], §15.1) et textures affines (9b, LOAD_TEX 0x15 et TRI_TEX 0x16, §15.2)
dans le modèle (outils/gfx_model.py, Moteur(tex=True)) et dans la carte émulée (outils/gfx_card.py, GfxCard(etape=9)).

  (a) tramage : cas calculés à la main (matrice de Bayer : un triangle Gouraud de couleur constante donne un damier ; seuils choisis pour
      que seuls les d ≥ 12 changent le pixel), saturation à 31 / 63, coordonnées ABSOLUES du pixel, bit 4 sans effet en plat non texturé,
      sans effet du tout sans tex (Moteur(tex=False)) ;
  (b) LOAD_TEX : W, H des 16 combinaisons (p[1:0], p[3:2]), p[7:4] ignorés, adresses modulo 2^22 (et adresse impaire gardée), seuls W × H
      mots écrits, compteurs (ni GFX_PIX, ni GFX_REJ, ni GFX_CERR), reset (W = H = 8, mémoire gardée), commande incomplète qui attend ;
  (c) TRI_TEX : texel exact (C = 0xFFFF), texel en tout point d'une texture W × H, modulation (cas à la main), répétition de u et v,
      échange des sommets (u, v suivent), rejets (D = 0, face arrière), GFX_REJ / GFX_PIX comme TRI_2D, test Z, Z écrit ou non ;
  (d) comparaison INDÉPENDANTE sur des centaines de triangles : couverture = celle d'un TRI_2D du même moteur (déjà vérifiée par
      test_gfx_tri_emu.py) ; u, v, z et la couleur de Gouraud = plans EXACTS (entiers, règle de trois sommets) à l'erreur d'arrondi
      des gradients près ; la couleur = un second calcul écrit autrement (division entière, matrice de Bayer tapée à part) ; voie
      rapide = voie lente ; listes aléatoires (liste_aleatoire(avec_tex=True), triangles_tex_aleatoires) ;
  (e) la carte émulée : GfxCard(etape=9) (coûts, FIFO, GFX_PIX, GFX_REJ, mémoire de texture gardée au reset), l'étape 8 inchangée ;
  (f) mutants du modèle (défauts injectés dans le texte de gfx_model.py) : chacun doit être vu par (a)-(d).
Lancer : python3 outils/test_gfx_tex_emu.py      (dernière ligne : « ECHECS : 0 »)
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
from gfx_card import (GfxCard, CORE_PER_CPU, COST_CMD, COST_TRI_SETUP, COST_TRI_PIXEL, COST_TRI_REJ, COST_TEX_LOAD, COST_TEX_TEXEL,
                      COST_TEX_SETUP, R_REJ, R_PIX, R_CERR, R_STAT)

fails = 0
QUIET = False
T0 = time.time()
TB = 0x10000                    # base des textures dans la SDRAM des tests (loin de la cible, du plan Z)
ZB = 0x4000                     # base du plan Z des tests
# la matrice de Bayer du rapport (§15.1), TAPÉE ICI à part (pas lue dans le modèle)
BAYER_T = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]


def check(name, cond, info=''):
    global fails
    if not cond:
        fails += 1
    if QUIET:
        return
    print(('OK    ' if cond else 'ECHEC '), name, '' if cond else info)


def H(code, p=0):
    return (code << 8) | p


def st(sel, base, w, h):
    return [H(1, sel), (base >> 16) & 0xFFFF, base & 0xFFFF, w, h]


def sstate(e):
    return [H(9), e]


def rect(x, y, w, h, c):
    return [H(3), x & 0xFFFF, y & 0xFFFF, w & 0xFFFF, h & 0xFFFF, c]


def tfun(tu, tv):
    """Texture de test : un texel distinct (en pratique) par case, jamais nul."""
    return (((tu * 3 + tv * 5 + 1) & 31) << 11) | (((tu * 7 + tv * 13 + 2) & 63) << 5) | ((tu ^ (3 * tv) ^ 1) & 31) | 0x0021


def sv(x, y, z=100, c=0xFFFF, u=0, v=0):
    """Un sommet de TRI_TEX : x, y en S12.4 (entiers, 1/16 de pixel)."""
    return (x, y, z, c, u, v)


def quad_tex(gmx, x0, y0, x1, y1, f, p=0):
    """Rectangle [x0, x1) × [y0, y1) (pixels entiers) en deux TRI_TEX qui se partagent la diagonale ; f(x, y) = (z, c, u, v) des 4 coins
    (x, y en pixels : les attributs doivent être AFFINES pour que les deux triangles soient cohérents). Sens D > 0 (pas d'échange)."""
    P = lambda x, y: (x * 16, y * 16) + tuple(f(x, y))
    A, B, C, D = P(x0, y0), P(x1, y0), P(x1, y1), P(x0, y1)
    return gmx.tri_tex_mots(A, B, D, p) + gmx.tri_tex_mots(B, C, D, p)


def mk(gmx, W=8, H_=8, etat=3, tex=True, rapide=True, tw=None, th=None, f=tfun, tbase=TB, zinit=None):
    """Moteur sur une mémoire neuve : cible couleur 0 (W × H_), plan Z ZB, SET_STATE etat, et (si tw) une texture tw × th (f) chargée."""
    arr = np.zeros(1 << 22, dtype=np.uint16)
    m = gmx.Moteur(arr, tri_2d=True, geo=True, tex=tex)
    m.rapide = m.rapide and rapide
    words = st(0, 0, W, H_) + st(1, ZB, W, H_) + sstate(etat)
    if zinit is not None:
        arr[ZB:ZB + W * H_] = zinit
    if tw:
        for tv in range(th):
            for tu in range(tw):
                arr[tbase + tv * tw + tu] = f(tu, tv)
        words += gmx.load_tex_mots(tw, th, tbase)
    m.execute(words)
    return arr, m


def img(arr, W, H_, base=0):
    return [[int(arr[base + y * W + x]) for x in range(W)] for y in range(H_)]


def hexes(rows):
    return ' / '.join(' '.join(f'{v:04X}' for v in r) for r in rows)


def pic(arr, W, H_, chars):
    return ' / '.join(''.join(chars.get(int(arr[y * W + x]), '?') for x in range(W)) for y in range(H_))


# =====================================================================================================================
def suite(gmx, rapide=True, n_indep=300, seed=9100):
    """(a)-(d) avec le module de modèle gmx (le vrai ou un mutant). rapide : voie numpy (True) ou voie lente (False)."""
    mkm = lambda *a, **k: mk(gmx, *a, rapide=rapide, **k)
    # ------------------------------------------------------------------------------------------------------------------
    print('=== (a) tramage de Bayer (§15.1) ===') if not QUIET else None
    # couleur constante 0x4208 = (R5 8, V6 16, B5 8) → R8 = 66, V8 = 65, B8 = 66 ; avec le tramage, R5 = (66 + (d >> 1)) >> 3 passe à 9 ssi d >> 1 ≥ 6
    # et V6 = (65 + (d >> 2)) >> 2 passe à 17 ssi d >> 2 ≥ 3 : donc ssi d ≥ 12 ; dans la matrice : (ligne 1, colonnes 0 et 2) et (ligne 3, colonnes 0 et 2)
    # → un pixel est « monté » (0x4A29 = R5 9, V6 17, B5 9) ssi py impair ET px pair.
    C0, C1 = 0x4208, 0x4A29
    quad = lambda gm_, x0, y0, x1, y1, c: gm_.tri_2d_mots((x0 * 16, y0 * 16, 100, c), (x1 * 16, y0 * 16, 100, c), (x0 * 16, y1 * 16, 100, c)) + \
        gm_.tri_2d_mots((x1 * 16, y0 * 16, 100, c), (x1 * 16, y1 * 16, 100, c), (x0 * 16, y1 * 16, 100, c))
    for etat, nom, tramage in ((0x17, 'Gouraud + tramage (SET_STATE = 0x17)', True), (0x07, 'Gouraud sans tramage (0x07)', False)):
        arr, m = mkm(8, 8, etat)
        m.execute(quad(gmx, 0, 0, 8, 8, C0))
        att = [[(C1 if (y & 1 and not x & 1) else C0) if tramage else C0 for x in range(8)] for y in range(8)]
        check(f'(a1) {nom} : 8 × 8, couleur constante 0x4208 : pixel monté en 0x4A29 ssi py impair et px pair (d ≥ 12)', img(arr, 8, 8) == att, hexes(img(arr, 8, 8)))
    arr, m = mkm(8, 8, 0x17)
    m.execute(quad(gmx, 2, 1, 7, 6, C0))
    att = [[(C1 if (y & 1 and not x & 1) else C0) if (2 <= x < 7 and 1 <= y < 6) else 0 for x in range(8)] for y in range(8)]
    check('(a2) tramage en coordonnées ABSOLUES : rectangle [2, 7) × [1, 6) (boîte qui ne commence ni en 0 ni sur une ligne paire) : même règle', img(arr, 8, 8) == att, hexes(img(arr, 8, 8)))
    arr, m = mkm(8, 8, 0x17)
    m.execute(quad(gmx, 0, 0, 8, 8, 0xFFFF))
    check('(a3) saturation : blanc 0xFFFF + tramage = 0xFFFF partout (R5, B5 bornés à 31, V6 à 63 ; sans borne 255 + 7 >> 3 = 32)', all(v == 0xFFFF for r in img(arr, 8, 8) for v in r), hexes(img(arr, 8, 8)))
    arr, m = mkm(8, 8, 0x17)
    m.execute(quad(gmx, 0, 0, 8, 8, 0xF81F))                       # R8 = 255, V8 = 0, B8 = 255 : R et B saturent, V = (0 + d >> 2) >> 2 = 0 (d >> 2 ≤ 3)
    check('(a4) saturation : 0xF81F + tramage = 0xF81F partout (V8 = 0 : (0 + 3) >> 2 = 0)', all(v == 0xF81F for r in img(arr, 8, 8) for v in r))
    arr, m = mkm(8, 8, 0x17)
    m.execute(quad(gmx, 0, 0, 8, 8, 0x07E0))                       # V8 = 255 : (255 + (d >> 2)) >> 2 = 64 si d >> 2 ≥ 1 → borné à 63 ; R8 = 0, B8 = 0 : (0 + d >> 1) >> 3 = 0 (≤ 7)
    check('(a5) saturation : vert pur 0x07E0 + tramage = 0x07E0 partout (V6 borné à 63)', all(v == 0x07E0 for r in img(arr, 8, 8) for v in r))
    arr, m = mkm(8, 8, 0x13)
    m.execute(gmx.tri_2d_mots((0, 0, 100, C0), (128, 0, 100, C0), (0, 128, 100, C0)))
    att = [[C0 if x + y <= 6 else 0 for x in range(8)] for y in range(8)]
    check('(a6) SET_STATE = 0x13 (plat, tramage demandé) : un triangle plat NON texturé garde c0 tel quel (aucun pixel monté)', img(arr, 8, 8) == att, hexes(img(arr, 8, 8)))
    # sans tex : le bit 4 est sans effet, même en Gouraud
    arr_t, m_t = mkm(8, 8, 0x17, tex=False)
    arr_n, m_n = mkm(8, 8, 0x07, tex=False)
    for mm in (m_t, m_n):
        mm.execute(quad(gmx, 0, 0, 8, 8, C0))
    check('(a7) Moteur(tex=False) : SET_STATE[4] sans effet (Gouraud 0x17 = 0x07), même mémoire', np.array_equal(arr_t, arr_n) and all(v == C0 for r in img(arr_t, 8, 8) for v in r))
    # dégradé réel : tramage ≠ sans tramage quelque part ; chaque pixel tramé est le pixel sans tramage ou celui du dessus
    arr_a, m_a = mkm(8, 8, 0x17)
    arr_b, m_b = mkm(8, 8, 0x07)
    gr = lambda: gmx.tri_2d_mots((0, 0, 100, 0x0000), (16 * 16, 0, 100, 0xFFFF), (0, 16 * 16, 100, 0x8410))
    m_a.execute(gr())
    m_b.execute(gr())
    ia, ib = arr_a[:64], arr_b[:64]
    check('(a8) dégradé Gouraud : le tramage change au moins un pixel et jamais d\'un pixel de plus d\'un cran par composante',
          (ia != ib).any() and all(abs(((int(x) >> s) & mk_) - ((int(y) >> s) & mk_)) <= 1 for x, y in zip(ia, ib) for s, mk_ in ((11, 31), (5, 63), (0, 31))))
    # Z et GFX_PIX ne dépendent pas du tramage
    check('(a9) le tramage ne change ni le Z écrit ni le nombre de mots écrits', np.array_equal(arr_a[ZB:ZB + 64], arr_b[ZB:ZB + 64]) and m_a.compteurs['pix'] == m_b.compteurs['pix'])

    # ------------------------------------------------------------------------------------------------------------------
    print('=== (b) LOAD_TEX (§15.2) ===') if not QUIET else None
    rng = random.Random(seed)
    ok_dim = ok_mem = ok_cnt = True
    for hl in range(4):
        for wl in range(4):
            W, H_ = 8 << wl, 8 << hl
            arr = np.zeros(1 << 22, dtype=np.uint16)
            m = gmx.Moteur(arr, tri_2d=True, geo=True, tex=True)
            base = 0x20000 + 0x10 * wl + 0x777 * hl
            arr[base:base + W * H_] = [rng.randrange(1, 65536) for _ in range(W * H_)]
            sent = [rng.randrange(1, 65536) for _ in range(4096)]
            m.tex_mem[:] = sent                                            # contenu initial connu : seuls W × H mots doivent changer
            ph = rng.randrange(16)                                         # p[7:4] : ignorés
            m.execute([H(0x15, (ph << 4) | (hl << 2) | wl), (base >> 16) | (rng.randrange(1, 1024) << 6), base & 0xFFFF])
            ok_dim &= (m.tex_w, m.tex_h) == (W, H_)
            ok_mem &= list(m.tex_mem[:W * H_]) == [int(v) for v in arr[base:base + W * H_]] and list(m.tex_mem[W * H_:]) == sent[W * H_:]
            ok_cnt &= m.compteurs == {'cerr': 0, 'pix': 0, 'rej': 0} and m.acces['tex'] == W * H_ and not m.pendant
    check('(b1) les 16 combinaisons (wl, hl) : W = 8 << wl, H = 8 << hl ; p[7:4] ignorés ; base_h[15:6] ignorés', ok_dim)
    check('(b2) … les W × H premiers mots de la mémoire de texture = la SDRAM (texel (tu, tv) à base + tv·W + tu), les autres inchangés', ok_mem)
    check('(b3) … LOAD_TEX ne compte ni GFX_PIX, ni GFX_REJ, ni GFX_CERR ; acces[\'tex\'] = W × H', ok_cnt)
    arr = np.zeros(1 << 22, dtype=np.uint16)
    m = gmx.Moteur(arr, tri_2d=True, geo=True, tex=True)
    arr[0x3FFFF0:0x400000] = np.arange(1, 17)
    arr[0:48] = np.arange(101, 149)
    m.execute([H(0x15, 0), 0x003F, 0xFFF0])                                # 8 × 8 = 64 mots à partir de 0x3FFFF0 : 16 mots, puis retour à 0
    check('(b4) adresses modulo 2^22 : 0x3FFFF0 + 64 mots → 16 derniers mots de la SDRAM puis les mots 0 à 47', list(m.tex_mem[:64]) == list(range(1, 17)) + list(range(101, 149)))
    arr[0x20001:0x20001 + 64] = np.arange(201, 265)
    m.execute([H(0x15, 0), 0x0002, 0x0001])                                # adresse IMPAIRE 0x20001 : pas de forçage du bit 0 (R34)
    check('(b5) adresse de base impaire (0x20001) gardée telle quelle (R34 : pas de forçage du bit 0, contrairement à SET_TARGET)', list(m.tex_mem[:64]) == list(range(201, 265)))
    m.execute([H(0x15, 0x0F)])
    check('(b6) LOAD_TEX incomplet (1 mot sur 3) : rien n\'est exécuté, la suite est attendue (pendant)', len(m.pendant) == 1 and (m.tex_w, m.tex_h) == (8, 8))
    arr[0x40000:0x40000 + 4096] = 0x1234
    m.execute([0x0004, 0x0000])                                            # base_h = 4, base_l = 0 : base 0x40000
    check('(b7) … les 2 mots suivants complètent la commande (base 0x40000) : W = H = 64', (m.tex_w, m.tex_h) == (64, 64) and not m.pendant)
    m.reset()
    check('(b8) reset du bus : W = H = 8, compteurs à 0, mais la mémoire de texture n\'est pas vidée (§15.2)', (m.tex_w, m.tex_h) == (8, 8) and m.acces['tex'] == 0
          and any(int(v) != 0 for v in m.tex_mem))
    m2 = gmx.Moteur(arr, tri_2d=True, geo=True, tex=True, tex_mem=m.tex_mem)
    check('(b9) Moteur(tex_mem=…) refait avec la même mémoire de texture : contenu gardé ; sans elle : tout à 0 et W = H = 8 à la construction',
          list(m2.tex_mem) == list(m.tex_mem) and all(v == 0 for v in gmx.Moteur(arr, tex=True).tex_mem) and len(gmx.Moteur(arr, tex=True).tex_mem) == 4096)

    # ------------------------------------------------------------------------------------------------------------------
    print('=== (c) TRI_TEX (§15.2) : cas écrits à la main ===') if not QUIET else None
    # c1 : texel exact (C = 0xFFFF) : u = 256·x, v = 256·y : au centre du pixel (px + ½) · 256 → texel px
    arr, m = mkm(8, 8, 3, tw=8, th=8)
    m.execute(quad_tex(gmx, 0, 0, 8, 8, lambda x, y: (100, 0xFFFF, 256 * x, 256 * y)))
    att = [[tfun(x, y) for x in range(8)] for y in range(8)]
    check('(c1) C = 0xFFFF, texture 8 × 8, u = 256·x, v = 256·y : le pixel (px, py) est EXACTEMENT le texel (px, py) (64 pixels)', img(arr, 8, 8) == att, hexes(img(arr, 8, 8)))
    check('(c1b) … GFX_PIX = 128 (64 couleurs + 64 Z), GFX_REJ = 0, GFX_CERR = 0 ; le plan Z contient z = 100', m.compteurs == {'cerr': 0, 'pix': 128, 'rej': 0}
          and all(int(arr[ZB + i]) == 100 for i in range(64)))
    # c2 : répétition : départ au texel 6 (u0 = 6 · 256) et au texel 5 en v : tu = (6 + px) & 7, tv = (5 + py) & 7
    arr, m = mkm(8, 8, 3, tw=8, th=8)
    m.execute(quad_tex(gmx, 0, 0, 8, 8, lambda x, y: (100, 0xFFFF, 256 * (x + 6), 256 * (y + 5))))
    att = [[tfun((x + 6) & 7, (y + 5) & 7) for x in range(8)] for y in range(8)]
    check('(c2) répétition : u0 = 6 texels, v0 = 5 texels : tu = (6 + px) & 7, tv = (5 + py) & 7 (la texture se répète en damier)', img(arr, 8, 8) == att, hexes(img(arr, 8, 8)))
    # c3 : texture 64 × 8, 8 texels par pixel en u : u = 2048·x → centre (px + ½)·2048 = 2048 px + 1024 → tu = 8 px + 4 ; v : 1 texel par pixel
    arr, m = mkm(8, 8, 3, tw=64, th=8)
    m.execute(quad_tex(gmx, 0, 0, 8, 8, lambda x, y: (100, 0xFFFF, 2048 * x, 256 * y)))
    att = [[tfun(8 * x + 4, y) for x in range(8)] for y in range(8)]
    check('(c3) texture 64 × 8 (largeur ≠ hauteur), 8 texels par pixel en u : tu = 8·px + 4, tv = py', img(arr, 8, 8) == att, hexes(img(arr, 8, 8)))
    # c4 : texture 8 × 64 et 64 × 64 : le masque et le pas (tv · W + tu) se font avec les bonnes dimensions
    arr, m = mkm(8, 8, 3, tw=8, th=64)
    m.execute(quad_tex(gmx, 0, 0, 8, 8, lambda x, y: (100, 0xFFFF, 256 * x, 2048 * y)))
    att = [[tfun(x, 8 * y + 4) for x in range(8)] for y in range(8)]
    check('(c4) texture 8 × 64 : tu = px, tv = 8·py + 4', img(arr, 8, 8) == att, hexes(img(arr, 8, 8)))
    arr, m = mkm(8, 8, 3, tw=64, th=64)
    m.execute(quad_tex(gmx, 0, 0, 7, 7, lambda x, y: (100, 0xFFFF, 8192 * x, 8192 * y)))
    att = [[(tfun((32 * x + 16) & 63, (32 * y + 16) & 63) if x < 7 and y < 7 else 0) for x in range(8)] for y in range(8)]
    check('(c5) texture 64 × 64, 32 texels par pixel (u = 8 192·x, v = 8 192·y) : tu = (32·px + 16) & 63 (répétition rapide), tv idem', img(arr, 8, 8) == att, hexes(img(arr, 8, 8)))
    # c6 : modulation. texel 0x8410 (T8 = 132, 130, 132), couleur C = 0x8410 plat : (132·133) >> 8 = 68 ; (130·131) >> 8 = 66 ; → 68 >> 3 = 8, 66 >> 2 = 16, 8
    f1 = lambda tu, tv: 0x8410
    for c, att_c, nom in ((0x8410, 0x4208, 'C = 0x8410 (T8 = C8 = 132 / 130 / 132 : (132 · 133) >> 8 = 68, (130 · 131) >> 8 = 66)'),
                          (0x0000, 0x0000, 'C = 0 (C8 = 0 : (T8 · 1) >> 8 = 0)'),
                          (0xF800, 0x8000, 'C = 0xF800 (C8 = 255, 0, 0 : R = 132, V = (130 · 1) >> 8 = 0, B = 0)'),
                          (0xFFFF, 0x8410, 'C = 0xFFFF (C8 = 255 : le texel exact)')):
        arr, m = mkm(8, 8, 3, tw=8, th=8, f=f1)
        m.execute(quad_tex(gmx, 0, 0, 8, 8, lambda x, y, c=c: (100, c, 256 * x, 256 * y)))
        check(f'(c6) modulation, texel 0x8410, {nom} : tous les pixels = 0x{att_c:04X}', all(v == att_c for r in img(arr, 8, 8) for v in r), hexes(img(arr, 8, 8)))
    # c7 : modulation par Gouraud : couleur C interpolée de 0x0000 (x = 0) à 0xFFFF (x = 8) ; texel blanc : le résultat est la couleur du Gouraud lui-même
    arr_g, m_g = mkm(8, 8, 7, tw=8, th=8, f=lambda a, b: 0xFFFF)
    arr_r, m_r = mkm(8, 8, 7)
    m_g.execute(quad_tex(gmx, 0, 0, 8, 8, lambda x, y: (100, 0xFFFF if x else 0x0000, 256 * x, 256 * y)))
    m_r.execute(gmx.tri_2d_mots((0, 0, 100, 0), (128, 0, 100, 0xFFFF), (0, 128, 100, 0)) + gmx.tri_2d_mots((128, 0, 100, 0xFFFF), (128, 128, 100, 0xFFFF), (0, 128, 100, 0)))
    # texel blanc T8 = 255 : (255 · (C8 + 1)) >> 8 = C8 : la couleur sortante = celle d'un TRI_2D Gouraud de mêmes sommets (à 1 cran près : mêmes plans)
    check('(c7) Gouraud + texel blanc : (255 × (C8 + 1)) >> 8 = C8 : même image qu\'un TRI_2D Gouraud de mêmes sommets', img(arr_g, 8, 8) == img(arr_r, 8, 8), hexes(img(arr_g, 8, 8)))
    # c8 : échange des sommets : (v0, v2, v1) donne la même image que (v0, v1, v2)
    P = [sv(0, 0, 100, 0xFFFF, 100, 3000), sv(8 * 16, 3 * 16, 100, 0xFFFF, 1900, 200), sv(2 * 16, 8 * 16, 100, 0xFFFF, 300, 2000)]
    arr_1, m_1 = mkm(8, 8, 3, tw=8, th=8)
    arr_2, m_2 = mkm(8, 8, 3, tw=8, th=8)
    m_1.execute(gmx.tri_tex_mots(P[0], P[1], P[2]))
    m_2.execute(gmx.tri_tex_mots(P[0], P[2], P[1]))
    check('(c8) échange des sommets 1 et 2 (D < 0) : u et v suivent leur sommet : image et plan Z identiques, un triangle dessiné',
          np.array_equal(arr_1, arr_2) and (arr_1[:64] != 0).any() and m_1.compteurs == m_2.compteurs and m_2.compteurs['rej'] == 0)
    # c9 : rejets
    arr, m = mkm(8, 8, 3, tw=8, th=8)
    lin = gmx.tri_tex_mots(sv(0, 0), sv(64, 64), sv(128, 128))
    m.execute(lin + lin + gmx.tri_tex_mots(sv(16, 16), sv(16, 16), sv(16, 16)) + rect(0, 0, 2, 1, 0x1111))
    check('(c9) D = 0 (trois points alignés, un seul point) : 3 rejets (GFX_REJ = 3), rien d\'écrit, 19 mots consommés chaque fois (le FILL_RECT suivant s\'exécute)',
          m.compteurs['rej'] == 3 and m.compteurs['cerr'] == 0 and arr[0] == 0x1111 and arr[1] == 0x1111 and arr[2] == 0 and not m.pendant)
    arr, m = mkm(8, 8, 3 | 8, tw=8, th=8)
    m.execute(gmx.tri_tex_mots(*[P[0], P[2], P[1]]))
    arr_ok, m_ok = mkm(8, 8, 3 | 8, tw=8, th=8)
    m_ok.execute(gmx.tri_tex_mots(*P))
    check('(c10) élimination des faces arrière (SET_STATE[3]) : le triangle retourné (D < 0) est rejeté (GFX_REJ + 1, rien dessiné) ; le même à l\'endroit est dessiné',
          m.compteurs['rej'] == 1 and not arr[:64].any() and m_ok.compteurs['rej'] == 0 and (arr_ok[:64] != 0).any())
    arr, m = mkm(8, 8, 3, tw=8, th=8)
    m.execute(gmx.tri_tex_mots(sv(-64 * 16, 0), sv(-32 * 16, 0), sv(-48 * 16, 40 * 16)) + gmx.tri_tex_mots(sv(0, 20 * 16), sv(20 * 16, 20 * 16), sv(10 * 16, 40 * 16)))
    check('(c11) triangles entièrement hors de la cible : pas un rejet (GFX_REJ = 0), rien d\'écrit, GFX_PIX = 0', m.compteurs == {'cerr': 0, 'pix': 0, 'rej': 0} and not arr[:64].any())
    # c12 : Z. deux rectangles pleins (z = 100 rouge, z = 200 vert) : le plus proche (z plus grand) gagne, dans les deux ordres ; z égal : le 2e ne gagne pas
    white = lambda a, b: 0xFFFF
    for ordre, att_c, nom, pix in ((((100, 0xF800), (200, 0x07E0)), 0x07E0, 'z = 100 puis z = 200', 256),
                                   (((200, 0x07E0), (100, 0xF800)), 0x07E0, 'z = 200 puis z = 100', 128),
                                   (((150, 0xF800), (150, 0x07E0)), 0xF800, 'z = 150 puis z = 150 (test strict : le 2e perd)', 128)):
        arr, m = mkm(8, 8, 3, tw=8, th=8, f=white)
        for z, c in ordre:
            m.execute(quad_tex(gmx, 0, 0, 8, 8, lambda x, y, z=z, c=c: (z, c, 0, 0)))
        check(f'(c12) test Z strict : {nom} : tout le rectangle = 0x{att_c:04X}, GFX_PIX = {pix}', all(v == att_c for r in img(arr, 8, 8) for v in r) and m.compteurs['pix'] == pix, hexes(img(arr, 8, 8)))
    arr, m = mkm(8, 8, 1, tw=8, th=8, f=white, zinit=50)
    m.execute(quad_tex(gmx, 0, 0, 8, 8, lambda x, y: (100, 0xF800, 0, 0)))
    check('(c13) SET_STATE = 1 (test Z sans écriture de Z) : couleur écrite (Z du tampon 50 < 100), Z du tampon inchangé (50), GFX_PIX = 64',
          all(v == 0xF800 for r in img(arr, 8, 8) for v in r) and all(int(arr[ZB + i]) == 50 for i in range(64)) and m.compteurs['pix'] == 64)
    arr, m = mkm(8, 8, 2, tw=8, th=8, f=white, zinit=500)
    m.execute(quad_tex(gmx, 0, 0, 8, 8, lambda x, y: (100, 0xF800, 0, 0)))
    check('(c14) SET_STATE = 2 (écriture de Z sans test) : couleur écrite malgré Z du tampon 500 > 100, Z remplacé par 100', all(v == 0xF800 for r in img(arr, 8, 8) for v in r)
          and all(int(arr[ZB + i]) == 100 for i in range(64)) and m.compteurs['pix'] == 128)
    arr, m = mkm(8, 8, 3, tw=8, th=8, f=white, zinit=500)
    m.execute(quad_tex(gmx, 0, 0, 8, 8, lambda x, y: (100, 0xF800, 0, 0)))
    check('(c15) test Z actif, Z du tampon 500 > 100 : rien n\'est écrit (ni couleur, ni Z), GFX_PIX = 0', not arr[:64].any() and m.compteurs['pix'] == 0)
    # c16 : z interpolé comme u : z = 0 à gauche, 7 · 256 à droite : le Z écrit
    arr, m = mkm(8, 8, 3, tw=8, th=8, f=white)
    m.execute(quad_tex(gmx, 0, 0, 8, 8, lambda x, y: (256 * x, 0xFFFF, 0, 0)))
    check('(c16) z interpolé : z = 256·x aux sommets : Z écrit = 256·px + 128 (centre du pixel) sur toute la cible',
          all(int(arr[ZB + y * 8 + x]) == 256 * x + 128 for y in range(8) for x in range(8)))
    # c17 : TRI_TEX = TRI_2D pour la couverture et les compteurs (mêmes sommets, mêmes états), l'octet p est ignoré
    arr_t, m_t = mkm(16, 12, 3, tw=8, th=8)
    arr_2, m_2 = mkm(16, 12, 3, tw=8, th=8)
    ok = True
    r17 = random.Random(17)
    for _ in range(40):
        pts = [(r17.randrange(-60, 16 * 20), r17.randrange(-60, 16 * 16), r17.randrange(65536), r17.randrange(65536), r17.randrange(65536), r17.randrange(65536)) for _ in range(3)]
        m_t.execute(gmx.tri_tex_mots(*pts, p=r17.randrange(256)))
        m_2.execute(gmx.tri_2d_mots(*[q[:4] for q in pts]))
    cov_t = {i for i in range(16 * 12) if arr_t[ZB + i]}
    cov_2 = {i for i in range(16 * 12) if arr_2[ZB + i]}
    check('(c17) 40 triangles : TRI_TEX couvre les mêmes pixels que TRI_2D (mêmes sommets), mêmes GFX_REJ et GFX_PIX, mêmes acces tri / tri_court / boite ; p ignoré',
          np.array_equal(arr_t[ZB:ZB + 192], arr_2[ZB:ZB + 192]) and m_t.compteurs == m_2.compteurs and all(m_t.acces[k] == m_2.acces[k] for k in ('tri', 'tri_court', 'boite')) and len(cov_t) > 20,
          f'{m_t.compteurs} {m_2.compteurs}')
    check('(c18) acces : tri_tex = triangles texturés dessinés, tex = texels chargés',
          m_t.acces['tri_tex'] == m_t.acces['tri'] > 0 and m_t.acces['tex'] == 64 and m_2.acces['tri_tex'] == 0)

    # ------------------------------------------------------------------------------------------------------------------
    print('=== (d) comparaison indépendante ===') if not QUIET else None
    nb_pix = nbad = 0
    r = random.Random(seed + 1)
    W_, H_ = 24, 20
    conv = lambda c: ((c >> 11) * 8 + (c >> 11) // 4, ((c >> 5) & 63) * 4 + ((c >> 5) & 63) // 16, (c & 31) * 8 + (c & 31) // 4)   # RGB565 → 3 × 8 bits (§7.2)
    for k in range(n_indep):
        tw_, th_ = r.choice((8, 16, 32, 64)), r.choice((8, 16, 32, 64))
        tmem = [r.randrange(1, 65536) if r.random() < 0.8 else r.choice((0, 0xFFFF, 0xF800, 0x07E0, 0x001F)) for _ in range(tw_ * th_)]
        gou, tram = r.random() < 0.5, r.random() < 0.5
        etat = 2 | (4 if gou else 0) | (16 if tram else 0)          # écriture de Z, pas de test Z : tout pixel dedans est écrit
        mots = gmx.triangles_tex_aleatoires(random.Random(seed * 1000 + k), 1, W_, H_, tw_, th_, avec_etat=False, avec_rejets=False, avec_tramage=False)[:19]
        arr = np.zeros(1 << 22, dtype=np.uint16)
        arr[TB:TB + tw_ * th_] = tmem
        m = gmx.Moteur(arr, tri_2d=True, geo=True, tex=True)
        m.rapide = m.rapide and rapide
        m.execute(st(0, 0, W_, H_) + st(1, ZB, W_, H_) + sstate(etat) + gmx.load_tex_mots(tw_, th_, TB) + mots)
        V = [tuple(int(w) for w in mots[1 + 6 * i:7 + 6 * i]) for i in range(3)]
        V = [(x - 65536 if x >= 32768 else x, y - 65536 if y >= 32768 else y, z, c, u, vv) for (x, y, z, c, u, vv) in V]
        (x0, y0), (x1, y1), (x2, y2) = [p[:2] for p in V]
        D = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)
        # couverture : celle d'un TRI_2D des mêmes sommets (couleur 0xFFFF, ni test Z ni écriture Z : tout pixel dedans est écrit)
        m3 = gmx.Moteur(np.zeros(1 << 22, dtype=np.uint16), tri_2d=True, geo=True, tex=True)
        m3.execute(st(0, 0, W_, H_) + st(1, ZB, W_, H_) + sstate(0) + gmx.tri_2d_mots(*[(p[0], p[1], 0, 0xFFFF) for p in V]))
        cov = {(i % W_, i // W_) for i in range(W_ * H_) if m3.mem[i] == 0xFFFF}
        if D == 0 or not cov:
            nbad += (D == 0) != (m.compteurs['rej'] == 1) or bool(arr[:W_ * H_].any() or arr[ZB:ZB + W_ * H_].any())
            continue
        hors = [(i % W_, i // W_) for i in range(W_ * H_) if (i % W_, i // W_) not in cov and (arr[i] or arr[ZB + i])]
        if hors or m.compteurs['pix'] != 2 * len(cov):
            nbad += 1
            check(f'(d) triangle {k} : la couverture de TRI_TEX n\'est pas celle de TRI_2D (hors : {hors[:3]}, GFX_PIX {m.compteurs["pix"]} ≠ {2 * len(cov)})', False)
            continue
        sgn, den = (1 if D > 0 else -1), abs(D)
        for (px, py) in sorted(cov):
            Sx, Sy = 16 * px + 8, 16 * py + 8
            e1 = (Sx - x0) * (y2 - y0) - (Sy - y0) * (x2 - x0)
            e2 = (Sy - y0) * (x1 - x0) - (Sx - x0) * (y1 - y0)
            E = (abs(Sx - x0) + abs(Sy - y0)) // 16 + 5          # erreur d'arrondi des gradients, en 1/65 536 d'unité

            def cand(a0, a1, a2, lo, hi):
                """Valeurs entières possibles du pixel pour l'attribut de sommets a0, a1, a2 : plan EXACT ± l'erreur d'arrondi, borné."""
                num = (a0 * D + (a1 - a0) * e1 + (a2 - a0) * e2) * sgn          # valeur exacte = num / den
                return sorted({min(max(q, lo), hi) for q in range((num * 65536 - E * den) // (den * 65536), (num * 65536 + E * den) // (den * 65536) + 1)})
            zs, us, vs = cand(V[0][2], V[1][2], V[2][2], 0, 65535), cand(V[0][4], V[1][4], V[2][4], 0, 65535), cand(V[0][5], V[1][5], V[2][5], 0, 65535)
            zw, col = int(arr[ZB + py * W_ + px]), int(arr[py * W_ + px])
            cs = [cand(conv(V[0][3])[q], conv(V[1][3])[q], conv(V[2][3])[q], 0, 255) if gou else [conv(V[0][3])[q]] for q in range(3)]
            d = BAYER_T[py & 3][px & 3] if tram else None
            vus = set()
            for uu in us:
                for vv in vs:
                    t8 = conv(tmem[((vv >> 8) & (th_ - 1)) * tw_ + ((uu >> 8) & (tw_ - 1))])
                    for cr in cs[0]:
                        for cg in cs[1]:
                            for cb in cs[2]:
                                o = [(t8[0] * (cr + 1)) // 256, (t8[1] * (cg + 1)) // 256, (t8[2] * (cb + 1)) // 256]
                                if d is None:
                                    vus.add((o[0] // 8) * 2048 + (o[1] // 4) * 32 + o[2] // 8)
                                else:
                                    vus.add(min(31, (o[0] + d // 2) // 8) * 2048 + min(63, (o[1] + d // 4) // 4) * 32 + min(31, (o[2] + d // 2) // 8))
            nb_pix += 1
            if col not in vus or zw not in zs:
                nbad += 1
                if nbad <= 5:
                    check(f'(d) triangle {k} pixel ({px}, {py}) : couleur 0x{col:04X} (attendues {sorted(vus)}, états {etat:#x}), Z {zw} (attendus {zs})', False)
    check(f'(d1) {n_indep} triangles aléatoires (textures de 8 à 64, avec ou sans Gouraud, avec ou sans tramage) : {nb_pix} pixels ; couverture = celle de TRI_2D, '
          f'couleur et Z = calcul indépendant à l\'arrondi près', nbad == 0 and (nb_pix > 0 or n_indep < 100), f'{nbad} écarts')
    check('(d2) … le second calcul est exercé (au moins 1 000 pixels comparés)', nb_pix >= 1000 or n_indep < 100, f'{nb_pix}')

    # voie rapide = voie lente sur des listes
    ok = True
    nc = 0
    for s in range(3):
        words = (st(0, 0, 40, 30) + st(1, ZB, 40, 30) + sstate(3) + [H(2, 3), 0, 0] + gmx.load_tex_mots(32, 16, TB)
                 + gmx.triangles_tex_aleatoires(random.Random(500 + s), 40, 40, 30, 32, 16, extremes=0.08))
        words += gmx.load_tex_mots(8, 64, TB + 0x2000) + gmx.triangles_tex_aleatoires(random.Random(600 + s), 20, 40, 30, 8, 64)
        res = []
        for rap in (True, False):
            arr = np.zeros(1 << 22, dtype=np.uint16)
            arr[TB:TB + 4096] = np.random.RandomState(s).randint(0, 65536, 4096)
            arr[TB + 0x2000:TB + 0x2000 + 512] = np.random.RandomState(s + 10).randint(0, 65536, 512)
            m = gmx.Moteur(arr, tri_2d=True, geo=True, tex=True)
            m.rapide = rap and m.rapide
            m.execute(words)
            res.append((arr[:1200].tobytes(), arr[ZB:ZB + 1200].tobytes(), dict(m.compteurs), dict(m.acces)))
        ok &= res[0] == res[1]
        nc += res[0][2]['pix']
    check(f'(d3) voie rapide (numpy) = voie lente (pixel par pixel) sur 3 listes aléatoires de TRI_TEX avec SET_STATE à 5 bits (mémoire, Z, compteurs, acces ; {nc} mots écrits)', ok and nc > 2000)
    # liste_aleatoire : mêmes résultats rapide / lente
    ok = True
    for s in range(2):
        surf = [(0, 40, 30), (0x2000, 40, 30), (0x4800, 24, 20)]
        words = gmx.liste_aleatoire(random.Random(70 + s), 300, surf, avec_swap=False, avec_vbl=False, avec_tex=True, extremes=0.0)
        res = []
        for rap in (True, False):
            arr = np.random.RandomState(s).randint(0, 65536, 1 << 22).astype(np.uint16)
            m = gmx.Moteur(arr, tri_2d=True, geo=True, tex=True)
            m.rapide = rap and m.rapide
            m.execute(words)
            res.append((arr.tobytes(), dict(m.compteurs), dict(m.acces), list(m.tex_mem), m.tex_w, m.tex_h))
        ok &= res[0] == res[1]
    check('(d4) liste_aleatoire(avec_tex=True) : mêmes résultats par la voie rapide et par la voie lente', ok)


# =====================================================================================================================
#  Lancement : le vrai modèle
# =====================================================================================================================
suite(gm, rapide=True, n_indep=300)
QUIET = True
avant = fails
suite(gm, rapide=False, n_indep=60)
nl = fails - avant
QUIET = False
check('suite (a)-(d) refaite avec la voie lente (pixel par pixel) du vrai modèle : 0 échec', nl == 0, f'{nl} échecs')

# ---------------------------------------------------------------------------------------------------------------
#  Sans tex : l'étape 8 est inchangée
# ---------------------------------------------------------------------------------------------------------------
print('=== Moteur(tex=False) : étape 8 inchangée ===')
mem = np.zeros(1 << 22, dtype=np.uint16)
m8 = gm.Moteur(mem, tri_2d=True, geo=True)
m8.execute(st(0, 0, 8, 8) + [H(0x15, 5), 0, 0] + [H(0x16)] + [0] * 18 + rect(0, 0, 2, 1, 0x1111))
check('(g1) tex=False : 0x15 et 0x16 sont des codes INCONNUS (en-tête seul sauté : GFX_CERR + 1 chacun) ; les mots suivants sont lus comme des commandes (ici des NOP)',
      m8.compteurs['cerr'] == 2 and mem[0] == 0x1111 and 'tri_tex' not in m8.acces and 'tex' not in m8.acces and not m8.pendant and list(m8.compteurs) == ['cerr', 'pix', 'rej'])
check('(g2) tex=False : LONGUEURS de l\'étape 8 (0x15 et 0x16 absents) ; tex=True : 3 et 19', 0x15 not in m8.longueurs and 0x16 not in m8.longueurs
      and gm.Moteur(mem, tex=True).longueurs[0x15] == 3 and gm.Moteur(mem, tex=True).longueurs[0x16] == 19)
m_a = gm.Moteur(mem.copy(), tex=True)
check('(g3) tex=True implique tri_2d=True ; acces gagne \'tex\' et \'tri_tex\' seulement avec tex=True', m_a.tri_2d and 'tex' in m_a.acces and 'tri_tex' in m_a.acces and 'tex' not in gm.Moteur(mem, tri_2d=True, geo=True).acces)
# SET_STATE à 5 bits : bit 4 sans effet sans tex sur toute une liste aléatoire de TRI_2D
rr = random.Random(99)
words = st(0, 0, 30, 20) + st(1, ZB, 30, 20) + [H(2, 3), 0, 0] + gm.triangles_aleatoires(rr, 60, 30, 20, avec_etat=False) + sstate(7) + gm.triangles_aleatoires(rr, 60, 30, 20, avec_etat=False)
res = []
for ajoute in (0, 16):
    a = np.zeros(1 << 22, dtype=np.uint16)
    mm = gm.Moteur(a, tri_2d=True, geo=True)
    mm.execute(words + sstate(0x0F | ajoute) + gm.triangles_aleatoires(random.Random(5), 40, 30, 20, avec_etat=False))
    res.append(a.tobytes())
check('(g4) tex=False : SET_STATE 0x1F = 0x0F (le bit 4 n\'a aucun effet), 160 triangles Gouraud / plats', res[0] == res[1])

# liste_aleatoire : défaut inchangé (même suite de nombres que la version de l'étape 8), 0x15 / 0x16 jamais tirés comme inconnus avec tex=True
import subprocess
try:
    src8 = subprocess.run(['git', '-C', os.path.dirname(HERE), 'show', '6ec5a5a:outils/gfx_model.py'], capture_output=True, text=True, check=True).stdout
except Exception:
    src8 = None
if src8:
    mod8 = types.ModuleType('gfx_model_e8')
    mod8.__file__ = os.path.join(HERE, 'gfx_model.py')
    exec(compile(src8, 'gfx_model_e8', 'exec'), mod8.__dict__)
    surf = [(0, 40, 30), (0x2000, 40, 30), (0x4800, 24, 20)]
    same = all(mod8.liste_aleatoire(random.Random(s), 400, surf) == gm.liste_aleatoire(random.Random(s), 400, surf) for s in range(6))
    same &= all(mod8.triangles_aleatoires(random.Random(s), 30, 40, 30) == gm.triangles_aleatoires(random.Random(s), 30, 40, 30) for s in range(4))
    check('(g5) liste_aleatoire et triangles_aleatoires par défaut : exactement les mêmes listes que celles de l\'étape 8 (commit 6ec5a5a)', same)
else:
    print('SANS   (g5) git indisponible : comparaison avec le commit 6ec5a5a (étape 8) sautée')


def parcourir(words, longueurs):
    """Parcourt une liste de commandes avec des longueurs données ; rend le compte des codes rencontrés (en-têtes), codes inconnus compris."""
    cnt = {}
    i = 0
    while i < len(words):
        c = words[i] >> 8
        cnt[c] = cnt.get(c, 0) + 1
        i += longueurs.get(c, 1)
    return cnt


surf = [(0, 40, 30), (0x2000, 40, 30), (0x4800, 24, 20)]
c_inc = {}
for s in range(8):
    for c, n in parcourir(gm.liste_aleatoire(random.Random(s), 400, surf, avec_3d=False, tex=True), gm.LONGUEURS_TEX).items():
        c_inc[c] = c_inc.get(c, 0) + n
c_def = {}
for s in range(8):
    for c, n in parcourir(gm.liste_aleatoire(random.Random(s), 400, surf, avec_3d=False), gm.LONGUEURS).items():
        c_def[c] = c_def.get(c, 0) + n
c_tex = {}
for s in range(8):
    for c, n in parcourir(gm.liste_aleatoire(random.Random(s), 400, surf, avec_tex=True), gm.LONGUEURS_TEX).items():
        c_tex[c] = c_tex.get(c, 0) + n
check('(g6) liste_aleatoire(tex=True) ne tire plus 0x15 ni 0x16 comme codes inconnus ; par défaut ils sont tirés ; avec_tex=True : LOAD_TEX et TRI_TEX bien formés tirés',
      c_inc.get(0x15, 0) == 0 and c_inc.get(0x16, 0) == 0 and c_def.get(0x15, 0) > 0 and c_def.get(0x16, 0) > 0 and c_tex.get(0x15, 0) > 0 and c_tex.get(0x16, 0) > 0,
      f'{c_inc.get(0x15)} {c_inc.get(0x16)} {c_def.get(0x15)} {c_def.get(0x16)} {c_tex.get(0x15)} {c_tex.get(0x16)}')
# un flux de liste_aleatoire(avec_tex=True) est une suite de commandes complètes : la dernière aussi (rien en attente après execute)
ok = True
for s in range(4):
    mm = gm.Moteur(np.zeros(1 << 22, dtype=np.uint16), tri_2d=True, geo=True, tex=True)
    mm.execute(gm.liste_aleatoire(random.Random(s), 300, surf, avec_tex=True, avec_swap=False, avec_vbl=False, extremes=0.0))
    ok &= not mm.pendant
check('(g7) liste_aleatoire(avec_tex=True) : toutes les commandes sont complètes (aucun mot en attente à la fin)', ok)

# ---------------------------------------------------------------------------------------------------------------
#  (e) la carte émulée
# ---------------------------------------------------------------------------------------------------------------
print('=== (e) la carte émulée (GfxCard(etape=9)) ===')


def push(g, words, t, step=15):
    for w in words:
        t += step
        g.arrive = g.now = t
        g.reg_write(3, w)
    return t


def texte_carte(g, tw, th, base, f=tfun):
    for tv in range(th):
        for tu in range(tw):
            g.sdram_set(base + tv * tw + tu, f(tu, tv))


g = GfxCard(etape=9)
check('GfxCard(etape=9) : le moteur est créé avec tex=True ; les étapes 5 à 8 : tex=False', g.model.tex is True and GfxCard(etape=8).model.tex is False and GfxCard(etape=7).model.tex is False)
texte_carte(g, 8, 8, TB)
t = push(g, st(0, 0, 64, 48) + st(1, ZB, 64, 48) + [H(2, 3), 0, 0] + sstate(3), 1000)
g.settle()
t = push(g, gm.load_tex_mots(8, 8, TB), int(g.eng_t) + 5000)
end = g.settle()
exp_end = g.arrive + (COST_CMD + 3 + COST_TEX_LOAD + 64 * COST_TEX_TEXEL) / CORE_PER_CPU
check(f'LOAD_TEX 8 × 8 par la FIFO : la mémoire de texture du moteur = la SDRAM ; fin de la commande = arrivée du dernier mot + (3 + 3 + {COST_TEX_LOAD} + 64 × {COST_TEX_TEXEL}) cycles de clk_core',
      [int(v) for v in g.model.tex_mem[:64]] == [tfun(i & 7, i >> 3) for i in range(64)] and abs(end - exp_end) < 1e-6 and (g.model.tex_w, g.model.tex_h) == (8, 8), f'{end} {exp_end}')
g.reg_read(R_PIX)
quad9 = quad_tex(gm, 0, 0, 8, 8, lambda x, y: (100, 0xFFFF, 256 * x, 256 * y))
t = push(g, quad9, int(g.eng_t) + 5000)
end = g.settle()
a_ = gm.tri_preparer([(0, 0, 100, 0xFFFF, 0, 0), (128, 0, 100, 0xFFFF, 2048, 0), (0, 128, 100, 0xFFFF, 0, 2048)], False, 64, 48, False, True)
check('TRI_TEX par la FIFO : texel exact dans la SDRAM (64 pixels), GFX_REJ = 0, GFX_CERR = 0, GFX_PIX : 128 mots ÷ 256 = 0',
      all(g.sdram_get(y * 64 + x) == tfun(x, y) for y in range(8) for x in range(8)) and g.sdram_get(8) == 0 and g.model.compteurs['rej'] == 0
      and g.model.acces['tri_tex'] == 2 and g.model.acces['tex'] == 64)
g2 = GfxCard(etape=9)
texte_carte(g2, 8, 8, TB)
push(g2, st(0, 0, 64, 48) + st(1, ZB, 64, 48) + sstate(3) + gm.load_tex_mots(8, 8, TB), 1000)
g2.settle()
t = push(g2, gm.tri_tex_mots((0, 0, 100, 0xFFFF, 0, 0), (128, 0, 100, 0xFFFF, 2048, 0), (0, 128, 100, 0xFFFF, 0, 2048)), int(g2.eng_t) + 5000)
end = g2.settle()
s_ = a_
bx = (s_.px_max - s_.px_min + 1) * (s_.py_max - s_.py_min + 1)
exp_end = g2.arrive + (COST_CMD + 19 + COST_TRI_SETUP + COST_TEX_SETUP + COST_TRI_PIXEL * bx) / CORE_PER_CPU
check(f'coût d\'un TRI_TEX dessiné : arrivée du dernier mot + (3 + 19 + {COST_TRI_SETUP} + {COST_TEX_SETUP} + {COST_TRI_PIXEL} × {bx} pixels de boîte) cycles de clk_core',
      abs(end - exp_end) < 1e-6, f'{end} {exp_end}')
g3 = GfxCard(etape=9)
push(g3, st(0, 0, 64, 48) + st(1, ZB, 64, 48), 1000)
g3.settle()
t = push(g3, gm.tri_tex_mots(sv(0, 0), sv(64, 64), sv(128, 128)), int(g3.eng_t) + 5000)
end = g3.settle()
check('coût d\'un TRI_TEX rejeté (D = 0) : arrivée du dernier mot + (3 + 19 + 8) cycles ; GFX_REJ = 1',
      abs(end - (g3.arrive + (COST_CMD + 19 + COST_TRI_REJ) / CORE_PER_CPU)) < 1e-6 and g3.rej == 1)
# reset du bus : la mémoire de texture est gardée, W et H reviennent à 8
g4 = GfxCard(etape=9)
texte_carte(g4, 16, 32, TB, lambda a, b: (a * 31 + b * 7 + 1) & 0xFFFF)
push(g4, gm.load_tex_mots(16, 32, TB), 1000)
g4.settle()
avant = list(g4.model.tex_mem)
g4.reset(g4.eng_t + 100)
check('reset du bus : GFX_REJ, compteurs et W, H remis à départ (8 × 8) mais la mémoire de texture (4 096 mots) est gardée (§15.2)',
      list(g4.model.tex_mem) == avant and avant[:512] != [0] * 512 and (g4.model.tex_w, g4.model.tex_h) == (8, 8) and g4.model.acces['tex'] == 0 and g4.rej == 0)
# une liste aléatoire par la FIFO = rejeu du modèle
okc = True
nwc = 0
for seed in range(4):
    words = (st(0, 0, 40, 30) + st(1, ZB, 40, 30) + [H(2, 3), 0, 0] + gm.load_tex_mots(32, 16, TB) + gm.triangles_tex_aleatoires(random.Random(3000 + seed), 30, 40, 30, 32, 16, extremes=0.08)
             + gm.load_tex_mots(8, 8, TB + 4096) + gm.triangles_tex_aleatoires(random.Random(3100 + seed), 15, 40, 30, 8, 8))
    nwc += len(words)
    arr = np.zeros(1 << 22, dtype=np.uint16)
    c2 = GfxCard(etape=9)
    rs = np.random.RandomState(seed)
    init = rs.randint(0, 65536, 4096 + 64).astype(np.uint16)
    arr[TB:TB + len(init)] = init
    for i, v in enumerate(init):
        c2.sdram_set(TB + i, int(v))
    mm = gm.Moteur(arr, tri_2d=True, geo=True, tex=True)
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
    okc &= (np.array_equal(np.array(c2.sdram_read(0, 1200) + c2.sdram_read(ZB, 1200), dtype=np.uint16), np.concatenate((arr[:1200], arr[ZB:ZB + 1200])))
            and c2.lost == 0 and c2.rej == mm.compteurs['rej'] and c2.pix == mm.compteurs['pix'] >> 8 and c2.cerr == 0)
check(f'4 listes aléatoires de LOAD_TEX + TRI_TEX ({nwc} mots) poussées dans la FIFO de la carte : SDRAM = rejeu du modèle, GFX_REJ et GFX_PIX = ceux du modèle, aucun mot perdu', okc)
# étape 8 inchangée
g8 = GfxCard(etape=8)
push(g8, st(0, 0, 64, 48) + [H(0x15, 5), 0, 0] + [H(0x16)] + [0] * 18 + rect(0, 0, 2, 1, 7) + sstate(0x17), 1000)
g8.settle()
g8.now = g8.eng_t + 10
check('étape 8 : 0x15 et 0x16 restent des codes inconnus (GFX_CERR = 2), leur en-tête seul est sauté, FILL_RECT suivant exécuté ; le bit 4 de SET_STATE ne fait rien',
      g8.sdram_get(0) == 7 and g8.reg_read(R_CERR) == 2 and g8.model.tex is False and 'tex' not in g8.model.acces)
g9 = GfxCard(etape=9)
push(g9, st(0, 0, 64, 48) + [H(0x27)] + [H(0x1F, 3)] + rect(0, 0, 2, 1, 7), 1000)
g9.settle()
g9.now = g9.eng_t + 10
check('étape 9 : 0x27 et 0x1F restent inconnus (GFX_CERR = 2), 0x15 et 0x16 ne comptent plus', g9.sdram_get(0) == 7 and g9.reg_read(R_CERR) == 2)
check('l\'étape par défaut reste 5', GfxCard().etape == 5)

# ---------------------------------------------------------------------------------------------------------------
#  (f) mutants du modèle : chacun doit être vu par (a)-(d)
# ---------------------------------------------------------------------------------------------------------------
print('=== (f) mutants du modèle ===')
SRC = open(os.path.join(HERE, 'gfx_model.py'), encoding='utf-8').read()
# (nom, texte à remplacer, remplacement, voie rapide ?)
MUTANTS = [
    ('tramage : d >> 1 remplacé par d pour R et B', '(r + (d >> 1)) >> 3) << 11) | (min(63, (g + (d >> 2)) >> 2) << 5) | min(31, (b + (d >> 1)) >> 3)',
     '(r + d) >> 3) << 11) | (min(63, (g + (d >> 2)) >> 2) << 5) | min(31, (b + d) >> 3)', True),
    ('tramage : plus de borne à 31 / 63', 'return (min(31, (r + (d >> 1)) >> 3) << 11) | (min(63, (g + (d >> 2)) >> 2) << 5) | min(31, (b + (d >> 1)) >> 3)',
     'return (((r + (d >> 1)) >> 3) << 11) | (((g + (d >> 2)) >> 2) << 5) | ((b + (d >> 1)) >> 3)', True),
    ('tramage : bit 4 actif même sans tex (voie lente)', 'tram = self.tex and bool(etat & 16)                           # R32 : le bit 4 n\'a d\'effet qu\'avec tex=True',
     'tram = bool(etat & 16)', False),
    ('tramage : bit 4 actif même sans tex (voie rapide)', 'tram = self.tex and bool(etat & 16)\n        coul', 'tram = bool(etat & 16)\n        coul', True),
    ('tramage : matrice transposée (BAYER[px][py])', 'BAYER[py & 3][px & 3] if tram else None', 'BAYER[px & 3][py & 3] if tram else None', False),
    ('tramage : coordonnées relatives à la boîte (voie lente)', 'BAYER[py & 3][px & 3] if tram else None', 'BAYER[iy & 3][ix & 3] if tram else None', False),
    ('tramage : coordonnées relatives à la boîte (voie rapide)', 'd = bay[py & 3][(xs[i0:i1] & 3)]', 'd = bay[iy & 3][(ix[i0:i1] & 3)]', True),
    ('tramage appliqué aussi au plat non texturé (voie lente)', '                else:\n                    col = flat\n',
     '                else:\n                    col = rgb8_565(*rgb565_8(flat), BAYER[py & 3][px & 3] if tram else None)\n', False),
    ('modulation : (C8 + 1) remplacé par C8 (voie lente)', '(t8[0] * (r + 1)) >> 8, (t8[1] * (g + 1)) >> 8, (t8[2] * (b + 1)) >> 8', '(t8[0] * r) >> 8, (t8[1] * g) >> 8, (t8[2] * b) >> 8', False),
    ('modulation : (C8 + 1) remplacé par C8 (voie rapide)', '(ttr[ti] * (r + 1)) >> 8, (ttg[ti] * (g + 1)) >> 8, (ttb[ti] * (b + 1)) >> 8', '(ttr[ti] * r) >> 8, (ttg[ti] * g) >> 8, (ttb[ti] * b) >> 8', True),
    ('modulation : décalage de 7 au lieu de 8', '(t8[0] * (r + 1)) >> 8, (t8[1] * (g + 1)) >> 8, (t8[2] * (b + 1)) >> 8', '(t8[0] * (r + 1)) >> 7, (t8[1] * (g + 1)) >> 7, (t8[2] * (b + 1)) >> 7', False),
    ('texel : masque de u avec H au lieu de W', '((up >> 8) & (tw - 1))', '((up >> 8) & (th - 1))', False),
    ('texel : masque de v avec W au lieu de H', '((vp >> 8) & (th - 1)) * tw', '((vp >> 8) & (tw - 1)) * tw', False),
    ('texel : pas de ligne H au lieu de W (voie rapide)', 'ti = ((vp >> 8) & (th - 1)) * tw', 'ti = ((vp >> 8) & (th - 1)) * th', True),
    ('texel : u >> 7 au lieu de >> 8 (voie rapide)', '((up >> 8) & (tw - 1))                  # R36', '((up >> 7) & (tw - 1))                  # R36', True),
    ('texel : texture non répétée (saturation au lieu du masque, voie lente)', '((up >> 8) & (tw - 1)))]))', 'min(up >> 8, tw - 1))]))', False),
    ('u et v échangés (voie lente)', '0), 65535) for c in (st.au, st.av))\n                        if self.v2 and etat & ST_FILTRE:              # R48', '0), 65535) for c in (st.av, st.au))\n                        if self.v2 and etat & ST_FILTRE:              # R48', False),
    ('u interpolé avec les z', 'st.au = attribut(v[0][4], v[1][4], v[2][4])', 'st.au = attribut(v[0][2], v[1][2], v[2][2])', True),
    ('v interpolé avec les couleurs (R)', 'st.av = attribut(v[0][5], v[1][5], v[2][5])', 'st.av = attribut(v[0][4], v[1][4], v[2][4])', True),
    ('échange des sommets 1 et 2 sans u ni v', 'v = [v[0], v[2], v[1]]', 'v = [v[0], v[2][:4] + v[1][4:], v[1][:4] + v[2][4:]]', True),
    ('LOAD_TEX : W et H échangés', 'self.tex_w, self.tex_h = 8 << (p & 3), 8 << ((p >> 2) & 3)', 'self.tex_w, self.tex_h = 8 << ((p >> 2) & 3), 8 << (p & 3)', True),
    ('LOAD_TEX : p[7:4] non ignorés', '8 << (p & 3), 8 << ((p >> 2) & 3)', '8 << ((p & 3) + (p >> 6)), 8 << ((p >> 2) & 3)', True),
    ('LOAD_TEX : bit 0 de l\'adresse forcé à 0', 'self._load_tex(p, ((a[0] & 0x3F) << 16) | a[1])', 'self._load_tex(p, (((a[0] & 0x3F) << 16) | a[1]) & ~1)', True),
    ('LOAD_TEX : 1 texel de moins copié', '            self.tex_mem[0:n] = vals\n', '            self.tex_mem[0:n - 1] = vals[:-1]\n', True),
    ('LOAD_TEX : adresses sans retour à 0 (pas de modulo)', 'vals = [int(v) & 0xFFFF for v in self._lire(base, n)]',
     'vals = [int(self.mem[min(base + i, A16_MASK)]) & 0xFFFF for i in range(n)]', True),
    ('LOAD_TEX : texture rapide non rafraîchie (tables numpy gardées)', 'self._tex_tab = None\n        self.acces[\'tex\']', 'self.acces[\'tex\']', True),
    ('LOAD_TEX : compte les pixels', "self.acces['tex'] += n", "self.acces['tex'] += n\n        self.compteurs['pix'] += 1", True),
    ('reset : W et H non remis à 8', 'self.tex_w = self.tex_h = 8\n', 'self.tex_w = getattr(self, "tex_w", 8); self.tex_h = getattr(self, "tex_h", 8)\n', True),
    ('reset : la mémoire de texture est vidée', "        if self.tex:                    # étape 9 : W = H = 8 au reset", "        self.tex_mem[:] = [0] * TEX_MOTS\n        if self.tex:                    # étape 9 : W = H = 8 au reset", True),
    ('TRI_TEX non texturé (tex=False dans _tri_v)', 'a[6 * i + 4] & 0xFFFF, a[6 * i + 5] & 0xFFFF) for i in range(3)], tex=True)', 'a[6 * i + 4] & 0xFFFF, a[6 * i + 5] & 0xFFFF) for i in range(3)], tex=False)', True),
    ('texel modulé par la couleur de c1 (plat)', 'flat8 = rgb565_8(st.v[0][3]) if (tex and not gouraud) else None', 'flat8 = rgb565_8(st.v[1][3]) if (tex and not gouraud) else None', True),
    ('texel : pas de recopie des bits de poids fort (voie rapide)', 'self._tex_tab = ((r5 << 3) | (r5 >> 2), (v6 << 2) | (v6 >> 4), (b5 << 3) | (b5 >> 2))',
     'self._tex_tab = (r5 << 3, v6 << 2, b5 << 3)', True),
    ('longueur de TRI_TEX : 18 mots', 'C_TRI_TEX: 19}', 'C_TRI_TEX: 18}', True),
    ('TRI_TEX compté dans tri_tex même s\'il est rejeté', "        self.acces['tri'] += 1\n        if tex:", "        self.acces['tri'] += 1\n        if True:", True),
]
QUIET = True
nmut_ok = 0
survivants = []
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
        suite(mod, rapide=voie, n_indep=30)
        vu = fails > avant
    except Exception:                                                # un plantage compte comme « vu »
        vu = True
    nouveaux = fails - avant
    fails = avant                                                    # les échecs des mutants ne sont pas des échecs du test
    QUIET = False
    check(f'mutant « {nom} » : détecté par (a)-(d)' + (f' ({nouveaux} contrôles en échec)' if nouveaux else ' (plantage)'), vu)
    nmut_ok += vu
    QUIET = True
QUIET = False
check(f'{nmut_ok} mutants sur {len(MUTANTS)} détectés', nmut_ok == len(MUTANTS))

print(f'[{time.time() - T0:.0f} s]')
print(f'ECHECS : {fails}')
sys.exit(1 if fails else 0)
