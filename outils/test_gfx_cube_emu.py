#!/usr/bin/env python3
"""Rapport 16, étape 7 : exemples/gfx_cube.asm (démo 3D : 2 cubes en Gouraud, double tampon, test Z, faces arrière éliminées) dans l'émulateur
(outils/im1emu.py + outils/gfx_card.py GfxCard(etape=7) + outils/gfx_model.py Moteur(geo=True)).

  (a) le fichier : exemples/gfx_cube.asm est à jour (outils/mk_gfx_cube.py --check), s'assemble, tient sous 0x4000 (tampon de commandes), aucun texte ne
      contient « > » suivi d'une espace, GFX_CUBE.IMX identique à ce que fabrique outils/mkimx.py ;
  (b) le programme dans l'émulateur (NFR = 8 images, TSHOW = 3, mesures de 6, 6 et 10 tours ; --complet : les valeurs du fichier, 300 images), en 720p puis en 480p : « RESULTAT : OK », aucune ligne ERREUR,
      retour à l'invite du moniteur ; les NCHK pixels relus = le modèle ; TOUS les mots écrits dans GFX_CMD = ceux que prédit outils/mk_gfx_cube.py (flux) ;
      la SDRAM finale (2 tampons couleur, plan Z, surface des mesures) = le rejeu de ces mots par gfx_model.Moteur(geo=True) ; GFX_VFRAME + NFR (une
      image de la carte par image dessinée) ; GFX_REJ de la démo = somme de T_REJ ; GFX_FREE respecté (aucun mot perdu) ; mesures : images/s et
      triangles/s affichés et plausibles ; l'écran à la fin = tampon du dernier SWAP + texte ; GFX_DISP = 0 à la sortie ;
  (c) mutants de la carte (élimination des faces arrière oubliée, NEAR décalé, matrice transposée, test Z oublié, GFX_REJ qui ne compte pas, couleur de VERTEX
      perdue, projection décalée d'un 1/16 de pixel, carte de l'étape 6 qui saute les codes 3D, GFX_FREE qui ment) : tous doivent donner « RESULTAT : ECHEC » ;
  (d) carte absente.
Lancer : python3 outils/test_gfx_cube_emu.py      (dernière ligne : « ECHECS : 0 » ; ≈ 1 à 2 minutes)
Il faut numpy (PATH du venv).
"""
import os
import re
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..')
sys.path.insert(0, HERE)
import numpy as np
import asmpp
import mkimx
import gfx_model as gm
import mk_gfx_cube as mk
from im1asm import Asm, expand_includes
from im1emu import Session
from gfx_card import GfxCard, SdramVue, CMD_DEPTH

fails = 0
T0 = time.time()


def check(name, cond, info=''):
    global fails
    print(('OK    ' if cond else 'ECHEC '), name, '' if cond else info)
    if not cond:
        fails += 1


os.chdir(ROOT)
BUILD = os.path.join(ROOT, 'build')
os.makedirs(BUILD, exist_ok=True)

# ---------------------------------------------------------------------------------------------------------------
#  (a) le fichier
# ---------------------------------------------------------------------------------------------------------------
SRCP = os.path.join(ROOT, 'exemples', 'gfx_cube.asm')
text = open(SRCP, encoding='utf-8').read()
tpl = open(os.path.join(HERE, 'gfx_cube.tpl'), encoding='utf-8').read()
check('exemples/gfx_cube.asm est à jour (gabarit outils/gfx_cube.tpl + tables de outils/mk_gfx_cube.py)',
      text == tpl.replace(';@@EQU@@', mk.equ_block()).replace(';@@DATA@@', mk.data_block()))
check('« > » suivi d\'une espace : nulle part dans les textes', not re.search(r'\.string "[^"]*> ', text))
COMPLET = '--complet' in sys.argv          # python3 outils/test_gfx_cube_emu.py --complet : la version de 300 images (≈ 1 minute de plus)
NFR, TSHOW, NBA, NBB, NBC = (300, 120, 100, 100, 300) if COMPLET else (8, 3, 6, 6, 10)
for nom, v in (('NFR', 300), ('TSHOW', 120), ('NBA', 100), ('NBB', 100), ('NBC', 300)):
    check(f'.equ {nom} en tête (valeur complète {v})', re.search(rf'^\.equ {nom},\s+{v}\s', text, re.M) is not None)
small = text
for nom, v in (('NFR', NFR), ('TSHOW', TSHOW), ('NBA', NBA), ('NBB', NBB), ('NBC', NBC)):
    small = re.sub(rf'^\.equ {nom},\s+\d+ ', f'.equ {nom},     {v} ', small, flags=re.M)
SMALL = os.path.join(BUILD, 'gfx_cube_court.asm')
open(SMALL, 'w', encoding='utf-8').write(small)
data_imx, ORG, _ = mkimx.build(SMALL)
WORDS = [int.from_bytes(data_imx[i:i + 2], 'big') for i in range(2, len(data_imx), 2)]
asm = Asm(asmpp.expand(expand_includes(small, os.path.dirname(SMALL))))
asm.assemble()
LAB = asm.labels
check(f'assemble : {len(WORDS)} mots à partir de 0x{ORG:04X}, tout sous 0x4000 (tampon de commandes CB = 0x4000)', ORG == 0x1100 and ORG + len(WORDS) < 0x4000)
full_imx, forg, _ = mkimx.build(SRCP)
check('GFX_CUBE.IMX : la version complète s\'assemble (même taille que la version courte) et le fichier exemples/GFX_CUBE.IMX est celui de mkimx.py',
      forg == 0x1100 and len(full_imx) == len(data_imx) and open(os.path.join(ROOT, 'exemples', 'GFX_CUBE.IMX'), 'rb').read() == full_imx)
SKIP = (LAB['nd_lp'], LAB['wv_lp'], LAB['wi_lp'])


def run_prog(gfx, key=True, max_instr=600_000_000):
    """Lance le programme (« g 1100 » au moniteur) ; rend le texte de l'UART et des instantanés (scène de test montrée, fin)."""
    s = Session(os.path.join(ROOT, 'monitor_uart.hex'), None, gfx=gfx)
    cpu = s.cpu
    for i, w in enumerate(WORDS):
        cpu.mem[ORG + i] = w
    cpu.uart_rx.extend(b'g 1100\r')
    start = len(cpu.uart_tx)
    st = dict(bench=False, scene=None, fin=None, last=len(cpu.uart_tx))

    def hook():
        pc = cpu.pc
        if pc == LAB['x_bench']:
            st['bench'] = True
        if pc in SKIP and gfx is not None and not st['bench']:
            nv = gfx.next_vblank(cpu.cycles)
            if nv - cpu.cycles > 800:
                cpu.cycles = nv - 400
        elif pc == LAB['x_anim'] and gfx is not None and st['scene'] is None:
            st['scene'] = (gfx.screen(cpu.cycles), list(gfx.vram), list(gfx.vreg), gfx.display_state(cpu.cycles)[:5])
        elif pc == LAB['getc'] and st['fin'] is None:
            st['fin'] = (gfx.screen(cpu.cycles) if gfx is not None else None, list(gfx.vram) if gfx is not None else None, cpu.cycles)
            if key:
                cpu.uart_rx.append(ord('x'))
        if len(cpu.uart_tx) != st['last']:
            st['last'] = len(cpu.uart_tx)
            return bytes(cpu.uart_tx[-2:]) == b'> '
        return False
    t = time.time()
    try:
        s.run(hook, max_instr)
        out = bytes(cpu.uart_tx[start:]).decode('latin-1').replace('\r\n', '\n')
    except TimeoutError as e:
        out = 'TROP LONG ' + str(e)[:300] + bytes(cpu.uart_tx[start:]).decode('latin-1')
    st.update(out=out, cpu=cpu, secs=time.time() - t)
    if gfx is not None:
        gfx.settle()
    return st


def rgb_of(w):
    r, g, b = (w >> 11) & 31, (w >> 5) & 63, w & 31
    return ((((r << 3) | (r >> 2)) << 16) | (((g << 2) | (g >> 4)) << 8) | ((b << 3) | (b >> 2))).astype(np.uint32)


def exp_render(words, x2, fmt):
    W, H = gm.FORMATS[fmt]
    rgb = rgb_of(np.asarray(words, dtype=np.uint32))
    if x2:
        rgb = np.repeat(np.repeat(rgb, 2, axis=0), 2, axis=1)
    h, w = rgb.shape
    out = np.zeros((H, W), dtype=np.uint32)
    y0, x0 = (H - h) // 2, (W - w) // 2
    out[y0:y0 + h, x0:x0 + w] = rgb
    return out


def first_diff(a, b):
    if a.shape != b.shape:
        return f'formes {a.shape} / {b.shape}'
    d = np.argwhere(a != b)
    return f'{len(d)} pixels, premier (y, x) = {tuple(d[0])} : {a[tuple(d[0])]:06x} / {b[tuple(d[0])]:06x}' if len(d) else ''


def expected_screen(mem, base, x2, fmt, vram):
    img = mem[base:base + 230400].reshape(360, 640)
    opq = np.array(gm.text(fmt, vram, 0, 0, 0), dtype=np.uint32)
    msk = np.array([[v is not None for v in r] for r in gm.text(fmt, vram, 0, 0, 0, overlay=True)])
    return np.where(msk, opq, exp_render(img, x2, fmt)), msk


REGIONS = ((mk.B0, 230400), (mk.B1, 230400), (mk.ZP, 230400), (mk.B2, 230400))
FLUX = mk.flux(NFR, NBA, NBB, NBC)
F = gm.FRAME_CYCLES


def good_run_checks(tag, gfx, st, fmt):
    out = st['out']
    check(f'{tag} : RESULTAT : OK, aucune ligne ERREUR, retour à l\'invite du moniteur', 'RESULTAT : OK' in out and 'ERREUR' not in out and out.rstrip().endswith('>'), out[-900:])
    check(f'{tag} : {mk.NCHK} pixels de la scène de test relus par la fenêtre 0xE000 : 0 faux', f'pixels relus : 0 points de controle faux' in out, out[:1200])
    mm = re.search(r'demo : (\d+) images dessinees, GFX_VFRAME \+ (\d+) en (\d+) ms : (\d+),(\d) images/s, (\d+) triangles/s envoyes \(24 par image\), GFX_REJ = (\d+)', out)
    nf, nv, ms, fi, fd, tps, rej = (int(x) for x in mm.groups()) if mm else (0,) * 7
    exp_rej = sum(mk.T_REJ[i % mk.NA] for i in range(NFR))
    check(f'{tag} : démo de {NFR} images : GFX_VFRAME + {NFR} exactement (une image de la carte par image dessinée) : {ms} ms, {fi},{fd} images/s, {tps} triangles/s',
          nf == NFR and nv == NFR and NFR * 16 <= ms <= NFR * 17 + 150 and (400 if NFR < 50 else 580) <= 10 * fi + fd <= 700 and 1000 <= tps <= 2000, str(mm and mm.groups()))
    check(f'{tag} : GFX_REJ de la démo = {exp_rej} (somme des faces arrière et rejets des {NFR} images, calculée par le modèle)', rej == exp_rej, f'{rej} / {exp_rej}')
    ma = re.search(r'mesure A : [^:]*: (\d+) us par image = (\d+),(\d) images/s', out)
    mb = re.search(r'mesure B : [^:]*: (\d+) us par paire = (\d+),(\d) milliers de triangles/s', out)
    mc = re.search(r'mesure C : [^:]*: (\d+) us = (\d+),(\d) milliers de triangles/s, (\d+),(\d) milliers de sommets/s', out)
    ua, ub, uc = (int(m.group(1)) if m else 0 for m in (ma, mb, mc))
    check(f'{tag} : mesures de débit affichées : A {ua} us par image (images complètes : ≥ 60 par seconde), B {ub} us par paire de cubes, C {uc} us par petit cube',
          ma is not None and mb is not None and mc is not None and 0 < ua < 16000 and 0 < ub and 0 < uc < ub, out[-900:])
    if ma and mb and mc:
        fa = int(ma.group(2)) + int(ma.group(3)) / 10
        kb = int(mb.group(2)) + int(mb.group(3)) / 10
        kc = int(mc.group(2)) + int(mc.group(3)) / 10
        vc = int(mc.group(4)) + int(mc.group(5)) / 10
        check(f'{tag} : débits cohérents : A {fa} images/s = 10⁶ / {ua} us ; B {kb} ktri/s = 24 000 / {ub} us ; C {kc} ktri/s = 12 000 / {uc} us, {vc} ksommets/s = 8 000 / {uc} us',
              abs(fa - 1e6 / ua) / (1e6 / ua) < 0.01 and abs(kb - 24000 / ub) / (24000 / ub) < 0.03 and abs(kc - 12000 / uc) / (12000 / uc) < 0.05 and abs(vc - 8000 / uc) / (8000 / uc) < 0.05,
              f'{fa} {kb} {kc} {vc}')
    # le flux : TOUS les mots écrits dans GFX_CMD
    ok = gfx.cmd_log == FLUX
    d = next((i for i, (a, b) in enumerate(zip(gfx.cmd_log, FLUX)) if a != b), None)
    check(f'{tag} : les {len(FLUX)} mots écrits dans GFX_CMD = ceux que prédit outils/mk_gfx_cube.py (flux : init, scène, {NFR} images, mesures)', ok, f'{len(gfx.cmd_log)} mots, premier écart au mot {d}')
    # SDRAM finale = rejeu par le modèle
    mem = np.zeros(1 << 22, dtype=np.uint16)
    m = gm.Moteur(mem, geo=True)
    m.execute(gfx.cmd_log)
    same = all((np.array(gfx.sdram_read(a, n), dtype=np.uint16) == mem[a:a + n]).all() for a, n in REGIONS)
    check(f'{tag} : SDRAM de la carte = rejeu des {len(gfx.cmd_log)} mots de commandes par gfx_model.Moteur(geo=True) (2 tampons couleur, plan Z, surface des mesures : {sum(n for _, n in REGIONS)} mots)', same and not m.pendant)
    check(f'{tag} : GFX_CERR du modèle = 0 ; aucun mot perdu, la FIFO s\'est remplie de plus de 100 mots (le CPU a pris de l\'avance) sans dépasser 1 024',
          m.compteurs['cerr'] == 0 and gfx.lost == 0 and not gfx.lost_flag and 100 <= gfx.fifo_max <= CMD_DEPTH, f'{m.compteurs} {gfx.lost} {gfx.fifo_max}')
    # SWAP : l'ordre
    sw = gfx.swap_log
    want = [(mk.B0, 0)] + [(mk.B1 if i % 2 == 0 else mk.B0, 1) for i in range(NFR)]
    check(f'{tag} : SWAP dans l\'ordre : p[0] = 0 (tampon 0 : scène de test), puis {NFR} SWAP p[0] = 1 qui alternent tampon 1 / tampon 0', [(b, a) for (b, a, _, _) in sw] == want, str([(hex(b), a) for (b, a, _, _) in sw]))
    k0 = gm.scan_times(fmt)[0]
    ends = [e for (_, a, _, e) in sw if a]
    gaps = [b - a for a, b in zip(ends, ends[1:])]
    check(f'{tag} : un seul échange par blanking vertical : chaque SWAP p[0] = 1 repart à un début de blanking, et deux SWAP de la démo sont séparés d\'exactement une trame ({F} cycles)',
          all((e + gfx.vf_phase) % F == k0 % F for e in ends) and gaps == [F] * (NFR - 1), str(gaps))
    # l'écran
    scr, vr, _ = st['fin']
    base = sw[-1][0]
    want_scr, msk = expected_screen(mem, base, 1 if fmt == '720' else 0, fmt, vr)
    check(f'{tag} : écran de la carte à la fin = tampon {1 if base else 0} du modèle ({"×2" if fmt == "720" else "×1, centré"}) + texte par-dessus ; il y a du texte ({int(msk.sum())} pixels)',
          np.array_equal(np.array(scr, dtype=np.uint32), want_scr) and msk.sum() > 500, first_diff(np.array(scr, dtype=np.uint32), want_scr))
    # la scène de test montrée = la scène du modèle
    sc, vr0, vreg0, dstate = st['scene']
    memt = mk.MEMT
    want_sc, msk0 = expected_screen(memt, 0, 1 if fmt == '720' else 0, fmt, vr0)
    check(f'{tag} : écran pendant la scène de test (avant la démo) = le tampon 0 du modèle (2 cubes), texte par-dessus ; GFX_DISP = {13 if fmt == "720" else 9}',
          np.array_equal(np.array(sc, dtype=np.uint32), want_sc) and dstate[0] == (13 if fmt == '720' else 9) and dstate[1] == 0, first_diff(np.array(sc, dtype=np.uint32), want_sc))
    check(f'{tag} : à la sortie GFX_DISP = 0 (modes hérités), DISP_BASE = 0, DISP_W = 640', gfx.disp == 0 and gfx.base_h == 0 and gfx.base_l == 0 and gfx.disp_w == 640)
    rows = [''.join(chr(vr[y * 80 + x] & 0xFF) for x in range(80)) for y in range(30)]
    check(f'{tag} : à l\'écran, ligne 29 « RESULTAT : OK », ligne 24 « demo : », ligne 25 « mesure A »', rows[29].startswith('RESULTAT : OK') and rows[24].startswith('demo : ') and rows[25].startswith('mesure A'), rows[29] + '|' + rows[24] + '|' + rows[25])
    return rows


gA = GfxCard(etape=7)
stA = run_prog(gA)
print(stA['out'])
print(f'      ({stA["secs"]:.0f} s de calcul, {stA["cpu"].cycles / 25.2e6:.1f} s simulées)')
rowsA = good_run_checks('720p', gA, stA, '720')
check('720p : le programme annonce 1280x720 / x2', 'carte graphique en 1280x720 : image 640x360 montree en x2' in stA['out'])
for r in rowsA[22:30]:
    print('      écran |' + r.rstrip())

g4 = GfxCard(etape=7, p720=False, vf_phase=123_456)
st4 = run_prog(g4)
good_run_checks('480p', g4, st4, '480')
check('480p : le programme annonce 640x480, image montrée au centre en x1', 'carte graphique en 640x480 : image 640x360 montree au centre en x1' in st4['out'])

# la scène de test des pixels : les points de contrôle viennent du modèle ; vérification indépendante par les images de référence de la docstring de mk_gfx_cube
img = mk.MEMT[mk.B0:mk.B0 + 230400].reshape(360, 640)
check(f'les {mk.NCHK} points de contrôle sont variés : {mk.NCOL} couleurs différentes, des pixels de fond, du dégradé, des contours', mk.NCOL > 50 and sum(1 for (_, _, v) in mk.CHK if v == mk.BG) >= 12)


# ---- mutants de la carte : tous doivent donner RESULTAT : ECHEC ----
class CarteMoteur(GfxCard):
    classe = gm.Moteur

    def reset(self, cycles=0):
        super().reset(cycles)
        self.model = self.classe(SdramVue(self), tri_2d=True, geo=True)


class MoteurSansCull(gm.Moteur):
    def _cmd(self, code, p, a):
        if code == 0x09:
            a = [a[0] & ~8]
        super()._cmd(code, p, a)


class MoteurNear(gm.Moteur):
    def _vertex(self, n, x, y, z, c):
        near = self.near
        self.near = near - 1                                          # ze = NEAR passe pour « devant »
        super()._vertex(n, x, y, z, c)
        self.near = near


class MoteurTransposee(gm.Moteur):
    def _cmd(self, code, p, a):
        if code == 0x11:
            a = [a[3 * (j % 3) + j // 3] for j in range(9)] + list(a[9:])
        super()._cmd(code, p, a)


class MoteurSansZ(gm.Moteur):
    def _cmd(self, code, p, a):
        if code == 0x09:
            a = [a[0] & ~1]
        super()._cmd(code, p, a)


class MoteurRejMuet(gm.Moteur):
    def _tri_cache(self, i0, i1, i2):
        super()._tri_cache(i0, i1, i2)
        self.compteurs['rej'] = 0


class MoteurSansCouleur(gm.Moteur):
    def _vertex(self, n, x, y, z, c):
        super()._vertex(n, x, y, z, c & 0xF7DE)                       # un bit perdu dans chaque couleur


class MoteurDecale(gm.Moteur):
    def _vertex(self, n, x, y, z, c):
        super()._vertex(n, x, y, z, c)
        e = self.cache[n]
        if e[0] is not None:
            self.cache[n] = (e[0] + 1, e[1], e[2], e[3], e[4])        # xs + 1/16 de pixel


class CarteSansCull(CarteMoteur):
    classe = MoteurSansCull


class CarteNear(CarteMoteur):
    classe = MoteurNear


class CarteTransposee(CarteMoteur):
    classe = MoteurTransposee


class CarteSansZ(CarteMoteur):
    classe = MoteurSansZ


class CarteRejMuet(CarteMoteur):
    classe = MoteurRejMuet


class CarteSansCouleur(CarteMoteur):
    classe = MoteurSansCouleur


class CarteDecale(CarteMoteur):
    classe = MoteurDecale


class CarteFreeMenteuse(GfxCard):
    def free(self):
        return CMD_DEPTH


for name, card, why in (
        ('élimination des faces arrière oubliée (SET_STATE[3] ignoré)', CarteSansCull(etape=7), 'GFX_REJ'),
        ('un sommet pile sur le plan proche (ze = NEAR) est dessiné', CarteNear(etape=7), 'GFX_REJ'),
        ('matrice transposée', CarteTransposee(etape=7), 'pixel'),
        ('test Z oublié (SET_STATE[0] ignoré)', CarteSansZ(etape=7), 'GFX_PIX'),
        ('GFX_REJ ne compte pas les triangles rejetés par le cache', CarteRejMuet(etape=7), 'GFX_REJ'),
        ('un bit de chaque couleur de VERTEX perdu', CarteSansCouleur(etape=7), 'pixel'),
        ('projection décalée de 1/16 de pixel', CarteDecale(etape=7), 'pixel'),
        ('carte de l\'étape 6 : SET_MATRIX, SET_VIEW, VERTEX, TRI sautés', GfxCard(etape=6), 'GFX_PIX'),
        ('GFX_FREE qui ment (toujours 1 024) : des mots sont perdus', CarteFreeMenteuse(etape=7), 'GFX_LOST')):
    s2 = run_prog(card)
    o = s2['out']
    check(f'mutant « {name} » : RESULTAT : ECHEC, avec « {why} » dans les messages ({s2["secs"]:.0f} s)', 'RESULTAT : ECHEC' in o and 'RESULTAT : OK' not in o and why.lower() in o.lower(), o[-700:])

# ---- carte absente ----
for name, card in (('GfxCard(present=False)', GfxCard(etape=7, present=False)), ('pas de carte (gfx = None)', None)):
    s3 = run_prog(card)
    o = s3['out']
    check(f'carte absente ({name}) : « Carte graphique ABSENTE », le programme rend la main sans RESULTAT ni attente',
          'Carte graphique ABSENTE' in o and 'RESULTAT' not in o and o.rstrip().endswith('>') and s3['cpu'].cycles < 25_200_000 * 5, o[-300:])

print(f'({time.time() - T0:.0f} s)')
print('ECHECS :', fails)
sys.exit(1 if fails else 0)
