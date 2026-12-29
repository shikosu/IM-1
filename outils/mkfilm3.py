#!/usr/bin/env python3
"""mkfilm3.py : vidéo → film IMV3, 640 × 360 en 65 536 couleurs, pour VIDEO.IRX d'Irchystem (rapport 26 §5.2).

C'est l'encodeur des IMV2 (outils/mkfilm.py d'IM-1, branche irchystem) avec quatre fois plus de blocs. On en charge une copie à part, on
change ses dimensions, et on remplace ce qui dépend de la place des blocs : encoder() et lire(). Le débit reste le même.

24 images par seconde (25 si la vidéo est à 25 ou 50) : chaque image a plus de place et plus de temps qu'à 30, donc moins de blocs ratés.

Usage : python3 outils/mkfilm3.py video.mp4 FILM3.IMV [--debut s] [--duree s] [--fps 24]
Il faut ffmpeg et numpy (le Python d'IM-1 : ~/Documents/IM-1/.venv/bin/python). mkfilm.py est cherché dans IM1_OUTILS, à côté de ce
fichier, puis dans ~/Documents/IM-1-irchystem/outils. Le même fichier est dans Irchystem et dans IM-1 (appli IM-1 Convert) : garder les
deux identiques.
"""
import importlib.util, os, sys, time
import numpy as np

ICI = os.path.dirname(os.path.abspath(__file__))
OUTILS = os.environ.get('IM1_OUTILS') or (ICI if os.path.exists(os.path.join(ICI, 'mkfilm.py')) else os.path.expanduser('~/Documents/IM-1-irchystem/outils'))
sys.path.insert(0, OUTILS)
_s = importlib.util.spec_from_file_location('mkfilm_640', os.path.join(OUTILS, 'mkfilm.py'))
F = importlib.util.module_from_spec(_s)
_s.loader.exec_module(F)
F.W, F.H, F.HP, F.MAGIC = 640, 360, 360, (0x494D, 0x5633)      # 'IM' 'V3'
F.BX, F.BY = 80, 45
N = F.N = 3600
F.LIGNE, F.COLONNE = np.mgrid[0:45, 0:80].reshape(2, -1)
PLACE = np.arange(N) << 4
SUITE = 16                                # blocs par suite, au plus
TAILLES = ((F.BRUT, 65), (F.DEUX, 7), (F.QUATRE, 13), (F.UNI, 2), (F.DEPLACE, 2))


def choisir(D, mv, uni, budget, mots_max):
    """Le genre de chaque bloc (erreur + prix), au plus petit prix du cycle qui tient dans le budget."""
    gauche = np.arange(N) - 1
    meme_mv, meme_uni = (mv == mv[:, gauche]).all(0), (uni == uni[gauche]).all(1)
    libre = F.COLONNE % SUITE > 0         # une suite s'arrête toutes les 16 colonnes : son prix est ainsi exact

    def essai(lam):
        k = (D + lam * F.COUT[:, None]).argmin(0)
        suite = libre & (k == k[gauche]) & ((k == F.DEPLACE) & meme_mv | (k == F.UNI) & meme_uni)
        return k, suite, int(F.COUT[k][~suite].sum()), int(F.MOTS[k][~suite].sum()) + 6
    trop = lambda e: e[2] > budget or e[3] > mots_max
    lo = hi = F.LAMBDA_MIN
    e = essai(lo)
    if trop(e):
        while trop(e):
            hi *= 4
            e = essai(hi)
        for _ in range(9):
            mid = (lo * hi) ** .5
            r = essai(mid)
            if trop(r):
                lo = mid
            else:
                hi, e = mid, r
    return e


def encoder(prep, prev, budget=F.BUDGET, mots_max=F.MOTS_MAX):
    """Une image (préparée) d'après la précédente telle que l'IM-1 l'a → (mots, image obtenue, statistiques)."""
    b, mv, uni, d8, d4, r8, r4, brut, D = prep
    ancien = F.blocs(prev)
    d0 = F.erreur(b, ancien)
    i = np.flatnonzero(d0 > F.LAMBDA_MIN * F.COUT[F.DEPLACE])
    dm, rm = np.full(N, 1e18, np.float32), np.zeros_like(b)
    if len(i):
        dm[i], mv[:, i], rm[i] = F.mouvement(b, mv, prev, i)
    k, suite, cycles, mots = choisir(np.stack([d0, dm, *D]), mv, uni, budget, mots_max)
    R = ancien.copy()
    for genre, r in ((F.DEPLACE, rm), (F.UNI, np.broadcast_to(uni[:, None], b.shape)), (F.DEUX, r8), (F.QUATRE, r4), (F.BRUT, brut)):
        i = k == genre
        R[i] = r[i]
    out = []

    def groupe(g):
        out.extend([[len(g)], np.asarray(g, np.uint16).reshape(-1)])
    P2 = 1 << np.arange(16)[::-1]
    i = np.flatnonzero(k == F.BRUT)
    groupe(np.column_stack([PLACE[i], F.mots565(brut[i])]))
    i = np.flatnonzero(k == F.DEUX)
    groupe(np.column_stack([PLACE[i], F.mots565(d8[0][i]), F.mots565(d8[1][i]), d8[2][i].reshape(-1, 4, 16) @ P2]))
    i = np.flatnonzero(k == F.QUATRE)
    q = np.stack([F.mots565(d4[0]), F.mots565(d4[1]), d4[2] @ P2], 1).reshape(N, 12)
    groupe(np.column_stack([PLACE[i], q[i]]))
    fin = np.append(np.flatnonzero(~suite), N)                 # début de la suite d'après, pour chaque bloc qui en commence une
    for genre, val in ((F.UNI, F.mots565(uni)), (F.DEPLACE, (mv[0] & 255) << 8 | mv[1] & 255)):
        i = np.flatnonzero((k == genre) & ~suite)
        n = fin[np.searchsorted(fin, i) + 1] - i
        groupe(np.column_stack([PLACE[i] | n - 1, val[i]]))
    v = np.concatenate(out).astype(np.uint16)
    return v, F.image(R), dict(cycles=cycles, mots=len(v), suites=int(((k == F.DEPLACE) | (k == F.UNI))[~suite].sum()), blocs=np.bincount(k, minlength=6))


def lire(path):
    """Décodeur de référence (il ne connaît que le fichier) : → en-tête, puis (image 360 × 640 en RGB565, mots de son) pour chaque image."""
    m = np.fromfile(path, '>u2').astype(np.uint16)
    assert tuple(m[:5]) == (*F.MAGIC, 1, 640, 360)
    yield m[:256]
    p, ecran = 256, np.zeros((360, 640), np.uint16)
    for _ in range(int(m[7]) | int(m[8]) << 16):
        n = int(m[p]); a = m[p + 1:p + 1 + n]; p += 1 + n
        prev, ecran = ecran, ecran.copy()
        vus = np.zeros(N, bool)
        for genre, taille in TAILLES:
            n = int(m[p]); p += 1
            for g in m[p:p + n * taille].reshape(n, taille):
                b, l = int(g[0]) >> 4, (int(g[0]) & 15) + 1
                assert b % 80 + l <= 80 and b < N and not vus[b:b + l].any(), 'bloc hors de l\'image ou écrit deux fois'
                vus[b:b + l] = True
                y, x, l = b // 80 * 8, b % 80 * 8, l * 8
                if genre == F.BRUT:
                    ecran[y:y + 8, x:x + 8] = g[1:].reshape(8, 8)
                elif genre == F.DEUX:
                    ecran[y:y + 8, x:x + 8] = np.where(np.unpackbits(g[3:].astype('>u2').view(np.uint8)).reshape(8, 8), g[2], g[1])
                elif genre == F.QUATRE:
                    c = g[1:].reshape(4, 3)
                    bits = np.unpackbits(c[:, 2].astype('>u2').view(np.uint8)).reshape(4, 4, 4)
                    for i in range(4):
                        ecran[y + 4 * (i >> 1):, x + 4 * (i & 1):][:4, :4] = np.where(bits[i], c[i, 1], c[i, 0])
                elif genre == F.UNI:
                    ecran[y:y + 8, x:x + l] = g[1]
                else:
                    dy, dx = ((int(g[1]) >> s & 255 ^ 128) - 128 for s in (8, 0))
                    assert 0 <= y + dy <= 352 and 0 <= x + dx <= 640 - l
                    ecran[y:y + 8, x:x + l] = prev[y + dy:y + dy + 8, x + dx:x + dx + l]
            p += n * taille
        yield ecran, a
    assert len(m) - 256 < p <= len(m), 'longueur du fichier'


F.encoder, F.lire = encoder, lire


def cadence(fps_source):
    """Images par seconde conseillées : 25 pour une vidéo à 25 ou 50 (aucune image perdue de travers), sinon 24."""
    return 25 if fps_source and min(abs(fps_source - 25), abs(fps_source - 50)) < 0.1 else 24


def ecrire(sortie, images, pcm=b'', fps=24, progres=None, verifier=False):
    # moins d'images par seconde : plus de mots (le même débit) et plus de temps pour chacune ; 700 000 cycles à 24 images/s, mesuré
    # (Irchystem, rapport 26 §5.4)
    return F.ecrire(sortie, images, pcm, fps, progres, verifier, budget=F.BUDGET + 30_000 * (30 - fps), mots_max=F.MOTS_MAX * 30 // fps)


def convertir(source, sortie, debut=None, duree=None, fps=24, progres=None):
    return ecrire(sortie, F.images_video(source, debut, duree, fps), F.mkimv.audio_samples(source, debut, duree), fps, progres, verifier=True)


if __name__ == '__main__':
    import argparse
    p = argparse.ArgumentParser(description='vidéo → film IMV3, 640 × 360 en 65 536 couleurs')
    p.add_argument('source'); p.add_argument('sortie')
    p.add_argument('--debut', type=float); p.add_argument('--duree', type=float); p.add_argument('--fps', type=int, default=24)
    a = p.parse_args()
    total = int((a.duree or max((F.mkimv.probe_duree(a.source) or 0) - (a.debut or 0), 0)) * a.fps)
    t0 = time.monotonic()

    def montrer(n):
        if sys.stderr.isatty() and n % 15 == 0:
            print(f'\r  {n} / {total} images, {n / (time.monotonic() - t0):.0f} par seconde ', end='', file=sys.stderr, flush=True)
    st = convertir(a.source, a.sortie, a.debut, a.duree, a.fps, montrer)
    mots, suites = [s['mots'] + s['son'] for s in st], [s['suites'] for s in st]
    print(f'{a.sortie} : {len(st)} images, {os.path.getsize(a.sortie)} octets, {np.mean(mots):.0f} mots par image (max {max(mots)}), '
          f'{np.mean(suites):.0f} suites (max {max(suites)}), {time.monotonic() - t0:.0f} s')
