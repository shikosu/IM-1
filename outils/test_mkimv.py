#!/usr/bin/env python3
"""test_mkimv.py : ce que l'appli de conversion attend de mkimv.build, en plus du format (vérifié par test_play_emu.py).

  - mémoire : une vidéo 4 fois plus longue ne prend pas plus de mémoire (images traitées une par une) ;
  - progression : une fois par image, dans l'ordre, et l'estimation du total est juste ;
  - annulation et erreurs : ffmpeg est arrêté, aucun fichier .part ne reste, l'ancien .IMV est intact ;
  - palette imposée : mêmes couleurs = même fichier que --palette-auto ; un extrait garde la palette du film.
Usage : python3 outils/test_mkimv.py      (dernière ligne : « echecs : 0 »)
"""
import os, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mkimv

ICI = os.path.dirname(os.path.abspath(__file__))
COUL = dict(couleur_pixel=True, double_tampon=True, quiet=True)
echecs = 0


def ok(cond, nom, detail=''):
    global echecs
    echecs += not cond
    print(('ok    ' if cond else 'ECHEC ') + nom + (f' : {detail}' if detail else ''))


def refuse(nom, **opt):
    try:
        mkimv.build(film, sortie, quiet=True, **opt)
    except SystemExit:
        return ok(True, nom)
    ok(False, nom, 'accepté')


def video(nom, duree, filtre='testsrc2=size=320x180:rate=30', son=True):
    p = os.path.join(tmp, nom)
    subprocess.run([mkimv.ffmpeg_path(), '-v', 'error', '-y', '-f', 'lavfi', '-i', filtre,
                    *(['-f', 'lavfi', '-i', 'sine=440'] if son else []), '-t', str(duree), '-pix_fmt', 'yuv420p', p], check=True)
    return p


def memoire(src):
    """Pic de mémoire (octets) d'une conversion vérifiée, dans un processus à part."""
    code = ('import resource, sys; sys.path.insert(0, sys.argv[1]); import mkimv; '
            'mkimv.build(sys.argv[2], sys.argv[3], couleur_pixel=True, double_tampon=True, quiet=True); '
            'print(resource.getrusage(resource.RUSAGE_SELF).ru_maxrss * (1 if sys.platform == "darwin" else 1024))')
    r = subprocess.run([sys.executable, '-c', code, ICI, src, os.path.join(tmp, 'MEM.IMV')], capture_output=True, text=True, check=True)
    return int(r.stdout)


class Annule(Exception):
    pass


with tempfile.TemporaryDirectory() as tmp:
    sortie = os.path.join(tmp, 'S.IMV')
    lire = lambda: open(sortie, 'rb').read()
    film = video('film.mp4', 4)

    # progression
    vus = []
    nf, son = mkimv.build(film, sortie, progres=lambda n, t: vus.append((n, t)), verifier=True, **COUL)
    ok(nf == 120 and son, 'film de 4 s', f'{nf} images')
    ok(vus == [(k + 1, 120) for k in range(120)], 'progression image par image')
    vus.clear()
    n, _ = mkimv.build(film, sortie, debut=3, duree=10, progres=lambda n, t: vus.append((n, t)), **COUL)
    ok(n == 30 and vus[-1] == (30, 30), 'progression : extrait qui dépasse la fin', vus[-1])

    # palette
    mkimv.build(film, sortie, palette_auto=True, **COUL)
    auto = lire()
    pal = mkimv.choose_palette(film, 30, None, None)
    mkimv.build(film, sortie, palette=pal, **COUL)
    ok(lire() == auto, 'palette imposée = même fichier que --palette-auto')
    mkimv.build(film, sortie, palette=pal, debut=2, duree=1, **COUL)
    ok(mkimv.read_imv(sortie)[0][16:32] == pal, "l'extrait garde la palette du film")
    ok(mkimv.palette_depuis_texte(' '.join(f'{c:03X}' for c in pal)) == pal, 'palette relue depuis le texte affiché')
    refuse('palette sans couleur par pixel', palette=pal)
    refuse('palette et palette_auto ensemble', palette=pal, palette_auto=True, couleur_pixel=True)
    for t in ('000,FFF', ' '.join(['1000'] * 16), ' '.join(['zzz'] * 16)):
        try:
            mkimv.palette_depuis_texte(t)
            ok(False, 'texte de palette faux refusé', t)
        except SystemExit:
            ok(True, 'texte de palette faux refusé')

    # annulation : on garde la trace des ffmpeg lancés
    lances, vrai = [], subprocess.Popen

    class Popen(vrai):
        def __init__(self, *a, **k):
            super().__init__(*a, **k)
            lances.append(self)

    avant = lire()
    long = video('long.mp4', 60)

    def stop(n, t):
        if n == 5:
            raise Annule
    for nom, opt in (('couleur par pixel', COUL), ('couleur par case', dict(couleur_case=True, quiet=True)), ('noir et blanc', dict(quiet=True))):
        lances.clear()
        subprocess.Popen = Popen
        try:
            mkimv.build(long, sortie, progres=stop, **opt)
            ok(False, f'annulation ({nom})', 'exception perdue')
        except Annule:
            ok(lances and all(p.poll() is not None for p in lances), f'annulation ({nom}) : ffmpeg arrêté')
        finally:
            subprocess.Popen = vrai
        ok(not os.path.exists(sortie + '.part') and lire() == avant, f'annulation ({nom}) : ancien fichier intact, pas de .part')

    # vérification ratée : le fichier n'est pas remplacé
    relire = mkimv.read_imv

    def faux(path, with_attr=False):
        hdr, it = relire(path, with_attr)
        return hdr, ((([s[0] ^ 1] + s[1:]) if k == 7 else s, a, t) for k, (s, a, t) in enumerate(it))
    mkimv.read_imv = faux
    refuse('image fausse détectée par la vérification', verifier=True)
    mkimv.read_imv = relire
    ok(not os.path.exists(sortie + '.part') and lire() == avant, 'vérification ratée : ancien fichier intact')
    texte = os.path.join(tmp, 'pas_une_video.mp4')
    open(texte, 'w').write('bonjour')
    r = subprocess.run([sys.executable, os.path.join(ICI, 'mkimv.py'), texte, sortie], capture_output=True, text=True)
    ok(r.returncode != 0 and lire() == avant, "fichier qui n'est pas une vidéo : code d'erreur, ancien fichier intact")

    # mémoire
    m1, m2 = memoire(video('m1.mp4', 5)), memoire(video('m2.mp4', 20))
    ok(m2 < m1 * 1.15, 'mémoire indépendante de la durée', f'5 s : {m1 / 1e6:.0f} Mo, 20 s : {m2 / 1e6:.0f} Mo')

print(f'echecs : {echecs}')
sys.exit(echecs != 0)
