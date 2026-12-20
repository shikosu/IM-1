#!/usr/bin/env python3
"""Rapport 16, étape 2 : le texte de la carte graphique dans l'émulateur (outils/gfx_card.py + outils/gfx_model.py).

  0. le modèle seul : mire (720p, 480p, SIM_PETIT), règle du texte 720p, fichiers PPM / hexa, rythme de GFX_VFRAME et
     de GFX_STAT[6] calculé sur les cycles ;
  1. exemples/gfx_texte.asm (raccourci : TFIXE = 3, NDEFIL = 4, PDEFIL = 1), lancé par « g 1100 », carte en 720p puis
     en 480p : RESULTAT : OK, VRAM et registres miroir = ceux de la carte CPU, écran de la carte = modèle appliqué à
     l'état LOCAL de l'émulateur ; en 480p écran de la carte = écran de la carte CPU pixel pour pixel (palette CGA puis
     programmable) ; curseur fixe (affiché quel que soit le bit 5 du compteur d'images) puis clignotant ; en 720p les
     traits horizontaux d'une ligne de police font 2 lignes et les espaces d'une ligne 1 (contrôle indépendant du
     modèle, qui attrape le mutant « ×1,5 au plus proche ») ; carte absente : démo locale, pas de RESULTAT ;
  2. écran du moniteur (carte branchée avant le démarrage : invite, puis une commande) en 720p et en 480p ;
  3. couches : GFX_DISP = 2 (mire), 1 (noir : image F16 à l'étape 4), mire forcée, mode graphique hérité (noir).
Lancer : python3 outils/test_gfx_texte_emu.py      (dernière ligne : « ECHECS : 0 »)
Il faut les crochets de la carte graphique dans outils/im1emu.py (IM1.gfx).
"""
import os, re, subprocess, sys
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..')
sys.path.insert(0, HERE)
import mkimx
import gfx_model as gm
from im1emu import IM1, Session
from gfx_card import GfxCard

fails = 0


def check(name, cond, info=''):
    global fails
    print(('OK    ' if cond else 'ECHEC '), name, '' if cond else info)
    if not cond:
        fails += 1


if not hasattr(IM1(), 'gfx'):
    check('crochets de la carte graphique dans outils/im1emu.py (IM1.gfx)', False, 'absents : rien d\'autre à tester')
    print('ECHECS :', fails)
    sys.exit(1)

BUILD = os.path.join(ROOT, 'build')
os.makedirs(BUILD, exist_ok=True)
FONT = gm.load_font()
F = gm.FRAME_CYCLES
WHITE = 0xFFFFFF

# ---------------------------------------------------------------------------------------------------------------
#  0. le modèle seul
# ---------------------------------------------------------------------------------------------------------------
for fmt, (w, h) in gm.FORMATS.items():
    m = gm.mire(fmt)
    bw = w // 8
    mid = h // 2
    bands = [m[mid][b * bw + bw // 2] for b in range(8)]
    check(f'mire {fmt} : {w}x{h}, bandes blanc jaune cyan vert magenta rouge bleu noir, cadre blanc d\'un pixel',
          (len(m), len(m[0])) == (h, w) and bands == [0xFFFFFF, 0xFFFF00, 0x00FFFF, 0x00FF00, 0xFF00FF, 0xFF0000, 0x0000FF, 0]
          and all(p == WHITE for p in m[0] + m[-1]) and all(r[0] == WHITE and r[-1] == WHITE for r in m)
          and m[1][1] == WHITE and m[1][w - 2] == 0 and m[mid][bw] == 0xFFFF00 and m[mid][bw - 1] == WHITE, str(bands))
cover = [[k for k in range(24) if l in gm.text_line_rows(k)] for l in range(16)]
check('720p : chaque ligne de police couvre exactement 2 lignes de sortie (voisines : 1 en commun), curseur k = 21-23',
      all(len(c) == 2 and c[1] == c[0] + 1 for c in cover) and cover[0] == [0, 1] and cover[15] == [22, 23]
      and [k for k in range(24) if gm.text_line_rows(k)[1] >= 14] == [21, 22, 23], str(cover))
v0 = [((i * 37 + 11) & 0xFF) | (((i * 7) & 0xFF) << 8) for i in range(2400)]
t720 = gm.text('720', v0, 85, 1, 0)
check('SIM_PETIT : texte = celui du 720p coupé à 160 x 90 (géométrie du format de base)',
      gm.text('petit', v0, 85, 1, 0) == [r[:160] for r in t720[:90]])
p = os.path.join(BUILD, 'gfx_texte_essai.ppm')
gm.write_ppm(p, t720)
hx = os.path.join(BUILD, 'gfx_texte_essai.hex')
gm.write_rgbhex(hx, gm.mire('petit'))
check('fichiers : PPM 1280x720 relu identique ; hexa (un pixel par ligne, comme un banc) relu identique',
      gm.diff_images(gm.read_ppm(p), t720) == (0, None) and gm.read_rgbhex(hx, 160, 90) == gm.mire('petit'))
r = subprocess.run([sys.executable, os.path.join(HERE, 'gfx_model.py'), 'compare', hx, p, '160', '90'], capture_output=True, text=True)
check('ligne de commande « compare » : tailles différentes = ECHEC (code 1)', r.returncode == 1 and 'ECHEC' in r.stdout, r.stdout + r.stderr)

g7, g4 = GfxCard(etape=2), GfxCard(p720=False, etape=2)
ok = True
for t, vf, s6 in ((403_199, 0, 0), (403_200, 1, 1), (419_999, 1, 1), (420_000, 1, 0), (823_200, 2, 1)):
    g7.now = t
    ok &= (g7.reg_read(4), (g7.reg_read(1) >> 6) & 1) == (vf, s6)
check('720p : GFX_VFRAME + 1 et GFX_STAT[6] = 1 au début du blanking (ligne 720 = cycle 403 200 de chaque trame de 420 000)', ok)
m = IM1()
ok = True
for t in (0, 383_999, 384_000, 391_999, 392_000, 5 * F + 383_999, 5 * F + 384_000, 70 * F + 392_000):
    m.cycles = g4.now = t
    ok &= g4.reg_read(4) == m.vframe() and g4.frame(t) == gm.cpu_frame(t) and ((g4.reg_read(1) >> 6) & 1) == int(t % F >= 384_000)
check('480p : GFX_VFRAME = VID_FRAME de la carte CPU, compteur d\'images = celui de im1r_video (vf_phase = 0)', ok)
g7.reset(cycles=10 * F)
g7.now = 12 * F
g1 = GfxCard(etape=1)
g1.now = 3 * F + 403_300                           # dans le blanking de la 4e trame
check('reset du bus : GFX_VFRAME repart de 0 ; étape 1 (pas encore de balayage) : GFX_VFRAME = 0, GFX_STAT = 0021',
      g7.reg_read(4) == 2 and (g1.reg_read(4), g1.reg_read(1)) == (0, 0x21))

# ---------------------------------------------------------------------------------------------------------------
#  1. le programme de démonstration
# ---------------------------------------------------------------------------------------------------------------
SRC = os.path.join(ROOT, 'exemples', 'gfx_texte.asm')
text = open(SRC, encoding='utf-8').read()
check('.equ TFIXE, NDEFIL, PDEFIL en tête (pour le raccourcir par sed)', all(re.search(rf'^\.equ {n},\s+{v} ', text, re.M)
      for n, v in (('TFIXE', 120), ('NDEFIL', 150), ('PDEFIL', 4))))
NDEF = 4
small = re.sub(r'^\.equ TFIXE,   120 ', '.equ TFIXE,   3   ', text, flags=re.M)
small = re.sub(r'^\.equ NDEFIL,  150 ', f'.equ NDEFIL,  {NDEF}   ', small, flags=re.M)
small = re.sub(r'^\.equ PDEFIL,  4 ', '.equ PDEFIL,  1 ', small, flags=re.M)
SMALL = os.path.join(BUILD, 'gfx_texte_court.asm')
open(SMALL, 'w', encoding='utf-8').write(small)
data, ORG, _ = mkimx.build(SMALL)
WORDS = [int.from_bytes(data[i:i + 2], 'big') for i in range(2, len(data), 2)]
import asmpp
from im1asm import Asm
asm = Asm(asmpp.expand(small))
asm.assemble()
LAB = asm.labels
MSG = []
a = LAB['m_defil']
while asm.mem[a]:
    MSG.append(asm.mem[a])
    a += 1


def vid_mode(cpu):
    return cpu.gfx_mode | (cpu.gfx_attr << 1) | (cpu.gfx_fb4 << 2) | (cpu.pal_en << 3)


def ref_screen(card, cpu, t):
    """Le modèle appliqué à l'état LOCAL de l'émulateur (VRAM et registres de la carte CPU) et au temps de la carte."""
    vreg = [cpu.cursor, cpu.cursor_ctrl, vid_mode(cpu), cpu.gfx_colors, 0, cpu.fb_show, cpu.pal_addr, 0]
    return gm.screen(card.fmt, card.disp, vreg, cpu.vram, cpu.pal, card.frame(t), FONT)


def cursor_on(img, fmt, pos=142):
    """Soulignement de la case pos : 720p lignes k = 21-23 de 16 pixels, 480p lignes 14-15 de 8 pixels, tout à l'encre."""
    cw, ch, ks = (16, 24, (21, 22, 23)) if fmt == '720' else (8, 16, (14, 15))
    y0, x0 = (pos // 80) * ch, (pos % 80) * cw
    return all(img[y0 + k][x0 + i] == WHITE for k in ks for i in range(cw))


def strokes(img, font, cw=16, ch=24):
    """Contrôle indépendant du modèle sur les 256 caractères (lignes 2-9, blanc sur noir) : dans chaque colonne de pixels,
    les suites de lignes allumées de la police et celles de l'image se correspondent une à une ; une suite d'UNE ligne
    (trait horizontal) fait 2 lignes de sortie, un espace d'une ligne entre deux suites en fait 1. Rend (traits, espaces, écarts)."""
    def runs(bits):
        out, k = [], 0
        while k < len(bits):
            if bits[k]:
                j = k
                while j < len(bits) and bits[j]:
                    j += 1
                out.append((k, j - k))
                k = j
            else:
                k += 1
        return out
    nt = ns = bad = 0
    for i in range(256):
        row, col = 2 + i // 32, 8 + 2 * (i % 32)
        for px in range(8):
            fr = runs([(font[i * 16 + l] >> (7 - px)) & 1 for l in range(16)])
            orr = runs([img[row * ch + k][col * cw + 2 * px] == WHITE and img[row * ch + k][col * cw + 2 * px + 1] == WHITE
                        for k in range(ch)])
            if len(fr) != len(orr):
                bad += 1
                continue
            for n, ((fs, fl), (os_, ol)) in enumerate(zip(fr, orr)):
                if fl == 1:
                    nt += 1
                    bad += ol != 2
                if n and fs - (fr[n - 1][0] + fr[n - 1][1]) == 1:
                    ns += 1
                    bad += os_ - (orr[n - 1][0] + orr[n - 1][1]) != 1
    return nt, ns, bad


def run_demo(card):
    """Moniteur, carte branchée après le démarrage, « g 1100 » ; s'arrête quand le programme attend la touche de fin."""
    s = Session(os.path.join(ROOT, 'monitor_uart.hex'))
    cpu = s.cpu
    for i, w in enumerate(WORDS):
        cpu.mem[ORG + i] = w
    cpu.gfx = card
    snaps = {}

    def hook():
        if cpu.pc == LAB['cur_fixe'] and 'fixe' not in snaps and card is not None and card.present:
            t = cpu.cycles
            snaps['fixe'] = [card.screen(t + k * F) for k in (0, 32)]
        return b'retour au moniteur\r\n' in bytes(cpu.uart_tx[start:])
    start = len(cpu.uart_tx)
    cpu.uart_rx.extend(b'g %04X\r' % ORG)
    try:
        s.run(hook, 3_000_000)
    except TimeoutError as e:
        return s, 'TROP LONG ' + str(e)[:300], snaps
    return s, bytes(cpu.uart_tx[start:]).decode('latin-1').replace('\r\n', '\n'), snaps


for fmt, card in (('720', GfxCard(etape=2)), ('480', GfxCard(p720=False, etape=2))):
    s, out, snaps = run_demo(card)
    cpu = s.cpu
    print(out)
    check(f'({fmt}) RESULTAT : OK, aucune ERREUR', 'RESULTAT : OK' in out and 'ERREUR' not in out, out[-400:])
    check(f'({fmt}) carte {"1280x720" if fmt == "720" else "640x480"}, GFX_STAT[6] vu à 0 puis à 1, GFX_VFRAME + 1 au blanking',
          re.search(r'carte graphique : ' + ('1280x720 \\(GFX_STAT = 00[26]1\\)' if fmt == '720' else '640x480 \\(GFX_STAT = 00[04]1\\)'), out)
          and 'GFX_VFRAME a augmente de 0001 au debut du blanking' in out)
    mm = re.search(r'GFX_VFRAME \+([0-9A-F]{4}), VID_FRAME de la carte CPU \+([0-9A-F]{4})', out)
    dg, dc = (int(mm.group(1), 16), int(mm.group(2), 16)) if mm else (0, 99)
    check(f'({fmt}) GFX_VFRAME a avancé comme VID_FRAME à 1 près (lus par le bus pendant la démo)',
          dg >= 3 and abs(dg - dc) <= 1 and (fmt == '720' or dg == dc), mm.group(0) if mm else out[-200:])
    check(f'({fmt}) VRAM miroir = VRAM locale ; CURSOR_POS, CURSOR_CTRL, VID_MODE, VID_COLORS identiques',
          card.vram == cpu.vram and card.vreg[:4] == [cpu.cursor, cpu.cursor_ctrl, vid_mode(cpu), cpu.gfx_colors]
          and card.cnt == card.sent and card.err == 0, str(card.vreg))
    cells = all(cpu.vram[160 + 8 + (i // 32) * 80 + 2 * (i % 32)] == 0x0F00 | i for i in range(256))
    cols = all(cpu.vram[(12 + b) * 80 + 12 + 4 * f + j] == (b << 12) | (f << 8) | c
               for b in range(16) for f in range(16) for j, c in enumerate((0x41, 0x62, 0x20)))
    k = (NDEF - 1) % len(MSG)
    marq = [w & 0xFF for w in cpu.vram[28 * 80:29 * 80]] == (MSG * 3)[k:k + 80] and all(w >> 8 == 0x1E for w in cpu.vram[28 * 80:29 * 80])
    check(f'({fmt}) contenu : les 256 caractères, les 16 x 16 couleurs (attribut du mot), texte qui défile ({NDEF} pas)',
          cells and cols and marq, f'{cells} {cols} {marq}')
    t = cpu.cycles
    img = card.screen(t)
    n, first = gm.diff_images(img, ref_screen(card, cpu, t))
    check(f'({fmt}) écran de la carte = modèle appliqué à l\'état local de l\'émulateur', n == 0, f'{n} pixels, 1er {first}')
    if fmt == '480':
        n, first = gm.diff_images(img, gm.cpu_screen(cpu, font=FONT))
        check('(480) écran de la carte graphique = écran de la carte CPU, pixel pour pixel', n == 0, f'{n} pixels, 1er {first}')
    fx = snaps.get('fixe')
    check(f'({fmt}) curseur fixe : affiché aux deux phases du bit 5 du compteur d\'images',
          fx is not None and cursor_on(fx[0], fmt) and cursor_on(fx[1], fmt) and fx[0] == fx[1])
    ts = [t + j * F for j in range(64)]
    t_on = next(x for x in ts if card.frame(x) & 32)
    t_off = next(x for x in ts if not card.frame(x) & 32)
    on, off = card.screen(t_on), card.screen(t_off)
    same480 = fmt == '720' or (on == gm.cpu_screen(cpu, gm.cpu_frame(t_on), FONT) and off == gm.cpu_screen(cpu, gm.cpu_frame(t_off), FONT))
    check(f'({fmt}) curseur clignotant : affiché si le bit 5 du compteur d\'images vaut 1, sinon non'
          + (' (et pareil sur la carte CPU)' if fmt == '480' else ''),
          cpu.cursor_ctrl == 3 and cursor_on(on, fmt) and not cursor_on(off, fmt) and same480)
    if fmt == '720':
        nt, ns, bad = strokes(img, FONT)
        check(f'(720) traits horizontaux d\'une ligne de police = 2 lignes ({nt} traits), espaces d\'une ligne = 1 ligne ({ns})',
              bad == 0 and nt > 300 and ns > 50, f'{bad} écarts')
        save = gm.text_line_rows
        gm.text_line_rows = lambda kk: ((2 * kk) // 3, (2 * kk) // 3)      # mutant : ×1,5 au plus proche
        try:
            mut = gm.text('720', cpu.vram, 0, 0, 0, FONT)
        finally:
            gm.text_line_rows = save
        check('(720) le même contrôle attrape le mutant « ×1,5 au plus proche » (traits de 1 ou 2 lignes)', strokes(mut, FONT)[2] > 0)
        gm.write_ppm(os.path.join(BUILD, 'gfx_texte_720.ppm'), img)
    else:
        for i, c in enumerate([0x123, 0x456, 0x789, 0xABC, 0xDEF, 0xF00, 0x0F0, 0x00F, 0xFFF, 0x000, 0x888, 0x111, 0x5A5, 0xA5A, 0x369, 0xC63]):
            if i == 0:
                cpu.write(0xF016, 0)
            cpu.write(0xF017, c)
        cpu.write(0xF012, 8)
        img2 = card.screen(cpu.cycles)
        n, first = gm.diff_images(img2, gm.cpu_screen(cpu, font=FONT))
        check('(480) palette programmable (PAL_ADDR, 16 x PAL_DATA, VID_MODE[3] = 1) : même écran que la carte CPU',
              n == 0 and img2 != img and card.pal == cpu.pal and card.vreg[2] == 8, f'{n} pixels, 1er {first}')
        cpu.write(0xF012, 0)
        gm.write_ppm(os.path.join(BUILD, 'gfx_texte_480.ppm'), img)
    cpu.uart_rx.extend(b' ')
    s.run(s.at_prompt, 3_000_000)
    check(f'({fmt}) une touche : écran effacé, retour au moniteur, CURSOR_CTRL rendu (3), même écran sur la carte',
          s.vram_text()[3:29] == [''] * 26 and cpu.cursor_ctrl == 3 and card.vram == cpu.vram
          and gm.diff_images(card.screen(cpu.cycles), ref_screen(card, cpu, cpu.cycles))[0] == 0)

for name, card in (('GfxCard(present=False)', GfxCard(present=False)), ('pas de carte (gfx = None)', None)):
    s, out, _ = run_demo(card)
    check(f'(absente) {name} : « ABSENTE », démo locale (256 caractères à l\'écran), pas de RESULTAT, retour au moniteur',
          'carte graphique ABSENTE' in out and 'RESULTAT' not in out and 'pas de carte graphique' in out
          and s.cpu.vram[160 + 8 + 2 * 80 + 2] == 0x0F41 and (card is None or card.sent == 0), out[-300:])
    s.cpu.uart_rx.extend(b' ')
    s.run(s.at_prompt, 3_000_000)

# ---------------------------------------------------------------------------------------------------------------
#  2. écran du moniteur (carte branchée avant le démarrage)
# ---------------------------------------------------------------------------------------------------------------


for fmt, card in (('720', GfxCard(etape=2)), ('480', GfxCard(p720=False, etape=2))):
    s = Session(os.path.join(ROOT, 'monitor_uart.hex'), gfx=card)
    cpu = s.cpu
    t = cpu.cycles
    img = card.screen(t)
    ok1 = gm.diff_images(img, ref_screen(card, cpu, t))[0] == 0 and sum(p != 0 for r in img for p in r) > 100
    s.line('d 0100')
    t = cpu.cycles
    img = card.screen(t)
    n, first = gm.diff_images(img, ref_screen(card, cpu, t))
    ok480 = fmt == '720' or gm.diff_images(img, gm.cpu_screen(cpu, font=FONT))[0] == 0
    check(f'({fmt}) moniteur : invite puis « d 0100 » : écran de la carte = modèle de l\'état local'
          + (' = écran de la carte CPU' if fmt == '480' else ''),
          ok1 and n == 0 and ok480 and card.vram == cpu.vram and cpu.cursor_ctrl == 3, f'{n} pixels, 1er {first}')

    # ---------------------------------------------------------------------------------------------------------------
    #  3. couches (§8.2, §8.3) et registres d'affichage
    # ---------------------------------------------------------------------------------------------------------------
    cpu.write(0xF0A9, 2)
    mire = card.screen(t) == gm.mire(fmt)
    cpu.write(0xF0A9, 1)
    noir = all(p == 0 for r in card.screen(t) for p in r)
    cpu.write(0xF0A9, 0)
    card.mire_force = True
    force = card.screen(t) == gm.mire(fmt)
    card.mire_force = False
    cpu.write(0xF012, 1)
    gfx_noir = all(p == 0 for r in card.screen(t) for p in r)
    cpu.write(0xF012, 0)
    check(f'({fmt}) GFX_DISP = 2 : mire ; 1 : noir (image F16, étape 4) ; mire forcée (bus en reset) ; '
          'VID_MODE[0] = 1 : noir (étape 8) ; retour au texte', mire and noir and force and gfx_noir
          and card.screen(t) == img, f'{mire} {noir} {force} {gfx_noir}')

print('ECHECS :', fails)
sys.exit(1 if fails else 0)
