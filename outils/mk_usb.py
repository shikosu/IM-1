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
    wr = open(os.path.join(HERE, 'usb_wr.asm'), encoding='utf-8').read()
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
    dec = between(frag, r'^div10:', r'^; =+\n;  8\.')                  # affichage decimal
    # putc (dans le programme principal) serait trop loin pour un CALL (+/-2048) : petit relais local (R2 est libre a cet endroit)
    dec = dec.replace('CALL putc', 'CALL putc_f') + '\nputc_f:  LI   R2, putc\n         JALR R0, R2, 0\n'
    core += dec
    # etape 8 : parties d'ECRITURE (entree libre du dossier, allocation de clusters, FSInfo, mise a jour de l'entree de dossier)
    core += between(frag, r'^fs_slot:', r'^; =+\n;\s+6\.')
    core += between(frag, r'^alloc_one:', r'^fill_sec:')                # alloc_one, chain_free
    core += between(frag, r'^fsi_inv:', r'^; fs_wr :')
    core += between(frag, r'^fw_ent:', r'^; fs_del :')                  # fw_ent ... fw_ret (utilise par kw_wclose)
    core = re.sub(r'^; =+\n;\s+\d\.[^\n]*\n; =+\n', '', core, flags=re.M)
    # --- deux corrections propres a la COPIE pour la cle (le code du moniteur, outils/fs_fragment.asm, n'est pas touche) ---
    # (A) de_kind ignore les fichiers caches (2) et systeme (4) : fs_find ne les verrait pas, « cp /sd/X /usb/X » creerait un DOUBLON de nom. Sur la cle on
    #     n'ignore que les noms longs (0F) et le volume (8) : un fichier cache ou systeme existant est un nom pris (et ls le montre).
    old = '        LLI  R2, 0x0E\n        AND  R3, R1, R2\n        BNE  dk_skip            ; caché (2), système (4) ou volume (8)\n'
    assert core.count(old) == 1, 'mk_usb : de_kind (masque 0x0E) introuvable ou en double'
    core = core.replace(old, '        LLI  R2, 0x08            ; (cle) volume seulement : un fichier cache ou systeme existant est un nom pris\n        AND  R3, R1, R2\n        BNE  dk_skip            ; (cle) volume (8) seulement\n')
    # (C) fat_set : une entree de FAT32 n'a que 28 bits utiles ; les 4 bits de poids fort sont RESERVES et doivent etre conserves.
    #     En FATBUF les octets sont echanges (swap16) : mot haut brut = {octet 2, octet 3}, le quartet reserve est le haut de l'octet 3 = bits 7..4 du mot brut (0x00F0).
    old = '        LI   R2, NXT\n        LW   R1, 1(R2)\n        CALL swap16\n        SW   R1, 1(R4)\n'
    assert core.count(old) == 1, 'mk_usb : fat_set (mot haut) introuvable ou en double'
    core = core.replace(old, '        LI   R2, NXT\n        LW   R1, 1(R2)\n        LI   R3, 0x0FFF         ; (cle) 28 bits seulement ...\n        AND  R1, R1, R3\n'
                        '        CALL swap16\n        LW   R2, 1(R4)          ; ... et le quartet reserve de l\'ancienne entree est conserve (bits 7..4 du mot brut)\n'
                        '        LLI  R3, 0xF0\n        AND  R2, R2, R3\n        OR   R1, R1, R2\n        SW   R1, 1(R4)\n')
    # ce qui doit rester absent : tout appel au moniteur ou a la carte SD
    for bad in ('sd_rdx', 'sd_wrx', 'msg_', 'fp_putc', 'fp_puts', 'fp_getc', 'fp_main', 'fp_parse', 'main', 'parse_hex', 'putsp'):
        if re.search(r'\b' + bad, re.sub(r';[^\n]*', '', core)):
            raise SystemExit(f'mk_usb : le code FAT32 extrait appelle {bad} (ajouter la partie manquante ou la retirer)')
    eqtxt = '; ---- variables et tampons FAT32 de la cle (relogees : le moniteur garde les siens en 0x7C00-0x7EFB) ----\n' + '\n'.join(eq) + '\n'
    cfat = '\n; =============================================================================\n;  Code FAT32 du moniteur (outils/fs_fragment.asm), parties de lecture\n; =============================================================================\n' + core
    cut = main.index('; ---- textes')
    main, texts = main[:cut], main[cut:]               # les textes passent apres le code FAT32 : sinon les CALL (+-2048 mots) ne portent pas
    tramp = """
; ---- tremplins : les routines d'ecriture (usb_wr.asm) sont trop loin pour un CALL (+/-2048) ; R1 n'est pas un argument de ces routines, R7 reste celui de l'appelant ----
t_wopen:  LI   R1, kw_wopen
          JALR R0, R1, 0
t_wapp:   LI   R1, kw_wapp
          JALR R0, R1, 0
t_wclose: LI   R1, kw_wclose
          JALR R0, R1, 0
t_wabort: LI   R1, kw_wabort
          JALR R0, R1, 0
t_wcheck: LI   R1, kw_wcheck
          JALR R0, R1, 0
"""
    out = main.replace('.org 0x1100\n', '.org 0x1100\n\n' + eqtxt, 1) + '\n' + tramp + drv + cfat + '\n' + wr + '\n' + texts
    sim = open(os.path.join(HERE, 'usb_sim_main.asm'), encoding='utf-8').read()
    sim = sim.replace('.org 0x0000\n', '.org 0x0000\n\n' + eqtxt + '\n', 1) + '\n' + drv + cfat + '\n' + wr
    wsim = open(os.path.join(HERE, 'usb_sim_wmain.asm'), encoding='utf-8').read()
    wsim = wsim.replace('.org 0x0000\n', '.org 0x0000\n\n' + eqtxt + '\n', 1) + '\n' + tramp + drv + cfat + '\n' + wr
    return out, sim, wsim



if __name__ == '__main__':
    out, sim, wsim = build()
    targets = {os.path.join(ROOT, 'exemples', 'usb.asm'): out, os.path.join(ROOT, 'exemples', 'usb_fat_sim.asm'): sim,
               os.path.join(ROOT, 'exemples', 'usb_fat_wsim.asm'): wsim}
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
