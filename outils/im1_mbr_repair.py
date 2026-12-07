#!/usr/bin/env python3
"""im1_mbr_repair.py : reconstruit le secteur 0 (table de partitions MBR) d'une carte dont le secteur 0 a été écrasé.

Cas visé (06/12/2026) : une commande `S 0 0 ...` du moniteur a écrit la RAM 0x0000-0x00FF dans le secteur 0 de la carte.
Les données FAT32 (FAT, dossiers, fichiers) sont plus loin et restent intactes ; seule la table de partitions est perdue.

Ce script NE FAIT QUE LIRE la carte. Il cherche le secteur de démarrage FAT32 (signature 55AA + « FAT32 » à l'octet 0x52),
puis fabrique un nouveau secteur 0 dans un FICHIER (par défaut mbr_nouveau.bin). Tu l'écris toi-même ensuite avec dd.

    diskutil list                                     # repère la carte : /dev/diskN (JAMAIS le disque interne)
    diskutil unmountDisk /dev/diskN
    sudo python3 outils/im1_mbr_repair.py /dev/rdiskN             # lecture seule, écrit mbr_nouveau.bin
    sudo dd if=mbr_nouveau.bin of=/dev/rdiskN bs=512 count=1      # SEULE commande qui écrit, et un seul secteur

Pour s'entraîner sans carte : python3 outils/im1_mbr_repair.py image.img
"""
import argparse, struct, sys

SEC = 512
CANDIDATS = [2048, 8192, 4096, 16384, 32768, 65536, 128, 63, 1, 2, 32, 64, 256, 512, 1024, 4194304 // SEC]


def lire(f, lba):
    f.seek(lba * SEC)
    d = f.read(SEC)
    return d if len(d) == SEC else None


def est_boot_fat32(s):
    return (s is not None and s[510:512] == b'\x55\xaa' and s[0x52:0x5A] == b'FAT32   '
            and struct.unpack_from('<H', s, 0x0B)[0] == SEC and s[0x0D] in (1, 2, 4, 8, 16, 32, 64, 128))


def est_mbr_sain(s):
    if s[510:512] != b'\x55\xaa':
        return False
    for i in range(4):
        e = s[446 + 16 * i: 462 + 16 * i]
        if e[4] != 0 and struct.unpack_from('<I', e, 8)[0] > 0:
            return True
    return False


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('carte', help='/dev/rdiskN (ou un fichier image)')
    ap.add_argument('-o', '--out', default='mbr_nouveau.bin')
    ap.add_argument('--start', type=int, default=None, help='forcer le secteur de départ de la partition (si la recherche échoue)')
    a = ap.parse_args()

    with open(a.carte, 'rb') as f:
        s0 = lire(f, 0)
        if s0 is None:
            sys.exit("Lecture impossible du secteur 0 (sudo ? bon disque ?)")
        print("Secteur 0 actuel : signature %02X%02X" % (s0[510], s0[511]),
              "(MBR avec une partition)" if est_mbr_sain(s0) else "(table de partitions ABSENTE ou abîmée)")
        if est_mbr_sain(s0):
            sys.exit("Le secteur 0 contient déjà une table de partitions valide : rien à réparer, je ne touche à rien.")
        if est_boot_fat32(s0):
            sys.exit("Le secteur 0 est un secteur de démarrage FAT32 (carte sans table de partitions) : pas un MBR à refaire.")
        cands = [a.start] if a.start is not None else CANDIDATS
        trouve = None
        for lba in cands:
            s = lire(f, lba)
            if est_boot_fat32(s):
                trouve = (lba, s)
                break
        if not trouve:
            sys.exit("Aucun secteur de démarrage FAT32 trouvé aux positions habituelles %s.\n"
                     "Si la carte est très abîmée, utilise testdisk (brew install testdisk) ou relance avec --start N." % cands)
    lba, b = trouve
    cachees = struct.unpack_from('<I', b, 0x1C)[0]
    total = struct.unpack_from('<I', b, 0x20)[0]
    octets = struct.unpack_from('<H', b, 0x0B)[0]
    print("Secteur de démarrage FAT32 trouvé au secteur %d (étiquette : %r)" % (lba, b[0x47:0x52].decode('latin1').strip()))
    print("  secteurs de la partition : %d (= %.1f Mo)" % (total, total * octets / 1e6))
    if cachees != lba:
        print("  ATTENTION : le champ « secteurs cachés » du BPB vaut %d, la partition commence au secteur %d (cela marche quand même)" % (cachees, lba))
    if total == 0:
        sys.exit("BPB inattendu (0 secteur) : je m'arrête.")

    mbr = bytearray(SEC)
    e = bytearray(16)
    e[0] = 0x00                       # pas amorçable
    e[1:4] = b'\xfe\xff\xff'          # CHS de début : « utilise le LBA »
    e[4] = 0x0C                       # FAT32 LBA
    e[5:8] = b'\xfe\xff\xff'          # CHS de fin
    struct.pack_into('<II', e, 8, lba, total)
    mbr[446:462] = e
    mbr[510:512] = b'\x55\xaa'
    with open(a.out, 'wb') as g:
        g.write(mbr)
    print("\nNouveau secteur 0 écrit dans %s (512 octets, rien n'a été modifié sur la carte)." % a.out)
    print("Pour l'installer (après diskutil unmountDisk, et en vérifiant le numéro du disque) :")
    print("    sudo dd if=%s of=%s bs=512 count=1" % (a.out, a.carte))


if __name__ == '__main__':
    main()
