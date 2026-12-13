; =============================================================================
;  kbd_sim.asm : programme du banc tb_kbd_sys / tb_kbd_sys_absent (rapport 15, etape 3)
;  Place en 0x0000 A LA PLACE du moniteur : resultats en RAM, puis HALT.
;  Le clavier (0xF000 KBD_STATUS, +1 KBD_DATA, +2 KBD_LEDS) est sur la carte E/S ; le banc joue le clavier USB
;  (faux clavier branche sur les broches USB de la carte E/S) et dialogue avec le programme par 4 drapeaux en RAM :
;    0x0F90 = 1 : le programme a vu le clavier enumere  -> le banc tape 3 touches, puis met 0x0F91 = 1
;    0x0F92 = 1 : le programme a vide les 3 touches     -> le banc tape 20 touches, puis met 0x0F93 = 1
;
;  Resultats (relus par le banc), carte E/S presente / absente :
;    0x0F80 LINK_STAT                          0001 / 0000
;    0x0F81 KBD_STATUS, clavier enumere, vide  0002 / 0000   ([0] touche en attente, [1] enumere, [2] FIFO pleine)
;    0x0F82 KBD_STATUS, 3 touches en FIFO      0003 / 0000
;    0x0F83..0x0F85 3 lectures de KBD_DATA     0004 021D 0028 / 0 0 0   (chaque lecture RETIRE une touche)
;    0x0F86 KBD_STATUS, FIFO vide              0002 / 0000
;    0x0F87 KBD_STATUS, 20 touches tapees      0007 / 0000   (FIFO de 16 pleine : bit 2 = une touche perdue)
;    0x0F88 KBD_STATUS relu                    0003 / 0000   (la lecture precedente a remis le bit 2 a 0)
;    0x0F89 17e lecture de KBD_DATA            0000 / 0000   (FIFO vide : 0, pas une touche fantome)
;    0x0F8A KBD_STATUS a la fin                0002 / 0000
;    0x0F8B KBD_LEDS ecrit 0x1234 puis relu    1234 / 0000   (carte absente : l'ecriture se perd, la lecture rend 0, pas FFFF)
;    0x0F8C = 0xD0E5 (le programme est alle au bout)
;    0x0FA0..0x0FAF les 16 premieres touches de la 2e salve : 0010 .. 001F  (les 4 suivantes sont perdues)
;  Carte absente : une lecture ratee rend 0000 (REMOTE_SAFE) : « aucune touche », jamais FFFF.
;  Fabriquer : python3 outils/im1asm.py exemples/kbd_sim.asm build/kbd_prog.hex
; =============================================================================
.org 0x0000

        LI   R2, 0x0F80           ; zone des resultats
        LI   R4, 0xF000           ; KBD_STATUS ; +1 = KBD_DATA, +2 = KBD_LEDS (distants)
        LI   R3, 0xF0F0           ; LINK_STAT

; ---- attendre que la carte E/S soit prete (LINK_STAT bit 0), 2000 essais au plus ----
        LI   R6, 2000
        LLI  R7, 1
w_rdy:  LW   R1, 0(R3)
        AND  R1, R1, R7
        BNE  w_ok
        DEC  R6
        BNE  w_rdy
w_ok:   LW   R1, 0(R3)
        SW   R1, 0(R2)            ; 0x0F80 : LINK_STAT

; ---- attendre que le clavier soit enumere (KBD_STATUS bit 1), 20000 essais au plus ----
        LLI  R7, 2
        LI   R6, 20000
w_en:   LW   R1, 0(R4)
        AND  R1, R1, R7
        BNE  g_en
        DEC  R6
        BNE  w_en
g_en:   LW   R1, 0(R4)
        SW   R1, 1(R2)            ; 0x0F81 : KBD_STATUS (enumere, vide)
        LI   R5, 0x0F90
        LLI  R1, 1
        SW   R1, 0(R5)            ; 0x0F90 = 1 : le banc peut taper

; ---- attendre que le banc ait tape 3 touches (drapeau 0x0F91), 30000 essais au plus ----
        LLI  R7, 1
        LI   R6, 30000
w_a:    LW   R1, 1(R5)
        AND  R1, R1, R7
        BNE  g_a
        DEC  R6
        BNE  w_a
g_a:    LW   R1, 0(R4)
        SW   R1, 2(R2)            ; 0x0F82 : KBD_STATUS, 3 touches
        LW   R1, 1(R4)
        SW   R1, 3(R2)            ; 0x0F83 : 1re touche (retiree)
        LW   R1, 1(R4)
        SW   R1, 4(R2)            ; 0x0F84 : 2e
        LW   R1, 1(R4)
        SW   R1, 5(R2)            ; 0x0F85 : 3e
        LW   R1, 0(R4)
        SW   R1, 6(R2)            ; 0x0F86 : KBD_STATUS, vide
        LLI  R1, 1
        SW   R1, 2(R5)            ; 0x0F92 = 1 : le banc peut taper 20 touches

; ---- attendre que le banc ait tape 20 touches (drapeau 0x0F93) ----
        LI   R6, 30000
w_b:    LW   R1, 3(R5)
        AND  R1, R1, R7
        BNE  g_b
        DEC  R6
        BNE  w_b
g_b:    LW   R1, 0(R4)
        SW   R1, 7(R2)            ; 0x0F87 : KBD_STATUS (la lecture remet le bit 2 a 0)
        LW   R1, 0(R4)
        SW   R1, 8(R2)            ; 0x0F88 : KBD_STATUS relu

; ---- vider la FIFO : 16 lectures rangees en 0x0FA0.., puis une 17e (FIFO vide : 0) ----
        LI   R5, 0x0FA0
        LLI  R6, 16
p_lp:   LW   R1, 1(R4)
        SW   R1, 0(R5)
        INC  R5
        DEC  R6
        BNE  p_lp
        LW   R1, 1(R4)
        SW   R1, 9(R2)            ; 0x0F89 : 17e lecture
        LW   R1, 0(R4)
        SW   R1, 10(R2)           ; 0x0F8A : KBD_STATUS final

; ---- KBD_LEDS : ecrire, relire ----
        LI   R1, 0x1234
        SW   R1, 2(R4)
        LW   R1, 2(R4)
        SW   R1, 11(R2)           ; 0x0F8B

        LI   R1, 0xD0E5
        SW   R1, 12(R2)           ; 0x0F8C : fini
        HALT
