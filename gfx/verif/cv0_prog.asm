; =============================================================================
;  cv0_prog.asm : programme du banc tb_cpuvid0_prog (rapport 16, etape 11) : un « PLAY » en miniature
;  Place en 0x0000 A LA PLACE du moniteur (comme gfx_link_sim.asm). Resultats en RAM, puis HALT.
;    0x0F80-0x0F84 : VID_FRAME a chacun des 5 changements          0x0F88-0x0F8C : TIMER_MS au meme instant
;    0x0F90 : nombre d'images vues en attendant FB_SHOW[1] = 1 apres FB_SHOW = 1 (VID_MODE = 5)
;    0x0F91 : idem en attendant FB_SHOW[1] = 0 apres FB_SHOW = 0
;    0x0F92 : 0xD0E5 = le programme est alle au bout
;  Fabriquer : python3 outils/im1asm.py gfx/verif/cv0_prog.asm build/cv0_prog.hex
; =============================================================================
.org 0x0000
        LI   R2, 0x0F80          ; zone des resultats
        LI   R4, 0xF014          ; VID_FRAME
        LI   R5, 0xF020          ; TIMER_MS
        LI   R6, 5               ; 5 changements de VID_FRAME a attendre
        LW   R3, 0(R4)           ; valeur de depart
w1:     LW   R1, 0(R4)
        CMP  R1, R3
        BEQ  w1                  ; VID_FRAME n'a pas change
        MOV  R3, R1
        SW   R1, 0(R2)           ; 0x0F80+k : VID_FRAME
        LW   R1, 0(R5)
        SW   R1, 8(R2)           ; 0x0F88+k : TIMER_MS
        INC  R2
        DEC  R6
        BNE  w1

; ---- comme play.asm : VID_MODE = 5, FB_SHOW = 1, attendre FB_SHOW[1] = 1 en comptant les images ----
        LI   R2, 0x0F90
        LI   R7, 0xF012
        LLI  R1, 5
        SW   R1, 0(R7)           ; VID_MODE = graphique + image 4 bits
        LI   R7, 0xF015          ; FB_SHOW
        LLI  R5, 2               ; masque de FB_SHOW[1]
        LLI  R1, 1
        SW   R1, 0(R7)           ; FB_SHOW = 1
        LW   R3, 0(R4)           ; VID_FRAME de depart
        MOV  R6, R0              ; images vues
wa:     LW   R1, 0(R7)
        AND  R1, R1, R5
        TST  R1
        BNE  wa_ok               ; FB_SHOW[1] = 1 : l'image demandee est affichee
        LW   R1, 0(R4)
        CMP  R1, R3
        BEQ  wa
        MOV  R3, R1
        INC  R6
        B    wa
wa_ok:  SW   R6, 0(R2)           ; 0x0F90

        SW   R0, 0(R7)           ; FB_SHOW = 0
        LW   R3, 0(R4)
        MOV  R6, R0
wb:     LW   R1, 0(R7)
        AND  R1, R1, R5
        TST  R1
        BEQ  wb_ok               ; FB_SHOW[1] = 0
        LW   R1, 0(R4)
        CMP  R1, R3
        BEQ  wb
        MOV  R3, R1
        INC  R6
        B    wb
wb_ok:  SW   R6, 1(R2)           ; 0x0F91
        LI   R1, 0xD0E5
        SW   R1, 2(R2)           ; 0x0F92
        HALT
