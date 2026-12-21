#!/usr/bin/env python3
"""mkfilm.py — PROTOTYPE : vidéo → film 320 × 180 en 65 536 couleurs pour la carte graphique (lecteur : exemples/film.asm).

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

Usage : python3 outils/mkfilm.py video.mp4 FILM.IMV [--debut s] [--duree s]
"""
import os, sys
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
BUDGET, MOTS_MAX = 520_000, 5500         # par image, sur 840 000 cycles à 30 images par seconde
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
    return (((b - r) ** 2) * WC).sum((-1, -2))


def deux_couleurs(b):
    """-> (c0, c1, masque) : les 2 couleurs et, pour chaque pixel, laquelle."""
    l = b @ GRIS
    m = l > l.mean(1, keepdims=True)
    for _ in range(4):
        n = m.sum(1)[:, None]
        c1 = q565((b * m[..., None]).sum(1) / np.maximum(n, 1))
        c0 = q565((b * ~m[..., None]).sum(1) / np.maximum(b.shape[1] - n, 1))
        m = (((b - c1[:, None]) ** 2) * WC).sum(-1) < (((b - c0[:, None]) ** 2) * WC).sum(-1)
    return c0, c1, m


def peindre(c0, c1, m):
    return np.where(m[..., None], c1[:, None], c0[:, None])


def mouvement(t, ref):
    """-> (erreur, vecteurs (2, N), blocs copiés) : recherche à demi-taille sur ± 16 pixels, puis ± 1 pixel."""
    t2, r2 = (a.reshape(HP // 2, 2, W // 2, 2, 3).mean((1, 3)) @ GRIS for a in (t, ref))
    best = np.full(N, 1e18)
    mv = np.zeros((2, N), int)
    pad = np.pad(r2, 8, constant_values=1e4)
    for dy in range(-8, 9):
        for dx in range(-8, 9):
            d = (t2 - pad[8 + dy:8 + dy + HP // 2, 8 + dx:8 + dx + W // 2]) ** 2
            s = d.reshape(BY, 4, BX, 4).sum((1, 3)).reshape(-1) + (abs(dx) + abs(dy)) * 2
            m = s < best
            best[m] = s[m]
            mv[0, m], mv[1, m] = 2 * dy, 2 * dx
    b = blocs(t)
    bd, bm, br = np.full(N, 1e18), mv.copy(), np.zeros_like(b)
    v, nb = np.unique(mv, axis=1, return_counts=True)
    glob = v[:, nb.argsort()[::-1][:4]]
    cands = [mv + np.array([[a], [c]]) for a in (-1, 0, 1) for c in (-1, 0, 1)] + [np.repeat(glob[:, i:i + 1], N, 1) for i in range(glob.shape[1])]
    for c in cands:
        y0, x0 = LIGNE * 8 + c[0], COLONNE * 8 + c[1]
        ok = (y0 >= 0) & (x0 >= 0) & (y0 <= H - 8) & (x0 <= W - 8)
        r = ref[np.clip(y0, 0, HP - 8)[:, None] + OY, np.clip(x0, 0, W - 8)[:, None] + OX]
        d = np.where(ok, erreur(b, r), 1e18)
        m = d < bd
        bd[m], br[m] = d[m], r[m]
        bm[:, m] = c[:, m]
    return bd, bm, br


def encoder(t, prev, budget=BUDGET, mots_max=MOTS_MAX):
    """Une image (HP, W, 3) d'après la précédente telle que l'IM-1 l'a → (mots, image obtenue, statistiques)."""
    b = blocs(t)
    dm, mv, rm = mouvement(t, prev)
    uni = q565(b.mean(1))
    d8, d4 = deux_couleurs(b), deux_couleurs(carres(b))
    brut = q565(b)
    r4 = peindre(*d4).reshape(N, 2, 2, 4, 4, 3).swapaxes(2, 3).reshape(N, 64, 3)
    R = np.stack([blocs(prev), rm, np.repeat(uni[:, None], 64, 1), peindre(*d8), r4, brut])
    D = np.stack([erreur(b, r) for r in R])
    D[DEPLACE] = np.where(dm > 1e17, 1e18, D[DEPLACE])
    gauche = np.arange(N) - 1

    def essai(lam):
        k = (D + lam * COUT[:, None]).argmin(0)
        suite = (COLONNE > 0) & (k == k[gauche]) & (((k == DEPLACE) & (mv == mv[:, gauche]).all(0)) | ((k == UNI) & (uni == uni[gauche]).all(1)))
        return k, suite, int(COUT[k][~suite].sum()), int(MOTS[k][~suite].sum())
    lo = hi = 0.05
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
    return np.concatenate(out).astype(np.uint16), image(R[k, np.arange(N)]), dict(cycles=cycles, mots=mots, blocs=np.bincount(k, minlength=6))


def images_video(src, debut=None, duree=None, fps=30):
    vf = f'fps={fps},scale={W}:{H}:force_original_aspect_ratio=decrease:flags=area,pad={W}:{H}:(ow-iw)/2:(oh-ih)/2:black,format=rgb24'
    cmd = [mkimv.ffmpeg_path(), '-v', 'error'] + (['-ss', str(debut)] if debut else []) + (['-t', str(duree)] if duree else [])
    for x in mkimv.images_brutes(cmd + ['-i', src, '-an', '-vf', vf, '-f', 'rawvideo', '-'], W * H * 3):
        yield np.pad(np.frombuffer(x, np.uint8).reshape(H, W, 3), ((0, HP - H), (0, 0), (0, 0)), 'edge').astype(np.float32)


def ecrire(dst, images, pcm=b'', fps=30, **reglages):
    """images : itérable de tableaux (HP, W, 3) ; pcm : échantillons de 8 bits à 15 750 Hz. → liste des statistiques."""
    def son(k0, k1):
        a, z = (k * FS // fps // 2 * 2 for k in (k0, k1))
        return np.frombuffer(pcm[a:z].ljust(z - a, b'\x80'), '>u2')
    prev = np.zeros((HP, W, 3), np.float32)
    st, recs = [], []
    images = list(images)
    for k, t in enumerate(images):
        v, prev, s = encoder(t, prev, **reglages)
        a = son(k, k + 1) if pcm else np.zeros(0, '>u2')
        recs.append(np.concatenate([[len(a)], a, v]).astype('>u2'))
        st.append(dict(s, son=len(a)))
    h = np.zeros(256, '>u2')
    h[:10] = [*MAGIC, 1, W, H, fps, FS, len(recs) & 0xFFFF, len(recs) >> 16, 1 if pcm else 0]
    data = b''.join(x.tobytes() for x in [h, *recs])
    open(dst, 'wb').write(data.ljust(-(-len(data) // 512) * 512, b'\0'))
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
    st = ecrire(a.sortie, images_video(a.source, a.debut, a.duree), mkimv.audio_samples(a.source, a.debut, a.duree))
    print(f'{a.sortie} : {len(st)} images, {os.path.getsize(a.sortie)} octets, {np.mean([s["mots"] for s in st]):.0f} mots par image en moyenne')
