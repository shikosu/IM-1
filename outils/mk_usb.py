#!/usr/bin/env python3
"""mk_usb.py : fabrique exemples/usb.asm (etape 7, rapport 15 §19).

Assemble en UN fichier : outils/usb_main.asm (programme : ligne de commande, ls, cp, lecture de la cle par les registres DSK_*)
et le code FAT32 du moniteur (outils/fs_fragment.asm : montage, FAT, repertoire racine, noms 8.3, affichage decimal) dont on
prend les parties de LECTURE. Les variables et les tampons FAT sont RELOGES (0x2E00..., 0x7A00, 0x7B00) pour ne pas se marcher
sur ceux du moniteur : la copie lit la cle avec ce code-ci ET ecrit la SD avec le code du moniteur (API 0x15), en meme temps.
Usage : python3 outils/mk_usb.py            (ecrit exemples/usb.asm et exemples/usb_fat_sim.asm)   |  python3 outils/mk_usb.py --check
"""
import os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
OLD_LO, OLD_HI, NEW_BASE = 0x7EA0, 0x7EFB, 0x2E00
SECBUF2, FATBUF2 = 0x7A00, 0x7B00


def between(text, start_re, end_re):
    a = re.search(start_re, text, re.M)
    b = re.search(end_re, text[a.end():], re.M)
    if not a or not b:
        raise SystemExit(f'mk_usb : repere introuvable ({start_re!r} / {end_re!r})')
    # recule au debut du bloc de commentaires qui precede le repere de fin
    return text[a.start():a.end() + b.start()]


def build():
    frag = open(os.path.join(HERE, 'fs_fragment.asm'), encoding='utf-8').read()
    main = open(os.path.join(HERE, 'usb_main.asm'), encoding='utf-8').read()
    drv = open(os.path.join(HERE, 'usb_drv.asm'), encoding='utf-8').read()
    # --- equ : variables relogees
    eq = []
    for m in re.finditer(r'^\.equ\s+(\w+),\s+(0x[0-9A-Fa-f]+)', frag, re.M):
        name, val = m.group(1), int(m.group(2), 16)
        if OLD_LO <= val <= OLD_HI:
            eq.append(f'.equ {name + ",":<9} 0x{val - OLD_LO + NEW_BASE:04X}')
        elif name.startswith('E_'):
            eq.append(f'.equ {name + ",":<9} 0x{val:04X}')
    eq.insert(0, f'.equ SECBUF,  0x{SECBUF2:04X}          ; secteur de la cle (donnees, repertoire, secteur de demarrage)')
    eq.insert(1, f'.equ FATBUF,  0x{FATBUF2:04X}          ; secteur de FAT de la cle')
    # --- code FAT32 : on prend les parties de lecture
    core = between(frag, r'^m32cp:', r'^lba_rd:')                       # nombres de 32 bits, swap16
    core += between(frag, r'^sb_get:', r'^fs_slot:')                    # octets d'un secteur, montage, FAT, repertoire, noms
    core += between(frag, r'^div10:', r'^; =+\n;  8\.')                 # affichage decimal
    core = re.sub(r'^; =+\n;\s+\d\.[^\n]*\n; =+\n', '', core, flags=re.M)
    # ce qui doit rester absent : tout appel au moniteur ou a la carte SD
    for bad in ('sd_rdx', 'sd_wrx', 'msg_', 'fp_putc', 'fp_puts', 'fp_getc', 'fp_main', 'fp_parse', 'main', 'parse_hex', 'putsp'):
        if re.search(r'\b' + bad, re.sub(r';[^\n]*', '', core)):
            raise SystemExit(f'mk_usb : le code FAT32 extrait appelle {bad} (ajouter la partie manquante ou la retirer)')
    eqtxt = '; ---- variables et tampons FAT32 de la cle (relogees : le moniteur garde les siens en 0x7C00-0x7EFB) ----\n' + '\n'.join(eq) + '\n'
    cfat = '\n; =============================================================================\n;  Code FAT32 du moniteur (outils/fs_fragment.asm), parties de lecture\n; =============================================================================\n' + core
    cut = main.index('; ---- textes')
    main, texts = main[:cut], main[cut:]               # les textes passent apres le code FAT32 : sinon les CALL (+-2048 mots) ne portent pas
    out = main.replace('.org 0x1100\n', '.org 0x1100\n\n' + eqtxt, 1) + '\n' + drv + cfat + '\n' + texts
    sim = open(os.path.join(HERE, 'usb_sim_main.asm'), encoding='utf-8').read()
    sim = sim.replace('.org 0x0000\n', '.org 0x0000\n\n' + eqtxt + '\n', 1) + '\n' + drv + cfat
    return out, sim



if __name__ == '__main__':
    out, sim = build()
    targets = {os.path.join(ROOT, 'exemples', 'usb.asm'): out, os.path.join(ROOT, 'exemples', 'usb_fat_sim.asm'): sim}
    rc = 0
    for dst, text in targets.items():
        if '--check' in sys.argv:
            old = open(dst, encoding='utf-8').read() if os.path.exists(dst) else ''
            print(os.path.basename(dst), 'a jour' if old == text else 'PAS a jour')
            rc |= (old != text)
        else:
            open(dst, 'w', encoding='utf-8').write(text)
            print(f'{dst} : {len(text.splitlines())} lignes')
    sys.exit(rc)
