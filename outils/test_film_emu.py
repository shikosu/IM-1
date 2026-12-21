#!/usr/bin/env python3
"""Essai du PROTOTYPE exemples/film.asm (film 320 × 180, 65 536 couleurs) dans l'émulateur, avec la carte graphique émulée.

Le temps est compté comme sur le matériel : 68 cycles par mot de la carte SD, 12 cycles de bus par écriture vers la carte graphique,
durée de chaque commande du moteur. Pour chaque image : l'image de travail et l'image affichable = décodeur Python (mkfilm.lire),
cadence, son sans trou, FIFO de commandes jamais débordée, et on ne dessine jamais dans l'image qu'on voit.
Usage : python3 outils/test_film_emu.py film.imv [--gap octets] [--blit cycles] [--images n] [--png fichier]
"""
import argparse, os, sys, collections
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import numpy as np
import im1emu, mkfilm, mkimx, fat_img, gfx_card
from gfx_card import GfxCard
from fs_test_util import make_image
from im1asm import Asm, expand_includes
import asmpp

os.chdir(os.path.dirname(HERE))
SRC = 'exemples/film.asm'
IMAGE = 840_000                                       # cycles du CPU par image à 30 images par seconde
W = (0x000000, 0x020000)


def symboles():
    a = Asm(asmpp.expand(expand_includes(open(SRC, encoding='utf-8').read(), 'exemples')))
    a.assemble()
    return a.labels


def carte(fichiers, img, gap, mb):
    make_image(img, size_mb=mb, spc=8)
    f = fat_img.load(img)
    for n, d in fichiers.items():
        f.put(n, d)
    fat_img.save(f, img)
    return im1emu.SDCard.from_image(img, gap=gap)


PHASES = (('fr_v', 'son'), ('g_raw', 'attente de la copie'), ('g_p8', 'blocs bruts'), ('g_p4', 'blocs à 2 couleurs'), ('g_fill', 'blocs 4 × 2 couleurs'),
          ('g_move', 'suites unies'), ('fr_e', 'suites déplacées'), ('fr_p', 'envoi des commandes'))        # (étiquette de fin, ce qui vient de se passer)


def jouer(film, gap=2, images=None, touche=None, etape=9, vf_phase=0, png=None):
    """Joue `film` ; gap : octets d'attente de la carte SD avant chaque secteur ; images : s'arrêter après ce nombre d'images ;
    touche : appuyer sur une touche après cette image."""
    SYM = symboles()
    data = open(film, 'rb').read()
    os.makedirs('build', exist_ok=True)
    c = carte({'FILM.IMX': mkimx.build(SRC)[0], 'A.IMV': data}, f'build/film_{os.getpid()}.img', gap, 40 + len(data) // 2 ** 20 * 2)
    sess = im1emu.Session('monitor_uart.hex', c, gfx=GfxCard(etape=etape, vf_phase=vf_phase) if etape else None)
    cpu, g = sess.cpu, sess.cpu.gfx
    var = lambda n: cpu.mem[SYM['VB'] + SYM[n]]
    cpu.sd_timing = True
    cpu.aud_udf = 1                                                # drapeau « coupure » laissé par un film précédent, comme sur la vraie carte
    cpu.uart_rx.extend(b'run film.imx a.imv\r')
    debut_tx = len(cpu.uart_tx)
    it = mkfilm.lire(film)
    r = dict(cpu=cpu, g=g, hdr=next(it), im=[], faux=[], son=[], phases=collections.defaultdict(list), dechire=0, prets=[], echanges=[], moteur=[])
    if g:
        execute, occupe = g._run, [0.0]

        def run(start, words):
            code = words[0] >> 8
            if code == 0x16 and g.disp & 3 == 1:                   # on ne dessine jamais dans l'image vue, du début à la fin du triangle
                vue = g.display_state(start)
                r['dechire'] += (vue[1] << 16 | vue[2]) == g.model.cible[0]
            execute(start, words)
            occupe[0] += g.eng_t - start
        g._run = run
    noms = {SYM[a]: b for a, b in PHASES}
    a_frame, a_pret, a_go, a_x, a_wl, a_done = (SYM[k] for k in ('frame', 'fr_p', 'mo_go', 'fr_x', 'mo_wl', 'done'))
    a_1 = SYM['mo_1']
    t0 = tp = None
    prets = r['prets']
    while True:
        pc = cpu.pc
        if pc == a_frame:
            t0 = tp = cpu.cycles
        elif pc == a_done:
            t0 = None
        elif t0 is not None:
            if pc in noms:
                r['phases'][noms[pc]].append(cpu.cycles - tp)
                tp = cpu.cycles
                if pc == a_pret:
                    prets.append((t0, tp))
                    r['moteur'].append(occupe[0])
                    occupe[0] = 0.0
            elif pc == a_x and images and len(prets) >= images:
                break
            if pc == a_wl:                                         # boucle d'attente : on saute au balayage attendu (même résultat, plus vite)
                vf, tgt = cpu.vframe(), var('TGT')
                if (vf - tgt) & 0x8000:
                    cpu.cycles = max(cpu.cycles, im1emu.VFRAME_FIRST + (((tgt - vf) & 0xFFFF) + vf - 1) * im1emu.FRAME_CYCLES - 11)
            elif pc == a_go:
                r['im'].append((cpu.vframe(), var('TGT')))
            elif pc == a_1 and g:                                  # DISP_BASE_H vient d'être écrit : l'image doit être finie et juste
                g._engine(cpu.cycles)
                e, a = next(it)
                r['son'].append(a)
                vu = np.asarray(g.sdram_read(g.base_h << 16, 640 * 360), np.uint16).reshape(360, 640)
                if not (vu == e[:180].repeat(2, 0).repeat(2, 1)).all():
                    r['faux'].append(len(r['echanges']))
                r['echanges'].append(g._vblanks(g.now))
                if touche == len(r['echanges']):
                    cpu.uart_rx.append(32)
        cpu.step()
        if len(cpu.uart_tx) > debut_tx + 24 and not cpu.uart_rx and bytes(cpu.uart_tx[-2:]) == b'> ':
            break
    cpu.audio_update()
    if g:
        g._engine(cpu.cycles + IMAGE)
        if png:
            g.save_png(png, cpu.cycles + IMAGE)
    r['late'], r['udf'] = var('LATE'), var('UDF')
    r['texte'] = bytes(cpu.uart_tx[debut_tx:]).decode('utf-8', 'replace')
    return r


def bilan(r):
    """→ mesures d'un film joué."""
    im, m = r['im'], {}
    m['images'] = len(im)
    trav = np.array([b - a for a, b in r['prets']])
    m['cpu_moyen'], m['cpu_max'] = trav.mean() / IMAGE, trav.max() / IMAGE
    v = np.diff(r['echanges'])
    m['cadence'] = dict(collections.Counter(v.tolist()))             # balayages de la carte entre deux images : toujours 2 à 30 images par seconde
    m['retard_cpu'] = sum(v != t for v, t in im)
    m['moteur_max'] = max(r['moteur'][1:]) / IMAGE
    m['fifo'], m['perdus'], m['cerr'] = r['g'].fifo_max, r['g'].lost, r['g'].cerr
    m['faux'], m['dechire'] = len(r['faux']), r['dechire']
    voulu = np.concatenate(r['son']).astype('>u2').tobytes() if r['son'] else b''
    joue = [s for _, s in r['cpu'].audio_out]
    d = next((i for i, s in enumerate(joue) if s is not None), len(joue))
    joue = joue[d:]
    while joue and joue[-1] is None:
        joue.pop()
    m['trous_son'] = joue.count(None)
    m['son_juste'] = bytes(s for s in joue if s is not None) == voulu[:len(joue)]
    m['coupures'] = r['udf']
    return m


if __name__ == '__main__':
    p = argparse.ArgumentParser()
    p.add_argument('film'); p.add_argument('--gap', type=int, default=2); p.add_argument('--images', type=int); p.add_argument('--png'); p.add_argument('--phase', type=int, default=210_000, help='décalage entre le balayage du CPU et celui de la carte graphique')
    p.add_argument('--blit', type=int, help="cycles de mise en route d'une rafale de la SDRAM (défaut 8 ; le circuit simulé en perd environ 40)")
    a = p.parse_args()
    if a.blit:
        gfx_card.COST_BURST = a.blit
    r = jouer(a.film, a.gap, a.images, png=a.png, vf_phase=a.phase)
    print(r['texte'].strip())
    for k, v in bilan(r).items():
        print(f'  {k:16} {v:.3f}' if isinstance(v, float) else f'  {k:16} {v}')
    for k, v in r['phases'].items():
        print(f'  {k:22} moyenne {np.mean(v[1:]):8.0f}   max {max(v[1:]):8.0f} cycles')
