#!/usr/bin/env python3
# =============================================================================
#  IM-1, carte graphique, étape 9e : TRANSPARENCE 50 % (SET_STATE[5] pour les triangles, BLIT p[1] ; rapport 16 §15.4) : listes de commandes,
#  mémoire initiale et résultat attendu (vérificateur, d'après le rapport 16 §10, §11, §15, §25 et les règles R43-R46 du modèle)
# =============================================================================
#  Écrit les fichiers lus par tb_gtransp.v (dossier build/verif/, ou celui donné par -o), préfixe « gtr_ ». Quatre ENSEMBLES de cas, un par banc :
#    tri  tb_gtransp_tri    triangles transparents : plats, Gouraud, tramés, texturés, avec et sans Z (états 0x21, 0x22, 0x23…), valeurs exactes
#                           de moy() à la main, alternance bit 5 = 0 / 1 dans une même liste, CLEAR / FILL_RECT / LINE avec le bit 5 (restent
#                           opaques), rejets, rangées de plus de 254 pixels, cible découpée, petits triangles, maillages de TRI_TEX voisins
#                           (aucun pixel peint deux fois : sinon la moyenne serait faite deux fois), cube 3D (SET_MATRIX, VERTEX, TRI)
#    blt  tb_gtransp_blit   BLIT p[1] : surfaces différentes (parités de base, de largeur, de décalage), même surface qui se recouvre dans les
#                           8 directions, KEY testée sur la SOURCE, p[7:2] ignorés, découpage, gros BLIT de plusieurs segments (> 1 020 pixels),
#                           répétitions, mélange avec triangles, CLEAR, FILL_RECT, LINE
#    ale  tb_gtransp_ale    listes aléatoires : celles de gen_tex.liste_aleatoire (états à 6 bits) et celles de gfx_model.liste_aleatoire(transp=True)
#    720  tb_gtransp720     720p réel : triangles à bit 5 alterné, LOAD_TEX et BLIT p[1] (source ≠ cible, et même surface qui se recouvre)
#
#  Fichiers : mêmes formats que gen_tex.py (voir son en-tête), préfixe « gtr_ » : gtr_E_meta.hex, gtr_E_k.cmd.hex / .ini.hex / .exp.hex / .msk.hex.
#
#  CALCUL DE RÉFÉRENCE INDÉPENDANT : la classe MiniT = Mini de gen_tex.py (écrite d'après le rapport, entiers Python, pixel par pixel) PLUS
#    - la moyenne ((a & 0xF7DE) >> 1) + ((b & 0xF7DE) >> 1) appliquée par `tri` à chaque pixel qui passe le test Z, quand SET_STATE[5] = 1 :
#      moy(couleur calculée, couleur présente dans la cible AVANT cette écriture) ; le tramage est fait avant la moyenne (§15.4) ;
#    - le BLIT (SET_TARGET p = 2, SET_KEY, 0x05) écrit d'après le §10.3 : tous les pixels copiés (source ET destination dans leurs surfaces ;
#      KEY testée sur la couleur de la SOURCE si p[0]) sont lus, source et destination, AVANT la première écriture ; puis écrits (moy si p[1]).
#  Le résultat de MiniT est CE QUE LE BANC ATTEND. Le même cas tourne dans gfx_model.Moteur(tex=True, tri_2d=True, geo=True, transp=True) : tout
#  écart (mémoire, GFX_REJ, GFX_PIX, GFX_CERR) est affiché (« ECART modèle ») et fait échouer le script.
#
#  HYPOTHÈSES (le rapport ne les écrit pas ; mêmes que R43-R46 de gfx_model.Moteur) :
#   Y1  le plan Z et le plan couleur d'un même triangle ne se recouvrent jamais (R17, résultat non défini) ; deux surfaces de BLIT de bases
#       différentes ne se recouvrent jamais en mémoire (§10.3 : non défini) ; « même surface » = même base ET même largeur ET même hauteur.
#   Y2  un pixel transparent de triangle compte comme un pixel écrit dans GFX_PIX (couleur + Z éventuel) ; la lecture de la cible ne compte pas ;
#       un pixel de BLIT = KEY (p[0] = 1) n'est ni écrit ni compté.
#   Y3  les p[7:2] d'un BLIT sont ignorés ; CLEAR, FILL_RECT et LINE ignorent SET_STATE (R4).
#
#  Options : -o dossier ; --ens tri,blt,ale,720 ; --sans-modele ; --sans-mini720 (l'attendu 720 vient alors du modèle seul) ; --n720 N ; --echelle F ; --liste.
# =============================================================================
import inspect
import os
import random
import sys
import textwrap

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(ROOT, 'outils'))
sys.path.insert(0, HERE)
import gfx_model as G
import gen_tex as GX           # Mini, Cas, écriture des commandes, listes aléatoires de triangles
import gen_tri as T
import gen_geo as GG

MEMSIZE = GX.MEMSIZE
MASK22 = GX.MASK22
META = GX.META
OUT = os.path.join(ROOT, 'build', 'verif')
PFX = 'gtr'
erreurs = GX.erreurs
ecarts = GX.ecarts
faute = GX.faute
H = GX.H
u16 = GX.u16
_s16 = GX._s16
set_target, set_state, fill_rect, clear, line = GX.set_target, GX.set_state, GX.fill_rect, GX.clear, GX.line
tri_2d, tri_tex, quad_2d, quad_tex, load_tex, entete, c565 = GX.tri_2d, GX.tri_tex, GX.quad_2d, GX.quad_tex, GX.load_tex, GX.entete, GX.c565
Cas = GX.Cas
PAL = [0x0000, 0xFFFF, 0xF800, 0x07E0, 0x001F, 0x7BEF, 0xF7DE, 0x8410, 0xFFE0, 0x07FF, 0xF81F]
GX.LEN[0x05] = 7                                # BLIT : 6 mots de paramètres (Mini de gen_tex ne connaissait pas le BLIT)


def moy(a, b):
    """§15.4 : moy(a, b) = ((a & 0xF7DE) >> 1) + ((b & 0xF7DE) >> 1)."""
    return ((a & 0xF7DE) >> 1) + ((b & 0xF7DE) >> 1)


# ----------------------------------------------------------------------------------------------------------------------
#  MiniT : Mini + transparence + BLIT
# ----------------------------------------------------------------------------------------------------------------------
def _tri_transparent():
    """`tri` de Mini avec UNE ligne de plus : la moyenne avec la cible, juste avant l'écriture de la couleur (donc après le test Z et après le tramage)."""
    src = textwrap.dedent(inspect.getsource(GX.Mini.tri))
    cible = "self.mem[(base + py * W + px) & MASK22] = col"
    assert src.count(cible) == 1, "Mini.tri a changé : le motif de l'écriture de la couleur est introuvable"
    ligne = [l for l in src.split("\n") if cible in l][0]
    ind = ligne[:len(ligne) - len(ligne.lstrip())]
    ajout = (ind + "if self.etat & 32:\n" + ind + "    col = moy(col, int(self.mem[(base + py * W + px) & MASK22]))\n")
    src = src.replace(ligne, ajout + ligne)
    ns = dict(GX.__dict__)
    ns['moy'] = moy
    exec(src, ns)
    return ns['tri']


class MiniT(GX.Mini):
    def __init__(self, mem):
        super().__init__(mem)
        self.sb = (0, 0, 0)
        self.key = 0
        self.nblit = 0                       # BLIT qui ont écrit au moins un pixel

    tri = _tri_transparent()

    def cmd(self, code, p, a):
        if code == 1 and p & 3 == 2:         # SET_TARGET source
            self.sb = (((((a[0] & 0x3F) << 16) | a[1]) & ~1), a[2], a[3])
        elif code == 6:                      # SET_KEY
            self.key = a[0]
        elif code == 5:
            self.blit(p, a)
        else:
            super().cmd(code, p, a)

    def blit(self, p, a):
        sbase, sW, sH = self.sb
        base, W, Ht = self.cb
        sx, sy, w, h, dx, dy = (_s16(v) for v in a[:6])
        if w <= 0 or h <= 0:
            return
        i0, i1 = max(0, -sx, -dx), min(w, sW - sx, W - dx)         # colonnes dont la source ET la destination sont dans leurs surfaces
        j0, j1 = max(0, -sy, -dy), min(h, sH - sy, Ht - dy)
        lus = []
        for j in range(j0, j1):
            for i in range(i0, i1):
                sa = (sbase + (sy + j) * sW + sx + i) & MASK22
                da = (base + (dy + j) * W + dx + i) & MASK22
                lus.append((da, int(self.mem[sa]), int(self.mem[da])))       # TOUT est lu avant la première écriture
        ecrits = 0
        for da, s, d in lus:
            if p & 1 and s == self.key:                                      # KEY testée sur la couleur de la SOURCE
                continue
            self.mem[da] = moy(s, d) if p & 2 else s                         # p[7:2] ignorés
            ecrits += 1
        self.pix += ecrits
        if ecrits:
            self.nblit += 1


GX.Mini = MiniT                         # maille_tex (gen_tex) appelle executer(), qui appelle Mini : tout est remplacé plus bas


def executer(cas, mini=True, modele=True):
    """Attendu = MiniT ; comparaison avec gfx_model.Moteur(tex=True, tri_2d=True, geo=True, transp=True)."""
    mem = np.zeros(MEMSIZE, dtype=np.uint16)
    ini = []
    zs = sorted((b, n) for b, n in cas.zones)
    for (b0, n0), (b1, n1) in zip(zs, zs[1:]):
        if b0 + n0 > b1:
            faute(f'{cas.nom} : zones qui se recouvrent {b0:#x}+{n0} et {b1:#x}')
    for i, (b, n) in enumerate(cas.zones):
        if b + n > MEMSIZE:
            faute(f'{cas.nom} : zone hors de la SDRAM {b:#x}+{n}')
        if i in cas.ini_fn:
            z = np.asarray(cas.ini_fn[i], dtype=np.uint16)
            assert len(z) == n, (cas.nom, i, len(z), n)
        else:
            z = np.random.RandomState(cas.graine * 131 + i).randint(0, 65536, n).astype(np.uint16)
        ini.append(z)
        mem[b:b + n] = z
    mem0 = mem.copy()
    cas.ini = ini
    cas.nblit = 0
    if mini:
        m1 = mem0.copy()
        mi = MiniT(m1)
        mi.execute(cas.mots)
        cas.rej, cas.cerr, cas.pix_mots, cas.ntri, cas.nblit = mi.rej, mi.cerr, mi.pix, mi.ntri, mi.nblit
        cas.exp = [m1[b:b + n].copy() for b, n in cas.zones]
        # garde-fou : rien n'est lu ni écrit hors des zones du cas
        m1b = np.full(MEMSIZE, 0x5AC3, dtype=np.uint16)
        for (b, n), z in zip(cas.zones, ini):
            m1b[b:b + n] = z
        MiniT(m1b).execute(cas.mots)
        mask = np.ones(MEMSIZE, dtype=bool)
        for (b, n) in cas.zones:
            mask[b:b + n] = False
        if (m1[mask] != 0).any():
            faute(f'{cas.nom} : le cas écrit hors de ses zones (adresse {int(np.flatnonzero(mask & (m1 != 0))[0]):#x})')
        for (b, n), x in zip(cas.zones, cas.exp):
            if (m1b[b:b + n] != x).any():
                faute(f'{cas.nom} : le résultat dépend de la mémoire hors des zones du cas')
                break
    if modele:
        m2 = mem0.copy()
        e = G.Moteur(m2, tri_2d=True, geo=True, tex=True, transp=True)
        e.execute(cas.mots)
        if mini:
            if e.compteurs['rej'] != cas.rej:
                ecarts.append(f'{cas.nom} : GFX_REJ du modèle {e.compteurs["rej"]}, de MiniT {cas.rej}')
            if e.compteurs['cerr'] != cas.cerr:
                ecarts.append(f'{cas.nom} : GFX_CERR du modèle {e.compteurs["cerr"]}, de MiniT {cas.cerr}')
            if e.compteurs['pix'] != cas.pix_mots:
                ecarts.append(f'{cas.nom} : mots écrits du modèle {e.compteurs["pix"]}, de MiniT {cas.pix_mots}')
            for (b, n), x in zip(cas.zones, cas.exp):
                d = np.flatnonzero(m2[b:b + n] != x)
                if d.size:
                    W = cas.W or 1
                    ecarts.append(f'{cas.nom} : zone {b:#x} : {d.size} mots différents entre MiniT et le modèle, le premier à +{d[0]} '
                                  f'(pixel ({d[0] % W}, {d[0] // W})) : MiniT {int(x[d[0]]):#06x}, modèle {int(m2[b + d[0]]):#06x}')
        else:
            cas.rej, cas.cerr, cas.pix_mots, cas.ntri = e.compteurs['rej'], e.compteurs['cerr'], e.compteurs['pix'], 0
            cas.exp = [m2[b:b + n].copy() for b, n in cas.zones]
    elif not mini:
        faute(f'{cas.nom} : aucun calcul')
    cas.pix = (cas.pix_mots >> 8) & 0xFFFF
    if cas.rej_voulu is not None and cas.rej != cas.rej_voulu:
        faute(f'{cas.nom} : {cas.rej} rejets, {cas.rej_voulu} voulus')
    if cas.pix_voulu is not None and cas.pix_mots != cas.pix_voulu:
        faute(f'{cas.nom} : {cas.pix_mots} mots écrits, {cas.pix_voulu} voulus')
    if cas.cerr_voulu is not None and cas.cerr != cas.cerr_voulu:
        faute(f'{cas.nom} : {cas.cerr} commandes inconnues, {cas.cerr_voulu} voulues')
    if cas.dessine_voulu is not None and mini and ((cas.ntri + cas.nblit > 0) != cas.dessine_voulu):
        faute(f'{cas.nom} : {"rien de dessiné" if cas.ntri + cas.nblit == 0 else "du dessin"} (voulu : {"oui" if cas.dessine_voulu else "non"})')
    if cas.split:
        m3 = MiniT(np.zeros(MEMSIZE, dtype=np.uint16))
        m3.execute(cas.mots[:cas.split])
        if m3.rej != cas.rej_split:
            faute(f'{cas.nom} : GFX_REJ à la coupure {m3.rej}, {cas.rej_split} voulus')
    return cas


GX.executer = executer                  # pour maille_tex


def sensible(cas, *zone_idx):
    for j in zone_idx:
        if (cas.exp[j] == cas.ini[j]).all():
            faute(f'{cas.nom} : zone {j} inchangée : le cas ne fait rien')


def px(cas, zone, x, y, voulu, W=None):
    """Assertion à la main : le pixel (x, y) de la zone attendue vaut `voulu`."""
    W = W or cas.W
    v = int(cas.exp[zone][y * W + x])
    if v != voulu:
        faute(f'{cas.nom} : pixel ({x}, {y}) = {v:#06x}, {voulu:#06x} voulu (calcul à la main)')


def ecrire(ens, cas_liste, out):
    os.makedirs(out, exist_ok=True)
    meta = [len(cas_liste)]
    txt = []
    for k, c in enumerate(cas_liste):
        with open(os.path.join(out, f'{PFX}_{ens}_{k}.cmd.hex'), 'w') as f:
            f.write(''.join(f'{w:04x}\n' for w in c.mots))
        with open(os.path.join(out, f'{PFX}_{ens}_{k}.ini.hex'), 'w') as f:
            for z in c.ini:
                f.write(''.join(f'{int(v):04x}\n' for v in z))
        with open(os.path.join(out, f'{PFX}_{ens}_{k}.exp.hex'), 'w') as f:
            for z in c.exp:
                f.write(''.join(f'{int(v):04x}\n' for v in z))
        if c.masque is not None:
            with open(os.path.join(out, f'{PFX}_{ens}_{k}.msk.hex'), 'w') as f:
                f.write(''.join(f'{int(v)}\n' for v in c.masque))
        rec = [0] * META
        rec[0], rec[1] = len(c.mots), len(c.zones)
        for j, (b, n) in enumerate(c.zones):
            rec[2 + 2 * j], rec[3 + 2 * j] = b, n
        rec[14], rec[15], rec[16], rec[17], rec[18] = c.rej - c.rej_split, c.pix, c.neq, c.bg, c.W
        rec[19], rec[20], rec[21], rec[22] = c.split, c.rej_split, 1 if c.masque is not None else 0, c.cerr
        meta += rec
        txt.append(f'{k:3d} {c.nom} : {len(c.mots)} mots, {c.ntri} triangles, {c.nblit} BLIT, {c.rej} rejetés, {c.cerr} inconnues, '
                   f'{c.pix_mots} mots écrits (GFX_PIX {c.pix})  {c.notes}')
    with open(os.path.join(out, f'{PFX}_{ens}_meta.hex'), 'w') as f:
        f.write(''.join(f'{v:08x}\n' for v in meta))
    with open(os.path.join(out, f'{PFX}_{ens}_cases.txt'), 'w') as f:
        f.write('\n'.join(txt) + '\n')
    return txt


# ----------------------------------------------------------------------------------------------------------------------
#  Commandes en plus
# ----------------------------------------------------------------------------------------------------------------------
def blit(p, sx, sy, w, h, dx, dy):
    return [H(5, p)] + [u16(v) for v in (sx, sy, w, h, dx, dy)]


def set_key(c):
    return [H(6), u16(c)]


def pal_init(n, graine, forte=8):
    """Contenu initial à peu de couleurs (KEY tombe souvent) : palette PAL, 1 pixel sur `forte` au hasard."""
    rs = np.random.RandomState(graine)
    v = np.array(PAL, dtype=np.uint16)[rs.randint(0, len(PAL), n)]
    m = rs.randint(0, forte, n) == 0
    v[m] = rs.randint(0, 65536, int(m.sum())).astype(np.uint16)
    return v


def rnd_tri_petit(rng, W, Ht, smax=3):
    cx, cy, s = rng.randrange(-2, W + 2), rng.randrange(-2, Ht + 2), rng.randrange(1, smax + 1)
    z0 = rng.randrange(1000, 60000)
    pts = [(16 * cx + rng.randrange(-16 * s, 16 * s + 1), 16 * cy + rng.randrange(-16 * s, 16 * s + 1), z0 + rng.randrange(-300, 301),
            rng.randrange(65536)) for _ in range(3)]
    return pts


# ----------------------------------------------------------------------------------------------------------------------
#  Ensemble « tri » : triangles transparents
# ----------------------------------------------------------------------------------------------------------------------
def ensemble_tri(echelle):
    cas = []
    W, Ht = 64, 48

    def ajoute(nom, mots, zones, **kw):
        c = Cas(nom, mots, zones, graine=1100 + len(cas), W=kw.pop('W', W), **kw)
        executer(c)
        cas.append(c)
        return c
    A, ZA, TX = 0x012468, 0x032468, 0x052468          # cible 64x48, plan Z, texture : zones disjointes
    n = lambda k: max(2, int(k * echelle))

    # ---- 1 : valeurs exactes de moy() calculées à la main ----
    mots = set_target(0, A, W, Ht) + set_state(0x00) + clear(1, 0x1111, 0)
    for k, bgc in enumerate((0x0000, 0xFFFF, 0x07E0, 0x001F)):
        mots += fill_rect(16 * k, 0, 16, Ht, bgc)
    mots += set_state(0x20)
    for k, col in enumerate((0xF800, 0xFFFF, 0xF800, 0x001F)):
        mots += quad_2d(16 * 16 * k, 0, 16 * 16 * (k + 1), 16 * Ht, 1000, col)
    c = ajoute('moy à la main : 4 fonds (0000, FFFF, 07E0, 001F) sous 4 quadrilatères plats F800, FFFF, F800, 001F, état 0x20', mots, [(A, W * Ht)],
               rej=0, dessine=True)
    for k, voulu in enumerate((0x7800, 0xF7DE, 0x7BE0, 0x001E)):         # moy(F800, 0000), moy(FFFF, FFFF), moy(F800, 07E0), moy(001F, 001F)
        px(c, 0, 16 * k + 8, 24, voulu)
        px(c, 0, 16 * k, 0, voulu)                                       # coin haut-gauche : diagonale du quadrilatère : jamais peint deux fois
        px(c, 0, 16 * k + 15, 47, voulu)
    # deuxième couche : moy(moy(...), ...) : F7DE est un point fixe de moy(FFFF, ·) ; 7800 puis F800 -> B000
    mots2 = mots + quad_2d(0, 0, 16 * 16, 16 * Ht, 1000, 0xF800) + quad_2d(16 * 16, 0, 16 * 32, 16 * Ht, 1000, 0xFFFF)
    c = ajoute('moy à la main, deuxième couche : moy(F800, 7800) = B000, moy(FFFF, F7DE) = F7DE', mots2, [(A, W * Ht)], rej=0, dessine=True)
    px(c, 0, 8, 24, 0xB000)
    px(c, 0, 24, 24, 0xF7DE)
    # le bit 5 à 0 : copie exacte (rien ne change)
    mots3 = set_target(0, A, W, Ht) + set_state(0x00) + clear(1, 0x1111, 0) + fill_rect(0, 0, 32, Ht, 0x07E0) + quad_2d(0, 0, 16 * 32, 16 * Ht, 1000, 0xF800)
    c = ajoute('même figure avec le bit 5 à 0 : le triangle remplace (F800 exact)', mots3, [(A, W * Ht)], rej=0, dessine=True)
    px(c, 0, 5, 5, 0xF800)

    # ---- 2 : plats aléatoires sur du bruit, sans Z, puis avec Z (états 0x23, 0x21, 0x22) ----
    for etat in (0x20, 0x23, 0x21, 0x22):
        rng = random.Random(2000 + etat)
        mots = set_target(0, A, W, Ht) + set_target(1, ZA, W, Ht) + set_state(etat)
        for _ in range(n(40)):
            mots += tri_2d(*GX.rnd_tri2d(rng, W, Ht))
        c = ajoute(f'TRI_2D plats sur du bruit (couleur et Z), état {etat:#04x}', mots, [(A, W * Ht), (ZA, W * Ht)])
        sensible(c, 0)

    # ---- 3 : Gouraud, tramage ----
    for etat in (0x24, 0x27, 0x34, 0x37, 0x30, 0x2F):
        rng = random.Random(3000 + etat)
        mots = set_target(0, A, W, Ht) + set_target(1, ZA, W, Ht) + set_state(etat)
        for _ in range(n(40)):
            mots += tri_2d(*GX.rnd_tri2d(rng, W, Ht))
        c = ajoute(f'TRI_2D Gouraud / tramés transparents sur du bruit, état {etat:#04x}', mots, [(A, W * Ht), (ZA, W * Ht)])
        sensible(c, 0)
    # tramage avant moyenne : un fond uniforme et un Gouraud tramé : le résultat de MiniT (tramage puis moyenne) est la référence
    mots = entete(A, W, Ht, 0x34, 0x4208) + quad_2d(0, 0, 16 * W, 16 * Ht, 1000, (c565(0, 0, 0), c565(255, 255, 255), c565(255, 0, 0), c565(0, 255, 255)))
    c = ajoute('quadrilatère Gouraud tramé transparent sur un fond uniforme 4208 (état 0x34)', mots, [(A, W * Ht)], rej=0, dessine=True)
    mots = entete(A, W, Ht, 0x14, 0x4208) + quad_2d(0, 0, 16 * W, 16 * Ht, 1000, (c565(0, 0, 0), c565(255, 255, 255), c565(255, 0, 0), c565(0, 255, 255)))
    c0 = ajoute('(témoin) le même quadrilatère sans le bit 5 (état 0x14)', mots, [(A, W * Ht)], rej=0, dessine=True)
    # témoin : moy(témoin opaque, 0x4208) == résultat transparent, pixel par pixel (le tramage précède la moyenne)
    bon = np.array([moy(int(v), 0x4208) for v in c0.exp[0]], dtype=np.uint16)
    if (bon != c.exp[0]).any():
        faute('tramage puis moyenne : le résultat transparent n\'est pas moy(résultat opaque, fond)')

    # ---- 4 : textures ----
    tw, th = 32, 32
    for etat in (0x20, 0x24, 0x34, 0x23, 0x37, 0x31):
        rng = random.Random(4000 + etat)
        mots = set_target(0, A, W, Ht) + set_target(1, ZA, W, Ht) + set_state(etat) + load_tex(2, 2, TX)
        for _ in range(n(30)):
            mots += tri_tex(*GX.rnd_tritex(rng, W, Ht, tw, th))
        c = ajoute(f'TRI_TEX transparents sur du bruit, état {etat:#04x}', mots, [(A, W * Ht), (ZA, W * Ht), (TX, 1024)])
        sensible(c, 0)
    # texel exact (blanc, sans tramage) moyenné avec un fond uni : moy(texel, fond)
    mots = entete(A, 32, 32, 0x20, 0x07E0) + load_tex(2, 2, TX) + quad_tex(0, 0, 16 * 32, 16 * 32, ((0, 0), (8192, 0), (0, 8192), (8192, 8192)), 1000, 0xFFFF)
    c = ajoute('TRI_TEX blanc transparent : moy(texel, 07E0) pixel par pixel', mots, [(A, 1024), (TX, 1024)], W=32, rej=0, dessine=True)
    for (x, y) in ((0, 0), (7, 3), (31, 31), (16, 20)):
        px(c, 0, x, y, moy(int(c.ini[1][y * 32 + x]), 0x07E0))

    # ---- 5 : alternance du bit 5 dans une même liste (triangles plats, Gouraud, texturés, avec et sans Z) ----
    for k in range(3):
        rng = random.Random(5000 + k)
        mots = set_target(0, A, W, Ht) + set_target(1, ZA, W, Ht) + set_state(0x03) + clear(3, rng.randrange(65536), 0) + load_tex(2, 2, TX)
        for i in range(n(48)):
            base = rng.choice((0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x10, 0x13, 0x14, 0x17))
            mots += set_state(base | (32 if i % 2 else 0))
            mots += tri_tex(*GX.rnd_tritex(rng, W, Ht, tw, th)) if rng.random() < 0.5 else tri_2d(*GX.rnd_tri2d(rng, W, Ht))
        c = ajoute(f'bit 5 alterné 0, 1, 0, 1… entre les triangles (plats, Gouraud, texturés, tramés, Z) : liste {k}', mots,
                   [(A, W * Ht), (ZA, W * Ht), (TX, 1024)])
        sensible(c, 0)
    # alternance régulière : même carré 6 fois par-dessus lui-même, une fois sur deux transparent
    mots = entete(A, 32, 32, 0x00, 0x0000)
    for i, col in enumerate((0xFFFF, 0xF800, 0x07E0, 0x001F, 0xFFE0, 0x07FF)):
        mots += set_state(0x20 if i % 2 else 0x00) + quad_2d(0, 0, 16 * 32, 16 * 32, 1000, col)
    c = ajoute('même carré 6 fois : opaque FFFF, transp F800, opaque 07E0, transp 001F, opaque FFE0, transp 07FF', mots, [(A, 1024)], W=32, rej=0, dessine=True)
    px(c, 0, 10, 10, 0x7FCF)                                 # moy(07FF, FFE0) à la main : (07FF & F7DE) >> 1 = 03EF, (FFE0 & F7DE) >> 1 = 7BE0, somme 7FCF
    # persistance de SET_STATE : le bit 5 reste jusqu'au SET_STATE suivant, y compris à travers CLEAR / FILL_RECT / LINE
    mots = entete(A, 32, 32, 0x20, 0x0000) + fill_rect(0, 0, 32, 8, 0xFFFF) + quad_2d(0, 0, 16 * 32, 16 * 32, 1000, 0xF800)
    mots += clear(1, 0x1234, 0) + quad_2d(0, 0, 16 * 16, 16 * 32, 1000, 0x07E0) + set_state(0x00) + quad_2d(16 * 16, 0, 16 * 32, 16 * 32, 1000, 0x001F)
    c = ajoute('SET_STATE persiste : 0x20 jusqu\'au SET_STATE 0x00, CLEAR et FILL_RECT au milieu ne le changent pas', mots, [(A, 1024)], W=32, rej=0, dessine=True)
    px(c, 0, 5, 5, moy(0x07E0, 0x1234))
    px(c, 0, 25, 5, 0x001F)

    # ---- 6 : CLEAR, FILL_RECT, LINE avec le bit 5 : opaques ----
    for etat in (0x20, 0x23, 0x3F):
        mots = set_target(0, A, W, Ht) + set_target(1, ZA, W, Ht) + set_state(0x00) + clear(3, 0x9999, 0x1111) + set_state(etat)
        mots += fill_rect(10, 10, 20, 12, 0xAAAA) + line(0, 0, 63, 47, 0x5555) + line(5, 40, 60, 3, 0x3333)
        mots += clear(2, 0, 0x7777) + fill_rect(40, 30, 30, 30, 0xBBBB)
        mots += clear(1, 0xC0DE, 0) if etat == 0x3F else []
        c = ajoute(f'CLEAR, FILL_RECT, LINE avec SET_STATE {etat:#04x} : jamais transparents (couleurs exactes)', mots, [(A, W * Ht), (ZA, W * Ht)], rej=0)
        if etat != 0x3F:
            px(c, 0, 12, 20, 0xAAAA)
            px(c, 0, 50, 40, 0xBBBB)
            px(c, 0, 0, 0, 0x5555)
            px(c, 0, 5, 40, 0x3333)
            px(c, 1, 3, 3, 0x7777)
        else:
            px(c, 0, 12, 20, 0xC0DE)
    # transparent puis FILL_RECT dessus : le FILL remplace, il ne moyenne pas
    mots = entete(A, 32, 32, 0x20, 0x0000) + quad_2d(0, 0, 16 * 32, 16 * 32, 1000, 0xF800) + fill_rect(4, 4, 8, 8, 0x07E0) + line(0, 31, 31, 0, 0x001F)
    c = ajoute('triangle transparent, puis FILL_RECT et LINE par-dessus (état 0x20) : opaques', mots, [(A, 1024)], W=32, rej=0, dessine=True)
    px(c, 0, 6, 6, 0x07E0)
    px(c, 0, 0, 31, 0x001F)
    px(c, 0, 20, 5, 0x7800)

    # ---- 7 : rejets (D = 0, faces arrière) et GFX_PIX ----
    ccw = ((16 * 4, 16 * 4, 1000, 0xF800), (16 * 28, 16 * 4, 1000, 0x07E0), (16 * 4, 16 * 28, 1000, 0x001F))
    cw = (ccw[0], ccw[2], ccw[1])
    dgn = ((16 * 40, 16 * 5, 1000, 0xFFFF), (16 * 50, 16 * 15, 1000, 0xFFFF), (16 * 60, 16 * 25, 1000, 0xFFFF))
    mots = entete(A, W, Ht, 0x2C, 0x4444, ZA, 0) + tri_2d(*ccw) + tri_2d(*cw) + tri_2d(*dgn)
    c = ajoute('rejets avec transparence et élimination (état 0x2C) : face arrière et D = 0 rejetés, face avant dessinée', mots, [(A, W * Ht), (ZA, W * Ht)],
               rej=2, dessine=True)
    mots = entete(A, W, Ht, 0x24, 0x4444, ZA, 0) + tri_2d(*cw) + tri_2d(*dgn)
    c = ajoute('face arrière sans élimination (état 0x24) : dessinée (sommets échangés) ; D = 0 : un rejet', mots, [(A, W * Ht), (ZA, W * Ht)],
               rej=1, dessine=True)

    # ---- 8 : rangées de plus de 254 pixels, parités, découpage ----
    W2, H2 = 320, 24
    for k, etat in enumerate((0x20, 0x23, 0x27, 0x37)):
        rng = random.Random(8000 + k)
        mots = set_target(0, A, W2, H2) + set_target(1, ZA, W2, H2) + set_state(etat)
        for _ in range(n(8)):
            y = rng.randrange(-3, H2)
            a = (16 * rng.randrange(-20, 30) + rng.randrange(0, 16), 16 * y, rng.randrange(1000, 60000), rng.randrange(65536))
            b = (16 * rng.randrange(W2 - 40, W2 + 20) + rng.randrange(0, 16), 16 * (y + rng.randrange(0, 6)), rng.randrange(1000, 60000), rng.randrange(65536))
            cc = (16 * rng.randrange(60, 260) + rng.randrange(0, 16), 16 * (y + rng.randrange(8, 30)), rng.randrange(1000, 60000), rng.randrange(65536))
            mots += tri_2d(a, b, cc)
        c = ajoute(f'rangées de plus de 254 pixels (plusieurs travées), début pair et impair, cible 320x24 (état {etat:#04x})', mots,
                   [(A, W2 * H2), (ZA, W2 * H2)], W=W2)
        sensible(c, 0)
    # base de la cible = 2 mod 4 (adresse A16 paire mais mot de 32 bits impair) et petites largeurs impaires
    for k, (w3, h3, base) in enumerate(((33, 21, 0x012002), (17, 9, 0x012006), (5, 30, 0x01200A), (1, 20, 0x012010))):
        rng = random.Random(8100 + k)
        mots = set_target(0, base, w3, h3) + set_target(1, ZA, w3, h3) + set_state(0x23)
        for _ in range(n(25)):
            mots += tri_2d(*GX.rnd_tri2d(rng, w3, h3))
        c = ajoute(f'cible {w3}x{h3} de base {base:#x}, état 0x23 : parités des pixels et des mots', mots, [(base, w3 * h3), (ZA, w3 * h3)], W=w3)
        sensible(c, 0)

    # ---- 9 : petits triangles et triangles très découpés ----
    for k, etat in enumerate((0x20, 0x23, 0x24)):
        rng = random.Random(9000 + k)
        mots = set_target(0, A, W, Ht) + set_target(1, ZA, W, Ht) + set_state(etat)
        for _ in range(n(70)):
            mots += tri_2d(*rnd_tri_petit(rng, W, Ht))
        c = ajoute(f'petits triangles (1 à 3 pixels), état {etat:#04x}', mots, [(A, W * Ht), (ZA, W * Ht)])
    # triangles très grands qui débordent de la cible dans tous les sens
    mots = set_target(0, A, W, Ht) + set_target(1, ZA, W, Ht) + set_state(0x23)
    mots += tri_2d((-16 * 40, -16 * 30, 3000, 0xF800), (16 * 120, 16 * 10, 3000, 0x07E0), (16 * 20, 16 * 120, 3000, 0x001F))
    mots += tri_2d((16 * 70, -16 * 20, 4000, 0xFFFF), (-16 * 30, 16 * 20, 4000, 0x0000), (16 * 70, 16 * 90, 4000, 0xFFE0))
    c = ajoute('deux grands triangles qui débordent de la cible, Z écrit : le second passe où Z le permet', mots, [(A, W * Ht), (ZA, W * Ht)], rej=0, dessine=True)

    # ---- 10 : test Z avec transparence : égalité stricte, deux plans qui se croisent ----
    mots = entete(A, 32, 32, 0x23, 0x0000, ZA, 0)
    mots += quad_2d(0, 0, 16 * 32, 16 * 32, 500, 0xF800)
    mots += quad_2d(0, 0, 16 * 32, 16 * 32, 500, 0x07E0)             # z égal : ne passe pas, la couleur reste moy(F800, 0000)
    mots += quad_2d(0, 0, 16 * 16, 16 * 32, 501, 0x001F)             # z + 1 : passe sur la moitié gauche : moy(001F, 7800)
    mots += quad_2d(16 * 8, 0, 16 * 32, 16 * 16, 100, 0xFFFF)        # z plus petit : ne passe pas
    c = ajoute('test Z strict avec transparence : z égal ne passe pas, z + 1 passe (moyenne avec le résultat précédent)', mots, [(A, 1024), (ZA, 1024)], W=32,
               rej=0, dessine=True)
    px(c, 0, 20, 20, 0x7800)
    px(c, 0, 4, 4, moy(0x001F, 0x7800))
    px(c, 0, 20, 4, 0x7800)

    # ---- 11 : maillages de TRI_TEX voisins : aucun pixel peint deux fois (la moyenne serait faite deux fois) ----
    cas += ensemble_maille_transp()

    # ---- 12 : le cube 3D (SET_MATRIX, VERTEX, TRI) avec et sans transparence ----
    Wc, Hc = 96, 64
    for k, (etat0, etat1) in enumerate(((0x07, 0x27), (0x03, 0x23), (0x27, 0x07), (0x34, 0x37))):
        mots = entete(A, Wc, Hc, etat0, 0x2104, ZA, 0)
        mots += G.vue_ecran(Wc, Hc, 150, 300, 1)
        mots += G.cube(25 + 7 * k, 90, 1.0, (-20, 0, 500)) + set_state(etat1) + G.cube(40 + 5 * k, 90, 1.0, (30, 5, 460), n0=8)
        c = ajoute(f'cube 3D (SET_MATRIX, VERTEX, TRI) : un cube en état {etat0:#04x}, un autre par-dessus en {etat1:#04x}', mots, [(A, Wc * Hc), (ZA, Wc * Hc)],
                   W=Wc, dessine=True)
    return cas


def ensemble_maille_transp():
    """Maillages de TRI_TEX voisins avec le bit 5 : l'image A (ordre direct) = l'image B (ordre inverse) ; le masque du polygone : un pixel peint deux
    fois serait moyenné deux fois et ferait un écart ; avec le fond choisi par maille_tex le masque est exact."""
    W, Ht = 96, 64
    cfg = []
    Cc = T.C

    def rect_tris(x0, y0, x1, y1, diag):
        p00, p10, p11, p01 = (x0, y0), (x1, y0), (x1, y1), (x0, y1)
        return ([(p00, p10, p11), (p00, p11, p01)] if diag == 0 else [(p00, p10, p01), (p10, p11, p01)]), [p00, p10, p11, p01]
    for k, (diag, mode, etat) in enumerate(((0, 'ccw', 0x20), (1, 'cw', 0x30), (0, 'cw', 0x24))):
        t, poly = rect_tris(Cc(10), Cc(8), Cc(42), Cc(40), diag)
        cfg.append(GX.maille_tex(f'maillage de TRI_TEX transparents : carré 32x32, diagonale {diag}, {mode}, état {etat:#04x}', t, poly, W, Ht, 7000 + k, etat, mode))
    rng = random.Random(277)
    for k in range(2):
        x0, y0 = rng.randrange(0, 16 * 30), rng.randrange(0, 16 * 20)
        x1, y1 = x0 + rng.randrange(16, 16 * 50), y0 + rng.randrange(16, 16 * 40)
        t, poly = rect_tris(x0, y0, x1, y1, rng.randrange(2))
        cfg.append(GX.maille_tex(f'maillage de TRI_TEX transparents : rectangle aléatoire {k}', t, poly, W, Ht, 7020 + k, rng.choice((0x20, 0x30, 0x24)), 'mix'))

    def eventail(cx, cy, rx, ry, kk, ph):
        import math
        pts = [(cx + round(rx * math.cos(ph + 2 * math.pi * i / kk)), cy + round(ry * math.sin(ph + 2 * math.pi * i / kk))) for i in range(kk)]
        return [((cx, cy), pts[i], pts[(i + 1) % kk]) for i in range(kk)], pts
    tr, poly = eventail(Cc(48), Cc(32), 16 * 22, 16 * 22, 8, 0.3)
    cfg.append(GX.maille_tex('maillage de TRI_TEX transparents : éventail de 8 triangles', tr, poly, W, Ht, 7040, 0x20, 'mix'))
    t, poly = rect_tris(Cc(4), Cc(2), Cc(313), Cc(21), 0)
    cfg.append(GX.maille_tex('maillage de TRI_TEX transparents : rectangle de 309 px de large (rangées de plus de 254 pixels), cible 320x24', t, poly, 320, 24,
                             7060, 0x20, 'mix'))
    return cfg


# ----------------------------------------------------------------------------------------------------------------------
#  Ensemble « blt » : BLIT p[1]
# ----------------------------------------------------------------------------------------------------------------------
def ensemble_blt(echelle):
    cas = []
    n = lambda k: max(3, int(k * echelle))

    def ajoute(nom, mots, zones, **kw):
        c = Cas(nom, mots, zones, graine=2100 + len(cas), W=kw.pop('W', 64), **kw)
        executer(c)
        cas.append(c)
        return c

    # ---- 1 : surfaces différentes (parités de base, de largeur, de décalage), p = 0 à 3, bruit puis palette ----
    cfgs = [(40, 30, 36, 20, 0x012000, 0x022000), (41, 30, 33, 20, 0x032000, 0x042002), (7, 9, 8, 6, 0x052000, 0x062000), (64, 48, 31, 17, 0x072000, 0x082000),
            (2, 2, 2, 2, 0x092000, 0x0A2000), (33, 20, 64, 40, 0x0B2002, 0x0C2000)]
    for k, (W, Ht, sW, sH, cb, sb) in enumerate(cfgs):
        for pal in (0, 1):
            rng = random.Random(100 * k + pal)
            mots = set_target(0, cb, W, Ht) + set_target(2, sb, sW, sH) + set_state(0x00) + set_key(rng.choice(PAL)) + blit(2, 0, 0, sW, sH, 0, 0)
            for j in range(n(36)):
                sx, sy = rng.randrange(-3, sW + 3), rng.randrange(-3, sH + 3)
                w, h = rng.randrange(0, sW + 4), rng.randrange(0, sH + 3)
                dx, dy = rng.randrange(-3, W + 3), rng.randrange(-3, Ht + 3)
                if rng.random() < 0.15:
                    mots += set_key(rng.choice(PAL))
                mots += blit(rng.choice((2, 2, 3, 3, 0, 1)), sx, sy, w, h, dx, dy)
            ini = {0: pal_init(W * Ht, 31 * k + 1), 1: pal_init(sW * sH, 31 * k + 2)} if pal else {}
            c = ajoute(f'BLIT p = 0 à 3, deux surfaces : cible {W}x{Ht} en {cb:#x} <- source {sW}x{sH} en {sb:#x}, {"palette (KEY fréquente)" if pal else "bruit"}',
                       mots, [(cb, W * Ht), (sb, sW * sH)], W=W, ini=ini)
            sensible(c, 0)

    # ---- 2 : même surface qui se recouvre : 8 directions, p = 2 et 3, bruit et palette ----
    for k, (W, Ht, cb) in enumerate(((40, 24, 0x0D2000), (41, 25, 0x0E2000), (16, 16, 0x0F2000), (64, 12, 0x102002))):
        for pal in (0, 1):
            rng = random.Random(500 + 10 * k + pal)
            mots = set_target(0, cb, W, Ht) + set_target(2, cb, W, Ht) + set_state(0x00) + set_key(PAL[3])
            dirs = [(1, 1), (-1, -1), (1, -1), (-1, 1), (1, 0), (-1, 0), (0, 1), (0, -1), (3, 2), (-3, -2), (5, -1), (-2, 4)]
            for j in range(n(2 * len(dirs))):
                w, h = rng.randrange(1, W + 1), rng.randrange(1, Ht + 1)
                sx, sy = rng.randrange(0, W - w + 1), rng.randrange(0, Ht - h + 1)
                ddx, ddy = dirs[j % len(dirs)]
                if rng.random() < 0.15:
                    mots += set_key(rng.choice(PAL))
                mots += blit(2 | (j >> 1 & 1), sx, sy, w, h, sx + ddx * rng.choice((1, 1, 2)), sy + ddy * rng.choice((1, 1, 2)))
            ini = {0: pal_init(W * Ht, 77 * k + 5)} if pal else {}
            c = ajoute(f'BLIT p = 2, 3 dans la MÊME surface {W}x{Ht} (12 directions, décalages de 1 à 5), {"palette" if pal else "bruit"}', mots, [(cb, W * Ht)], W=W, ini=ini)
            sensible(c, 0)
    # directions systématiques : copie de toute la surface décalée de (dx, dy), p = 2 puis 3
    for k, (ddx, ddy) in enumerate(((1, 1), (-1, -1), (1, -1), (-1, 1), (1, 0), (-1, 0), (0, 1), (0, -1), (0, 0))):
        W, Ht, cb = 24 + (k & 1), 10, 0x112000 + 0x2000 * k
        mots = set_target(0, cb, W, Ht) + set_target(2, cb, W, Ht) + set_state(0x00) + set_key(PAL[0])
        mots += blit(2, 0, 0, W, Ht, ddx, ddy) + blit(3, 0, 0, W, Ht, ddx, ddy)
        c = ajoute(f'BLIT de toute la surface {W}x{Ht} sur elle-même décalée de ({ddx}, {ddy}) : p = 2 puis p = 3', mots, [(cb, W * Ht)], W=W,
                   ini={0: pal_init(W * Ht, 900 + k, 3)}, dessine=True)
        sensible(c, 0)
    # décalage d'un pixel sur une ligne longue, comme en 720p (recouvrement presque total)
    cb = 0x132000
    mots = set_target(0, cb, 64, 8) + set_target(2, cb, 64, 8) + set_state(0x00) + set_key(PAL[3])
    mots += blit(2, 0, 0, 63, 8, 1, 0) + blit(2, 1, 0, 63, 8, 0, 0) + blit(3, 0, 0, 64, 7, 0, 1) + blit(3, 0, 1, 64, 7, 0, 0)
    ajoute('BLIT sur une ligne longue décalé d\'un pixel (4 sens, p = 2 et 3)', mots, [(cb, 512)], ini={0: pal_init(512, 4321, 3)}, dessine=True)

    # ---- 3 : valeurs à la main et KEY testée sur la SOURCE ----
    sb, cb = 0x142000, 0x152000
    src = np.array([0x0000, 0xF800, 0x07E0, 0x001F, 0xFFFF, 0x0000, 0xF800, 0x07E0], dtype=np.uint16)
    dst = np.array([0xFFFF, 0xFFFF, 0x07E0, 0xF800, 0x0000, 0xF800, 0xF800, 0x0000], dtype=np.uint16)
    mots = set_target(0, cb, 8, 1) + set_target(2, sb, 8, 1) + set_state(0x00) + set_key(0x0000)
    mots += blit(3, 0, 0, 8, 1, 0, 0)
    c = ajoute('KEY = 0000 testée sur la SOURCE, p = 3 : source 0000 = pas écrit (même si la destination est F800 ou FFFF), sinon moy(source, destination)', mots,
               [(cb, 8), (sb, 8)], W=8, ini={0: dst, 1: src}, dessine=True)
    voulu = [0xFFFF, moy(0xF800, 0xFFFF), moy(0x07E0, 0x07E0), moy(0x001F, 0xF800), moy(0xFFFF, 0x0000), 0xF800, moy(0xF800, 0xF800), moy(0x07E0, 0x0000)]
    for x, v in enumerate(voulu):
        px(c, 0, x, 0, v)
    if c.pix_mots != 6:
        faute(f'{c.nom} : GFX_PIX attendu 6 mots (2 pixels KEY non écrits), obtenu {c.pix_mots}')
    # p = 2 : KEY ignorée : le pixel 0000 de la source est moyenné
    mots = set_target(0, cb, 8, 1) + set_target(2, sb, 8, 1) + set_state(0x00) + set_key(0x0000) + blit(2, 0, 0, 8, 1, 0, 0)
    c = ajoute('même données, p = 2 : KEY ignorée, les 8 pixels sont moyennés (moy(0000, FFFF) = 7BEF…)', mots, [(cb, 8), (sb, 8)], W=8, ini={0: dst, 1: src}, dessine=True)
    px(c, 0, 0, 0, moy(0x0000, 0xFFFF))
    if c.pix_mots != 8:
        faute(f'{c.nom} : GFX_PIX attendu 8 mots, obtenu {c.pix_mots}')
    # destination = KEY mais pas la source : écrit
    src2 = np.array([0x1234, 0x1234, 0xF800, 0xF800], dtype=np.uint16)
    dst2 = np.array([0x07E0, 0xF800, 0x07E0, 0xF800], dtype=np.uint16)
    mots = set_target(0, cb, 4, 1) + set_target(2, sb, 4, 1) + set_state(0x00) + set_key(0xF800) + blit(3, 0, 0, 4, 1, 0, 0)
    c = ajoute('KEY = F800 : seule la SOURCE compte (destination F800 : écrite ; source F800 : pas écrite)', mots, [(cb, 4), (sb, 4)], W=4, ini={0: dst2, 1: src2}, dessine=True)
    px(c, 0, 0, 0, moy(0x1234, 0x07E0))
    px(c, 0, 1, 0, moy(0x1234, 0xF800))
    px(c, 0, 2, 0, 0x07E0)
    px(c, 0, 3, 0, 0xF800)

    # ---- 4 : p[7:2] ignorés ----
    cb, sb = 0x162000, 0x172000
    rng = random.Random(404)
    mots = set_target(0, cb, 40, 20) + set_target(2, sb, 40, 20) + set_state(0x00) + set_key(PAL[3])
    for j, p in enumerate((0x02, 0x03, 0x06, 0x07, 0x0A, 0x0B, 0x3E, 0x3F, 0xFE, 0xFF, 0x82, 0x83, 0x04, 0x05, 0x08, 0xFC, 0xFD, 0x00, 0x01)):
        mots += blit(p, rng.randrange(0, 10), rng.randrange(0, 6), rng.randrange(8, 30), rng.randrange(4, 14), rng.randrange(0, 12), rng.randrange(0, 8))
    c = ajoute('BLIT p[7:2] ignorés : p = 0x02 0x03 0x06 0x07 0x0A 0x3E 0xFE 0xFF 0x04 0xFC 0x00… (seuls p[0] et p[1] comptent)', mots, [(cb, 800), (sb, 800)], W=40,
               ini={0: pal_init(800, 41, 4), 1: pal_init(800, 42, 4)}, dessine=True)
    sensible(c, 0)

    # ---- 5 : découpage à la source et à la cible, tailles nulles et négatives, valeurs extrêmes ----
    cb, sb = 0x182000, 0x192000
    mots = set_target(0, cb, 40, 30) + set_target(2, sb, 36, 20) + set_state(0x00) + set_key(PAL[1])
    for (sx, sy, w, h, dx, dy) in ((-5, -4, 20, 12, 3, 2), (30, 15, 20, 12, 30, 20), (0, 0, 0, 5, 3, 3), (0, 0, 5, 0, 3, 3), (0, 0, -3, 5, 3, 3), (2, 2, 5, -2, 3, 3),
                                   (-32768, 0, 32767, 20, 0, 0), (0, 0, 36, 20, -20, -10), (0, 0, 36, 20, 20, 15), (-100, -100, 300, 300, -50, -60),
                                   (5, 5, 30, 15, 38, 28), (0, 0, 36, 20, 39, 29), (0, 0, 36, 20, -35, -19)):
        mots += blit(2, sx, sy, w, h, dx, dy) + blit(3, sx, sy, w, h, dx, dy)
    c = ajoute('BLIT p = 2, 3 coupés par la source et par la cible, w ou h nuls ou négatifs, extrêmes', mots, [(cb, 1200), (sb, 720)], W=40,
               ini={0: pal_init(1200, 51), 1: pal_init(720, 52)}, dessine=True)
    sensible(c, 0)

    # ---- 6 : plusieurs segments par ligne (SEG_MAX = 1 020 pixels) : surfaces différentes, même surface dans les 4 sens ----
    for k, (W, Ht, dx, dy, sx, sy, w, h) in enumerate(((1400, 4, 3, 0, 0, 0, 1390, 4), (1400, 4, -3, 1, 5, 0, 1393, 3), (1100, 3, 1, -1, 0, 1, 1090, 2),
                                                        (1300, 3, 0, 1, 1, 0, 1021, 2), (1021, 3, 1, 1, 0, 0, 1020, 2), (1022, 3, -1, 0, 1, 0, 1021, 3),
                                                        (2100, 2, 2, 0, 0, 0, 2090, 2), (2100, 2, -5, 1, 7, 0, 2093, 1), (1041, 3, 7, 1, 0, 0, 1034, 2),
                                                        (1030, 3, -1, -1, 3, 2, 1020, 1), (1019, 2, 1, 0, 0, 0, 1018, 2))):
        cb = 0x1A2000 + 0x4000 * k
        mots = set_target(0, cb, W, Ht) + set_target(2, cb, W, Ht) + set_state(0x00) + set_key(PAL[0])
        mots += blit(2, sx, sy, w, h, sx + dx, sy + dy) + blit(3, sx, sy, w, h, sx + dx, sy + dy) + blit(2, sx + dx, sy + dy, w, h, sx, sy)
        c = ajoute(f'gros BLIT p = 2, 3 dans la même surface {W}x{Ht} : {w} pixels par ligne (segments de 1 020), décalage ({dx}, {dy})', mots, [(cb, W * Ht)], W=W,
                   ini={0: pal_init(W * Ht, 600 + k, 4)}, dessine=True)
        sensible(c, 0)
    for k, (W, Ht, sW, sH, sx, dx, w) in enumerate(((1500, 3, 1400, 3, 0, 0, 1400), (1500, 3, 1400, 3, 1, 3, 1397), (1100, 2, 1099, 2, 0, 1, 1099),
                                                    (2200, 2, 2100, 2, 5, 0, 2090))):
        cb, sb = 0x2A2000 + 0x6000 * k, 0x2B2000 + 0x6000 * k
        mots = set_target(0, cb, W, Ht) + set_target(2, sb, sW, sH) + set_state(0x00) + set_key(PAL[3])
        mots += blit(2, sx, 0, w, 3, dx, 0) + blit(3, sx, 0, w, 3, dx, 0) + blit(2, 0, 0, sW, sH, 1, 0)
        c = ajoute(f'gros BLIT p = 2, 3, deux surfaces : cible {W}x{Ht} <- source {sW}x{sH}, {w} pixels par ligne', mots, [(cb, W * Ht), (sb, sW * sH)], W=W,
                   ini={0: pal_init(W * Ht, 700 + k, 4), 1: pal_init(sW * sH, 800 + k, 4)}, dessine=True)
        sensible(c, 0)

    # ---- 7 : répétitions : le même BLIT 4 fois (moyenne de moyennes) ----
    cb, sb = 0x1C2000, 0x1D2000
    mots = set_target(0, cb, 20, 10) + set_target(2, sb, 20, 10) + set_state(0x00) + set_key(PAL[0])
    mots += blit(2, 0, 0, 20, 10, 0, 0) * 4
    c = ajoute('BLIT p = 2 répété 4 fois : chaque fois moy(source, destination déjà moyennée)', mots, [(cb, 200), (sb, 200)], W=20, dessine=True)
    px(c, 0, 3, 3, moy(int(c.ini[1][63]), moy(int(c.ini[1][63]), moy(int(c.ini[1][63]), moy(int(c.ini[1][63]), int(c.ini[0][63]))))))

    # ---- 8 : mélange : triangles (bit 5), CLEAR, FILL_RECT, LINE, BLIT p = 0 à 3 dans la même liste ----
    for k in range(3):
        rng = random.Random(8800 + k)
        W, Ht = 64, 40
        cb, sb, zb = 0x1E2000 + 0x6000 * k, 0x1F2000 + 0x6000 * k, 0x1E8000 + 0x6000 * k
        mots = set_target(0, cb, W, Ht) + set_target(1, zb, W, Ht) + set_target(2, sb, 48, 32) + set_state(0x03) + clear(3, 0x4321, 0) + set_key(PAL[3])
        for j in range(n(40)):
            r = rng.random()
            if r < 0.30:
                mots += set_state(rng.choice((0x03, 0x23, 0x00, 0x20, 0x27, 0x07, 0x24, 0x34)))
                mots += tri_2d(*GX.rnd_tri2d(rng, W, Ht))
            elif r < 0.40:
                mots += set_state(rng.choice((0x20, 0x23, 0x2F, 0x00)))
                mots += fill_rect(rng.randrange(-5, W), rng.randrange(-5, Ht), rng.randrange(-2, 25), rng.randrange(-2, 20), rng.randrange(65536))
            elif r < 0.46:
                mots += line(rng.randrange(-8, W + 8), rng.randrange(-8, Ht + 8), rng.randrange(-8, W + 8), rng.randrange(-8, Ht + 8), rng.randrange(65536))
            elif r < 0.50:
                mots += clear(rng.choice((1, 2, 3)), rng.randrange(65536), rng.randrange(65536) if rng.random() < 0.5 else 0)
            elif r < 0.56:
                mots += set_target(2, sb, 48, 32)
            else:
                mots += set_state(rng.choice((0x20, 0x00, 0x23)))
                mots += blit(rng.randrange(4), rng.randrange(-4, 52), rng.randrange(-4, 36), rng.randrange(1, 40), rng.randrange(1, 30), rng.randrange(-4, W), rng.randrange(-4, Ht))
        c = ajoute(f'mélange {k} : TRI_2D (bit 5 au hasard), FILL_RECT, LINE, CLEAR, BLIT p = 0 à 3 avec SET_STATE 0x20 / 0x00 / 0x23', mots,
                   [(cb, W * Ht), (zb, W * Ht), (sb, 48 * 32)], W=W, ini={2: pal_init(48 * 32, 5 + k, 4)})
        sensible(c, 0)
    # BLIT p = 2 qui lit ce qu'un triangle transparent vient d'écrire (la cible vient d'être mélangée, puis de nouveau)
    cb, sb = 0x222000, 0x232000
    mots = set_target(0, cb, 32, 32) + set_target(2, cb, 32, 32) + set_state(0x20) + clear(1, 0x0000, 0) + fill_rect(0, 0, 16, 32, 0xFFFF)
    mots += quad_2d(0, 0, 16 * 32, 16 * 32, 1000, 0xF800) + blit(2, 0, 0, 16, 32, 16, 0) + blit(3, 16, 0, 16, 16, 0, 16)
    c = ajoute('triangle transparent puis BLIT p = 2 de sa sortie, puis BLIT p = 3', mots, [(cb, 1024), (sb, 16)], W=32, rej=0, dessine=True)
    return cas


# ----------------------------------------------------------------------------------------------------------------------
#  Ensemble « ale » : listes aléatoires
# ----------------------------------------------------------------------------------------------------------------------
ETATS_T = GX.ETATS + [e | 32 for e in GX.ETATS]
SURF_ZONE = 0x1800            # mots de chaque surface comparée (LOAD_TEX lit jusqu'à 4 097 mots)
ZB_ALE = 0x0A0000             # plan Z de toutes les listes « modèle » (jamais sur une surface : R17)


def ramener_load_tex(mots, masque):
    out, i = [], 0
    L = G.LONGUEURS_TEX
    while i < len(mots):
        c = mots[i] >> 8
        n = L.get(c, 1)
        w = list(mots[i:i + n])
        if c == G.C_LOAD_TEX:
            b = (w[1] << 16) | w[2]
            b = (((b - 0x10000) & ~0x1FFFF) + 0x10000) | (b & masque)
            w[1], w[2] = b >> 16, b & 0xFFFF
        out += w
        i += n
    return out


def zb_fixe(mots, zb):
    """Tout SET_TARGET du plan Z (p[1:0] = 1) prend la base `zb` (hors des surfaces : le plan Z et la couleur ne se recouvrent jamais, R17)."""
    out, i = [], 0
    L = G.LONGUEURS_TEX
    while i < len(mots):
        c = mots[i] >> 8
        n = L.get(c, 1)
        w = list(mots[i:i + n])
        if c == G.C_SET_TARGET and (mots[i] & 3) == 1:
            w[1], w[2] = (zb >> 16) & 0x3F, zb & 0xFFFF
        out += w
        i += n
    return out


def ensemble_ale(echelle):
    cas = []
    # (a) listes de gen_tex.liste_aleatoire avec des états à 6 bits (bit 5 au hasard) : 2D, TRI_2D, géométrie, LOAD_TEX, TRI_TEX, inconnues
    L = [(64, 48), (160, 90), (40, 30), (96, 20), (20, 60), (34, 18), (64, 48), (80, 45), (48, 40), (16, 8), (100, 50), (64, 32)]
    for k, (W, Ht) in enumerate(L):
        rng = random.Random(6200 + k)
        cb = 0x100000 + 0x20000 * k + 2 * rng.randrange(0, 500)
        zb = cb + 0x040200
        tz = cb + 0x0A0000
        mots = GX.liste_aleatoire(rng, W, Ht, cb, zb, tz, 4096 + 700, int(rng.randrange(55, 95) * echelle), etats=ETATS_T)
        c = Cas(f'liste aléatoire {k} (2D, TRI_2D, géométrie, LOAD_TEX, TRI_TEX, inconnues, états à 6 bits) sur {W}x{Ht}', mots,
                [(cb, W * Ht), (zb, W * Ht), (tz, 4096 + 700)], graine=6200 + k, W=W)
        executer(c)
        cas.append(c)
    # (b) listes de gfx_model.liste_aleatoire(transp=True) : BLIT p[1], SET_STATE à 6 bits, toutes les commandes 2D
    for k in range(8):
        g = 6900 + k
        rng = random.Random(g)
        surf = [(0x010000 + 0x20000 * i, 2 * (24 + 5 * i), 20 + 3 * i) for i in range(4)]
        mots = G.liste_aleatoire(rng, int(70 * echelle), surf, avec_swap=False, avec_vbl=False, avec_3d=True, avec_inconnus=(k % 2 == 1), extremes=0.0,
                                 avec_tex=True, transp=True)
        mots = zb_fixe(ramener_load_tex(mots, 0x3FF), ZB_ALE)
        mots = G.load_tex_mots(16, 16, surf[0][0] + 0x40) + mots
        zones = [(b, SURF_ZONE) for b, w, h in surf] + [(ZB_ALE, SURF_ZONE)]
        c = Cas(f'liste du modèle {g} : liste_aleatoire(transp=True), 4 surfaces et un plan Z à part', mots, zones, graine=g, W=surf[0][1],
                ini={i: pal_init(SURF_ZONE, g * 7 + i, 6) for i in range(4)})
        executer(c)
        cas.append(c)
    return cas


# ----------------------------------------------------------------------------------------------------------------------
#  Ensemble « 720 » : triangles à bit 5 alterné, LOAD_TEX et BLIT p[1] sur une cible 640 x 360 avec Z
# ----------------------------------------------------------------------------------------------------------------------
def ensemble_720(n_tri, avec_mini):
    W, Ht = 640, 360
    cb, zb = 0x200000, 0x280200
    sb, sW, sH = 0x340000, 160, 100
    tzs = [0x3A0000, 0x3B0000, 0x3C0000]
    rng = random.Random(7201)
    mots = set_target(0, cb, W, Ht) + set_target(1, zb, W, Ht) + set_target(2, sb, sW, sH) + set_state(0x03) + clear(2, 0, 0) + set_key(0xF800)
    mots += load_tex(2, 2, tzs[0])
    etat = 0x03
    for i in range(n_tri):
        if i % 7 == 0:
            etat = rng.choice((0x03, 0x07, 0x13, 0x17, 0x0B, 0x01, 0x02, 0x10, 0x14, 0x00)) | (32 if (i // 7) % 2 else 0)
            mots += set_state(etat)
        if i % 11 == 5:
            wl, hl = rng.randrange(4), rng.randrange(4)
            mots += load_tex(wl, hl, rng.choice(tzs) + 2 * rng.randrange(0, 20))
        s = rng.choice((14, 25, 40, 60, 60, 90))
        cx, cy = rng.randrange(-20, W + 20), rng.randrange(-20, Ht + 20)
        zc = rng.randrange(2000, 60000)
        verts = []
        for _ in range(3):
            x, y = 16 * cx + rng.randrange(-16 * s, 16 * s + 1), 16 * cy + rng.randrange(-16 * s, 16 * s + 1)
            verts.append((max(-32768, min(32767, x)), max(-32768, min(32767, y)), max(0, min(65535, zc + rng.randrange(-4000, 4001))),
                          rng.choice([0xFFFF, rng.randrange(65536), rng.randrange(65536)])))
        if rng.random() < 0.7:
            x0, y0 = verts[0][0], verts[0][1]
            uvs = [(u16(256 * 3 + (p[0] - x0) * 8), u16(256 * 5 + (p[1] - y0) * 8)) for p in verts]
            mots += tri_tex(*[p + uvs[j] for j, p in enumerate(verts)])
        else:
            mots += tri_2d(*verts)
        if i % 9 == 4:                                    # un BLIT p[1] source -> cible, bruyant, tantôt p = 2 tantôt 3
            mots += blit(2 | (i // 9) & 1, rng.randrange(-10, sW), rng.randrange(-10, sH), rng.randrange(20, 170), rng.randrange(20, 110),
                         rng.randrange(-20, W - 60), rng.randrange(-20, Ht - 40))
    # même surface qui se recouvre sur la cible, dans les 4 sens (plus longs : un million de cycles environ)
    mots += set_target(2, cb, W, Ht) + set_state(0x20)
    mots += blit(2, 0, 0, 300, 200, 3, 2) + blit(3, 10, 10, 300, 200, 6, 4) + blit(2, 20, 30, 280, 180, 17, 22) + blit(3, 40, 40, 300, 160, 38, 36)
    mots += blit(2, 10, 10, 310, 250, 0, 0) + blit(3, 30, 20, 300, 200, 31, 22)
    c = Cas(f'{n_tri} triangles (bit 5 alterné), LOAD_TEX, BLIT p[1] source -> cible et sur la cible, 640x360 avec Z', mots,
            [(cb, W * Ht), (zb, W * Ht), (sb, sW * sH)] + [(tz, 4096 + 64) for tz in tzs], graine=7200, bg=0, W=W,
            ini={0: pal_init(W * Ht, 72, 4), 2: pal_init(sW * sH, 73, 4)})
    executer(c, mini=avec_mini)
    return [c]


ENS = {
    'tri': lambda a: ensemble_tri(a.echelle),
    'blt': lambda a: ensemble_blt(a.echelle),
    'ale': lambda a: ensemble_ale(a.echelle),
    '720': lambda a: ensemble_720(a.n720, not a.sans_mini720),
}


def main():
    import argparse
    ap = argparse.ArgumentParser()
    ap.add_argument('-o', default=OUT)
    ap.add_argument('--ens', default='tri,blt,ale,720')
    ap.add_argument('--sans-modele', action='store_true')
    ap.add_argument('--sans-mini720', action='store_true')
    ap.add_argument('--echelle', type=float, default=1.0)
    ap.add_argument('--n720', type=int, default=60)
    ap.add_argument('--liste', action='store_true')
    a = ap.parse_args()
    if a.sans_modele:
        _executer = executer

        def executer_sm(cas, mini=True, modele=True):
            return _executer(cas, mini, False)
        globals()['executer'] = executer_sm
        GX.executer = executer_sm
    for ens in a.ens.split(','):
        cas = ENS[ens](a)
        if a.liste:
            for k, c in enumerate(cas):
                print(f'{ens} {k:3d} {c.nom}')
            continue
        txt = ecrire(ens, cas, a.o)
        print(f'{ens} : {len(cas)} cas')
        for t in txt:
            print('   ', t)
    for e in ecarts:
        print('  ECART modèle :', e)
    if erreurs or ecarts:
        print(f'ECHEC du générateur : {len(erreurs)} erreur(s), {len(ecarts)} écart(s) avec le modèle')
        sys.exit(1)
    print('OK gen_transp')


if __name__ == '__main__':
    main()
