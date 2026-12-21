#!/usr/bin/env python3
"""im1put.py : envoie des fichiers par le câble USB (UART) et les range sur la carte SD de l'IM-1, quelle que soit leur taille.

  python3 outils/im1put.py FILM.IMX TETO10.IMV               détecte le port, envoie les fichiers l'un après l'autre
  python3 outils/im1put.py TETO10.IMV -p /dev/cu.usbserial-XXXX1

115 200 bauds = 11 Ko/s au mieux : compter environ 2 minutes par Mo, relecture comprise. Un fichier du même nom est remplacé, mais
seulement quand le nouveau est complet. (Pour un gros film, copier avec un lecteur de carte sur le Mac reste bien plus rapide.)
Il ne faut PAS qu'un autre programme (screen…) utilise le port en même temps.

Comment ça marche : le script met un petit programme en RAM (comme im1send.py) et le lance. L'IM-1 répond « R » (prête). Le Mac envoie
des blocs : nombre d'octets (0 à 4 096), données, 2 sommes de contrôle ; tout en mots de 16 bits, octet haut d'abord. L'IM-1 écrit le
bloc sur la SD puis répond « . », ou « N » s'il est abîmé (le Mac le renvoie), ou « Xnnnn » (erreur). Elle ne reçoit rien pendant
qu'elle écrit : sa FIFO ne garde que 16 octets. Un bloc vide termine : elle ferme le fichier (« F »), le RELIT sur la carte et
renvoie « V » + les 2 sommes, que le Mac compare à celles du fichier d'origine.
"""
import argparse
import os
import re
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import im1send
from im1send import Link, LinkError

BLOC = 4096
ADR = 0x1100
ERREURS = {0x1001: 'la carte SD n\'est pas en FAT32', 0x1003: 'nom refusé', 0x1004: 'dossier plein', 0x1005: 'carte SD pleine',
           0x1008: 'ce nom est celui d\'un dossier', 0x00F0: 'plus rien reçu du Mac'}
RECEPTEUR = r"""
.org 0x1100
.equ BUF, 0x2000              ; 2 048 mots
.equ V,   0x2F00              ; +0/+1 sommes en cours, +2/+3 sommes du bloc, +4 octets du bloc, +5 fin du bloc
start:  PUSH R7
        PUSH R4
        PUSH R5
        MOV  R1, R0           ; monter la carte
        CALL api
        TST  R1
        BNE  err
        LLI  R1, 1            ; choisir le nom
        LI   R2, nom
        CALL api
        TST  R1
        BNE  err
        LLI  R1, 8            ; créer
        CALL api
        TST  R1
        BNE  err
        LLI  R1, 0x52         ; « R » : prête
        CALL putc
bk:     LI   R3, V            ; ---- un bloc ----
        SW   R0, 0(R3)
        SW   R0, 1(R3)
        LLI  R5, 255          ; ≈ 20 s pour le 1er octet
        CALL getw
        TST  R2
        BEQ  bk_n
        LLI  R2, 255
        CMP  R5, R2
        BNE  bad
        LI   R1, 0x00F0
        J    err
bk_n:   LI   R3, V
        SW   R1, 4(R3)
        LI   R2, 4097
        CMP  R1, R2
        BGEU bad
        LLI  R2, 1
        SRL  R1, R1, R2
        LI   R4, BUF
        ADD  R1, R1, R4
        SW   R1, 5(R3)
bk_l:   LI   R3, V
        LW   R1, 5(R3)
        CMP  R4, R1
        BEQ  bk_s
        CALL getw
        TST  R2
        BNE  bad
        SW   R1, 0(R4)
        ADDI R4, R4, 1
        J    bk_l
bk_s:   LW   R1, 0(R3)        ; sommes attendues
        SW   R1, 2(R3)
        LW   R1, 1(R3)
        SW   R1, 3(R3)
        CALL getw
        TST  R2
        BNE  bad
        LI   R3, V
        LW   R2, 2(R3)
        CMP  R1, R2
        BNE  bad
        CALL getw
        TST  R2
        BNE  bad
        LI   R3, V
        LW   R2, 3(R3)
        CMP  R1, R2
        BNE  bad
        LW   R4, 4(R3)
        TST  R4
        BEQ  fin
        LLI  R1, 9            ; ajouter au fichier
        LI   R2, BUF
        MOV  R3, R0
        CALL api
        TST  R1
        BNE  err
        LLI  R1, 0x2E         ; « . »
        CALL putc
        J    bk
bad:    LLI  R5, 1            ; bloc abîmé : attendre le silence, puis « N »
        CALL getb
        TST  R1
        BGE  bad
        LLI  R1, 0x4E
        CALL putc
        J    bk
err:    PUSH R1
        LLI  R1, 0x58         ; « X » + code (pas une lettre de l'hexadécimal)
        CALL putc
        POP  R1
        CALL phex
        J    sort
fin:    LLI  R1, 10           ; fermer
        CALL api
        TST  R1
        BNE  err
        LLI  R1, 0x46         ; « F »
        CALL putc
        LI   R3, V
        SW   R0, 0(R3)
        SW   R0, 1(R3)
        LLI  R1, 6            ; relire sur la carte
        CALL api
        TST  R1
        BNE  err
re_l:   LLI  R1, 7
        LI   R2, BUF
        MOV  R3, R0
        LI   R4, 2048
        CALL api
        TST  R1
        BNE  err
        TST  R2
        BEQ  re_f
        LI   R4, BUF
        ADD  R5, R4, R2
        LI   R3, V
        LW   R2, 0(R3)
        LW   R7, 1(R3)
re_s:   LW   R1, 0(R4)
        ADD  R2, R2, R1
        ADD  R7, R7, R2
        ADDI R4, R4, 1
        CMP  R4, R5
        BNE  re_s
        SW   R2, 0(R3)
        SW   R7, 1(R3)
        J    re_l
re_f:   LLI  R1, 0x56         ; « V » + les 2 sommes
        CALL putc
        LI   R3, V
        LW   R1, 0(R3)
        CALL phex
        LI   R3, V
        LW   R1, 1(R3)
        CALL phex
sort:   LLI  R1, 13
        CALL putc
        POP  R5
        POP  R4
        POP  R7
        RET

; getw : 2 octets → R1, ajoutés aux sommes ; R2 = 0, ou 1 si rien n'arrive. R5 = patience pour le 1er octet, puis 8 (≈ 0,5 s).
getw:   PUSH R7
        CALL getb
        TST  R1
        BLT  gw_t
        LLI  R5, 8
        LLI  R2, 8
        SLL  R1, R1, R2
        PUSH R1
        CALL getb
        POP  R2
        TST  R1
        BLT  gw_t
        OR   R1, R1, R2
        LI   R3, V
        LW   R2, 0(R3)
        ADD  R2, R2, R1
        SW   R2, 0(R3)
        LW   R7, 1(R3)
        ADD  R7, R7, R2
        SW   R7, 1(R3)
        MOV  R2, R0
        POP  R7
        RET
gw_t:   LLI  R2, 1
        POP  R7
        RET
; getb : 1 octet → R1, ou 0xFFFF si rien n'arrive (R5 × ≈ 0,07 s).
getb:   PUSH R7
        PUSH R5
        LI   R2, 0xF040
        LLI  R7, 1
gb_o:   ADDI R3, R0, -1
gb_i:   LW   R1, 0(R2)
        AND  R1, R1, R7
        BNE  gb_y
        ADDI R3, R3, -1
        BNE  gb_i
        ADDI R5, R5, -1
        BNE  gb_o
        ADDI R1, R0, -1
        J    gb_r
gb_y:   LW   R1, 1(R2)
        LLI  R2, 0xFF
        AND  R1, R1, R2
gb_r:   POP  R5
        POP  R7
        RET
api:    PUSH R7
        LLI  R5, 0x15
        JALR R7, R5, 0
        POP  R7
        RET
putc:   PUSH R7
        LLI  R2, 0x10
        JALR R7, R2, 0
        POP  R7
        RET
phex:   PUSH R7
        LLI  R2, 0x13
        JALR R7, R2, 0
        POP  R7
        RET
"""


def recepteur(nom):
    from im1asm import Asm
    mem = Asm(RECEPTEUR + f'nom: .string "{nom}"\n').assemble()
    a = sorted(mem)
    assert a == list(range(ADR, ADR + len(a))) and a[-1] < 0x2000
    return [mem[x] & 0xFFFF for x in a]


def sommes(octets):
    """Les 2 sommes de contrôle (modulo 65 536) : somme des mots, somme des sommes partielles (elle voit aussi l'ordre)."""
    s1 = s2 = 0
    for k in range(0, len(octets), 2):
        s1 += octets[k] << 8 | octets[k + 1]
        s2 += s1
    return s1 & 0xFFFF, s2 & 0xFFFF


def bloc(donnees):
    b = len(donnees).to_bytes(2, 'big') + donnees
    s1, s2 = sommes(b)
    return b + s1.to_bytes(2, 'big') + s2.to_bytes(2, 'big')


def reponse(link, motif, delai):
    """Attend une réponse de l'IM-1 (expression régulière) ; « X » + code = erreur."""
    r = []

    def vu():
        d = bytes(link.rx)
        e = re.search(rb'X([0-9A-Fa-f]{4})', d)
        if e:
            c = int(e[1], 16)
            raise LinkError(f'l\'IM-1 répond : erreur {c:04X}' + (f' ({ERREURS[c]})' if c in ERREURS else ''))
        m = re.search(motif, d)
        if m:
            r.append(m)
        return bool(m)
    if not link.wait(vu, delai):
        raise LinkError('l\'IM-1 ne répond plus (appuie sur S1, puis recommence)')
    link.clear()
    return r[0]


def envoyer(link, chemin, montrer=True):
    nom, d = os.path.basename(chemin).upper(), open(chemin, 'rb').read()
    if not re.fullmatch(im1send.NAME_RE, nom):
        raise SystemExit(f'erreur : « {nom} » n\'est pas un nom 8.3 (8 caractères, un point, 3 caractères)')
    if len(d) % 2 or not d:
        raise SystemExit(f'erreur : {nom} est vide ou a un nombre impair d\'octets')
    im1send.upload(link, ADR, recepteur(nom), 2, False)
    link.clear()
    link.send(b'g %04X\r' % ADR)
    reponse(link, rb'\nR', 15)
    t0, renvois = time.monotonic(), 0
    for p in [*range(0, len(d), BLOC), len(d)]:                    # le dernier bloc est vide : fin du fichier
        essais = 0
        while True:
            link.send(bloc(d[p:p + BLOC]))
            if reponse(link, rb'[.NF]', 30)[0] != b'N':
                break
            essais, renvois = essais + 1, renvois + 1
            if essais == 5:
                raise LinkError('le même bloc arrive abîmé 5 fois de suite')
        if montrer and p < len(d):
            fait = min(p + BLOC, len(d))
            reste = (time.monotonic() - t0) / fait * (len(d) - fait)
            print(f'\r  {nom} : {100 * fait // len(d):3} %, encore {reste:4.0f} s ', end='', flush=True)
    if montrer:
        print(f'\r  {nom} : relecture sur la carte SD…   ', end='', flush=True)
    m = reponse(link, rb'V([0-9A-Fa-f]{4})\s*([0-9A-Fa-f]{4})', 60 + len(d) / 20_000)
    if (int(m[1], 16), int(m[2], 16)) != sommes(d):
        raise LinkError(f'{nom} est écrit, mais sa relecture ne donne pas le même contenu : recommence l\'envoi')
    if not im1send.sync(link):
        raise LinkError('le fichier est bien écrit, mais le moniteur ne répond plus (appuie sur S1)')
    print(f'\r  {nom} : écrit et vérifié, {len(d)} octets en {time.monotonic() - t0:.0f} s, {renvois} bloc(s) renvoyé(s)', flush=True)
    return renvois


if __name__ == '__main__':
    ap = argparse.ArgumentParser(description='Envoie des fichiers par le câble et les range sur la carte SD de l\'IM-1.')
    ap.add_argument('fichiers', nargs='+')
    ap.add_argument('-p', '--port', help='port série (par défaut : détecté tout seul)')
    a = ap.parse_args()
    port = a.port or im1send.choose_port()
    if im1send.port_user(port):
        raise SystemExit(f'erreur : {port} est occupé par « {im1send.port_user(port)} » : ferme-le (dans screen : Ctrl-A puis K puis Y)')
    print(f'port : {port}')
    try:
        link = Link(port)
        if not im1send.sync(link):
            raise LinkError('le moniteur ne répond pas (appuie sur S1 sur la carte, ou essaie l\'autre port)')
        for f in a.fichiers:
            envoyer(link, f)
        link.close()
    except LinkError as e:
        raise SystemExit(f'\nerreur : {e}')
