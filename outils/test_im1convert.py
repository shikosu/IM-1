#!/usr/bin/env python3
"""test_im1convert.py : joue le rôle de l'appli face au moteur outils/im1convert.py (étape 2 d'IM-1 Convert).

  - les fichiers produits sont identiques à ceux des outils en ligne de commande ;
  - l'aperçu est l'image que l'on retrouve dans le fichier converti ;
  - ffmpeg n'avale pas les ordres, et il est trouvé même avec le PATH réduit d'une appli lancée depuis le Dock ;
  - annulation, aperçus en rafale, erreurs, appli fermée en pleine conversion : une seule réponse finale par ordre, rien ne traîne.
Usage : python3 outils/test_im1convert.py      (dernière ligne : « echecs : 0 »)
"""
import base64, io, json, os, pty, queue, subprocess, sys, tempfile, threading, time
ICI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, ICI)
import numpy as np
from PIL import Image
import mkfilm, mkfilm3
import im1send, mkanim, mkgfximg, mkgif, mkimv, mkimx
from test_im1send import FakeMonitor

CUBE = os.path.join(os.path.dirname(ICI), 'exemples', 'cube.asm')
FINALES = ('fini', 'erreur', 'annule')
echecs = 0


def ok(cond, nom, detail=''):
    global echecs
    echecs += not cond
    print(('ok    ' if cond else 'ECHEC ') + nom + (f' : {detail}' if detail != '' else ''), flush=True)


class Appli:
    """Lance le moteur et range ses réponses par id."""

    def __init__(self):
        env = {'PATH': '/usr/bin:/bin:/usr/sbin:/sbin', 'HOME': os.environ.get('HOME', '/'), 'TMPDIR': tempfile.gettempdir()}      # celui d'une appli du Dock
        self.p = subprocess.Popen([sys.executable, os.path.join(ICI, 'im1convert.py')], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env)
        self.lignes, self.tout, self.n = queue.Queue(), [], 0
        threading.Thread(target=self._lire, daemon=True).start()
        self.pret = self.lignes.get(timeout=30)

    def _lire(self):
        for l in self.p.stdout:
            self.lignes.put(json.loads(l))

    def brut(self, texte):
        self.p.stdin.write(texte.encode() + b'\n')
        self.p.stdin.flush()

    def envoyer(self, cmd, **k):
        self.n += 1
        self.brut(json.dumps({'id': self.n, 'cmd': cmd, **k}))
        return self.n

    def recevoir(self, test, delai=60):
        fin = time.monotonic() + delai
        while True:
            for r in self.tout:
                if test(r):
                    return r
            self.tout.append(self.lignes.get(timeout=max(0.01, fin - time.monotonic())))

    def finale(self, id_):
        return self.recevoir(lambda r: r.get('id') == id_ and r['type'] in FINALES)

    def faire(self, cmd, **k):
        return self.finale(self.envoyer(cmd, **k))

    def de(self, id_, type_):
        return [r for r in self.tout if r.get('id') == id_ and r['type'] == type_]


class FauxIM1(FakeMonitor):
    """Le faux moniteur de test_im1send.py, plus l'utilitaire d'écriture SD et un programme qui ne rend pas la main."""
    sd = 'SD : CUBE.IMX ecrit (2522 octets)'
    boucle = False

    def on_line(self, line):
        s = line.strip().upper()
        if self.mode != 'e' and s == 'G %04X' % im1send.HELPER_ADDR:
            self.ran.append(im1send.HELPER_ADDR)
            self.out(self.sd.encode() + b'\r\n> ')
        elif self.mode != 'e' and s.startswith('G ') and self.boucle:
            self.ran.append(int(s[2:], 16))
        else:
            super().on_line(line)


def faux_im1(**k):
    """-> (chemin du port, faux IM-1). Aucun test ne touche aux vrais ports : « port » est toujours donné."""
    maitre, esclave = pty.openpty()
    m = FauxIM1(maitre, out_delay=0.00002)
    for n, v in k.items():
        setattr(m, n, v)
    m.start()
    return os.ttyname(esclave), m


def image(r):
    return np.asarray(Image.open(io.BytesIO(base64.b64decode(r['png']))).convert('RGB'))


def ff(nom, *args):
    p = os.path.join(tmp, nom)
    subprocess.run([mkimv.ffmpeg_path(), '-v', 'error', '-y', *args, p], check=True)
    return p


def octets(p):
    return open(p, 'rb').read()


def restes():
    return [n for n in os.listdir(tmp) if n.endswith(('.tmp', '.part'))]


with tempfile.TemporaryDirectory() as tmp:
    tmp = os.path.realpath(tmp)
    S = lambda n: os.path.join(tmp, n)
    film = ff('Été à la mer.mp4', '-f', 'lavfi', '-i', 'testsrc2=size=640x360:rate=30', '-f', 'lavfi', '-i', 'sine=440', '-t', '4', '-pix_fmt', 'yuv420p')
    long = ff('long.mp4', '-f', 'lavfi', '-i', 'testsrc2=size=640x360:rate=30', '-t', '60', '-pix_fmt', 'yuv420p')
    fixe = ff('fixe.mp4', '-f', 'lavfi', '-i', 'smptebars=size=256x144:rate=30', '-t', '1', '-pix_fmt', 'yuv420p')
    gif = ff('anim.gif', '-f', 'lavfi', '-i', 'testsrc2=size=320x240:rate=10', '-t', '2')
    son = ff('son.mp3', '-f', 'lavfi', '-i', 'sine=440', '-t', '1')
    rng = np.random.default_rng(1)
    Image.fromarray(rng.integers(0, 256, (90, 160, 3), np.uint8)).resize((1600, 900)).save(S('テイカー.png'))
    ex = Image.Exif(); ex[0x0112] = 6                                    # « tourner de 90° » : photo prise debout
    couchee = np.zeros((300, 400, 3), np.uint8); couchee[:, :200] = 255   # moitié gauche blanche
    Image.fromarray(couchee).save(S('photo.jpg'), exif=ex, quality=95)
    open(S('notes.txt'), 'w').write('bonjour, ceci est un texte\n' * 50)
    open(S('faux.asm'), 'w').write('.org 0x1100\nBIDULE R1, R2\n')

    mort = subprocess.Popen(['true'])
    mort.wait()
    reste = tempfile.mkdtemp(prefix=f'im1convert-{mort.pid}-')           # laissé par un moteur tué de force
    avant_tmp = os.listdir(tempfile.gettempdir())
    a = Appli()
    ok(not os.path.exists(reste), "restes d'un moteur tué : effacés au démarrage")
    ok(a.pret['type'] == 'pret' and a.pret['ffmpeg'], 'démarrage, ffmpeg trouvé avec le PATH du Dock', a.pret['ffmpeg'])

    # --- analyse
    r = a.faire('analyser', fichier=film)
    ok((r['genre'], r['largeur'], r['hauteur'], r['fps'], r['son'], r['nom']) == ('video', 640, 360, 30, True, 'ETEALAME.IMV')
       and abs(r['duree'] - 4) < 0.1, 'analyse : vidéo', r['nom'])
    r = a.faire('analyser', fichier=gif)
    ok((r['genre'], r['images'], r['duree'], r['nom']) == ('gif', 20, 2.0, 'ANIM.IMA'), 'analyse : GIF')
    r = a.faire('analyser', fichier=S('テイカー.png'))
    ok((r['genre'], r['nom']) == ('image', 'IMAGE.F16'), 'analyse : image, nom sans lettre latine', r['nom'])
    r = a.faire('analyser', fichier=S('photo.jpg'))
    ok((r['largeur'], r['hauteur']) == (300, 400), 'analyse : photo prise debout')
    ok(a.faire('analyser', fichier=CUBE)['nom'] == 'CUBE.IMX', 'analyse : programme')
    for n, mot in (('son.mp3', 'son seul'), ('notes.txt', 'ni une vidéo'), ('absent.mp4', 'introuvable')):
        r = a.faire('analyser', fichier=S(n))
        ok(r['type'] == 'erreur' and r['code'] == 'fichier' and mot in r['message'], f'analyse : {n} refusé')

    # --- conversion : mêmes octets que les outils
    r = a.faire('convertir', fichier=film, sortie=S('N3.IMV'))           # par défaut : 640 x 360 en 65 536 couleurs, 24 images/s
    mkfilm3.convertir(film, S('REF.IMV'))
    ok(r['type'] == 'fini' and octets(S('N3.IMV')) == octets(S('REF.IMV')) and r['images'] == 96 and r['commande'] == 'video n3.imv &', '640 x 360 = mkfilm3.py', r)
    i = a.envoyer('convertir', fichier=film, sortie=S('N.IMV'), options=dict(mode='film'))         # 320 x 180
    r = a.finale(i)
    mkfilm.ecrire(S('REF.IMV'), mkfilm.images_video(film), mkimv.audio_samples(film, None, None))
    ok(r['type'] == 'fini' and octets(S('N.IMV')) == octets(S('REF.IMV')) and r['images'] == 120 and r['son'], '65 536 couleurs = mkfilm.py', r)
    ok(r['commande'] == 'run film.imx n.imv', '65 536 couleurs : le bon lecteur', r['commande'])
    p = a.de(i, 'progres')
    ok({x['etape'] for x in p} == {'conversion'} and (p[-1]['fait'], p[-1]['total']) == (120, 120), '65 536 couleurs : progression')
    r = a.faire('convertir', fichier=film, sortie=S('N.IMV'), ecraser=True, options=dict(mode='film', fps=24, debut=1.3, duree=2, contraste=1.3, gamma=0.8, saturation=1.2, clair=True, gain=-3))
    mkfilm.ecrire(S('REF.IMV'), mkfilm.images_video(film, 1.3, 2, 24, 1.3, 0.8, 1.2), mkimv.audio_samples(film, 1.3, 2, True, -3.0, 200, True), 24)
    ok(octets(S('N.IMV')) == octets(S('REF.IMV')) and r['images'] == 48, '65 536 couleurs avec réglages = mkfilm.py', r)
    r = a.faire('convertir', fichier=film, sortie=S('N.IMV'), ecraser=True, options=dict(mode='film', son=False))
    ok(not r['son'] and next(mkfilm.lire(S('N.IMV')))[9] == 0, '65 536 couleurs sans le son')
    os.remove(S('N.IMV'))
    ok(a.faire('apercu', fichier=film, options=dict(mode='film', fps=15)).get('code') == 'demande' and a.faire('apercu', fichier=film, options=dict(fps=15, mode='nb'))['type'] == 'fini',
       '65 536 couleurs : 24 à 30 images par seconde seulement')
    def fifo_son(fps):
        """Remplissage extrême de la FIFO de son (mots) : la tranche k + 2 arrive juste après l'affichage de l'image k (film.asm)."""
        noir = np.zeros((mkfilm.HP, mkfilm.W, 3), np.float32)
        st = [s['son'] for s in mkfilm.ecrire(S('SON.IMV'), (noir for _ in range(3 * fps)), bytes(3 * 15750), fps)]
        reste = [sum(st[:k + 2]) - 60 * k // fps / 60 * 15750 / 2 for k in range(len(st) - 2)]
        return max(r + n for r, n in zip(reste, st[2:])), min(reste)
    ok(all(h <= 1024 and b > 100 for h, b in map(fifo_son, range(24, 31))), '65 536 couleurs : la FIFO de son ne déborde ni ne se vide, de 24 à 30 images/s')
    garde, mkfilm.RETRAIT = mkfilm.RETRAIT, 0
    ok(fifo_son(24)[0] > 1024 and fifo_son(25)[0] > 1024, '… et ce test voit bien le débordement sans la correction')
    mkfilm.RETRAIT = garde
    i = a.envoyer('convertir', fichier=film, sortie=S('A.IMV'), options=dict(mode='pixel'))
    r = a.finale(i)
    mkimv.build(film, S('REF.IMV'), quiet=True, couleur_pixel=True, palette_auto=True, double_tampon=True, stabilite_pixel=0)
    ok(r['type'] == 'fini' and octets(S('A.IMV')) == octets(S('REF.IMV')), 'vidéo = mkimv.py', r)
    p = a.de(i, 'progres')
    ok({x['etape'] for x in p} == {'palette', 'conversion'} and (p[-1]['fait'], p[-1]['total']) == (120, 120), 'progression : palette puis images')
    ok(r['commande'] == 'run play.imx a.imv', 'commande à taper', r['commande'])
    for k, o in enumerate((dict(contraste=1.3, saturation=1.2), dict(debut=1.3, duree=2.2), dict(gamma=0.8, debut=2))):
        a.faire('convertir', fichier=film, sortie=S(f'P{k}.IMV'), options=dict(o, mode='pixel'))
        mkimv.build(film, S('REF.IMV'), quiet=True, couleur_pixel=True, palette_auto=True, double_tampon=True, stabilite_pixel=0, **o)
        ok(octets(S(f'P{k}.IMV')) == octets(S('REF.IMV')), f'vidéo {o} = mkimv.py')
    opt = dict(mode='case', simplicite=1, fps=15, debut=1, duree=2, son=False)
    a.faire('convertir', fichier=film, sortie=S('B.IMV'), options=opt)
    mkimv.build(film, S('REF.IMV'), quiet=True, couleur_case=True, simplicite=1.0, fps=15, debut=1, duree=2, son=False)
    ok(octets(S('B.IMV')) == octets(S('REF.IMV')), 'vidéo par case avec réglages = mkimv.py')
    a.faire('convertir', fichier=film, sortie=S('C.IMV'), options=dict(mode='nb', melange='0.5,0.4,0.1', couleurs='1:e', clair=True))
    subprocess.run([sys.executable, os.path.join(ICI, 'mkimv.py'), film, S('REF.IMV'), '--trame', 'bayer', '--melange', '0.5,0.4,0.1', '--couleurs', '1:e', '--clair'], check=True, capture_output=True)
    ok(octets(S('C.IMV')) == octets(S('REF.IMV')), 'vidéo noir et blanc, son clair = mkimv.py')
    a.faire('convertir', fichier=gif, sortie=S('A.IMA'), options=dict(cadrage='entier', definition='16'))
    mkgif.convertir(gif, S('REF.IMA'), cadrage='entier', quiet=True)
    ok(octets(S('A.IMA')) == octets(S('REF.IMA')), 'GIF en 16 couleurs = mkgif.py')
    r = a.faire('convertir', fichier=gif, sortie=S('A2.IMA'), options=dict(cadrage='entier'))
    mkgif.convertir(gif, S('REF2.IMA'), cadrage='entier', definition='auto', quiet=True, verifier=True)
    ok(octets(S('A2.IMA')) == octets(S('REF2.IMA')) and (r['largeur'], r['hauteur'], r['images']) == (640, 360, 20), 'GIF en 65 536 couleurs = mkgif.py')
    # une vidéo convertie comme un GIF
    base = a.faire('analyser', fichier=film)['anim']
    opt = dict(debut=0.5, duree=1.0, fps=12)
    a.faire('convertir', fichier=film, vers='anim', sortie=S('V2.IMA'), options=opt)
    mkgif.convertir(film, S('V2REF.IMA'), cadrage='entier', fond=(0, 0, 0), definition='auto', quiet=True, verifier=True, video=opt)
    d = mkanim.lire(S('V2.IMA'))
    ok(octets(S('V2.IMA')) == octets(S('V2REF.IMA')) and d['scans'] == [5] * 12, 'vidéo -> .IMA en 65 536 couleurs = mkgif.py, durées justes')
    r = a.faire('apercu', fichier=film, vers='anim', options=opt, temps=1.0)
    ok(r['image'] == 6 and (image(r) == mkanim.rvb(d['images'][6])).all(), "aperçu de l'animation en 65 536 couleurs = image du .IMA")
    r = a.faire('apercu', fichier=film, vers='anim', options=opt, temps=1e5)
    ok(r['type'] == 'fini' and 'image' not in r and image(r).shape == (d['h'], d['w'], 3), 'aperçu hors de l\'extrait, en 65 536 couleurs')
    video, opt = opt, dict(opt, definition='16')
    r = a.faire('convertir', fichier=film, vers='anim', sortie=S('V.IMA'), options=opt)
    mkgif.convertir(film, S('VREF.IMA'), cadrage='entier', fond=(0, 0, 0), quiet=True, verifier=True, video=video)
    d = mkgif.lire_ima(S('V.IMA'))
    ok(octets(S('V.IMA')) == octets(S('VREF.IMA')) and d['scans'] == [5] * 12 and r['commande'] == 'run gif.imx v.ima', 'vidéo -> .IMA = mkgif.py, durées justes')
    r = a.faire('apercu', fichier=film, vers='anim', options=opt, temps=1.0)
    ok(r['image'] == 6 and (image(r) == mkgif.rendre_rgb(d['frames'][6], d['palette'])).all(), "aperçu de l'animation = image du .IMA")
    r = a.faire('apercu', fichier=film, vers='anim', options=opt, temps=1e5)
    ok(r['type'] == 'fini' and 'image' not in r, 'aperçu après la fin du film : la dernière image', r.get('message', ''))
    r = a.faire('extrait', fichier=film, vers='anim', options=opt)
    ok(r['type'] == 'fini' and r['secondes'] == 1.0 and not r['son'], "extrait de l'animation : une boucle")
    ok(a.faire('apercu', fichier=gif, vers='anim').get('code') == 'demande' and a.faire('apercu', fichier=film, vers='x').get('code') == 'demande'
       and base['duree'] == 5.0, 'vers : seulement « anim », seulement pour une vidéo')
    a.faire('convertir', fichier=S('テイカー.png'), sortie=S('A.F16'), options=dict(tramage='floyd'))
    ok(octets(S('A.F16')) == mkgfximg.pack(mkgfximg.convert(S('テイカー.png'), tramage='floyd')), 'image = mkgfximg.py')
    r = a.faire('convertir', fichier=CUBE, sortie=S('CUBE.IMX'))
    ok(octets(S('CUBE.IMX')) == mkimx.build(CUBE)[0] and r['commande'] == 'run cube.imx', 'programme = mkimx.py')

    # --- aperçu = ce que contient le fichier converti
    i = a.envoyer('apercu', fichier=film, temps=2, options=dict(mode='nb'))
    r = a.finale(i)
    a.faire('convertir', fichier=film, sortie=S('N.IMV'), options=dict(mode='nb'))
    ecran = [e for e, _ in mkimv.read_imv(S('N.IMV'))[1]][60]
    ok((image(r) == mkimv.render_rgb(ecran, [0x0F0F] * 384)).all(), 'aperçu noir et blanc à 2 s = image 60 du .IMV')
    ok(image(a.de(i, 'original')[0]).shape == (360, 640, 3), "aperçu : l'original est envoyé d'abord")
    for mode in ('film', 'pixel', 'case'):
        o = dict(mode=mode, stabilite_pixel=0, stabilite=0)
        r = a.faire('apercu', fichier=fixe, temps=0.5, options=o)
        a.faire('convertir', fichier=fixe, sortie=S('F.IMV'), options=o, ecraser=True)
        if mode == 'film':
            it = list(mkfilm.lire(S('F.IMV')))
            ecart = np.abs(image(r).astype(int) - mkfilm.rvb(it[16][0])).mean()          # l'aperçu fixe ne montre pas la compression par blocs
            ok(image(r).shape == (180, 320, 3) and ecart < 2, 'aperçu (mode film) = image du .IMV, aux blocs près', f'écart moyen {ecart:.2f} sur 255')
            continue
        hdr, it = mkimv.read_imv(S('F.IMV'), with_attr=True)
        e, _, at = list(it)[15]
        vu = mkimv.render_rgb4(e, mkimv.header_palette(hdr)) if mode == 'pixel' else mkimv.render_rgb(e, at)
        ok((image(r) == vu).all(), f'aperçu (mode {mode}) = image du .IMV')
    r = a.faire('apercu', fichier=film, temps=999)
    ok(r['type'] == 'fini' and 3.4 < r['temps'] <= 4.1, 'aperçu après la fin : dernière image', r.get('temps'))
    r = a.faire('apercu', fichier=gif, temps=1.05, options=dict(cadrage='entier', definition='16'))
    d = mkgif.lire_ima(S('A.IMA'))
    ok(r['image'] == 10 and (image(r) == mkgif.rendre_rgb(d['frames'][10], d['palette'])).all(), 'aperçu du GIF = image du .IMA')
    r = a.faire('apercu', fichier=gif, temps=1.05, options=dict(cadrage='entier'))
    ok(r['image'] == 10 and (image(r) == mkanim.rvb(mkanim.lire(S('A2.IMA'))['images'][10])).all(), 'aperçu du GIF en 65 536 couleurs = image du .IMA')
    r = a.faire('apercu', fichier=S('テイカー.png'), options=dict(tramage='floyd'))
    ok((image(r) == mkgfximg.expand565(mkgfximg.unpack(octets(S('A.F16'))))).all(), 'aperçu de la photo = .F16')
    r = a.faire('apercu', fichier=S('photo.jpg'), options=dict(cadrage='entier'))
    v = image(r)
    ok(v[60, 320].min() > 240 and v[300, 320].max() < 15, 'photo prise debout : remise dans le bon sens')
    r = a.faire('apercu', fichier=CUBE)
    ok(r['adresse'] == 0x1000 and r['mots'] > 1000, 'aperçu du programme : adresse et taille', r['mots'])

    # --- extrait animé : les images et le son du .IMV entier
    def film_en_images(p, w, h):
        # en RVB d'abord, à la taille du film, puis réduit : l'inverse mélangerait les couleurs de pixels voisins
        r = subprocess.run([mkimv.ffmpeg_path(), '-v', 'error', '-i', p, '-vf', f'scale=flags=neighbor+full_chroma_inp,format=rgb24,scale={w}:{h}:flags=area', '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-'],
                           capture_output=True, check=True).stdout
        return np.frombuffer(r, np.uint8).reshape(-1, h, w, 3).astype(int)

    dix = ff('dix.mp4', '-f', 'lavfi', '-i', 'testsrc2=size=640x360:rate=30', '-f', 'lavfi', '-i', 'aevalsrc=0.5*sin(2*PI*(200+60*t)*t)', '-t', '10', '-pix_fmt', 'yuv420p')
    for mode, hauteur in (('pixel', 144), ('case', 192), ('nb', 192)):
        o = dict(mode=mode, couleurs='1:E')
        a.faire('convertir', fichier=dix, sortie=S('X.IMV'), options=o, ecraser=True)
        hdr, it = mkimv.read_imv(S('X.IMV'), with_attr=True)
        entier = list(it)
        i = a.envoyer('extrait', fichier=dix, temps=4, secondes=2, options=o)
        r = a.finale(i)
        vus = film_en_images(r['video'], 256, hauteur)
        pal = mkimv.header_palette(hdr)
        coul = [hdr[10] << 8 | hdr[10]] * 384
        attendus = [mkimv.render_rgb4(e, pal) if mode == 'pixel' else mkimv.render_rgb(e, at or coul) for e, _, at in entier[120:180]]
        ecart = np.abs(vus - np.array(attendus)).max(-1)
        faux = (ecart > 24).mean()                                       # 24 : la compression du film, un cran de palette vaut 17
        ok(len(vus) == 60 and faux < 0.002, f'extrait (mode {mode}) = images 120 à 179 du .IMV entier', f'{100 * faux:.3f} % de pixels différents')
    r1 = subprocess.run([mkimv.ffmpeg_path(), '-v', 'error', '-i', r['video'], '-f', 's16le', '-ar', '15750', '-ac', '1', '-'], capture_output=True).stdout
    son1 = np.frombuffer(r1, np.int16) / 256
    son2 = np.frombuffer(b''.join(np.array(m, '>u2').tobytes() for _, m, _ in entier), np.uint8).astype(int)[4 * 15750:6 * 15750] - 128
    n = min(len(son1), len(son2))
    ok(abs(len(son1) - 31500) < 100 and np.corrcoef(son1[:n], son2[:n])[0, 1] > 0.98, 'extrait : son du bon endroit', f'{len(son1)} échantillons')
    ok({x['etape'] for x in a.de(i, 'progres')} == {'extrait'}, 'extrait : progression')
    a.faire('convertir', fichier=dix, sortie=S('X.IMV'), ecraser=True, options=dict(mode='film'))
    i = a.envoyer('extrait', fichier=dix, temps=4, secondes=2, options=dict(mode='film'))
    r = a.finale(i)
    vus, it = film_en_images(r['video'], 320, 180), list(mkfilm.lire(S('X.IMV')))
    ecart = np.abs(vus - np.array([mkfilm.rvb(e) for e, _ in it[121:181]])).mean()        # pas identique : le choix des blocs dépend du passé
    ok(len(vus) == 60 and ecart < 4 and {x['etape'] for x in a.de(i, 'progres')} == {'extrait'}, 'extrait (mode film) = images 120 à 179 du .IMV entier', f'écart moyen {ecart:.2f} sur 255')
    r = a.faire('extrait', fichier=dix, temps=9.9, secondes=3)
    ok(r['type'] == 'fini' and abs(r['debut'] - 7) < 0.05 and abs(r['secondes'] - 3) < 0.05, 'extrait à la fin : recule', (r['debut'], r['secondes']))
    ancien = r['video']
    r = a.faire('extrait', fichier=gif, options=dict(cadrage='entier'))
    vus, d = film_en_images(r['video'], 640, 360), mkanim.lire(S('A2.IMA'))
    ok(len(vus) == 120 and np.abs(vus[63] - mkanim.rvb(d['images'][10]).astype(int)).mean() < 3, "extrait d'un GIF en 65 536 couleurs", r['secondes'])
    r = a.faire('extrait', fichier=gif, options=dict(cadrage='entier', definition='16'))
    vus = film_en_images(r['video'], 256, 144)
    d = mkgif.lire_ima(S('A.IMA'))
    ok(len(vus) == sum(d['scans']) == 120 and (np.abs(vus[63] - mkgif.rendre_rgb(d['frames'][10], d['palette'])).max(-1) > 24).mean() < 0.002,
       "extrait d'un GIF : une boucle entière", r['secondes'])
    ok(not os.path.exists(ancien), "l'extrait précédent est effacé")
    ok(a.faire('extrait', fichier=CUBE).get('code') == 'demande' and a.faire('extrait', fichier=dix, secondes=99).get('code') == 'demande', 'extrait : demandes refusées')
    i = a.envoyer('extrait', fichier=long, temps=30, secondes=20)
    a.recevoir(lambda r: r.get('id') == i and r.get('etape') == 'extrait')
    a.faire('annuler', cible=i)
    ok(a.finale(i)['type'] == 'annule', 'extrait : annulation')

    # la palette calculée pour l'aperçu sert à la conversion
    a.faire('apercu', fichier=long, temps=1, options=dict(mode='pixel'))
    i = a.envoyer('convertir', fichier=long, sortie=S('L.IMV'), options=dict(mode='pixel'))
    a.recevoir(lambda r: r.get('id') == i and r.get('etape') == 'conversion' and r['fait'] > 20)
    ok(not [x for x in a.de(i, 'progres') if x['etape'] == 'palette'], 'palette calculée une seule fois')
    # --- ordres reçus pendant que ffmpeg tourne, puis annulation
    j = a.envoyer('analyser', fichier=gif)
    t0 = time.monotonic()
    c = a.faire('annuler', cible=i)
    ok(c['trouve'] and a.finale(i)['type'] == 'annule', 'annulation', f'{time.monotonic() - t0:.2f} s')
    ok(a.finale(j)['type'] == 'fini', 'ordre envoyé pendant une conversion : pas perdu')
    ok(not restes() and not os.path.exists(S('L.IMV')), 'annulation : aucun fichier laissé')
    ok(a.faire('annuler', cible=i)['trouve'] is False, 'annuler un ordre déjà fini : sans effet')

    # --- un ordre annulé pendant qu'il attend son tour répond tout de suite, sans attendre l'ordre en cours
    i = a.envoyer('convertir', fichier=long, sortie=S('L.IMV'))
    a.recevoir(lambda r: r.get('id') == i and r.get('etape') == 'conversion')
    j = a.envoyer('convertir', fichier=film, sortie=S('L2.IMV'))
    a.faire('annuler', cible=j)
    ok(a.finale(j)['type'] == 'annule' and not a.de(i, 'fini'), "annulation d'un ordre en attente : immédiate")
    a.faire('annuler', cible=i)
    ok(a.finale(i)['type'] == 'annule' and not restes(), "puis annulation de l'ordre en cours")

    # --- aperçus en rafale
    ids = [a.envoyer('apercu', fichier=film, temps=k / 10) for k in range(30)]
    t0 = time.monotonic()
    fins = [a.finale(k)['type'] for k in ids]
    ok(fins[-1] == 'fini' and fins.count('annule') >= 20 and set(fins) <= {'fini', 'annule'}, "30 aperçus d'un coup : le dernier gagne",
       f'{fins.count("annule")} annulés, {time.monotonic() - t0:.2f} s')

    # --- erreurs
    r = a.faire('convertir', fichier=film, sortie=S('A.IMV'))
    ok(r.get('code') == 'existe', 'fichier déjà là : demande confirmation')
    for n in ('TROPLONGUE.IMV', 'A B.IMV', 'A.MP4', 'É.IMV'):
        ok(a.faire('convertir', fichier=film, sortie=S(n)).get('code') == 'nom', f'nom refusé : {n}')
    ok(a.faire('convertir', fichier=film, sortie=S('absent/A.IMV')).get('code') == 'fichier', 'dossier de sortie absent')
    r = a.faire('convertir', fichier=S('faux.asm'), sortie=S('X.IMX'))
    ok(r.get('code') == 'conversion' and 'BIDULE' in r['message'], "erreur d'assemblage", r.get('message'))
    avant = octets(S('A.IMV'))
    r = a.faire('convertir', fichier=film, sortie=S('A.IMV'), ecraser=True, options=dict(debut=100))
    ok(r.get('code') == 'conversion' and octets(S('A.IMV')) == avant, "conversion ratée : l'ancien fichier reste", r.get('message'))
    for o in (dict(truc=1), dict(fps='30'), dict(fps=-1), dict(mode='zz'), dict(son=1), dict(gain=float('nan')), dict(melange='1,2', mode='nb'), 3):
        r = a.faire('apercu', fichier=film, options=o)
        ok(r.get('code') == 'demande', f'option refusée : {o}')
    for l in ('n’importe quoi', '[1]', '{"id": "x"}', '{"id": 900, "cmd": "danser"}', '{"id": 901, "cmd": ["a"]}'):
        a.tout.clear()
        a.brut(l)
        ok(a.recevoir(lambda r: r['type'] == 'erreur')['code'] == 'demande', f'ligne refusée : {l}')
    ok(a.faire('analyser', fichier=film)['type'] == 'fini', 'toujours vivant après les erreurs')
    ok(not [r for r in a.tout if r.get('code') == 'interne'] and not restes(), 'aucune erreur interne, aucun fichier temporaire')

    # --- copie sur la carte SD (un dossier joue la carte)
    carte = S('carte')
    os.mkdir(carte)
    i = a.envoyer('copier', fichier=S('A.IMV'), dossier=carte)
    r = a.finale(i)
    ok(r['type'] == 'fini' and octets(S('carte/A.IMV')) == octets(S('A.IMV')) and r['lecteur_etat'] == 'copie'
       and sorted(os.listdir(carte)) == ['A.IMV', 'PLAY.IMX'], 'copie sur la carte, avec le lecteur manquant', os.listdir(carte))
    ok({x['etape'] for x in a.de(i, 'progres')} == {'copie', 'relecture'}, 'copie puis relecture')
    ok(a.faire('copier', fichier=S('A.IMV'), dossier=carte).get('code') == 'existe', 'déjà sur la carte : demande confirmation')
    a.faire('convertir', fichier=film, sortie=S('A65K.IMV'), options=dict(mode='film', duree=1))
    os.makedirs(S('carte2'))
    r = a.faire('copier', fichier=S('A65K.IMV'), dossier=S('carte2'))
    ok(r['lecteur'] == 'FILM.IMX' and sorted(os.listdir(S('carte2'))) == ['A65K.IMV', 'FILM.IMX'], 'copie en 65 536 couleurs : avec FILM.IMX', r)
    open(S('carte/PLAY.IMX'), 'wb').write(b'ancien')
    r = a.faire('copier', fichier=S('A.IMV'), dossier=carte, ecraser=True)
    ok(r['lecteur_etat'] == 'different' and octets(S('carte/PLAY.IMX')) == b'ancien', 'lecteur différent : signalé, pas remplacé')
    r = a.faire('copier', fichier=S('CUBE.IMX'), dossier=carte)
    ok(r['type'] == 'fini' and r['lecteur'] is None, 'programme : pas de lecteur')
    ok(a.faire('copier', fichier=S('A.IMV'), dossier=S('partie')).get('code') == 'fichier', 'carte retirée')
    os.chmod(carte, 0o500)
    r = a.faire('copier', fichier=S('A.IMA'), dossier=carte)
    ok(r.get('code') == 'fichier', 'carte où on ne peut pas écrire', r.get('message'))
    os.chmod(carte, 0o700)
    ok(sorted(os.listdir(carte)) == ['A.IMV', 'CUBE.IMX', 'PLAY.IMX'], 'aucun fichier provisoire sur la carte')

    # --- câble (faux moniteur)
    adresse, mots = im1send.load_program(CUBE)
    port, im1 = faux_im1()
    i = a.envoyer('envoyer', fichier=CUBE, port=port)
    r = a.finale(i)
    ok(r['type'] == 'fini' and r['rendu_main'] and im1.ran == [adresse] and im1.dropped == 0
       and all(im1.ram.get(adresse + k) == w for k, w in enumerate(mots)), 'câble : programme envoyé et lancé', r)
    ok({x['etape'] for x in a.de(i, 'progres')} >= {'port', 'envoi', 'lancement'}, "câble : progression")
    port, im1 = faux_im1(boucle=True)
    r = a.faire('envoyer', fichier=CUBE, port=port, sd='CUBE.IMX')
    ok(r['type'] == 'fini' and not r['rendu_main'] and im1.ran == [im1send.HELPER_ADDR, adresse] and r['commande'] == 'run cube.imx',
       'câble : enregistré sur la SD, puis lancé (programme en boucle)')
    port, im1 = faux_im1(sd='SD ERREUR 1001')
    r = a.faire('envoyer', fichier=CUBE, port=port, sd='CUBE.IMX')
    ok(r.get('code') == 'cable' and 'FAT32' in r['message'] and im1.ran == [im1send.HELPER_ADDR], "câble : erreur SD de l'IM-1", r.get('message'))
    port, im1 = faux_im1(out_delay=0.0005)
    i = a.envoyer('envoyer', fichier=CUBE, port=port)
    a.recevoir(lambda r: r.get('id') == i and r.get('etape') == 'envoi' and r['fait'] > 10)
    a.faire('annuler', cible=i)
    ok(a.finale(i)['type'] == 'annule', 'câble : annulation')
    time.sleep(0.3)
    ok(im1.mode == 'cmd' and not im1.ran, "câble : après l'annulation, le moniteur est revenu à son invite")
    maitre, muet = pty.openpty()
    r = a.faire('envoyer', fichier=CUBE, port=os.ttyname(muet))
    ok(r.get('code') == 'cable' and 'S1' in r['message'], 'câble : IM-1 muet', r.get('message'))
    r = a.faire('envoyer', fichier=CUBE, port='/dev/cu.absent')
    ok(r.get('code') == 'cable', 'câble : port absent', r.get('message'))
    ok(a.faire('envoyer', fichier=S('faux.asm'), port='/dev/null').get('code') == 'conversion', "câble : erreur d'assemblage")
    ok(a.faire('envoyer', fichier=gif, port='/dev/null').get('code') == 'demande', 'câble : seulement un .asm')
    ok(not [r for r in a.tout if r.get('code') == 'interne'], 'transferts : aucune erreur interne')

    # --- appli fermée en pleine conversion
    i = a.envoyer('convertir', fichier=long, sortie=S('Z.IMV'))
    a.recevoir(lambda r: r.get('id') == i and r.get('etape') == 'conversion')
    ok([n for n in os.listdir(tempfile.gettempdir()) if n.startswith(f'im1convert-{a.p.pid}-')], 'dossier temporaire présent pendant le travail')
    fils = subprocess.run(['pgrep', '-P', str(a.p.pid)], capture_output=True, text=True).stdout.split()
    t0 = time.monotonic()
    a.p.stdin.close()
    a.p.wait(timeout=20)
    mises = [n for n in os.listdir(tempfile.gettempdir()) if n.startswith('im1convert-') and n not in avant_tmp]
    ok(not mises, 'dossier temporaire du moteur effacé', mises or '')
    vivants = [f for f in fils if subprocess.run(['ps', '-p', f], capture_output=True).returncode == 0]
    ok(fils and not vivants and not restes() and not os.path.exists(S('Z.IMV')), 'appli fermée en pleine conversion : ffmpeg arrêté, rien ne traîne',
       f'{time.monotonic() - t0:.2f} s')

    r = subprocess.run([sys.executable, os.path.join(ICI, 'im1convert.py'), '--attendre'], capture_output=True, text=True,
                       input=json.dumps(dict(id=1, cmd='convertir', fichier=CUBE, sortie=S('W.IMX'))) + '\n')
    ok(json.loads(r.stdout.splitlines()[-1])['type'] == 'fini', '--attendre : finit le travail avant de quitter')

print(f'echecs : {echecs}')
sys.exit(echecs != 0)
