#!/usr/bin/env python3
"""mkgif.py : GIF animé, ou extrait de vidéo, -> fichier .IMA pour le lecteur GIF.IMX de l'IM-1 (rapport 14).

Deux sortes de .IMA, que GIF.IMX lit toutes les deux :
  - 65 536 couleurs, jusqu'à 1280 x 720, pour la carte graphique (--definition auto, 1280, 640 ou 320) : format et calcul dans mkanim.py ;
  - 16 couleurs, 256 x 144, sans carte graphique (--definition 16) : c'est ce qui est décrit ci-dessous. Toutes les images sont brutes
    (4 bits par pixel, une palette commune). Le lecteur les charge une fois dans la SDRAM puis les rejoue en boucle sans plus toucher à la carte.

Ce que fait l'outil, dans l'ordre :
  1. lit les images du GIF (Pillow) ; une image transparente est posée sur la couleur de fond. Pour une vidéo, ffmpeg donne
     un extrait (--debut, --duree) à --fps images par seconde ; le son est ignoré ;
  2. cadrage : « zoom » = fenêtre 16:9 FIXE autour de la zone où le dessin bouge (le personnage remplit la hauteur),
     « entier » = toute l'image ;
  3. réduction à 256 x 144 ;
  4. palette de 16 couleurs (4 bits par canal, comme le matériel) choisie par k-moyennes sur TOUTES les images,
     la couleur de fond étant imposée (elle sert aussi de bordure d'écran) ;
  5. chaque pixel prend la couleur de palette la plus proche ;
  6. durées : le GIF donne des millisecondes, l'écran compte des balayages de 1/60 s. Les temps cumulés sont arrondis
     au balayage le plus proche : la boucle dure exactement la même durée que le GIF (pas d'erreur qui s'accumule).

Format .IMA (mots de 16 bits, octet haut d'abord ; 1 secteur de 512 octets d'en-tête puis les images) :
  mot 0-1   'IM' 'A1' = 0x494D 0x4131
  mot 2     version (1)
  mot 3, 4  largeur (256), hauteur (144)
  mot 5     nombre d'images N (1 à 224)
  mot 6     drapeaux (bit 0 : boucle ; toujours 1)
  mot 7     VID_COLORS : couleur de la bordure de l'écran (numéro de palette, dans les deux quartets)
  mot 8     durée totale de la boucle en balayages (somme des durées)
  mot 16-31 palette : 16 entrées de 12 bits {R, V, B}
  mot 32..  durée de chaque image, en balayages de 1/60 s (N mots)
  puis N images de 9 216 mots : 64 mots par ligne, 4 pixels par mot (le pixel de gauche = bits 15:12)
Taille du fichier = 512 + N x 18 432 octets.

Usage :
  python3 outils/mkgif.py animation.gif FEMME.IMA
  python3 outils/mkgif.py animation.gif FEMME.IMA --cadrage entier --apercu apercu.png --verifier
  python3 outils/mkgif.py film.mp4 FILM.IMA --cadrage entier --debut 12 --duree 5 --fps 15 --fond 0,0,0
"""
import argparse
import os
import struct
import subprocess
import sys

import numpy as np
import mkanim
from PIL import Image, UnidentifiedImageError

W, H = 256, 144
WORDS = W * H // 4                 # 9 216 mots par image
MAGIC = (0x494D, 0x4131)           # 'IM' 'A1'
MAXN = 224                         # les durées tiennent dans les mots 32 à 255 de l'en-tête
HDR_WORDS = 256
SCANS_PER_S = 60


# ------------------------------------------------------------------------------------------------ lecture du GIF
def read_gif(path, fond=None):
    """-> (images RGB uint8 [N, h, w, 3], durées en ms [N], couleur de fond (r, g, b))."""
    im = Image.open(path)
    n = getattr(im, 'n_frames', 1)
    rgba, dur = [], []
    for i in range(n):
        im.seek(i)
        rgba.append(np.array(im.convert('RGBA')))
        d = im.info.get('duration', 0)
        dur.append(d if d > 10 else 100)               # 0 ou 10 ms : les navigateurs prennent 100 ms
    a = np.array(rgba)
    if fond is None:                                    # la couleur la plus fréquente sur les bords de toutes les images
        edge = np.concatenate([a[:, 0, :, :3].reshape(-1, 3), a[:, -1, :, :3].reshape(-1, 3),
                               a[:, :, 0, :3].reshape(-1, 3), a[:, :, -1, :3].reshape(-1, 3)])
        vals, cnt = np.unique(edge, axis=0, return_counts=True)
        fond = tuple(int(x) for x in vals[cnt.argmax()])
    alpha = a[..., 3:4].astype(np.float32) / 255.0
    rgb = a[..., :3].astype(np.float32) * alpha + np.array(fond, np.float32) * (1 - alpha)
    return np.clip(np.rint(rgb), 0, 255).astype(np.uint8), dur, fond


def read_video(path, debut=0.0, duree=5.0, fps=15, fond=None, suivi=lambda n: None):
    """Comme read_gif, pour un extrait de vidéo (duree 0 = jusqu'à la fin). Images réduites à 960 pixels de côté au plus :
    assez pour un zoom, et 224 images tiennent en mémoire. `suivi` reçoit le nombre d'images lues."""
    import mkimv
    voulu = max(1, round(duree * fps)) if duree else MAXN + 1
    vf = (f"fps={fps},scale='min(960,iw)':'min(960,ih)':force_original_aspect_ratio=decrease:flags=area")
    cmd = [mkimv.ffmpeg_path(), '-v', 'error', '-nostdin', *(['-ss', str(debut)] if debut else []), '-i', path, '-an', '-vf', vf,
           '-frames:v', str(min(voulu, MAXN + 1)), '-f', 'image2pipe', '-c:v', 'ppm', '-']
    p = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE)
    imgs = []
    try:
        while p.stdout.readline() == b'P6\n':                           # PPM : « P6 », « largeur hauteur », « 255 », puis les octets RVB
            w, h = map(int, p.stdout.readline().split())
            p.stdout.readline()
            imgs.append(np.frombuffer(p.stdout.read(w * h * 3), np.uint8).reshape(h, w, 3))
            suivi(len(imgs))
            if len(imgs) > MAXN:
                raise SystemExit(f"une animation a {MAXN} images au plus, soit {MAXN / fps:.1f} s à {fps} images par seconde : ".replace('.', ',') +
                                 "raccourcis l'extrait ou baisse les images par seconde")
        if p.wait():
            raise SystemExit('ffmpeg a échoué (lecture de la vidéo)')
    finally:
        if p.poll() is None:
            p.kill()
        p.stdout.close()
        p.wait()
    if not imgs:
        raise SystemExit('aucune image à cet endroit de la vidéo')
    if fond is None:                                    # comme pour un GIF, mais à 4 bits près : la compression fait varier un peu la couleur
        edge = nib(np.concatenate([b for a in imgs for b in (a[0], a[-1], a[:, 0], a[:, -1])]))
        vals, cnt = np.unique(edge, axis=0, return_counts=True)
        fond = tuple(int(x) * 17 for x in vals[cnt.argmax()])
    return imgs, [1000 / fps] * len(imgs), fond


# ------------------------------------------------------------------------------------------------ cadrage
def boite_mouvement(imgs, fond, seuil=30):
    """Rectangle (x0, y0, x1, y1) (x1, y1 exclus) qui contient tout ce qui n'est pas du fond, sur toutes les images."""
    h, w = imgs[0].shape[:2]
    lignes, colonnes = np.zeros(h, bool), np.zeros(w, bool)
    for im in imgs:                                                     # une par une : 224 images de vidéo d'un coup prendraient des Go
        diff = np.abs(im.astype(np.int16) - np.array(fond, np.int16)).sum(axis=2) > seuil
        lignes |= diff.any(axis=1)
        colonnes |= diff.any(axis=0)
    ys, xs = np.where(lignes)[0], np.where(colonnes)[0]
    if len(xs) == 0:
        return 0, 0, w, h
    return int(xs[0]), int(ys[0]), int(xs[-1]) + 1, int(ys[-1]) + 1


def fenetre(imgs, fond, cadrage, marge):
    """Fenêtre de découpe 16:9 (x0, y0, largeur, hauteur) dans l'image source, la même pour toutes les images."""
    h, w = imgs[0].shape[:2]
    if cadrage == 'entier':
        # toute l'image, ramenée au 16:9 en ajoutant du fond si elle ne l'est pas
        if w * 9 >= h * 16:
            return 0, int(round((h - w * 9 / 16) / 2)), w, int(round(w * 9 / 16))
        return int(round((w - h * 16 / 9) / 2)), 0, int(round(h * 16 / 9)), h
    x0, y0, x1, y1 = boite_mouvement(imgs, fond)
    bh, bw = y1 - y0, x1 - x0
    ch = max(bh * (1 + 2 * marge), bw * (1 + 2 * marge) * 9 / 16)       # il faut que le dessin tienne en hauteur ET en largeur
    cw = ch * 16 / 9
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    return int(round(cx - cw / 2)), int(round(cy - ch / 2)), int(round(cw)), int(round(ch))


def decouper(img, fen, fond, reduc, taille=None):
    """Découpe la fenêtre (le fond complète ce qui sort de l'image) puis réduit à 256 x 144, ou à `taille` (largeur, hauteur) :
    là, une image plus petite est agrandie en douceur, sauf avec « pixels » (pixels nets, pour le pixel art)."""
    x0, y0, cw, ch = fen
    h, w = img.shape[:2]
    canvas = np.empty((ch, cw, 3), np.uint8)
    canvas[:] = np.array(fond, np.uint8)
    sx0, sy0, sx1, sy1 = max(x0, 0), max(y0, 0), min(x0 + cw, w), min(y0 + ch, h)
    if sx1 > sx0 and sy1 > sy0:
        canvas[sy0 - y0:sy1 - y0, sx0 - x0:sx1 - x0] = img[sy0:sy1, sx0:sx1]
    filt = {'boite': Image.BOX, 'lanczos': Image.LANCZOS, 'bilineaire': Image.BILINEAR, 'pixels': Image.BOX}[reduc]
    if taille and cw < taille[0] and reduc == 'boite':
        filt = Image.BICUBIC
    return np.array(Image.fromarray(canvas).resize(taille or (W, H), filt))


# ------------------------------------------------------------------------------------------------ palette
def nib(v):
    """octet 8 bits -> quartet le plus proche (le matériel double le quartet : 0xF -> 0xFF)."""
    return np.clip(np.rint(np.asarray(v, np.float32) / 17.0), 0, 15).astype(np.int32)


def choisir_palette(frames, fond, n=16, graine=1):
    """16 couleurs par k-moyennes pondérées sur les couleurs de toutes les images. La couleur de fond (arrondie à 4 bits)
    est la première entrée et ne bouge pas. -> tableau [16, 3] de quartets (0 à 15)."""
    px = np.concatenate([f.reshape(-1, 3) for f in frames])
    code = nib(px)                                                      # arrondi à 4 bits d'abord : seulement 4 096 couleurs possibles
    key = code[:, 0] * 256 + code[:, 1] * 16 + code[:, 2]
    vals, cnt = np.unique(key, return_counts=True)
    pts = np.stack([vals // 256, (vals // 16) % 16, vals % 16], axis=1).astype(np.float64) * 17.0
    wgt = cnt.astype(np.float64)
    wc = np.array([3.0, 4.0, 2.0])                                      # l'œil est plus sensible au vert qu'au bleu
    bg = nib(np.array(fond)).astype(np.float64) * 17.0
    cent = [bg]
    rng = np.random.default_rng(graine)
    dmin = (((pts - bg) ** 2) * wc).sum(axis=1)
    for _ in range(n - 1):                                              # k-moyennes++ : le prochain centre est tiré LOIN des autres
        p = dmin * wgt
        if p.sum() <= 0:
            break
        c = pts[rng.choice(len(pts), p=p / p.sum())]
        cent.append(c)
        dmin = np.minimum(dmin, (((pts - c) ** 2) * wc).sum(axis=1))
    cent = np.array(cent)
    for _ in range(60):                                                 # Lloyd : chaque centre = moyenne de ses points (le fond reste fixe)
        d = (((pts[:, None, :] - cent[None, :, :]) ** 2) * wc).sum(axis=2)
        lab = d.argmin(axis=1)
        new = cent.copy()
        for k in range(1, len(cent)):
            m = lab == k
            if m.any():
                new[k] = (pts[m] * wgt[m, None]).sum(axis=0) / wgt[m].sum()
        if np.allclose(new, cent, atol=0.01):
            break
        cent = new
    q = nib(cent)                                                       # retour aux quartets
    while len(q) < n:                                                   # (très peu de couleurs dans le GIF : on complète avec le fond)
        q = np.vstack([q, q[0]])
    return q


def trier_palette(q):
    """Du plus sombre au plus clair (comme mkimv --palette-auto), la couleur de fond (entrée 0 avant tri) suivie à la trace.
    -> (palette triée [16, 3], numéro de la couleur de fond après tri)."""
    lum = q @ np.array([0.30, 0.59, 0.11])
    order = np.argsort(lum, kind='stable')
    return q[order], int(np.where(order == 0)[0][0])


def appliquer_palette(frame, q):
    """frame [h, w, 3] uint8 -> indices de palette [h, w] (couleur la plus proche, mêmes poids que choisir_palette)."""
    pal = q.astype(np.float32) * 17.0
    wc = np.array([3.0, 4.0, 2.0], np.float32)
    f = frame.reshape(-1, 3).astype(np.float32)
    out = np.empty(len(f), np.uint8)
    for s in range(0, len(f), 16384):
        d = (((f[s:s + 16384, None, :] - pal[None, :, :]) ** 2) * wc).sum(axis=2)
        out[s:s + 16384] = d.argmin(axis=1)
    return out.reshape(frame.shape[:2])


# ------------------------------------------------------------------------------------------------ durées
def durees_balayages(dur_ms):
    """Durées du GIF (ms) -> durées en balayages de 1/60 s. Les TEMPS CUMULÉS sont arrondis : l'erreur ne s'accumule jamais
    (la boucle dure autant que le GIF, à un demi-balayage près) et chaque image dure au moins 1 balayage."""
    out, t, prev = [], 0.0, 0
    for k, d in enumerate(dur_ms):
        t += d
        v = max(int(round(t * SCANS_PER_S / 1000.0)), prev + 1)
        out.append(v - prev)
        prev = v
    return out


# ------------------------------------------------------------------------------------------------ fichier .IMA
def pack_frame(idx):
    """indices [144, 256] (0..15) -> 9 216 mots (4 pixels par mot, pixel de gauche = bits 15:12)."""
    a = idx.reshape(H, W // 4, 4).astype(np.uint32)
    return ((a[..., 0] << 12) | (a[..., 1] << 8) | (a[..., 2] << 4) | a[..., 3]).reshape(-1).astype(np.uint16)


def unpack_frame(words):
    w = np.asarray(words, np.uint16).reshape(H, W // 4)
    return np.stack([(w >> 12) & 15, (w >> 8) & 15, (w >> 4) & 15, w & 15], axis=2).reshape(H, W).astype(np.uint8)


def ecrire_ima(path, frames_idx, pal, bord, scans):
    n = len(frames_idx)
    hdr = np.zeros(HDR_WORDS, np.uint16)
    hdr[0], hdr[1], hdr[2], hdr[3], hdr[4], hdr[5], hdr[6] = MAGIC[0], MAGIC[1], 1, W, H, n, 1
    hdr[7] = (bord << 4) | bord
    hdr[8] = sum(scans)
    for i, (r, g, b) in enumerate(pal):
        hdr[16 + i] = (int(r) << 8) | (int(g) << 4) | int(b)
    for i, d in enumerate(scans):
        hdr[32 + i] = d
    data = hdr.astype('>u2').tobytes() + b''.join(pack_frame(f).astype('>u2').tobytes() for f in frames_idx)
    with open(path, 'wb') as fh:
        fh.write(data)
    return len(data)


def lire_ima(path):
    """-> dict(n, palette [16, 3] (quartets), bord, scans [n], frames [n, 144, 256] indices, hdr)"""
    raw = open(path, 'rb').read()
    w = np.frombuffer(raw, '>u2')
    hdr = w[:HDR_WORDS].astype(np.uint16)
    if (int(hdr[0]), int(hdr[1])) != MAGIC:
        raise ValueError('ce n\'est pas un .IMA')
    n = int(hdr[5])
    if len(w) != HDR_WORDS + n * WORDS:
        raise ValueError(f'taille incohérente : {len(w)} mots au lieu de {HDR_WORDS + n * WORDS}')
    pal = np.array([[(int(hdr[16 + i]) >> 8) & 15, (int(hdr[16 + i]) >> 4) & 15, int(hdr[16 + i]) & 15] for i in range(16)])
    frames = np.array([unpack_frame(w[HDR_WORDS + k * WORDS:HDR_WORDS + (k + 1) * WORDS]) for k in range(n)])
    return dict(n=n, palette=pal, bord=int(hdr[7]) & 15, scans=[int(x) for x in hdr[32:32 + n]], frames=frames, hdr=hdr)


def rendre_rgb(idx, pal):
    """indices -> image RGB 8 bits (le matériel double chaque quartet)."""
    return (np.asarray(pal, np.uint8) * 17)[idx]


# ------------------------------------------------------------------------------------------------ programme
def calculer(src, cadrage='zoom', marge=0.03, reduc='boite', fond=None, say=lambda *a: None, video=None, progres=None,
             definition='16'):
    """Tout le calcul, sans rien écrire -> dict(n, pal, bord, scans, frames (indices), fen, reduites (images avant palette)).
    definition autre que '16' : 65 536 couleurs -> le dict de mkanim.calculer, plus fen, fond et garde.
    video : None pour un GIF, sinon dict(debut, duree, fps). progres(fait, total) est appelé pendant le calcul d'une vidéo."""
    if video:
        prevu = min(MAXN, max(1, round(video['duree'] * video['fps']))) if video['duree'] else MAXN
        suivi = (lambda n: progres(min(n, prevu), 2 * prevu)) if progres else (lambda n: None)
        imgs, dur, fond = read_video(src, **video, fond=fond, suivi=suivi)
    else:
        imgs, dur, fond = read_gif(src, fond)
    n = len(imgs)
    if n > MAXN:
        raise SystemExit(f'{n} images : trop (maximum {MAXN})')
    say(f'{src} : {imgs[0].shape[1]} x {imgs[0].shape[0]}, {n} images, {sum(dur):g} ms, fond {fond}')
    fen = fenetre(imgs, fond, cadrage, marge)
    if definition != '16':
        say(f'cadrage {cadrage} : fenêtre {fen[2]} x {fen[3]} à partir de ({fen[0]}, {fen[1]})')
        scans = durees_balayages(dur)
        c = mkanim.calculer(lambda k, w, h: decouper(imgs[k], fen, fond, reduc, (w, h)), n, scans, fen[2], definition,
                            progres=(lambda fait, total: progres(total + fait, 2 * total)) if progres else None)
        return dict(c, fen=fen, fond=fond, garde=mkanim.grouper(scans)[0])
    say(f'cadrage {cadrage} : fenêtre {fen[2]} x {fen[3]} à partir de ({fen[0]}, {fen[1]}), réduction x{fen[3] / H:.2f}')
    frames = np.array([decouper(im, fen, fond, reduc) for im in imgs])
    q = choisir_palette(frames, fond)
    pal, bord = trier_palette(q)
    idx = []
    for k, f in enumerate(frames):
        idx.append(appliquer_palette(f, pal))
        if progres and video:
            progres(n + k + 1, 2 * n)
    return dict(n=n, pal=pal, bord=bord, scans=durees_balayages(dur), frames=idx, fen=fen, fond=fond, reduites=frames)


def planche(images, sortie, cols=6):
    h, w = images[0].shape[:2]
    sheet = np.full((-(-len(images) // cols) * h, cols * w, 3), 128, np.uint8)
    for k, im in enumerate(images):
        sheet[k // cols * h:(k // cols + 1) * h, k % cols * w:(k % cols + 1) * w] = im
    Image.fromarray(sheet).save(sortie)


def convertir(src, dst, cadrage='zoom', marge=0.03, reduc='boite', fond=None, apercu=None, verifier=False, quiet=False, video=None,
              definition='16'):
    def say(*a):
        if not quiet:
            print(*a)
    c = calculer(src, cadrage, marge, reduc, fond, say, video, definition=definition)
    if definition != '16':
        size = mkanim.ecrire(dst, c)
        say(f"{dst} : {size} octets, {c['n']} images de {c['w']} x {c['h']} en 65 536 couleurs, boucle de {sum(c['scans']) * 1000 / 60:.0f} ms")
        say(f"réserve : {c['blocs']} blocs sur {mkanim.MODES[c['definition']]['bandes'] * mkanim.LARGE}, seuil {c['seuil']}"
            + (f", {len(dur_sautees)} images d'un seul balayage sautées" if (dur_sautees := range(c['garde'][-1] + 1 - c['n'])) else ''))
        if verifier:
            d = mkanim.lire(dst)
            assert d['scans'] == c['scans'] and all((a == b).all() for a, b in zip(d['images'], c['images'], strict=True))
            say('vérification : relecture du fichier identique aux images calculées')
        if apercu:
            planche([mkanim.rvb(i) for i in c['images']], apercu)
            say(f"aperçu (planche des {c['n']} images telles que l'IM-1 les affichera) : {apercu}")
        return c
    n, pal, bord, scans, idx, frames = c['n'], c['pal'], c['bord'], c['scans'], c['frames'], c['reduites']
    size = ecrire_ima(dst, idx, pal, bord, scans)
    say(f'{dst} : {size} octets, {n} images, durées en balayages {scans} (boucle de {sum(scans)} balayages = {sum(scans) * 1000 / 60:.0f} ms)')
    say('palette : ' + ' '.join(f'{int(r):X}{int(g):X}{int(b):X}' for r, g, b in pal) + f' ; bordure = couleur n° {bord}')
    err = np.mean([np.abs(rendre_rgb(i, pal).astype(int) - f.astype(int)).mean() for i, f in zip(idx, frames)])
    say(f'écart moyen avec l\'image réduite : {err:.2f} / 255 par canal')
    if verifier:
        d = lire_ima(dst)
        assert d['n'] == n and d['scans'] == scans and d['bord'] == bord
        assert (d['palette'] == pal).all()
        assert all((d['frames'][k] == idx[k]).all() for k in range(n))
        say('vérification : relecture du fichier identique aux images calculées')
    if apercu:
        planche([rendre_rgb(i, pal) for i in idx], apercu)
        say(f'aperçu (planche des {n} images telles que l\'IM-1 les affichera) : {apercu}')
    return dict(n=n, pal=pal, bord=bord, scans=scans, frames=idx, fen=c['fen'])


def main():
    ap = argparse.ArgumentParser(description='GIF animé ou extrait de vidéo -> .IMA (rapport 14)')
    ap.add_argument('gif', help='un GIF, ou une vidéo (.mp4, .mov…)')
    ap.add_argument('ima')
    ap.add_argument('--cadrage', choices=['zoom', 'entier'], default='zoom', help='zoom (défaut) : fenêtre 16:9 fixe autour du mouvement')
    ap.add_argument('--marge', type=float, default=0.03, help='marge autour du dessin en cadrage zoom, en part de sa hauteur (défaut 0,03)')
    ap.add_argument('--reduction', choices=['boite', 'lanczos', 'bilineaire', 'pixels'], default='boite',
                    help='pixels : agrandir une petite image sans la lisser (pixel art)')
    ap.add_argument('--definition', choices=['auto', *mkanim.MODES, '16'], default='auto',
                    help='auto (défaut) : la plus fine qui tient en mémoire, en 65 536 couleurs, avec la carte graphique ; 16 : 256 x 144 en 16 couleurs')
    ap.add_argument('--fond', help='couleur de fond R,V,B (défaut : la couleur des bords du GIF)')
    ap.add_argument('--debut', type=float, default=0.0, help='vidéo : début de l\'extrait, en secondes')
    ap.add_argument('--duree', type=float, default=5.0, help='vidéo : durée de l\'extrait, en secondes (0 = jusqu\'à la fin ; 224 images au plus)')
    ap.add_argument('--fps', type=int, choices=range(1, 31), default=15, metavar='1-30', help='vidéo : images par seconde (défaut 15)')
    ap.add_argument('--apercu', help='écrit une planche PNG des images telles qu\'elles seront affichées')
    ap.add_argument('--verifier', action='store_true')
    a = ap.parse_args()
    fond = tuple(int(x) for x in a.fond.split(',')) if a.fond else None
    try:
        with Image.open(a.gif):
            video = None
    except UnidentifiedImageError:
        video = dict(debut=a.debut, duree=a.duree, fps=a.fps)
    convertir(a.gif, a.ima, a.cadrage, a.marge, a.reduction, fond, a.apercu, a.verifier, video=video, definition=a.definition)


if __name__ == '__main__':
    main()
