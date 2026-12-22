#!/usr/bin/env python3
# =============================================================================
#  Mise au point de LINE_V (0x1F ; Irchystem, rapport 04) : listes aléatoires AVEC LINE_V au format des fichiers de tb_gtransp.v
#  (ensemble « ale », préfixe gtr_), pour les faire passer par le banc tb_gtransp_ale TEL QU'IL EST : pont du CPU + carte complète
#  (im1gfx_core) + puce SDRAM, mots poussés par le bus avec contrôle de flux GFX_FREE, image F16 affichée pendant les listes (le balayage
#  lit la SDRAM). Attendu = gfx_model.Moteur(tri_2d, geo, tex, transp, ligne_v=True) (le modèle fait foi pour LINE_V).
#  Usage : python3 gfx/verif/lv_misepoint/gen_lv_gtr.py DOSSIER   → écrit DOSSIER/build/verif/gtr_ale_* ; puis, DANS DOSSIER (où
#  font_ref.hex doit se trouver), lancer le tb_gtransp_ale compilé : les chemins « build/verif/gtr_ale_… » du banc tombent sur ces fichiers.
#  Ensembles : 8 listes gfx_model.liste_aleatoire(ligne_v=True) (toutes les commandes, comme l'ensemble « ale » de gen_transp.py (b)) et 4
#  scènes gfx_model.scene_aleatoire (VERTEX, TRI) suivies de LINE_V sur leurs sommets.
# =============================================================================
import os
import random
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
VERIF = os.path.dirname(HERE)
ROOT = os.path.dirname(os.path.dirname(VERIF))
sys.path.insert(0, os.path.join(ROOT, 'outils'))
sys.path.insert(0, VERIF)
import gfx_model as G           # noqa: E402
import gen_transp as T          # noqa: E402

MEMSIZE = T.MEMSIZE
L = G.LONGUEURS_LV               # 0x1F = 2 mots : les fonctions de gen_transp (LONGUEURS_TEX) découperaient mal les LINE_V


def en_commandes(mots):
    i = 0
    while i < len(mots):
        n = L.get(mots[i] >> 8, 1)
        yield i, n
        i += n


def zb_fixe_lv(mots, zb):
    out = list(mots)
    for i, n in en_commandes(mots):
        if (mots[i] >> 8) == G.C_SET_TARGET and (mots[i] & 3) == 1:
            out[i + 1], out[i + 2] = (zb >> 16) & 0x3F, zb & 0xFFFF
    return out


def ramener_load_tex_lv(mots, masque):
    out = list(mots)
    for i, n in en_commandes(mots):
        if (mots[i] >> 8) == G.C_LOAD_TEX:
            b = (out[i + 1] << 16) | out[i + 2]
            b = (((b - 0x10000) & ~0x1FFFF) + 0x10000) | (b & masque)
            out[i + 1], out[i + 2] = b >> 16, b & 0xFFFF
    return out


def executer(cas):
    mem = np.zeros(MEMSIZE, dtype=np.uint16)
    ini = []
    for i, (b, n) in enumerate(cas.zones):
        z = np.asarray(cas.ini_fn[i], dtype=np.uint16) if i in cas.ini_fn else \
            np.random.RandomState(cas.graine * 131 + i).randint(0, 65536, n).astype(np.uint16)
        ini.append(z)
        mem[b:b + n] = z
    mem0 = mem.copy()
    e = G.Moteur(mem, tri_2d=True, geo=True, tex=True, transp=True, ligne_v=True)
    e.execute(list(cas.mots))
    cas.ini = ini
    cas.exp = [mem[b:b + n].copy() for b, n in cas.zones]
    cas.rej, cas.cerr, cas.pix_mots, cas.ntri, cas.nblit = e.compteurs['rej'], e.compteurs['cerr'], e.compteurs['pix'], 0, 0
    cas.pix = (cas.pix_mots >> 8) & 0xFFFF
    cas.lv, cas.lv_court = e.acces['lv'], e.acces['lv_court']
    # garde-fou : rien d'écrit hors des zones, et le résultat ne dépend pas de la mémoire hors des zones
    mask = np.ones(MEMSIZE, dtype=bool)
    for b, n in cas.zones:
        mask[b:b + n] = False
    if (mem[mask] != 0).any():
        T.faute(f'{cas.nom} : le modèle écrit hors des zones ({int(np.flatnonzero(mask & (mem != 0))[0]):#x})')
    m2 = np.full(MEMSIZE, 0x5AC3, dtype=np.uint16)
    for (b, n), z in zip(cas.zones, ini):
        m2[b:b + n] = z
    G.Moteur(m2, tri_2d=True, geo=True, tex=True, transp=True, ligne_v=True).execute(list(cas.mots))
    for (b, n), x in zip(cas.zones, cas.exp):
        if (m2[b:b + n] != x).any():
            T.faute(f'{cas.nom} : le résultat dépend de la mémoire hors des zones')
            break
    if any((x != z).any() for x, z in zip(cas.exp, ini)) is False:
        T.faute(f'{cas.nom} : la liste ne change rien')
    return cas


def ensemble():
    cas = []
    for k in range(8):
        g = 9100 + k
        rng = random.Random(g)
        surf = [(0x010000 + 0x20000 * i, 2 * (24 + 5 * i), 20 + 3 * i) for i in range(4)]
        mots = G.liste_aleatoire(rng, 90, surf, avec_swap=False, avec_vbl=False, avec_3d=True, avec_inconnus=(k % 2 == 1), extremes=0.0,
                                 avec_tex=True, transp=True, ligne_v=True)
        mots = zb_fixe_lv(ramener_load_tex_lv(mots, 0x3FF), T.ZB_ALE)
        mots = G.load_tex_mots(16, 16, surf[0][0] + 0x40) + mots
        zones = [(b, T.SURF_ZONE) for b, w, h in surf] + [(T.ZB_ALE, T.SURF_ZONE)]
        c = T.Cas(f'LINE_V : liste du modèle {g} : liste_aleatoire(ligne_v=True), 4 surfaces et un plan Z à part', mots, zones, graine=g,
                  W=surf[0][1], ini={i: T.pal_init(T.SURF_ZONE, g * 7 + i, 6) for i in range(4)})
        cas.append(executer(c))
    for k in range(4):
        g = 9200 + k
        rng = random.Random(g)
        W, H = 80, 45
        base, zbase = 0x030000, 0x0A0000
        mots = G.scene_aleatoire(rng, n=5, w=W, h=H, base=base, zbase=zbase)
        for _ in range(120):
            i0 = rng.randrange(32) if rng.random() < 0.9 else rng.randrange(256)
            i1 = rng.randrange(32) if rng.random() < 0.9 else rng.randrange(256)
            mots += G.line_v_mots(i0, i1, i1 if rng.random() < 0.3 else rng.randrange(32))
            if rng.random() < 0.05:
                mots += [G._hdr(G.C_SET_STATE), rng.randrange(64)]            # SET_STATE est ignoré par LINE_V
        c = T.Cas(f'LINE_V : scène {g} (scene_aleatoire, puis 120 LINE_V sur ses sommets) sur {W}x{H}', mots,
                  [(base, W * H), (zbase, W * H)], graine=g, W=W)
        cas.append(executer(c))
    return cas


def main():
    if len(sys.argv) != 2:
        print(__doc__ or 'usage : gen_lv_gtr.py DOSSIER')
        return 2
    out = os.path.join(os.path.abspath(sys.argv[1]), 'build', 'verif')
    cas = ensemble()
    txt = T.ecrire('ale', cas, out)
    for c, t in zip(cas, txt):
        print('   ', t, f'; LINE_V : {c.lv} lignes tracées, {c.lv_court} rejetées')
    if T.erreurs:
        for e in T.erreurs:
            print('  ERREUR :', e)
        print('ECHEC gen_lv_gtr')
        return 1
    print(f'OK gen_lv_gtr : {len(cas)} cas dans {out}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
