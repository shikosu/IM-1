#!/usr/bin/env python3
"""Test du lecteur de GIF GIF.IMX (exemples/gif.asm) dans l'émulateur AVEC le temps réel (rapport 14).

L'émulateur compte les cycles comme le matériel (SDRAM : LW = 12, SW = 8 ; carte SD : 66 cycles par mot), fait avancer
VID_FRAME à 60 Hz et décide, comme le circuit, quelle image 4 bits est affichée (FB_SHOW pris en compte au début de l'image
d'écran suivante). On vérifie, avec le .IMA de FEMME (ou un GIF de synthèse) :
  - le chargement : les 24 images sont dans la SDRAM, mot pour mot, à l'adresse prévue (banques GB + 2k) ;
  - l'écran allumé : palette = celle du fichier, VID_MODE = graphique + 4 bits + palette, bordure = couleur de fond ;
  - CHAQUE image montrée est exactement l'image attendue (9 216 mots comparés), dans l'ordre, boucle après boucle
    (raccord 24 -> 1 compris) ;
  - la cadence : l'image k paraît au balayage prévu par l'en-tête (2 ou 3 balayages), aucune image en retard, et une boucle
    de 24 images dure exactement 60 balayages = 1 seconde ;
  - on n'écrit JAMAIS dans l'image affichée (pas de déchirure) ; la copie d'une image tient largement dans le temps disponible ;
  - l'arrêt par une touche, le bilan affiché, le retour au mode texte (palette CGA, fenêtres SDRAM 0 et 1, bordure) ;
  - les erreurs : pas d'argument, fichier absent, ce n'est pas un .IMA, fichier trop court ;
  - 1 image seule et 2 images (cas limites), carte à clusters de 512 octets.
Usage :
  python3 outils/test_gif_emu.py            (≈ 2 min)
Dernière ligne : « ECHECS : 0 ».
"""
import os, sys, time
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import numpy as np
from PIL import Image, ImageDraw
import im1emu, mkgif, mkimx, fat_img
from fs_test_util import make_image
from im1asm import Asm, expand_includes
import asmpp

ROOT = os.path.dirname(HERE)
os.chdir(ROOT)
os.makedirs('build', exist_ok=True)
fails = 0


def check(name, cond, info=''):
    global fails
    if not cond:
        fails += 1
        print(f'ECHEC {name} {info}')
    else:
        print(f'ok    {name}')


ROM = bool(os.environ.get('GIF_ROM'))     # GIF_ROM=1 : lecteur DANS la ROM d'extension (ne tient pas dans la carte : IM1_GIF_ROM=1 pour mk_monitor_ext.py, rapport 14 §5)


def symbols():
    if ROM:                                                   # étiquettes du lecteur dans l'extension : préfixe GX_
        a = Asm(open('monitor_ext_full.asm', encoding='utf-8').read(), os.getcwd())
        a.assemble()
        return {k[3:]: v for k, v in a.labels.items() if k.startswith('GX_')}
    src = os.environ.get('GIF_ASM', 'exemples/gif.asm')       # (mutations : un .asm modifié, voir rapport 14)
    text = asmpp.expand(expand_includes(open(src, encoding='utf-8').read(), os.path.dirname(os.path.abspath(src))))
    a = Asm(text)
    a.assemble()
    return a.labels


SYM = symbols()
IMX, _, NW = mkimx.build(os.environ.get('GIF_ASM', 'exemples/gif.asm'))
CMD = 'gif' if (ROM or os.environ.get('GIF_CMD')) else 'run gif.imx'   # GIF_CMD=1 : commande « gif » du moniteur (= run gif.imx)
USAGE = 'usage : gif fichier.ima'
VB = SYM['VB']
V = {k: SYM[k] for k in ('NF', 'TGT', 'CURF', 'DBH', 'SHOWN', 'LATE', 'LOOPS', 'ERR')}
GB = SYM['GB']
FBB = im1emu.FB_BANK0


def card_with(files, img, spc=8, size_mb=40):
    """Carte FAT32 émulée contenant `files` (fabriquée sans mtools : mkfs.fat + fat_img)."""
    make_image(img, size_mb=size_mb, spc=spc)
    f = fat_img.load(img)
    for name, data in files.items():
        f.put(name, data)
    fat_img.save(f, img)
    return im1emu.SDCard.from_image(img)


def expected_words(ima):
    return [mkgif.pack_frame(ima['frames'][k]).tolist() for k in range(ima['n'])]


def run_gif(card, cmd, ima=None, stop_after=None, max_seconds=None, banque=GB):
    """Lance « cmd » au moniteur et suit GIF.IMX. stop_after : nombre d'images montrées après lequel on appuie sur une touche."""
    sess = im1emu.Session('monitor_uart.hex', card)
    cpu = sess.cpu
    cpu.sd_timing = True
    cpu.uart_rx.extend(cmd.encode() + b'\r')
    start_tx = len(cpu.uart_tx)
    a_show, a_loop, a_go, a_sh, a_wl = SYM['show'], SYM['loop'], SYM['lp_w'], SYM['lp_sh'], SYM['lp_wl']
    exp = expected_words(ima) if ima else None
    r = dict(shows=[], bad=[], torn=0, loaded=None, start_cycle=cpu.cycles, copy_cycles=[], first=None, sdram_ok=None,
             t_loop0=None, copy_t0=None, late_wr=0)
    orig_write = cpu.write

    def write(a, v):
        if r['shows'] is not None and cpu.gfx_fb4 and 0xA000 <= a < 0xC400 and FBB <= cpu.bank[0] < FBB + 4:
            if (cpu.bank[0] - FBB) // 2 == cpu.fb_shown():
                r['torn'] += 1
        orig_write(a, v)
    cpu.write = write
    seen_loop = False
    t0 = time.time()
    while True:
        pc = cpu.pc
        if pc == a_wl:
            # boucle d'attente de VID_FRAME : on avance l'horloge jusqu'au balayage attendu (même résultat, plus vite)
            tgt = cpu.mem[(VB + V['TGT']) & im1emu.MASK]
            vf = cpu.vframe()
            if ((vf - tgt) & 0xFFFF) >= 0x8000:
                need = (tgt - vf) & 0xFFFF
                nxt = im1emu.VFRAME_FIRST + (vf + need - 1) * im1emu.FRAME_CYCLES
                if nxt > cpu.cycles:
                    cpu.cycles = nxt - 11
        if pc == a_show and r['loaded'] is None:
            r['loaded'] = cpu.cycles
            if ima:                                                    # 1. les images sont dans la SDRAM, mot pour mot
                ok = True
                for k in range(ima['n']):
                    base = (banque + 2 * k) << 13
                    if cpu.sdram_dump(base, 9216) != exp[k]:
                        ok = False
                        break
                r['sdram_ok'] = ok
        if pc == a_loop:
            if not seen_loop:                                          # 2. écran allumé, image 0 affichée
                seen_loop = True
                r['first'] = dict(mode=(cpu.gfx_mode, cpu.gfx_fb4, cpu.pal_en), pal=[tuple(c) for c in cpu.palette_rgb()],
                                  colors=cpu.gfx_colors, shown=cpu.fb_shown(),
                                  img0=[cpu.fb4_word(w, 0) for w in range(9216)], vf=cpu.vframe(), tgt=cpu.mem[VB + V['TGT']])
                r['t_loop0'] = cpu.cycles
            r['copy_t0'] = cpu.cycles
        if pc == a_go and r['copy_t0'] is not None:
            r['copy_cycles'].append(cpu.cycles - r['copy_t0'])
            r['copy_t0'] = None
        if pc == a_sh:
            k = cpu.mem[VB + V['CURF']]
            cyc, val = cpu.fb_log[-1]
            vf_write = (cyc - im1emu.VFRAME_FIRST) // im1emu.FRAME_CYCLES + 1
            img = cpu.fb_shown()
            ok = True
            if exp is not None:
                got = [cpu.fb4_word(w, img) for w in range(9216)]
                ok = got == exp[k]
            r['shows'].append((k, vf_write, cpu.mem[VB + V['TGT']], img, val))
            if not ok:
                r['bad'].append(len(r['shows']) - 1)
            if stop_after is not None and len(r['shows']) == stop_after:
                cpu.uart_rx.append(ord(' '))
        try:
            cpu.step()
        except im1emu.Halt:
            raise
        if (seen_loop or len(cpu.uart_tx) > start_tx) and bytes(cpu.uart_tx).endswith(b'> ') and not cpu.uart_rx \
                and len(cpu.uart_tx) > start_tx + 2:
            break
        if cpu.cycles > 60 * 25_200_000 or (max_seconds and time.time() - t0 > max_seconds):
            r['timeout'] = True
            break
    r['cpu'] = cpu
    r['out'] = bytes(cpu.uart_tx[start_tx:]).decode('utf-8', errors='replace')
    return r


def check_run(tag, r, ima, n_shows):
    n = ima['n']
    sc = ima['scans']
    sh = r['shows']
    check(f'{tag}: {n_shows} images montrées', len(sh) == n_shows, f'({len(sh)})')
    check(f'{tag}: les {n} images du fichier sont dans la SDRAM, mot pour mot (banques {GB} + 2k)', r['sdram_ok'] is True)
    f = r['first']
    check(f'{tag}: écran allumé (graphique + 4 bits + palette programmable)', f['mode'] == (1, 1, 1), str(f['mode']))
    check(f'{tag}: palette matérielle = palette du fichier', f['pal'] == [tuple(int(x) * 17 for x in c) for c in ima['palette']])
    check(f'{tag}: bordure = couleur de fond du GIF (n° {ima["bord"]})', f['colors'] == (ima['bord'] << 4 | ima['bord']), hex(f['colors']))
    check(f'{tag}: 1re image affichée = image 0 du fichier', f['shown'] == 0 and f['img0'] == mkgif.pack_frame(ima['frames'][0]).tolist())
    check(f'{tag}: CHAQUE image montrée = l\'image attendue (raccord de boucle compris)', not r['bad'], f'(fausses : {r["bad"][:8]})')
    want = [(i + 1) % n for i in range(n_shows)]
    check(f'{tag}: ordre des images 1, 2, … {n - 1}, 0, 1, …', [s[0] for s in sh] == want, str([s[0] for s in sh][:12]))
    # cadence : TGT0 = balayage du début ; l'image k paraît à TGT0 + somme des durées précédentes
    t = r['first']['tgt']
    sched = []
    for i in range(n_shows):
        sched.append(t)
        t += sc[(i + 1) % n]                                          # durée de l'image qu'on vient de montrer
    check(f'{tag}: chaque FB_SHOW écrit au balayage prévu (aucune image en retard)', [s[1] for s in sh] == sched and all(s[1] == s[2] for s in sh),
          f'(écarts : {[(i, s[1], sched[i]) for i, s in enumerate(sh) if s[1] != sched[i]][:5]})')
    if n_shows > n:
        check(f'{tag}: une boucle de {n} images dure {sum(sc)} balayages ({sum(sc) / 60:.3f} s)', all(sh[i + n][1] - sh[i][1] == sum(sc) for i in range(n_shows - n)))
    check(f'{tag}: l\'image montrée est l\'image 1, 0, 1, 0… (double tampon)', [s[3] for s in sh] == [(i + 1) % 2 for i in range(n_shows)])
    check(f'{tag}: jamais d\'écriture dans l\'image affichée', r['torn'] == 0, f'({r["torn"]} écritures)')
    cc = r['copy_cycles']
    avail = min(sc) * im1emu.FRAME_CYCLES
    check(f'{tag}: copie d\'une image = {max(cc) / 25200:.1f} ms au plus (disponible : {avail / 25200:.1f} ms avant le balayage prévu)', max(cc) < 0.6 * avail)


def main():
    t_all = time.time()
    ima_path = 'FEMME.IMA'
    if not os.path.exists(ima_path):
        raise SystemExit('FEMME.IMA absent : python3 outils/mkgif.py ~/Downloads/FemmeSoule_Standby_C07.gif FEMME.IMA')
    ima = mkgif.lire_ima(ima_path)
    data = open(ima_path, 'rb').read()

    print('== lecture normale de FEMME.IMA (24 images, 2,5 boucles, arrêt par une touche)')
    card = card_with({'GIF.IMX': IMX, 'FEMME.IMA': data}, 'build/gif.img')
    r = run_gif(card, CMD + ' femme.ima', ima, stop_after=60)
    check_run('normal', r, ima, 60)
    load_s = (r['loaded'] - r['start_cycle']) / 25.2e6
    check(f'normal: chargement des 24 images en {load_s:.2f} s (lecture CMD18 + SD_WORD)', load_s < 2.0)
    check('normal: bilan', 'femme.ima : 60 images, 2 tour(s), 0 en retard (arrete)' in r['out'], repr(r['out'][-100:]))
    cpu = r['cpu']
    check('normal: retour au mode texte', cpu.gfx_mode == 0 and cpu.gfx_fb4 == 0 and cpu.pal_en == 0)
    check('normal: palette CGA rétablie, bordure d\'origine (0x0F)', cpu.palette_rgb()[6] == (0xAA, 0x55, 0x00) and cpu.gfx_colors == 0x0F)
    check('normal: fenêtres SDRAM remises (BANK0 = 0, BANK1 = 1)', cpu.bank == [0, 1])
    check('normal: carte relâchée (CS haut)', cpu.sd_cs == 0)
    check('normal: invite du moniteur de retour', r['out'].rstrip().endswith('>'))
    cc = r['copy_cycles']
    print(f'      (copie : {min(cc) / 25200:.1f} à {max(cc) / 25200:.1f} ms ; chargement {load_s:.2f} s)')

    print('== clusters de 512 octets (carte à très nombreux clusters)')
    card = card_with({'GIF.IMX': IMX, 'FEMME.IMA': data}, 'build/gif_c1.img', spc=1, size_mb=34)
    r = run_gif(card, CMD + ' femme.ima', ima, stop_after=30)
    check_run('spc=1', r, ima, 30)

    print('== erreurs')
    card = card_with({'GIF.IMX': IMX, 'FEMME.IMA': data, 'FAUX.IMA': bytes(range(256)) * 4, 'COURT.IMA': data[:512 + 18432 * 10]}, 'build/gif_e.img')
    r = run_gif(card, CMD)
    check('erreur: sans argument -> usage', USAGE in r['out'], repr(r['out'][-80:]))
    check('erreur: sans argument -> écran graphique jamais allumé', r['cpu'].gfx_mode == 0 and not r['shows'])
    r = run_gif(card, CMD + ' absent.ima')
    check('erreur: fichier absent -> erreur 1002', 'fichier : erreur 1002' in r['out'], repr(r['out'][-80:]))
    r = run_gif(card, CMD + ' faux.ima')
    check('erreur: pas un .IMA -> erreur 2006', 'erreur 2006' in r['out'] and r['cpu'].gfx_mode == 0 and r['cpu'].bank == [0, 1] and r['cpu'].sd_cs == 0, repr(r['out'][-80:]))
    r = run_gif(card, CMD + ' court.ima')
    check('erreur: fichier plus court que l\'en-tête -> erreur 2008', 'erreur 2008' in r['out'] and r['cpu'].gfx_mode == 0 and not r['shows'], repr(r['out'][-80:]))

    print("== 1re banque donnée après le nom (Irchystem, son rapport 09)")
    r = run_gif(card_with({'GIF.IMX': IMX, 'FEMME.IMA': data}, 'build/gif_b.img'), CMD + ' femme.ima 456', ima, stop_after=26, banque=456)
    check_run('banque 456', r, ima, 26)                               # 456 + 48 = 504 : la dernière place possible
    check('banque 456: rien d\'écrit dans les banques 32 à 79', not any(any(r['cpu'].sdram_dump(b << 13, 8192)) for b in range(32, 80)))
    r = run_gif(card, CMD + ' femme.ima 457')
    check('banque 457: une banque de trop -> erreur 200A et message, rien de montré', 'erreur 200A : trop d\'images' in r['out'] and not r['shows'] and r['cpu'].bank == [0, 1], repr(r['out'][-100:]))

    print('== cas limites : 1 image, 2 images, durées irrégulières (GIFs de synthèse)')
    for n, durs in ((1, [100]), (2, [40, 50]), (3, [40, 60, 30])):
        gif = f'build/synth{n}.gif'
        frames = []
        for k in range(n):
            im = Image.new('RGB', (320, 180), (255, 255, 255))
            d = ImageDraw.Draw(im)
            d.rectangle([40 + 60 * k, 30 + 20 * k, 140 + 60 * k, 100 + 20 * k], fill=(200 + 20 * k, 60 * k, 90))
            d.ellipse([10, 10 + 30 * k, 50, 50 + 30 * k], fill=(20, 20, 20))
            frames.append(im)
        frames[0].save(gif, save_all=True, append_images=frames[1:], duration=durs, loop=0)
        out = f'build/SYN{n}.IMA'
        mkgif.convertir(gif, out, quiet=True, verifier=True)
        imas = mkgif.lire_ima(out)
        card = card_with({'GIF.IMX': IMX, f'SYN{n}.IMA': open(out, 'rb').read()}, f'build/gif_s{n}.img')
        shows = 7
        r = run_gif(card, f'{CMD} syn{n}.ima', imas, stop_after=shows)
        check_run(f'synthèse {n} image(s)', r, imas, shows)
        check(f'synthèse {n}: bilan', f'syn{n}.ima : {shows} images' in r['out'] and '0 en retard' in r['out'], repr(r['out'][-80:]))

    print('== vidéo convertie par mkgif.py : 30 images/s (le plus rapide), puis 224 images (le plus long)')
    import mkimv, subprocess
    subprocess.run([mkimv.ffmpeg_path(), '-v', 'error', '-y', '-f', 'lavfi', '-i', 'testsrc2=size=640x360:rate=30', '-t', '8', '-pix_fmt', 'yuv420p', 'build/anim.mp4'], check=True)
    for nom, n, shows, video in (('ANIM30', 12, 30, dict(debut=1, duree=0.4, fps=30)), ('ANIM224', 224, 226, dict(debut=0, duree=224 / 30, fps=30))):
        out = f'build/{nom}.IMA'
        mkgif.convertir('build/anim.mp4', out, cadrage='entier', fond=(0, 0, 0), quiet=True, verifier=True, video=video)
        imas = mkgif.lire_ima(out)
        check(f'{nom}: {n} images de 2 balayages', imas['n'] == n and set(imas['scans']) == {2})
        card = card_with({'GIF.IMX': IMX, f'{nom}.IMA': open(out, 'rb').read()}, f'build/{nom}.img')
        r = run_gif(card, f'{CMD} {nom.lower()}.ima', imas, stop_after=shows)
        check_run(nom, r, imas, shows)
        check(f'{nom}: bilan', '0 en retard' in r['out'], repr(r['out'][-80:]))
    print(f'({time.time() - t_all:.0f} s)')
    print(f'ECHECS : {fails}')
    sys.exit(1 if fails else 0)


if __name__ == '__main__':
    main()
