#!/usr/bin/env python3
"""im1convert.py : le moteur de l'appli « IM-1 Convert ». Il reste ouvert et exécute les ordres de l'appli avec les
convertisseurs du projet (mkimv, mkfilm, mkfilm3, mkgif, mkanim, mkgfximg, mkimx), sans refaire leur travail.

Dialogue : une ligne = un objet JSON, dans les deux sens (ordres sur l'entrée standard, réponses sur la sortie standard,
messages de mise au point sur la sortie d'erreur). Fermer l'entrée standard arrête le moteur et ce qu'il est en train de faire.

Au démarrage :  {"type": "pret", "version": 1, "ffmpeg": "/opt/homebrew/bin/ffmpeg" ou null}

Ordres (« id » est choisi par l'appli, il est recopié dans chaque réponse) :
  {"id": 1, "cmd": "analyser", "fichier": "/chemin/film.mp4"}
        -> genre (video, gif, image, asm), nom proposé (8.3), options par défaut du genre, dimensions, durée…
           Vidéo : « cadence » = images par seconde du mode « film3 » quand l'option fps vaut 0 (automatique).
           Une vidéo peut aussi devenir une animation lue en boucle, comme un GIF : ajouter "vers": "anim" aux ordres apercu, convertir
           et extrait. Les options sont alors celles du champ « anim » de cette réponse.
  {"id": 2, "cmd": "apercu", "fichier": …, "options": {…}, "temps": 12.5}        temps en secondes (vidéo, GIF)
        -> d'abord {"type": "original", "png": …}, puis fini avec « png » = l'image telle que l'IM-1 l'affichera (base64).
           Un nouvel aperçu annule les aperçus plus anciens (un curseur qu'on déplace en demande beaucoup).
  {"id": 3, "cmd": "convertir", "fichier": …, "options": {…}, "sortie": "/chemin/FILM.IMV", "ecraser": false}
        -> fini avec le nombre d'octets et la commande à taper sur l'IM-1
  {"id": 7, "cmd": "extrait", "fichier": …, "options": {…}, "temps": 80, "secondes": 5}
        -> fini avec « video » : un petit film (.mov) de ce que l'IM-1 jouera, image et son, à montrer dans l'appli. Pour un GIF ou
           une animation : une boucle entière. Le film est effacé quand on en demande un autre ou quand le moteur s'arrête.
  {"id": 4, "cmd": "copier", "fichier": "/chemin/FILM.IMV", "dossier": "/Volumes/IM1", "ecraser": false}
        -> copie sur la carte SD puis relit la copie ; ajoute le lecteur (PLAY.IMX…) s'il manque sur la carte.
           Pas de lecteur pour un IMV3 : le sien, VIDEO.IRX, fait partie d'Irchystem.
           « lecteur_etat » : copie, deja, different (celui de la carte n'est pas celui du projet : laissé tel quel)
  {"id": 5, "cmd": "envoyer", "fichier": "/chemin/cube.asm", "sd": "CUBE.IMX" ou null, "port": null}
        -> par le câble : charge le programme en RAM, l'enregistre sur la SD de l'IM-1 si « sd » est donné, puis le lance.
           « rendu_main » : le programme s'est terminé tout de suite (faux pour un programme qui tourne en boucle)
  {"id": 6, "cmd": "annuler", "cible": 3}

Réponses :
  {"id": 3, "type": "progres", "etape": "palette", "images", "conversion", "extrait", "copie", "relecture", "port", "envoi", "sd" ou "lancement",
   "fait": 120, "total": 5400 ou null}
  {"id": 3, "type": "fini", …}   {"id": 3, "type": "annule"}   {"id": 3, "type": "erreur", "code": …, "message": …}
        codes : demande (ordre mal formé), fichier (illisible ou pas pris en charge), nom (pas un nom 8.3),
                existe (sortie déjà là et ecraser = false), conversion (le convertisseur a refusé), place (carte pleine),
                cable (pas de moniteur, octet perdu, erreur SD de l'IM-1), interne (bogue)
Chaque ordre reçoit exactement une réponse finale : fini, annule ou erreur. Les ordres s'exécutent un par un.

Essai à la main (--attendre : finir le travail demandé avant de s'arrêter) :
  echo '{"id": 1, "cmd": "analyser", "fichier": "exemples/cube.asm"}' | python3 outils/im1convert.py --attendre
"""
import base64, collections, errno, fcntl, hashlib, io, json, os, queue, re, shutil, subprocess, sys, tempfile, threading, time, traceback, unicodedata

VERSION = 1
# une appli lancée depuis le Dock n'a pas le PATH du terminal : on ajoute les dossiers de Homebrew
os.environ['PATH'] = os.pathsep.join([os.environ.get('PATH', ''), '/opt/homebrew/bin', '/usr/local/bin'])
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
from PIL import Image, ImageOps, UnidentifiedImageError
import im1send, mkanim, mkfilm, mkfilm3, mkgfximg, mkgif, mkimv, mkimx
from im1asm import AsmError

COTE_MAX = 960                      # l'image d'origine est réduite à cette taille pour l'aperçu
FILMS = {'film3': mkfilm3.F, 'film': mkfilm}      # les modes en 65 536 couleurs : 640 × 360 (fenêtre d'Irchystem), 320 × 180 (FILM.IMX)
GENRES = {                          # genre -> (extension, nom par défaut, commande sur l'IM-1)
    'video': ('IMV', 'VIDEO', 'run play.imx {}'),
    'gif': ('IMA', 'ANIM', 'run gif.imx {}'),
    'anim': ('IMA', 'ANIM', 'run gif.imx {}'),          # une vidéo convertie comme un GIF
    'image': ('F16', 'IMAGE', 'run gfx_img.imx {}'),
    'asm': ('IMX', 'PROG', 'run {}'),
}
OPTIONS = {                         # valeurs par défaut = le profil normal de l'appli
    'video': dict(mode='film3', fps=0, debut=0.0, duree=0.0, contraste=1.0, gamma=1.0, saturation=1.0,        # fps 0 = automatique, duree 0 = jusqu'à la fin
                  palette_auto=True, double_tampon=True, budget=0, tramage_pixel=0.0, stabilite_pixel=0.0,      # mode pixel (budget 0 = automatique)
                  simplicite=0.3, stabilite=1.0, trame_case='seuil',                                           # mode case
                  trame='bayer', seuil=128, melange='', couleurs='0:F',                                        # mode nb
                  son=True, clair=False, gain=0.0, passe_haut=0, dither=False),
    'gif': dict(definition='auto', cadrage='zoom', marge=0.03, reduction='boite', fond=''),
    'anim': dict(definition='auto', debut=0.0, duree=5.0, fps=15, cadrage='entier', marge=0.03, reduction='boite', fond='0,0,0'),       # fond noir : celui d'un film
    'image': dict(cadrage='cadrer', tramage='aucun', largeur=mkgfximg.W0, hauteur=mkgfximg.H0),
    'asm': {},
}
CHOIX = {
    ('video', 'mode'): ('film3', 'film', 'pixel', 'case', 'nb'), ('video', 'trame'): ('seuil', 'bayer', 'ed'),
    ('video', 'trame_case'): ('seuil', 'bayer'),
    ('gif', 'cadrage'): ('zoom', 'entier'), ('gif', 'reduction'): ('boite', 'lanczos', 'bilineaire', 'pixels'),
    ('anim', 'cadrage'): ('zoom', 'entier'), ('anim', 'reduction'): ('boite', 'lanczos', 'bilineaire', 'pixels'),
    ('gif', 'definition'): ('auto', *mkanim.MODES, '16'), ('anim', 'definition'): ('auto', *mkanim.MODES, '16'),    # 16 : 256 × 144 en 16 couleurs
    ('image', 'cadrage'): ('cadrer', 'entier', 'etirer'), ('image', 'tramage'): ('aucun', 'bayer', 'floyd'),
}
BORNES = {                          # (minimum, maximum) des nombres
    ('video', 'fps'): (0, 60), ('video', 'debut'): (0, 1e6), ('video', 'duree'): (0, 1e6),
    ('video', 'contraste'): (0, 10), ('video', 'gamma'): (0.1, 10), ('video', 'saturation'): (0, 3),
    ('video', 'budget'): (0, 20000), ('video', 'tramage_pixel'): (0, 255), ('video', 'stabilite_pixel'): (0, 10),
    ('video', 'simplicite'): (0, 64), ('video', 'stabilite'): (0, 64), ('video', 'seuil'): (0, 255),
    ('video', 'gain'): (-60, 60), ('video', 'passe_haut'): (0, 7000),
    ('anim', 'fps'): (1, 30), ('anim', 'debut'): (0, 1e6), ('anim', 'duree'): (0, 1e6), ('anim', 'marge'): (0, 2),
    ('gif', 'marge'): (0, 2), ('image', 'largeur'): (2, 1280), ('image', 'hauteur'): (1, 720),
}


class Erreur(Exception):
    def __init__(self, code, message):
        super().__init__(message)
        self.code = code


class Annule(Exception):
    pass


class Cache:
    """Garde les derniers résultats (clé -> valeur), les plus anciens sont oubliés."""

    def __init__(self, n):
        self.n, self.d = n, collections.OrderedDict()

    def __call__(self, cle, calcul):
        if cle not in self.d:
            self.d[cle] = calcul()
            if len(self.d) > self.n:
                self.d.popitem(last=False)
        self.d.move_to_end(cle)
        return self.d[cle]


infos, palettes, originaux, gifs = Cache(8), Cache(16), Cache(4), Cache(2)
dossier_tmp = tempfile.mkdtemp(prefix=f'im1convert-{os.getpid()}-')      # les échantillons de vidéo ; effacé à la fin


def cle_fichier(f):
    """Change si le fichier est modifié : le cache n'est alors plus utilisé."""
    st = os.stat(f)
    return f, st.st_mtime_ns, st.st_size


# ------------------------------------------------------------------------------------------------ noms et options
def nom83(fichier, genre):
    """« Été à la mer.mp4 » -> « ETEALAME.IMV » : majuscules sans accents, 8 caractères au plus."""
    ext, defaut, _ = GENRES[genre]
    base = os.path.splitext(os.path.basename(fichier))[0]
    base = unicodedata.normalize('NFKD', base).encode('ascii', 'ignore').decode().upper()
    base = re.sub(r'[^A-Z0-9_-]', '', base)[:8]
    return (base if re.search('[A-Z0-9]', base) else defaut) + '.' + ext


def lire_options(genre, donnees, f):
    """Options par défaut + celles de l'appli, vérifiées (nom, type, choix, bornes). La cadence automatique dépend du fichier f."""
    opt = dict(OPTIONS[genre])
    if not isinstance(donnees, dict):
        raise Erreur('demande', 'options : un objet est attendu')
    for nom, v in donnees.items():
        if nom not in opt:
            raise Erreur('demande', f'option inconnue pour ce genre de fichier : {nom}')
        t = type(opt[nom])
        if t is float and type(v) is int:
            v = float(v)
        elif t is int and type(v) is float and v == int(v):
            v = int(v)
        if type(v) is not t:
            raise Erreur('demande', f'option {nom} : valeur invalide ({v!r})')
        if (genre, nom) in CHOIX and v not in CHOIX[genre, nom]:
            raise Erreur('demande', f'option {nom} : choix possibles : {", ".join(CHOIX[genre, nom])}')
        if (genre, nom) in BORNES:
            a, b = BORNES[genre, nom]
            if not a <= v <= b:                             # faux aussi pour NaN
                raise Erreur('demande', f'option {nom} : entre {a:g} et {b:g}')
        opt[nom] = v
    if genre == 'image' and opt['largeur'] % 2:
        raise Erreur('demande', 'option largeur : un nombre pair est attendu')
    if genre == 'video' and opt['fps'] == 0:
        opt['fps'] = mkfilm3.cadence(analyse(f)['fps']) if opt['mode'] == 'film3' else 30
    if genre == 'video' and opt['mode'] in FILMS and not mkfilm.FPS_MIN <= opt['fps'] <= mkfilm.FPS_MAX:
        raise Erreur('demande', f'en 65 536 couleurs, il faut {mkfilm.FPS_MIN} à {mkfilm.FPS_MAX} images par seconde')
    return opt


def triplet(texte, nom, conv):
    if not texte:
        return None
    try:
        t = tuple(conv(x) for x in texte.split(','))
    except ValueError:
        t = ()
    if len(t) != 3:
        raise Erreur('demande', f'option {nom} : trois nombres R,V,B')
    return t


def couleurs_nb(texte):
    m = re.fullmatch(r'([0-9A-Fa-f]):([0-9A-Fa-f])', texte)
    if not m:
        raise Erreur('demande', 'option couleurs : FOND:ENCRE, un chiffre hexa chacun (ex. 0:F)')
    return int(m[1], 16) << 4 | int(m[2], 16)


# ------------------------------------------------------------------------------------------------ analyse
def ffprobe(f):
    fp = shutil.which('ffprobe')
    if not fp:
        raise Erreur('fichier', 'ffmpeg introuvable : installe-le avec « brew install ffmpeg »')
    r = subprocess.run([fp, '-v', 'error', '-show_streams', '-show_format', '-of', 'json', f], capture_output=True, text=True)
    try:
        return json.loads(r.stdout) if r.returncode == 0 else {}
    except ValueError:
        return {}


def _analyse(f):
    if os.path.splitext(f)[1].lower() == '.asm':
        return dict(genre='asm')
    if os.path.splitext(f)[1].lower() in ('.heic', '.heif'):
        raise Erreur('fichier', 'image HEIC : exporte-la en JPG ou PNG (Aperçu > Fichier > Exporter)')
    try:
        with Image.open(f) as im:
            n = getattr(im, 'n_frames', 1)
            if im.format == 'GIF' or (n > 1 and im.format in ('WEBP', 'PNG')):       # n > 1 aussi pour certaines photos (MPO) : ce sont des images
                ms = 0
                for k in range(n):
                    im.seek(k)
                    d = im.info.get('duration', 0)
                    ms += d if d > 10 else 100                                       # même règle que mkgif.read_gif
                return dict(genre='gif', largeur=im.width, hauteur=im.height, images=n, duree=ms / 1000)
            w, h = ImageOps.exif_transpose(im).size
            return dict(genre='image', largeur=w, hauteur=h)
    except UnidentifiedImageError:
        pass
    p = ffprobe(f)
    if p.get('format', {}).get('format_name') == 'tty':       # ffmpeg « joue » n'importe quel texte comme de l'art ANSI
        p = {}
    flux = p.get('streams', [])
    son = any(s.get('codec_type') == 'audio' for s in flux)
    v = [s for s in flux if s.get('codec_type') == 'video' and not s.get('disposition', {}).get('attached_pic')]
    if not v:
        raise Erreur('fichier', 'fichier de son seul : pas pris en charge' if son else "ce n'est ni une vidéo, ni une image, ni un programme .asm")
    v = v[0]
    w, h = v.get('width', 0), v.get('height', 0)
    if any(abs(int(d.get('rotation', 0))) % 180 == 90 for d in v.get('side_data_list', [])):       # vidéo de téléphone
        w, h = h, w
    try:
        a, b = v.get('avg_frame_rate', '0/0').split('/')
        fps = int(a) / int(b)
    except (ValueError, ZeroDivisionError):
        fps = None
    try:
        duree = float(p['format']['duration'])
    except (KeyError, ValueError):
        duree = None
    return dict(genre='video', largeur=w, hauteur=h, fps=fps, duree=duree, son=son)


def analyse(f):
    return infos(cle_fichier(f), lambda: _analyse(f))


# ------------------------------------------------------------------------------------------------ aperçu
def png(rgb):
    im = rgb if isinstance(rgb, Image.Image) else Image.fromarray(rgb)
    b = io.BytesIO()
    im.save(b, 'PNG', compress_level=1)
    return base64.b64encode(b.getvalue()).decode()


def original_video(f, t):
    vf = f"scale='min({COTE_MAX},iw)':'min({COTE_MAX},ih)':force_original_aspect_ratio=decrease"
    r = subprocess.run([mkimv.ffmpeg_path(), '-v', 'error', '-ss', str(t), '-i', f, '-an', '-frames:v', '1', '-vf', vf,
                        '-f', 'image2pipe', '-c:v', 'png', '-compression_level', '1', '-'], capture_output=True)
    return base64.b64encode(r.stdout).decode() if r.stdout else None


def echantillon(f, o, suivi):
    """Lire tout un film pour choisir ses couleurs prend plusieurs secondes : on garde les images utiles (une par seconde,
    déjà réduites, sans perte) dans un petit fichier. Changer le contraste, le gamma ou la saturation ne relit plus que lui.
    Deux pistes, faites en une seule lecture du film : ffmpeg réduit l'image directement en RVB quand il n'y a rien à corriger,
    et dans le format de la vidéo quand il y a une correction. Il faut les deux pour avoir exactement la palette de mkimv.py.
    -> (fichier RVB, fichier au format de la vidéo)"""
    cle = hashlib.blake2b(repr((cle_fichier(f), o['debut'], o['duree'])).encode(), digest_size=12).hexdigest()
    p = tuple(os.path.join(dossier_tmp, f'{cle}.{t}.mkv') for t in ('rvb', 'brut'))
    if all(map(os.path.exists, p)):
        return p
    vieux = sorted((e.stat().st_mtime, e.path) for e in os.scandir(dossier_tmp))
    for _, e in vieux[:-6]:                                 # 4 films gardés au plus
        os.remove(e)
    coupe = (['-ss', str(o['debut'])] if o['debut'] else []) + (['-t', str(o['duree'])] if o['duree'] else [])
    rvb = mkimv.filtre_image_couleur4(1).removeprefix('fps=1,')                    # le filtre de choose_palette
    graphe = f'[0:v:0]fps=1,split[a][b];[a]{rvb},format=gbrp[rvb];[b]{rvb.removesuffix(",format=rgb24")}[brut]'
    ffv1 = ['-frames:v', '600', '-c:v', 'ffv1', '-f', 'matroska']
    part = [q + '.part' for q in p]
    pr = subprocess.Popen([mkimv.ffmpeg_path(), '-v', 'error', '-y', '-progress', 'pipe:1', '-stats_period', '0.1', *coupe, '-i', f,
                           '-filter_complex', graphe, '-map', '[rvb]', *ffv1, part[0], '-map', '[brut]', *ffv1, part[1]],
                          stdout=subprocess.PIPE, text=True)
    try:
        for ligne in pr.stdout:
            if ligne.startswith('frame='):
                suivi(int(ligne[6:]))
        if pr.wait():
            raise SystemExit('ffmpeg a échoué (choix des couleurs)')
        for q, r in zip(part, p):
            os.replace(q, r)
    finally:
        if pr.poll() is None:
            pr.kill()
        pr.stdout.close()
        pr.wait()
        for q in part:
            if os.path.exists(q):
                os.remove(q)
    return p


def palette_video(f, o, tache):
    """Palette de 16 couleurs (mode pixel), ou None = palette CGA. Calculée sur TOUTE la partie à convertir, une seule fois :
    l'aperçu et le fichier final ont les mêmes couleurs."""
    if o['mode'] != 'pixel' or not o['palette_auto']:
        return None
    couleur = dict(contraste=o['contraste'], gamma=o['gamma'], saturation=o['saturation'])
    d = analyse(f)['duree']
    if d is not None:
        d = max(0.0, d - o['debut'])
    d = min(d, o['duree']) if d is not None and o['duree'] else d or o['duree']
    total = min(600, max(1, round(d))) if d else None

    def suivi(n):
        tache.progres('palette', n, max(n, total) if total else None)
    return palettes((cle_fichier(f), o['debut'], o['duree'], *couleur.values()),
                    lambda: mkimv.choose_palette(echantillon(f, o, suivi)[any(v != 1.0 for v in couleur.values())], o['fps'], None, None,
                                                 progres=lambda n: tache.verifier(), **couleur))


def premiere(gen):
    try:
        return next(gen, None)
    finally:
        gen.close()


def rendu_video(f, o, t, pal12):
    """Une image telle que l'IM-1 l'affichera. Le budget de mots par image et la stabilité dépendent des images précédentes :
    ils sont laissés de côté ici, l'image fixe montre la meilleure image que ces réglages permettent."""
    d = 2 / o['fps']
    cge = o['contraste'], o['gamma']
    if o['mode'] in FILMS:
        m = FILMS[o['mode']]
        rgb = premiere(m.images_video(f, t, d, o['fps'], *cge, o['saturation']))
        return None if rgb is None else m.rvb(m.mots565(m.q565(rgb)))
    if o['mode'] == 'pixel':
        rgb = premiere(mkimv.video_frames_rgb4(f, o['fps'], t, d, *cge, o['saturation']))
        if rgb is None:
            return None
        pal = mkimv.pal12_to_rgb(pal12) if pal12 else None
        q = mkimv.QuantFB4(budget=1 << 30, tramage=o['tramage_pixel'], stabilite=0.0, palette=pal)
        return mkimv.render_rgb4(q.process(rgb), pal)
    if o['mode'] == 'case':
        rgb = premiere(mkimv.video_frames_rgb(f, o['fps'], t, d, *cge, o['saturation']))
        if rgb is None:
            return None
        return mkimv.render_rgb(*mkimv.QuantCase(o['simplicite'], 0.0, o['trame_case']).process(rgb))
    b = premiere(mkimv.video_frames(f, o['fps'], o['seuil'], o['trame'], t, d, triplet(o['melange'], 'melange', float), *cge))
    if b is None:
        return None
    coul = couleurs_nb(o['couleurs'])
    bits = np.unpackbits(np.frombuffer(b, np.uint8)).reshape(mkimv.H, mkimv.W)
    return mkimv.PALETTE[np.where(bits, coul & 15, coul >> 4)].astype(np.uint8)


def gif_calcule(tache, f, o, genre):
    fond = triplet(o['fond'], 'fond', int)
    if fond and not all(0 <= c <= 255 for c in fond):
        raise Erreur('demande', 'option fond : trois nombres de 0 à 255')
    video = {n: o[n] for n in ('debut', 'duree', 'fps')} if genre == 'anim' else None
    return gifs((cle_fichier(f), genre, *o.values()),
                lambda: mkgif.calculer(f, o['cadrage'], o['marge'], o['reduction'], fond, video=video, definition=o['definition'],
                                       progres=lambda fait, total: tache.progres('images', fait, total)))


def rendu_anim(c, k):
    """Image k d'une animation calculée -> RVB, telle que l'IM-1 l'affichera."""
    return mkanim.rvb(c['images'][k]) if 'images' in c else mkgif.rendre_rgb(c['frames'][k], c['pal'])


def apercu_anim(tache, f, o, t):
    """L'image de l'animation à l'instant t du film. En dehors de l'extrait choisi : l'image du film avec les couleurs et le
    cadrage de l'extrait, pour pouvoir chercher un autre début."""
    c = gif_calcule(tache, f, o, 'anim')
    k = round((t - o['debut']) * o['fps'])
    dedans = 0 <= k < c['n']
    duree = analyse(f)['duree']
    t = o['debut'] + k / o['fps'] if dedans else min(t, duree) if duree else t
    for t in (t, max(0.0, t - 0.1), max(0.0, t - 0.5), 0.0):              # après la dernière image, ffmpeg ne rend rien : on recule un peu
        o_png = originaux((cle_fichier(f), t), lambda: original_video(f, t))
        tache.verifier()
        if o_png:
            break
    tache.envoyer('original', png=o_png)
    if dedans:
        rgb = rendu_anim(c, k)
    else:
        im = mkgif.read_video(f, t, 1 / o['fps'], o['fps'], c['fond'])[0][0]
        if 'images' in c:
            m = mkanim.MODES[c['definition']]
            rgb = mkanim.rvb(mkanim.image565(mkanim.blocs(mkgif.decouper(im, c['fen'], c['fond'], o['reduction'], (m['w'], m['h'])), m), m))
        else:
            rgb = mkgif.rendre_rgb(mkgif.appliquer_palette(mkgif.decouper(im, c['fen'], c['fond'], o['reduction']), c['pal']), c['pal'])
    return rgb, dict(temps=t, images=c['n'], **(dict(image=k) if dedans else {}))


def cmd_apercu(tache, d, f, genre):
    o = lire_options(genre, d.get('options', {}), f)
    t = d.get('temps', 0)
    if type(t) not in (int, float) or not 0 <= t < 1e6:
        raise Erreur('demande', 'temps : un nombre de secondes est attendu')
    if genre == 'asm':
        data, adresse, n = mkimx.build(f)
        return dict(adresse=adresse, mots=n, octets=len(data))

    if genre == 'video':
        duree = analyse(f)['duree']
        # après la dernière image, ffmpeg ne rend rien : on recule un peu
        essais = [min(t, duree) if duree else t]
        essais += [max(0.0, essais[0] - r) for r in (0.1, 0.5, 2.0)] + [0.0]
        for t in essais:
            o_png = originaux((cle_fichier(f), t), lambda: original_video(f, t))
            tache.verifier()
            if o_png:
                break
        else:
            raise Erreur('fichier', 'aucune image lue dans cette vidéo')
        tache.envoyer('original', png=o_png)
        pal12 = palette_video(f, o, tache)
        for t in [t] + [e for e in essais if e < t]:
            tache.verifier()
            rgb = rendu_video(f, o, t, pal12)
            if rgb is not None:
                break
        else:
            raise Erreur('fichier', 'aucune image lue dans cette vidéo')
        extra = dict(temps=t)
    elif genre == 'anim':
        rgb, extra = apercu_anim(tache, f, o, t)
    elif genre == 'gif':
        c = gif_calcule(tache, f, o, genre)
        tache.verifier()
        balayage, k = round(t * mkgif.SCANS_PER_S) % sum(c['scans']), 0
        while balayage >= c['scans'][k]:
            balayage -= c['scans'][k]
            k += 1
        source = c['garde'][k] if 'garde' in c else k           # les images d'un seul balayage sont sautées

        def original():
            with Image.open(f) as im:
                im.seek(source)
                im = im.convert('RGBA')
                im.thumbnail((COTE_MAX, COTE_MAX))
                return png(im)
        tache.envoyer('original', png=originaux((cle_fichier(f), source), original))
        rgb = rendu_anim(c, k)
        extra = dict(image=k, images=c['n'])
    else:
        def original():
            with Image.open(f) as im:
                im = ImageOps.exif_transpose(im).convert('RGBA')
                im.thumbnail((COTE_MAX, COTE_MAX))
                return png(im)
        tache.envoyer('original', png=originaux((cle_fichier(f), 0), original))
        tache.verifier()
        rgb = mkgfximg.expand565(mkgfximg.convert(f, o['largeur'], o['hauteur'], o['cadrage'], o['tramage']))
        extra = {}
    return dict(png=png(rgb), largeur=rgb.shape[1], hauteur=rgb.shape[0], **extra)


# ------------------------------------------------------------------------------------------------ conversion
def construire_film(tache, f, o, dst, etape, verifier):
    """65 536 couleurs, pour la carte graphique : 640 × 360 (film3) ou 320 × 180 (film)."""
    debut, duree, total = o['debut'] or None, o['duree'] or None, analyse(f)['duree']
    if total is not None:
        total = max(0.0, total - o['debut'])
    total = min(total, o['duree']) if total is not None and o['duree'] else total or o['duree']
    total = max(1, round(total * o['fps'])) if total else None
    pcm = son_video(f, o)
    tache.verifier()
    images = FILMS[o['mode']].images_video(f, debut, duree, o['fps'], o['contraste'], o['gamma'], o['saturation'])
    st = (mkfilm3 if o['mode'] == 'film3' else mkfilm).ecrire(
        dst, images, pcm, o['fps'], progres=lambda n: tache.progres(etape, n, max(n, total) if total else None), verifier=verifier)
    return len(st), bool(pcm)


def son_video(f, o):
    if not o['son']:
        return b''
    return mkimv.audio_samples(f, o['debut'] or None, o['duree'] or None, o['dither'] or o['clair'], o['gain'],
                               o['passe_haut'] or (200 if o['clair'] else 0), o['clair'])


def construire_video(tache, f, o, pal12, dst, etape, verifier):
    if o['mode'] in FILMS:
        return construire_film(tache, f, o, dst, etape, verifier)
    return mkimv.build(
        f, dst, quiet=True, verifier=verifier, progres=lambda fait, total: tache.progres(etape, fait, total),
        fps=o['fps'], debut=o['debut'] or None, duree=o['duree'] or None,
        contraste=o['contraste'], gamma=o['gamma'], saturation=o['saturation'],
        couleur_pixel=o['mode'] == 'pixel', palette=pal12, double_tampon=o['mode'] == 'pixel' and o['double_tampon'],
        budget=o['budget'] or None, tramage_pixel=o['tramage_pixel'], stabilite_pixel=o['stabilite_pixel'],
        couleur_case=o['mode'] == 'case', simplicite=o['simplicite'], stabilite=o['stabilite'], trame_case=o['trame_case'],
        seuil=o['seuil'], tramage=o['trame'], melange=triplet(o['melange'], 'melange', float), couleurs=couleurs_nb(o['couleurs']),
        son=o['son'], gain=o['gain'], limiter=o['clair'], dither=o['dither'] or o['clair'],
        passe_haut=o['passe_haut'] or (200 if o['clair'] else 0))


def convertir_video(tache, f, o, part):
    n, son = construire_video(tache, f, o, palette_video(f, o, tache), part, 'conversion', verifier=True)
    return dict(images=n, son=son)


ECHAUFFEMENT = 1.0                  # secondes converties avant l'extrait puis jetées


def ecrire_film(images, fps, son, largeur, hauteur, sortie):
    """Images RVB + son 15 750 Hz (octets non signés) -> .mov. Chaque pixel de l'IM-1 devient un carré de 4 × 4 : la
    compression vidéo, qui range une couleur pour 2 × 2 pixels, ne peut pas mélanger les couleurs de deux pixels voisins.
    (2 × 2 en 640 × 360 ; rien en 1280 × 720, le film serait trop gros à lire.)"""
    zoom = max(1, min(4, 1280 // largeur))
    audio = sortie + '.u8'
    try:
        entrees, sons = [], []
        if son:
            with open(audio, 'wb') as fh:
                fh.write(son)
            entrees = ['-f', 'u8', '-ar', str(mkimv.FS), '-ac', '1', '-i', audio]
            sons = ['-c:a', 'pcm_s16le', '-ar', '48000']
        p = subprocess.Popen([mkimv.ffmpeg_path(), '-v', 'error', '-y', '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-s', f'{largeur}x{hauteur}',
                              '-r', str(fps), '-i', '-', *entrees, '-vf', f'scale=iw*{zoom}:ih*{zoom}:flags=neighbor:out_color_matrix=bt709:out_range=tv',
                              '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '10', '-pix_fmt', 'yuv420p', '-colorspace', 'bt709',
                              '-color_primaries', 'bt709', '-color_trc', 'bt709', *sons, sortie], stdin=subprocess.PIPE)
        try:
            for im in images:
                p.stdin.write(im.tobytes())
            p.stdin.close()
            if p.wait():
                raise SystemExit("ffmpeg a échoué (film de l'extrait)")
        finally:
            if p.poll() is None:
                p.kill()
                p.wait()
    finally:
        if os.path.exists(audio):
            os.remove(audio)


def mode_film(imv):
    """« film3 » ou « film » pour un .IMV en 65 536 couleurs, sinon None : chacun a son lecteur."""
    with open(imv, 'rb') as fh:
        return {b'IMV3': 'film3', b'IMV2': 'film'}.get(fh.read(4))


def lire_imv(imv):
    """-> en-tête, puis (image, mots de son, attributs ou None) de chaque image, quel que soit le format."""
    mode = mode_film(imv)
    if not mode:
        return mkimv.read_imv(imv, with_attr=True)
    it = FILMS[mode].lire(imv)
    return next(it), ((e, a, None) for e, a in it)


def rendre_imv(hdr, ecran, attr):
    """Une image décodée d'un .IMV -> RVB, selon le mode écrit dans l'en-tête."""
    for m in FILMS.values():
        if hdr[1] == m.MAGIC[1]:
            return m.rvb(ecran)
    if hdr[9] & 4:
        return mkimv.render_rgb4(ecran, mkimv.header_palette(hdr))
    return mkimv.render_rgb(ecran, attr or [hdr[10] << 8 | hdr[10]] * mkimv.ATTRW)


def cmd_extrait(tache, d, f, genre):
    o = lire_options(genre, d.get('options', {}), f)
    t, secondes = d.get('temps', 0), d.get('secondes', 5)
    for v, nom, maxi in ((t, 'temps', 1e6), (secondes, 'secondes', 30)):
        if type(v) not in (int, float) or not 0 <= v <= maxi:
            raise Erreur('demande', f'{nom} : un nombre de secondes est attendu')
    if genre not in ('video', 'gif', 'anim'):
        raise Erreur('demande', 'pas d\'extrait pour ce genre de fichier')
    for n in os.listdir(dossier_tmp):
        if n.startswith('extrait'):
            os.remove(os.path.join(dossier_tmp, n))
    film = os.path.join(dossier_tmp, f'extrait{tache.id}.mov')

    if genre != 'video':
        c = gif_calcule(tache, f, o, genre)

        def images():
            for k, n in enumerate(c['scans']):
                tache.progres('extrait', k + 1, c['n'])
                im = rendu_anim(c, k)
                for _ in range(n):
                    yield im
        ecrire_film(images(), mkgif.SCANS_PER_S, b'', c.get('w', mkgif.W), c.get('h', mkgif.H), film)
        return dict(video=film, debut=0, secondes=sum(c['scans']) / mkgif.SCANS_PER_S, son=False)

    fps, duree = o['fps'], analyse(f)['duree']
    if duree:
        t = max(0.0, min(t, duree - secondes))
    k0 = round(t * fps)                                     # on part d'une image du film entier
    avant = min(k0, round(ECHAUFFEMENT * fps))              # l'IM-1 n'écrit que ce qui change : ces images-là installent le décor
    oe = dict(o, debut=(k0 - avant) / fps, duree=(avant + max(1, round(secondes * fps))) / fps)
    # la palette est celle de tout le film
    pal12 = palette_video(f, o, tache)
    imv = os.path.join(dossier_tmp, 'extrait.imv')
    construire_video(tache, f, oe, pal12, imv, 'extrait', verifier=False)
    hdr, it = lire_imv(imv)
    son = bytearray()

    def images():
        for k, (ecran, mots, attr) in enumerate(it):
            tache.verifier()
            son.extend(np.array(mots, dtype='>u2').tobytes())
            if k >= avant:
                yield rendre_imv(hdr, ecran, attr)
    liste = list(images())                                  # au plus 30 s : le son doit être complet avant d'écrire le film
    if not liste:
        raise Erreur('fichier', 'aucune image à cet endroit de la vidéo')
    debut_son = avant * mkimv.FS // fps
    ecrire_film(liste, fps, bytes(son[debut_son:]), liste[0].shape[1], liste[0].shape[0], film)
    os.remove(imv)
    return dict(video=film, debut=k0 / fps, secondes=len(liste) / fps, son=bool(son))


def cmd_convertir(tache, d, f, genre):
    o = lire_options(genre, d.get('options', {}), f)
    sortie = d.get('sortie')
    if not isinstance(sortie, str) or not sortie:
        raise Erreur('demande', 'sortie : un chemin est attendu')
    sortie = os.path.abspath(sortie)
    nom, ext = os.path.basename(sortie), GENRES[genre][0]
    if not re.fullmatch(r'[A-Za-z0-9_-]{1,8}\.' + ext, nom, re.I):
        raise Erreur('nom', f'« {nom} » : il faut 1 à 8 lettres, chiffres, _ ou -, puis .{ext}')
    if not os.path.isdir(os.path.dirname(sortie)):
        raise Erreur('fichier', f'dossier introuvable : {os.path.dirname(sortie)}')
    if os.path.isdir(sortie):
        raise Erreur('fichier', f'{nom} est un dossier')
    if os.path.exists(sortie) and d.get('ecraser') is not True:
        raise Erreur('existe', f'{nom} existe déjà')

    part = sortie + '.tmp'                              # le vrai nom n'apparaît qu'une fois le fichier complet
    try:
        if genre == 'video':
            res = convertir_video(tache, f, o, part)
        elif genre in ('gif', 'anim'):
            c = gif_calcule(tache, f, o, genre)
            if 'images' in c:
                mkanim.ecrire(part, c)
            else:
                mkgif.ecrire_ima(part, c['frames'], c['pal'], c['bord'], c['scans'])
            res = dict(images=c['n'], largeur=c.get('w', mkgif.W), hauteur=c.get('h', mkgif.H))
        else:
            if genre == 'image':
                data = mkgfximg.pack(mkgfximg.convert(f, o['largeur'], o['hauteur'], o['cadrage'], o['tramage']))
                res = dict(largeur=o['largeur'], hauteur=o['hauteur'])
            else:
                data, adresse, n = mkimx.build(f)
                res = dict(adresse=adresse, mots=n)
            with open(part, 'wb') as fh:
                fh.write(data)
        tache.verifier()
        os.replace(part, sortie)
    finally:
        if os.path.exists(part):
            os.remove(part)
    commande = {'film3': 'video {} &', 'film': 'run film.imx {}'}.get(o.get('mode'), GENRES[genre][2])
    return dict(sortie=sortie, octets=os.path.getsize(sortie), commande=commande.format(nom.lower()), **res)


def cmd_analyser(tache, d, f, genre):
    return dict(analyse(f), nom=nom83(f, genre), options=OPTIONS[genre], **(dict(anim=OPTIONS['anim'], cadence=mkfilm3.cadence(analyse(f)['fps'])) if genre == 'video' else {}))


# ------------------------------------------------------------------------------------------------ carte SD
EXEMPLES = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'exemples')
LECTEURS = {'.imv': 'PLAY.IMX', '.ima': 'GIF.IMX', '.f16': 'GFX_IMG.IMX'}
BLOC = 1 << 20


def sans_cache(f):
    """macOS ne garde pas les données de ce fichier en mémoire : la relecture lit vraiment la carte."""
    fcntl.fcntl(f.fileno(), fcntl.F_NOCACHE, 1)


def copie_verifiee(tache, src, dst):
    """Copie sous un nom provisoire, relit, puis donne le vrai nom : une copie ratée n'abîme pas l'ancien fichier. Seul le
    contenu est copié, pas les attributs macOS."""
    total, tmp = os.path.getsize(src), os.path.join(os.path.dirname(dst), 'IM1COPIE.TMP')
    try:
        for etape, mode in (('copie', 'wb'), ('relecture', 'rb')):
            fait = 0
            with open(src, 'rb') as a, open(tmp, mode, buffering=0) as b:
                sans_cache(b)
                while bloc := a.read(BLOC):
                    if mode == 'wb':
                        reste = memoryview(bloc)
                        while reste:
                            reste = reste[b.write(reste):]
                    else:
                        lu = bytearray()
                        while len(lu) < len(bloc) and (m := b.read(len(bloc) - len(lu))):
                            lu += m
                        if lu != bloc:
                            raise Erreur('fichier', 'la relecture ne redonne pas le fichier : carte SD abîmée ?')
                    fait += len(bloc)
                    tache.progres(etape, fait, total)
                if mode == 'wb':
                    os.fsync(b.fileno())
        os.replace(tmp, dst)
    finally:
        # Le provisoire (déjà renommé si tout va bien), et les « ._NOM » : macOS y range ses attributs sur une carte FAT,
        # ils encombreraient le « ls » de l'IM-1.
        for p in (tmp, *(os.path.join(os.path.dirname(dst), '._' + os.path.basename(q)) for q in (tmp, dst))):
            try:
                os.remove(p)
            except OSError:                                 # absent, ou carte retirée
                pass


def cmd_copier(tache, d, f):
    dossier = d.get('dossier')
    if not isinstance(dossier, str) or not os.path.isdir(dossier):
        raise Erreur('fichier', "la carte SD n'est plus là")
    nom, ext = os.path.basename(f), os.path.splitext(f)[1].lower()
    dst, lecteur, etat = os.path.join(dossier, nom), LECTEURS.get(ext), None
    if ext == '.imv' and (mode := mode_film(f)):
        lecteur = None if mode == 'film3' else 'FILM.IMX'
    if os.path.exists(dst) and d.get('ecraser') is not True:
        raise Erreur('existe', f'{nom} existe déjà sur la carte')
    besoin = os.path.getsize(f)
    if lecteur:
        l_src, l_dst = os.path.join(EXEMPLES, lecteur), os.path.join(dossier, lecteur)
        if os.path.exists(l_dst):
            with open(l_src, 'rb') as a, open(l_dst, 'rb') as b:
                etat = 'deja' if a.read() == b.read() else 'different'
        else:
            etat = 'copie'
            besoin += os.path.getsize(l_src)
    libre = shutil.disk_usage(dossier).free
    if besoin + 65536 > libre:                              # 65 536 : arrondi aux blocs de la carte
        raise Erreur('place', f'pas assez de place sur la carte : il faut {besoin / 1e6:.1f} Mo, il reste {libre / 1e6:.1f} Mo')
    try:
        copie_verifiee(tache, f, dst)
        if etat == 'copie':
            copie_verifiee(tache, l_src, l_dst)
    except OSError as e:
        raison = {errno.EROFS: 'la carte est protégée en écriture (languette LOCK)', errno.ENOSPC: 'la carte est pleine',
                  errno.EPERM: "macOS refuse l'accès à la carte (Réglages Système > Confidentialité et sécurité > Fichiers et dossiers)",
                  errno.EACCES: "pas le droit d'écrire sur cette carte",
                  }.get(e.errno, f'la copie a échoué, carte retirée ? ({e.strerror})')
        raise Erreur('fichier', raison)
    return dict(sortie=dst, octets=os.path.getsize(dst), lecteur=lecteur, lecteur_etat=etat)


# ------------------------------------------------------------------------------------------------ câble
ERREURS_SD = {'1001': "la carte SD de l'IM-1 n'est pas en FAT32", '1004': 'le dossier de la carte SD est plein', '1005': 'la carte SD est pleine'}


def port_moniteur():
    trouves, pourquoi = im1send.find_ports()
    if len(trouves) == 1:
        return trouves[0]
    if trouves:
        raise Erreur('cable', 'plusieurs cartes répondent comme un IM-1 : débranche les autres')
    occupes = [w.split('«')[1].split('»')[0].strip() for w in pourquoi.values() if w.startswith('OCCUPÉ')]
    if occupes:
        raise Erreur('cable', f"l'IM-1 ne répond pas, et un port est occupé par « {occupes[0]} » : ferme-le puis réessaie")
    if any('des octets arrivent' in w for w in pourquoi.values()):
        raise Erreur('cable', "l'IM-1 est occupé par un programme : appuie sur S1 puis réessaie")
    if not pourquoi:
        raise Erreur('cable', "aucune carte trouvée : branche le câble USB de l'IM-1")
    raise Erreur('cable', "l'IM-1 ne répond pas : vérifie qu'il est allumé et programmé, appuie sur S1, puis réessaie "
                          '(avec la carte E/S, le câble se branche sur elle)')


def cmd_envoyer(tache, d, f):
    sd, port = d.get('sd'), d.get('port')
    if os.path.splitext(f)[1].lower() != '.asm':
        raise Erreur('demande', 'seul un programme .asm peut être envoyé par le câble')
    adresse, mots = im1send.load_program(f)
    if adresse < 0x1000 or adresse + len(mots) > 0x8000:
        raise Erreur('conversion', f'le programme doit tenir entre 0x1000 et 0x7FFF (là : {adresse:04X}-{adresse + len(mots) - 1:04X})')
    aide = None
    if sd is not None:
        if not isinstance(sd, str) or not re.fullmatch(r'[A-Za-z0-9_-]{1,8}\.IMX', sd, re.I):
            raise Erreur('nom', f'« {sd} » : il faut 1 à 8 lettres, chiffres, _ ou -, puis .IMX')
        aide = im1send.sd_helper(adresse, mots, sd)
    link = None
    try:
        tache.progres('port', 0, None)
        port = port or port_moniteur()
        tache.verifier()
        link = im1send.Link(port)
        if not im1send.sync(link):
            raise Erreur('cable', "l'IM-1 ne répond pas : appuie sur S1 puis réessaie")
        try:
            im1send.upload(link, adresse, mots, 2, False, lambda n, t: tache.progres('envoi', n, t))
            if aide:
                tache.progres('sd', 0, None)
                im1send.upload(link, *aide, 2, False, lambda n, t: tache.verifier())
        except Annule:
            link.send(b'\r')                                # ligne vide : le moniteur sort de la saisie
            link.quiet(0.2)
            raise
        if aide:
            fini = im1send.run(link, aide[0], 10.0, False)
            rep = bytes(link.rx).decode('latin-1')
            if not fini or f'SD : {sd.upper()} ecrit' not in rep:
                m = re.search(r'SD ERREUR ([0-9A-Fa-f]{4})', rep)
                raison = ERREURS_SD.get(m[1], f'erreur {m[1]} de la carte SD') if m else "l'écriture ne s'est pas terminée"
                raise Erreur('cable', f"le programme n'a pas été enregistré sur l'IM-1 : {raison}")
        tache.progres('lancement', 0, None)
        rendu = im1send.run(link, adresse, 1.5, False)
    except (im1send.LinkError, im1send.termios.error, OSError) as e:
        raise Erreur('cable', str(e).splitlines()[0])
    finally:
        if link:
            link.close()
    return dict(adresse=adresse, mots=len(mots), port=port, rendu_main=rendu, commande=f'run {sd.lower()}' if sd else None)


def genre_voulu(d, f):
    genre, vers = analyse(f)['genre'], d.get('vers')
    if vers is None:
        return genre
    if (genre, vers) != ('video', 'anim'):
        raise Erreur('demande', 'vers : seule une vidéo peut devenir une animation (« anim »)')
    return vers


COMMANDES = {'analyser': cmd_analyser, 'apercu': cmd_apercu, 'convertir': cmd_convertir, 'extrait': cmd_extrait}
TRANSFERTS = {'copier': cmd_copier, 'envoyer': cmd_envoyer}                # sans analyse du fichier


# ------------------------------------------------------------------------------------------------ dialogue
class Tache:
    """Un ordre reçu : ses données, son drapeau d'annulation, ses réponses."""

    def __init__(self, moteur, d):
        self.moteur, self.d, self.id, self.cmd = moteur, d, d['id'], d['cmd']
        self.arret = threading.Event()
        self.commencee = False
        self.dernier = (None, 0.0)

    def envoyer(self, type_, **k):
        self.moteur.ecrire({'id': self.id, 'type': type_, **k})

    def verifier(self):
        if self.arret.is_set():
            raise Annule

    def progres(self, etape, fait, total):
        """Appelée à chaque image ; l'appli reçoit 20 messages par seconde au plus, et toujours le dernier."""
        self.verifier()
        t = time.monotonic()
        if self.dernier[0] != etape or t - self.dernier[1] >= 0.05 or fait == total:
            self.dernier = (etape, t)
            self.envoyer('progres', etape=etape, fait=fait, total=total)

    def executer(self):
        try:
            self.verifier()
            f = self.d.get('fichier')
            if not isinstance(f, str) or not f:
                raise Erreur('demande', 'fichier : un chemin est attendu')
            f = os.path.abspath(f)
            if not os.path.isfile(f):
                raise Erreur('fichier', f'fichier introuvable : {f}')
            res = TRANSFERTS[self.cmd](self, self.d, f) if self.cmd in TRANSFERTS else COMMANDES[self.cmd](self, self.d, f, genre_voulu(self.d, f))
            self.envoyer('fini', **res)
        except Annule:
            self.envoyer('annule')
        except Erreur as e:
            self.envoyer('erreur', code=e.code, message=str(e))
        except (SystemExit, AsmError) as e:                 # les outils signalent leurs erreurs ainsi
            self.envoyer('erreur', code='conversion', message=str(e))
        except (OSError, UnicodeDecodeError) as e:
            self.envoyer('erreur', code='fichier', message=str(e))
        except Exception as e:
            traceback.print_exc()
            self.envoyer('erreur', code='interne', message=f'{type(e).__name__} : {e}')


class Moteur:
    def __init__(self, entree, sortie):
        self.entree, self.sortie = entree, sortie
        self.verrou = threading.Lock()                      # deux fils écrivent : la lecture des ordres et le travail
        self.file = queue.Queue()
        self.vivantes = {}                                  # id -> tâche en attente ou en cours
        self.garde = threading.Lock()

    def ecrire(self, obj):
        ligne = (json.dumps(obj) + '\n').encode()
        with self.verrou:
            try:
                self.sortie.write(ligne)
                self.sortie.flush()
            except OSError:                                 # l'appli est partie : la fin de l'entrée arrêtera le moteur
                pass

    def travail(self):
        while (t := self.file.get()) is not None:
            with self.garde:
                if self.vivantes.get(t.id) is not t:        # annulé pendant qu'il attendait : déjà répondu
                    continue
                t.commencee = True
            t.executer()
            with self.garde:
                self.vivantes.pop(t.id, None)

    def arreter(self, t):
        """Annule un ordre (verrou « garde » tenu) : tout de suite s'il attend son tour, sinon à la prochaine image."""
        t.arret.set()
        if not t.commencee:
            del self.vivantes[t.id]
            t.envoyer('annule')

    def recevoir(self, ligne):
        id_ = None
        try:
            try:
                d = json.loads(ligne)
            except ValueError:
                raise Erreur('demande', 'ligne JSON invalide')
            if not isinstance(d, dict) or type(d.get('id')) is not int:
                raise Erreur('demande', 'il faut un objet avec un « id » entier')
            id_, cmd = d['id'], d.get('cmd')
            if cmd == 'annuler':
                with self.garde:
                    t = self.vivantes.get(d.get('cible')) if type(d.get('cible')) is int else None
                    if t:
                        self.arreter(t)
                self.ecrire({'id': id_, 'type': 'fini', 'trouve': t is not None})
                return
            if not isinstance(cmd, str) or cmd not in {**COMMANDES, **TRANSFERTS}:
                raise Erreur('demande', f'ordre inconnu : {cmd}')
            t = Tache(self, d)
            with self.garde:
                if id_ in self.vivantes:
                    raise Erreur('demande', f'id {id_} déjà utilisé')
                if cmd == 'apercu':
                    for autre in list(self.vivantes.values()):
                        if autre.cmd == 'apercu':
                            self.arreter(autre)
                self.vivantes[id_] = t
            self.file.put(t)
        except Erreur as e:
            self.ecrire({'id': id_, 'type': 'erreur', 'code': e.code, 'message': str(e)})

    def boucle(self):
        fil = threading.Thread(target=self.travail, daemon=True)
        fil.start()
        self.ecrire({'type': 'pret', 'version': VERSION, 'ffmpeg': shutil.which('ffmpeg')})
        for ligne in self.entree:
            if ligne.strip():
                self.recevoir(ligne)


def nettoyer_restes():
    """Efface les dossiers temporaires des moteurs tués de force (leur numéro de processus n'existe plus)."""
    for e in os.scandir(tempfile.gettempdir()):
        m = re.fullmatch(r'im1convert-(\d+)-\w+', e.name)
        if m and e.is_dir(follow_symlinks=False):
            try:
                os.kill(int(m[1]), 0)                       # signal 0 : ne fait que vérifier que le processus existe
            except ProcessLookupError:
                shutil.rmtree(e.path, ignore_errors=True)
            except (PermissionError, OverflowError):
                pass


def main():
    # Les outils et ffmpeg ne doivent toucher ni aux ordres ni aux réponses : le dialogue passe sur des copies privées
    # (non transmises aux programmes lancés), l'entrée standard devient vide et la sortie standard va vers la sortie d'erreur.
    entree, sortie = os.fdopen(os.dup(0), 'rb'), os.fdopen(os.dup(1), 'wb')
    vide = os.open(os.devnull, os.O_RDONLY)
    os.dup2(vide, 0)
    os.close(vide)
    os.dup2(2, 1)
    attendre = '--attendre' in sys.argv[1:]                 # essais à la main : finir le travail demandé avant de quitter
    m = Moteur(entree, sortie)
    nettoyer_restes()
    m.boucle()
    # fin de l'entrée = l'appli est fermée : on annule tout, ce qui arrête ffmpeg et efface les fichiers incomplets
    with m.garde:
        restantes = list(m.vivantes.values())
    if not attendre:
        for t in restantes:
            t.arret.set()
    m.file.put(None)
    fin = time.monotonic() + 10
    while m.vivantes and (attendre or time.monotonic() < fin):
        time.sleep(0.02)
    shutil.rmtree(dossier_tmp, ignore_errors=True)
    sys.stderr.flush()
    os._exit(0)


if __name__ == '__main__':
    main()
