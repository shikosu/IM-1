; =============================================================================
;  dcache_sim.asm : programme du banc tb_dc_video / tb_dc_video_x (rapport 03 d'Irchystem, nouveau cœur + cache de données)
;  Placé en 0x0000 À LA PLACE du moniteur. La vidéo 4 bits par pixel est en service (VID_MODE = 5) : elle lit la SDRAM
;  à chaque ligne, le contrôleur est souvent occupé quand le CPU écrit, et l'écriture attend dans la file de l'arbitre
;  (cp_pend). On vérifie que cette écriture en attente :
;    - n'est pas doublée par une lecture manquée de la même ligne (le remplissage du cache doit la voir) ;
;    - garde sa donnée et son adresse ;
;    - n'est pas écrasée par une 2e écriture (une seule place : la suivante attend).
;  Tour k (k = 0 … 1023), X = 0xA000 + 8k (BANK0 = 2), Y = 0xC000 + 8k (BANK1 = 3), v = suite +29 :
;    SW v1 → X+0 ; SW v2 → X+5 ; SW v3 → Y+2 ; LW Y+2 (ligne absente du cache, v3 peut être encore en file) = v3 ? ;
;    LW X+0 = v1 ? ; LW X+5 = v2 ?
;  Deux passes (la 2e écrase la 1re), puis on relit les 3 × 1024 mots de la 2e passe.
;  Résultats : 0x0F80 = nombre d'erreurs, 0x0F81 = 1re adresse fausse, 0x0F82 = valeur lue, 0x0F83 = valeur attendue,
;  0x0F8F = 0xD0E5 à la fin, puis HALT. Le banc relit aussi la SDRAM lui-même (puce simulée) et compare.
;  Fabriquer : python3 outils/im1asm.py exemples/dcache_sim.asm build/dcache_prog.hex
; =============================================================================
.equ V0,     0x1357           ; valeur de départ de la suite
.equ RES,    0x0F80
.org 0x0000
        LI   R6, 0x8000           ; pile (R7 = retour des CALL : la suite des valeurs est dans R5)
        LI   R1, 0xF012
        LLI  R2, 5
        SW   R2, 0(R1)            ; VID_MODE = graphique + image 4 bits : la vidéo lit la SDRAM
        LI   R1, 0xF060
        LLI  R2, 2
        SW   R2, 0(R1)            ; BANK0 = 2 (loin des images 4 bits, banques 504-507)
        LLI  R2, 3
        SW   R2, 1(R1)            ; BANK1 = 3
        LI   R1, RES
        SW   R0, 0(R1)
        SW   R0, 1(R1)
        LLI  R2, 2
        SW   R2, 5(R1)            ; 0x0F85 : passes restantes
        LI   R5, V0
; ---- phase A ----
pa:     LI   R1, RES
        SW   R5, 4(R1)            ; 0x0F84 : valeur de départ de cette passe (relue par la phase B)
        LI   R4, 0xA000
a_lp:   LI   R3, 0x2000
        ADD  R3, R4, R3           ; R3 = Y
        ADDI R1, R5, 29           ; v1
        ADDI R2, R1, 29           ; v2
        ADDI R5, R2, 29           ; v3
        SW   R1, 0(R4)            ; v1 → X+0 (ligne absente du cache : la file de l'arbitre peut la garder)
        SW   R2, 5(R4)            ; v2 → X+5, juste derrière
        SW   R5, 2(R3)            ; v3 → Y+2, juste derrière
        LW   R3, 2(R3)            ; lecture manquée de Y tout de suite, l'écriture de v3 peut encore attendre : doit voir v3
        PUSH R1
        MOV  R1, R3
        MOV  R2, R5               ; v3
        LI   R3, 0x2002
        ADD  R3, R4, R3           ; Y+2
        CALL chk
        POP  R2                   ; v1
        LW   R1, 0(R4)
        MOV  R3, R4
        CALL chk
        LW   R1, 5(R4)
        ADDI R2, R5, -29          ; v2
        ADDI R3, R4, 5
        CALL chk
        ADDI R4, R4, 8
        LI   R1, 0xC000
        CMP  R4, R1
        BNE  a_lp
        LI   R1, RES
        LW   R2, 5(R1)
        DEC  R2
        SW   R2, 5(R1)
        BNE  pa
; ---- phase B : relecture de la 2e passe ----
        LI   R1, RES
        LW   R5, 4(R1)
        LI   R4, 0xA000
b_lp:   ADDI R5, R5, 29
        LW   R1, 0(R4)
        MOV  R2, R5
        MOV  R3, R4
        CALL chk
        ADDI R5, R5, 29
        LW   R1, 5(R4)
        MOV  R2, R5
        ADDI R3, R4, 5
        CALL chk
        ADDI R5, R5, 29
        LI   R3, 0x2000
        ADD  R3, R4, R3
        LW   R1, 2(R3)
        MOV  R2, R5
        ADDI R3, R3, 2
        CALL chk
        ADDI R4, R4, 8
        LI   R1, 0xC000
        CMP  R4, R1
        BNE  b_lp
        LI   R1, RES
        LI   R2, 0xD0E5
        SW   R2, 15(R1)           ; 0x0F8F : fini
        HALT

; chk : R1 = lu, R2 = attendu, R3 = adresse. Différents : une erreur de plus, la 1re est gardée. Détruit R1 ; garde R2-R5.
chk:    CMP  R1, R2
        BNE  c_err
        RET
c_err:  PUSH R4
        LI   R4, RES
        SW   R1, 6(R4)            ; (lu, gardé le temps du test)
        LW   R1, 0(R4)
        TST  R1
        BNE  c_1
        SW   R3, 1(R4)            ; 1re erreur : adresse
        LW   R1, 6(R4)
        SW   R1, 2(R4)            ; lu
        SW   R2, 3(R4)            ; attendu
c_1:    LW   R1, 0(R4)
        INC  R1
        SW   R1, 0(R4)
        POP  R4
        RET
