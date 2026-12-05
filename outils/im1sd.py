#!/usr/bin/env python3
"""im1sd.py : lire / écrire les SECTEURS BRUTS de la carte microSD de l'IM-1 depuis le Mac.

Format sur la carte (identique à ce que font les commandes S et L du moniteur) :
  1 secteur = 512 octets = 256 mots de 16 bits, l'octet HAUT du mot d'abord (« big-endian »).
  Le secteur n commence à l'octet n × 512. Il n'y a PAS de système de fichiers : la carte
  dédiée à l'IM-1 n'est plus lisible comme une clé USB normale (le Mac proposera de l'« initialiser » :
  réponds « Ignorer »).

Usage :
  python3 outils/im1sd.py put  CIBLE SECTEUR FICHIER   écrit FICHIER à partir du secteur
  python3 outils/im1sd.py get  CIBLE SECTEUR [N]       affiche N secteurs (1 par défaut) en mots hexa
  python3 outils/im1sd.py save CIBLE SECTEUR N FICHIER enregistre N secteurs dans un fichier binaire

  CIBLE   : un fichier image (pour tester) ou le disque brut de la carte, par ex. /dev/rdisk4
            (sur Mac : « diskutil list » pour le trouver, jamais le disque interne !
             il faut « sudo » pour écrire sur /dev/rdisk4, et « diskutil unmountDisk /dev/disk4 »
             avant, sinon macOS refuse).
  FICHIER : .asm  → assemblé (un seul bloc .org) ; les mots sont écrits, l'adresse de chargement est
                    affichée. Ajoute  --raw  pour écrire le TEXTE du fichier tel quel (2 caractères par mot)
            autre → écrit tel quel (octets), complété par des zéros jusqu'à un secteur entier.
Sur un vrai périphérique, l'écriture demande de taper OUI pour confirmer (option --yes pour passer).
"""
import os, stat, sys

SEC = 512


def die(msg):
    print('erreur :', msg, file=sys.stderr)
    sys.exit(1)


def is_device(path):
    try:
        m = os.stat(path).st_mode
    except FileNotFoundError:
        return False
    return stat.S_ISBLK(m) or stat.S_ISCHR(m)


def asm_to_bytes(path):
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    from im1asm import Asm, AsmError
    try:
        mem = Asm(open(path, encoding='utf-8').read(), os.path.dirname(os.path.abspath(path))).assemble()
    except AsmError as e:
        die(f'assemblage : {e}')
    adr = sorted(mem)
    lo, hi = adr[0], adr[-1]
    if adr != list(range(lo, hi + 1)):
        die('le programme a des trous : un seul bloc .org est attendu')
    data = b''.join(mem[a].to_bytes(2, 'big') for a in adr)
    return data, lo, len(adr)


def read_sectors(target, sector, count):
    fd = os.open(target, os.O_RDONLY)
    try:
        out = b''
        for i in range(count):
            chunk = os.pread(fd, SEC, (sector + i) * SEC)
            out += chunk.ljust(SEC, b'\x00')
        return out
    finally:
        os.close(fd)


def write_sectors(target, sector, data):
    data = data.ljust(((len(data) + SEC - 1) // SEC) * SEC, b'\x00')
    flags = os.O_RDWR | (0 if is_device(target) else os.O_CREAT)
    fd = os.open(target, flags, 0o644)
    try:
        for i in range(0, len(data), SEC):          # secteur par secteur : exigé par les disques bruts
            os.pwrite(fd, data[i:i + SEC], sector * SEC + i)
    finally:
        os.close(fd)
    return len(data) // SEC


def show_words(data, sector):
    words = [int.from_bytes(data[i:i + 2], 'big') for i in range(0, len(data), 2)]
    for i in range(0, len(words), 8):
        adr = sector * 256 + i
        print(f'{adr:05X}: ' + ' '.join(f'{w:04X}' for w in words[i:i + 8]))


def main():
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    opts = {a for a in sys.argv[1:] if a.startswith('--')}
    if len(args) < 3 or args[0] not in ('put', 'get', 'save'):
        print(__doc__); sys.exit(2)
    cmd, target = args[0], args[1]
    try:
        sector = int(args[2], 0)
    except ValueError:
        die(f'secteur invalide : {args[2]}')
    if cmd == 'get':
        n = int(args[3], 0) if len(args) > 3 else 1
        show_words(read_sectors(target, sector, n), sector)
    elif cmd == 'save':
        if len(args) < 5:
            die('save CIBLE SECTEUR N FICHIER')
        open(args[4], 'wb').write(read_sectors(target, sector, int(args[3], 0)))
        print(f'{args[3]} secteur(s) enregistré(s) dans {args[4]}')
    else:
        if len(args) < 4:
            die('put CIBLE SECTEUR FICHIER')
        src = args[3]
        info = ''
        if src.endswith('.asm') and '--raw' not in opts:
            data, lo, nw = asm_to_bytes(src)
            info = f' ; code assemblé : {nw} mots pour l\'adresse {lo:04X}'
            cmds = f'l {sector:X} {lo:04X}' + (f' {(len(data) + SEC - 1) // SEC:X}' if len(data) > SEC else '')
        else:
            data = open(src, 'rb').read()
            cmds = f'l {sector:X} <adresse>'
        if is_device(target) and '--yes' not in opts:
            print(f'ATTENTION : {target} est un disque brut. Ça ÉCRASE son contenu à partir du secteur {sector}.')
            if input('Tape OUI pour continuer : ').strip() != 'OUI':
                die('annulé')
        n = write_sectors(target, sector, data)
        print(f'{n} secteur(s) écrit(s) à partir du secteur {sector}{info}')
        print(f'Sur l\'IM-1 :  {cmds}')


if __name__ == '__main__':
    main()
