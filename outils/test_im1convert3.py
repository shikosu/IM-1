#!/usr/bin/env python3
"""test_im1convert3.py : banc indépendant du moteur outils/im1convert.py pour le format IMV3 (640 x 360).

Le décodeur IMV3 ci-dessous est écrit d'après le seul rapport 26 (§5.2 à §5.4) : aucun convertisseur ni décodeur du projet
n'est importé. Le banc parle au moteur comme l'appli (une ligne JSON par ordre).

Hypothèses que le contrat ne fixe pas :
  - vecteur d'une suite déplacée : dy dans l'octet haut, dx dans l'octet bas ;
  - masques : première ligne (ou premier pixel) dans les bits de poids fort ;
  - son : 8 bits non signés (milieu 128), premier échantillon dans l'octet haut.

Seuils (écart = moyenne des valeurs absolues des différences RVB, sur 255) :
  - image décodée contre source 640 x 360 à la même cadence : moyenne < 8, pire image < 15. RGB565 seul coûte environ 2,
    la compression par blocs quelques unités ; une image décalée de 15 rangs doit donner au moins le double (vérifié) ;
  - aperçu contre fichier : < 2 sur une mire fixe, < 8 sur une vidéo animée (image la plus proche à ± 3) ;
  - numéro d'image lu dans l'image (8 carrés = 8 bits) : écart <= 1 image de la source (arrondi du changement de cadence).

Usage : python3 outils/test_im1convert3.py      (dernière ligne : « echecs : N »)
"""
import base64, io, json, os, queue, subprocess, sys, tempfile, threading, time, traceback
import numpy as np
from PIL import Image

ICI = os.path.dirname(os.path.abspath(__file__))
MOTEUR = os.path.join(ICI, 'im1convert.py')
FFMPEG = next((p for p in ('/opt/homebrew/bin/ffmpeg', '/usr/local/bin/ffmpeg') if os.path.exists(p)), 'ffmpeg')
FFPROBE = FFMPEG[:-6] + 'ffprobe'
FINALES = ('fini', 'erreur', 'annule')
L, H, COLS, RANGS = 640, 360, 80, 45
echecs = 0


def ok(cond, nom, detail=''):
    global echecs
    cond = bool(cond)
    echecs += not cond
    print(('ok    ' if cond else 'ECHEC ') + nom + (f' : {detail}' if detail != '' else ''), flush=True)


# ---------------------------------------------------------------------------------------------------------------- décodeur IMV3

class Refus(Exception):
    pass


def rvb(img565):
    r, g, b = img565 >> 11, (img565 >> 5) & 63, img565 & 31
    return np.stack([(r << 3) | (r >> 2), (g << 2) | (g >> 4), (b << 3) | (b >> 2)], -1).astype(np.uint8)


def bits(masque, n):
    return np.array([(masque >> (n - 1 - i)) & 1 for i in range(n)], bool)


def decoder(donnees):
    """-> dict(fps, n, drapeaux, images [RGB565], sons [octets par image], mots [hors son], reperes)."""
    if len(donnees) % 512:
        raise Refus(f'taille {len(donnees)} : pas un nombre entier de secteurs')
    m = np.frombuffer(donnees, '>u2').astype(int).tolist()
    if len(m) < 256:
        raise Refus('en-tête incomplet')
    if m[0:5] != [0x494D, 0x5633, 1, L, H]:
        raise Refus(f'en-tête : {m[0:5]}')
    fps, freq, n, drapeaux = m[5], m[6], m[7] | m[8] << 16, m[9]
    if not 24 <= fps <= 30 or freq != 15750 or drapeaux > 1 or any(m[10:256]):
        raise Refus(f'en-tête : images/s {fps}, son {freq}, drapeaux {drapeaux}, réservés {sum(map(bool, m[10:256]))}')
    p = 256

    def lire(k=1):
        nonlocal p
        if p + k > len(m):
            raise Refus('fichier tronqué')
        v = m[p:p + k]
        p += k
        return v

    ecran = np.zeros((H, L), np.uint16)
    images, sons, mots = [], [], []
    reperes = []                                   # par image : positions des comptes et des places, pour abîmer des copies
    for k in range(n):
        ns = lire()[0]
        if ns > 1024:
            raise Refus(f'image {k} : {ns} mots de son')
        if ns and not drapeaux & 1:
            raise Refus(f'image {k} : du son alors que le drapeau est à 0')
        sons.append(donnees[2 * p:2 * (p + ns)])
        lire(ns)
        debut = p
        precedente, ecran = ecran, ecran.copy()
        ecrit = np.zeros((RANGS, COLS), bool)
        rep = dict(comptes=[], places=[[], [], [], [], []])
        for groupe in range(5):
            rep['comptes'].append(p)
            nb = lire()[0]
            if nb > (923 if groupe == 0 else 3600):
                raise Refus(f'image {k}, groupe {groupe} : {nb} éléments')
            for _ in range(nb):
                rep['places'][groupe].append(p)
                place = lire()[0]
                bloc, lg = place >> 4, (place & 15) + 1
                if groupe < 3 and place & 15:
                    raise Refus(f'image {k} : longueur non nulle pour un bloc seul')
                if bloc >= COLS * RANGS:
                    raise Refus(f'image {k} : bloc {bloc} hors de l\'image')
                rg, co = divmod(bloc, COLS)
                if co + lg > COLS:
                    raise Refus(f'image {k} : suite qui change de rangée')
                if ecrit[rg, co:co + lg].any():
                    raise Refus(f'image {k} : bloc ({rg}, {co}) écrit deux fois')
                ecrit[rg, co:co + lg] = True
                y, x = 8 * rg, 8 * co
                if groupe == 0:
                    ecran[y:y + 8, x:x + 8] = np.array(lire(64), np.uint16).reshape(8, 8)
                elif groupe == 1:
                    c0, c1, *mq = lire(6)
                    masque = np.concatenate([bits(v, 16) for v in mq]).reshape(8, 8)
                    ecran[y:y + 8, x:x + 8] = np.where(masque, c1, c0)
                elif groupe == 2:
                    for dy, dx in ((0, 0), (0, 4), (4, 0), (4, 4)):
                        c0, c1, mq = lire(3)
                        ecran[y + dy:y + dy + 4, x + dx:x + dx + 4] = np.where(bits(mq, 16).reshape(4, 4), c1, c0)
                elif groupe == 3:
                    ecran[y:y + 8, x:x + 8 * lg] = lire()[0]
                else:
                    v = lire()[0]
                    dy, dx = ((v >> 8) ^ 128) - 128, ((v & 255) ^ 128) - 128
                    sy, sx = y + dy, x + dx
                    if sy < 0 or sx < 0 or sy + 8 > H or sx + 8 * lg > L:
                        raise Refus(f'image {k} : source déplacée hors de l\'image ({sx}, {sy})')
                    ecran[y:y + 8, x:x + 8 * lg] = precedente[sy:sy + 8, sx:sx + 8 * lg]
        if p - debut + ns + 1 > 110000:
            raise Refus(f'image {k} : enregistrement trop grand')
        images.append(ecran)
        mots.append(p - debut)
        reperes.append(rep)
    reste = m[p:]
    if len(reste) * 2 >= 512 or any(reste):
        raise Refus(f'après la dernière image : {2 * len(reste)} octets dont {sum(map(bool, reste))} mots non nuls')
    return dict(fps=fps, n=n, drapeaux=drapeaux, images=images, sons=sons, mots=mots, reperes=reperes, fin=p)


def refuse(donnees):
    try:
        decoder(donnees)
    except Refus as e:
        return str(e)
    return ''


def changer(donnees, pos, valeur):
    b = bytearray(donnees)
    b[2 * pos:2 * pos + 2] = int(valeur & 0xFFFF).to_bytes(2, 'big')
    return bytes(b)


def mot(donnees, pos):
    return int.from_bytes(donnees[2 * pos:2 * pos + 2], 'big')


def auto_test():
    """Un IMV3 écrit à la main, avec les cinq groupes : le décodeur rend les bons pixels et refuse les copies abîmées."""
    tete = [0x494D, 0x5633, 1, L, H, 24, 15750, 2, 0, 1] + [0] * 246
    R, V, B = 0xF800, 0x07E0, 0x001F
    a = [1, 0x8090,
         1, 0 << 4] + list(range(64)) + [1, 1 << 4, R, V, 0x8000, 0, 0, 0x0001] + \
        [1, 2 << 4] + [R, V, 0x8000, V, B, 0x0001, B, R, 0, R, B, 0xFFFF] + \
        [1, 80 << 4 | 2, B] + [0]
    b = [0, 0, 0, 0, 0, 1, 160 << 4 | 1, (-8 & 255) << 8 | (8 & 255)]          # rangée 2, colonnes 0-1 : 8 plus haut, 8 à droite
    mots = tete + a + b
    mots += [0] * (-len(mots) % 256)
    d = np.array(mots, '>u2').tobytes()
    try:
        r = decoder(d)
        i0, i1 = r['images']
        bon = ((i0[0:8, 0:8] == np.arange(64).reshape(8, 8)).all()
               and i0[0, 8] == V and i0[0, 9] == R and i0[7, 15] == V and i0[7, 14] == R
               and i0[0, 16] == V and i0[0, 17] == R and i0[3, 23] == B and i0[3, 22] == V and i0[4, 16] == B and i0[7, 20] == B
               and (i0[8:16, 0:24] == B).all() and i0[8, 24] == 0
               and (i1[16:24, 0:16] == i0[8:16, 8:24]).all() and (i1[0:16] == i0[0:16]).all()
               and r['sons'] == [b'\x80\x90', b''])
    except Refus as e:
        bon = False
        print(e)
    ok(bon, 'décodeur : fichier écrit à la main (bruts, 2 couleurs, 4 x 2 couleurs, unies, déplacées)')
    rep = r['reperes']
    for nom, copie in (
            ('une place hors de l\'image', changer(d, rep[0]['places'][3][0], 3600 << 4)),
            ('un bloc écrit deux fois', changer(d, rep[0]['places'][1][0], 0)),
            ('une suite qui change de rangée', changer(d, rep[0]['places'][3][0], (80 + 79) << 4 | 2)),
            ('un compte augmenté', changer(d, rep[0]['comptes'][1], 2)),
            ('un compte de blocs bruts trop grand', changer(d, rep[0]['comptes'][0], 924)),
            ('une source déplacée hors de l\'image', changer(d, rep[1]['places'][4][0] + 1, (-24 & 255) << 8)),
            ('un bourrage non nul', changer(d, len(d) // 2 - 1, 1)),
            ('un fichier coupé', d[:512])):
        e = refuse(copie)
        ok(e, f'décodeur : refuse {nom}', e)


# -------------------------------------------------------------------------------------------------------------------- moteur

class Appli:
    def __init__(self, dossier_tmp):
        env = {'PATH': '/usr/bin:/bin:/usr/sbin:/sbin', 'HOME': os.environ.get('HOME', '/'), 'TMPDIR': dossier_tmp}
        self.p = subprocess.Popen([sys.executable, MOTEUR], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env)
        self.lignes, self.tout, self.n = queue.Queue(), [], 0
        threading.Thread(target=self._lire, daemon=True).start()
        self.pret = self.lignes.get(timeout=30)

    def _lire(self):
        for l in self.p.stdout:
            self.lignes.put(json.loads(l))

    def envoyer(self, cmd, **k):
        self.n += 1
        self.p.stdin.write(json.dumps({'id': self.n, 'cmd': cmd, **k}).encode() + b'\n')
        self.p.stdin.flush()
        return self.n

    def recevoir(self, test, delai=90):
        fin = time.monotonic() + delai
        while True:
            for r in self.tout:
                if test(r):
                    return r
            self.tout.append(self.lignes.get(timeout=max(0.01, fin - time.monotonic())))

    def finale(self, i):
        return self.recevoir(lambda r: r.get('id') == i and r['type'] in FINALES)

    def faire(self, cmd, **k):
        return self.finale(self.envoyer(cmd, **k))


def ff(nom, *args):
    p = os.path.join(tmp, nom)
    subprocess.run([FFMPEG, '-v', 'error', '-y', *args, p], check=True)
    return p


def lavfi(nom, image, duree, son=None, *suite):
    a = ['-f', 'lavfi', '-i', image] + (['-f', 'lavfi', '-i', son] if son else [])
    return ff(nom, *a, '-t', str(duree), '-pix_fmt', 'yuv420p', '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '12', *suite)


def brut_video(p, vf, w, h):
    r = subprocess.run([FFMPEG, '-v', 'error', '-i', p, '-vf', vf, '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-'], capture_output=True, check=True).stdout
    return np.frombuffer(r, np.uint8).reshape(-1, h, w, 3)


def ecart(a, b):
    return float(np.abs(a.astype(np.int16) - b.astype(np.int16)).mean())


def png(r):
    return np.asarray(Image.open(io.BytesIO(base64.b64decode(r['png']))).convert('RGB'))


def octets(p):
    with open(p, 'rb') as f:
        return f.read()


def convertir(source, nom, **options):
    """-> (réponse, octets, fichier décodé ou None). Une erreur du moteur ou du décodeur lève une exception."""
    r = a.faire('convertir', fichier=source, sortie=S(nom), ecraser=True, options=options)
    if r['type'] != 'fini':
        raise RuntimeError(f'conversion {nom} {options} : {r}')
    d = octets(S(nom))
    return r, d, decoder(d) if d[:4] == b'IMV3' else None


def son_de(d):
    return np.frombuffer(b''.join(d['sons']), np.uint8).astype(float) - 128


def numero(img):
    """Numéro écrit en binaire par 8 carrés de 64 x 64 (poids fort à gauche), au milieu de l'image."""
    return sum((1 << (7 - b)) for b in range(8) if img[150:210, 40 + 72 * b + 10:40 + 72 * b + 54].mean() > 128)


def video_numerotee(nom, n, fps):
    p = os.path.join(tmp, nom)
    q = subprocess.Popen([FFMPEG, '-v', 'error', '-y', '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-s', f'{L}x{H}', '-r', str(fps), '-i', '-',
                          '-pix_fmt', 'yuv420p', '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '12', p], stdin=subprocess.PIPE)
    for k in range(n):
        img = np.full((H, L, 3), 40, np.uint8)
        for b in range(8):
            img[148:212, 40 + 72 * b:104 + 72 * b] = 255 if k >> (7 - b) & 1 else 0
        q.stdin.write(img.tobytes())
    q.stdin.close()
    assert q.wait() == 0
    return p


def section(f):
    """Une exception dans une partie est un échec : les autres parties continuent."""
    global a
    try:
        f()
    except Exception as e:
        t = traceback.extract_tb(e.__traceback__)[-1]
        ok(False, f'partie « {f.__doc__} » interrompue', f'{type(e).__name__} (ligne {t.lineno}) {str(e)[:400]}')
        if isinstance(e, queue.Empty) or a.p.poll() is not None:
            a.p.kill()
            a = Appli(tmp_moteur)


# --------------------------------------------------------------------------------------------------------------------- cas

def p_analyse():
    """analyse"""
    r = a.faire('analyser', fichier=film)
    o = r.get('options', {})
    ok(o.get('mode') == 'film3' and o.get('fps') == 0, 'analyse : options par défaut mode « film3 », fps 0', (o.get('mode'), o.get('fps')))
    for nom, rate, attendu in (('24', '24', 24), ('25', '25', 25), ('30', '30', 24), ('50', '50', 25), ('60', '60', 24),
                               ('2997', '30000/1001', 24), ('2398', '24000/1001', 24)):
        r = a.faire('analyser', fichier=lavfi(f'r{nom}.mp4', f'testsrc2=size=64x36:rate={rate}', 2))
        ok(r.get('cadence') == attendu, f'analyse : source à {rate} images/s -> cadence {attendu}', r.get('cadence', r))
    for nom, f in (('GIF', gif), ('image', photo)):
        r = a.faire('analyser', fichier=f)
        ok(r['type'] == 'fini' and 'cadence' not in r, f'analyse : pas de cadence pour {nom}', r.get('cadence', ''))


def p_defaut():
    """conversion par défaut"""
    r, d, f = convertir(film, 'ESSAI.IMV')
    ref['defaut'] = (d, f)
    ok(d[:4] == b'IMV3' and f, 'conversion sans option : IMV3 640 x 360, version 1, 15 750, entièrement décodé sans bloc hors image ni en double', len(d))
    ok(f['fps'] == 24, 'en-tête : images/s = cadence (24 pour une source à 30)', f['fps'])
    ok(abs(f['n'] - 96) <= 1, 'en-tête : nombre d\'images = durée x cadence', f['n'])
    ok(r.get('commande') == 'video essai.imv &', 'commande « video essai.imv & »', r.get('commande'))
    ok(r.get('images') == f['n'] and r.get('son') is True and f['drapeaux'] == 1, 'réponse : images et son', (r.get('images'), r.get('son')))
    ok(len(d) - 2 * f['fin'] < 512, 'fin du fichier : bourrage de moins d\'un secteur', len(d) - 2 * f['fin'])
    for nom, cad in (('v25.mp4', 25),):
        src = lavfi(nom, 'testsrc2=size=640x360:rate=25', 2)
        _, _, g = convertir(src, 'V25.IMV')
        ok(g['fps'] == cad and abs(g['n'] - 50) <= 1, 'source à 25 images/s : en-tête 25, 50 images', (g['fps'], g['n']))


def p_abimer():
    """copies abîmées du fichier converti"""
    d, f = ref['defaut']
    rep = f['reperes']
    ok(not refuse(d), 'copie intacte acceptée')
    k, g = next((k, g) for k, x in enumerate(rep) for g in range(5) if x['places'][g])
    pos = rep[k]['places'][g][0]
    e = refuse(changer(d, pos, 3600 << 4 | mot(d, pos) & 15))
    ok(e, 'fichier converti : une place mise hors de l\'image -> refusé', e)
    k, g = next((k, g) for k, x in enumerate(rep) for g in range(5) if len(x['places'][g]) >= 2)
    e = refuse(changer(d, rep[k]['places'][g][1], mot(d, rep[k]['places'][g][0])))
    ok(e, 'fichier converti : une place recopiée sur la suivante -> refusé', e)
    for g in (0, 3):
        pos = rep[10]['comptes'][g]
        e = refuse(changer(d, pos, mot(d, pos) + 1))
        ok(e, f'fichier converti : compte du groupe {g} augmenté de 1 -> refusé', e)
    e = refuse(changer(d, 7, f['n'] - 1))           # une image de plus passerait : le bourrage de zéros se lit comme une image vide
    ok(e, 'fichier converti : une image de moins dans l\'en-tête -> refusé', e)


def p_ressemblance():
    """ressemblance avec la source"""
    d, f = ref['defaut']
    src = brut_video(film, 'fps=24,scale=640:360', L, H)
    vus = [rvb(i) for i in f['images']]
    n = min(len(src), len(vus))
    e = [min(ecart(vus[k], src[j]) for j in (k - 1, k, k + 1) if 0 <= j < n) for k in range(n)]
    ok(np.mean(e) < 8 and max(e) < 15, 'image décodée proche de la source (moyenne < 8, pire < 15)', f'moyenne {np.mean(e):.2f}, pire {max(e):.2f}')
    loin = np.mean([ecart(vus[k], src[k + 15]) for k in range(0, n - 15, 5)])
    ok(loin > 2 * np.mean(e), 'le seuil distingue une image décalée de 15 rangs', f'{loin:.2f}')

    for fps_src, fps in ((30, 24), (25, 25)):
        v = video_numerotee(f'num{fps_src}.mp4', 3 * fps_src, fps_src)
        _, _, g = convertir(v, 'NUM.IMV')
        err = [numero(rvb(i)) - k * fps_src / fps for k, i in enumerate(g['images'])]
        ok(abs(g['n'] - 3 * fps) <= 1 and max(map(abs, err)) <= 1, f'calage dans le temps : {fps_src} -> {fps} images/s, chaque image est la bonne à 1 près',
           f'{g["n"]} images, écarts {min(err):+.2f} à {max(err):+.2f}')

    v = lavfi('43.mp4', 'testsrc2=size=480x360:rate=30', 2)
    _, _, g = convertir(v, 'QUATRE.IMV')
    s43 = brut_video(v, 'fps=24', 480, 360)
    vus = np.array([rvb(i) for i in g['images']])
    bandes = max(int(vus[:, :, :78].max()), int(vus[:, :, 562:].max()))
    ok(bandes <= 16, '4:3 (480 x 360) : bandes noires à gauche et à droite', f'maximum dans les bandes {bandes}')
    e = np.mean([min(ecart(vus[k, :, 80:560], s43[j]) for j in (k - 1, k, k + 1) if 0 <= j < len(s43)) for k in range(min(len(vus), len(s43)))])
    ok(e < 9, '4:3 : image non déformée au milieu (colonnes 80 à 559)', f'écart moyen {e:.2f}')


def p_limites():
    """limites du §5.4"""
    bruit = lavfi('bruit.mp4', 'testsrc2=size=640x360:rate=30,noise=alls=80:allf=t+u', 2)
    agite = lavfi('agite.mp4', 'mandelbrot=size=640x360:rate=30', 2, None, '-vf', 'noise=alls=25:allf=t,hue=H=8*t')
    for fps in (24, 25, 30):
        for nom, src in (('bruit', bruit), ('mandelbrot', agite)):
            _, _, f = convertir(src, 'MAX.IMV', fps=fps)
            lim = 5500 * 30 // fps
            ok(f['fps'] == fps and max(f['mots']) <= lim, f'{nom} à {fps} images/s : au plus {lim} mots par image, son non compris',
               f'maximum {max(f["mots"])}, moyenne {np.mean(f["mots"]):.0f}')
            if nom == 'bruit':
                ok(max(f['mots']) > lim / 2, f'… et ce cas charge bien le format (plus de {lim // 2} mots)', max(f['mots']))


def p_son():
    """son"""
    d, f = ref['defaut']
    s = son_de(f)
    ok(abs(len(s) - 4 * 15750) <= 15750 / 24 + 2, 'son : total des mots = durée (à une image près)', f'{len(s)} échantillons pour {4 * 15750}')
    par_image = [len(x) // 2 for x in f['sons']]
    ok(max(par_image) <= 1024 and min(par_image[:-2]) > 0, 'son : chaque image a du son, 1 024 mots au plus', (min(par_image), max(par_image)))
    z = s[2000:2000 + 31500] - s[2000:2000 + 31500].mean()
    sp = np.abs(np.fft.rfft(z * np.hanning(len(z)))) ** 2
    freqs = np.fft.rfftfreq(len(z), 1 / 15750)
    pic = freqs[sp.argmax()]
    part = sp[np.abs(freqs - pic) < 3].sum() / sp.sum()
    ok(abs(pic - 440) < 2 and part > 0.85, 'son : le sinus décodé est bien à 440 Hz', f'pic {pic:.1f} Hz, {100 * part:.1f} % de l\'énergie')
    r, _, g = convertir(film, 'MUET.IMV', son=False, duree=2)
    ok(g['drapeaux'] == 0 and not any(g['sons']) and r.get('son') is False, 'son=false : drapeau 0, aucun mot de son', (g['drapeaux'], r.get('son')))
    r, _, g = convertir(lavfi('muette.mp4', 'testsrc2=size=640x360:rate=30', 2), 'MUET2.IMV')
    ok(g['drapeaux'] == 0 and not any(g['sons']) and r.get('son') is False, 'vidéo sans son : drapeau 0, aucun mot de son', (g['drapeaux'], r.get('son')))


def p_cadences():
    """cadences demandées"""
    court = lavfi('court.mp4', 'testsrc2=size=640x360:rate=30', 2, 'sine=440')
    for fps in (24, 25, 27, 30):
        r, _, f = convertir(court, 'F.IMV', fps=fps)
        s = len(son_de(f))
        ok(f['fps'] == fps and abs(f['n'] - 2 * fps) <= 1 and abs(s - 31500) <= 15750 / fps + 2, f'fps={fps} en film3 : en-tête, images, son',
           (f['fps'], f['n'], s))
    r = a.faire('convertir', fichier=court, sortie=S('F2.IMV'), options=dict(mode='film', fps=27))
    ok(r['type'] == 'fini' and abs(r.get('images', 0) - 54) <= 1, 'fps=27 en mode « film » : accepté', r.get('images', r))
    for mode in ('film3', 'film'):
        for fps in (23, 31, 10, 60):
            r = a.faire('convertir', fichier=court, sortie=S('REFUS.IMV'), options=dict(mode=mode, fps=fps))
            ok(r['type'] == 'erreur' and r.get('code') == 'demande' and '24 à 30' in r.get('message', ''), f'fps={fps} en mode « {mode} » : refusé (demande, « 24 à 30 »)',
               r.get('message', r['type']))
    ok(not os.path.exists(S('REFUS.IMV')), 'cadence refusée : aucun fichier écrit')
    for mode in ('pixel', 'nb'):
        for fps, n in ((10, 20), (0, 60)):
            r = a.faire('convertir', fichier=court, sortie=S(f'{mode}{fps}.IMV'), options=dict(mode=mode, fps=fps))
            ok(r['type'] == 'fini' and abs(r.get('images', 0) - n) <= 1, f'mode « {mode} », fps={fps} : accepté, {n} images', r.get('images', r))


def p_anciens():
    """anciens formats"""
    for mode, magie, cmd, nom in (('film', b'IMV2', 'run film.imx anc2.imv', 'ANC2.IMV'), ('pixel', b'IMV1', 'run play.imx anc1.imv', 'ANC1.IMV')):
        r, d, _ = convertir(film, nom, mode=mode, duree=1)
        ok(d[:4] == magie and r.get('commande') == cmd and abs(r.get('images', 0) - 30) <= 1, f'mode « {mode} » : {magie.decode()}, « {cmd} », 30 images/s',
           (d[:4], r.get('commande'), r.get('images')))


def p_apercu():
    """aperçu"""
    fixe = lavfi('fixe.mp4', 'smptebars=size=640x360:rate=30', 1)
    _, _, f = convertir(fixe, 'FIXE.IMV')
    r = a.faire('apercu', fichier=fixe, temps=0.5)
    v = png(r)
    e = ecart(v, rvb(f['images'][12])) if v.shape == (H, L, 3) else None
    ok(e is not None and e < 2, 'aperçu par défaut : PNG 640 x 360, proche de l\'image du fichier (mire fixe)', f'{v.shape}, écart {e}')
    d, f = ref['defaut']
    r = a.faire('apercu', fichier=film, temps=2.0)
    v = png(r)
    e = min(ecart(v, rvb(f['images'][k])) for k in range(45, 52))
    ok(v.shape == (H, L, 3) and e < 8, 'aperçu à 2 s d\'une vidéo animée : proche de l\'image 48 (à ± 3)', f'écart {e:.2f}')
    r = a.faire('apercu', fichier=fixe, temps=0.5, options=dict(mode='film'))
    v = png(r)
    ok(v.shape == (180, 320, 3), 'aperçu en mode « film » : 320 x 180', v.shape)


def sonde(p):
    r = subprocess.run([FFPROBE, '-v', 'error', '-show_streams', '-show_format', '-of', 'json', p], capture_output=True, check=True).stdout
    j = json.loads(r)
    v = next(s for s in j['streams'] if s['codec_type'] == 'video')
    n, q = map(int, v['r_frame_rate'].split('/'))
    return v['width'], v['height'], n / q, float(j['format']['duration']), any(s['codec_type'] == 'audio' for s in j['streams'])


def p_extrait():
    """extrait"""
    d, f = ref['defaut']
    for opt, cad in ((dict(), 24), (dict(fps=30), 30)):
        r = a.faire('extrait', fichier=film, temps=1, secondes=2, options=opt)
        if r['type'] != 'fini':
            ok(False, f'extrait à {cad} images/s', r)
            continue
        w, h, fps, duree, son = sonde(r['video'])
        ok(r['video'].endswith('.mov') and (w, h) == (1280, 720) and abs(duree - 2) < 0.15 and son and abs(fps - cad) < 0.01,
           f'extrait à {cad} images/s : .mov 1280 x 720, 2 s, avec son, à la cadence', (w, h, fps, duree, son))
        if cad == 24:
            vus = brut_video(r['video'], 'scale=640:360:flags=area', L, H)
            e = np.mean([ecart(vus[k], rvb(f['images'][24 + k])) for k in range(min(len(vus), 48))])
            ok(abs(len(vus) - 48) <= 1 and e < 8, 'extrait = images 24 à 71 du fichier (aux blocs près)', f'{len(vus)} images, écart {e:.2f}')
    muette = lavfi('muette4.mp4', 'testsrc2=size=640x360:rate=25', 4)
    r = a.faire('extrait', fichier=muette, temps=1, secondes=2)
    w, h, fps, duree, son = sonde(r['video'])
    ok((w, h) == (1280, 720) and abs(duree - 2) < 0.15 and abs(fps - 25) < 0.01, 'extrait d\'une vidéo à 25 sans son : 1280 x 720, 2 s, 25 images/s', (w, h, fps, duree, son))


def p_options():
    """réglages"""
    v = video_numerotee('num.mp4', 150, 30)
    _, _, f = convertir(v, 'COUPE.IMV', debut=1.3, duree=2)
    err = [numero(rvb(i)) - (1.3 + k / 24) * 30 for k, i in enumerate(f['images'])]
    ok(abs(f['n'] - 48) <= 1, 'duree=2 : 48 images', f['n'])
    ok(max(map(abs, err)) <= 1.5, 'debut=1.3 : commence à l\'image 39 de la source et suit', f'écarts {min(err):+.2f} à {max(err):+.2f}')

    # teintes moyennes (64 à 192) : sur testsrc2 tel quel, déjà saturé, un contraste plus fort ne peut que rogner
    src = lavfi('teintes.mp4', 'testsrc2=size=640x360:rate=30,format=rgb24,lutrgb=r=64+val/2:g=64+val/2:b=64+val/2', 1)

    def rendu(**o):
        _, _, g = convertir(src, 'REG.IMV', **o)
        return rvb(g['images'][12]).astype(float)

    base = rendu()
    chroma = lambda x: (x.max(-1) - x.min(-1)).mean()
    c_plus, c_moins = rendu(contraste=1.5), rendu(contraste=0.6)
    y = lambda x: (x @ np.array([.299, .587, .114])).std()          # la luminance seule : la couleur ne bouge pas avec le contraste
    ok(y(c_plus) > 1.3 * y(base) and y(c_moins) < 0.75 * y(base), 'contraste : l\'écart type de la luminance monte à 1,5 et descend à 0,6',
       f'{y(c_moins):.1f} < {y(base):.1f} < {y(c_plus):.1f}')
    gris, vif = rendu(saturation=0), rendu(saturation=1.6)
    ok(chroma(gris) < 8 and vif.std(axis=-1).mean() > base.std(axis=-1).mean() + 0.5, 'saturation : 0 donne du gris, 1,6 des couleurs plus vives',
       f'{chroma(gris):.1f}, {chroma(base):.1f}, {chroma(vif):.1f}')
    # le sens du gamma n'est pas fixé par le contrat : le même que celui du mode « film »
    g6 = rendu(gamma=0.6)
    ref0 = png(a.faire('apercu', fichier=src, temps=0.5, options=dict(mode='film'))).astype(float)
    ref6 = png(a.faire('apercu', fichier=src, temps=0.5, options=dict(mode='film', gamma=0.6))).astype(float)
    d3, d2 = g6.mean() - base.mean(), ref6.mean() - ref0.mean()
    ok(abs(d3) > 5 and d3 * d2 > 0, 'gamma=0,6 : change la luminosité, dans le même sens qu\'en mode « film »', f'film3 {d3:+.1f}, film {d2:+.1f}')


def p_copie():
    """copie sur la carte"""
    d, _ = ref['defaut']
    open(S('ESSAI.IMV'), 'wb').write(d)
    for nom, lecteur in (('ESSAI.IMV', None), ('ANC2.IMV', 'FILM.IMX'), ('ANC1.IMV', 'PLAY.IMX')):
        carte = S('carte_' + nom[:-4])
        os.mkdir(carte)
        r = a.faire('copier', fichier=S(nom), dossier=carte)
        attendu = sorted([nom] + ([lecteur] if lecteur else []))
        ok(r['type'] == 'fini' and 'lecteur' in r and r['lecteur'] == lecteur and sorted(os.listdir(carte)) == attendu
           and octets(os.path.join(carte, nom)) == octets(S(nom)),
           f'copie de {nom} : {", ".join(attendu)}, octet pour octet, lecteur {lecteur or "null"}', (r.get('lecteur', r), sorted(os.listdir(carte))))


def p_annulation():
    """annulation et répétition"""
    long = lavfi('long.mp4', 'testsrc2=size=640x360:rate=30', 40, 'sine=440')
    sortie = S('annul')
    os.mkdir(sortie)
    i = a.envoyer('convertir', fichier=long, sortie=os.path.join(sortie, 'LONG.IMV'))
    a.recevoir(lambda r: r.get('id') == i and (r.get('etape') == 'conversion' and r.get('fait', 0) > 10 or r['type'] in FINALES))
    t0 = time.monotonic()
    a.faire('annuler', cible=i)
    r = a.finale(i)
    t = time.monotonic() - t0
    ok(r['type'] == 'annule' and t < 2, 'annuler pendant une conversion film3 : « annule » en moins de 2 s', f'{r["type"]}, {t:.2f} s')
    time.sleep(0.3)
    ok(not os.listdir(sortie) and not [n for n in os.listdir(tmp) if n.endswith(('.part', '.tmp'))], 'annulation : ni fichier ni .part', os.listdir(sortie))
    _, d1, _ = convertir(film, 'DEUX1.IMV')
    _, d2, _ = convertir(film, 'DEUX2.IMV')
    ok(d1 == d2 == ref['defaut'][0], 'deux conversions de suite (et la première du banc) : octets identiques')


with tempfile.TemporaryDirectory() as tmp:
    tmp = os.path.realpath(tmp)
    S = lambda n: os.path.join(tmp, n)
    tmp_moteur = S('tmp_moteur')
    os.mkdir(tmp_moteur)
    ref = {}
    t_debut = time.monotonic()
    auto_test()
    film = lavfi('film.mp4', 'testsrc2=size=640x360:rate=30', 4, 'sine=440:sample_rate=48000')
    gif = ff('anim.gif', '-f', 'lavfi', '-i', 'testsrc2=size=320x240:rate=10', '-t', '1')
    photo = S('photo.png')
    Image.new('RGB', (640, 360), (200, 80, 30)).save(photo)
    a = Appli(tmp_moteur)
    ok(a.pret.get('type') == 'pret' and a.pret.get('ffmpeg'), 'démarrage du moteur', a.pret.get('ffmpeg'))
    for partie in (p_analyse, p_defaut, p_abimer, p_ressemblance, p_limites, p_son, p_cadences, p_anciens, p_apercu, p_extrait,
                   p_options, p_copie, p_annulation):
        section(partie)
    internes = [r.get('message') for r in a.tout if r.get('code') == 'interne']
    ok(not internes, 'aucune erreur interne', internes or '')
    a.p.stdin.close()
    try:
        a.p.wait(timeout=20)
    except subprocess.TimeoutExpired:
        a.p.kill()
    ok(not os.listdir(tmp_moteur), 'à la fermeture : aucun fichier temporaire laissé par le moteur', os.listdir(tmp_moteur))
    print(f'durée : {time.monotonic() - t_debut:.0f} s')

print(f'echecs : {echecs}')
sys.exit(echecs != 0)
