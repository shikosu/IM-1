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
Étape 8 (§8.2, modes hérités de la carte CPU) : si VID_MODE[0] = 1 (et GFX_DISP[1:0] = 0), screen() montre l'image GRAPHIQUE héritée
  (legacy_graphics) quand on lui donne attr (les 384 attributs miroir) ; image 1 bit 256 × 192 (mot n° y × 16 + x / 16, bit 15 = pixel de
  gauche), couleur par case de 8 × 8 (VID_MODE[1] ; attribut n° (y / 8) × 32 + x / 8, 2 cases par mot, octet HAUT = case paire),
  image 4 bits 256 × 144 (VID_MODE[2], mot n° y × 64 + x / 4 de la SDRAM, pixel de gauche = bits 15-12 ; prioritaire sur la couleur par
  case), palette CGA ou programmable (VID_MODE[3]), bordure et pixels éteints = fond de VID_COLORS ({fond[7:4], encre[3:0]}).
      480p : ×2, 512 × 384 à (64, 48) ; image 4 bits ×2, 512 × 288 à (64, 96) (IDENTIQUE à la carte CPU : im1r_video) ;
      720p : image 1 bit et couleur par case ×3, 768 × 576 à (256, 72) ; image 4 bits ×5, 1 280 × 720 (plein écran).
  Sans attr (étapes 2 à 7 de la carte) : noir, comme avant.
Formats : '720' (1280 × 720), '480' (640 × 480), 'petit' = SIM_PETIT (160 × 90, bancs seulement : la géométrie du texte
est celle du format de base, `base`, coupée à 160 × 90 ; la mire prend des bandes de 20 pixels).

Fichiers d'image pour les bancs : write_ppm / read_ppm (PPM binaire P6), write_rgbhex / read_rgbhex (un pixel par ligne
en hexadécimal 6 chiffres, ce qu'écrit un banc Verilog avec $fwrite("%06x\\n", dbg_rgb) sur les pixels où dbg_de = 1),
diff_images (nombre de pixels différents et le premier).

Étape 6 (§10.3, §11) : TRI_2D, triangle en coordonnées d'écran, dans la classe Moteur(mem, tri_2d=True) (règles R11-R20 de sa docstring) :
  rejets (D = 0, face arrière), setup S12.4, règle haut-gauche, Z 16 bits et Gouraud 8.16, test Z, SET_STATE. Fonctions : tri_preparer
  (§11.2-§11.3), tri_2d_mots (les 13 mots), triangles_aleatoires et liste_triangles (listes de commandes pour les bancs du RTL).

Étape 7 (§10.3, §11.1, §11.2) : la GÉOMÉTRIE, dans la classe Moteur(mem, geo=True) : SET_MATRIX (0x11), SET_VIEW (0x12), VERTEX (0x13), TRI (0x14).
  Un VERTEX transforme le sommet par la matrice Q2.14 + translation (sat16), le projette (focale f, centre cx, cy, 1/z par K) avec une
  division entière EXACTE (geo_projeter, diviseur séquentiel de div_sequentielle) et range (xs, ys, zs, couleur, drapeau) dans le
  CACHE de 256 sommets ; un TRI relit trois entrées du cache, rejette (GFX_REJ) si l'une est derrière le plan proche ou hors du format
  S12.4, puis passe par le MÊME rastériseur que TRI_2D (tri_preparer, _tri_v). Règles choisies : R21-R31 (docstring de Moteur).
  Générateurs : scene_aleatoire (scène 3D aléatoire pour les bancs du RTL), cube (SET_MATRIX + 8 VERTEX + 12 TRI pour la démo),
  matrice_rotation, geo_transformer, geo_projeter.

Étape 9 (§15) : dans la classe Moteur(mem, tri_2d=True, geo=True, tex=True) : le TRAMAGE de Bayer 4 × 4 (SET_STATE[4], rgb8_565 avec d) et les TEXTURES :
  LOAD_TEX (0x15 : 3 mots, copie de la SDRAM vers la mémoire de texture de 4 096 mots) et TRI_TEX (0x16 : 19 mots, un TRI_2D avec u et v par sommet,
  texel au plus proche répété, modulé par la couleur). Règles choisies : R32-R42 de la docstring de Moteur. Avec tex=False (défaut) les codes 0x15
  et 0x16 restent inconnus et le bit 4 n'a aucun effet (comportement de l'étape 8). Générateurs : load_tex_mots, tri_tex_mots, triangles_tex_aleatoires,
  liste_aleatoire(tex=…, avec_tex=…).

Étape 9e (§15.3) : dans la classe Moteur(…, transp=True) : TRANSPARENCE 50 % : SET_STATE[5] pour les triangles (TRI_2D, TRI, TRI_TEX) et BLIT p[1] ;
  moy(a, b) = ((a & 0xF7DE) >> 1) + ((b & 0xF7DE) >> 1) (fonction moy565). Règles choisies : R43-R46 de la docstring de Moteur. Avec transp=False
  (défaut) le bit 5 de SET_STATE et p[1] de BLIT sont SANS EFFET : comportement strictement celui de l'étape 9a-9b. Générateurs : le paramètre
  transp de liste_aleatoire et avec_transp de triangles_tex_aleatoires.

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


def screen(fmt, disp, vreg, vram, pal, frame, font=None, mire_force=False, base=None, img=None, attr=None, fb4=None):
    """L'image active de la carte graphique.
    disp : GFX_DISP ; vreg : 8 registres 0xF010-0xF017 (CURSOR_POS, CURSOR_CTRL, VID_MODE, VID_COLORS, -, FB_SHOW, PAL_ADDR,
    PAL_DATA) ; pal : 16 entrées de 12 bits ; frame : compteur d'images de la carte ; mire_force : bus en reset ;
    img : (mem, base, w, h) = la surface F16 de la SDRAM (étape 4, voir f16_layer) ou None (étapes 2-3 : couche F16 noire) ;
    attr : les 384 attributs de couleur par case (étape 8 ; None = étapes 2 à 7 : graphique hérité NOIR) ;
    fb4 : la SDRAM de l'image 4 bits (étape 8) : fonction n -> mot n° n (0 … 9 215) de l'image affichée, ou liste de 9 216 mots,
    ou None (image 4 bits sans SDRAM : indices 0)."""
    if mire_force:
        return mire(fmt)
    layer = disp & 3
    txt_ok = not vreg[2] & 1                              # le texte hérité n'existe qu'en mode texte (VID_MODE[0] = 0)
    kw = dict(pal_en=(vreg[2] >> 3) & 1, pal=pal, base=base)
    if layer == 0:
        if txt_ok:
            return text(fmt, vram, vreg[0], vreg[1], frame, font, **kw)
        if attr is None:
            return black(fmt)                             # graphique hérité : pas encore (étapes 2 à 7)
        return legacy_graphics(fmt, vreg, vram, attr, pal, fb4)
    if layer == 2:
        under = mire(fmt)
    elif layer == 1 and img is not None:
        under = f16_layer(fmt, img[0], img[1], img[2], img[3], (disp >> 2) & 1)
    else:
        under = black(fmt)                                # F16 sans SDRAM (étapes 2-3), GFX_DISP = 3
    if disp & 8 and txt_ok and layer == 1:
        return overlay(under, text(fmt, vram, vreg[0], vreg[1], frame, font, overlay=True, **kw))
    return under


# ---------------------------------------------------------------------------------------------------------------------
#  Les modes graphiques hérités (étape 8, §8.2) : 1 bit 256 × 192, couleur par case, image 4 bits 256 × 144
# ---------------------------------------------------------------------------------------------------------------------
def legacy_geometry(fmt, fb4):
    """(x0, y0, échelle, largeur, hauteur) de l'image héritée dans l'écran : 480p ×2 (512 × 384 à (64, 48) ; image 4 bits 512 × 288 à
    (64, 96)), 720p ×3 (768 × 576 à (256, 72)) ou, pour l'image 4 bits, ×5 plein écran. Seulement les formats '480' et '720'."""
    if fmt == '480':
        return (64, 96, 2, 256, 144) if fb4 else (64, 48, 2, 256, 192)
    return (0, 0, 5, 256, 144) if fb4 else (256, 72, 3, 256, 192)


def legacy_indices(vreg, vram, attr, fb4):
    """Les indices de palette (0 … 15) de l'image héritée : liste de lignes (192 de 256, ou 144 de 256 en mode 4 bits). vreg : les 8
    registres 0xF010-0xF017 (VID_MODE = vreg[2], VID_COLORS = vreg[3]) ; vram : mots 0x8000 + n ; attr : 384 attributs ;
    fb4 : fonction n -> mot n° n de l'image 4 bits, ou liste, ou None."""
    mode, col = vreg[2], vreg[3]
    if mode & 4:                                          # image 4 bits : prioritaire sur la couleur par case
        if fb4 is None:
            return [[0] * 256 for _ in range(144)]
        wd = [fb4(n) for n in range(9216)] if callable(fb4) else list(fb4[:9216])
        out = []
        for y in range(144):
            row = []
            for w in wd[y * 64:(y + 1) * 64]:
                row += [(w >> 12) & 15, (w >> 8) & 15, (w >> 4) & 15, w & 15]
            out.append(row)
        return out
    fg, bg = col & 15, (col >> 4) & 15
    out = []
    for y in range(192):
        bits = []
        for w in vram[y * 16:(y + 1) * 16]:
            bits += [(w >> (15 - i)) & 1 for i in range(16)]
        if mode & 2:                                      # une paire {fond, encre} par case de 8 × 8
            row = []
            for x8 in range(32):
                c = (y // 8) * 32 + x8
                a = attr[c // 2]
                a = (a & 0xFF) if c & 1 else (a >> 8)
                row += [(a & 15) if b else ((a >> 4) & 15) for b in bits[x8 * 8:x8 * 8 + 8]]
        else:
            row = [fg if b else bg for b in bits]
        out.append(row)
    return out


def legacy_graphics(fmt, vreg, vram, attr, pal, fb4):
    """L'image active (480p ou 720p) du mode graphique hérité (VID_MODE[0] = 1) : voir l'en-tête (étape 8)."""
    if fmt not in ('480', '720'):
        return black(fmt)
    mode = vreg[2]
    colors = palette24((mode >> 3) & 1, pal)
    idx = legacy_indices(vreg, vram, attr, fb4)
    x0, y0, s, w, h = legacy_geometry(fmt, bool(mode & 4))
    W, H = FORMATS[fmt]
    bg = colors[(vreg[3] >> 4) & 15]
    rows = []
    for y in range(H):
        sy = (y - y0) // s if y0 <= y < y0 + h * s else None
        if sy is None:
            rows.append([bg] * W)
            continue
        if (y - y0) % s:
            rows.append(list(rows[-1]))
            continue
        px = [c for i in idx[sy] for c in (colors[i],) * s]
        rows.append([bg] * x0 + px + [bg] * (W - x0 - w * s))
    return rows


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
    """Écran 640 × 480 de la CARTE CPU calculé avec les mêmes règles, à partir de l'état de l'émulateur (VRAM et registres locaux) ;
    frame : compteur d'images de la carte CPU (défaut : celui du balayage émulé, + 1 au début de chaque synchro V, ligne 490).
    Mode texte : gfx_model.text. Mode graphique (étape 8) : les indices de palette que calcule l'émulateur lui-même (IM1.screen_colors,
    screen_colors4 : image affichée = FB_SHOW de la carte CPU), la palette de l'émulateur (IM1.palette_rgb), chaque pixel ×2 dans le cadre
    de im1r_video (512 × 384 à (64, 48) ; image 4 bits : 512 × 288 à (64, 96)), le reste = fond de VID_COLORS. C'est volontairement un
    autre chemin de calcul que legacy_graphics (celui de la carte graphique, qui part des registres et des mémoires)."""
    if cpu.gfx_mode:
        pal = [(r << 16) | (g << 8) | b for r, g, b in cpu.palette_rgb()]
        bg = pal[(cpu.gfx_colors >> 4) & 15]
        rows = [[bg] * 640 for _ in range(480)]
        idx, y0 = (cpu.screen_colors4(), 96) if cpu.gfx_fb4 else (cpu.screen_colors(), 48)
        for sy, line in enumerate(idx):
            px = [pal[i] for i in line for _ in (0, 1)]
            for dy in (0, 1):
                rows[y0 + 2 * sy + dy] = [bg] * 64 + px + [bg] * 64
        return rows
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
CODES_GEO = (0x11, 0x12, 0x13, 0x14)
C_SET_MATRIX, C_SET_VIEW, C_VERTEX, C_TRI = 0x11, 0x12, 0x13, 0x14
FLAG_OK, FLAG_DERRIERE, FLAG_HORS = 0, 1, 2          # drapeaux d'une entrée du cache (R22, R25)
CACHE_INVALIDE = (None, None, None, 0, FLAG_DERRIERE)   # entrée jamais écrite : comme « derrière » (R22)
C_NOP, C_SET_TARGET, C_CLEAR, C_FILL_RECT, C_LINE, C_BLIT, C_SET_KEY, C_SWAP, C_WAIT_VBL, C_SET_STATE = range(10)
C_TRI_2D = 0x10
C_LOAD_TEX, C_TRI_TEX = 0x15, 0x16                    # étape 9b (§15.2) : seulement avec Moteur(tex=True)
CODES_TEX = (C_LOAD_TEX, C_TRI_TEX)
LONGUEURS_TEX = {**LONGUEURS, C_LOAD_TEX: 3, C_TRI_TEX: 19}   # LONGUEURS de l'étape 9 (0x15 et 0x16 cessent d'être inconnus)
C_SET_TEXT, C_GLYPH, C_CALL, C_VERTEX_TEX, C_TRI3_TEX, C_SET_TEX = 0x0A, 0x0B, 0x17, 0x18, 0x19, 0x1C      # rapport 18 : seulement avec Moteur(v2=True)
LONGUEURS_V2 = {**LONGUEURS_TEX, C_SET_TEXT: 5, C_GLYPH: 1, C_CALL: 4, C_VERTEX_TEX: 7, C_TRI3_TEX: 2, C_SET_TEX: 2}
CODES_GEO_V2 = CODES_GEO + (C_VERTEX_TEX, C_TRI3_TEX)
# bits de SET_STATE du rapport 18 (sans effet avec v2=False)
ST_PERSP, ST_FILTRE, ST_ETIQ = 1 << 6, 1 << 9, 1 << 10      # perspective ; filtrage par tramage ; étiquette dans Z[15:14] (valeur : bits 12:11)
TEX_MOTS_V2 = 8192                                    # mémoire de texture de la version 2 : 16 blocs de 512 texels (SET_TEX)
TEX_MOTS = 4096                                       # mémoire de texture : 4 096 texels RGB565 (4 BSRAM, §15.2)
# matrice de Bayer 4 × 4 du tramage (§15.1) : BAYER[py & 3][px & 3]
BAYER = ((0, 8, 2, 10), (12, 4, 14, 6), (3, 11, 1, 9), (15, 7, 13, 5))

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

    ÉTAPE 7 : GÉOMÉTRIE (SET_MATRIX 0x11 : 13 mots ; SET_VIEW 0x12 : 6 ; VERTEX 0x13 : 5 ; TRI 0x14 : 2 ; §10.3, §11.1, §11.2), seulement si
    Moteur(mem, geo=True) (geo=True impose tri_2d=True) ; avec geo=False (défaut) les codes 0x11-0x14 sont SAUTÉS avec leur longueur comme
    à l'étape 6 (comportement, compteurs et `acces` identiques ; GfxCard(etape >= 7) demande geo=True). Mots dans l'ordre :
      SET_MATRIX : m00 m01 m02 m10 m11 m12 m20 m21 m22 (Q2.14 signés : 16 384 = 1,0 ; −32 768 = −2,0) puis tx ty tz (16 bits signés) ;
      SET_VIEW   : cx cy (S12.4 signés) f (bits [9:0]) K (16 bits non signé) NEAR (bits [14:0]) ;
      VERTEX     : p = n (0-255) ; x y z (16 bits signés, repère de l'objet) ; c (RGB565) ;
      TRI        : p = i0 ; mot = {i1[15:8], i2[7:0]}.
    Valeurs au reset (§6.2) : matrice identité (m00 = m11 = m22 = 16 384, le reste 0), t = (0, 0, 0), cx = cy = 0, f = 256, K = 256,
    NEAR = 1. Attributs : m (9 entiers signés), t (3), cx, cy, f, K, near, cache (256 entrées (xs, ys, zs, c, drapeau)).
    RÈGLES CHOISIES QUE LE RAPPORT N'ÉCRIT PAS pour la géométrie (R21-R31) :
      R21 Un VERTEX calcule avec la matrice, la translation, la vue et NEAR EN VIGUEUR quand il s'exécute (ordre des commandes) et range le
          résultat dans le cache. SET_MATRIX et SET_VIEW ne touchent pas au cache : les sommets déjà rangés gardent leur projection ; il
          faut renvoyer les VERTEX après un nouveau SET_MATRIX. Un TRI ne relit ni la matrice, ni la vue, ni NEAR (le drapeau « derrière »
          est celui du VERTEX). Les rejets de géométrie ne dépendent donc que du cache.
      R22 Cache au reset : 256 entrées « invalides », qui se comportent comme « derrière » (ze ≤ NEAR) : un TRI qui en utilise une est rejeté
          (GFX_REJ + 1). Un VERTEX n remplace l'entrée n tout entière (xs, ys, zs, couleur, drapeau). Le matériel peut ne remettre à 0
          que 256 drapeaux « valide » (pas la RAM des données). SET_MATRIX / SET_VIEW / SET_STATE n'invalident rien.
      R23 Bits ignorés ou lus ainsi : l'octet p de SET_MATRIX et de SET_VIEW est ignoré ; f = mot & 0x3FF ; NEAR = mot & 0x7FFF ; cx, cy,
          m··, tx, ty, tz, x, y, z lus en entiers signés de 16 bits ; K en non signé 16 bits ; c = RGB565 tel quel (16 bits).
      R24 Calculs exacts, sans repli : produits m·x sur 32 bits signés, somme de trois produits + 8 192 sur 34 bits signés, décalage
          arithmétique de 14 (arrondi au plus proche, demi vers le haut), + t, puis SEULEMENT sat16 ; xe·f sur 26 bits signés (f ≤ 1 023) ;
          numérateur de qx, qy : |xe·f|·16 + (ze >> 1) < 2^29 (≤ 536 363 007) donc quotient sur 29 bits ; xs = cx + qx exact (31 bits
          signés suffisent) PUIS test « hors format ». Aucun wrap : une valeur hors de [−32 768, 32 767] est « hors format », jamais repliée.
      R25 VERTEX « derrière » (ze ≤ NEAR, compare signé : ze négatif ou nul est toujours derrière) : AUCUNE division ; xs, ys, zs valent
          None (inutilisés) ; la couleur est rangée quand même. VERTEX « hors format » (xs ou ys hors [−32 768, 32 767]) : les trois
          divisions ont eu lieu, le drapeau est « hors » ; xs, ys, zs sont rangés (exacts, non repliés) mais le TRI qui l'utilise est rejeté.
      R26 Un TRI est rejeté UNE SEULE fois (GFX_REJ + 1), quelle que soit la raison : sommet invalide ou derrière (R22, R25), hors format,
          puis D = 0, puis face arrière (R11 : l'ordre d'examen est celui-là ; une seule fois même si plusieurs raisons). Un TRI rejeté
          par le cache ne lit ni n'écrit la SDRAM. Indices égaux (i0 = i1…) : sommets confondus, D = 0, rejet.
      R27 Un TRI non rejeté par le cache est dessiné EXACTEMENT comme un TRI_2D de sommets (xs, ys, zs, c) des entrées i0, i1, i2 dans cet
          ordre (_tri_v : même tri_preparer, mêmes R11-R20 : boîte découpée, boîte vide = pas de rejet, échange des sommets 1 et 2 qui emporte
          z et couleur, ombrage plat = couleur de l'entrée i0 après l'échange, GFX_PIX…). zs est le z 16 bits non signé du sommet.
      R28 zs = min(65 535, floor_div(K·65 536, ze)) : K ≥ ze donne toujours 65 535 (sans division) ; K = 0 donne zs = 0 (jamais dessiné
          avec le test Z strict, puisque le tampon vaut au moins 0). Diviseur séquentiel : 29 pas pour qx et qy, 16 pour zs (voir
          div_sequentielle) : mêmes résultats que la division entière.
      R29 Une commande 0x11-0x14 dont les mots ne sont pas tous arrivés attend (R10) ; un TRI dont l'indice n'a jamais reçu de VERTEX : R22.
      R30 `acces` gagne (geo=True) : 'vtx' = VERTEX projetés (3 divisions), 'vtx_court' = VERTEX « derrière » ; les TRI rejetés par le cache
          comptent dans 'tri_court' (comme un rejet par D) ; seul gfx_card.py s'en sert (estimation du temps).
      R31 (conséquence des formules, pas un choix) Sens des faces : avec la caméra x vers la droite, y vers le haut, z vers l'avant (ys = cy − qy),
          un triangle (P0, P1, P2) de normale N = (P1 − P0) × (P2 − P0) (produit vectoriel sur les coordonnées x, y, z de la caméra) a D > 0 (face
          AVANT) exactement quand N · P0 < 0, c'est-à-dire quand sa normale pointe vers l'observateur. Pour un objet fermé, on écrit donc les triangles
          avec N dirigée VERS L'EXTÉRIEUR (c'est ce que fait CUBE_TRIS). Une matrice de déterminant < 0 (miroir) inverse le sens : ses faces avant
          sont éliminées avec SET_STATE[3] = 1.

    ÉTAPE 9 (§15) : TRAMAGE DE BAYER (9a, SET_STATE[4]) et TEXTURES (9b, LOAD_TEX 0x15 : 3 mots ; TRI_TEX 0x16 : 19 mots), seulement si
    Moteur(mem, tri_2d=True, geo=True, tex=True) (tex=True impose tri_2d=True). Avec tex=False (défaut) : 0x15 et 0x16 restent des codes
    INCONNUS (en-tête seul sauté, cerr + 1), le bit 4 de SET_STATE est SANS EFFET, `acces` et `compteurs` sont ceux de l'étape 8 : tout
    le comportement des étapes 5-8 est identique. Avec tex=True, le mot d'état garde ses 5 bits : [0] test Z, [1] écriture Z, [2] Gouraud,
    [3] faces arrière, [4] tramage. Mots : LOAD_TEX : en-tête {0x15, p}, base_h, base_l ; TRI_TEX : en-tête {0x16, p} puis 3 × (x, y, z, c, u, v)
    (x, y S12.4 signés ; z, u, v 16 bits non signés ; c RGB565 ; u, v en 1/256 de texel). Attributs : tex_mem (4 096 mots), tex_w, tex_h.
    RÈGLES CHOISIES QUE LE RAPPORT N'ÉCRIT PAS pour l'étape 9 (R32-R42, les mêmes dans le RTL et le modèle) :
      R32 Tramage (§15.1) : d = BAYER[py & 3][px & 3] avec (px, py) = coordonnées ABSOLUES du pixel dans la cible couleur (pas relatives à
          la boîte du triangle) ; il s'applique à TOUT pixel dont la couleur passe par R8, V8, B8 : triangle Gouraud (SET_STATE[2] = 1, avec
          TRI_2D ou TRI) et triangle texturé (TRI_TEX, plat ou Gouraud). Un triangle plat NON texturé garde c0 tel quel (le rapport le dit),
          même avec le bit 4. R5 = min(31, (R8 + (d >> 1)) >> 3), V6 = min(63, (V8 + (d >> 2)) >> 2), B5 comme R5. Les commandes 2D
          (CLEAR, FILL_RECT, LINE, BLIT) ne trament jamais (R4 : elles ignorent SET_STATE). Le bit 4 ne change ni le test Z, ni le Z écrit,
          ni GFX_PIX. [Conséquence à connaître : avec le tramage, un texel « exact » (C = 0xFFFF) peut sortir une unité plus haut que T ;
          sans tramage la modulation par 0xFFFF rend toujours le texel exact.]
      R33 Mémoire de texture : 4 096 mots de 16 bits, tous à 0 à la construction ; W = H = 8 au départ. Un reset du bus (reset()) remet
          W = H = 8 mais NE VIDE PAS la mémoire (le rapport : « un reset ne vide pas la mémoire » ; Moteur(tex_mem=…) permet de la garder
          quand l'objet est refait, c'est ce que fait GfxCard). Une texture jamais chargée est donc indéfinie (0 ici) : un programme fait
          toujours un LOAD_TEX avant de s'en servir.
      R34 LOAD_TEX : wl = p[1:0], hl = p[3:2] (p[7:4] ignorés), W = 8 << wl, H = 8 << hl (8, 16, 32, 64 : 16 combinaisons, jusqu'à 64 × 64
          = 4 096 texels). Adresse du texel (0, 0) = ((base_h & 0x3F) << 16) | base_l, SANS forcer le bit 0 (le rapport dit « adresse A16 »
          et ne parle pas de base paire ici ; une adresse impaire est donc permise) ; texel (tu, tv) lu à (adresse + tv·W + tu) & 0x3FFFFF
          (R9 : retour à 0 après 0x3FFFFF) et rangé à tex_mem[tv·W + tu]. Seuls les W × H premiers mots de tex_mem sont écrits ; les autres
          gardent leur contenu (ils ne sont jamais lus tant que W, H ne changent pas, et un LOAD_TEX qui agrandit la texture les réécrit).
          LOAD_TEX lit la SDRAM mais n'écrit rien : ni GFX_PIX, ni GFX_REJ, ni cerr. Il est exécuté dans l'ordre des commandes : un
          TRI_TEX qui le suit voit la nouvelle texture et les nouveaux W, H ; un LOAD_TEX qui lit une zone que des commandes précédentes
          ont écrite voit leur résultat (la SDRAM du modèle est à jour, comme le matériel : le moteur n'avance qu'à la fin de la commande).
      R35 TRI_TEX = TRI_2D (R11-R20 : mêmes rejets D = 0 et face arrière, un seul GFX_REJ + 1 par triangle ; boîte vide = pas un rejet ;
          mêmes règles haut-gauche, mêmes calculs exacts, wrap48, test Z strict, écriture de Z, GFX_PIX = couleur + Z écrit) avec deux
          attributs de plus u, v, interpolés comme z (attribut(u0, u1, u2) : gradients, origine, wrap48) ; valeur du pixel = min(max(a >> 16,
          0), 65 535). L'échange des sommets 1 et 2 emporte x, y, z, c, u ET v (R15). L'octet p de TRI_TEX est ignoré. Une cible vide
          (W = 0 ou H = 0) ne dessine rien comme pour TRI_2D.
      R36 Texel lu (au plus proche, répété, pas d'interpolation) : tu = (u_pixel >> 8) & (W − 1), tv = (v_pixel >> 8) & (H − 1) avec
          les W, H du dernier LOAD_TEX (le masque rend toute valeur de u, v valable : répétition en damier de la texture) ; T = tex_mem[tv·W + tu].
      R37 Modulation : T8 = rgb565_8(T) (recopie des bits de poids fort, §7.2) ; C8 = couleur du pixel sur 8 bits : en Gouraud
          (SET_STATE[2] = 1) R8, V8, B8 interpolés et bornés à [0, 255] comme au §11.3, sinon rgb565_8(c0 après l'échange des sommets) ;
          composante = (T8 × (C8 + 1)) >> 8 (C8 = 255 : le texel exact ; C8 = 0 : 0). Puis conversion en RGB565 avec ou sans tramage (R32).
      R38 TRI_TEX ne passe pas par la géométrie : VERTEX/TRI ne savent pas texturer (le rapport ne le prévoit pas) ; un programme 3D texturé
          envoie des TRI_TEX avec ses propres sommets projetés. Le cache de sommets, la matrice et la vue n'ont aucun effet sur TRI_TEX.
      R39 `acces` gagne (tex=True) : 'tex' = texels copiés par les LOAD_TEX (W × H chacun), 'tri_tex' = triangles texturés dessinés (setup
          fait : un sous-ensemble de 'tri' ; les rejetés et les boîtes vides comptent dans 'tri_court' comme pour TRI_2D). LOAD_TEX
          n'ajoute ni 'rafales' ni 'mots' (son coût est donné à part dans outils/gfx_card.py) : seul gfx_card.py s'en sert.
      R40 Un LOAD_TEX ou un TRI_TEX incomplet (fin de liste) attend les mots suivants (R10) ; avec tex=False, 0x15 et 0x16 sont des codes inconnus
          comme les autres : seul l'en-tête est sauté (cerr + 1) et les mots suivants sont lus comme des commandes.
      R41 Plan Z et plan couleur qui se recouvrent, test Z, SET_STATE de TRI_TEX : comme R17, R13. La texture (BSRAM) n'est jamais écrite
          par un triangle : texture et cible ne se recouvrent pas (la copie LOAD_TEX est faite une fois pour toutes).
      R42 Le résultat d'un TRI_TEX ne dépend pas de la voie de calcul : `rapide` (numpy) et `_tri_lent` (pixel par pixel) donnent les mêmes
          mots (testé dans outils/test_gfx_tex_emu.py, avec et sans tramage).

    ÉTAPE 9e (§15.3) : TRANSPARENCE 50 %, seulement si Moteur(…, transp=True) ; moy(a, b) = ((a & 0xF7DE) >> 1) + ((b & 0xF7DE) >> 1) (fonction
    moy565 : la moyenne de chaque composante RGB565, le bit de poids faible perdu : moy(x, x) peut valoir x − 1 ; moy(0xFFFF, 0xFFFF) = 0xF7DE).
    Avec transp=False (défaut) le bit 5 de SET_STATE (mot d'état de 6 bits utiles) et p[1] de BLIT sont SANS EFFET et `acces` n'a pas
    la clé 'trav' : tout le comportement de l'étape 9a-9b est identique.
      R43 Activation : triangles (TRI_2D, TRI, TRI_TEX) : SET_STATE[5] au moment du dessin du triangle (un SET_STATE ne change que les
          triangles qui le suivent) ; BLIT : p[1] de l'en-tête de CE BLIT (p[7:2] ignorés ; p[0] = KEY comme avant). CLEAR, FILL_RECT et LINE
          ne sont JAMAIS transparents (R4 : ils ignorent SET_STATE) ; le bit 5 ne change pas le parcours, le rejet, le test Z, le Z écrit, ni
          GFX_PIX / GFX_REJ (un pixel transparent compte comme un pixel écrit : couleur + Z éventuel ; la LECTURE de la cible ne compte pas).
      R44 Triangle : ordre dans un pixel = couleur calculée (plat c0 ou Gouraud ou texel modulé, avec ou sans tramage : le tramage est fait
          AVANT la moyenne) → test Z (strict) → moy(couleur calculée, couleur présente dans la cible à ce pixel AVANT cette écriture) →
          écriture de la couleur → écriture de Z (selon SET_STATE[1]). S'applique à TOUT triangle, y compris plat non texturé. La cible est
          lue pixel par pixel dans l'ordre du parcours (une rafale de plus par travée dans le matériel) : un pixel n'est jamais lu après
          avoir été écrit PAR LE MÊME triangle (chaque pixel est visité une fois), donc le résultat ne dépend pas de l'ordre des travées.
          Plan Z et plan couleur qui se recouvrent : comme R17 (non défini ; voie lente : la lecture de la cible suit les écritures
          précédentes du triangle, pixel par pixel).
      R45 BLIT p[1] = 1 : les pixels copiés sont ceux de R7 (source et destination dans leurs surfaces, KEY p[0] testé sur la couleur de la
          SOURCE, un pixel clé n'est pas écrit ni compté) ; chacun est écrit moy(source, destination) ; la source ET la destination sont lues
          en entier avant la 1re écriture (même surface qui se recouvre dans n'importe quel sens : chaque pixel de destination est mélangé
          avec sa valeur d'AVANT le BLIT, jamais avec un pixel déjà mélangé). p[1] = 0 : copie comme avant.
      R46 `acces` gagne (transp=True) : 'trav' = travées de triangle transparent (lignes de la boîte avec au moins un pixel dedans, avant le test Z) ;
          chaque BLIT p[1] = 1 compte en plus une rafale et n mots par ligne copiée (lecture de la destination) dans 'rafales' et 'mots'.
          Seul outils/gfx_card.py s'en sert (estimation du temps : COST_TRANSP_TRAV par travée et COST_TRANSP_BOX par pixel de la boîte, COST_BLIT_TRANSP_BURST par rafale de destination d'un BLIT p[1]) ; l'image n'en dépend pas.
    """

    def __init__(self, mem, tri_2d=False, geo=False, tex=False, tex_mem=None, transp=False, v2=None, uv_mem=None):
        self.mem = mem
        self.transp = transp            # étape 9e (§15.3) : SET_STATE[5] et BLIT p[1] ; sinon sans effet (R43)
        self.geo = geo
        self.tex = tex
        self.v2 = v2 = bool(transp and tex and geo) if v2 is None else v2       # rapport 18 : la carte complète est la version 2 (v2=False : comme avant)
        self.tri_2d = tri_2d or geo or tex
        self.longueurs = LONGUEURS_V2 if v2 else LONGUEURS_TEX if tex else LONGUEURS
        self.uv = uv_mem if uv_mem is not None else [(0, 0)] * 256              # u, v de chaque sommet du cache (VERTEX_TEX) : le reset ne les efface pas
        self.tex_mem = tex_mem if tex_mem is not None else [0] * (TEX_MOTS_V2 if v2 else TEX_MOTS)          # R33 : mémoire de texture, vidée seulement à la construction
        self._tex_tab = None            # tables R8, V8, B8 des 4 096 texels (numpy), refaites après un LOAD_TEX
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
        if self.geo:                    # étape 7 : valeurs au reset du §6.2 (matrice identité, vue, cache invalide : R22)
            self.m = [16384, 0, 0, 0, 16384, 0, 0, 0, 16384]
            self.t = [0, 0, 0]
            self.cx = self.cy = 0
            self.f = 256
            self.K = 256
            self.near = 1
            self.cache = [CACHE_INVALIDE] * 256
            self.acces.update({'vtx': 0, 'vtx_court': 0})
        if self.tex:                    # étape 9 : W = H = 8 au reset, la mémoire de texture est gardée (R33)
            self.tex_w = self.tex_h = 8
            self.tex_bloc = 0           # SET_TEX (v2) : 1er bloc de 512 texels de la texture
            self.acces.update({'tex': 0, 'tri_tex': 0})
        if self.transp:                 # étape 9e : travées de triangle dont la couleur de la cible est lue (R46)
            self.acces['trav'] = 0
        if self.v2:                     # rapport 18 : pour l'estimation du temps : lignes avec au moins un pixel dedans, pixels dedans, accès par pixel
            self.acces.update({'liste': 0, 'glyph': 0, 'v2_lignes': 0, 'v2_pixels': 0, 'v2_acces': 0})
        self.texte = [0, 0, 0xFFFF, 0, 0]      # SET_TEXT (v2) : x, y, couleur, couleur du fond, fond transparent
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
        fin_liste = 0                           # CALL (v2) : les mots buf[i : fin_liste] viennent d'une liste en SDRAM
        while i < len(buf):
            h = buf[i]
            code, p = h >> 8, h & 0xFF
            n = self.longueurs.get(code)
            if n is None:                       # code inconnu : l'en-tête seul est sauté
                self.compteurs['cerr'] += 1
                i += 1
                continue
            if i + n > len(buf):                # commande incomplète : on attend la suite
                break
            if code == C_CALL and self.v2:      # R50 : les mots de la liste sont exécutés à la place du CALL ; un CALL dans une liste est ignoré
                a = buf[i + 1:i + n]
                i += n
                # le CALL vient d'une liste si son en-tête en venait (R51) et qu'il reste ou non des mots de cette liste
                if i - n < fin_liste and i <= fin_liste:
                    continue
                if a[2]:
                    base = ((a[0] & 0x3F) << 16) | a[1]
                    liste = [int(v) for v in self._lire(base, a[2])]
                    buf[i:i] = liste
                    fin_liste = i + a[2]
                    self.acces['liste'] += a[2]
                continue
            if code not in CODES_3D or (self.tri_2d and code == C_TRI_2D) or (self.geo and code in CODES_GEO):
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
            if self.transp and p & 2:                       # 9e : p[1] (R43)
                self._blit(p & 1, _s16(a[0]), _s16(a[1]), _s16(a[2]), _s16(a[3]), _s16(a[4]), _s16(a[5]), True)
            else:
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
        elif code == C_SET_MATRIX:      # seulement avec geo=True
            self.m = [_s16(w) for w in a[:9]]
            self.t = [_s16(w) for w in a[9:12]]
        elif code == C_SET_VIEW:
            self.cx, self.cy = _s16(a[0]), _s16(a[1])
            self.f, self.K, self.near = a[2] & 0x3FF, a[3] & 0xFFFF, a[4] & 0x7FFF      # R23
        elif code == C_VERTEX:
            self._vertex(p, _s16(a[0]), _s16(a[1]), _s16(a[2]), a[3] & 0xFFFF)
        elif code == C_TRI:
            self._tri_cache(p, (a[0] >> 8) & 0xFF, a[0] & 0xFF)
        elif code == C_LOAD_TEX:        # seulement avec tex=True (voir execute)
            self._load_tex(p, ((a[0] & 0x3F) << 16) | a[1])
        elif code == C_TRI_TEX:
            self._tri_tex(a)
        elif code == C_SET_TEXT:        # v2 : position du caractère suivant et couleurs
            self.texte = [a[0], a[1], a[2], a[3], p & 1]
        elif code == C_GLYPH:           # v2 : caractère p, puis x := x + 8
            self._glyph(p)
        elif code == C_SET_TEX:         # v2 : texture utilisée = bloc p[3:0], taille a[0][3:0] (comme LOAD_TEX)
            self.tex_bloc = p & 15
            self.tex_w, self.tex_h = 8 << (a[0] & 3), 8 << ((a[0] >> 2) & 3)
        elif code == C_VERTEX_TEX:      # v2 : VERTEX, et u, v rangés avec le sommet
            self._vertex(p, _s16(a[0]), _s16(a[1]), _s16(a[2]), a[3] & 0xFFFF)
            self.uv[p] = (a[4] & 0xFFFF, a[5] & 0xFFFF)
        elif code == C_TRI3_TEX:        # v2 : TRI, mais le triangle est texturé
            self._tri_cache(p, (a[0] >> 8) & 0xFF, a[0] & 0xFF, True)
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

    _police = None

    def _glyph(self, car):
        """GLYPH (R52) : caractère 8 × 16 de la police du mode texte, coin en haut à gauche (x, y). Dessiné seulement s'il est ENTIER dans la cible ;
        x avance de 8 dans tous les cas. Un pixel à 0 prend la couleur du fond, ou n'est pas écrit si le fond est transparent."""
        if Moteur._police is None:
            Moteur._police = load_font()
        x, y, fg, bg, transp = self.texte
        self.texte[0] = (x + 8) & 0xFFFF
        self.acces['glyph'] += 1
        x, y = _s16(x), _s16(y)
        base, W, H = self.cible
        if x < 0 or y < 0 or x + 8 > W or y + 16 > H:
            return
        for j in range(16):
            bits = int(Moteur._police[16 * car + j])
            a = base + (y + j) * W + x
            self._rafales(a, 8)
            for k in range(8):
                if (bits >> (7 - k)) & 1:
                    self.mem[(a + k) & A16_MASK] = fg
                elif not transp:
                    self.mem[(a + k) & A16_MASK] = bg
                else:
                    continue
                self.compteurs['pix'] += 1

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

    def _blit(self, transp, sx, sy, w, h, dx, dy, moy=False):
        sbase, sW, sH = self.source
        tbase, tW, tH = self.cible
        if w <= 0 or h <= 0:
            return
        i0 = max(0, -sx, -dx)
        i1 = min(w, sW - sx, tW - dx)
        if i0 >= i1:
            return
        n = i1 - i0
        lignes = []                     # 1) toute la source est lue AVANT la première écriture (et, si moy, toute la destination aussi : R45)
        for j in range(h):
            ys, yd = sy + j, dy + j
            if 0 <= ys < sH and 0 <= yd < tH:
                a = sbase + ys * sW + sx + i0
                ad = tbase + yd * tW + dx + i0
                lignes.append((ad, self._lire(a, n), self._lire(ad, n) if moy else None))
                self._rafales(a, n)
                if moy:
                    self._rafales(ad, n)                          # la lecture de la destination : une rafale de plus par ligne
        ecrits = 0
        key = self.key
        for ad, vals, dest in lignes:   # 2) puis les écritures, ligne par ligne
            self._rafales(ad, n)
            if moy:                     # §15.3 : chaque pixel copié (après le test de KEY) est écrit moy(source, destination)
                sortie = [moy565(v, d) for v, d in zip(vals, dest)]
            else:
                sortie = vals
            if not transp:
                self._ecrire(ad, sortie)
                ecrits += n
                continue
            k = 0
            while k < n:                # transparence : des suites de pixels (de la SOURCE) différents de KEY
                if vals[k] == key:
                    k += 1
                    continue
                k2 = k
                while k2 < n and vals[k2] != key:
                    k2 += 1
                self._ecrire(ad + k, sortie[k:k2])
                ecrits += k2 - k
                k = k2
        self.compteurs['pix'] += ecrits

    # ---- TRI_2D (étape 6, §11) ----
    def _tri_2d(self, a):
        """Un TRI_2D (12 mots après l'en-tête) : §11.2 (rejets), §11.3 (setup, parcours), §11.4 (test Z), R11-R20."""
        self._tri_v([(_s16(a[4 * i]), _s16(a[4 * i + 1]), a[4 * i + 2] & 0xFFFF, a[4 * i + 3] & 0xFFFF) for i in range(3)])

    # ---- les textures (étape 9b, §15.2) ----
    def _load_tex(self, p, base):
        """LOAD_TEX (R34) : W = 8 << p[1:0], H = 8 << p[3:2] ; copie W × H mots de la SDRAM (à partir de `base`, modulo 2^22) dans tex_mem."""
        self.tex_w, self.tex_h = 8 << (p & 3), 8 << ((p >> 2) & 3)
        n = self.tex_w * self.tex_h
        vals = [int(v) & 0xFFFF for v in self._lire(base, n)]
        if self.v2 and self.tex_bloc:           # adresse = (512 × bloc) OU (indice) : le bloc doit être un multiple de la taille de la texture
            for k, v in enumerate(vals):
                self.tex_mem[(self.tex_bloc << 9) | k] = v
        else:
            self.tex_mem[0:n] = vals
        self._tex_tab = None
        self.acces['tex'] += n

    def _tri_tex(self, a):
        """Un TRI_TEX (18 mots après l'en-tête) : comme TRI_2D avec u, v en plus par sommet (R35)."""
        self._tri_v([(_s16(a[6 * i]), _s16(a[6 * i + 1]), a[6 * i + 2] & 0xFFFF, a[6 * i + 3] & 0xFFFF,
                      a[6 * i + 4] & 0xFFFF, a[6 * i + 5] & 0xFFFF) for i in range(3)], tex=True)

    def _tex_tables(self):
        """Tables numpy (R8, V8, B8 des 4 096 mots de la texture), refaites après chaque LOAD_TEX (voie rapide)."""
        if self._tex_tab is None:
            t = _np.asarray(self.tex_mem, dtype=_np.int64)
            r5, v6, b5 = (t >> 11) & 31, (t >> 5) & 63, t & 31
            self._tex_tab = ((r5 << 3) | (r5 >> 2), (v6 << 2) | (v6 >> 4), (b5 << 3) | (b5 >> 2))
        return self._tex_tab

    # ---- la géométrie (étape 7, §11.1, §11.2) ----
    def _vertex(self, n, x, y, z, c):
        """VERTEX : transformation, projection, rangement dans le cache (R21-R25, R28)."""
        xe, ye, ze = geo_transformer(self.m, self.t, x, y, z)
        xs, ys, zs, flag = geo_projeter(xe, ye, ze, self.cx, self.cy, self.f, self.K, self.near)
        self.cache[n] = (xs, ys, zs, c, flag)
        self.acces['vtx_court' if flag == FLAG_DERRIERE else 'vtx'] += 1

    def _tri_cache(self, i0, i1, i2, tex=False):
        """TRI : trois entrées du cache ; rejet si l'une est invalide, derrière ou hors format (R22, R26), sinon TRI_2D (R27)."""
        e = [self.cache[i0], self.cache[i1], self.cache[i2]]
        if any(en[4] != FLAG_OK for en in e):
            self.compteurs['rej'] += 1
            self.acces['tri_court'] += 1
            return
        self._tri_v([(en[0], en[1], en[2], en[3]) + (self.uv[k] if tex else ()) for en, k in zip(e, (i0, i1, i2))], tex=tex)

    def _tri_v(self, v, tex=False):
        """Un triangle de trois sommets (x, y S12.4 ; z 16 bits ; c RGB565 ; si tex : u, v 16 bits) : rejets D = 0 et face arrière (§11.2),
        setup (§11.3), dessin."""
        base, W, H = self.cible
        gouraud = bool(self.etat & 4)
        if tex and self.v2 and self.etat & ST_PERSP:                  # R47 : perspective : on interpole u·z et v·z (z est proportionnel à 1/profondeur)
            v = [(x, y, z, c, (u * z) >> 16, (t * z) >> 16) for (x, y, z, c, u, t) in v]
        st = tri_preparer(v, bool(self.etat & 8), W, H, gouraud, tex)      # §11.2 et §11.3
        if isinstance(st, str):                                       # rejeté : 'D0' (D = 0) ou 'dos' (face arrière)
            self.compteurs['rej'] += 1
            self.acces['tri_court'] += 1
            return
        if st.px_min > st.px_max or st.py_min > st.py_max:            # R12 : boîte vide, pas un rejet
            self.acces['tri_court'] += 1
            return
        self.acces['tri'] += 1
        if tex:
            self.acces['tri_tex'] += 1
        self.acces['boite'] += (st.px_max - st.px_min + 1) * (st.py_max - st.py_min + 1)
        n = W * H
        z0 = self.zbase
        chevauche = ((z0 - base) & A16_MASK) < n or ((base - z0) & A16_MASK) < n      # R17
        if self.rapide and not chevauche and _np is not None:
            self._tri_rapide(st, base, z0, W, gouraud, tex)
        else:
            self._tri_lent(st, base, z0, W, gouraud, tex)

    def _tri_lent(self, st, base, z0, W, gouraud, tex=False):
        """VOIE DE RÉFÉRENCE, pixel par pixel, comme le matériel parcourt la boîte (ligne par ligne, de gauche à droite).
        Pour chaque pixel : 3 fonctions d'arête (§11.3) → dedans ? → attributs (additions de wrap48) → test Z (§11.4) → couleur (Gouraud,
        texel modulé R37, tramage R32) → écritures."""
        mem = self.mem
        etat = self.etat
        tram = self.tex and bool(etat & 16)                           # R32 : le bit 4 n'a d'effet qu'avec tex=True
        transp = self.transp and bool(etat & 32)                      # R43 : le bit 5 n'a d'effet qu'avec transp=True
        trav = 0
        coul = gouraud or tex                                         # la couleur passe par R8, V8, B8 (sinon c0 telle quelle)
        flat = None if gouraud else st.v[0][3]                        # R14 : ombrage plat = c0 (après l'échange) ; texturé : c0 sur 8 bits (flat8)
        flat8 = rgb565_8(st.v[0][3]) if (tex and not gouraud) else None
        if tex:
            tw, th, tm = self.tex_w, self.tex_h, self.tex_mem
        ecrits = dedans = lignes = 0
        for py in range(st.py_min, st.py_max + 1):
            sy = 16 * py + 8
            trav_vue = False
            for px in range(st.px_min, st.px_max + 1):
                sx = 16 * px + 8
                if not st.dedans(sx, sy):
                    continue
                if not trav_vue:                                      # R46 : une travée (ligne avec au moins un pixel dedans)
                    trav_vue = True
                    trav += transp
                    lignes += 1
                dedans += 1
                ix, iy = px - st.px_min, py - st.py_min
                zp = min(max(w48(st.az[0] + iy * st.az[2] + ix * st.az[1]) >> 16, 0), 65535)
                if self.v2 and etat & ST_ETIQ:                        # R49 : étiquette (2 bits) devant Z[15:2]
                    zp = (((etat >> 11) & 3) << 14) | (zp >> 2)
                za = (z0 + py * W + px) & A16_MASK
                if etat & 1:                                          # §11.4 : z_pixel > Z_tampon, strict
                    if not zp > int(mem[za]):
                        continue
                if coul:
                    if gouraud:
                        r, g, b = (min(max(w48(c[0] + iy * c[2] + ix * c[1]) >> 16, 0), 255) for c in st.ac)
                    else:
                        r, g, b = flat8
                    if tex:
                        if self.v2 and etat & ST_PERSP:
                            up, vp = perspective(*(w48(c[0] + iy * c[2] + ix * c[1]) for c in (st.az, st.au, st.av)))
                        else:
                            up, vp = (min(max(w48(c[0] + iy * c[2] + ix * c[1]) >> 16, 0), 65535) for c in (st.au, st.av))
                        if self.v2 and etat & ST_FILTRE:              # R48 : décalage de −96, −32, +32 ou +96 / 256 de texel selon le pixel
                            up += 64 * (2 * ((px ^ py) & 1) + (py & 1)) - 96
                            vp += 64 * (((px ^ py) & 2) + ((py >> 1) & 1)) - 96
                        t8 = rgb565_8(int(tm[(self.tex_bloc << 9 if self.v2 else 0) | (((vp >> 8) & (th - 1)) * tw + ((up >> 8) & (tw - 1)))]))           # R36
                        r, g, b = (t8[0] * (r + 1)) >> 8, (t8[1] * (g + 1)) >> 8, (t8[2] * (b + 1)) >> 8      # R37
                    col = rgb8_565(r, g, b, BAYER[py & 3][px & 3] if tram else None)
                else:
                    col = flat
                ac = (base + py * W + px) & A16_MASK
                if transp:                                            # §15.3 / R44 : moy(couleur calculée, couleur présente dans la cible)
                    col = melange565(col, int(mem[ac]), (etat >> 7) & 3 if self.v2 else 0)
                mem[ac] = col
                ecrits += 1
                if etat & 2:
                    mem[za] = zp
                    ecrits += 1
        self.compteurs['pix'] += ecrits
        if transp:
            self.acces['trav'] += trav
        if self.v2:
            self._noter_v2(lignes, dedans, transp)

    def _noter_v2(self, lignes, dedans, transp):
        """Compteurs pour l'estimation du temps d'un triangle de la version 2 (chaque ligne : une rafale par accès)."""
        k = (self.etat & 1) + ((self.etat >> 1) & 1) + 1 + bool(transp)
        self.acces['v2_lignes'] += lignes
        self.acces['v2_pixels'] += dedans
        self.acces['v2_acces'] += k * (6.5 * lignes + 0.5 * dedans) if k > 1 else dedans + 3 * lignes

    def _tri_rapide(self, st, base, z0, W, gouraud, tex=False):
        """Même résultat que _tri_lent, ligne par ligne avec numpy (int64 : les débordements au-delà de 2^63 sont des multiples de 2^48
        après les produits, donc sans effet sur les 48 bits de poids faible : wrap48 final exact)."""
        etat = self.etat
        tram = self.tex and bool(etat & 16)
        coul = gouraud or tex
        transp = self.transp and bool(etat & 32)
        trav = 0
        i64 = _np.int64
        xs = _np.arange(st.px_min, st.px_max + 1, dtype=i64)
        sxv = 16 * xs + 8
        ix = xs - st.px_min
        flat = None if gouraud else st.v[0][3]
        flat8 = rgb565_8(st.v[0][3]) if (tex and not gouraud) else None
        if tex:
            ttr, ttg, ttb = self._tex_tables()
            tw, th = self.tex_w, self.tex_h
        bay = _np.asarray(BAYER, dtype=i64)
        M48, H47 = (1 << 48) - 1, 1 << 47
        ecrits = dedans = lignes = 0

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
            trav += transp                                            # R46 : une travée de plus
            lignes += 1
            dedans += int(idx.size)
            i0, i1 = int(idx[0]), int(idx[-1]) + 1                    # le dedans d'une ligne est une suite continue (convexe)
            iy = py - st.py_min
            zp = _np.clip(att(st.az, iy)[i0:i1] >> 16, 0, 65535)
            if self.v2 and etat & ST_ETIQ:                            # R49
                zp = (((etat >> 11) & 3) << 14) | (zp >> 2)
            ok = ins[i0:i1]
            a_col = base + py * W + st.px_min + i0
            a_z = z0 + py * W + st.px_min + i0
            if etat & 1:                                              # test Z : on lit les Z de la travée
                zt = _np.asarray(self._lire(a_z, i1 - i0), dtype=i64)
                ok = ok & (zp > zt)
                if not ok.any():
                    continue
            if coul:
                if gouraud:
                    r, g, b = (_np.clip(att(c, iy)[i0:i1] >> 16, 0, 255) for c in st.ac)
                else:
                    r, g, b = (_np.full(i1 - i0, c8, dtype=i64) for c8 in flat8)
                if tex:
                    if self.v2 and etat & ST_PERSP:                   # R47
                        up, vp = _perspective_np(*(att(c, iy)[i0:i1] for c in (st.az, st.au, st.av)))
                    else:
                        up, vp = (_np.clip(att(c, iy)[i0:i1] >> 16, 0, 65535) for c in (st.au, st.av))
                    if self.v2 and etat & ST_FILTRE:                  # R48
                        pxx = xs[i0:i1]
                        up = up + 64 * (2 * ((pxx ^ py) & 1) + (py & 1)) - 96
                        vp = vp + 64 * (((pxx ^ py) & 2) + ((py >> 1) & 1)) - 96
                    ti = ((vp >> 8) & (th - 1)) * tw + ((up >> 8) & (tw - 1))                  # R36
                    if self.v2:
                        ti = ti | (self.tex_bloc << 9)
                    r, g, b = (ttr[ti] * (r + 1)) >> 8, (ttg[ti] * (g + 1)) >> 8, (ttb[ti] * (b + 1)) >> 8      # R37
                if tram:
                    d = bay[py & 3][(xs[i0:i1] & 3)]
                    r5, v6, b5 = _np.minimum(31, (r + (d >> 1)) >> 3), _np.minimum(63, (g + (d >> 2)) >> 2), _np.minimum(31, (b + (d >> 1)) >> 3)
                else:
                    r5, v6, b5 = r >> 3, g >> 2, b >> 3
                col = (r5 << 11) | (v6 << 5) | b5
            else:
                col = _np.full(i1 - i0, flat, dtype=i64)
            if transp:                                                # §15.3 : moy(couleur calculée, couleur de la cible), lue pour toute la travée
                dst = _np.asarray(self._lire(a_col, i1 - i0), dtype=i64)
                col = _melange_np(col, dst, (etat >> 7) & 3 if self.v2 else 0)
            for r0, r1 in _suites(ok):                                # des suites de pixels écrits (toute la travée sans test Z)
                self._ecrire(a_col + r0, col[r0:r1].astype(_np.uint16).tolist())
                ecrits += r1 - r0
                if etat & 2:
                    self._ecrire(a_z + r0, zp[r0:r1].astype(_np.uint16).tolist())
                    ecrits += r1 - r0
        self.compteurs['pix'] += ecrits
        if transp:
            self.acces['trav'] += trav
        if self.v2:
            self._noter_v2(lignes, dedans, transp)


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


def moy565(a, b):
    """§15.3 : moyenne à 50 % de deux couleurs RGB565, composante par composante, le bit de poids faible de chacune est perdu :
    ((a & 0xF7DE) >> 1) + ((b & 0xF7DE) >> 1). Le masque 0xF7DE retire le bit de poids faible de R5 (bit 11), de V6 (bit 5) et de B5 (bit 0) :
    chaque composante c devient c >> 1, sans emprunter de bit au champ voisin ; chaque composante vaut (ca >> 1) + (cb >> 1), donc deux
    composantes impaires perdent 1 par rapport à la vraie moyenne ; la somme ne déborde jamais (≤ 0xF7DE)."""
    return ((a & 0xF7DE) >> 1) + ((b & 0xF7DE) >> 1)


def melange565(s, d, mode):
    """Mélange (SET_STATE[5] = 1) de la couleur calculée s et de la couleur de la cible d ; mode = SET_STATE[8:7] :
    0 : moy(s, d) (50 %, comme avant) ; 1 : moy(moy(s, d), d) (25 % de s) ; 2 : moy(moy(s, d), s) (75 % de s) ;
    3 : additif, chaque composante min(max, s + d)."""
    if mode == 3:
        r5, v6, b5 = (s >> 11) + (d >> 11), ((s >> 5) & 63) + ((d >> 5) & 63), (s & 31) + (d & 31)
        return (min(31, r5) << 11) | (min(63, v6) << 5) | min(31, b5)
    e = moy565(s, d)
    return e if mode == 0 else moy565(e, d if mode == 1 else s)


def _melange_np(s, d, mode):
    """melange565 sur des tableaux numpy."""
    if mode == 3:
        return ((_np.minimum(31, (s >> 11) + (d >> 11)) << 11) | (_np.minimum(63, ((s >> 5) & 63) + ((d >> 5) & 63)) << 5)
                | _np.minimum(31, (s & 31) + (d & 31)))
    e = moy565(s, d)
    return e if mode == 0 else moy565(e, d if mode == 1 else s)


INV_PERSP = [(1 << 28) // (2049 + 2 * m) for m in range(1024)]      # 1/x au milieu de chaque intervalle


def perspective(Z, U, V):
    """Correction de perspective d'un pixel (R47). Z, U, V : attributs interpolés (16.16) de z, u·z / 65 536 et v·z / 65 536.
    u = U / Z, calculé par une table : Z est décalé de s bits pour que son bit 31 vaille 1, m = ses 10 bits suivants, puis
    u = (min(2^17 - 1, (U << s) >> 15) · INV_PERSP[m]) >> 17. Z < 65 536 est remplacé par 65 536 ; U, V < 0 par 0.
    Rend (u, v) en 1/256 de texel (17 bits : seuls les 14 bits de poids faible servent ensuite, la texture se répète)."""
    Z = Z if Z >= 65536 else 65536
    s = 32 - Z.bit_length()
    k = INV_PERSP[((Z << s) >> 21) & 1023]
    return tuple((min((1 << 17) - 1, (max(A, 0) << s) >> 15) * k) >> 17 for A in (U, V))


def _perspective_np(Z, U, V):
    """perspective() sur des tableaux numpy int64 (Z < 2^32, U et V < 2^32 : pas de débordement)."""
    Z = _np.maximum(Z, 65536)
    s = 31 - _np.floor(_np.log2(Z.astype(_np.float64))).astype(_np.int64)        # exact : 2^32 < 2^53
    k = _np.asarray(INV_PERSP, dtype=_np.int64)[((Z << s) >> 21) & 1023]
    return tuple((_np.minimum((1 << 17) - 1, (_np.maximum(A, 0) << s) >> 15) * k) >> 17 for A in (U, V))


def rgb565_8(c):
    """RGB565 → (R8, V8, B8) par recopie des bits de poids fort (§7.2) : {R5, R5[4:2]}, {V6, V6[5:4]}, {B5, B5[4:2]}."""
    r5, v6, b5 = (c >> 11) & 31, (c >> 5) & 63, c & 31
    return (r5 << 3) | (r5 >> 2), (v6 << 2) | (v6 >> 4), (b5 << 3) | (b5 >> 2)


def rgb8_565(r, g, b, d=None):
    """R8, V8, B8 → RGB565 : sans tramage {R8[7:3], V8[7:2], B8[7:3]} (§11.3) ; avec tramage (d = BAYER[py & 3][px & 3], §15.1) :
    R5 = min(31, (R8 + (d >> 1)) >> 3), V6 = min(63, (V8 + (d >> 2)) >> 2), B5 = min(31, (B8 + (d >> 1)) >> 3)."""
    if d is None:
        return ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)
    return (min(31, (r + (d >> 1)) >> 3) << 11) | (min(63, (g + (d >> 2)) >> 2) << 5) | min(31, (b + (d >> 1)) >> 3)


# ---- le calcul de la géométrie : §11.1 (transformation, projection), en entiers exacts ----
def sat16(v):
    """sat16 (§11.1) : saturation à [−32 768, 32 767]."""
    return -32768 if v < -32768 else (32767 if v > 32767 else v)


def geo_transformer(m, t, x, y, z):
    """§11.1 : xe = sat16(((m00·x + m01·y + m02·z + 8192) >> 14) + tx), idem ye (m10-m12, ty) et ze (m20-m22, tz).
    m : 9 entiers signés (Q2.14, ligne par ligne) ; t : 3 entiers signés ; x, y, z : entiers signés de 16 bits. Rend (xe, ye, ze)."""
    return (sat16(((m[0] * x + m[1] * y + m[2] * z + 8192) >> 14) + t[0]),
            sat16(((m[3] * x + m[4] * y + m[5] * z + 8192) >> 14) + t[1]),
            sat16(((m[6] * x + m[7] * y + m[8] * z + 8192) >> 14) + t[2]))


def geo_projeter(xe, ye, ze, cx, cy, f, K, near):
    """§11.1 : projection d'un sommet (xe, ye, ze) vu de la caméra. Rend (xs, ys, zs, drapeau) :
      ze ≤ near            → (None, None, None, FLAG_DERRIERE)    (aucune division : R25)
      sinon                → qx = sgn(xe·f)·⌊(|xe·f|·16 + (ze >> 1)) / ze⌋  (arrondi au plus proche, sur la valeur absolue), idem qy,
                             xs = cx + qx, ys = cy − qy (S12.4, ys vers le bas), zs = min(65 535, ⌊K·65 536 / ze⌋) ;
                             drapeau FLAG_HORS si xs ou ys sort de [−32 768, 32 767] (|x| ou |y| ≥ 2 048 pixels), sinon FLAG_OK.
    Les trois divisions sont des divisions entières de naturels (diviseur ze ≥ 1) : div_sequentielle donne les mêmes quotients."""
    if ze <= near:
        return None, None, None, FLAG_DERRIERE
    nx, ny = xe * f, ye * f
    qx = ((abs(nx) * 16 + (ze >> 1)) // ze) * (1 if nx > 0 else -1 if nx < 0 else 0)
    qy = ((abs(ny) * 16 + (ze >> 1)) // ze) * (1 if ny > 0 else -1 if ny < 0 else 0)
    xs, ys = cx + qx, cy - qy
    zs = 65535 if K >= ze else (K * 65536) // ze
    flag = FLAG_HORS if not (-32768 <= xs <= 32767 and -32768 <= ys <= 32767) else FLAG_OK
    return xs, ys, zs, flag


def div_sequentielle(n, d, nb):
    """Division SÉQUENTIELLE (décalage-soustraction, « restoring ») que le matériel peut faire à raison d'un bit de quotient par cycle de
    clk_core : n naturel sur nb bits, d ≥ 1. À chaque pas, de i = nb − 1 à 0 : r = 2·r + n[i] ; si r ≥ d : r = r − d et q[i] = 1.
    Rend (q, r) avec q = n // d et r = n % d, EXACTEMENT. Registre de reste : r < d, donc 2·r + 1 < 2·d : une bascule de plus que d.
    Pour geo_projeter : nb = 29 pour qx et qy (numérateur ≤ 536 363 007 < 2^29), diviseur ze sur 15 bits ; pour zs : si K < ze,
    K·65 536 = {K, 16 zéros} : on part de r = K (déjà < ze) et on fait 16 pas avec des 0 (quotient sur 16 bits) ; si K ≥ ze : 65 535."""
    assert d >= 1 and 0 <= n < (1 << nb)
    q = r = 0
    for i in range(nb - 1, -1, -1):
        r = (r << 1) | ((n >> i) & 1)
        if r >= d:
            r -= d
            q |= 1 << i
    return q, r


def geo_zs_sequentiel(K, ze):
    """zs = min(65 535, K·65 536 // ze) par la méthode du matériel (voir div_sequentielle) : K ≥ ze → 65 535, sinon 16 pas depuis r = K."""
    if K >= ze:
        return 65535
    q, r = 0, K                                           # r = K < ze : les 16 premiers pas de K·65 536 / ze sont déjà faits (quotient 0)
    for _ in range(16):                                   # 16 pas avec des bits 0 du numérateur
        r <<= 1
        q <<= 1
        if r >= ze:
            r -= ze
            q |= 1
    return q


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


def tri_preparer(v, cull, W, H, gouraud, tex=False):
    """§11.2 + §11.3. v = [(x, y, z, c)] × 3 (x, y entiers S12.4 signés ; z 16 bits ; c RGB565). cull = faces arrière éliminées.
    W, H : cible couleur. Rend 'D0' (D = 0 : rejet), 'dos' (D < 0 avec élimination : rejet) ou un TriSetup.
    tex = True (§15.2) : chaque sommet a deux valeurs de plus (x, y, z, c, u, v), u, v 16 bits non signés ; elles suivent l'échange des
    sommets 1 et 2 et le setup calcule leurs attributs st.au, st.av comme celui de z."""
    (x0, y0), (x1, y1), (x2, y2) = v[0][:2], v[1][:2], v[2][:2]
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
        st.au = st.av = None
        if tex:                                                       # §15.2 : u, v interpolés exactement comme z
            st.au = attribut(v[0][4], v[1][4], v[2][4])
            st.av = attribut(v[0][5], v[1][5], v[2][5])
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
                    codes_3d=CODES_3D, tex=False, avec_tex=False, transp=False):
    """Liste aléatoire de commandes 2D (mots de 16 bits) pour comparer le RTL au modèle : n commandes COMPLÈTES (+ des SET_TARGET
    d'accompagnement), toutes les commandes 2D, des coordonnées en partie hors cible (jusqu'à ±32 768), des w et h négatifs ou nuls,
    des BLIT recouvrants (même surface en source et en cible), de la transparence, des codes inconnus et des codes 3D sautés.

    rng : random.Random. surfaces : liste de (base, W, H) (W pair, base paire, hors de toute autre surface de la liste : une
    cible et une source DIFFÉRENTES ne se recouvrent jamais en mémoire, sinon le générateur remet la source = la cible). Le plan Z
    prend la base d'une des surfaces (n'importe laquelle : sa taille est celle de la cible couleur). Les couleurs viennent d'une
    petite palette (et KEY aussi) pour que la transparence se produise. avec_swap / avec_vbl / avec_3d / avec_inconnus : mettre à
    False pour retirer ces commandes (SWAP p[0] = 1 et WAIT_VBL font attendre le blanking vertical). extremes : probabilité d'une
    coordonnée ou d'une taille aux bornes 16 bits (±32 768) : 0 pour des bancs RTL où un LINE de 65 000 pas coûterait trop cher
    (les LINE n'ont des extrêmes que 4 fois moins souvent).
    Étape 9 : tex = True : 0x15 et 0x16 ne sont plus tirés comme codes INCONNUS (ils sont connus) ; avec_tex = True (implique tex) : des
    LOAD_TEX (adresse = une surface de la liste, W et H quelconques) et des TRI_TEX (sommets près de la cible) sont tirés en plus, et les
    SET_STATE ont 5 bits (tramage). Avec tex = avec_tex = False (défaut) la suite de nombres tirés est celle de l'étape 8.
    Étape 9e : transp = True : les SET_STATE ont 6 bits (bit 5 = transparence) et les BLIT ont p[1] au hasard (p ∈ 0-3) ; avec transp = False
    (défaut) la suite de nombres tirés est celle de l'étape 9a-9b."""
    tex = tex or avec_tex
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
            words.extend([_hdr(C_BLIT, rng.randrange(4 if transp else 2)), sx & 0xFFFF, sy & 0xFFFF, w & 0xFFFF, h & 0xFFFF, dxx & 0xFFFF, dyy & 0xFFFF])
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
            words.extend([_hdr(C_SET_STATE), rng.randrange(64 if transp else 32 if avec_tex else 16)])
        elif r < 0.91:
            words.append(_hdr(C_NOP, rng.randrange(256)))
        elif r < 0.95:
            if avec_inconnus:
                code = rng.choice([c for c in range(0x0A, 0x10)] + [c for c in range(0x17 if tex else 0x15, 0x100)])
                if tex and code in (C_SET_TEXT, C_GLYPH, C_CALL, C_VERTEX_TEX, C_TRI3_TEX, C_SET_TEX):
                    code += 0x20                            # codes connus de la version 2 (rapport 18)
                words.append(_hdr(code, rng.randrange(256)))
        else:
            if avec_tex and rng.random() < 0.5:                # étape 9b : LOAD_TEX ou TRI_TEX
                if rng.random() < 0.4:
                    b = rng.choice(surfaces)[0] + rng.choice((0, 0, 1, rng.randrange(0, 5000)))
                    words.extend([_hdr(C_LOAD_TEX, rng.randrange(256)), (b >> 16) & 0x3F, b & 0xFFFF])
                else:
                    sx_, sy_ = max(W, 1) * 16, max(H, 1) * 16
                    pts = [(rng.randrange(-sx_ // 8, sx_ + sx_ // 8), rng.randrange(-sy_ // 8, sy_ + sy_ // 8), rng.randrange(65536),
                            couleur(), rng.randrange(65536), rng.randrange(65536)) for _ in range(3)]
                    words.extend(tri_tex_mots(*pts, p=rng.randrange(256)))
            elif avec_3d:
                code = rng.choice(codes_3d)   # codes_3d : ceux que l'appelant veut voir (le banc 2D de l'étape 6 retire 0x10)
                words.extend([_hdr(code, rng.randrange(256))] + [rng.randrange(65536) for _ in range(LONGUEURS[code] - 1)])
    return words


def load_tex_mots(w, h, base, p_haut=0):
    """Les 3 mots d'un LOAD_TEX (§15.2) : w, h parmi 8, 16, 32, 64 ; base = adresse A16 du texel (0, 0) ; p_haut = bits p[7:4] (ignorés)."""
    wl, hl = {8: 0, 16: 1, 32: 2, 64: 3}[w], {8: 0, 16: 1, 32: 2, 64: 3}[h]
    return [_hdr(C_LOAD_TEX, ((p_haut & 15) << 4) | (hl << 2) | wl), (base >> 16) & 0x3F, base & 0xFFFF]


def tri_tex_mots(v0, v1, v2, p=0):
    """Les 19 mots d'un TRI_TEX (§15.2) : en-tête 0x16pp, puis x, y, z, couleur, u, v de chaque sommet ; chaque sommet = (x, y, z, c, u, v) :
    x, y entiers S12.4 ; z 0-65 535 ; c RGB565 ; u, v 0-65 535 (1/256 de texel)."""
    w = [_hdr(C_TRI_TEX, p)]
    for (x, y, z, c, u, v) in (v0, v1, v2):
        w += [x & 0xFFFF, y & 0xFFFF, z & 0xFFFF, c & 0xFFFF, u & 0xFFFF, v & 0xFFFF]
    return w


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


def triangles_tex_aleatoires(rng, n, w, h, tw=32, th=32, avec_tramage=True, avec_transp=False, **kw):
    """Liste aléatoire de TRI_TEX (et de SET_STATE à 5 bits) pour comparer le RTL au modèle (étape 9b) : les MÊMES triangles que
    triangles_aleatoires (normal, minuscule, allongé, hors écran, voisins, extrême, rejets, dos : mêmes réglages **kw), chaque sommet
    recevant en plus (u, v) : 40 % du temps une texture « dans la texture » (u, v dans [0, tw·256) × [0, th·256), pentes douces),
    30 % du temps des valeurs au hasard sur 16 bits, 30 % aux extrêmes (0, 65 535, quelques unités des bornes). Les SET_STATE
    gagnent un bit 4 au hasard (si avec_tramage) et, si avec_transp (étape 9e), un bit 5 au hasard (tirage fait APRÈS celui du bit 4 : la suite
    reste celle de 9b quand avec_transp = False). tw, th : taille de la texture chargée par le programme (ne sert qu'aux u, v tirés)."""
    mots = triangles_aleatoires(rng, n, w, h, **kw)
    out, i = [], 0
    while i < len(mots):
        code = mots[i] >> 8
        if code == C_SET_STATE:
            e = mots[i + 1]
            e = (e | 16) if avec_tramage and rng.random() < 0.5 else (e & 15)
            if avec_transp and rng.random() < 0.5:
                e |= 32
            out += [mots[i], e]
            i += 2
        else:                                                   # TRI_2D : 13 mots
            assert code == C_TRI_2D
            ext = (0, 65535, 1, 65534, 255, 256, 32767, 32768)
            r = rng.random()
            sommets = []
            for k in range(3):
                x, y, z, c = mots[i + 1 + 4 * k:i + 5 + 4 * k]
                if r < 0.4:
                    u, v = rng.randrange(tw * 256), rng.randrange(th * 256)
                elif r < 0.7:
                    u, v = rng.randrange(65536), rng.randrange(65536)
                else:
                    u, v = rng.choice(ext), rng.choice(ext)
                sommets.append((x, y, z, c, u, v))
            out += tri_tex_mots(*sommets, p=rng.randrange(256))
            i += 13
    return out


# ---- les commandes de l'étape 7 (mots) et le cube de la démo ----
def texte_mots(x, y, texte, couleur=0xFFFF, fond=0, transparent=False):
    """SET_TEXT (5 mots) puis un GLYPH (1 mot) par caractère (rapport 18). `texte` : str (codes < 256) ou bytes."""
    t = texte if isinstance(texte, (bytes, bytearray)) else texte.encode('cp437', 'replace')
    return [_hdr(C_SET_TEXT, int(transparent)), x & 0xFFFF, y & 0xFFFF, couleur, fond] + [_hdr(C_GLYPH, c) for c in t]


def call_mots(base, n):
    """CALL (4 mots, rapport 18) : exécute les n mots de commandes rangés à partir de l'adresse A16 `base` (n = 0 : rien)."""
    return [_hdr(C_CALL), (base >> 16) & 0x3F, base & 0xFFFF, n & 0xFFFF]


def set_tex_mots(bloc, w, h):
    """SET_TEX (2 mots, rapport 18) : la texture utilisée commence au bloc `bloc` (0-15, 512 texels par bloc) et mesure w × h."""
    t = {8: 0, 16: 1, 32: 2, 64: 3}
    return [_hdr(C_SET_TEX, bloc & 15), (t[h] << 2) | t[w]]


def vertex_tex_mots(n, x, y, z, c, u, v):
    """VERTEX_TEX (7 mots, rapport 18) : comme VERTEX, avec u, v (1/256 de texel)."""
    return [_hdr(C_VERTEX_TEX, n), x & 0xFFFF, y & 0xFFFF, z & 0xFFFF, c & 0xFFFF, u & 0xFFFF, v & 0xFFFF]


def tri3_tex_mots(i0, i1, i2):
    """TRI3_TEX (2 mots, rapport 18) : comme TRI, mais le triangle est texturé (sommets donnés par VERTEX_TEX)."""
    return [_hdr(C_TRI3_TEX, i0), ((i1 & 0xFF) << 8) | (i2 & 0xFF)]


def set_matrix_mots(m, t):
    """SET_MATRIX (13 mots) : m = 9 entiers Q2.14 (ligne par ligne), t = (tx, ty, tz)."""
    return [_hdr(C_SET_MATRIX)] + [v & 0xFFFF for v in m] + [v & 0xFFFF for v in t]


def set_view_mots(cx, cy, f, K, near):
    """SET_VIEW (6 mots) : cx, cy en S12.4 (1/16 de pixel), f focale en pixels (0-1 023), K (16 bits), NEAR (0-32 767)."""
    return [_hdr(C_SET_VIEW), cx & 0xFFFF, cy & 0xFFFF, f & 0xFFFF, K & 0xFFFF, near & 0xFFFF]


def vertex_mots(n, x, y, z, c):
    """VERTEX (5 mots) : n = numéro dans le cache (0-255), x, y, z entiers 16 bits signés, c = RGB565."""
    return [_hdr(C_VERTEX, n), x & 0xFFFF, y & 0xFFFF, z & 0xFFFF, c & 0xFFFF]


def tri_mots(i0, i1, i2):
    """TRI (2 mots) : en-tête avec p = i0, puis {i1, i2}."""
    return [_hdr(C_TRI, i0), ((i1 & 0xFF) << 8) | (i2 & 0xFF)]


def rot_flottant(rx=0.0, ry=0.0, rz=0.0, echelle=1.0):
    """Matrice de rotation 3 × 3 en FLOTTANTS (angles en DEGRÉS) : R = Rz·Ry·Rx (on tourne d'abord autour de x, puis y, puis z), × échelle.
    Repère de la caméra : x vers la droite, y vers le haut, z vers l'avant (vers la scène). Sert de référence indépendante dans les tests."""
    import math
    a, b, c = (math.radians(v) for v in (rx, ry, rz))
    ca, sa, cb, sb, cc, sc = math.cos(a), math.sin(a), math.cos(b), math.sin(b), math.cos(c), math.sin(c)
    Rx = [[1, 0, 0], [0, ca, -sa], [0, sa, ca]]
    Ry = [[cb, 0, sb], [0, 1, 0], [-sb, 0, cb]]
    Rz = [[cc, -sc, 0], [sc, cc, 0], [0, 0, 1]]
    mul = lambda A, B: [[sum(A[i][k] * B[k][j] for k in range(3)) for j in range(3)] for i in range(3)]
    R = mul(Rz, mul(Ry, Rx))
    return [[echelle * v for v in row] for row in R]


def matrice_rotation(rx=0.0, ry=0.0, rz=0.0, echelle=1.0):
    """Les 9 coefficients Q2.14 (entiers signés : 16 384 = 1,0) de rot_flottant, arrondis au plus proche et bornés à [−32 768, 32 767]."""
    return [max(-32768, min(32767, int(round(v * 16384)))) for row in rot_flottant(rx, ry, rz, echelle) for v in row]


CUBE_COULEURS = []                      # une couleur RGB565 par sommet (Gouraud : dégradés entre les coins)
CUBE_TRIS = []                          # 12 triangles (i0, i1, i2) ; sens tel que D > 0 quand la face regarde la caméra (voir _cube_init)


def cube_sommet(k, taille):
    """Sommet n° k (0-7) du cube : bits (4·bx + 2·by + bz) → (±taille, ±taille, ±taille)."""
    return (taille if k & 4 else -taille, taille if k & 2 else -taille, taille if k & 1 else -taille)


def _cube_init():
    for k in range(8):
        r, g, b = 8 + 23 * ((k >> 2) & 1), 14 + 47 * ((k >> 1) & 1), 8 + 23 * (k & 1)
        CUBE_COULEURS.append((r << 11) | (g << 5) | b)
    for a in range(3):                                # axe de la face
        for sg in (-1, 1):
            u, v = [i for i in range(3) if i != a]
            coins = []
            for (cu, cv) in ((-1, -1), (1, -1), (1, 1), (-1, 1)):           # tour de la face
                p = [0, 0, 0]
                p[a], p[u], p[v] = sg, cu, cv
                coins.append(4 * (p[0] > 0) + 2 * (p[1] > 0) + (p[2] > 0))
            n = [0, 0, 0]
            n[a] = sg                                  # normale sortante
            for t in ((coins[0], coins[1], coins[2]), (coins[0], coins[2], coins[3])):
                P = [cube_sommet(k, 1) for k in t]
                d1 = [P[1][i] - P[0][i] for i in range(3)]
                d2 = [P[2][i] - P[0][i] for i in range(3)]
                N = (d1[1] * d2[2] - d1[2] * d2[1], d1[2] * d2[0] - d1[0] * d2[2], d1[0] * d2[1] - d1[1] * d2[0])
                CUBE_TRIS.append(t if sum(N[i] * n[i] for i in range(3)) > 0 else (t[0], t[2], t[1]))


_cube_init()


def cube_matrice(angle, echelle=1.0, centre=(0, 0, 700), axes=(1.0, 2.0, 0.0)):
    """SET_MATRIX d'un cube qui a tourné de angle × axes degrés autour de x, y, z (rx = axes[0]·angle…), × échelle, centré en `centre`."""
    return set_matrix_mots(matrice_rotation(axes[0] * angle, axes[1] * angle, axes[2] * angle, echelle), centre)


def cube_vertex_mots(taille=150, n0=0):
    """Les 8 VERTEX du cube (5 mots chacun), numéros n0 à n0 + 7 dans le cache, couleurs CUBE_COULEURS."""
    w = []
    for k in range(8):
        w += vertex_mots(n0 + k, *cube_sommet(k, taille), CUBE_COULEURS[k])
    return w


def cube_tri_mots(n0=0):
    """Les 12 TRI du cube (2 mots chacun) : les faces qui regardent la caméra sont dessinées (D > 0), les autres sont des faces arrière."""
    w = []
    for (i, j, k) in CUBE_TRIS:
        w += tri_mots(n0 + i, n0 + j, n0 + k)
    return w


def cube(angle, taille=150, echelle=1.0, centre=(0, 0, 700), axes=(1.0, 2.0, 0.0), n0=0):
    """Un cube plein pour la démo : SET_MATRIX (13 mots) + 8 VERTEX (40) + 12 TRI (24) = 77 mots. angle en DEGRÉS (le cube tourne de
    axes[0]·angle autour de x, axes[1]·angle autour de y, axes[2]·angle autour de z), arête = 2 × taille × échelle (unités de l'objet),
    centre = (tx, ty, tz) dans le repère de la caméra, sommets n0 à n0 + 7 du cache. Le SET_VIEW (focale, centre de l'écran, K, NEAR)
    et SET_STATE ne sont pas dedans : à envoyer avant (voir vue_640x360)."""
    return cube_matrice(angle, echelle, centre, axes) + cube_vertex_mots(taille, n0) + cube_tri_mots(n0)


def vue_ecran(w=640, h=360, f=400, K=320, near=1):
    """SET_VIEW pour une cible de w × h pixels : centre de l'écran au milieu (S12.4 : 16 × pixels), focale f, K, NEAR."""
    return set_view_mots(16 * (w // 2), 16 * (h // 2), f, K, near)


def scene_aleatoire(rng, n=8, w=640, h=360, base=0, zbase=0x080200, avec_etat=True, extremes=0.06):
    """Scène 3D aléatoire (liste COMPLÈTE de mots de commandes) pour comparer le RTL au modèle (étape 7) : SET_TARGET (cible couleur
    base, w, h ; plan Z zbase), SET_STATE, CLEAR couleur + Z, SET_VIEW, puis n objets. Le plan Z (zbase, w × h) ne doit pas recouvrir
    la cible couleur (R17). Chaque objet = SET_MATRIX (rotation quelconque × échelle, parfois une matrice absurde ou aux bornes
    ±2,0 ; translation parfois très grande) + des VERTEX + des TRI. Les cas, tirés au hasard :
      cube       : le cube de la démo (8 VERTEX, 12 TRI, faces arrière), près ou loin, parfois à cheval sur le plan proche ;
      nuage      : 3 à 30 sommets quelconques et des triangles pris au hasard parmi eux (indices répétés, sommets jamais envoyés) ;
      plan proche: des sommets calculés pour que ze vaille NEAR − 1, NEAR, NEAR + 1, NEAR + 2 (rejet « ze ≤ NEAR » juste au bord), des
                   triangles en éventail autour ;
      grand      : sommets très loin de l'axe ou presque dans le plan de la caméra : hors format S12.4 (|x| ≥ 2 048 pixels), saturations
                   sat16 de xe, ye, ze, zs saturé à 65 535 ;
      cache      : les mêmes sommets redessinés avec d'autres SET_STATE (élimination des faces arrière ou non, Gouraud ou plat), VERTEX
                   écrasés par d'autres objets (mêmes numéros), triangles qui sortent de l'écran.
    avec_etat : intercaler des SET_STATE aléatoires ; sinon l'état reste 0x000F (test Z, écriture Z, Gouraud, faces arrière).
    Toutes les valeurs sont des entiers 16 bits ; déterministe pour une graine donnée (rng : random.Random)."""
    words = []
    words += _set_target(0, (base, w, h)) + _set_target(1, (zbase, w, h)) + [_hdr(C_SET_STATE), 0x000F]
    words += [_hdr(C_CLEAR, 3), rng.choice((0x0000, 0x2104, 0x0010)), 0]

    def vue():
        f = rng.choice((256, 300, 400, 512, rng.randrange(1, 1024), rng.randrange(1, 1024), 1023, 0, 1))
        K = rng.choice((256, 320, 500, 1000, rng.randrange(65536), rng.randrange(1, 4000)))
        near = rng.choice((1, 1, 1, 0, 2, 50, 200, rng.randrange(0, 600), 32767 if rng.random() < 0.03 else 5))
        cx = 16 * (w // 2) + (rng.randrange(-16 * w, 16 * w) if rng.random() < 0.3 else 0)
        cy = 16 * (h // 2) + (rng.randrange(-16 * h, 16 * h) if rng.random() < 0.3 else 0)
        if rng.random() < 0.04:
            cx, cy = rng.choice((-32768, 32767, 0, 32000)), rng.choice((-32768, 32767, 0, -32000))
        return set_view_mots(cx, cy, f, K, near)

    words += rng.choice((vue(), vue_ecran(w, h)))
    near = {'v': 1}                                   # NEAR du dernier SET_VIEW, connu du générateur pour viser le plan proche

    def noter_vue(vw):
        near['v'] = vw[5] & 0x7FFF
    noter_vue(words[-6:])
    pool = list(range(256))
    ecrits = []                                       # numéros de cache déjà envoyés

    def matrice():
        r = rng.random()
        rot = (rng.uniform(-180, 180), rng.uniform(-180, 180), rng.uniform(-180, 180))
        if r < extremes:                              # matrice quelconque, bornes Q2.14
            return [rng.choice((-32768, 32767, 16384, -16384, 0, rng.randrange(-32768, 32768))) for _ in range(9)], rot, None
        ech = rng.choice((1.0, 1.0, 0.5, rng.uniform(0.2, 1.9), 1.9))
        return matrice_rotation(*rot, ech), rot, ech

    def translation(tz_min=250, tz_max=1800):
        if rng.random() < extremes:
            return [rng.choice((-32768, 32767, 0, rng.randrange(-32768, 32768))) for _ in range(3)]
        return [rng.randrange(-w, w) if rng.random() < 0.8 else rng.randrange(-4 * w, 4 * w),
                rng.randrange(-h, h) if rng.random() < 0.8 else rng.randrange(-4 * h, 4 * h), rng.randrange(tz_min, tz_max)]

    def coord_ext():
        return rng.choice((-32768, 32767, 32766, -32767, 0, 1, -1))

    def sommet_vise(R, ech, t, e):
        """Un VERTEX (x, y, z) tel que la transformation redonne (à ± 1 près) le point e = (xe, ye, ze) de la caméra : R^T (e − t) / ech."""
        d = [e[i] - t[i] for i in range(3)]
        ech = ech or 1.0
        return tuple(max(-32768, min(32767, int(round(sum(R[j][i] * d[j] for j in range(3)) / ech)))) for i in range(3))

    for _ in range(n):
        if avec_etat and rng.random() < 0.4:
            words += [_hdr(C_SET_STATE), rng.choice((0x0F, 0x0F, 0x0F, 0x07, 0x0B, 0x03, 0x0D, 0x0E, rng.randrange(16)))]
        if rng.random() < 0.18:
            vw = rng.choice((vue(), vue_ecran(w, h)))
            words += vw
            noter_vue(vw)
        kind = rng.choices(('cube', 'nuage', 'proche', 'grand', 'cache'), (30, 25, 18, 12, 15))[0]
        m, rot, ech = matrice()
        t = translation(60 if kind in ('cube', 'proche') else 250)
        words += set_matrix_mots(m, t)
        if kind == 'cube':
            n0 = rng.choice((0, 0, 8, 16, rng.randrange(0, 249)))
            taille = rng.choice((60, 150, 150, 300, rng.randrange(20, 3000)))
            words += cube_vertex_mots(taille, n0) + cube_tri_mots(n0)
            ecrits += list(range(n0, n0 + 8))
        elif kind == 'nuage':
            k = rng.randrange(3, 31)
            idx = rng.sample(pool, k) if rng.random() < 0.5 else rng.sample(range(0, 40), min(k, 40))
            for i in idx:
                x, y, z = (rng.randrange(-400, 401) for _ in range(3)) if rng.random() < 0.8 else (coord_ext() for _ in range(3))
                words += vertex_mots(i, x, y, z, rng.choice(PALETTE_TEST) if rng.random() < 0.5 else rng.randrange(65536))
            ecrits += idx
            for _ in range(rng.randrange(1, 41)):
                pick = lambda: rng.choice(idx) if rng.random() < 0.95 else rng.randrange(256)
                words += tri_mots(pick(), pick(), pick())
        elif kind == 'proche':
            R = rot_flottant(*rot, 1.0)
            Rn = [[v for v in row] for row in R]
            if ech is None:
                m, ech = matrice_rotation(*rot, 1.0), 1.0
                words += set_matrix_mots(m, t)
            nr = near['v']
            k = rng.randrange(3, 9)
            idx = rng.sample(range(0, 60), k)
            for i in idx:
                dz = rng.choice((-1, 0, 1, 2, 0, 1, rng.randrange(-5, 40)))
                e = (rng.randrange(-300, 301), rng.randrange(-200, 201), nr + dz)
                x, y, z = sommet_vise(Rn, ech, t, e)
                words += vertex_mots(i, x, y, z, rng.randrange(65536))
            ecrits += idx
            for _ in range(rng.randrange(2, 16)):
                words += tri_mots(*(rng.choice(idx) for _ in range(3)))
        elif kind == 'grand':
            k = rng.randrange(3, 10)
            idx = rng.sample(range(0, 60), k)
            for i in idx:
                x, y, z = (rng.choice((coord_ext(), rng.randrange(-32768, 32768))) for _ in range(3))
                words += vertex_mots(i, x, y, z, rng.randrange(65536))
            ecrits += idx
            for _ in range(rng.randrange(2, 12)):
                words += tri_mots(*(rng.choice(idx) for _ in range(3)))
        else:                                         # cache : mêmes sommets, plusieurs états, puis écrasés
            n0 = rng.choice((0, 0, 8))
            words += cube_vertex_mots(rng.choice((100, 200)), n0)
            ecrits += list(range(n0, n0 + 8))
            for etat in (0x0F, 0x0B, 0x03, 0x07):
                words += [_hdr(C_SET_STATE), etat] + cube_tri_mots(n0)
            words += set_matrix_mots(matrice_rotation(*[rng.uniform(-180, 180) for _ in range(3)], 1.0), translation(250))
            words += cube_tri_mots(n0)                # nouveaux SET_MATRIX sans nouveaux VERTEX : le cache garde l'ancienne projection (R21)
    return words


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
