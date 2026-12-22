; =============================================================================
;  vitesse.asm : VITESSE DU CŒUR DU CPU, mesurée avec TIMER_MS (rapport 03 d'Irchystem)
;
;  Trois boucles, chacune chronométrée (TIMER_MS, 1 ms près ; on part juste après un changement de milliseconde) :
;    1. calcul      : 500 000 tours de ADD / ADDI / BNE (1,5 million d'instructions)
;    2. mémoire     : copie de 4 096 mots en RAM, 10 fois (LW, SW, 3 ADDI, BNE par mot)
;    3. division    : 20 000 tours de DIVU / ADDI / BNE (la division prend 16 étapes sur les deux cœurs)
;  Pour chacune : la durée mesurée, la durée sur l'ancien cœur (calculée : ses durées sont connues au cycle près,
;  rapport 03 §1) et le gain. Seules les instructions de l'ISA v1.1 servent : le programme marche sur les deux cœurs
;  (sur l'ancien, le gain affiché est d'environ x 1,0). Les durées de l'ancien cœur sont celles que TIMER_MS y affiche : on part
;  juste après un changement de milliseconde et on lit les millisecondes ENTIÈRES écoulées (178,6 ms → 178).
;  Écran et UART. Lancer : « run vitesse.imx » (fabriqué par python3 outils/mkimx.py exemples/vitesse.asm VITESSE.IMX).
; =============================================================================
.org 0x1100
.equ TIMER, 0xF020
.equ VARS,  0x6000
        PUSH R7
        LI   R1, m_titre
        CALL ps
; ---- 1. calcul ----
        LI   R1, m_k1
        CALL ps
        CALL t_dep
        LLI  R4, 10
k1_o:   LI   R1, 50000
        LLI  R3, 7
k1_l:   ADD  R2, R2, R3
        ADDI R1, R1, -1
        BNE  k1_l
        ADDI R4, R4, -1
        BNE  k1_o
        LI   R2, 178              ; ancien cœur : 500 000 × 9 cycles (+ 10 × 15) = 4 500 150 cycles = 178,6 ms, lus 178
        CALL t_fin
; ---- 2. mémoire ----
        LI   R1, m_k2
        CALL ps
        CALL t_dep
        LLI  R4, 10
k2_o:   LI   R1, 0x2000           ; source
        LI   R2, 0x3000           ; destination
        LI   R3, 4096
k2_l:   LW   R5, 0(R1)
        SW   R5, 0(R2)
        ADDI R1, R1, 1
        ADDI R2, R2, 1
        ADDI R3, R3, -1
        BNE  k2_l
        ADDI R4, R4, -1
        BNE  k2_o
        LI   R2, 32               ; ancien cœur : 40 960 × 20 cycles (+ 10 × 27) = 819 470 cycles = 32,5 ms, lus 32
        CALL t_fin
; ---- 3. division ----
        LI   R1, m_k3
        CALL ps
        CALL t_dep
        LI   R1, 20000
        LI   R3, 12345
k3_l:   DIVU R2, R3, R1
        ADDI R1, R1, -1
        BNE  k3_l
        LI   R2, 20               ; ancien cœur : 20 000 × 26 cycles = 520 000 cycles = 20,6 ms, lus 20
        CALL t_fin
        LI   R1, m_fin
        CALL ps
        POP  R7
        RET

; t_dep : attend le changement de milliseconde, puis garde l'heure de départ (VARS). Détruit R1-R3.
t_dep:  LI   R2, TIMER
        LW   R1, 0(R2)
td_l:   LW   R3, 0(R2)
        CMP  R3, R1
        BEQ  td_l
        LI   R1, VARS
        SW   R3, 0(R1)
        RET

; t_fin : R2 = durée sur l'ancien cœur (ms). Écrit « n ms (ancien cœur : a ms) : x g,gg ». Détruit R1-R5.
t_fin:  PUSH R7
        LI   R1, TIMER
        LW   R1, 0(R1)
        LI   R3, VARS
        LW   R4, 0(R3)
        SUB  R1, R1, R4           ; durée mesurée (ms)
        SW   R1, 1(R3)
        SW   R2, 2(R3)
        CALL pdec
        LI   R1, m_ms
        CALL ps
        LI   R3, VARS
        LW   R1, 2(R3)
        CALL pdec
        LI   R1, m_gain
        CALL ps
        LI   R3, VARS             ; gain × 100 = ancien × 100 / mesuré (arrondi)
        LW   R1, 2(R3)
        LLI  R2, 100
        MUL  R1, R1, R2
        LW   R2, 1(R3)
        TST  R2
        BNE  tf_d
        ADDI R2, R0, 1            ; (0 ms : on prend 1)
tf_d:   LLI  R4, 1
        SRL  R4, R2, R4
        ADD  R1, R1, R4
        DIVU R1, R1, R2
        LLI  R2, 100
        DIVU R4, R1, R2           ; partie entière
        REMU R5, R1, R2           ; centièmes
        SW   R5, 3(R3)
        MOV  R1, R4
        CALL pdec
        LLI  R1, 0x2C             ; ','
        CALL pc
        LI   R3, VARS
        LW   R1, 3(R3)
        LLI  R2, 10
        CMP  R1, R2
        BGEU tf_2
        LLI  R1, 0x30             ; un zéro devant
        CALL pc
        LI   R3, VARS
        LW   R1, 3(R3)
tf_2:   CALL pdec
        LLI  R1, 13
        CALL pc
        POP  R7
        RET

; pdec : écrit R1 en décimal (sans zéros devant). Détruit R1-R5.
pdec:   PUSH R7
        LI   R2, VARS+8           ; chiffres rangés à l'envers
        MOV  R3, R2
pd_l:   LLI  R4, 10
        REMU R5, R1, R4
        DIVU R1, R1, R4
        LLI  R4, 0x30
        ADD  R5, R5, R4
        SW   R5, 0(R3)
        ADDI R3, R3, 1
        TST  R1
        BNE  pd_l
pd_o:   ADDI R3, R3, -1
        LW   R1, 0(R3)
        PUSH R3
        CALL pc
        POP  R3
        LI   R2, VARS+8
        CMP  R3, R2
        BNE  pd_o
        POP  R7
        RET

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

m_titre: .string "VITESSE DU COEUR (TIMER_MS)\r"
m_k1:    .string "1. calcul   : "
m_k2:    .string "2. memoire  : "
m_k3:    .string "3. division : "
m_ms:    .string " ms (ancien coeur : "
m_gain:  .string " ms) : x "
m_fin:   .string "FIN\r"
