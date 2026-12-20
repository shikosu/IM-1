#!/usr/bin/env python3
"""Rapport 16, étape 4 : les images F16 de la carte graphique dans l'émulateur (outils/gfx_card.py GfxCard(etape=4),
outils/gfx_model.py, outils/mkgfximg.py, exemples/gfx_img.asm).

  0. le modèle seul : conversion RGB565 -> 8 bits, ×1 et ×2 centrés (720p, 480p, noir autour), texte par-dessus (fond transparent),
     registres d'affichage pris au DÉBUT DU BLANKING VERTICAL (double tampon : aucun mélange), GFX_STAT[3], remise à zéro ;
  1. outils/mkgfximg.py : conversion d'une petite image (tailles, cadrages, tramages, en-tête .F16, aperçu, hexa, erreurs) ;
  2. exemples/gfx_img.asm (durées raccourcies : TSTAT = 3, TALT = 6, TTXT = 3 images), lancé par « g 1100 » :
       - 720p : RESULTAT : OK ; SDRAM = les deux images attendues (recalculées ici d'après l'en-tête du programme, mot pour mot) ;
         écran de chaque étape = rendu attendu (×2, ×1, texte par-dessus) ; échange A CHAQUE IMAGE pendant l'alternance : une seule
         écriture de DISP_BASE_H par image, chaque image affichée est l'une des deux images ENTIÈRES (jamais un mélange) ;
         retour au moniteur avec GFX_DISP = 0 (texte) ;
       - 480p (balayage décalé) : les étapes ×2 sont sautées, ×1 centré dans 640 × 480 ;
       - carte absente, carte muette, SDRAM qui fait des fautes (mots faux comptés, dernier écart), GFX_STAT[3] bloqué à 1,
         GFX_STAT[3] jamais levé (échanges non comptés = ECHEC) ;
       - « run gfx_img.imx NOM.F16 » avec un .F16 de mkgfximg.py : chargement dans la SDRAM (mot pour mot), image montrée
         (×2 si elle est assez petite, ×1 sinon), erreurs (fichier absent, pas un .F16, trop court, relecture fausse).
Lancer : python3 outils/test_gfx_img_emu.py      (dernière ligne : « ECHECS : 0 » ; ≈ 3 minutes)
Il faut Pillow et numpy (PATH du venv) et mkfs.fat (cartes SD de test).
"""
import os, re, subprocess, sys, tempfile, time
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..')
sys.path.insert(0, HERE)
import numpy as np
from PIL import Image
import asmpp
import fat_img
import mkgfximg
import mkimx
import gfx_model as gm
from fs_test_util import make_image
from im1asm import Asm, expand_includes
from im1emu import IM1, SDCard, Session
from gfx_card import GfxCard

fails = 0
T0 = time.time()


def check(name, cond, info=''):
    global fails
    print(('OK    ' if cond else 'ECHEC '), name, '' if cond else info)
    if not cond:
        fails += 1


if not hasattr(IM1(), 'gfx'):
    check('crochets de la carte graphique dans outils/im1emu.py (IM1.gfx)', False, 'absents : rien d\'autre à tester')
    print('ECHECS :', fails)
    sys.exit(1)

os.chdir(ROOT)
BUILD = os.path.join(ROOT, 'build')
os.makedirs(BUILD, exist_ok=True)
F = gm.FRAME_CYCLES
VB0 = gm.scan_times('720')[0]          # début du blanking vertical dans la trame, en cycles du CPU


# ---------------------------------------------------------------------------------------------------------------
#  rendu attendu : écrit ici, indépendamment de gfx_model.f16_layer
# ---------------------------------------------------------------------------------------------------------------
def rgb_of(w):
    r, g, b = (w >> 11) & 31, (w >> 5) & 63, w & 31
    return ((((r << 3) | (r >> 2)) << 16) | (((g << 2) | (g >> 4)) << 8) | ((b << 3) | (b >> 2))).astype(np.uint32)


def exp_render(words, x2, fmt):
    """Écran attendu (H, W) uint32 d'une image F16 (h, w) de mots, ×1 ou ×2, centrée, noir autour (doit tenir dans l'écran)."""
    W, H = gm.FORMATS[fmt]
    rgb = rgb_of(np.asarray(words, dtype=np.uint32))
    if x2:
        rgb = np.repeat(np.repeat(rgb, 2, axis=0), 2, axis=1)
    h, w = rgb.shape
    out = np.zeros((H, W), dtype=np.uint32)
    y0, x0 = (H - h) // 2, (W - w) // 2
    out[y0:y0 + h, x0:x0 + w] = rgb
    return out


def arr(img):
    return np.array(img, dtype=np.uint32)


def same(a, b):
    return a.shape == b.shape and bool((a == b).all())


def first_diff(a, b):
    if a.shape != b.shape:
        return f'formes {a.shape} / {b.shape}'
    d = np.argwhere(a != b)
    return f'{len(d)} pixels, premier (y, x) = {tuple(d[0])} : {a[tuple(d[0])]:06x} / {b[tuple(d[0])]:06x}' if len(d) else ''


# ---------------------------------------------------------------------------------------------------------------
#  les deux images de gfx_img.asm, recalculées d'après son en-tête
# ---------------------------------------------------------------------------------------------------------------
def gray(L):
    return (L << 11) | (((L << 1) | (L >> 4)) << 5) | L


def expected_images():
    """Tampon 0 (A16 0x000000) et tampon 1 (0x040000) de 640 × 360 mots : cadre blanc d'un pixel ; tampon 0 : degrés de rouge (lignes
    1-44, 32 niveaux de 20 pixels), de vert (45-88, 64 niveaux de 10), de bleu (89-132, 32 niveaux), de gris (133-176), puis damier
    de cases de 8 × 8 (ligne 177 = haut d'une case blanche en x = 0..7) ; tampon 1 : 8 barres de 80 pixels (lignes 1-270), puis gris
    en diagonale (niveau ((x + y) / 8) mod 32)."""
    x = np.arange(640)
    a = np.zeros((360, 640), dtype=np.uint32)
    b = np.zeros((360, 640), dtype=np.uint32)
    for y in range(1, 359):
        if y <= 44:
            ra = (x // 20) << 11
        elif y <= 88:
            ra = (x // 10) << 5
        elif y <= 132:
            ra = x // 20
        elif y <= 176:
            ra = np.array([gray(int(v)) for v in x // 20])
        else:
            bit = ((x >> 3) & 1) ^ (((y - 177) >> 3) & 1)         # 0 = blanc, 1 = noir
            ra = np.where(bit == 0, 0xFFFF, 0)
        a[y] = ra
        if y <= 270:
            b[y] = np.array([0xFFFF, 0xFFE0, 0x07FF, 0x07E0, 0xF81F, 0xF800, 0x001F, 0x0000])[x // 80]
        else:
            b[y] = np.array([gray(((int(v) + y) // 8) % 32) for v in x])
    for im in (a, b):
        im[0, :] = 0xFFFF
        im[359, :] = 0xFFFF
        im[:, 0] = 0xFFFF
        im[:, 639] = 0xFFFF
    return a.astype(np.uint16), b.astype(np.uint16)


IMG_A, IMG_B = expected_images()


# ---------------------------------------------------------------------------------------------------------------
#  0. le modèle seul
# ---------------------------------------------------------------------------------------------------------------
print('== 0. le modèle et la carte (étape 4)')
check('RGB565 -> 8 bits : R8 = {R5, R5[4:2]}, V8 = {V6, V6[5:4]}, B8 = {B5, B5[4:2]} (extrêmes et valeurs de milieu)',
      gm.f16_rgb(0xFFFF) == 0xFFFFFF and gm.f16_rgb(0) == 0 and gm.f16_rgb(0xF800) == 0xFF0000 and gm.f16_rgb(0x07E0) == 0x00FF00
      and gm.f16_rgb(0x001F) == 0x0000FF and gm.f16_rgb(0x8410) == 0x848284 and gm.f16_rgb(0x0841) == 0x080808
      and gm.f16_rgb(0x1082) == 0x101010, f'{gm.f16_rgb(0x8410):06x} {gm.f16_rgb(0x0841):06x} {gm.f16_rgb(0x1082):06x}')
allw = np.arange(65536, dtype=np.uint32)
check('RGB565 -> 8 bits : les 65 536 valeurs = formule indépendante (numpy)', all(gm.f16_rgb(int(w)) == int(rgb_of(np.uint32(w))) for w in range(0, 65536, 17)))
check('RGB 24 bits -> RGB565 -> 8 bits : idempotent (arrondi au plus proche)', all(gm.rgb_f16(gm.f16_rgb(w)) == w for w in range(0, 65536, 13)))

# une surface de test à valeurs toutes différentes en SDRAM (liste Python indexée par A16)
rng = np.random.RandomState(4)
SURF = (rng.randint(0, 65536, 0x100000)).astype(np.uint16)
memf = lambda a, n: SURF[a:a + n].tolist()


def surf_img(base, w, h):
    return SURF[base:base + w * h].reshape(h, w)


for fmt, (w, h, x2) in (('720', (640, 360, 1)), ('720', (640, 360, 0)), ('720', (200, 100, 1)), ('720', (1280, 720, 0)), ('480', (640, 480, 0)),
                        ('480', (320, 240, 1)), ('480', (640, 360, 0)), ('petit', (40, 20, 1))):
    got = arr(gm.f16_layer(fmt, memf, 0x100, w, h, x2))
    ok = same(got, exp_render(surf_img(0x100, w, h), x2, fmt))
    check(f'couche F16 {fmt} : {w} x {h} en x{1 + x2}, centrée, noir autour', ok, first_diff(got, exp_render(surf_img(0x100, w, h), x2, fmt)) if not ok else '')
g = arr(gm.f16_layer('720', memf, 0, 640, 360, 0))
check('720p x1 : image de 640 x 360 à partir du pixel (320, 180) : le noir est autour (haut, bas, gauche, droite)',
      (g[:180] == 0).all() and (g[540:] == 0).all() and (g[:, :320] == 0).all() and (g[:, 960:] == 0).all() and g[180, 320] == gm.f16_rgb(int(SURF[0])))
g = arr(gm.f16_layer('720', memf, 0, 640, 360, 1))
check('720p x2 : 640 x 360 = plein écran, chaque pixel de l\'image fait 2 x 2 pixels',
      g[0, 0] == g[0, 1] == g[1, 0] == g[1, 1] == gm.f16_rgb(int(SURF[0])) and g[719, 1279] == gm.f16_rgb(int(SURF[640 * 360 - 1])))
check('pas de mémoire fournie : mot de la SDRAM = séquence indexable aussi (liste) et retour à 0 après 0x3FFFFF',
      gm.f16_words(SURF.tolist(), 4, 3) == SURF[4:7].tolist() and gm.f16_words(lambda a, n: [a] * n, 0x3FFFFF + 5, 2) == [4, 4])

# le texte par-dessus : fond transparent
vr = [0] * 2400
for i, ch in enumerate(b'Hello, F16 !'):
    vr[80 * 3 + 5 + i] = 0x0F00 | ch                       # blanc sur noir
for i in range(10):
    vr[80 * 5 + i] = 0x0E00 | (0x41 + i)                   # jaune sur noir
under = gm.mire('720')
opaque = arr(gm.text('720', vr, 0, 0, 0))
over = arr(gm.overlay(under, gm.text('720', vr, 0, 0, 0, overlay=True)))
um = arr(under)
lit = opaque != 0
check('texte par-dessus : les pixels allumés prennent la couleur d\'encre, tous les autres gardent la couche du dessous',
      same(over, np.where(lit, opaque, um)) and lit.sum() > 200 and (over != um).sum() > 100, first_diff(over, np.where(lit, opaque, um)))
check('texte par-dessus : le fond noir du texte est transparent (la mire se voit dans les cases de texte)',
      over[3 * 24 + 5, 5 * 16 + 1] == um[3 * 24 + 5, 5 * 16 + 1] and opaque[3 * 24 + 5, 5 * 16 + 1] == 0 and um[3 * 24 + 5, 5 * 16 + 1] != 0)
scr = arr(gm.screen('720', 1 | 4 | 8, [0, 0, 0, 0x0F, 0, 0, 0, 0], vr, list(gm.CGA12), 0, img=(memf, 0, 640, 360)))
base = exp_render(surf_img(0, 640, 360), 1, '720')
check('écran GFX_DISP = 1 + 4 + 8 : image x2 + texte', same(scr, np.where(lit, opaque, base)) and not same(scr, base), first_diff(scr, np.where(lit, opaque, base)))
check('GFX_DISP[3] sans effet sur la mire (GFX_DISP = 2 + 8), sur la couche 3 (noir) et avec la mire forcée : comme le RTL',
      same(arr(gm.screen('720', 10, [0, 0, 0, 0x0F, 0, 0, 0, 0], vr, list(gm.CGA12), 0)), um)
      and not arr(gm.screen('720', 11, [0, 0, 0, 0x0F, 0, 0, 0, 0], vr, list(gm.CGA12), 0)).any()
      and same(arr(gm.screen('720', 9, [0, 0, 0, 0x0F, 0, 0, 0, 0], vr, list(gm.CGA12), 0, mire_force=True)), um))
# image plus grande que l'écran : coupée à droite et en bas ; largeur impaire : bit 0 ignoré ; w < 2 : noir
g = arr(gm.f16_layer('720', memf, 0, 1280, 720, 1))
check('720p : image 1280 x 720 en x2 = plus grande que l\'écran : on voit son coin haut gauche (640 x 360 pixels, doublés), pas de centrage négatif',
      same(g, np.repeat(np.repeat(rgb_of(surf_img(0, 1280, 720)[:360, :640].astype(np.uint32)), 2, 0), 2, 1)))
g = arr(gm.f16_layer('480', memf, 0, 700, 400, 0))
want = np.zeros((480, 640), dtype=np.uint32)
want[40:440] = rgb_of(surf_img(0, 700, 400)[:, :640].astype(np.uint32))
check('480p : image 700 x 400 en x1 : coupée à droite (640 colonnes, pas de la ligne = 700 mots), centrée en hauteur (40 lignes noires en haut et en bas)', same(g, want), first_diff(g, want))
g = arr(gm.f16_layer('480', memf, 0, 321, 100, 0))
check('largeur impaire (DISP_W = 321) : le bit 0 est ignoré (largeur 320 et pas de 320 mots)', same(g, arr(gm.f16_layer('480', memf, 0, 320, 100, 0))))
check('DISP_W < 2 ou DISP_H = 0 : rien d\'affiché (noir)', not arr(gm.f16_layer('720', memf, 0, 1, 100, 0)).any() and not arr(gm.f16_layer('720', memf, 0, 640, 0, 1)).any())
check('GFX_DISP[1:0] = 0 : le texte hérité seul (bit 3 sans effet) ; VID_MODE[0] = 1 : plus de texte par-dessus',
      same(arr(gm.screen('720', 8, [0, 0, 0, 0x0F, 0, 0, 0, 0], vr, list(gm.CGA12), 0)), opaque)
      and same(arr(gm.screen('720', 1 | 8, [0, 0, 1, 0x0F, 0, 0, 0, 0], vr, list(gm.CGA12), 0, img=(memf, 0, 640, 360))),
               exp_render(surf_img(0, 640, 360), 0, '720')))
check('étapes 2-3 (pas de SDRAM fournie) : la couche F16 reste noire, comme le RTL de l\'étape 2',
      not arr(gm.screen('720', 1, [0, 0, 0, 0x0F, 0, 0, 0, 0], vr, list(gm.CGA12), 0)).any())

# la carte : registres, double tampon, GFX_STAT[3]
c = GfxCard(etape=4)
for i in range(640 * 360):
    c.sdram_set(i, int(IMG_A.flat[i]))
    c.sdram_set(0x40000 + i, int(IMG_B.flat[i]))
exA, exB = exp_render(IMG_A, 0, '720'), exp_render(IMG_B, 0, '720')
c.now = 1000
c.reg_write(9, 1)                                      # GFX_DISP = 1 : x1
c.reg_write(10, 0)
c.reg_write(11, 0)
c.reg_write(12, 640)
c.reg_write(13, 360)
c.now = 1010
check('GFX_STAT[3] = 1 dès l\'écriture de DISP_BASE_H (échange en attente)', c.reg_read(1) & 8 == 8)
check('avant le 1er blanking : l\'écran montre encore les registres du reset (GFX_DISP = 0 : texte)', not same(arr(c.screen(1020)), exA))
t_vb = VB0                                             # 1er blanking : cycle 403 200
c.now = t_vb - 1
st_before = c.reg_read(1) & 8
c.now = t_vb
st_after = c.reg_read(1) & 8
check('GFX_STAT[3] = 1 jusqu\'au cycle 403 199 compris, 0 à partir du début du blanking (cycle 403 200)', st_before == 8 and st_after == 0, f'{st_before} {st_after}')
check('écran juste avant le blanking = texte (reset), juste après = image du tampon 0', not same(arr(c.screen(t_vb - 1)), exA) and same(arr(c.screen(t_vb)), exA))
c.now = t_vb + 500
c.reg_write(10, 4)                                     # le CPU échange pendant le blanking
check('échange écrit pendant le blanking : l\'image ne change PAS avant le blanking suivant (aucun mélange)',
      same(arr(c.screen(t_vb + 501)), exA) and same(arr(c.screen(t_vb + 100_000)), exA) and same(arr(c.screen(t_vb + F - 1)), exA)
      and c.reg_read(1) & 8 == 8)
check('... et vaut entièrement le tampon 1 dès le blanking suivant ; GFX_STAT[3] = 0', same(arr(c.screen(t_vb + F)), exB))
c.now = t_vb + F
check('GFX_STAT[3] = 0 au blanking suivant', c.reg_read(1) & 8 == 0)
c.now = t_vb + F + 50
c.reg_write(10, 0)
c.reg_write(10, 4)                                     # deux écritures dans la même image : seule la dernière compte
c.reg_write(10, 0)
check('trois écritures entre deux blankings : seule la dernière compte à l\'image suivante (tampon 0 de nouveau)',
      same(arr(c.screen(t_vb + 2 * F)), exA) and same(arr(c.screen(t_vb + F + 1000)), exB))
c.now = t_vb + 2 * F + 50
c.reg_write(9, 1 | 4)                                  # x2 : DISP_W et DISP_H gardés, GFX_DISP aussi recopié au blanking
check('GFX_DISP aussi : x1 puis x2 seulement à l\'image suivante', same(arr(c.screen(t_vb + 2 * F + 60)), exA)
      and same(arr(c.screen(t_vb + 3 * F)), exp_render(IMG_A, 1, '720')))
c.now = t_vb + 3 * F + 10
c.reg_write(12, 320)
c.reg_write(13, 180)
check('DISP_W et DISP_H : la surface change au blanking (320 x 180 en x2 : le début de l\'image 0, pas la même géométrie)',
      same(arr(c.screen(t_vb + 3 * F + 20)), exp_render(IMG_A, 1, '720'))
      and same(arr(c.screen(t_vb + 4 * F)), exp_render(c.sdram_read(0, 320 * 180) and np.array(c.sdram_read(0, 320 * 180)).reshape(180, 320), 1, '720')))
c.now = t_vb + 4 * F + 10
c.reg_write(10, 0x3F)
c.reg_write(11, 0xFFFF)
check('DISP_BASE_H sur 6 bits, DISP_BASE_L bit 0 forcé à 0 : relus 0x003F et 0xFFFE', c.reg_read(10) == 0x3F and c.reg_read(11) == 0xFFFE)
c.reset(cycles=5 * F)
check('reset du bus : GFX_DISP = 0, DISP_BASE = 0, DISP_W = 640, DISP_H = 360 tout de suite (l\'écran redevient du texte)',
      (c.disp, c.base_h, c.base_l, c.disp_w, c.disp_h) == (0, 0, 0, 640, 360) and not same(arr(c.screen(5 * F + 10)), exA))
c3 = GfxCard(etape=3)
c3.now = 10
c3.reg_write(10, 4)
check('étape 3 : DISP_BASE_H s\'écrit et se lit sans effet, GFX_STAT[3] reste à 0', c3.reg_read(10) == 4 and c3.reg_read(1) & 8 == 0)
c480 = GfxCard(etape=4, p720=False, vf_phase=100_000)
check('480p : DISP_H au reset = 480 ; le balayage décalé de 100 000 cycles : blanking à 384 000 - 100 000',
      c480.disp_h == 480 and c480.next_vblank(0) == 384_000 - 100_000)
check('next_vblank : premier cycle >= t où commence un blanking',
      GfxCard(etape=4).next_vblank(0) == VB0 and GfxCard(etape=4).next_vblank(VB0) == VB0 and GfxCard(etape=4).next_vblank(VB0 + 1) == VB0 + F)
png = os.path.join(BUILD, 'gfx_img_essai.png')
c.save_png(png, 3 * F)
im = Image.open(png)
check('save_png : PNG 1280 x 720 RVB', im.size == (1280, 720) and im.mode == 'RGB')

# ---------------------------------------------------------------------------------------------------------------
#  1. mkgfximg.py
# ---------------------------------------------------------------------------------------------------------------
print('== 1. mkgfximg.py')
tmp = tempfile.mkdtemp(prefix='gfximg_', dir=BUILD)
yy, xx = np.mgrid[0:120, 0:200]
src = np.stack([xx * 255 // 199, yy * 255 // 119, (xx + yy) * 255 // 318], axis=-1).astype(np.uint8)
srcp = os.path.join(tmp, 'src.png')
Image.fromarray(src).save(srcp)
rgba = np.zeros((20, 20, 4), dtype=np.uint8)
rgba[:10, :, 0] = 255
rgba[:10, :, 3] = 255                                       # moitié haute rouge opaque, moitié basse transparente
Image.fromarray(rgba, 'RGBA').save(os.path.join(tmp, 'alpha.png'))
w16 = mkgfximg.convert(srcp, 64, 36)
check('convert : tableau 36 x 64 de mots 16 bits', w16.shape == (36, 64) and w16.dtype == np.uint16)
data = mkgfximg.pack(w16)
check('pack : 512 octets d\'en-tête + 2 x 64 x 36 octets ; mots 0-5 = IM G1 1 64 36 1, le reste de l\'en-tête à 0',
      len(data) == 512 + 2 * 64 * 36 and data[:12] == bytes.fromhex('494D 4731 0001 0040 0024 0001'.replace(' ', '')) and not any(data[12:512]))
check('pack puis unpack : mêmes mots (octet haut d\'abord)', same(mkgfximg.unpack(data), w16) and data[512:514] == bytes([int(w16[0, 0]) >> 8, int(w16[0, 0]) & 255]))
bads = []
for name, d in (('court', data[:100]), ('signature', b'\x00' * 600), ('tronqué', data[:600])):
    try:
        mkgfximg.unpack(d)
        bads.append(name)
    except ValueError:
        pass
check('unpack : ValueError pour un fichier court, une mauvaise signature et un fichier tronqué', not bads, str(bads))
rgb8 = mkgfximg.expand565(w16)
check('expand565 (aperçu) = gfx_model.f16_rgb pixel par pixel', all(
    (int(rgb8[y, x, 0]) << 16 | int(rgb8[y, x, 1]) << 8 | int(rgb8[y, x, 2])) == gm.f16_rgb(int(w16[y, x])) for y in range(0, 36, 5) for x in range(0, 64, 3)))
check('quantification : noir = 0x0000, blanc = 0xFFFF, rouge 100 % = 0xF800, vert 0x07E0, bleu 0x001F',
      [int(mkgfximg.quant565(np.array([[v]], dtype=np.uint8).reshape(1, 1, 3))[0, 0]) for v in ((0, 0, 0), (255, 255, 255), (255, 0, 0), (0, 255, 0), (0, 0, 255))]
      == [0, 0xFFFF, 0xF800, 0x07E0, 0x001F])
sh = []
for tr in ('aucun', 'bayer', 'floyd'):
    ww = mkgfximg.convert(srcp, 64, 36, 'cadrer', tr)
    sh.append(ww)
    e = np.abs(mkgfximg.expand565(ww).astype(int) - np.asarray(Image.open(srcp).convert('RGB').resize((64, 36), Image.LANCZOS)).astype(int)).mean()
    check(f'tramage {tr} : écart moyen avec l\'image réduite {e:.1f} / 255 (< 8)', e < 8)
check('les trois tramages donnent des mots différents (sur un dégradé), mais des images voisines', not same(sh[0], sh[1]) and not same(sh[0], sh[2]))
ramp = np.tile(np.linspace(0, 255, 256).astype(np.uint8), (8, 1))[:, :, None].repeat(3, 2)
e_a = np.abs(mkgfximg.expand565(mkgfximg.quant565(ramp)).astype(float).mean(axis=0) - np.arange(256)[:, None]).mean()
e_f = np.abs(mkgfximg.expand565(mkgfximg.quant_floyd(ramp)).astype(float).mean(axis=0) - np.arange(256)[:, None]).mean()
check(f'Floyd-Steinberg suit mieux un dégradé que l\'arrondi seul (écart moyen par colonne {e_f:.2f} contre {e_a:.2f})', e_f < e_a)
wl = mkgfximg.convert(srcp, 100, 100, 'entier')
check('cadrage « entier » : image 200 x 120 dans 100 x 100 : bandes noires en haut et en bas, l\'image au centre',
      (wl[:15] == 0).all() and (wl[85:] == 0).all() and wl[50].any())
wc = mkgfximg.convert(srcp, 100, 100, 'cadrer')
check('cadrage « cadrer » : plein cadre sans bande noire (le coin haut gauche est le milieu de l\'image, pas son coin)', wc.all(axis=None) or wc[0, 0] != 0)
wa = mkgfximg.convert(os.path.join(tmp, 'alpha.png'), 20, 20, 'etirer')
check('image transparente : posée sur du noir (haut rouge, bas noir)', int(wa[2, 10]) == 0xF800 and int(wa[17, 10]) == 0)
out16, outpng, outhex = (os.path.join(tmp, n) for n in ('x.F16', 'x.png', 'x.hex'))
r = subprocess.run([sys.executable, os.path.join(HERE, 'mkgfximg.py'), srcp, out16, '--taille', '64x36', '--tramage', 'bayer', '--apercu', outpng, '--hex', outhex],
                   capture_output=True, text=True)
wb = mkgfximg.convert(srcp, 64, 36, 'cadrer', 'bayer')
check('ligne de commande : .F16, aperçu PNG et hexa écrits ; le .F16 relu = la conversion',
      r.returncode == 0 and same(mkgfximg.unpack(open(out16, 'rb').read()), wb) and Image.open(outpng).size == (64, 36)
      and [int(t, 16) for t in open(outhex).read().split()] == wb.reshape(-1).tolist(), r.stdout + r.stderr)
r = subprocess.run([sys.executable, os.path.join(HERE, 'mkgfximg.py'), srcp, out16, '--taille', '63x36'], capture_output=True, text=True)
check('largeur impaire refusée (la largeur est le pas d\'une ligne et doit être paire)', r.returncode != 0 and 'paire' in (r.stdout + r.stderr))


# ---------------------------------------------------------------------------------------------------------------
#  2. gfx_img.asm
# ---------------------------------------------------------------------------------------------------------------
SRC = os.path.join(ROOT, 'exemples', 'gfx_img.asm')
text = open(SRC, encoding='utf-8').read()
check('.equ TSTAT, TALT, TTXT en tête (pour les raccourcir) : 60, 120, 90 images', all(re.search(rf'^\.equ {n},\s+{v} ', text, re.M)
      for n, v in (('TSTAT', 60), ('TALT', 120), ('TTXT', 90))))
TS, TA, TT = 3, 6, 3
small = re.sub(r'^\.equ TSTAT,\s+60 ', f'.equ TSTAT,   {TS} ', text, flags=re.M)
small = re.sub(r'^\.equ TALT,\s+120 ', f'.equ TALT,   {TA} ', small, flags=re.M)
small = re.sub(r'^\.equ TTXT,\s+90 ', f'.equ TTXT,   {TT} ', small, flags=re.M)
SMALL = os.path.join(BUILD, 'gfx_img_court.asm')
open(SMALL, 'w', encoding='utf-8').write(small)
data_imx, ORG, _ = mkimx.build(SMALL)
WORDS = [int.from_bytes(data_imx[i:i + 2], 'big') for i in range(2, len(data_imx), 2)]
asm = Asm(asmpp.expand(expand_includes(small, os.path.dirname(SMALL))))
asm.assemble()
LAB = asm.labels
VB = LAB['VB']
check(f'assemble : {len(WORDS)} mots à partir de 0x{ORG:04X}, tout sous 0x4000 (tables de lignes à 0x4000)', ORG + len(WORDS) < 0x4000 and ORG == 0x1100)
PHASES = [(5, 0, TS), (5, 4, TS), (5, 0, TA), (1, 0, TS), (1, 4, TS), (1, 0, TA), (9, 0, TT), (9, 4, TT)]   # GFX_DISP, DISP_BASE_H, images
FF = (LAB['wv_lp'], LAB['sb_lp'])


def card_with(files, name, spc=8, size_mb=40):
    img = os.path.join(BUILD, name)
    make_image(img, size_mb=size_mb, spc=spc)
    f = fat_img.load(img)
    for n, d in files.items():
        f.put(n, d)
    fat_img.save(f, img)
    return SDCard.from_image(img)


def run_prog(gfx, sd=None, cmd=None, max_instr=300_000_000, snap=True, key=True, fmt='720'):
    """Lance le programme (par « g 1100 », ou « run gfx_img.imx NOM » avec une carte SD) et rend ce qui s'est passé :
    texte de l'UART, instantanés à la fin de chaque étape d'affichage, cpu."""
    s = Session(os.path.join(ROOT, 'monitor_uart.hex'), sd, gfx=gfx)
    cpu = s.cpu
    if sd is None:
        for i, w in enumerate(WORDS):
            cpu.mem[ORG + i] = w
    cpu.sd_timing = sd is not None
    cmd = cmd or ('g %04X' % ORG)
    start = len(cpu.uart_tx)
    cpu.uart_rx.extend(cmd.encode() + b'\r')
    st = dict(phases=[], key_cycle=None, alt=[], end=None, x_alt_t=None, res=None, final_disp=None, snap_res=None)
    last = [len(cpu.uart_tx)]
    nph = [0]

    def hook():
        pc = cpu.pc
        if pc in FF and gfx is not None:
            nv = gfx.next_vblank(cpu.cycles)
            if nv - cpu.cycles > 800:
                cpu.cycles = nv - 400
        elif pc == LAB['ph_nx'] and gfx is not None and snap:
            t = cpu.cycles
            st['phases'].append(dict(t=t, scr=arr(gfx.screen(t)), vram=list(gfx.vram), vreg=list(gfx.vreg), disp=gfx.display_state(t)[0],
                                     base=gfx.display_state(t)[1:5], idx=nph[0]))
            nph[0] += 1
        elif pc == LAB['x_alt']:
            st['x_alt_t'] = cpu.cycles
        elif pc == LAB['getc'] and st['key_cycle'] is None:                 # le résultat est affiché : on regarde l'écran, puis une touche
            if gfx is not None and snap:
                st['snap_res'] = (cpu.cycles, arr(gfx.screen(cpu.cycles)), list(gfx.vram), gfx.display_state(cpu.cycles))
            st['key_cycle'] = cpu.cycles
            if key:
                cpu.uart_rx.append(ord('x'))
        if len(cpu.uart_tx) != last[0]:
            last[0] = len(cpu.uart_tx)
            return bytes(cpu.uart_tx[-2:]) == b'> '
        return False
    try:
        s.run(hook, max_instr)
        out = bytes(cpu.uart_tx[start:]).decode('latin-1').replace('\r\n', '\n')
    except TimeoutError as e:
        out = 'TROP LONG ' + str(e)[:300] + bytes(cpu.uart_tx[start:]).decode('latin-1')
    st['out'] = out
    st['cpu'] = cpu
    st['sess'] = s
    return st


def check_phase(tag, st, k, fmt, kind):
    """Étape k : écran = rendu attendu (kind : 'x2', 'x1', 'x1txt')."""
    ph = st['phases'][k]
    disp, base_h, tw = PHASES[k]
    img = IMG_B if ph['base'][0] == 4 else IMG_A
    scr = ph['scr']
    if kind == 'x2':
        want = exp_render(img, 1, fmt)
    else:
        want = exp_render(img, 0, fmt)
    if kind == 'x1txt':
        W, H = gm.FORMATS[fmt]
        vreg = ph['vreg']
        opq = arr(gm.text(fmt, ph['vram'], vreg[0], vreg[1], 0))
        msk = gm.text(fmt, ph['vram'], vreg[0], vreg[1], 0, overlay=True)
        mk = np.array([[v is not None for v in r] for r in msk])
        want2 = np.where(mk, opq, want)
        ok = same(scr, want2)
        check(f'{tag} étape {k + 1} : écran = image du tampon {1 if ph["base"][0] == 4 else 0} en x1 + texte par-dessus (fond transparent)', ok,
              first_diff(scr, want2))
        check(f'{tag} étape {k + 1} : le texte est bien PAR-DESSUS (pixels de texte = encre, la mire de l\'image se voit entre les lettres, > 1000 pixels de texte)',
              (mk.sum() > 1000) and not same(scr, want) and (scr[~mk] == want[~mk]).all())
        return
    ok = same(scr, want)
    check(f'{tag} étape {k + 1} ({kind}, tampon {1 if ph["base"][0] == 4 else 0}) : écran = image attendue', ok, first_diff(scr, want))


def common_checks(tag, st, fmt, gfx):
    out = st['out']
    check(f'{tag}: RESULTAT : OK, aucune ligne ERREUR, retour à l\'invite du moniteur', 'RESULTAT : OK' in out and 'ERREUR' not in out and out.rstrip().endswith('>'),
          out[-500:])
    check(f'{tag}: tampon 0 puis tampon 1 : 230400 mots écrits et relus, 0 mots faux', out.count(' mots faux') == 2 and out.count(' 0 mots faux') == 2
          and 'tampon 0 : 230400 mots ecrits en' in out and 'tampon 1 : 230400 mots ecrits en' in out, out[-600:])
    check(f'{tag}: SDRAM = tampon 0 (A16 0x000000) et tampon 1 (0x040000) attendus, mot pour mot',
          np.array(gfx.sdram_read(0, 230400), dtype=np.uint16).reshape(360, 640).tolist() == IMG_A.tolist()
          and np.array(gfx.sdram_read(0x40000, 230400), dtype=np.uint16).reshape(360, 640).tolist() == IMG_B.tolist())


def check_alt(tag, st, gfx, k):
    """Étape d'alternance k (index de PHASES) : une écriture de DISP_BASE_H par image, bases 4, 0, 4, 0..., chaque image = une des deux ENTIÈRES."""
    t_end = st['phases'][k]['t']
    n = PHASES[k][2]
    n_end = gfx._vblanks(t_end)
    hist = [(nn, state) for nn, state in gfx.hist if n_end - n - 1 <= nn <= n_end - 1 and nn >= 0]
    ns = [nn for nn, _ in hist]
    bases = [state[1] for _, state in hist]
    check(f'{tag} alternance {k + 1} : {n} écritures de DISP_BASE_H, une par image (blankings consécutifs {ns[0]}..{ns[-1]})' if ns else f'{tag} alternance {k + 1} : écritures trouvées',
          ns == list(range(ns[0], ns[0] + len(ns))) and len(ns) >= n, str(ns))
    alt = bases[-n:]
    check(f'{tag} alternance {k + 1} : les bases lues par le balayage se suivent 4, 0, 4, 0... (un échange par image, ni deux ni zéro)',
          all(alt[i] != alt[i + 1] for i in range(len(alt) - 1)) and set(alt) <= {0, 4}, str(list(zip(ns, bases))))
    # chaque image entière : le balayage voit à chaque blanking l'une des deux images, jamais un mélange
    img_a, img_b = exp_render(IMG_A, k < 3, '720' if gfx.p720 else '480'), exp_render(IMG_B, k < 3, '720' if gfx.p720 else '480')
    okall = True
    nn = 0
    for f in range(n_end - n + 1, n_end - n + 4):
        t = f * F + VB0 - gfx.vf_phase + 200
        scr = arr(gfx.screen(t))
        b = gfx.display_state(t)[1]
        okall &= same(scr, img_b if b == 4 else img_a)
        nn += 1
    check(f'{tag} alternance {k + 1} : 3 images consécutives = chacune l\'une des deux images ENTIÈRES (aucun mélange)', okall)


def sd_load_run(files, cmd, fmt_gfx=None, name='gfx_img_sd.img', **kw):
    card = card_with(dict(files, **{'GFX_IMG.IMX': data_imx}), name)
    gfx = fmt_gfx or GfxCard(etape=4)
    return run_prog(gfx, sd=card, cmd=cmd, **kw), gfx


print('== 2. gfx_img.asm en 720p')
gfx = GfxCard(etape=4)
t = time.time()
st = run_prog(gfx)
print(st['out'])
print(f'   ({time.time() - t:.0f} s)')
common_checks('720p', st, '720', gfx)
check('720p: 8 étapes d\'affichage, GFX_DISP = 5, 5, 5, 1, 1, 1, 9, 9', len(st['phases']) == 8 and [p['disp'] for p in st['phases']] == [d for d, _, _ in PHASES],
      str([p['disp'] for p in st['phases']]))
check('720p: DISP_W = 640, DISP_H = 360 pendant les étapes ; bases 0, 4, (alt), 0, 4, (alt), 0, 4',
      all(p['base'][2:] == (640, 360) for p in st['phases']) and [p['base'][0] for p in st['phases']][:2] == [0, 4]
      and [p['base'][0] for p in st['phases']][3:5] == [0, 4] and [p['base'][0] for p in st['phases']][6:] == [0, 4],
      str([p['base'] for p in st['phases']]))
for k, kind in enumerate(('x2', 'x2', 'x2', 'x1', 'x1', 'x1', 'x1txt', 'x1txt')):
    if k in (2, 5):
        continue                                           # alternance : vérifiée ci-dessous image par image
    check_phase('720p', st, k, '720', kind)
check_alt('720p', st, gfx, 2)
check_alt('720p', st, gfx, 5)
m = re.findall(r'echanges de DISP_BASE_H : (\d+), images de la carte \(GFX_VFRAME\) : (\d+)', st['out'])
check('720p: le programme compte 6 échanges et 6 images de la carte (x2 puis x1), « bilan : 12 échanges en 12 images »',
      m == [('6', '6'), ('6', '6')] and 'bilan des echanges : 12 echanges en 12 images de la carte' in st['out'], str(m))
check('720p: le programme dit « pas d\'image à charger » (pas de nom de fichier)', 'pas d\'image a charger' in st['out'])
sr = st['snap_res']
check('720p: à la fin (RESULTAT) l\'écran montre encore l\'image x1 + texte avec la ligne « RESULTAT : OK » à l\'écran (ligne 29)',
      sr is not None and ''.join(chr(v & 0xFF) for v in sr[2][2320:2340]).startswith('RESULTAT : OK'), '' if sr is None else ''.join(chr(v & 0xFF) for v in sr[2][2320:2340]))
cpu = st['cpu']
check('720p: après la touche : GFX_DISP = 0, DISP_BASE = 0, DISP_W = 640, DISP_H = 360 (valeurs du reset), écran de texte, curseur rendu',
      (gfx.disp, gfx.base_h, gfx.base_l, gfx.disp_w, gfx.disp_h) == (0, 0, 0, 640, 360), str((gfx.disp, gfx.base_h, gfx.disp_w, gfx.disp_h)))
fin = arr(gfx.screen(cpu.cycles + 2 * F))
txt = arr(gm.text('720', gfx.vram, gfx.vreg[0], gfx.vreg[1], gfx.frame(cpu.cycles + 2 * F), gfx.font))
check('720p: l\'écran de la carte graphique après le retour au moniteur = le texte du moniteur (plus d\'image F16)', same(fin, txt) and gfx.vreg[1] == cpu.cursor_ctrl,
      first_diff(fin, txt))
cc = cpu.cycles
print(f'      (durée simulée : {(cc / 25.2e6):.1f} s avec des étapes raccourcies)')

print('== 2b. 480p, balayage décalé')
gfx4 = GfxCard(etape=4, p720=False, vf_phase=123_456)
st4 = run_prog(gfx4)
print(st4['out'][-700:])
common_checks('480p', st4, '480', gfx4)
check('480p: les 4 étapes x2 sont sautées (message), 4 étapes restent : GFX_DISP = 1, 1, 1, 9, 9', 'etapes x2 sont sautees' in st4['out']
      and [p['disp'] for p in st4['phases']] == [1, 1, 1, 9, 9] and 'x2 (640x360' not in st4['out'], str([p['disp'] for p in st4['phases']]))
for k, kind in ((0, 'x1'), (1, 'x1'), (3, 'x1txt'), (4, 'x1txt')):
    ph = st4['phases'][k]
    img = IMG_B if ph['base'][0] == 4 else IMG_A
    if kind == 'x1':
        want = exp_render(img, 0, '480')
        check(f'480p étape {k + 1} (x1, tampon {1 if ph["base"][0] == 4 else 0}) : image de 640 x 360 au centre de 640 x 480 (60 lignes noires en haut et en bas)',
              same(ph['scr'], want) and (ph['scr'][:60] == 0).all() and (ph['scr'][420:] == 0).all(), first_diff(ph['scr'], want))
    else:
        opq = arr(gm.text('480', ph['vram'], ph['vreg'][0], ph['vreg'][1], 0))
        msk = gm.text('480', ph['vram'], ph['vreg'][0], ph['vreg'][1], 0, overlay=True)
        mk = np.array([[v is not None for v in r] for r in msk])
        want = np.where(mk, opq, exp_render(img, 0, '480'))
        check(f'480p étape {k + 1} (x1 + texte, tampon {1 if ph["base"][0] == 4 else 0}) : image + texte par-dessus', same(ph['scr'], want), first_diff(ph['scr'], want))
m = re.findall(r'echanges de DISP_BASE_H : (\d+), images de la carte \(GFX_VFRAME\) : (\d+)', st4['out'])
check('480p: 6 échanges en 6 images (une alternance x1)', m == [('6', '6')], str(m))

print('== 2c. carte absente, muette, SDRAM fautive, GFX_STAT[3]')
st = run_prog(None)
check('carte absente : « ABSENTE », pas de RESULTAT, retour à l\'invite sans rien bloquer', 'ABSENTE' in st['out'] and 'RESULTAT' not in st['out'] and st['out'].rstrip().endswith('>'),
      st['out'][-300:])
st = run_prog(GfxCard(etape=4, mute=True))
check('carte muette (GFX_ID lu 0) : « EN PANNE », RESULTAT : ECHEC (liaison), retour à l\'invite', 'EN PANNE' in st['out'] and 'RESULTAT : ECHEC (liaison)' in st['out']
      and st['out'].rstrip().endswith('>'), st['out'][-300:])
st = run_prog(GfxCard(etape=4, selftest_ms=2000.0))
check('auto-test qui ne finit pas : le dit, ECHEC, ne dessine rien', 'ne finit pas' in st['out'] and 'RESULTAT : ECHEC' in st['out'] and 'tampon 0 : 230400' not in st['out'], st['out'][-300:])
st = run_prog(GfxCard(etape=4, sd_dq_stuck={5: 1}))
check('SDRAM avec un fil collé (auto-test en erreur) : ECHEC, dessine rien', 'SDRAM de la carte pas prete' in st['out'] and 'RESULTAT : ECHEC' in st['out']
      and 'tampon 0 : 230400' not in st['out'], st['out'][-300:])


class FauteWin(GfxCard):
    """SDRAM qui lit faux 3 mots du tampon 1 (bit 0 inversé) : l'auto-test ne voit rien (motif propre), la fenêtre si."""
    def win_read(self, a22):
        v = super().win_read(a22)
        return v ^ 1 if a22 in (0x40000 + 100, 0x40000 + 5000, 0x40000 + 200000) else v


gf = FauteWin(etape=4)
st = run_prog(gf)
check('SDRAM qui lit faux 3 mots du tampon 1 : « 3 mots faux », dernier écart (page 0x30 + ... , adresse, attendu, lu), tampon 0 sain, RESULTAT : ECHEC',
      'tampon 0 : 230400 mots ecrits en' in st['out'] and ' 0 mots faux' in st['out'] and ' 3 mots faux' in st['out'] and 'RESULTAT : ECHEC' in st['out']
      and 'dernier ecart' in st['out'] and 'des mots de l\'image ne sont pas ceux qu\'on a ecrits' in st['out'], st['out'][-900:])
m = re.search(r'dernier ecart \(page, adresse dans la fenetre, attendu, lu\) : ([0-9A-F]{4}) ([0-9A-F]{4}) ([0-9A-F]{4}) ([0-9A-F]{4})', st['out'])
a = 0x40000 + 200000
want_page, want_off = a >> 12, 0xE000 + (a & 0xFFF)
exp_w = int(IMG_B.flat[200000])
check('SDRAM fautive : le dernier écart est le bon (page, adresse, attendu, lu = attendu inversé en bit 0)',
      m is not None and [int(x, 16) for x in m.groups()] == [want_page, want_off, exp_w, exp_w ^ 1], str(m.groups() if m else st['out'][-300:]))


class StatBloque(GfxCard):
    def stat(self):
        return super().stat() | 8


st = run_prog(StatBloque(etape=4))
check('GFX_STAT[3] bloqué à 1 : le programme ne se bloque pas, dit « reste a 1 », RESULTAT : ECHEC', 'GFX_STAT[3] reste a 1' in st['out'] and 'RESULTAT : ECHEC' in st['out']
      and st['out'].rstrip().endswith('>'), st['out'][-400:])


class StatJamais(GfxCard):
    def stat(self):
        return super().stat() & ~8


st = run_prog(StatJamais(etape=4))
m = re.findall(r'echanges de DISP_BASE_H : (\d+), images de la carte \(GFX_VFRAME\) : (\d+)', st['out'])
check('GFX_STAT[3] jamais levé : les échanges vont plus vite que les images : « il devait y avoir UN echange par image », RESULTAT : ECHEC',
      'il devait y avoir UN echange par image' in st['out'] and 'RESULTAT : ECHEC' in st['out'] and m and int(m[0][1]) < int(m[0][0]) - 1, str(m) + st['out'][-300:])

# ---------------------------------------------------------------------------------------------------------------
#  3. une image chargée depuis la carte SD (mkgfximg.py)
# ---------------------------------------------------------------------------------------------------------------
print('== 3. run gfx_img.imx NOM.F16')
img_small = mkgfximg.convert(srcp, 96, 54, 'cadrer', 'bayer')
f_small = mkgfximg.pack(img_small)
g1 = GfxCard(etape=4)
st, _ = sd_load_run({'PETIT.F16': f_small}, 'run gfx_img.imx petit.f16', g1)
print(st['out'][-900:])
check('F16 de 96 x 54 : RESULTAT : OK, « image chargee et relue : somme de controle identique », retour à l\'invite',
      'RESULTAT : OK' in st['out'] and 'somme de controle identique' in st['out'] and 'image F16 : 96 x 54' in st['out'] and 'ERREUR' not in st['out']
      and st['out'].rstrip().endswith('>'), st['out'][-600:])
check('F16 de 96 x 54 : dans la SDRAM de la carte à partir de A16 0x100000, mot pour mot',
      np.array(g1.sdram_read(0x100000, 96 * 54), dtype=np.uint16).reshape(54, 96).tolist() == img_small.tolist())
sr = st['snap_res']
if sr:
    t_r, scr, vr_, dstate = sr
    check('F16 de 96 x 54 : image montrée en x2 (192 x 108 au centre, base 0x10 = A16 0x100000, DISP_W = 96, DISP_H = 54) avec le texte par-dessus',
          dstate[0] == 13 and dstate[1] == 0x10 and dstate[3:5] == (96, 54), str(dstate[:5]))
    big = exp_render(img_small, 1, '720')
    opq = arr(gm.text('720', vr_, 0, 0, 0))
    msk = gm.text('720', vr_, 0, 0, 0, overlay=True)
    mk = np.array([[v is not None for v in r] for r in msk])
    want = np.where(mk, opq, big)
    check('F16 de 96 x 54 : écran = image x2 centrée + texte par-dessus', same(scr, want), first_diff(scr, want))
else:
    check('F16 de 96 x 54 : instantané de l\'écran', False, 'pas d\'instantané')

wide = mkgfximg.convert(srcp, 650, 40, 'etirer', 'aucun')
g2 = GfxCard(etape=4)
st, _ = sd_load_run({'LARGE.F16': mkgfximg.pack(wide)}, 'run gfx_img.imx large.f16', g2, snap=True)
sr = st['snap_res']
check('F16 de 650 x 40 (plus large que 640) : montrée en x1 (GFX_DISP = 9), chargée juste', 'RESULTAT : OK' in st['out'] and sr is not None and sr[3][0] == 9
      and np.array(g2.sdram_read(0x100000, 650 * 40), dtype=np.uint16).reshape(40, 650).tolist() == wide.tolist(), st['out'][-400:])
if sr:
    opq = arr(gm.text('720', sr[2], 0, 0, 0))
    msk = gm.text('720', sr[2], 0, 0, 0, overlay=True)
    mk = np.array([[v is not None for v in r] for r in msk])
    want = np.where(mk, opq, exp_render(wide, 0, '720'))
    check('F16 de 650 x 40 : écran = image x1 centrée (noir autour) + texte par-dessus', same(sr[1], want), first_diff(sr[1], want))

full = mkgfximg.convert(srcp, 640, 360, 'cadrer', 'floyd')
g3 = GfxCard(etape=4)
t = time.time()
st, _ = sd_load_run({'PLEIN.F16': mkgfximg.pack(full)}, 'run gfx_img.imx plein.f16', g3)
check('F16 de 640 x 360 (plein format) : OK, SDRAM = fichier mot pour mot (230 400 mots), x2 plein écran', 'RESULTAT : OK' in st['out']
      and np.array(g3.sdram_read(0x100000, 640 * 360), dtype=np.uint16).reshape(360, 640).tolist() == full.tolist()
      and st['snap_res'] is not None and st['snap_res'][3][0] == 13, st['out'][-400:])
if st['snap_res']:
    t_r, scr, vr_, dstate = st['snap_res']
    opq = arr(gm.text('720', vr_, 0, 0, 0))
    msk = gm.text('720', vr_, 0, 0, 0, overlay=True)
    mk = np.array([[v is not None for v in r] for r in msk])
    want = np.where(mk, opq, exp_render(full, 1, '720'))
    check('F16 de 640 x 360 : écran = image x2 plein écran + texte par-dessus (sur l\'image)', same(scr, want), first_diff(scr, want))
sec = (st['cpu'].cycles) / 25.2e6
print(f'      ({time.time() - t:.0f} s de calcul, {sec:.1f} s simulées)')

# erreurs
st, _ = sd_load_run({'AUCUN.F16': f_small}, 'run gfx_img.imx absent.f16')
check('fichier absent : « systeme de fichiers du moniteur, code 1002 », RESULTAT : ECHEC, retour à l\'invite',
      'systeme de fichiers du moniteur, code 1002' in st['out'] and 'RESULTAT : ECHEC' in st['out'] and st['out'].rstrip().endswith('>'), st['out'][-400:])
st, _ = sd_load_run({'FAUX.F16': bytes(range(256)) * 4}, 'run gfx_img.imx faux.f16')
check('fichier qui n\'est pas un .F16 : code 2006, RESULTAT : ECHEC', 'code 2006' in st['out'] and 'RESULTAT : ECHEC' in st['out'], st['out'][-400:])
st, _ = sd_load_run({'COURT.F16': mkgfximg.pack(full)[:512 + 2 * 640 * 100]}, 'run gfx_img.imx court.f16')
check('fichier plus court que l\'en-tête ne le dit : code 2008, RESULTAT : ECHEC, rien n\'est chargé', 'code 2008' in st['out'] and 'RESULTAT : ECHEC' in st['out']
      and 'image F16 : ' not in st['out'], st['out'][-400:])
hd = bytearray(mkgfximg.pack(img_small))
hd[7] = 0x6F                                          # largeur 111 : impaire
st, _ = sd_load_run({'IMPAIR.F16': bytes(hd)}, 'run gfx_img.imx impair.f16')
check('largeur impaire dans l\'en-tête : code 200A (taille non affichable), RESULTAT : ECHEC', 'code 200A' in st['out'] and 'RESULTAT : ECHEC' in st['out'], st['out'][-400:])


class RelectureFausse(GfxCard):
    def win_read(self, a22):
        v = super().win_read(a22)
        return v ^ 0x0100 if a22 == 0x100000 + 77 else v


st, _ = sd_load_run({'PETIT.F16': f_small}, 'run gfx_img.imx petit.f16', RelectureFausse(etape=4))
check('relecture de la SDRAM fausse (1 mot) : somme de controle différente, code 2009, RESULTAT : ECHEC', 'code 2009' in st['out'] and 'RESULTAT : ECHEC' in st['out'], st['out'][-400:])

print(f'({time.time() - T0:.0f} s)')
print('ECHECS :', fails)
sys.exit(1 if fails else 0)
