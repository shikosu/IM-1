#!/usr/bin/env python3
"""mk_usb8.py : prepare le banc tb_usb8 (rapport 15, etape 8) : copie build/usb7.img (cle FAT32 : clusters de 512 octets, A.BIN contigu, FRAG.BIN fragmente,
nom long, dossier) en build/usb8.img (le modele de cle y ECRIT), et les valeurs attendues du programme exemples/usb_fat_wsim.asm -> build/usb8_expect.vh.
Apres la simulation : `python3 outils/mk_usb8.py --verifie` lance fsck.fat sur la partition de usb8.img et compare NEW.BIN / A.BIN / FRAG.BIN a leurs contenus d'origine.
Usage : python3 outils/mk_usb8.py [--verifie]"""
import os, sys, subprocess
sys.path.insert(0, os.path.dirname(__file__))
import mk_usb7
import test_usb_emu as T
from fs_test_util import fsck

NEWLEN = 4096 + 905


def new_bytes():
    words = [(0x5A5A + 7 * i) & 0xFFFF for i in range(2048)]
    blk = b''.join(bytes([w >> 8, w & 0xFF]) for w in words)
    return blk + blk[:905]


def main():
    mk_usb7.main()                       # fabrique build/usb7.img (+ ses valeurs : A.BIN, FRAG.BIN)
    key = open('build/usb7.img', 'rb').read()
    open('build/usb8.img', 'wb').write(key)
    with open('build/usb8_expect.vh', 'w') as f:
        f.write('// genere par outils/mk_usb8.py : valeurs attendues du banc tb_usb8\n')
        f.write(f"localparam [15:0] Y_NEW_SZ = 16'h{NEWLEN:04X};\n")
        f.write(f"localparam [15:0] Y_NEW_SUM = 16'h{mk_usb7.rotxor(new_bytes()):04X};\n")
    print('usb8.img cree ; NEW.BIN attendu :', NEWLEN, 'octets')


def verifie():
    key = open('build/usb8.img', 'rb').read()
    open('build/usb8_part.img', 'wb').write(key[32 * 512:])
    rc, out = fsck('build/usb8_part.img')
    print('fsck.fat :', 'OK' if rc == 0 else 'ECHEC\n' + out)
    ok = rc == 0
    ref = open('build/usb7.img', 'rb').read()
    want = {'NEW.BIN': new_bytes(), 'A.BIN': T.pseudo(6000, 71), 'FRAG.BIN': T.pseudo(5001, 72), 'B.TXT': b'hello'}
    for name, data in want.items():
        r = subprocess.run(['mcopy', '-i', 'build/usb8_part.img', '::' + name, '-'], capture_output=True)
        good = r.returncode == 0 and r.stdout == data
        print(f'{name} :', 'identique' if good else 'DIFFERENT')
        ok = ok and good
    # secteurs avant la partition (MBR) et avant la FAT : jamais modifies sauf FSInfo (secteur 33)
    changed = [i for i in range(32 + 2) if key[i * 512:(i + 1) * 512] != ref[i * 512:(i + 1) * 512]]
    print('secteurs modifies parmi les 34 premiers :', changed, '(attendu : rien, ou [33] = FSInfo marque inconnu)')
    ok = ok and changed in ([], [33])
    print('OK mk_usb8 verifie' if ok else 'ECHEC mk_usb8 verifie')
    sys.exit(0 if ok else 1)


if __name__ == '__main__':
    verifie() if '--verifie' in sys.argv else main()
