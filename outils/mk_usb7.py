#!/usr/bin/env python3
"""mk_usb7.py : prepare le banc tb_usb7 (rapport 15, etape 7) : une cle USB (MBR + FAT32, clusters de 512 octets, un fichier contigu A.BIN, un fichier FRAGMENTE
FRAG.BIN, un nom long, un dossier...) -> build/usb7.img, et les valeurs attendues des resultats du programme exemples/usb_fat_sim.asm -> build/usb7_expect.vh.
Usage : python3 outils/mk_usb7.py"""
import os, sys, struct, subprocess, random
sys.path.insert(0, os.path.dirname(__file__))
from fs_test_util import make_image
import fat_img
sys.path.insert(0, os.path.dirname(__file__))
import test_usb_emu as T


def rotxor(data):
    s = 0
    d = data + (b'\0' if len(data) % 2 else b'')
    for i in range(0, len(d), 2):
        w = (d[i] << 8) | d[i + 1]
        s = (((s << 1) & 0xFFFF) | (s >> 15)) ^ w
    return s


def main():
    os.makedirs('build', exist_ok=True)
    a = T.pseudo(6000, 71)                  # 12 clusters de 512 octets
    fr = T.pseudo(5001, 72)                 # 10 clusters, entrelaces : le fichier saute de cluster en cluster
    key, _ = T.make_key('u7', {'A.BIN': a, 'B.TXT': b'hello', 'VIDE.DAT': b''}, spc=1, size_mb=40, frag={'FRAG.BIN': fr},
                        lfn={'Long File Name.txt': T.pseudo(40, 3)}, subdirs=('SUB',))
    open('build/usb7.img', 'wb').write(key)
    fat = fat_img.Fat(bytearray(key[32 * 512:]))
    # empreinte de la racine : memes regles que de_kind (premier octet 0 = fin, E5 = libre, attributs 0F / volume / cache / systeme = ignores)
    cnt, S = 0, 0
    for c in fat.chain(fat.root):
        base = fat.clu_off(c)
        stop = False
        for i in range(fat.spc * 16):
            e = bytes(fat.d[base + 32 * i: base + 32 * i + 32])
            if e[0] == 0:
                stop = True
                break
            if e[0] == 0xE5 or (e[11] & 0x0F) == 0x0F or (e[11] & 0x0E):
                continue
            cnt += 1
            for k in range(6):
                w = (e[2 * k] << 8) | e[2 * k + 1]
                S = (((S << 1) & 0xFFFF) | (S >> 15)) ^ w
        if stop:
            break
    part = 32
    dat = part + fat.rsvd + fat.nfat * fat.fsz
    exp = {
        'X_MOUNT': 0, 'X_SPC': fat.spc, 'X_ROOT': fat.root & 0xFFFF, 'X_DAT_LO': dat & 0xFFFF, 'X_DAT_HI': dat >> 16,
        'X_PART': part, 'X_FAT': part + fat.rsvd, 'X_CNT': cnt, 'X_LSUM': S,
        'X_A_SZ': len(a), 'X_A_SUM': rotxor(a), 'X_F_SZ': len(fr), 'X_F_SUM': rotxor(fr),
    }
    with open('build/usb7_expect.vh', 'w') as f:
        f.write(f'// genere par outils/mk_usb7.py : valeurs attendues du banc tb_usb7\nlocalparam NSEC_IMG = {len(key) // 512};\n')
        for k, v in exp.items():
            f.write(f"localparam [15:0] {k} = 16'h{v & 0xFFFF:04X};\n")
    ch = fat.chain(fat_img.Fat.root_entries(fat)[[e[0] for e in fat.root_entries()].index('FRAG.BIN')][1])
    print('image :', len(key) // 512, 'secteurs ; racine', cnt, 'entrees ; FRAG.BIN : clusters', ch[:6], '...')
    print({k: hex(v) for k, v in exp.items()})


if __name__ == '__main__':
    main()
