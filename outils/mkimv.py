#!/usr/bin/env python3
"""mkimv.py : convertit une vidéo (.mp4, .mkv, .avi…) en fichier .IMV lisible par PLAY.IMX sur l'IM-1 (rapport 09).

Ce qu'il fait (sur le Mac, avec ffmpeg) :
  image : 30 images/s, réduite à 256 × 192 (bandes noires si ce n'est pas du 4:3), 1 bit par pixel
          (seuil, ou tramage pour une vidéo en niveaux de gris) ;
  son   : mono, 15 750 Hz, 8 bits non signés (la fréquence exacte du matériel de l'IM-1) ;
  puis il compresse : pour chaque image, seuls les mots de 16 pixels qui CHANGENT par rapport à
  l'image précédente sont écrits (jetons SAUTE / COPIE / REMPLIT).

Format .IMV (mots de 16 bits, octet haut d'abord, comme les .IMX) :
  secteur 0 (256 mots) = en-tête
    0-1  'IM' 'V1' (0x494D 0x5631)        2  version (1)
    3    largeur (256)   4 hauteur (192)  5  images par seconde
    6    fréquence du son (15 750)        7-8 nombre d'images (32 bits, poids faible d'abord)
    9    drapeaux : bit 0 = il y a du son ; bit 1 = couleur par case de 8 × 8 (rapport 11) ;
         bit 2 = image 4 bits par pixel 256 × 144 (rapport 12 : hauteur = 144, image en 3 plans de 3 072 mots) ;
         bit 3 = palette programmable : les mots 16 à 31 sont les 16 couleurs {R, V, B} sur 12 bits (rapport 12 v3) ;
         bit 4 = double tampon (avec le bit 2) : l'image k est dessinée dans l'image SDRAM (k+1) mod 2, qui contient l'image
         k-2 : les jetons de l'image k sont donc calculés par rapport à l'image k-2 (rapport 12 v3)
    10   couleurs {fond, encre} pour VID_COLORS (0x0F) ; en couleur par case : seulement la bordure (fond)
    11   mots de son par seconde (pour info) ; le reste = 0
  puis, à partir du secteur 1, un enregistrement par image :
    n, puis n mots de son (2 échantillons par mot, octet haut joué en premier)
    [si drapeau bit 1] les jetons des ATTRIBUTS (384 mots = 768 cases × 1 octet {fond, encre}, octet haut = case de
    gauche), terminés par 0x0000, avec les mêmes jetons que ci-dessous mais sur 384 mots ;
    puis les jetons de l'image, terminés par 0x0000 (image 4 bits : TROIS suites de jetons, une par page de 3 072 mots) :
      00nn nnnn nnnn nnnn  SAUTE n mots (inchangés)          (n ≥ 1)
      01nn …               COPIE : les n mots suivants vont à l'écran
      10nn …               REMPLIT : le mot suivant est écrit n fois
      0x0000               fin de l'image
  après la dernière image : 0xC000 (fin du fichier).
  Décalage du son : l'enregistrement 0 porte le son des images 0 ET 1, l'enregistrement k (k ≥ 1) celui
  de l'image k+1 : la FIFO garde ainsi une image d'avance et ne se vide jamais pendant le dessin.

Usage :
  python3 outils/mkimv.py video.mp4 BADAPPLE.IMV
  options : --debut 12.5  --duree 10  (extrait, en secondes)   --seuil 128   --tramage
            --trame bayer|ed|seuil   --melange 0.55,0.35,0.10   --contraste 1.2   --gamma 1.3   --couleurs 0:F
            --couleur-case   (16 couleurs : 2 couleurs par case de 8 × 8, rapport 11)   --saturation 1.3   --stabilite 1   --simplicite 0.3   --trame-case seuil|bayer
            --couleur-pixel  (16 couleurs par pixel, 256 × 144, rapport 12)   --budget 2800   --tramage-pixel 0   --stabilite-pixel 0.3   --palette-auto (16 couleurs choisies d'après la vidéo)   --double-tampon   --palette 000,FFF,… (16 couleurs imposées)
            --sans-son   --dither   --gain -6 (dB)   --clair (graves coupés, son adapté au haut-parleur)   --passe-haut 200   --fps 30   --verifier (relit le .IMV et le compare image par image)
Puis copie le .IMV sur la carte microSD (Finder) avec PLAY.IMX, et sur l'IM-1 :  run play.imx badapple.imv
"""
import argparse, array, hashlib, os, re, shutil, struct, subprocess, sys
import numpy as np

W, H = 256, 192
WORDS = W * H // 16                 # 3 072 mots par image
FBYTES = WORDS * 2
FS = 15750                          # Hz : 25,2 MHz / 1 600 (fixé par le matériel)
MAGIC = (0x494D, 0x5631)
T_END, T_EOF = 0x0000, 0xC000
MAXN = 0x3FFF
ATTRW = 384                         # mots d'attributs : 32 × 24 cases de 8 × 8, 2 cases par mot (rapport 11)


def ffmpeg_path():
    p = shutil.which('ffmpeg')
    if not p:
        raise SystemExit("ffmpeg introuvable : installe-le avec « brew install ffmpeg »")
    return p


def probe_fps(src):
    """Images par seconde de la source (ffprobe), ou None."""
    fp = shutil.which('ffprobe')
    if not fp:
        return None
    r = subprocess.run([fp, '-v', 'error', '-select_streams', 'v:0', '-show_entries', 'stream=avg_frame_rate',
                        '-of', 'default=nw=1:nk=1', src], capture_output=True, text=True)
    m = re.match(r'(\d+)/(\d+)', r.stdout.strip())
    if m and int(m.group(2)):
        return int(m.group(1)) / int(m.group(2))
    return None


def probe_duree(src):
    """Durée de la source en secondes (ffprobe), ou None."""
    fp = shutil.which('ffprobe')
    if not fp:
        return None
    r = subprocess.run([fp, '-v', 'error', '-show_entries', 'format=duration', '-of', 'default=nw=1:nk=1', src],
                       capture_output=True, text=True)
    try:
        return float(r.stdout.strip())
    except ValueError:
        return None


def images_brutes(cmd, nb):
    """Générateur : lance ffmpeg et rend ses images une par une (nb octets chacune). Si on arrête de lire avant la fin
    (conversion annulée, erreur), ffmpeg est arrêté aussi."""
    p = subprocess.Popen(cmd, stdout=subprocess.PIPE)
    fini = False
    try:
        while True:
            b = p.stdout.read(nb)
            if len(b) < nb:
                break
            yield b
        fini = True
    finally:
        if not fini:
            p.kill()
        p.stdout.close()
        p.wait()
    if p.returncode:
        raise SystemExit('ffmpeg a échoué (image)')


def filtre_image(fps, seuil, trame, melange=None, contraste=1.0, gamma=1.0):
    """Chaîne de filtres ffmpeg : image couleur de n'importe quelle taille -> 256 x 192, 1 bit par pixel.
      1. fps        : cadence voulue (ffmpeg répète ou saute des images)
      2. scale+pad  : tient dans 256 x 192 en gardant les proportions, bandes noires en haut/bas ou à gauche/droite
      3. eq         : contraste / gamma (facultatif) avant de perdre la couleur
      4. gris       : couleur -> niveau de gris. Par défaut ffmpeg pondère le rouge, le vert et le bleu comme l'oeil
                      (0,30 R + 0,59 V + 0,11 B) ; `melange` (r, v, b) permet d'éclaircir une couleur
      5. 1 bit      : trame = 'seuil' (blanc si gris >= seuil), 'bayer' (tramage ordonné : motif fixe, stable
                      d'une image à l'autre) ou 'ed' (diffusion d'erreur : plus fin mais scintille)"""
    vf = (f'fps={fps},scale={W}:{H}:force_original_aspect_ratio=decrease:flags=area,'
          f'pad={W}:{H}:(ow-iw)/2:(oh-ih)/2:black')
    if contraste != 1.0 or gamma != 1.0:
        vf += f',eq=contrast={contraste}:gamma={gamma}'
    if melange:
        r, v, b = melange
        vf += f',format=rgb24,colorchannelmixer={r}:{v}:{b}:0:{r}:{v}:{b}:0:{r}:{v}:{b}:0'
    vf += ',format=gray'
    if trame == 'seuil':
        vf += f",lut=y='if(gte(val\\,{seuil})\\,255\\,0)'"
    elif trame == 'bayer':
        vf += ',scale=sws_dither=bayer,format=monob'
    elif trame == 'ed':
        vf += ',scale=sws_dither=ed,format=monob'
    else:
        raise SystemExit(f"trame inconnue : {trame}")
    return vf


def video_frames(src, fps, seuil, tramage, debut, duree, melange=None, contraste=1.0, gamma=1.0):
    """Générateur : chaque image = 6 144 octets = 3 072 mots (octet haut d'abord), bit à 1 = blanc = encre."""
    cut = (['-ss', str(debut)] if debut else []) + (['-t', str(duree)] if duree else [])
    trame = 'ed' if tramage is True else (tramage or 'seuil')
    vf = filtre_image(fps, seuil, trame, melange, contraste, gamma)
    cmd = [ffmpeg_path(), '-v', 'error', *cut, '-i', src, '-an', '-vf', vf,
           '-f', 'rawvideo', '-pix_fmt', 'monob', '-']
    # monob : 1 bit par pixel, pixel de gauche dans le bit de poids fort, 1 = blanc
    yield from images_brutes(cmd, FBYTES)


def audio_samples(src, debut, duree, dither=False, gain=0.0, passe_haut=0, limiter=False):
    """Son mono 15 750 Hz, 8 bits non signés. dither : bruit triangulaire avant l'arrondi à 8 bits (le grain devient un
    souffle régulier au lieu d'une distorsion qui suit la musique) ; gain : en dB (négatif = plus faible)."""
    cut = (['-ss', str(debut)] if debut else []) + (['-t', str(duree)] if duree else [])
    filt = []
    if passe_haut:
        filt.append(f'highpass=f={passe_haut}')          # le petit haut-parleur ne sait pas rendre les graves : on les retire
    if limiter:                                         # écrase les pointes (grosse caisse) puis remonte le niveau
        filt.append('alimiter=limit=0.25:attack=1:release=30:level=disabled')
        filt.append('volume=10dB')
        filt.append('alimiter=limit=0.95:level=disabled')
    if gain:
        filt.append(f'volume={gain}dB')
    filt.append(f'aresample={FS}' + (':dither_method=triangular_hp' if dither else ''))
    cmd = [ffmpeg_path(), '-v', 'error', *cut, '-i', src, '-vn', '-ac', '1', '-af', ','.join(filt), '-f', 'u8', '-']
    r = subprocess.run(cmd, capture_output=True)
    if r.returncode:
        return b''                  # pas de piste son
    return r.stdout


def encode_frame(cur, prev, n=WORDS):
    """Jetons d'une image (liste de mots) : ce qu'il faut écrire pour passer de prev à cur.
    n = nombre de mots (3 072 pour l'image, 384 pour les attributs de couleur)."""
    out = []
    i = 0
    while i < n:
        if cur[i] == prev[i]:                       # inchangé : SAUTE (inutile en fin d'image)
            j = i
            while j < n and cur[j] == prev[j]:
                j += 1
            if j == n:
                break
            while j - i > MAXN:
                out.append(MAXN); i += MAXN
            out.append(j - i)
            i = j
            continue
        j = i                                       # mots identiques à la suite : REMPLIT
        while j < n and cur[j] == cur[i] and j - i < MAXN:
            j += 1
        if j - i >= 3:
            out += [0x8000 | (j - i), cur[i]]
            i = j
            continue
        # COPIE jusqu'à 2 mots inchangés de suite ou 3 mots identiques (un SAUTE / REMPLIT coûte moins)
        j = i
        while j < n and j - i < MAXN:
            if cur[j] == prev[j] and j + 1 < n and cur[j + 1] == prev[j + 1]:
                break
            if j + 2 < n and cur[j] == cur[j + 1] == cur[j + 2] and j > i:
                break
            if j + 1 == n and cur[j] == prev[j]:
                break
            j += 1
        out.append(0x4000 | (j - i))
        out += cur[i:j]
        i = j
    out.append(T_END)
    return out


def decode_tokens(words, pos, target):
    """Applique des jetons (jusqu'à 0x0000) à la liste `target` ; renvoie la position suivante."""
    n = len(target)
    i = 0
    while True:
        t = words[pos]; pos += 1
        if t == T_END:
            return pos
        kind, cnt = t >> 14, t & MAXN
        if kind == 0:
            i += cnt
        elif kind == 1:
            target[i:i + cnt] = words[pos:pos + cnt]; pos += cnt; i += cnt
        elif kind == 2:
            target[i:i + cnt] = [words[pos]] * cnt; pos += 1; i += cnt
        else:
            raise ValueError(f'jeton inattendu {t:04X}')
        if i > n:
            raise ValueError('image qui déborde')


def decode_record_words(words, pos, screen, attr=None):
    """Décodeur de référence (Python) : applique un enregistrement à `screen` (et à `attr` si le fichier a des
    attributs), renvoie (pos suivant, son). `screen` de 3 072 mots = image 1 bit ; de 9 216 mots = image 4 bits (3 pages)."""
    na = words[pos]; pos += 1
    audio = list(words[pos:pos + na]); pos += na
    if attr is not None:
        pos = decode_tokens(words, pos, attr)
    if len(screen) == WORDS:
        pos = decode_tokens(words, pos, screen)
    else:
        for p in range(len(screen) // WORDS):
            sub = screen[p * WORDS:(p + 1) * WORDS]
            pos = decode_tokens(words, pos, sub)
            screen[p * WORDS:(p + 1) * WORDS] = sub
    return pos, audio


def read_imv(path, with_attr=False):
    """Lit un .IMV : (en-tête en mots, générateur d'(écran, son) image par image).
    with_attr=True : le générateur donne (écran, son, attributs) (attributs = liste de 384 mots, ou None si le fichier n'en a pas)."""
    data = open(path, 'rb').read()
    words = array.array('H', data[:len(data) // 2 * 2])     # 2 octets par mot en mémoire (une liste Python en prendrait 40)
    del data
    if sys.byteorder == 'little':
        words.byteswap()
    hdr = list(words[:256])
    if tuple(hdr[:2]) != MAGIC:
        raise ValueError("ce n'est pas un .IMV")
    nf = hdr[7] | hdr[8] << 16
    has_attr = bool(hdr[9] & 2)
    nplanes = 3 if hdr[9] & 4 else 1
    double = bool(hdr[9] & 16)

    def frames():
        screens = [[0] * (WORDS * nplanes) for _ in range(2 if double else 1)]    # double tampon : 2 images en SDRAM, une image sur deux dans chacune
        attr = [0] * ATTRW if has_attr else None
        pos = 256
        for k in range(nf):
            screen = screens[k & 1] if double else screens[0]
            pos, audio = decode_record_words(words, pos, screen, attr)
            if with_attr:
                yield list(screen), audio, (list(attr) if has_attr else None)
            else:
                yield list(screen), audio
        if words[pos] != T_EOF:
            raise ValueError('pas de marque de fin')
    return hdr, frames()


# ---------------------------------------------------------------------------------------------
#  Couleur par case de 8 × 8 pixels (rapport 11)
# ---------------------------------------------------------------------------------------------
PALETTE = np.array([(c >> 16, (c >> 8) & 255, c & 255) for c in (
    0x000000, 0x0000AA, 0x00AA00, 0x00AAAA, 0xAA0000, 0xAA00AA, 0xAA5500, 0xAAAAAA,
    0x555555, 0x5555FF, 0x55FF55, 0x55FFFF, 0xFF5555, 0xFF55FF, 0xFFFF55, 0xFFFFFF)], dtype=np.float32)
LUM = PALETTE @ np.array([0.30, 0.59, 0.11], dtype=np.float32)
PIXERR = 3 * 85 * 85                # erreur d'un pixel qui tombe sur le gris voisin (0x55 d'écart sur chaque canal) : unité des réglages
BAYER4 = (np.array([[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]], dtype=np.float32) + 0.5) / 16


def filtre_image_couleur(fps, contraste=1.0, gamma=1.0, saturation=1.0):
    """Chaîne ffmpeg : image couleur de n'importe quelle taille -> 256 x 192 en RVB (bandes noires si pas 4:3)."""
    vf = (f'fps={fps},scale={W}:{H}:force_original_aspect_ratio=decrease:flags=area,'
          f'pad={W}:{H}:(ow-iw)/2:(oh-ih)/2:black')
    if contraste != 1.0 or gamma != 1.0 or saturation != 1.0:
        vf += f',eq=contrast={contraste}:gamma={gamma}:saturation={saturation}'
    return vf + ',format=rgb24'


def video_frames_rgb(src, fps, debut, duree, contraste=1.0, gamma=1.0, saturation=1.0):
    """Générateur : chaque image = tableau (192, 256, 3) d'octets RVB."""
    cut = (['-ss', str(debut)] if debut else []) + (['-t', str(duree)] if duree else [])
    cmd = [ffmpeg_path(), '-v', 'error', *cut, '-i', src, '-an', '-vf', filtre_image_couleur(fps, contraste, gamma, saturation),
           '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-']
    for b in images_brutes(cmd, W * H * 3):
        yield np.frombuffer(b, dtype=np.uint8).reshape(H, W, 3)


class QuantCase:
    """Choisit, pour chaque case de 8 × 8 pixels, UNE paire (fond, encre) parmi les 16 couleurs, puis le bit de chaque pixel.

      1. coût d'une paire (i, j) pour une case = somme, sur les 64 pixels, de la distance (au carré) à la plus proche des
         deux couleurs ; (i, i) = case d'une seule couleur ;
      2. `simplicite` : une paire de deux couleurs différentes ne l'emporte sur une couleur seule que si elle fait
         gagner au moins ce nombre de « pixels complètement faux » (PIXERR chacun) : les aplats restent des aplats ;
      3. `stabilite` : on garde la paire de l'image précédente tant qu'elle coûte moins que la meilleure + ce nombre de
         pixels fautifs : les attributs ne scintillent pas (fichier plus petit) ;
      4. une case d'une seule couleur laisse ses bits comme à l'image précédente (ils ne comptent pas) : rien à réécrire ;
      5. bits : pixel le plus proche de l'encre (trame 'seuil'), ou tramage de Bayer entre les deux couleurs (trame 'bayer')."""

    def __init__(self, simplicite=0.3, stabilite=1.0, trame='seuil'):
        self.lam = simplicite * PIXERR
        self.hys = stabilite * PIXERR
        self.trame = trame
        self.pa = np.zeros(768, dtype=np.int64)          # fond de chaque case à l'image précédente
        self.ink = np.zeros(768, dtype=np.int64)         # encre
        self.bits = np.zeros((768, 64), dtype=bool)
        self.offdiag = (1 - np.eye(16, dtype=np.float32))
        yy, xx = np.mgrid[0:8, 0:8]
        self.bay = BAYER4[yy % 4, xx % 4].reshape(64)

    def process(self, rgb):
        """rgb : (192, 256, 3) octets -> (mots de l'image : liste de 3 072, mots d'attributs : liste de 384)."""
        a = rgb.astype(np.float32)
        P = a.reshape(24, 8, 32, 8, 3).transpose(0, 2, 1, 3, 4).reshape(768, 64, 3)       # (case, pixel, canal)
        D = ((P[:, :, None, :] - PALETTE[None, None, :, :]) ** 2).sum(-1)                  # (768, 64, 16)
        C = np.minimum(D[:, :, :, None], D[:, :, None, :]).sum(1) + self.lam * self.offdiag  # (768, 16, 16)
        idx = np.arange(768)
        flat = C.reshape(768, 256)
        best = flat.argmin(1)
        bi, bj = best // 16, best % 16
        cbest = flat[idx, best]
        cprev = C[idx, self.pa, self.ink]
        keep = cprev <= cbest + self.hys
        i = np.where(keep, self.pa, bi)
        j = np.where(keep, self.ink, bj)
        # fond = la plus sombre des deux, encre = la plus claire (ordre fixe : la même paire donne toujours les mêmes octets)
        lo = np.where(LUM[i] <= LUM[j], i, j)
        hi = np.where(LUM[i] <= LUM[j], j, i)
        same = lo == hi
        dp = D[idx[:, None], np.arange(64)[None, :], lo[:, None]]                         # (768, 64) distance au fond
        di = D[idx[:, None], np.arange(64)[None, :], hi[:, None]]                         # distance à l'encre
        if self.trame == 'bayer':
            v = (PALETTE[hi] - PALETTE[lo])                                                # (768, 3)
            n2 = np.maximum((v * v).sum(-1), 1.0)
            t = ((P - PALETTE[lo][:, None, :]) * v[:, None, :]).sum(-1) / n2[:, None]      # position sur le segment fond -> encre
            bits = np.clip(t, 0, 1) > self.bay[None, :]
        else:
            bits = di < dp
        bits = np.where(same[:, None], self.bits, bits)                                    # case unie : bits sans importance
        self.pa, self.ink, self.bits = lo, hi, bits
        img = bits.reshape(24, 32, 8, 8).transpose(0, 2, 1, 3).reshape(H, W)
        words = np.packbits(img, axis=1).reshape(H, 32).view('>u2').reshape(-1).astype(np.int64)
        at = ((lo << 4) | hi).reshape(24, 32)
        aw = ((at[:, 0::2] << 8) | at[:, 1::2]).reshape(-1)
        return [int(x) for x in words], [int(x) for x in aw]


class QuantFB4:
    """Image 4 bits par pixel 256 × 144 (rapport 12) : chaque pixel prend la couleur de la palette la plus proche,
    avec un tramage ordonné de Bayer (motif FIXE : une zone qui ne bouge pas ne change pas d'une image à l'autre).

      stabilite : un pixel garde sa couleur actuelle tant qu'elle coûte moins que la meilleure + ce nombre de « pixels
                  complètement faux » (PIXERR) : le bruit de la vidéo ne fait pas scintiller l'image ;
      budget    : nombre maximal de mots du fichier (jetons + données) pour l'image ; si l'image change plus que ça, on
                  n'écrit que les mots qui gagnent le plus en précision, le reste vient aux images suivantes
                  (le lecteur ne peut pas lire plus que ça avant que le balayage ne passe)."""
    H4 = 144

    def __init__(self, budget=2800, tramage=0.0, stabilite=0.3, palette=None, double=False):
        self.pal = PALETTE if palette is None else np.asarray(palette, dtype=np.float32)    # (16, 3) : CGA, ou palette programmable (rapport 12 v3)
        self.budget = budget
        self.double = double
        self.tau = stabilite * PIXERR
        self.amp = tramage
        yy, xx = np.mgrid[0:self.H4, 0:W]
        self.dith = ((BAYER4[yy % 4, xx % 4] - 0.5) * self.amp).astype(np.float32)      # (144, 256)
        self.cur = np.zeros((self.H4, W), dtype=np.int64)        # ce que l'écran montre
        self.prev_words = [0] * (3 * WORDS)
        # double tampon (rapport 12 v3) : deux images en SDRAM, l'une affichée (image k-1), l'autre cachée (image k-2) :
        # l'image k est dessinée dans la cachée, donc les jetons se calculent par rapport à l'image k-2
        self.hid = np.zeros((self.H4, W), dtype=np.int64)
        self.hid_words = [0] * (3 * WORDS)

    @staticmethod
    def pack(idx):
        """(144, 256) indices -> 9 216 mots (pixel de gauche = bits 15:12)."""
        q = idx.reshape(144, 64, 4).astype(np.int64)
        return ((q[:, :, 0] << 12) | (q[:, :, 1] << 8) | (q[:, :, 2] << 4) | q[:, :, 3]).reshape(-1)

    def process(self, rgb):
        """rgb : (144, 256, 3) octets (la hauteur 144 de l'image 16:9) -> liste de 9 216 mots.
        Simple tampon : `ref` = `base` = ce que montre l'écran, qu'on corrige sur place.
        Double tampon : `ref` = l'image affichée (k-1, pour que la couleur d'un pixel ne scintille pas), `base` = l'image
        cachée (k-2) : c'est elle qu'on corrige, les jetons disent donc quoi changer par rapport à elle."""
        a = rgb.astype(np.float32) + self.dith[:, :, None]
        D = ((a[:, :, None, :] - self.pal[None, None, :, :]) ** 2).sum(-1)         # (144, 256, 16)
        ref = self.cur
        base = self.hid if self.double else self.cur
        prev = self.hid_words if self.double else self.prev_words
        best = D.argmin(-1)
        rd = np.take_along_axis(D, ref[:, :, None], 2)[:, :, 0]
        bd = np.take_along_axis(D, best[:, :, None], 2)[:, :, 0]
        want = np.where(rd <= bd + self.tau, ref, best)                           # pixel qui garde sa couleur ou qui change
        cd = np.take_along_axis(D, base[:, :, None], 2)[:, :, 0]                  # coût de ce qui est dans l'image à corriger
        wcost = np.take_along_axis(D, want[:, :, None], 2)[:, :, 0]
        if self.double:
            want = np.where(cd - wcost > 0, want, base)                           # inutile de changer si l'image cachée est déjà aussi bonne
        gain = np.where(want != base, cd - wcost, 0.0)
        wg = gain.reshape(144, 64, 4).sum(-1).reshape(-1)                         # gain de chaque mot
        wcur = self.pack(base)
        wwant = self.pack(want)
        chg = np.nonzero(wwant != wcur)[0]
        order = chg[np.argsort(-wg[chg], kind='stable')]
        k = len(order)
        while True:
            sel = np.array(sorted(order[:k]), dtype=np.int64)
            new = wcur.copy()
            if k:
                new[sel] = wwant[sel]
            nw = [int(x) for x in new]
            n_tok = sum(len(encode_frame(nw[p * WORDS:(p + 1) * WORDS], prev[p * WORDS:(p + 1) * WORDS])) for p in range(3))
            if n_tok <= self.budget or k == 0:
                break
            k = max(0, int(k * self.budget / n_tok * 0.97) - 1)
        # pixels du nouvel écran : les mots choisis prennent les couleurs voulues, les autres restent comme dans `base`
        idx = base.copy()
        if k:
            m = np.zeros(144 * 64, dtype=bool); m[sel] = True
            mp = np.repeat(m.reshape(144, 64), 4, axis=1)
            idx = np.where(mp, want, base)
        if self.double:
            self.hid, self.hid_words = self.cur, self.prev_words                  # l'image affichée devient la cachée
        self.cur = idx
        self.prev_words = nw
        return nw


def render_rgb4(screen, palette=None):
    """Image RVB (144, 256, 3) de l'image 4 bits : 9 216 mots -> palette CGA (ou `palette` : 16 x (R, V, B))."""
    w = np.array(screen, dtype=np.int64).reshape(144, 64)
    idx = np.stack([(w >> 12) & 15, (w >> 8) & 15, (w >> 4) & 15, w & 15], axis=-1).reshape(144, 256)
    pal = PALETTE if palette is None else np.asarray(palette, dtype=np.float32)
    return pal[idx].astype(np.uint8)


# ---------------------------------------------------------------------------------------------
#  Palette programmable (rapport 12 v3) : 16 couleurs de 12 bits {R, V, B}, choisies d'après la vidéo
# ---------------------------------------------------------------------------------------------
def pal12_to_rgb(pal12):
    """12 bits {R, V, B} -> (R, V, B) sur 8 bits : chaque quartet est doublé (0xA -> 0xAA), comme le fait le matériel."""
    return np.array([(((c >> 8) & 15) * 17, ((c >> 4) & 15) * 17, (c & 15) * 17) for c in pal12], dtype=np.float32)


def header_palette(hdr):
    """Palette du .IMV : 16 (R, V, B) sur 8 bits si l'en-tête en a une (drapeau bit 3), sinon None."""
    if not hdr[9] & 8:
        return None
    return pal12_to_rgb([hdr[16 + i] & 0xFFF for i in range(16)])


def choose_palette(src, fps, debut, duree, contraste=1.0, gamma=1.0, saturation=1.0, echantillons=300_000, graine=1, progres=None):
    """Choisit les 16 couleurs de la palette : on lit une image par seconde de la vidéo (au plus 600), on tire au hasard
    `echantillons` pixels, puis on cherche 16 « centres » par k-moyennes (chaque centre = moyenne des pixels qui lui sont
    les plus proches ; on recommence jusqu'à ce que ça ne bouge plus). Les centres sont enfin arrondis à 4 bits par
    couleur (ce que le matériel sait afficher). Renvoie la liste de 16 mots de 12 bits {R, V, B}.
    progres : fonction appelée avec le nombre d'images lues ; une exception levée par elle arrête tout."""
    rng = np.random.default_rng(graine)
    pix = []
    for k, rgb in enumerate(video_frames_rgb4(src, 1, debut, duree, contraste, gamma, saturation)):
        if k >= 600:
            break
        flat = rgb.reshape(-1, 3)
        pix.append(flat[rng.integers(0, len(flat), 2000)])
        if progres:
            progres(k + 1)
    if not pix:
        raise SystemExit('aucune image lue (palette)')
    X = np.concatenate(pix).astype(np.float32)
    if len(X) > echantillons:
        X = X[rng.choice(len(X), echantillons, replace=False)]
    # départ « k-moyennes++ » : chaque nouveau centre est tiré loin de ceux déjà choisis
    C = [X[rng.integers(len(X))]]
    for _ in range(15):
        d = np.min([((X - c) ** 2).sum(1) for c in C], axis=0)
        C.append(X[rng.choice(len(X), p=d / d.sum())] if d.sum() > 0 else X[rng.integers(len(X))])
    C = np.array(C, dtype=np.float32)
    for _ in range(40):
        lab = ((X[:, None, :] - C[None, :, :]) ** 2).sum(-1).argmin(1)
        N = np.array([X[lab == i].mean(0) if (lab == i).any() else C[i] for i in range(16)], dtype=np.float32)
        if np.abs(N - C).max() < 0.25:
            C = N
            break
        C = N
    q = np.clip(np.rint(C / 17.0), 0, 15).astype(np.int64)             # quartets
    lum = (q * np.array([0.30, 0.59, 0.11])).sum(1)
    order = np.argsort(lum, kind='stable')                                # du plus sombre au plus clair
    return [int((q[i, 0] << 8) | (q[i, 1] << 4) | q[i, 2]) for i in order]


def filtre_image_couleur4(fps, contraste=1.0, gamma=1.0, saturation=1.0):
    """Chaîne ffmpeg : image couleur -> 256 x 144 RVB (16:9 : bandes noires en haut et en bas si la source n'est pas en 16:9)."""
    vf = (f'fps={fps},scale={W}:144:force_original_aspect_ratio=decrease:flags=area,'
          f'pad={W}:144:(ow-iw)/2:(oh-ih)/2:black')
    if contraste != 1.0 or gamma != 1.0 or saturation != 1.0:
        vf += f',eq=contrast={contraste}:gamma={gamma}:saturation={saturation}'
    return vf + ',format=rgb24'


def video_frames_rgb4(src, fps, debut, duree, contraste=1.0, gamma=1.0, saturation=1.0):
    cut = (['-ss', str(debut)] if debut else []) + (['-t', str(duree)] if duree else [])
    cmd = [ffmpeg_path(), '-v', 'error', *cut, '-i', src, '-an', '-vf', filtre_image_couleur4(fps, contraste, gamma, saturation),
           '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-']
    for b in images_brutes(cmd, W * 144 * 3):
        yield np.frombuffer(b, dtype=np.uint8).reshape(144, W, 3)


def render_rgb(screen, attr):
    """Image RVB (192, 256, 3) telle que l'IM-1 l'affiche : bits de `screen` + paires de `attr` (palette CGA)."""
    b = np.unpackbits(np.array(screen, dtype='>u2').view(np.uint8)).reshape(H, W).astype(bool)
    a = np.array(attr, dtype=np.int64)
    cells = np.empty(768, dtype=np.int64)
    cells[0::2] = a >> 8
    cells[1::2] = a & 0xFF
    cells = np.repeat(np.repeat(cells.reshape(24, 32), 8, axis=0), 8, axis=1)
    col = np.where(b, cells & 15, cells >> 4)
    return PALETTE[col].astype(np.uint8)


def palette_depuis_texte(t):
    """« 000,FFF,… » (virgules ou espaces : ce qu'affiche --palette-auto) -> liste de 16 couleurs de 12 bits."""
    try:
        pal = [int(c, 16) for c in t.replace(',', ' ').split()]
    except ValueError:
        pal = []
    if len(pal) != 16 or not all(0 <= c <= 0xFFF for c in pal):
        raise SystemExit('--palette : 16 couleurs RVB de 3 chiffres hexa, ex. 000,00A,0A0,…')
    return pal


def build(src, dst, fps=30, seuil=128, tramage=False, son=True, debut=None, duree=None, verifier=False, quiet=False,
          dither=False, gain=0.0, passe_haut=0, limiter=False, melange=None, contraste=1.0, gamma=1.0, couleurs=0x0F,
          couleur_case=False, saturation=1.0, stabilite=1.0, simplicite=0.3, trame_case='seuil',
          couleur_pixel=False, budget=None, tramage_pixel=0.0, stabilite_pixel=0.3, palette_auto=False, double_tampon=False,
          palette=None, progres=None):
    """Convertit src en dst (.IMV) ; renvoie (nombre d'images, y a-t-il du son).

    Les images sont lues, encodées et écrites une par une : la mémoire utilisée ne dépend pas de la durée de la vidéo.
    Le fichier s'écrit sous le nom dst + '.part' et ne prend son vrai nom qu'une fois complet (et vérifié) : une conversion
    ratée ou annulée ne laisse rien et n'abîme pas un ancien dst.
      palette : 16 couleurs de 12 bits {R, V, B} imposées (avec couleur_pixel), par exemple celles que choose_palette a
                trouvées sur la vidéo ENTIÈRE, pour qu'un extrait ait les mêmes couleurs que le film ;
      progres : fonction appelée après chaque image avec (images faites, total estimé ou None). Pour annuler la
                conversion, elle lève une exception, que build laisse passer."""
    sfps = probe_fps(src)
    if double_tampon and not couleur_pixel:
        raise SystemExit('--double-tampon demande --couleur-pixel')
    if budget is None:
        budget = 5500 if double_tampon else 2800            # double tampon : plus de course avec le balayage ; limite = le temps de lecture + dessin (~92 cycles par mot mesurés)
    pal12 = None
    if palette is not None:
        if not couleur_pixel:
            raise SystemExit('--palette demande --couleur-pixel')
        if palette_auto:
            raise SystemExit('--palette et --palette-auto ne vont pas ensemble')
        pal12 = list(palette)
        if len(pal12) != 16:
            raise SystemExit('la palette doit avoir 16 couleurs')
    elif palette_auto:
        if not couleur_pixel:
            raise SystemExit('--palette-auto demande --couleur-pixel')
        pal12 = choose_palette(src, fps, debut, duree, contraste, gamma, saturation)
        if not quiet:
            print('palette : ' + ' '.join(f'{c:03X}' for c in pal12))
    if not quiet and sfps and abs(sfps - fps) > 0.01:
        print(f'note : la source est à {sfps:g} img/s, convertie en {fps} img/s')
    # source des images : un générateur de (mots de l'image, mots d'attributs ou None)
    if couleur_pixel:
        q4 = QuantFB4(budget, tramage_pixel, stabilite_pixel, pal12_to_rgb(pal12) if pal12 else None, double_tampon)
        images = ((q4.process(rgb), None) for rgb in video_frames_rgb4(src, fps, debut, duree, contraste, gamma, saturation))
    elif couleur_case:
        q = QuantCase(simplicite, stabilite, trame_case)
        images = (q.process(rgb) for rgb in video_frames_rgb(src, fps, debut, duree, contraste, gamma, saturation))
    else:
        images = ((list(struct.unpack(f'>{WORDS}H', b)), None)
                  for b in video_frames(src, fps, seuil, tramage, debut, duree, melange, contraste, gamma))
    pcm = audio_samples(src, debut, duree, dither, gain, passe_haut, limiter) if son else b''
    has_audio = len(pcm) > 0

    # son découpé en tranches d'image : tranche k = échantillons [S(k), S(k+1)) avec S(k) = k*FS // fps,
    # mesurés en MOTS (2 échantillons) pour que le flux reste continu d'une image à l'autre
    def wb(k):                                          # 1er mot de la tranche k
        return (k * FS // fps) // 2

    def tranche(k0, k1):                                # mots de son des images k0 à k1 - 1 ; silence au bout si le son est plus court
        a, b = 2 * wb(k0), 2 * wb(k1)
        return struct.unpack(f'>{(b - a) // 2}H', pcm[a:b].ljust(b - a, b'\x80'))

    total = None
    if progres:
        d = probe_duree(src)
        if d is not None:
            d = max(0.0, d - (debut or 0))
            total = max(1, round(min(d, duree or d) * fps))
        elif duree:
            total = max(1, round(duree * fps))

    nplans = 3 if couleur_pixel else 1
    hist = [[0] * (nplans * WORDS)] * 2                 # double tampon : les images k-2 (les 2 tampons de la SDRAM)
    prev = hist[0]
    prev_at = [0] * ATTRW
    nf = size = vid = vid_at = pire = 0                 # images, octets écrits, mots de l'image et d'attributs (total), pire image
    empreintes = []                                     # pour verifier : une empreinte de 16 octets par image, au lieu de l'image

    def empreinte(mots, attr):
        return hashlib.blake2b(np.array(mots + (attr or []), dtype='>u2').tobytes(), digest_size=16).digest()

    part = dst + '.part'
    try:
        with open(part, 'wb') as f:
            f.write(bytes(512))                         # place de l'en-tête, écrit à la fin (il contient le nombre d'images)
            suivante = next(images, None)
            if suivante is None:
                raise SystemExit('aucune image lue')
            while suivante is not None:
                k = nf
                cur, at = suivante
                suivante = next(images, None)           # une image d'avance : la dernière ne porte pas de son
                if not has_audio:
                    a = ()
                elif k == 0:
                    a = tranche(0, 2)
                elif suivante is not None:
                    a = tranche(k + 1, k + 2)
                else:
                    a = ()
                if double_tampon:
                    prev = hist[k & 1]                  # l'image k est dessinée dans le tampon qui montrait l'image k-2
                tok = []
                for p_ in range(nplans):
                    tok += encode_frame(cur[p_ * WORDS:(p_ + 1) * WORDS], prev[p_ * WORDS:(p_ + 1) * WORDS])
                tok_a = []
                if couleur_case:                        # les attributs d'abord : ils sont prêts avant que le balayage n'arrive
                    tok_a = encode_frame(at, prev_at, ATTRW)
                    prev_at = at
                rec = [len(a), *a, *tok_a, *tok]
                size += f.write(struct.pack(f'>{len(rec)}H', *rec))
                vid += len(tok)
                vid_at += len(tok_a)
                pire = max(pire, len(tok) + len(tok_a))
                if verifier:
                    empreintes.append(empreinte(cur, at))
                if double_tampon:
                    hist[k & 1] = cur
                prev = cur
                nf += 1
                if progres:
                    progres(nf, max(total, nf) if total else None)
            size += 512 + f.write(struct.pack('>H', T_EOF))

            hdr = [0] * 256
            hdr[0], hdr[1] = MAGIC
            hdr[2], hdr[3], hdr[4], hdr[5], hdr[6] = 1, W, (144 if couleur_pixel else H), fps, FS
            hdr[7], hdr[8] = nf & 0xFFFF, nf >> 16
            hdr[9] = (1 if has_audio else 0) | (2 if couleur_case else 0) | (4 if couleur_pixel else 0) | (8 if pal12 else 0) | (16 if double_tampon else 0)
            hdr[10] = couleurs
            hdr[11] = FS // 2
            if pal12:
                hdr[16:32] = pal12                      # mots 16 à 31 : la palette (12 bits {R, V, B})
            f.seek(0)
            f.write(struct.pack('>256H', *hdr))
        if verifier:
            _, it = read_imv(part, with_attr=True)
            for k, (screen, _, at) in enumerate(it):
                if empreinte(screen, at) != empreintes[k]:
                    raise SystemExit(f'VERIFICATION : image {k} différente')
        os.replace(part, dst)
    finally:
        images.close()                                  # arrête ffmpeg si on sort avant la fin
        if os.path.exists(part):
            os.remove(part)
    if not quiet:
        print(f'{dst} : {nf} images à {fps} img/s ({nf / fps:.1f} s), {size / 1e6:.2f} Mo'
              f' ({size / (nf / fps) / 1000:.1f} Ko/s en moyenne), son : {"oui" if has_audio else "non"}')
        print(f'  image : {vid * 2 / nf:.0f} octets par image en moyenne (brut : {nplans * FBYTES}), pire image : {pire * 2} octets')
        if couleur_case:
            print(f'  couleur par case : {vid_at * 2 / nf:.0f} octets d\'attributs par image en moyenne (inclus ci-dessus pour la pire image)')
        name = os.path.basename(dst)
        if not re.fullmatch(r'[A-Za-z0-9_\-]{1,8}\.[A-Za-z0-9]{1,3}', name):
            print(f'  attention : « {name} » n\'est pas un nom 8.3 ; sur l\'IM-1 utilise l\'alias que donne « ls »')
        if verifier:
            print('  vérifié : le décodage redonne exactement chaque image')
    return nf, has_audio


def progres_terminal(fait, total):
    """Progression sur une ligne du terminal (sortie d'erreur)."""
    if fait % 10 == 0 or fait == total:
        # « \r » à la fin : le message suivant s'écrit par-dessus
        sys.stderr.write(f'\033[K{fait} images' + (f' sur {total} environ ({100 * fait // total} %)' if total else '') + '\r')
        sys.stderr.flush()


def main():
    ap = argparse.ArgumentParser(description='Vidéo → .IMV pour l\'IM-1 (256 × 192, 1 bit, son 15 750 Hz)')
    ap.add_argument('source')
    ap.add_argument('sortie', nargs='?', default=None)
    ap.add_argument('--fps', type=int, default=30, help='images par seconde (30 par défaut ; 60 doit être un multiple pour une cadence régulière)')
    ap.add_argument('--seuil', type=int, default=128, help='niveau de gris (0-255) au-dessus duquel un pixel est blanc')
    ap.add_argument('--tramage', action='store_true', help='tramage par diffusion d\'erreur (= --trame ed)')
    ap.add_argument('--trame', choices=['seuil', 'bayer', 'ed'], default=None,
                    help='seuil (noir ou blanc), bayer (tramage ordonné, stable : conseillé pour une vidéo en couleur ou en gris), ed (diffusion d\'erreur)')
    ap.add_argument('--melange', default=None, help='pondération R,V,B du gris, ex. 0.55,0.35,0.10 (éclaircit le rouge)')
    ap.add_argument('--contraste', type=float, default=1.0, help='contraste avant conversion (1 = inchangé)')
    ap.add_argument('--gamma', type=float, default=1.0, help='gamma avant conversion (>1 éclaircit les tons moyens)')
    ap.add_argument('--couleurs', default=None, help='couleurs d\'affichage FOND:ENCRE, 2 chiffres hexa (0 noir … F blanc, C rouge clair), ex. 0:F')
    ap.add_argument('--couleur-case', action='store_true', help='16 couleurs : 2 couleurs par case de 8 × 8 pixels (VID_MODE bit 1, rapport 11)')
    ap.add_argument('--couleur-pixel', action='store_true', help='16 couleurs PAR PIXEL, image 256 × 144 (VID_MODE bit 2, rapport 12 : demande 6 blocs de mémoire de plus)')
    ap.add_argument('--budget', type=int, default=None, help='couleur par pixel : mots maximum du fichier par image (jetons + données) ; au-delà les changements sont répartis sur les images suivantes (défaut 2800, ou 5500 avec --double-tampon)')
    ap.add_argument('--double-tampon', action='store_true', help='couleur par pixel : deux images en SDRAM, on dessine dans celle qu\'on ne voit pas puis on bascule (FB_SHOW) : plus de course avec le balayage, donc beaucoup plus de mots par image (rapport 12, v3)')
    ap.add_argument('--tramage-pixel', type=float, default=0.0, help='couleur par pixel : amplitude du tramage de Bayer (0 = aucun : le plus net ; 85 = un cran de palette : nuances, mais texte moins lisible)')
    ap.add_argument('--stabilite-pixel', type=float, default=0.3, help='couleur par pixel : un pixel garde sa couleur tant qu\'elle ne perd pas plus que ce nombre de « pixels faux » (défaut 0,3)')
    ap.add_argument('--palette-auto', action='store_true', help='couleur par pixel : choisit les 16 couleurs d\'après la vidéo (k-moyennes) au lieu de la palette CGA ; le lecteur la charge dans la palette programmable (rapport 12, v3)')
    ap.add_argument('--palette', default=None, help='couleur par pixel : 16 couleurs RVB imposées (3 chiffres hexa chacune, ex. 000,00A,…), par exemple celles affichées par --palette-auto')
    ap.add_argument('--saturation', type=float, default=1.0, help='saturation avant conversion (1 = inchangée ; 1,3 renforce les couleurs)')
    ap.add_argument('--simplicite', type=float, default=0.3, help='couleur par case : pixels « faux » tolérés pour garder UNE couleur dans une case (défaut 0,3 ; plus grand = plus d\'aplats, texte fin perdu)')
    ap.add_argument('--stabilite', type=float, default=1.0, help='couleur par case : pixels « faux » tolérés pour garder la paire de l\'image précédente (défaut 1 ; 0 = toujours la meilleure)')
    ap.add_argument('--trame-case', choices=['seuil', 'bayer'], default='seuil', help='couleur par case : seuil (le plus proche des 2 couleurs) ou bayer (tramage entre les 2 couleurs)')
    ap.add_argument('--sans-son', action='store_true')
    ap.add_argument('--dither', action='store_true', help='bruit triangulaire avant l\'arrondi à 8 bits du son')
    ap.add_argument('--clair', action='store_true', help='son adapté au petit haut-parleur : graves coupés (200 Hz), pointes écrasées, niveau remonté, dither')
    ap.add_argument('--passe-haut', type=int, default=0, help='coupe les graves sous cette fréquence (Hz)')
    ap.add_argument('--gain', type=float, default=0.0, help='gain du son en dB (ex. -6 : moitié moins fort)')
    ap.add_argument('--debut', type=float, default=None, help='début de l\'extrait (s)')
    ap.add_argument('--duree', type=float, default=None, help='durée de l\'extrait (s)')
    ap.add_argument('--verifier', action='store_true', help='relit le fichier produit et le compare aux images')
    a = ap.parse_args()
    if not 1 <= a.fps <= 60:
        raise SystemExit('--fps : entre 1 et 60')
    dst = a.sortie or 'VIDEO.IMV'
    mel = tuple(float(x) for x in a.melange.split(',')) if a.melange else None
    if mel and len(mel) != 3:
        raise SystemExit('--melange : trois nombres R,V,B')
    coul = 0x0F
    if a.couleurs:
        f_, e_ = a.couleurs.split(':')
        coul = (int(f_, 16) << 4) | int(e_, 16)
    suivi = progres_terminal if sys.stderr.isatty() else None
    build(a.source, dst, a.fps, a.seuil, a.trame or ('ed' if a.tramage else 'seuil'), not a.sans_son, a.debut, a.duree, a.verifier,
          dither=a.dither or a.clair, gain=a.gain, passe_haut=a.passe_haut or (200 if a.clair else 0), limiter=a.clair,
          melange=mel, contraste=a.contraste, gamma=a.gamma, couleurs=coul,
          couleur_pixel=a.couleur_pixel, palette_auto=a.palette_auto, double_tampon=a.double_tampon, budget=a.budget, tramage_pixel=a.tramage_pixel, stabilite_pixel=a.stabilite_pixel,
          couleur_case=a.couleur_case, saturation=a.saturation, stabilite=a.stabilite, simplicite=a.simplicite, trame_case=a.trame_case,
          palette=palette_depuis_texte(a.palette) if a.palette else None, progres=suivi)


if __name__ == '__main__':
    main()
