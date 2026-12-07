#!/usr/bin/env python3
"""Test du lecteur vidéo PLAY.IMX (exemples/play.asm) dans l'émulateur, AVEC le temps réel (rapport 09).

L'émulateur compte les cycles comme le matériel (3 par instruction, 5 pour LW, 33 par octet SPI en vitesse
rapide avec sd_timing=True), fait avancer VID_FRAME à 60 Hz et vide la FIFO du son à 15 750 Hz. On vérifie :
  - chaque image dessinée est EXACTEMENT celle que redonne le décodeur Python de référence (mkimv.read_imv) ;
  - le dessin commence au bon balayage (2 balayages par image à 30 img/s), aucune image en retard ;
  - le dessin finit avant que le balayage n'atteigne la dernière ligne de l'image (pas de déchirure possible) ;
  - le son joué est exactement celui du fichier, sans trou (pas de sous-débit de la FIFO) ;
  - le bilan affiché, l'arrêt par une touche, un fichier fragmenté (plusieurs morceaux), les erreurs.

Usage :
  python3 outils/test_play_emu.py              tests courts sur une vidéo de synthèse (≈ 1 min)
  python3 outils/test_play_emu.py film.imv     en plus, joue ce .IMV EN ENTIER (Bad Apple : ≈ 5 min)
Dernière ligne : « ECHECS : 0 ».
"""
import os, subprocess, sys, struct, time
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import im1emu, mkimv, mkimx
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


def play_symbols():
    text = asmpp.expand(expand_includes(open('exemples/play.asm', encoding='utf-8').read(), 'exemples'))
    a = Asm(text)
    a.assemble()
    return a.labels


SYM = play_symbols()
IMX, _, _ = mkimx.build('exemples/play.asm')


def synth_video(path, seconds=3):
    """Vidéo de test : mire qui bouge + un son à fréquence variable."""
    subprocess.run(['ffmpeg', '-v', 'error', '-y', '-f', 'lavfi', '-i', f'testsrc2=size=320x240:rate=30:duration={seconds}',
                    '-f', 'lavfi', '-i', f'sine=frequency=440:beep_factor=4:duration={seconds}:sample_rate=44100',
                    '-shortest', '-pix_fmt', 'yuv420p', path], check=True)


def card_with(files, img, frag=False, spc=8, size_mb=40):
    """Image FAT32 contenant `files` ; frag : le dernier fichier est forcé en plusieurs morceaux."""
    if not frag:
        make_image(img, size_mb=size_mb, spc=spc, files=files)
    else:
        names = list(files)
        make_image(img, size_mb=34, spc=1, files={n: files[n] for n in names[:-1]})
        big = files[names[-1]]
        hole = (len(big) // 12 // 512 + 2) * 512                    # ~12 trous
        for i in range(14):
            for tag, size in (('H', hole), ('K', 1024)):
                tmp = f'build/_{tag}{i}'
                open(tmp, 'wb').write(bytes(size))
                subprocess.run(['mcopy', '-i', img, tmp, f'::{tag}{i}.DAT'], check=True)
                os.unlink(tmp)
        r = subprocess.run(['mdir', '-i', img, '::'], capture_output=True, text=True)
        free = int([l for l in r.stdout.splitlines() if 'bytes free' in l][0].split('bytes')[0].replace(' ', ''))
        open('build/_fill', 'wb').write(bytes(free - 4096))
        subprocess.run(['mcopy', '-i', img, 'build/_fill', '::FILL.DAT'], check=True)
        for i in range(14):
            subprocess.run(['mdel', '-i', img, f'::H{i}.DAT'], check=True)
        open('build/_big', 'wb').write(big)
        subprocess.run(['mcopy', '-i', img, 'build/_big', '::' + names[-1]], check=True)
    return im1emu.SDCard.from_image(img)


def run_player(card, cmd, ref_path=None, key_after=None, fast_wait=True, max_cycles=None, verbose=False):
    """Lance « cmd » au moniteur et suit PLAY.IMX image par image. Renvoie un dict de mesures."""
    sess = im1emu.Session('monitor_uart.hex', card)
    cpu = sess.cpu
    cpu.sd_timing = True
    cpu.uart_rx.extend(cmd.encode() + b'\r')
    start_tx = len(cpu.uart_tx)
    a_fr_go, a_fr_dn, a_wl = SYM['fr_go'], SYM['fr_x'], SYM['fr_wl']      # fr_x : juste après le dessin complet de l'image
    frames = []                 # (vframe au début, cycle début, cycle fin)
    draws, dstart = [], None    # double tampon : durée totale d'une image (lecture SD + dessin + attente de la bascule), en cycles
    a_dd, a_fr_w = SYM['fr_dd'], SYM['fr_w']
    vram_ok = True
    colour_ok = None
    nbad = 0
    it = None
    if ref_path:
        hdr, it = mkimv.read_imv(ref_path, with_attr=True)
        fps = hdr[5]
        db = bool(hdr[9] & 16)                  # double tampon (rapport 12 v3)
        pal_hdr = mkimv.header_palette(hdr)     # palette programmable de l'en-tête (ou None)
    else:
        db, pal_hdr = False, None
    pal_ok = None
    torn = [0]                                  # double tampon : écritures dans l'image qu'on est en train de voir
    cur = None
    seen_run = False
    t_start = time.time()
    # chaque écriture dans l'image doit arriver AVANT que le balayage n'affiche sa ligne (pas de déchirure) :
    # ligne r de l'image = lignes d'écran 48 + 2r ; le blanking commence au « tick » (fin de la ligne 479)
    race = {'tick': None, 'worst': -10 ** 9}
    orig_write = cpu.write

    def write(a, v):
        if db and seen_run and cpu.gfx_fb4 and 0xA000 <= a < 0xC400:
            if (cpu.bank[0] - cpu.fb_bank0) // 2 == cpu.fb_shown() and (cpu.bank[0] - cpu.fb_bank0) % 2 == 0:
                torn[0] += 1
        elif race['tick'] is not None and cpu.gfx_mode and (0x8000 <= a < 0x8D80 or (cpu.gfx_fb4 and 0xA000 <= a < 0xC400)):
            if cpu.gfx_fb4:                               # image 4 bits en SDRAM : 64 mots par ligne ; la ligne r est lue par le recuperateur
                w = a - 0xA000 if a >= 0xA000 else 0      # pendant les 2 lignes d'ecran qui PRECEDENT son affichage (96 + 2r) : echeance = ligne 94 + 2r
                row, y0 = w // 64, 94
            elif a < 0x8C00:
                row, y0 = (a - 0x8000) // 16, 48          # ligne de l'image
            else:
                row, y0 = (a - 0x8C00) // 16 * 8, 48      # attributs : 1re ligne de la rangée de cases
            late = cpu.cycles - (race['tick'] + (45 + y0 + 2 * row) * 800)
            if late > race['worst']:
                race['worst'] = late
        orig_write(a, v)
    cpu.write = write
    while True:
        pc = cpu.pc
        if pc == a_wl and fast_wait:
            # boucle d'attente de VID_FRAME : on avance l'horloge jusqu'au balayage attendu (même résultat, plus vite)
            tgt = cpu.mem[im1emu.MASK & (SYM.get('VB', 0x6000) + 6)]
            vf = cpu.vframe()
            if ((vf - tgt) & 0xFFFF) >= 0x8000:
                need = ((tgt - vf) & 0xFFFF)
                nxt = im1emu.VFRAME_FIRST + (vf + need - 1) * im1emu.FRAME_CYCLES
                if nxt > cpu.cycles:
                    cpu.cycles = nxt - 11
        if pc == a_dd:
            dstart = cpu.cycles
        elif pc == a_fr_w and dstart is not None:
            draws.append(cpu.cycles - dstart)           # lecture SD + dessin dans l'image cachée (avant l'attente du balayage)
            dstart = None
        if pc == a_fr_go:
            cur = (cpu.vframe(), cpu.cycles)
            race['tick'] = im1emu.VFRAME_FIRST + (cur[0] - 1) * im1emu.FRAME_CYCLES
            seen_run = True
        elif pc == a_fr_dn and cur:
            frames.append((cur[0], cur[1], cpu.cycles))
            if it is not None:
                try:
                    scr, _, at = next(it)
                    got = [cpu.fb4_word(w, cpu.fb_shown() if db else 0) for w in range(9216)] if len(scr) == 9216 else cpu.vram[:3072]
                    if got != scr or (at is not None and cpu.attr != at):
                        nbad += 1
                        if os.environ.get("PLAYDBG"): print("   image differente :", len(frames) - 1, sum(1 for a_, b_ in zip(got, scr) if a_ != b_), "mots", cpu.fb_shown(), cpu.vframe(), flush=True)
                        vram_ok = False
                    if len(scr) == 9216 and len(frames) == 40:
                        exp4 = [[(scr[y * 64 + x // 4] >> (12 - 4 * (x % 4))) & 15 for x in range(256)] for y in range(144)]
                        colour_ok = cpu.gfx_fb4 == 1 and cpu.screen_colors4(cpu.fb_shown() if db else 0) == exp4
                        pal_ok = cpu.pal_en == (1 if pal_hdr is not None else 0) and \
                            (pal_hdr is None or [tuple(c) for c in cpu.palette_rgb()] == [tuple(int(x) for x in c) for c in pal_hdr])
                    if at is not None and len(frames) == 40:                       # couleurs réellement affichées (cases de 8 x 8)
                        exp = [[((at[(y // 8 * 32 + x // 8) // 2] & 0xFF if (y // 8 * 32 + x // 8) & 1 else at[(y // 8 * 32 + x // 8) // 2] >> 8) >> (0 if (scr[y * 16 + x // 16] >> (15 - x % 16)) & 1 else 4)) & 15
                                for x in range(256)] for y in range(192)]
                        colour_ok = cpu.gfx_attr == 1 and cpu.screen_colors() == exp
                except StopIteration:
                    pass
            if key_after is not None and len(frames) == key_after:
                cpu.uart_rx.append(ord(' '))
            if verbose and len(frames) % 300 == 0:
                print(f'   … {len(frames)} images ({time.time() - t_start:.0f} s)', flush=True)
            cur = None
        try:
            cpu.step()
        except im1emu.Halt:
            raise
        if seen_run or len(cpu.uart_tx) > start_tx:
            if bytes(cpu.uart_tx).endswith(b'> ') and not cpu.uart_rx and len(cpu.uart_tx) > start_tx + 2:
                break
        if max_cycles and cpu.cycles > max_cycles:
            break
    cpu.audio_update()
    out = bytes(cpu.uart_tx[start_tx:]).decode('utf-8', errors='replace')
    return dict(cpu=cpu, frames=frames, vram_ok=vram_ok, colour_ok=colour_ok, pal_ok=pal_ok, torn=torn[0], draws=draws, nbad=nbad, out=out, race=race['worst'])


def check_run(tag, r, imv, n_expected=None, stopped=False):
    hdr, it = mkimv.read_imv(imv)
    nf = hdr[7] | hdr[8] << 16
    fps = hdr[5]
    fr = r['frames']
    n = n_expected if n_expected is not None else nf
    check(f'{tag}: {n} images dessinées', len(fr) == n, f'({len(fr)})')
    check(f'{tag}: chaque image = décodeur de référence', r['vram_ok'], f'({r["nbad"]} différentes)')
    # cadence : la k-ième image commence au balayage v0 + floor(k * 60 / fps)
    v0 = fr[0][0] if fr else 0
    late = [k for k, (v, c0, c1) in enumerate(fr) if v != (v0 + (k * 60) // fps) & 0xFFFF]
    check(f'{tag}: cadence (aucune image en retard)', not late, f'images {late[:5]}')
    # course avec le balayage : chaque mot écrit avant que sa ligne ne soit affichée
    tick = lambda v: im1emu.VFRAME_FIRST + (v - 1) * im1emu.FRAME_CYCLES
    worst = max((c1 - tick(v) for v, c0, c1 in fr), default=0)
    if hdr[9] & 16:
        # double tampon : on ne dessine jamais dans l'image affichée ; l'image est montrée au balayage prévu
        check(f'{tag}: jamais d\'écriture dans l\'image affichée', r['torn'] == 0, f'({r["torn"]} écritures)')
    else:
        check(f'{tag}: pas de déchirure (dessin le plus long : {worst / 25200:.2f} ms ; marge minimale sur le balayage : '
              f'{-r["race"] / 25200:.2f} ms)', r['race'] < 0)
    # son : tout le flux du fichier, dans l'ordre, sans trou entre le 1er et le dernier échantillon
    if hdr[9] & 1:
        words = []
        for _, a in mkimv.read_imv(imv)[1]:
            words += a
        want = []
        for w in words:
            want += [w >> 8, w & 0xFF]
        got = [s for _, s in r['cpu'].audio_out]
        first = next((i for i, s in enumerate(got) if s is not None), None)
        played = got[first:] if first is not None else []
        last = max((i for i, s in enumerate(played) if s is not None), default=-1)
        holes = sum(1 for s in played[:last + 1] if s is None)
        if stopped:
            check(f'{tag}: son = début du fichier', [s for s in played[:last + 1]] == want[:last + 1])
        else:
            check(f'{tag}: son complet ({len(want)} échantillons) sans trou', played[:last + 1] == want and holes == 0,
                  f'(joués {last + 1}, trous {holes})')
        # synchro : le 1er échantillon part au moment où la 1re image commence (même balayage)
        t_first = r['cpu'].audio_out[first][0] if first is not None else 0
        check(f'{tag}: son et image démarrent ensemble ({(t_first - fr[0][1]) / 25200:.2f} ms d\'écart)',
              0 <= t_first - fr[0][1] < 2 * im1emu.AUD_PERIOD + 200)
    return worst


def main():
    synth = 'build/synth.mp4'
    synth_video(synth, 3)
    imv = 'build/SYNTH.IMV'
    mkimv.build(synth, imv, quiet=True)
    imx = IMX

    print('== lecture normale (clusters de 4 Ko)')
    card = card_with({'PLAY.IMX': imx, 'SYNTH.IMV': open(imv, 'rb').read()}, 'build/play.img')
    r = run_player(card, 'run play.imx synth.imv', imv)
    check_run('normal', r, imv)
    check('normal: bilan affiché', 'synth.imv : 90 images, 0 en retard, 0 coupure(s) du son' in r['out'], repr(r['out'][-120:]))
    check('normal: retour au mode texte', r['cpu'].gfx_mode == 0 and r['cpu'].aud_play == 0 and r['cpu'].aud_amp == 0)
    reads18 = sum(1 for k, _ in card.log if k == 'r')
    check('normal: lecture en un seul flux CMD18 (+ secteurs de FAT)', card.n_cmd < 60, f'({card.n_cmd} commandes)')

    print('== couleur par case de 8 x 8 (rapport 11)')
    imvc = 'build/SYNTHC.IMV'
    mkimv.build(synth, imvc, quiet=True, couleur_case=True, verifier=True)
    hdrc, _ = mkimv.read_imv(imvc)
    check('couleur: en-tête (drapeau bit 1)', hdrc[9] & 2 == 2)
    card = card_with({'PLAY.IMX': imx, 'SYNTHC.IMV': open(imvc, 'rb').read()}, 'build/play_c.img')
    r = run_player(card, 'run play.imx synthc.imv', imvc)
    check_run('couleur', r, imvc)
    check('couleur: image et attributs = décodeur de référence, couleurs affichées justes', r['colour_ok'] is True)
    check('couleur: bilan affiché', 'synthc.imv : 90 images, 0 en retard, 0 coupure(s) du son' in r['out'], repr(r['out'][-120:]))
    check('couleur: retour au mode texte (couleur par case coupée)', r['cpu'].gfx_mode == 0 and r['cpu'].gfx_attr == 0)

    print('== image 4 bits par pixel 256 x 144 (rapport 12)')
    imv4 = 'build/SYNTH4.IMV'
    mkimv.build(synth, imv4, quiet=True, couleur_pixel=True, verifier=True)
    hdr4, _ = mkimv.read_imv(imv4)
    check('4 bits: en-tête (hauteur 144, drapeau bit 2)', hdr4[4] == 144 and hdr4[9] & 4 == 4)
    card = card_with({'PLAY.IMX': imx, 'SYNTH4.IMV': open(imv4, 'rb').read()}, 'build/play_4.img')
    r = run_player(card, 'run play.imx synth4.imv', imv4)
    check_run('4 bits', r, imv4)
    check('4 bits: image (3 pages) = décodeur de référence, couleurs affichées justes', r['colour_ok'] is True)
    check('4 bits: bilan affiché', 'synth4.imv : 90 images, 0 en retard, 0 coupure(s) du son' in r['out'], repr(r['out'][-120:]))
    check('4 bits: retour au mode texte', r['cpu'].gfx_mode == 0 and r['cpu'].gfx_fb4 == 0 and r['cpu'].gfx_attr == 0)

    print('== palette programmable (rapport 12 v3)')
    imvp = 'build/SYNTHP.IMV'
    mkimv.build(synth, imvp, quiet=True, couleur_pixel=True, palette_auto=True, verifier=True)
    hdrp, _ = mkimv.read_imv(imvp)
    check('palette: en-tête (drapeaux bits 2 et 3, 16 couleurs aux mots 16-31)', hdrp[9] & 12 == 12 and any(hdrp[16:32]))
    card = card_with({'PLAY.IMX': imx, 'SYNTHP.IMV': open(imvp, 'rb').read()}, 'build/play_p.img')
    r = run_player(card, 'run play.imx synthp.imv', imvp)
    check_run('palette', r, imvp)
    check('palette: image juste, couleurs affichées justes', r['colour_ok'] is True)
    check('palette: les 16 couleurs de l\'en-tête sont dans la palette matérielle (VID_MODE bit 3)', r['pal_ok'] is True)
    check('palette: bilan affiché', 'synthp.imv : 90 images, 0 en retard, 0 coupure(s) du son' in r['out'], repr(r['out'][-120:]))
    check('palette: retour au mode texte et à la palette CGA', r['cpu'].gfx_mode == 0 and r['cpu'].pal_en == 0
          and r['cpu'].palette_rgb()[6] == (0xAA, 0x55, 0x00))

    print('== double tampon (rapport 12 v3)')
    imvd = 'build/SYNTHD.IMV'
    mkimv.build(synth, imvd, quiet=True, couleur_pixel=True, palette_auto=True, double_tampon=True, verifier=True)
    hdrd, _ = mkimv.read_imv(imvd)
    check('double tampon: en-tête (drapeaux bits 2, 3 et 4)', hdrd[9] & 28 == 28)
    card = card_with({'PLAY.IMX': imx, 'SYNTHD.IMV': open(imvd, 'rb').read()}, 'build/play_d.img')
    r = run_player(card, 'run play.imx synthd.imv', imvd)
    check_run('double tampon', r, imvd)
    check('double tampon: chaque image affichée = décodeur de référence, couleurs justes', r['colour_ok'] is True and r['vram_ok'])
    check('double tampon: bilan affiché', 'synthd.imv : 90 images, 0 en retard, 0 coupure(s) du son' in r['out'], repr(r['out'][-120:]))
    check('double tampon: retour au mode texte', r['cpu'].gfx_mode == 0 and r['cpu'].gfx_fb4 == 0)
    check('double tampon: les deux images ont servi', r['cpu'].fb_log[-1][0] > 0 and {v for _, v in r['cpu'].fb_log} == {0, 1})

    # sans son : tous les enregistrements ont n = 0 (autre chemin dans le lecteur) ; bruit : toutes les images changent,
    # le budget (5 500 mots par image) est atteint à chaque image : c'est le pire cas pour le temps
    imvs = 'build/SYNTHS.IMV'
    mkimv.build(synth, imvs, quiet=True, couleur_pixel=True, palette_auto=True, double_tampon=True, son=False, verifier=True)
    card = card_with({'PLAY.IMX': imx, 'SYNTHS.IMV': open(imvs, 'rb').read()}, 'build/play_s.img')
    r = run_player(card, 'run play.imx synths.imv', imvs)
    check_run('double tampon sans son', r, imvs)
    check('double tampon sans son: images justes', r['colour_ok'] is True and r['vram_ok'])
    noise = 'build/noise.mp4'
    subprocess.run(['ffmpeg', '-v', 'error', '-y', '-f', 'lavfi', '-i', 'nullsrc=s=256x144:r=30:d=1.5,geq=random(1)*255:random(2)*255:random(3)*255',
                    '-f', 'lavfi', '-i', 'sine=frequency=330:duration=1.5:sample_rate=44100', '-shortest', '-pix_fmt', 'yuv420p', noise], check=True)
    imvn = 'build/NOISE.IMV'
    mkimv.build(noise, imvn, quiet=True, couleur_pixel=True, palette_auto=True, double_tampon=True, verifier=True)
    hdrn, _ = mkimv.read_imv(imvn)
    card = card_with({'PLAY.IMX': imx, 'NOISE.IMV': open(imvn, 'rb').read()}, 'build/play_n.img')
    r = run_player(card, 'run play.imx noise.imv', imvn)
    check_run('double tampon bruit', r, imvn)
    check('double tampon bruit: images justes, 0 en retard, 0 coupure du son', r['colour_ok'] is True and r['vram_ok']
          and ', 0 en retard, 0 coupure(s) du son' in r['out'], repr(r['out'][-100:]))
    wmax = max(r['draws'])
    check(f'double tampon bruit: image la plus longue (lecture SD + dessin) = {wmax / 25200:.1f} ms ; il reste {33.3 - 4.4 - wmax / 25200:.1f} ms avant la bascule (33,3 ms - 4,4 ms de bascule)', wmax < 0.8 * (840000 - 111200))

    print('== fichier fragmenté (clusters de 512 octets, ~12 morceaux)')
    card = card_with({'PLAY.IMX': imx, 'SYNTH.IMV': open(imv, 'rb').read()}, 'build/play_frag.img', frag=True)
    r = run_player(card, 'run play.imx synth.imv', imv)
    check_run('frag', r, imv)

    print('== arrêt par une touche')
    card = card_with({'PLAY.IMX': imx, 'SYNTH.IMV': open(imv, 'rb').read()}, 'build/play.img')
    r = run_player(card, 'run play.imx synth.imv', imv, key_after=20)
    check('touche: arrêt rapide', 20 <= len(r['frames']) <= 22, f'({len(r["frames"])} images)')
    check('touche: « (arrete) » affiché', '(arrete)' in r['out'], repr(r['out'][-80:]))
    check('touche: son et ampli coupés, mode texte', r['cpu'].aud_play == 0 and r['cpu'].aud_amp == 0
          and not r['cpu'].aud_fifo and r['cpu'].gfx_mode == 0)

    print('== erreurs')
    r = run_player(card, 'run play.imx', None)
    check('sans nom : usage', 'usage : run play.imx' in r['out'], repr(r['out']))
    r = run_player(card, 'run play.imx absent.imv', None)
    check('fichier absent : erreur 1002', 'fichier : erreur 1002' in r['out'], repr(r['out']))
    r = run_player(card, 'run play.imx play.imx', None)
    check('pas un .IMV : erreur 2006', 'erreur 2006' in r['out'] and r['cpu'].gfx_mode == 0, repr(r['out']))

    if len(sys.argv) > 1:
        full = sys.argv[1]
        name = 'FILM.IMV'                                          # nom 8.3 sur la carte virtuelle, quel que soit le fichier
        print(f'== {name} en entier (≈ {os.path.getsize(full) / 1e6:.1f} Mo)')
        card = card_with({'PLAY.IMX': imx, name: open(full, 'rb').read()}, 'build/play_full.img',
                         size_mb=max(40, os.path.getsize(full) // 1_000_000 + 40), spc=64)
        t = time.time()
        r = run_player(card, f'run play.imx {name.lower()}', full, verbose=True)
        worst = check_run('complet', r, full)
        print(f'   {len(r["frames"])} images en {time.time() - t:.0f} s d\'émulation ; bilan : {r["out"].strip()[-90:]}')
    print(f'ECHECS : {fails}')


if __name__ == '__main__':
    main()
