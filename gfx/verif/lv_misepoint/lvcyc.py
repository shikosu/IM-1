#!/usr/bin/env python3
# =============================================================================
#  Mise au point de LINE_V (0x1F ; Irchystem, rapport 04) : MESURE DES CYCLES de clk_core sur le RTL, et image = modèle.
# =============================================================================
#  Construit une liste (cible 64 x 48, sommets placés au pixel près, puis des groupes « commande mesurée, NOP » répétés), calcule l'attendu avec
#  gfx_model.Moteur(tri_2d, geo, tex, transp, ligne_v=True), lance tb_lvcyc.v (moteur + triangle + contrôleur SDRAM + puce), puis lit
#  pops.txt (cycle de chaque en-tête pris dans la FIFO) : coût d'une commande = cycle de l'en-tête suivant (un NOP) - cycle de son en-tête.
#  Chaque mesure est répétée REP fois : on donne le minimum et la médiane (le rafraîchissement de la SDRAM ajoute parfois des cycles).
#  Usage : python3 gfx/verif/lv_misepoint/lvcyc.py [--racine R] [--dossier D] [--rep N] [--ale GRAINE [--n N] [--sans-lv]]
#    --racine : racine du dépôt dont on prend gfx/*.v (défaut : celle de ce fichier) ; --dossier : sortie (défaut build/lv_misepoint)
#    --ale G : au lieu des mesures, UNE longue liste gfx_model.liste_aleatoire (graine G, N commandes, toutes les commandes sauf WAIT_VBL,
#              LINE_V comprise) sur 4 surfaces d'une zone de 32 K mots ; --sans-lv : sans LINE_V, et tout en-tête 0x1F (code inconnu tiré
#              au hasard) remplacé par 0x18 : la MÊME liste peut alors tourner sur l'ancien RTL (HEAD) ; comparer les pops.txt des deux
#              RTL (cycle de chaque en-tête) prouve que les autres commandes ont gardé leurs cycles.
#    --scene G : gfx_model.scene_aleatoire (cubes, nuages, plan proche, hors format : VERTEX et TRI) sur la cible 64 x 48, puis N LINE_V sur ces
#              sommets (--sans-lv : sans les LINE_V, pour la comparaison des cycles avec HEAD).
# =============================================================================
import argparse
import os
import statistics
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT0 = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))
sys.path.insert(0, os.path.join(ROOT0, 'outils'))
import gfx_model as G          # noqa: E402

ZB = 0x010000                  # base de la zone comparée (cible couleur au début)
W, H = 64, 48
CX, CY = 32, 24                # centre de l'écran (pixel) : xs = 16·CX + 8 + 16·x (f = ze = 256)


def scene():
    """SET_TARGET, SET_VIEW, SET_MATRIX (identité, tz = 256 : ze = 256 = f), VERTEX : sommets au pixel près ; 9 jamais écrit, 10 derrière,
    11 hors format."""
    w = []
    w += [G._hdr(G.C_SET_TARGET, 0), (ZB >> 16) & 0x3F, ZB & 0xFFFF, W, H]
    w += G.set_view_mots(16 * CX + 8, 16 * CY + 8, 256, 256, 1)
    w += G.set_matrix_mots([16384, 0, 0, 0, 16384, 0, 0, 0, 16384], (0, 0, 256))
    pix = {0: (5, 5), 1: (40, 20), 2: (10, 40), 3: (60, 2), 4: (30, 30), 5: (31, 30), 6: (-20, 10), 7: (63, 47)}
    for n, (px, py) in pix.items():
        w += G.vertex_mots(n, px - CX, CY - py, 0, 0x1000 * (n + 1) + 0x0123)
    w += G.vertex_mots(10, 0, 0, -300, 0xF800)          # ze = -44 : derrière
    w += G.vertex_mots(11, 3000, 0, 0, 0x07E0)          # xs = 16·(32 + 3000) + 8 > 32 767 : hors format
    return w, pix


def line(p, q, c):
    return [G._hdr(G.C_LINE), p[0] & 0xFFFF, p[1] & 0xFFFF, q[0] & 0xFFFF, q[1] & 0xFFFF, c]


def build(rep):
    w, pix = scene()
    col = lambda n: 0x1000 * (n + 1) + 0x0123           # noqa: E731
    mesures = []                                         # (nom, mots de la commande mesurée)
    for _ in range(rep):
        mesures += [
            ('LINE 0-1', line(pix[0], pix[1], col(0))),
            ('LINE_V 0,1,1', G.line_v_mots(0, 1, 1)),
            ('LINE 1-2', line(pix[1], pix[2], col(1))),
            ('LINE_V 0,1,2', G.line_v_mots(0, 1, 2)),
            ('LINE 4-5', line(pix[4], pix[5], col(4))),
            ('LINE_V 4,5,5', G.line_v_mots(4, 5, 5)),
            ('LINE 4-4', line(pix[4], pix[4], col(4))),
            ('LINE_V 4,4,4', G.line_v_mots(4, 4, 4)),
            ('LINE 6-3 (coupée)', line(pix[6], pix[3], col(6))),
            ('LINE_V 6,3,3 (coupée)', G.line_v_mots(6, 3, 3)),
            ('LINE_V 9,1,1 (rejet)', G.line_v_mots(9, 1, 1)),
            ('LINE_V 1,10,10 (rejet)', G.line_v_mots(1, 10, 10)),
            ('LINE_V 11,1,1 (rejet)', G.line_v_mots(11, 1, 1)),
            ('LINE_V 9,0,1 (rejet, 0-1)', G.line_v_mots(9, 0, 1)),
            ('LINE_V 0,1,9 (0-1, rejet)', G.line_v_mots(0, 1, 9)),
            ('LINE_V 9,10,11 (2 rejets)', G.line_v_mots(9, 10, 11)),
            ('LINE_V 4,5,4 (aller-retour)', G.line_v_mots(4, 5, 4)),
            ('NOP', [G._hdr(G.C_NOP)]),
            ('TRI 0,1,2', G.tri_mots(0, 1, 2)),
            ('TRI 9,1,2 (rejet)', G.tri_mots(9, 1, 2)),
            ('VERTEX', G.vertex_mots(20, 1, 2, 3, 0x1234)),
        ]
    marks = []
    for nom, cmd in mesures:
        marks.append((nom, len(w)))
        w += cmd + [G._hdr(G.C_NOP)]
    return w, marks


def build_scene(graine, n):
    """gfx_model.scene_aleatoire (VERTEX, TRI acceptés et rejetés, cubes, plan proche, hors format) sur 64 x 48, puis, si n > 0, n LINE_V
    au hasard sur les mêmes sommets (numéros 0-31 surtout) : comparer TRI et LINE_V sur un cache plein."""
    import random
    rng = random.Random(graine)
    w = G.scene_aleatoire(rng, n=6, w=W, h=H, base=ZB, zbase=ZB + 0x2000)
    for _ in range(n):
        idx = lambda: rng.randrange(32) if rng.random() < 0.9 else rng.randrange(256)      # noqa: E731
        i0, i1 = idx(), idx()
        w += G.line_v_mots(i0, i1, i1 if rng.random() < 0.3 else idx())
    return w, []


def build_ale(graine, n, sans_lv):
    import random
    rng = random.Random(graine)
    surf = [(ZB + 0x1000 * i, 2 * (16 + 5 * i), 18 + 4 * i) for i in range(4)]       # 32x18 … 62x30, dans ZB … ZB + 0x4000
    w = G.liste_aleatoire(rng, n, surf, avec_swap=True, avec_vbl=False, avec_3d=True, avec_inconnus=True, extremes=0.0,
                          avec_tex=True, transp=True, ligne_v=not sans_lv)
    if sans_lv:                                          # en-têtes 0x1F (G.C_LINE_V : codes inconnus de l'étape 9) → 0x18 : même liste sur les deux RTL
        L = G.LONGUEURS_TEX
        i = 0
        while i < len(w):
            if (w[i] >> 8) == G.C_LINE_V:
                w[i] = 0x1800 | (w[i] & 0xFF)
            i += L.get(w[i] >> 8, 1)
    return w, []


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--racine', default=ROOT0)
    ap.add_argument('--dossier', default=None)
    ap.add_argument('--rep', type=int, default=6)
    ap.add_argument('--ale', type=int, default=None)
    ap.add_argument('--n', type=int, default=400)
    ap.add_argument('--sans-lv', action='store_true')
    ap.add_argument('--scene', type=int, default=None)
    a = ap.parse_args()
    R = os.path.abspath(a.racine)
    D = os.path.abspath(a.dossier or os.path.join(R, 'build', 'lv_misepoint'))
    os.makedirs(D, exist_ok=True)
    if a.scene is not None:
        words, marks = build_scene(a.scene, 0 if a.sans_lv else a.n)
        nz = 0x4000
    elif a.ale is None:
        words, marks = build(a.rep)
        nz = W * H + 64
    else:
        words, marks = build_ale(a.ale, a.n, a.sans_lv)
        nz = 0x8000
    import numpy as np
    mem = np.zeros(1 << 22, dtype=np.uint16)
    rng = np.random.RandomState(4)
    ini = rng.randint(0, 65536, nz).astype(np.uint16)
    mem[ZB:ZB + nz] = ini
    e = G.Moteur(mem, tri_2d=True, geo=True, tex=True, transp=True, ligne_v=not a.sans_lv)
    e.execute(list(words))
    exp = mem[ZB:ZB + nz].copy()
    with open(os.path.join(D, 'cmds.hex'), 'w') as f:
        f.write(''.join('%04x\n' % v for v in words))
    with open(os.path.join(D, 'init.hex'), 'w') as f:
        f.write(''.join('%04x\n' % int(v) for v in ini))
    with open(os.path.join(D, 'exp.hex'), 'w') as f:
        f.write(''.join('%04x\n' % int(v) for v in exp))
    meta = [len(words), nz, 0, (e.compteurs['pix'] >> 8) & 0xFFFF, e.compteurs['rej'], ZB, e.compteurs['cerr'], 0]
    with open(os.path.join(D, 'meta.hex'), 'w') as f:
        f.write(''.join('%08x\n' % v for v in meta))
    print('modèle : %d mots, %d pixels écrits, %d rejets, %d inconnues ; pas de Bresenham %d ; LINE_V : %d lignes tracées, %d rejetées' %
          (len(words), e.compteurs['pix'], e.compteurs['rej'], e.compteurs['cerr'], e.acces['pas'], e.acces.get('lv', 0), e.acces.get('lv_court', 0)))
    nzero = int((exp != ini).sum())
    print('mots de la zone changés par la liste : %d' % nzero)
    G16 = ' '.join(os.path.join(R, 'gfx', f) for f in ('gfx_ref.v', 'video_gfx.v', 'tmds_gfx.v', 'sdram_gfx.v', 'moteur_gfx.v', 'tri_gfx.v', 'geo_gfx.v'))
    vvp = os.path.join(D, 'tb_lvcyc.vvp')
    cmd = 'iverilog -g2005 -DIM1_SIM -s tb_lvcyc -o %s %s %s %s' % (vvp, os.path.join(HERE, 'tb_lvcyc.v'),
                                                                    os.path.join(R, 'gfx', 'verif', 'sdram_rafale_model.v'), G16)
    subprocess.check_call(cmd, shell=True)
    out = subprocess.run(['vvp', '-n', vvp, '+dir=' + D], capture_output=True, text=True).stdout
    lignes = [l for l in out.splitlines() if 'WARNING' not in l and '$finish' not in l]
    bilan = ([l for l in lignes if l.startswith(('OK', 'ECHEC'))] or ['ECHEC : pas de ligne OK/ECHEC'])[-1]
    for l in lignes:
        if l != bilan:
            print('   ', l)
    print(bilan)
    pops = []
    fin = None
    for l in open(os.path.join(D, 'pops.txt')):
        p = l.split()
        if p[0] == 'fin':
            fin = int(p[1])
        else:
            pops.append((int(p[0]), int(p[1], 16)))
    # les en-têtes dans l'ordre des mots : retrouver l'indice du mot de chaque en-tête
    hdr_pos = []
    i = 0
    L = G.LONGUEURS_TEX if a.sans_lv else G.LONGUEURS_LV
    while i < len(words):
        hdr_pos.append(i)
        i += L.get(words[i] >> 8, 1)
    assert len(hdr_pos) == len(pops), (len(hdr_pos), len(pops))
    t_of = {pos: pops[k][0] for k, pos in enumerate(hdr_pos)}
    nxt = {pos: (pops[k + 1][0] if k + 1 < len(pops) else fin) for k, pos in enumerate(hdr_pos)}
    res = {}
    for nom, pos in marks:
        res.setdefault(nom, []).append(nxt[pos] - t_of[pos])
    print('\ncoût mesuré (cycles de clk_core, de l\'en-tête de la commande à l\'en-tête du NOP qui suit ; %d fois chacune) :' % a.rep)
    for nom, v in res.items():
        print('  %-30s min %5d  médiane %7.1f  max %5d' % (nom, min(v), statistics.median(v), max(v)))
    return 0 if bilan.startswith('OK') else 1


if __name__ == '__main__':
    sys.exit(main())
