#!/usr/bin/env python3
"""Rapport 04 §2 (Irchystem) : la commande LINE_V (0x1F, 2 mots) dans le modèle (outils/gfx_model.py, Moteur(ligne_v=True)), dans la carte émulée
(outils/gfx_card.py, GfxCard(etape=10)) et dans le cœur en C (outils/im1rapide.py, GfxCardRapide).

  (a) sans ligne_v rien ne change : 0x1F reste un code INCONNU (cerr + 1, en-tête seul sauté, le 2e mot est lu comme une commande), les clés de
      `compteurs` et `acces` sont celles d'avant, les listes aléatoires par défaut sont celles d'avant (empreintes) ;
  (b) cas faits à la main (commentaires : les chiffres) : deux lignes, i2 = i1, i0 = i1 (un point), i2 ≠ i1 (couleur de i1), sommets derrière /
      hors format / jamais écrits, un rejet par LIGNE (l'autre ligne de la commande est tracée), GFX_REJ et GFX_PIX, les quatre bords de la cible,
      la position xs >> 4 (décalage arithmétique : valeurs négatives et impaires), SET_STATE ignoré (aucune lecture, rien d'écrit hors de la cible),
      commande coupée en deux envois, indices 0 et 255 ;
  (c) des listes aléatoires (gfx_model.liste_aleatoire(ligne_v=True)) : le modèle = le modèle de l'étape 9 alimenté par des LINE que le TEST
      calcule d'après le cache (même SDRAM, mêmes compteurs) ; la carte (étape 10) = le modèle ; la carte rapide = la carte de référence (SDRAM,
      GFX_PIX, GFX_REJ, GFX_CERR, temps du moteur) ;
  (d) la carte : GFX_ID inchangé (0x6F01), GFX_STAT[12] = 1 (0x1000) à partir de l'étape 10 et 0 avant, les autres bits inchangés ; le bit 11 (late_flag de la
      vraie carte, jamais à 1 dans l'émulateur) n'est PAS touché par l'annonce ni par LINE_V ; LINE_V par la FIFO,
      GFX_REJ / GFX_PIX / GFX_CERR, l'estimation du temps, le reset du bus (le cache redevient invalide), une carte de l'étape 9 saute 0x1F ;
      GFX_STAT[12] lu par un programme sur le cœur de référence ET sur le cœur en C ;
  (e) mutants du modèle : chacun doit être vu par (b) ou (c).
Lancer : python3 outils/test_gfx_ligne_v_emu.py      (dernière ligne : « ECHECS : 0 »)
Il faut numpy (PATH du venv).
"""
import hashlib
import os
import random
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..')
sys.path.insert(0, HERE)
import numpy as np
import gfx_model as gm
import gfx_card
from gfx_card import (GfxCard, CORE_PER_CPU, COST_CMD, COST_LINE_STEP, COST_LINE_WRITE, COST_LV_CMD, COST_LV_LINE, COST_LV_REJ, COST_LV_REJ1, R_REJ, R_PIX,
                      R_CERR, R_STAT)

fails = 0
QUIET = False
T0 = time.time()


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


SV, SM, VX, LV = gm.set_view_mots, gm.set_matrix_mots, gm.vertex_mots, gm.line_v_mots
ID = [16384, 0, 0, 0, 16384, 0, 0, 0, 16384]
ROUGE, VERT, BLEU, JAUNE, BLANC = 0xF800, 0x07E0, 0x001F, 0xFFE0, 0xFFFF
W, HH = 16, 12                                 # la cible des cas à la main
CX, CY = 8, 6                                  # le sommet (x, y, 0) tombe sur le pixel (CX + x, CY − y) : f = 256, ze = 256


def cadre(w=W, h=HH, etat=0x0F, base=0, zbase=0x4000):
    """Cible couleur (base, w, h), plan Z, état, vue centrée (cx = 16 × CX, cy = 16 × CY, f = 256, K = 256, NEAR = 1), matrice identité
    et translation (0, 0, 256) : xe = x, ye = y, ze = 256 → xs = cx + 16 x, ys = cy − 16 y (un sommet (x, y, 0) tombe sur le pixel (CX + x, CY − y))."""
    return (st(0, base, w, h) + st(1, zbase, w, h) + sstate(etat) + SV(16 * CX, 16 * CY, 256, 256, 1) + SM(ID, [0, 0, 256]))


# =====================================================================================================================
#  Une référence INDÉPENDANTE du trait (Bresenham classique) et de la position d'un sommet (fractions exactes)
# =====================================================================================================================
def trait(x0, y0, x1, y1):
    """Pixels de la ligne de (x0, y0) à (x1, y1) (Bresenham classique : on avance sur x quand l'erreur double le permet, puis sur y)."""
    pts = []
    dx, dy = abs(x1 - x0), -abs(y1 - y0)
    sx, sy = (1 if x0 < x1 else -1), (1 if y0 < y1 else -1)
    err = dx + dy
    x, y = x0, y0
    while True:
        pts.append((x, y))
        if (x, y) == (x1, y1):
            return pts
        e2 = 2 * err
        if e2 >= dy:
            err += dy
            x += sx
        if e2 <= dx:
            err += dx
            y += sy


def image_ref(w, h, lignes, fond=0):
    """Image de référence : `lignes` = suite de (x0, y0, x1, y1, couleur) en pixels, dans l'ordre ; rend (image h × w, pixels écrits)."""
    img = np.full((h, w), fond, dtype=np.uint16)
    n = 0
    for (x0, y0, x1, y1, c) in lignes:
        for (x, y) in trait(x0, y0, x1, y1):
            if 0 <= x < w and 0 <= y < h:
                img[y, x] = c
                n += 1
    return img, n


def mk(etat=0x0F, w=W, h=HH, **kw):
    arr = np.zeros(1 << 22, dtype=np.uint16)
    m = gm.Moteur(arr, ligne_v=True, **kw)
    m.execute(cadre(w, h, etat))
    return arr, m


def vue_pixels(arr, w=W, h=HH, base=0):
    return arr[base:base + w * h].reshape(h, w)


def px(x, y):
    """Le sommet (x, y, 0) de cadre() : coordonnées du pixel à l'écran."""
    return (CX + x, CY - y)


# =====================================================================================================================
#  (b) et (c) : une suite de contrôles, rejouée sur le modèle et sur ses mutants
# =====================================================================================================================
def ref_traduit(mots, **kw):
    """Exécute `mots` (liste COMPLÈTE de commandes avec LINE_V) sur le modèle de l'étape 9 (sans ligne_v), en remplaçant chaque LINE_V par les LINE
    que le TEST en déduit du cache (xs >> 4, ys >> 4, couleur du premier sommet). Rend (mémoire, moteur, nombre de lignes rejetées)."""
    arr = np.zeros(1 << 22, dtype=np.uint16)
    r = gm.Moteur(arr, geo=True, **kw)
    rej = 0
    i = 0
    while i < len(mots):
        code = mots[i] >> 8
        n = gm.LONGUEURS_LV.get(code, 1)
        seg = mots[i:i + n]
        if code == 0x1F:
            i0, i1, i2 = seg[0] & 255, seg[1] >> 8, seg[1] & 255
            for a, b in ((i0, i1),) if i1 == i2 else ((i0, i1), (i1, i2)):
                ea, eb = r.cache[a], r.cache[b]
                if ea[4] == 0 and eb[4] == 0:
                    r.execute([H(4), ea[0] >> 4 & 0xFFFF, ea[1] >> 4 & 0xFFFF, eb[0] >> 4 & 0xFFFF, eb[1] >> 4 & 0xFFFF, ea[3]])
                else:
                    rej += 1
        else:
            r.execute(seg)
        i += n
    return arr, r, rej


def suite(Moteur, verbeux=True):
    """Les contrôles (b) et (c) sur la classe `Moteur` ; rend le nombre d'échecs (les mutants doivent en avoir au moins un)."""
    global QUIET, fails
    avant, QUIET = QUIET, not verbeux
    f0 = fails
    ctor = lambda arr, **kw: Moteur(arr, ligne_v=True, **kw)

    def monte(etat=0x0F, w=W, h=HH, trace=False):
        arr = np.zeros(1 << 22, dtype=np.uint16)
        m = ctor(arr)
        m.execute(cadre(w, h, etat))
        return arr, m

    # ---- deux lignes : i0 → i1 de la couleur de i0, puis i1 → i2 de la couleur de i1 ----
    # V0 = (−4, −3) rouge → pixel (4, 9) ; V1 = (4, −3) vert → (12, 9) ; V2 = (4, 3) bleu → (12, 3)
    arr, m = monte()
    m.execute(VX(0, -4, -3, 0, ROUGE) + VX(1, 4, -3, 0, VERT) + VX(2, 4, 3, 0, BLEU) + LV(0, 1, 2))
    attendu, n = image_ref(W, HH, [(4, 9, 12, 9, ROUGE), (12, 9, 12, 3, VERT)])
    check('(b) LINE_V 0 1 2 : ligne rouge de V0 à V1, puis ligne VERTE (couleur de V1) de V1 à V2 ; le pixel de V1 est vert (écrit en dernier)',
          (vue_pixels(arr) == attendu).all() and n == 9 + 7, str(np.argwhere(vue_pixels(arr) != attendu)[:4]))
    check('(b) GFX_PIX du modèle = 16 pixels écrits (9 + 7 : V1 écrit deux fois), REJ = 0, CERR = 0, 2 lignes tracées',
          m.compteurs['pix'] == 16 and m.compteurs['rej'] == 0 and m.compteurs['cerr'] == 0 and m.acces.get('lv') == 2 and m.acces.get('lv_court') == 0, str(m.compteurs))
    check('(b) le plan Z n\'est ni lu ni écrit : tout hors de la cible reste à 0 (SET_STATE 0x0F : test Z et Gouraud sans effet)',
          int(arr[W * HH:].sum()) == 0 and not arr[W * HH:].any())

    # ---- i2 = i1 : une seule ligne ----
    arr, m = monte()
    m.execute(VX(0, -4, -3, 0, ROUGE) + VX(1, 4, -3, 0, VERT) + VX(2, 4, 3, 0, BLEU) + LV(0, 1, 1))
    attendu, n = image_ref(W, HH, [(4, 9, 12, 9, ROUGE)])
    check('(b) LINE_V 0 1 1 : une seule ligne (i2 = i1), 9 pixels', (vue_pixels(arr) == attendu).all() and m.compteurs['pix'] == 9 and m.acces['lv'] == 1)

    # ---- i0 = i1 : un point ; i0 = i1 ≠ i2 : un point puis une ligne ----
    arr, m = monte()
    m.execute(VX(5, 3, 2, 0, JAUNE) + VX(6, -3, -2, 0, BLANC) + LV(5, 5, 5))
    attendu, n = image_ref(W, HH, [(*px(3, 2), *px(3, 2), JAUNE)])
    check('(b) LINE_V 5 5 5 : un point (1 pixel, couleur de V5)', (vue_pixels(arr) == attendu).all() and m.compteurs['pix'] == 1 and m.acces['lv'] == 1)
    arr, m = monte()
    m.execute(VX(5, 3, 2, 0, JAUNE) + VX(6, -3, -2, 0, BLANC) + LV(5, 5, 6))
    attendu, n = image_ref(W, HH, [(*px(3, 2), *px(3, 2), JAUNE), (*px(3, 2), *px(-3, -2), JAUNE)])
    check('(b) LINE_V 5 5 6 : un point, puis la ligne V5 → V6 de la couleur de V5 (= i1)', (vue_pixels(arr) == attendu).all() and m.acces['lv'] == 2, '')

    # ---- rejets : derrière la caméra, hors format S12.4, jamais écrit ----
    arr, m = monte()
    m.execute(VX(0, -4, -3, 0, ROUGE) + VX(1, 4, -3, 0, VERT) + VX(2, 0, 0, -1000, BLEU) + VX(3, 2100, 0, 0, BLEU))      # 2 derrière ; 3 hors format (xs = 128 + 33 600 > 32 767)
    check('(b) la table du cache : V2 derrière (flag 1), V3 hors format (flag 2), V200 jamais écrit (flag 1)',
          m.cache[2][4] == 1 and m.cache[3][4] == 2 and m.cache[200][4] == 1 and m.cache[0][4] == 0)
    L01 = (4, 9, 12, 9, ROUGE)                  # V0 → V1 : de (4, 9) à (12, 9), couleur de V0
    for (i0, i1, i2, rej, lignes, nom) in ((0, 2, 1, 2, [], 'V2 derrière : les deux lignes (0 → 2 et 2 → 1) sont rejetées'),
                                           (0, 3, 1, 2, [], 'V3 hors format : les deux lignes rejetées'),
                                           (0, 200, 200, 1, [], 'V200 jamais écrit, i2 = i1 : une seule ligne, rejetée'),
                                           (0, 1, 2, 1, [L01], 'V0 → V1 tracée, V1 → V2 (derrière) rejetée : un rejet PAR LIGNE'),
                                           (2, 0, 1, 1, [L01], 'V2 → V0 rejetée, V0 → V1 tracée (couleur de V0)'),
                                           (2, 2, 2, 1, [], 'V2 → V2 : rejet (un sommet invalide n\'est pas un point)'),
                                           (3, 1, 3, 2, [], 'V3 → V1 et V1 → V3 : deux rejets')):
        arr, m = monte()
        m.execute(VX(0, -4, -3, 0, ROUGE) + VX(1, 4, -3, 0, VERT) + VX(2, 0, 0, -1000, BLEU) + VX(3, 2100, 0, 0, BLEU))
        r0 = m.compteurs['rej']
        m.execute(LV(i0, i1, i2))
        attendu, n = image_ref(W, HH, lignes)
        check(f'(b) rejet : LINE_V {i0} {i1} {i2} : {nom} (GFX_REJ + {rej}, {len(lignes)} ligne tracée)',
              m.compteurs['rej'] - r0 == rej and m.acces.get('lv', 0) == len(lignes) and (vue_pixels(arr) == attendu).all() and m.compteurs['cerr'] == 0
              and m.compteurs['pix'] == n and m.acces['lv_court'] == rej, f"rej {m.compteurs['rej'] - r0} lv {m.acces.get('lv')}")
    # plan proche : ze ≤ NEAR est derrière (R25) : ze = 1 rejeté, ze = 2 accepté (tz = 0)
    arr, m = monte()
    m.execute(SM(ID, [0, 0, 0]) + SV(16 * CX, 16 * CY, 4, 256, 1) + VX(0, 0, 0, 1, ROUGE) + VX(1, 0, 0, 2, VERT) + VX(2, 1, 0, 2, BLEU) + LV(1, 2, 2) + LV(0, 1, 1))
    check('(b) plan proche : un sommet à ze = NEAR (= 1) est rejeté, un sommet à ze = 2 est accepté (GFX_REJ = 1, 1 ligne tracée)',
          m.compteurs['rej'] == 1 and m.acces['lv'] == 1 and m.cache[0][4] == 1 and m.cache[1][4] == 0)

    # ---- les quatre bords de la cible : le tracé continue hors de la cible, seuls les pixels dedans sont écrits ----
    cas = [(-30, 0, 30, 0), (0, 40, 0, -40), (-20, -9, 20, 9), (-7, 5, 9, -7), (2, 2, 40, 2), (2, 2, -40, 2), (2, 2, 2, 40), (2, 2, 2, -40),
           (0, 5, 0, 7), (-8, -6, 7, 5), (-9, -7, 8, 6), (1000, 1000, -1000, -1000), (100, 3, 200, 3), (-200, -3, -100, -3), (5, 90, 5, 100)]
    ok = True
    pas_ok = True
    for (x0, y0, x1, y1) in cas:
        arr, m = monte()
        m.execute(VX(0, x0, y0, 0, ROUGE) + VX(1, x1, y1, 0, VERT) + LV(0, 1, 1))
        a, b = px(x0, y0), px(x1, y1)
        attendu, n = image_ref(W, HH, [(*a, *b, ROUGE)])
        ok = ok and (vue_pixels(arr) == attendu).all() and m.compteurs['pix'] == n and m.acces['lv'] == 1 and m.compteurs['rej'] == 0
        pas_ok = pas_ok and m.acces['pas'] == len(trait(*a, *b))
    check(f'(b) {len(cas)} lignes qui sortent par chacun des 4 bords, entièrement dehors ou passant au-dessus de la cible : mêmes pixels que le Bresenham de référence', ok)
    check('(b) le tracé compte TOUS les pas (même hors de la cible : estimation du temps) = les pas du Bresenham de référence', pas_ok)

    # ---- la position d'un sommet : le pixel qui le contient, xs >> 4 (décalage arithmétique de la valeur S12.4) ----
    ok = True
    for xs, ys in ((0, 0), (15, 15), (16, 16), (-1, -1), (-16, -16), (-17, -17), (31, -31), (-33, 33), (32767, -32768), (-32768, 32767), (8, -8), (-8, 8)):
        arr, m = monte(w=64, h=64)
        m.cache[0] = (xs, ys, 0, ROUGE, 0)
        m.execute(st(0, 0, 64, 64) + LV(0, 0, 0))
        px_, py_ = xs // 16, ys // 16               # ⌊xs / 16⌋ : l'arrondi vers −∞ (le pixel qui CONTIENT le point)
        img = arr[:64 * 64].reshape(64, 64)
        ok = ok and m.compteurs['pix'] == (1 if 0 <= px_ < 64 and 0 <= py_ < 64 else 0)
        if 0 <= px_ < 64 and 0 <= py_ < 64:
            ok = ok and img[py_, px_] == ROUGE and int((img != 0).sum()) == 1
    check('(b) position = pixel qui contient le sommet : xs >> 4 arrondit vers −∞ (−1 → pixel −1, 15 → 0, 16 → 1, −17 → −2, bornes 16 bits)', ok)
    arr, m = monte(w=64, h=64)
    m.execute(sstate(0x0F) + SV(16 * 20, 16 * 20, 256, 256, 1) + VX(0, 0, 0, 0, ROUGE) + VX(1, 3, 0, 0, VERT) + LV(0, 1, 1))
    check('(b) un vrai sommet au centre de la vue (cx = 320/16 = 20 pixels) : pixel (20, 20)', m.cache[0][:2] == (320, 320) and arr[20 * 64 + 20] == ROUGE)

    # ---- SET_STATE ignoré : aucune lecture, aucune écriture en dehors de la cible, mêmes pixels pour tous les états ----
    ref_img = None
    ok = True
    for etat in (0x00, 0x01, 0x03, 0x0F, 0x1F, 0x3F, 0x20, 0x08, 0x04):
        arr, m = monte(etat=etat)
        m.execute(VX(0, -4, -3, 0, ROUGE) + VX(1, 4, -3, 0, VERT) + VX(2, 4, 3, 0, BLEU) + LV(0, 1, 2) + LV(2, 0, 0))
        img = vue_pixels(arr).copy()
        ok = ok and not arr[W * HH:].any() and (ref_img is None or (img == ref_img).all())
        ref_img = img
    check('(b) SET_STATE ignoré (9 états : test Z, Gouraud, faces arrière, tramage, transparence) : même image, plan Z intact', ok)

    # ---- commande coupée en deux envois, deux commandes de suite ----
    arr, m = monte()
    m.execute(VX(0, -4, -3, 0, ROUGE) + VX(1, 4, -3, 0, VERT) + VX(2, 4, 3, 0, BLEU))
    m.execute([H(0x1F, 0)])
    check('(b) 0x1F coupé après son en-tête : rien n\'est exécuté, rien n\'est compté comme erreur', m.compteurs['pix'] == 0 and m.compteurs['cerr'] == 0 and m.acces['lv'] == 0)
    m.execute([(1 << 8) | 2])
    check('(b) le 2e mot arrive : la commande s\'exécute (2 lignes)', m.compteurs['pix'] == 16 and m.acces['lv'] == 2)
    arr, m = monte()
    m.execute(VX(0, -4, -3, 0, ROUGE) + VX(1, 4, -3, 0, VERT) + VX(2, 4, 3, 0, BLEU) + LV(0, 1, 2) + LV(1, 2, 0) + LV(2, 0, 2))
    attendu, n = image_ref(W, HH, [(4, 9, 12, 9, ROUGE), (12, 9, 12, 3, VERT), (12, 9, 12, 3, VERT), (12, 3, 4, 9, BLEU), (12, 3, 4, 9, BLEU), (4, 9, 12, 3, ROUGE)])
    check('(b) trois LINE_V de suite (LINE_V 2 0 2 : 2 → 0 bleue puis 0 → 2 rouge) : le dernier tracé gagne', (vue_pixels(arr) == attendu).all() and m.acces['lv'] == 6)

    # ---- indices extrêmes : 0 et 255 ----
    arr, m = monte()
    m.execute(VX(255, -4, -3, 0, ROUGE) + VX(0, 4, 3, 0, VERT) + LV(255, 0, 255))
    attendu, n = image_ref(W, HH, [(4, 9, 12, 3, ROUGE), (12, 3, 4, 9, VERT)])
    check('(b) indices 255 et 0 (8 bits de p et de chaque octet du 2e mot)', (vue_pixels(arr) == attendu).all() and m.acces['lv'] == 2)

    # ---- p[7:0] du 1er mot = i0 en entier, et le 2e mot = {i1, i2} : i1 = poids fort ----
    check('(b) mots : line_v_mots(3, 0x12, 0x34) = [0x1F03, 0x1234]', LV(3, 0x12, 0x34) == [0x1F03, 0x1234])

    # ---- (c) des listes aléatoires : comparaison avec le modèle de l'étape 9 + des LINE déduites du cache ----
    surf = [(0, 64, 48), (0x4000, 64, 48), (0x8000, 32, 32)]
    n_lv = n_rej = 0
    ok = True
    info = ''
    for seed in range(40 if verbeux else 25):
        rng = random.Random(100 + seed)
        mots = gm.liste_aleatoire(rng, 120, surf, avec_swap=False, avec_vbl=False, ligne_v=True, extremes=0.02 if seed % 3 == 0 else 0.0, transp=(seed % 2 == 0),
                                  tex=(seed % 4 == 0))
        kw = dict(tex=(seed % 4 == 0), transp=(seed % 2 == 0))
        a1 = np.zeros(1 << 22, dtype=np.uint16)
        m1 = Moteur(a1, ligne_v=True, geo=True, **kw)
        for i in range(0, len(mots), 7):                     # envoi par morceaux de 7 mots : les commandes sont coupées n'importe où
            m1.execute(mots[i:i + 7])
        a2, r2, rej2 = ref_traduit(mots, **kw)
        n_lv += m1.acces.get('lv', 0) + m1.acces.get('lv_court', 0)
        n_rej += m1.acces.get('lv_court', 0)
        same = (a1 == a2).all() and m1.compteurs['pix'] == r2.compteurs['pix'] and m1.compteurs['cerr'] == r2.compteurs['cerr'] \
            and m1.compteurs['rej'] == r2.compteurs['rej'] + rej2 and m1.acces['pas'] == r2.acces['pas']
        if not same and ok:
            info = f"seed {seed}: pix {m1.compteurs['pix']} {r2.compteurs['pix']} rej {m1.compteurs['rej']} {r2.compteurs['rej'] + rej2} cerr {m1.compteurs['cerr']} {r2.compteurs['cerr']}"
        ok = ok and same
    check(f'(c) 40 listes aléatoires (LINE_V, sommets, matrices, vues, + toutes les autres commandes) : même SDRAM, GFX_PIX, GFX_REJ, GFX_CERR et pas de tracé que le modèle de l\'étape 9 '
          f'alimenté par des LINE déduites du cache ({n_lv} lignes dont {n_rej} rejetées)', ok and n_lv > 200 and n_rej > 20, info + f' {n_lv} {n_rej}')
    nb = fails - f0
    if not verbeux:
        fails = f0
    QUIET = avant
    return nb


# =====================================================================================================================
#  (a) sans ligne_v, rien ne change
# =====================================================================================================================
def test_inchange():
    arr = np.zeros(1 << 22, dtype=np.uint16)
    CLES = {5: ({'cerr', 'pix'}, {'rafales', 'mots', 'pas'}),
            6: ({'cerr', 'pix', 'rej'}, {'rafales', 'mots', 'pas', 'tri', 'tri_court', 'boite'}),
            7: ({'cerr', 'pix', 'rej'}, {'rafales', 'mots', 'pas', 'tri', 'tri_court', 'boite', 'vtx', 'vtx_court'}),
            9: ({'cerr', 'pix', 'rej'}, {'rafales', 'mots', 'pas', 'tri', 'tri_court', 'boite', 'vtx', 'vtx_court', 'tex', 'tri_tex', 'trav'})}
    for etape, kw in ((5, {}), (6, dict(tri_2d=True)), (7, dict(geo=True)), (9, dict(geo=True, tex=True, transp=True))):
        m = gm.Moteur(arr, **kw)
        c, a = CLES[etape]
        check(f'(a) Moteur de l\'étape {etape} sans ligne_v : mêmes clés de compteurs et d\'acces qu\'avant (aucune clé « lv »)', set(m.compteurs) == c and set(m.acces) == a and not m.ligne_v)
    m = gm.Moteur(arr, geo=True, tex=True, transp=True)
    check('(a) sans ligne_v : 0x1F absent de la table des longueurs (LONGUEURS, LONGUEURS_TEX inchangées)', 0x1F not in m.longueurs and 0x1F not in gm.LONGUEURS and 0x1F not in gm.LONGUEURS_TEX
          and gm.LONGUEURS_LV[0x1F] == 2 and {k: v for k, v in gm.LONGUEURS_LV.items() if k != 0x1F} == gm.LONGUEURS_TEX)
    m.execute(cadre() + [H(0x1F, 3), 0x0000])
    c0 = m.compteurs['cerr']
    check('(a) sans ligne_v : [0x1F03, 0x0000] = un code inconnu (cerr + 1, en-tête seul sauté), puis le 2e mot est lu comme un NOP', c0 == 1)
    m.execute([H(0x1F, 3), 0x1800])
    check('(a) sans ligne_v : [0x1F03, 0x1800] = deux codes inconnus (le 2e mot est lu comme une commande : c\'est le piège du rapport 04 §2)', m.compteurs['cerr'] == c0 + 2)
    m2 = gm.Moteur(arr, geo=True, tex=True, transp=True, ligne_v=True)
    check('(a) avec ligne_v : clés = celles de l\'étape 9 + lv, lv_court ; ligne_v impose geo', set(m2.acces) == CLES[9][1] | {'lv', 'lv_court'} and m2.geo and m2.tri_2d and m2.longueurs[0x1F] == 2)
    m3 = gm.Moteur(arr, ligne_v=True)
    check('(a) ligne_v seul : geo implicite (VERTEX, SET_VIEW connus), pas de texture (0x15, 0x16 restent inconnus)', m3.geo and 0x15 not in m3.longueurs and 0x16 not in m3.longueurs)

    # les listes aléatoires par défaut : les mêmes suites qu'avant la 10e étape (empreintes calculées avec la version précédente de gfx_model.py)
    surf = [(0, 64, 48), (0x4000, 64, 48), (0x8000, 32, 32)]
    emp = lambda w: hashlib.sha256(repr(w).encode()).hexdigest()[:16]
    for kw, h in ((dict(), '372a4941d0ad85e2'), (dict(tex=True), '552b474de7698a9c'), (dict(avec_tex=True), 'ca93cf1fd21bc016'),
                  (dict(transp=True, tex=True), '11f19d433215e983'), (dict(extremes=0.0, avec_swap=False), '23e3d5cd781c8ed7')):
        w = gm.liste_aleatoire(random.Random(3), 300, surf, **kw)
        check(f'(a) liste_aleatoire(graine 3, 300 commandes, {kw}) : la suite d\'avant (empreinte {h})', emp(w) == h, emp(w))
    w = gm.liste_aleatoire(random.Random(3), 300, surf, ligne_v=True)
    check('(a) liste_aleatoire(ligne_v=True) contient des LINE_V et aucun 0x1F « inconnu » ; sans ligne_v : plus rien ne change (empreinte ci-dessus)',
          any((w[i] >> 8) == 0x1F for i in range(len(w))) and gm.liste_aleatoire(random.Random(3), 300, surf, ligne_v=False) == gm.liste_aleatoire(random.Random(3), 300, surf))

    # 0x17 (réservé à CALL par le rapport 17 §5) reste un code INCONNU, avec ligne_v comme sans : en-tête seul sauté, le 2e mot est lu comme une commande
    check('(a) avec ligne_v : 0x17 n\'est PAS dans la table des longueurs (inconnu), 0x1F y est', 0x17 not in m2.longueurs and 0x17 not in gm.LONGUEURS_LV and m2.longueurs[0x1F] == 2)
    m2.compteurs['cerr'] = 0
    m2.execute(cadre() + [H(0x17, 3), 0x1800])
    check('(a) avec ligne_v : [0x1703, 0x1800] = deux codes inconnus (cerr + 2), aucune ligne tracée ni rejetée (le piège du 2e mot)',
          m2.compteurs['cerr'] == 2 and m2.acces['lv'] == 0 and m2.acces['lv_court'] == 0 and m2.compteurs['rej'] == 0 and m2.compteurs['pix'] == 0)
    inconnus = set()
    for g in range(80):                 # codes inconnus tirés : en-têtes (mot >> 8) hors des codes connus, vus par la lecture de la liste avec la table des longueurs
        w = gm.liste_aleatoire(random.Random(g), 300, surf, ligne_v=True, avec_tex=True)
        i = 0
        while i < len(w):
            c = w[i] >> 8
            n = m2.longueurs.get(c)
            if n is None:
                inconnus.add(c)
            i += n or 1
    check('(a) liste_aleatoire(ligne_v=True) : 0x17 est tiré comme code inconnu, 0x1F ne l\'est jamais (il est lu comme une LINE_V de 2 mots)',
          0x17 in inconnus and 0x1F not in inconnus and all(c >= 0x0A for c in inconnus), str(sorted(inconnus)))


# =====================================================================================================================
#  (d) la carte
# =====================================================================================================================
def push(g, words, t0=1000, dt=10):
    t = t0
    for w in words:
        g.now = t
        g.arrive = t
        g.reg_write(3, w)
        t += dt
    return t


def test_carte():
    for e in (2, 3, 4, 5, 6, 7, 8, 9, 10):
        g = GfxCard(etape=e)
        g.now = 3_000_000
        s = g.reg_read(R_STAT)
        check(f'(d) étape {e} : GFX_ID = 0x6F01 (inchangé), GFX_STAT[12] = {int(e >= 10)} (le bit 12 annonce LINE_V à partir de l\'étape 10), bit 11 (late_flag) = 0, bits 15-13 = 0',
              g.reg_read(0) == 0x6F01 and ((s >> 12) & 1) == int(e >= 10) and ((s >> 11) & 1) == 0 and (s >> 13) == 0, hex(s))
    ok = True
    for e, e2 in ((8, 10), (9, 10)):
        for t in (0, 1000, 500_000, 3_000_000, 40_000_000):
            ga, gb = GfxCard(etape=e), GfxCard(etape=e2)
            ga.now = gb.now = t
            ok = ok and (ga.reg_read(R_STAT) | 0x1000) == (gb.reg_read(R_STAT) | 0x1000)
    check('(d) tous les autres bits de GFX_STAT sont ceux de l\'étape 9 (cartes de l\'étape 9 et 10 lues aux mêmes instants)', ok)

    # LINE_V par la FIFO : même SDRAM que le modèle, GFX_REJ, GFX_PIX (÷ 256), GFX_CERR
    prog = (st(0, 0, 640, 360) + sstate(0x0F) + SV(16 * 320, 16 * 180, 256, 256, 1) + SM(ID, [0, 0, 256]) + [H(2, 1), 0x0010, 0]
            + VX(0, -200, -100, 0, ROUGE) + VX(1, 200, -100, 0, VERT) + VX(2, 200, 100, 0, BLEU) + VX(3, 0, 0, -1000, BLANC) + VX(4, -300, 170, 0, JAUNE)
            + LV(0, 1, 2) + LV(2, 4, 0) + LV(0, 3, 1) + LV(4, 4, 4) + LV(1, 3, 3))
    for e in (10, 9):
        g = GfxCard(etape=e)
        push(g, prog)
        g.settle()
        g.now = g.eng_t + 100
        mem = np.zeros(1 << 22, dtype=np.uint16)
        mo = gm.Moteur(mem, ligne_v=(e >= 10), geo=True, tex=True, transp=True)
        mo.execute(prog)
        same = (np.array(g.sdram_read(0, 640 * 360), dtype=np.uint16) == mem[:640 * 360]).all()
        stat_apres = g.reg_read(R_STAT)
        rej, pix, cerr = g.reg_read(R_REJ), g.reg_read(R_PIX), g.reg_read(R_CERR)
        check(f'(d) étape {e} : après des LINE_V (lignes tracées et rejetées) le bit 11 de GFX_STAT n\'a pas bougé (0) et le bit 12 vaut {int(e >= 10)} : {stat_apres:04X}',
              ((stat_apres >> 11) & 1) == 0 and ((stat_apres >> 12) & 1) == int(e >= 10))
        if e >= 10:
            check('(d) GfxCard(etape=10) : la SDRAM de la carte = le modèle (5 LINE_V par la FIFO), GFX_REJ = 3 (0 → 3 et 3 → 1 ; 1 → 3), GFX_CERR = 0, GFX_PIX = pixels ÷ 256',
                  same and rej == 3 and cerr == 0 and pix == mo.compteurs['pix'] // 256 and mo.acces['lv'] == 5 and mo.acces['lv_court'] == 3,
                  f"rej {rej} cerr {cerr} pix {pix} {mo.acces}")
        else:
            check('(d) GfxCard(etape=9) : 0x1F est un code inconnu : même résultat que le modèle de l\'étape 9, GFX_CERR > 0, aucune clé « lv »',
                  same and cerr > 0 and rej == mo.compteurs['rej'] and 'lv' not in mo.acces, f'rej {rej} cerr {cerr}')

    # temps (mesuré sur le RTL, rapport 16 §29.2) : une LINE_V = COST_CMD + 2 mots + COST_LV_CMD + trait de LINE + COST_LV_LINE par ligne tracée
    # (COST_LV_REJ par ligne rejetée) + COST_LV_REJ1 si la ligne 1 est rejetée et qu'une ligne 2 suit
    def duree(words, etape=10):
        gg = GfxCard(etape=etape)
        tt = push(gg, st(0, 0, 640, 360) + SV(16 * 320, 16 * 180, 256, 256, 1) + SM(ID, [0, 0, 256]) + VX(0, -200, -100, 0, ROUGE) + VX(1, 200, -100, 0, VERT)
                  + VX(2, 0, 0, -1000, BLEU), 1000, 3)
        gg.settle()
        t0 = max(gg.eng_t, tt) + 5
        push(gg, words, t0, 0)
        return gg.settle() - t0
    d1 = duree(LV(0, 1, 1))
    pas1 = len(trait(*px_(-200, -100), *px_(200, -100)))              # 401 pas, 401 pixels
    exp1 = (COST_CMD + 2 + COST_LV_CMD + pas1 * COST_LINE_STEP + pas1 * COST_LINE_WRITE + COST_LV_LINE) / CORE_PER_CPU
    check(f'(d) coût d\'une LINE_V d\'une ligne de 401 pixels : {exp1:.1f} cycles CPU (COST_CMD + 2 mots + COST_LV_CMD + 401 × (pas + écriture) + COST_LV_LINE), mesuré {d1:.1f}', abs(d1 - exp1) < 1e-6)
    d2 = duree(LV(0, 1, 0))
    exp2 = (COST_CMD + 2 + COST_LV_CMD + 2 * pas1 * (COST_LINE_STEP + COST_LINE_WRITE) + 2 * COST_LV_LINE) / CORE_PER_CPU
    check(f'(d) deux lignes : {exp2:.1f} cycles CPU, mesuré {d2:.1f}', abs(d2 - exp2) < 1e-6)
    d3 = duree(LV(0, 2, 2))
    exp3 = (COST_CMD + 2 + COST_LV_CMD + COST_LV_REJ) / CORE_PER_CPU
    check(f'(d) une ligne rejetée : {exp3:.1f} cycles CPU (aucun pas de tracé), mesuré {d3:.1f}', abs(d3 - exp3) < 1e-6)
    d4 = duree(LV(2, 0, 1))                                           # 2 → 0 rejetée (sommet 2 derrière la caméra), puis 0 → 1 tracée
    exp4 = (COST_CMD + 2 + COST_LV_CMD + COST_LV_REJ + COST_LV_REJ1 + pas1 * (COST_LINE_STEP + COST_LINE_WRITE) + COST_LV_LINE) / CORE_PER_CPU
    check(f'(d) ligne 1 rejetée puis ligne 2 tracée : {exp4:.1f} cycles CPU (+ COST_LV_REJ1), mesuré {d4:.1f}', abs(d4 - exp4) < 1e-6)
    d5 = duree(LV(0, 1, 2))                                           # 0 → 1 tracée, puis 1 → 2 rejetée : pas de COST_LV_REJ1
    exp5 = (COST_CMD + 2 + COST_LV_CMD + COST_LV_REJ + pas1 * (COST_LINE_STEP + COST_LINE_WRITE) + COST_LV_LINE) / CORE_PER_CPU
    check(f'(d) ligne 1 tracée puis ligne 2 rejetée : {exp5:.1f} cycles CPU (rejet caché par le trait), mesuré {d5:.1f}', abs(d5 - exp5) < 1e-6)

    # reset du bus : le cache redevient invalide
    g = GfxCard(etape=10)
    push(g, st(0, 0, 64, 48) + SV(16 * 32, 16 * 24, 256, 256, 1) + SM(ID, [0, 0, 256]) + VX(0, -5, 0, 0, ROUGE) + VX(1, 5, 0, 0, VERT) + LV(0, 1, 1))
    g.settle()
    g.now = g.eng_t + 10
    p1 = g.model.compteurs['pix']
    g.reset(g.now)
    push(g, st(0, 0, 64, 48) + LV(0, 1, 1), g.now + 10)
    g.settle()
    g.now = g.eng_t + 10
    check('(d) après un reset du bus : cache invalide (R22) : LINE_V rejetée, GFX_REJ = 1 ; avant : 11 pixels', p1 == 11 and g.reg_read(R_REJ) == 1 and g.model.compteurs['pix'] == 0)

    # un mot de commande 0x1F envoyé à une carte de l'étape 5 : code inconnu
    g = GfxCard(etape=5)
    push(g, [H(0x1F, 0), 0x0100])
    g.settle()
    g.now = g.eng_t + 10
    check('(d) étape 5 : 0x1F est un code inconnu (GFX_CERR = 1 ; le 2e mot 0x0100 est lu comme un en-tête SET_TARGET qui attend ses 4 mots)',
          g.reg_read(R_CERR) == 1)

    # carte de l'étape 10 : 0x17 est un code inconnu, le 2e mot est lu comme une commande
    g = GfxCard(etape=10)
    push(g, [H(0x17, 0), 0x0100])
    g.settle()
    g.now = g.eng_t + 10
    check('(d) étape 10 : 0x17 est un code inconnu (GFX_CERR = 1 ; le 2e mot 0x0100 est lu comme un en-tête SET_TARGET qui attend ses 4 mots), aucune ligne (GFX_REJ = 0)',
          g.reg_read(R_CERR) == 1 and g.reg_read(R_REJ) == 0)


def px_(x, y):
    return (320 + x, 180 - y)


# =====================================================================================================================
#  (d bis) la carte rapide (le C) et GFX_STAT[11] lu par un programme
# =====================================================================================================================
def test_rapide():
    import im1rapide
    from im1rapide import GfxCardRapide
    # listes aléatoires : GfxCard (Python) = GfxCardRapide (C pour le tracé), étape 10
    mauvais = []
    nlv = 0
    for s in range(30):
        rng = random.Random(7000 + s)
        mots = gm.liste_aleatoire(rng, rng.randrange(20, 80), [(0, 64, 48), (0x1000, 64, 48), (0x4000, 80, 60), (0x8000, 128, 32)], avec_swap=False, avec_vbl=False,
                                  ligne_v=True, extremes=0.03 if s % 5 == 0 else 0.0, transp=True)
        a, b = GfxCard(etape=10), GfxCardRapide(etape=10)
        t = 1000
        for i in range(0, len(mots), 300):
            for w in mots[i:i + 300]:
                for c in (a, b):
                    c.arrive = t
                    c.cmd_push(w)
                t += rng.choice((1, 3, 40))
            a.settle()
            b.settle()
        ma = np.array(a.sdram_read(0, 1 << 22), dtype=np.uint16)
        mb = np.array(b.sdram_read(0, 1 << 22), dtype=np.uint16)
        nlv += a.model.acces['lv'] + a.model.acces['lv_court']
        ok = ((ma == mb).all() and a.model.compteurs == b.model.compteurs and a.model.acces == b.model.acces and a.eng_t == b.eng_t and a.cur_end == b.cur_end
              and a.pix == b.pix and a.rej == b.rej and a.cerr == b.cerr and a._pixfrac == b._pixfrac)
        if not ok:
            mauvais.append((s, a.model.compteurs, b.model.compteurs, a.eng_t, b.eng_t))
    check(f'(d) 30 listes aléatoires (étape 10, {nlv} lignes de LINE_V) : GfxCard (Python) et GfxCardRapide (C) : SDRAM, compteurs, acces, GFX_PIX, GFX_REJ, GFX_CERR, temps identiques',
          not mauvais and nlv > 200, str(mauvais[:2])[:500])

    # GFX_STAT[11] lu par un programme : cœur de référence (im1emu.IM1) et cœur en C (IM1Rapide)
    import mkimx
    from im1emu import IM1
    src = os.path.join(ROOT, 'build', 'emu', 'lv_stat.asm')
    os.makedirs(os.path.dirname(src), exist_ok=True)
    open(src, 'w').write(""".org 0x1100
        LI   R5, 0xF0A0
        LI   R3, 0x2000
        LW   R1, 0(R5)          ; GFX_ID
        SW   R1, 0(R3)
        LW   R1, 1(R5)          ; GFX_STAT
        SW   R1, 1(R3)
        LW   R1, 1(R5)
        SW   R1, 2(R3)
        HALT
""")
    data, org, _ = mkimx.build(src)
    words = [int.from_bytes(data[i:i + 2], 'big') for i in range(2, len(data), 2)]
    ok = True
    vus = []
    for etape in (9, 10):
        res = []
        for cls in (IM1, im1rapide.IM1Rapide):
            c = cls()
            c.gfx = gfx_card.GfxCard(etape=etape) if cls is IM1 else GfxCardRapide(etape=etape)
            for i, w in enumerate(words):
                c.mem[org + i] = w
            c.pc = org
            try:
                c.run(2000) if cls is not IM1 else [c.step() for _ in range(200)]
            except Exception:
                pass
            res.append((c.mem[0x2000], c.mem[0x2001], c.mem[0x2002]))
        ok = ok and res[0] == res[1] and res[0][0] == 0x6F01 and ((res[0][1] >> 12) & 1) == int(etape >= 10) and ((res[0][2] >> 12) & 1) == int(etape >= 10) and not (res[0][1] >> 11) & 1 and not (res[0][2] >> 11) & 1
        vus.append(res)
    check('(d) un programme qui lit GFX_ID et GFX_STAT : cœur de référence et cœur en C lisent la même chose ; GFX_ID = 0x6F01 ; bit 12 = 0 (étape 9) puis 1 (étape 10), bit 11 toujours 0', ok, str(vus))


# =====================================================================================================================
#  (e) les mutants du modèle
# =====================================================================================================================
def fabrique_mutants():
    from gfx_model import FLAG_OK
    M = gm.Moteur

    class Base(M):
        def segments(self, i0, i1, i2):
            return [(i0, i1)] if i2 == i1 else [(i0, i1), (i1, i2)]

    def faire(nom, corps):
        return nom, type('M_' + nom, (M,), {'_line_v': corps})

    def m_trunc(self, i0, i1, i2):                      # position tronquée vers 0 au lieu de ⌊/16⌋
        for a, b in Base.segments(self, i0, i1, i2):
            ea, eb = self.cache[a], self.cache[b]
            if ea[4] or eb[4]:
                self.compteurs['rej'] += 1
                self.acces['lv_court'] += 1
                continue
            self.acces['lv'] += 1
            self._line(int(ea[0] / 16), int(ea[1] / 16), int(eb[0] / 16), int(eb[1] / 16), ea[3])

    def m_rej_une_fois(self, i0, i1, i2):               # un seul rejet par commande
        rejete = False
        for a, b in Base.segments(self, i0, i1, i2):
            ea, eb = self.cache[a], self.cache[b]
            if ea[4] or eb[4]:
                if not rejete:
                    self.compteurs['rej'] += 1
                rejete = True
                self.acces['lv_court'] += 1
                continue
            self.acces['lv'] += 1
            self._line(ea[0] >> 4, ea[1] >> 4, eb[0] >> 4, eb[1] >> 4, ea[3])

    def m_double(self, i0, i1, i2):                     # i2 = i1 : retrace quand même (écrit deux fois)
        for a, b in [(i0, i1), (i1, i2)]:
            ea, eb = self.cache[a], self.cache[b]
            if ea[4] or eb[4]:
                self.compteurs['rej'] += 1
                self.acces['lv_court'] += 1
                continue
            self.acces['lv'] += 1
            self._line(ea[0] >> 4, ea[1] >> 4, eb[0] >> 4, eb[1] >> 4, ea[3])

    def m_couleur(self, i0, i1, i2):                    # la 2e ligne garde la couleur de i0
        for k, (a, b) in enumerate(Base.segments(self, i0, i1, i2)):
            ea, eb = self.cache[a], self.cache[b]
            if ea[4] or eb[4]:
                self.compteurs['rej'] += 1
                self.acces['lv_court'] += 1
                continue
            self.acces['lv'] += 1
            self._line(ea[0] >> 4, ea[1] >> 4, eb[0] >> 4, eb[1] >> 4, self.cache[i0][3])

    def m_couleur_i1(self, i0, i1, i2):                 # la 1re ligne prend la couleur de i1 (et pas de i0)
        for k, (a, b) in enumerate(Base.segments(self, i0, i1, i2)):
            ea, eb = self.cache[a], self.cache[b]
            if ea[4] or eb[4]:
                self.compteurs['rej'] += 1
                self.acces['lv_court'] += 1
                continue
            self.acces['lv'] += 1
            self._line(ea[0] >> 4, ea[1] >> 4, eb[0] >> 4, eb[1] >> 4, eb[3])

    def m_hors(self, i0, i1, i2):                       # un sommet hors format n'est pas un rejet
        for a, b in Base.segments(self, i0, i1, i2):
            ea, eb = self.cache[a], self.cache[b]
            if ea[4] == 1 or eb[4] == 1:
                self.compteurs['rej'] += 1
                self.acces['lv_court'] += 1
                continue
            self.acces['lv'] += 1
            self._line(max(-32768, min(32767, ea[0] >> 4)), max(-32768, min(32767, ea[1] >> 4)), max(-32768, min(32767, eb[0] >> 4)), max(-32768, min(32767, eb[1] >> 4)), ea[3])

    def m_norej(self, i0, i1, i2):                      # GFX_REJ ne compte pas les lignes
        for a, b in Base.segments(self, i0, i1, i2):
            ea, eb = self.cache[a], self.cache[b]
            if ea[4] or eb[4]:
                self.acces['lv_court'] += 1
                continue
            self.acces['lv'] += 1
            self._line(ea[0] >> 4, ea[1] >> 4, eb[0] >> 4, eb[1] >> 4, ea[3])

    def m_second_oublie(self, i0, i1, i2):             # seul le 1er sommet de chaque ligne est contrôlé
        for a, b in Base.segments(self, i0, i1, i2):
            ea, eb = self.cache[a], self.cache[b]
            if ea[4]:
                self.compteurs['rej'] += 1
                self.acces['lv_court'] += 1
                continue
            self.acces['lv'] += 1
            self._line(ea[0] >> 4, ea[1] >> 4, (eb[0] or 0) >> 4, (eb[1] or 0) >> 4, ea[3])

    def m_xy(self, i0, i1, i2):                         # x et y échangés
        for a, b in Base.segments(self, i0, i1, i2):
            ea, eb = self.cache[a], self.cache[b]
            if ea[4] or eb[4]:
                self.compteurs['rej'] += 1
                self.acces['lv_court'] += 1
                continue
            self.acces['lv'] += 1
            self._line(ea[1] >> 4, ea[0] >> 4, eb[1] >> 4, eb[0] >> 4, ea[3])

    def m_arrondi(self, i0, i1, i2):                    # arrondi au plus proche (+ 8) au lieu du plancher
        for a, b in Base.segments(self, i0, i1, i2):
            ea, eb = self.cache[a], self.cache[b]
            if ea[4] or eb[4]:
                self.compteurs['rej'] += 1
                self.acces['lv_court'] += 1
                continue
            self.acces['lv'] += 1
            self._line((ea[0] + 8) >> 4, (ea[1] + 8) >> 4, (eb[0] + 8) >> 4, (eb[1] + 8) >> 4, ea[3])

    def m_sens(self, i0, i1, i2):                       # la 2e ligne est tracée de i2 vers i1 (sens inverse : mêmes pixels sauf ex æquo… et ordre d'écriture)
        for k, (a, b) in enumerate(Base.segments(self, i0, i1, i2)):
            ea, eb = self.cache[a], self.cache[b]
            if ea[4] or eb[4]:
                self.compteurs['rej'] += 1
                self.acces['lv_court'] += 1
                continue
            self.acces['lv'] += 1
            if k:
                self._line(eb[0] >> 4, eb[1] >> 4, ea[0] >> 4, ea[1] >> 4, ea[3])
            else:
                self._line(ea[0] >> 4, ea[1] >> 4, eb[0] >> 4, eb[1] >> 4, ea[3])

    def m_une_ligne(self, i0, i1, i2):                  # la 2e ligne est oubliée
        for a, b in Base.segments(self, i0, i1, i2)[:1]:
            ea, eb = self.cache[a], self.cache[b]
            if ea[4] or eb[4]:
                self.compteurs['rej'] += 1
                self.acces['lv_court'] += 1
                continue
            self.acces['lv'] += 1
            self._line(ea[0] >> 4, ea[1] >> 4, eb[0] >> 4, eb[1] >> 4, ea[3])

    def m_zero(self, i0, i1, i2):                       # i2 = 0 veut dire « pas de 2e ligne »
        for a, b in ([(i0, i1)] if i2 in (i1, 0) else [(i0, i1), (i1, i2)]):
            ea, eb = self.cache[a], self.cache[b]
            if ea[4] or eb[4]:
                self.compteurs['rej'] += 1
                self.acces['lv_court'] += 1
                continue
            self.acces['lv'] += 1
            self._line(ea[0] >> 4, ea[1] >> 4, eb[0] >> 4, eb[1] >> 4, ea[3])

    return [faire(n, f) for n, f in (('position tronquée vers 0', m_trunc), ('un seul rejet par commande', m_rej_une_fois), ('i2 = i1 retrace', m_double),
                                      ('2e ligne de la couleur de i0', m_couleur), ('1re ligne de la couleur de i1', m_couleur_i1), ('hors format non rejeté', m_hors),
                                      ('GFX_REJ ne compte pas', m_norej), ('2e sommet non contrôlé', m_second_oublie), ('x et y échangés', m_xy),
                                      ('arrondi au plus proche', m_arrondi), ('2e ligne en sens inverse', m_sens), ('2e ligne oubliée', m_une_ligne),
                                      ('i2 = 0 : pas de 2e ligne', m_zero))]


class CarteAnnonceBit11(GfxCard):
    """Mutant : annonce LINE_V au bit 11 (celui de late_flag) au lieu du bit 12."""

    def stat(self):
        v = super().stat()
        return (v & ~0x1000) | ((v >> 12 & 1) << 11)


def test_mutants():
    g = CarteAnnonceBit11(etape=10)
    g.now = 3_000_000
    s = g.reg_read(R_STAT)
    vu = not (((s >> 12) & 1) == 1 and ((s >> 11) & 1) == 0)
    check('(e) mutant « annonce au bit 11 » : vu par le contrôle du bit 12 / bit 11 (lu %04X)' % s, vu)
    n = 0
    mutants = fabrique_mutants()
    for nom, cls in mutants:
        try:
            nb = suite(cls, verbeux=False)
        except Exception as e:                  # un mutant qui plante est vu aussi
            nb = 1
        check(f'(e) mutant « {nom} » : vu ({nb} contrôles en échec)', nb > 0)
        n += nb > 0
    check(f'(e) {n} mutants sur {len(mutants)} détectés', n == len(mutants))


if __name__ == '__main__':
    check('(b)(c) le modèle gfx_model.Moteur : tous les contrôles', suite(gm.Moteur) == 0)
    test_inchange()
    test_carte()
    test_rapide()
    test_mutants()
    print(f'durée {time.time() - T0:.1f} s')
    print('ECHECS :', fails)
    sys.exit(1 if fails else 0)
