#!/usr/bin/env python3
"""mkfilm.py : vidéo → film 320 × 180 en 65 536 couleurs pour la carte graphique (lecteur : exemples/film.asm).

Fichier : en-tête de 256 mots ('IM','V2', version 1, largeur 320, hauteur 180, images/s, 15 750 Hz, nombre d'images (bas, haut),
drapeaux [0] = son), puis un enregistrement par image. Mots de 16 bits, octet haut d'abord. L'image est coupée en blocs de 8 × 8
(40 colonnes × 23 rangées : les lignes 180 à 183 ne sont pas montrées). Un bloc absent garde le contenu de l'image précédente.

  mots de son, puis le son (2 échantillons par mot)
  nombre de blocs BRUTS         : place, 64 pixels RGB565
  nombre de blocs 2 COULEURS    : place, c0, c1, 4 mots de masque (2 lignes par mot, bit 15 = 1er pixel, 1 = c1)
  nombre de blocs 4 × 2 COULEURS: place, puis pour chaque carré de 4 × 4 (haut gauche, haut droite, bas gauche, bas droite) : c0, c1, masque
  nombre de suites UNIES        : place, couleur
  nombre de suites DÉPLACÉES    : place, vecteur (dy, dx signés sur 8 bits) : copie de l'image PRÉCÉDENTE à la place + vecteur

  place = rangée [15:11], colonne [10:5], longueur de la suite − 1 [4:0] (suites seulement, sinon 0)

De 24 à 30 images par seconde ; la ligne de commande fait toujours 30, l'appli IM-1 Convert (outils/im1convert.py) laisse choisir.
Usage : python3 outils/mkfilm.py video.mp4 FILM.IMV [--debut s] [--duree s]
Environ 90 images par seconde sur un Mac M5 : 3 fois plus vite que la vidéo.
"""
import os, sys, time, zlib
from collections import deque
from concurrent.futures import ThreadPoolExecutor
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
import mkimv

W, H, HP = 320, 180, 184
BX, BY = W // 8, HP // 8
N = BX * BY
FS = 15750
MAGIC = (0x494D, 0x5632)                 # 'IM' 'V2'
WC = np.array([.9, 1.4, .7], np.float32)
GRIS = np.array([.3, .59, .11], np.float32)
INCHANGE, DEPLACE, UNI, DEUX, QUATRE, BRUT = range(6)
MOTS = np.array([0, 2, 2, 7, 13, 65])
COUT = np.array([0, 320, 280, 1300, 1890, 5520])      # cycles du CPU par bloc (ou par suite), MESURÉS dans l'émulateur (test_film_emu.py)
FPS_MIN, FPS_MAX = 24, 30                 # moins : 3 tranches de son débordent la FIFO de 1 024 mots ; plus : la carte graphique ne suit pas
RETRAIT = 256                             # sous 30 images/s, le son est livré 256 échantillons moins en avance (voir son() dans ecrire)
BUDGET, MOTS_MAX = 520_000, 5500         # par image, sur 840 000 cycles à 30 images par seconde
LAMBDA_MIN = 0.05                        # prix d'un cycle, en erreur, quand la place ne manque pas
LIGNE, COLONNE = np.mgrid[0:BY, 0:BX].reshape(2, -1)
OY, OX = np.mgrid[0:8, 0:8].reshape(2, -1)


def q565(a):
    """Couleurs réellement affichables, sur 8 bits (5, 6, 5 bits, étendus comme sur la carte)."""
    a = np.clip(a, 0, 255)
    r = np.empty_like(a)
    for c, n in ((0, 31), (1, 63), (2, 31)):
        q = np.rint(a[..., c] * n / 255).astype(np.int32)
        r[..., c] = (q << 3 | q >> 2) if n == 31 else (q << 2 | q >> 4)
    return r


def mots565(a):
    a = a.astype(np.uint16)
    return (a[..., 0] >> 3) << 11 | (a[..., 1] >> 2) << 5 | a[..., 2] >> 3


def blocs(a):
    return a.reshape(BY, 8, BX, 8, 3).swapaxes(1, 2).reshape(N, 64, 3)


def image(b):
    return b.reshape(BY, BX, 8, 8, 3).swapaxes(1, 2).reshape(HP, W, 3)


def carres(b):                           # bloc de 64 pixels ↔ 4 carrés de 16
    return b.reshape(N, 2, 4, 2, 4, 3).swapaxes(2, 3).reshape(N * 4, 16, 3)


def erreur(b, r):
    d = b - r
    d *= d
    return (d @ WC).sum(-1)


def deux_couleurs(b):
    """-> (c0, c1, masque) : les 2 couleurs et, pour chaque pixel, laquelle."""
    l = b @ GRIS
    m = l > l.mean(1, keepdims=True)
    tout = b.sum(1)
    for _ in range(4):
        n = m.sum(1)[:, None]
        s1 = (m[:, None].astype(np.float32) @ b)[:, 0]
        c1 = q565(s1 / np.maximum(n, 1))
        c0 = q565((tout - s1) / np.maximum(b.shape[1] - n, 1))
        # plus près de c1 que de c0 (carrés développés : le terme en b² est le même des deux côtés)
        m = (b @ (2 * WC * (c1 - c0))[..., None])[..., 0] > ((c1 * c1 - c0 * c0) @ WC)[:, None]
    return c0, c1, m


def peindre(c0, c1, m):
    return np.where(m[..., None], c1[:, None], c0[:, None])


def demi(t):                             # gris, à demi-taille
    g = t @ GRIS
    return (g[::2, ::2] + g[::2, 1::2] + g[1::2, ::2] + g[1::2, 1::2]) / 4


def chercher(t2, r2):
    """-> vecteurs (2, N), pairs, à ± 16 pixels : le carré de 4 × 4 de l'image à demi-taille t2 qui ressemble le plus dans r2."""
    best, mv = np.full(N, 1e18, np.float32), np.zeros((2, N), int)
    pad = np.pad(r2, 8, constant_values=1e4)
    for dy in range(-8, 9):
        for dx in range(-8, 9):
            d = t2 - pad[8 + dy:8 + dy + HP // 2, 8 + dx:8 + dx + W // 2]
            d *= d
            d = d[:, ::4] + d[:, 1::4] + d[:, 2::4] + d[:, 3::4]
            s = (d[::4] + d[1::4] + d[2::4] + d[3::4]).reshape(-1) + (abs(dx) + abs(dy)) * 2
            m = s < best
            best[m] = s[m]
            mv[0, m], mv[1, m] = 2 * dy, 2 * dx
    return mv


def mouvement(b, mv, ref, i):
    """-> (erreur, vecteurs (2, N), blocs copiés de ref) : les vecteurs mv à ± 1 pixel près, et les 4 plus fréquents de l'image.
    Seulement pour les blocs i."""
    v, nb = np.unique(mv, axis=1, return_counts=True)
    glob = v[:, nb.argsort()[::-1][:4]]
    b, mv, n = b[i], mv[:, i], len(i)
    ligne, colonne = LIGNE[i] * 8, COLONNE[i] * 8
    bd, bm, br = np.full(n, 1e18, np.float32), mv.copy(), np.zeros_like(b)
    cands = [mv + np.array([[a], [c]]) for a in (-1, 0, 1) for c in (-1, 0, 1)] + [np.repeat(glob[:, j:j + 1], n, 1) for j in range(glob.shape[1])]
    plat = ref.reshape(-1, 3)
    for c in cands:
        y0, x0 = ligne + c[0], colonne + c[1]
        ok = (y0 >= 0) & (x0 >= 0) & (y0 <= H - 8) & (x0 <= W - 8)
        r = plat[(np.clip(y0, 0, HP - 8) * W + np.clip(x0, 0, W - 8))[:, None] + OY * W + OX]
        d = np.where(ok, erreur(b, r), 1e18)
        m = d < bd
        bd[m], br[m] = d[m], r[m]
        bm[:, m] = c[:, m]
    return bd, bm, br


def preparer(t, avant):
    """Tout ce qui ne dépend que de la vidéo d'origine (l'image t et celle d'avant) : peut se calculer en parallèle."""
    b = blocs(t)
    uni, brut = q565(b.mean(1)), q565(b)
    d8, d4 = deux_couleurs(b), deux_couleurs(carres(b))
    r8 = peindre(*d8)
    r4 = peindre(*d4).reshape(N, 2, 2, 4, 4, 3).swapaxes(2, 3).reshape(N, 64, 3)
    D = [erreur(b, r) for r in (uni[:, None], r8, r4, brut)]
    return b, chercher(demi(t), demi(avant)), uni, d8, d4, r8, r4, brut, D


def encoder(prep, prev, budget=BUDGET, mots_max=MOTS_MAX):
    """Une image (préparée) d'après la précédente telle que l'IM-1 l'a → (mots, image obtenue, statistiques)."""
    b, mv, uni, d8, d4, r8, r4, brut, D = prep
    ancien = blocs(prev)
    d0 = erreur(b, ancien)
    i = np.flatnonzero(d0 > LAMBDA_MIN * COUT[DEPLACE])            # les autres : ne rien changer est toujours mieux que déplacer
    dm, rm = np.full(N, 1e18, np.float32), np.zeros_like(b)
    dm[i], mv[:, i], rm[i] = mouvement(b, mv, prev, i)
    D = np.stack([d0, dm, *D])
    gauche = np.arange(N) - 1

    def essai(lam):
        k = (D + lam * COUT[:, None]).argmin(0)
        suite = (COLONNE > 0) & (k == k[gauche]) & (((k == DEPLACE) & (mv == mv[:, gauche]).all(0)) | ((k == UNI) & (uni == uni[gauche]).all(1)))
        return k, suite, int(COUT[k][~suite].sum()), int(MOTS[k][~suite].sum())
    lo = hi = LAMBDA_MIN
    e = essai(lo)
    if e[2] > budget or e[3] > mots_max:
        while e[2] > budget or e[3] > mots_max:
            hi *= 4
            e = essai(hi)
        for _ in range(9):
            mid = (lo * hi) ** .5
            r = essai(mid)
            if r[2] > budget or r[3] > mots_max:
                lo = mid
            else:
                hi, e = mid, r
    k, suite, cycles, mots = e
    R = ancien.copy()
    for type_, r in ((DEPLACE, rm), (UNI, np.broadcast_to(uni[:, None], b.shape)), (DEUX, r8), (QUATRE, r4), (BRUT, brut)):
        i = k == type_
        R[i] = r[i]
    place = LIGNE << 11 | COLONNE << 5
    out = []

    def groupe(lignes):
        out.extend([[len(lignes)], np.asarray(lignes, np.uint16).reshape(-1)])
    P2 = lambda n: 1 << np.arange(n)[::-1]
    i = np.flatnonzero(k == BRUT)
    groupe(np.column_stack([place[i], mots565(brut[i])]))
    i = np.flatnonzero(k == DEUX)
    groupe(np.column_stack([place[i], mots565(d8[0][i]), mots565(d8[1][i]), d8[2][i].reshape(-1, 4, 16) @ P2(16)]))
    i = np.flatnonzero(k == QUATRE)
    q = np.stack([mots565(d4[0]), mots565(d4[1]), d4[2] @ P2(16)], 1).reshape(N, 12)
    groupe(np.column_stack([place[i], q[i]]))
    for type_, val in ((UNI, mots565(uni)), (DEPLACE, (mv[0] & 255) << 8 | mv[1] & 255)):
        debuts = np.flatnonzero((k == type_) & ~suite)
        l = []
        for j in debuts:
            n = 1
            while j + n < N and suite[j + n] and n < 32:
                n += 1
            l.append((place[j] | n - 1, val[j]))
            while j + n < N and suite[j + n]:                    # suite de plus de 32 blocs : une 2e
                l.append((place[j + n], val[j]))
                n += 1
        groupe(l)
    return np.concatenate(out).astype(np.uint16), image(R), dict(cycles=cycles, mots=mots, blocs=np.bincount(k, minlength=6))


def images_video(src, debut=None, duree=None, fps=30, contraste=1.0, gamma=1.0, saturation=1.0):
    """Générateur : chaque image = tableau (HP, W, 3) de nombres de 0 à 255 (bandes noires si la vidéo n'est pas en 16:9)."""
    vf = f'fps={fps},scale={W}:{H}:force_original_aspect_ratio=decrease:flags=area,pad={W}:{H}:(ow-iw)/2:(oh-ih)/2:black'
    if contraste != 1.0 or gamma != 1.0 or saturation != 1.0:
        vf += f',eq=contrast={contraste}:gamma={gamma}:saturation={saturation}'
    vf += ',format=rgb24'
    cmd = [mkimv.ffmpeg_path(), '-v', 'error'] + (['-ss', str(debut)] if debut else []) + (['-t', str(duree)] if duree else [])
    for x in mkimv.images_brutes(cmd + ['-i', src, '-an', '-vf', vf, '-f', 'rawvideo', '-'], W * H * 3):
        yield np.pad(np.frombuffer(x, np.uint8).reshape(H, W, 3), ((0, HP - H), (0, 0), (0, 0)), 'edge').astype(np.float32)


def ecrire(dst, images, pcm=b'', fps=30, progres=None, verifier=False, **reglages):
    """images : itérable de tableaux (HP, W, 3), lues au fur et à mesure ; pcm : échantillons de 8 bits à 15 750 Hz.
    progres(images faites) est appelée après chaque image ; pour annuler, elle lève une exception. → liste des statistiques.
    verifier : relit le fichier avec le décodeur séparé et compare chaque image. Le fichier ne prend son nom qu'une fois complet."""
    if not FPS_MIN <= fps <= FPS_MAX:
        raise SystemExit(f'ce format demande {FPS_MIN} à {FPS_MAX} images par seconde')
    def son(k):
        # Le lecteur garde jusqu'à 3 tranches d'avance. Quand 60 / fps n'est pas entier, une image paraît jusqu'à un balayage trop tôt
        # (131 mots de son) : à 24 ou 25 images/s la FIFO débordait. Les 16 dernières ms du film n'ont donc pas de son.
        a, z = (max(0, i * FS // fps // 2 * 2 - (RETRAIT if fps < 30 else 0)) for i in (k, k + 1))
        return np.frombuffer(pcm[a:z].ljust(z - a, b'\x80'), '>u2') if pcm else np.zeros(0, '>u2')
    prev, st, attendu = np.zeros((HP, W, 3), np.float32), [], []
    part = dst + '.part'
    images = iter(images)
    pool = ThreadPoolExecutor(1)        # un fil prépare les images suivantes ; mesuré : 2 fils ou plus se gênent et ralentissent
    try:
        with open(part, 'wb') as f:
            f.write(bytes(512))
            avant, file = prev, deque()
            while True:
                while len(file) < 8 and (t := next(images, None)) is not None:
                    file.append(pool.submit(preparer, t, avant))
                    avant = t
                if not file:
                    break
                v, prev, s = encoder(file.popleft().result(), prev, **reglages)
                a = son(len(st))
                f.write(np.concatenate([[len(a)], a, v]).astype('>u2').tobytes())
                st.append(dict(s, son=len(a)))
                if verifier:
                    attendu.append((zlib.crc32(mots565(prev).tobytes()), zlib.crc32(a.tobytes())))
                if progres:
                    progres(len(st))
            if not st:
                raise SystemExit('aucune image lue')
            f.write(bytes(-f.tell() % 512))
            h = np.zeros(256, '>u2')
            h[:10] = [*MAGIC, 1, W, H, fps, FS, len(st) & 0xFFFF, len(st) >> 16, 1 if pcm else 0]
            f.seek(0)
            f.write(h.tobytes())
        if verifier:
            it = lire(part)
            next(it)
            for k, (e, a) in enumerate(it):
                if progres:
                    progres(len(st))                               # (pour pouvoir annuler)
                if (zlib.crc32(e.tobytes()), zlib.crc32(a.astype('>u2').tobytes())) != attendu[k]:
                    raise SystemExit(f"vérification : l'image {k} relue n'est pas celle qui a été écrite")
        os.replace(part, dst)
    finally:
        getattr(images, 'close', int)()                            # arrête ffmpeg tout de suite
        pool.shutdown(cancel_futures=True)
        if os.path.exists(part):
            os.unlink(part)
    return st


def lire(path):
    """Décodeur de référence (il ne connaît que le fichier) : → en-tête, puis (image HP × W en RGB565, mots de son) pour chaque image."""
    m = np.frombuffer(open(path, 'rb').read(), '>u2').astype(np.uint16)
    assert tuple(m[:2]) == MAGIC
    yield m[:256]
    p, ecran = 256, np.zeros((HP, W), np.uint16)
    for _ in range(int(m[7]) | int(m[8]) << 16):
        n = int(m[p]); a = m[p + 1:p + 1 + n]; p += 1 + n
        prev, ecran, vus = ecran, ecran.copy(), set()

        def ou(place):
            y, x, n = (int(place) >> 11) * 8, (int(place) >> 5 & 63) * 8, (int(place) & 31) + 1
            cases = {(y, x + 8 * i) for i in range(n)}
            assert y < HP and x + 8 * n <= W and not cases & vus, 'bloc hors de l\'image ou écrit deux fois'
            vus.update(cases)
            return y, x, 8 * n
        for type_, taille in ((BRUT, 65), (DEUX, 7), (QUATRE, 13), (UNI, 2), (DEPLACE, 2)):
            n = int(m[p]); p += 1
            for g in m[p:p + n * taille].reshape(n, taille):
                y, x, l = ou(g[0])
                if type_ == BRUT:
                    ecran[y:y + 8, x:x + 8] = g[1:].reshape(8, 8)
                elif type_ == DEUX:
                    ecran[y:y + 8, x:x + 8] = np.where(np.unpackbits(g[3:].astype('>u2').view(np.uint8)).reshape(8, 8), g[2], g[1])
                elif type_ == QUATRE:
                    for i, (c0, c1, f) in enumerate(g[1:].reshape(4, 3)):
                        yy, xx = y + 4 * (i >> 1), x + 4 * (i & 1)
                        ecran[yy:yy + 4, xx:xx + 4] = [[c1 if int(f) >> (15 - 4 * a_ - b_) & 1 else c0 for b_ in range(4)] for a_ in range(4)]
                elif type_ == UNI:
                    ecran[y:y + 8, x:x + l] = g[1]
                else:
                    dy, dx = ((int(g[1]) >> s & 255 ^ 128) - 128 for s in (8, 0))
                    assert 0 <= y + dy <= HP - 8 and 0 <= x + dx <= W - l
                    ecran[y:y + 8, x:x + l] = prev[y + dy:y + dy + 8, x + dx:x + dx + l]
            p += n * taille
        yield ecran, a
    assert len(m) - 256 < p <= len(m), 'longueur du fichier'


def rvb(ecran):
    e = ecran[:H].astype(np.int32)
    r, v, b = e >> 11, e >> 5 & 63, e & 31
    return np.stack([r << 3 | r >> 2, v << 2 | v >> 4, b << 3 | b >> 2], -1).astype(np.uint8)


if __name__ == '__main__':
    import argparse
    p = argparse.ArgumentParser(description='PROTOTYPE : vidéo → film 320 × 180 en 65 536 couleurs')
    p.add_argument('source'); p.add_argument('sortie')
    p.add_argument('--debut', type=float); p.add_argument('--duree', type=float)
    a = p.parse_args()
    total = int((a.duree or max((mkimv.probe_duree(a.source) or 0) - (a.debut or 0), 0)) * 30)
    t0 = time.monotonic()

    def montrer(n):
        if sys.stderr.isatty() and n % 15 == 0:
            print(f'\r  {n} / {total} images, {n / (time.monotonic() - t0):.0f} par seconde ', end='', file=sys.stderr, flush=True)
    st = ecrire(a.sortie, images_video(a.source, a.debut, a.duree), mkimv.audio_samples(a.source, a.debut, a.duree), progres=montrer, verifier=True)
    print(f'{a.sortie} : {len(st)} images, {os.path.getsize(a.sortie)} octets, {np.mean([s["mots"] for s in st]):.0f} mots par image en moyenne, {time.monotonic() - t0:.0f} s')
