; =============================================================================
;  link_sim.asm : programme du banc tb_link_sys / tb_link_absent (rapport 15, etape 1)
;  Place en 0x0000 A LA PLACE du moniteur : pas d'appel au moniteur, resultats en RAM, puis HALT.
;
;  Resultats (relus par le banc) :
;    0x0F80 LINK_STAT apres l'attente de la carte   0x0F81 LINK_ID
;    0x0F82 erreurs de la boucle ecriture/relecture  0x0F83 LINK_CNT
;    0x0F84 LINK_ERR                                 0x0F85 BUTTONS
;    0x0F86 LEDS relu apres SW 0x2A                  0x0F87 VID_COLORS relu (registre LOCAL : 0x5A)
;    0x0F88 LINK_STAT a la fin                       0x0F89 = 0xD0E5 (le programme est alle au bout)
;  Fabriquer : python3 outils/im1asm.py exemples/link_sim.asm build/link_prog.hex
; =============================================================================
.org 0x0000
.equ NLOOP, 200

        LI   R5, 0xF030           ; LEDS (0xF030) et BUTTONS (0xF031), distants
        LI   R4, 0xF090           ; registres de test de la carte E/S (distants)
        LI   R2, 0x0F80           ; zone des resultats

; ---- attendre que la carte E/S soit prete (LINK_STAT bit 0), 3 ms au plus (TIMER_MS : meme duree sur les deux coeurs) ----
        LI   R3, 0xF0F0
        LLI  R7, 1
        LI   R6, 0xF020
        LW   R6, 0(R6)            ; R6 = TIMER_MS au depart : garde-fou de 3 ms (l'ancien coeur faisait 2000 essais = 1,4 ms)
w_rdy:  LW   R1, 0(R3)
        AND  R1, R1, R7
        BNE  w_ok
        LI   R1, 0xF020
        LW   R1, 0(R1)
        SUB  R1, R1, R6           ; ms ecoulees
        ADDI R1, R1, -3
        BLT  w_rdy
w_ok:   LW   R1, 0(R3)
        SW   R1, 0(R2)            ; 0x0F80 : LINK_STAT

        LW   R1, 1(R4)
        SW   R1, 1(R2)            ; 0x0F81 : LINK_ID

; ---- NLOOP ecritures + relectures du registre de test ----
        LI   R3, 0x1234           ; valeur
        LI   R6, NLOOP
        MOV  R7, R0               ; erreurs
loop:   SW   R3, 0(R4)            ; LINK_TEST
        LW   R1, 0(R4)
        CMP  R1, R3
        BEQ  l_ok
        INC  R7
l_ok:   LI   R1, 0x9E37
        ADD  R3, R3, R1           ; valeur suivante (pas impair : tous les motifs de bits y passent)
        DEC  R6
        BNE  loop
        SW   R7, 2(R2)            ; 0x0F82 : erreurs

; ---- LEDs, boutons, compteurs ----
        LLI  R1, 0x2A
        SW   R1, 0(R5)            ; LEDS (distant)
        LW   R1, 0(R5)
        SW   R1, 6(R2)            ; 0x0F86
        LW   R1, 1(R5)
        SW   R1, 5(R2)            ; 0x0F85 : BUTTONS
        LW   R1, 2(R4)
        SW   R1, 3(R2)            ; 0x0F83 : LINK_CNT
        LW   R1, 3(R4)
        SW   R1, 4(R2)            ; 0x0F84 : LINK_ERR

; ---- un registre LOCAL marche toujours ----
        LI   R3, 0xF013           ; VID_COLORS
        LLI  R1, 0x5A
        SW   R1, 0(R3)
        LW   R1, 0(R3)
        SW   R1, 7(R2)            ; 0x0F87

        LI   R3, 0xF0F0
        LW   R1, 0(R3)
        SW   R1, 8(R2)            ; 0x0F88 : LINK_STAT a la fin
        LI   R1, 0xD0E5
        SW   R1, 9(R2)            ; 0x0F89 : fini
        HALT
