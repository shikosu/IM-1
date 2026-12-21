#!/usr/bin/env python3
"""mkgfximg.py : image (PNG, JPG...) -> fichier .F16 pour gfx_img.imx, le programme d'essai des images de la carte graphique
(rapport 16, étape 4).

La carte graphique affiche des images F16 : un mot de 16 bits par pixel, RGB565 ([15:11] rouge, [10:5] vert, [4:0] bleu),
rangées l'une après l'autre (adresse = base + y x largeur + x), 640 x 360 par défaut (c'est l'écran 1280 x 720 en x2).

Ce que fait l'outil, dans l'ordre :
  1. lit l'image (Pillow) ; une image transparente est posée sur du noir ;
  2. cadrage : « cadrer » (défaut) remplit toute l'image en coupant ce qui dépasse, au centre ; « entier » garde toute l'image
     et complète avec du noir (bandes) ; « etirer » déforme l'image pour remplir ;
  3. réduction à la taille demandée (Lanczos) ;
  4. passage en RGB565 : chaque canal est arrondi au plus proche (5, 6 et 5 bits) ; tramage au choix :
       aucun  (défaut) : arrondi seul ; des paliers visibles sur les dégradés (32 niveaux de rouge, 64 de vert, 32 de bleu) ;
       bayer  : tramage ordonné 4 x 4, motif régulier, rapide ;
       floyd  : Floyd-Steinberg (diffusion d'erreur), le plus joli sur une photo, plus lent (quelques secondes) ;
  5. écriture du fichier.

Format .F16 (mots de 16 bits, octet haut d'abord ; 1 secteur de 512 octets d'en-tête puis les pixels) :
  mot 0-1   'IM' 'G1' = 0x494D 0x4731
  mot 2     version (1)
  mot 3, 4  largeur, hauteur (paires ; la largeur est aussi le pas d'une ligne)
  mot 5     format des pixels (1 = RGB565)
  mot 6..255  0
  mot 256.. largeur x hauteur pixels, ligne du haut d'abord, pixel de gauche d'abord
Taille du fichier = 512 + 2 x largeur x hauteur octets (460 800 + 512 pour 640 x 360).
Pourquoi ce format : c'est celui de .IMV et .IMA (en-tête d'un secteur, mots octet haut d'abord) : le programme gfx_img.imx
lit le fichier sur la carte SD en flux, comme PLAY.IMX et GIF.IMX, et range chaque mot tel quel dans la SDRAM de la carte graphique.

Usage :
  python3 outils/mkgfximg.py photo.jpg PHOTO.F16
  python3 outils/mkgfximg.py photo.jpg PHOTO.F16 --taille 640x360 --cadrage entier --tramage floyd --apercu apercu.png
  python3 outils/mkgfximg.py photo.jpg PHOTO.F16 --hex photo.hex      (un mot hexa par ligne : $readmemh d'un banc Verilog)
Ensuite : copier PHOTO.F16 sur la carte SD, puis au moniteur :  run gfx_img.imx PHOTO.F16
"""
import argparse
import os
import struct
import sys

import numpy as np

MAGIC = (0x494D, 0x4731)           # 'IM' 'G1'
HDR_WORDS = 256
W0, H0 = 640, 360
BAYER4 = np.array([[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]], dtype=np.float64)


# ------------------------------------------------------------------------------------------------ RGB565
def expand565(w):
    """Mots RGB565 (tableau) -> RVB 8 bits (h, w, 3) comme le matériel : R8 = {R5, R5[4:2]}, V8 = {V6, V6[5:4]}, B8 = {B5, B5[4:2]}."""
    w = np.asarray(w, dtype=np.uint16).astype(np.int32)
    r, g, b = (w >> 11) & 31, (w >> 5) & 63, w & 31
    return np.stack([(r << 3) | (r >> 2), (g << 2) | (g >> 4), (b << 3) | (b >> 2)], axis=-1).astype(np.uint8)


def quant565(rgb):
    """RVB 8 bits (h, w, 3) -> mots RGB565 par arrondi au plus proche (sans tramage)."""
    a = np.asarray(rgb, dtype=np.int32)
    r = (a[..., 0] * 31 + 127) // 255
    g = (a[..., 1] * 63 + 127) // 255
    b = (a[..., 2] * 31 + 127) // 255
    return ((r << 11) | (g << 5) | b).astype(np.uint16)


def quant_bayer(rgb):
    """Tramage ordonné 4 x 4 : on ajoute au canal (en unités de son pas de quantification) un seuil de la matrice de Bayer."""
    a = np.asarray(rgb, dtype=np.float64)
    h, w = a.shape[:2]
    thr = (np.tile(BAYER4, (h // 4 + 1, w // 4 + 1))[:h, :w] + 0.5) / 16.0 - 0.5          # de -0,47 à +0,47
    out = np.zeros((h, w), dtype=np.int32)
    for c, (levels, shift) in enumerate(((31, 11), (63, 5), (31, 0))):
        q = np.clip(np.floor(a[..., c] * levels / 255.0 + 0.5 + thr), 0, levels).astype(np.int32)
        out |= q << shift
    return out.astype(np.uint16)


def quant_floyd(rgb):
    """Floyd-Steinberg : l'erreur (entre le canal voulu et ce que la carte affichera vraiment) est répartie sur les voisins
    (7/16 à droite, 3/16 en bas à gauche, 5/16 en bas, 1/16 en bas à droite), en serpentin."""
    a = np.asarray(rgb, dtype=np.float64).copy()
    h, w = a.shape[:2]
    out = np.zeros((h, w), dtype=np.uint16)
    lv = (31, 63, 31)
    for y in range(h):
        xs = range(w) if y % 2 == 0 else range(w - 1, -1, -1)
        d = 1 if y % 2 == 0 else -1
        for x in xs:
            err = [0.0, 0.0, 0.0]
            for c in range(3):
                v = min(max(a[y, x, c], 0.0), 255.0)
                q = int(v * lv[c] / 255.0 + 0.5)
                shown = ((q << 3) | (q >> 2)) if lv[c] == 31 else ((q << 2) | (q >> 4))
                err[c] = v - shown
                out[y, x] |= q << (11, 5, 0)[c]
            for dx, dy, f in ((d, 0, 7), (-d, 1, 3), (0, 1, 5), (d, 1, 1)):
                xx, yy = x + dx, y + dy
                if 0 <= xx < w and yy < h:
                    for c in range(3):
                        a[yy, xx, c] += err[c] * f / 16.0
    return out


def convert(path_or_image, w=W0, h=H0, cadrage='cadrer', tramage='aucun'):
    """Image (chemin ou PIL.Image) -> tableau uint16 (h, w) de mots RGB565."""
    from PIL import Image, ImageOps
    im = Image.open(path_or_image) if isinstance(path_or_image, (str, os.PathLike)) else path_or_image
    im = ImageOps.exif_transpose(im)                       # photo de téléphone : remise dans le bon sens
    if im.mode in ('RGBA', 'LA', 'P'):
        im = im.convert('RGBA')
        fond = Image.new('RGBA', im.size, (0, 0, 0, 255))
        im = Image.alpha_composite(fond, im)
    im = im.convert('RGB')
    iw, ih = im.size
    if cadrage == 'etirer':
        im = im.resize((w, h), Image.LANCZOS)
    elif cadrage == 'entier':
        s = min(w / iw, h / ih)
        nw, nh = max(1, round(iw * s)), max(1, round(ih * s))
        im = im.resize((nw, nh), Image.LANCZOS)
        fond = Image.new('RGB', (w, h), (0, 0, 0))
        fond.paste(im, ((w - nw) // 2, (h - nh) // 2))
        im = fond
    else:                                                  # cadrer : on remplit, on coupe ce qui dépasse
        s = max(w / iw, h / ih)
        nw, nh = max(w, round(iw * s)), max(h, round(ih * s))
        im = im.resize((nw, nh), Image.LANCZOS)
        x0, y0 = (nw - w) // 2, (nh - h) // 2
        im = im.crop((x0, y0, x0 + w, y0 + h))
    rgb = np.asarray(im)
    return {'aucun': quant565, 'bayer': quant_bayer, 'floyd': quant_floyd}[tramage](rgb)


# ------------------------------------------------------------------------------------------------ fichier .F16
def header(w, h):
    hd = [0] * HDR_WORDS
    hd[0], hd[1], hd[2], hd[3], hd[4], hd[5] = MAGIC[0], MAGIC[1], 1, w, h, 1
    return hd


def pack(words):
    """Tableau (h, w) de mots -> contenu du fichier .F16 (octets)."""
    words = np.asarray(words, dtype=np.uint16)
    h, w = words.shape
    return struct.pack('>%dH' % HDR_WORDS, *header(w, h)) + words.astype('>u2').tobytes()


def unpack(data):
    """Contenu d'un .F16 -> tableau (h, w) uint16 ; ValueError si ce n'est pas un .F16."""
    if len(data) < 2 * HDR_WORDS:
        raise ValueError('fichier trop court')
    hd = struct.unpack('>%dH' % HDR_WORDS, data[:2 * HDR_WORDS])
    if (hd[0], hd[1]) != MAGIC or hd[2] != 1 or hd[5] != 1:
        raise ValueError("ce n'est pas un .F16 (en-tete 'IM' 'G1', version 1, RGB565)")
    w, h = hd[3], hd[4]
    if len(data) < 2 * HDR_WORDS + 2 * w * h:
        raise ValueError('fichier plus court que ce que dit l\'en-tete')
    return np.frombuffer(data, dtype='>u2', count=w * h, offset=2 * HDR_WORDS).reshape(h, w).astype(np.uint16)


def main(argv=None):
    ap = argparse.ArgumentParser(description='image -> .F16 pour la carte graphique (rapport 16, etape 4)')
    ap.add_argument('entree', help='image PNG, JPG... (tout ce que Pillow lit)')
    ap.add_argument('sortie', help='fichier .F16 (8 caracteres + .F16 au plus sur la carte SD : PHOTO.F16)')
    ap.add_argument('--taille', default=f'{W0}x{H0}', help=f'largeur x hauteur, paires (defaut {W0}x{H0})')
    ap.add_argument('--cadrage', choices=('cadrer', 'entier', 'etirer'), default='cadrer')
    ap.add_argument('--tramage', choices=('aucun', 'bayer', 'floyd'), default='aucun')
    ap.add_argument('--apercu', help='PNG de ce que la carte affichera (conversion RGB565 -> 8 bits du materiel)')
    ap.add_argument('--hex', help='un mot hexa par ligne ($readmemh d\'un banc Verilog)')
    a = ap.parse_args(argv)
    try:
        w, h = (int(t) for t in a.taille.lower().split('x'))
    except ValueError:
        raise SystemExit('--taille : largeur x hauteur, par exemple 640x360')
    if w < 2 or h < 1 or w % 2 or w > 1280 or h > 720:
        raise SystemExit('--taille : largeur paire de 2 a 1280, hauteur de 1 a 720')
    words = convert(a.entree, w, h, a.cadrage, a.tramage)
    open(a.sortie, 'wb').write(pack(words))
    print(f'{a.sortie} : {w} x {h} pixels RGB565, {HDR_WORDS + w * h} mots ({2 * (HDR_WORDS + w * h)} octets)')
    if a.apercu:
        from PIL import Image
        Image.fromarray(expand565(words)).save(a.apercu)
        print(f'{a.apercu} : apercu')
    if a.hex:
        with open(a.hex, 'w') as f:
            f.write('\n'.join(f'{int(v):04x}' for v in words.reshape(-1)) + '\n')
        print(f'{a.hex} : {w * h} mots')


if __name__ == '__main__':
    main()
