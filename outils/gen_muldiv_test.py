#!/usr/bin/env python3
"""Génère exemples/muldiv.asm : programme de TEST de MUL/DIV pour la VRAIE carte (ISA v1.1, opcode 0xA).

Le programme contient des vecteurs (a, b, résultat attendu) calculés ICI par le calcul de référence indépendant de
test_muldiv_emu.py. Sur la carte, l'IM-1 exécute la vraie instruction (MUL, MULHU, MULH, DIVU, REMU, DIV, REM) pour
chaque vecteur et compare au résultat attendu. Il affiche une ligne par instruction et, à la fin, OK ou ECHEC.

Lancer :  python3 outils/gen_muldiv_test.py          (réécrit exemples/muldiv.asm)
Puis      python3 outils/mkimx.py exemples/muldiv.asm   ->  exemples/muldiv.imx  (à copier sur la SD en MULDIV.IMX)
"""
import os, random, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from test_muldiv_emu import ref, NAMES

H12 = [0x0000, 0x0001, 0x0002, 0x0003, 0x0007, 0x7FFF, 0x8000, 0x8001, 0xFFFF, 0xFFFE, 0x0100, 0x5555]
ORDER = [0, 1, 2, 4, 5, 6, 7]
LABEL = {0: 'MUL', 1: 'MULHU', 2: 'MULH', 4: 'DIVU', 5: 'REMU', 6: 'DIV', 7: 'REM'}
SHOW = {0: 'MUL   : ', 1: 'MULHU : ', 2: 'MULH  : ', 4: 'DIVU  : ', 5: 'REMU  : ', 6: 'DIV   : ', 7: 'REM   : '}


def tables():
    rnd = random.Random(20261205)
    t = {}
    for fn in ORDER:
        v = [(a, b) for a in H12 for b in H12]
        for n in range(40):
            a, b = rnd.getrandbits(16), rnd.getrandbits(16)
            if n % 3 == 1:
                b &= 0x00FF
            elif n % 3 == 2:
                b &= 0x000F
            v.append((a, b))
        t[fn] = [(a, b, ref(fn, a, b)) for a, b in v]
    return t


def main():
    t = tables()
    total = sum(len(v) for v in t.values())
    o = []
    w = o.append
    w('; =============================================================================')
    w(';  muldiv.asm : TEST DE LA MULTIPLICATION ET DE LA DIVISION SUR LA CARTE (ISA v1.1)')
    w(';')
    w(f';  {total} calculs : MUL MULHU MULH DIVU REMU DIV REM sur des valeurs difficiles (0, 1, 2, 3, 7, 7FFF, 8000, 8001,')
    w(';  FFFF, FFFE, 0100, 5555 combinées deux à deux, dont la division par zéro) et sur des valeurs au hasard.')
    w(';  Les résultats attendus viennent d\'un calcul Python indépendant du matériel et de l\'émulateur.')
    w(';')
    w(';  Affichage : une ligne par instruction, puis « RESULTAT : OK » ou « RESULTAT : ECHEC ».')
    w(';  Les 10 premières erreurs sont détaillées : opération, a, b, résultat obtenu, résultat attendu.')
    w(';')
    w(';  Fichier GÉNÉRÉ par outils/gen_muldiv_test.py : ne pas le modifier à la main.')
    w(';  Lancer : « run muldiv.imx » (carte FAT32)  ou  python3 outils/im1send.py exemples/muldiv.asm')
    w('; =============================================================================')
    w('.org 0x1100')
    w('        PUSH R7')
    w('        LI   R1, m_titre')
    w('        CALL ps')
    for fn in ORDER:
        n = LABEL[fn]
        w('')
        w(f'; ---- {n} : {len(t[fn])} calculs ----')
        w(f'        LI   R1, t_{n}')
        w(f'l_{n}:   LW   R2, 0(R1)            ; drapeau : 1 = un vecteur suit, 0 = fin de la table')
        w(f'        TST  R2')
        w(f'        BEQ  e_{n}')
        w(f'        LW   R2, 1(R1)            ; a')
        w(f'        LW   R3, 2(R1)            ; b')
        w(f'        {n:<5} R5, R2, R3          ; LE CALCUL TESTÉ, fait par le matériel')
        w(f'        LW   R4, 3(R1)            ; résultat attendu')
        w(f'        CMP  R5, R4')
        w(f'        BEQ  n_{n}')
        w(f'        LI   R2, vars')
        w(f'        SW   R5, 2(R2)            ; résultat obtenu (pour l\'affichage)')
        w(f'        LI   R2, nom_{n}')
        w(f'        CALL fail                 ; compte l\'erreur et l\'affiche (les 10 premières)')
        w(f'        LI   R2, vars')
        w(f'        LW   R1, 0(R2)            ; fail a détruit R1 : on le retrouve')
        w(f'n_{n}:   ADDI R1, R1, 4')
        w(f'        B    l_{n}')
        w(f'e_{n}:   LI   R1, nom_{n}')
        w(f'        CALL ps')
        w(f'        LI   R2, vars')
        w(f'        LW   R1, 3(R2)')
        w(f'        CALL ph')
        w(f'        LI   R1, m_cum')
        w(f'        CALL ps')
    w('')
    w('; ---- verdict ----')
    w('        LI   R2, vars')
    w('        LW   R3, 3(R2)')
    w('        TST  R3')
    w('        BNE  echec')
    w('        LI   R1, m_ok')
    w('        CALL ps')
    w('        B    fin')
    w('echec:  LI   R1, m_ko')
    w('        CALL ps')
    w('fin:    POP  R7')
    w('        RET')
    w('')
    w('; ---- fail : R1 = adresse du vecteur, R2 = nom (chaîne), R5 = résultat obtenu (déjà rangé dans vars+2) ----')
    w('fail:   PUSH R7')
    w('        LI   R3, vars')
    w('        SW   R1, 0(R3)            ; vars+0 = adresse du vecteur')
    w('        SW   R2, 1(R3)            ; vars+1 = nom de l\'opération')
    w('        LW   R4, 3(R3)')
    w('        INC  R4')
    w('        SW   R4, 3(R3)            ; vars+3 = nombre d\'erreurs')
    w('        LLI  R5, 10')
    w('        CMP  R5, R4')
    w('        BLTU fl_end               ; plus de 10 erreurs : on compte seulement')
    w('        LI   R1, m_err')
    w('        CALL ps')
    w('        LI   R3, vars')
    w('        LW   R1, 1(R3)')
    w('        CALL ps')
    w('        LI   R1, m_a')
    w('        CALL ps')
    w('        LI   R3, vars')
    w('        LW   R2, 0(R3)')
    w('        LW   R1, 1(R2)')
    w('        CALL ph                   ; a')
    w('        LI   R1, m_b')
    w('        CALL ps')
    w('        LI   R3, vars')
    w('        LW   R2, 0(R3)')
    w('        LW   R1, 2(R2)')
    w('        CALL ph                   ; b')
    w('        LI   R1, m_got')
    w('        CALL ps')
    w('        LI   R3, vars')
    w('        LW   R1, 2(R3)')
    w('        CALL ph                   ; obtenu')
    w('        LI   R1, m_exp')
    w('        CALL ps')
    w('        LI   R3, vars')
    w('        LW   R2, 0(R3)')
    w('        LW   R1, 3(R2)')
    w('        CALL ph                   ; attendu')
    w('        LLI  R1, 13')
    w('        CALL pc')
    w('fl_end: POP  R7')
    w('        RET')
    w('')
    w('; ---- appels du moniteur (table de saut : putc 0x10, puts 0x12, print_hex16 0x13) ----')
    for name, ent in (('pc', 0x10), ('ps', 0x12), ('ph', 0x13)):
        w(f'{name}:     PUSH R7')
        w(f'        LLI  R5, 0x{ent:02X}')
        w(f'        JALR R7, R5, 0')
        w(f'        POP  R7')
        w(f'        RET')
    w('')
    w('; ---- textes ----')
    w('m_titre: .string "Test MUL/DIV (ISA v1.1) : ' + str(total) + ' calculs\\r"')
    w('m_err:   .string "ERREUR "')
    w('m_a:     .string "a="')
    w('m_b:     .string " b="')
    w('m_got:   .string " obtenu="')
    w('m_exp:   .string " attendu="')
    w('m_cum:   .string " erreur(s) en tout\\r"')
    w('m_ok:    .string "RESULTAT : OK, tout est juste\\r"')
    w('m_ko:    .string "RESULTAT : ECHEC (voir les lignes ERREUR)\\r"')
    for fn in ORDER:
        w(f'nom_{LABEL[fn]}: .string "{SHOW[fn]}"')
    w('')
    w('; ---- variables : +0 adresse du vecteur, +1 nom, +2 résultat obtenu, +3 nombre d\'erreurs ----')
    w('vars:   .word 0, 0, 0, 0')
    for fn in ORDER:
        n = LABEL[fn]
        w('')
        w(f'; table {n} : drapeau, a, b, attendu   (puis un 0 final)')
        w(f't_{n}:')
        for i in range(0, len(t[fn]), 2):
            row = t[fn][i:i + 2]
            w('        .word ' + ', '.join(f'1, 0x{a:04X}, 0x{b:04X}, 0x{r:04X}' for a, b, r in row))
        w('        .word 0')
    out = os.path.join(HERE, '..', 'exemples', 'muldiv.asm')
    open(out, 'w', encoding='utf-8').write('\n'.join(o) + '\n')
    print(f'{os.path.normpath(out)} : {total} calculs')


if __name__ == '__main__':
    main()
