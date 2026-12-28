#!/usr/bin/env python3
"""Essai de GIF.IMX (exemples/gif.asm + outils/anim.asm) avec des animations en 65 536 couleurs, dans l'émulateur, carte graphique émulée.

Le temps est compté comme sur le matériel. Pour chaque animation :
  - CHAQUE image montrée = celle que calcule le décodeur Python (mkanim.lire), au pixel près, sur plus d'un tour (raccord compris) ;
  - aucune image en retard, chacune au balayage prévu ;
  - le moteur ne dessine JAMAIS dans l'image que la carte est en train de montrer, du début à la fin de chaque commande ;
  - FIFO de commandes jamais débordée, aucune commande inconnue ; touche, bilan, retour au texte.
Les cas les plus lourds sont refaits avec 40 cycles de mise en route par rafale (mesurés sur le circuit simulé, au lieu de 8) et avec
plusieurs décalages entre le balayage du CPU et celui de la carte.  Puis les erreurs : pas de carte graphique, fichiers abîmés.
Usage : python3 outils/test_anim_emu.py [fichier.ima]        Dernière ligne : « ECHECS : 0 ».
"""
import os, sys, time
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import numpy as np
from PIL import Image, ImageDraw
import im1emu, mkanim, mkgif, mkimx, fat_img, gfx_card
from gfx_card import GfxCard
from fs_test_util import make_image
from im1asm import Asm, expand_includes
import asmpp

os.chdir(os.path.dirname(HERE))
os.makedirs('build', exist_ok=True)
SRC = 'exemples/gif.asm'
PAS = {0: 0x0F, 1: 4, 2: 4}
fails = 0


def check(nom, cond, info=''):
    global fails
    fails += not cond
    print(('ok    ' if cond else 'ECHEC ') + nom + (f'  {info}' if info != '' else ''), flush=True)


a = Asm(asmpp.expand(expand_includes(open(SRC, encoding='utf-8').read(), 'exemples')))
a.assemble()
SYM = a.labels
IMX = mkimx.build(SRC)[0]


def carte(data, img='build/anim_sd.img'):
    make_image(img, size_mb=40, spc=8)
    f = fat_img.load(img)
    f.put('GIF.IMX', IMX)
    f.put('A.IMA', data)
    fat_img.save(f, img)
    return im1emu.SDCard.from_image(img)


def jouer(data, montrees, gfx=True, phase=0, rafale=8):
    gfx_card.COST_BURST = rafale
    s = im1emu.Session('monitor_uart.hex', carte(data), gfx=GfxCard(etape=9, vf_phase=phase) if gfx else None)
    cpu, g = s.cpu, s.cpu.gfx
    cpu.sd_timing = True
    cpu.uart_rx.extend(b'run gif.imx a.ima\r')
    tx = len(cpu.uart_tx)
    var = lambda n: cpu.mem[(SYM['VB'] + SYM[n]) & 0xFFFF]
    r = dict(cpu=cpu, g=g, vues=[], heures=[], dechire=0, travail=[], charge=None)
    t0 = None
    if gfx:
        execute = g._run

        def run(start, words):
            execute(start, words)
            c = g.model.cible
            if words[0] >> 8 in (3, 5, 0x16):
                for t in (start, g.eng_t):
                    st = g.display_state(t)
                    r['dechire'] += st[0] & 3 == 1 and (st[1] << 16 | st[2]) == c[0]
        g._run = run
    while True:
        pc = cpu.pc
        if pc == SYM['a_ok']:
            r['charge'] = cpu.cycles
        elif pc == SYM['a_loop']:
            t0 = cpu.cycles
        elif pc == SYM['a_w'] and t0:
            r['travail'].append(cpu.cycles - t0)
        elif pc == SYM['a_wl']:                                    # attente : on saute au balayage attendu (même résultat, plus vite)
            vf, tgt = cpu.vframe(), var('TGT')
            if (vf - tgt) & 0x8000:
                cpu.cycles = max(cpu.cycles, im1emu.VFRAME_FIRST + (((tgt - vf) & 0xFFFF) + vf - 1) * im1emu.FRAME_CYCLES - 11)
        elif pc == SYM['a_sh']:
            g._engine(cpu.cycles)
            w, h = g.disp_w, g.disp_h
            r['vues'].append((var('CURF'), np.asarray(g.sdram_read(g.base_h << 16 | g.base_l, w * h), np.uint16).reshape(h, w)))
            r['heures'].append((cpu.vframe(), var('TGT')))
            r['ecran'] = (g.disp, w, h)
            if len(r['vues']) == montrees:
                cpu.uart_rx.append(32)
        cpu.step()
        if len(cpu.uart_tx) > tx + 20 and not cpu.uart_rx and bytes(cpu.uart_tx[-2:]) == b'> ':
            break
        assert cpu.cycles < 90 * 25_200_000, 'le programme ne rend pas la main'
    r['late'], r['texte'] = var('LATE'), bytes(cpu.uart_tx[tx:]).decode('utf-8', 'replace')
    gfx_card.COST_BURST = 8
    return r


def verifier(nom, path, tours=1.3, **kw):
    d = mkanim.lire(path)
    n = d['n']
    montrees = max(4, int(n * tours))
    r = jouer(open(path, 'rb').read(), montrees, **kw)
    g, z = r['g'], {2: 2}.get(d['mode'], 1)
    ordre = [k for k, _ in r['vues']]
    check(f'{nom} : ordre', ordre == [(i + 1) % n for i in range(montrees)], '' if len(ordre) == montrees else ordre)
    faux = [i for i, (k, im) in enumerate(r['vues']) if not np.array_equal(im, d['images'][k].repeat(z, 0).repeat(z, 1))]
    check(f'{nom} : {montrees} images montrées, toutes exactes ({d["w"]} x {d["h"]})', not faux, faux[:8] or '')
    check(f'{nom} : écran', r['ecran'] == ((1, 1280, 720) if d['mode'] == 0 else (5, 640, 360)))
    check(f'{nom} : jamais dessiné dans l\'image visible', r['dechire'] == 0, r['dechire'] or '')
    retard = [i for i, (v, t) in enumerate(r['heures']) if v != t]
    check(f'{nom} : aucune image en retard', not retard and r['late'] == 0,
          f'{len(retard)} ; travail au plus {max(r["travail"]) / 25200:.1f} ms ; chargement {r["charge"] / 25.2e6:.1f} s')
    ecarts = np.diff([t for _, t in r['heures']]).tolist()
    check(f'{nom} : durées', ecarts == [d['scans'][k] for k in ordre[:-1]])
    check(f'{nom} : FIFO', g.lost == 0 and g.lost_flag == 0 and g.cerr == 0, f'au plus {g.fifo_max} mots')
    check(f'{nom} : bilan et retour au texte', f'{montrees} images' in r['texte'] and '0 en retard (arrete)' in r['texte'] and g.disp == 0
          and (g.disp_w, g.disp_h, g.base_h, g.base_l) == (640, 360, 0, 0) and r['cpu'].bank == [0, 1] and r['cpu'].sd_cs == 0, repr(r['texte'][-60:]))
    return r


def gif(nom, images, durees):
    p = f'build/{nom}.gif'
    images[0].save(p, save_all=True, append_images=images[1:], duration=durees, loop=0, disposal=1)
    return p


def dessin(k, w, h):
    im = Image.new('RGB', (w, h), (250, 250, 250))
    d = ImageDraw.Draw(im)
    d.rectangle([w // 10 + k * 9, h // 5, w // 3 + k * 9, h // 2], fill=(200, 20 * k % 256, 90))
    d.ellipse([w // 2, h // 4 + 7 * k, w // 2 + h // 3, h // 4 + h // 3 + 7 * k], fill=(20, 90, 200))
    return im


def main():
    t0 = time.time()
    if len(sys.argv) > 1:
        verifier(sys.argv[1], sys.argv[1], phase=210_000, rafale=40)
        print(f'ECHECS : {fails}')
        return
    g = gif('anim_d', [dessin(k, 1280, 720) for k in range(5)], [40, 50, 30, 40, 100])
    for d in ('1280', '640', '320'):
        c = mkgif.convertir(g, 'build/T.IMA', cadrage='entier', definition=d, quiet=True, verifier=True)
        assert c['definition'] == d
        for phase in ((0, 210_000, 400_000) if d != '1280' else (210_000,)):
            verifier(f'dessin {d}, décalage {phase}', 'build/T.IMA', tours=2.2, phase=phase, rafale=40)
    for n in (1, 2):
        g = gif(f'anim_{n}', [dessin(3 * k, 640, 360) for k in range(n)], [100, 40][:n] if n > 1 else 100)
        for d in ('640', '320'):
            mkgif.convertir(g, 'build/T.IMA', cadrage='entier', definition=d, quiet=True, verifier=True)
            verifier(f'{n} image(s) {d}', 'build/T.IMA', rafale=40)
    # le pire : tout change à chaque image, 30 images par seconde (bruit : aucun bloc ne se répète)
    rng = np.random.default_rng(1)
    for d, n in (('640', 7), ('320', 30)):
        w, h = mkanim.MODES[d]['w'], mkanim.MODES[d]['h']
        bruit = [rng.integers(0, 256, (h, w, 3), np.uint8) for _ in range(n)]
        c = mkanim.calculer(lambda k, *_: bruit[k], n, [2] * n, w, d)
        check(f'bruit {d} : sans perte', c['seuil'] == 0 and not c['lent'])
        mkanim.ecrire('build/T.IMA', c)
        for phase in (0, 210_000, 400_000):
            verifier(f'bruit {d}, décalage {phase}', 'build/T.IMA', phase=phase, rafale=40)
    # mkanim : images d'un seul balayage, animation impossible
    check('images trop courtes regroupées', mkanim.grouper([1, 1, 1, 2, 1, 3, 1]) == ([0, 2, 4], [2, 3, 5]), mkanim.grouper([1, 1, 1, 2, 1, 3, 1]))
    bruit = [rng.integers(0, 256, (180, 320, 3), np.uint8) for _ in range(70)]
    try:
        mkanim.calculer(lambda k, *_: bruit[k], 70, [2] * 70, 320, '320')
        check('animation trop grosse refusée', False)
    except SystemExit as e:
        check('animation trop grosse refusée', 'raccourcis' in str(e))
    # erreurs du lecteur
    mkgif.convertir('build/anim_2.gif', 'build/T.IMA', cadrage='entier', definition='640', quiet=True)
    bon = open('build/T.IMA', 'rb').read()

    def patch(mot, v):
        return bon[:2 * mot] + v.to_bytes(2, 'big') + bon[2 * mot + 2:]
    for nom, data, code, gfx in (('sans carte graphique', bon, '2009', False), ('fichier court', bon[:-2048], '2008', True), ('mode inconnu', patch(7, 3), '2006', True),
                                 ('version inconnue', patch(2, 2), '2006', True), ('réserve trop grande', patch(9, 723), '2006', True),
                                 ('listes vides', patch(10, 0), '2006', True), ('listes trop longues', patch(10, 3777), '2006', True),
                                 ('durée nulle', patch(33, 0), '2006', True), ('trop d\'images', patch(5, 225), '2006', True)):
        r = jouer(data, 99, gfx=gfx)
        check(f'erreur, {nom} : {code}', f'erreur {code}' in r['texte'] and not r['vues'] and r['cpu'].sd_cs == 0, '' if code in r['texte'] else repr(r['texte'][-60:]))
    print(f'({time.time() - t0:.0f} s)')
    print(f'ECHECS : {fails}')


if __name__ == '__main__':
    main()
    sys.exit(1 if fails else 0)
