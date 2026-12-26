#!/usr/bin/env python3
"""mkanim.py : animations .IMA en 65 536 couleurs pour la carte graphique (format « IMA2 », lecteur : exemples/gif.asm + outils/anim.asm).
C'est mkgif.py qui lit le GIF ou la vidéo, choisit le cadrage, et appelle ce module (option --definition).

Trois définitions, toutes montrées en plein écran 1280 × 720 :
  mode 0 : 1280 × 720          2 images affichables ; la SDRAM garde 35 680 blocs
  mode 1 :  640 × 360 (× 2)    2 images affichables ; 57 760 blocs
  mode 2 :  320 × 180 (× 4)    1 image de travail agrandie avec des textures, comme film.asm, et 3 images affichables ; 51 200 blocs

La SDRAM de la carte graphique (4 M mots) ne contient que 2 à 16 images entières. On garde donc une seule fois chaque bloc de
8 × 8 pixels différent (la RÉSERVE), et pour chaque image la liste des commandes qui changent ce qui a changé. Si ça ne tient toujours
pas, un bloc presque pareil que le précédent n'est pas refait (seuil), puis on essaie la définition en dessous.

Fichier (mots de 16 bits, octet haut d'abord) :
  0-1  'IM' 'A2' = 0x494D 0x4132      2  version (1)        3, 4  largeur, hauteur      5  nombre d'images N (1 à 224)
  6    1                              7  mode (0 à 2)       8  durée totale en balayages de 1/60 s
  9    R : bandes de la réserve (une bande = 80 blocs = 640 × 8 pixels = 5 120 mots)
  10   L : longueur des listes, en paquets de 1 024 mots (la fin est complétée par des 0)
  32…  durée de chaque image en balayages (N mots, 2 à 255 ; une seule image : 1 à 255)
  256… la réserve : une image RGB565 de 640 pixels de large ; puis les listes
Une liste = nombre de mots, puis des commandes de la carte graphique telles quelles : FILL_RECT (0x03) et BLIT (0x05), rapport 16 §10.2.
  1re liste : l'image 0 entière ; puis N listes : ce qui change de l'image k - 1 à l'image k (pour k = 0 : depuis la dernière).
"""
import numpy as np

import mkfilm

MAGIC = (0x494D, 0x4132)                 # 'IM' 'A2'
MAXN, LARGE = 224, 80                    # blocs par bande de la réserve
PAQUET = 1024
MODES = {                                # hauteur calculée hp : multiple de 8 ; bandes : place dans la SDRAM (voir les adresses dans anim.asm)
    '1280': dict(mode=0, w=1280, h=720, hp=720, bandes=446, seuils=(0, 1, 2), charge=1.6),
    '640': dict(mode=1, w=640, h=360, hp=360, bandes=722, seuils=(0, 1, 2, 3, 5), charge=1.1),
    '320': dict(mode=2, w=320, h=180, hp=184, bandes=640, seuils=(0, 1, 2, 3, 5, 8, 12, 18), charge=1.1),
}
LISTES_MAX = (504 - 32) * 8192 // PAQUET  # SDRAM de la carte CPU, banques 32 à 503
BALAYAGE = 74_250_000 / 60               # cycles du moteur de la carte graphique
AGRANDIR = 1_250_000                     # mode 2 : copie en textures et agrandissement
SUITE = 4                                # une suite unie ou déjà connue plus courte ne vaut pas une commande de plus


def blocs(rvb, m):
    """Image RVB (h, w, 3) → blocs RGB565 (nombre, 64), la dernière ligne répétée jusqu'à hp."""
    a = np.pad(rvb, ((0, m['hp'] - m['h']), (0, 0), (0, 0)), 'edge').astype(np.uint32)
    n = lambda c, q: (a[..., c] * (2 * q) + 255) // 510                    # arrondi au plus proche
    p = (n(0, 31) << 11 | n(1, 63) << 5 | n(2, 31)).astype(np.uint16)
    return p.reshape(m['hp'] // 8, 8, m['w'] // 8, 8).swapaxes(1, 2).reshape(-1, 64)


def image565(b, m):
    return b.reshape(m['hp'] // 8, m['w'] // 8, 8, 8).swapaxes(1, 2).reshape(m['hp'], m['w'])[:m['h']]


def rvb(e):
    e = e.astype(np.int32)
    r, v, b = e >> 11, e >> 5 & 63, e & 31
    return np.stack([r << 3 | r >> 2, v << 2 | v >> 4, b << 3 | b >> 2], -1).astype(np.uint8)


def presque(a, b, seuil):
    """Pour chaque bloc : a et b se ressemblent-ils assez ? Écart moyen ET pire pixel : un petit détail qui bouge n'est pas oublié."""
    d = (rvb(a).astype(np.float32) - rvb(b)) ** 2 @ (mkfilm.WC / 3)
    return (d.mean(1) <= seuil ** 2) & (d.max(1) <= (4 * seuil) ** 2)


class Trop(Exception):
    pass


class Codeur:
    def __init__(self, m):
        self.m, self.bx = m, m['w'] // 8
        self.reserve, self.ou = [], {}                                    # blocs (octets), et leur 1er numéro

    def cout(self, cmds):
        """Cycles du moteur (mise en route d'une rafale : environ 40, mesuré sur le circuit simulé). Le CPU met ≈ 520 à livrer une commande."""
        t = 0
        for c in cmds:
            w, h = (c[3], c[4])
            t += max(520, h * ((w + 127) // 128 * 80 + w) if c[0] == 0x0500 else h * (40 + w / 2))
        return t * self.m['charge']

    def ajouter(self, y, x, blocs_, cmds):
        """Blocs nouveaux, à la suite de la réserve ; une commande par bande touchée."""
        i = 0
        while i < len(blocs_):
            n0 = len(self.reserve)
            n = min(len(blocs_) - i, LARGE - n0 % LARGE)
            for j, b in enumerate(blocs_[i:i + n]):
                self.ou.setdefault(b, n0 + j)
            self.reserve += blocs_[i:i + n]
            cmds.append([0x0500, n0 % LARGE * 8, n0 // LARGE * 8, n * 8, 8, (x + i) * 8, y * 8])
            i += n
        if len(self.reserve) > self.m['bandes'] * LARGE:
            raise Trop

    def liste(self, t, change, chercher=True):
        """Commandes qui dessinent les blocs `change` de l'image t."""
        cmds, unis = [], {}
        plat = (t == t[:, :1]).all(1)
        for y in np.flatnonzero(change.reshape(-1, self.bx).any(1)):
            deb = int(y) * self.bx
            bords = np.flatnonzero(np.diff(np.concatenate([[0], change[deb:deb + self.bx].astype(np.int8), [0]])))
            for a, z in bords.reshape(-1, 2).tolist():
                b = [t[deb + i].tobytes() for i in range(a, z)]
                i, neuf, L = 0, 0, z - a
                while i < L:
                    n, commande = 0, None
                    if plat[deb + a + i]:
                        n = 1
                        while i + n < L and b[i + n] == b[i]:
                            n += 1
                        commande = 'uni'
                    if n < SUITE and n < L and chercher and (j := self.ou.get(b[i])) is not None:
                        k = 1
                        while i + k < L and (j + k) % LARGE and j + k < len(self.reserve) and self.reserve[j + k] == b[i + k]:
                            k += 1
                        if k > n:
                            n, commande = k, j
                    if n < SUITE and n < L:
                        i += 1                                            # bloc « neuf » : écrit avec ses voisins
                        continue
                    self.ajouter(y, a + neuf, b[neuf:i], cmds)
                    if commande == 'uni':
                        cle = (a + i, n, int(t[deb + a + i, 0]))
                        c = unis.get(cle)
                        if c and c[2] + c[4] == y * 8:                    # même rectangle que juste au-dessus : on l'allonge
                            c[4] += 8
                        else:
                            unis[cle] = c = [0x0300, (a + i) * 8, int(y) * 8, n * 8, 8, cle[2]]
                            cmds.append(c)
                    else:
                        cmds.append([0x0500, commande % LARGE * 8, commande // LARGE * 8, n * 8, 8, (a + i) * 8, int(y) * 8])
                    i += n
                    neuf = i
                self.ajouter(y, a + neuf, b[neuf:L], cmds)
        return cmds


def boucher(change, bx):
    """Relie deux morceaux séparés par 3 blocs au plus : quelques blocs de plus dans la réserve, mais bien moins de commandes."""
    c = change.reshape(-1, bx).copy()
    for l in c:
        i = np.flatnonzero(l)
        for a, z in zip(i[:-1], i[1:]):
            if z - a <= 4:
                l[a:z] = True
    return c.reshape(-1)


def coder(image, n, scans, m, seuil, suivi):
    """image(k) → blocs de l'image k. → dict, ou None si ça ne tient pas (place ou temps)."""
    cd = Codeur(m)
    libre = lambda d: 0.9 * BALAYAGE * (d if m['mode'] == 2 else d - 1) - (AGRANDIR if m['mode'] == 2 else 0)
    # modes 0 et 1 : l'image cachée a 2 images de retard, on joue 2 listes ; et elle n'est libre qu'au balayage suivant
    part = libre(min(scans)) / (1 if m['mode'] == 2 else 2)
    try:
        e = image(0)
        etats, cmds = [e], []
        intro = cd.liste(e, np.ones(len(e), bool))
        for k in list(range(1, n)) + [0]:
            suivi(k)
            t = image(k)
            change = (t != e).any(1)
            if seuil and k:
                i = np.flatnonzero(change)
                change[i[presque(t[i], e[i], seuil)]] = False
            t = np.where(change[:, None], t, e)
            c = cd.liste(t, change) if change.any() else []
            if cd.cout(c) > part:
                c = cd.liste(t, boucher(change, cd.bx), chercher=False)
            cmds.append(c)
            if k:
                etats.append(t)
            e = t
    except Trop:
        return None
    cmds = cmds[-1:] + cmds[:-1]                                          # la liste de l'image 0 (le retour au début) en premier
    cout = [cd.cout(c) for c in cmds]
    lent = n > 1 and any(cout[k] + (0 if m['mode'] == 2 else cout[k - 1]) > libre(scans[k - 1]) for k in range(n))
    if lent and m['mode'] != 2:
        return None
    mots = []
    for c in [intro] + cmds:
        l = [x for y in c for x in y]
        assert len(l) < 65536
        mots += [len(l)] + l
    paquets = -(-len(mots) // PAQUET)
    if paquets > LISTES_MAX:
        return None
    bandes = -(-len(cd.reserve) // LARGE)
    res = np.zeros((bandes * LARGE, 64), np.uint16)
    if cd.reserve:
        res[:len(cd.reserve)] = np.frombuffer(b''.join(cd.reserve), np.uint16).reshape(-1, 64)
    res = res.reshape(bandes, LARGE, 8, 8).swapaxes(1, 2).reshape(-1)
    return dict(etats=etats, reserve=res, bandes=bandes, listes=np.array(mots + [0] * (paquets * PAQUET - len(mots)), np.uint16),
                paquets=paquets, blocs=len(cd.reserve), seuil=seuil, lent=lent)


def grouper(scans):
    """Une image d'un seul balayage (GIF à 50 images/s) est trop courte pour le lecteur : on la saute, la suivante prend son temps.
    → (numéros des images gardées, durées)."""
    if len(scans) == 1:
        return [0], [min(255, max(1, scans[0]))]
    garde, durees = [], []
    for k, d in enumerate(scans):
        if garde and durees[-1] < 2:
            durees[-1] += d
        else:
            garde.append(k)
            durees.append(d)
    if len(garde) > 1 and durees[-1] < 2:
        reste = durees.pop()                                              # (pas « durees[-2] += durees.pop() » : l'indice -2 change avec le pop)
        durees[-1] += reste
        garde.pop()
    return garde, [min(255, d) for d in durees]


def calculer(reduire, n, scans, largeur, definition='auto', progres=None):
    """reduire(k, w, h) → image k (RVB, h × w) ; largeur : celle de la fenêtre découpée dans la source.
    → dict(n, scans, definition, w, h, images (RGB565), et de quoi écrire le fichier)."""
    garde, scans = grouper(scans)
    n = len(garde)
    choix = [definition] if definition != 'auto' else [d for d in MODES if d != '1280' or largeur > 960]      # agrandir une petite image ne sert à rien
    vu = [0]

    def suivi(k):
        vu[0] = max(vu[0], k)
        if progres:
            progres(vu[0], n)
    for d in choix:
        m, cache = MODES[d], {}

        def image(k):
            if k not in cache:
                cache[k] = blocs(reduire(garde[k], m['w'], m['h']), m)
            return cache[k]
        if coder(image, n, scans, m, m['seuils'][-1], suivi) is None:       # le plus économe d'abord : s'il ne tient pas, rien ne tiendra
            continue
        r = next(r for s in m['seuils'] if (r := coder(image, n, scans, m, s, suivi)))
        images = [image565(e, m) for e in r.pop('etats')]
        return dict(r, n=n, scans=scans, definition=d, w=m['w'], h=m['h'], images=images)
    raise SystemExit("l'animation ne tient pas dans la mémoire de la carte graphique : raccourcis-la, baisse les images par seconde, "
                     + ('ou choisis une définition plus basse' if definition not in ('auto', '320') else 'ou choisis 16 couleurs'))


def ecrire(path, c):
    h = np.zeros(256, np.uint16)
    h[:11] = [*MAGIC, 1, c['w'], c['h'], c['n'], 1, MODES[c['definition']]['mode'], sum(c['scans']) & 0xFFFF, c['bandes'], c['paquets']]
    h[32:32 + c['n']] = c['scans']
    data = np.concatenate([h, c['reserve'], c['listes']]).astype('>u2').tobytes()
    with open(path, 'wb') as f:
        f.write(data)
    return len(data)


def est_anim(path):
    with open(path, 'rb') as f:
        return f.read(4) == b'IMA2'


def lire(path):
    """Décodeur de référence (il ne connaît que le fichier) → dict(n, w, h, mode, scans, images). Vérifie aussi le retour à l'image 0."""
    w = np.frombuffer(open(path, 'rb').read(), '>u2').astype(np.uint16)
    H = [int(x) for x in w[:256]]
    assert tuple(H[:3]) == (*MAGIC, 1), "ce n'est pas un .IMA en 65 536 couleurs"
    m = next(m for m in MODES.values() if m['mode'] == H[7])
    n, res = H[5], w[256:256 + H[9] * 5120].reshape(-1, 640)
    f = w[256 + H[9] * 5120:]
    assert (H[3], H[4]) == (m['w'], m['h']) and H[9] <= m['bandes'] and len(f) == H[10] * PAQUET
    ecran, p, images = np.zeros((m['hp'], m['w']), np.uint16), 0, []
    for k in range(n + 1):                                                 # l'image 0 entière, puis 0 (inutile ici), 1, 2…
        l = [int(x) for x in f[p + 1:p + 1 + int(f[p])]]
        p += 1 + len(l)
        if k == 1:
            retour = l
            continue
        jouer(ecran, res, l)
        images.append(ecran.copy())
    jouer(ecran, res, retour)
    assert (ecran == images[0]).all(), "le retour au début ne redonne pas l'image 0"
    return dict(n=n, w=m['w'], h=m['h'], mode=H[7], scans=H[32:32 + n], images=[i[:m['h']] for i in images])


def jouer(ecran, res, l):
    i = 0
    while i < len(l):
        if l[i] == 0x0300:
            x, y, w, h, c = l[i + 1:i + 6]
            assert x + w <= ecran.shape[1] and y + h <= ecran.shape[0]
            ecran[y:y + h, x:x + w] = c
            i += 6
        else:
            assert l[i] == 0x0500
            sx, sy, w, h, x, y = l[i + 1:i + 7]
            assert x + w <= ecran.shape[1] and y + h <= ecran.shape[0] and sx + w <= 640 and sy + h <= len(res)
            ecran[y:y + h, x:x + w] = res[sy:sy + h, sx:sx + w]
            i += 7
