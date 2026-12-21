"""Schémas du PDF de la carte graphique, dessinés en SVG (aucune image, aucune bibliothèque)."""
from html import escape as _e

C = {'v': ('#ede9fe', '#6d28d9'), 'b': ('#dfe9fd', '#1d4ed8'), 'g': ('#e0f8e6', '#15803d'), 'o': ('#fdecd8', '#c2410c'),
     't': ('#d2f7f0', '#0f766e'), 'r': ('#fde3e3', '#b91c1c'), 'n': ('#f1f5f9', '#64748b'), 'w': ('#ffffff', '#94a3b8')}


def _svg(h, corps, w=680):
    fl = ''.join(f'<marker id="m{k}" viewBox="0 0 8 8" refX="7" refY="4" markerWidth="6.5" markerHeight="6.5" orient="auto-start-reverse"><path d="M0,0.6L8,4L0,7.4z" fill="{v[1]}"/></marker>' for k, v in C.items())
    return f'<svg viewBox="0 0 {w} {h}" style="width:{w * .6754:.1f}pt" font-family="Inter" fill="#0f172a"><defs>{fl}</defs>{"".join(corps)}</svg>'


def _t(x, y, s, t=10, c='#0f172a', w=400, a='middle', i=False, mono=False, rot=None):
    r = f' transform="rotate({rot} {x} {y})"' if rot else ''
    return f'<text x="{x}" y="{y}" font-size="{t}" fill="{c}" font-weight="{w}" text-anchor="{a}"{" font-style=%sitalic%s" % (chr(34), chr(34)) if i else ""}{" font-family=%sMono%s" % (chr(34), chr(34)) if mono else ""}{r}>{_e(s)}</text>'


def _b(x, y, w, h, c, titre, *sous, t=10.5, ts=8.8, r=4, tiret=False):
    f, s = C[c]
    n = len(sous); y0 = y + h / 2 + t * .36 - n * (ts + 2.6) / 2
    o = f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{f}" stroke="{s}" stroke-width="1.2"{" stroke-dasharray=%s4 3%s" % (chr(34), chr(34)) if tiret else ""}/>'
    if titre: o += _t(x + w / 2, round(y0, 1), titre, t, w=600)
    for k, l in enumerate(sous): o += _t(x + w / 2, round(y0 + (k + 1) * (ts + 2.6), 1), l, ts, '#475569')
    return o


def _f(pts, c='n', ep=1.5, deux=False, t=None, tx=0, ty=0, tiret=False, a='middle', pointe=True):
    d = 'M' + 'L'.join(f'{x},{y}' for x, y in pts)
    o = f'<path d="{d}" fill="none" stroke="{C[c][1]}" stroke-width="{ep}"' + (f' marker-end="url(#m{c})"' if pointe else '') + (f' marker-start="url(#m{c})"' if deux else '') + (' stroke-dasharray="4 3"' if tiret else '') + '/>'
    if t: o += _t(tx, ty, t, 8.8, C[c][1], a=a)
    return o


def _zone(x, y, w, h, titre, c='n', a='start'):
    return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="6" fill="{C[c][0]}" fill-opacity=".38" stroke="{C[c][1]}" stroke-width=".8" stroke-dasharray="5 3"/>' + _t(x + 10, y + 15, titre, 9.5, C[c][1], 600, 'start')


def _ligne(x1, y1, x2, y2, c='#cbd5e1', e=.8, t=''):
    return f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{c}" stroke-width="{e}"{" stroke-dasharray=%s%s%s" % (chr(34), t, chr(34)) if t else ""}/>'


# ---- chronogrammes ----
def _num(x0, y, pas, niveaux, c='#1d4ed8', h=16):
    """niveaux : suite de 0/1 par cycle (ou demi-cycle)."""
    p = []
    for k, v in enumerate(niveaux):
        yy = y + (0 if v else h); p += [(x0 + k * pas, yy), (x0 + (k + 1) * pas, yy)]
    return '<path d="M' + 'L'.join(f'{a:.1f},{b}' for a, b in p) + f'" fill="none" stroke="{c}" stroke-width="1.5"/>'


def _bus(x0, y, pas, cases, h=16, ts=8.4):
    o = ''
    for a, n, txt, c in cases:
        x, w = x0 + a * pas, n * pas; f, s = C[c]
        o += f'<path d="M{x},{y + h / 2}l4,{-h / 2}h{w - 8}l4,{h / 2}l-4,{h / 2}h{-(w - 8)}z" fill="{f}" stroke="{s}" stroke-width="1"/>' + _t(x + w / 2, y + h / 2 + 3, txt, ts)
    return o


def _noms(x, l):
    return ''.join(_t(x, y, n, 9.3, '#334155', 600, 'end') for n, y in l)


# =====================================================================================================
def f_cartes():
    o = [_b(10, 92, 170, 96, 'g', 'Carte E/S', 'clavier et clé USB', 'console série (USB-C)', 'son, microSD, réseau : non'), ]
    o = [_b(12, 96, 160, 84, 'g', 'Carte E/S', 'clavier et clé USB', 'console série vers le Mac'),
         _b(250, 96, 180, 84, 'b', 'Carte CPU', 'processeur 16 bits, 25,2 MHz', 'RAM, microSD, son', 'seul maître du bus'),
         _b(508, 96, 160, 84, 'v', 'Carte graphique', 'moteur 2D / 3D', 'SDRAM à elle, 8 Mo'),
         f'<rect x="92" y="212" width="496" height="22" rx="4" fill="#f1f5f9" stroke="#64748b"/>', _t(340, 227, 'bus partagé : CLK, RST_N, WE, AD[7:0]  (11 fils)', 10, w=600),
         _f([(92, 212), (92, 183)], 'n', 1.6, True), _f([(340, 212), (340, 183)], 'n', 1.6, True), _f([(588, 212), (588, 183)], 'n', 1.6, True),
         _f([(430, 120), (505, 120)], 'v', t='REQ', tx=468, ty=115), _f([(508, 140), (433, 140)], 'v', t='ACK', tx=468, ty=135), _f([(508, 160), (433, 160)], 'v', t='RDY_N', tx=468, ty=155),
         _f([(250, 120), (175, 120)], 'g', t='REQ', tx=213, ty=115), _f([(172, 140), (247, 140)], 'g', t='ACK', tx=213, ty=135), _f([(172, 160), (247, 160)], 'g', t='RDY_N', tx=213, ty=155),
         _b(512, 14, 152, 42, 'n', 'Écran HDMI', '1280 × 720, 60 Hz'), _f([(588, 96), (588, 59)], 'v', 2),
         _b(264, 14, 152, 42, 'n', 'Écran HDMI (facultatif)', '640 × 480'), _f([(340, 96), (340, 59)], 'b', 2, tiret=True),
         _b(20, 14, 144, 42, 'n', 'Clavier USB'), _f([(92, 59), (92, 93)], 'g', 2)]
    return _svg(242, o)


def f_schema():
    o = [_zone(8, 34, 664, 92, 'bus_clk : 25,2 MHz (horloge venue de la carte CPU)', 'g'),
         _zone(8, 138, 664, 262, 'clk_core : 74,25 MHz (PLL n° 2)', 'b'),
         _zone(8, 412, 664, 128, 'clk_pix : 74,25 MHz (PLL n° 1, puis ÷ 5)', 'o'),
         _b(250, 2, 180, 22, 'n', 'Carte CPU'), _f([(340, 24), (340, 62)], 'g', 2, True),
         _b(230, 65, 220, 44, 'g', 'Esclave du bus', 'im1gfx_link'), _b(26, 65, 160, 44, 'g', 'Registres de test', 'GFX_ID, TEST, CNT, ERR'), _f([(230, 87), (189, 87)], 'g', deux=True),
         _f([(340, 109), (340, 160)], 'g', 2), _b(262, 163, 156, 34, 't', 'FIFO asynchrone', '16 cases, code de Gray'),
         _b(494, 65, 162, 44, 'g', 'Retour des lectures', '16 bits + poignée de main'), _f([(494, 87), (453, 87)], 'g'),
         _f([(340, 197), (340, 218)], 'b', 2), _b(262, 221, 156, 38, 'b', 'Décodage, registres', '0xF0A0 à 0xF0BF'),
         _b(24, 176, 176, 40, 'g', 'VRAM miroir, attributs', '4 BSRAM'), _f([(262, 232), (112, 232), (112, 219)], 'b'),
         _b(24, 262, 176, 34, 'b', 'FIFO de commandes', '1 024 mots'), _f([(262, 248), (220, 248), (220, 279), (203, 279)], 'b'),
         _b(24, 318, 176, 66, 'v', 'Moteur 2D', 'CLEAR, FILL_RECT, LINE', 'BLIT, SWAP, LOAD_TEX'), _f([(112, 296), (112, 315)], 'v', 1.8),
         _b(222, 318, 116, 66, 'v', 'Géométrie', 'matrice, projection', 'cache 256 sommets'), _f([(200, 341), (219, 341)], 'v', 1.8),
         _b(360, 318, 118, 66, 'v', 'Triangles', 'arêtes, Z, Gouraud', 'texture, tramage'), _f([(338, 351), (357, 351)], 'v', 1.8),
         _b(506, 262, 150, 122, 'o', 'Arbitre SDRAM', '1. balayage', '2. fenêtre du CPU', '3. moteur', '4. auto-test', 'rafales de 1 à 256 mots'),
         _f([(478, 351), (503, 351)], 'v', 1.8), _f([(112, 384), (112, 393), (492, 393), (492, 372), (503, 372)], 'v', 1.5),
         _f([(418, 240), (480, 240), (480, 290), (503, 290)], 'b', 1.5), _b(506, 176, 150, 46, 'n', 'SDRAM 8 Mo', 'images, Z, textures'), _f([(581, 259), (581, 225)], 'o', 2, True),
         _f([(581, 384), (581, 440)], 'o', 2), _b(506, 443, 150, 42, 'o', 'Tampon de ligne', '2 lignes, 3 BSRAM'),
         _b(214, 436, 260, 56, 'o', 'Balayage et couches', 'texte, modes hérités, image F16, mire', 'palette, curseur'), _f([(506, 464), (477, 464)], 'o', 1.8),
         _f([(24, 200), (15, 200), (15, 472), (211, 472)], 'g', 1.4),
         _b(38, 500, 150, 32, 'r', '3 encodeurs TMDS', t=10), _f([(300, 492), (300, 516), (191, 516)], 'o', 1.8),
         _b(38, 556, 150, 34, 'r', '4 × OSER10', '371,25 MHz, 2 bits par cycle', t=10), _f([(113, 532), (113, 553)], 'r', 1.8), _f([(188, 573), (258, 573)], 'r', 1.8), _b(262, 556, 156, 34, 'n', 'HDMI', 'broches 33 à 40', t=10)]
    return _svg(594, o)


def f_ordres():
    """Mots à envoyer par image : pixels contre commandes (échelle logarithmique)."""
    import math
    L = [('image entière, pixel par pixel', 230400, 'r', '230 400 mots, environ 110 ms'), ('cube : 12 triangles en coordonnées d’écran', 156, 'b', '156 mots, 0,07 ms'), ('le même cube : matrice, 8 sommets, 12 triplets', 77, 'v', '77 mots, 0,04 ms')]
    o = []
    for k, (n, v, c, t) in enumerate(L):
        y = 12 + k * 42; w = 330 * math.log10(v) / math.log10(230400)
        o += [_t(10, y + 4, n, 10, a='start', w=600), f'<rect x="10" y="{y + 9}" width="{w:.0f}" height="14" rx="2" fill="{C[c][1]}" fill-opacity=".8"/>', _t(18 + w, y + 20, t, 9.5, '#475569', a='start')]
    return _svg(134, o)


def f_paquet():
    x0, p = 78, 27; o = []
    for k in range(22): o.append(_ligne(x0 + k * p, 22, x0 + k * p, 128)); 
    clk = [v for _ in range(21) for v in (1, 0)]
    o += [_t(x0 + 4.5 * p, 14, 'ÉCRITURE (SW)', 10, '#1d4ed8', 600), _t(x0 + 15.5 * p, 14, 'LECTURE (LW)', 10, '#15803d', 600), _num(x0, 26, p / 2, clk, '#94a3b8', 12),
          _num(x0, 48, p, [0] + [1] * 4 + [0] * 6 + [1] * 2 + [0] * 8), _num(x0, 70, p, [0] + [1] * 4 + [0] * 16),
          _bus(x0, 91, p, [(1, 1, 'A↑', 'b'), (2, 1, 'A↓', 'b'), (3, 1, 'D↑', 'b'), (4, 1, 'D↓', 'b'), (11, 1, 'A↑', 'b'), (12, 1, 'A↓', 'b'), (16, 2, 'octet haut', 'g'), (18, 2, 'octet bas', 'g')]),
          _num(x0, 114, p, [0] * 7 + [1] * 2 + [0] * 7 + [1] * 4 + [0], '#6d28d9'),
          _noms(70, [('CLK', 36), ('REQ', 60), ('WE', 82), ('AD[7:0]', 103), ('ACK', 126)]), _ligne(x0 + 9.98 * p, 20, x0 + 9.98 * p, 132, '#64748b', 1, '3 3')]
    return _svg(136, o)


def f_miroir():
    o = [_b(14, 44, 120, 46, 'b', 'SW dans la VRAM', '« A » en 0x8000'), _b(196, 8, 170, 40, 'b', 'VRAM de la carte CPU', 'relue par le moniteur'), _b(196, 86, 170, 44, 't', 'FIFO d’écritures', '8 cases, le CPU n’attend pas'),
         _b(442, 8, 100, 40, 'n', 'Écran 480p'), _b(442, 86, 100, 44, 'v', 'VRAM miroir'), _b(590, 86, 80, 44, 'n', 'Écran', '720p'),
         _f([(134, 60), (165, 60), (165, 28), (193, 28)], 'b', 1.8), _f([(134, 74), (165, 74), (165, 108), (193, 108)], 'b', 1.8), _f([(366, 28), (439, 28)], 'b', 1.8), _f([(366, 108), (439, 108)], 'v', 1.8, t='bus', tx=402, ty=102), _f([(542, 108), (587, 108)], 'v', 1.8)]
    return _svg(136, o)


def f_horloges():
    o = [_b(8, 40, 92, 44, 'n', 'Quartz', '27 MHz'), _b(152, 6, 130, 44, 'o', 'PLL n° 1', '× 55 ÷ 4'), _b(152, 78, 130, 44, 'b', 'PLL n° 2', '× 11 ÷ 4'),
         _f([(100, 56), (126, 56), (126, 28), (149, 28)], 'o'), _f([(100, 68), (126, 68), (126, 100), (149, 100)], 'b'),
         _b(352, 6, 92, 44, 'o', 'CLKDIV', '÷ 5'), _f([(282, 28), (349, 28)], 'o', t='371,25', tx=315, ty=22), _f([(315, 28), (315, 62), (496, 62)], 'r'),
         _b(500, 6, 172, 34, 'o', 'clk_pix  74,25 MHz', 'balayage, couches, TMDS'), _f([(444, 24), (497, 24)], 'o'), _b(500, 46, 172, 32, 'r', 'clk_ser  371,25 MHz', 'sérialiseurs OSER10'),
         _b(500, 84, 172, 34, 'b', 'clk_core  74,25 MHz', 'moteur, registres, SDRAM'), _f([(282, 100), (497, 100)], 'b'),
         _b(8, 134, 92, 40, 'g', 'Broche 77', 'carte CPU'), _b(500, 134, 172, 40, 'g', 'bus_clk  25,2 MHz', 'esclave du bus'), _f([(100, 154), (497, 154)], 'g')]
    return _svg(180, o)


def f_gray():
    o = []; p = 58; x0 = 100
    for k in range(9):
        g = k ^ (k >> 1); b = k; x = x0 + k * p; gp = (k - 1) ^ ((k - 1) >> 1)
        o += [_t(x + p / 2, 14, str(k), 9.5, '#64748b')]
        for y, v, pv in ((22, b, k - 1), (52, g, gp)):
            o.append(f'<rect x="{x + 3}" y="{y}" width="{p - 6}" height="22" rx="3" fill="#f1f5f9" stroke="#cbd5e1"/>')
            for q in range(4):
                bit = (v >> (3 - q)) & 1; ch = k and bit != ((pv >> (3 - q)) & 1)
                o.append(_t(x + 13 + q * 11, y + 15, str(bit), 11, '#c2410c' if ch else '#0f172a', 700 if ch else 400, mono=True))
    o += [_t(92, 37, 'binaire', 9.8, w=600, a='end'), _t(92, 67, 'code de Gray', 9.8, w=600, a='end')]
    return _svg(80, o)


def f_filtre():
    x0, p = 128, 6; n = 90; o = []
    o += [_t(x0 + 13 * p, 12, 'parasite de quelques ns', 9, '#b91c1c'), _t(x0 + 58 * p, 12, 'vrai reset (bouton S1 : des millisecondes)', 9, '#15803d'),
          _bus(x0, 20, p, [(0, 8, '0x3D', 'b'), (8, 8, '0xFF', 'b'), (16, 12, '…', 'n')]), _num(x0, 48, p, [1] * 9 + [0] + [1] * 28 + [0] * 38 + [1] * 14),
          _num(x0, 74, p, [1] * 9 + [0] * 3 + [1] * 26 + [0] * 39 + [1] * 13, '#b91c1c'), _num(x0, 100, p, [1] * 56 + [0] * 21 + [1] * 13, '#15803d'),
          _noms(120, [('AD[7:0]', 32), ('fil RST_N', 60), ('reset sans filtre', 86), ('reset filtré', 112)]),
          _f([(x0 + 38 * p, 122), (x0 + 56 * p, 122)], 'g', 1, True), _t(x0 + 47 * p, 134, '16 cycles à 0 : 215 ns', 8.8, '#15803d'), _ligne(x0 + 38 * p, 46, x0 + 38 * p, 126, '#94a3b8', .8, '2 2'), _ligne(x0 + 56 * p, 98, x0 + 56 * p, 126, '#94a3b8', .8, '2 2'),
          _t(x0 + 14 * p, 85, 'la carte repart de zéro', 8.4, '#b91c1c', a='start')]
    return _svg(140, o)


def f_memoire():
    L = [('0x000000', 'image n° 0 (couleur)', '640 × 360 = 230 400 mots', 'b', 42), ('0x040000', 'image n° 1 (couleur)', 'second tampon', 'b', 42), ('0x080200', 'plan Z', '230 400 profondeurs de 16 bits', 'v', 42),
         ('0x0C0000', 'place libre', 'textures, sprites, images à copier', 'n', 60), ('0x3F0000', 'image 4 bits héritée', 'banques 504 à 507', 'g', 30)]
    y = 10; o = []
    for a, t, s, c, h in L:
        o += [_b(120, y, 250, h, c, t, s, r=2), _t(112, y + 10, a, 9.3, '#334155', a='end', mono=True)]; y += h
    o += [_t(112, y + 4, '0x3FFFFF', 9.3, '#334155', a='end', mono=True), _t(400, 32, '4 194 304 mots de 16 bits', 10.5, w=600, a='start'), _t(400, 48, '= 8 Mo (adresse sur 22 bits)', 9.6, '#475569', a='start'),
          _t(400, 104, 'Le plan Z commence en 0x080200, pas en 0x080000 :', 9.3, '#6d28d9', a='start'), _t(400, 118, 'les 0x200 mots d’écart mettent la couleur et le Z', 9.3, '#6d28d9', a='start'), _t(400, 132, 'd’un même pixel dans deux banques différentes.', 9.3, '#6d28d9', a='start')]
    return _svg(y + 12, o)


def f_rafale():
    x0, p = 92, 41; o = [_ligne(x0 + k * p, 16, x0 + k * p, 104) for k in range(15)] + [_t(x0 + k * p + p / 2, 12, str(k), 8.6, '#64748b') for k in range(14)]
    cm = [(0, 'ACTIVE', 'b'), (2, 'READ', 'g'), (10, 'STOP', 'o'), (11, 'PRECH.', 'r'), (13, 'ACTIVE', 'b')]
    o += [_bus(x0, 24, p, [(k, 1, n, c) for k, n, c in cm], 20, 7.8), _bus(x0, 56, p, [(4 + k, 1, f'mot {k}', 't') for k in range(8)], 20, 8),
          _noms(86, [('commande', 38), ('données', 70)]), _f([(x0, 92), (x0 + 2 * p, 92)], 'b', 1, True, 't RCD', x0 + p, 104), _f([(x0 + 2 * p, 92), (x0 + 4 * p, 92)], 'g', 1, True, 'CL = 2', x0 + 3 * p, 104), _f([(x0 + 11 * p, 92), (x0 + 13 * p, 92)], 'r', 1, True, 't RP', x0 + 12 * p, 104)]
    return _svg(110, o)


def f_budget():
    o = []
    def barre(y, nom, parts):
        x = 118; o.append(_t(110, y + 16, nom, 10, w=600, a='end'))
        for v, c, t in parts:
            w = v * 5.5; o.append(f'<rect x="{x}" y="{y}" width="{w}" height="26" fill="{C[c][0]}" stroke="{C[c][1]}"/>')
            if w > 30: o.append(_t(x + w / 2, y + 16.5, t, 9))
            x += w
    barre(8, 'Z séparé', [(.6, 'r', ''), (9.8, 'o', '9,8 %'), (9.8, 'v', '9,8 %'), (9.8, 'b', '9,8 %'), (70, 'g', 'reste pour dessiner : 70 %')])
    barre(48, 'Z avec la couleur', [(.6, 'r', ''), (19.6, 'o', '19,6 %'), (19.6, 'v', '19,6 % (Z et couleur)'), (60.2, 'g', 'reste : 60 %')])
    x = 118
    for c, t in (('r', 'rafraîchissement 0,6 %'), ('o', 'balayage de l’écran'), ('v', 'effacement du Z'), ('b', 'effacement de la couleur')):
        o += [f'<rect x="{x}" y="88" width="10" height="10" fill="{C[c][0]}" stroke="{C[c][1]}"/>', _t(x + 15, 97, t, 9, '#475569', a='start')]; x += 34 + len(t) * 5
    return _svg(104, o)


def f_balayage():
    o = [f'<rect x="40" y="24" width="430" height="196" fill="#f1f5f9" stroke="#64748b"/>', f'<rect x="40" y="24" width="333" height="188" fill="#dfe9fd" stroke="#1d4ed8"/>', _t(206, 112, '1280 × 720 pixels visibles', 12, w=600), _t(206, 130, 'de gauche à droite, ligne après ligne', 9.5, '#475569'),
         _t(421, 112, 'blanking', 9.4, '#475569'), _t(421, 124, 'horizontal', 9.4, '#475569'), _t(421, 136, '370 pixels', 9.4, '#475569'),
         _f([(40, 14), (470, 14)], 'n', 1, True), _t(255, 10, '1 650 pixels par ligne = 22,2 µs', 9.4, '#475569'), _f([(30, 24), (30, 220)], 'n', 1, True), _t(22, 122, '750 lignes = 16,7 ms', 9.4, '#475569', rot=-90),
         _f([(500, 216), (474, 216)], 'n', 1.2), _t(506, 212, 'blanking vertical', 9.6, '#c2410c', 600, 'start'), _t(506, 225, '30 lignes = 667 µs', 9.4, '#475569', a='start'),
         _t(506, 40, '1 650 × 750 × 60', 10, a='start'), _t(506, 55, '= 74,25 MHz', 10, w=600, a='start')]
    return _svg(232, o)


def f_couches():
    o = []
    L = [('n', 'Fond', 'noir ou couleur de bordure', 0), ('b', 'Image F16', 'SDRAM, × 1 ou × 2', 1), ('g', 'Texte 80 × 30', 'fond transparent', 2)]
    for c, t, s, k in L:
        x, y = 16 + k * 118, 68 - k * 30
        o.append(f'<path d="M{x},{y + 44}l58,-40h112l-58,40z" fill="{C[c][0]}" stroke="{C[c][1]}" stroke-width="1.2"/>'); o += [_t(x + 86, y + 68 - 10, t, 10, w=600), _t(x + 86, y + 69, s, 8.8, '#475569')]
    o += [_f([(430, 60), (478, 60)], 'n', 2), _b(482, 34, 184, 56, 'o', 'pixel de sortie', 'texte allumé ? sinon image ?', 'sinon fond')]
    return _svg(146, o)


def f_swap():
    x0, p = 92, 142; o = []
    for k in range(4):
        x = x0 + k * p; a = k % 2
        o += [_b(x, 24, p - 16, 28, 'b' if a else 'g', f'montre le tampon {a}', t=9.5, r=2), _b(x, 62, (92, 74, 104, 60)[k], 28, 'g' if a else 'b', f'dessine {1 - a}', t=9.5, r=2),
              f'<rect x="{x + p - 16}" y="18" width="16" height="78" fill="#fdecd8" stroke="#c2410c" stroke-width=".7"/>', _t(x + p - 8, 108, 'VBL', 8.6, '#c2410c')]
        w = (92, 74, 104, 60)[k]; o.append(_f([(x + w, 76), (x + p - 17, 76)], 'n', 1, tiret=True))
    o += [_noms(86, [('écran', 42), ('moteur', 80)]), _t(x0 + 60, 14, 'une image = 16,7 ms', 9, '#475569')]
    return _svg(114, o)


def f_entete():
    o = []; x0, p = 60, 36
    o += [_t(x0 + k * p + p / 2, 12, str(15 - k), 8.8, '#64748b') for k in range(16)]
    o += [_b(x0, 18, 8 * p, 28, 'v', 'code de la commande', r=3), _b(x0 + 8 * p, 18, 8 * p, 28, 'b', 'paramètre p', r=3), _t(x0 - 8, 36, 'mot 0', 9.4, w=600, a='end')]
    L = ['0x0300', 'x', 'y', 'largeur', 'hauteur', 'couleur']
    o += [_b(x0 + k * 96, 74, 92, 28, 'v' if k == 0 else 't', n, r=3, t=9.8) for k, n in enumerate(L)] + [_t(x0 + 46 + k * 96, 68, f'mot {k}', 8.8, '#64748b') for k in range(6)]
    o += [_t(x0, 118, 'FILL_RECT : code 0x03, 6 mots en tout', 9.2, '#475569', a='start')]
    return _svg(124, o)


def f_pipeline():
    o = []; y = 8
    L1 = [('b', 'VERTEX', 'x, y, z, couleur'), ('v', 'Transformation', '9 multiplications', 'matrice + translation'), ('v', 'Projection', '÷ profondeur', 'x, y en 1/16 de pixel'), ('t', 'Cache', '256 sommets')]
    L2 = [('b', 'TRI', '3 numéros'), ('v', 'Rejets', 'derrière, hors format', 'plat, face arrière'), ('v', 'Setup', '12 diviseurs', '81 à 96 cycles'), ('o', 'Parcours', '1 pixel par cycle')]
    L3 = [('o', 'Couleur', 'texture, Gouraud', 'tramage'), ('o', 'Travée', '254 pixels au plus'), ('o', 'Test Z', 'lecture, comparaison'), ('g', 'Écriture', 'couleur puis Z')]
    for r, L in enumerate((L1, L2, L3)):
        for k, (c, t, *s) in enumerate(L):
            x = 14 + k * 168; o.append(_b(x, y + r * 82, 140, 52, c, t, *s))
            if k < 3: o.append(_f([(x + 140, y + 26 + r * 82), (x + 165, y + 26 + r * 82)], 'n', 1.6))
    o += [_f([(588, 60), (588, 75), (84, 75), (84, 87)], 't', 1.4), _t(336, 72, 'le TRI va chercher ses trois sommets dans le cache', 8.8, '#0f766e'), _f([(588, 142), (588, 157), (84, 157), (84, 169)], 'o', 1.4)]
    return _svg(230, o)


def f_projection():
    o = [_ligne(30, 150, 650, 150, '#64748b', 1), _t(646, 166, 'axe z', 9.4, '#64748b', a='end'), f'<circle cx="60" cy="150" r="5" fill="#0f172a"/>', _t(60, 170, 'œil', 10, w=600),
         _ligne(230, 40, 230, 176, '#1d4ed8', 2), _t(230, 32, 'écran', 10, '#1d4ed8', 600), _ligne(570, 150, 570, 22, '#94a3b8', 1, '3 3'), f'<circle cx="570" cy="22" r="5" fill="#c2410c"/>', _t(582, 20, 'sommet (x, y, z)', 9.8, '#c2410c', 600, 'start'),
         _ligne(60, 150, 570, 22, '#c2410c', 1.3), f'<circle cx="230" cy="{150 - 128 / 3:.1f}" r="4.5" fill="#1d4ed8"/>', _t(222, 101, 'point affiché', 9.4, '#1d4ed8', a='end'),
         _f([(60, 190), (230, 190)], 'b', 1, True, 'f = focale (400 pixels)', 145, 203), _f([(60, 212), (570, 212)], 'n', 1, True, 'z = profondeur', 315, 225), _t(580, 90, 'y', 10.5, w=600, a='start'), _t(238, 133, 'f · y / z', 10, '#1d4ed8', 600, 'start')]
    return _svg(230, o)


def f_aretes():
    P = [(214, 14), (392, 208), (36, 208)]; o = []
    o.append(f'<path d="M{P[0][0]},{P[0][1]}L{P[1][0]},{P[1][1]}L{P[2][0]},{P[2][1]}z" fill="#ede9fe" stroke="#6d28d9" stroke-width="1.6"/>')
    q = (214, 125); o += [_ligne(*q, *p, '#a78bfa', 1, '3 3') for p in P]
    o += [f'<circle cx="{q[0]}" cy="{q[1]}" r="4.5" fill="#0f172a"/>', _t(214, 156, 'pixel (320, 200)', 9.4, w=600), _t(224, 12, 'v0 (320, 40) rouge', 9.6, '#b91c1c', 600, 'start'), _t(398, 214, 'v1 (560, 320) vert', 9.6, '#15803d', 600, 'start'), _t(4, 224, 'v2 (80, 320) bleu', 9.6, '#1d4ed8', 600, 'start'),
          _t(214, 186, 'E0 : 42,7 %', 10, '#b91c1c', 600), _t(156, 124, 'E1 : 28,8 %', 10, '#15803d', 600), _t(272, 124, 'E2 : 28,6 %', 10, '#1d4ed8', 600)]
    o += [_t(478, 40, 'E0 = 14 684 160', 10, '#b91c1c', a='start', mono=True), _t(478, 58, 'E1 =  9 896 960', 10, '#15803d', a='start', mono=True), _t(478, 76, 'E2 =  9 825 280', 10, '#1d4ed8', a='start', mono=True), _ligne(478, 84, 640, 84, '#64748b'), _t(478, 99, 'D  = 34 406 400', 10, a='start', mono=True, w=700),
          _t(478, 124, 'Pixel (100, 60) :', 9.6, w=600, a='start'), _t(478, 139, 'E1 = −14 474 240', 10, '#15803d', a='start', mono=True), _t(478, 155, 'négatif, donc dehors', 9.6, '#475569', a='start')]
    return _svg(232, o)


def f_travee():
    o = []; x0 = 20
    L = [('v', 'lecture du Z', '1 rafale', 130), ('n', 'lecture couleur', 'si transparence', 130), ('b', 'écriture couleur', 'pixels cachés masqués', 160), ('v', 'écriture du Z', 'si demandée', 130)]
    x = x0
    for c, t, s, w in L:
        o.append(_b(x, 8, w, 42, c, t, s, tiret=(c == 'n'))); x += w + 30
        if x < 640: o.append(_f([(x - 30, 29), (x - 3, 29)], 'n', 1.5))
    return _svg(58, o)


def f_bayer():
    B = ((0, 8, 2, 10), (12, 4, 14, 6), (3, 11, 1, 9), (15, 7, 13, 5)); o = []
    for j in range(4):
        for i in range(4):
            v = B[j][i]; g = 250 - v * 8
            o += [f'<rect x="{20 + i * 36}" y="{8 + j * 30}" width="36" height="30" fill="rgb({g - 12},{g - 4},{min(255, g + 8)})" stroke="#64748b" stroke-width=".7"/>', _t(38 + i * 36, 27 + j * 30, str(v), 11, w=600)]
    o += [_f([(174, 68), (226, 68)], 'n', 2), _t(200, 60, 'exemple', 8.8, '#475569')]
    for k, (t, m) in enumerate((('rouge voulu : 108 (entre 104 et 112)', 0), ('d = 0 :  108 ÷ 8 = 13, soit 13 × 8 = 104', 1), ('d = 8 :  (108 + 4) ÷ 8 = 14, soit 14 × 8 = 112', 1), ('moyenne sur les 16 pixels : 108', 2))):
        o.append(_t(240, 32 + k * 26, t, 10.2, '#15803d' if m == 2 else '#0f172a', 600 if m != 1 else 400, 'start'))
    return _svg(136, o)


def f_blocs():
    L = [('Triangles', 5674, 'v', 'dont 12 diviseurs : 1 603'), ('Moteur 2D et commandes', 3069, 'b', ''), ('Vidéo, texte, TMDS', 924, 'o', ''), ('Géométrie', 795, 'v', ''), ('Registres et décodage', 618, 'n', ''), ('SDRAM', 525, 't', ''), ('Lecture des images', 424, 'o', ''), ('Auto-test', 250, 't', ''), ('Liaison et FIFO', 145, 'g', ''), ('Mémoires et divers', 175, 'n', '')]
    o = []
    for k, (n, v, c, s) in enumerate(L):
        y = 6 + k * 21; w = v / 5674 * 360
        o += [_t(158, y + 12, n, 9.8, a='end'), f'<rect x="166" y="{y}" width="{w:.1f}" height="15" rx="2" fill="{C[c][1]}" fill-opacity=".78"/>', _t(172 + w, y + 11.5, f'{v:,}'.replace(',', ' ') + (f'  ({s})' if s else ''), 9.4, '#334155', a='start')]
    return _svg(216, o)


def f_debits():
    L = [('CLEAR 640 × 360', 137, 123, 'Mpx/s'), ('BLIT 320 × 180', 67, 57.5, 'Mpx/s'), ('LINE de 640 pixels', 12, 11, 'Mpx/s'), ('CLEAR + 2 cubes', 150, 139, 'images/s')]; o = []
    for k, (n, s, r, u) in enumerate(L):
        y = 24 + k * 36; o.append(_t(138, y + 17, n, 9.8, a='end'))
        for d, v, c in ((0, s, '#94a3b8'), (13, r, '#1d4ed8')):
            w = v / 150 * 400; o += [f'<rect x="146" y="{y + d}" width="{w:.0f}" height="11" rx="1.5" fill="{c}"/>', _t(152 + w, y + d + 9, str(v).replace('.', ',') + (' ' + u), 8.8, '#334155', a='start')]
    o += [f'<rect x="146" y="4" width="10" height="10" fill="#94a3b8"/>', _t(161, 13, 'simulation', 9, '#475569', a='start'), f'<rect x="236" y="4" width="10" height="10" fill="#1d4ed8"/>', _t(251, 13, 'vraie carte', 9, '#475569', a='start')]
    return _svg(170, o)


def f_niveaux():
    L = [('v', 'Règles écrites', 'rapport 16'), ('b', 'Modèle Python', 'gfx_model.py'), ('t', 'Circuit Verilog', 'dossier gfx/'), ('g', 'Vraie carte', 'relecture par 0xE000')]
    o = [_b(12 + k * 170, 30, 140, 50, c, t, s) for k, (c, t, s) in enumerate(L)]
    o += [_f([(152, 55), (179, 55)], 'n', 1.6), _f([(322, 55), (349, 55)], 'b', 1.6, True), _t(336, 20, 'même image, au pixel près', 9.2, '#1d4ed8'), _f([(492, 55), (519, 55)], 'g', 1.6), _f([(592, 80), (592, 102), (252, 102), (252, 83)], 'g', 1.4), _t(422, 116, 'chaque démo compare des pixels relus à ceux du modèle', 9.2, '#15803d')]
    return _svg(122, o)
