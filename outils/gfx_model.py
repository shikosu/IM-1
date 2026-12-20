#!/usr/bin/env python3
"""gfx_model.py : modèle EXACT de l'image de la carte graphique (rapport 16), pour l'émulateur et pour les bancs RTL.

Une image = liste de lignes, chaque ligne = liste d'entiers RVB 24 bits (0xRRVVBB), seulement l'image ACTIVE.
Ce modèle suit le rapport (§8.1-8.3) ; pour le texte en 480p, il reprend exactement les règles de im1r_video
(im1_ref.v:754-958) et de son banc tb_video_ref (tb_system_ref.v) : c'est la carte CPU qui fait foi.

Étape 2 (ce qui est rendu) :
  - la MIRE (§8.3) : 8 bandes verticales de largeur (largeur active) / 8 : blanc, jaune, cyan, vert, magenta, rouge, bleu,
    noir (composantes 0x00 ou 0xFF) et un cadre blanc d'un pixel sur le bord de l'image active ;
  - le TEXTE 80 × 30 hérité (§8.2) : mot de VRAM = {fond[15:12], encre[11:8], caractère[7:0]}, case n° rangée × 80 + colonne,
    police 8 × 16 (bit 7 = pixel de gauche), pixel allumé → encre, sinon fond ; curseur = soulignement de la case
    CURSOR_POS si CURSOR_CTRL[0] = 1, et seulement si le bit 5 du compteur d'images vaut 1 quand CURSOR_CTRL[1] = 1
    (clignotant) ; palette CGA, ou palette programmable (quartets doublés) si VID_MODE[3] = 1.
      480p : cases de 8 × 16, lignes 14 et 15 pour le curseur (identique à la carte CPU) ;
      720p : cases de 16 × 24 ; pixel de police doublé en horizontal ; la ligne k (0 … 23) de la case vaut
             police[⌊2k/3⌋] OU police[⌊(2k+1)/3⌋] ; curseur sur les k où ⌊(2k+1)/3⌋ ≥ 14 (k = 21, 22, 23).
  - du NOIR pour ce qui viendra plus tard : image F16 SANS SDRAM fournie (étapes 2-3), modes graphiques hérités
    (VID_MODE[0] = 1, étape 8), GFX_DISP[1:0] = 3 (valeur non définie par le rapport) — comme le RTL de l'étape 2.
Étape 4 (§7.2, §8.2, §8.4) : l'IMAGE F16 (GFX_DISP[1:0] = 1) = surface (base, w, h) de la SDRAM, un mot de 16 bits = un pixel RGB565
  ([15:11] R, [10:5] V, [4:0] B) à base + y × w + x (adresses A16 sur 22 bits, retour à 0 après 0x3FFFFF ; w est PRIS PAIR : le bit 0
  de DISP_W est ignoré, c'est aussi le pas d'une ligne) ; conversion vers 8 bits R8 = {R5, R5[4:2]}, V8 = {V6, V6[5:4]},
  B8 = {B5, B5[4:2]} ; affichée ×1 ou ×2 (GFX_DISP[2]), CENTRÉE dans l'image active (x0 = (largeur - w × s) / 2, y0 = (hauteur - h × s) / 2,
  division entière), NOIR hors de l'image (720p : 640×360 ×2 ou 1 280×720 ×1 = plein écran ; 480p : 640×480 ×1 ou 320×240 ×2).
  Une image plus grande que l'écran est COUPÉE à droite et en bas (on voit son coin haut gauche, pas de centrage négatif) ; w < 2 ou
  h = 0 : rien (noir). Ces deux règles sont celles de gfx/video_gfx.v (le rapport ne les dit pas : [À VÉRIFIER] avec Téo).
  GFX_DISP[3] = 1 : le TEXTE hérité (VID_MODE[0] = 0) est dessiné PAR-DESSUS l'IMAGE F16 : un pixel allumé du texte (glyphe ou curseur)
  prend la couleur d'encre de sa case, les autres pixels (le fond du texte) restent ceux de l'image. Avec la couche 0 le texte est
  déjà là (bit 3 sans effet) ; avec la mire (2) et la couche 3 (noir) le bit 3 est sans effet aussi (comme le RTL : le rapport ne dit
  rien de ces cas). La mire forcée (bus en reset) n'a pas de texte par-dessus.
Formats : '720' (1280 × 720), '480' (640 × 480), 'petit' = SIM_PETIT (160 × 90, bancs seulement : la géométrie du texte
est celle du format de base, `base`, coupée à 160 × 90 ; la mire prend des bandes de 20 pixels).

Fichiers d'image pour les bancs : write_ppm / read_ppm (PPM binaire P6), write_rgbhex / read_rgbhex (un pixel par ligne
en hexadécimal 6 chiffres, ce qu'écrit un banc Verilog avec $fwrite("%06x\\n", dbg_rgb) sur les pixels où dbg_de = 1),
diff_images (nombre de pixels différents et le premier).

Étape 6 (§10.3, §11) : TRI_2D, triangle en coordonnées d'écran, dans la classe Moteur(mem, tri_2d=True) (règles R11-R20 de sa docstring) :
  rejets (D = 0, face arrière), setup S12.4, règle haut-gauche, Z 16 bits et Gouraud 8.16, test Z, SET_STATE. Fonctions : tri_preparer
  (§11.2-§11.3), tri_2d_mots (les 13 mots), triangles_aleatoires et liste_triangles (listes de commandes pour les bancs du RTL).

Ligne de commande :
    python3 outils/gfx_model.py mire 720 sortie.ppm            (720 | 480 | petit)
    python3 outils/gfx_model.py compare a.ppm b.ppm            (aussi .hex : python3 … compare a.hex b.ppm 1280 720)
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)

FORMATS = {'720': (1280, 720), '480': (640, 480), 'petit': (160, 90)}
CGA24 = [0x000000, 0x0000AA, 0x00AA00, 0x00AAAA, 0xAA0000, 0xAA00AA, 0xAA5500, 0xAAAAAA,
         0x555555, 0x5555FF, 0x55FF55, 0x55FFFF, 0xFF5555, 0xFF55FF, 0xFFFF55, 0xFFFFFF]   # rapport 04 §5
CGA12 = [0x000, 0x00A, 0x0A0, 0x0AA, 0xA00, 0xA0A, 0xA50, 0xAAA, 0x555, 0x55F, 0x5F5, 0x5FF, 0xF55, 0xF5F, 0xFF5, 0xFFF]
# Balayages (§8.1) : (actif H, total H, actif V, total V, 1re ligne de la synchro V)
SCANS = {'720': (1280, 1650, 720, 750, 725), '480': (640, 800, 480, 525, 490), 'petit': (160, 200, 90, 100, 93)}
FRAME_CYCLES = 420_000          # une trame = 1/60 s = 420 000 cycles du CPU (25,2 MHz), en 720p comme en 480p

_font_cache = {}


def load_font(path=None):
    """Police 8 × 16 : 4 096 octets (caractère × 16 + ligne), lue dans font_ref.hex ($readmemh : un octet hexa par ligne)."""
    path = path or os.path.join(ROOT, 'font_ref.hex')
    if path not in _font_cache:
        font = [0] * 4096
        a = 0
        for line in open(path, encoding='ascii', errors='replace'):
            t = line.split('//', 1)[0].strip()
            for tok in t.split():
                if tok.startswith('@'):
                    a = int(tok[1:], 16)
                else:
                    font[a] = int(tok, 16) & 0xFF
                    a += 1
        _font_cache[path] = font
    return _font_cache[path]


def scan_times(fmt):
    """(cycle du début du blanking vertical, cycle du début de la synchro V) dans une trame, en cycles du CPU."""
    _, _, v_act, v_tot, vs_deb = SCANS[fmt]
    return FRAME_CYCLES * v_act // v_tot, FRAME_CYCLES * vs_deb // v_tot


def palette24(pal_en=0, pal=None):
    """Les 16 couleurs en RVB 24 bits : CGA, ou palette programmable (12 bits {R, V, B}, chaque quartet doublé)."""
    if not pal_en:
        return list(CGA24)
    return [(((c >> 8) & 15) * 0x11 << 16) | (((c >> 4) & 15) * 0x11 << 8) | ((c & 15) * 0x11) for c in pal]


# ---------------------------------------------------------------------------------------------------------------------
#  La mire (§8.3)
# ---------------------------------------------------------------------------------------------------------------------
def mire(fmt='720'):
    w, h = FORMATS[fmt]
    bw = w // 8
    bands = []
    for b in range(8):                                    # b = 0 blanc … 7 noir : R = /b[1], V = /b[2], B = /b[0]
        bands.append((0 if b & 2 else 0xFF0000) | (0 if b & 4 else 0x00FF00) | (0 if b & 1 else 0x0000FF))
    mid = [0xFFFFFF] + [bands[min(x // bw, 7)] for x in range(1, w - 1)] + [0xFFFFFF]
    top = [0xFFFFFF] * w
    return [list(top)] + [list(mid) for _ in range(h - 2)] + [list(top)]


# ---------------------------------------------------------------------------------------------------------------------
#  Le texte 80 × 30 (§8.2)
# ---------------------------------------------------------------------------------------------------------------------
def text_line_rows(k720):
    """720p : lignes de police (⌊2k/3⌋, ⌊(2k+1)/3⌋) de la ligne de sortie k (0 … 23) d'une case."""
    return (2 * k720) // 3, (2 * k720 + 1) // 3


def text(fmt, vram, cursor_pos, cursor_ctrl, frame, font=None, pal_en=0, pal=None, base=None, overlay=False):
    """Texte 80 × 30. fmt '720' | '480' | 'petit' ; base = géométrie du texte en 'petit' ('720' par défaut).
    vram : au moins 2 400 mots ; frame : compteur d'images (seul son bit 5 compte : clignotement).
    overlay = True (texte PAR-DESSUS, §8.2) : les pixels éteints (fond du texte) valent None = transparents."""
    font = font or load_font()
    geo = (base or '720') if fmt == 'petit' else fmt
    w, h = FORMATS[fmt]
    colors = palette24(pal_en, pal)
    cur_on = (cursor_ctrl & 1) and (not (cursor_ctrl & 2) or (frame >> 5) & 1)
    big = geo == '720'
    cw, ch = (16, 24) if big else (8, 16)
    cache = {}
    rows = []
    for y in range(h):
        row_i, k = divmod(y, ch)
        if big:
            la, lb = text_line_rows(k)
            in_cur = lb >= 14
        else:
            la = lb = k
            in_cur = k >= 14
        out = []
        for col in range(min(80, (w + cw - 1) // cw)):
            idx = row_i * 80 + col
            wd = vram[idx] if idx < len(vram) else 0
            c = wd & 0xFF
            bits = font[c * 16 + la] | font[c * 16 + lb]
            if cur_on and in_cur and idx == cursor_pos:
                bits = 0xFF
            key = (bits, wd >> 8)
            seg = cache.get(key)
            if seg is None:
                fg, bg = colors[(wd >> 8) & 15], colors[(wd >> 12) & 15]
                seg = [fg if (bits >> (7 - px)) & 1 else (None if overlay else bg) for px in range(8)]
                if big:
                    seg = [p for p in seg for _ in (0, 1)]       # chaque pixel de police doublé en horizontal
                cache[key] = seg
            out.extend(seg)
        rows.append(out[:w])
    return rows


def black(fmt):
    w, h = FORMATS[fmt]
    return [[0] * w for _ in range(h)]


def screen(fmt, disp, vreg, vram, pal, frame, font=None, mire_force=False, base=None, img=None):
    """L'image active de la carte graphique.
    disp : GFX_DISP ; vreg : 8 registres 0xF010-0xF017 (CURSOR_POS, CURSOR_CTRL, VID_MODE, VID_COLORS, -, FB_SHOW, PAL_ADDR,
    PAL_DATA) ; pal : 16 entrées de 12 bits ; frame : compteur d'images de la carte ; mire_force : bus en reset ;
    img : (mem, base, w, h) = la surface F16 de la SDRAM (étape 4, voir f16_layer) ou None (étapes 2-3 : couche F16 noire)."""
    if mire_force:
        return mire(fmt)
    layer = disp & 3
    txt_ok = not vreg[2] & 1                              # le texte hérité n'existe qu'en mode texte (VID_MODE[0] = 0)
    kw = dict(pal_en=(vreg[2] >> 3) & 1, pal=pal, base=base)
    if layer == 0:
        if txt_ok:
            return text(fmt, vram, vreg[0], vreg[1], frame, font, **kw)
        return black(fmt)                                 # graphique hérité (étape 8)
    if layer == 2:
        under = mire(fmt)
    elif layer == 1 and img is not None:
        under = f16_layer(fmt, img[0], img[1], img[2], img[3], (disp >> 2) & 1)
    else:
        under = black(fmt)                                # F16 sans SDRAM (étapes 2-3), GFX_DISP = 3
    if disp & 8 and txt_ok and layer == 1:
        return overlay(under, text(fmt, vram, vreg[0], vreg[1], frame, font, overlay=True, **kw))
    return under


def overlay(under, top):
    """Texte par-dessus : top[y][x] = None (transparent) ou une couleur ; les autres pixels sont ceux de `under`."""
    return [[t if t is not None else u for t, u in zip(tr, ur)] for tr, ur in zip(top, under)]


# ---------------------------------------------------------------------------------------------------------------------
#  L'image F16 (§7.2, §8.2)
# ---------------------------------------------------------------------------------------------------------------------
A16_MASK = (1 << 22) - 1
_lut = []


def f16_rgb(w):
    """Un mot RGB565 -> RVB 24 bits : R8 = {R5, R5[4:2]}, V8 = {V6, V6[5:4]}, B8 = {B5, B5[4:2]} (§7.2)."""
    r, g, b = (w >> 11) & 31, (w >> 5) & 63, w & 31
    return (((r << 3) | (r >> 2)) << 16) | (((g << 2) | (g >> 4)) << 8) | ((b << 3) | (b >> 2))


def rgb_f16(p):
    """RVB 24 bits -> le mot RGB565 le plus proche (arrondi au plus proche sur 5, 6 et 5 bits)."""
    r, g, b = (p >> 16) & 255, (p >> 8) & 255, p & 255
    return ((r * 31 + 127) // 255) << 11 | ((g * 63 + 127) // 255) << 5 | ((b * 31 + 127) // 255)


def f16_words(mem, a, n):
    """n mots de 16 bits de la SDRAM à partir de l'adresse A16 `a` : mem = fonction (a, n) -> liste, ou séquence indexable par A16."""
    a &= A16_MASK
    if callable(mem):
        return mem(a, n)
    return [mem[(a + i) & A16_MASK] for i in range(n)]


def f16_layer(fmt, mem, base, w, h, x2=0):
    """La couche image F16 (GFX_DISP[1:0] = 1) : surface (base, w, h) de la SDRAM, ×1 ou ×2, centrée, noir autour ; coupée à droite et
    en bas si elle dépasse l'écran ; w pris pair (bit 0 ignoré)."""
    if not _lut:
        _lut.extend(f16_rgb(i) for i in range(65536))
    lut = _lut
    W, H = FORMATS[fmt]
    s = 2 if x2 else 1
    w &= ~1
    if w < 2 or h < 1:
        return black(fmt)
    sw, sh = min(w, W // s), min(h, H // s)               # pixels de l'image montrés (le pas d'une ligne reste w)
    dw, dh = sw * s, sh * s
    x0, y0 = (W - dw) // 2, (H - dh) // 2
    rows = []
    last = None
    for y in range(H):
        sy = y - y0
        if not 0 <= sy < dh:
            rows.append([0] * W)
            continue
        if s == 2 and sy & 1 and last is not None:
            rows.append(list(last))                       # 2e ligne de sortie d'une ligne de l'image (×2)
            continue
        px = [lut[v] for v in f16_words(mem, base + (sy // s) * w, sw)]
        if s == 2:
            px = [p for p in px for _ in (0, 1)]
        row = [0] * W
        row[x0:x0 + dw] = px
        rows.append(row)
        last = row
    return rows


def cpu_screen(cpu, frame=None, font=None):
    """Écran 640 × 480 de la CARTE CPU (mode texte) calculé avec les mêmes règles, à partir de l'état de l'émulateur
    (VRAM et registres locaux) ; frame : compteur d'images de la carte CPU (défaut : celui du balayage émulé, + 1 au début
    de chaque synchro V, ligne 490). Mode graphique : None (l'émulateur a screen_colors / screen_colors4)."""
    if cpu.gfx_mode:
        return None
    if frame is None:
        frame = cpu_frame(cpu.cycles)
    return text('480', cpu.vram, cpu.cursor, cpu.cursor_ctrl, frame, font, pal_en=cpu.pal_en, pal=cpu.pal)


def cpu_frame(cycles):
    """Compteur d'images de im1r_video (registre `frame`, 6 bits) : + 1 au début de la synchro V (ligne 490)."""
    vs = scan_times('480')[1]
    return 0 if cycles < vs else ((cycles - vs) // FRAME_CYCLES + 1) & 63


# ---------------------------------------------------------------------------------------------------------------------
#  Fichiers d'image
# ---------------------------------------------------------------------------------------------------------------------
def write_ppm(path, rows):
    h, w = len(rows), len(rows[0])
    data = bytearray(b'P6\n%d %d\n255\n' % (w, h))
    for r in rows:
        for p in r:
            data += bytes(((p >> 16) & 255, (p >> 8) & 255, p & 255))
    open(path, 'wb').write(bytes(data))


def write_png(path, rows):
    """PNG RVB 8 bits (sans pillow : zlib seul) : pour regarder l'écran de la carte."""
    import zlib, struct
    h, w = len(rows), len(rows[0])
    raw = bytearray()
    for r in rows:
        raw.append(0)
        for p in r:
            raw += bytes(((p >> 16) & 255, (p >> 8) & 255, p & 255))
    def chunk(t, d):
        c = struct.pack('>I', len(d)) + t + d
        return c + struct.pack('>I', zlib.crc32(t + d) & 0xFFFFFFFF)
    open(path, 'wb').write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0))
                           + chunk(b'IDAT', zlib.compress(bytes(raw), 6)) + chunk(b'IEND', b''))


def read_ppm(path):
    data = open(path, 'rb').read()
    tok, i = [], 0
    while len(tok) < 4:                                   # P6, largeur, hauteur, 255 (commentaires # permis)
        while data[i:i + 1].isspace():
            i += 1
        if data[i:i + 1] == b'#':
            while data[i:i + 1] not in (b'\n', b''):
                i += 1
            continue
        j = i
        while not data[j:j + 1].isspace():
            j += 1
        tok.append(data[i:j])
        i = j
    i += 1
    if tok[0] != b'P6' or tok[3] != b'255':
        raise ValueError(f'{path} : seul le PPM binaire P6 en 8 bits est lu')
    w, h = int(tok[1]), int(tok[2])
    px = data[i:i + 3 * w * h]
    return [[(px[3 * (y * w + x)] << 16) | (px[3 * (y * w + x) + 1] << 8) | px[3 * (y * w + x) + 2] for x in range(w)]
            for y in range(h)]


def write_rgbhex(path, rows):
    with open(path, 'w') as f:
        for r in rows:
            f.write(''.join(f'{p:06x}\n' for p in r))


def read_rgbhex(path, w, h):
    vals = [int(t, 16) for t in open(path).read().split() if not t.startswith('//')]
    if len(vals) < w * h:
        raise ValueError(f'{path} : {len(vals)} pixels au lieu de {w * h}')
    return [vals[y * w:(y + 1) * w] for y in range(h)]


def diff_images(a, b):
    """(nombre de pixels différents, premier écart (x, y, a, b) ou None). Tailles différentes : (-1, (largeurs, hauteurs))."""
    if len(a) != len(b) or (a and len(a[0]) != len(b[0])):
        return -1, ((len(a[0]) if a else 0, len(b[0]) if b else 0), (len(a), len(b)))
    n, first = 0, None
    for y, (ra, rb) in enumerate(zip(a, b)):
        if ra != rb:
            for x, (pa, pb) in enumerate(zip(ra, rb)):
                if pa != pb:
                    n += 1
                    if first is None:
                        first = (x, y, pa, pb)
    return n, first


# =====================================================================================================================
#  Étape 5 : le MOTEUR 2D (rapport 16 §10.1, §10.2, §10.3) : modèle de référence EXACT, d'après le rapport seul.
# =====================================================================================================================
A16_MASK = 0x3FFFFF             # adresses de mots de 16 bits sur 22 bits (§7.1) : retour à 0 après 0x3FFFFF
BLOC_PAGE = 128                 # mots de 16 bits d'une rafale du moteur : 64 mots de 32 bits au plus (mesure du RTL) ; 512 = une page, donc une rafale ne sort pas de sa page
# longueur FIXE (en-tête compris) de chaque code (§10.2 et §10.3)
LONGUEURS = {0x00: 1, 0x01: 5, 0x02: 3, 0x03: 6, 0x04: 6, 0x05: 7, 0x06: 2, 0x07: 3, 0x08: 1, 0x09: 2,
             0x10: 13, 0x11: 13, 0x12: 6, 0x13: 5, 0x14: 2}
CODES_3D = (0x10, 0x11, 0x12, 0x13, 0x14)
C_NOP, C_SET_TARGET, C_CLEAR, C_FILL_RECT, C_LINE, C_BLIT, C_SET_KEY, C_SWAP, C_WAIT_VBL, C_SET_STATE = range(10)
C_TRI_2D = 0x10

try:
    import numpy as _np
except ImportError:             # le modèle marche sans numpy (listes) ; avec numpy il est plus rapide sur un tableau numpy
    _np = None


def _s16(v):
    v &= 0xFFFF
    return v - 0x10000 if v & 0x8000 else v


class Moteur:
    """Modèle de référence du moteur 2D de la carte graphique (étape 5).

    mem : tableau modifiable de 4 194 304 mots de 16 bits (adresses A16, §7.1), modifié SUR PLACE : un tableau numpy uint16,
          une liste, ou tout objet qui accepte mem[i], mem[i] = v, mem[a:b] (rend une suite de mots) et mem[a:b] = liste.
    execute(words) : liste de mots de 16 bits de commandes (ce qu'on écrit dans GFX_CMD, §10.1). L'état (cibles, KEY, mot d'état)
          PERSISTE d'un appel à l'autre. Une commande dont les mots ne sont pas tous arrivés (fin de liste) attend les suivants :
          ils sont gardés dans `pendant` (comme la FIFO de commandes du matériel).
    compteurs = {'cerr': commandes inconnues sautées (GFX_CERR), 'pix': mots de pixels écrits (couleur ET Z ; pas divisé par 256)}
    swaps = [(base, attend), …] dans l'ordre des SWAP rencontrés ; base = adresse A16 (bits 21-16 de base_h, bit 0 de base_l forcé
          à 0), attend = bit 0 de l'en-tête (1 : le moteur attend l'échange) ; vbl = nombre de WAIT_VBL rencontrés.
    acces = {'rafales', 'mots', 'pas'} : cumul de ce que le moteur demande à la SDRAM (rafales de page, mots de pixels transférés,
          pas de Bresenham) : sert seulement à ESTIMER le temps dans outils/gfx_card.py ; n'a aucun effet sur l'image.

    Règles du rapport : coordonnées 16 bits signées ; tout est découpé à la cible couleur (0 ≤ x < W, 0 ≤ y < H) ; adresse d'un pixel
    = base + y × W + x (§7.2) ; LINE = Bresenham exact de outils/test_cube_emu_model.py:7-21 ; BLIT : un pixel n'est copié que si
    sa source ET sa destination sont dans leurs surfaces, résultat « comme si toute la source était lue avant d'écrire », transparence
    p[0] = 1 avec KEY ; CLEAR p[0] = couleur, p[1] = Z (le plan Z a la largeur et la hauteur de la cible couleur) ; SET_TARGET : 5 mots
    toujours, p[1:0] = 0 cible couleur, 1 plan Z (W et H ignorés), 2 source ; valeurs au reset (§6.2) : état 0x0003, KEY = 0.
    Codes 0x10-0x14 (3D) : SAUTÉS avec leur longueur complète du §10.3 (13, 13, 6, 5, 2 mots), sans effet ni cerr (décision de
    l'étape 5) ; tout autre code inconnu : l'en-tête seul est sauté, cerr + 1.

    RÈGLES CHOISIES QUE LE RAPPORT N'ÉCRIT PAS (les plus simples) :
      R1  Au reset les trois surfaces (cible couleur, source) valent (base 0, W = 0, H = 0) et le plan Z a la base 0 : tant qu'aucun
          SET_TARGET n'est venu, rien ne se dessine (cible vide).
      R2  SET_TARGET : base = ((base_h & 0x3F) << 16) | base_l avec le bit 0 forcé à 0 (« les bases sont paires », comme DISP_BASE_L) ;
          W et H = les mots tels quels, non signés 0-65 535, SANS forçage (une largeur impaire est hors contrat §7.2, jamais générée
          par liste_aleatoire). p[1:0] = 3 : les 4 mots sont lus, aucun effet. Les bits p[7:2] sont ignorés partout.
      R3  Les calculs sont EXACTS (pas de repli sur 16 bits) : x + w, y + h, sy + j… sont faits sur des entiers sans limite ; c'est
          le découpage à la cible qui borne tout (matériel : 17-18 bits signés suffisent).
      R4  Les commandes 2D n'écrivent QUE la couleur (et le plan Z pour CLEAR p[1]) : elles ignorent SET_STATE et ne testent pas Z.
          SET_STATE garde juste le mot (attribut `etat`).
      R5  CLEAR avec p[1:0] = 0 : rien (les 3 mots sont consommés). Cible vide (W × H = 0) : rien. CLEAR remplit au plus 2^22 mots
          par plan (W × H plafonné à 4 194 304 : la mémoire entière, comme le RTL) ; GFX_PIX compte ce nombre.
      R6  GFX_PIX compte chaque MOT de mémoire écrit : CLEAR p = 3 sur 640 × 360 compte 2 × 230 400. Un pixel de BLIT transparent
          (= KEY) n'est pas écrit donc pas compté ; un pixel écrit deux fois par deux commandes est compté deux fois.
      R7  BLIT : la source est TOUJOURS lue en entier avant la 1re écriture (même surface ou non). Deux surfaces différentes qui se
          recouvrent en mémoire restent « non définies » pour le matériel (liste_aleatoire ne les produit pas). Avec p[0] = 1 un
          pixel source = KEY est sauté (comparaison sur les 16 bits).
      R8  SWAP : n'a aucun effet sur la mémoire ; il est seulement noté dans `swaps`. WAIT_VBL : seulement compté dans `vbl`.
      R9  Une adresse dépasse 0x3FFFFF : elle revient à 0 (comme l'image F16, §7.2).
      R10 Le dernier mot d'une liste incomplète reste dans `pendant` (voir plus haut), il ne provoque pas d'erreur.

    ÉTAPE 6 : TRI_2D (0x10, §10.3, §11) n'est exécuté que si Moteur(mem, tri_2d=True) (défaut False : les codes 3D sont alors sautés
    avec leur longueur, comme à l'étape 5, et tout le comportement 2D ci-dessus reste IDENTIQUE, compteurs et `acces` compris ;
    GfxCard(etape >= 6) demande tri_2d=True). Avec tri_2d=True : compteurs['rej'] = triangles rejetés (GFX_REJ, §11.2) ; acces gagne
    'tri' (triangles dessinés au sens de « setup fait » : non rejetés, boîte non vide), 'tri_court' (rejetés ou boîte vide : arrêtés
    juste après le calcul de D) et 'boite' (pixels testés = surface de la boîte découpée) pour l'estimation du temps de gfx_card.py.
    Le plan Z est la surface SET_TARGET p = 1 : même largeur et même hauteur que la cible couleur (§10.2, §7.2) ; adresse du Z du pixel
    (px, py) = zbase + py × W + px. Les mots de TRI_2D sont, dans l'ordre : x0 y0 z0 c0 x1 y1 z1 c1 x2 y2 z2 c2 (§10.3 : « 3 × (x, y, z,
    couleur) ») ; x, y = entiers 16 bits SIGNÉS en S12.4 (1/16 de pixel), z = 16 bits non signé, c = RGB565.
    RÈGLES CHOISIES QUE LE RAPPORT N'ÉCRIT PAS pour TRI_2D (R11-R20) :
      R11 « Hors format S12.4 » (§11.2) ne peut pas arriver pour TRI_2D : les x, y sont des entiers 16 bits signés, donc toujours dans
          [−32 768, 32 767]. Seuls D = 0 et « D < 0 avec faces arrière » rejettent un TRI_2D (un seul rejet par triangle, GFX_REJ + 1).
      R12 Boîte vide après découpage (triangle entièrement hors cible, ou cible W = 0 / H = 0, ou boîte plus étroite qu'un pixel et
          sans centre dedans : px_min > px_max ou py_min > py_max) : ce n'est PAS un rejet (§11.2 : « pas de rejet »), rien n'est lu ni écrit.
      R13 SET_STATE : [0] test Z, [1] écriture Z, [2] Gouraud, [3] faces arrière. Test Z inactif : le pixel « passe » toujours (la couleur
          est écrite) ; l'écriture Z (bit 1) est indépendante du test : Z écrit même sans test. Test Z actif : lecture du Z du pixel,
          passe si z_pixel > Z_tampon strictement (§11.4) ; la couleur et (si bit 1) le Z ne sont écrits que s'il passe.
      R14 Ombrage plat (bit 2 = 0) : couleur écrite = c0 telle quelle (après l'échange éventuel des sommets 1 et 2), 16 bits, sans passer par
          R8/V8/B8 (la conversion 565 → 8 bits → 565 est l'identité, §7.2 + §11.3, donc c'est la même chose). Gouraud : R8, V8, B8 tirés de
          c_i par recopie des bits de poids fort (R8 = {R5, R5[4:2]}, V8 = {V6, V6[5:4]}, B8 = {B5, B5[4:2]}, §7.2), interpolés comme z.
      R15 L'échange des sommets 1 et 2 (D < 0, faces arrière inactives) emporte TOUT le sommet : x, y, z ET couleur.
      R16 GFX_PIX (compteur 'pix') compte, comme R6, chaque MOT écrit : 1 pour la couleur de chaque pixel écrit + 1 pour son Z si le
          Z est écrit. Un TRI_2D rejeté ou de boîte vide ne compte rien.
      R17 Si le plan Z et le plan couleur se recouvrent en mémoire (adresses de [base, base + W × H) et [zbase, zbase + W × H) qui se
          croisent, y compris plan Z = plan couleur), le résultat n'est pas défini pour le matériel (il lit des travées de Z avant d'écrire).
          Le modèle applique alors l'ordre « lecture Z, écriture couleur, écriture Z » pixel par pixel (voie lente). Les générateurs ne le font pas.
      R18 Les produits et sommes sont EXACTS (entiers Python) ; seuls les wrap48 du §11.3 s'appliquent. Ordres de grandeur utiles au RTL
          [À VÉRIFIER au banc] : D sur 35 bits signés ; E_i sur 36 à 40 bits selon W, H ; numérateur des gradients 16·65 536·(…) sur
          55 bits signés, quotient ramené à 48 bits (wrap48).
      R19 Adresses qui dépassent 0x3FFFFF : retour à 0 (R9), pour la couleur comme pour Z.
      R20 Ordre des écritures dans un triangle : sans importance (aucun pixel n'est visité deux fois, §11.3) ; seule la voie lente
          (R17) l'impose. `rapide` (attribut) = voie numpy ligne par ligne, même résultat que la voie lente `_tri_lent` (testé).
    """

    def __init__(self, mem, tri_2d=False):
        self.mem = mem
        self.tri_2d = tri_2d
        self.rapide = _np is not None
        self.reset()

    def reset(self):
        """Valeurs du reset du bus (§6.2) : état 0x0003, KEY = 0, surfaces vides (R1), compteurs à 0."""
        self.cible = (0, 0, 0)          # (base, W, H) de la cible couleur
        self.source = (0, 0, 0)         # surface source des BLIT
        self.zbase = 0                  # base du plan Z (largeur et hauteur : celles de la cible couleur)
        self.key = 0
        self.etat = 0x0003
        self.compteurs = {'cerr': 0, 'pix': 0}
        self.swaps = []
        self.vbl = 0
        self.acces = {'rafales': 0, 'mots': 0, 'pas': 0}
        if self.tri_2d:                 # étape 6 : seulement si TRI_2D est exécuté (sinon les dictionnaires restent ceux de l'étape 5)
            self.compteurs['rej'] = 0
            self.acces.update({'tri': 0, 'tri_court': 0, 'boite': 0})
        self.pendant = []

    # ---- accès à la mémoire (par suites de mots consécutifs, avec retour à 0 après 0x3FFFFF) ----
    def _lire(self, a, n):
        a &= A16_MASK
        m = self.mem
        if a + n <= A16_MASK + 1:
            r = m[a:a + n]
            return r.tolist() if hasattr(r, 'tolist') else [int(v) for v in r]
        k = A16_MASK + 1 - a
        return self._lire(a, k) + self._lire(0, n - k)

    def _ecrire(self, a, vals):
        """vals : un entier (répété) n fois, ou (n, entier) → voir _remplir ; ici : liste de mots."""
        a &= A16_MASK
        n = len(vals)
        if a + n <= A16_MASK + 1:
            self.mem[a:a + n] = vals if _np is None or not isinstance(self.mem, _np.ndarray) else _np.asarray(vals, dtype=_np.uint16)
        else:
            k = A16_MASK + 1 - a
            self._ecrire(a, vals[:k])
            self._ecrire(0, vals[k:])

    def _remplir(self, a, n, v):
        a &= A16_MASK
        if a + n <= A16_MASK + 1:
            if _np is not None and isinstance(self.mem, _np.ndarray):
                self.mem[a:a + n] = v
            else:
                self.mem[a:a + n] = [v] * n
        else:
            k = A16_MASK + 1 - a
            self._remplir(a, k, v)
            self._remplir(0, n - k, v)

    def _rafales(self, a, n):
        """Rafales de page demandées pour n mots consécutifs à partir de a (compte pour l'estimation du temps)."""
        a &= A16_MASK
        self.acces['rafales'] += ((a + n - 1) // BLOC_PAGE) - (a // BLOC_PAGE) + 1
        self.acces['mots'] += n

    # ---- l'exécution ----
    def execute(self, words):
        buf = self.pendant
        buf.extend(int(w) & 0xFFFF for w in words)
        i = 0
        while i < len(buf):
            h = buf[i]
            code, p = h >> 8, h & 0xFF
            n = LONGUEURS.get(code)
            if n is None:                       # code inconnu : l'en-tête seul est sauté
                self.compteurs['cerr'] += 1
                i += 1
                continue
            if i + n > len(buf):                # commande incomplète : on attend la suite
                break
            if code not in CODES_3D or (self.tri_2d and code == C_TRI_2D):
                self._cmd(code, p, buf[i + 1:i + n])
            i += n
        del buf[:i]

    def _cmd(self, code, p, a):
        if code == C_SET_TARGET:
            base = (((a[0] & 0x3F) << 16) | a[1]) & ~1
            sel = p & 3
            if sel == 0:
                self.cible = (base, a[2], a[3])
            elif sel == 1:
                self.zbase = base
            elif sel == 2:
                self.source = (base, a[2], a[3])
        elif code == C_CLEAR:
            base, w, h = self.cible
            n = min(w * h, A16_MASK + 1)
            if n:
                if p & 1:
                    self._remplir(base, n, a[0])
                    self._rafales(base, n)
                    self.compteurs['pix'] += n
                if p & 2:
                    self._remplir(self.zbase, n, a[1])
                    self._rafales(self.zbase, n)
                    self.compteurs['pix'] += n
        elif code == C_FILL_RECT:
            self._fill_rect(_s16(a[0]), _s16(a[1]), _s16(a[2]), _s16(a[3]), a[4])
        elif code == C_LINE:
            self._line(_s16(a[0]), _s16(a[1]), _s16(a[2]), _s16(a[3]), a[4])
        elif code == C_BLIT:
            self._blit(p & 1, _s16(a[0]), _s16(a[1]), _s16(a[2]), _s16(a[3]), _s16(a[4]), _s16(a[5]))
        elif code == C_SET_KEY:
            self.key = a[0]
        elif code == C_SWAP:
            self.swaps.append(((((a[0] & 0x3F) << 16) | a[1]) & ~1, p & 1))
        elif code == C_WAIT_VBL:
            self.vbl += 1
        elif code == C_SET_STATE:
            self.etat = a[0]
        elif code == C_TRI_2D:          # seulement avec tri_2d=True (voir execute)
            self._tri_2d(a)
        # C_NOP : rien

    def _fill_rect(self, x, y, w, h, c):
        base, W, H = self.cible
        if w <= 0 or h <= 0:
            return
        x0, x1 = max(x, 0), min(x + w, W)
        y0, y1 = max(y, 0), min(y + h, H)
        if x0 >= x1 or y0 >= y1:
            return
        n = x1 - x0
        for yy in range(y0, y1):
            a = base + yy * W + x0
            self._remplir(a, n, c)
            self._rafales(a, n)
        self.compteurs['pix'] += n * (y1 - y0)

    def _line(self, x0, y0, x1, y1, c):
        """Bresenham EXACT de outils/test_cube_emu_model.py:7-21 : dx = |x1 - x0|, dy = -|y1 - y0|, err = dx + dy, e2 = 2 × err ;
        les pixels hors de la cible ne sont pas écrits (mais le tracé continue : l'estimation du temps compte tous les pas)."""
        base, W, H = self.cible
        dx = abs(x1 - x0)
        sx = 1 if x0 < x1 else -1
        dy = -abs(y1 - y0)
        sy = 1 if y0 < y1 else -1
        err = dx + dy
        mem = self.mem
        pas = ecrits = 0
        while True:
            pas += 1
            if 0 <= x0 < W and 0 <= y0 < H:
                mem[(base + y0 * W + x0) & A16_MASK] = c
                ecrits += 1
            if x0 == x1 and y0 == y1:
                break
            e2 = 2 * err
            if e2 >= dy:
                err += dy
                x0 += sx
            if e2 <= dx:
                err += dx
                y0 += sy
        self.acces['pas'] += pas
        self.compteurs['pix'] += ecrits

    def _blit(self, transp, sx, sy, w, h, dx, dy):
        sbase, sW, sH = self.source
        tbase, tW, tH = self.cible
        if w <= 0 or h <= 0:
            return
        i0 = max(0, -sx, -dx)
        i1 = min(w, sW - sx, tW - dx)
        if i0 >= i1:
            return
        n = i1 - i0
        lignes = []                     # 1) toute la source est lue AVANT la première écriture
        for j in range(h):
            ys, yd = sy + j, dy + j
            if 0 <= ys < sH and 0 <= yd < tH:
                a = sbase + ys * sW + sx + i0
                lignes.append((tbase + yd * tW + dx + i0, self._lire(a, n)))
                self._rafales(a, n)
        ecrits = 0
        for ad, vals in lignes:         # 2) puis les écritures, ligne par ligne
            self._rafales(ad, n)
            if not transp:
                self._ecrire(ad, vals)
                ecrits += n
                continue
            k = 0
            while k < n:                # transparence : des suites de pixels différents de KEY
                if vals[k] == self.key:
                    k += 1
                    continue
                k2 = k
                while k2 < n and vals[k2] != self.key:
                    k2 += 1
                self._ecrire(ad + k, vals[k:k2])
                ecrits += k2 - k
                k = k2
        self.compteurs['pix'] += ecrits

    # ---- TRI_2D (étape 6, §11) ----
    def _tri_2d(self, a):
        """Un TRI_2D (12 mots après l'en-tête) : §11.2 (rejets), §11.3 (setup, parcours), §11.4 (test Z), R11-R20."""
        v = [(_s16(a[4 * i]), _s16(a[4 * i + 1]), a[4 * i + 2] & 0xFFFF, a[4 * i + 3] & 0xFFFF) for i in range(3)]
        base, W, H = self.cible
        gouraud = bool(self.etat & 4)
        st = tri_preparer(v, bool(self.etat & 8), W, H, gouraud)      # §11.2 et §11.3
        if isinstance(st, str):                                       # rejeté : 'D0' (D = 0) ou 'dos' (face arrière)
            self.compteurs['rej'] += 1
            self.acces['tri_court'] += 1
            return
        if st.px_min > st.px_max or st.py_min > st.py_max:            # R12 : boîte vide, pas un rejet
            self.acces['tri_court'] += 1
            return
        self.acces['tri'] += 1
        self.acces['boite'] += (st.px_max - st.px_min + 1) * (st.py_max - st.py_min + 1)
        n = W * H
        z0 = self.zbase
        chevauche = ((z0 - base) & A16_MASK) < n or ((base - z0) & A16_MASK) < n      # R17
        if self.rapide and not chevauche and _np is not None:
            self._tri_rapide(st, base, z0, W, gouraud)
        else:
            self._tri_lent(st, base, z0, W, gouraud)

    def _tri_lent(self, st, base, z0, W, gouraud):
        """VOIE DE RÉFÉRENCE, pixel par pixel, comme le matériel parcourt la boîte (ligne par ligne, de gauche à droite).
        Pour chaque pixel : 3 fonctions d'arête (§11.3) → dedans ? → attributs (additions de wrap48) → test Z (§11.4) → écritures."""
        mem = self.mem
        etat = self.etat
        flat = None if gouraud else st.v[0][3]                        # R14 : ombrage plat = c0 (après l'échange)
        ecrits = 0
        for py in range(st.py_min, st.py_max + 1):
            sy = 16 * py + 8
            for px in range(st.px_min, st.px_max + 1):
                sx = 16 * px + 8
                if not st.dedans(sx, sy):
                    continue
                ix, iy = px - st.px_min, py - st.py_min
                zp = min(max(w48(st.az[0] + iy * st.az[2] + ix * st.az[1]) >> 16, 0), 65535)
                za = (z0 + py * W + px) & A16_MASK
                if etat & 1:                                          # §11.4 : z_pixel > Z_tampon, strict
                    if not zp > int(mem[za]):
                        continue
                if gouraud:
                    r, g, b = (min(max(w48(c[0] + iy * c[2] + ix * c[1]) >> 16, 0), 255) for c in st.ac)
                    col = ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)         # {R8[7:3], V8[7:2], B8[7:3]}
                else:
                    col = flat
                mem[(base + py * W + px) & A16_MASK] = col
                ecrits += 1
                if etat & 2:
                    mem[za] = zp
                    ecrits += 1
        self.compteurs['pix'] += ecrits

    def _tri_rapide(self, st, base, z0, W, gouraud):
        """Même résultat que _tri_lent, ligne par ligne avec numpy (int64 : les débordements au-delà de 2^63 sont des multiples de 2^48
        après les produits, donc sans effet sur les 48 bits de poids faible : wrap48 final exact)."""
        etat = self.etat
        i64 = _np.int64
        xs = _np.arange(st.px_min, st.px_max + 1, dtype=i64)
        sxv = 16 * xs + 8
        ix = xs - st.px_min
        flat = None if gouraud else st.v[0][3]
        M48, H47 = (1 << 48) - 1, 1 << 47
        ecrits = 0

        def att(c, iy):
            u = (i64(w48(c[0] + iy * c[2])) + ix * i64(c[1]))
            return ((u + H47) & M48) - H47                            # wrap48 sur int64

        for py in range(st.py_min, st.py_max + 1):
            sy = 16 * py + 8
            ins = None
            for k in range(3):                                        # E_k > 0, ou E_k = 0 et haut-gauche_k
                e = i64(st.A[k]) * (sxv - st.xj[k]) + i64(st.B[k] * (sy - st.yj[k]))
                m = (e > 0) | (e == 0) if st.tl[k] else (e > 0)
                ins = m if ins is None else ins & m
            idx = _np.flatnonzero(ins)
            if idx.size == 0:
                continue
            i0, i1 = int(idx[0]), int(idx[-1]) + 1                    # le dedans d'une ligne est une suite continue (convexe)
            iy = py - st.py_min
            zp = _np.clip(att(st.az, iy)[i0:i1] >> 16, 0, 65535)
            ok = ins[i0:i1]
            a_col = base + py * W + st.px_min + i0
            a_z = z0 + py * W + st.px_min + i0
            if etat & 1:                                              # test Z : on lit les Z de la travée
                zt = _np.asarray(self._lire(a_z, i1 - i0), dtype=i64)
                ok = ok & (zp > zt)
                if not ok.any():
                    continue
            if gouraud:
                r, g, b = (_np.clip(att(c, iy)[i0:i1] >> 16, 0, 255) for c in st.ac)
                col = ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)
            else:
                col = _np.full(i1 - i0, flat, dtype=i64)
            for r0, r1 in _suites(ok):                                # des suites de pixels écrits (toute la travée sans test Z)
                self._ecrire(a_col + r0, col[r0:r1].astype(_np.uint16).tolist())
                ecrits += r1 - r0
                if etat & 2:
                    self._ecrire(a_z + r0, zp[r0:r1].astype(_np.uint16).tolist())
                    ecrits += r1 - r0
        self.compteurs['pix'] += ecrits


def _suites(ok):
    """Suites de True d'un tableau numpy booléen : liste de (début, fin exclue)."""
    d = _np.diff(_np.concatenate(([0], ok.astype(_np.int8), [0])))
    return list(zip(_np.flatnonzero(d == 1).tolist(), _np.flatnonzero(d == -1).tolist()))


# ---- le calcul de TRI_2D : §11.2 (rejets) et §11.3 (setup), en entiers exacts ----
def w48(v):
    """wrap48 (§11.3) : v ramené dans [−2^47, 2^47) modulo 2^48."""
    return ((v + (1 << 47)) & ((1 << 48) - 1)) - (1 << 47)


def floor_div(n, d):
    """Division entière arrondie vers −∞, d > 0 (§11)."""
    return n // d


def rgb565_8(c):
    """RGB565 → (R8, V8, B8) par recopie des bits de poids fort (§7.2) : {R5, R5[4:2]}, {V6, V6[5:4]}, {B5, B5[4:2]}."""
    r5, v6, b5 = (c >> 11) & 31, (c >> 5) & 63, c & 31
    return (r5 << 3) | (r5 >> 2), (v6 << 2) | (v6 >> 4), (b5 << 3) | (b5 >> 2)


class TriSetup:
    """Résultat du setup (§11.3) d'un triangle non rejeté : sommets après l'échange éventuel (v), D > 0, pour l'arête i (jk) : A[i], B[i],
    xj[i], yj[i] (sommet j de l'arête : E_i(S) = A_i·(Sx − xj) + B_i·(Sy − yj)), tl[i] = haut-gauche_i ; la boîte découpée ;
    az, ac : (o, gx, gy) de z et (si Gouraud) de R8, V8, B8."""

    def dedans(self, sx, sy):
        """Pixel dedans ⇔ pour i = 0, 1, 2 : E_i(S) > 0, ou E_i(S) = 0 et haut-gauche_i (§11.3)."""
        for k in range(3):
            e = self.A[k] * (sx - self.xj[k]) + self.B[k] * (sy - self.yj[k])
            if e < 0 or (e == 0 and not self.tl[k]):
                return False
        return True


def tri_preparer(v, cull, W, H, gouraud):
    """§11.2 + §11.3. v = [(x, y, z, c)] × 3 (x, y entiers S12.4 signés ; z 16 bits ; c RGB565). cull = faces arrière éliminées.
    W, H : cible couleur. Rend 'D0' (D = 0 : rejet), 'dos' (D < 0 avec élimination : rejet) ou un TriSetup."""
    (x0, y0, _, _), (x1, y1, _, _), (x2, y2, _, _) = v
    D = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)                 # §11.3
    if D == 0:
        return 'D0'                                                   # §11.2
    if D < 0:
        if cull:
            return 'dos'                                              # §11.2
        v = [v[0], v[2], v[1]]                                        # §11.3 : échange des sommets 1 et 2 (R15) → D > 0
        D = -D
    st = TriSetup()
    st.v, st.D = v, D
    xs = [p[0] for p in v]
    ys = [p[1] for p in v]
    st.A, st.B, st.xj, st.yj, st.tl = [], [], [], [], []
    for i, j, k in ((0, 1, 2), (1, 2, 0), (2, 0, 1)):
        A, B = ys[j] - ys[k], xs[k] - xs[j]                           # §11.3 : A_i = y_j − y_k, B_i = x_k − x_j
        st.A.append(A)
        st.B.append(B)
        st.xj.append(xs[j])
        st.yj.append(ys[j])
        st.tl.append(A > 0 or (A == 0 and B > 0))                     # haut-gauche_i
    # boîte découpée à la cible : px_min = max(0, (min x − 8 + 15) >> 4), px_max = min(W − 1, (max x − 8) >> 4), idem y avec H
    st.px_min = max(0, (min(xs) - 8 + 15) >> 4)
    st.px_max = min(W - 1, (max(xs) - 8) >> 4)
    st.py_min = max(0, (min(ys) - 8 + 15) >> 4)
    st.py_max = min(H - 1, (max(ys) - 8) >> 4)
    # attributs : u ∈ {z} (+ R8, V8, B8 si Gouraud) ; pente par pixel avec 16 bits de fraction, puis décalage d'origine
    if st.px_min <= st.px_max and st.py_min <= st.py_max:
        def attribut(u0, u1, u2):
            gx = w48(floor_div(16 * 65536 * ((u1 - u0) * st.A[1] + (u2 - u0) * st.A[2]), D))
            gy = w48(floor_div(16 * 65536 * ((u1 - u0) * st.B[1] + (u2 - u0) * st.B[2]), D))
            o = w48(u0 * 65536 + ((gx * (16 * st.px_min + 8 - xs[0]) + gy * (16 * st.py_min + 8 - ys[0])) >> 4))
            return (o, gx, gy)
        st.az = attribut(v[0][2], v[1][2], v[2][2])
        st.ac = None
        if gouraud:
            c = [rgb565_8(p[3]) for p in v]
            st.ac = [attribut(c[0][m], c[1][m], c[2][m]) for m in range(3)]
    return st


# ---- générateur de listes de commandes aléatoires (bancs du RTL, tests) ----
PALETTE_TEST = (0x0000, 0xFFFF, 0xF800, 0x07E0, 0x001F, 0xFFE0, 0x07FF, 0xF81F)


def _surf_chevauchent(s, t):
    return s[0] < t[0] + t[1] * t[2] and t[0] < s[0] + s[1] * s[2]


def _hdr(code, p=0):
    return (code << 8) | (p & 0xFF)


def _set_target(sel, surf):
    base, w, h = surf
    return [_hdr(C_SET_TARGET, sel), (base >> 16) & 0x3F, base & 0xFFFF, w & 0xFFFF, h & 0xFFFF]


def liste_aleatoire(rng, n, surfaces, avec_swap=True, avec_vbl=True, avec_3d=True, avec_inconnus=True, extremes=0.04,
                    codes_3d=CODES_3D):
    """Liste aléatoire de commandes 2D (mots de 16 bits) pour comparer le RTL au modèle : n commandes COMPLÈTES (+ des SET_TARGET
    d'accompagnement), toutes les commandes 2D, des coordonnées en partie hors cible (jusqu'à ±32 768), des w et h négatifs ou nuls,
    des BLIT recouvrants (même surface en source et en cible), de la transparence, des codes inconnus et des codes 3D sautés.

    rng : random.Random. surfaces : liste de (base, W, H) (W pair, base paire, hors de toute autre surface de la liste : une
    cible et une source DIFFÉRENTES ne se recouvrent jamais en mémoire, sinon le générateur remet la source = la cible). Le plan Z
    prend la base d'une des surfaces (n'importe laquelle : sa taille est celle de la cible couleur). Les couleurs viennent d'une
    petite palette (et KEY aussi) pour que la transparence se produise. avec_swap / avec_vbl / avec_3d / avec_inconnus : mettre à
    False pour retirer ces commandes (SWAP p[0] = 1 et WAIT_VBL font attendre le blanking vertical). extremes : probabilité d'une
    coordonnée ou d'une taille aux bornes 16 bits (±32 768) : 0 pour des bancs RTL où un LINE de 65 000 pas coûterait trop cher
    (les LINE n'ont des extrêmes que 4 fois moins souvent)."""
    words = []
    cible = source = None

    def coord(lim, ext=None):
        r = rng.random()
        if ext is None:
            ext = extremes
        if r < ext:
            return rng.choice((-32768, 32767, -32767, 32766))
        if r < ext + 0.10:
            return rng.randrange(-lim * 3, lim * 4)
        return rng.randrange(-lim // 4 - 2, lim + lim // 4 + 3)

    def dim(lim):
        r = rng.random()
        if r < 0.10:
            return rng.randrange(-5, 1)
        if r < 0.10 + extremes:
            return rng.choice((-32768, 32767, 20000))
        if r < 0.7:
            return rng.randrange(1, lim // 2 + 3)
        return rng.randrange(1, lim + lim // 3 + 2)

    def couleur():
        return rng.choice(PALETTE_TEST) if rng.random() < 0.85 else rng.randrange(65536)

    def choisir_cible():
        nonlocal cible, source
        cible = rng.choice(surfaces)
        words.extend(_set_target(0, cible))

    def choisir_source():
        nonlocal source
        source = cible if rng.random() < 0.6 else rng.choice(surfaces)
        if source != cible and _surf_chevauchent(source, cible):
            source = cible
        words.extend(_set_target(2, source))

    choisir_cible()
    choisir_source()
    words.extend(_set_target(1, (rng.choice(surfaces)[0], rng.randrange(1, 9) * 2, rng.randrange(1, 9))))   # W, H du plan Z : ignorés
    words.extend([_hdr(0x06), couleur()])
    nc = 0
    while nc < n:
        r = rng.random()
        nc += 1
        _, W, H = cible
        if r < 0.07:
            choisir_cible()
            if rng.random() < 0.5 or _surf_chevauchent(source, cible) and source != cible:
                choisir_source()
        elif r < 0.10:
            words.extend(_set_target(1, rng.choice(surfaces)))   # plan Z : une autre base (W et H du mot : sans effet)
        elif r < 0.14:
            p = rng.choice((1, 1, 2, 3, 3, 0))
            words.extend([_hdr(C_CLEAR, p), couleur(), rng.randrange(65536)])
        elif r < 0.32:
            words.extend([_hdr(C_FILL_RECT), coord(W) & 0xFFFF, coord(H) & 0xFFFF, dim(W) & 0xFFFF, dim(H) & 0xFFFF, couleur()])
        elif r < 0.54:
            e = extremes / 4
            x0, y0 = coord(W, e), coord(H, e)
            if rng.random() < 0.15:
                x1, y1 = x0, y0                                # point isolé
            elif rng.random() < 0.2:
                x1, y1 = x0 + rng.choice((-1, 0, 1)) * rng.randrange(0, 3 * W + 1), y0 + rng.choice((-1, 0, 1)) * rng.randrange(0, 3 * H + 1)
                x1, y1 = max(-32768, min(32767, x1)), max(-32768, min(32767, y1))
            else:
                x1, y1 = coord(W, e), coord(H, e)
            words.extend([_hdr(C_LINE), x0 & 0xFFFF, y0 & 0xFFFF, x1 & 0xFFFF, y1 & 0xFFFF, couleur()])
        elif r < 0.76:
            _, sW, sH = source
            sx, sy = coord(sW), coord(sH)
            w, h = dim(sW), dim(sH)
            if source == cible and rng.random() < 0.5:         # recouvrement : décalage de quelques pixels dans les 4 sens
                dxx, dyy = sx + rng.randrange(-6, 7), sy + rng.randrange(-6, 7)
            else:
                dxx, dyy = coord(W), coord(H)
            words.extend([_hdr(C_BLIT, rng.randrange(2)), sx & 0xFFFF, sy & 0xFFFF, w & 0xFFFF, h & 0xFFFF, dxx & 0xFFFF, dyy & 0xFFFF])
        elif r < 0.80:
            words.extend([_hdr(0x06), couleur()])
        elif r < 0.83:
            if avec_swap:
                b = rng.choice(surfaces)[0]
                words.extend([_hdr(C_SWAP, rng.randrange(2)), (b >> 16) & 0x3F, b & 0xFFFF])
        elif r < 0.86:
            if avec_vbl:
                words.append(_hdr(C_WAIT_VBL))
        elif r < 0.88:
            words.extend([_hdr(C_SET_STATE), rng.randrange(16)])
        elif r < 0.91:
            words.append(_hdr(C_NOP, rng.randrange(256)))
        elif r < 0.95:
            if avec_inconnus:
                code = rng.choice([c for c in range(0x0A, 0x10)] + [c for c in range(0x15, 0x100)])
                words.append(_hdr(code, rng.randrange(256)))
        else:
            if avec_3d:
                code = rng.choice(codes_3d)   # codes_3d : ceux que l'appelant veut voir (le banc 2D de l'étape 6 retire 0x10)
                words.extend([_hdr(code, rng.randrange(256))] + [rng.randrange(65536) for _ in range(LONGUEURS[code] - 1)])
    return words


def tri_2d_mots(v0, v1, v2):
    """Les 13 mots d'un TRI_2D (§10.3) : en-tête 0x1000, puis x, y, z, couleur de chaque sommet. Chaque sommet = (x, y, z, c) avec
    x, y entiers S12.4 (−32 768 … 32 767, 1/16 de pixel), z 0-65 535, c RGB565."""
    w = [_hdr(C_TRI_2D)]
    for (x, y, z, c) in (v0, v1, v2):
        w += [x & 0xFFFF, y & 0xFFFF, z & 0xFFFF, c & 0xFFFF]
    return w


def triangles_aleatoires(rng, n, w, h, avec_etat=True, avec_rejets=True, extremes=0.03):
    """Liste aléatoire de TRI_2D (et de SET_STATE) pour comparer le RTL au modèle : au moins n triangles COMPLETS (13 mots chacun ;
    les paires, éventails et rejets en ajoutent quelques-uns de plus), pour une cible couleur de w × h pixels (le programme a fait
    SET_TARGET avant : le générateur n'écrit QUE TRI_2D et SET_STATE). Les cas, tirés au hasard :
      normal      : 3 sommets dans (ou près de) la cible, côtés jusqu'à la moitié de la cible ;
      minuscule   : sommets à moins de 1,5 pixel les uns des autres (0, 1 ou 2 centres de pixel dedans), z et couleurs très différents
                    (gradients énormes : wrap48 et saturation à 0 / 65 535 / 255) ;
      allongé     : un côté de 1 à 1,5 fois la taille de la cible, le 3e sommet à quelques 1/16 de pixel de ce côté (D petit) ;
      hors écran  : sommets jusqu'à ±2 047 pixels (loin hors de la cible : boîte découpée, parfois vide) ;
      voisins     : 2 à 5 triangles qui se partagent une arête ou un sommet (éventail), tournant dans les deux sens ;
      extrême     : coordonnées −32 768 / 32 767 (et valeurs voisines), z = 0 / 65 535 ;
      rejet       : (si avec_rejets) 3 points alignés (D = 0 : sommets confondus, sur une droite, un seul point) ;
      dos         : triangle retourné (sens de rotation inverse, D < 0, rejeté seulement si SET_STATE[3] = 1).
    avec_etat : intercaler des SET_STATE aléatoires (4 bits : test Z, écriture Z, Gouraud, faces arrière) avant ~1 triangle sur 6 ;
    si False, aucun SET_STATE (le mot d'état courant reste). extremes : probabilité du cas « extrême ».
    rng : random.Random. Déterministe pour une graine donnée."""
    words = []
    pal = PALETTE_TEST
    dedans = lambda lim: rng.randrange(-lim // 8 - 1, lim + lim // 8 + 2)

    def sommet(x, y, z=None, c=None):
        if z is None:
            z = rng.choice((0, 65535, rng.randrange(65536), rng.randrange(65536), rng.randrange(65536), rng.randrange(1000, 2000)))
        if c is None:
            c = rng.choice(pal) if rng.random() < 0.5 else rng.randrange(65536)
        return (max(-32768, min(32767, x)), max(-32768, min(32767, y)), z, c)

    def px(lim):                                   # coordonnée S12.4 tirée dans [-lim/8, lim + lim/8] pixels
        return rng.randrange(16 * (-lim // 8 - 1), 16 * (lim + lim // 8 + 2))

    def tourner(t):
        """Un sens de rotation au hasard, un des 3 décalages circulaires au hasard (le triangle est le même)."""
        t = list(t)
        k = rng.randrange(3)
        t = t[k:] + t[:k]
        return [t[0], t[2], t[1]] if rng.random() < 0.5 else t

    def un():
        r = rng.random()
        if r < extremes:                           # extrême
            e = (-32768, -32767, 32766, 32767, 0, -1, 1, 16, -16)
            return [tourner([sommet(rng.choice(e), rng.choice(e), rng.choice((0, 65535, 1, 65534))) for _ in range(3)])]
        r = rng.random()
        if r < 0.40:                               # normal
            x0, y0 = px(w), px(h)
            sx, sy = 8 * w, 8 * h
            return [tourner([sommet(x0, y0)] + [sommet(x0 + rng.randrange(-sx, sx + 1), y0 + rng.randrange(-sy, sy + 1)) for _ in range(2)])]
        if r < 0.52:                               # minuscule
            x0, y0 = px(w), px(h)
            return [tourner([sommet(x0 + rng.randrange(-24, 25), y0 + rng.randrange(-24, 25)) for _ in range(3)])]
        if r < 0.64:                               # allongé
            x0, y0 = px(w), px(h)
            L = rng.choice((w, h, max(w, h))) * 16
            ang = rng.random() * 6.2831853
            from math import cos, sin
            x1, y1 = x0 + int(L * rng.uniform(1.0, 1.5) * cos(ang)), y0 + int(L * rng.uniform(1.0, 1.5) * sin(ang))
            t = rng.random()
            x2 = x0 + int((x1 - x0) * t) + rng.randrange(-6, 7)
            y2 = y0 + int((y1 - y0) * t) + rng.randrange(-6, 7)
            return [tourner([sommet(x0, y0), sommet(x1, y1), sommet(x2, y2)])]
        if r < 0.72:                               # hors écran
            f = lambda: rng.randrange(-32768, 32768) if rng.random() < 0.5 else rng.randrange(-2048 * 16, 2048 * 16)
            return [tourner([sommet(f(), f()) for _ in range(3)])]
        if r < 0.88:                               # voisins : arête commune ou éventail
            k = rng.randrange(2, 6)
            cx, cy = px(w), px(h)
            s = 6 * max(w, h) if rng.random() < 0.3 else 2 * max(w, h)
            pts = [sommet(cx + rng.randrange(-s, s + 1), cy + rng.randrange(-s, s + 1)) for _ in range(k + 1)]
            centre = sommet(cx, cy)
            if rng.random() < 0.5:                 # éventail autour du centre
                return [tourner([centre, pts[i], pts[i + 1]]) for i in range(k)]
            return [tourner([pts[i], pts[i + 1], pts[(i + 2) % (k + 1)]]) for i in range(k - 1)] + [tourner([pts[0], pts[1], centre])]
        if r < 0.94 and avec_rejets:               # rejet : alignés
            x0, y0 = px(w), px(h)
            kind = rng.randrange(4)
            if kind == 0:                          # un seul point
                p = sommet(x0, y0)
                return [[p, sommet(x0, y0), sommet(x0, y0)]]
            dx, dy = rng.randrange(-40, 41), rng.randrange(-40, 41)
            if kind == 1:                          # deux sommets confondus
                a, b = sommet(x0, y0), sommet(x0 + dx * 7, y0 + dy * 7)
                return [tourner([a, a[:2] + (rng.randrange(65536), a[3]), b])]
            k1, k2 = rng.randrange(-9, 10), rng.randrange(-9, 10)
            return [tourner([sommet(x0, y0), sommet(x0 + dx * k1, y0 + dy * k1), sommet(x0 + dx * k2, y0 + dy * k2)])]
        # dos : un triangle normal, de sens inversé (pour que « face arrière » apparaisse souvent) ; sans rejets : un normal
        x0, y0 = px(w), px(h)
        v = [sommet(x0, y0), sommet(x0 + rng.randrange(1, 9 * w), y0 + rng.randrange(-8 * h, 8 * h)),
             sommet(x0 + rng.randrange(-8 * w, 8 * w), y0 + rng.randrange(1, 9 * h))]
        return [v if rng.random() < 0.5 else [v[0], v[2], v[1]]]

    nt = 0
    while nt < n:
        if avec_etat and rng.random() < 0.17:
            words += [_hdr(C_SET_STATE), rng.choice((0x3, 0x3, 0x7, 0xB, 0xF, 0x1, 0x2, 0x0, 0x5, 0x6, rng.randrange(16)))]
        for t in un():
            words += tri_2d_mots(*t)
            nt += 1
    return words


def liste_triangles(rng, n, w, h, base=0, zbase=0x080200, z_init=0, **kw):
    """Liste COMPLÈTE pour un banc de l'étape 6 : SET_TARGET cible couleur (base, w, h), SET_TARGET plan Z (zbase), SET_STATE 0x0003,
    CLEAR couleur 0 et Z = z_init (p = 3), puis triangles_aleatoires(rng, n, w, h, **kw). base et zbase : adresses A16 paires ; le plan Z
    (zbase, w × h) ne doit pas recouvrir la cible couleur (R17). Défaut du placement recommandé du §7.2 (640 × 360) : zbase = 0x080200."""
    return (_set_target(0, (base, w, h)) + _set_target(1, (zbase, w, h)) + [_hdr(C_SET_STATE), 0x0003]
            + [_hdr(C_CLEAR, 3), 0, z_init & 0xFFFF] + triangles_aleatoires(rng, n, w, h, **kw))


def _load_any(path, w=None, h=None):
    return read_ppm(path) if path.endswith('.ppm') else read_rgbhex(path, w, h)


if __name__ == '__main__':
    a = sys.argv[1:]
    if len(a) == 3 and a[0] == 'mire':
        write_ppm(a[2], mire(a[1]))
        print(f'{a[2]} : mire {a[1]}')
    elif len(a) >= 3 and a[0] == 'compare':
        w, h = (int(a[3]), int(a[4])) if len(a) >= 5 else (None, None)
        n, first = diff_images(_load_any(a[1], w, h), _load_any(a[2], w, h))
        print('OK : images identiques' if n == 0 else f'ECHEC : {n} pixels differents, premier (x, y, a, b) = {first}')
        sys.exit(1 if n else 0)
    else:
        raise SystemExit(__doc__)
