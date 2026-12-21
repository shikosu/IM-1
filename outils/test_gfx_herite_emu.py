#!/usr/bin/env python3
"""Rapport 16, étape 8 : les modes graphiques HÉRITÉS de la carte graphique dans l'émulateur (outils/gfx_card.py GfxCard(etape=8),
outils/gfx_model.py : legacy_graphics), le miroir complet (§5.4) et GFX_STAT[7] ; PLAY.IMX et GIF.IMX avec la carte.

  0. le miroir : attributs 0x8C00-0x8D7F, BANK0 / BANK1 (0xF060-0xF061), fenêtres 0xA000-0xDFFF seulement pour les banques 504 à 507
     (A16 0x3F0000-0x3F7FFF) ; lectures locales ; ce qui n'est pas envoyé ne coûte rien ; avant l'étape 8 rien de tout cela ;
  (a) 480p : l'écran de la carte graphique = l'écran de la carte CPU (IM1.screen_colors / screen_colors4 : un autre chemin de calcul),
      pixel pour pixel : texte, image 1 bit 256 × 192, couleur par case, image 4 bits (images 0 et 1, FB_SHOW), palette CGA et
      programmable, priorité de l'image 4 bits sur la couleur par case, bordure = fond de VID_COLORS ; tout écrit par le CPU, donc par
      le miroir ; un défaut injecté (un mot de VRAM changé dans la carte) est vu ;
  (b) 720p = modèle indépendant (numpy) : 1 bit et couleur par case ×3 centrés 768 × 576 à (256, 72), image 4 bits ×5 plein écran,
      bordure = couleur de fond ; 480p = le même modèle ;
  GFX_STAT[7] : 1 au reset, retombe à 0 quand FB_SHOW change, remonte au premier blanking de la CARTE (720p, 480p, décalages vf_phase) ;
  (c) PLAY.IMX (double tampon, palette) et GIF.IMX avec la carte (480p, 720p, plusieurs décalages) : chaque image montrée par la carte est
      COMPLÈTE (c'est une image du film, la même pendant toute la trame de la carte), dans l'ordre, GFX_STAT[7] = 1 au bout de l'attente ;
      sans l'attente (le programme d'avant) la déchirure est vue ; la carte disparaît en cours : le programme finit (délai de 3 trames) ;
      sans carte : mêmes résultats, quelques cycles de plus par image ;
  (d) moniteur, vi, cube, cube_mv, couleurs, arcenciel tournent SANS modification avec la carte : écran de la carte (480p) = carte CPU.
Lancer : python3 outils/test_gfx_herite_emu.py      (dernière ligne : « ECHECS : 0 » ; ffmpeg, mtools et numpy)
"""
import os, subprocess, sys, time
from array import array
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..')
sys.path.insert(0, HERE)
os.chdir(ROOT)
import numpy as np
import im1emu, mkimx, mkimv, mkgif
import gfx_model as gm
from gfx_card import GfxCard
from fs_test_util import make_image
from im1asm import Asm, expand_includes
import asmpp

fails = 0
T0 = time.time()


def check(name, cond, info=''):
    global fails
    print(('OK    ' if cond else 'ECHEC '), name, '' if cond else info, flush=True)
    if not cond:
        fails += 1


F = gm.FRAME_CYCLES
os.makedirs('build', exist_ok=True)
FONT = gm.load_font()
CGA24 = gm.CGA24


# ---------------------------------------------------------------------------------------------------------------------
#  Outils
# ---------------------------------------------------------------------------------------------------------------------
class Rng:
    """Petit générateur congruentiel (le même résultat partout)."""
    def __init__(self, s):
        self.s = s

    def __call__(self, n=65536):
        self.s = (self.s * 1103515245 + 12345) & 0x7FFFFFFF
        return (self.s >> 8) % n


def new_cpu(card):
    cpu = im1emu.IM1()
    cpu.gfx = card
    return cpu


def put(cpu, a, v):
    """Une écriture du CPU (locale + miroir), comme un programme : 3 cycles."""
    cpu.write(a, v)
    cpu.cycles += 3


def put_bank(cpu, win, bank):
    put(cpu, 0xF060 + win, bank)


def put_image(cpu, img, words):
    """Écrit 9 216 mots dans l'image 4 bits n° img par les fenêtres SDRAM (BANK0 = 504 + 2 img, BANK1 = + 1), comme PLAY.IMX."""
    put_bank(cpu, 0, im1emu.FB_BANK0 + 2 * img)
    put_bank(cpu, 1, im1emu.FB_BANK0 + 2 * img + 1)
    for i, w in enumerate(words):
        put(cpu, 0xA000 + i, w)                       # 0xA000-0xBFFF = banque 0 ; 0xC000-… = banque 1 (linéaire : 9 216 mots)


def np_expected(fmt, mode, colors, vram, attr, fb4, pal12):
    """Écran attendu (H, W) uint32, calculé avec numpy (rapport 16 §8.2) : indépendant de gfx_model.legacy_graphics."""
    W, H = gm.FORMATS[fmt]
    pal = np.array([CGA24[i] if not mode & 8 else (((pal12[i] >> 8) & 15) * 0x11 << 16 | ((pal12[i] >> 4) & 15) * 0x11 << 8 | (pal12[i] & 15) * 0x11)
                    for i in range(16)], dtype=np.uint32)
    fg, bg = colors & 15, (colors >> 4) & 15
    if mode & 4:
        w = np.array(fb4[:9216], dtype=np.uint32).reshape(144, 64)
        idx = np.stack([(w >> 12) & 15, (w >> 8) & 15, (w >> 4) & 15, w & 15], axis=2).reshape(144, 256)
        s = 5 if fmt == '720' else 2
        x0, y0 = ((W - 256 * s) // 2, (H - 144 * s) // 2)
    else:
        v = np.array(vram[:3072], dtype=np.uint32).reshape(192, 16)
        bits = ((v[:, :, None] >> (15 - np.arange(16, dtype=np.uint32))) & 1).reshape(192, 256)
        if mode & 2:
            a = np.array(attr, dtype=np.uint32)
            c = (np.arange(192)[:, None] // 8) * 32 + (np.arange(256)[None, :] // 8)
            at = np.where(c & 1, a[c // 2] & 0xFF, a[c // 2] >> 8)
            idx = np.where(bits == 1, at & 15, (at >> 4) & 15)
        else:
            idx = np.where(bits == 1, fg, bg)
        s = 3 if fmt == '720' else 2
        x0, y0 = ((W - 256 * s) // 2, (H - 192 * s) // 2)
    img = np.repeat(np.repeat(pal[idx], s, axis=0), s, axis=1)
    out = np.full((H, W), pal[bg], dtype=np.uint32)
    out[y0:y0 + img.shape[0], x0:x0 + img.shape[1]] = img
    return out


def as_np(rows):
    return np.array(rows, dtype=np.uint32)


def first_diff(a, b):
    d = np.argwhere(a != b)
    return f'{len(d)} pixels, 1er (y, x) = {tuple(int(v) for v in d[0])} : {a[tuple(d[0])]:06X} / {b[tuple(d[0])]:06X}' if len(d) else ''


# ---------------------------------------------------------------------------------------------------------------------
#  0. le miroir
# ---------------------------------------------------------------------------------------------------------------------
print('== 0. miroir : attributs, BANK0/BANK1, fenêtres des banques 504-507')
g = GfxCard(etape=8)
cpu = new_cpu(g)
check('etape=8 : GFX_MIRROR = 3\'b111 par défaut ; l\'étape par défaut (5) garde 3\'b001', g.mirror == 7 and GfxCard().mirror == 1 and GfxCard(etape=7).mirror == 1)
n0 = g.sent
put(cpu, 0x8C00, 0x1234)
put(cpu, 0x8D7F, 0x4321)
put(cpu, 0x8D80, 0x7777)                              # hors des attributs (0x8D80-0x8FFF : rien)
put(cpu, 0x8BFF, 0x5555)                              # VRAM
check('attributs 0x8C00 et 0x8D7F envoyés (pas 0x8D80), VRAM aussi', g.sent - n0 == 3 and g.attr[0] == 0x1234 and g.attr[383] == 0x4321 and g.vram[0xBFF] == 0x5555,
      f'{g.sent - n0} paquets')
check('lecture des attributs : locale (le CPU lit sa propre mémoire, aucun paquet)', (cpu.read(0x8C00), g.sent) == (0x1234, n0 + 3))
put(cpu, 0xF060, 505)
put(cpu, 0xF061, 0x1FF + 0x200 + 7)                   # 9 bits seulement
check('BANK0 et BANK1 envoyés : la carte garde ses copies (9 bits)', g.bank == [505, (0x1FF + 0x200 + 7) & 0x1FF], str(g.bank))
put(cpu, 0xF061, 506)
n0, s0 = g.sent, g.sdram_get((505 << 13) + 5)
put(cpu, 0xA005, 0xBEEF)                              # fenêtre 0, banque 505 = image 0 (2e moitié) : envoyée
put(cpu, 0xC006, 0xCAFE)                              # fenêtre 1, banque 506 = image 1 : envoyée
check('fenêtres des banques 505 et 506 : envoyées, écrites en SDRAM de la carte à A16 = banque × 8 192 + (A & 0x1FFF)',
      g.sent - n0 == 2 and g.sdram_get((505 << 13) + 5) == 0xBEEF and g.sdram_get((506 << 13) + 6) == 0xCAFE and s0 != 0xBEEF)
res = []
for bk in (0, 1, 503, 508, 511):
    put(cpu, 0xF060, bk)
    n1 = g.sent
    put(cpu, 0xA010, 0x0BAD)
    res.append((bk, g.sent - n1))
check('fenêtres des banques 0, 1, 503, 508, 511 : NON envoyées (aucun paquet, aucun coût)', all(n == 0 for _, n in res), str(res))
res = []
for bk in (504, 507):
    put(cpu, 0xF060, bk)
    n1 = g.sent
    put(cpu, 0xA010, 0x0123)
    res.append((bk, g.sent - n1, g.sdram_get((bk << 13) + 0x10)))
check('fenêtres des banques 504 et 507 : envoyées', res == [(504, 1, 0x0123), (507, 1, 0x0123)], str(res))
res = []
for bk in (504, 503):
    put(cpu, 0xF060, bk)
    put(cpu, 0xF061, 504)
    n1 = g.sent
    put(cpu, 0xA000 + 0x2000, 0x0777)                  # 0xC000 : fenêtre 1 (BANK1), et non la fenêtre 0
    put(cpu, 0xA000 + 0x1FFF, 0x0888)                  # 0xBFFF : dernière case de la fenêtre 0
    res.append((bk, g.sent - n1))
check('la bonne fenêtre décide : 0xA000-0xBFFF suit BANK0, 0xC000-0xDFFF suit BANK1', res == [(504, 2), (503, 1)], str(res))
n1 = g.sent
cpu.read(0xA010)
cpu.read(0x8C00)
check('lecture d\'une fenêtre et des attributs : locale (aucun paquet)', g.sent == n1)
g5 = GfxCard(etape=5)
c5 = new_cpu(g5)
put(c5, 0xF060, 504)
put(c5, 0x8C00, 1)
put(c5, 0xA000, 1)
check('étape 5 (défaut) : ni attributs, ni BANK, ni fenêtres 0xA000 envoyés (miroir 3\'b001)', g5.sent == 0 and not g5.attr[0] and g5.sdram_get(504 << 13) != 1)
g.reset()
check('reset du bus : BANK0 = 0 et BANK1 = 1 (comme la carte CPU) ; attributs gardés (BSRAM)', g.bank == [0, 1] and g.attr[0] == 0x1234)
check('GFX_STAT[7] = 0 avant l\'étape 8 et = 1 à l\'étape 8, dès le reset', not (GfxCard().stat() & 0x80) and (GfxCard(etape=8).stat() & 0x80) == 0x80)


# ---------------------------------------------------------------------------------------------------------------------
#  Scénarios de l'écran : le CPU écrit TOUT (le miroir le recopie), puis on compare
# ---------------------------------------------------------------------------------------------------------------------
def build_state(cpu, seed):
    """Remplit la VRAM, les attributs, les 2 images 4 bits et la palette (valeurs pseudo-aléatoires) par des écritures du CPU."""
    r = Rng(seed)
    st = dict(vram=[], attr=[], img=[[], []], pal=[])
    for i in range(3072):
        w = r() if (i // 16) % 24 < 12 else (r() & r() & r())          # des zones denses et des zones claires
        st['vram'].append(w)
        put(cpu, 0x8000 + i, w)
    for i in range(384):
        w = r()
        st['attr'].append(w)
        put(cpu, 0x8C00 + i, w)
    for k in range(2):
        for i in range(9216):
            x, y = (i % 64) * 4, i // 64
            w = r() if (y // 8) % 2 == 0 else (((x * 16 // 256 + y // 9) & 15) * 0x1111)    # du bruit et des barres de couleur
            st['img'][k].append(w)
        put_image(cpu, k, st['img'][k])
    put_bank(cpu, 0, 0)
    put_bank(cpu, 1, 1)
    put(cpu, 0xF016, 0)
    for i in range(16):
        w = r(4096)
        st['pal'].append(w)
        put(cpu, 0xF017, w)
    return st


def set_mode(cpu, mode, colors, show):
    put(cpu, 0xF012, mode)
    put(cpu, 0xF013, colors)
    put(cpu, 0xF015, show)


def at(cpu, card, t):
    """Fait passer le temps jusqu'à t (le programme attend) ; rend (écran de la carte, écran de la carte CPU) à cet instant."""
    cpu.cycles = t
    return card.screen(t), gm.cpu_screen(cpu, gm.cpu_frame(t), FONT)


# ---- (a) 480p : carte graphique = carte CPU ----
print('== (a) 480p : l\'écran de la carte graphique = l\'écran de la carte CPU, pixel pour pixel')
SCEN = [  # (nom, VID_MODE, VID_COLORS, FB_SHOW)
    ('1 bit, fond/encre de VID_COLORS (0x2E)', 1, 0x2E, 0),
    ('1 bit, palette programmable', 1 | 8, 0x5A, 0),
    ('couleur par case (CGA)', 1 | 2, 0x31, 0),
    ('couleur par case, palette programmable', 1 | 2 | 8, 0xC4, 0),
    ('image 4 bits n° 0 (CGA)', 1 | 4, 0x07, 0),
    ('image 4 bits n° 1, palette programmable', 1 | 4 | 8, 0x93, 1),
    ('image 4 bits + couleur par case (l\'image 4 bits gagne)', 1 | 4 | 2, 0xE2, 1),
    ('image 4 bits n° 0 après n° 1 (FB_SHOW = 0)', 1 | 4 | 8, 0x00, 0),
]
g4 = GfxCard(etape=8, p720=False)
cpu = new_cpu(g4)
st = build_state(cpu, 12345)
check('(a) tout est arrivé dans la carte par le miroir : VRAM, attributs, palette, images 0 et 1 de la SDRAM', g4.vram[:3072] == st['vram'] and g4.attr == st['attr']
      and g4.pal == st['pal'] and [g4.sdram_read(((504 + 2 * k) << 13), 9216) for k in (0, 1)] == st['img'])
check('(a) la carte n\'a perdu aucun paquet (GFX_CNT = paquets envoyés = écritures miroir)', g4.cnt == g4.sent == g4.n_mirror and g4.flushed == 0, f'{g4.cnt} {g4.sent} {g4.n_mirror}')
imgs = []
for name, mode, colors, show in SCEN:
    set_mode(cpu, mode, colors, show)
    t = cpu.cycles + 3 * F
    a_img, c_img = at(cpu, g4, t)
    na, nc = as_np(a_img), as_np(c_img)
    ok = np.array_equal(na, nc)
    check(f'(a) 480p : {name} : carte graphique = carte CPU', ok, first_diff(na, nc) if not ok else '')
    exp = np_expected('480', mode, colors, st['vram'], st['attr'], st['img'][show], st['pal'])
    check(f'(a) 480p : {name} : = modèle numpy indépendant', np.array_equal(na, exp), first_diff(na, exp))
    imgs.append(na)
    cpu.cycles = t
check('(a) les huit écrans sont tous différents et riches en couleurs (le test n\'est pas vide)',
      len({im.tobytes() for im in imgs}) == len(SCEN) and all(len(np.unique(im)) >= 2 for im in imgs) and len(np.unique(imgs[5])) >= 12)
# la même carte, texte (mode 0) avec palette programmable : toujours identique
set_mode(cpu, 8, 0x0F, 0)
for i in range(2400):
    put(cpu, 0x8000 + i, (i * 37) & 0xFFFF)
put(cpu, 0xF010, 1234)
put(cpu, 0xF011, 1)
t = cpu.cycles + 3 * F
a_img, c_img = at(cpu, g4, t)
check('(a) 480p : texte (VID_MODE = 8) avec palette programmable et curseur : carte graphique = carte CPU', as_np(a_img).tolist() == as_np(c_img).tolist())
# détection d'une panne : un mot de VRAM changé dans la carte (miroir défaillant) doit se voir
set_mode(cpu, 1, 0x2E, 0)
t = cpu.cycles + 3 * F
g4.vram[100 * 16 + 5] ^= 0x0010
a_img, c_img = at(cpu, g4, t)
check('(a) panne injectée (un mot de VRAM de la carte change) : l\'écran diffère de la carte CPU (le test la voit)', as_np(a_img).tolist() != as_np(c_img).tolist())
g4.vram[100 * 16 + 5] ^= 0x0010
sv = g4.attr[10]
set_mode(cpu, 3, 0x2E, 0)
g4.attr[10] ^= 0x0100
t = cpu.cycles + 3 * F
a_img, c_img = at(cpu, g4, t)
check('(a) panne injectée (un attribut de la carte change) : vue aussi', as_np(a_img).tolist() != as_np(c_img).tolist())
g4.attr[10] = sv

# ---- (b) 720p : modèle ----
print('== (b) 720p : ×3 centré 768 × 576 à (256, 72) ; image 4 bits ×5 plein écran ; 480p = même modèle')
for fmt in ('720', '480'):
    if True:
        g7 = GfxCard(etape=8, p720=(fmt == '720'))
        cpu = new_cpu(g7)
        st = build_state(cpu, 777)
        for name, mode, colors, show in SCEN:
            set_mode(cpu, mode, colors, show)
            t = cpu.cycles + 3 * F
            cpu.cycles = t
            na = as_np(g7.screen(t))
            exp = np_expected(fmt, mode, colors, st['vram'], st['attr'], st['img'][show], st['pal'])
            check(f'(b) {fmt}p : {name} : écran de la carte = modèle numpy ({exp.shape[1]} × {exp.shape[0]})', np.array_equal(na, exp), first_diff(na, exp))
        if fmt == '720':
            set_mode(cpu, 1, 0x2E, 0)
            t = cpu.cycles + 3 * F
            na = as_np(g7.screen(t))
            col = lambda y, x: int(na[y, x])
            bg, fg = CGA24[2], CGA24[14]
            check('(b) 720p, image 1 bit : le coin (256, 72) est le pixel (0, 0) agrandi 3 × 3 ; au-delà de 768 × 576 : bordure = fond de VID_COLORS (2)',
                  len({col(72 + dy, 256 + dx) for dy in range(3) for dx in range(3)}) == 1 and col(71, 256) == bg and col(72, 255) == bg
                  and col(72 + 576, 256) == bg and col(72, 256 + 768) == bg and col(719, 1279) == bg and col(0, 0) == bg)
            set_mode(cpu, 5, 0x00, 0)
            t = cpu.cycles + 3 * F
            na = as_np(g7.screen(t))
            blocks = na.reshape(144, 5, 256, 5).transpose(0, 2, 1, 3).reshape(144, 256, 25)
            check('(b) 720p, image 4 bits : 256 × 144 pixels de 5 × 5 sur tout l\'écran 1 280 × 720 (aucune bordure)', (blocks == blocks[:, :, :1]).all())

# ---------------------------------------------------------------------------------------------------------------------
#  GFX_STAT[7]
# ---------------------------------------------------------------------------------------------------------------------
print('== GFX_STAT[7] : image 4 bits affichée = image demandée')
for name, kw in (('720p, phase 0', dict(p720=True)), ('480p, phase 0', dict(p720=False)), ('720p, vf_phase 123 456', dict(p720=True, vf_phase=123_456)),
                 ('480p, vf_phase 400 000', dict(p720=False, vf_phase=400_000))):
    g = GfxCard(etape=8, **kw)
    cpu = new_cpu(g)
    rd = lambda t: (setattr(cpu, 'cycles', t), cpu.read(0xF0A1))[1]
    ok0 = rd(0) & 0x80 and rd(F * 5 // 2) & 0x80
    t0 = F * 3 + 4321                                      # un instant quelconque de la trame
    cpu.cycles = t0
    put(cpu, 0xF015, 1)                                    # FB_SHOW = 1
    nv = g.next_vblank(t0 + 40)
    just_before = rd(nv - 200)
    just_after = rd(nv + 200)
    check(f'GFX_STAT[7] ({name}) : 1 au reset ; 0 juste après FB_SHOW := 1 ; toujours 0 juste avant le blanking de la carte (t = {nv - 200}) ; 1 juste après ({nv + 200})',
          ok0 and not rd(t0 + 40) & 0x80 and not just_before & 0x80 and just_after & 0x80 and g.fb_shown(nv + 200) == 1 and g.fb_shown(nv - 200) == 0,
          f'{ok0} {just_before:04X} {just_after:04X}')
    check(f'GFX_STAT[7] ({name}) : une trame plus tard encore 1 ; FB_SHOW := 0 le refait tomber à 0 jusqu\'au blanking suivant',
          rd(nv + F - 500) & 0x80 and (put(cpu, 0xF015, 0), not rd(cpu.cycles + 40) & 0x80)[1] and rd(g.next_vblank(cpu.cycles) + 300) & 0x80)
    g.reset()
    # deux écritures dans la même trame (1 puis 0) : la carte n'a rien vu changer, GFX_STAT[7] reste 1 (la photo est égale à la demande)
    cpu.cycles = g.next_vblank(cpu.cycles + F) + 100
    put(cpu, 0xF015, 1)
    put(cpu, 0xF015, 0)
    check(f'GFX_STAT[7] ({name}) : FB_SHOW := 1 puis := 0 dans la même trame de la carte : reste 1', rd(cpu.cycles + 50) & 0x80 == 0x80)
# l'image montrée change avec la photo
g = GfxCard(etape=8, p720=False)
cpu = new_cpu(g)
a = [(i * 7 + 3) & 0xFFFF for i in range(9216)]
b = [(i * 11 + 5) & 0xFFFF for i in range(9216)]
put_image(cpu, 0, a)
put_image(cpu, 1, b)
set_mode(cpu, 5, 0x00, 0)
cpu.cycles = 3 * F
put(cpu, 0xF015, 1)
nv = g.next_vblank(cpu.cycles + 40)
sh = lambda t: g.screen(t)
check('image 4 bits : avant le blanking de la carte elle montre encore l\'image 0, après, l\'image 1 (la photo de FB_SHOW)',
      sh(nv - 10) == sh(nv - F // 2) and sh(nv + 10) == sh(nv + F // 2) and sh(nv - 10) != sh(nv + 10) and
      np.array_equal(as_np(sh(nv + 10)), np_expected('480', 5, 0, [], [], b, g.pal)) and np.array_equal(as_np(sh(nv - 10)), np_expected('480', 5, 0, [], [], a, g.pal)))
check('GFX_STAT : les autres bits comme avant (carte prête, 720p, SDRAM prête…), bit 7 seulement en plus',
      (GfxCard(etape=8).stat() ^ GfxCard(etape=7).stat()) == 0x80 and (GfxCard(etape=8, p720=False).stat() ^ GfxCard(etape=7, p720=False).stat()) == 0x80)

# ---------------------------------------------------------------------------------------------------------------------
#  (c) PLAY.IMX et GIF.IMX avec la carte graphique
# ---------------------------------------------------------------------------------------------------------------------
def labels_of(src_text, base='exemples'):
    a = Asm(asmpp.expand(expand_includes(src_text, base)))
    a.assemble()
    return a.labels


def imx_of(src_text, name):
    path = f'build/{name}.asm'
    open(path, 'w', encoding='utf-8').write(src_text)
    return mkimx.build(path)[0]


PLAY_SRC = open('exemples/play.asm', encoding='utf-8').read()
GIF_SRC = open('exemples/gif.asm', encoding='utf-8').read()
NOWAIT_PLAY = PLAY_SRC.replace("BEQ  fr_fe                ; non : rien de plus qu'avant", "B    fr_fe")
NOWAIT_GIF = GIF_SRC.replace("BEQ  lp_sh                ; non : rien de plus qu'avant", "B    lp_sh")
assert NOWAIT_PLAY != PLAY_SRC and NOWAIT_GIF != GIF_SRC
PSYM, GSYM = labels_of(PLAY_SRC), labels_of(GIF_SRC)
PLAY_IMX, _, _ = mkimx.build('exemples/play.asm')
GIF_IMX, _, _ = mkimx.build('exemples/gif.asm')
check('exemples/PLAY.IMX et GIF.IMX = ce que fabrique mkimx.py à partir des sources', open('exemples/PLAY.IMX', 'rb').read() == PLAY_IMX
      and open('exemples/GIF.IMX', 'rb').read() == GIF_IMX)


class Sampler:
    """Regarde ce que la carte graphique MONTRE (l'image 4 bits n° FB_SHOW du dernier blanking de la carte, lue dans SA SDRAM) 8 fois par
    trame. Une image est « complète » si c'est l'une des images du film ; elle ne doit pas changer pendant la trame de la carte."""

    def __init__(self, card, valid, step=F // 8):
        self.card, self.valid, self.step = card, valid, step
        self.nfe = [0]                            # nombre de bascules déjà finies (pour les messages)
        self.next = 0
        self.on = False
        self.samples = []                         # (t, n° de trame de la carte, image affichée 0/1, n° d'image du film ou -1)

    def poll(self, cpu):
        t = cpu.cycles
        if t < self.next:
            return
        self.next = t - t % self.step + self.step
        c = self.card
        if not self.on:
            return
        reg = c.display_state(t)[5]
        if reg[2] & 5 != 5:
            return
        s = reg[5] & 1
        b = array('H', c.sdram_read((c.fb_bank0 + 2 * s) << 13, 9216)).tobytes()
        self.samples.append((t, c._vblanks(t), s, self.valid.get(b, -1), cpu.pc, self.nfe[0]))

    def report(self):
        s = self.samples
        incomplete = sum(1 for x in s if x[3] == -1)
        tears = sum(1 for a, b in zip(s, s[1:]) if a[1] == b[1] and a[3] != b[3])
        seq = []
        for x in s:
            if x[3] >= 0 and (not seq or seq[-1] != x[3]):
                seq.append(x[3])
        return incomplete, tears, seq


def make_card_file(files, img, spc=8, size_mb=40):
    make_image(img, size_mb=size_mb, spc=spc, files=files)
    return im1emu.SDCard.from_image(img)


def drive(card, gfx, cmd, sym, vb_off, imx_dbh, a_names, valid, stop_flips=None, mute_at=None, fast=True, full_compare=(), max_cycles=40 * 25_200_000):
    """Lance `cmd` au moniteur (carte graphique branchée avant le démarrage) et suit le lecteur. a_names : dict d'étiquettes du lecteur
    (wl : attente de VID_FRAME ; fl : début du « montrer » ; gw : début de l'attente de GFX_STAT[7] ; fe : fin de cette attente)."""
    sess = im1emu.Session('monitor_uart.hex', card, gfx=gfx)
    cpu = sess.cpu
    cpu.sd_timing = True
    cpu.uart_rx.extend(cmd.encode() + b'\r')
    start_tx = len(cpu.uart_tx)
    VB = sym['VB']
    A = {k: sym[v] for k, v in a_names.items()}
    smp = Sampler(gfx, valid) if gfx is not None and gfx.present else None
    flips = []                                     # (cycles de l'attente de la carte, GFX_STAT[7] vu à la fin, image demandée = affichée ?)
    t_fl = t_gw = None
    compared = []
    nfe = 0
    t_run = time.time()
    seen = False
    while True:
        pc = cpu.pc
        if fast and pc == A['wl']:                 # attente de VID_FRAME : on avance l'horloge (même résultat, plus vite)
            tgt = cpu.mem[(VB + vb_off['TGT']) & im1emu.MASK]
            vf = cpu.vframe()
            if ((vf - tgt) & 0xFFFF) >= 0x8000:
                need = (tgt - vf) & 0xFFFF
                nxt = im1emu.VFRAME_FIRST + (vf + need - 1) * im1emu.FRAME_CYCLES
                if nxt > cpu.cycles:
                    cpu.cycles = nxt - 11
        if pc == A['gw'] and t_gw is None:
            t_gw = cpu.cycles
        if fast and pc == A['gw'] and gfx is not None and gfx.present and not gfx.mute:
            if gfx.fb_shown(cpu.cycles) != gfx.vreg[5] & 1:     # la carte attend son blanking : on y saute (dans le délai de 3 trames)
                nv = gfx.next_vblank(cpu.cycles)
                if nv - 80 > cpu.cycles:
                    cpu.cycles = nv - 80
        if pc == A['fl']:
            t_fl = cpu.cycles
            if smp is not None:
                smp.on = True
        if pc == A['fe']:
            nfe += 1
            if smp is not None:
                smp.nfe[0] = nfe
            if gfx is not None and gfx.present:
                dbh = cpu.mem[(VB + imx_dbh) & im1emu.MASK]
                flips.append((cpu.cycles - (t_gw if t_gw is not None else cpu.cycles), gfx.fb_shown(cpu.cycles) == gfx.vreg[5] & 1, gfx.fb_shown(cpu.cycles) == dbh,
                              cpu.cycles - (t_fl if t_fl is not None else cpu.cycles)))
                if nfe in full_compare:             # écran complet : carte graphique (480p) = carte CPU
                    t = cpu.cycles
                    compared.append(gfx.screen(t) == gm.cpu_screen(cpu, gm.cpu_frame(t), FONT))
                if mute_at is not None and nfe == mute_at:
                    gfx.mute = True                  # la carte meurt ici
            t_gw = None
            if stop_flips is not None and nfe == stop_flips:
                cpu.uart_rx.append(ord(' '))
        if smp is not None:
            smp.poll(cpu)
        cpu.step()
        if nfe or len(cpu.uart_tx) > start_tx:
            if bytes(cpu.uart_tx).endswith(b'> ') and not cpu.uart_rx and len(cpu.uart_tx) > start_tx + 2:
                break
        if cpu.cycles > max_cycles:
            break
    cpu.audio_update()
    return dict(cpu=cpu, out=bytes(cpu.uart_tx[start_tx:]).decode('utf-8', errors='replace'), flips=flips, smp=smp, compared=compared,
                nfe=nfe, secs=time.time() - t_run)


# ---- le film de synthèse ----
synth = 'build/herite_synth.mp4'
subprocess.run(['ffmpeg', '-v', 'error', '-y', '-f', 'lavfi', '-i', 'testsrc2=size=320x240:rate=30:duration=1.5', '-f', 'lavfi', '-i',
                'sine=frequency=440:beep_factor=4:duration=1.5:sample_rate=44100', '-shortest', '-pix_fmt', 'yuv420p', synth], check=True)
IMV = 'build/HERITE.IMV'
mkimv.build(synth, IMV, quiet=True, couleur_pixel=True, palette_auto=True, double_tampon=True, verifier=True)
hdr, it = mkimv.read_imv(IMV, with_attr=True)
NFR = hdr[7] | hdr[8] << 16
MOVIE = [array('H', scr).tobytes() for scr, _, _ in it]
VALID_P = {b: k for k, b in enumerate(MOVIE)}
VALID_P[bytes(2 * 9216)] = -2                                  # l'image vide (PLAY efface les deux images au départ : « on voit l'image 0, vide »)
check(f'le film de synthèse : {NFR} images 4 bits toutes différentes', len(VALID_P) == NFR + 1 and NFR >= 40, str(len(VALID_P)))
PNAMES = dict(wl='fr_wl', fl='fr_flip', gw='fr_gw', fe='fr_fe')
PVB = dict(TGT=6)
PDBH = -2


def play(gfx, imx=None, **kw):
    card = make_card_file({'PLAY.IMX': imx or PLAY_IMX, 'HERITE.IMV': open(IMV, 'rb').read()}, 'build/herite_play.img')
    return drive(card, gfx, 'run play.imx herite.imv', PSYM, PVB, PDBH, PNAMES, VALID_P, **kw)


def show_play(tag, r, nofull=False):
    inc, tears, seq = r['smp'].report()
    fl = r['flips']
    return inc, tears, seq, fl


print('== (c) PLAY.IMX (double tampon + palette programmable) avec la carte graphique')
RES = {}
for name, kw in (('480p, phase 0', dict(p720=False)), ('720p, phase 0', dict(p720=True)), ('720p, vf_phase 30 000', dict(p720=True, vf_phase=30_000)),
                 ('480p, vf_phase 250 000', dict(p720=False, vf_phase=250_000))):
    g = GfxCard(etape=8, **kw)
    r = play(g, full_compare=(5, 6, 7) if not kw['p720'] and not kw.get('vf_phase') else ())
    RES[name] = r
    inc, tears, seq, fl = show_play(name, r)
    ok_out = f'herite.imv : {NFR} images' in r['out'] and 'coupure(s) du son' in r['out']
    check(f'PLAY + carte ({name}) : {NFR} images dessinées et bilan affiché ({r["out"].strip()[-62:]!r}), {r["secs"]:.0f} s d\'émulation', ok_out and r['nfe'] == NFR, f'{r["nfe"]}')
    check(f'PLAY + carte ({name}) : chaque image montrée par la carte est COMPLÈTE ({len(r["smp"].samples)} observations, 8 par trame quand le programme travaille) et ne change pas pendant la trame',
          inc == 0 and tears == 0 and len(r['smp'].samples) >= 4 * NFR, f'incomplètes {inc} : {[x for x in r["smp"].samples if x[3] == -1][:4]}, changements en cours de trame {tears}')
    check(f'PLAY + carte ({name}) : les images montrées sont celles du film, toutes, dans l\'ordre', seq == list(range(NFR)), str(seq[:10]))
    check(f'PLAY + carte ({name}) : à la fin de l\'attente GFX_STAT[7] = 1, la carte montre l\'image demandée et c\'est celle qu\'on vient de dessiner ({len(fl)} bascules)',
          len(fl) == NFR and all(f[1] and f[2] for f in fl), str([i for i, f in enumerate(fl) if not (f[1] and f[2])][:5]))
    w = [f[0] for f in fl]
    late = int(r['out'].split('images,')[1].split('en retard')[0]) if 'en retard' in r['out'] else -1
    print(f'      (attente de la carte : {min(w) / 25200:.1f} à {max(w) / 25200:.1f} ms ; maximum {max(w) / F:.2f} trame ; images en retard : {late} ; bascule locale + carte : {max(f[3] for f in fl) / 25200:.1f} ms au plus)')
    check(f'PLAY + carte ({name}) : l\'attente de GFX_STAT[7] est bornée (au plus 1 trame + une lecture, bien moins que le délai de 3 trames)', max(w) < F + 5000, str(max(w)))
    if kw.get('p720') is False and not kw.get('vf_phase'):
        check('PLAY + carte (480p) : écran complet de la carte graphique = carte CPU pixel pour pixel à 3 bascules', r['compared'] == [True, True, True], str(r['compared']))

# le pire cas du temps (film de bruit : 5 500 mots par image, tout l'écran change) : l'attente de la carte ne fait perdre aucune image
noise = 'build/herite_noise.mp4'
subprocess.run(['ffmpeg', '-v', 'error', '-y', '-f', 'lavfi', '-i', 'nullsrc=s=256x144:r=30:d=1.5,geq=random(1)*255:random(2)*255:random(3)*255',
                '-f', 'lavfi', '-i', 'sine=frequency=330:duration=1.5:sample_rate=44100', '-shortest', '-pix_fmt', 'yuv420p', noise], check=True)
IMVN = 'build/HERNOISE.IMV'
mkimv.build(noise, IMVN, quiet=True, couleur_pixel=True, palette_auto=True, double_tampon=True, verifier=True)
hn, itn = mkimv.read_imv(IMVN, with_attr=True)
NFN = hn[7] | hn[8] << 16
VALID_N = {array('H', scr).tobytes(): k for k, (scr, _, _) in enumerate(itn)}
VALID_N[bytes(2 * 9216)] = -2
for name, kw in (('480p, phase 0', dict(p720=False)), ('480p, vf_phase 250 000', dict(p720=False, vf_phase=250_000)), ('720p, vf_phase 30 000', dict(p720=True, vf_phase=30_000))):
    g = GfxCard(etape=8, **kw)
    card = make_card_file({'PLAY.IMX': PLAY_IMX, 'HERNOISE.IMV': open(IMVN, 'rb').read()}, 'build/herite_noise.img')
    r = drive(card, g, 'run play.imx hernoise.imv', PSYM, PVB, PDBH, PNAMES, VALID_N)
    inc, tears, seq = r['smp'].report()
    check(f'PLAY + carte, film de bruit = pire cas ({name}) : {NFN} images, 0 en retard, 0 coupure du son, toutes complètes et dans l\'ordre ; attente de la carte {max(f[0] for f in r["flips"]) / 25200:.1f} ms au plus',
          f'hernoise.imv : {NFN} images, 0 en retard, 0 coupure(s) du son' in r['out'] and inc == 0 and tears == 0 and seq == list(range(NFN)), r['out'][-90:] + f' {inc} {tears}')

# sans l'attente (le programme d'avant) : la déchirure est vue, sur une carte dont le balayage tombe avant l'écriture de FB_SHOW
g = GfxCard(etape=8, p720=False)
r = play(g, imx=imx_of(NOWAIT_PLAY, 'play_sansattente'))
inc, tears, seq, fl = show_play('sans attente', r)
check(f'PLAY SANS l\'attente de GFX_STAT[7] (480p) : la déchirure est vue ({inc} images incomplètes, {tears} changements en cours de trame) : le test sait détecter le défaut',
      inc + tears > 0, f'{inc} {tears}')
check('PLAY SANS l\'attente : GFX_STAT[7] valait 0 à la bascule suivante (la carte montrait encore l\'ancienne image)', any(not f[1] or not f[2] for f in fl), '')

# sans carte (ni GfxCard, ni carte absente) : même comportement, quelques cycles de plus par image
base = {}
for name, gfx in (('pas de carte graphique', None), ('GfxCard(present=False)', GfxCard(etape=8, present=False))):
    t = time.time()
    r = play(gfx)
    cpu = r['cpu']
    base[name] = r
    check(f'PLAY sans carte ({name}) : {NFR} images, bilan, aucune image en retard ({r["out"].strip()[-62:]!r})', r['nfe'] == NFR and 'herite.imv : %d images, 0 en retard' % NFR in r['out'], r['out'][-80:])
a_chk = PSYM['fr_gw'] - 8
t_chk = []
card = make_card_file({'PLAY.IMX': PLAY_IMX, 'HERITE.IMV': open(IMV, 'rb').read()}, 'build/herite_play.img')
sess = im1emu.Session('monitor_uart.hex', card)
cpu = sess.cpu
cpu.sd_timing = True
cpu.uart_rx.extend(b'run play.imx herite.imv\r')
t_in = None
n_guard = 0
while len(t_chk) < 5 and n_guard < 400_000_000:
    n_guard += 1
    if cpu.pc == PSYM['fr_wl']:
        tgt = cpu.mem[PSYM['VB'] + 6]
        vf = cpu.vframe()
        if ((vf - tgt) & 0xFFFF) >= 0x8000:
            nxt = im1emu.VFRAME_FIRST + (vf + ((tgt - vf) & 0xFFFF) - 1) * F
            if nxt > cpu.cycles:
                cpu.cycles = nxt - 11
    if cpu.pc == a_chk:
        t_in = cpu.cycles
    if cpu.pc == PSYM['fr_fe'] and t_in is not None:
        t_chk.append(cpu.cycles - t_in)
        t_in = None
    cpu.step()
check(f'sans carte : le test de LINK_STAT[2] ajoute {t_chk[0] if t_chk else "?"} cycles par image ({(t_chk[0] if t_chk else 0) / 25.2:.2f} µs, soit {100 * (t_chk[0] if t_chk else 0) / 840000:.4f} % d\'une image à 30 img/s)',
      bool(t_chk) and len(set(t_chk)) == 1 and t_chk[0] <= 30, str(t_chk))

# la carte disparaît en cours : le programme finit, l'attente est bornée à 3 trames
g = GfxCard(etape=8, p720=False)
r = play(g, mute_at=10)
fl = r['flips']
long_ = [f[0] for f in fl[10:]]
check(f'PLAY, la carte meurt après 10 images (plus d\'ACK) : le programme va jusqu\'au bout ({r["nfe"]} images, bilan affiché), sans blocage',
      r['nfe'] == NFR and f'herite.imv : {NFR} images' in r['out'], r['out'][-100:])
check(f'PLAY, carte morte : chaque attente de GFX_STAT[7] s\'arrête au délai de 3 balayages ({min(long_) / F:.2f} à {max(long_) / F:.2f} trames : le 3e balayage suivant la lecture de VID_FRAME), pas avant (la carte ne répond plus), pas après',
      bool(long_) and 2 * F < min(long_) and max(long_) <= 3 * F + 3000, str((min(long_), max(long_)) if long_ else ''))

# ---- GIF ----
print('== (c) GIF.IMX avec la carte graphique')
frames = []
from PIL import Image, ImageDraw
for k in range(4):
    im = Image.new('RGB', (320, 180), (255, 255, 255))
    d = ImageDraw.Draw(im)
    d.rectangle([40 + 50 * k, 30 + 20 * k, 140 + 50 * k, 100 + 20 * k], fill=(200 + 10 * k, 60 * k, 90))
    d.ellipse([10, 10 + 30 * k, 50, 50 + 30 * k], fill=(20, 20, 20))
    frames.append(im)
frames[0].save('build/herite.gif', save_all=True, append_images=frames[1:], duration=[40, 60, 30, 50], loop=0)
mkgif.convertir('build/herite.gif', 'build/HERITE.IMA', quiet=True, verifier=True)
ima = mkgif.lire_ima('build/HERITE.IMA')
GWORDS = [array('H', mkgif.pack_frame(ima['frames'][k]).tolist()).tobytes() for k in range(ima['n'])]
VALID_G = {b: k for k, b in enumerate(GWORDS)}
check(f'le GIF de synthèse : {ima["n"]} images 4 bits toutes différentes', len(VALID_G) == ima['n'] == 4)
GNAMES = dict(wl='lp_wl', fl='lp_go', gw='lp_gw', fe='lp_sh')
GVB = dict(TGT=7)
GDBH = 9
SHOWS = 12


def gif(gfx, imx=None, **kw):
    card = make_card_file({'GIF.IMX': imx or GIF_IMX, 'HERITE.IMA': open('build/HERITE.IMA', 'rb').read()}, 'build/herite_gif.img')
    return drive(card, gfx, 'run gif.imx herite.ima', GSYM, GVB, GDBH, GNAMES, VALID_G, stop_flips=SHOWS, **kw)


for name, kw in (('480p, phase 0', dict(p720=False)), ('720p, phase 0', dict(p720=True)), ('720p, vf_phase 30 000', dict(p720=True, vf_phase=30_000)),
                 ('480p, vf_phase 250 000', dict(p720=False, vf_phase=250_000))):
    g = GfxCard(etape=8, **kw)
    r = gif(g, full_compare=(5, 6) if not kw['p720'] and not kw.get('vf_phase') else ())
    inc, tears, seq, fl = show_play(name, r)
    check(f'GIF + carte ({name}) : {r["nfe"]} images montrées, arrêt par une touche, bilan ({r["out"].strip()[-52:]!r}), {r["secs"]:.0f} s d\'émulation',
          r['nfe'] == SHOWS and 'herite.ima : %d images' % SHOWS in r['out'], r['out'][-90:])
    check(f'GIF + carte ({name}) : chaque image montrée par la carte est COMPLÈTE et ne change pas pendant la trame ({len(r["smp"].samples)} observations)',
          inc == 0 and tears == 0 and len(r['smp'].samples) > 20, f'incomplètes {inc}, changements en cours de trame {tears}')
    check(f'GIF + carte ({name}) : les images montrées se suivent dans l\'ordre du GIF (en boucle)', all(b == (a + 1) % 4 for a, b in zip(seq, seq[1:])) and len(seq) >= SHOWS - 1, str(seq))
    check(f'GIF + carte ({name}) : à la fin de l\'attente GFX_STAT[7] = 1 et la carte montre l\'image qu\'on vient de copier', len(fl) == SHOWS and all(f[1] and f[2] for f in fl),
          str([i for i, f in enumerate(fl) if not (f[1] and f[2])][:5]))
    check(f'GIF + carte ({name}) : attente de la carte bornée ({max(f[0] for f in fl) / 25200:.1f} ms au plus)', max(f[0] for f in fl) < F + 5000)
    if kw.get('p720') is False and not kw.get('vf_phase'):
        check('GIF + carte (480p) : écran complet de la carte graphique = carte CPU pixel pour pixel à 2 bascules', r['compared'] == [True, True], str(r['compared']))
g = GfxCard(etape=8, p720=False)
r = gif(g, imx=imx_of(NOWAIT_GIF, 'gif_sansattente'))
inc, tears, seq, fl = show_play('sans attente', r)
check(f'GIF SANS l\'attente de GFX_STAT[7] (480p) : la déchirure est vue ({inc} images incomplètes, {tears} changements en cours de trame)', inc + tears > 0, f'{inc} {tears}')
for name, gfx in (('pas de carte graphique', None), ('GfxCard(present=False)', GfxCard(etape=8, present=False))):
    r = gif(gfx)
    check(f'GIF sans carte ({name}) : {SHOWS} images, aucune en retard', r['nfe'] == SHOWS and 'herite.ima : %d images' % SHOWS in r['out'] and '0 en retard' in r['out'], r['out'][-80:])
g = GfxCard(etape=8, p720=False)
r = gif(g, mute_at=4)
fl = r['flips']
long_ = [f[0] for f in fl[4:]]
check(f'GIF, la carte meurt après 4 images : le programme finit ({r["nfe"]} images, bilan), chaque attente s\'arrête à 3 trames ({min(long_) / F:.2f} à {max(long_) / F:.2f})',
      r['nfe'] == SHOWS and 'herite.ima : %d images' % SHOWS in r['out'] and bool(long_) and 2 * F < min(long_) and max(long_) <= 3 * F + 3000, r['out'][-80:])

# ---------------------------------------------------------------------------------------------------------------------
#  (d) les anciens programmes, sans modification
# ---------------------------------------------------------------------------------------------------------------------
print('== (d) moniteur, couleurs, arcenciel, cube, cube_mv, vi : sans modification, écran de la carte (480p) = carte CPU')


def same_screen(tag, cpu, card, extra=''):
    """Écran de la carte graphique = écran de la carte CPU, après deux trames de calme (les registres sont pris au blanking)."""
    t0 = cpu.cycles
    t = t0 + 2 * F + 12_345
    cpu.cycles = t
    a = as_np(card.screen(t))
    b = as_np(gm.cpu_screen(cpu, gm.cpu_frame(t), FONT))
    cpu.cycles = t0
    ok = np.array_equal(a, b)
    check(f'(d) {tag} : écran de la carte graphique = écran de la carte CPU ({len(np.unique(a))} couleurs){extra}', ok, first_diff(a, b) if not ok else '')
    return len(np.unique(a))


def start_prog(src, card):
    data, org, n = mkimx.build(os.path.join('exemples', src))
    words = [int.from_bytes(data[i:i + 2], 'big') for i in range(0, len(data), 2)][1:]
    s = im1emu.Session('monitor_uart.hex', None, gfx=card)
    for i, w in enumerate(words):
        s.cpu.mem[org + i] = w
    return s, org


card = GfxCard(etape=8, p720=False)
s = im1emu.Session('monitor_uart.hex', None, gfx=card)
s.wait_prompt()
s.line('h')
same_screen('moniteur (invite, commandes)', s.cpu, card)
check('(d) moniteur : la carte a reçu tout le texte par le miroir (GFX_CNT = paquets envoyés, aucun perdu)', card.cnt == card.sent and card.flushed == 0 and card.n_mirror > 1000)

card = GfxCard(etape=8, p720=False)
s, org = start_prog('arcenciel.asm', card)
s.cpu.uart_rx.extend(b'g %04X\r' % org)
s.run(lambda: s.cpu.cycles > 6_000_000, 6_000_000)
n = same_screen('arcenciel (Hello, World! en couleurs)', s.cpu, card)
check('(d) arcenciel : plusieurs couleurs d\'arc-en-ciel à l\'écran de la carte', n >= 8, str(n))

card = GfxCard(etape=8, p720=False)
s, org = start_prog('couleurs.asm', card)
cpu = s.cpu
polls = [0]
_io_read = cpu.io_read


def counting_io_read(r):
    if r == 0x00:
        polls[0] += 1
    return _io_read(r)


cpu.io_read = counting_io_read
cpu.uart_rx.extend(b'g %04X\r' % org)
for k in range(3):
    polls[0] = 0
    s.run(lambda: polls[0] >= 300, 30_000_000)
    n = same_screen(f'couleurs, écran {k + 1} sur 3 (couleur par case puis 16 barres puis cadre)', cpu, card, extra=f' ; mode {cpu.gfx_mode}/{cpu.gfx_attr}')
    check(f'(d) couleurs, écran {k + 1} : mode graphique allumé, rien d\'autre que le CPU n\'a écrit', cpu.gfx_mode == 1 and (card.vreg[2] & 1), f'{cpu.gfx_mode} {card.vreg[2]}')
    cpu.kbd.append(0x0004)
s.run(s.at_prompt, 20_000_000)
same_screen('couleurs, retour au moniteur', cpu, card)

for src, label, nimg in (('cube.asm', 'cube', 3), ('cube_mv.asm', 'cube_mv', 3)):
    card = GfxCard(etape=8, p720=False)
    text = asmpp.expand(open(os.path.join('exemples', src), encoding='utf-8').read())
    asm = Asm(text)
    mem = asm.assemble()
    s = im1emu.Session('monitor_uart.hex', None, gfx=card)
    for a, w in mem.items():
        s.cpu.mem[a] = w & 0xFFFF
    cpu = s.cpu
    cpu.uart_byte_cycles = 2190
    cpu.uart_rx.extend(b'g 1000\r')
    waitf = asm.labels.get('waitf')
    seen = 0
    guard = 0
    while seen < nimg and guard < 150_000_000:
        guard += 1
        cpu.step()
        if cpu.pc == waitf:
            seen += 1
            if seen == nimg:
                n = same_screen(f'{label} (cube en fil de fer, image {seen})', cpu, card)
    check(f'(d) {label} : {seen} images calculées avec la carte branchée', seen == nimg, str(seen))
    check(f'(d) {label} : le cube est à l\'écran de la carte (plusieurs couleurs de texte)', n >= 2, str(n))

# vi : lancé depuis la carte SD comme dans test_vi_emu
vi_data, _, _ = mkimx.build('exemples/vi.asm')
make_image('build/herite_vi.img', size_mb=40, spc=1, files={'VI.IMX': vi_data, 'T.TXT': b'Bonjour IM-1\nligne 2\n\nfin\n'})
card = GfxCard(etape=8, p720=False)
sess = im1emu.Session('monitor_uart.hex', im1emu.SDCard.from_image('build/herite_vi.img'), gfx=card)
cpu = sess.cpu
sess.line('fs')
cpu.uart_rx.extend(b'run vi.imx t.txt\r')
sess.run(lambda: not cpu.uart_rx, 60_000_000)
for _ in range(6_000_000):
    cpu.step()
cpu.uart_rx.extend(b'GoXX \x1b')
sess.run(lambda: not cpu.uart_rx, 60_000_000)
for _ in range(2_000_000):
    cpu.step()
n = same_screen('vi (texte, vidéo inverse de la ligne d\'état)', cpu, card)
check('(d) vi : le texte édité est à l\'écran de la carte ("XX" sur la ligne ajoutée)', 'XX' in ''.join(chr(card.vram[y * 80 + x] & 0xFF) for y in range(30) for x in range(80)))

print(f'({time.time() - T0:.0f} s)')
print(f'ECHECS : {fails}')
sys.exit(1 if fails else 0)
