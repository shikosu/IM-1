#!/usr/bin/env python3
"""Génère exemples/sdram_test.asm : TEST DE LA SDRAM DEPUIS L'IM-1 (phase M5 du rapport 08).

Le programme passe par les fenêtres 0xA000 et 0xC000 et les registres BANK0/BANK1/SDRAM_STAT, comme le fera le
futur compilateur. Il vérifie :
  1. les registres : SDRAM_STAT = 1 ; BANK0 et BANK1 se relisent sur 9 bits seulement (écrire 0xFFFF relit 0x01FF) ;
  2. les bords des fenêtres (offsets 0, 1, 0x1FFE, 0x1FFF) avec BANK0 = BANK1 : la même donnée est vue par les 2 fenêtres ;
  3. deux passages sur les banques testées (STARTn..START+NB-1), 8 192 mots chacune :
       passage 1 : écriture par la fenêtre 0, relecture par la fenêtre 1, motif v = i XOR (banque x 0x9E37)
       passage 2 : écriture par la fenêtre 1, relecture par la fenêtre 0, motif inversé (~v)
     Le motif dépend de la banque (0x9E37 est impair : deux banques n'ont jamais le même motif) : une banque qui se
     replie sur une autre, une adresse collée ou un bit bloqué sont vus. Toutes les banques sont écrites AVANT d'être relues.

Réglages (le fichier livré teste les 512 banques = les 8 Mo en entier, environ 20 s sur la carte) :
    python3 outils/gen_sdram_test.py                    -> exemples/sdram_test.asm
    python3 outils/gen_sdram_test.py --start 509 --nb 3 --nw 256 -o build/x.asm      (version courte pour les simulations)
Affichage : titre, une ligne par passage, les 10 premières erreurs en détail, puis RESULTAT : OK ou ECHEC.
"""
import argparse, os, sys

ap = argparse.ArgumentParser()
ap.add_argument('--start', type=int, default=0, help='première banque testée (0..511)')
ap.add_argument('--nb', type=int, default=512, help='nombre de banques testées')
ap.add_argument('--nw', type=int, default=8192, help='mots testés par banque (1..8192)')
ap.add_argument('-o', '--out', default=None)
a = ap.parse_args()
assert 0 <= a.start and a.start + a.nb <= 512 and a.nb >= 1 and 1 <= a.nw <= 8192
START, NB, NW = a.start, a.nb, a.nw
full = (START == 0 and NB == 512 and NW == 8192)
out = a.out or os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'exemples', 'sdram_test.asm')

src = f'''; =============================================================================
;  sdram_test.asm : TEST DE LA SDRAM DEPUIS L'IM-1 (phase M5, rapport 08)
;
;  Teste les fenetres 0xA000 (BANK0) et 0xC000 (BANK1), les registres BANK0 0xF060, BANK1 0xF061, SDRAM_STAT 0xF062.
;  Banques testees : {START} a {START + NB - 1} ({NB} banques de 8192 mots{', soit les 8 Mo en entier' if full else ', test partiel'}), {NW} mots par banque.
;
;    1. registres : SDRAM_STAT = 1 ; BANK0 et BANK1 sur 9 bits (ecrire 0xFFFF relit 0x01FF)
;    2. bords des fenetres (offsets 0, 1, 0x1FFE, 0x1FFF) avec BANK0 = BANK1 : les 2 fenetres voient la meme donnee
;    3. passage 1 : ecriture par la fenetre 0, relecture par la fenetre 1, motif v = i XOR (banque x 0x9E37)
;       passage 2 : ecriture par la fenetre 1, relecture par la fenetre 0, motif inverse
;       (toutes les banques sont ecrites AVANT d'etre relues : une banque repliee sur une autre est vue)
;
;  Affichage : une ligne par etape, les 10 premieres erreurs en detail, puis « RESULTAT : OK » ou « RESULTAT : ECHEC ».
;  Le programme affiche aussi sa duree en millisecondes (4 chiffres hexa).
;
;  Fichier GENERE par outils/gen_sdram_test.py : ne pas le modifier a la main.
;  Lancer : « run sdram_test.imx » (carte FAT32)  ou  python3 outils/im1send.py exemples/sdram_test.asm
; =============================================================================
.org 0x1100
.equ BANK0, 0xF060
.equ BANK1, 0xF061
.equ STAT,  0xF062
.equ TIMER, 0xF020
.equ WIN0,  0xA000
.equ WIN1,  0xC000

        PUSH R7
        LI   R1, m_titre
        CALL ps
        LI   R2, TIMER
        LW   R1, 0(R2)
        LI   R2, vars
        SW   R1, 7(R2)            ; vars+7 = heure de depart (ms)

; ---- 1. registres ----
        LI   R2, STAT
        LW   R1, 0(R2)
        LLI  R3, 1
        CMP  R1, R3
        BEQ  t1a
        LI   R1, m_stat
        CALL fail1
t1a:    LI   R2, BANK0
        LI   R3, 0xFFFF
        SW   R3, 0(R2)
        LW   R1, 0(R2)
        LI   R3, 0x01FF
        CMP  R1, R3
        BEQ  t1b
        LI   R1, m_b0
        CALL fail1
t1b:    LI   R2, BANK1
        LI   R3, 0xFFFF
        SW   R3, 0(R2)
        LW   R1, 0(R2)
        LI   R3, 0x01FF
        CMP  R1, R3
        BEQ  t1c
        LI   R1, m_b1
        CALL fail1
t1c:    LI   R1, m_reg
        CALL ps

; ---- 2. bords des fenetres, BANK0 = BANK1 = 5 ----
        LLI  R3, 5
        LI   R2, BANK0
        SW   R3, 0(R2)
        LI   R2, BANK1
        SW   R3, 0(R2)
        LI   R1, edge_tab         ; 4 couples (offset, valeur)
        LLI  R5, 4
e_w:    LW   R2, 0(R1)
        LW   R3, 1(R1)
        LI   R4, WIN0
        ADD  R4, R4, R2
        SW   R3, 0(R4)            ; ecriture par la fenetre 0
        ADDI R1, R1, 2
        DEC  R5
        BNE  e_w
        LI   R1, edge_tab
        LLI  R5, 4
e_r:    LW   R2, 0(R1)
        LW   R3, 1(R1)
        LI   R4, WIN1
        ADD  R4, R4, R2
        LW   R4, 0(R4)            ; relecture par la fenetre 1
        CMP  R4, R3
        BEQ  e_ok
        PUSH R1
        PUSH R5
        LI   R1, m_edge
        CALL fail1
        POP  R5
        POP  R1
e_ok:   ADDI R1, R1, 2
        DEC  R5
        BNE  e_r
        LI   R1, m_edg
        CALL ps

; ---- 3. passage 1 : ecriture fenetre 0, relecture fenetre 1, motif v ----
        LI   R2, vars
        LI   R1, BANK0
        SW   R1, 2(R2)            ; vars+2 = registre de banque d'ecriture
        LI   R1, WIN0
        SW   R1, 3(R2)            ; vars+3 = fenetre d'ecriture
        LI   R1, BANK1
        SW   R1, 4(R2)            ; vars+4 = registre de banque de lecture
        LI   R1, WIN1
        SW   R1, 5(R2)            ; vars+5 = fenetre de lecture
        LLI  R1, 0
        SW   R1, 6(R2)            ; vars+6 = masque du motif (0 ou 0xFFFF)
        LI   R1, m_p1
        CALL ps
        CALL swrite
        CALL sverify
        CALL report

; ---- passage 2 : ecriture fenetre 1, relecture fenetre 0, motif inverse ----
        LI   R2, vars
        LI   R1, BANK1
        SW   R1, 2(R2)
        LI   R1, WIN1
        SW   R1, 3(R2)
        LI   R1, BANK0
        SW   R1, 4(R2)
        LI   R1, WIN0
        SW   R1, 5(R2)
        LI   R1, 0xFFFF
        SW   R1, 6(R2)
        LI   R1, m_p2
        CALL ps
        CALL swrite
        CALL sverify
        CALL report

; ---- verdict et duree ----
        LI   R2, vars
        LW   R1, 1(R2)
        TST  R1
        BNE  v_ko
        LI   R1, m_ok
        B    v_fin
v_ko:   LI   R1, m_ko
v_fin:  CALL ps
        LI   R2, TIMER
        LW   R1, 0(R2)
        LI   R2, vars
        LW   R3, 7(R2)
        SUB  R1, R1, R3
        PUSH R1
        LI   R1, m_dur
        CALL ps
        POP  R1
        CALL ph
        LI   R1, m_ms
        CALL ps
        POP  R7
        RET

; ---- ecrit le motif dans les banques START..START+NB-1 (fenetre et registre choisis par vars+2, vars+3) ----
swrite: PUSH R7
        LI   R2, vars
        LI   R1, {START}
        SW   R1, 0(R2)            ; vars+0 = banque en cours
sw_b:   LI   R2, vars
        LW   R3, 2(R2)
        LW   R1, 0(R2)
        SW   R1, 0(R3)            ; BANKn = banque
        LI   R5, 0x9E37
        MUL  R4, R1, R5
        LW   R5, 6(R2)
        XOR  R4, R4, R5           ; R4 = K = banque x 0x9E37 XOR masque
        LW   R1, 3(R2)            ; R1 = adresse de la fenetre
        LI   R2, {NW - 1}         ; R2 = i, de NW-1 a 0
sw_i:   ADD  R3, R1, R2
        XOR  R5, R2, R4           ; valeur = i XOR K
        SW   R5, 0(R3)
        DEC  R2
        BGE  sw_i
        LI   R2, vars
        LW   R1, 0(R2)
        INC  R1
        SW   R1, 0(R2)
        LI   R3, {START + NB}
        CMP  R1, R3
        BNE  sw_b
        POP  R7
        RET

; ---- relit et compare (registre et fenetre de lecture : vars+4, vars+5) ----
sverify: PUSH R7
        LI   R2, vars
        LI   R1, {START}
        SW   R1, 0(R2)
sv_b:   LI   R2, vars
        LW   R3, 4(R2)
        LW   R1, 0(R2)
        SW   R1, 0(R3)
        LI   R5, 0x9E37
        MUL  R4, R1, R5
        LW   R5, 6(R2)
        XOR  R4, R4, R5
        LW   R1, 5(R2)
        LI   R2, {NW - 1}
sv_i:   ADD  R3, R1, R2
        LW   R5, 0(R3)            ; LA LECTURE TESTEE
        XOR  R3, R2, R4           ; valeur attendue
        CMP  R5, R3
        BNE  sv_bad
sv_n:   DEC  R2
        BGE  sv_i
        LI   R2, vars
        LW   R1, 0(R2)
        INC  R1
        SW   R1, 0(R2)
        LI   R3, {START + NB}
        CMP  R1, R3
        BNE  sv_b
        POP  R7
        RET
sv_bad: PUSH R1
        PUSH R2
        PUSH R3
        PUSH R4
        PUSH R5
        CALL err
        POP  R5
        POP  R4
        POP  R3
        POP  R2
        POP  R1
        B    sv_n

; ---- erreur de lecture : compte, et detaille les 10 premieres (R1..R5 sont sur la pile) ----
err:    PUSH R7                   ; pile : +0 R7, +1 obtenu, +2 K, +3 attendu, +4 i, +5 fenetre
        LI   R2, vars
        LW   R1, 1(R2)
        INC  R1
        SW   R1, 1(R2)
        LLI  R3, 10
        CMP  R3, R1
        BLTU er_end               ; plus de 10 erreurs : on compte seulement
        LI   R1, m_err
        CALL ps
        LI   R2, vars
        LW   R1, 0(R2)
        CALL ph                   ; banque
        LI   R1, m_off
        CALL ps
        LW   R1, 4(R6)
        CALL ph                   ; offset dans la banque
        LI   R1, m_exp
        CALL ps
        LW   R1, 3(R6)
        CALL ph                   ; attendu
        LI   R1, m_got
        CALL ps
        LW   R1, 1(R6)
        CALL ph                   ; obtenu
        LLI  R1, 13
        CALL pc
er_end: POP  R7
        RET

; ---- erreur simple : R1 = texte ----
fail1:  PUSH R7
        LI   R2, vars
        LW   R3, 1(R2)
        INC  R3
        SW   R3, 1(R2)
        CALL ps
        POP  R7
        RET

; ---- bilan apres un passage ----
report: PUSH R7
        LI   R1, m_cum
        CALL ps
        LI   R2, vars
        LW   R1, 1(R2)
        CALL ph
        LI   R1, m_cum2
        CALL ps
        POP  R7
        RET

; ---- appels du moniteur (table de saut : putc 0x10, puts 0x12, print_hex16 0x13) ----
pc:     PUSH R7
        LLI  R5, 0x10
        JALR R7, R5, 0
        POP  R7
        RET
ps:     PUSH R7
        LLI  R5, 0x12
        JALR R7, R5, 0
        POP  R7
        RET
ph:     PUSH R7
        LLI  R5, 0x13
        JALR R7, R5, 0
        POP  R7
        RET

; ---- textes ----
m_titre: .string "Test SDRAM (fenetres 0xA000 et 0xC000) : banques {START} a {START + NB - 1}\\r"
m_stat:  .string "ERREUR SDRAM_STAT n'est pas 1\\r"
m_b0:    .string "ERREUR BANK0 : 0xFFFF devrait se relire 0x01FF\\r"
m_b1:    .string "ERREUR BANK1 : 0xFFFF devrait se relire 0x01FF\\r"
m_reg:   .string "registres : fait\\r"
m_edge:  .string "ERREUR bord de fenetre : la fenetre 1 ne voit pas ce que la fenetre 0 a ecrit\\r"
m_edg:   .string "bords des fenetres : fait\\r"
m_p1:    .string "passage 1 (ecriture fenetre 0, lecture fenetre 1) :\\r"
m_p2:    .string "passage 2 (ecriture fenetre 1, lecture fenetre 0, motif inverse) :\\r"
m_err:   .string "ERREUR banque="
m_off:   .string " offset="
m_exp:   .string " attendu="
m_got:   .string " obtenu="
m_cum:   .string "  erreur(s) en tout : "
m_cum2:  .string "\\r"
m_ok:    .string "RESULTAT : OK, la SDRAM est juste\\r"
m_ko:    .string "RESULTAT : ECHEC (voir les lignes ERREUR)\\r"
m_dur:   .string "duree : "
m_ms:    .string " ms (hexa)\\r"

; ---- variables : +0 banque en cours, +1 nombre d'erreurs, +2 reg ecriture, +3 fenetre ecriture,
;      +4 reg lecture, +5 fenetre lecture, +6 masque du motif, +7 heure de depart ----
vars:   .word 0, 0, 0, 0, 0, 0, 0, 0

; bords des fenetres : offset, valeur
edge_tab: .word 0x0000, 0x1111, 0x0001, 0x2222, 0x1FFE, 0x3333, 0x1FFF, 0x4444
'''
os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
open(out, 'w', encoding='utf-8').write(src)
print('ecrit', out, '(banques %d..%d, %d mots par banque)' % (START, START + NB - 1, NW))
