#!/usr/bin/env python3
"""im1verify.py : compare la RAM de l'IM-1 avec un fichier .IMX (ou .asm), mot par mot, par la commande D du moniteur.

Usage typique, pour savoir si « run cube_mv.imx » a bien chargé TOUT le programme depuis la carte SD :

    1. sur l'IM-1 (terminal ou clavier USB) :   run cube_mv.imx        (le programme rend la main tout de suite)
    2. FERME screen, puis sur le Mac :          python3 outils/im1verify.py exemples/CUBE_MV.IMX -p /dev/cu.usbserial-XXXX1

Le script lit la RAM par pages de 64 mots (D aaaa) et affiche : OK, ou le premier mot faux et le nombre de mots faux.
Il ne modifie rien dans l'IM-1. Les mots peuvent avoir été modifiés par le programme lui-même s'il s'est exécuté
(variables dans le programme) : regarde alors surtout où se trouvent les premiers mots faux.
"""
import argparse, os, re, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import im1send as S
import mkimx

LINE = re.compile(rb'([0-9A-F]{4}): ((?:[0-9A-F]{4} ?){8})')


def read_page(link, addr):
    link.reset()
    link.send(('d %04X\r' % addr).encode())
    t_end = time.monotonic() + 3.0
    while time.monotonic() < t_end:
        link.pump(0.05)
        if len(LINE.findall(bytes(link.rx))) >= 8 and bytes(link.rx).rstrip().endswith(b'>'):
            break
    got = {}
    for m in LINE.finditer(bytes(link.rx)):
        a = int(m.group(1), 16)
        for i, w in enumerate(m.group(2).split()):
            got[a + i] = int(w, 16)
    return got


def expected_words(path):
    if path.lower().endswith('.imx'):
        d = open(path, 'rb').read()
        w = [int.from_bytes(d[i:i + 2], 'big') for i in range(0, len(d) - 1, 2)]
        return w[0], w[1:]
    data, adr, n = mkimx.build(path)
    w = [int.from_bytes(data[i:i + 2], 'big') for i in range(0, len(data) - 1, 2)]
    return w[0], w[1:]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('fichier', help='.IMX (ou .asm) à comparer')
    ap.add_argument('-p', '--port', required=True)
    a = ap.parse_args()
    base, words = expected_words(a.fichier)
    print(f'{a.fichier} : {len(words)} mots attendus à partir de 0x{base:04X}')
    link = S.Link(a.port)
    try:
        link.reset()
        link.send(b'\r')
        link.wait(lambda: bytes(link.rx).rstrip().endswith(b'>'), 2.0)
        bad = []
        mem = {}
        for off in range(0, len(words), 64):
            got = read_page(link, base + off)
            if len(got) < 64:
                print(f'lecture incomplète à 0x{base + off:04X} ({len(got)} mots reçus sur 64) : réessaie (moniteur à l\'invite > ?)')
                return 2
            mem.update(got)
        for i, w in enumerate(words):
            if mem.get(base + i) != w:
                bad.append((base + i, w, mem.get(base + i)))
        if not bad:
            print('OK : tous les mots sont identiques, le programme est entièrement dans la RAM.')
            return 0
        print(f'{len(bad)} mot(s) différent(s) sur {len(words)}. Premiers :')
        for a_, e, g in bad[:12]:
            print(f'  {a_:04X} : attendu {e:04X}, lu {g:04X}' if g is not None else f'  {a_:04X} : attendu {e:04X}, rien lu')
        first, last = bad[0][0], bad[-1][0]
        print(f'zone concernée : 0x{first:04X} à 0x{last:04X} (secteur du fichier n° {(first - base + 1) // 256} environ)')
        return 1
    finally:
        link.close()


if __name__ == '__main__':
    sys.exit(main())
