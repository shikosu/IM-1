#!/usr/bin/env python3
"""gen_snip.py : fabrique exemples/SNIP.IMX, un test du SON seul avec de la VRAIE musique prise dans la mémoire du CPU
(ni carte SD, ni vidéo, ni fichier .IMV).

  python3 outils/gen_snip.py "video.mp4" [début_en_secondes]   (par défaut 40 s ; 0,63 s de musique)

Quatre modes, choisis au clavier de la carte (la musique tourne en boucle) :
  1  la musique telle quelle (même octets que dans le film)
  2  la même musique, mais les deux échantillons de chaque mot sont ÉCHANGÉS
  3  la même musique, aigus coupés (filtre passe-bas à 2 kHz)
  4  une note pure (sinus 492 Hz)
  5  la musique du mode 1 jouée par PETITS BLOCS (le CPU ne fait presque rien pendant que ça joue)
  6  une mélodie synthétique propre (6 notes pures)
  toute autre touche : arrêt.
Volume : moitié (AUD_CTRL = 0x13).
Écrit exemples/snip.asm puis exemples/SNIP.IMX (lancer : run snip.imx).
"""
import math, os, subprocess, sys
here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
from mkimv import ffmpeg_path

N = 10000                                        # échantillons par morceau (0,635 s à 15 750 Hz)


def pcm(src, debut, filtre):
    af = (filtre + ',' if filtre else '') + 'aresample=15750'
    r = subprocess.run([ffmpeg_path(), '-v', 'error', '-ss', str(debut), '-t', '1.5', '-i', src, '-vn', '-ac', '1',
                        '-af', af, '-f', 'u8', '-'], capture_output=True, check=True)
    d = r.stdout[:N]
    if len(d) < N:
        raise SystemExit('extrait trop court')
    return d


def words(d):
    return [(d[i] << 8) | d[i + 1] for i in range(0, len(d), 2)]


def main():
    src = sys.argv[1]
    debut = float(sys.argv[2]) if len(sys.argv) > 2 else 40.0
    a = pcm(src, debut, '')
    c = pcm(src, debut, 'lowpass=f=2000')
    w1 = words(a)
    w2 = [((w & 0xFF) << 8) | (w >> 8) for w in w1]
    w3 = words(c)
    sine = [128 + round(100 * math.sin(2 * math.pi * n / 32)) for n in range(32)]
    w4 = words(bytes(sine))
    # mélodie synthétique propre : 6 notes pures (do mi sol do sol mi), 1 667 échantillons chacune, enveloppe douce
    notes = [262, 330, 392, 523, 392, 330]
    mel = []
    for f in notes:
        L = N // len(notes)
        for n in range(L):
            env = min(1.0, n / 150, (L - n) / 400) * (0.55 + 0.45 * math.exp(-n / 900))
            mel.append(128 + round(70 * env * math.sin(2 * math.pi * f * n / 15750)))
    mel = bytes(mel + [128] * (N - len(mel)))
    w6 = words(mel)

    def block(name, ws):
        out = [f'{name}:']
        for i in range(0, len(ws), 8):
            out.append('        .word ' + ', '.join('0x%04X' % x for x in ws[i:i + 8]))
        out.append(f'{name}_end:')
        return '\n'.join(out)

    code = open(os.path.join(here, 'snip_template.asm'), encoding='utf-8').read()
    asm = code + '\n' + '\n'.join(block(n, w) for n, w in (('t1', w1), ('t2', w2), ('t3', w3), ('t4', w4), ('t6', w6))) + '\n'
    dst = os.path.join(here, '..', 'exemples', 'snip.asm')
    open(dst, 'w', encoding='utf-8').write(asm)
    subprocess.run([sys.executable, os.path.join(here, 'mkimx.py'), dst, os.path.join(here, '..', 'exemples', 'SNIP.IMX')], check=True)


main()
