#!/usr/bin/env python3
"""Banc de mise au point SYSTÈME (étape 7) : fabrique cmds.hex, init.hex, exp.hex, meta.hex pour tb_g7.v (moteur) et tb_g7bus.v (bus).
usage : gen_sys.py <dossier> <mode> [graine] [n]
  mix     : scène aléatoire (gfx_model.scene_aleatoire : cubes, nuages, plan proche, hors format, cache) sur une cible de 48 x 32
  cube0   : l'initialisation de la démo (exemples/gfx_cube.asm : cibles 640 x 360, SET_STATE, SET_VIEW, CLEAR noir) seule
  cubeA   : cube0 + UNE image complète de la démo (CLEAR + 2 cubes : mesure A, image IT)
  cubeB   : cube0 + 2 cubes sans CLEAR (mesure B)
  cubeC   : cube0 + n petits cubes (mesure C, n = 20 par défaut)
  vtx / vtxk / vtxb / mat / view / trir / tria : n fois la MÊME commande sur une petite cible (mesure du coût par commande, en
          cycles moteur : VERTEX projeté, VERTEX avec K >= ze, VERTEX derrière le plan proche, SET_MATRIX, SET_VIEW, TRI rejeté
          par le cache, TRI accepté mais rejeté ensuite par le triangle : trois sommets alignés, D = 0)
Le résultat attendu vient de gfx_model.Moteur(mem, tri_2d=True, geo=True). meta.hex : n mots de commande, taille de la zone, GFX_CERR,
GFX_PIX, GFX_REJ, décalage de la zone (A16), 0, 0."""
import os, sys, random
ici = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(ici, '..', '..', '..', 'outils'))
import numpy as np
import gfx_model as gm

out, mode = sys.argv[1], sys.argv[2]
seed = int(sys.argv[3]) if len(sys.argv) > 3 else 1
n = int(sys.argv[4]) if len(sys.argv) > 4 else 6
os.makedirs(out, exist_ok=True)
rng = random.Random(seed)
mem = np.zeros(1 << 22, dtype=np.uint16)
if mode == 'mix':
    zoff, zn = 0, 0x6000
    init = np.array([rng.randrange(65536) for _ in range(zn)], dtype=np.uint16)
    words = gm.scene_aleatoire(rng, n=n, w=48, h=32, base=0, zbase=0x4000)
elif mode in ('vtx', 'vtxk', 'vtxb', 'mat', 'view', 'trir', 'tria'):
    zoff, zn = 0, 0x6000
    init = np.zeros(zn, dtype=np.uint16)
    base = gm._set_target(0, (0, 48, 32)) + gm._set_target(1, (0x4000, 48, 32)) + [gm._hdr(gm.C_SET_STATE), 0x000F]
    base += gm.set_view_mots(16 * 24, 16 * 16, 256, 60000 if mode == 'vtxk' else 256, 1)      # K = 256 : zs divisé ; K = 60000 >= ze : zs = 65 535
    words = list(base)
    ident = [16384, 0, 0, 0, 16384, 0, 0, 0, 16384]
    for k in range(n):
        if mode in ('vtx', 'vtxk'): words += gm.vertex_mots(k % 256, 10 + k % 7, 5, 300 + k, 0x1234)       # ze = 300 + k > K = 256 (vtx) ; K = 60000 >= ze (vtxk)
        elif mode == 'vtxb':        words += gm.vertex_mots(k % 256, 10, 5, -50, 0x1234)
        elif mode == 'mat':         words += gm.set_matrix_mots(ident, (0, 0, 0))
        elif mode == 'view':        words += gm.set_view_mots(16 * 24, 16 * 16, 256, 256, 1)
        elif mode == 'trir':        words += gm.tri_mots(200, 201, 202)                                    # jamais écrits : invalides
        elif mode == 'tria':
            if k == 0: words += [v for j in range(3) for v in gm.vertex_mots(j, 4 * j, 4 * j, 300, 0x1234)]
            words += gm.tri_mots(0, 1, 2)
else:
    import mk_gfx_cube as mc
    zoff = mc.B1
    zn = mc.ZP + mc.W * mc.Hh - zoff
    init = np.zeros(zn, dtype=np.uint16)
    words = list(mc.T_INIT)
    if mode == 'cubeA':   words += mc.FA
    elif mode == 'cubeB': words += mc.FB
    elif mode == 'cubeC': words += mc.sstate(0x000C) + mc.FC * n
    elif mode != 'cube0': sys.exit('mode inconnu')
idx = (zoff + np.arange(zn)) & 0x3FFFFF
mem[idx] = init
mot = gm.Moteur(mem, tri_2d=True, geo=True)
mot.execute(words)
with open(out + '/cmds.hex', 'w') as f:
    for x in words: f.write('%04x\n' % x)
with open(out + '/init.hex', 'w') as f:
    for x in init: f.write('%04x\n' % int(x))
with open(out + '/exp.hex', 'w') as f:
    for x in mem[idx]: f.write('%04x\n' % int(x))
with open(out + '/meta.hex', 'w') as f:
    f.write('%08x\n%08x\n%08x\n%08x\n%08x\n%08x\n%08x\n%08x\n' % (len(words), zn, mot.compteurs['cerr'], (mot.compteurs['pix'] >> 8) & 0xFFFF, mot.compteurs['rej'], zoff, 0, 0))
print(mode, 'cmds', len(words), 'pix', mot.compteurs['pix'], 'rej', mot.compteurs['rej'], 'cerr', mot.compteurs['cerr'], 'acces', mot.acces)
