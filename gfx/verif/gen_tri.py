#!/usr/bin/env python3
# =============================================================================
#  IM-1, carte graphique, étape 6 : listes de commandes TRI_2D, mémoire initiale et résultat attendu
#  (vérificateur, d'après le rapport 16 §6.2, §10.1-§10.3, §11, §14 et la référence outils/gfx_model.py)
# =============================================================================
#  Écrit les fichiers lus par tb_gtri.v (dossier build/verif/, ou celui donné par -o). Cinq ENSEMBLES de cas :
#    ale  tb_gtri         listes aléatoires de TRI_2D + SET_STATE (gfx_model.liste_triangles) sur 21 cibles de tailles, de bases et
#                         de valeurs initiales du Z différentes
#    rej  tb_gtri_rej     UN cas par règle de rejet du §11.2 (D = 0, face arrière) et par « ce qui n'est PAS un rejet »
#    mai  tb_gtri_maille  voisins sans trou ni doublon : carrés coupés en deux, éventails, grilles ; une couleur par triangle ;
#                         deux passes (ordre direct sur la cible A, ordre inverse sur la cible B) ; un masque de couverture
#                         calculé par un POLYGONE (pas par les triangles)
#    zed  tb_gtri_z       Z le plus proche gagne quel que soit l'ordre, test strict, écriture Z sans test (R13), Gouraud
#    720  tb_gtri720      une liste de plusieurs centaines de triangles avec Z (cible 640 x 360) pour le vrai balayage 720p
#
#  Fichiers (k = numéro du cas dans l'ensemble, E = nom de l'ensemble) :
#    gtri_E_meta.hex     1re ligne = nombre de cas N ; puis 24 mots de 32 bits par cas :
#                          0 nombre de mots de commande          1 nombre de zones (au plus 6)
#                          2 + 2 j, 3 + 2 j  base A16 et longueur (mots de 16 bits) de la zone j (j = 0 … 5)
#                          14 GFX_REJ attendu      15 GFX_PIX attendu (mots écrits / 256)
#                          16 les zones 0 … neq-1 doivent être IDENTIQUES entre elles (neq ≤ 1 : pas de test)
#                          17 couleur de fond du contrôle de couverture      18 largeur W de la cible (pour les messages)
#                          19 indice (dans la liste) où lire GFX_REJ en cours de route (0 : pas de coupure)
#                          20 GFX_REJ attendu à cette coupure      21 1 = un masque de couverture existe (gtri_E_k.msk.hex)
#    gtri_E_k.cmd.hex    mots de commande, un par ligne
#    gtri_E_k.ini.hex    contenu initial des zones (bruit pseudo-aléatoire), mises bout à bout
#    gtri_E_k.exp.hex    contenu attendu des zones après les commandes
#    gtri_E_k.msk.hex    (ensemble mai) un chiffre 0/1 par pixel de la cible : 1 = couvert par le polygone
#    gtri_E_cases.txt    noms, comptages (dessinés / rejetés / boîte vide) pour les messages
#
#  Le résultat attendu vient de outils/gfx_model.py : Moteur(mem, tri_2d=True). Un 2e rastériseur, écrit ici d'après le §11 seul
#  (classe Mini : formule directe de chaque pixel, sans largeur de bits, sans voie numpy), tourne sur les mêmes listes : tout écart
#  (mémoire, GFX_REJ, GFX_PIX) entre les deux est un défaut du modèle ou de ce script et fait échouer le script (code 1).
#  Chaque cas écrit à la main porte aussi des ASSERTIONS sur ce qu'il doit produire (nombre de rejets, pixels couverts…) :
#  elles vérifient l'intention de l'auteur du cas, pas le modèle.
#
#  Graines fixes : le même résultat à chaque lancement. Options :
#    -o dossier     dossier de sortie (défaut build/verif)      --ens ale,rej,mai,zed,720   (défaut : tous)
#    --sans-mini    n'utilise pas le 2e rastériseur (plus rapide)    --echelle F   multiplie le nombre de triangles des listes (défaut 1)
#    --n720 N       nombre de triangles de l'ensemble 720 (défaut 330)   --liste   affiche les noms et s'arrête
#
#  HYPOTHÈSES (le rapport ne les écrit pas ; voir aussi gfx/verif/LISEZMOI.md) :
#   T1  GFX_PIX = (nombre de MOTS écrits par le moteur depuis le reset du bus) >> 8 : couleur ET Z comptés, un CLEAR p = 3 compte deux
#       plans (modèle R6, R16). Lu une fois en fin de cas (les cas commencent par un reset du bus).
#   T2  un TRI_2D rejeté (D = 0, face arrière) ajoute 1 à GFX_REJ ; boîte vide, hors cible, cible vide ne sont PAS des rejets (R12).
#   T3  « hors format S12.4 » (§11.2) ne peut pas arriver pour TRI_2D (x, y sont des entiers 16 bits signés, R11) : pas de test.
#   T4  couleur écrite d'un triangle plat = c0 APRÈS l'échange éventuel des sommets 1 et 2 (R14, R15) ; dans les cas de ce script, un
#       triangle de maillage a la même couleur sur ses trois sommets : le résultat ne dépend pas de l'ordre des sommets.
#   T5  plan Z de la même taille que la cible couleur, à zbase + y × W + x ; plan Z et plan couleur ne se recouvrent jamais (R17).
# =============================================================================
import math
import os
import random
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, 'outils'))
import gfx_model as G

MEMSIZE = 1 << 22
META = 24
BG = 0x18C3                                        # couleur de fond des cas de maillage et de rejet (jamais une couleur de triangle)
OUT = os.path.join(ROOT, 'build', 'verif')
erreurs = []


def faute(msg):
    erreurs.append(msg)
    print('  ERREUR DU GENERATEUR :', msg)


# ----------------------------------------------------------------------------------------------------------------------
#  Écriture des commandes (§10.2, §10.3)
# ----------------------------------------------------------------------------------------------------------------------
def H(code, p=0):
    return ((code << 8) | (p & 0xFF)) & 0xFFFF


def set_target(sel, base, w, h):
    return [H(1, sel), (base >> 16) & 0x3F, base & 0xFFFF, w & 0xFFFF, h & 0xFFFF]


def clear(p, c, z):
    return [H(2, p), c & 0xFFFF, z & 0xFFFF]


def set_state(e):
    return [H(9), e & 0xFFFF]


def fill_rect(x, y, w, h, c):
    return [H(3), x & 0xFFFF, y & 0xFFFF, w & 0xFFFF, h & 0xFFFF, c & 0xFFFF]


def tri_mots(a, b, c):
    """a, b, c = (x, y, z, couleur) avec x, y en S12.4."""
    return G.tri_2d_mots(a, b, c)


def entete(cb, zb, w, h, etat=3, cbg=0, zinit=0):
    """SET_TARGET couleur et Z, SET_STATE, CLEAR p = 3 (couleur cbg, Z zinit)."""
    return set_target(0, cb, w, h) + set_target(1, zb, w, h) + set_state(etat) + clear(3, cbg, zinit)


def C(v):                                           # centre du pixel v, en S12.4
    return 16 * v + 8


def P(v):                                           # coin haut gauche du pixel v, en S12.4
    return 16 * v


# ----------------------------------------------------------------------------------------------------------------------
#  Un 2e rastériseur : formule directe du §11.2-§11.4, pixel par pixel, entiers Python (aucun code de gfx_model.py)
# ----------------------------------------------------------------------------------------------------------------------
def _w48(v):
    return ((v + (1 << 47)) & ((1 << 48) - 1)) - (1 << 47)


def _s16(v):
    v &= 0xFFFF
    return v - 65536 if v & 0x8000 else v


class Mini:
    LEN = {0x01: 5, 0x02: 3, 0x03: 6, 0x09: 2, 0x10: 13}

    def __init__(self, mem):
        self.mem = mem
        self.cb = (0, 0, 0)
        self.zb = 0
        self.etat = 3
        self.rej = 0
        self.pix = 0

    def execute(self, w):
        i = 0
        while i < len(w):
            code, p = w[i] >> 8, w[i] & 255
            n = self.LEN[code]
            a = w[i + 1:i + n]
            if code == 1:
                base = (((a[0] & 0x3F) << 16) | a[1]) & ~1
                if p & 3 == 0:
                    self.cb = (base, a[2], a[3])
                elif p & 3 == 1:
                    self.zb = base
            elif code == 2:
                base, W, H_ = self.cb
                n_ = W * H_
                if p & 1:
                    self.mem[base:base + n_] = a[0]
                    self.pix += n_
                if p & 2:
                    self.mem[self.zb:self.zb + n_] = a[1]
                    self.pix += n_
            elif code == 3:
                base, W, H_ = self.cb
                x, y, ww, hh = (_s16(v) for v in a[:4])
                if ww > 0 and hh > 0:
                    for yy in range(max(y, 0), min(y + hh, H_)):
                        for xx in range(max(x, 0), min(x + ww, W)):
                            self.mem[base + yy * W + xx] = a[4]
                            self.pix += 1
            elif code == 9:
                self.etat = a[0]
            elif code == 0x10:
                self.tri(a)
            i += n

    def tri(self, a):
        v = [(_s16(a[4 * i]), _s16(a[4 * i + 1]), a[4 * i + 2], a[4 * i + 3]) for i in range(3)]
        base, W, H_ = self.cb
        (x0, y0, _, _), (x1, y1, _, _), (x2, y2, _, _) = v
        D = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)
        if D == 0 or (D < 0 and self.etat & 8):
            self.rej += 1
            return
        if D < 0:
            v = [v[0], v[2], v[1]]
            D = -D
        X = [p[0] for p in v]
        Y = [p[1] for p in v]
        # arêtes : pour i, (j, k) = (i + 1, i + 2) : E_i(S) = (xk - xj)(Sy - yj) - (yk - yj)(Sx - xj)
        arete = []
        for i in range(3):
            j, k = (i + 1) % 3, (i + 2) % 3
            A, B = Y[j] - Y[k], X[k] - X[j]
            arete.append((X[j], Y[j], A, B, A > 0 or (A == 0 and B > 0)))
        pxmin, pxmax = max(0, (min(X) - 8 + 15) >> 4), min(W - 1, (max(X) - 8) >> 4)
        pymin, pymax = max(0, (min(Y) - 8 + 15) >> 4), min(H_ - 1, (max(Y) - 8) >> 4)
        if pxmin > pxmax or pymin > pymax:
            return
        A1, A2 = arete[1][2], arete[2][2]
        B1, B2 = arete[1][3], arete[2][3]
        gouraud = bool(self.etat & 4)

        def attr(u):                                 # u = (u0, u1, u2) -> (o, gx, gy)
            gx = _w48(16 * 65536 * ((u[1] - u[0]) * A1 + (u[2] - u[0]) * A2) // D)
            gy = _w48(16 * 65536 * ((u[1] - u[0]) * B1 + (u[2] - u[0]) * B2) // D)
            o = _w48(u[0] * 65536 + ((gx * (16 * pxmin + 8 - X[0]) + gy * (16 * pymin + 8 - Y[0])) >> 4))
            return o, gx, gy
        az = attr([p[2] for p in v])
        if gouraud:
            def c8(c):
                r, g, b = (c >> 11) & 31, (c >> 5) & 63, c & 31
                return ((r << 3) | (r >> 2), (g << 2) | (g >> 4), (b << 3) | (b >> 2))
            cc = [c8(p[3]) for p in v]
            ac = [attr([cc[0][m], cc[1][m], cc[2][m]]) for m in range(3)]
        for py in range(pymin, pymax + 1):
            for px in range(pxmin, pxmax + 1):
                sx, sy = 16 * px + 8, 16 * py + 8
                dedans = True
                for (xj, yj, A, B, tl) in arete:
                    e = A * (sx - xj) + B * (sy - yj)
                    if e < 0 or (e == 0 and not tl):
                        dedans = False
                        break
                if not dedans:
                    continue
                zp = min(max(_w48(az[0] + (px - pxmin) * az[1] + (py - pymin) * az[2]) >> 16, 0), 65535)
                za = self.zb + py * W + px
                if self.etat & 1 and not zp > int(self.mem[za]):
                    continue
                if gouraud:
                    r, g, b = (min(max(_w48(c[0] + (px - pxmin) * c[1] + (py - pymin) * c[2]) >> 16, 0), 255) for c in ac)
                    col = ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)
                else:
                    col = v[0][3]
                self.mem[base + py * W + px] = col
                self.pix += 1
                if self.etat & 2:
                    self.mem[za] = zp
                    self.pix += 1


# ----------------------------------------------------------------------------------------------------------------------
#  Un cas : liste de commandes + zones de la SDRAM
# ----------------------------------------------------------------------------------------------------------------------
class Cas:
    def __init__(self, nom, mots, zones, graine=1, neq=0, bg=0, W=0, masque=None, split=0, rej_split=0,
                 rej=None, pix=None, notes=''):
        self.nom, self.mots, self.zones, self.graine = nom, list(mots), zones, graine
        self.neq, self.bg, self.W, self.masque = neq, bg, W, masque
        self.split, self.rej_split = split, rej_split
        self.rej_voulu, self.pix_voulu = rej, pix      # assertions de l'auteur du cas (None : pas d'assertion)
        self.notes = notes
        self.exp = None


def executer(cas, mini=True):
    """Calcule l'attendu avec Moteur et (si mini) avec Mini ; compare."""
    mem = np.zeros(MEMSIZE, dtype=np.uint16)
    ini = []
    zs = sorted((b, n) for b, n in cas.zones)
    for (b0, n0), (b1, n1) in zip(zs, zs[1:]):
        if b0 + n0 > b1:
            faute(f'{cas.nom} : zones qui se recouvrent {b0:#x}+{n0} et {b1:#x}')
    for i, (b, n) in enumerate(cas.zones):
        if b + n > MEMSIZE:
            faute(f'{cas.nom} : zone hors de la SDRAM {b:#x}+{n}')
        ini.append(np.random.RandomState(cas.graine * 131 + i).randint(0, 65536, n).astype(np.uint16))
        mem[b:b + n] = ini[-1]
    mem0 = mem.copy()
    e = G.Moteur(mem, tri_2d=True)
    e.execute(cas.mots)
    if e.pendant:
        faute(f'{cas.nom} : commande incomplète à la fin de la liste')
    if e.compteurs['cerr']:
        faute(f'{cas.nom} : commande inconnue dans la liste')
    cas.ini = ini
    cas.exp = [mem[b:b + n].copy() for b, n in cas.zones]
    cas.rej = e.compteurs['rej']
    cas.pix = (e.compteurs['pix'] >> 8) & 0xFFFF
    cas.pix_mots = e.compteurs['pix']
    cas.acces = dict(e.acces)
    if cas.rej_voulu is not None and cas.rej != cas.rej_voulu:
        faute(f'{cas.nom} : {cas.rej} rejets, {cas.rej_voulu} voulus')
    if cas.pix_voulu is not None and cas.pix_mots != cas.pix_voulu:
        faute(f'{cas.nom} : {cas.pix_mots} mots écrits, {cas.pix_voulu} voulus')
    if mini:
        m2 = mem0.copy()
        mi = Mini(m2)
        mi.execute(cas.mots)
        if mi.rej != cas.rej:
            faute(f'{cas.nom} : GFX_REJ du modèle {cas.rej}, de Mini {mi.rej}')
        if mi.pix != cas.pix_mots:
            faute(f'{cas.nom} : mots écrits du modèle {cas.pix_mots}, de Mini {mi.pix}')
        for (b, n), x in zip(cas.zones, cas.exp):
            d = np.flatnonzero(m2[b:b + n] != x)
            if d.size:
                faute(f'{cas.nom} : zone {b:#x} : {d.size} mots différents entre Moteur et Mini, le premier à +{d[0]} '
                      f'({int(x[d[0]]):#06x} contre {int(m2[b + d[0]]):#06x})')
    if cas.split:                                    # GFX_REJ attendu à la coupure : on rejoue le début de la liste
        e2 = G.Moteur(np.zeros(MEMSIZE, dtype=np.uint16), tri_2d=True)
        e2.execute(cas.mots[:cas.split])
        if e2.compteurs['rej'] != cas.rej_split:
            faute(f'{cas.nom} : GFX_REJ à la coupure {e2.compteurs["rej"]}, {cas.rej_split} voulus')
    return mem


def ecrire(ens, cas_liste, out):
    os.makedirs(out, exist_ok=True)
    meta = [len(cas_liste)]
    txt = []
    for k, c in enumerate(cas_liste):
        with open(os.path.join(out, f'gtri_{ens}_{k}.cmd.hex'), 'w') as f:
            f.write(''.join(f'{w:04x}\n' for w in c.mots))
        with open(os.path.join(out, f'gtri_{ens}_{k}.ini.hex'), 'w') as f:
            for z in c.ini:
                f.write(''.join(f'{int(v):04x}\n' for v in z))
        with open(os.path.join(out, f'gtri_{ens}_{k}.exp.hex'), 'w') as f:
            for z in c.exp:
                f.write(''.join(f'{int(v):04x}\n' for v in z))
        if c.masque is not None:
            with open(os.path.join(out, f'gtri_{ens}_{k}.msk.hex'), 'w') as f:
                f.write(''.join(f'{int(v)}\n' for v in c.masque))
        rec = [0] * META
        rec[0], rec[1] = len(c.mots), len(c.zones)
        for j, (b, n) in enumerate(c.zones):
            rec[2 + 2 * j], rec[3 + 2 * j] = b, n
        rec[14], rec[15], rec[16], rec[17], rec[18] = c.rej - c.rej_split, c.pix, c.neq, c.bg, c.W
        rec[19], rec[20], rec[21] = c.split, c.rej_split, 1 if c.masque is not None else 0
        meta += rec
        a = c.acces
        txt.append(f'{k:3d} {c.nom} : {len(c.mots)} mots, {a.get("tri", 0)} dessinés, {a.get("tri_court", 0)} arrêtés tôt '
                   f'(dont {c.rej} rejetés), {c.pix_mots} mots écrits (GFX_PIX {c.pix}), boîtes {a.get("boite", 0)} px  {c.notes}')
    with open(os.path.join(out, f'gtri_{ens}_meta.hex'), 'w') as f:
        f.write(''.join(f'{v:08x}\n' for v in meta))
    with open(os.path.join(out, f'gtri_{ens}_cases.txt'), 'w') as f:
        f.write('\n'.join(txt) + '\n')
    return txt


# ----------------------------------------------------------------------------------------------------------------------
#  Ensemble « ale » : listes aléatoires
# ----------------------------------------------------------------------------------------------------------------------
def ensemble_ale(echelle):
    # (nom, graine, w, h, n triangles, base couleur, base Z, valeur initiale du Z, options du générateur)
    Z8 = 0x080200                                   # placement recommandé du §7.2 : plan Z décalé d'une banque
    L = [
        ('64x48 standard', 11, 64, 48, 45, 0x012468, 0x012468 + Z8, 0, {}),
        ('160x90 (cible de SIM_PETIT)', 12, 160, 90, 26, 0x0A3F10, 0x0A3F10 + 0x040000, 0, {}),
        ('34x18 base sur deux pages', 13, 34, 18, 60, 0x2001FE, 0x2001FE + Z8, 0, {}),
        ('100x50 Z initial 0x8000', 14, 100, 50, 32, 0x100000, 0x180000, 0x8000, {}),
        ('16x8 petite cible', 15, 16, 8, 70, 0x050000, 0x050000 + Z8, 0, {}),
        ('4x3 minuscule', 16, 4, 3, 50, 0x060000, 0x060100, 0, {}),
        ('2x2', 17, 2, 2, 40, 0x061000, 0x061800, 0, {}),
        ('48x40 Z initial 0xFFFF (rien ne passe)', 18, 48, 40, 35, 0x070000, 0x070000 + Z8, 0xFFFF, {}),
        ('64x32 sans SET_STATE (état 3)', 19, 64, 32, 45, 0x090000, 0x090000 + Z8, 0, {'avec_etat': False}),
        ('50x30 beaucoup d\'extrêmes', 20, 50, 30, 45, 0x0A0000, 0x0A0000 + Z8, 0, {'extremes': 0.25}),
        ('64x48 en fin de SDRAM', 21, 64, 48, 50, 0x400000 - 64 * 48, 0x400000 - 64 * 48 - 64 * 48 - 0x400, 0, {}),
        ('40x24 base 0', 22, 40, 24, 50, 0x000000, 0x001000, 0, {}),
        ('80x45', 23, 80, 45, 38, 0x0B0000, 0x0B0000 + Z8, 0, {}),
        ('64x48 sans rejets (que des triangles valides)', 24, 64, 48, 48, 0x0C0000, 0x0C0000 + Z8, 0, {'avec_rejets': False}),
        ('120x70 Z initial 1', 25, 120, 70, 26, 0x0D0000, 0x0D0000 + 0x040200, 1, {}),
        ('8x90 étroite et haute', 26, 8, 90, 50, 0x0E0000, 0x0E0000 + Z8, 0, {}),
        ('160x4 large et basse', 27, 160, 4, 50, 0x0F0000, 0x0F0000 + Z8, 0, {}),
        ('72x40 beaucoup de voisins et de minuscules', 28, 72, 40, 50, 0x110000, 0x110000 + Z8, 0, {'extremes': 0.0}),
        ('96x54 deuxième tirage', 29, 96, 54, 32, 0x120000, 0x120000 + Z8 , 0, {}),
        ('64x48 troisième tirage', 30, 64, 48, 48, 0x130000, 0x130000 + Z8, 0, {}),
        ('320x8 : rangées de plus de 254 pixels (travée du moteur coupée)', 31, 320, 8, 40, 0x140000, 0x140000 + Z8, 0, {}),
    ]
    cas = []
    for nom, g, w, h, n, cb, zb, zi, kw in L:
        rng = random.Random(g)
        mots = G.liste_triangles(rng, max(4, int(n * echelle)), w, h, base=cb, zbase=zb, z_init=zi, **kw)
        cas.append(Cas(nom, mots, [(cb, w * h), (zb, w * h)], graine=g, W=w))
    return cas


# ----------------------------------------------------------------------------------------------------------------------
#  Ensemble « rej » : un cas par règle de rejet (§11.2) et par non-rejet
# ----------------------------------------------------------------------------------------------------------------------
def ensemble_rej():
    cas = []
    cb, zb, W, H = 0x012468, 0x012468 + 0x080200, 64, 48
    zones = [(cb, W * H), (zb, W * H)]
    cA, cB, cC, cD, cE = 0xF800, 0x07E0, 0x001F, 0xFFE0, 0x07FF

    def v(px, py, z=1000, c=cA, fx=0, fy=0):        # sommet au centre du pixel (px, py) (+ fraction en 1/16)
        return (C(px) + fx, C(py) + fy, z, c)

    def entete_r(etat=3):
        return entete(cb, zb, W, H, etat, BG, 0)

    def ajoute(nom, mots, rej, pix_mots=None, neq=0, **kw):
        cas.append(Cas(nom, entete_r(kw.pop('etat', 3)) + mots, zones, graine=100 + len(cas), bg=BG, W=W, rej=rej, pix=pix_mots, **kw))

    vis1 = tri_mots(v(4, 4, c=cA), v(20, 4, c=cA), v(4, 20, c=cA))                  # un triangle valide avant
    vis2 = tri_mots(v(40, 30, c=cB), v(60, 30, c=cB), v(40, 44, c=cB))              # un triangle valide après
    marque = fill_rect(0, 46, 6, 2, cD)                                             # commande 2D après : doit s'exécuter
    # --- D = 0 : un seul point ---
    ajoute('D=0 : trois sommets confondus', vis1 + tri_mots(v(30, 20), v(30, 20), v(30, 20)) + vis2 + marque, 1)
    # --- D = 0 : alignés sur une diagonale par des centres de pixel (E = 0 sur toute la ligne), les 6 ordres de sommets ---
    pts = [v(10, 10), v(20, 20), v(35, 35)]
    perm = [(0, 1, 2), (0, 2, 1), (1, 0, 2), (1, 2, 0), (2, 0, 1), (2, 1, 0)]
    mots = vis1
    for a, b, c_ in perm:
        mots = mots + tri_mots(pts[a], pts[b], pts[c_])
    ajoute('D=0 : 3 points alignés sur une diagonale, 6 ordres', mots + vis2 + marque, 6)
    # --- D = 0 : horizontal, vertical, et une droite quelconque de pente 1/3 ---
    ajoute('D=0 : alignés horizontalement', vis1 + tri_mots(v(8, 25), v(30, 25), v(55, 25)) + tri_mots(v(55, 25), v(8, 25), v(30, 25)) + vis2 + marque, 2)
    ajoute('D=0 : alignés verticalement', vis1 + tri_mots(v(25, 5), v(25, 20), v(25, 42)) + tri_mots(v(25, 42), v(25, 5), v(25, 20)) + vis2 + marque, 2)
    ajoute('D=0 : droite de pente 1/3 (sommets en 1/16 de pixel)',
           vis1 + tri_mots((100, 100, 5, cA), (100 + 90, 100 + 30, 6, cB), (100 + 330, 100 + 110, 7, cC)) + vis2 + marque, 1)
    # --- D = 0 : deux sommets confondus (3 façons) ---
    a, b = v(12, 12, c=cC), v(45, 38, c=cC)
    ajoute('D=0 : deux sommets confondus (v0=v1, v1=v2, v0=v2)',
           vis1 + tri_mots(a, a[:2] + (7, cE), b) + tri_mots(b, a, a[:2] + (7, cE)) + tri_mots(a, b, a[:2] + (9, cE)) + vis2 + marque, 3)
    # --- D = 0 avec des coordonnées extrêmes (produits de 2^32 qui s'annulent) ---
    ajoute('D=0 : coordonnées extrêmes alignées',
           vis1 + tri_mots((-32768, -32768, 0, cA), (0, 0, 65535, cB), (32767, 32767, 1, cC))
           + tri_mots((-32768, 32767, 9, cA), (-1, 0, 9, cB), (32766, -32767, 9, cC))
           + tri_mots((-32768, 5, 9, cA), (32767, 5, 9, cB), (0, 5, 9, cC)) + vis2 + marque, 3)
    # --- face arrière : élimination active (SET_STATE[3] = 1) ---
    cw = tri_mots(v(8, 6, c=cC), v(8, 30, c=cC), v(40, 6, c=cC))                    # D < 0
    ccw = tri_mots(v(8, 6, c=cC), v(40, 6, c=cC), v(8, 30, c=cC))                   # D > 0, même triangle
    ajoute('face arrière rejetée : élimination active (état 0xB)', set_state(0xB) + vis1 + cw + vis2 + marque, 1)
    ajoute('face avant avec élimination active : dessinée, aucun rejet', set_state(0xB) + vis1 + ccw + vis2 + marque, 0)
    ajoute('élimination active, avant puis arrière puis avant : un seul rejet', set_state(0xF) + ccw + cw + tri_mots(v(30, 30, c=cD), v(50, 30, c=cD), v(30, 45, c=cD)) + marque, 1)
    # --- ce qui n'est PAS un rejet : D < 0 sans élimination (échange des sommets 1 et 2, R15) ---
    ajoute('D < 0 sans élimination : dessiné (état 3), aucun rejet', vis1 + cw + vis2 + marque, 0)
    gv = tri_mots(v(8, 6, c=0xF800), v(8, 30, c=0x07E0), v(40, 6, c=0x001F))        # D < 0, 3 couleurs
    ajoute('D < 0 sans élimination, Gouraud : les couleurs suivent les sommets échangés', set_state(0x7) + gv + marque, 0)
    ajoute('D < 0 sans élimination, plat : couleur c0', set_state(0x3) + tri_mots(v(8, 6, c=0xF800), v(8, 30, c=0x07E0), v(40, 6, c=0x001F)) + marque, 0)
    ajoute('D < 0 : Gouraud avec élimination active : rejeté', set_state(0xF) + gv + marque, 1)
    # --- ce qui n'est PAS un rejet : hors cible ---
    out = []
    for dx, dy in ((-200, 10), (W + 5, 10), (10, -200), (10, H + 5), (-1500, -1500), (2000, 2000)):
        out += tri_mots(v(dx, dy, c=cE), v(dx + 12, dy, c=cE), v(dx, dy + 12, c=cE))
    out += tri_mots((-32768, -32768, 5, cE), (-32768, -32000, 5, cE), (-32000, -32768, 5, cE))
    out += tri_mots((32767, 32767, 5, cE), (32767, 32000, 5, cE), (32000, 32767, 5, cE))
    ajoute('triangles entièrement hors cible : ni rejet ni écriture', vis1 + out + vis2 + marque, 0)
    # juste à côté du bord : colonne -1 / ligne -1 / colonne W / ligne H
    bord = (tri_mots(v(-6, 5), v(-1, 5), v(-1, 12)) + tri_mots(v(W, 5), v(W + 6, 5), v(W, 12))
            + tri_mots(v(5, -6), v(12, -1), v(5, -1)) + tri_mots(v(5, H), v(12, H), v(5, H + 6)))
    ajoute('triangles collés au bord, hors cible : rien d\'écrit', vis1 + bord + vis2 + marque, 0)
    ajoute('triangle qui déborde de tous les côtés : découpé, aucun rejet',
           tri_mots(v(-30, -20, c=cB), v(W + 40, -10, c=cB), v(20, H + 50, c=cB)) + marque, 0)
    # --- boîte vide : plus petite qu'un pixel, aucun centre dedans ---
    pe = tri_mots((16 * 10, 16 * 10, 5, cE), (16 * 10 + 3, 16 * 10, 5, cE), (16 * 10, 16 * 10 + 3, 5, cE))       # entre quatre centres
    ajoute('boîte vide : triangle de 3/16 de pixel entre quatre centres', vis1 + pe + vis2 + marque, 0)
    un = tri_mots((C(30) - 2, C(20) - 2, 5, cE), (C(30) + 5, C(20) - 2, 5, cE), (C(30) - 2, C(20) + 5, 5, cE))   # un seul centre dedans
    ajoute('triangle de 7/16 de pixel avec un seul centre dedans : 1 pixel', vis1 + un + vis2 + marque, 0)
    # --- cible vide (R12) ---
    mots = (set_target(0, cb, 0, 0) + tri_mots(v(4, 4), v(20, 4), v(4, 20)) + tri_mots(v(4, 4), v(4, 20), v(20, 4))
            + set_target(0, cb, 0, H) + tri_mots(v(4, 4), v(20, 4), v(4, 20))
            + set_target(0, cb, W, 0) + tri_mots(v(4, 4), v(20, 4), v(4, 20))
            + set_target(0, cb, W, H) + tri_mots(v(8, 8, c=cB), v(30, 8, c=cB), v(8, 30, c=cB)))
    cas.append(Cas('cible vide (0x0, 0xH, Wx0) : ni rejet ni écriture, puis cible normale',
                   entete_r(3) + mots + marque, zones, graine=300, bg=BG, W=W, rej=0))
    # --- rejets au milieu d'une suite : tous les triangles valides s'exécutent, GFX_REJ = 3 ---
    suite = (tri_mots(v(2, 2, c=cA), v(14, 2, c=cA), v(2, 14, c=cA)) + tri_mots(v(20, 20), v(20, 20), v(25, 25))
             + tri_mots(v(18, 3, c=cB), v(30, 3, c=cB), v(18, 15, c=cB)) + set_state(0xB)
             + tri_mots(v(34, 3, c=cC), v(34, 15, c=cC), v(46, 3, c=cC)) + set_state(3)
             + tri_mots(v(34, 20, c=cD), v(46, 20, c=cD), v(34, 32, c=cD)) + tri_mots(v(5, 40), v(25, 40), v(50, 40)) + marque)
    ajoute('3 rejets entre des triangles valides : tous les valides sont dessinés', suite, 3)
    # --- GFX_REJ lu en cours de route (remis à 0 par la lecture) ---
    p1 = set_state(0xB) + tri_mots(v(20, 20), v(20, 20), v(25, 25)) + tri_mots(v(8, 6, c=cC), v(8, 30, c=cC), v(40, 6, c=cC)) + tri_mots(v(5, 40), v(25, 40), v(50, 40))
    p2 = tri_mots(v(8, 6, c=cC), v(8, 30, c=cC), v(40, 6, c=cC)) + vis1 + marque
    hdr = entete_r(3)
    cas.append(Cas('GFX_REJ lu en cours de route : 3, puis 1 (remis à 0 par la lecture)', hdr + p1 + p2, zones, graine=301, bg=BG, W=W,
                   rej=4, split=len(hdr) + len(p1), rej_split=3))
    # --- D = ±1 : triangles les plus fins possibles, très longs : gradients énormes (wrap48), aucun rejet ---
    # D = (x1 - x0)(y2 - y0) - (x2 - x0)(y1 - y0) : 3001 * 2999 - 3000 * 3000 = -1, 3000 * 3000 - 3001 * 2999 = +1
    fins = (tri_mots((0, 0, 0, cA), (3001, 3000, 65535, cB), (3000, 2999, 30000, cC))
            + tri_mots((-100, -100, 10, cA), (-100 + 3000, -100 + 2999, 65000, cB), (-100 + 3001, -100 + 3000, 100, cC))
            + tri_mots((8, 8, 7, cC), (8 + 3001, 8 + 3000, 9, cA), (8 + 3000, 8 + 2999, 65535, cB)))
    cas.append(Cas('D = ±1 : triangles très fins et très longs, Z et couleurs extrêmes (pas un rejet si D ≠ 0)',
                   entete_r(7) + fins + marque, zones, graine=302, bg=BG, W=W))
    # --- plan Z et couleurs : un rejet ne doit toucher ni la couleur ni le Z ---
    cas.append(Cas('rejeté : ni la couleur ni le Z ne changent (Z écrit par le triangle précédent)',
                   entete_r(3) + tri_mots(v(5, 5, z=2000, c=cA), v(50, 5, z=2000, c=cA), v(5, 40, z=2000, c=cA))
                   + set_state(0xB) + tri_mots(v(5, 5, z=60000, c=cB), v(5, 40, z=60000, c=cB), v(50, 5, z=60000, c=cB))
                   + tri_mots(v(20, 20, z=60000, c=cB), v(20, 20, z=60000, c=cB), v(20, 20, z=60000, c=cB)) + marque, zones, graine=303, bg=BG, W=W, rej=2))
    return cas


# ----------------------------------------------------------------------------------------------------------------------
#  Ensemble « mai » : voisins sans trou ni doublon
# ----------------------------------------------------------------------------------------------------------------------
def aire2(poly):
    return sum(poly[i][0] * poly[(i + 1) % len(poly)][1] - poly[(i + 1) % len(poly)][0] * poly[i][1] for i in range(len(poly)))


def masque_polygone(poly, W, H):
    """Couverture d'un polygone CONVEXE (S12.4) par la règle du §11.3 appliquée à ses arêtes (pas à des triangles)."""
    pts = poly if aire2(poly) > 0 else poly[::-1]
    n = len(pts)
    ar = []
    for i in range(n):
        (xa, ya), (xb, yb) = pts[i], pts[(i + 1) % n]
        A, B = ya - yb, xb - xa
        ar.append((xa, ya, A, B, A > 0 or (A == 0 and B > 0)))
    out = np.zeros(W * H, dtype=np.uint8)
    for py in range(H):
        for px in range(W):
            sx, sy = 16 * px + 8, 16 * py + 8
            ok = True
            for (xa, ya, A, B, tl) in ar:
                e = A * (sx - xa) + B * (sy - ya)
                if e < 0 or (e == 0 and not tl):
                    ok = False
                    break
            out[py * W + px] = ok
    return out


def convexe(poly):
    n = len(poly)
    s = set()
    for i in range(n):
        (x0, y0), (x1, y1), (x2, y2) = poly[i], poly[(i + 1) % n], poly[(i + 2) % n]
        c = (x1 - x0) * (y2 - y1) - (y1 - y0) * (x2 - x1)
        if c:
            s.add(c > 0)
    return len(s) == 1


def couleurs_distinctes(n, rng):
    out = []
    used = {BG, 0}
    while len(out) < n:
        c = rng.randrange(1, 65536)
        if c not in used:
            used.add(c)
            out.append(c)
    return out


def orienter(t, rng, mode):
    """t = (a, b, c) sommets. mode : 'ccw' = D > 0 gardé (rotation seulement), 'cw' = D < 0, 'mix' = au hasard."""
    t = list(t)
    k = rng.randrange(3)
    t = t[k:] + t[:k]
    flip = {'ccw': False, 'cw': True, 'mix': rng.random() < 0.5}[mode]
    return [t[0], t[2], t[1]] if flip else t


def maille(nom, tris, poly, W, H, graine, etat, mode='mix', cb=None):
    """Un cas : tris = liste de triangles ((x, y) ×3, S12.4), poly = polygone de leur réunion (ou None : aucun masque)."""
    rng = random.Random(graine)
    cols = couleurs_distinctes(len(tris), rng)
    T = []
    for t, c in zip(tris, cols):
        T.append(orienter([(x, y, 1000, c) for (x, y) in t], rng, mode))
    n = W * H
    A, B = (cb or 0x012468), (cb or 0x012468) + 0x040000 + 0x2A0
    ZA, ZB = A + 0x080200, B + 0x080200
    mots = []
    for tgt, zt, ordre in ((A, ZA, T), (B, ZB, T[::-1])):
        mots += entete(tgt, zt, W, H, etat, BG, 0)
        for t in ordre:
            mots += tri_mots(*t)
    masque = masque_polygone(poly, W, H) if poly is not None else None
    c = Cas(nom, mots, [(A, n), (B, n), (ZA, n), (ZB, n)], graine=graine, neq=2, bg=BG, W=W, masque=masque,
            notes=f'{len(tris)} triangles, état {etat:#x}, sens {mode}')
    return c


def verif_maille(c):
    """Assertions propres au maillage : A = B, masque = pixels ≠ fond, chaque pixel du masque a la couleur d'un triangle."""
    n = c.zones[0][1]
    a, b = c.exp[0], c.exp[1]
    if (a != b).any():
        faute(f'{c.nom} : le MODELE donne deux images différentes pour l\'ordre direct et inverse ({int((a != b).sum())} pixels : doublons)')
    if c.masque is not None:
        couv = a != BG
        if (couv != (c.masque == 1)).any():
            d = np.flatnonzero(couv != (c.masque == 1))
            faute(f'{c.nom} : le MODELE ne couvre pas le polygone : {d.size} pixels (le 1er : x={d[0] % c.W}, y={d[0] // c.W})')


def ensemble_mai(echelle):
    W, H = 96, 64
    cas = []
    cfg = []

    def rect_tris(x0, y0, x1, y1, diag):
        p00, p10, p11, p01 = (x0, y0), (x1, y0), (x1, y1), (x0, y1)
        return ([(p00, p10, p11), (p00, p11, p01)] if diag == 0 else [(p00, p10, p01), (p10, p11, p01)]), [p00, p10, p11, p01]

    # 1 et 2 : carré 32 x 32 dont les coins sont des centres de pixel : la diagonale à 45 degrés passe par 32 centres (E = 0)
    for k, (diag, mode, etat) in enumerate(((0, 'ccw', 0x0), (1, 'cw', 0x3), (0, 'cw', 0x3), (1, 'ccw', 0x0))):
        t, poly = rect_tris(C(10), C(8), C(42), C(40), diag)
        dg = '\\' if diag == 0 else '/'
        cfg.append(maille(f'carré 32x32 coins sur des centres, diagonale {dg}, {mode}', t, poly, W, H, 500 + k, etat, mode))
    # 3 : rectangle aux coins en 1/16 de pixel quelconques, 8 tirages, 2 diagonales
    rng = random.Random(77)
    for k in range(6):
        x0, y0 = rng.randrange(0, 16 * 30), rng.randrange(0, 16 * 20)
        x1, y1 = x0 + rng.randrange(16, 16 * 50), y0 + rng.randrange(16, 16 * 40)
        t, poly = rect_tris(x0, y0, x1, y1, rng.randrange(2))
        cfg.append(maille(f'rectangle aléatoire {k} ({(x1 - x0) / 16:.2f} x {(y1 - y0) / 16:.2f} px)', t, poly, W, H, 520 + k,
                          rng.choice((0x0, 0x3, 0x1)), 'mix'))
    # 4 : quads d'un pixel de large ou de haut
    t, poly = rect_tris(C(20), C(10), C(21), C(50), 0)
    cfg.append(maille('colonne d\'un pixel de large (centre à centre)', t, poly, W, H, 530, 0x0, 'mix'))
    t, poly = rect_tris(C(5), C(30), C(80), C(31), 1)
    cfg.append(maille('ligne d\'un pixel de haut (centre à centre)', t, poly, W, H, 531, 0x3, 'mix'))
    t, poly = rect_tris(20, 20, 20 + 16 * 40, 20 + 7, 0)
    cfg.append(maille('bande de 7/16 de pixel de haut, longue de 40 px', t, poly, W, H, 532, 0x0, 'mix'))
    # 5 : éventails autour d'un centre
    def eventail(cx, cy, rx, ry, k, ph):
        pts = []
        for i in range(k):
            a = ph + 2 * math.pi * i / k
            pts.append((cx + round(rx * math.cos(a)), cy + round(ry * math.sin(a))))
        tr = [((cx, cy), pts[i], pts[(i + 1) % k]) for i in range(k)]
        return tr, pts
    for k, (cx, cy, rx, ry, nn, ph, etat, mode) in enumerate((
            (C(48), C(32), 16 * 22, 16 * 22, 8, 0.3, 0x0, 'mix'),
            (C(30), C(30), 16 * 25, 16 * 15, 12, 1.1, 0x3, 'mix'),
            (48 * 16 + 5, 32 * 16 + 11, 16 * 20, 16 * 28, 5, 0.0, 0x3, 'ccw'),
            (C(48), C(32), 16 * 20, 16 * 20, 9, 2.0, 0x0, 'cw'))):
        tr, poly = eventail(cx, cy, rx, ry, nn, ph)
        if not convexe(poly):
            faute(f'éventail {k} : polygone non convexe')
        cfg.append(maille(f'éventail de {nn} triangles', tr, poly, W, H, 540 + k, etat, mode))
    # éventail dont le centre et les sommets sont sur des centres de pixel, arêtes à 0, 45, 90 degrés (carré à 8 sommets)
    R = 16 * 20
    cx, cy = C(48), C(32)
    ring = [(cx + R, cy), (cx + R, cy + R), (cx, cy + R), (cx - R, cy + R), (cx - R, cy), (cx - R, cy - R), (cx, cy - R), (cx + R, cy - R)]
    cfg.append(maille('éventail sur un carré à 8 sommets, arêtes à 0, 45 et 90 degrés sur des centres',
                      [((cx, cy), ring[i], ring[(i + 1) % 8]) for i in range(8)], ring, W, H, 550, 0x0, 'mix'))
    cfg.append(maille('même éventail, état 3, sens horaire', [((cx, cy), ring[i], ring[(i + 1) % 8]) for i in range(8)], ring, W, H, 551, 0x3, 'cw'))
    # 5 bis : rangées de plus de 254 pixels (le moteur découpe ses travées à 254 pixels) : cible 320 x 24
    W2, H2 = 320, 24
    for k, (x0, y0, x1, y1, diag, etat, mode) in enumerate((
            (C(4), C(2), C(313), C(21), 0, 0x0, 'mix'),            # 309 px de large : coins sur des centres
            (C(0), C(3), C(300), C(22), 1, 0x3, 'cw'),
            (7, 5, 7 + 16 * 305 + 9, 5 + 16 * 3 + 5, 0, 0x0, 'ccw'))):     # fin (3,3 px de haut), large de 305,6 px
        t, poly = rect_tris(x0, y0, x1, y1, diag)
        cfg.append(maille(f'rectangle large {(x1 - x0) / 16:.1f} px (rangees de plus de 254 pixels), cible {W2}x{H2}', t, poly, W2, H2, 570 + k, etat, mode))
    # 6 : grilles ; sommets frontières alignés (la réunion est un rectangle exact), sommets intérieurs déplacés
    def grille(nx, ny, x0, y0, dx, dy, jit, rng, diag_mode):
        pt = [[(x0 + i * dx, y0 + j * dy) for i in range(nx + 1)] for j in range(ny + 1)]
        for j in range(1, ny):
            for i in range(1, nx):
                pt[j][i] = (pt[j][i][0] + rng.randint(-jit, jit), pt[j][i][1] + rng.randint(-jit, jit))
        tr = []
        for j in range(ny):
            for i in range(nx):
                p00, p10, p11, p01 = pt[j][i], pt[j][i + 1], pt[j + 1][i + 1], pt[j + 1][i]
                d = {'a': 0, 'b': 1, 'alt': (i + j) & 1, 'rnd': rng.randrange(2)}[diag_mode]
                tr += [(p00, p10, p11), (p00, p11, p01)] if d == 0 else [(p00, p10, p01), (p10, p11, p01)]
        return tr, [pt[0][0], pt[0][nx], pt[ny][nx], pt[ny][0]]
    rng = random.Random(88)
    for k, (nx, ny, x0, y0, dx, dy, jit, dm, etat, mode) in enumerate((
            (6, 4, C(6), C(6), 16 * 12, 16 * 12, 0, 'a', 0x0, 'mix'),           # tous les sommets sur des centres : égalités partout
            (6, 4, C(6), C(6), 16 * 12, 16 * 12, 0, 'alt', 0x3, 'mix'),
            (8, 6, 100, 60, 16 * 10 + 5, 16 * 9 + 3, 40, 'rnd', 0x0, 'mix'),   # sommets intérieurs déplacés de ± 2,5 pixels
            (8, 6, 100, 60, 16 * 10 + 5, 16 * 9 + 3, 40, 'rnd', 0x3, 'ccw'),
            (10, 8, C(2), C(2), 16 * 9, 16 * 7, 30, 'rnd', 0x0, 'cw'),
            (12, 10, 16 * 3 + 9, 16 * 2 + 5, 16 * 7 + 1, 16 * 6 + 2, 24, 'rnd', 0x3, 'mix'),
            (3, 2, 0, 0, 16 * 30, 16 * 30, 0, 'b', 0x0, 'mix'))):              # une grille qui commence au coin (0, 0), bord de la cible
        tr, poly = grille(nx, ny, x0, y0, dx, dy, jit, rng, dm)
        if max(p[0] for p in poly) > 16 * W or max(p[1] for p in poly) > 16 * H:
            poly_ = poly
            # le polygone dépasse la cible : le masque est tout de même calculé (et découpé à la cible)
        cfg.append(maille(f'grille {nx}x{ny} ({len(tr)} triangles), sommets déplacés de ±{jit}/16 px', tr, poly, W, H, 560 + k, etat, mode))
    return cfg


# ----------------------------------------------------------------------------------------------------------------------
#  Ensemble « z »
# ----------------------------------------------------------------------------------------------------------------------
def quad_plan(x0, y0, x1, y1, f, c, diag=0):
    """Deux triangles couvrant le rectangle (S12.4) ; z des coins = f(x, y) entier (plan : f affine à coefficients entiers)."""
    p = [(x0, y0), (x1, y0), (x1, y1), (x0, y1)]
    v = [(x, y, f(x, y), c) for (x, y) in p]
    return [(v[0], v[1], v[2]), (v[0], v[2], v[3])] if diag == 0 else [(v[0], v[1], v[3]), (v[1], v[2], v[3])]


def ensemble_z():
    cas = []
    W, H = 64, 48
    n = W * H
    A, B, Cc, Dd = 0x012468, 0x062000, 0x0A2000, 0x0E2000
    Z = 0x1F0000 + 0x10
    zones4 = [(A, n), (B, n), (Cc, n), (Dd, n), (Z, n)]
    cA, cB, cC, cD, cE, cF, cG = 0xF800, 0x07E0, 0x001F, 0xFFE0, 0x07FF, 0xF81F, 0x8410

    def passes(nom, jeux, etat=3, zinit=0, graine=700, bg=BG, **kw):
        """jeux = liste de listes de triangles (un jeu par cible couleur A, B, C, D) ; le plan Z est partagé et effacé avant chaque passe."""
        mots = []
        for tgt, tris in zip((A, B, Cc, Dd), jeux):
            mots += entete(tgt, Z, W, H, etat, bg, zinit)
            for t in tris:
                mots += tri_mots(*t)
        k = len(jeux)
        return Cas(nom, mots, [(A, n), (B, n), (Cc, n), (Dd, n)][:k] + [(Z, n)], graine=graine, neq=k, bg=bg, W=W, **kw)

    # --- Z1 : deux plans qui se croisent, dessinés dans les deux ordres ---
    for s in range(1, 400):
        rng = random.Random(1000 + s)
        a1 = rng.randrange(300, 900)                # pente (z par pixel) du plan 1, croissant avec x
        b1 = rng.randrange(-150, 150)
        a2 = -rng.randrange(300, 900)
        b2 = rng.randrange(-150, 150)
        f1 = lambda x, y, a=a1, b=b1: 6000 + a * (x // 16 + 8) + b * (y // 16 + 8)
        f2 = lambda x, y, a=a2, b=b2: 50000 + a * (x // 16 + 8) + b * (y // 16 + 8)
        coins = (-16 * 8, -16 * 8, 16 * (W + 8), 16 * (H + 8))
        if not all(0 <= f(x, y) <= 65535 for f in (f1, f2) for x in (coins[0], coins[2]) for y in (coins[1], coins[3])):
            continue
        P1 = quad_plan(*coins, f1, cA, 0)
        P2 = quad_plan(*coins, f2, cB, rng.randrange(2))
        c = passes('deux plans qui se croisent, ordre 1-2 puis 2-1 : même image', [P1 + P2, P2 + P1], graine=701)
        executer(c)
        if (c.exp[0] == c.exp[1]).all() and len(np.unique(c.exp[0])) == 2:
            cas.append(c)
            break
    else:
        faute('Z1 : pas de tirage sans égalité de Z')
    # --- Z2 : trois plans inclinés quelconques, quatre ordres ---
    for s in range(1, 3000):
        rng = random.Random(2000 + s)
        plans = []
        for col in (cA, cB, cC):
            z0, ax, ay = rng.randrange(2000, 60000), rng.randrange(-700, 700), rng.randrange(-700, 700)
            f = lambda x, y, z0=z0, ax=ax, ay=ay: z0 + ax * (x // 16) + ay * (y // 16)
            plans.append((f, col))
        coins = (-16 * 4, -16 * 4, 16 * (W + 4), 16 * (H + 4))
        if not all(0 <= f(x, y) <= 65535 for f, _ in plans for x in (coins[0], coins[2]) for y in (coins[1], coins[3])):
            continue
        tr = [quad_plan(*coins, f, col, rng.randrange(2)) for f, col in plans]
        ordres = [(0, 1, 2), (2, 1, 0), (1, 2, 0), (1, 0, 2)]
        c = passes('trois plans inclinés, quatre ordres : même image', [sum((tr[i] for i in o), []) for o in ordres], graine=702)
        executer(c)
        if all((c.exp[0] == c.exp[i]).all() for i in range(1, 4)) and len(np.unique(c.exp[0])) == 3:
            cas.append(c)
            break
    else:
        faute('Z2 : pas de tirage')
    # --- Z3 : plans parallèles distants de 1 (le plus proche gagne, quel que soit l'ordre) ---
    f = lambda x, y: 20000 + 37 * (x // 16) + 11 * (y // 16)
    coins = (-16 * 4, -16 * 4, 16 * (W + 4), 16 * (H + 4))
    q1 = quad_plan(*coins, f, cA, 0)
    q2 = quad_plan(*coins, lambda x, y: f(x, y) + 1, cB, 1)
    q3 = quad_plan(*coins, lambda x, y: f(x, y) - 1, cC, 0)
    c = passes('trois plans parallèles à 1 d\'écart : le plus proche gagne dans les 3 ordres',
               [q1 + q2 + q3, q3 + q2 + q1, q2 + q1 + q3], graine=703)
    executer(c)
    if not all((c.exp[0] == c.exp[i]).all() for i in (1, 2)) or set(np.unique(c.exp[0])) != {cB}:
        faute(f'{c.nom} : le modèle ne donne pas le plan le plus proche partout')
    cas.append(c)
    # --- Z4 : test strict : même z -> le premier reste ; z + 1 -> le suivant ; z égal de nouveau -> reste ---
    coins = (16 * 6, 16 * 6, 16 * 58, 16 * 40)
    mk = lambda z, col, d=0: quad_plan(*coins, lambda x, y, z=z: z, col, d)
    seq = mk(1000, cA) + mk(1000, cB, 1) + mk(1001, cC) + mk(1000, cD) + mk(1001, cE, 1) + mk(1002, cF)
    c = Cas('test strict : à z égal le premier reste, z + 1 passe', entete(A, Z, W, H, 3, BG, 0) + sum((tri_mots(*t) for t in seq), []),
            [(A, n), (Z, n)], graine=704, bg=BG, W=W)
    executer(c)
    inside = c.exp[0] != BG
    if set(np.unique(c.exp[0][inside])) != {cF}:
        faute(f'{c.nom} : le dernier plan (z = 1002) devrait gagner partout')
    cas.append(c)
    # variantes à z constant : un triangle de z = 0 ne passe jamais contre un Z effacé à 0 ; z = 1 passe
    t0 = mk(0, cA)
    t1 = mk(1, cB)
    c = Cas('z = 0 ne passe jamais (Z effacé à 0, test strict) ; z = 1 passe', entete(A, Z, W, H, 3, BG, 0) + sum((tri_mots(*t) for t in t0), [])
            + sum((tri_mots(*t) for t in t1), []), [(A, n), (Z, n)], graine=705, bg=BG, W=W)
    executer(c)
    if cA in np.unique(c.exp[0]):
        faute(f'{c.nom} : le plan z = 0 a été dessiné')
    cas.append(c)
    c = Cas('Z effacé à 0xFFFF : rien ne passe, même z = 65535 ; Z effacé à 0xFFFE : z = 65535 passe',
            entete(A, Z, W, H, 3, BG, 0xFFFF) + sum((tri_mots(*t) for t in mk(65535, cA)), [])
            + clear(2, 0, 0xFFFE) + sum((tri_mots(*t) for t in mk(65535, cB)), []), [(A, n), (Z, n)], graine=706, bg=BG, W=W)
    executer(c)
    if cA in np.unique(c.exp[0]) or cB not in np.unique(c.exp[0]):
        faute(f'{c.nom} : comportement inattendu du modèle')
    cas.append(c)
    # --- Z5 : SET_STATE (R13) : écriture Z sans test, test sans écriture, ni l'un ni l'autre ---
    def decale(dx, dy):
        return (16 * (6 + dx), 16 * (6 + dy), 16 * (46 + dx), 16 * (36 + dy))
    mots = entete(A, Z, W, H, 3, BG, 0)
    mots += set_state(2) + sum((tri_mots(*t) for t in quad_plan(*decale(0, 0), lambda x, y: 500, cA)), [])
    mots += sum((tri_mots(*t) for t in quad_plan(*decale(4, 3), lambda x, y: 100, cB, 1)), [])           # sans test : écrase, Z = 100
    mots += set_state(3) + sum((tri_mots(*t) for t in quad_plan(*decale(8, 6), lambda x, y: 300, cC)), [])  # 300 > 100 passe, Z = 300 (sur B) ; 300 < 500 non (hors B : A a Z 500)
    mots += set_state(1) + sum((tri_mots(*t) for t in quad_plan(*decale(12, 9), lambda x, y: 700, cD)), [])  # test sans écriture : Z reste
    mots += sum((tri_mots(*t) for t in quad_plan(*decale(16, 2), lambda x, y: 400, cE, 1)), [])               # relit le même Z (non écrit par D)
    mots += set_state(0) + sum((tri_mots(*t) for t in quad_plan(*decale(2, 12), lambda x, y: 1, cF)), [])     # ni test ni écriture
    mots += set_state(3) + sum((tri_mots(*t) for t in quad_plan(*decale(10, 14), lambda x, y: 450, cG)), [])
    c = Cas('SET_STATE : écriture Z sans test, test sans écriture, ni l\'un ni l\'autre (R13)', mots, [(A, n), (Z, n)], graine=707, bg=BG, W=W)
    executer(c)
    pre = set(np.unique(c.exp[0]))
    if not {cA, cB, cC, cD, cE, cF, cG} <= pre:
        faute(f'{c.nom} : toutes les couleurs devraient rester visibles (reste {sorted(pre)})')
    cas.append(c)
    # --- Z6 : Gouraud aux sommets ---
    def gtri(p0, p1, p2, z=(30000, 30000, 30000)):
        return (p0 + (z[0], 0xF800), p1 + (z[1], 0x07E0), p2 + (z[2], 0x001F))
    gs = [gtri((C(2), C(2)), (C(60), C(4)), (C(10), C(44))), gtri((C(60), C(44)), (C(8), C(46)), (C(58), C(3)), (20000, 40000, 60000)),
          gtri((16 * 4 + 5, 16 * 5 + 5), (16 * 30 + 3, 16 * 20 + 1), (16 * 6 + 1, 16 * 40 + 7))]
    c = Cas('Gouraud (état 7) : rouge, vert, bleu aux sommets, deux sens de rotation, Z interpolé',
            entete(A, Z, W, H, 7, BG, 0) + sum((tri_mots(*t) for t in gs), []), [(A, n), (Z, n)], graine=708, bg=BG, W=W)
    executer(c)
    cas.append(c)
    # Gouraud, trois couleurs égales : couleur uniforme exacte ; deux couleurs : dégradé
    same = [((C(3), C(3), 100, 0x4A69), (C(60), C(10), 100, 0x4A69), (C(20), C(44), 100, 0x4A69))]
    c = Cas('Gouraud, trois sommets de même couleur : couleur uniforme', entete(A, Z, W, H, 7, BG, 0) + sum((tri_mots(*t) for t in same), []),
            [(A, n), (Z, n)], graine=709, bg=BG, W=W)
    executer(c)
    vals = set(np.unique(c.exp[0])) - {BG}
    if vals != {0x4A69} and vals != {0x4A68} and len(vals) != 1:
        faute(f'{c.nom} : le modèle ne donne pas une couleur uniforme : {sorted(vals)}')
    cas.append(c)
    ext = [((C(1), C(1), 0, 0x0000), (C(62), C(2), 65535, 0xFFFF), (C(3), C(46), 32768, 0x07E0)),
           ((C(62), C(46), 65535, 0xF81F), (C(2), C(45), 0, 0x07FF), (C(60), C(1), 40000, 0xFFE0))]
    c = Cas('Gouraud : couleurs extrêmes (noir, blanc, vert, magenta, cyan, jaune), Z de 0 à 65535',
            entete(A, Z, W, H, 7, BG, 0) + sum((tri_mots(*t) for t in ext), []), [(A, n), (Z, n)], graine=710, bg=BG, W=W)
    executer(c)
    cas.append(c)
    # Gouraud + test Z : trois plans colorés (une couleur par coin, communes aux deux triangles du carré), deux ordres
    for s in range(1, 3000):
        rng = random.Random(3000 + s)
        coins = (-16 * 4, -16 * 4, 16 * (W + 4), 16 * (H + 4))
        tr = []
        for _ in range(3):
            z0, ax, ay = rng.randrange(2000, 60000), rng.randrange(-600, 600), rng.randrange(-600, 600)
            f = lambda x, y, z0=z0, ax=ax, ay=ay: z0 + ax * (x // 16) + ay * (y // 16)
            if not all(0 <= f(x, y) <= 65535 for x in (coins[0], coins[2]) for y in (coins[1], coins[3])):
                break
            cc = {(x, y): rng.randrange(65536) for x in (coins[0], coins[2]) for y in (coins[1], coins[3])}
            q = quad_plan(*coins, f, 0, rng.randrange(2))
            tr.append([tuple((v[0], v[1], v[2], cc[(v[0], v[1])]) for v in t) for t in q])
        else:
            c = passes('Gouraud avec test Z : trois plans colorés, deux ordres', [sum(tr, []), sum(tr[::-1], [])], etat=7, graine=711)
            executer(c)
            if (c.exp[0] == c.exp[1]).all():
                cas.append(c)
                break
    else:
        faute('Z7 : pas de tirage')
    return cas


# ----------------------------------------------------------------------------------------------------------------------
#  Ensemble « 720 » : plusieurs centaines de triangles avec Z sur une cible 640 x 360
# ----------------------------------------------------------------------------------------------------------------------
def ensemble_720(n_tri):
    W, H = 640, 360
    cb, zb = 0x200000, 0x280200
    rng = random.Random(720)
    mots = entete(cb, zb, W, H, 3, 0x0000, 0)
    etat = 3
    box = 0
    for i in range(n_tri):
        if i % 17 == 0:
            etat = rng.choice((3, 3, 7, 0xB, 0xF, 1, 2))
            mots += set_state(etat)
        s = rng.choice((14, 25, 40, 60, 60, 90))
        cx, cy = rng.randrange(-20, W + 20), rng.randrange(-20, H + 20)
        zc = rng.randrange(2000, 60000)
        verts = []
        for _ in range(3):
            x, y = 16 * cx + rng.randrange(-16 * s, 16 * s + 1), 16 * cy + rng.randrange(-16 * s, 16 * s + 1)
            verts.append((max(-32768, min(32767, x)), max(-32768, min(32767, y)), max(0, min(65535, zc + rng.randrange(-4000, 4001))),
                          rng.randrange(65536)))
        mots += tri_mots(*verts)
        if i % 70 == 35:                                   # un triangle large (rangées de plus de 254 pixels : travées coupées)
            y = rng.randrange(10, H - 40)
            mots += set_state(rng.choice((3, 7)))
            mots += tri_mots((16 * rng.randrange(-30, 30), 16 * y, rng.randrange(20000, 60000), rng.randrange(65536)),
                             (16 * rng.randrange(W - 40, W + 30), 16 * (y + rng.randrange(0, 6)), rng.randrange(20000, 60000), rng.randrange(65536)),
                             (16 * rng.randrange(100, 500), 16 * (y + rng.randrange(14, 30)), rng.randrange(20000, 60000), rng.randrange(65536)))
            mots += set_state(etat)
    c = Cas(f'{n_tri} triangles avec Z sur 640x360', mots, [(cb, W * H), (zb, W * H)], graine=720, bg=0, W=W)
    return [c]


ENS = {
    'ale': lambda a: ensemble_ale(a.echelle),
    'rej': lambda a: ensemble_rej(),
    'mai': lambda a: ensemble_mai(a.echelle),
    'zed': lambda a: ensemble_z(),
    '720': lambda a: ensemble_720(a.n720),
}


def main():
    import argparse
    ap = argparse.ArgumentParser()
    ap.add_argument('-o', default=OUT)
    ap.add_argument('--ens', default='ale,rej,mai,zed,720')
    ap.add_argument('--sans-mini', action='store_true')
    ap.add_argument('--echelle', type=float, default=1.0)
    ap.add_argument('--n720', type=int, default=330)
    ap.add_argument('--liste', action='store_true')
    a = ap.parse_args()
    for ens in a.ens.split(','):
        cas = ENS[ens](a)
        if a.liste:
            for k, c in enumerate(cas):
                print(f'{ens} {k:3d} {c.nom}')
            continue
        for c in cas:
            if c.exp is None:
                executer(c, mini=not a.sans_mini and ens != '720')
            if ens == 'mai':
                verif_maille(c)
        txt = ecrire(ens, cas, a.o)
        print(f'{ens} : {len(cas)} cas')
        for t in txt:
            print('   ', t)
    if erreurs:
        print(f'ECHEC du générateur : {len(erreurs)} erreur(s)')
        sys.exit(1)


if __name__ == '__main__':
    main()
