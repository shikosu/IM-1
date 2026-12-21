#!/usr/bin/env python3
"""Rapport 04 §2 (Irchystem) : exemples/gfx_fil.asm (démo « fil de fer » : un cube et une grille tracés par la commande LINE_V ; le CPU n'envoie que SET_MATRIX,
VERTEX et LINE_V) dans l'émulateur (outils/im1emu.py + outils/gfx_card.py GfxCard(etape=10) + outils/gfx_model.py Moteur(ligne_v=True)).

  (a) le fichier : exemples/gfx_fil.asm est à jour (outils/mk_gfx_fil.py --check), s'assemble, tient sous 0x4000 (tampon de commandes), aucun texte ne contient
      « > » suivi d'une espace ;
  (b) le programme dans l'émulateur (NFR = 8 images, TSHOW = 3 ; --complet : 300 images), en 720p puis en 480p : « RESULTAT : OK », aucune ligne ERREUR, retour à
      l'invite ; les NCHK pixels relus par le programme sont ceux du rendu indépendant ; TOUS les mots écrits dans GFX_CMD = ceux que prédit outils/mk_gfx_fil.py, et
      ces mots ne sont que SET_TARGET, CLEAR, SET_VIEW, SET_MATRIX, VERTEX, LINE_V et SWAP (aucun TRI, LINE, FILL_RECT…) ; GFX_VFRAME + NFR ; la SDRAM finale (les deux
      tampons) et l'ÉCRAN de la carte (scène de contrôle, puis dernière image, texte par-dessus) sont égaux à une image reconstruite INDÉPENDAMMENT (mk_gfx_fil.image_ref :
      projection en fractions exactes + Bresenham classique ; ni gfx_model.Moteur ni LINE) ;
  (c) carte de l'étape 9 (GFX_STAT[11] = 0) : message, rien n'est envoyé dans GFX_CMD (0x17 n'est jamais écrit), retour à l'invite ; carte absente ;
  (d) mutants de la carte (2e ligne oubliée, arrondi au plus proche, GFX_REJ qui ne compte pas, GFX_FREE qui ment…) : tous doivent donner « RESULTAT : ECHEC ».
Lancer : python3 outils/test_gfx_fil_emu.py      (dernière ligne : « ECHECS : 0 » ; environ 1 minute)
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
import mk_gfx_fil as mk
import test_gfx_ligne_v_emu as lvt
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
BUILD = os.path.join(ROOT, 'build', 'emu')
os.makedirs(BUILD, exist_ok=True)

# ---------------------------------------------------------------------------------------------------------------
#  (a) le fichier
# ---------------------------------------------------------------------------------------------------------------
SRCP = os.path.join(ROOT, 'exemples', 'gfx_fil.asm')
text = open(SRCP, encoding='utf-8').read()
check('exemples/gfx_fil.asm est à jour (gabarit outils/gfx_fil.tpl + tables de outils/mk_gfx_fil.py)', text == mk.fabrique())
check('« > » suivi d\'une espace : nulle part dans les textes', not re.search(r'\.string "[^"]*> ', text))
COMPLET = '--complet' in sys.argv
NFR, TSHOW = (300, 120) if COMPLET else (8, 3)
for nom, v in (('NFR', 300), ('TSHOW', 120)):
    check(f'.equ {nom} en tête (valeur complète {v})', re.search(rf'^\.equ {nom},\s+{v}\s', text, re.M) is not None)
small = text
for nom, v in (('NFR', NFR), ('TSHOW', TSHOW)):
    small = re.sub(rf'^\.equ {nom},\s+\d+ ', f'.equ {nom},     {v} ', small, flags=re.M)
SMALL = os.path.join(BUILD, 'gfx_fil_court.asm')
open(SMALL, 'w', encoding='utf-8').write(small)
data_imx, ORG, _ = mkimx.build(SMALL)
WORDS = [int.from_bytes(data_imx[i:i + 2], 'big') for i in range(2, len(data_imx), 2)]
asm = Asm(asmpp.expand(expand_includes(small, os.path.dirname(SMALL))))
asm.assemble()
LAB = asm.labels
check(f'assemble : {len(WORDS)} mots à partir de 0x{ORG:04X}, tout sous 0x4000 (tampon de commandes CB = 0x4000)', ORG == 0x1100 and ORG + len(WORDS) < 0x4000)
full_imx, forg, _ = mkimx.build(SRCP)
check('GFX_FIL.IMX : la version complète s\'assemble (même taille que la version courte) et exemples/GFX_FIL.IMX est celui de mkimx.py',
      forg == 0x1100 and len(full_imx) == len(data_imx) and open(os.path.join(ROOT, 'exemples', 'GFX_FIL.IMX'), 'rb').read() == full_imx)
SKIP = (LAB['nd_lp'], LAB['wv_lp'], LAB['wi_lp'])


def run_prog(gfx, key=True, max_instr=600_000_000):
    """Lance le programme (« g 1100 » au moniteur) ; rend le texte de l'UART et des instantanés (scène de contrôle montrée, fin)."""
    s = Session(os.path.join(ROOT, 'monitor_uart.hex'), None, gfx=gfx)
    cpu = s.cpu
    for i, w in enumerate(WORDS):
        cpu.mem[ORG + i] = w
    cpu.uart_rx.extend(b'g 1100\r')
    start = len(cpu.uart_tx)
    st = dict(scene=None, fin=None, last=len(cpu.uart_tx))

    def hook():
        pc = cpu.pc
        if pc in SKIP and gfx is not None:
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


def exp_render(img, x2, fmt):
    W, H = gm.FORMATS[fmt]
    rgb = rgb_of(np.asarray(img, dtype=np.uint32))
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


def expected_screen(img, x2, fmt, vram):
    """L'écran attendu : l'image de référence (360 × 640) en x2 ou centrée, avec le texte de la VRAM par-dessus."""
    opq = np.array(gm.text(fmt, vram, 0, 0, 0), dtype=np.uint32)
    msk = np.array([[v is not None for v in r] for r in gm.text(fmt, vram, 0, 0, 0, overlay=True)])
    return np.where(msk, opq, exp_render(img, x2, fmt)), msk


FLUX = mk.flux(NFR)
CODES_OK = {1: 'SET_TARGET', 2: 'CLEAR', 7: 'SWAP', 0x11: 'SET_MATRIX', 0x12: 'SET_VIEW', 0x13: 'VERTEX', 0x17: 'LINE_V'}
F = gm.FRAME_CYCLES
IMG_T = mk._IMG_T
IMG_FIN = mk.image_ref(NFR - 1)[0]
IMG_AVANT = mk.image_ref(NFR - 2)[0]


def good_run_checks(tag, gfx, st, fmt):
    out = st['out']
    check(f'{tag} : RESULTAT : OK, aucune ligne ERREUR, retour à l\'invite du moniteur', 'RESULTAT : OK' in out and 'ERREUR' not in out and out.rstrip().endswith('>'), out[-900:])
    check(f'{tag} : {mk.NCHK} pixels de la scène de contrôle relus par la fenêtre 0xE000 : 0 faux (valeurs du rendu indépendant)', 'pixels relus : 0 points de controle faux' in out, out[:1200])
    check(f'{tag} : le programme a vu GFX_STAT[11] = 1 (message « LINE_V connu »)', 'GFX_STAT[11] = 1 (LINE_V connu)' in out)
    mm = re.search(r'demo : (\d+) images dessinees, GFX_VFRAME \+ (\d+) en (\d+) ms : (\d+),(\d) images/s, (\d+) lignes/s tracees \(52 par image\), GFX_REJ = (\d+)', out)
    nf, nv, ms, fi, fd, lps, rej = (int(x) for x in mm.groups()) if mm else (0,) * 7
    check(f'{tag} : démo de {NFR} images : GFX_VFRAME + {NFR} exactement (une image de la carte par image dessinée) : {ms} ms, {fi},{fd} images/s, {lps} lignes/s, GFX_REJ = {rej}',
          nf == NFR and nv == NFR and NFR * 16 <= ms <= NFR * 17 + 150 and (400 if NFR < 50 else 580) <= 10 * fi + fd <= 700 and 2000 <= lps <= 3700 and rej == 0, str(mm and mm.groups()))
    # le flux : TOUS les mots écrits dans GFX_CMD, et rien que des SET_MATRIX, VERTEX, LINE_V (+ SET_TARGET, CLEAR, SET_VIEW, SWAP)
    ok = gfx.cmd_log == FLUX
    d = next((i for i, (a, b) in enumerate(zip(gfx.cmd_log, FLUX)) if a != b), None)
    check(f'{tag} : les {len(FLUX)} mots écrits dans GFX_CMD = ceux que prédit outils/mk_gfx_fil.py (init, scène de contrôle, {NFR} images)', ok, f'{len(gfx.cmd_log)} mots, premier écart au mot {d}')
    codes, i = {}, 0
    log = gfx.cmd_log
    while i < len(log):
        c = log[i] >> 8
        codes[c] = codes.get(c, 0) + 1
        i += gm.LONGUEURS_LV.get(c, 1)
    img_cnt = {CODES_OK[c]: n for c, n in codes.items() if c in CODES_OK}
    check(f'{tag} : seulement {sorted(CODES_OK.values())} : {img_cnt} (aucun TRI, LINE, FILL_RECT, BLIT, VERTEX hors cache…) ; par image : 2 SET_MATRIX, 33 VERTEX, 26 LINE_V',
          set(codes) <= set(CODES_OK) and codes[0x11] == 2 * (NFR + 1) + 1 and codes[0x13] == 33 * (NFR + 1) + 4 and codes[0x17] == 26 * (NFR + 1) + 3, str(codes))
    # SDRAM finale : les deux tampons = le rendu indépendant
    b_fin = mk.B1 if (NFR - 1) % 2 == 0 else mk.B0
    b_av = mk.B0 if b_fin == mk.B1 else mk.B1
    s_fin = np.array(gfx.sdram_read(b_fin, 230400), dtype=np.uint16).reshape(360, 640)
    s_av = np.array(gfx.sdram_read(b_av, 230400), dtype=np.uint16).reshape(360, 640)
    check(f'{tag} : SDRAM : le tampon de l\'image {NFR - 1} (A16 0x{b_fin:06X}) = le rendu indépendant, et celui de l\'image {NFR - 2} aussi ({int((IMG_FIN != BG_NONE).sum())} pixels de fil)',
          np.array_equal(s_fin, IMG_FIN) and np.array_equal(s_av, IMG_AVANT), first_diff(s_fin, IMG_FIN) + ' | ' + first_diff(s_av, IMG_AVANT))
    m_ = gm.Moteur(np.zeros(1 << 22, dtype=np.uint16), ligne_v=True)
    m_.execute(gfx.cmd_log)
    check(f'{tag} : le modèle rejoue les mêmes mots : GFX_CERR du modèle = 0, rejets = {mk.RJT} (seulement la scène de contrôle), aucun mot perdu',
          m_.compteurs['cerr'] == 0 and m_.compteurs['rej'] == mk.RJT and gfx.lost == 0 and not gfx.lost_flag and not m_.pendant, str(m_.compteurs))
    sw = gfx.swap_log
    want = [(mk.B0, 0)] + [(mk.B1 if i % 2 == 0 else mk.B0, 1) for i in range(NFR)]
    check(f'{tag} : SWAP dans l\'ordre : p[0] = 0 (tampon 0 : scène de contrôle), puis {NFR} SWAP p[0] = 1 qui alternent tampon 1 / tampon 0', [(b, a) for (b, a, _, _) in sw] == want, str([(hex(b), a) for (b, a, _, _) in sw]))
    k0 = gm.scan_times(fmt)[0]
    ends = [e for (_, a, _, e) in sw if a]
    gaps = [b - a for a, b in zip(ends, ends[1:])]
    check(f'{tag} : un seul échange par blanking vertical : deux SWAP de la démo sont séparés d\'exactement une trame ({F} cycles)',
          all((e + gfx.vf_phase) % F == k0 % F for e in ends) and gaps == [F] * (NFR - 1), str(gaps))
    # l'écran : image reconstruite indépendamment + texte par-dessus
    scr, vr, _ = st['fin']
    x2 = 1 if fmt == '720' else 0
    want_scr, msk = expected_screen(IMG_FIN, x2, fmt, vr)
    check(f'{tag} : écran de la carte à la fin = l\'image {NFR - 1} reconstruite indépendamment ({"×2" if x2 else "×1, centré"}) + texte par-dessus ({int(msk.sum())} pixels de texte)',
          np.array_equal(np.array(scr, dtype=np.uint32), want_scr) and msk.sum() > 500, first_diff(np.array(scr, dtype=np.uint32), want_scr))
    sc, vr0, vreg0, dstate = st['scene']
    want_sc, msk0 = expected_screen(IMG_T, x2, fmt, vr0)
    check(f'{tag} : écran pendant la scène de contrôle (avant la démo) = la scène reconstruite indépendamment (cube, grille, une ligne blanche), texte par-dessus ; GFX_DISP = {13 if x2 else 9}',
          np.array_equal(np.array(sc, dtype=np.uint32), want_sc) and dstate[0] == (13 if x2 else 9) and dstate[1] == 0, first_diff(np.array(sc, dtype=np.uint32), want_sc))
    check(f'{tag} : à la sortie GFX_DISP = 0 (modes hérités), DISP_BASE = 0, DISP_W = 640', gfx.disp == 0 and gfx.base_h == 0 and gfx.base_l == 0 and gfx.disp_w == 640)
    rows = [''.join(chr(vr[y * 80 + x] & 0xFF) for x in range(80)) for y in range(30)]
    check(f'{tag} : à l\'écran, ligne 29 « RESULTAT : OK »', rows[29].startswith('RESULTAT : OK'), rows[29])
    return rows


BG_NONE = mk.BG
check('le rendu indépendant : 52 lignes par image, aucune rejetée dans la démo ; la scène de contrôle en rejette ' + str(mk.RJT) + ' et en trace une de plus',
      mk._NR == mk.RJT and mk._NT == 52 + 1)

gA = GfxCard(etape=10)
stA = run_prog(gA)
print(stA['out'])
print(f'      ({stA["secs"]:.0f} s de calcul, {stA["cpu"].cycles / 25.2e6:.1f} s simulées)')
rowsA = good_run_checks('720p', gA, stA, '720')
check('720p : le programme annonce 1280x720 / x2', 'carte graphique en 1280x720 : image 640x360 montree en x2' in stA['out'])

g4 = GfxCard(etape=10, p720=False, vf_phase=123_456)
st4 = run_prog(g4)
good_run_checks('480p', g4, st4, '480')
check('480p : le programme annonce 640x480, image montrée au centre en x1', 'carte graphique en 640x480 : image 640x360 montree au centre en x1' in st4['out'])
check('les points de contrôle sont variés : %d couleurs différentes, du fond, des contours' % mk.NCOL, mk.NCOL >= 5 and sum(1 for (_, _, v) in mk.CHK if v == mk.BG) >= 8)


# ---- (c) carte sans LINE_V, carte absente ----
for e in (9, 7, 5):
    g9 = GfxCard(etape=e)
    s9 = run_prog(g9)
    o = s9['out']
    check(f'carte de l\'étape {e} (GFX_STAT[11] = 0) : « ne connait pas LINE_V », AUCUN mot écrit dans GFX_CMD (0x17 n\'est jamais envoyé), pas de RESULTAT, retour à l\'invite',
          'ne connait pas LINE_V' in o and g9.cmd_log == [] and 'RESULTAT' not in o and o.rstrip().endswith('>') and s9['cpu'].cycles < 25_200_000 * 5, o[-300:] + str(len(g9.cmd_log)))
for name, card in (('GfxCard(present=False)', GfxCard(etape=10, present=False)), ('pas de carte (gfx = None)', None)):
    s3 = run_prog(card)
    o = s3['out']
    check(f'carte absente ({name}) : « Carte graphique ABSENTE », le programme rend la main sans RESULTAT ni attente',
          'Carte graphique ABSENTE' in o and 'RESULTAT' not in o and o.rstrip().endswith('>') and s3['cpu'].cycles < 25_200_000 * 5, o[-300:])


# ---- (d) mutants de la carte : tous doivent donner RESULTAT : ECHEC ----
class CarteMoteur(GfxCard):
    classe = gm.Moteur

    def reset(self, cycles=0):
        super().reset(cycles)
        self.model = self.classe(SdramVue(self), tri_2d=True, geo=True, tex=True, transp=True, ligne_v=True, tex_mem=self.model.tex_mem if self.model is not None else None)


MUT = dict(lvt.fabrique_mutants())


class CarteDeuxiemeOubliee(CarteMoteur):
    classe = MUT['2e ligne oubliée']


class CarteArrondie(CarteMoteur):
    classe = MUT['arrondi au plus proche']


class CarteRejMuette(CarteMoteur):
    classe = MUT['GFX_REJ ne compte pas']


class CarteCouleurI0(CarteMoteur):
    classe = MUT['2e ligne de la couleur de i0']


class CarteXY(CarteMoteur):
    classe = MUT['x et y échangés']


class CarteHorsFormat(CarteMoteur):
    classe = MUT['hors format non rejeté']


class CarteFreeMenteuse(GfxCard):
    def free(self):
        return CMD_DEPTH


for name, card, why in (
        ('2e ligne de chaque LINE_V oubliée', CarteDeuxiemeOubliee(etape=10), 'pixel'),
        ('position arrondie au plus proche au lieu de xs >> 4', CarteArrondie(etape=10), 'pixel'),
        ('GFX_REJ ne compte pas les lignes rejetées', CarteRejMuette(etape=10), 'GFX_REJ'),
        ('2e ligne de la couleur de i0', CarteCouleurI0(etape=10), 'pixel'),
        ('x et y échangés', CarteXY(etape=10), 'pixel'),
        ('sommet hors format non rejeté', CarteHorsFormat(etape=10), 'GFX_REJ'),
        ('GFX_FREE qui ment (toujours 1 024) : des mots sont perdus', CarteFreeMenteuse(etape=10), 'GFX_LOST')):
    s2 = run_prog(card)
    o = s2['out']
    check(f'mutant « {name} » : RESULTAT : ECHEC, avec « {why} » dans les messages ({s2["secs"]:.0f} s)', 'RESULTAT : ECHEC' in o and 'RESULTAT : OK' not in o and why.lower() in o.lower(), o[-700:])

print(f'({time.time() - T0:.0f} s)')
print('ECHECS :', fails)
sys.exit(1 if fails else 0)
