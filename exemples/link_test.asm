; =============================================================================
;  link_test.asm : TEST DE LA LIAISON carte CPU <-> carte E/S (rapport 15, etape 1)
;
;    1. LINK_STAT (0xF0F0) : la carte E/S est-elle prete ?
;    2. LINK_ID (0xF091) doit valoir 0xE501
;    3. bits un par un : 1 << b puis ~(1 << b) dans LINK_TEST (0xF090), 32 valeurs, chaque erreur affichee.
;       Le bus fait 8 bits : un fil AD[n] coupe ou colle touche les bits n ET n+8.
;    4. NOUT x NIN ecritures + relectures de LINK_TEST (16 x 65536 = 1 048 576 par defaut), valeur + 0x9E37 a
;       chaque tour ; un point a l'ecran et les LEDs de la carte E/S comptent les tours exterieurs ;
;       les 4 premieres erreurs sont detaillees
;    5. LINK_CNT, LINK_ERR, LINK_STAT, duree  ->  « RESULTAT : OK » ou « RESULTAT : ECHEC »
;    6. boutons S1 / S2 de la carte E/S recopies sur ses LEDs, jusqu'a une touche (clavier ou UART)
;
;  Lancer : python3 outils/im1send.py exemples/link_test.asm --follow   (Ctrl-C = une touche pour finir)
;  Duree de la partie 4 : environ 3 s.
; =============================================================================
.org 0x1100
.equ STAT,   0xF0F0
.equ TEST,   0xF090           ; +1 LINK_ID, +2 LINK_CNT, +3 LINK_ERR
.equ LEDS,   0xF030           ; +1 BUTTONS
.equ TIMER,  0xF020
.equ KBD,    0xF000           ; +1 KBD_DATA
.equ UART,   0xF040           ; +1 UART_DATA
.equ NOUT,   16               ; tours exterieurs (1 a 255)
.equ NIN,    0                ; tours interieurs : 0 = 65 536

        PUSH R7
        LI   R1, m_titre
        CALL ps

; ---- 1. la carte est-elle prete ? ----
        LI   R2, STAT
        LW   R1, 0(R2)
        LI   R2, vars
        SW   R1, 0(R2)
        LI   R1, m_stat
        CALL ps
        LI   R2, vars
        LW   R1, 0(R2)
        CALL ph
        CALL nl
        LI   R2, vars
        LW   R1, 0(R2)
        LLI  R3, 1
        AND  R1, R1, R3
        BNE  rdy_ok
        LI   R1, m_absent
        CALL ps
        POP  R7
        RET

; ---- 2. identifiant ----
rdy_ok: LI   R1, m_id
        CALL ps
        LI   R2, TEST
        LW   R1, 1(R2)
        LI   R2, vars
        SW   R1, 0(R2)
        CALL ph
        LI   R2, vars
        LW   R1, 0(R2)
        LI   R3, 0xE501
        CMP  R1, R3
        BEQ  id_ok
        LI   R1, m_badid
        CALL ps
        B    bits
id_ok:  LI   R1, m_idok
        CALL ps

; ---- 3. bits un par un ----
bits:   LI   R2, vars
        SW   R0, 6(R2)            ; erreurs de cette partie
        LLI  R4, 1                ; 1 << b
b_lp:   MOV  R1, R4
        CALL bit1
        LI   R3, 0xFFFF
        XOR  R1, R4, R3           ; ~(1 << b)
        CALL bit1
        ADD  R4, R4, R4
        BNE  b_lp                 ; apres le bit 15, R4 devient 0
        LI   R2, vars
        LW   R1, 6(R2)
        CMP  R1, R0
        BNE  b_ko
        LI   R1, m_bitsok
        CALL ps
        B    big
b_ko:   LI   R1, m_bitsko
        CALL ps

; ---- 4. la grande boucle ----
big:    LI   R1, m_big
        CALL ps
        LI   R2, vars
        SW   R0, 1(R2)            ; erreurs
        LLI  R1, NOUT
        SW   R1, 2(R2)            ; tours exterieurs restants
        LI   R1, 0x1234
        SW   R1, 3(R2)            ; valeur courante
        LI   R3, TIMER
        LW   R1, 0(R3)
        SW   R1, 7(R2)            ; heure de depart (ms)
outer:  LI   R2, vars
        LW   R3, 3(R2)            ; R3 = valeur
        LI   R5, NIN              ; R5 = tours interieurs restants (0 = 65 536)
        LI   R4, TEST
        LI   R7, 0x9E37
inner:  ADD  R3, R3, R7
        SW   R3, 0(R4)            ; LINK_TEST
        LW   R1, 0(R4)
        CMP  R1, R3
        BNE  bad
next:   DEC  R5
        BNE  inner
        LI   R2, vars
        SW   R3, 3(R2)
        LW   R1, 2(R2)
        DEC  R1
        SW   R1, 2(R2)
        LLI  R3, NOUT
        SUB  R1, R3, R1           ; tours faits
        LI   R3, LEDS
        SW   R1, 0(R3)            ; les LEDs de la carte E/S comptent
        LLI  R1, 0x2E             ; '.'
        CALL pc
        LI   R2, vars
        LW   R1, 2(R2)
        CMP  R1, R0
        BNE  outer
        CALL nl

; ---- 5. bilan ----
        LI   R3, TIMER
        LW   R1, 0(R3)
        LI   R2, vars
        LW   R3, 7(R2)
        SUB  R1, R1, R3
        SW   R1, 7(R2)            ; duree (ms)
        LI   R1, m_nerr
        CALL ps
        LI   R2, vars
        LW   R1, 1(R2)
        CALL ph
        CALL nl
        LI   R1, m_cnt
        CALL ps
        LI   R2, TEST
        LW   R1, 2(R2)
        CALL ph
        LI   R1, m_lerr
        CALL ps
        LI   R2, TEST
        LW   R1, 3(R2)
        LI   R2, vars
        SW   R1, 0(R2)
        CALL ph
        LI   R1, m_stat2
        CALL ps
        LI   R2, STAT
        LW   R1, 0(R2)
        LI   R2, vars
        SW   R1, 5(R2)
        CALL ph
        CALL nl
        LI   R1, m_dur
        CALL ps
        LI   R2, vars
        LW   R1, 7(R2)
        CALL ph
        LI   R1, m_ms
        CALL ps
        ; OK = aucune erreur (boucle, bits), LINK_ERR = 0, LINK_STAT[1:0] = 01 (pret, aucun delai depasse)
        LI   R2, vars
        LW   R1, 1(R2)
        LW   R3, 6(R2)
        OR   R1, R1, R3
        LW   R3, 0(R2)
        OR   R1, R1, R3
        CMP  R1, R0
        BNE  ko
        LW   R1, 5(R2)
        LLI  R3, 3                ; [1:0] seulement : [3:2] sont ceux de la carte graphique (rapport 16)
        AND  R1, R1, R3
        LLI  R3, 1
        CMP  R1, R3
        BNE  ko
        LI   R1, m_ok
        CALL ps
        B    btn
ko:     LI   R1, m_ko
        CALL ps

; ---- 6. boutons de la carte E/S -> ses LEDs, jusqu'a une touche ----
btn:    LI   R1, m_btn
        CALL ps
        LI   R2, vars
        LI   R1, 0xFFFF
        SW   R1, 4(R2)            ; dernier etat affiche (aucun)
bt_lp:  LI   R3, LEDS
        LW   R1, 1(R3)            ; BUTTONS
        LLI  R4, 0                ; LEDs : S1 -> 0,1,2 ; S2 -> 3,4,5
        LLI  R5, 1
        AND  R2, R1, R5
        BEQ  bt_s2
        LLI  R4, 0x07
bt_s2:  LLI  R5, 2
        AND  R2, R1, R5
        BEQ  bt_w
        LLI  R5, 0x38
        OR   R4, R4, R5
bt_w:   SW   R4, 0(R3)
        LI   R2, vars
        LW   R3, 4(R2)
        CMP  R1, R3
        BEQ  bt_key
        SW   R1, 4(R2)            ; a change : on l'affiche
        LI   R1, m_bstate
        CALL ps
        LI   R2, vars
        LW   R1, 4(R2)
        CALL ph
        CALL nl
bt_key: LI   R3, KBD
        LW   R1, 0(R3)
        LLI  R2, 1
        AND  R1, R1, R2
        BEQ  bt_uart
        LW   R1, 1(R3)            ; retire la touche de la FIFO
        B    fin
bt_uart: LI  R3, UART
        LW   R1, 0(R3)
        LLI  R2, 1
        AND  R1, R1, R2
        BEQ  bt_lp
        LW   R1, 1(R3)            ; retire l'octet recu
fin:    LI   R3, LEDS
        SW   R0, 0(R3)
        LI   R1, m_fin
        CALL ps
        POP  R7
        RET

; ---- bit1 : R1 = valeur a ecrire puis relire dans LINK_TEST ; affiche l'erreur s'il y en a une (R4 garde) ----
bit1:   PUSH R7
        LI   R2, TEST
        SW   R1, 0(R2)
        LW   R3, 0(R2)
        CMP  R1, R3
        BEQ  b1_ret
        LI   R2, vars
        SW   R1, 3(R2)
        SW   R3, 5(R2)
        LW   R1, 6(R2)
        INC  R1
        SW   R1, 6(R2)
        LI   R1, m_bit
        CALL ps
        LI   R2, vars
        LW   R1, 3(R2)
        CALL ph
        LI   R1, m_lu
        CALL ps
        LI   R2, vars
        LW   R1, 5(R2)
        CALL ph
        CALL nl
b1_ret: POP  R7
        RET

; ---- bad : une erreur dans la grande boucle (R1 = lu, R3 = attendu, R5 = compteur) ----
bad:    LI   R2, vars
        SW   R3, 3(R2)
        SW   R5, 4(R2)
        SW   R1, 5(R2)
        LW   R1, 1(R2)
        LI   R3, 0xFFFF
        CMP  R1, R3
        BEQ  bd_cnt               ; deja 0xFFFF erreurs : on ne compte plus
        INC  R1
        SW   R1, 1(R2)
bd_cnt: LLI  R3, 4
        CMP  R3, R1
        BLTU bd_ret               ; plus de 4 erreurs : on compte seulement
        LI   R1, m_berr
        CALL ps
        LI   R2, vars
        LW   R1, 3(R2)
        CALL ph
        LI   R1, m_lu
        CALL ps
        LI   R2, vars
        LW   R1, 5(R2)
        CALL ph
        CALL nl
bd_ret: LI   R2, vars
        LW   R3, 3(R2)
        LW   R5, 4(R2)
        LI   R4, TEST
        LI   R7, 0x9E37
        B    next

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
nl:     PUSH R7
        LLI  R1, 0x0D
        CALL pc
        POP  R7
        RET

; ---- textes ----
m_titre:  .string "Test de la liaison carte CPU <-> carte E/S (rapport 15, etape 1)\r"
m_stat:   .string "LINK_STAT = "
m_absent: .string "Carte E/S PAS PRETE. Verifier : carte E/S programmee, masse commune, fils CLK (77), RST_N (73), RDY_N (48).\rLEDs de la carte E/S : 1 clignote = horloge du bus recue, 2 = reset relache, 3 = prete.\r"
m_id:     .string "LINK_ID   = "
m_idok:   .string " (carte E/S, liaison v1)\r"
m_badid:  .string " : ATTENDU E501. Verifier les fils AD (75 27 28 25 26 29 30 31) et ACK (86)\r"
m_bit:    .string "  ERREUR bit : ecrit "
m_lu:     .string " lu "
m_bitsok: .string "bits un par un (32 valeurs) : OK\r"
m_bitsko: .string "bits un par un : ERREURS. Un fil AD[n] abime touche les bits n et n+8, et aussi les adresses\r  (la valeur lue peut alors rester fixe : ses bits a 1 ou a 0 montrent le fil)\r"
m_big:    .string "ecritures + relectures (un point = 65 536) :\r"
m_berr:   .string "  ERREUR : ecrit "
m_nerr:   .string "erreurs : "
m_cnt:    .string "LINK_CNT = "
m_lerr:   .string "  LINK_ERR = "
m_stat2:  .string "  LINK_STAT = "
m_dur:    .string "duree : "
m_ms:     .string " ms (hexa)\r"
m_ok:     .string "RESULTAT : OK, la liaison est juste\r"
m_ko:     .string "RESULTAT : ECHEC (voir les lignes au-dessus)\r"
m_btn:    .string "Appuie sur S1 / S2 de la carte E/S : ses LEDs suivent. Une touche pour finir.\r"
m_bstate: .string "  BUTTONS = "
m_fin:    .string "fin du test\r"

; ---- variables : +0 tampon, +1 erreurs (boucle), +2 tours restants, +3 valeur, +4 compteur / etat boutons,
;                  +5 lu / LINK_STAT, +6 erreurs (bits), +7 heure de depart puis duree
vars:   .word 0, 0, 0, 0, 0, 0, 0, 0
